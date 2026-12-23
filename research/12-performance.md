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
- **A partly filled build cache changes the generated code.** The same source gave up to 7% other instruction counts in total and 28% in one phase. Build both sides from an empty cache: `blood --db EMPTYDIR build --release`.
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

## 2. Ichor against GPUI

**Ichor needs less work for a frame than GPUI in every case but one.** It runs 1.8 to 2.9 times fewer instructions, takes roughly 2.5 to 5 times less time, and allocates nothing, or 16 times in `type`, where GPUI allocates 560 to 20,700 times. The exception is a small change on a full screen when the GPUI program wraps its parts in cached views: there GPUI runs 1.8 times fewer instructions, and the times are about equal.

This covers the CPU work from an event to a finished scene, on Linux, without a window or a GPU. It says nothing yet about a Mac, about frames on a display, or about whole applications.

`lab/perf-gpui` holds the same screens for both, GPUI at 3a887c8. `run.sh build`, `run.sh count` and `run.sh time` repeat everything here. The window has 1200 by 1000 points at scale 2, and all text is Inter at 14 points.

| Case | What happens in a step |
|---|---|
| wheel | 10,000 rows of 32 points, 30 in view: scroll by 60 points, always into new rows |
| back | The same, 20 steps down and 20 up |
| jump | Go to a far row that was never shown |
| type | Type or delete a letter in the field above the list. The application filters all 10,000 names |
| hover | The pointer moves to the next row, which lights up |
| cells | 500 boxes with a number each, 1,027 nodes: every box gets a new color and a new number |
| tints | The same boxes: every one gets a new color |
| one | The same boxes: one gets a new number |

### Instructions, in thousands a step

GPUI has two lists. `list` measures each row, as `ui.list` does, so it is the fair match. `uniform_list` measures one row and takes the others to be as tall. In the last three cases the second GPUI column has a cached view around each of the 25 lines.

| Case | Ichor | GPUI `uniform_list` | GPUI `list` | GPUI `list` / Ichor |
|---|---:|---:|---:|---:|
| wheel | 1,657 | 3,742 | 4,278 | 2.6 |
| back | 1,594 | 3,779 | 3,773 | 2.4 |
| jump | 6,263 | 11,019 | 13,390 | 2.1 |
| type | 5,420 | 10,570 | 12,100 | 2.2 |
| hover | 1,202 | 3,234 | 3,207 | 2.7 |

| Case | Ichor | GPUI | GPUI, cached lines | Best GPUI / Ichor |
|---|---:|---:|---:|---:|
| cells | 15,389 | 44,316 | 42,875 | 2.8 |
| tints | 5,067 | 9,967 | 10,284 | 2.0 |
| **one** | 4,960 | 10,166 | **2,701** | **0.54** |

`type` contains the filter of the application, which is not the work of either framework: 1,960 in Blood and about 1,230 in Rust, because `str.contains` is slower in Blood. Without it the frame costs 3,460 against 9,340 (`uniform_list`).

### Time, in microseconds a step

Each step counts with the fastest of 9 runs. The table has the median step, as the range over three rounds, and the worst step in any round.

| Case | Ichor | GPUI `uniform_list` | GPUI `list` | Worst step: Ichor, `uniform_list`, `list` |
|---|---:|---:|---:|---|
| wheel | 112–125 | 470–524 | 553–582 | 242, 569, 650 |
| back | 113–128 | 488–526 | 480–506 | 246, 581, 590 |
| jump | 458–506 | 1,422–1,434 | 1,749–1,802 | 553, 1,614, 2,106 |
| type | 575–599 | 1,661–1,753 | 1,911–2,043 | 926, 1,999, 2,343 |
| hover | 91–104 | 345–398 | 350–370 | 109, 465, 407 |

| Case | Ichor | GPUI | GPUI, cached lines | Worst step: Ichor, GPUI, cached |
|---|---:|---:|---:|---|
| cells | 1,106–1,145 | 5,062–5,162 | 5,063–5,383 | 1,228, 5,574, 5,709 |
| tints | 369–408 | 1,112–1,245 | 1,244–1,377 | 442, 1,283, 1,465 |
| **one** | 359–408 | 1,196–1,279 | **341–382** | 454, 1,386, 403 |

