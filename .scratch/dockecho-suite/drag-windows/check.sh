#!/bin/bash
# Run from the worktree root. Hidden AppKit views, private pasteboards and test preferences only.
set -euo pipefail
out="$PWD/.build/drag-previews"
mkdir -p "$out/tmp"
export TMPDIR="$out/tmp/"
export DOCKECHO_DRAG_PREVIEWS=1 DOCKECHO_CAPTURE_SETTINGS=1
cases='DragWindow|DockFileDropTests|FileDropSafetyTests|FileTray|TrashDropTests|CopyHoverSlotTests|DockBadgeTests|DisplayLifecycleTests|FolderPreviewTests|FolderPanelTests|FolderPreviewSettingsTests|PreviewGroupTests|PreviewPrivacyTests|PreviewWorkTests|PreviewSwitchTests|PreviewPanelTests|WindowPreviewLayoutTests|WindowActionTests|WindowPinsTests|WindowPinControllerTests|WindowSearchCatalogTests|SettingsSuiteTests|SettingsNavigationTests|SettingsComponentsTests'
swift test -c release -j 4 --filter "$cases" 2>&1 | tee "$out/tests.log"
swift build -c release -j 4
binary="$(swift build -c release --show-bin-path)/DockEcho"
xcrun vtool -show-build "$binary" | tee "$out/build-version.txt"
grep -Eq 'minos 12\.3$' "$out/build-version.txt"
for mode in light dark; do
    cp ".build/dcb9-suite/settings/07-$mode.png" "$out/settings-$mode.png"
done
echo "Images: $out"
