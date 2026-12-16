#!/bin/sh
# Build the app for release and zip it into apps/macos/build/release.
#
#     apps/macos/scripts/package_app.sh 0.0.1        # build number 1
#     apps/macos/scripts/package_app.sh 0.0.1 42     # build number 42
#
# The app is signed to run locally (ad hoc), not with a Developer ID.

set -eu

version="${1:?usage: package_app.sh <version> [build number]}"
build="${2:-1}"
cd "$(dirname "$0")/.."

xcodebuild -project Nexus.xcodeproj -scheme Nexus -configuration Release \
    -derivedDataPath build -destination "generic/platform=macOS" \
    MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build" \
    CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build

app="build/Build/Products/Release/Nexus.app"
built=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")
if [ "$built" != "$version" ]; then
    echo "The app says it's version $built, not $version." >&2
    exit 1
fi
codesign --verify --deep --strict "$app"
# Xcode adds this for debugging. It lets other programs attach to the app.
if codesign -d --entitlements - "$app" 2>/dev/null | grep -q get-task-allow; then
    echo "The app can still be debugged (get-task-allow)." >&2
    exit 1
fi

rm -rf build/release
mkdir -p build/release
zip="Nexus-$version.zip"
ditto -c -k --keepParent "$app" "build/release/$zip"
# From its folder, so the checksum file names only the zip.
(cd build/release && shasum -a 256 "$zip" > "$zip.sha256")
echo "Packaged apps/macos/build/release/$zip"
