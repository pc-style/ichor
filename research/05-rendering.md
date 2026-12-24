# 05. Rendering

`ichor.scene` describes a frame as flat arrays, `DrawList` turns it into draw calls, and `ichor.render` turns those into pixels: on the CPU as the reference, and through Metal. This says what we chose, against what, and why.

**Verified** means an experiment or a test in this repository shows it, and names it. **Read** means it comes from the source of another project. **Unverified** means neither.

## Decisions

| Question | Choice |
|---|---|
| Instance format | One struct per kind, plus a 16-byte slot, which most glyphs do without |
| Order and batching | Overlap grid and levels, with no limit on either |
| Plain, opaque boxes | Batches and a pipeline of their own, without blending |
| Rounded clips | A chain of clips evaluated in the fragment shader |
| Antialiasing | Analytic coverage without screen derivatives |
| Shadows | Closed form between the corners, six-point quadrature at the corners |
| Color | Blend in encoded sRGB, mix gradients in sRGB or Oklab |
| Frame buffers | Three sets, reused when the frame that used them is done or has failed |
| Shaders | Structs generated from Blood, functions by hand |
| Paths and icons | Outlines as coverage along their edge, worked out on the CPU and kept while it stays the same |

## One struct per kind keeps glyphs small

Rune draws everything from one 128-byte instance (read, `rune-paint/src/instance.rs:328`), and later had to add a 24-byte glyph format beside it. The uber instance saves pipeline changes, but text is most of a screen: 20,000 glyphs at 128 bytes are 2.6 MB a frame.

Our kinds are 64 bytes for a quad, 44 for a shadow, 60 for an image, 56 for an outline and 32 for a glyph (verified, `pkg/scene/scene_tests.blood`). Sorting by kind already brings the pipeline changes down to a handful, so the uber instance has little left to save.

A draw call reads `Slot { index, opacity, pixels }`. The slot points into the array of its kind, so sorting moves 16 bytes and not the primitive. `pixels` is the box to fill, worked out once on the CPU, so both renderers visit exactly the same pixels.

## Batching: levels from an overlap grid

An item must be drawn after everything it covers. Items that share no pixel may trade places. `DrawList.build` gives each item a key of level, kind and texture that is at least the highest key below it, and draws in key order.

| | Finds overlap with | Limit |
|---|---|---|
| GPUI (read, `gpui/src/scene/bounds_tree.rs`) | A paged R-tree in three size tiers | None |
| `pkg/ui` (read, `ui/gpu/encode.blood:489-560`) | 16 boxes per layer | 255 bands, after which overlapping draws can swap |
| Rune (read, `draw/runs/hoist.rs:23`) | Disjoint runs among the next 8 | Misses anything further away |
| Ichor | A grid of cells of 256 by 64 pixels, or of 64 by 64 on a crowded screen | None |

GPUI's rule for sharing a level is the same as ours. The difference is the search: a grid cell lists what touches it, needs no balancing, and is emptied by clearing two arrays. A cell with more than 192 items stops listing them and treats all of them as covering it, which can cost a draw call and never the order. As long as items come in the order of kinds, as on a page of text, nothing is compared at all. Wide cells suit rows and lines of text. With more than four items for each, searching their lists costs more than it saves, and the grid takes narrow ones (verified, instruction counts for widths of 64, 128 and 256).

Verified in `pkg/scene/draw_list_tests.blood`: on 59 random scenes, no two items that share a pixel change places. The test fails for each of three bugs planted in the planner. In `pkg/render/cpu_tests.blood`, 25 random scenes drawn sorted and unsorted differ by at most 1 of 255, and only through groups that are faded item by item.

Costs of a warm frame, verified with `lab/render_cost` (best of 60, 2.6 GHz Xeon orb, times vary between runs):

| Scene | Fill | Plan | Draw calls | In painter's order | Allocations |
|---|---|---|---|---|---|
| 10,000 quads in a grid | 0.11 ms | 0.45 ms | 1 | 1 | 0 |
| 10,000 quads in a pile | 0.14 ms | 0.24 ms | 1 | 1 | 0 |
| Cards with shadow, icon, text and menus | 0.40 ms | 0.81 ms | **14** | **3,300** | 0 |

The cards are the reason to sort. Filling 10,000 quads and 20,000 glyphs again takes about 0.4 ms, so a frame can be rebuilt and nothing has to be replayed.

