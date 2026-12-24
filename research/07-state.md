# 7. State: what runs again after a change

**Run the whole view after each input. Virtual lists keep it small enough that a code editor takes 30 us and a chat 21 us, so neither needs a dependency graph, or any skipping at all.** For the few views that do, `ichor.state` offers one primitive: a part that is skipped while its input is equal to the last one.

Blood 0.0.19, 8-vCPU Xeon at 2.6 GHz, release builds. Times are the fastest run over at least three processes, because the same code can take 1.7 times as long in the next one: two of five editor runs did. They cover the view, matching `ichor.tree`, and comparing a 72-byte style per node and the text of each label. They leave out layout, paint and `@caller`, except where the real `Ui` is named. I did not count instructions, so read differences under about 25% as noise.

## 1 ms is 20,000 to 73,000 nodes

`lab.state.sizes.main`, a full run that changes nothing:

| Row | ns per node | Nodes in 1 ms | Nodes in 2 ms |
|---|---:|---:|---:|
| Light: 4 nodes, nothing formatted | 14 | 73,000 (18,200 rows) | 144,000 |
| Typical: 9 nodes, 3 formatted strings, 4 mixed colors | 27 | 37,000 (4,100 rows) | 73,000 |
| Heavy: 14 nodes, 8 formatted strings, 9 mixed colors | 51 | 20,000 (1,400 rows) | 39,000 |

A click runs the view up to its target and then builds. In the real `Ui`, with 1,000 rows and 9,002 nodes, a build takes 321 us and a click in the last row 474 us, so plan for 1.5 times the build. That is 36 ns per node, with `@caller`, an idle layout pass and placing every box included.

## Virtual lists already cover an editor and a chat

`lab.state.apps.main`. The editor has two panes of 60 visible lines out of 10,000, a file list, tabs and a status bar, and it splits every visible line into colored runs again on each run. The chat shows 30 messages out of 10,000 and splits their markup again on each run.

| App and change | Full run | One part around each pane |
|---|---:|---:|
| Editor, 525 nodes, nothing changed | 30.1 us | 2.3 us |
| Editor, typed in one pane | 30.2 us | 16.1 us |
| Editor, scrolled one pane | 33.1 us | 18.7 us |
| Chat, 396 nodes, typed in the composer | 21.2 us | 2.1 us |
| Chat, one message liked | 20.9 us | 21.0 us |

At 120 Hz a frame has 8,333 us. The parts save at most 28 us of that, so they are not worth adding here.

A part pays for itself in two cases: a long list that is not virtual, and a component much more expensive than these. A full Markdown parser or a syntax highlighter that runs in the view would be one. I have not measured either.

## The best primitive is a part whose view is a `fn` value

```blood
ui.part(mut row, (on, theme), draw_row)   // fn draw_row(mut ui: Ui, mut row: Row, move with: (bool, Theme))
```

The part hashes everything it is given and compares one number with the last run. Its view is a `fn` value, and Blood refuses a `fn` value that captures anything. So **a part cannot read a value it did not list**, which is the usual bug of every `memo`. The closure form in `lab/api_h1` compiles with that bug and needs an audit at run time to find it.

| Way to decide | Cost of a check | When the author gets it wrong |
|---|---|---|
| Hash of the input, closure view | as below | Stale screen, no error |
| **Hash of the input, `fn` view** | 2.5 ns for a theme, 4.7 ns for a 64-byte item | Does not compile. A hand-written `Hash` that leaves a field out can still go stale |
| Revision in the type (`Rev<T>`) | 2.5 ns at any size | A write outside `edit` does not compile. `edit` while drawing runs the part every time |
| Key written by the author | 2.5 ns | Stale screen, no error |

The key is the trap. My first benchmark had it: five hand-written row keys left out the theme, and nothing complained.

**Do not hash a whole document.** The check then costs more than the view it saves:

| Input | Hash |
|---|---:|
| 30 messages of 364 bytes | 2.4 us |
| 10,000 lines | 73 us |
| 10,000 messages | 801 us, against 21 us to run the chat in full |

`Rev<T>` solves this. It holds a large value and a number that changes with each `edit`, and its `Hash` is that number. The part stays the only primitive.

### It works in the real `Ui`

