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
- **Without `--lto`, a change anywhere moves the cost of code it does not touch.** A merge that only changed what assistive tools are told made `place` 21% dearer, with the same number of calls. With `--lto full` it still happens to small functions: packages that nothing uses moved a phase by up to 6% (section 3).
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
| A small function that a walk calls for every node | `Ui.shows` for paint, `Layout.rect` for place, `settle` and `offset` for layout | `@inline(always)` on it | 10% to 14% of paint, 7% of place, and 7% and 5% of layout, in the settings screens | |
| A call repeated in each branch | `if a.right() < b.right() { a.right() } else { b.right() }` | bind both to locals first (`Rect.intersect`) | 17.0 → 12.3 per call of `Ui.shows` | |
| A rare path that is inlined into a hot loop | `Ui.over_layers`, for open menus, and `Ui.only_holds`, for the node with the focus ring | `@inline(never)` on it | 3% to 4% of paint and place, and 1% of paint | |
| Search a short list for every node | `hover.contains(node)` for each control | first ask a `u64` with a bit for each slot in the list (`Input.hovers`) | 28 → 6.8 per control, on a page of controls that scrolls under the pointer | |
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

**On the CPU, Ichor needs 10% to 47% of the instructions of GPUI, and 92% in the one case where the GPUI program caches its views. On the GPU it needs 11% to 16% less than GPUI for the three screens of boxes, and still 7% to 8% more for the five of lists.** In a window its picture is ready first in every case.

`lab/perf-gpui` holds the same screens for both: Ichor at e01fb02 with `--lto full`, GPUI at 3a887c8 with its release profile, which has thin LTO. All numbers are from Dec 23, with one build of each program per machine. `run.sh` repeats the Linux part and `mac.sh` the other. All text is Inter at 14 points, at scale 2.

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
| wheel | 712 | 3,743 / 4,278 | 34–35 | 484–504 / 576–597 | 22 | 183–184 / 212–213 |
| back | 526 | 3,780 / 3,773 | 34–37 | 476–533 / 498–504 | 21 | 184–187 / 184 |
| jump | 5,144 | 11,020 / 13,391 | 399–406 | 1,398–1,576 / 1,755–1,916 | 177–178 | 522–525 / 629–632 |
| type | 3,138 | 10,574 / 12,103 | 299–325 | 1,645–1,787 / 1,925–2,084 | 93–95 | 570–578 / 662–665 |
| hover | 335 | 3,235 / 3,207 | 25–28 | 356–386 / 360–407 | 16–17 | 148–150 / 148–149 |
| cells | 13,549 | 44,312 / 42,897 | 989–1,088 | 5,182–5,441 / 5,080–5,283 | 415–416 | 1,974–1,996 / 1,972–1,996 |
| tints | 2,618 | 9,963 / 10,272 | 160–182 | 1,153–1,316 / 1,243–1,270 | 78 | 425–427 / 431–433 |
| one | 2,491 | 10,164 / **2,694** | 154–168 | 1,237–1,338 / 348–381 | 77–78 | 435–438 / 99 |

Each step counts with the fastest of 9 runs, and the ranges cover three rounds. The Mac (macOS 27.3.1 on a virtual Apple M6 with 6 cores) includes upload and recording.

### The GPU, for one picture

Median µs on the Mac, with each picture drawn 64 times in one command buffer (`mac.sh gpu`). "All" is the range over three rounds, in which both programs took turns within 20 minutes. An earlier session on another Mac gave the same times for GPUI, 61 for the lists and 70 to 74 for the boxes. The parts come from one run of copies that draw nothing, draw everything outside of the picture, or leave out glyphs or boxes (`mac.sh split`), and vary by about 2. They are for GPUI's plain way.

| Case | All: Ichor | GPUI | Pass alone | Vertices | Pixels | Boxes alone | Glyphs alone |
|---|---:|---:|---:|---:|---:|---:|---:|
| wheel | 65.1–65.2 | 60.7–60.8 / 60.8–60.9 | 53 / 52 | 1 / 7 | 12 / 2 | 63 / 59 | 52 / 59 |
| back | 65.2 | 60.8–60.9 / 60.8–60.9 | 50 / 50 | 3 / 9 | 12 / 2 | 63 / 59 | 52 / 59 |
| jump | 65.7–65.8 | 61.2–61.3 / 61.2 | 51 / 52 | 3 / 7 | 13 / 2 | 64 / 60 | 58 / 60 |
| type | 65.9 | 61.2 / 61.1–61.5 | 51 / 52 | 3 / 7 | 13 / 2 | 64 / 59 | 52 / 60 |
| hover | 65.7–65.9 | 60.9–61.0 / 60.9–61.2 | 50 / 50 | 3 / 9 | 12 / 2 | 64 / 59 | 52 / 59 |
| cells | 62.4–62.5 | 73.8–73.9 / 73.8–74.0 | 51 / 52 | 5 / 10 | 6 / 11 | 59 / 63 | 55 / 66 |
| tints | 62.2–62.3 | 70.0 / 70.0–70.1 | 50 / 50 | 2 / 9 | 10 / 11 | 59 / 60 | 54 / 62 |
| one | 62.4–62.5 | 70.2–70.3 / 70.0–70.2 | 51 / 48 | 2 / 11 | 10 / 11 | 59 / 60 | 54 / 62 |

