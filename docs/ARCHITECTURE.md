# Architecture

This records what is decided, what is a hypothesis, and what is open. The lead thread owns it.

## Decided

- Blood 0.0.19 is the only supported compiler.
- One workspace with small packages. `ichor.core` holds geometry and identity and depends on nothing.
- Every subsystem runs headless on Linux. Metal is one backend behind the scene format, checked against a CPU reference renderer.

## Hypothesis H1: one view function, several interpreters

Blood closures are second-class: they cannot live in a field or a local. A retained tree of stored event handlers, as in GPUI, is therefore not available. Blood also resolves services (`needs { S }`) at compile time and lets `provide` replace them.

H1 turns both facts into the design. A component is an ordinary function that takes its state as `mut` and `needs` a UI service. The framework runs that same function under different layers: one builds and diffs the retained tree, one delivers an input event to the control that owns it, one records accessibility, one drives a test or a model checker.

```text
fn counter(mut n: u64) needs { Ui } {
    if button("Add one") { n += 1 }     // true only under the input layer, for the clicked button
    text("$n")
}
```

The sketch is not checked syntax. H1 stands only if experiments show that:

1. A service can carry this API with nested containers, and generic components stay statically dispatched.
2. A component can mutate its own state through `mut` while the UI service is provided.
3. Identity is stable without hand-written keys in the common case, and wrong keys are caught.
4. Unchanged subtrees are skipped, so the cost follows what changed and not the size of the tree.
5. Compiler errors in application code stay readable.

Competing designs must be compared fairly: typed messages with an `update` function (as `pkg/ui` does), fine-grained signals in an arena addressed by typed handles, and compile-time generated components through `@derive` or `std.meta`.

## Frame pipeline (draft contract)

```text
input -> state change -> view (changed parts) -> retained tree -> layout (dirty parts) -> scene -> batches -> GPU
```

Each arrow is plain data that a test can record, compare and replay. The tree, layout results and scene are arrays indexed by `ichor.core.NodeId.slot`.

## Open

- Public API shape, and whether H1 holds.
- Which state changes re-run which parts of the view.
- Text shaping: CoreText and HarfBuzz behind one interface, or shaping in Blood.
- Which thread owns the GPU, and how frames follow the display.