**A group that fades** needs an offscreen texture only where its items overlap. The planner knows whether they do, and fades the items one by one otherwise. Passes for groups come first, so no pass is interrupted and resumed, which on a tile-based GPU would write the whole target to memory and read it back.

## Most glyphs need no slot

Text is most of a screen. The plan of `one`, 500 cells with 3,000 glyphs, took 948 thousand instructions, and 223 of them wrote a slot for each glyph. **Now a draw call for glyphs names a stretch of `Scene.glyphs`**, and the vertex shader finds the pixels of each glyph and cuts them to its clips. `DrawList.direct` alone decides that: the runs of the call have to follow each other in the scene, and none may fade. Otherwise the whole call has slots, so there are as many draw calls as before.

| Thousand instructions for a plan | With slots | Without | GPUI |
|---|---:|---:|---:|
| `one` and `cells` of `lab/perf-gpui` | 948 | **690** | 1,619 and 1,615 |
| `wheel`, a list with 1,113 glyphs | 200 | **115** | 478 |
| `scroll-code` of the bench, 9,087 glyphs | 1,331 | **472** | not measured |
| A table of 1,500 cells that each clip 8 letters | 3,328 | **2,375** | not measured |
| The same with the letters of the cells on two pages in turns | 3,594 | 3,582 | not measured |

Verified with callgrind. GPUI at 3a887c8 spends its share in `BoundsTree::insert` (794 for `one`), the sorting in `Scene::finish` (757) and the walk over the batches (68), and cached lines do not spare it that.

- **The GPU takes the same time**: 97.5 to 97.9 us for a picture of `scroll-code` against 97.7 to 98.0 with slots, and 130.5 to 130.9 against 130.6 to 131.7 for the table. No screen was more than 0.1 us slower. These times do not compare with the ones of plain boxes below, which come from another run. The vertices alone take 9.7 us both ways (verified on the virtual M6, `lab/render_glyphs`).
- **A scope costs nothing extra.** The table without its letters takes 1,109 thousand both ways, and 2,835 with 4,500 cells.
- **One glyph from another page brings the slots back**, for example an emoji between two lines, because the runs around it no longer follow each other. So does text that fades. All 15 screens of the bench with text do without slots.
- The pictures are equal at every pixel, on Metal in 900 random ones at 1x, 1.5x and 2x (verified, same lab, where 14 mistakes planted in the shader each show), and on the CPU in 200 (verified, `cpu_tests.blood`).

What else we tried on the plan (verified with probes that are not kept): a tighter loop over the grid and a shorter one over glyphs save 4% together, and `std.simd` makes it 6% dearer. Keeping the order of the last frame takes `one` from 948 to 678 and `tints` to 442, and does nothing for `cells`. We left it out.

## Plain boxes: no blending, and a shader that only returns a color

A GPU spends time on the code of a shader also where that code does not run, and while boxes are blended it also shades what a later box covers (measured by 12, `research/12-performance.md`). So `DrawList` puts a box into a batch of kind `Plain` if every pixel it shows has one opaque color: solid fill, square corners, no border, no fading, not turned, and its visible edges and clips between pixels. Plain boxes come first in their level. One that lies on a rounded box stays with the other quads, so no box needs a level of its own.

**A large box with a border or round corners is drawn in parts**: a plain middle, and up to four parts of its edge with the general shader. No pixel is in two parts, so nothing is blended twice. The middle of a ring, such as the one around the focus, is left out. Over a shadow the middle goes into a second plain batch of that level, which is one more draw call, on a screen that has shadows.

GPU time for one picture of `lab/perf-gpui`, each drawn 64 times on the virtual M6, twice, within 0.4 us (verified; GPUI's numbers are 12's, from another Mac of that kind):

| Case | All boxes alike | Plain batches | And middles apart | GPUI | Draw calls |
|---|---:|---:|---:|---:|---|
| `cells` and `one`, 500 opaque cells with numbers | 114 us | 62 us | **62 us** | 74 and 70 us | 2, as at first |
| `back`, a list with a search field | 122 us | 102 us | **65 us** | 61 us | 4 instead of 3 |

One box with a border and round corners takes 0.64 us whole and 0.28 in parts at 64 x 64 pixels, 2.3 and 0.5 at 128 x 128, 22 and 1.3 at 2400 x 68, and 240 and 13 to 18 at 1700 x 1000 (verified, `lab/render_wide`).