Allocations a step: Ichor 0, and 16 in `type`, which include the growing result of the filter. GPUI 772 to 989 while scrolling, 3,194 to 4,623 for `type` and `jump`, 20,712 for `cells`, 560 for `hover`, 139 for `one` with cached lines.

The times differ by more than the instructions do. Allocations and scattered memory in GPUI would explain that, but without hardware counters this is a guess.

### Where the difference comes from

- **Scrolling:** `ui.list` draws spare rows, so its view runs in one step of five. GPUI builds and paints all visible rows in every step.
- **Hover:** the lit color is part of a style in Ichor, so the view does not run. GPUI builds the window again.
- **New text:** shaping is about half of `cells` and `jump` in both. GPUI spends 22,300 on it in `cells` and 7,300 in `jump` with `list`, Ichor 8,200 and 3,600. Without it the ratios stay about the same, 3.1 and 2.2. GPUI shapes with cosmic-text on Linux and with Core Text on a Mac, so **expect other numbers for these two on a Mac**.
- **The same text in new colors** (`tints`): both run the whole view and paint everything, and both keep layout and shaped text. GPUI builds and styles new elements for that, and sorts all primitives. Ichor compares each node with the one it has.

### Where Ichor loses, and what a fix takes

In `one`, a single text changes and Ichor still runs the view for all 500 boxes, paints all 3,000 glyphs again and plans all draw calls again. GPUI keeps 24 of 25 lines. Of the 2,701 that it has left, 1,900 go into copying the kept boxes into the new scene and sorting it. The instructions of Ichor, in thousands:

| Part | Cost | What a fix takes |
|---|---:|---|
| Glyphs of each label: atlas lookup and place (`Typesetter.set_glyphs`) | 864 | Keep the finished run of a label, and use it while its text, color, quarter pixel and the atlas epoch are the same |
| Bounds and clip of each glyph (`Scene.glyph_run`) | 968 | Keep the bounds with the run. Test single glyphs only when a clip cuts the run |
| The rest of `Ui.paint` | 1,001 | Keep the piece of the scene of a subtree that did not change |
| Draw plan (`DrawList.build`) | 1,094 | Plan again only what changed. The hardest part, because one new box can change the order |
| View and tree (`Ui.build`) | 1,033 | Let a view say what it reads, so that it is skipped when that is the same. A change to the API |

The first two rows are local changes to text painting. They would bring this case to about 3,100 at best (computed from the profile, not built) and make every other frame that shows unchanged text cheaper too. Getting clearly below GPUI needs one of the other three.

One small fix was tried in a scratch copy: `Transform.bounds` calls `std.f32.min` and `max` 26,000 times in this frame, as calls that are not inlined. A shortcut for a scale above zero without rotation saves 4.6% of `one` and 4.7% of `wheel`.

### What is not equal

- **Checked to be the same:** rows in view and scroll position, the number of boxes on the screen, and glyphs. In `jump` every glyph of the list lies within one device pixel of its counterpart, in `cells` within two. Colors were not compared.
- GPUI cuts a rounded box into 5 primitives, so it has 155 in the list where Ichor has 35. That is its own choice, for less shading on the GPU, and the GPU side is not measured.
- Ichor's last phase writes what the GPU reads. GPUI only finds the ranges of its draw calls there, and its renderer copies the data later, which is not counted. This favors GPUI.
- Draw calls cannot be compared. Without a renderer GPUI gives each glyph a texture of its own.
- The field in GPUI is the one from its `examples/input.rs`, since GPUI has none. `ui.field` can also undo and tells assistive tools its text, and it draws a focus ring. Assistive technology is off in both.
- After a key press GPUI takes nothing to be under the pointer, so the lit row is missing in `type`.
- The cached lines are work for the author of a GPUI program, who gives each cached view a size and notifies it. Ichor has no such means.
- Rust was built for x86-64-v3 like Blood, with thin LTO and one codegen unit. GPUI ran with its `test-support` feature on its test platform, because `bench-support` times every draw. Each program uses the allocator it comes with.

Not measured: the first frame, memory, larger screens with cached views, and anything on a GPU.
