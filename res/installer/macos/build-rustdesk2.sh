#!/usr/bin/env bash

set -euo pipefail

repo_root=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$repo_root"

case "${1:-}" in
  "")
    build_args=(--flutter --hwcodec --unix-file-copy-paste)
    if [[ "$(uname -m)" == "arm64" ]]; then
      build_args+=(--screencapturekit)
    fi
    python3 build.py "${build_args[@]}"
    ;;
  --skip-client-build) ;;
  *) printf '用法：bash %s [--skip-client-build]\n' "$0" >&2; exit 2 ;;
esac

version=$(python3 -c 'import build; print(build.get_version())')
arch=$(uname -m)
mkdir -p "$repo_root/build"
stage=$(mktemp -d "$repo_root/build/macos-installer.XXXXXX")
app="$stage/RUSTDESK2.0.app"
source_app="$repo_root/flutter/build/macos/Build/Products/Release/RustDesk.app"
dist="$repo_root/dist"
package="RUSTDESK2.0-$version-macos-$arch"

ditto "$source_app" "$app"
mv "$app/Contents/MacOS/RustDesk" "$app/Contents/MacOS/RUSTDESK2.0"
python3 - "$app/Contents/Info.plist" <<'PY'
import plistlib
import sys
from pathlib import Path

path = Path(sys.argv[1])
with path.open("rb") as stream:
    info = plistlib.load(stream)
info["CFBundleName"] = "RUSTDESK2.0"
info["CFBundleDisplayName"] = "RUSTDESK2.0"
info["CFBundleExecutable"] = "RUSTDESK2.0"
info["CFBundleIdentifier"] = "com.rustdesk2.app"
for entry in info["CFBundleURLTypes"]:
    entry["CFBundleURLName"] = "com.rustdesk2.app"
    entry["CFBundleURLSchemes"] = ["rustdesk2.0"]
with path.open("wb") as stream:
    plistlib.dump(info, stream)
PY

# macOS ties Accessibility and Screen Recording grants to the signature. An ad-hoc
# signature changes with every build and silently voids them, so prefer the stable
# local identity in .tools/codesign (see 避坑指南/macOS开发签名与HardenedRuntime.md).
codesign_identity=${MACOS_CODESIGN_IDENTITY:-}
local_signing="$repo_root/.tools/codesign"
if [[ -z "$codesign_identity" && -f "$local_signing/identity" ]]; then
  codesign_identity=$(<"$local_signing/identity")
  export MACOS_CODESIGN_KEYCHAIN="$HOME/Library/Keychains/rustdesk2-codesign.keychain-db"
  export MACOS_CODESIGN_RUNTIME=0
  security unlock-keychain -p "$(<"$local_signing/keychain-password")" "$MACOS_CODESIGN_KEYCHAIN"
fi
bash .github/scripts/sign-macos-app.sh \
  "$app" "${codesign_identity:--}" \
  flutter/macos/Runner/Release.entitlements

mkdir -p "$dist"
ditto -c -k --keepParent "$app" "$dist/$package.zip"
hdiutil create -ov -volname RUSTDESK2.0 -srcfolder "$stage" \
  -format UDZO "$dist/$package.dmg"
(
  cd "$dist"
  shasum -a 256 "$package.dmg" "$package.zip" > "$package-sha256.txt"
)
printf '应用：%s\n安装包：%s\n' "$app" "$dist/$package.dmg"