I added `part` to a copy of `pkg/ichor` at `4457f2a`. It needs a `parts: ichor.state.Parts` field, a call to `ui.parts.wake(ui.tree, target)` in `Ui.activate` before the input pass, and this:

```blood
pub fn Ui.part<S: std.Hash, A: std.Hash>(mut ui: Ui, mut state: S, move with: A, view: fn(mut Ui, mut S, move A) -> (), @caller site: std.Site) {
    if ui.handled { return }
    let salt = ui.salt
    let id = ui.enter(site, Node { flow: .Column }, "")
    ui.salt = 0
    let run = if ui.pass is .Input { ui.parts.is_awake(id) } else { ui.parts.enter(id, ichor.state.stamp(state, with)) }
    if run { view(mut ui, mut state, move with) } else { ui.tree.keep() }
    ui.close(salt)
}
```

`ichor`'s own tests passed with it, and so did clicks inside a part, beside one, and on one that had just reopened. With 1,000 rows and a part around each:

| Real `Ui`, 9,002 nodes | Full | Parts |
|---|---:|---:|
| Build, nothing changed | 321 us | 118 us |
| Build, one row changed | 323 us | 122 us |
| Click in the last row, then build | 474 us | 139 us |

About 90 us of each number is `Ui.place`, which walks every node after each build, whether or not a box moved. With that call taken out, one changed row costs 28 us with parts and 246 us in full.

A part adds a node, and so a box. Here it is a column that hugs its content. A pane that fills its space needs `part` to take a `Style`.

## On one list, the graph loses even when it is allowed to compete

`lab.state.main`: the app from the brief with 1,000 rows and no virtual list, 9,011 nodes. After each of the first 8 changes, every candidate was compared with a fresh full run: no stale nodes.

| Way | Nothing changed | One row | Selection | Theme | Components run for one row |
|---|---:|---:|---:|---:|---:|
| Full run | 247 us | 246 us | 246 us | 246 us | 1,003 |
| Hash of the row | 14.3 us | 14.6 us | 15.0 us | 250 us | 4 |
| Kept copy, compared by field | 17.7 us | 18.3 us | 18.1 us | 257 us | 4 |
| Revision per row | 12.4 us | 13.2 us | 13.1 us | 251 us | 4 |
| Dependency graph | under 0.1 us | 22.0 us | 21.2 us | 296 us | 3 |
| Memos checked by pulling | 20.0 us | 21.0 us | 20.4 us | 260 us | 3 |

The graph wins only when nothing changed, and then the runtime does not run the view at all. For one row it still has to walk past the other 999. It also keeps about 72 bytes per component and 24 per read (counted from its structs), against 13 bytes per tree slot for parts. A graph fed by a service is no longer possible in any case, because views cannot use services.

## `ichor.state`

`Parts` holds the last input of each part, by tree slot.

| Call | When |
|---|---|
| `parts.enter(id, stamp(state, with))` | Build pass, after `Tree.open`. False means `Tree.keep` |
| `parts.wake(tree, id)` | Before an input pass, for its target. Also when local state, hover or focus changes under `id`, since a part's input does not include them |
| `parts.is_awake(id)` | Input pass: enter only these parts |

- **Several writes** before a build are one update. A write that is undone before the build runs nothing.
- **A write while drawing** shows in the next build, because the input is hashed before the view runs. Nothing schedules that build, so the runtime should report such writes.
- **An async result** calls `wake` with the id it started from. False means the component is gone, also when its slot has been reused.
- **A removed component** leaves nothing to clean up. Its entry names the generation of the node it was about, so a new part in the same slot always runs.
- **Derived values** are computed in the view. Filtering 10,000 titles by substring takes about 0.2 ms. Past that, keep the result in the application's state.

### What the model check shows

`protocol_tests.blood` drives the real `Parts` and `Tree` through every step from all 12,928 states of a small view: a part inside a part, and one beside them that comes and goes. The steps are writes, local state, clicks that are taken, clicks that are not, results on time and too late, builds, and builds that write. In each state the screen, the parts that ran and how often they ran must match the model. That covers no lost update, no stale read, no part run twice in a pass, and none run after removal. The model does not reach hash collisions, or more than two levels.

