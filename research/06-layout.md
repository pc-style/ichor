# 06. Layout

Reader: anyone who writes against `ichor.layout`, or wants to change how it works.

**Ichor sizes widths first, then heights. Each axis takes one pass up the tree, where content says how long it wants to be, and one pass down, where each parent shares out the room it has.** Four passes, each visiting a node at most once, whatever the nesting. Nothing is measured twice at the same width.

## The model

Three lengths, each with one sentence to remember:

- `Fixed(n)` is `n` points.
- `Hug` is as long as its content.
- `Fill(w)` shares the room the others leave, by weight.

Four rules cover the rest:

1. **A width never depends on a height.** The one apparent exception, an aspect ratio on a box with a fixed height, uses only numbers already in its style.
2. **Children stay inside their parent.** When room runs out, `Fill` gives first, then `Hug`, then `Fixed`. Within each group the longest give first, down to a common length, so a short label survives next to a long path. Three things opt out: a minimum size, a scroll axis and a pin.
3. **A box that hugs is long enough that nothing in it is cut.** A row that hugs two `Fill(1)` buttons makes both as wide as the wider one.
4. **Scrolling only lifts the limit.** Along a scroll axis the content is as long as it wants, or as long as the viewport if that is longer, and `Fill` children share the difference.

`align_x` and `align_y` always mean horizontal and vertical. They do not swap when a row becomes a column.

## Why not the others

| Model | Visits per node | Why not |
|---|---|---|
| CSS flexbox and grid (Taffy, Yoga) | Several, held down by caches | A child is measured at its smallest, largest and final size in turn. Taffy's own test `measure_count_flexbox` pins 6 measurements for one leaf under nested flexbox, and its changelog tells how two cache slots per node instead of four gave exponential time in deep trees. Rune measured about four measure calls per text per frame during a resize (`rune/research/31-layout-text-cost.md`). `min-width: auto` and `flex-basis` are what people get wrong. |
| Constraints down, sizes up, in one pass (Flutter) | Two | A row learns its children's heights only on the way up, so it cannot make them equally tall, or hug the widest child of a column of fills, without a second "intrinsic" pass that Flutter documents as O(N²) in depth. |
| Proposals (SwiftUI) | Unbounded | A stack proposes several sizes to each child to learn how flexible it is. Apple's `ProposedViewSize` page describes zero, infinity and unspecified probes. What a stack does with the answers is hard to predict. |
| Widths up and down, then heights up and down (`blood/pkg/ui/slab/layout.blood`) | Four | This is the shape we take. Blood's version runs all four passes over every node on every frame and works on a flat declaration order, so an insertion moves everything after it. |

Separating the axes also gives the cheapest incremental update. Each box has four numbers per axis (wanted length, given length, position, content length), and a pass stops at the first one that comes out unchanged. It also fits text: all questions about widths come before all questions about heights, so text answers in two batches.

## What the model gives up

- Text beside a picture cannot make the picture wider because the text is tall. No width depends on a height.
- Only rows wrap. A wrapping column would need its height before its width.
- A `Hug` text shrinks below its longest word when its parent has no room, and then breaks inside the word. `min_width` prevents it.
- Grid children span columns, not rows.
- One box with very many direct children pays for all of them whenever one child changes. See the timings.

## Rules that are easy to miss

- **Wrap** breaks a line where the next child does not fit at its natural width, and `Fill` children then share what is left of their line. Each line is as tall as its tallest child.
- **Grid** fills the columns from left to right. A `Hug` column is as wide as its widest cell. A child across several columns adds what is missing to those that hug, or to those that fill when none hugs. Rows past the ones `set_tracks` names hug.
- **Aspect ratio** sets the height of a box that hugs its height, and the width of a box that hugs its width at a fixed height. It has no effect when both are given.
- **Pins** hold a child at distances from its parent's edges. It takes no room, never changes its parent, and may stick out.
- **Baselines** line up in a `Row`, a line of a `Wrap` and a row of a `Grid`. The baseline of a box is that of its first line or first child, and its bottom edge when it has neither.
- **Padding** gives way when a box is shorter than its padding.

## How a change stops

`set_style`, `content_changed` and `sync` mark nodes. A solve lists the marked nodes and their ancestors, children first, and walks that list four times: widths up, widths down, heights up, heights down. The list is an array, so depth costs no stack.

| Pass | What it does for a node | Where it stops |
|---|---|---|
| Up | Works out the wanted length from its children's | The wanted length, and for heights the baseline, is what it was |
| Down | Shares its length among its children | A child's length is what it was |

