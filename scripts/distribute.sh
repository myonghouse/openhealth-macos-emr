#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${SIGN_ID:?Set SIGN_ID to your Developer ID signing identity}"
: "${NOTARY_PROFILE:?Set NOTARY_PROFILE to your notarytool keychain profile}"
swift test -j 2
bash scripts/package.sh
stage=$(mktemp -d "$PWD/dist/release.XXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/image"
app="$stage/image/OpenHealth EMR.app"
ditto -xk dist/OpenHealth-EMR-macOS.zip "$stage/image"
notarize() {
    xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json >"$stage/result.json" || {
        cat "$stage/result.json" >&2
        return 1
    }
    test "$(plutil -extract status raw "$stage/result.json")" = Accepted || { echo "Notarization rejected" >&2; exit 1; }
    echo "Accepted $(basename "$1")"
}
notarize dist/OpenHealth-EMR-macOS.zip
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=2 "$app"
ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/OpenHealth-EMR-macOS.zip"
mv "$stage/OpenHealth-EMR-macOS.zip" dist/
ln -s /Applications "$stage/image/Applications"
dmg="$stage/OpenHealth-EMR-macOS.dmg"
hdiutil create -quiet -volname 'OpenHealth EMR' -fs HFS+ -srcfolder "$stage/image" -format UDZO "$dmg"
codesign --sign "$SIGN_ID" --timestamp "$dmg"
notarize "$dmg"
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
mv "$dmg" dist/
(cd dist && shasum -a 256 OpenHealth-EMR-macOS.dmg OpenHealth-EMR-macOS.zip > SHA256SUMS)