An input pass can open a part before any build has. An earlier version of `Parts` then left a panel empty if it closed and reopened with the same input just before a click, and the model missed it because every click in it ended early. Clicks that nothing takes now cover that.

Nine planted bugs in `Parts` and one in `Rev` each failed a test. A separate test shows that one changed row out of 1,000 runs one part and allocates nothing. Strings the application formats still allocate when they pass 23 bytes: 380 times per full run of the editor.

## What the compiler accepts

Each was compiled.

- The extra arguments of a part have to be `move`. With a read borrow the compiler assumes that the view might store them in the state, and refuses the call (`view_escapes`).
- `()` has no `Hash`, so a part with no extra arguments needs its own function or a dummy value.
- A shared mutex as input does not compile, since it is `linear`. Neither does a `std.cell.Cell` in a `Rev`.
- `rev.value` can be read anywhere but only written through `edit`. A `get` method is worse: with it, reading an element and editing it in the same block is refused.
- An `@inline` function that takes a `mut` receiver and a closure cannot be called on `docs[i]`, so `Rev.edit` is not inline.
- Traits cannot declare `needs`, and there are no trait objects.
- With `entry:` in a manifest, any other `main` in that package fails to build with `unsupported generics`.

## Scroll bars

What scrolls shows a thin bar while it moves, for a second after, and while the pointer is on it. `Ui.bars` lists the bars that show, so there is no node for one and no work while the list is empty. `Style.bar` is the color of the thumb, and a clear color leaves the bar out, as a text field does (`pkg/ichor/bars.blood`).

**The thumb of a list counts rows.** Its top edge is at the first row in view and its bottom edge at the last one, on a track of `count` rows, each with the part of the row that is cut off. No height of a row out of view goes into that. A thumb that went by the average height would jump whenever other rows are drawn. Rows of equal height put it where a column has it, to 0.1 points. With mixed heights it differs from a column, because it goes by rows. Only padding and the gap that is missing after the last row count with the average height.

**During a drag the thumb stays under the pointer and keeps its length, and the content gives way.** The list looks for the place where the rows above and below the view stand in the same proportion as the track above and below the thumb. It jumps near that place by the average height, draws rows there, and looks again among their real heights. In 1,000,000 rows of 6 to 95 points a step took 1 to 4 runs of the view. In 26,397 random steps through 400 lists it took at most 5, and the thumb was never more than 0.00002 points from the pointer. When the user lets go, the thumb gets the length that it should have at that place, which can differ from before in a short list with mixed heights.

Those two exceptions are all that is left of the guess. In lists of rows that are 3 or 700 points tall, the rows were at most 0.004 rows away from what the thumb said without a gap or padding, and up to 1.6 rows with them.

Instructions per frame, callgrind, `--release --lto full`. For `ui.list`, "without" is a clear `Style.bar`. For the other two it is `main` at 83c3098:

| | Without | With scroll bars |
|---|---:|---:|
| `ui.list` with 1,000,000 rows, 20 points of wheel and a picture | 138,000 | 146,000 (+5%) |
| The same list, one step of a drag, with one run of the view | | 1,208,000 |
| `settings-scroll`, a column of 5,283 nodes, the whole frame | 3,194,000 | 3,357,000 (+5%) |
| `scroll-list`, which never has a bar | 1,580,000 | 1,590,000 (+0.7%) |

`scroll-list` is a plain column whose rows the model picks, so it only shows what the feature costs where nothing scrolls. In `settings-scroll` nearly all of the difference is in paint: while a bar shows, the walk looks after each node whether it has left the one with the bar, for about 30 instructions a node. Leaving out the nodes that do not scroll made it slower.

**To show the bars all the time**, as a setting of macOS does, three things are missing. `ichor.platform` has to report the setting, as it does for less motion. `Ui.place` has to list every node that has something to scroll to, since nothing lists those now, and those bars must not go. Such a bar takes room from the content on a Mac, so layout has to add its width to the padding of the node, and a node whose content only just fits must not switch back and forth. Where the thumb is, how it is drawn, and how the pointer moves it stay as they are.

## Tables: `ui.table`

A table is a header above a `ui.list`, both in a container that scrolls sideways. So the header stays while the rows scroll, goes along sideways, and any number of rows works. `pkg/ichor/table.blood` has the control, `pkg/ichor/chosen.blood` the rules for choosing rows, and `lab/state_table/search.blood` an application with one.

