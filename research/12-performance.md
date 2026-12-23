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
| A call repeated in each branch | `if a.right() < b.right() { a.right() } else { b.right() }` | bind both to locals first (`Rect.intersect`) | 17.0 → 12.3 per call of `Ui.shows` | |
| A rare path that is inlined into a hot loop | `Ui.over_layers`, for open menus | `@inline(never)` on it | 3% to 4% of paint and place | |
| Format a label | `"row $i ..."` | push into a reused `std.bytes.Bytes` | 660 → 141 | 36 → 7.9 |

### What costs nothing, so do not work around it

- **Bounds checks in a straight loop.** `y[i] + a * x[i]` compiled to the same vector code with and without slicing first, also when the range came from outside. A check costs about two instructions when the index comes from data, as in `ax[parent[i]]`.
- **Small functions in other packages, with `--lto full`.** In test programs of one and of many shards, plain `pub fn` leaves, a 4-compare `intersect` and an indexing accessor all inlined. In all of Ichor without `--lto` they often stay calls: `Ui.is_solid`, `Bounds.union` and `Tint ==` do in one build and not in the next. The authors of Blood saw the same (`blood/bench/ui/README.md:41`).
- **A service layer that does nothing.** 1.54 instructions per element with it and without it. Counting into a `std.cell.Cell` inside a layer costs the same as counting through a `mut` parameter.
- `@budget(max_heap_allocs: 0)` on a leaf that allocates nothing.
- `ichor.perf` while it is off. While it is on, it takes 525 instructions a frame with `--lto full` and 581 without. (`lab/perf-cost`)

`f32` sums do not vectorize, because the compiler keeps their order: 0.65 ns per element against 0.04 for wrapping `u32`. Sum into several accumulators when it matters (unverified).

### Rules for a hot loop

1. Mark every helper that takes a closure `@inline`.
2. Put integer math that runs per element in a small `@overflow(wrap)` function, and state why it cannot overflow.
3. Bind views of a table's vectors before the loop. Mark small functions that a walk over all nodes calls `@inline(always)`, because plain `@inline` is only a hint (section 3).
4. Index by slot. Keep maps, `Vec.get` and string formatting out of the frame.
5. Prove the frame allocates nothing: warm it up, then call it through a wrapper with `@budget(max_heap_allocs: 0)`.

## 2. Ichor against GPUI

**On the CPU, Ichor needs 14% to 51% of the instructions of GPUI, and as many in the one case where the GPUI program caches its views. On the GPU it needs 1.5 to 2 times more in all eight cases, and all of that is pixels of boxes.** In a window its picture is ready before the one of GPUI in every case, unless it falls into a state in which every frame arrives 16 ms late. GPUI has no such state.

`lab/perf-gpui` holds the same screens for both: Ichor at 3a7a19b with `--lto full`, GPUI at 3a887c8 with its release profile, which has thin LTO. `run.sh` repeats the Linux part and `mac.sh` the other. All text is Inter at 14 points, at scale 2.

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

### The CPU, from an event to what the GPU gets

| Case | Linux, thousand instructions: Ichor | GPUI | Linux, median µs: Ichor | GPUI | Mac, median µs: Ichor | GPUI |
|---|---:|---:|---:|---:|---:|---:|
| wheel | 901 | 3,743 / 4,278 | 53 | 466–574 / 547–555 | 30 | 178 / 206 |
| back | 829 | 3,780 / 3,772 | 53 | 497–534 / 480–488 | 28 | 178 / 178 |
| jump | 5,628 | 11,020 / 13,387 | 412–415 | 1,428–1,560 / 1,723–1,732 | 180 | 519 / 623 |
| type | 4,534 | 10,576 / 12,104 | 484–528 | 1,686–1,701 / 1,890–2,060 | 164 | 576 / 659 |
| hover | 459 | 3,235 / 3,206 | 33–36 | 349–354 / 351–361 | 20 | 144 / 144 |
| cells | 13,918 | 44,311 / 42,897 | 999–1,096 | 5,057–5,124 / 4,982–5,026 | 427 | 1,983 / 1,993 |
| tints | 2,834 | 9,963 / 10,272 | 181–198 | 1,117–1,128 / 1,249–1,269 | 90 | 422 / 426 |
| **one** | 2,728 | 10,164 / **2,694** | 176–192 | 1,187–1,272 / 340–359 | 90 | 434 / **96** |

