#!/bin/bash
# Run from the repository root. CI builds the archive without signing or uploading.
set -euo pipefail
mode=${1:-check}
case "$mode" in
  check) signing=(CODE_SIGNING_ALLOWED=NO) ;;
  upload)
    : "${APPLE_TEAM_ID:?Select an Apple Developer Program team}"
    : "${IOS_BUNDLE_ID:?Use the registered bundle ID in App Store Connect}"
    : "${IOS_BUILD_NUMBER:?Choose an unused build number}"
    [[ $APPLE_TEAM_ID =~ ^[A-Z0-9]{10}$ && $IOS_BUILD_NUMBER =~ ^[1-9][0-9]*$ ]] || exit 2
    [[ $IOS_BUNDLE_ID =~ ^[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)+$ ]] || exit 2
    auth=(-allowProvisioningUpdates)
    if [[ -n ${ASC_KEY_PATH:-} ]]; then
      auth+=(-authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "${ASC_KEY_ID:?}"
             -authenticationKeyIssuerID "${ASC_ISSUER_ID:?}")
    fi
    signing=("${auth[@]}" "DEVELOPMENT_TEAM=$APPLE_TEAM_ID"
             "PRODUCT_BUNDLE_IDENTIFIER=$IOS_BUNDLE_ID" "CURRENT_PROJECT_VERSION=$IOS_BUILD_NUMBER")
    ;;
  *) echo 'Usage: bash scripts/testflight.sh [check|upload]' >&2; exit 2 ;;
esac

sdk=$(xcrun --sdk iphoneos --show-sdk-version)
if (( ${sdk%%.*} < 26 )); then
  echo "Select Xcode 26+ with the iOS 26+ platform (found iOS $sdk)" >&2
  exit 1
fi
xcodebuild -version
export RUSTFLAGS="${RUSTFLAGS:-} --remap-path-prefix=$HOME=/builder"
IPHONEOS_DEPLOYMENT_TARGET=17.0 cargo build --locked --release --lib --target aarch64-apple-ios
mkdir -p dist
work=$(mktemp -d "$PWD/dist/ios.XXXXXXXX")
archive="$work/LightDesk.xcarchive"
xcodebuild -quiet -project native/ios/LightDesk.xcodeproj -scheme LightDesk \
  -configuration Release -destination 'generic/platform=iOS' -archivePath "$archive" \
  "${signing[@]}" archive

app="$archive/Products/Applications/LightDesk.app"
plutil -lint "$app/Info.plist" "$app/PrivacyInfo.xcprivacy"
test -s "$app/Assets.car"
lipo "$app/LightDesk" -verify_arch arm64
plutil -extract CFBundleIcons.CFBundlePrimaryIcon.CFBundleIconName raw "$app/Info.plist" | grep -Fx AppIcon
test "$(plutil -extract DTSDKName raw "$app/Info.plist")" = "iphoneos$sdk"
test "$(plutil -extract MinimumOSVersion raw "$app/Info.plist")" = 17.0
echo "Checked $archive (iOS $sdk)"
if [[ $mode == check ]]; then exit 0; fi

codesign --verify --strict "$app"
test "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" = "$IOS_BUNDLE_ID"
test "$(plutil -extract CFBundleVersion raw "$app/Info.plist")" = "$IOS_BUILD_NUMBER"
options="$work/ExportOptions.plist"
plutil -create xml1 "$options"
plutil -insert method -string app-store-connect "$options"
plutil -insert destination -string upload "$options"
plutil -insert teamID -string "$APPLE_TEAM_ID" "$options"
plutil -insert signingStyle -string automatic "$options"
plutil -insert manageAppVersionAndBuildNumber -bool NO "$options"
xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$options" \
  -exportPath "$work/export" "${auth[@]}"
