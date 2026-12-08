#!/bin/bash
# Build the Release app and wrap it in a disk image for sharing:
#   build/ThrowBack-<version>.dmg  (the app, an Applications link, and Read Me.txt;
#   the volume shows the app icon)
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

RW=build/dmg-rw.dmg
MNT=build/dmg-mnt
rm -rf "$STAGE" "$DMG" "$RW" "$MNT"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/ThrowBack Client.app"
ln -s /Applications "$STAGE/Applications"
cp tools/dmg-readme.txt "$STAGE/Read Me.txt"
cp app/ThrowBack.icns "$STAGE/.VolumeIcon.icns"

# Make a writable image, mark its root as having a custom icon (the .VolumeIcon.icns
# copied above), then compress it.
hdiutil create -volname "ThrowBack $VERSION" -srcfolder "$STAGE" -format UDRW -o "$RW" > /dev/null
mkdir -p "$MNT"
hdiutil attach "$RW" -readwrite -noverify -noautoopen -nobrowse -mountpoint "$MNT" > /dev/null
SetFile -a C "$MNT"
hdiutil detach "$MNT" > /dev/null
hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -o "$DMG" > /dev/null
rm -rf "$STAGE" "$RW" "$MNT"
hdiutil verify "$DMG" > /dev/null
echo "$DMG ($(du -h "$DMG" | cut -f1 | tr -d ' '))"
