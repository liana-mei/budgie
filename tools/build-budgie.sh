#!/bin/sh
# The only supported way to build the real app. Budgie Dev (fake data) doesn't need this.
set -eu
cd "$(git rev-parse --show-toplevel)"
python3 tools/guard.py build-check
if [ ! -d Budgie.xcodeproj ]; then
  echo "Review passed. There is no Budgie.xcodeproj yet, so nothing was built."
  exit 0
fi
exec xcodebuild -project Budgie.xcodeproj -scheme Budgie -configuration Release -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile -derivedDataPath .build/release build
