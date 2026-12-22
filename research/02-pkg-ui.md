# Blood's pkg/ui: what it does well, where it stops, what to reuse

**pkg/ui spends 2.46 ms on a 5,283-node screen when nothing changed, and only a tenth of that is the view.** A memo around every card saves a quarter. The rest is six phases that visit every node because no phase tells the next one what changed. That chain, not the view function, is what Ichor has to beat.

Most of pkg/ui's limits are its own choices. Blood forces one: a closure that captures something cannot be stored. Even that leaves more room than pkg/ui uses, because a function with a payload beside it can be stored.

Source: `~/ref/blood` at `e586e2d`. `ui/` below means `blood/pkg/ui/`. Marks:

- **[ran]** I ran it on this machine: x86-64 Linux, 8 cores, Xeon at 2.6 GHz.
- **[code]** I read it in the pinned source.
- **[est]** My estimate.

I ran nothing on macOS or Windows.

## A frame that changed nothing costs as much as one that did

The screen copies the shape of Rune's `stack` benchmark: 60 cards of eight rows with a switch, a badge and a button, 5,283 nodes and 2,040 texts. It runs headless with the GPU encoder writing to memory. Each figure is the median over five runs of 200 frames. [ran, `lab/reuse/ui_frame`]

| What happened before the frame | Frame | With a memo per card |
|---|---|---|
| Nothing, and nobody asked for a frame | 0 | 0 |
| View invalidated, nothing changed | 2.46 ms | 1.79 ms |
| One switch flipped | 2.44 ms | 1.84 ms |
| Window one point narrower (layout only, no view run) | 1.72 ms | 1.74 ms |
| Pointer moved to another button (paint only) | 0.23 ms | not run |
| One pointer move during a drag | 2.64 ms | 2.06 ms |

Warm frames allocate nothing. The one exception is `memo leaf`, with 25 allocations in 200 frames while changed cards are captured again.

Rune reports 9.9 ms and 45,586 allocations for its unchanged frame, on an M4 Pro (`rune/research/31-layout-text-cost.md`). The machines, widgets and text work differ, so read that as "pkg/ui is several times cheaper", not as a ratio.

Where the time goes, in microseconds: [ran, `phases.patch`]

| Phase | Unchanged | Unchanged, memo hits | What it does |
|---|---|---|---|
| View body | 232 | 148 | Runs the app's `draw`; a hit copies the saved nodes instead |
| Controls | 420 | 417 | Rebuilds an id index and matches every control (`ui/routing/authority.blood:294`) |
| Layout | 562 | 51 | Four passes over all nodes; a hit restores saved boxes |
| Commit | 215 | 212 | Resolves the shown pose and starts motion (`ui/routing/projection.blood:356`) |
| Project | 215 | 218 | Hit targets for every node (`ui/routing/projection.blood:689`) |
| Accessibility | 490 | 500 | Rebuilds the tree, then diffs it (`ui/a11y.blood:958`) |
| Encode | 214 | 219 | Clears the buffers and walks all nodes (`ui/gpu/encode.blood:1381`) |

Three facts explain the table:

- **There is no dirty state between phases.** `FrameKind` is `Idle`, `Paint`, `Relayout` or `Rebuild` for the whole window (`ui/slab/slab.blood:149`). It selects which phases run, never which nodes. [code]
- **The slab keeps memory, not results.** `Decl` is 40 parallel arrays in tree order, cleared and refilled by each rebuild (`ui/slab/slab.blood:850`). A node is its position, so inserting one row moves every node after it. [code]
- **Only one shortcut exists.** `fast_hover` skips commit, projection and accessibility when nothing but the hover changed (`ui/step.blood:1139`). It still encodes everything, which is its 0.23 ms. [code, ran]

## The memo saves two phases, and asks the author to be right

A hit skips the body, then copies the saved nodes, bytes and messages into the new `Decl` (`ui/slab/memo.blood:633`). It has to copy, because parents, messages and styles are stored as absolute positions that shift. A hit is therefore linear in the size of what it skips: 148 µs for 60 hits. [code, ran]

