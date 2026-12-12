#!/bin/bash
# Source from the diagnostic builders. SwiftPM includes nested directories;
# keep the same sources here, except for the product's own entry point.
scratch=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
dockecho_sources=("$scratch/preview-tiles.swift")
while IFS= read -r -d '' source; do
    dockecho_sources+=("$source")
done < <(find "$scratch/../Sources/DockEcho" \
    -type f -name '*.swift' ! -name main.swift -print0)
