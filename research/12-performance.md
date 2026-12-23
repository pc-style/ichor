# 12. Performance: measuring, budgets and what others measure

Everything here was run on Blood 0.0.19 in an 8-vCPU orb (Xeon 2.6 GHz, KVM, Linux 6.1). A claim without the word "unverified" was compiled and run; the experiment is named beside it.

## 1. Measuring guide

**Instruction counts decide, wall time only advises. Build what you ship and what you compare with `--lto full`.** On this machine the same binary can take twice as long from one run to the next, while its instruction count repeats exactly.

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
- **Without `--lto`, a change anywhere moves the cost of code it does not touch.** A merge that only changed what assistive tools are told made `place` 21% dearer, with the same number of calls (section 3).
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
| Sort, in a frame | `sort`, `sort_by` and `sort_u64` allocate | `std.slice.sort_unstable`, which did not at the sizes tried (`lab/perf-budget`) | | |
| Format a label | `"row $i ..."` | push into a reused `std.bytes.Bytes` | 660 → 141 | 36 → 7.9 |

### What costs nothing, so do not work around it

- **Bounds checks in a straight loop.** `y[i] + a * x[i]` compiled to the same vector code with and without slicing first, also when the range came from outside. A check costs about two instructions when the index comes from data, as in `ax[parent[i]]`.
- **Small functions in other packages, with `--lto full`.** In test programs of one and of many shards, plain `pub fn` leaves, a 4-compare `intersect` and an indexing accessor all inlined. In all of Ichor without `--lto` they often stay calls: `Ui.is_solid`, `Bounds.union` and `Tint ==` do in one build and not in the next. The authors of Blood saw the same (`blood/bench/ui/README.md:41`).
- **A service layer that does nothing.** 1.54 instructions per element with it and without it. Counting into a `std.cell.Cell` inside a layer costs the same as counting through a `mut` parameter.
- `@budget(max_heap_allocs: 0)` on a leaf that allocates nothing.
- `ichor.perf` while it is off. While it is on, it takes about 543 instructions a frame. (`lab/perf-cost`)

`f32` sums do not vectorize, because the compiler keeps their order: 0.65 ns per element against 0.04 for wrapping `u32`. Sum into several accumulators when it matters (unverified).

### Rules for a hot loop

1. Mark every helper that takes a closure `@inline`.
2. Put integer math that runs per element in a small `@overflow(wrap)` function, and state why it cannot overflow.
3. Bind views of a table's vectors before the loop. Mark small functions that a walk over all nodes calls `@inline(always)`, because plain `@inline` is only a hint (section 3).
4. Index by slot. Keep maps, `Vec.get` and string formatting out of the frame.
5. Prove the frame allocates nothing: warm it up, then call it through a wrapper with `@budget(max_heap_allocs: 0)`.

## 2. Ichor against GPUI

**On the CPU, Ichor needs less than GPUI in seven of eight cases, on Linux and on a Mac. On the GPU of the Mac it needs 1.8 to 3.4 times more in all eight.** The CPU case it loses is a small change on a full screen when the GPUI program wraps its parts in cached views. In a window Ichor also falls into a state in which every frame arrives 16 ms late, and GPUI does not.

`lab/perf-gpui` holds the same screens for both: Ichor at 299ba41, GPUI at 3a887c8. `run.sh` repeats the Linux part, with `LTO=full` for the second column, and `mac.sh` the other. All text is Inter at 14 points, at scale 2.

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

In all tables the two numbers for GPUI are its plain way and another one. In the first five cases that is `uniform_list`, which measures one row, and `list`, which measures each as `ui.list` does. In the last three it is one view, and a cached view around each of the 25 lines.

### Linux: from an event to a finished scene