| Restriction | Cause | Blood or design |
|---|---|---|
| A canvas cancels it | The painter always receives the current time (`ui/view.blood:2544`), so pkg/ui must assume it was read. `canvas_static` passes no time and is cached | Design |
| A field, editor or spring cancels it | Their state is attached by running their code, so skipping the code would detach it (`ui/slab/memo.blood:588`, `ui/editor.blood:98`, `ui/view.blood:2401`) | Design |
| The stamp must cover every input and message payload | `on_click` stores the message at draw time and a hit clones it. Nothing checks the stamp | Both, see below |
| Only the innermost of nested memos is cached | An outer hit would hide a changed inner stamp (`ui/slab/memo.blood:730`) | Design |
| Memos inside `View.scope` do nothing | The child view, which has its own message type, is created without a cache (`ui/view.blood:1203`) | Design |
| A new window size misses every memo | Width and height are part of the key even when nothing read them (`ui/slab/memo.blood:680`) | Design |
| Layout is saved only for 8 nodes or more, without grids | `ui/slab/memo_layout.blood:37` | Design |

**What automatic skipping would take.** pkg/ui already shows half of it: the view records whether it read the viewport, the hover or a text measurement, and a hit checks what it recorded. Four things are missing:

1. A node keeps its slot while it lives, so a skipped subtree is left alone instead of copied. `ichor.tree` has this.
2. Application state is recorded when read, like the viewport is, so no stamp is written by hand.
3. Time, focus, fields and scroll are recorded reads too, so a canvas that ignores time stays skippable.
4. Each phase receives the list of changed subtrees. Without this, perfect skipping of the view still leaves 90% of the frame.

## Which limits come from Blood

**Blood 0.0.19 cannot store a closure that captures anything.** It refuses a field, a local, and also a `fn(T) -> R` value, although the compiler's hint says such a value "copies its captures". [ran, `lab/reuse/handlers`]

**It can store a named function, or a literal without captures, next to a payload.** A `Vec` of `{ payload, fn(mut App, Payload, f32) }` outlives the view that filled it and works with heap strings in the payload. [ran, `lab/reuse/handlers`] So `docs/ARCHITECTURE.md` is too strict where it says that a retained tree of event handlers is not available. I tested one payload type per list; one tree with many payload types is untested.

| Limit in pkg/ui | Cause | Would it reach us? |
|---|---|---|
| Clicks send a message value, not a callback | Blood: captures cannot be stored | Only if we want capturing callbacks |
| A drag, raw input or field event runs the whole view as a probe (`ui/step.blood:741`) | Design: a function and a payload would do. The probe and the redraw it stages cost 0.85 ms for each pointer move [ran] | Yes, if H1 delivers input by re-running the full view |
| The view cannot run during a live window resize or menu tracking | Design. The C callback gets a box of finished frame data, and any pending rebuild waits (`ui/window/shell.blood:459`). `lab/platform/reentry.blood` shows a closure with captures being called from a nested foreign loop | No, with that technique |
| A `StyleId` is valid for one frame | Design: it is a slot in a palette that each frame clears (`ui/view.blood:2361`, `ui/slab/slab.blood:744`) | No |
| At most 255 draw bands | Design, see below | No |
| Duplicate sibling keys pass silently | Design: only the lint reports them (`ui/inspect/layout_lint.blood:446`) | No, `ichor.tree` can check |
| Callbacks cannot declare `needs` | Blood: function types carry no services | Yes. Our single layer around the loop already answers it |

**Draw bands.** Each host draws quads, triangles, images, strokes, icons and then glyphs. When a quad must cover an earlier glyph, the encoder opens a new band (`ui/gpu/encode.blood:554`). The band number has 8 bits inside the instance flags and stops at 255 (`ui/gpu/abi.blood:225`). With 300 overlapping cards, 45 backgrounds share the last band, where every text is drawn after every background. [ran] The fault comes from sorting by kind first. A scene that keeps paint order and splits batches when the kind changes has no such limit.

