#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
# A clean archive uses Xcode's Release settings, both Mac architectures and AppIcon.
archive_path="$PWD/dist/CreatWall-0.1.0.xcarchive"
xcodebuild -project CreatWall.xcodeproj -scheme CreatWall -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "$archive_path" clean archive "$@"
xcodebuild -exportArchive -archivePath "$archive_path" \
  -exportOptionsPlist Resources/ExportOptions.plist -exportPath "$PWD/dist/Release"
codesign --verify --deep --strict "$PWD/dist/Release/CreatWall.app"
print -r -- "$PWD/dist/Release/CreatWall.app"
print -r -- 'Complete Apple notarization in Xcode Organizer before public distribution.'