So the GPU gains at any size, and the plan decides the limit: 16,384 pixels, the area of 128 by 128. With 4,096 the settings screens also split their buttons and take up to 1.9% more instructions a frame. With 16,384 no screen of the bench takes more than 0.7% more. Left whole: translucent boxes, gradients, boxes that fade or turn, and those under a rounded clip. So are boxes without a border or round corners that end between pixels, such as rows of 23.8 points. Splitting those too costs `scroll-list` 7.7% more instructions (verified).

**A card hides most of its shadow.** A shadow of 800 by 600 pixels with a blur of 48 takes 104 us, and 66 us when four clips leave out what an opaque card on it hides (verified, `lab/render_wide`). We draw it whole all the same: usually one large card is open, and 38 us are less than 0.5% of a frame at 120 Hz.

The pictures do not change: 200 random scenes, and 48 with large boxes, are equal with and without all this on the CPU (verified, `cpu_tests.blood`). On Metal a scene of large boxes is equal at three scales, and all pictures stay within the tolerance (verified, `lab/render_metal`).

## Clips: a chain in the shader

A stencil buffer marks pixels as in or out, so a rounded corner has jagged edges unless the whole target is multisampled. Each change of clip also needs draws of its own, which ends a batch.

Instead, every primitive names a scope, a scope names a clip, and a clip names its parent. The shader multiplies the coverage of each clip on the way up. **A clip never breaks a batch.** Its price is one more shape test per pixel and level, which `Scene.clipped` keeps low: it folds nested rectangles into one and drops a rounded clip that does not cut the inner one (verified, `scene_tests.blood`). GPUI clips primitives to a rectangle only (read, `content_mask` in `shaders.metal`). Ours can be rounded, nested, and turned against each other (verified, the fifth row of the gallery). One known flaw: a child that ends exactly on its parent's rounded edge is faded twice there. Browsers show the same thin line.

## Antialiasing without derivatives

Shaders usually take the width of a pixel from `fwidth`, which compares neighboring pixels. The CPU has no such neighbors, and the result is wrong where a formula has a kink. We work out the slope from the transform instead, so CPU and GPU evaluate one formula at one point.

- A straight edge covers the exact share of the pixel, also for a line thinner than a pixel. A distance field alone gets thin lines wrong: a quarter-pixel line would show at 62%.
- An arc uses the distance to a circle, or a first-order estimate for the ellipses that uneven borders and uneven scales produce.
- A border's share is `1 - inner / outer`, so a side of zero width shows none of the border color, even between two pixels.

Verified in `pkg/render/shape_tests.blood`: thin lines are exact to 1e-6, and a circle of radius 10, plain or squeezed to an ellipse, covers its true area within one pixel.

## Metal draws what the CPU renderer draws

The tolerance is **1 of 255 in every channel of every pixel**, and every compared picture is within it. Verified with `lab/render_metal` on macOS 27.3, on the virtual M6 GPU of a Mac satellite:

| Picture | Size | Largest difference | Pixels that differ |
|---|---|---|---|
| Gallery at 1x, 1.5x and 2x | up to 1440 x 1320 | 1 | 1.1% to 1.2% |
| A scrolled inbox from `ichor.Ui` | 1040 x 720 | 0 | 0 |
| `lab/first_view`, before and after two clicks | 920 x 640 | 0 | 0 |
| Large boxes in parts, on and between pixels, over shadows, clipped and fading | 840 x 660 | 1 | 3.7% |
| Nine icon files, twice each, in four frames that keep coverage | 540 x 120 | 0 | 0 |

Mistakes planted in the shader show that the tolerance is tight. Moving the edge of an arc by 0.02 pixels gives a difference of 5 to 7, and one shadow weight that is 1% off gives 2. Ignoring clips, borders, the opacity of groups or Oklab gives 129 to 255. A plain color that is 2% off shows in 7 of 14 pictures. Two plants stayed within 1: texel weights rounded to 1/256, as a sampler does it, and glyphs rounded to pixels at exactly one half. So the pictures do not prove those two choices necessary.

A warm frame of the cards above takes 0.34 ms to plan, 0.03 ms to encode and 4.7 ms on the GPU at 3200 x 2000, and 10,000 quads in a grid take 0.18, 0.03 and 5.7 ms (best of 60). Planning and encoding allocate nothing.

