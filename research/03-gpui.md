# GPUI: what it solves, where it is weak, and what Ichor should take

GPUI decides what an event hits, who has the pointer and what must be redrawn from objects it makes anew in every frame. Most of its weak spots follow from that. Ichor has `NodeId`, which survives frames, so input state can name nodes and the state of one frame can be compared with the next.

Source: `~/ref/gpui` at `3a887c8`; paths below start at `gpui/crates/gpui/src/`. Each claim is marked:

- **[ran]** I ran it on this machine. GPUI probes are in `lab/gpui/ichor_probe.rs`, Blood ones in `lab/gpui/handlers_tests.blood` and `lab/gpui/refused.md`.
- **[code]** I read it in the pinned source.
- **[issue]** Users reported it. I did not reproduce it.

## What changes an Ichor decision

| Decision | Evidence in GPUI | Take |
|---|---|---|
| What names a hit target | A captured element that redraws loses its drag: 1 of 4 moves arrives [ran] | Capture, hover, focus and wheel target are paths of `NodeId` |
| When hover is computed | Only a mouse move starts a hover change; GPUI's own oracle test for this fails [ran] | Recompute after each layout, before paint |
| What a focus change redraws | Everything, past all caches [ran] | Report the node that lost focus and the node that got it |
| Who sees a pointer event | Every listener in the window: 2,000 calls for one move over 1,000 elements [ran] | Route along the ancestors of the topmost region |
| When a chord waits | Depends on the order in which bindings were added [ran] | Rank by context depth, then order, for complete and unfinished chords alike |
| How an action is named | A boxed `dyn Action`, built from a string and JSON [code] | One enum per application, checked by the compiler |
| How handlers run | Boxed closures with shared cells [code]; Blood refuses them [ran] | Routing returns who receives what, one step at a time |

## Input: where Ichor can be better

### Hit targets are renumbered in every frame

`insert_hitbox` gives each hitbox the next number (`window.rs:6112`), and `capture_pointer` stores that number (`window.rs:3854`). When the captured element draws again it gets a new number, while the window goes on holding the old one. In the probe a thumb captures the pointer and calls `notify` on each move, as a slider does. Of 4 captured moves 1 arrived, and `captured_hitbox()` still answered that the pointer was captured. [ran]

Rust is not the reason. Elements are values that live for one frame, so nothing else was there to name.

**Ichor:** keep the captured path of `NodeId`, root first. If the captured node goes away in the middle of a drag, its nearest living ancestor receives the rest.

### Hover changes only when the mouse moves

Draw order is prepaint, hit test, paint (`draw_roots`, `window.rs:4210`), so an element that is painted sees the hover of its own frame. That part is right and worth copying. But a view is marked for redraw only by a `MouseMoveEvent` listener (`elements/interactivity.rs:2628`). When layout moves something under a resting pointer, a cached view keeps its old look.

GPUI knows. The test `workspace_invalidation_matches_forced_refresh` is ignored with the reason "hover after layout changes can leave the displayed frame stale" (`randomized_element_tree.rs:4090`). I ran it and it fails at step 14. [ran]

During a drag, other panels show hover too (issue 249). [issue]

**Ichor:** after layout and before paint, hit test the last pointer position and report which nodes gained and lost hover. While a button is held, only the pressed path can be hovered.

### Every listener runs for every event

`dispatch_mouse_event` (`window.rs:6851`) calls all listeners in the window twice, once front to back and once back to front, and each closure asks whether its own hitbox is hovered. The order is paint order and not the tree. To stop events from passing through a panel, GPUI needs the modes `BlockMouse` and `BlockMouseExceptScroll` (`window.rs:1113`). [code]

**Ichor:** find the topmost region under the pointer, then visit its ancestors down and up again. A sibling below never sees the event, so no blocking modes are needed. The cost follows the depth of the tree.

### Wheel momentum follows the pointer

A wheel event goes to whatever is under the pointer now. If the pointer moves to another pane while momentum runs, that pane scrolls (Zed issue 66013, closed in October 2026). [issue]

