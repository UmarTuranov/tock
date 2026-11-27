#!/bin/sh
# Builds build/Tock.app for Apple silicon and Intel Macs. Needs only the Command Line Tools.
# "./build.sh install" also puts it into /Applications and opens it.
set -eu
cd "$(dirname "$0")"

mkdir -p build
swiftc -parse-as-library Sources/Core.swift Tests/CoreTests.swift -o build/core-tests
./build/core-tests

APP="build/Tock.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
for arch in arm64 x86_64; do
    swiftc -O -parse-as-library -target "$arch-apple-macos13.0" Sources/*.swift -o "build/Tock-$arch"
done
lipo -create build/Tock-arm64 build/Tock-x86_64 -output "$APP/Contents/MacOS/Tock"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"
echo "Built $APP"

if [ "${1:-}" = "install" ]; then
    pkill -x Tock || true
    sleep 1
    ditto "$APP" "/Applications/Tock.app"
    open "/Applications/Tock.app"
    echo "Installed /Applications/Tock.app"
fi
