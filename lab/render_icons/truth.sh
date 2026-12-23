#!/usr/bin/env bash
# truth.sh LIST OUT COLUMNS SHOWN: after run.sh with the same arguments, compares both drawings with a third
# one, which Chrome makes at 16 times the size and which is then averaged down. 64 points at 2x is left out,
# because that picture is too large.
set -euo pipefail
list=$1 out=$2 columns=$3 shown=$4
chrome=${CHROME:-$(ls "$HOME"/.agent-browser/browsers/chrome-*/chrome | tail -1)}
for sheet in "16 1" "16 2" "24 1" "24 2" "64 1"; do
  read -r size scale <<<"$sheet"
  name=$out/$size-${scale}x
  read -r w h < <(magick identify -format '%w %h\n' "$name.png")
  "$chrome" --headless --no-sandbox --disable-gpu --hide-scrollbars --force-device-scale-factor=$((scale * 16)) \
    --force-color-profile=srgb --window-size=$((w / scale)),$((h / scale)) --screenshot="$out/large.png" "file://$name.html" 2>/dev/null
  magick "$out/large.png" -filter box -resize "${w}x${h}!" "PNG32:$name-truth.png"
  for whose in "" -chrome; do
    echo "${whose:-ours}: $("$out/lab" compare "$list" "$size" "$scale" "$columns" "$name$whose.png" "$name-truth.png" "$shown")"
  done
done