**A single picture gives a wrong answer here.** `cells` takes 268 µs in Ichor and 517 in GPUI then, and `wheel` 242 and 259. The likely reason is that a GPU with little to do lowers its clock, which we cannot read.

**Five changes took the time from 551 to 65 µs** in the lists and from 714 to 62 in the boxes. The first four rows come from an earlier session on another Mac:

| Change | Lists | Boxes |
|---|---:|---:|
| Before | 551 | 714 |
| The vertex shader decides whether a box is plain, and then every pixel is one color | 177 | 181 |
| The same for a glyph: read one texel, times one color | 147 | 146 |
| The general code moves into functions that are not inlined | 122 | 114 |
| Plain, opaque boxes get batches and a pipeline of their own, without blending (c1621ae) | 102 | 62 |
| A large box with a border or round corners is drawn in parts, with a plain middle (892f7c3) | 65 | 62 |

The last two follow from what leaving things out showed. A pixel pays for the general code in its shader even when that code does not run: without it, the lists took 68 µs instead of 122. And while boxes are blended, the GPU also shades what a later box covers: without blending, the boxes took 65 instead of 114. `research/05-rendering.md` describes both and compares the pictures.

### In a window on the Mac

1200 by 640 points, one step for each of 480 refreshes at 60 Hz, three rounds. "Ready" is the time from the start of a step until the GPU has finished its picture. For Ichor only frames that did not wait as described below count.

| Case | CPU ms: Ichor | GPUI | Ready ms: Ichor | best GPUI |
|---|---:|---:|---:|---:|
| wheel | 0.3 | 1.5 / 1.7 | 1.9–2.3 | 3.8–3.9 |
| back | 0.3 | 1.5 / 1.5 | 1.9–2.3 | 3.8 |
| jump | 1.2 | 3.2–3.3 / 3.8–3.9 | 2.9–3.0 | 4.3–4.6 |
| type | 0.8–1.0 | 3.8 / 4.3–4.4 | 2.4–2.7 | 5.4–5.5 |
| hover | 0.2 | 1.1 / 1.1 | 1.9–2.3 | 2.7 |
| cells | 3.8–3.9 | 7.0 / 7.0–7.2 | 5.4 | 8.2–8.3 |
| tints | 0.5–0.9 | 1.7–3.9 / 4.1–4.3 | 2.0–2.5 | 3.4–5.5 |
| one | 0.9 | 4.0 / 1.3 | 2.5 | 3.0 |

**In 15 of 24 runs Ichor fell into a lasting wait for a drawable, and GPUI in none.** `nextDrawable` then blocks the main thread for 12 to 16 ms in nearly every frame, and "ready" rises to 15 to 18 ms. The queue of drawables is full and never drains, because each refresh asks for a new frame. `ichor.app` leaves out one refresh after such a wait, and there it does not last (`research/05-rendering.md`). `lab/perf-gpui` had a loop of its own without that. It now does the same, which no Mac has run yet (unverified).

### What Ichor does worse

- **Lists on the GPU, by 4 to 5 µs a picture.** Pixels take 12 to 13 µs and in GPUI 2, and vertices save only 4 to 6 of that. The pixels are those of boxes: without any glyphs Ichor still takes 63 to 64. What runs the general shader there is the edge of the search field and 30 rounded icons. Which of the two costs more was not measured.
- **One change costs as much as a full view.** In `one`, Ichor runs the view for all boxes and plans all draw calls again. GPUI skips the view, the layout and the text of every line that is cached, but its author has to give each line a size and notify it, and Ichor has no such means. **A larger board does not turn this against Ichor.** With 2,000 boxes in 100 lines Ichor takes 10.1 million instructions and GPUI with cached lines 12.0, and with 5,000 boxes 25.5 and 31.6 (Linux, ab96e3e). There GPUI puts all boxes and glyphs in order again, 7.3 and 19.8 million, also those of cached lines.
- **The draw plan is not on this list.** Ichor spends 948 thousand instructions on it in `one` and 200 in `wheel`. GPUI looks for overlaps and sorts as well, while it builds its scene. That and its last walk over the finished lists take 1,619 and 478, with cached lines too.
- **Steps are less even.** The slowest twentieth of the steps of `wheel` takes 4 times the median, because the view runs in one step of five, to add rows. The slowest step still takes a third of GPUI's median.
- **The filter in `type`** is the application's own code: 1,776 thousand instructions in Blood and 1,227 in Rust.