| Case | Thousand instructions: Ichor | with `--lto full` | GPUI | Median µs: Ichor | with `--lto full` | GPUI |
|---|---:|---:|---:|---:|---:|---:|
| wheel | 1,656 | 1,455 | 3,742 / 4,278 | 124–132 | 98–106 | 491–510 / 574–625 |
| back | 1,592 | 1,400 | 3,779 / 3,773 | 127–133 | 101–107 | 511–539 / 531–533 |
| jump | 6,246 | 5,621 | 11,019 / 13,391 | 492–537 | 457–460 | 1,437–1,600 / 1,868–1,927 |
| type | 5,360 | 4,884 | 10,571 / 12,101 | 586–634 | 568–587 | 1,699–1,859 / 1,973–2,151 |
| hover | 1,199 | 1,057 | 3,234 / 3,207 | 104–109 | 83–86 | 361–393 / 386–399 |
| cells | 15,361 | 13,762 | 44,308 / 42,892 | 1,107–1,209 | 1,066–1,115 | 5,225–5,524 / 5,488–5,636 |
| tints | 5,118 | 4,484 | 9,957 / 10,266 | 425–435 | 349–354 | 1,128–1,268 / 1,326–1,403 |
| **one** | 5,005 | 4,400 | 10,159 / **2,693** | 397–425 | 348–358 | 1,323–1,408 / **362–383** |

Each step counts with the fastest of 9 runs, and the range covers three rounds. GPUI is built with thin LTO, as its release profile says, so the column without LTO is unfair to Ichor. Ichor allocates nothing, except 16 times in `type`. GPUI allocates 139 times in `one` with cached lines, 560 to 4,623 times in the others and 20,700 times in `cells`.

`type` contains the filter of the application, 1,866 in Blood and 1,227 in Rust, because `str.contains` is slower in Blood.

### Mac: with Metal, into a texture

macOS 27.3.1 on a virtual Apple M6 with 6 cores. Median µs a step, one round of three that agree within 5% on the CPU and 9% on the GPU. The CPU part includes upload and recording. The program waits for the GPU after each step. Neither side is built with more than its default: Ichor without LTO, GPUI with its release profile.

| Case | CPU: Ichor | GPUI | GPU: Ichor | GPUI | Both added: Ichor | best GPUI |
|---|---:|---:|---:|---:|---:|---:|
| wheel | 60 | 177 / 205 | 759 | 258 / 258 | 819 | 435 |
| back | 59 | 177 / 177 | 743 | 257 / 253 | 802 | 430 |
| jump | 208 | 499 / 603 | 752 | 270 / 287 | 960 | 769 |
| type | 197 | 551 / 643 | 754 | 269 / 268 | 951 | 820 |
| hover | 49 | 143 / 144 | 747 | 238 / 257 | 796 | 381 |
| cells | 476 | 1,910 / 1,892 | 925 | 520 / 519 | 1,401 | 2,411 |
| tints | 192 | 407 / 412 | 922 | 271 / 271 | 1,114 | 678 |
| one | 190 | 416 / **95** | 924 | 271 / 269 | 1,114 | 364 |

### Mac: in a window

1200 by 640 points, one step for each of 480 refreshes at 60 Hz. "Ready" is the time from the start of a step until the GPU has finished its picture, in a run of Ichor without the wait described below. "Prototypes" has both changes that this section proposes for the Mac.

