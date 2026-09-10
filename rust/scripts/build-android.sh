#!/usr/bin/env bash
# Cross-compile libbaka_ffi.so for both Android ABIs and copy into jniLibs.
#
# cc-rs looks up toolchain env vars in dash form (CC_aarch64-linux-android),
# which bash cannot export as variables -- hence the `env` prefix below.
# NDK path and API level live here; flutter build apk packages the results.
set -euo pipefail

NDK="${ANDROID_NDK_HOME:-D:/Android/SDK/ndk/29.0.14206865}"
API=24
TC="$NDK/toolchains/llvm/prebuilt/windows-x86_64/bin"

cd "$(dirname "$0")/.."

env \
  "ANDROID_NDK_HOME=$NDK" \
  "PATH=$TC:$PATH" \
  "CC_aarch64-linux-android=$TC/aarch64-linux-android${API}-clang.cmd" \
  "AR_aarch64-linux-android=$TC/llvm-ar.exe" \
  "CC_x86_64-linux-android=$TC/x86_64-linux-android${API}-clang.cmd" \
  "AR_x86_64-linux-android=$TC/llvm-ar.exe" \
  cargo build -p baka-ffi --release --target aarch64-linux-android --target x86_64-linux-android

jni=../android/app/src/main/jniLibs
mkdir -p "$jni/arm64-v8a" "$jni/x86_64"
cp target/aarch64-linux-android/release/libbaka_ffi.so "$jni/arm64-v8a/"
cp target/x86_64-linux-android/release/libbaka_ffi.so "$jni/x86_64/"
echo "jniLibs updated"