**Ichor:** the path is fixed when a gesture begins and holds until its momentum ends. `ichor.event.WheelPhase` has what this needs.

### Keymaps: strong model, three flaws

The model is good: bindings with context predicates, the deepest context wins, later bindings beat earlier ones, a chord waits one second, and what was typed is replayed if the chord fails. [code]

1. **Waiting ignores depth.** Complete matches sort by depth, but unfinished ones are compared by position in the list only (`keymap.rs:266`). With `ctrl-k` in `Editor` and `ctrl-k left` in `Workspace`, the editor's key waits a second if its binding was added first, and does not if it was added last. [ran]
2. **Negation has no clear meaning.** `!X` looks at the whole path while every other predicate looks at one node, and the comments in the evaluator ask "should match?" (`keymap/context.rs:301`). [code]
3. **Withheld keys vanish.** If focus moves while a chord waits, the typed keys are dropped (`window/focus.rs:196`). [code]

Every key press scans all bindings and clones the contexts and matches (`keymap.rs:179`). [code] Ichor scans them all too, without allocating. Against 500 bindings a press takes about 8 us, or 50 us when 19 of them fit and nobody does any (`lab/gpui_keys`). [ran]

**Ichor:** a binding has an anchor, the tag of the node it belongs to, and that alone sets its depth. Its condition is a separate boolean expression over tags. A chord waits only if the longer binding outranks the complete one. No key is ever lost: it ends in an action or is delivered as a key.

