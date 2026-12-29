# F4ckingShoppingYT

**I paid for Premium, not Shopping.**

An independent iOS tweak focused on the YouTube player Shopping overlay ("View products" / "Xem sản phẩm"). No network, Premium entitlement, ordinary video ads, playback or audio modifications. The standalone IPA variant has experimental app-scoped Keychain compatibility for session persistence. Not affiliated with Google or YouTube.

## v0.1.2 — experimental

IPA-only revision: prefers the running signature's application identifier over the inferred default group and verifies a disposable non-secret write/read/delete probe. Wildcard and shared groups are rejected, and no Google credentials are inspected or exported. If Feather grants only a wildcard/shared group, configure a profile-authorized, app-specific Keychain group in the signer; this tweak cannot grant missing entitlements. v0.1.1 reproduced -34018 on iOS 27.3; v0.1.2 runtime testing is pending. Filter logs by `F4ckingShoppingYT_IPA_KEYCHAIN_V2`.

## Shopping functionality (unchanged since v0.1.0)

- Product-in-video renderer filtering and shopping-only timely shelf insertion/update.
- Shopping-only shelf state, height and frame handling; non-shopping shelves are forwarded.
- Scoped player UI fallback for shopping identifiers and exact localized labels.
- Shopping engagement panel prevention. No Settings screen, no background service.
- No Substrate/ElleKit linkage in the dylib itself (jailbreak packages need an installed tweak loader).

Targets iOS 15+ arm64; hook names audited against YTKACE v1.3.2 / YouTube 21.51.1, Shopping functionality reported working on iPhone 15 JB and signed IPA; v0.1.1 login module ran but failed its app-scoped Keychain probe; v0.1.2 is pending device testing. Private YouTube selectors may change. A missing or incompatible selector is skipped; a semantic change may still cause a crash or missed overlay.

## Build

GitHub Actions: open the latest successful **Build Shopping Blocker** run and download the F4ckingShoppingYT artifact. It contains:

- F4ckingShoppingYT-v0.1.2-rootless.deb (Dopamine rootless)
- F4ckingShoppingYT-v0.1.2-roothide.deb (experimental, jbroot layout)
- F4ckingShoppingYT-v0.1.2.dylib (standalone arm64 for sideload, includes experimental Keychain compatibility)
- SHA256SUMS.txt, LICENSE and third-party notices

Local build on a Linux Theos setup with iOS SDK, ldid, dpkg-deb and Python 3: `THEOS="$HOME/theos" bash Scripts/build.sh`. Finite command; terminates or reports failure. CI uses the same toolchain setup pattern as the maintainer's Facebook-Plus build; Theos and the SDK release are not fully commit/checksum pinned.

## Install and test

1. First reproduce the exact Shopping banner in an unmodified YouTube app on iPhone 15 JB. Record app version and video.
2. Install only the rootless DEB, relaunch YouTube and test the same video. Uninstall the tweak if a regression appears.
3. Verify normal portrait/landscape controls, captions, live chat, non-shopping timely shelves, PiP, background audio, AirPlay and Premium status.
4. After that, test **the dylib only** in Feather on a compatible, lawfully obtained YouTube IPA. Inject into the app, not extensions, and sign using your own certificate. The Shopping module uses the main app executable name as a fallback for a re-signed clone; the Keychain module requires the original bundle ID and the embedded Frameworks path.
5. Test Google sign-in and actual Premium subscription again. Sideloaded app entitlements, provisioning, bundle ID and keychain can independently affect these features. Never share your certificate or private key.

No YouTube IPA is publicly distributed by CI. For personal use, run **Build YouTube IPA (latest tweak)** with your authorized decrypted IPA direct link. No manually supplied SHA-256 is required; the downloaded digest is logged for diagnosis only. The workflow retains ShareExtension only and attaches the unsigned IPA to an unpublished draft release, without a password or archive. Download from Releases or the run summary, sign with Feather, and never publish the draft. See [IPA patcher documentation](Scripts/IPA-PATCHER.md). No guarantee that a particular version of iOS or Feather permits a re-signed app to launch. Do not install over an existing app with important local data without considering backup.

## License

MIT. Shopping hook targets and ideas adapted from YTKACE v1.3.2. See THIRD_PARTY_NOTICES.md.
