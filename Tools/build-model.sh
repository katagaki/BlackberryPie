#!/bin/zsh
set -euo pipefail
here="${0:A:h}"
project="${here:h}"
work="${TMPDIR:-/tmp}/pieforge-build"
mkdir -p "$work"
swiftc -O -wmo "$here"/PieForge/*.swift -o "$work/pieforge"
rm -rf "$work/out"
"$work/pieforge" "$work/out" "${1:-all}"
for pair in whole:BlackberryPie sliced:BlackberryPieSliced; do
    dir="${pair%%:*}"
    name="${pair##*:}"
    [[ -d "$work/out/$dir" ]] || continue
    cd "$work/out/$dir"
    usdcat "$name.usda" -o "$name.usdc"
    usdzip "$name.usdz" "$name.usdc" textures/*
    cp "$name.usdz" "$project/Mac/Resources/$name.usdz"
    cp "$name.usdz" "$project/$name.usdz"
    if [[ -f SliceShow.json ]]; then
        cp SliceShow.json SliceShow.bin "$project/Mac/Resources/"
    fi
    ls -lh "$project/$name.usdz"
done
