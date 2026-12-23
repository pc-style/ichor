#!/usr/bin/env bash
# run.sh LIST OUT COLUMNS SHOWN: draws the icon files that LIST names with Ichor and with Chrome, at 16, 24
# and 64 points and at 1x and 2x, and compares the two. Pictures land in OUT.
set -euo pipefail
list=$1 out=$2 columns=$3 shown=$4
chrome=${CHROME:-$(ls "$HOME"/.agent-browser/browsers/chrome-*/chrome | tail -1)}
mkdir -p "$out"
blood build lab.render_icons.main --release -o "$out/lab" >/dev/null
for size in 16 24 64; do
  for scale in 1 2; do
    name=$out/$size-${scale}x
    window=$("$out/lab" draw "$list" $size $scale "$columns" "$name")
    "$chrome" --headless --no-sandbox --disable-gpu --hide-scrollbars --force-device-scale-factor=$scale \
      --force-color-profile=srgb --window-size="$window" --screenshot="$name-chrome.png" "file://$name.html" 2>/dev/null
    "$out/lab" compare "$list" $size $scale "$columns" "$name.png" "$name-chrome.png" "$shown"
  done
done