## What it does well, and we should match

- **Zero allocations, checked twice.** `@budget(max_heap_allocs: 0)` makes the compiler refuse an allocating function, and the tests count at run time. [code, ran]
- **Idle costs nothing.** An idle step does no layout, commit or present, and the display link is paused. [ran for the step, code for the link]
- **A test is a list of inputs.** `Tape` replays inputs and records each frame's kind, allocations and accessibility changes (`ui/inspect/tape.blood:156`). `FakeShell` stands in for the window. [code]
- **One description of the GPU structs.** C and Metal headers are derived from the Blood structs, and a test compares them. Sizes: quad 80 bytes, stroke, triangle, image and text run 64, icon 48, clip 32 (`ui/mac/ui_types.h:46`). [code]
- **Motion takes absolute time** and retargets from the current position and velocity. [code]
- **Layout is linear.** Four passes: fit width, grow width, fit height, grow height (`ui/slab/layout.blood:1099`). [code]

Its suite holds up here: 1,569 of 1,599 tests pass, and the other 30 want a `clang-23` binary. With a clang-19 stand-in those five files pass. `bench/ui` builds but stops before timing, because it expects `ui.Box` to be 44 bytes and it is 64. [ran]

## Text is shaped outside Blood, three times over

The encoder emits a rectangle and a byte range for each text. The host shapes, breaks lines, rasterizes and owns the atlas: CoreText on macOS (`ui/mac/metal_mac.m:3339`), HarfBuzz and FreeType on Linux, DirectWrite on Windows. [code]

- Measuring crosses into C, so a view that measures an unknown string is run again, up to four passes (`ui/text/measure_cache.blood:18`).
- Headless tests use `OutlineText`, where every character is 7 points wide (`ui/inspect/tape.blood:9`). A headless layout is therefore not the layout a user sees.
- About 2,400 of the 6,800 lines in `metal_mac.m` are text. [est, by function name]

Our plan to shape in Blood removes all three problems.

## How the macOS host crosses the boundary

Blood owns the loop and calls C. C calls Blood in one place only.

| Topic | How pkg/ui does it [code] | What Ichor needs |
|---|---|---|
| Event loop | Blood calls `blood_ui_poll`. It runs `nextEventMatchingMask` and `sendEvent`, and fills a 256-entry inbox with 24-byte events (`ui/mac/shell_mac.m:2867`). `[NSApp run]` is never used | The same |
| Callbacks | AppKit methods look up a window handle and push into the inbox. The single `@c_fn` runs layout and paint during nested loops (`ui/window/shell.blood:355`) | The same inbox, plus a handler that can run a whole frame in a nested loop |
| Display link | `CADisplayLink` on the main run loop pushes a tick with `targetTimestamp`, then wakes the pump. It is paused when nothing moves (`ui/mac/shell_mac.m:2014`) | The same |
| Metal | One call hands over eight flat arrays. C copies them into three rotating buffers behind a semaphore, with a 2-second timeout, and presents (`ui/mac/metal_mac.m:5831`). Live resize presents inside the Core Animation transaction | The same three buffers, one instance stream, no text or icon work |
| Input method | An `NSTextInputClient` view stores the composed text in C, and Blood fetches it by call. macOS is only shown the composed text, never the document around it (`ui/mac/shell_mac.m:1763`), and `characterIndexForPoint` always fails | Answers from the real document |
| Accessibility | Changed nodes cross as 64-byte records, and `a11y_mac.m` keeps `NSAccessibilityElement` objects | Later, same shape |

**Size.** The macOS host is 15,734 lines without its smoke test: window and events 6,375 (about 1,200 of them tests), Metal 6,799, accessibility 910, shaders 1,196, headers 454. Linux has 9,870 and Windows 14,146. The C interface has 60 functions. [ran, `wc`]

