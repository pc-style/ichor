#!/bin/sh
# Looks for calls that this macOS does not have, before a program reaches one. From the repository, on a Mac:
#
#   lab/render_systems/run.sh            what the source names
#   lab/render_systems/run.sh PROGRAM    also every symbol that a built program takes from the system
set -eu
here=$(dirname "$0")
work=$(mktemp -d)
sources() { cat pkg/platform/*.blood pkg/render/metal_calls.blood pkg/objc/*.blood; }
sources | grep -oE '@objc(_super)?\("[^"]+"\)|objc_sel\(std\.ffi\.cstr_static\("[^"]+"' | grep -oE '"[^"]+"' | tr -d '"' | sort -u >"$work/used"
grep -v '^#' "$here/calls.txt" | cut -d' ' -f2- | tr ' ' '\n' | sort -u >"$work/listed"
comm -23 "$work/used" "$work/listed" | sed 's/^/not in calls.txt: /'
{
    sources | grep -oE '@c_symbol\("[^"]+"\)|= "[A-Za-z_][A-Za-z0-9_]*";' | grep -oE '"[^"]+"' | tr -d '"' | grep -v '^ichor_\|^blood_' | sed 's/^/_/'
    [ -z "${1-}" ] || nm -u "$1" | awk '{ print $NF }' | grep -v '^dyld_stub_binder$\|^_blood_'
} | sort -u >"$work/symbols"
clang -fobjc-arc -mmacosx-version-min=15.0 -framework AppKit -framework Carbon -framework Metal -framework QuartzCore "$here/has.m" -o "$work/has"
"$work/has" "$here/calls.txt" <"$work/symbols"
