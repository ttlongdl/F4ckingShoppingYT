# Changelog

## 0.1.1 (experimental)
- Standalone IPA dylib only: app-scoped Keychain compatibility for Google SSO; verifies a disposable non-secret probe and falls back to upstream behavior if unavailable.
- Shopping hooks and jailbreak binaries' source paths unchanged; separate build and isolation checks for IPA vs DEBs.
- No account data, App Group redirection, identity spoofing, audio or playback changes. Runtime verification pending.

## 0.1.0 (experimental)
- Initial Shopping-only Objective-C runtime hooks.
- Rootless and experimental roothide DEB packaging, standalone arm64 dylib.
- ABI checks, bounded startup retries, scoped player view changes, and artifact validation.
- Runtime device tests pending; no YouTube IPA distributed.
