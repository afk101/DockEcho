#!/bin/bash
# Run from the checkout root. Only synthetic geometry, isolated defaults and hidden AppKit views.
set -euo pipefail
suite='SettingsComponentsTests|DisplaySettingsTests|PreviewGroupTests|PreviewSwitchTests|WindowPreviewLayoutTests|PreviewSettingsTests/testSettingsWrapWithTheCurrentSelectionAtNarrowWidth|PreviewPanelTests/testConstrainedPanel|PreviewPanelTests/testCaption|PreviewPanelTests/testMaterial|WindowActionTests|PreviewPrivacy|PreviewWorkTests'
date '+%F %T %z'
swift test -j 4 --filter "$suite"
swift test -c release -j 4 --filter "$suite"
swift build -c release -j 4
xcrun vtool -show-build .build/release/DockEcho
# Check the previous sample's compiled entry point, without executing it or launching a fixture.
source .scratch/swift-sources.sh
swiftc -typecheck -target "$(uname -m)-apple-macosx12.3" \
    "${dockecho_sources[@]}" \
    .scratch/dockecho-suite/preview/main.swift
echo 'Preview sample: type-check only, OK'
date '+%F %T %z'
