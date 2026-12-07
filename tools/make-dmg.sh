#!/bin/bash
# Build the Release app and wrap it in a disk image for sharing:
#   build/ThrowBack-<version>.dmg  (the app, an Applications link, and Read Me.txt)
#
# Run it on a PowerPC Mac with Mac OS X 10.5 and Xcode 3.1, from the source folder:
#   tools/make-dmg.sh
# Users open the image and drag ThrowBack Client into Applications.
set -e
cd "$(dirname "$0")/.."

VERSION=$(defaults read "$PWD/app/Info" CFBundleShortVersionString)
APP="build/Release/ThrowBack Client.app"
STAGE=build/dmg
DMG="build/ThrowBack-$VERSION.dmg"

echo "Building ThrowBack Client $VERSION (Release)..."
xcodebuild -project ThrowBack.xcodeproj -configuration Release clean build > build-release.log 2>&1 || {
  tail -30 build-release.log
  echo "Build failed; the full log is in build-release.log" >&2
  exit 1
}
rm -f build-release.log

rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/ThrowBack Client.app"
ln -s /Applications "$STAGE/Applications"
cp tools/dmg-readme.txt "$STAGE/Read Me.txt"

hdiutil create -volname "ThrowBack $VERSION" -srcfolder "$STAGE" -format UDZO \
  -imagekey zlib-level=9 -o "$DMG" > /dev/null
rm -rf "$STAGE"
hdiutil verify "$DMG" > /dev/null
echo "$DMG ($(du -h "$DMG" | cut -f1 | tr -d ' '))"