### What the numbers do not prove

- **When a frame reaches the glass.** The virtual display reports no time for any frame. It has no 120 Hz either, and the GPU is shared through a virtual machine, so compare the two programs and do not quote the times for a real Mac.
- **Why a step costs 4 to 15 times more CPU time in a window than offscreen,** in both programs, although the window is smaller. The cores may slow down or lose their caches between refreshes. That is a guess.
- **Equal pictures.** Rows in view, boxes on the screen and glyphs are the same, and glyphs lie within two device pixels of each other. Colors were not compared. On the Mac GPUI also emits a glyph for each space, 1,271 where Ichor has 1,113. In the list it has 155 primitives to Ichor's 35 boxes, because it cuts a rounded box into five (traced on Linux only).
- **Equal features.** The field in GPUI is the one from its `examples/input.rs`. `ui.field` can also undo and tells assistive tools its text. After a key press GPUI takes nothing to be under the pointer, so the lit row is missing in `type`.
- **Small differences in setup.** Offscreen on the Mac Ichor runs with `ichor.patch`, which skips reading the picture back. In the window `jump` lands 11 rows apart. GPUI runs with its `test-support` feature, and without its lower frame rate for windows in the background.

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
- **Thirteen more small functions got the attribute, and frames got up to 5.6% cheaper.** Layers also got a comparison of their own. `main` a30d2eb and the same with them were built four times each, as they are and with three sets of small packages that nothing uses. Such packages alone moved a phase by up to 6%, mostly because other functions became calls. Why the compiler changes its mind is not known. With the attributes, place takes 7% to 8% less, the view of `settings-same` 7%, layout of `settings-narrow` 7%, and paint of `scroll-code` 7%. Paint of `deep-change` takes 0.5% more, and layout of `drag-divider` up to 1.8%. Not every small function gains: `Ui.close` made the code 9% larger for 2% of the view, and `Ui.is_off` made paint 1.5% dearer.
- **The merges of the controls, the editor and VoiceOver (0ac1e24 to 31e7351) made frames up to 1.3% dearer, and four small changes took back more.** Only paint of the settings screens and of `deep-change` clearly rose, by about 2%. `Ui.tint` got a check of what a drag holds (c11de57), and the check for a focused node that gets no ring got longer, inside the loop over all nodes. The gain comes from elsewhere. Paint searched the hovered path for 480 nodes a frame, already at 0ac1e24, and now asks one word first: 11 to 27 thousand less, and 35 to 51 while something is hovered. The branch that opens a clip for nodes that scroll now contains all of that work, and the other nodes only store their scope: 22 to 33 less. The check for the ring is a call now (`Ui.only_holds`): 1 to 10 less. Paint of the settings screens takes 3% to 6% less than on 31e7351, and 1.4% to 4% less than on 0ac1e24. On a page of 60 rows of controls (a scratch program) it went from 477 to 487 and then to 448 thousand, and the view from 1,133 to 1,170 and then, with `mark` inlined, to 1,138. The other rises were flips of the compiler: encode of `springs` takes 346, 355 or 359 thousand on both commits, depending on packages that nothing uses. Layout of `type-file` went from 20.6 to 21.7 the same way. **Typing did not get dearer.** The input of `type` takes 3.6 to 3.8 thousand on all these commits, and that of `type-file` went from 125 to 123. Input of `settings-scroll-1.5x` rose by up to 9% against ab1fc63, which is 250 to 400 instructions a step in `Ui.follow`, `Ui.handle` and `Input.settle`, or 0.02% of the frame.
- **Editors that scroll sideways (c72044d) made place 1% to 3% dearer in nearly every screen,** because the clip of a node that scrolls now leaves room for line numbers, and that code stood in the loop over all nodes. As a call it was dearer still. In the branch that only nodes that scroll reach, place takes 1.4% to 4% less than before the merge.

**The view compares nodes with a function that the compiler writes** (`pkg/ichor/differs.blood`). A trait names a `@deriver`, which makes the comparison from the list of fields, so none can be missing. That was the risk of a handwritten one: `Node` and `Style` got four new fields while this was being measured, and Blood 0.0.19 accepts a pattern that leaves fields out. The view of `settings-same` went from 3,355 to 3,106 and that of `scroll-code` from 1,410 to 1,307. The order matters: numbers and colors joined first, enums and flags after. With all of them in one chain it saved 1%.

