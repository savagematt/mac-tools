#!/bin/sh
# Builds btmic.app (Apple silicon and Intel) into build/ and installs it in
# ~/Applications.
#   ./build.sh               build and install
#   ./build.sh --no-install  build only (used by the release workflow)
# VERSION=1.2.3 sets the version shown in the app's Info.plist.
set -e
cd "$(dirname "$0")"
APP=build/btmic.app
rm -rf build
mkdir -p "$APP/Contents/MacOS"
for arch in arm64 x86_64; do
  swiftc $SWIFTFLAGS -O -target "$arch-apple-macos14.2" main.swift History.swift HistoryWindow.swift -o "build/btmic-$arch"
done
lipo -create build/btmic-arm64 build/btmic-x86_64 -output "$APP/Contents/MacOS/btmic"
rm build/btmic-arm64 build/btmic-x86_64
cp Info.plist "$APP/Contents/"
if [ -n "$VERSION" ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
fi
codesign --force --sign - "$APP"
echo "Built $APP"

[ "$1" = "--no-install" ] && exit 0
mkdir -p ~/Applications
rm -rf ~/Applications/btmic.app
cp -R "$APP" ~/Applications/
echo "Installed ~/Applications/btmic.app"
