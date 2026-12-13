#!/bin/bash
# Build FFmpegNotes (unsigned IPA) with the official Xcode iPhoneOS SDK.
# Runs on macOS (GitHub Actions macos runner). No code signing here:
# the IPA is signed afterwards with the user's own sideloading tool.
set -euo pipefail
cd "$(dirname "$0")"

# RootViewController.m is stored in two parts (upload size limits).
if [ -f RootViewController.m.part1 ]; then
  cat RootViewController.m.part1 RootViewController.m.part2 > RootViewController.m
fi

echo "=== Xcode ==="
xcodebuild -version
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
echo "SDK path: $SDK"
echo "SDK version: $(xcrun --sdk iphoneos --show-sdk-version)"
CLANG="$(xcrun --find clang)"
echo "clang: $CLANG"

APP="Payload/FFmpegNotes.app"
rm -rf Payload FFmpegNotes-unsigned.ipa
mkdir -p "$APP"

# Icons are stored base64-encoded (snapshot pushes are UTF-8 only).
for f in Resources/*.png.b64; do
  base64 -D -i "$f" -o "$APP/$(basename "${f%.b64}")"
done

cp Resources/Info.plist "$APP/Info.plist"

FRAMEWORKS=(
  -framework UIKit
  -framework Foundation
  -framework CoreGraphics
  -framework QuartzCore
  -framework UniformTypeIdentifiers
)
CFLAGS=(
  -target arm64-apple-ios15.0
  -isysroot "$SDK"
  -fobjc-arc
  -O2
  -Wno-deprecated-declarations
)

echo "=== Building main app ==="
"$CLANG" "${CFLAGS[@]}" "${FRAMEWORKS[@]}" \
  main.m AppDelegate.m RootViewController.m \
  -o "$APP/FFmpegNotes"

chmod +x "$APP/FFmpegNotes"

echo "=== LC_BUILD_VERSION (main app) ==="
otool -l "$APP/FFmpegNotes" | grep -A 3 LC_BUILD_VERSION || true

zip -r FFmpegNotes-unsigned.ipa Payload >/dev/null
echo "=== Done ==="
ls -l FFmpegNotes-unsigned.ipa
unzip -l FFmpegNotes-unsigned.ipa
