#!/bin/sh
# run.sh RUNS [BIN...]: runs the window RUNS times on a Mac, 900 frames each, and says how often it waited for a
# drawable. Every third run also lets the main thread sleep for 40 ms in every 300th frame. With several builds
# of the program it takes turns, so that they share what else the machine does. Start it in the repository.
set -eu
runs=$1
shift
out=$(mktemp -d)
if [ $# = 0 ]; then
  blood build --release lab.render_waits.main -o "$out/waits" >/dev/null
  set -- "$out/waits"
fi
clang -dynamiclib -fobjc-arc -O2 -framework Foundation -framework Metal -framework QuartzCore lab/render_waits/probe.m -o "$out/probe.dylib"
i=0
while [ $i -lt "$runs" ]; do
  i=$((i + 1))
  stall=0
  [ $((i % 3)) != 0 ] || stall=300
  for bin in "$@"; do
    printf '%s, run %s, stall %s: ' "$(basename "$bin")" $i $stall
    WAITS_STALL=$stall WAITS_FRAMES=900 DYLD_INSERT_LIBRARIES="$out/probe.dylib" perl -e 'alarm 60; exec @ARGV' "$bin" 20
  done
done