| Case | CPU ms: Ichor | GPUI | GPU ms: Ichor | GPUI | Ready ms: Ichor | prototypes | best GPUI |
|---|---:|---:|---:|---:|---:|---:|---:|
| wheel | 0.52 | 1.50 / 1.77 | 2.5 | 2.2 / 2.1 | 3.4 | 2.5 | 3.8 |
| back | 0.52 | 1.54 / 1.51 | 2.5 | 2.2 / 2.2 | 3.3 | 2.3–2.5 | 3.8 |
| jump | 1.28 | 3.28 / 3.92 | 3.4 | 1.1 / 1.5 | 4.2–4.9 | 3.3–3.5 | 4.5 |
| type | 1.68 | 3.88 / 4.49 | 2.6 | 1.5 / 1.5 | 4.9 | 4.0 | 5.5 |
| hover | 0.41 | 1.08 / 1.10 | 2.5 | 1.5 / 1.5 | 3.1 | 2.3–2.5 | 2.7 |
| cells | 4.06 | 7.02 / 7.02 | 3.2 | 1.3 / 1.2 | 7.5 | 5.9–6.0 | 8.3 |
| tints | 1.76 | 3.88 / 4.25 | 3.8 | 1.5 / 1.6 | 5.8 | 4.1–4.2 | 5.6 |
| one | 1.73 | 4.01 / 1.30 | 3.3 | 1.6 / 1.6 | 5.8 | 4.1–4.2 | 3.0 |

### Where Ichor loses

1. **GPU time, in every case.** Each pixel of a box or a glyph runs the general shader, with rounded corners, borders and a loop over clips. GPUI returns a plain color for a simple box. `lab/perf-fixes/shader.patch` lets the vertex shader decide whether a box or glyph is plain. Offscreen, the median over all frames falls from 773–830 to 352–357 µs in `back`, from 989–993 to 361–366 in `cells` and from 971–992 to 358–359 in `one`. The pictures of `lab/render_metal` differ from the CPU renderer by the same amounts as before. Its large scenes do not gain: a grid takes 5,922 instead of 6,044 µs, and one with glyphs 6,397 instead of 5,661, in one noisy run each.
2. **A lasting wait for a drawable, in a window.** From some frame on, `nextDrawable` blocks the main thread for 12 to 16 ms in nearly every frame, and "ready" rises from 3–6 to about 19 ms. This hit 6 of 16 runs even without our probe. The queue of drawables is full and never drains, because a new frame is asked for as soon as one is sent. In a test, leaving out one refresh after a wait of more than half a period ended it. Only 28 long waits were left in 8,824 frames. `ichor.app` acquires its drawable in the same call, so expect it there too (not tried). GPUI acquires on another thread and puts the frame off when none is ready.
3. **CPU time in `one`, against cached views.** Ichor runs the view for all 500 boxes, paints 3,000 glyphs again and plans all draw calls again. GPUI keeps 24 of 25 lines.

The instructions of Ichor in `one`, in thousands and without LTO:

| Part | Cost | What a fix takes |
|---|---:|---|
| Glyphs of each label: atlas lookup and place (`Typesetter.set_glyphs`) | 864 | Keep the finished run of a label while its text, color, quarter pixel and the atlas epoch are the same |
| Bounds and clip of each glyph (`Scene.glyph_run`) | 968 | Keep the bounds with the run, and test single glyphs only when a clip cuts it |
| The rest of `Ui.paint` | 1,001 | Keep the piece of the scene of a subtree that did not change |
| Draw plan (`DrawList.build`) | 1,094 | Plan again only what changed. The hardest part, because one new box can change the order |
| View and tree (`Ui.build`) | 1,033 | Let a view say what it reads, so that it is skipped when that is the same. A change to the API |

The first two are local and would bring this case to about 3,100 at best (computed, not built). Getting clearly below GPUI needs one of the other three.

### What the numbers do not prove

