# Rune: what it does, what it costs, and what Ichor should take

Rune spends its frame time re-running views and copying what did not change. Text shaping and layout are small outside of typing in long fields, first frames and resizes. Ichor wins or loses on how little a state change touches, so that is where the design effort belongs.

Source: `~/ref/rune` at `5b7b0db6`. Each claim is marked:

- **[code]** I read it in the pinned source.
- **[ran]** I ran it on this machine.
- **[note]** Rune's own research note reports it. I did not reproduce it.

## What changes an Ichor decision

| Decision | Evidence | Take |
|---|---|---|
| Where to spend effort first | View, flatten and apply dominate commits; shaping is at most 3.5% of busy time in real apps | Skip unchanged subtrees before optimising layout or text |
| Glyph format | Rune moved from 128 B to 24 B per glyph plus a style table | Give glyphs their own small instance from the start |
| Scroll | Rune first re-emitted every glyph, then cached quads, then moved offsets into a GPU table | Put a transform index in every instance on day one |
| Text layout cache | Splitting the shape key from the wrap key cut a resize frame from 16.1 to 4.6 ms | Shape once per paragraph, wrap separately |
| Editor text | One layout per field costs 15.2 ms a keystroke at 50 KB; one per paragraph costs 0.10 ms | Never lay out a buffer as one text |
| Animation clock | Sampling at the predicted presentation time turns a hitch into a gap, with correct positions on both sides | Tracks take absolute time, and the frame passes its presentation time |
| Correctness | A CPU renderer compared per pixel found an 83-level glyph bug | Build the reference renderer before the second backend |

## How a frame works

**A commit is separate from a frame.** A commit runs the view, flattens it into nodes, lays them out and sets animation targets. A frame steps motion and paints. A frame with no state change runs no view code: `list`, `markdown`, `prose` and `sticky` scrolling show 0.000 ms of commit and view time in `research/38`. [note]

**View, commit, motion and paint share the UI thread.** `PresentWorker` (`rune/crates/rune-host/src/frame/present_worker.rs:9`) only moves submission off it. [code]

**The retained tree is keyed, and the view rebuilds a temporary tree each commit.** Matching old and new trees is the largest cost for apps that do not memoize. Reuse is opt-in through `memo`, `RetainedRegion` (`rune/crates/rune-el/src/memo/retained.rs:307`) and lazy `virtual_rows`. The memo code is about 17,800 lines with tests. [code]

**Layout is Rune's own iterative engine over parallel arrays.** `LayoutStore` (`rune/crates/rune-layout/src/store/mod.rs:134`) keeps metadata, 48-byte styles, caches and boxes in separate arrays indexed by slot. [code] Changing one switch among 5,283 nodes took 0.058 ms of layout inside a 10.2 ms frame. [note, measured with Taffy]

**Two kinds of reactive read exist.**

- `Tracked<T>` (`rune/crates/rune-core/src/tracked.rs:195`) records which regions read a field. Any `&mut` borrow counts as a write, even one that changes nothing. [code]
- `Live<T>` (`rune/crates/rune-core/src/live.rs:251`) is a latest-value cell that other threads can set. It feeds a transform, opacity or color directly into the frame and skips view and layout. [code]

`Live<T>` is worth copying in spirit: a meter or a playhead that updates 120 times a second should never reach the view.

## Animation

`AnimationStore` (`rune/crates/rune-motion/src/store.rs:209`) holds parallel arrays and a dense list of active tracks. Settled tracks leave the list. Every curve is closed form: under, critical and overdamped springs, decay, tween and cubic (`rune-motion/src/layer.rs:40-52`). [code]

Rules worth keeping: [code]

- The property's class picks the settle threshold and the reduced-motion rule, so an author cannot forget either. Spatial values settle at 1/128 device pixel, opacity and color at 1/1024, scale at 1e-5 (`props.rs:49-60`).
- Reduced motion jumps position and scale, turns opacity and color into a fade of at most 0.18 s, and leaves values driven by the user's hand alone.
- `waiting_until()` (`store/tracks.rs:142`) returns when the first delayed track starts, so the window can sleep through a stagger.
- By default a new spring samples the running one and replaces it, while a new tween is added on top (`Blend::Auto`, `curve.rs:150`). Rune's design note had rejected stacking, because restarting a spring from its sampled pose gives the same motion with one segment (`research/06:566`). Ichor should replace in both cases and keep one segment per value.

