#!/bin/bash
# No desktop input, Launch Services registration, system preference writes, or opening real apps.
set -euo pipefail
qa=".scratch/dockecho-suite/launch-groups"
out="$PWD/.build/launch-groups"
mkdir -p "$out"
source .scratch/swift-sources.sh
flags=(-swift-version 5 -target "$(uname -m)-apple-macosx12.3" -whole-module-optimization)
swiftc "${flags[@]}" "$qa/Receiver.swift" -o "$out/Receiver"
swiftc "${flags[@]}" "${dockecho_sources[@]}" "$qa/main.swift" -o "$out/check"
python3 - "$out" <<'PY'
import os, pathlib, subprocess, sys, tempfile
out = pathlib.Path(sys.argv[1])
with tempfile.TemporaryDirectory(prefix='sample-', dir=out) as home:
    env = dict(os.environ, HOME=home, CFFIXED_USER_HOME=home, TMPDIR=home + '/')
    for stage in ('save', 'reopen'):
        subprocess.run([out / 'check', stage], cwd=home, env=env, check=True)
PY