- **When a frame reaches the glass.** The virtual display reports no time for any frame. It has no 120 Hz either, and the GPU is shared through a virtual machine, so compare the two programs and do not quote the times for a real Mac.
- **Why a step costs 4 to 14 times more CPU time in a window than offscreen,** in both programs, although the window is smaller. The cores may slow down or lose their caches between refreshes. That is a guess.
- **What `--lto full` does on a Mac.** It was measured on Linux only.
- **Equal pictures.** Rows in view, boxes on the screen and glyphs are the same, and glyphs lie within two device pixels of each other. Colors were not compared. On the Mac GPUI also emits a glyph for each space, 1,271 where Ichor has 1,113. In the list it has 155 primitives to Ichor's 35 boxes, because it cuts a rounded box into five (traced on Linux only). `cells` has 501 boxes and 3,000 glyphs in both.
- **Equal features.** The field in GPUI is the one from its `examples/input.rs`. `ui.field` can also undo and tells assistive tools its text. After a key press GPUI takes nothing to be under the pointer, so the lit row is missing in `type`.
- **Equal effort.** Cached lines are work for the author of a GPUI program, who gives each a size and notifies it. Ichor has no such means.
- **Small differences in setup.** On Linux Ichor writes what the GPU reads and GPUI does not, which favors GPUI. Offscreen on the Mac Ichor runs with `ichor.patch`, which skips reading the picture back. In the window `jump` lands 11 rows apart. GPUI runs with its `test-support` feature, and without its lower frame rate for windows in the background.

Not measured: the first frame, memory, and whole applications.

## 3. Why the phases became dearer between 972d0d5 and eb5fe7d

**Part of it was never work: the compiler inlined other functions. The rest is five features, and small changes took most of it back in input and place.** `bench/` of today ran with `--lto full` on every merge that touched the framework, and on 22 of them also without. From one of those 22 to the next, 38% of all phases moved by more than 3% without LTO, up and down. With it 12% did, most of them `place`, which jumps between two levels 7% apart.

| Phase, thousand instructions | Default build | `--lto full` | What the extra work buys |
|---|---:|---:|---|
| Input of `scroll-code` | 296 → 580 | 159 → 441 | A disabled control keeps the focus (f0af5b6), and modals and menus hold it (68a7465) |
| View of `settings-same` | 3,566 → 3,811 | 2,940 → 3,293 | Layers (68a7465), an own pointer shape (1172f00), a choice of how a button gets the focus (a0ab31f), colors for disabled controls (6b0dbf2) |
| Place of `settings-scroll` | 1,476 → 1,652 | 1,017 → 1,136 | Layers above the rest (68a7465) |
| Paint of `settings-same` | 2,582 → 2,708 | 1,994 → 2,023 | Nothing: all but 1.5% was inlining |

- **Input** is one function. `Ui.list_controls` visits all 2,202 nodes whenever a row comes or goes, and went from 133 to 262 instructions a node. It asked of each node whether it is disabled (78), and only then whether it has the focus, which one node can have. It also looked for scopes (33), though only a layer opens one.
- **View** compares each node's style with the last one, field by field with a branch for each: 143 instructions a node. Every feature above added a field.
- **Place** copied each node to read a few fields, and asked three times whether it is in the tree.

Input and place are fixed in `pkg/ichor`. Measured against fe3ed2f with `--lto full`, in thousand instructions:

| Phase | `scroll-code` | `settings-scroll` | `deep-change` |
|---|---:|---:|---:|
| Input | 504 → 192 | | |
| Place | 553 → 401 | 1,145 → 967 | 1,281 → 929 |

- **Input asks the rare questions first:** which node has the focus, and whether a layer or a modal is open at all. It had cost 373 before the merge of the controls (58cadc3), which changed nothing in it: the compiler only stopped inlining three helpers.
- **Its cost no longer is nodes times lists.** `list_controls` asked every list about every node. Now the lists around the current node are a stack. On f30887d, a program with 2,000 rows in 200 lists took 231 million instructions instead of 808, and with all rows in one list 183 instead of 201.
- **The old and new walks agree.** Both ran side by side in all tests of the workspace and stopped at the first difference. Two lists that end at the same place now end innermost first.

- **`@inline(always)` keeps such costs in place, `@inline` does not.** With `@inline` on the helpers of both walks, a change to the style comparison moved input by 29% and place by 14%. With `@inline(always)` it moved them by at most 1.3%. Use it for a small function that a walk over all nodes calls.