Each step counts with the fastest of 9 runs. The Linux ranges cover three rounds, and two rounds on the Mac agree within 4%. The Mac (macOS 27.3.1 on a virtual Apple M6 with 6 cores) includes upload and recording. `type` contains the filter of the application, 1,776 in Blood and 1,227 in Rust.

In `one`, Ichor runs the view for all 500 boxes and plans all draw calls again, and GPUI keeps 24 of 25 lines. Of the 2,728, the plan takes 1,171, the view and its layout 873 and paint 684. A cheaper plan would gain the most, also in `scroll-code`.

### The GPU, for one picture

Median µs on the Mac, with each picture drawn 64 times in one command buffer (`mac.sh gpu` and `split`). The parts come from copies that draw nothing, or draw everything outside of the picture. GPUI is its plain way, and the other differs by at most 2.4 µs.

| Case | All: Ichor | GPUI | Pass alone | Vertices | Pixels |
|---|---:|---:|---:|---:|---:|
| wheel | 122 | 61 | 50 / 50 | 3 / 9 | 70 / 2 |
| back | 122 | 61 | 50 / 50 | 3 / 9 | 70 / 2 |
| jump | 122 | 61 | 50 / 51 | 3 / 9 | 69 / 2 |
| type | 123 | 61 | 49 / 50 | 2 / 10 | 72 / 2 |
| hover | 123 | 61 | 50 / 50 | 3 / 9 | 70 / 2 |
| cells | 114 | 74 | 51 / 52 | 3 / 11 | 61 / 11 |
| tints | 114 | 72 | 49 / 51 | 3 / 9 | 62 / 13 |
| one | 114 | 70 | 51 / 50 | 1 / 9 | 62 / 11 |

**A single picture gives a wrong answer here.** Drawn once, `cells` took 319 µs in Ichor and 518 in GPUI. Drawn 8 times they were equal, and at 64 GPUI needs a third less. The likely reason is that a GPU with little to do lowers its clock, which we cannot read. At 64 three rounds of `back`, `cells` and `one` agreed within 0.7 µs.

**Three changes to the shaders took the time from 551 to 122 µs** in the lists and from 714 to 114 in the boxes:

| Change | Lists | Boxes |
|---|---:|---:|
| Before | 551 | 714 |
| The vertex shader decides whether a box is plain, and then every pixel is one color | 177 | 181 |
| The same for a glyph: read one texel, times one color | 147 | 146 |
| The general code moves into functions that are not inlined | 122 | 114 |

The pictures of `lab/render_metal` differ from the CPU renderer by as much as before, at most 1 of 255, in 14 scenes. A clip that ends between pixels, a rounded clip around plain boxes and a group with opacity are among them.

**What is left has two causes, each found by leaving it out.** A pixel pays for the general code in its shader even when that code does not run. And all boxes are blended, so the GPU also shades what a later box covers. GPUI draws opaque boxes first, front to back with a depth buffer.

| | Lists | cells | tints | one |
|---|---:|---:|---:|---:|
| Now | 122 | 114 | 114 | 114 |
| No general code in the shader of boxes | 68 | 98 | 98 | 98 |
| Boxes not blended | 81 | 65 | 66 | 66 |
| Both | 60 | 62 | 63 | 64 |
| GPUI | 61 | 74 | 72 | 70 |

"Both" is a lower bound, because it draws the 30 rounded icons of the lists wrongly. The plan is to give plain, opaque boxes batches and a pipeline of their own.

### In a window on the Mac

