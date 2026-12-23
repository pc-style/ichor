#!/bin/sh
# Measures the screens of main.blood in Ichor and in GPUI, for research/12-performance.md. From the repository:
#
#   lab/perf-gpui/run.sh build    builds both into /tmp/ichor-gpui, from empty caches. LTO=full in front
#                                 builds Ichor with full link-time optimization
#   lab/perf-gpui/run.sh time     times every case, one program after the other
#   lab/perf-gpui/run.sh count    counts instructions with callgrind and prints a table
#   lab/perf-gpui/run.sh pack     puts GPUI with our screens into /tmp/ichor-gpui/gpui.tgz, for mac.sh
#
# CASES="one one-2k" in front of `count` counts only those cases.
# Needs ~/ref/gpui at 3a887c8, cargo, blood and valgrind. Leave the machine alone while it times.
set -eu
out=/tmp/ichor-gpui
here=lab/perf-gpui
cases="${CASES-wheel back jump type hover cells tints one one-2k one-5k}"

# A copy of GPUI that holds our screens.
copy_gpui() {
    rm -rf "$out"
    mkdir -p "$out"
    cp -r "$HOME/ref/gpui" "$out/gpui"
    benches="$out/gpui/crates/gpui_platform/benches"
    cp "$here/gpui.rs" "$benches/ichor_compare.rs"
    cp "$here/mac.rs" "$benches/"
    cp pkg/text/fonts/Inter-Regular.ttf "$benches/"
    # The field from GPUI's example, in the text size of the rest of the screen.
    sed -n '/^actions!(/,/^struct InputExample/p' "$out/gpui/crates/gpui/examples/input.rs" | sed '$d' |
        sed 's/px(24\.)/px(14.)/; s/line_height(px(30\.))/line_height(px(21.))/; s/px(30\. + 4\. \* 2\.)/px(21. + 4. * 2.)/' >"$benches/field.rs"
    # A window's scene can be read only with `bench-support`, which also times every draw.
    sed -i 's|^    pub fn painted_quads(&self) -> Vec<Quad> {|    pub fn ichor_scene(\&self) -> \&Scene { \&self.rendered_frame.scene }\n\n    /// As above.\n    #[cfg(any(test, feature = "test-support"))]\n&|' \
        "$out/gpui/crates/gpui/src/window.rs"
    manifest="$out/gpui/crates/gpui_platform/Cargo.toml"
    sed -i 's|^\[dev-dependencies\]|&\nunicode-segmentation.workspace = true|' "$manifest"
    printf '\n[[bench]]\nname = "ichor_compare"\nharness = false\nrequired-features = ["test-support"]\n' >>"$manifest"
}

build() {
    copy_gpui
    blood --db "$out/db" build --release ${LTO+--lto "$LTO"} --symbols lab.perf_gpui.main -o "$out/ichor"
    # The release profile of GPUI: optimized, thin LTO, one codegen unit. Blood also compiles for x86-64-v3.
    (cd "$out/gpui" && RUSTFLAGS="${RUSTFLAGS--C target-cpu=x86-64-v3}" cargo bench -p gpui_platform --features test-support --bench ichor_compare --no-run)
    find "$out/gpui/target/release" -name 'ichor_compare-*' -type f -perm -u+x -exec cp {} "$out/gpui-bench" \;
}

# Runs one case under callgrind and writes a line of the table to a file.
row() { # NAME CASE COMMAND...
    file="$out/$2-$1"
    label=$(printf '%-6s %-8s' "$2" "$1")
    shift 2
    valgrind --tool=callgrind --callgrind-out-file="$file.cg" --toggle-collect='*counted_*' "$@" >"$file.said" 2>"$file.log"
    callgrind_annotate --inclusive=yes --threshold=100 "$file.cg" >"$file.txt" 2>/dev/null
    steps=$(cut -d' ' -f1 "$file.said")
    {
        printf '%s' "$label"
        for part in input scene batches rest filter; do
            awk -v steps="$steps" -v part="counted_$part" '$1 ~ /^[0-9]/ && index($0, part) && !n { n = $1; gsub(",", "", n) }
                END { printf " %8s", n ? sprintf("%d", n / steps / 1000 + 0.5) : "-" }' "$file.txt"
        done
        printf '   %s\n' "$(cat "$file.said")"
    } >"$file.row"
}

count() {
    printf '%-6s %-8s %8s %8s %8s %8s %8s   thousand instructions a step\n' case program input scene batches rest filter
    for c in $cases; do
        case $c in cells | tints | one*) ways="uniform cached" ;; *) ways="uniform any" ;; esac
        row ichor "$c" "$out/ichor" count "$c" &
        for way in $ways; do row "$way" "$c" "$out/gpui-bench" "$way" count "$c" & done
        wait
        for way in ichor $ways; do cat "$out/$c-$way.row"; done
    done
    row ichor filter "$out/ichor" count filter
    row gpui filter "$out/gpui-bench" uniform count filter
    cat "$out/filter-ichor.row" "$out/filter-gpui.row"
}

case "${1-}" in
build) build ;;
time)
    "$out/ichor"
    "$out/gpui-bench" uniform
    "$out/gpui-bench" any
    "$out/gpui-bench" cached
    ;;
count) count ;;
pack)
    copy_gpui
    tar czf "$out/gpui.tgz" -C "$out" --exclude=.git --exclude=target gpui
    ls -l "$out/gpui.tgz"
    ;;
*) sed -n '2,11p' "$0" ;;
esac
