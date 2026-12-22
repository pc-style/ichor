# Architecture

This records what is decided, what is a hypothesis, and what is open. The lead thread owns it.

## Decided

- Blood 0.0.19 is the only supported compiler.
- One workspace with small packages. `ichor.core` holds geometry and identity and depends on nothing.
- Every subsystem runs headless on Linux. Metal is one backend behind the scene format, checked against a CPU reference renderer.
- `ichor.tree` matches each view run against the retained nodes by parent and key. An unchanged run costs about 8 to 15 ns per node (`lab/tree_cost`).
- `ichor.event` holds everything a platform can tell a program, as plain data that input, testing and replay share. `ichor.platform` is the service that delivers it. The program owns the loop and calls `Platform.pump` with a handler.
- Windows and their surfaces are `linear`, so a program that forgets to close one does not compile. The renderer gets the native layer from `Surface.native`.
- Animation takes absolute time. Each frame samples its tracks at `Frame.target`, the time it is expected on screen, so any frame can be replayed alone.
- Every scene instance names an entry in a transform table that has no fixed limit, so a scroll changes one entry and no instances. Glyphs have their own small instance format. Rune started with one 128-byte instance for everything and had to add both (`research/04-rune.md`).
- Every tree node is a box. A component that groups several children opens no node of its own: it only changes the keys of what it contains. A component that should be skipped as a whole has one box around it.
- Layout resolves widths, then heights, and visits each node at most once in each of four passes (`research/06-layout.md`). A width never depends on a height.
- A scene is rebuilt for each frame from what the runtime keeps. Its clips and transforms are values (`ScopeId`), so there is no push and pop to get wrong.
- Text is shaped and rasterized in Blood on every platform. HarfBuzz and FreeType are test oracles only and never ship. CoreText may come later, chosen per face.

## Hypothesis H1: one view function, several interpreters

Blood closures are second-class: they cannot live in a field or a local. A retained tree of stored event handlers, as in GPUI, is therefore not available. Blood also resolves services (`needs { S }`) at compile time and lets `provide` replace them.

H1 turns both facts into the design. A component is an ordinary function that takes its state as `mut` and `needs` a UI service. The framework runs that same function under different layers: one builds and diffs the retained tree, one delivers an input event to the control that owns it, one records accessibility, one drives a test or a model checker.

```text
fn counter(mut n: u64) needs { Ui } {
    if button("Add one") { n += 1 }     // true only under the input layer, for the clicked button
    text("$n")
}
```

Closure types, `fn` types and trait methods cannot declare `needs`, and services cannot be generic. So the runtime cannot provide a different layer for each pass to a view it receives as a parameter. Instead the application provides one layer around the runtime's loop, the runtime takes the view as a closure written there, and that layer has two modes: build and input. This costs one branch in each call.

The sketch is not checked syntax. H1 stands only if experiments show that:

1. A service can carry this API with nested containers, and generic components stay statically dispatched. **Shown** in `lab/h1`: one function runs under two layers, and a call costs about 1 ns when the layer keeps its state in a `Cell`.
2. A component can mutate its own state through `mut` while the UI service is provided. **Shown** in `lab/h1`, inside nested closures.
3. Identity is stable without hand-written keys in the common case, and wrong keys are caught. **Partly shown** in `lab/site`: `@caller` gives each source line its own site once our package declares `std.Site` and `std.caller`. Calls on one line share a site and match in order. Wrong keys are not caught yet.
4. Unchanged subtrees are skipped, so the cost follows what changed and not the size of the tree. **Open, and the test that matters most.** Rune spends 9.9 ms re-running an unchanged view of 5,283 nodes, almost none of it in layout, and skips work only where an author remembered to ask.
5. Compiler errors in application code stay readable.

Competing designs must be compared fairly: typed messages with an `update` function (as `pkg/ui` does), fine-grained signals in an arena addressed by typed handles, and compile-time generated components through `@derive` or `std.meta`.

## What the runtime guarantees to tests

1. Everything that can change the application enters through one call that takes a plain event: input, time passing, a finished request. The same state and the same event always give the same state. Clocks, randomness, files and threads are reached only through services.
2. Focus, scroll, capture, timers and pending requests are one plain value that can be cloned, compared and hashed. Caches such as shaped text and GPU handles live outside it and never change what is drawn. An application's own state needs those traits only in tests that explore it.
3. A request is an entry with a stable id in a list of pending requests. Its answer is an event that names the id, and removing the component cancels it.
4. Deadlines and animations are stored as absolute times. Before comparing two states, `rebase` moves the clock to zero and every stored time with it, so equal screens compare equal.
5. After each event the runtime can list the controls in reading order with role, name, value, state, rectangle and parent. Accessibility, hit testing, focus and test queries all use that one list.

## Frame pipeline (draft contract)

```text
input -> state change -> view (changed parts) -> retained tree -> layout (dirty parts) -> scene -> batches -> GPU
```

Each arrow is plain data that a test can record, compare and replay. The tree, layout results and scene are arrays indexed by `ichor.core.NodeId.slot`.

## Text, layout and rendering contract

**Text to layout.** Layout asks for text sizes as data, in two batches: the natural width of each dirty text leaf, then its height and baseline at the width it was given. Text answers from its cache and also returns the range of widths that would give the same lines, so a resize inside that range asks nothing.

**Text to rendering.** A glyph tile is a `u16` rectangle in texels on a numbered page. Mask pages hold 8-bit coverage and color pages hold premultiplied RGBA8.

- The horizontal phase is chosen from the glyph's position in device pixels when it is painted. Scroll offsets snap to device pixels, so scrolling never changes a phase. Under an animated transform a glyph keeps the phase it has at rest.
- A frame's atlas updates run in that frame's command buffer, before its draws. Writing to the texture from the CPU could change a slot that an earlier frame is still drawing.
- Tiles are reused only when a frame begins, before anything is painted, and the atlas `epoch` changes when that happens. A frame that runs out of room while painting adds a page. A cached piece of a scene stores the epoch it was built with, and looks its glyphs up again when that is out of date. Reuse in the middle of a frame would be unsafe: a cached piece that already passed the check could lose a tile to a glyph painted after it.

## Open

- Public API shape, and whether H1 holds.
- Which state changes re-run which parts of the view.
- Which thread owns the GPU, and how frames follow the display.