**One rule Ichor should not copy.** `step_motion` advances an accumulated clock with `self.t += step` (`rune-runtime/src/runtime/frame/motion.rs:289`). The curves are closed form, but the time fed to them depends on how frames were split. [code] Replaying a frame therefore needs every earlier step. `ichor.motion` takes absolute time instead.

Baseline for our package, measured here (Xeon at 2.60 GHz, 120 frames at 120 Hz, best of 9, 10,000 active tracks). [ran]

| Tracks | ms per frame |
|---|---:|
| Underdamped spring | 0.297 |
| Critical spring | 0.189 |
| Bezier tween | 0.319 |
| Color, four lanes | 0.405 |
| Rect, four lanes | 0.993 |
| Reflow of 10,000 nodes through the scene | 1.483 |

```sh
cd ~/ref/rune && cargo run --locked --profile perf -p rune-motion --example bench
```

## Rendering and text

**The single 128-byte instance did not survive contact with text.** `Instance` is still eight `vec4`s (`rune/crates/rune-paint/src/instance.rs:307`) drawn by one 881-line shader. Beside it now sit `CompactGlyphInstance` at 24 bytes with a 64-byte style shared between glyphs (`rune-render-core/src/draw/compact_glyph.rs:82-96`), and separate fast shaders for rects and images. [code] A screen of 10,000 glyphs is 1.28 MB in the first format and 240 KB in the second, by arithmetic.

**Scroll moved to a transform table.** Each instance names one of at most 256 entries of 48 bytes, holding offset, opacity, clip and fade (`rune-paint/src/spatial.rs:83-123`). A pure scroll can then change one entry and leave the instances alone (`try_spatial_pure_scroll`, `rune-runtime-paint/src/runtime/paint/build/spatial_scope.rs:392`). [code] The limit of 256 forces Rune to promote and demote scopes. A storage buffer would avoid that.

**Text is Rune's own engine**, with a glyph atlas and GPU outlines. `TextEdit` holds one contiguous `String` (`rune-edit/src/lib.rs:97`). [code] That is fine for fields and wrong for a code editor.

**The CPU reference renderer evaluates the shipped formulas**, and tests allow two levels of difference per channel with no outliers. [note] It covers rects, shadows, glyphs, insets, gradients, segments, triangles and layers. An image instance reaches `panic!("unsupported primitive kind")` (`rune-ref/src/shader.rs:248`). [code]

**Direct GPU backends pay off mainly in allocations and CPU work.** For one overlay frame, wgpu cost 65.1 allocations and 1,395 thousand instructions; native Metal cost 7.1 and 894 (`research/34`). [note] On Vulkan and DX12 the saving was under 0.1 ms (`research/35`). [note]

**Headless tooling runs the real app without a window**, with scripted input, frame strips, tree dumps and traces (`rune/crates/rune-devtools/src/tooling`). [code] I did not run it.

## Measurements

All of these are thread CPU time from Rune's notes. Headless runs leave out the GPU, presentation and the window server, and the machines were shared, so compare within a row and not between tables.

### View re-runs are the bottleneck

`research/33` and `37`: four real apps on an M2 Max at scale 2, five or six runs, medians. "Over" counts frames above 8.3 ms. [note]

| Interaction | p50 before | p50 after | Over before | Over after |
|---|---:|---:|---:|---:|
| Team chat, resize | 17.6 | 2.79 | 239 | 0 |
| Team chat, type (p95) | 13.0 | 2.36 | 84.5 | 0 |
| Notes, move cursor | 5.73 | 2.68 | 23.5 | 0 |
| Board, open cards | 1.83 | 0.39 | 108 | 1 |
| Board, scroll a long card | 3.33 | 2.34 | 81.5 | 82 |

The chat rebuilt every message on each keystroke, then dropped the offscreen ones. Part of its gain came from an app change that builds only mounted rows. The long card did not improve because its scroll still triggers a full commit.

Across those apps shaping took 0 to 3.5% of busy time and Taffy 0 to 7.4%. Re-emitting visible glyphs took 21 to 37% of a scroll frame before quads were cached.

### An unchanged view still cost 9.9 ms

`research/31`: 5,283 nodes, M4 Pro, median of five runs. [note]

| Case | Frame | View | Layout | Allocations |
|---|---:|---:|---:|---:|
| One switch flipped | 10.2 ms | 2.41 ms | 0.058 ms | 45,657 |
| Nothing changed | 9.9 ms | 2.42 ms | 0.012 ms | 45,586 |