**The application owns two plain values.** `Columns<By>` has the widths that the user changed, the column to sort by and the direction, and it can be saved as JSON. A drag on an edge first fixes the width of every column to its left, or the edge would not stay under the pointer. `Chosen` has the **keys** of the chosen rows, so another order or a filter cannot choose others. After a sort the arrow keys go on from the new place of the row. A row that is filtered out stays chosen.

**One handler takes presses, keys and tools.** `ui.on_pick() { p => me.pick(p) }?` gets a `Pick`, and `Chosen.pick` applies it. A test compares that with a simple model over random picks while rows are sorted, filtered, moved and added. It found one bug that no example had: after "choose all" in a new order, the keys went on from another row.

**A container with `on_pick` can have the focus.** That is a delivery of its own (`Delivery.Pick`), so `slides` stays with sliders. The rows are one Tab stop and the header is another, with Left and Right inside it. Home, End, Page Up and Page Down only scroll on macOS, also with Shift, and choose a row elsewhere. Thread 10 measured the same in the list view of Finder on macOS 27, and the same rows for Shift with Up and Down.

**`on_pick` answers `Edit.SelectAll`**, so Cmd+A, Ctrl+A and the entry of the menu bar are one path. A table in which only one row can be chosen says `ui.on_pick(one: true)`. It holds the action back, so the entry is disabled and no container around the table hears it. The table has to know this in the view, where the menu bar is built, and so it is no property of `Chosen`.

**`ui.on_letters() { word => me.find(word) }?` goes to a row by its name.** It is a call of its own, because only the application knows the names. It shares the word, the pause of a second and the rules with the menus: one letter again and again goes through all the names with it, and a letter that fits nothing is left out. `Chosen.find` looks at the names one by one from the current row, and compares first letters before anything else. A test compares it with a simple model over random words while rows move.

**The right button chooses the row before anything in the row hears of the press.** The table does that in the capture phase, so a menu that a row opens is about the chosen rows. A chosen row keeps the others, another one is chosen alone, and a press below the rows lets go of all. A press in a popover that was opened from a row does not count. `ui.menu` opens beside the button that it draws, so a menu at the pointer is `ui.popover(at: ..)` with `ui.entry`, as in `lab/state_table/search.blood`.

**In another order the list keeps its place, not its rows.** At its very top every list does that by itself. Further down a list holds the first row in view by its key, so `ui.heads` tells it when the order it shows is another one, whoever changed it. That is what Apple's example for a sorted `NSTableView` does: it sorts, reloads and scrolls nowhere. The rows have to be in the new order in the same run, so a table that is scrolled and that a job sorts later follows the row.

**A list at its very top stays there**, whether its rows are sorted or some come in above. The CSS Scroll Anchoring draft has the same rule. A list that is scrolled by a pixel holds its row, and so does one with `follow: true` at its top, where a chat loads older messages. A random test compares a list at the top with a column that draws every row, while rows come in, are sorted and dragged, and with the focus, a press or an open menu in a row that moves far away.

**While a menu is open over the rows, no key chooses any of them.** Shift with an arrow and "Select All" used to reach the table behind the menu of a row, and "Remove" then took rows that the user never chose. Thread 11 found this with random tests. The entry "Select All" is disabled as long as the menu has the focus.

**A menu that the program scrolls out of sight closes once the focus goes on from it** (`Ui.close_hidden`). It used to wait there and show again later without the focus, for a row that was no longer the chosen one. A popover that loses the focus because it goes out of sight remembers where that went (`Trace` in `above.blood`). If the focus is still there when the popover is back in sight, it takes the focus again. If the focus moves on, `on_dismiss` runs once, also when the view then leaves the popover open. A row of a table has nothing in it that could have the focus, so it goes to the table and the menu closes at once. A popover that never had the focus stays, and so does one with an open question in it.

**The entry of a menu goes by a copy of `Chosen`**, made when the menu opens. A screen reader can select rows behind an open menu, and so can the program. `lab/state_table/search.blood` and the guide show it.

**Dragging an edge does not end the pass**, so the `catch` around `ui.heads` runs only for another order. It used to sort all rows for each point that the edge moved. A drag that is broken off gives every column back the width that the user had made it, or none.

