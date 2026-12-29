"""Validate package layout and that the native dylib has only system dependencies."""
import pathlib
import plistlib
import struct
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
NAME = "F4ckingShoppingYT"
VERSION = next(line.split()[1] for line in (ROOT / "control").read_text().splitlines()
               if line.startswith("Version:"))
DIST = ROOT / "dist"
LOAD_COMMANDS = {0xc, 0x18, 0x80000018, 0x8000001f, 0x20, 0x80000023}

def verify_macho(data):
    magic, cpu, subtype, filetype, count, size, flags, reserved = struct.unpack_from("<8I", data)
    assert magic == 0xfeedfacf and cpu == 0x0100000c and subtype & 0xffffff == 0, "Expected thin arm64 Mach-O"
    assert filetype == 6, "Expected MH_DYLIB"
    assert size <= len(data) - 32
    pos = 32
    install_name = None
    dependencies = []
    for _ in range(count):
        cmd, length = struct.unpack_from("<2I", data, pos)
        assert length >= 8 and pos + length <= 32 + size
        if cmd in LOAD_COMMANDS or cmd == 0xd:
            offset, = struct.unpack_from("<I", data, pos + 8)
            assert 0 < offset < length
            name = data[pos + offset:pos + length].split(b"\0", 1)[0].decode()
            if cmd == 0xd:
                install_name = name
            else:
                dependencies.append(name)
        pos += length
    assert pos == 32 + size
    assert install_name == f"@rpath/{NAME}.dylib", install_name
    assert dependencies and all(d.startswith(("/System/Library/Frameworks/", "/usr/lib/")) for d in dependencies), dependencies
    assert not any("Substrate" in d or "ElleKit" in d or "libhooker" in d for d in dependencies)
    print("Mach-O PASS:", install_name, dependencies)

def main():
    standalone = (DIST / f"{NAME}-v{VERSION}.dylib").read_bytes()
    verify_macho(standalone)
    marker = b"F4ckingShoppingYT_IPA_KEYCHAIN_V2"
    assert marker in standalone, "IPA-only module missing"
    assert b"SecItemCopyMatching" in standalone, "IPA read probe missing"
    assert b"/System/Library/Frameworks/Security.framework/Security" in standalone, "IPA Security linkage missing"
    for scheme, architecture, prefix in [
        ("rootless", "iphoneos-arm64", "var/jb"),
        ("roothide", "iphoneos-arm64e", ""),
    ]:
        deb = DIST / f"{NAME}-v{VERSION}-{scheme}.deb"
        for field, expected in [("Architecture", architecture), ("Version", VERSION),
                                ("Package", "com.ttlongdl.f4ckingshoppingyt")]:
            got = subprocess.check_output(["dpkg-deb", "-f", str(deb), field], text=True).strip()
            assert got == expected, (field, got, expected)
        with tempfile.TemporaryDirectory() as temp:
            subprocess.run(["dpkg-deb", "-x", str(deb), temp], check=True)
            base = pathlib.Path(temp) / prefix / "Library/MobileSubstrate/DynamicLibraries"
            dylib = (base / f"{NAME}.dylib").read_bytes()
            verify_macho(dylib)
            assert b"F4ckingShoppingYT_IPA_KEYCHAIN_V" not in dylib, f"IPA-only module leaked into {scheme}"
            assert b"/System/Library/Frameworks/Security.framework/Security" not in dylib, f"Unexpected Security linkage in {scheme}"
            assert dylib != standalone
            with (base / f"{NAME}.plist").open("rb") as handle:
                assert plistlib.load(handle) == {"Filter": {"Bundles": ["com.google.ios.youtube"]}}
            actual = {str(p.relative_to(temp)) for p in pathlib.Path(temp).rglob("*") if p.is_file()}
            expected = {str((pathlib.Path(prefix) / p)) for p in [
                f"Library/MobileSubstrate/DynamicLibraries/{NAME}.dylib",
                f"Library/MobileSubstrate/DynamicLibraries/{NAME}.plist",
                "usr/share/doc/com.ttlongdl.f4ckingshoppingyt/copyright",
            ]}
            assert actual == expected, (actual, expected)
        print(f"{scheme} package PASS")
if __name__ == "__main__":
    main()
