#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${THEOS:?Set THEOS to your Theos installation}"
name=F4ckingShoppingYT
version=$(awk '/^Version:/ {print $2; exit}' control)
mkdir -p dist packages
for scheme in rootless roothide; do
  rm -f packages/com.ttlongdl.f4ckingshoppingyt_*.deb
  make clean
  args=(THEOS_PACKAGE_SCHEME=rootless FINALPACKAGE=1 IPA_LOGIN=0)
  if [[ "$scheme" == roothide ]]; then
    # No loader dependencies; rootless-compatible linking but jbroot-relative layout.
    args+=(THEOS_PACKAGE_ARCH=iphoneos-arm64e THEOS_PACKAGE_INSTALL_PREFIX=)
  fi
  make -j2 package "${args[@]}"
  shopt -s nullglob
  debs=(packages/com.ttlongdl.f4ckingshoppingyt_*.deb)
  [[ ${#debs[@]} -eq 1 ]] || { echo "Expected exactly one package for $scheme"; exit 1; }
  cp "${debs[0]}" "dist/$name-v$version-$scheme.deb"
done
# Compile a distinct IPA-only variant; the temporary package is never published.
rm -f packages/com.ttlongdl.f4ckingshoppingyt_*.deb
make clean
make -j2 package THEOS_PACKAGE_SCHEME=rootless FINALPACKAGE=1 IPA_LOGIN=1
ipa_debs=(packages/com.ttlongdl.f4ckingshoppingyt_*.deb)
[[ ${#ipa_debs[@]} -eq 1 ]] || { echo "Expected exactly one temporary IPA package"; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
dpkg-deb -x "${ipa_debs[0]}" "$tmp"
rm -f "${ipa_debs[0]}"
cp "$tmp/var/jb/Library/MobileSubstrate/DynamicLibraries/$name.dylib" "dist/$name-v$version.dylib"
cp LICENSE THIRD_PARTY_NOTICES.md dist/
python3 Scripts/verify_artifacts.py
(cd dist && sha256sum *.deb *.dylib > SHA256SUMS.txt)