The rest is flattening, comparing and applying a tree equal to the last one. Later work (`research/38`) brought the unchanged case's commit to 3.19 ms and still 20,523 allocations. Caching a Markdown subtree by content went further: 0.851 to 0.167 ms and 5,687 to 10 allocations.

### Text cost is about the unit of caching

| Change | Before | After | Source |
|---|---:|---:|---|
| Type one character in 50 KB: whole field against per paragraph | 15.2 ms | 0.10 ms | `32` [note] |
| Resize a 50 KB note: wrap without reshaping | 16.1 ms | 4.6 ms | `28` [note] |
| Scroll a 200 KB field: skip offscreen lines in paint | 5.45 ms | 0.09 ms | `27` [note] |
| Cache shaped words | 1x | 1.46x to 1.57x | `32`, rejected [note] |

### Smoothness

`research/15` cites a study where frame times varying by 12 ms visibly hurt and 4 ms barely did. At 120 Hz one missed frame is 8.3 ms. [note, study not read] The rule Rune draws from it is to sample every animation at the time the frame will be shown.

## Where the docs and the code disagree

I checked each of these in the source. [code]

| Document says | Code says |
|---|---|
| Layout uses Taffy (`PLAN.md:28`, `crates/rune/Cargo.toml:6`) | `rune-layout`; `Cargo.lock` has no `taffy` |
| Text uses Parley (`PLAN.md:51`) | `Cargo.lock` has no `parley` |
| wgpu presents overlays (`PLAN.md:100`) | Own Metal, DX12, Vulkan and WebGPU backends; `Cargo.lock` has no `wgpu` |
| `ThreadedPresenter` samples retained layers off the UI thread (`ARCHITECTURE.md:74`) | No such type in any `.rs` file; the cited `rune-present/src/bridge/` does not exist |
| `PoseLeaseEncoder` presents while the UI thread is busy (`ARCHITECTURE.md:74`) | Absent; only its telemetry names remain (`rune-present/src/pose/telemetry.rs`) |

The changelog describes the last two in detail, so they may have been removed or not published. Either way, **Rune's tracks at this commit stop when the UI thread blocks**. The one exception its changelog names is `DotCycle`, a looping dot spinner that macOS can run in Core Animation. That is an opening for Ichor: closed-form tracks in flat arrays are plain data that a render thread can sample alone.

## What Rune gets wrong

These are choices that Ichor can avoid in any language.

- Doing no work is not the default. Skipping needs `memo` or a region, and the four measured apps show authors leave it out.
- Fixed tables and one universal format came first, and exceptions grew around them: 256 transforms, 128-byte glyphs.
- Accumulated animation time makes a frame depend on its history.
- An offscreen row of `El::virtualize` is built and then discarded. Only `virtual_rows` is lazy.

## What follows from Rust

The Rust half of each row is checked. The Blood half is a hypothesis unless marked, since H1 is still open.

| Rust constraint | What Rune does about it | Blood |
|---|---|---|
| Arguments run before the call, and `&S` does not record reads. `parent.child(helper(state))` has built the subtree before anything can skip it (`research/38`) | `memo`, regions, `Tracked<T>` | A container receives its children as a closure and decides whether to call it (`lab/h1/h1.blood`). That skipping this way is safe and cheap is unverified |
| Different handlers in one tree need one erased type | `Rc<dyn Fn>` handlers and 169 lines that mention `downcast` in `rune-el` outside tests | Blood cannot store closures at all, so H1 has to deliver events without handlers |
| Generic `Runtime<S>` would be compiled again for each app state | A `repr(C)` prefix shared with `RuntimeCore` and unsafe pointer casts (`rune-runtime/src/runtime.rs:492-522`) | Unknown. Compare build times once an app exists |
| Crates cannot depend on each other in a cycle, and `pub` is the only way across | Tables of function pointers (`rune-runtime/src/runtime/hooks/paint.rs`) and 50,516 lines with `doc(hidden)` | Unknown. Packages may hit the same wall |
| The type system says nothing about allocation | A counting global allocator in a test binary (`rune-motion/tests/alloc.rs`) | `@budget(max_heap_allocs: 0)` on a test. `pkg/motion` checks this |

The second and third rows are partly Rune's choice. A Rust framework can keep handlers in typed trees, at the cost of long types and slow builds.

## Not verified

- No measurement marked [note] was reproduced. They come from Apple hardware.
- Rune's window, GPU backends and devtools were not run.
- The 24-byte glyph path was read, not timed, so its gain in milliseconds is unknown.
