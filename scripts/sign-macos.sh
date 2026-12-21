#!/bin/bash
# Repackage a verified universal DMG. Only "release" submits software to Apple.
set -euo pipefail
if [[ $# != 3 || ! $1 =~ ^(check|release)$ ]]; then
  echo 'Usage: bash scripts/sign-macos.sh check|release INPUT.dmg SHA256' >&2
  exit 2
fi
mode=$1
source_image=$2
expected=$3
[[ $expected =~ ^[0-9a-f]{64}$ ]] || exit 2
actual=$(shasum -a 256 "$source_image")
if [[ ${actual%% *} != "$expected" ]]; then echo 'Unexpected input digest' >&2; exit 1; fi

if [[ $mode == release ]]; then
  : "${MAC_IDENTITY:?Set the Developer ID Application certificate fingerprint}"
  : "${NOTARY_PROFILE:?Set the notarytool Keychain profile}"
  [[ $MAC_IDENTITY =~ ^[A-F0-9]{40}$ ]] || exit 2
  if ! security find-identity -v -p codesigning | grep -Fq "$MAC_IDENTITY \"Developer ID Application:"; then
    echo 'No matching Developer ID Application identity' >&2
    exit 1
  fi
  xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null
  signing=(--sign "$MAC_IDENTITY" --timestamp)
else
  signing=(--sign - --timestamp=none)
fi

mkdir -p dist
work=$(mktemp -d "$PWD/dist/mac.XXXXXXXX")
mount="$work/mount"
stage="$work/stage"
app="$stage/LightDesk.app"
mkdir "$stage" "$mount"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mount" "$source_image"
trap 'hdiutil detach -quiet "$mount"' EXIT
codesign --verify --all-architectures --strict "$mount/LightDesk.app"
cp -R "$mount"/{LightDesk.app,LICENSE,NOTICE,Notices} "$stage/"
ln -s /Applications "$stage/Applications"
hdiutil detach -quiet "$mount"
trap - EXIT
python3 - "$app" <<'PY'
from pathlib import Path
import sys
sys.path.insert(0, 'scripts')
import package
package.APP = Path(sys.argv[1])
package.check_app()
PY
lipo "$app/Contents/MacOS/LightDesk" -verify_arch arm64 x86_64
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 2
codesign --force --options runtime "${signing[@]}" "$app"
codesign --verify --all-architectures --strict --verbose=2 "$app"
if [[ $mode == check ]]; then
  "$app/Contents/MacOS/LightDesk" --native-probe 1280 60 h264
  echo 'Local hardened runtime check only. No submission to Apple.'
  exit 0
fi

notarize() {
  local file=$1 receipt=$2
  xcrun notarytool submit "$file" --keychain-profile "$NOTARY_PROFILE" \
    --wait --no-progress --output-format plist > "$receipt"
  plutil -extract status raw "$receipt" | grep -Fx Accepted
}
ditto -c -k --norsrc --keepParent "$app" "$work/App.zip"
notarize "$work/App.zip" "$work/app-receipt.plist"
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute -vv "$app"

image="$work/LightDesk-$version-macOS-universal.dmg"
hdiutil create -volname LightDesk -srcfolder "$stage" -fs HFS+ -format UDZO "$image"
codesign "${signing[@]}" "$image"
notarize "$image" "$work/dmg-receipt.plist"
xcrun stapler staple "$image"
xcrun stapler validate "$image"
codesign --verify --strict "$image"
hdiutil verify -quiet "$image"
spctl --assess --type open --context context:primary-signature -vv "$image"
shasum -a 256 "$image"
