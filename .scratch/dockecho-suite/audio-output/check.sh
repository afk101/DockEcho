#!/bin/bash
# Run in the worktree root. Only DOCKECHO_AUDIO_READ=1 opts in to a real, read-only HAL check.
set -euo pipefail
out="$PWD/.build/audio-output-7659679286"
mkdir -p "$out"/{tmp,home,evidence}
export HOME="$out/home" CFFIXED_USER_HOME="$out/home" TMPDIR="$out/tmp/"
unset DOCKECHO_PRESENTATION_RESTART DOCKECHO_PRESENTATION_SUITE DOCKECHO_CAPTURE_GROUPS DOCKECHO_CAPTURE_SETTINGS
export DOCKECHO_AUDIO_RENDER=1
date '+%F %T %z'
sw_vers
swift --version
printf 'macOS SDK: '; xcrun --show-sdk-version
printf 'Checked commit: '; git rev-parse HEAD
filter='DockEchoTests\.(AudioOutput|Tool|AppCommands|Settings|Presentation)'
hardware='AudioOutputPanelTests.testReadOnlySystemPanel'
run() {
    local mode="$1"
    shift
    swift test -j 3 "$@" > "$out/$mode.log" 2>&1 || { tail -60 "$out/$mode.log"; return 1; }
    printf '%s: ' "$mode"
    grep -E 'Executed [1-9][0-9]* tests?, with 0 failures' "$out/$mode.log" | tail -1
    if grep -Eq 'Test Case .* (skipped|failed)|Test Case .*CustomLimitWindowTests' "$out/$mode.log"; then exit 1; fi
}
for mode in debug release; do
    run "$mode" -c "$mode" --filter "$filter" --skip "$hardware"
    grep -F 'Test Case ' "$out/$mode.log" | grep ' passed (' | cut -d"'" -f2 | LC_ALL=C sort > "$out/$mode-cases.txt"
    test "$(grep -c '^AppKit: ' "$out/$mode.log")" -eq 8
    test "$(grep -c '^Controlled: ' "$out/$mode.log")" -eq 2
    grep -q 'ToolMusicTests testFourDistinctCommandsToSystemMusicOnly' "$out/$mode-cases.txt"
    grep -q 'ToolInterfaceTests testSettingsReopenFocusAndIndependentTools' "$out/$mode-cases.txt"
    grep -q 'SettingsSuiteTests testEveryPageAndReopen' "$out/$mode-cases.txt"
done
diff -u "$out/debug-cases.txt" "$out/release-cases.txt"
echo 'Same cases passed in Debug and Release:'
cat "$out/release-cases.txt"
grep -E '^(AppKit|Controlled):' "$out/release.log"
unset DOCKECHO_AUDIO_RENDER
if [[ "${DOCKECHO_AUDIO_READ:-0}" = 1 ]]; then
    run read-only -c release --skip-build --filter "$hardware"
    grep '^CoreAudio read only:' "$out/read-only.log"
fi
swift build -c release -j 3
bin="$(swift build -c release --show-bin-path)/DockEcho"
file -b "$bin"
xcrun vtool -show-build "$bin" | tail -n +2 | tee "$out/min-system.txt"
grep -Eq 'minos 12\.3$' "$out/min-system.txt"
test "$(grep -h -c 'AudioObjectSetPropertyData(' Sources/DockEcho/CoreAudioOutput.swift)" -eq 1
if grep -E 'kAudioHardwarePropertyDefault(Input|SystemOutput)Device|kAudioDevicePropertyVolume' Sources/DockEcho/*AudioOutput*.swift; then exit 1; fi
echo 'CoreAudioOutput: only writer'
grep -A10 'func setDefaultOutput(' Sources/DockEcho/CoreAudioOutput.swift
(cd "$out/evidence" && shasum -a 256 *.png)
date '+%F %T %z'
