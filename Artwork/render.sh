#!/bin/bash
set -eu
cd "$(dirname "$0")"
for name in AppIcon Lagoon Iris Night; do
    catalog=../App/Assets.xcassets
    for width in 1024 168; do
        file="$catalog/$name.appiconset/$name.png"
        if [ "$width" = 168 ]; then file="$catalog/${name}Sample.imageset/sample.png"; fi
        inkscape "$name.svg" --export-width="$width" --export-height="$width" --export-png-use-dithering=false --export-png-color-mode=RGB_8 --export-filename="$file"
    done
done
