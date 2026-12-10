#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
# A certificate-based designated requirement survives rebuilds; ad-hoc cdhash does not.
identity="${CREATWALL_SIGN_IDENTITY:-$(/usr/bin/security find-identity -v -p codesigning | /usr/bin/awk '/"Developer ID Application:/ { print $2; exit }')}"
if [[ -z "$identity" || "$identity" == "-" ]]; then
  print -u2 -- "测试包需要固定签名证书。请设置 CREATWALL_SIGN_IDENTITY 为本机有效的签名证书标识。"
  exit 1
fi
# Changes to opaque SwiftUI view types in the embedded package can leave mixed
# incremental artifacts. A distributable test app must use a clean dependency build.
swift package "$@" clean
CREATWALL_SIGN_IDENTITY="$identity" ./scripts/build-app.sh "$@"
app_path="${CREATWALL_APP_PATH:-$PWD/dist/CreatWall.app}"
archive="$PWD/dist/CreatWall-test-$(git rev-parse --short HEAD)-$(date +%Y%m%d-%H%M%S).zip"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$app_path" "$archive"
/usr/bin/codesign --verify --strict "$app_path"
print -r -- "$archive"