1200 by 640 points, one step for each of 480 refreshes at 60 Hz. "Ready" is the time from the start of a step until the GPU has finished its picture. Four rounds, three of them at efd3dbd with the shaders of 3a7a19b. For Ichor only runs without the wait described below count.

| Case | CPU ms: Ichor | GPUI | Ready ms: Ichor | best GPUI |
|---|---:|---:|---:|---:|
| wheel | 0.4 | 1.5 / 1.8 | 2.1–2.5 | 3.8–3.9 |
| back | 0.4 | 1.5 / 1.5 | 2.3–2.5 | 3.9 |
| jump | 1.2 | 3.3 / 3.9 | 2.9–3.0 | 4.4–4.5 |
| type | 1.5–1.7 | 3.9 / 4.5 | 3.9–4.0 | 5.4–5.5 |
| hover | 0.2 | 1.1 / 1.1 | 1.9–2.6 | 2.7 |
| cells | 3.7–3.9 | 7.0 / 7.0 | 5.4–6.1 | 8.1–8.3 |
| tints | 0.9 | 3.9 / 4.3 | 2.6–2.9 | 5.6 |
| one | 0.9 | 4.0 / 1.3 | 2.6–2.7 | 3.0 |

The GPU takes 1.4 to 1.7 ms for Ichor and 1.0 to 2.3 for GPUI. That is the clock again, and says little about the work.

**In 7 of 32 runs Ichor fell into a lasting wait for a drawable.** From some frame on, `nextDrawable` blocks the main thread for 12 to 16 ms in nearly every frame, and "ready" rises to 17 to 18 ms. The queue of drawables is full and never drains, because a new frame is asked for as soon as one is sent. In a test, leaving out one refresh after a wait of more than half a period ended it. `lab/perf-gpui` has a frame loop of its own, so this says nothing about `ichor.app`. GPUI acquires on another thread and puts the frame off when none is ready.

### What the numbers do not prove

- **When a frame reaches the glass.** The virtual display reports no time for any frame. It has no 120 Hz either, and the GPU is shared through a virtual machine, so compare the two programs and do not quote the times for a real Mac.
- **Why a step costs 4 to 14 times more CPU time in a window than offscreen,** in both programs, although the window is smaller. The cores may slow down or lose their caches between refreshes. That is a guess.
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

Input and place are fixed in `pkg/ichor`. Against fe3ed2f, input of `scroll-code` went from 504 to 192 thousand instructions, and place from 1,145 to 967 in `settings-scroll`.

- **Input asks the rare questions first:** which node has the focus, and whether a layer or a modal is open at all. It had cost 373 before the merge of the controls (58cadc3), which changed nothing in it: the compiler only stopped inlining three helpers.
- **Its cost no longer is nodes times lists.** `list_controls` asked every list about every node. Now the lists around the current node are a stack. On f30887d, a program with 2,000 rows in 200 lists took 231 million instructions instead of 808, and with all rows in one list 183 instead of 201.
- **The old and new walks agree.** Both ran side by side in all tests of the workspace and stopped at the first difference.
- **`@inline(always)` keeps such costs in place, `@inline` does not.** With `@inline` on the helpers of both walks, a change to the style comparison moved input by 29% and place by 14%. With `@inline(always)` it moved them by at most 1.3%. Use it for a small function that a walk over all nodes calls. A phase can still move by 5% when nothing in it changed. Compare the two callgrind files by function then: as many calls as before, with more instructions in each, in a function whose code is the same, is the compiler and not work. Callgrind also counts the calls of the warm-up, here five times too many, but not its instructions.

**The view compares nodes with a function that the compiler writes** (`pkg/ichor/differs.blood`). A trait names a `@deriver`, which makes the comparison from the list of fields, so none can be missing. That was the risk of a handwritten one: `Node` and `Style` got four new fields while this was being measured, and Blood 0.0.19 accepts a pattern that leaves fields out. The view of `settings-same` went from 3,355 to 3,106 and that of `scroll-code` from 1,410 to 1,307. The order matters: numbers and colors joined first, enums and flags after. With all of them in one chain it saved 1%.