**Smallest version.** We need one `NSView` subclass with the text input methods, one window delegate, one display link target, the pump, and a submit function. The matching blocks in pkg/ui are 448, 106, 36, 356 and about 900 lines. Without panels, hotkeys, glass, icons, external textures, text and tracing, I expect 600 to 900 lines in total. [est] With `objc` copied into our workspace they can be Blood, so that shaders are the only foreign files. That compiles to arm64 macOS objects, but it has never been linked or run. [ran, compile only]

## What to reuse

Nine of ten packages build with `source: .Blood`, which fetches tag `v0.0.19`. [ran, `lab/reuse/pure`, 10 tests] Size is growth of a stripped binary over an empty one of 118 KB.

| Package | Gives | Costs | Builds | Verdict |
|---|---|---|---|---|
| `motion` | Closed-form springs, easing. 0 allocations warm | 1,006 lines, 1 KB | Yes | Use directly |
| `color` | Hex, CSS, OKLCH, P3 | 1,603 lines. Works in `f64`, so keep it out of per-pixel loops | Yes | Use for parsing and conversion |
| `gpu` | `FrameRing`, leases, LRU, row alignment | 3,039 lines, 1 to 6 KB. Handles are private, so no Metal backend can live outside the package | Yes | Use the bookkeeping only |
| `abi` | One struct described to C, Metal and WGSL | 3,172 lines, build time | Yes | Use for the instance format |
| `verify` | Property tests over generated inputs | 10,004 lines, tests only | Yes | Use in tests |
| `svg` | SVG parser and CPU renderer | 4,337 lines and `xml`, 305 KB, 1 allocation a render | Yes | Icons, behind a cache |
| `image` | Decoders, PNG writer, pixel diff | 31,744 lines. All decoders 858 KB, PNG only 274 KB, writer 234 KB | Yes | Separate package; PNG in tests |
| `fuzzy` | Ranking for a palette. 0 allocations warm | 5,281 lines, 125 KB | Yes | In the palette widget, not the core |
| `shader` | Shader loading and CPU rendering | 6,182 lines, 593 KB | Yes | Not in the core; perhaps as a test oracle |
| `objc` | Classes, blocks, retain rules, exception guard | 1,152 lines | **No** | Copy it in |

- `objc` is refused because seven definitions need `std.Unsafe`, which an external package may never hold (`blood/compiler/check/provide/policy.blood:324`). As a workspace member with `allow_ffi: true` it checks. [ran]
- `std.text` has grapheme clusters, cell widths and simple case folding. I found no word or line breaking, bidi or normalization. `ichor.text` has started its own.
- `ui` itself checks as a `.Blood` dependency but does not link in this orb: Blood refuses a system header that is a symlink out of `/usr/include`. [ran] We do not need it.

## The five largest improvements open to us

1. **Pass changes from phase to phase.** 90% of an unchanged frame is spent after the view. Stable slots plus a list of changed subtrees for layout, controls, accessibility and scene turn about 2.1 ms into the cost of what changed.
2. **Skip without being asked.** Record what each component reads. pkg/ui needs a correct hand-written stamp and loses it to any canvas, field, spring, scope or resize, and still saves only 25%.
3. **Deliver an event without running the view.** Store a function and a payload, or run only the components on the path to the target. pkg/ui pays 0.85 ms for each pointer move of a drag before the frame begins.
4. **One text engine, in Blood.** Tests, screenshots and all platforms then share the same line breaks, and the largest part of each native host disappears.
5. **A host that can run a whole frame at any time.** Views stay live during a resize or an open menu, and the input method sees the real document. pkg/ui can do neither.

Improvement 1 comes first because 2 cannot show its worth without it. For H1, the test is that one flipped switch in this same tree costs tens of microseconds, not milliseconds.

## Not verified

- Anything on macOS or Windows: I read the hosts and did not run them. I read the macOS host by topic, and only counted most of the Linux and Windows code.
- The cost of native shaping, GPU submission and real glyph output. The timings use `OutlineText`, so real text would cost more.
- That a frame can run inside AppKit's nested loop. The lab imitates that loop in Blood.
- How the saturated draw bands look. I counted bands and rendered nothing.
- The `objc` copy linked into a program.
