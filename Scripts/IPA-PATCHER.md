# Local IPA patcher (experimental)

The GitHub Action "Validate Local IPA Patcher" uses synthetic fixtures only.
The patcher runs locally on Mac with Python 3, without network, signing
credentials, external injectors, or upload of the input/output IPA.

## Audit and patch

Use your own authorized, already decrypted YouTube 21.51.1 IPA and the
standalone F4ckingShoppingYT dylib from the tested Build Shopping Blocker
artifact (verify its SHA256SUMS.txt first).

```sh
python3 Scripts/ipa_patcher.py audit ~/Downloads/com.google.ios.youtube_21.51.1_decrypted.ipa
python3 Scripts/ipa_patcher.py patch ~/Downloads/com.google.ios.youtube_21.51.1_decrypted.ipa \
  --dylib ~/Downloads/F4ckingShoppingYT-v0.1.0.dylib \
  --output ~/Downloads/YouTube-21.51.1-F4ckingShoppingYT-v0.1.0-unsigned.ipa
```

Run audit first. The patcher deliberately supports only thin ordinary arm64
Mach-O, explicit cryptid=0, exact bundle/version and sufficient verified zeroed
header space. It fails closed for other inputs; it never decrypts or resizes
the executable, overwrites the original, changes bundle IDs/extensions, or
signs anything. It adds one LC_LOAD_DYLIB and a copy of the supplied dylib
inside the main app's Frameworks. Existing code signatures are invalid after
patching: re-sign the whole output with Feather using your own certificate;
do not inject the dylib again. Provisioning, entitlements, extensions, and
application runtime compatibility are not verified by this tool.

The ZIP CRC and injected load command/dylib are checked before output is
made visible. A synthetic test suite checks the normal patch and rejection
paths, not iOS launch or real IPA compatibility. Keep the original IPA and
back up app data; do not upload either proprietary IPA to GitHub.