**`--lto full` gives more than these fixes.** It makes a frame 9% to 26% cheaper over the twelve workloads of that time. On the Mac it takes 7% to 17% off the CPU part of the eight cases of section 2, and thin LTO 7% to 13%. A build of `bench/` from an empty cache takes 26 to 33 s with full LTO, 6 to 19 s with thin and 5 to 11 s without. Thin LTO gives most of the gain but was not checked for stability.

`bench/` therefore builds with `--lto full` now and reports a phase only when it got more than 3% dearer. The smaller changes are in its table.

## 4. Budgets for 120 Hz

A frame has 8.3 ms, and a picture that should appear at the next refresh needs the CPU and the GPU one after the other. **The framework gets 4.1 ms of CPU time, the application 1.2, the GPU 2.0, and 1.0 stays free** for the spread between frames.

The budgets are in instructions, because those can be checked in an orb. In a window on the Mac a million of them, counted on Linux, took 0.24 to 0.36 ms in the cases with more than two million, and 0.17 in one of 14 runs. So the 11.7 million of all budgets together take 2.8 to 4.2 ms, at worst 0.1 more than the framework's share. Offscreen the same steps took 7 to 12 times less. If a real Mac does not slow down in a window, there is far more room.

| Phase | Budget, thousands | Highest at 0c635d7 | Where |
|---|---:|---:|---|
| Input | 500 | 190 | `scroll-code` |
| View | 3,500 | 3,027 | `settings-flip`, 5,283 nodes |
| Layout | 1,000 | **1,352**, then 915 | `drag-divider`, then `resize` |
| Place | 1,200 | 929 | `settings-scroll` |
| Paint | 2,500 | 1,495 | `scroll-code` |
| Encode | 3,000 | 472 | `scroll-code`, 100 lines of 20 spans |

- The shares follow what the 5,283-node screen and the code editor needed. Encode has six times what it uses since boxes got batches of their own and most glyphs take no slots, and layout too little.
- **`drag-divider` is 35% over the budget for layout,** and that is the work the case asks for: each step gives 200 wrapped paragraphs a new width, and breaking their lines takes about 1.0 of the 1.35 million.
- **Inlining alone moved `settings-narrow` across that budget.** Its layout calls `offset`, a small function, 2,550 times a frame, and took 992 or 1,019 depending on changes elsewhere. With `@inline(always)` on `offset` it took 972 (aef733d), and 1,012 when `gather` became a call (a30d2eb). With `settle` and `place_alone` inlined too, it takes 932 to 934.
- `resize`, 200 wrapped paragraphs in a window that changes its width, takes 0.93 million for layout. It took 17.2 million before 38e2755, and 92% of that was shaping, of 37 paragraphs a frame that had all been shaped before. Layout asks for a paragraph only when its lines break elsewhere, and `TextCache` dropped a text two frames after its last use. Now texts stay until all of them weigh too much, at about 5 MB. A page with more wrapped text than that, about 110,000 letters, is as dear as before: 800 such cards take 66 million. GPUI keeps the shapes, because it asks for every text in every frame (read in `text_system/line_layout.rs`, not measured).
- **Breaking lines went from 1.20 to 0.93 million** with a short loop that steps over the letters inside a word (e5594ef). 864,000 wraps came out as with the old code. Keeping the lines above the first one that changes would gain little: all 51 wraps a frame move a break, and only 20 of their 143 lines come before the first moved one.
- The GPU takes 1.3 to 1.5 ms in a window, at a clock that is probably low.
- Nothing enforces these budgets. `bench/` compares with its baseline only.

## 5. How the others measure

**None of the three counts the time of the GPU, where Ichor was up to ten times slower than GPUI without any of our own numbers showing it.** So their numbers cannot show that a frame is fast.

- **GPUI** builds both revisions once and runs them in turns (`gpui/script/gpui-bench-compare`). It judges by retired instructions and refuses to run without hardware counters, so not in an orb. Encoding and submission count, the work of the GPU does not. Its `dashboard_table` with 30 refreshes takes 5.15 ms here, and only 0.63 of that is the draw. The rest is the GPU in software.
- **Rune** reports the CPU time of the main thread from the wheel event to the draw list (`rune/research/29-scroll-frame-cpu.md`). Report 33 measures real applications, which nobody else does, but on a Mac with a load of 6 to 20. Its 3.25 ms and 20,594 allocations for a tree of 5,283 nodes come from Apple hardware and must not be set beside our times from an orb.
- **`pkg/ui`** checks instructions, allocations and a digest of the picture, and builds the whole pipeline so that calls between shards count (`blood/bench/ui/README.md:41`). Its largest tree has 2,505 nodes and its text is outlines. Its unchanged 5,283-node screen takes 2.46 ms here (`research/02-pkg-ui.md`), against 0.37 to 0.39 for `settings-same`. That one has no controls of `pkg/ui` in it and does not tell assistive tools anything, so the ratio is not a fair one.
