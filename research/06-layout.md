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