Layouts cause the most reported input trouble: shortcuts fail on Cyrillic layouts on Linux (issue 47), and where a character needs Shift (`` ctrl-` `` on a Brazilian keyboard, issue 65). [issue] `Key.code` solves the first. The second needs one more field, the character the key types with Shift.

### Actions are strings at the border and `dyn` inside

`trait Action` has `boxed_clone`, `partial_eq` against `dyn Action`, a name and a JSON builder (`action.rs:114`). That lets any crate add an action without a central list. [code] It is a Rust answer to open sets: `TypeId` and trait objects.

**Ichor:** Blood has no `dyn` [ran], and closed enums suit it better. A keymap is generic over the application's action enum. A component library brings its own enum and the application wraps it in a variant.

### Focus has groups and an order, but no trap

Tab stops sort by a path of group indices, and `next` and `prev` wrap at the ends (`window/tab_stop.rs:112`). I searched for a way to keep Tab inside a dialog and found none. The built-in prompt returns focus when it closes (`window/prompts.rs:41`); an application's own dialogs must do that themselves. [code]

**Ichor:** a scope can trap. When it appears, focus moves in. When it goes away, focus returns to where it was.

## Views, elements and what is rebuilt

### Entities and leases

**Problem:** views refer to each other in cycles and change each other. **Because of Rust:** yes, almost entirely. `App` owns every entity as `Box<dyn Any>`. `update` moves one out so that the callback can borrow both it and `App` (`app/entity_map.rs:166`), and touching it again inside panics (`double_lease_panic`, line 311). [code]

**Blood:** lending an item and its table together is a compile error, `aliased_call_arguments`. Taking the item out, editing it beside the table and putting it back works with `std.mem.take`. [ran] So the panic becomes either a compile error or an `Option` that the code must look at. Ichor passes state as `mut` parameters, so it needs no entity table.

### `notify` and observation

**Problem:** find what to redraw. `notify` marks a view and all its ancestors dirty (`window.rs:2586`), and effects run after the update in a queue (`app.rs:2350`). Observers are stored closures. **Because of Rust:** partly. Any retained tree needs a dirty path, but the queue also exists so that callbacks do not run while something is borrowed. [code]

The author must remember to call `notify`. A forgotten call is a stale view, not an error.

**Ichor:** the whole view runs after each input, so there is no such call to forget. The one place where the risk returns is a component marked to be skipped: it compares its parameters, and a value it reads in any other way would go stale.

### The three phases, and what is cached

`request_layout`, `prepaint` and `paint` run on elements built for this frame and dropped after it, from an arena (`element.rs:746`). **Problem:** layout must finish before positions are known, and hitboxes must exist before paint asks about hover. **Because of Rust:** the arena and the `Option` that hands state from phase to phase are. The order is not, and Ichor's pipeline already has it.

| Kept between frames | Not kept |
|---|---|
| Views marked `.cached(style)`, as recorded ranges of the last frame (`window/replay.rs`) | Every other view: it renders in each draw |
| Layout nodes with the same identity (`taffy.rs:167`) | Elements, listeners and hitbox numbers |
| Shaped lines used in the last frame (`text_system/line_layout.rs:1047`) | Focus and tab lists, unless their view was replayed |

Caching is opt-in and needs a size from the parent. The conditions for reuse (`window/replay.rs:55`) show what a skip must check: bounds, clip, inherited text style, rem size, opacity, and that nothing asked for a full refresh.

How many views each change renders, with every view cached and one leaf changed: [ran]

| Change | Trunk | Leaf | Sibling | Sibling |
|---|---:|---:|---:|---:|
| `notify` on the leaf | 1 | 1 | 0 | 0 |
| Pointer enters the leaf | 1 | 1 | 0 | 0 |
| Focus moves | 1 | 1 | 1 | 1 |
| First key after a mouse event | 1 | 1 | 1 | 1 |
| First mouse event after a key | 1 | 1 | 1 | 1 |
| `notify` on the leaf, screen reader on | 1 | 1 | 1 | 1 |

The full redraws come from `refresh()` on any switch between mouse and keyboard (`window.rs:6520`) from `focus()` itself (`window/focus.rs:198`), and from `!window.is_a11y_active()` in the reuse test (`window/replay.rs:62`). Someone who uses a screen reader gets no caching at all.

**Ichor:** the list of controls that accessibility reads must come from the retained tree, so that a skipped subtree still has its entries.

### Deferred draws

**Problem:** a menu is a child of its button but must paint above everything. `deferred` queues the element with a priority and paints it after the tree, at most 10 levels deep (`window.rs:4431`). **Because of Rust:** no. [code]

**Ichor:** hit regions come in paint order and carry their owner. A menu's region then lies on top while its events still pass through the button's ancestors.

## Styling, text, scheduler and tests

- **Styling.** Chained methods fill a `StyleRefinement`, where each field is optional, and hover, focus and active styles are refinements applied on top at paint. The builder replaces named arguments and defaults, which Rust lacks and Blood has. Keep the idea of layered partial styles. A hover style that changes only paint should not need layout. [code]
- **Text.** Lines are cached for one more frame than they are used, by text, font, size and wrap width (`text_system/line_layout.rs:1047`). `docs/ARCHITECTURE.md` already goes further by keeping shaping apart from wrapping. [code]
- **Scheduler.** Futures run on a foreground and a background executor, and tests replace both with one seeded scheduler (`test.rs:51`). Futures are Rust's shape. A clock and an executor that a test can replace are what matters, and Blood services give that without an interface of our own. [code]
- **Test support.** Tests drive a real window with simulated events and `run_until_parked`. The strongest part is the randomized tree test: it draws each frame twice, from caches and from nothing, and compares the scenes (`randomized_element_tree.rs`). Its ignored case is the hover fault above. [code] **Ichor should build the same check with the first skip it adds.**

## What Blood allows for handlers

| Wanted | Blood 0.0.19 [ran] |
|---|---|
| Keep a closure in a local, field or list | Refused: `second-class` |
| Keep a named function or a closure without captures as `fn(mut S, E) -> ()` | Works, also in a generic struct |
| The same with `needs` | Refused |
| Generic service, operation or layer | Refused |
| Generic recursive enum with a recursive function | Refused: `generic_in_concrete` |
| Recursive enum that is not generic | Works |

So a table of handlers can hold functions but no captured state, and none of them can reach a service. Event routing therefore returns data. That has one advantage over GPUI: handlers run between two routing steps, with nothing borrowed, so a handler may change focus, capture or the tree, and the next step sees it.

## Not verified

- Frame times. All probes count calls. I did not measure GPUI's speed.
- macOS and Windows behavior. The probes ran on Linux with GPUI's test platform.
- Whether the issues marked [issue] still occur at the pinned commit.
