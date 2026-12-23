#!/bin/sh
# Measures both programs of lab/perf-gpui with Metal on a Mac, for research/12-performance.md. First pack the
# patched GPUI on Linux with `run.sh pack` and bring the file over. Then, on the Mac, from the repository:
#
#   lab/perf-gpui/mac.sh build GPUI.tgz    builds both and the probe into ~/ichor-gpui. LTO=full in front
#                                          builds Ichor with full link-time optimization
#   lab/perf-gpui/mac.sh offscreen DIR     every step as fast as it goes, into a texture, waiting for the GPU
#   lab/perf-gpui/mac.sh window DIR        one step for each refresh of the display, in a window
#   lab/perf-gpui/mac.sh pictures DIR      takes a picture of each window while it runs
#
# CASES="wheel one" in front of the last three takes only those cases.
# `lab.perf_gpui.main table offscreen|window DIR` then prints the table, on any machine.
# Needs Xcode, cargo and blood 0.0.19. Leave the machine alone while it measures.
set -eu
out="$HOME/ichor-gpui"

build() {
    rm -rf "$out"
    mkdir -p "$out/ichor"
    # In a copy, because drawing offscreen normally clears a picture first and reads it back afterwards.
    tar cf - --exclude ./.git --exclude ./.blood --exclude ./.amp . | tar xf - -C "$out/ichor"
    tar xzf "$1" -C "$out"
    clang -dynamiclib -fobjc-arc -O2 -framework Foundation -framework Metal -framework QuartzCore \
        "$out/ichor/lab/perf-gpui/probe.m" -o "$out/probe.dylib"
    (
        cd "$out/ichor"
        patch -p1 <lab/perf-gpui/ichor.patch
        blood pkg fetch
        blood --db "$out/db" build --release ${LTO+--lto "$LTO"} lab.perf_gpui_mac.main -o "$out/ichor-bench"
    )
    (
        cd "$out/gpui"
        cargo bench -p gpui_platform --features test-support,runtime_shaders --bench ichor_compare --no-run
    )
    find "$out/gpui/target/release" -name 'ichor_compare-*' -type f -perm -u+x -exec cp {} "$out/gpui-bench" \;
    ls -l "$out/ichor-bench" "$out/gpui-bench" "$out/probe.dylib"
}

run() { # FILE COMMAND...
    file=$1
    shift
    PROBE_LOG="$file.probe" DYLD_INSERT_LIBRARIES="$out/probe.dylib" "$@" "$file.marks" >"$file.said" 2>&1 &
    pid=$!
    [ -z "${PICTURES-}" ] || { sleep 4 && screencapture -x "$file.png"; }
    wait $pid || echo "$file failed: $(tail -1 "$file.said")"
}

# Every case in both programs, one right after the other.
each() { # MODE DIR
    mkdir -p "$2"
    dir=$(cd "$2" && pwd)
    cd "$out/ichor"
    for c in ${CASES-wheel back jump type hover cells tints one}; do
        run "$dir/$1-$c-ichor" "$out/ichor-bench" "$1" "$c"
        case $c in cells | tints | one) ways="uniform cached" ;; *) ways="uniform any" ;; esac
        for way in $ways; do run "$dir/$1-$c-$way" "$out/gpui-bench" "$1" "$way" "$c"; done
    done
}

case "${1-}" in
build) build "$2" ;;
offscreen)
    export PROBE_WAIT=1
    each offscreen "$2"
    ;;
window) each window "$2" ;;
pictures)
    PICTURES=1
    each window "$2"
    ;;
*) sed -n '2,15p' "$0" ;;
esac