What Blood refuses, and so shaped this:

- A call that takes `mut me.columns` and a block that uses `me` is refused with `call_aliases`, also when it is `@inline`. So the header is a call of its own and not an argument of the table.
- `me.chosen.pick(p, count) { i => me.all[me.found[i]].id }` is refused with `call_aliases` unless `pick` is `@inline`.
- An `@inline` function that calls one of its blocks in two places is refused. So `Chosen.pick` and `Chosen.find` ask for names and keys through one loop.
- A block that lends a name can return `me.all[i].name`. A text that it puts together is refused with `view_escapes`, and a call such as `me.name_of(i)` with `call_aliases`.
- A field default cannot call a function that has default parameters. So there are `Columns.new()` and `Columns.by(.Name)`.

### A cell in view costs 3,000 instructions per frame, and a new one 34,000

One wheel notch of 60 points in 100,000 rows, always into rows not seen before, in a window of 1,200 × 1,000 points at scale 2, with a picture each step. That is about 40 rows in view and 2.5 new ones. Built with `--release --lto full`; the times are from our machines and only good for a rough order:

| | Median | 95th percentile | Event alone | Instructions |
|---|---:|---:|---:|---:|
| `ui.list`, a row is one text | 29 µs | 83 µs | 2.8 µs | 0.42 M |
| 2 columns | 58 µs | 103 µs | 4.8 µs | 0.71 M |
| 8 columns, a cell is a text | 170 µs | 279 µs | 10.3 µs | 1.93 M |
| 8 columns, a cell is a box with a text | 192 µs | 533 µs | 18.3 µs | 2.57 M |

The costs of a cell come from four of these runs: 2 and 8 columns, each with steps of 60 and of 8 points. Of the 1.93 M for eight columns, about 0.96 M go to cells that were in view already, 0.67 M to 20 new cells, and 0.30 M to everything else. By where the time goes (callgrind):

| Part of a notch, 8 columns | Instructions | Share |
|---|---:|---:|
| Sorting the picture into draw calls (`scene.place`, `scene.emit`) | 0.62 M | 32% |
| Shaping new texts | 0.45 M | 23% |
| The rest of `Ui.paint` | 0.50 M | 26% |
| Running the view and its layout, spread over all notches | 0.23 M | 12% |
| Moving boxes by the scroll | 0.13 M | 7% |

**A text with `max_lines: 1` is no longer shaped to learn its height.** The font alone gives it. A list draws rows ahead, about one notch in five, and all their texts used to be shaped in that step. This brought the 95th percentile down from 454 to 279 µs. Another rule keeps a column that fills from growing with its longest name: a text with `max_lines: 1`, a `min_width` and a `Fill` width claims only that `min_width`. A test compares the boxes with those of the text engine, for five texts in three sizes, with letters of other fonts among them.

**A notch, a step on a trackpad and Shift with an arrow allocate nothing once warm.** Over 6,000 steps, eight columns stop after 1,000 notches, 2,000 trackpad steps or 1,000 arrows. Until then the text buffers of reused cells grow to the longest text that they hold. Shift with an arrow makes 3 more in two of the later blocks of 500, probably where the list of chosen keys grows. Cells made of boxes stop after 4,000.

**An application without a table pays nothing per frame.** All twelve workloads of `bench` take between 0.5% less and 0.1% more instructions than `main` at 310251e. `lab/api_examples` grows by 10.8 KB, or 0.7%, because `Ui.handle` and `Ui.access` reach the code for tables.

What goes through every row, once for each such action in 100,000 rows: choose all 3.1 ms, half of them with Shift 1.6 ms, sort by size 20 ms, choose all in that order 10 ms. The first arrow key after the order turned around takes 4.2 ms, because it has to find the row again.

**A letter that no name begins with takes 1.4 ms in 100,000 rows**, of which 1.3 ms look at the names, and 15.3 M instructions. One that finds the next row takes 0.29 ms, most of it for the picture. Both are medians with eight columns. Comparing first letters in advance brought the first one down from 2.1 ms.

## Light and dark: colors with names

