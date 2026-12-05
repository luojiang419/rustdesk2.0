#!/bin/bash
# Builds the arm64 Android APK on macOS (release, signed with a local debug key; for testing).
# Toolchain lives in .tools/ (see 避坑指南/macOS交叉编译Android与bindgen头文件.md).
# Usage: bash res/installer/android/build-rustdesk2-android.sh
set -euo pipefail
cd "$(dirname "$0")/../../.."
T="$PWD/.tools"
FLUTTER_BIN="${FLUTTER_BIN:-$HOME/Developer/flutter-3.44.2/flutter/bin}"
export PATH="$HOME/.cargo/bin:$FLUTTER_BIN:$T/python/bin:$T/bin:$T/jdk-17/Contents/Home/bin:$PATH"
# Android libraries get their own vcpkg install root: a manifest install into the shared root
# removes packages of other triplets (it dropped ffmpeg:x64-osx and broke the macOS build).
VCPKG_TOOL="$T/vcpkg/vcpkg"
export VCPKG_ROOT="$T/vcpkg-android"
export VCPKG_INSTALLED_ROOT="$VCPKG_ROOT/installed"
export JAVA_HOME="$T/jdk-17/Contents/Home"
export ANDROID_HOME="$T/android-sdk" ANDROID_SDK_ROOT="$T/android-sdk"
export ANDROID_NDK_HOME="$T/android-sdk/ndk/28.2.13676358"
export ANDROID_NDK_ROOT="$ANDROID_NDK_HOME"
for need in "$JAVA_HOME/bin/java" "$ANDROID_NDK_HOME/source.properties" "$VCPKG_TOOL" "$FLUTTER_BIN/flutter"; do
  [ -e "$need" ] || { echo "Missing $need; install the Android toolchain into .tools/ first." >&2; exit 1; }
done
mkdir -p build_logs
if [ ! -d "$VCPKG_ROOT/installed/arm64-android/lib" ]; then
  echo "=== vcpkg deps (arm64-android) into $VCPKG_ROOT/installed"
  "$VCPKG_TOOL" install --triplet arm64-android --x-install-root="$VCPKG_ROOT/installed"
fi
step() { echo "=== $(date '+%F %T') $*"; }
step "rust lib (aarch64-linux-android)"
# bindgen must parse NDK headers: use the NDK's libclang and sysroot, not Xcode's.
NDK_LLVM="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/darwin-x86_64"
export LIBCLANG_PATH="$NDK_LLVM/lib"
export BINDGEN_EXTRA_CLANG_ARGS_aarch64_linux_android="--sysroot=$NDK_LLVM/sysroot"
# The macOS build may export SODIUM_LIB_DIR for an x86_64 libsodium; Android builds its own.
unset SODIUM_LIB_DIR
cargo ndk --platform 21 --target aarch64-linux-android build --locked --release --features flutter,hwcodec --lib
JNI=flutter/android/app/src/main/jniLibs/arm64-v8a
mkdir -p "$JNI"
cp target/aarch64-linux-android/release/liblibrustdesk.so "$JNI/librustdesk.so"
cp "$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/darwin-x86_64/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so" "$JNI/"
KS="$PWD/.tools/android-debug.keystore"
if [ ! -f "$KS" ]; then
  step "debug keystore"
  keytool -genkeypair -keystore "$KS" -storepass android -keypass android -alias androiddebugkey \
    -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=Android Debug,O=Android,C=US"
fi
printf 'storePassword=android\nkeyPassword=android\nkeyAlias=androiddebugkey\nstoreFile=%s\n' "$KS" > flutter/android/key.properties
step "flutter apk"
cd flutter
# The project pins plugin versions that still use Flutter's removed v1 Android embedding
# (fine for desktop builds). Override them for this Android build only, then put the
# shared lock file back so desktop builds are unaffected.
# Flutter's migrator also rewrites two tracked Gradle files on every build; keep them as committed.
B=../build_logs/android-restore
mkdir -p "$B"
cp pubspec.lock "$B/"
git show HEAD:flutter/android/app/build.gradle > "$B/build.gradle"
git show HEAD:flutter/android/gradle.properties > "$B/gradle.properties"
restore_files() {
  cp "$B/pubspec.lock" pubspec.lock
  cp "$B/build.gradle" android/app/build.gradle
  cp "$B/gradle.properties" android/gradle.properties
  rm -f pubspec_overrides.yaml
}
trap restore_files EXIT
# uni_links (git) only lacks the v1 `registerWith`; its v2 registration is intact.
P=../build_logs/android-patches/uni_links
rm -rf "$P"; mkdir -p "$(dirname "$P")"
cp -R "$HOME/.pub-cache/git/uni_links-f416118d843a7e9ed117c7bb7bdc2deda5a9e86f/uni_links" "$P"
python3 - "$P/android/src/main/java/name/avioli/unilinks/UniLinksPlugin.java" <<'PY'
import re, sys
p = sys.argv[1]
s = open(p).read()
s2 = re.sub(r"\n    /\*\* Plugin registration\. \*/\n    public static void registerWith\(.*?\n    }\n", "\n", s, flags=re.S)
assert s2 != s, "registerWith not found"
open(p, "w").write(s2)
PY
cat > pubspec_overrides.yaml <<'YAML'
dependency_overrides:
  intl: ^0.19.0
  flutter_plugin_android_lifecycle: 2.0.34
  file_picker: 8.0.7
  sqflite: 2.3.3+2
  uni_links:
    path: ../build_logs/android-patches/uni_links
YAML
flutter pub get
flutter build apk --release --target-platform android-arm64 --split-per-abi
ls -l build/app/outputs/flutter-apk/
step "DONE"