The GPU times come from a virtual GPU and say little about a real one (unverified). Metal's API validation reports no error, and `leaks` finds none. Metal's shader validation cannot run there: a program of 20 lines that only reads one buffer hangs that GPU too. **Our shaders are unchecked by that tool**, so nothing has looked for reads outside a buffer. `MetalRenderer.present`, which draws into a window, works in `lab.window` (seen on that Mac). Outlines have not been drawn in a window yet (unverified).

## Shadows: exact except at the corners

A Gaussian blur of a rectangle has a closed form. Rounded corners do not, and the usual shaders approximate. We compared them with the blur integrated over 600 rows, on 6,000 random points, most of them near a corner. Errors are in steps of 1/255 for an opaque shadow. Verified, `lab/render_shadow`:

| Method | Mean | Worst |
|---|---|---|
| Ichor | 0.2 | **1.5** |
| Four rows, Wallace's method as in Rune | 0.6 | 17 |
| Levien's closed form as in GPUI | 1.0 | 19 |

We use the closed form between the corners and six Gauss-Legendre rows in each band that holds corners. Those rows are taken along the axis on which the nearest arc is steeper. Near the top of a wide arc one row differs a lot from the next, and a trial without that step was off by up to 19 (unverified here: the script was not kept). The cost is up to 12 rows a pixel against Wallace's 4.

## Color

The target is 8-bit sRGB, and blending mixes the encoded values. That is physically wrong and also what GPUI does (read), and browsers and design tools as far as we know (unverified), so a translucent color from a design file looks as it did there. Blending linear light would change every such color.

Gradients are the exception. Encoded sRGB passes through gray between two hues, so a gradient can mix in Oklab instead (verified, the second row of the gallery). Stops are premultiplied, so a fade to transparent does not darken. The CPU renderer rounds to 8 bits after every blend, because the GPU does. Not done: Display P3, dithering of long gradients, and contrast adjustment for text.

## `pkg/shader` cannot generate our shaders, `abi` can generate their structs

`pkg/shader` allows one struct called `Params` and no textures or arrays (read, `shader/README.md:107`), and our shaders need arrays of structs and glyph pages.

`@derive(abi.Metal)` writes the Metal spelling of a Blood struct with a `static_assert` for its size and every offset. A layout that differs would not compile, so **the layouts cannot drift**. The functions are written by hand in `pkg/render/shader.blood`, named like their Blood twins.

## Frame buffers

Each of three frames in flight has one buffer per array. Before the CPU writes to a set again, it waits until the frame that used it is done. Nothing needs a completion handler, which would call into Blood from a thread of Metal's. GPUI returns buffers to a shared pool from a completion handler (read, `metal_renderer.rs:588`). Texture changes are copied by the frame's own command buffer before its draws, so an earlier frame never sees a texel change.

**The memory for a large picture goes back.** Room for more than 4 MB of texels is released once a frame needs less than a quarter of it, in `TextureUpdates` at once and in Metal when the GPU is done with it. So a picture that comes in strips of 4 MB allocates only at its first ones. After a picture of 16 MB went through all three sets, Metal held 1.7 to 1.9 MB again a few frames later, and 75 MB without this (verified, `lab/render_failures`). A texture that is replaced or removed before a backend took it leaves no bytes behind, so a hidden window whose view goes on does not grow (verified, `pkg/render/cpu_tests.blood`).

## When Metal or the GPU fails, a picture is lost and nothing else

Verified with `lab/render_failures`, which replaces Objective-C methods at run time and so tests the renderer that programs use, on macOS 27.3 and the virtual GPU of a Mac satellite:

| What goes wrong | What the user sees |
|---|---|
| Metal refuses something while the renderer is made | The program gets a `MetalError`, before a window opens |
| Metal refuses a buffer, texture, encoder or drawable for a frame | The window keeps its picture, and `present` returns false |
| The GPU does not finish earlier frames, or one during a resize | The same. The first `present` takes 1 s to say so, and the next ones up to 20 ms |
| An image has a side of 0 or of more than 16,384 texels | That image is missing. Handed to Metal, it **ends the program** (seen, exit code 134), so `TextureUpdates.create` leaves it out (verified, `cpu_tests.blood`) |
| The GPU fails a frame after `present` returned true | That picture is missing, or lacks new letters and images, **until the next frame is drawn** |

