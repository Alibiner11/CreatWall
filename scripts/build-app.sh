#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
# Every deliverable entry point needs the same certificate-based identity.
# A valid ad-hoc signature still breaks existing macOS privacy authorizations.
identity="${CREATWALL_SIGN_IDENTITY:-$(/usr/bin/security find-identity -v -p codesigning | /usr/bin/awk '/"Developer ID Application:/ { print $2; exit }')}"
if [[ -z "$identity" || "$identity" == "-" ]]; then
  print -u2 -- "应用包需要固定签名证书。请设置 CREATWALL_SIGN_IDENTITY 为本机有效的签名证书标识。"
  exit 1
fi
swift build "$@"
binary_dir="$(swift build "$@" --show-bin-path)"
swift build --package-path ThirdParty/WinMux "$@" --product creatwall-windows
cli_dir="$(swift build --package-path ThirdParty/WinMux "$@" --show-bin-path)"
app_path="${CREATWALL_APP_PATH:-$PWD/dist/CreatWall.app}"
mkdir -p "$app_path/Contents/MacOS" "$app_path/Contents/Resources"
cp "$binary_dir/CreatWall" "$app_path/Contents/MacOS/CreatWall"
cp "$cli_dir/creatwall-windows" "$app_path/Contents/MacOS/creatwall-windows"
codesign --force --sign "$identity" --timestamp=none "$app_path/Contents/MacOS/creatwall-windows"
for resource_bundle in "$binary_dir"/*.bundle(N); do
  cp -R "$resource_bundle" "$app_path/Contents/Resources/"
done
cp -R Sources/CreatWall/Resources/*.lproj "$app_path/Contents/Resources/"
cp Resources/Info.plist "$app_path/Contents/Info.plist"
icon_dir="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$icon_dir"
cp Resources/Assets.xcassets/AppIcon.appiconset/*.png "$icon_dir/"
iconutil -c icns "$icon_dir" -o "$app_path/Contents/Resources/AppIcon.icns"
/usr/libexec/PlistBuddy -c 'Add :CFBundleIconFile string AppIcon' "$app_path/Contents/Info.plist"
rm -r "${icon_dir:h}"
codesign --force --sign "$identity" --timestamp=none --entitlements Resources/CreatWall.entitlements "$app_path"
codesign --verify --deep --strict "$app_path"
print -r -- "$app_path"
