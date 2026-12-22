# 12. Performance: measuring, budgets and what others measure

Everything here was run on Blood 0.0.19 in an 8-vCPU orb (Xeon 2.6 GHz, KVM, Linux 6.1). A claim without the word "unverified" was compiled and run; the experiment is named beside it.

## 1. Measuring guide

**Instruction counts decide, wall time only advises.** On this machine the same binary can take twice as long from one run to the next, while its instruction count repeats exactly.

### What works here

| Question | Command | What to know |
|---|---|---|
| Does my hot path allocate? | `@budget(max_heap_allocs: 0)` on a private wrapper, called from a test after a warm-up call | The trap names the line that allocated, even inside `std`. Works in `blood test` without `--release` |
| Where do allocations come from? | `blood profile ENTRY --release --alloc --no-checksum` | Lists count, bytes, function and line per site |
| Did it get slower? | `valgrind --tool=cachegrind --cache-sim=no BIN` on the old and new build | Repeats to the instruction for a program that does fixed work |
| Which build is faster? | `blood profile --bin NEW --against OLD --no-checksum --runs 20` | Runs pairs in ABBA order. Missed a planted 2%, caught 5% and 10% in 3 of 3 tries |
| Where does time go? | `blood profile ENTRY --release --sample --lines --no-checksum` | Samples without hardware counters |
| How long does one call take? | `blood bench --json`, then read `min_ns_per_iter` | The table prints the median, which is the noisy number |

`std.perf.now_ns()` costs 35 ns, so a frame can afford a pair around each phase but not around each node. `std.perf.heap_allocs()` costs about 2 ns and only ever grows, so compare two readings.

### What does not work here

- **`blood bench --compare` passes a 3x slowdown with exit 0.** It judges time only when instruction counts exist, and this machine has no hardware counters (`dmesg`: "no PMU driver"). It still fails on heap bytes and buffer copies. (`lab/perf-noise/planted.blood`)
- **`blood profile --compare` passes everything unless you add `--no-checksum`**, to both the saved run and the compared one. With it, extra allocations exit 2 and a slowdown prints `SLOWER (advisory)` but exits 0.
- `blood bench` reports 1 GiB peak RSS for every benchmark. An empty loop gets the same figure, and the same kind of binary run alone uses 1.5 MiB.
- A benchmark whose checksum depends on how many iterations ran can fail `--compare` with `CHECKSUM_MISMATCH` on unchanged code. Return a value that one iteration determines.
- `blood test` and `blood run` build with `-O0`. A pass over 2,000 boxes took 13.2 ms there and 1.45 ms in release. Never quote a time from a test.

### How noisy it is

100 processes of `lab/perf-noise/runs.blood`, 30 batches of about 2 ms each. The last two columns are the 99th percentile of the difference between two groups of runs of the same binary.

| Workload | Worst batch | 1 run a side, median | 5 runs a side, fastest batch |
|---|---:|---:|---:|
| Dependent integer math | 2.1x | 32% | 0.3% |
| 2,000 structs, 64 KB, random branch | 2.8x | 68% | 1.8% |
| Same, no branch | 2.8x | 100% | 1.4% |
| Pointer chase through 16 MB | 2.0x | 39% | 25% |

Slow periods last from 10 ms to whole runs, start and stop inside a process, and survive pinning and disabled address randomization. Running six copies at once reproduces the same slowdown pattern, so another tenant sharing the core is the likely cause; that is not proven. So:

1. Compare the fastest batch of several short runs, old and new interleaved. Never compare two medians taken minutes apart.
2. Run benchmarks alone. Never run two at once, or during a build.
3. Believe a time difference under 5% only when instruction counts agree. For memory-bound work, wall time here cannot settle anything under 25%.

Instruction counts miss cache misses, mispredicted branches and dependency chains. `leaf_never` below costs 3.7x the instructions and 7.7x the time.

### Traps, with costs

`lab/perf-traps` runs each pair over 1,000 elements. Costs are per element: instructions from cachegrind, time from the fastest of 6 runs. The program had 400 other functions linked in, because a small benchmark hides one of the traps.

| Trap | Slow form | Better form | Instructions | ns |
|---|---|---|---:|---:|
| Overflow checks stop vectorization | `s += x` on `u32` | `@overflow(wrap)` on the small function that needs it | 5.0 → 0.3 | 0.37 → 0.04 |
| Same, index arithmetic | `(id / cols) * gap + id % cols` | same | 22.0 → 2.6 | 1.64 → 0.30 |
| **A closure-taking helper is not inlined in a large program** | `pub fn each(xs, f)` | `@inline pub fn each(xs, f)` | 16.0 → 3.5 | 5.1 → 0.65 |
| A call that stays a call | `@inline(never)`, or a body too big to inline | let it inline | 13.0 → 3.5 | 5.0 → 0.65 |
| Fields reached through `mut self` in a loop | `t.ax[i] = t.ax[p] + t.x[i]` | bind `t.x.view_of()[0..n]` and `t.ax.view_of_mut()` first | 17.0 → 12.0 | 0.88 → 0.71 |
| `Vec.get` clones | `v.get(i)` on a struct with text | `v[i]` or `v.get_view(i)` | 220 → 1.3 | 20.7 → 0.64 |
| A text slice becomes an owned `str` | `let t = s[a..b]` | `let t: view str = s[a..b]` | 98 → 25 | 5.2 → 1.5 |
| A new `Vec` each time, 10 pushes | `let v = []` | `v.clear()` and reuse | 447 → 61 per `Vec` | 23 → 3 |
| Push one by one | `for x in xs { out.push(x) }` | `out.append_copy(xs)` | 8.0 → 0.5 | 0.37 → 0.04 |
| Find a node by key | `Map.lookup` | index a `Vec` by slot | 34 → 6.6 | 2.0 → 0.40 |
| Format a label | `"row $i ..."` | push into a reused `std.bytes.Bytes` | 660 → 141 | 36 → 7.9 |

### What costs nothing, so do not work around it

- **Bounds checks in a straight loop.** `y[i] + a * x[i]` compiled to the same vector code with and without slicing first, also when the range came from outside. A check costs about two instructions when the index comes from data, as in `ax[parent[i]]`.
- **Small functions in other packages.** Plain `pub fn` leaves, a 4-compare `intersect` and an indexing accessor all inlined, in a one-shard and in a many-shard program. By the compiler source, the size limit is 96 operations plain, 256 with `@inline` and 2,048 with `@inline(always)` (limits read, not tested).
- **A service layer that does nothing.** 1.54 instructions per element with it and without it. Counting into a `std.cell.Cell` inside a layer costs the same as counting through a `mut` parameter.
- `@budget(max_heap_allocs: 0)` on a leaf that allocates nothing.

`f32` sums do not vectorize, because the compiler keeps their order: 0.65 ns per element against 0.04 for wrapping `u32`. Sum into several accumulators when it matters (unverified).

### Rules for a hot loop

1. Mark every helper that takes a closure `@inline`.
2. Put integer math that runs per element in a small `@overflow(wrap)` function, and state why it cannot overflow.
3. Bind views of a table's vectors before the loop.
4. Index by slot. Keep maps, `Vec.get` and string formatting out of the frame.
5. Prove the frame allocates nothing: warm it up, then call it through a wrapper with `@budget(max_heap_allocs: 0)`.
