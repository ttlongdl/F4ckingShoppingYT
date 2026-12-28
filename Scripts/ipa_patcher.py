#!/usr/bin/env python3
"""Local-only YouTube IPA audit and conservative thin-arm64 injection (no signing)."""
import argparse
import hashlib
import json
import os
import pathlib
import plistlib
import shutil
import stat
import struct
import tempfile
import zipfile

BUNDLE = "com.google.ios.youtube"
VERSION = "21.51.1"
NAME = "F4ckingShoppingYT.dylib"
SHARE_EXTENSION = "ShareExtension.appex"
SHARE_BUNDLE = BUNDLE + ".ExternalShareExtension"
LOAD = "@executable_path/Frameworks/" + NAME
MAX_BINARY = 512 * 1024 * 1024
DYLIB_COMMANDS = {0xc, 0x18, 0x80000018, 0x8000001f, 0x20, 0x80000023}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sha(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def macho(data):
    require(len(data) >= 32, "Mach-O header truncated")
    magic, cpu, subtype, filetype, count, size, flags, reserved = struct.unpack_from("<8I", data)
    require(magic == 0xfeedfacf, "Only thin little-endian 64-bit Mach-O is supported; no changes made")
    require(cpu == 0x0100000c and subtype & 0xffffff == 0, "Only ordinary arm64 is supported")
    end = 32 + size
    require(end <= len(data) and count <= size // 8, "Invalid load command table")
    pos = 32
    first = len(data)
    first_section = False
    text_segment = False
    dependencies = []
    install_name = None
    cryptids = []
    rpaths = []
    for _ in range(count):
        require(pos + 8 <= end, "Truncated command")
        cmd, length = struct.unpack_from("<2I", data, pos)
        require(length >= 8 and length % 8 == 0 and pos + length <= end, "Malformed command")
        if cmd in DYLIB_COMMANDS or cmd in (0xd, 0x8000001c):
            minimum = 12 if cmd == 0x8000001c else 24
            require(length >= minimum, "Truncated string command")
            offset, = struct.unpack_from("<I", data, pos + 8)
            require(minimum <= offset < length, "Invalid command string offset")
            raw = data[pos + offset:pos + length]
            require(b"\0" in raw, "Unterminated command string")
            name = raw.split(b"\0", 1)[0].decode("utf-8")
            if cmd == 0xd:
                install_name = name
            elif cmd == 0x8000001c:
                rpaths.append(name)
            else:
                dependencies.append(name)
        elif cmd in (0x21, 0x2c):
            require(length >= (24 if cmd == 0x2c else 20), "Truncated encryption command")
            cryptids.append(struct.unpack_from("<I", data, pos + 16)[0])
        elif cmd == 0x19:
            require(length >= 72, "Truncated segment")
            segname = data[pos + 8:pos + 24].split(b"\0", 1)[0]
            fileoff, filesize = struct.unpack_from("<QQ", data, pos + 40)
            nsects, = struct.unpack_from("<I", data, pos + 64)
            require(72 + 80 * nsects <= length, "Malformed section table")
            require(fileoff + filesize <= len(data) or not filesize, "Segment outside binary")
            if segname == b"__TEXT" and fileoff == 0 and filesize:
                text_segment = True
            if fileoff and filesize:
                first = min(first, fileoff)
            for i in range(nsects):
                sect = pos + 72 + i * 80
                secsize, = struct.unpack_from("<Q", data, sect + 40)
                secoff, = struct.unpack_from("<I", data, sect + 48)
                secflags, = struct.unpack_from("<I", data, sect + 64)
                if secsize and secflags & 0xff not in (1, 0xc, 0x12):
                    require(secoff >= end and secoff + secsize <= len(data), "File-backed section overlaps commands or EOF")
                    first = min(first, secoff)
                    if segname == b"__TEXT":
                        first_section = True
        pos += length
    require(pos == end, "Command count/size mismatch")
    return dict(filetype=filetype, architecture="arm64", dependencies=dependencies,
                install_name=install_name, cryptids=cryptids, rpaths=rpaths,
                commands=count, command_bytes=size, padding=max(0, first-end),
                has_text_padding=text_segment and first_section,
                zero_padding=(first >= end and not any(data[end:first])))


def zip_info(z):
    names = z.namelist()
    require(len(names) == len(set(names)), "Duplicate ZIP entries")
    for n in names:
        p = pathlib.PurePosixPath(n)
        require(not p.is_absolute() and ".." not in p.parts and "\\" not in n, "Unsafe archive path")
    roots = [n for n in names if n.startswith("Payload/") and n.count("/") == 2 and n.endswith(".app/Info.plist")]
    require(len(roots) == 1, "Expected exactly one main application")
    root = roots[0].rsplit("/", 1)[0]
    require(z.getinfo(roots[0]).file_size <= 4*1024*1024, "Unexpected Info.plist size")
    info = plistlib.loads(z.read(roots[0]))
    executable = info.get("CFBundleExecutable")
    require(isinstance(executable, str) and executable and pathlib.PurePosixPath(executable).name == executable, "Invalid executable name")
    binary = root + "/" + executable
    entry = z.getinfo(binary)
    require(not stat.S_ISLNK(entry.external_attr >> 16), "Unexpected symlink executable")
    require(entry.file_size <= MAX_BINARY, "Executable exceeds safety limit")
    extensions = []
    for n in names:
        if n.startswith(root + "/PlugIns/") and n.endswith(".appex/Info.plist"):
            require(z.getinfo(n).file_size <= 4*1024*1024, "Unexpected extension plist size")
            ext = plistlib.loads(z.read(n))
            extensions.append({"path": n, "bundle_id": ext.get("CFBundleIdentifier")})
    return root, binary, info, extensions


def extension_roots(names, root):
    """Include extension directory entries even without an Info.plist."""
    prefix = root + "/PlugIns/"
    return {n[len(prefix):].split("/", 1)[0] for n in names
            if n.startswith(prefix) and n[len(prefix):].split("/", 1)[0].endswith(".appex")}


def verify_share_extension(z, root, extensions, only=False):
    expected = root + "/PlugIns/" + SHARE_EXTENSION + "/Info.plist"
    require(any(e["path"] == expected and e["bundle_id"] == SHARE_BUNDLE
                for e in extensions), "Expected YouTube ShareExtension is missing or has an unexpected bundle ID")
    if only:
        require(extension_roots(z.namelist(), root) == {SHARE_EXTENSION},
                "Output contains unexpected app extensions")


def audit(path):
    with zipfile.ZipFile(path) as z:
        root, binary, info, extensions = zip_info(z)
        data = z.read(binary)
        main = macho(data)
        return {"ipa": path.name, "sha256": sha(path), "bundle_id": info.get("CFBundleIdentifier"),
                "version": info.get("CFBundleShortVersionString"), "build": info.get("CFBundleVersion"),
                "executable": binary, "binary_size": len(data), "extensions": extensions,
                "injected_dylib": root + "/Frameworks/" + NAME in z.namelist(),
                "mach_o": main}


def inject(data):
    main = macho(data)
    require(main["filetype"] == 2, "Target is not MH_EXECUTE")
    require(main["cryptids"] and all(x == 0 for x in main["cryptids"]), "Expected explicit cryptid=0 (decrypted executable)")
    require(not any(NAME in d for d in main["dependencies"]), "Tweak is already referenced")
    payload = LOAD.encode() + b"\0"
    size = (24 + len(payload) + 7) & ~7
    require(main["has_text_padding"] and main["zero_padding"] and main["padding"] >= size,
            "Insufficient verified Mach-O header padding; no injection performed")
    pos = 32 + main["command_bytes"]
    command = struct.pack("<6I", 0xc, size, 24, 0, 0, 0) + payload
    modified = bytearray(data)
    modified[pos:pos+size] = command.ljust(size, b"\0")
    struct.pack_into("<2I", modified, 16, main["commands"]+1, main["command_bytes"]+size)
    require(macho(modified)["dependencies"].count(LOAD) == 1, "Injected load command verification failed")
    return modified


def patch(source, dylib, output, share_only=False):
    require(source.resolve() != output.resolve() and not output.exists(), "Output exists or equals source")
    require(dylib.stat().st_size <= MAX_BINARY, "Unexpected dylib size")
    lib = dylib.read_bytes()
    m = macho(lib)
    require(m["filetype"] == 6 and m["install_name"] == "@rpath/" + NAME, "Unexpected tweak dylib")
    require(m["dependencies"] and all(p.startswith(("/System/Library/Frameworks/", "/usr/lib/")) for p in m["dependencies"]), "Non-system tweak dependency")
    require(not any(m["cryptids"]), "Encrypted tweak not supported")
    require(output.parent.is_dir(), "Output directory missing")
    fd, tmpname = tempfile.mkstemp(prefix=".ytpatch-", suffix=".ipa", dir=output.parent)
    os.close(fd)
    tmp = pathlib.Path(tmpname)
    removed = set()
    try:
        with zipfile.ZipFile(source) as src:
            root, binary, info, extensions = zip_info(src)
            require(info.get("CFBundleIdentifier") == BUNDLE, "Unexpected bundle ID")
            require(info.get("CFBundleShortVersionString") == VERSION, "Unexpected YouTube version; audit first")
            destination = root + "/Frameworks/" + NAME
            require(destination not in src.namelist(), "Tweak already in archive")
            if share_only:
                verify_share_extension(src, root, extensions)
                removed = extension_roots(src.namelist(), root) - {SHARE_EXTENSION}
            removed_paths = {root + "/PlugIns/" + name for name in removed}
            modified = inject(src.read(binary))
            with zipfile.ZipFile(tmp, "w", allowZip64=True) as dst:
                dst.comment = src.comment
                for entry in src.infolist():
                    if any(entry.filename == path or entry.filename.startswith(path + "/")
                           for path in removed_paths):
                        continue
                    if entry.filename == binary:
                        dst.writestr(entry, modified)
                    else:
                        with src.open(entry) as inp, dst.open(entry, "w", force_zip64=entry.file_size >= 2**31) as out:
                            shutil.copyfileobj(inp, out, 1024*1024)
                entry = zipfile.ZipInfo(destination)
                entry.create_system = 3
                entry.external_attr = (stat.S_IFREG | 0o755) << 16
                entry.compress_type = zipfile.ZIP_DEFLATED
                dst.writestr(entry, lib)
        with zipfile.ZipFile(tmp) as z:
            require(z.testzip() is None, "Archive CRC check failed")
            if share_only:
                out_root, _, _, out_extensions = zip_info(z)
                verify_share_extension(z, out_root, out_extensions, only=True)
            require(z.read(destination) == lib, "Dylib verification failed")
            require(macho(z.read(binary))["dependencies"].count(LOAD) == 1, "Load verification failed")
        os.link(tmp, output)  # atomic, no overwrite
    finally:
        tmp.unlink(missing_ok=True)
    print(json.dumps({"output": str(output), "sha256": sha(output), "dylib_sha256": sha(dylib),
                      "extension_policy": "share-only" if share_only else "preserve-all",
                      "removed_extensions": sorted(removed),
                      "status": "PATCHED_UNSIGNED", "signing": "Re-sign entire IPA using Feather; original signature is invalid."}, indent=2))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    sub = p.add_subparsers(dest="command", required=True)
    a = sub.add_parser("audit")
    a.add_argument("ipa", type=pathlib.Path)
    b = sub.add_parser("patch")
    b.add_argument("ipa", type=pathlib.Path)
    b.add_argument("--dylib", required=True, type=pathlib.Path)
    b.add_argument("--output", required=True, type=pathlib.Path)
    b.add_argument("--share-only", action="store_true", help="Keep only YouTube ShareExtension in PlugIns")
    args = p.parse_args()
    try:
        if args.command == "audit":
            print(json.dumps(audit(args.ipa), indent=2))
        else:
            patch(args.ipa, args.dylib, args.output, share_only=args.share_only)
    except (OSError, ValueError, KeyError, zipfile.BadZipFile, struct.error) as e:
        p.exit(1, f"STOP: {e}\n")


if __name__ == "__main__":
    main()
