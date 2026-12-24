#!/usr/bin/env bash
# Writes `spirv.blood` from `pkg/render/shaders.hlsl`. Run it after a change to the shaders. It needs glslang-tools and spirv-tools.
set -euo pipefail
cd "$(dirname "$0")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
{
  echo "/// The shaders for Vulkan, compiled. \`spirv.sh\` writes this file from \`pkg/render/shaders.hlsl\`, so do not edit it."
  echo "namespace ichor.vulkan"
  for entry in slot_vertex plain_vertex quad_vertex glyph_vertex direct_vertex \
    plain_fragment shadow_fragment quad_fragment outline_fragment image_fragment glyph_fragment group_fragment; do
    stage=frag
    [[ $entry == *_vertex ]] && stage=vert
    glslangValidator -D -V -S "$stage" -e "$entry" --target-env vulkan1.1 ../render/shaders.hlsl -o "$work/raw" >"$work/log" || { cat "$work/log" >&2; exit 1; }
    spirv-opt --target-env=vulkan1.1 -O --strip-debug "$work/raw" -o "$work/code"
    spirv-val --target-env vulkan1.1 "$work/code"
    echo
    echo "priv const ${entry^^}: [u32; $(($(stat -c %s "$work/code") / 4))] = ["
    od -An -v -tu4 -w80 "$work/code" | sed -E 's/^ +/    /; s/([0-9]) +/\1, /g; $!s/$/,/'
    echo "]"
  done
} >"$work/spirv.blood"
mv "$work/spirv.blood" spirv.blood
