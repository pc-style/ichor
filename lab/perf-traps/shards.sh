#!/usr/bin/env bash
# Builds the trap cases twice: alone, where the whole program is one codegen shard, and next to 400
# unrelated functions, where Blood splits it into many shards and a call can only be inlined if
# its callee was mirrored. Usage: lab/perf-traps/shards.sh OUTDIR, which gets traps1 and trapsN.
set -euo pipefail
out=$(realpath "$1")
repo=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/lab"
cp -r "$repo/lab/perf-traps" "$repo/lab/perf-dep" "$tmp/lab/"
echo 'Workspace { members: ["lab/*"] }' >"$tmp/workspace.blood"
cd "$tmp"
blood build lab.perf_traps.main.main -o "$out/traps1"
{
  echo 'namespace lab.perf_traps.ballast'
  for i in $(seq 400); do
    cat <<END
@inline(never)
fn f$i(xs: [u64], rs: [lab.perf_dep.R], t: lab.perf_dep.Table, n: u64) -> u64 {
    let s: u64 = $i
    for x in xs { if x % $((i + 2)) == n { s += x * $i } else { s ^= x + $i } }
    let w: f32 = lab.perf_dep.each(rs, { r => r.x + $i.0 })
    for r in rs { w += lab.perf_dep.right(r) + lab.perf_dep.isect(r, rs[0]).w + t.at(n).h }
    s + w.to_u64()
}
END
  done
  echo 'pub fn all(xs: [u64], rs: [lab.perf_dep.R], t: lab.perf_dep.Table) -> u64 { let s: u64 = 0'
  for i in $(seq 400); do echo "    s ^= f$i(xs, rs, t, s % 7)"; done
  echo '    s }'
} >lab/perf-traps/ballast.blood
# Reachable, but only run when the case number is 9999.
sed -i '0,/^    0$/s||    if i == 9999 { let xs: Vec<u64> = [i, i + 1]; let rs: Vec<lab.perf_dep.R> = [lab.perf_dep.R { w: 1.0 }]; return lab.perf_traps.ballast.all(xs, rs, lab.perf_dep.Table.new()) }\n    0|' lab/perf-traps/main.blood
BLOOD_LIBLLVM_TRACE=1 blood build lab.perf_traps.main.main -o "$out/trapsN" 2>&1 | grep -ci shard | sed 's/^/trace lines naming a shard: /' 
