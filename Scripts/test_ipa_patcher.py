"""Synthetic fixtures only; no third-party app or real executable."""
import contextlib
import io
import pathlib
import plistlib
import struct
import tempfile
import unittest
import zipfile

from ipa_patcher import audit, inject, macho, patch, BUNDLE, VERSION, NAME, LOAD


def string_command(cmd, name):
    raw = name.encode() + b"\0"
    length = (24 + len(raw) + 7) & ~7
    return (struct.pack("<6I", cmd, length, 24, 0, 0, 0) + raw).ljust(length, b"\0")


def binary(filetype=2, cryptid=0, slack=True):
    section = struct.pack("<16s16s2Q8I", b"__text", b"__TEXT", 0x100000200, 16,
                          512, 2, 0, 0, 0, 0, 0, 0)
    commands = [
        struct.pack("<2I16s4Q4I", 0x19, 152, b"__TEXT", 0x100000000,
                    1024, 0, 1024, 5, 5, 1, 0) + section
    ]
    if filetype == 2:
        commands.append(struct.pack("<6I", 0x2c, 24, 512, 16, cryptid, 0))
    else:
        commands.extend([
            string_command(0xd, "@rpath/" + NAME),
            string_command(0xc, "/usr/lib/libSystem.B.dylib")
        ])
    raw = b"".join(commands)
    hdr = struct.pack("<8I", 0xfeedfacf, 0x0100000c, 0, filetype, len(commands), len(raw), 0, 0)
    data = bytearray((hdr + raw).ljust(1024, b"\0"))
    data[512:528] = b"X" * 16
    if not slack:
        data[32 + len(raw)] = 1
    return bytes(data)


class Tests(unittest.TestCase):
    def test_injection_changes_only_header(self):
        original = binary()
        modified = inject(original)
        self.assertEqual(len(original), len(modified))
        self.assertEqual(macho(modified)["dependencies"], [LOAD])
        self.assertEqual(original[512:], modified[512:])
        with self.assertRaises(ValueError):
            inject(modified)

    def test_reject_unsupported(self):
        for data in (b"bad", binary(cryptid=1), binary(slack=False)):
            with self.assertRaises(ValueError):
                inject(data)

    def test_share_only(self):
        with tempfile.TemporaryDirectory() as temp:
            p = pathlib.Path(temp)
            original, dylib = p/"original.ipa", p/"tweak.dylib"
            root = "Payload/YouTube.app/"
            share = root+"PlugIns/ShareExtension.appex/"
            others = ["IntentsExtension", "NotificationContentExtension",
                      "NotificationServiceExtension", "WidgetKitExtension", "OtherExtension"]
            with zipfile.ZipFile(original, "w") as z:
                z.writestr(root+"Info.plist", plistlib.dumps(dict(CFBundleIdentifier=BUNDLE, CFBundleExecutable="YouTube", CFBundleShortVersionString=VERSION)))
                z.writestr(root+"YouTube", binary())
                z.writestr(share+"Info.plist", plistlib.dumps(dict(CFBundleIdentifier=BUNDLE+".ExternalShareExtension")))
                z.writestr(share+"ShareExtension", b"unchanged share binary")
                z.writestr(share+"Resources/asset", b"unchanged share resource")
                for name in others:
                    path = root+"PlugIns/"+name+".appex/"
                    z.writestr(path, b"")
                    z.writestr(path+"nested/resource", b"remove")
                    if name != "OtherExtension":
                        z.writestr(path+"Info.plist", plistlib.dumps(dict(CFBundleIdentifier=BUNDLE+"."+name)))
                z.writestr(root+"PlugIns/other.txt", b"keep")
            dylib.write_bytes(binary(6))
            pristine = original.read_bytes()
            out = p/"share-only.ipa"
            with contextlib.redirect_stdout(io.StringIO()):
                patch(original, dylib, out, share_only=True)
            self.assertEqual(original.read_bytes(), pristine)
            self.assertEqual([x["bundle_id"] for x in audit(out)["extensions"]], [BUNDLE+".ExternalShareExtension"])
            with zipfile.ZipFile(out) as z:
                self.assertEqual(z.read(share+"ShareExtension"), b"unchanged share binary")
                self.assertEqual(z.read(share+"Resources/asset"), b"unchanged share resource")
                self.assertEqual(z.read(root+"PlugIns/other.txt"), b"keep")
                self.assertFalse(any(root+"PlugIns/"+name+".appex" in n for n in z.namelist() for name in others))

    def test_missing_share_rejected(self):
        with tempfile.TemporaryDirectory() as temp:
            p = pathlib.Path(temp)
            original, dylib, out = p/"original.ipa", p/"tweak.dylib", p/"output.ipa"
            root = "Payload/YouTube.app/"
            with zipfile.ZipFile(original, "w") as z:
                z.writestr(root+"Info.plist", plistlib.dumps(dict(CFBundleIdentifier=BUNDLE, CFBundleExecutable="YouTube", CFBundleShortVersionString=VERSION)))
                z.writestr(root+"YouTube", binary())
            dylib.write_bytes(binary(6))
            with self.assertRaisesRegex(ValueError, "ShareExtension"):
                patch(original, dylib, out, share_only=True)
            self.assertFalse(out.exists())

    def test_package_and_audit(self):
        with tempfile.TemporaryDirectory() as temp:
            p = pathlib.Path(temp)
            original, dylib, output = p/"original.ipa", p/"tweak.dylib", p/"patched.ipa"
            root = "Payload/YouTube.app/"
            with zipfile.ZipFile(original, "w") as z:
                z.writestr(root+"Info.plist", plistlib.dumps(dict(CFBundleIdentifier=BUNDLE, CFBundleExecutable="YouTube", CFBundleShortVersionString=VERSION)))
                z.writestr(root+"YouTube", binary())
                z.writestr(root+"PlugIns/Foo.appex/Info.plist", plistlib.dumps(dict(CFBundleIdentifier=BUNDLE+".Foo")))
                z.writestr(root+"resources/example", b"unmodified")
            dylib.write_bytes(binary(6))
            pristine = original.read_bytes()
            self.assertFalse(audit(original)["injected_dylib"])
            with contextlib.redirect_stdout(io.StringIO()):
                patch(original, dylib, output)
            self.assertEqual(original.read_bytes(), pristine)
            result = audit(output)
            self.assertTrue(result["injected_dylib"])
            self.assertEqual([e["bundle_id"] for e in result["extensions"]], [BUNDLE+".Foo"])
            self.assertEqual(result["mach_o"]["dependencies"], [LOAD])
            with zipfile.ZipFile(output) as z:
                self.assertEqual(z.read(root+"resources/example"), b"unmodified")
                self.assertEqual(z.read(root+"Frameworks/"+NAME), dylib.read_bytes())
            with self.assertRaises(ValueError):
                patch(original, dylib, output)


if __name__ == "__main__":
    unittest.main()
