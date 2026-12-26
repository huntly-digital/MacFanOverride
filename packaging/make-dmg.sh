#!/bin/bash
# Packs the signed app into the disk image people download: make-dmg.sh <MacFanOverride.app> <out.dmg>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
stage=$(mktemp -d)
trap 'rm -rf "${stage:?}"' EXIT
ditto "$1" "$stage/MacFanOverride.app"
ln -s /Applications "$stage/Applications"
mkdir "$stage/.background"
cp "$here/background.tiff" "$stage/.background/"
# Window size, icon places and the background. It finds them by name, so keep these names and the volume's.
cp "$here/window-layout" "$stage/.DS_Store"
hdiutil create -quiet -volname MacFanOverride -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$2"