A child that fills, in a parent that does not scroll along that axis, cannot change how its parent shares out room. A pinned child cannot change its parent's size. Neither has its siblings placed again.

Text keeps its last height together with the range of widths it holds for, so a resize inside that range asks nothing.

## Units, limits and pixels

Lengths are whole numbers of 1/64 point in an `i32`. Whole numbers add up the same in any order, which is why an incremental layout can equal a full one bit for bit.

- The largest coordinate inside one parent is 33,554,431 points. Longer sums stop there.
- `rect` answers in `f32`, which is exact up to 262,144 points from the parent's corner. Rows further down a long list come out rounded.
- **A virtual list should therefore place its visible rows from a row near the viewport**, and keep the document's offset itself as an `f64` or a row number.

`Origin` adds up whole units down the tree and `snapped` rounds each edge, never a length, to a device pixel. Two boxes that touch share one edge, so they show no gap and no overlap. Equal boxes can differ by one pixel.

## Nodes that leave

A node can stay on screen while it animates out. The tree takes it out of its parent's list and keeps it alive. Layout needs no change for that: it places only children it finds in a list, and the node keeps its last box. This rests on four things `pkg/tree` has to do:

1. The parent is in `reshaped` when a node leaves and when it returns.
2. `parent_of` keeps naming the parent.
3. A node that already left from below a removed node is in `removed` with it.
4. `sync` runs after the view run and before the release, then again after the release.

A node that returns to the box it had is not in `changed()`.

## Timings

Release build, Intel Xeon at 2.6 GHz, one thread, in microseconds. Each number is the fastest in a run of `lab/layout_bench`, and the middle one of three runs. The fake text answers in a few nanoseconds, so this is the engine alone. Building the tree and `set_style` are not included. Insert, remove and move include `sync`.

| | Sections, 10,606 nodes | Sections, 101,815 nodes | List, 10,002 nodes | List, 100,002 nodes |
|---|---:|---:|---:|---:|
| First layout | 1204 | 13,077 | 1166 | 12,531 |
| Resize the window | 272 | 2740 | 248 | 2745 |
| A leaf changes, same size | 0.1 | 0.1 | 0.1 | 0.4 |
| A leaf grows taller | 0.8 | 1.0 | 42 | 675 |
| Insert a row | 2.3 | 4.9 | 60 | 868 |
| Remove a row | 1.0 | 2.8 | 59 | 864 |
| Move a row | 0.8 | 1.8 | 59 | 862 |
| Insert the last row but one | 2.4 | 4.9 | 57 | 865 |

`Sections` nests scrolling panes, sections, rows and texts, with at most eight children to a section. `List` is one scrolling column that holds every row directly, 2,500 or 25,000 of them. The changes are in the middle, except in the last line.

**A change costs about 30 ns for each direct child of the edited parent, moved or not.** The parent adds up all its children again. The last line shows it: five boxes change, and the list of 25,000 rows still takes 865 µs. In the sections the same change takes 5 µs. A list that long should be virtual. If it cannot be, the fix is a running sum per block of children, which is not built.

## What was checked

Verified, by tests in `pkg/layout`:

- After random edits the kept layout equals one built from nothing, bit for bit, and `changed()` names exactly the boxes that differ. Edits cover styles, text, tracks, inserting, removing and moving, and runs that follow each other without a solve. 400 release seeds of 60 trees with 8 rounds of edits each.
- No child leaves its parent, and children in a line do not overlap, unless a minimum, a scroll axis or a pin asks for it. Same runs.
- A warm resize, text change, style change, insert, remove and move allocate nothing (`@budget(max_heap_allocs: 0)`).
- 10,000 nested levels of all five flows lay out on the default stack of 8 MiB.
- Boxes of rows, columns, wraps, grids, overlays, aspect ratios, pins and baselines match numbers worked out by hand.
- Neighbors share a device pixel edge at six scales, scrolled and not.
- 18 bugs planted one at a time in the engine each make a test fail.

Verified once in a scratch copy, not by a committed test: the four conditions for nodes that leave, over 400 release seeds. Breaking either of the first two makes that test fail. Breaking the third does not, so `pkg/tree` has to test it. The fourth comes from reading `sync`.

Not verified:

- The cost with real text. Shaping will dominate a first layout.
- Any other machine, and macOS in particular. Wall time on this one has varied by up to two times between runs.
- A stack smaller than the default.
