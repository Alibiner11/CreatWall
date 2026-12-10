#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
# Keep the local Debug package separate from the free public Release package.
export CREATWALL_APP_PATH="$PWD/dist/Developer/CreatWall.app"
./scripts/package-test-app.sh --configuration debug "$@"
print -r -- "$CREATWALL_APP_PATH"