- **Every call that may answer nil was refused once**: 24 in `new`, 23 in `present`, 25 in `render`. Each time the old scene still looked right, so nothing of the texture changes was applied, and the next frame drew the gallery as the CPU does.
- **A frame that fails does not always set its event.** A command buffer that ran out of memory did, and one that Metal ended after 5.5 s of waiting did not (`lab.render_failures gpu`). So the renderer waits for the event in steps of 100 ms, asks the command buffer for its status after each, and gives up after a second. Until then it changes no buffer and commits nothing.
- **After two or three failures Metal ignores everything the same queue is given**, and a new queue works. So the renderer makes a new one after any failure.
- The texture changes of a failed frame are made again by the next, together with those that came after it. A GPU that fails 400 frames in a row does not make that list longer.
- `waitUntilCompleted` did not return within two minutes from a shader that never ends, and then no program could use that GPU. Do not try this again: only a new machine helped.
- **During a resize `present` waits until the GPU has drawn the frame**, with the same limit. `waitUntilScheduled` would be shorter but has none. In 492 recorded frames of a drag through 156 sizes, a border around the content was at the right and bottom edge of the window in every one, and as many frames were drawn as before (verified, `lab/render_waits`).
- **Not verified:** any of this on a real GPU.

## One refresh is left out when the display falls behind

A layer has three drawables. Once all are taken, `nextDrawable` blocks the main thread until the display gives one back, and as every refresh gets a new frame, that never ends by itself. `lab/render_waits/run.sh` slides 100 boxes for 900 frames through `ichor.desktop.run`, on the virtual Mac at 60 Hz (verified):

| | Runs | Waits over half a refresh | Most in a row |
|---|---:|---:|---:|
| Before | 9 | 3,268 of 8,100 frames, in 7 runs | 796 |
| Now | 15 | 41 of 13,500 frames | 1 |

`ichor.desktop` tells `ichor.app` when `present` waited for more than a quarter of a refresh, and the app gives the next refresh no picture. Each such wait costs one picture. Motion goes by the time of a frame, so the next picture is where it would have been anyway, and a click shows one refresh later at most (verified, `pkg/app/run_tests.blood`). GPUI asks for its drawable on another thread (read by 12), which costs no picture but needs a renderer that two threads share. **Not verified:** a real display, and 120 Hz.

## Outlines: coverage along the edge

- **Triangles** need multisampling for smooth edges and have to be cut again when the scale changes.
- **Curves evaluated per pixel**, as GPUI does with tiles (read, `shaders.metal:778-900`) and Slug does, stay sharp at any scale. They cost the most per pixel and are the most code.
- **Whole tiles of coverage** rasterized on the CPU need nothing new on the GPU. Their cost grows with the area.
- **Coverage along the edge only** keeps bytes for the pixels near the outline and fills the inside as plain boxes. Its cost grows with the length of the outline.

Blood's `svg` package draws whole tiles, with one allocation each. A stroked gear takes 40 us at 16 px, 380 us at 256 px and 2.4 ms at 1024 px, parsing included (verified, `lab/render_paths`, best of 200).

`Scene.fill` and `Scene.stroke` take the last way, and icons do too. `DrawList.build` cuts curves into lines at most 0.05 pixels off, widens strokes in the outline's own points, and adds up signed areas in tiles of 8 by 8 pixels. Tiles that an edge crosses get a byte for each pixel. The others need one slot for a whole run of them. Both renderers read the same bytes, so they cannot disagree about a shape.

A line of 1,000 points in a chart of 2400 by 800 pixels takes 1.1 ms and 0.13 MB of coverage, against 1.5 ms and 1.9 MB as a whole tile from `svg`. One of 10,000 points takes 8.6 ms and 1.0 MB, and the area below 1,000 points 0.7 ms and 0.10 MB. Nothing is allocated once warm (verified, `lab/render_paths`, best of 100 or 200).

So the gain is in bytes more than in time. Half of the instructions turn sums into bytes, at about 50 for each pixel, and that loop works on one pixel at a time. Doing eight rows at once should help most (unverified). A frame with many long curves is too slow until then.

Compared with 64 samples a pixel on 240 random shapes, no pixel of a simple shape or a smooth stroke is off by more than 0.09, and no pixel that is wholly inside or outside is off by a quarter in any shape (verified, `lab/render_outlines`). **Where edges of one outline overlap inside a pixel, that pixel can be wrong**: 182 of 983,040 pixels were off by more than a quarter, the worst by 0.77. Sums of areas cannot tell an overlap from two neighbors, so two strokes that lie on each other and cover half a pixel fill it. FreeType has the same flaw as far as we know (unverified). Dashes are not there.

