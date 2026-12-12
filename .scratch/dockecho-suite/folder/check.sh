#!/bin/bash
# From the repository root. No activation, event posting, screen capture or Finder.
set -euo pipefail
qa=.scratch/dockecho-suite/folder
out=.build/folder-check
mkdir -p "$out/evidence"
swiftc -target "$(uname -m)-apple-macosx12.3" \
    Sources/DockEcho/{Constants,Constants/FolderPreview,DockPopoverPanel,DockSettings,FolderListing,FolderPreviewPanel,FolderPreviewTable,FolderPreviewSettingsPage,SettingsComponents}.swift \
    "$qa/main.swift" -o "$out/check"
"$out/check"
