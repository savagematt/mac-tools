#!/bin/sh
# Builds build/MacTools.app (Apple silicon and Intel).
# VERSION=1.2.3 sets the version shown in the app's Info.plist.
# SWIFTFLAGS is passed on to swift build.
set -e
cd "$(dirname "$0")"
APP=build/MacTools.app
FLAGS="-c release --arch arm64 --arch x86_64 $SWIFTFLAGS"
swift build $FLAGS
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/AppIcon.icns Resources/*.png "$APP/Contents/Resources/"
cp "$(swift build $FLAGS --show-bin-path)/MacTools" "$APP/Contents/MacOS/"
cp Info.plist "$APP/Contents/"
if [ -n "$VERSION" ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
fi
codesign --force --sign - "$APP"
echo "Built $APP"