## Icons: whole SVG files, drawn as outlines

`Scene.svg` reads a file into a scene once, and `ui.icon` shows it in the color of the text around it. `Path.svg` reads only the text of a path. We read whole files because 1,085 of the 2,537 files of Lucide use more than `path`.

**What the reader does not know is an error that names it**, such as `<g>`, `transform`, `style` or a color. Of 40,118 files in ten icon sets it reads 40,111 (verified once, the sets are not in this repository). One file is empty on purpose, four are fonts or sprites, and two are icons: `align-top` of Bootstrap uses `transform` and `opencollective` uses `fill-opacity`.

36 icons, compared with Chrome and with "truth", which is Chrome's drawing at 16 times the size averaged down (verified, `lab/render_icons/run.sh` and `truth.sh`). Numbers are steps of 255, and means are over pixels with ink:

| Size | Ours to Chrome: worst, mean | Ours to truth: worst, mean | Chrome to truth: worst, mean |
|---|---|---|---|
| 16 at 1x | 93, 9.9 | 90, 3.6 | 80, 9.7 |
| 16 at 2x | 109, 6.7 | 107, 2.0 | 107, 6.7 |
| 24 at 2x | 123, 3.7 | 110, 1.2 | 96, 4.0 |
| 64 at 2x | **133**, 2.0 | not drawn | not drawn |

So we are closer on average, and **our worst pixels are as bad as Chrome's or a little worse**. A sample of 8,013 icons from the ten sets at 24 points and 1x differs from Chrome by at most 211, and by more than 64 in 0.1% of the inked pixels. In the 100 icons that differ most, 46 pixels are more than 128 apart. Chrome is nearer to the truth in 28 of them and we are in 18 (verified once, script not kept).

The pixels that we get wrong are those where strokes or parts of one icon lie on each other, as described above. Heroicons does that most: in `film` and `envelope` such lines look bolder than they should. Combining the parts of an outline by their largest coverage instead of their sum might cure most of it (unverified).

Damaged files, all verified with `lab/render_icons`:

- 1,000,000 files with damaged text or numbers did not trap. 231,129 of them were still valid and were drawn. Reading took at most 0.7 ms and drawing 26 ms. Reading a hostile file of 1 MB (`big.py`) takes at most 50 ms and 28 MB.
- **Drawing has no such limit.** The time grows with each curve and shape. One valid file of 1 MB took up to 7 seconds to plan and draw with the CPU renderer, and 20 KB of curves took 0.14 s. That is paid when the file first shows and whenever it changes size, so an app that shows files from strangers has to limit their length.

## Coverage is kept from one frame to the next

`DrawList` keeps what the outlines of the last frame covered, and copies it when the next frame draws the same (`pkg/scene/kept.blood`). Two outlines are the same if they have equal steps, fill rule or stroke, transform, size in pixels, and position within a pixel. The hash only finds candidates, and the steps are then compared, because two different outlines with one hash are easy to make (verified, `kept_tests.blood`).

200 different Lucide icons at 16 points and 2x, in thousands of instructions a frame, view included, and the best time of the plan (verified, `lab.render_icons frames` under callgrind):

| From one frame to the next | Before | Now | Plan before | Plan now |
|---|---:|---:|---:|---:|
| Nothing changes, and the view does not run | 34,582 | **1,348** | 3.4 ms | 0.06 ms |
| Every icon gets another color | 35,541 | 2,398 | 3.4 ms | 0.06 ms |
| All move by a whole pixel | 35,638 | 2,538 | 3.5 ms | 0.06 ms |
| **All move by part of a pixel** | 35,997 | 2,566 | 3.5 ms | 0.06 ms |
| All change size | 37,601 | 35,437 | 3.7 ms | 3.7 ms |