**A default color is a name, and the window's table says what it is when it is drawn.** `ichor.TEXT` is a `Color` whose bits hold the number of a role. No color that `with_alpha`, `rgba8` or a fade returns has such bits. `Ui.paint` looks each color up once, and a canvas looks its own up when it ends. Styles stay constants and `Style` has no new field.

I tried styles from a function, `ichor.button(ui)`, as well. There 124 calls in this repository no longer compiled, against 4 with names, and an application has to pass the look to each style that builds on another. Names cost at most 0.29% of paint in the six workloads of `bench` that I measured again at the end, against `main` at b0ad560. Light and dark added at most 0.41% to paint in all of them, against `main` at b332c83.

**A switch ends every fade and makes labels of several colors again**, because both keep looked-up colors. No text is shaped, and the view runs once. `lab/state_look` compares a window after a switch with one that always had that look, in seven states and in both directions. On a Mac (macOS 27.3) the title bar, a modal, its menu and a second window changed in the same recorded frame, except once 17 ms apart, and a pixel of the window read f6f6f6 and 1e1e1e (`lab/platform_look`, `lab/guide_window`). Through 1,240 recorded frames of resizing, no strip had another color.

**`pkg/ichor/contrast_tests.blood` holds both tables to WCAG 2**: 161 pairs on each of three pages, 4.5 for text and 3 for marks, also for disabled text, which WCAG exempts. The old dark values failed in all disabled texts, in most colors of selected code, and in a menu for scroll bars, line numbers and what is off. Lines that only separate need no more than 1.2. A fill of half-transparent gray needs no name, because it fits both looks. Marks under the pointer go a fifth of the way to the color of text. They used to go to white, which made what is off too pale in a light window.

### More contrast: a second value for each name

**With "Increase contrast" of macOS, `ui.colors` holds the second value of each role**, so a frame looks colors up as before. `Colors.with(name, value, contrast: .Some(other))` gives that value. A role without one keeps its first. Buttons, tooltips, the chosen tab and the menu entry under the pointer have a border in `CONTRAST_EDGE`, which is clear in the usual tables, and `Ui.paint` leaves out a border without a color. The focus ring is 3 points wide instead of 2, and the lines of an editor now end at the ring as far as its padding goes.

**The strong tables have to reach 7 for text**, which is level AAA of WCAG 2.2 (1.4.6). WCAG has no stricter level for marks and edges, so they need the 4.5 of ordinary text instead of 3 and 1.2. Three things need less. Disabled text keeps 4.5, or nobody could tell it from the rest. A selection needs 1.8 against its page, because more leaves the colors of code no room. The ring needs 2.5 on a default button, since white text at 7 allows a black ring at most 3 there. It stands out from the page beside it.

On a Mac (macOS 27.3.1) two open windows followed four switches, in light and in dark, and the view ran once for each. In a recording, the content came at most one frame of 17 ms after the title bar. The setting was switched with `UAIncreaseContrastSetEnabled` of the private framework `UniversalAccess`, and AppKit then reported it as on.

**An app does not get slower while the setting is off.** Paint takes between 1.7% less and 0.3% more instructions than `main` at 539efbc, and a whole frame at most 0.5% more, in the eight workloads of `bench` that I measured again at the end.

## Known gap: a modal whose list has no control in view

**A modal opens with nothing focused when the rows that its list draws have no control.** In a column the first control gets the focus, because the column draws every row. The list does not look further when the modal opens. The first Tab does look, and goes to the first control of the list. It needs a modal with a list of more rows than fit, whose first ones are plain text. Give such a modal a control outside the list.

## Not verified

- `part` in the real `Ui` ran only in my copy, with tests I did not commit. It needs its own tests when it is added.
- A full Markdown parser or highlighter in a view was not timed.
- What VoiceOver says about a table of which only some rows exist. The roles and notices are tested through `Mirror`, not on a Mac.
- Where Finder scrolls to after a click on the name of a column.
- Whether a range in Finder begins the same way after a click. Thread 10 chose the first row by typing its name.
- A click with Ctrl on macOS, which other applications take for the right button. By its code, `pkg/platform/mac_view.blood` reports it as the left button with `ctrl`, so it chooses the row and opens no menu.
- Scroll bars ran in tests and in pictures of the CPU renderer, not in a window on a Mac.
- Whether reading `rev.value` from an application in another workspace keeps working. Blood plans to make private fields private to read as well.
