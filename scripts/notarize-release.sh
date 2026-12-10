#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
profile="${CREATWALL_NOTARY_PROFILE:-CreatWall}"
app_path="$PWD/dist/Release/CreatWall.app"
submission_path="$PWD/dist/CreatWall-0.1.0-notary-upload.zip"
codesign --verify --deep --strict "$app_path"
# The standard S3 endpoint avoids Transfer Acceleration connectivity failures.
ditto -c -k --sequesterRsrc --keepParent "$app_path" "$submission_path"
xcrun notarytool submit "$submission_path" --keychain-profile "$profile" \
  --no-s3-acceleration --wait
xcrun stapler staple "$app_path"
xcrun stapler validate "$app_path"
codesign --verify --deep --strict "$app_path"
spctl --assess --type execute --verbose=2 "$app_path"
ditto -c -k --sequesterRsrc --keepParent "$app_path" "$PWD/dist/CreatWall-0.1.0.zip"
print -r -- "$PWD/dist/CreatWall-0.1.0.zip"
