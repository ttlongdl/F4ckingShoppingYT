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
  --dylib ~/Downloads/F4ckingShoppingYT-v0.1.2.dylib \
  --output ~/Downloads/YouTube-21.51.1-F4ckingShoppingYT-v0.1.2-unsigned.ipa
```

Run audit first. The patcher deliberately supports only thin ordinary arm64
Mach-O, explicit cryptid=0, exact bundle/version and sufficient verified zeroed
header space. It fails closed for other inputs; it never decrypts or resizes
the executable, overwrites the original, changes bundle IDs, or signs anything. By default it
preserves extensions; pass `--share-only` to retain only `ShareExtension.appex`
(expected bundle ID `com.google.ios.youtube.ExternalShareExtension`) under
`PlugIns`. The direct-link workflow always uses this option and refuses to
export if the expected extension is missing or any other extension remains. It adds one LC_LOAD_DYLIB and a copy of the supplied dylib
inside the main app's Frameworks. Existing code signatures are invalid after
patching: re-sign the whole output with Feather using your own certificate;
do not inject the dylib again. The IPA-only dylib includes experimental app-scoped Keychain compatibility; the jailbreak DEBs do not. Use your original bundle ID. Provisioning, entitlements, extensions, and
application runtime compatibility are not verified by this tool.

The ZIP CRC and injected load command/dylib are checked before output is
made visible. A synthetic test suite checks the normal patch and rejection
paths, not iOS launch or real IPA compatibility. Keep the original IPA and
back up app data; never publish either proprietary IPA.

## Optional direct-link workflow

Run `Build YouTube IPA (latest tweak)` manually on main. Paste an HTTPS direct link to an authorized IPA, or leave the URL field blank to use the private repository secret `YOUTUBE_IPA_URL`. A workflow input may be visible to people who can inspect the run; the secret is preferred for private links. No manually supplied input SHA-256 is required. The downloaded IPA digest is logged for diagnosis only; it is not compared against a trusted expected digest. Use only your own authorized direct link and review the local audit. The patcher still validates the target bundle, version, decrypted main Mach-O and output ZIP. The job calls the repository's own `Build Shopping Blocker` workflow and injects the separately built IPA-only standalone dylib of that same run, using the version from `control`. No manual run ID is needed. Intents, notification content/service and WidgetKit extensions are removed from the patched IPA; ShareExtension is retained unmodified. Their associated system integrations may be unavailable. The unsigned `.ipa` is attached directly to an unpublished draft release (accessible to repository users with push access), not a public Actions artifact. No password, archive extraction, or additional secret is needed. Open the run summary or the repository Releases page, download the IPA and sign using Feather. Never publish the draft; delete it after downloading if no longer needed. Cloud Actions processes the IPA in plaintext temporarily; for no cloud exposure use the local patcher instead.