- **Color, fading and whole pixels cost nothing extra.** Another size or another part of a pixel covers other pixels, so it is rasterized again, and so is an icon that turns. Finding that out costs 1%, which the table hides: "Now" also has the shortcut that `Transform.bounds` takes for a box that is not mirrored or turned, worth 140 to 360.
- **Icons go to whole pixels, as letters do**, or the fourth row would be as slow as before. `ui.icon` rounds its corner and what moves it, each by itself, because that is what happens to letters. In a row that slides, icon and label step in the same frames (verified, `icon_tests.blood` and `lab.render_icons slide`). `ui.canvas`, and anything that scales or turns, stays between pixels.
- **Scrolling moves the picture by whole pixels, all of it at once**, so an icon stays with its label. `Ui` keeps the exact offset and draws, hits and reports the rounded one. The rows of a list have another place in its content each time others come or go above them, so a list rounds from where its rows were before that. Otherwise rows of mixed heights shift against each other by a pixel (verified at 1x to 3x, `pkg/ichor/scroll_tests.blood`).
- An entry lives as long as every frame draws it. One frame without it drops it, so nothing has to be counted or limited.
- It costs 278 KB of data for the 200 icons: 125 KB of coverage a second time, 91 KB of steps, and 62 KB of tables. What arrays reserve beyond that is not counted. A chart line of 10,000 points takes about 1.4 MB (computed).
- Positions are rounded to 1/256 of a pixel, because an outline that moves by whole pixels lands on almost the same part of one, but seldom on exactly the same. No pixel of the 200 icons changed at seven sizes.
- A list draws the same whatever it drew before: 300 random histories gave the same slots, patches and bytes as a new list (verified, `kept_tests.blood`).

## macOS 15 and 26 have all that we call

The same programs ran on macOS 15.8.5 and 26.7.4 as on 27.3.1, on virtual Macs with Apple silicon, and behaved the same (verified, `lab/render_systems`):

- **No call is missing.** `run.sh` looks up the 241 AppKit and Metal calls and 203 symbols that we use. All three systems have every one. AppKit stops a program at a missing call only when it gets there, so run this again after new bindings.
- **An app packed on macOS 27 runs on 15 and 26**: it starts, draws, scrolls, and takes keys, dead keys and clicks. One packed on 15 or 26 runs there too.
- Every picture of `lab.render_metal` is within 1 of 255 of the CPU, and Metal's API validation has no complaint. `render_glyphs check`, `render_failures`, `access_mac` and `platform_ranges` find nothing wrong.
- `apps.sh` drives menus, the menu bar, both file dialogs, light and dark, unsaved work, a window edge, full screen and Studio. Nothing differed from what we expect, except for the looks of macOS itself.
- **Packing an app needs Xcode 16.3 or newer**, also on macOS 15. With 15.4 to 16.2, `blood build --release` works and `--lto full` fails with `undefined value '@llvm.fshr.i64'`: Blood calls that function without a declaration, which only newer versions of clang accept.
- Not tried: a Mac with a real GPU or display on any of the three, macOS 15 before 15.8, and VoiceOver itself.

## Vulkan draws it too

`lab/render_metal` compares the same pictures on Linux, where it uses `ichor.vulkan`. Verified on llvmpipe, Mesa's Vulkan driver that runs on the CPU (Mesa 25.0.7). **No real GPU has drawn any of it yet**, so nothing is known about its speed there.

- Pictures from `ichor.Ui` and the icons are within 1 of 255. The gallery, the clips and the large boxes are within 3, and at most 0.2% of their pixels are off by more than 1.
- In the gallery those pixels lie where soft shadows or other translucent layers overlap, and 87% of their channels are too dark. The likely reason is that this driver rounds down each time it blends, but only a real GPU can show it.
- Khronos' validation layer has no complaint, also with its checks for synchronization. It reports a hazard at once when the order between two copies into a texture is taken out.
- `pkg/vulkan/shader_tests.blood` holds the rows that the shaders read against the size of Blood's structs.
- Not handled: a GPU that is lost. Then every later frame fails, and the program has to make a new renderer with all its textures.

## Shapes that a view paints

A view cannot store a block, so `ui.canvas` runs its block at once and records what it paints as an ordinary `Scene`. `Ui` keeps that scene, compares it with the next one to see whether the window needs a new picture, and draws it with `Scene.place`.

- A placed scene looks as if it had been drawn there, also when it is turned, squeezed or cut off (verified, `pkg/render/cpu_tests.blood`).
- The view runs before layout, so a canvas paints for the size of the last one. When layout then gives it another size, the view runs once more at the end of the event, and never more than once. A canvas whose size never settles shows what it painted, cut off at its box (verified, `pkg/ichor/canvas_tests.blood`).
- A warm canvas allocates nothing, also when it paints something else (verified, same tests).
- `fill` and `stroke` lend their block the scene's own array of steps. Each has to call the block itself, because Blood refuses to pass a block on to a shared helper (`block_expand`).
