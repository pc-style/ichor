#!/bin/sh
# Measures both programs of lab/perf-gpui with Metal on a Mac, for research/12-performance.md. First pack the
# patched GPUI on Linux with `run.sh pack` and bring the file over. Then, on the Mac, from the repository:
#
#   lab/perf-gpui/mac.sh build GPUI.tgz    builds both and the probe into ~/ichor-gpui. LTO=full in front
#                                          builds Ichor with full link-time optimization
#   lab/perf-gpui/mac.sh offscreen DIR     every step as fast as it goes, into a texture, waiting for the GPU
#   lab/perf-gpui/mac.sh gpu DIR           as offscreen, with each picture drawn 8 times in one go. A GPU with little
#                                          to do lowers its clock, so only this compares the work it gets
#   lab/perf-gpui/mac.sh window DIR        one step for each refresh of the display, in a window
#   lab/perf-gpui/mac.sh pictures DIR      takes a picture of each window while it runs
#
# CASES="wheel one" in front of the last four takes only those cases.
# `lab.perf_gpui.main table offscreen|gpu|window DIR` then prints the table, on any machine.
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
        cd "$out/ichor"
        perl -0pi -e 's/(\n    for pass in d\.passes \{.*?\n    \}\n)(    for b in r\.before)/\n    for _ in 0..8 {$1    }\n$2/s' pkg/render/metal.blood
        grep -q 'for _ in 0..8' pkg/render/metal.blood
        blood --db "$out/db" build --release ${LTO+--lto "$LTO"} lab.perf_gpui_mac.main -o "$out/ichor-gpu"
    )
    gpui_bench "$out/gpui-bench"
    perl -0pi -e 's/(\n        let command_encoder = new_command_encoder_for_texture\(\n            &command_buffer,\n            texture,\n            &depth_texture.*?command_encoder\.endEncoding\(\);\n)(\n        Ok\(command_buffer\))/\n        for _ in 0..8 {$1        }\n$2/s' \
        "$out/gpui/crates/gpui_renderer_metal/src/metal_renderer.rs"
    grep -q 'for _ in 0..8' "$out/gpui/crates/gpui_renderer_metal/src/metal_renderer.rs"
    gpui_bench "$out/gpui-gpu"
    ls -l "$out/ichor-bench" "$out/gpui-bench" "$out/ichor-gpu" "$out/gpui-gpu" "$out/probe.dylib"
}

gpui_bench() { # FILE
    (
        cd "$out/gpui"
        cargo bench -p gpui_platform --features test-support,runtime_shaders --bench ichor_compare --no-run
    )
    # The newest, because a rebuild may leave the one before.
    cp "$(find "$out/gpui/target/release" -name 'ichor_compare-*' -type f -perm -u+x -exec ls -t {} + | head -1)" "$1"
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
each() { # MODE DIR [BUILD]
    mode=$1
    build=${3-bench}
    [ "$mode" != gpu ] || mode=offscreen
    mkdir -p "$2"
    dir=$(cd "$2" && pwd)
    cd "$out/ichor"
    for c in ${CASES-wheel back jump type hover cells tints one}; do
        run "$dir/$1-$c-ichor" "$out/ichor-$build" "$mode" "$c"
        case $c in cells | tints | one) ways="uniform cached" ;; *) ways="uniform any" ;; esac
        for way in $ways; do run "$dir/$1-$c-$way" "$out/gpui-$build" "$mode" "$way" "$c"; done
    done
}

case "${1-}" in
build) build "$2" ;;
offscreen)
    export PROBE_WAIT=1
    each offscreen "$2"
    ;;
gpu)
    export PROBE_WAIT=1
    each gpu "$2" gpu
    ;;
window) each window "$2" ;;
pictures)
    PICTURES=1
    each window "$2"
    ;;
*) sed -n '2,17p' "$0" ;;
esac