**For the view there is a proposal, not in `pkg/ichor` yet.** A handwritten comparison without branches saves 9% of it, but nothing notices when a new field is missing in it. `Node` got two while this was being measured (`closes`, `part`), and Blood 0.0.19 accepts a pattern that leaves fields out. `lab/perf-differs` has a trait whose `@deriver` writes the comparison from the list of fields, so none can be missing. On `Style`, `Node` and `Tint` it takes the view of `settings-same` from 3,342 to 3,088 and that of `scroll-code` from 1,405 to 1,301. The order matters: numbers and colors joined first, enums and flags after. With all of them in one chain it saved 1%.

**`--lto full` gives more than these fixes.** It makes a frame 9% to 26% cheaper over the twelve workloads. A build of `bench/` from an empty cache takes 26 to 33 s with full LTO, 6 to 19 s with thin and 5 to 11 s without. Thin LTO gives most of the gain but was not checked for stability.

`bench/` therefore builds with `--lto full` now and reports a phase only when it got more than 3% dearer. The smaller changes are in its table.

## 4. Budgets for 120 Hz

A frame has 8.3 ms, and a picture that should appear at the next refresh needs the CPU and the GPU one after the other. **The framework gets 4.1 ms of CPU time, the application 1.2, the GPU 2.0, and 1.0 stays free** for the spread between frames.

The budgets are in instructions, because those can be checked in an orb. In a window on the Mac a million of them, counted on Linux, took 0.27 to 0.35 ms, so 12 million fit into 4.1 ms. Offscreen the same steps took six to nine times less. If a real Mac does not slow down in a window, there is far more room.

| Phase | Budget, thousands | Highest at 0dbf6e8 | Where |
|---|---:|---:|---|
| Input | 500 | **503** | `scroll-code` |
| View | 3,500 | 3,310 | `settings-flip`, 5,283 nodes |
| Layout | 1,000 | **1,015**, and **16,511** | `settings-narrow`, and `resize` |
| Place | 1,200 | **1,342** | `deep-change`, 5,102 nodes |
| Paint | 4,000 | **6,305** | `scroll-code`, 100 lines of 20 spans |
| Encode | 1,800 | **2,663** | `scroll-code` |

- The shares follow what the 5,283-node screen and the code editor need now. Paint is set where the two local fixes of section 2 should bring it. Encode needs the cheaper draw plan of the same table.
- `scroll-code` takes 11.7 million in all and just fits. `resize` lays out 200 cards of wrapped text anew in every frame and does not fit.
- The GPU now takes 2.5 to 3.8 ms in a window. With the shader patch it takes 1.5 to 2.2.
- Nothing enforces these budgets. `bench/` compares with its baseline only.

## 5. How the others measure

**None of the three counts the time of the GPU, which is where Ichor does worst.** So their numbers cannot show that a frame is fast.

- **GPUI** builds both revisions once and runs them in turns (`gpui/script/gpui-bench-compare`). It judges by retired instructions and refuses to run without hardware counters, so not in an orb. Encoding and submission count, the work of the GPU does not. Its `dashboard_table` with 30 refreshes takes 5.15 ms here, and only 0.63 of that is the draw. The rest is the GPU in software.
- **Rune** reports the CPU time of the main thread from the wheel event to the draw list (`rune/research/29-scroll-frame-cpu.md`). Report 33 measures real applications, which nobody else does, but on a Mac with a load of 6 to 20. Its 3.25 ms and 20,594 allocations for a tree of 5,283 nodes come from Apple hardware and must not be set beside our times from an orb.
- **`pkg/ui`** checks instructions, allocations and a digest of the picture, and builds the whole pipeline so that calls between shards count (`blood/bench/ui/README.md:41`). Its largest tree has 2,505 nodes and its text is outlines. Its unchanged 5,283-node screen takes 2.46 ms here (`research/02-pkg-ui.md`), against 0.37 to 0.39 for `settings-same`. That one has no controls of `pkg/ui` in it and does not tell assistive tools anything, so the ratio is not a fair one.
