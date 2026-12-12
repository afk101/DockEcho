#!/bin/bash
# Verify the local arm64 package from scripts/package.sh, without launching it.
# Run at the checkout root, after generating the archive here.
set -euo pipefail
app=DockEcho.app
bundle="$app/Contents"
plist="$bundle/Info.plist"
binary="$bundle/MacOS/DockEcho"
icon="$bundle/Resources/DockEcho.icns"
archive=dist/dockecho-aarch64-apple-darwin.tar.gz

plutil -lint "$plist"
field() { plutil -extract "$1" raw -o - "$plist"; }
for key in CFBundleIdentifier CFBundleExecutable CFBundleShortVersionString CFBundleIconFile \
           LSMinimumSystemVersion LSUIElement NSAppleEventsUsageDescription; do
    printf '%s: %s\n' "$key" "$(field "$key")"
done
[[ $(field CFBundleIdentifier) == com.glazou.DockEcho ]]
[[ $(field CFBundleExecutable) == DockEcho && -x "$binary" ]]
[[ $(field CFBundleIconFile) == DockEcho.icns && -s "$icon" ]]
[[ $(field LSMinimumSystemVersion) == 12.3 && $(field LSUIElement) == true ]]
[[ $(field NSAppleEventsUsageDescription) == *音乐* ]]
file "$binary" "$icon"
sips -g pixelWidth -g pixelHeight "$icon"
[[ $(lipo -archs "$binary") == arm64 ]]
xcrun vtool -show-build "$binary"
xcrun vtool -show-build "$binary" | grep -Eq '^[[:space:]]*minos 12\.3$'
codesign --verify --deep --strict --verbose=2 "$app"
codesign -dv --verbose=3 "$app"

# Compare the extracted bundle, including its signature, to the one just built.
mkdir -p .build/dcb9-suite
out=$(mktemp -d .build/dcb9-suite/unpacked.XXXXXX)
tar -xzf "$archive" -C "$out"
diff -rq "$app" "$out/$app"
codesign --verify --deep --strict --verbose=2 "$out/$app"
shasum -a 256 "$binary" "$icon" "$archive"
echo "Verified: $out/$app"
