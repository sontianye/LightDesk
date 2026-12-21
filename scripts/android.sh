#!/bin/bash
# Standalone ARM64 preview. SDK paths point to one platform and one build-tools release.
set -eu
bt=${ANDROID_BUILD_TOOLS:?}
sdk=${ANDROID_PLATFORM:?}/android.jar
tool=${ANDROID_NDK:?}/toolchains/llvm/prebuilt/${NDK_HOST:-darwin-x86_64}/bin
export CC_aarch64_linux_android="$tool/aarch64-linux-android26-clang"
export AR_aarch64_linux_android="$tool/llvm-ar"
cargo build --locked --lib --target aarch64-linux-android --release
out=target/android
mkdir -p "$out"/{classes,lib/arm64-v8a} dist
"$CC_aarch64_linux_android" -Oz -shared -fPIC -Wall -Werror -Wl,-z,max-page-size=16384 -Wl,--gc-sections,--exclude-libs,ALL,-s,-z,defs -Inative/apple native/android/bridge.c target/aarch64-linux-android/release/liblightdesk_mobile.a -llog -ldl -lm -o "$out/lib/arm64-v8a/liblightdesk.so"
javac --release 11 -cp "$sdk" -d "$out/classes" native/android/*.java
"$bt/d8" --lib "$sdk" --min-api 26 --release --output "$out" "$out"/classes/local/lightdesk/viewer/*.class
"$bt/aapt2" link -I "$sdk" --manifest native/android/AndroidManifest.xml -o "$out/base.apk"
(cd "$out" && zip -q base.apk classes.dex lib/arm64-v8a/liblightdesk.so)
"$bt/zipalign" -f -P 16 4 "$out/base.apk" "$out/app.apk"
if [[ ! -e "$out/preview.p12" ]];then
    (umask 077
    keytool -genkeypair -keystore "$out/preview.p12" -alias preview -storepass android -keypass android -dname 'CN=LightDesk local test' -keyalg RSA -keysize 2048 -validity 500)
fi
apk=dist/LightDesk-Android-arm64.apk
"$bt/apksigner" sign --ks "$out/preview.p12" --ks-pass pass:android --v4-signing-enabled false --out "$apk" "$out/app.apk"
"$bt/apksigner" verify --verbose "$apk"
"$bt/zipalign" -c -P 16 4 "$apk"