**`--lto full` gives more than these fixes.** It makes a frame 9% to 26% cheaper over the twelve workloads of that time. On the Mac it takes 7% to 17% off the CPU part of the eight cases of section 2, and thin LTO 7% to 13%. A build of `bench/` from an empty cache takes 26 to 33 s with full LTO, 6 to 19 s with thin and 5 to 11 s without. Thin LTO gives most of the gain but was not checked for stability.

`bench/` therefore builds with `--lto full` now and reports a phase only when it got more than 3% dearer. The smaller changes are in its table.

## 4. Budgets for 120 Hz

A frame has 8.3 ms, and a picture that should appear at the next refresh needs the CPU and the GPU one after the other. **The framework gets 4.1 ms of CPU time, the application 1.2, the GPU 2.0, and 1.0 stays free** for the spread between frames.

The budgets are in instructions, because those can be checked in an orb. In a window on the Mac a million of them, counted on Linux, took 0.21 to 0.34 ms in the cases with more than two million, so 12 million fit into 4.1 ms. Offscreen the same steps took 7 to 13 times less. If a real Mac does not slow down in a window, there is far more room.

| Phase | Budget, thousands | Highest at 38e2755 | Where |
|---|---:|---:|---|
| Input | 500 | 183 | `scroll-code` |
| View | 3,500 | 3,236 | `settings-flip`, 5,283 nodes |
| Layout | 1,000 | 992, and **1,204** | `settings-narrow`, and `resize` |
| Place | 1,200 | 1,010 | `settings-scroll` |
| Paint | 2,500 | 1,696 | `scroll-code`, 100 lines of 20 spans |
| Encode | 3,000 | 2,456 | `scroll-code` |

- The shares follow what the 5,283-node screen and the code editor need now. Paint had 4,000 and encode 1,800 before a label kept its glyphs from one picture to the next.
- `scroll-code` takes 6.2 million in all. `resize` has 200 wrapped paragraphs and is 20% over for layout, 0.89 million of it for breaking lines. It took 17.2 million before 38e2755, and 92% of that was shaping, of 37 paragraphs a frame that had all been shaped before. Layout asks for a paragraph only when its lines break elsewhere, and `TextCache` dropped a text two frames after its last use. Now texts stay until all of them weigh too much, at about 5 MB. A page with more wrapped text than that, about 110,000 letters, is as dear as before: 800 such cards take 66 million. GPUI keeps the shapes, because it asks for every text in every frame (read in `text_system/line_layout.rs`, not measured).
- The GPU takes 1.4 to 1.7 ms in a window, at a clock that is probably low.
- Nothing enforces these budgets. `bench/` compares with its baseline only.

## 5. How the others measure

**None of the three counts the time of the GPU, the one place where Ichor needs more than GPUI.** So their numbers cannot show that a frame is fast.

- **GPUI** builds both revisions once and runs them in turns (`gpui/script/gpui-bench-compare`). It judges by retired instructions and refuses to run without hardware counters, so not in an orb. Encoding and submission count, the work of the GPU does not. Its `dashboard_table` with 30 refreshes takes 5.15 ms here, and only 0.63 of that is the draw. The rest is the GPU in software.
- **Rune** reports the CPU time of the main thread from the wheel event to the draw list (`rune/research/29-scroll-frame-cpu.md`). Report 33 measures real applications, which nobody else does, but on a Mac with a load of 6 to 20. Its 3.25 ms and 20,594 allocations for a tree of 5,283 nodes come from Apple hardware and must not be set beside our times from an orb.
- **`pkg/ui`** checks instructions, allocations and a digest of the picture, and builds the whole pipeline so that calls between shards count (`blood/bench/ui/README.md:41`). Its largest tree has 2,505 nodes and its text is outlines. Its unchanged 5,283-node screen takes 2.46 ms here (`research/02-pkg-ui.md`), against 0.37 to 0.39 for `settings-same`. That one has no controls of `pkg/ui` in it and does not tell assistive tools anything, so the ratio is not a fair one.
