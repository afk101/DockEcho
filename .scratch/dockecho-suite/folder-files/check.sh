#!/bin/bash
# Run at the worktree root. Never order windows, post to macOS, install, or read personal documents.
set -euo pipefail
qa=.scratch/dockecho-suite/folder-files
out="$PWD/.build/folder-file"
mkdir -p "$out/evidence"
source .scratch/swift-sources.sh
flags=(-swift-version 5 -target "$(uname -m)-apple-macosx12.3" -whole-module-optimization)
swiftc "${flags[@]}" "$qa/Receiver.swift" -o "$out/Receiver"
swiftc "${flags[@]}" "${dockecho_sources[@]}" "$qa/main.swift" -o "$out/check"
python3 - "$out" <<'PY'
import os, pathlib, subprocess, sys, tempfile
out = pathlib.Path(sys.argv[1])
with tempfile.TemporaryDirectory(prefix="fixture-", dir=out) as home:
    env = dict(os.environ, HOME=home, CFFIXED_USER_HOME=home, TMPDIR=home + "/")
    subprocess.run([out / "check", out], cwd=home, env=env, check=True)
PY
