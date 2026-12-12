#!/bin/bash
# Run from the checkout root. No foreground windows unless --live is explicitly requested.
set -euo pipefail
qa=".scratch/dockecho-suite/preview"
out=".build/preview-check"
fixture="$out/Sample.app/Contents"
mkdir -p "$out/evidence" "$fixture/MacOS"
swiftc Sources/DockEcho/{AX,Constants,Constants/WindowPreview,Constants/DisplayPreferenceConstants,Constants/PreviewPrivacyKeys,DockPopoverPanel,DockSettings,Geometry,Permissions,Preview*,SettingsComponents,Thumbnailer,WindowPreviewLayout,Windows}.swift \
  "$qa/main.swift" -o "$out/check"
cp "$out/check" "$fixture/MacOS/Sample"
cat > "$fixture/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Sample</string>
<key>CFBundleIdentifier</key><string>org.dockecho.preview.fixture.$(uuidgen)</string>
<key>CFBundleName</key><string>预览测试</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
"$out/check" "$@"
