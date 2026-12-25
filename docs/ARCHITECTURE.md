# Architecture

This records what is decided, what is a hypothesis, and what is open.

## Decided

- Blood 0.0.21 is the only supported compiler.
- One workspace with small packages. `ichor.core` holds geometry and identity and depends on nothing.
- Every subsystem runs headless on Linux. Metal, Vulkan and Direct3D 11 are backends behind the scene format, checked against a CPU reference renderer. Vulkan and Direct3D have packages of their own, so that what never draws does not link them.
- `ichor.tree` matches each view run against the retained nodes by parent and key. An unchanged run costs about 8 to 15 ns per node (`lab/tree_cost`).
- `ichor.event` holds everything a platform can tell a program, as plain data that input, testing and replay share. `ichor.platform` is the service that delivers it. The program owns the loop and calls `Platform.pump` with a handler.
- Windows and their surfaces are `linear`, so a program that forgets to close one does not compile. The renderer gets the native layer from `Surface.native`.
- One layer, `Platform.System`, serves macOS, Linux and Windows, and `ichor.desktop.Native` provides it with the GPU's functions, so a program reads the same on all three. Each operation asks `std.os.target()`, because only behind that does Blood leave out what another system would have to link. On Linux the libraries of X11 are needed to link anything that names `ichor.platform`, also a test.
- Linux windows are X11 windows, also on Wayland through XWayland, because one implementation then covers every desktop. `pkg/platform/x11.blood` polls, and a timer at the display's rate answers `request_frame`. Renderers get a connection of their own: Vulkan waits for the server in its own thread, and on a shared one it takes events off the socket that the loop sleeps on.
- On Windows, `pkg/platform/win.blood` works like the Mac platform: Windows calls one function for every message, also from loops of its own during a resize or a dialog. That function queues events, and hands them to the program at once where nobody else would, with a timer for the frames. Direct3D 11 draws, as in GPUI, because every Windows has it, also without a graphics card, and Vulkan is missing on many. Blood lets only a C function call an address, so each call of a COM object goes through one (`ichor_com`, `ichor_win_com`).
- A graphics driver that restarts takes every texture with it. `ichor.desktop` then lets go of the Vulkan or Direct3D renderer, answers `Drawn.Lost`, and makes a new one with a later frame. `Ui.lose_textures` draws the glyphs and copies the pictures again, so no second copy of the textures has to lie in memory. Metal reports lost frames one by one, and its renderer makes up for them itself.
- Wine is good for a first look and forgives too much: it accepted a number where Windows wants an address, twice. `.github/workflows/windows.yml` tries apps on a real Windows with real input (`lab/windows/try.ps1`) and keeps pictures of the screen.
- A logout or restart waits until the `Platform` layer ends, so a program can save after its window closed. A program can also refuse, once its user says so (`research/10-platform.md`).
- An application takes in Ichor as a Git submodule. Blood refuses `std.Unsafe` to every fetched package, so a Git dependency could not open a window (`research/09-api.md`).
- Animation takes absolute time. Each frame samples its tracks at `Frame.target`, the time it is expected on screen, so any frame can be replayed alone.
- Every scene instance names an entry in a transform table that has no fixed limit, and glyphs have their own small instance format. Rune started with one 128-byte instance for everything and had to add both (`research/04-rune.md`). A scroll still rewrites instances, because each one stores the pixels it may touch.
- Every tree node is a box. A component that groups several children opens no node of its own: it only changes the keys of what it contains. A component that should be skipped as a whole has one box around it.
- Layout resolves widths, then heights, and visits each node at most once in each of four passes (`research/06-layout.md`). A width never depends on a height.
- A layout change costs about 30 ns for each direct child of the edited parent. A list of tens of thousands of rows is therefore virtual, and we do not add block sums to layout for it.
- A scene is rebuilt for each frame from what the runtime keeps. Its clips and transforms are values (`ScopeId`), so there is no push and pop to get wrong. Refilling and planning 10,000 quads and 20,000 glyphs takes 1.4 to 2.6 ms on our Linux machines (`lab/render_cost`).
- Draw calls keep painter's order only between items that share a pixel. The rest is sorted by kind and texture.
- Text is shaped and rasterized in Blood on every platform. HarfBuzz and FreeType are test oracles only and never ship. CoreText may come later, chosen per face.

## Views

A component is an ordinary function that takes the interface and its state, both as `mut`:

```blood
fn counter(mut ui: ichor.Ui, mut n: u64) fails { ichor.Done } {
    ui.row() { ui =>
        ui.button("Add one") { n += 1 }?
        ui.text("$n")
    }
}
```

The runtime calls the same function in two kinds of pass. A build pass matches it against the retained tree. An input pass finds the control that owns an event, runs that control's handler and ends there. A build pass always follows an input pass, so no frame shows half a change.

A component passes the end of the pass on with `?`. The state of the app implements `ichor.View`, and `ichor.view` ends the pass in one place for every program. It has to be a trait: the type of a `fn` cannot say that it fails, and a block that may fail charges its caller, so nothing between the two could catch it (tried on Blood 0.0.19). Inside, Ichor still passes the view on as a plain `fn`.

`Ui.handle` takes one window event, and `Ui.build` runs the view for any other reason. Both leave the interface consistent: boxes, hit regions and hover belong to the last build. A control that slides under a resting pointer is therefore hovered at once, and the next click goes to what the user sees. `Ui.dirty` says whether a new picture is needed, so an idle window draws nothing.

`ichor.app.run(options, state, view, setup) { surface, scene, textures, metrics, frame => .. }` loads the fonts in `setup`, calls its `start` for the key bindings, opens the window, owns the state, delivers events and asks for a frame only while `dirty` is set. `textures` holds the glyphs that are new since the last picture. It returns the state at the end. Every generic function that such a loop reaches with the state needs the bound `S: std.Storable`, or the compiler refuses to capture it (`view_escapes`). The price is that a state cannot hold borrows, closures or `fn` values.

**A canvas paints its own shapes.** `ui.canvas(width: .Fill(1.0), height: .Fixed(8.0)) { s => .. }` records quads, outlines, gradients, shadows, images and clips into a scene that the runtime keeps and compares, so an unchanged canvas is drawn again without the view. The block needs to know its size, which layout settles only after the view ran. When the two disagree, the view runs once more, and at most once for each event. A canvas does not grow with what it paints.

**Component state** is kept as plain cells, a number, a text or a request ticket each, and lent out by `ui.local<Field>() { ui, field => .. }` (`lab/language_local`). It costs 3 to 20 ns for each call and can be cloned and compared without knowing the type, which replay and tests need. The type needs a derive, and cannot hold a list or an enum whose variants have fields: those belong in the application's state.

**Work off the main thread** starts from data as well. A handler asks with `me.page.ask(mut me.asks, Job.Load(url))`, where `page` is an `ichor.work.Fetch` in the state. After the pass, `ichor.app.run_jobs` hands the job to a worker, and the answer lands by ticket before the view runs again. Asking again or removing the component cancels the job, and an answer that was already on its way is dropped. A `Fetch` that the application itself drops has to be cancelled first, or its job runs to the end.

`ichor.work.staff` starts the workers around the loop, and the block given to it is the one place that reaches the network or the disk. The main thread never joins a running task, because Blood then runs that task on the main thread. `run_jobs` is separate from `run` because Blood refuses a job closure on `run` itself.

**Keys become actions.** An application lists its actions in an enum, ties chords to them with `ui.bind` before the first build, and says in the view who does them: `ui.on_action(Act.Save) { file.save() }?`. The innermost container around the focus that has a handler runs it. A key that begins a chord and also means something alone is held back for one second at most, so a loop of its own has to call `Ui.wake` at `Ui.deadline`.

**Keys, text and presses reach a view the same way as clicks.** `ui.on_key() { k => .. }?`, `ui.on_text(caret) { t => .. }?` and `ui.on_pointer() { p => .. }?` belong to the container they are called in. A key goes to the keymap first, then from the focus outwards, to each node as a key and then as the text it types. Enter and Space press the control that has the focus before the containers around it hear them, but only while an outline shows which one that is. After a click elsewhere, Enter goes to the containers first, then to the `ui.default_button` of the innermost modal, popover or window that holds the focus, and a control that nobody clicked only gets its outline back (`research/09-api.md`). The Enter that opens a question never answers it. Tab acts only when nobody took it. A handler that lets a key go on ends the run of the view too, because it may have changed what the rest of the view has already looked at. So a key costs one run for each handler that hears it, and one build at the end. Keys that wait for the rest of a chord belong to what had the focus: when the focus moves by itself, they are dropped. A drag stays with the box it began on. A view cannot call the system, so copying, pasting and the place of the input method are requests that `ichor.app.run` carries out after each event.

**A container says what it is** with `ui.role(.Checkbox, task.title, value: .Checked(task.done))`. Screen readers and tests read the same entry, so a test finds a control by the name a user hears. `ichor.access.Role` is the only list of roles. A list says its name with `ui.list(.., name: "Books")`. `ichor.access.Mirror` works out what a tool finds: a menu lies in the control that opened it, although the tree has the two side by side, and an item that only repeats its content is left out. On macOS a named list is a group that calls itself a list, because VoiceOver reaches nothing new in a real one after a row has grown. When a tool presses a control, the focus goes there as with a click, and the outline shows.

**A text field edits text that the application owns.** `ui.field("Email", mut me.email)?` takes typing, input methods, the mouse, the clipboard and undo. The field itself keeps the caret, the selection, what an input method has not finished, and up to 64 KB of steps to undo. Those steps are dropped when the program changes the text. Up, Down, Enter and Escape go on to the containers around the field, so a search field can move through its results. `focus: true` gives a field the focus when it appears, and a `FocusTarget` in the state lets a handler send the focus there later. A field holds one line. In a line of 256 bytes or more, a letter shapes only the text near it again (`research/08-text.md`), but its glyphs are still all looked up for the picture.

**An editor edits a document that the application owns.** `ui.editor("Note", mut me.body)?` shows an `ichor.edit.Document`: the text in an `ichor.buffer`, the caret and what can be undone. Its lines are the rows of a list, so only those near the viewport are drawn. They wrap, or with `wrap: false` scroll sideways as far as the widest line that was drawn so far, because measuring all lines of a long text would take too long. The program may change the document or put another one in its place, and what is in view stays there. `Document.stamp` names what the text says, so comparing two stamps tells whether there is something to save. Up, Down and Enter are the editor's. Tab, Escape and Enter with Ctrl or Cmd go on to the containers around it. With `indent`, Tab moves lines in and out instead, and Escape followed by Tab leaves the editor. `Document.replace` takes a new version of the whole text, such as a file that changed on disk, and changes only the lines that differ. Up to 64 KB, assistive tools hear the whole text and can replace it. Of a longer one they hear the lines that are drawn. A line is laid out as a whole, so one huge line is slow. A document that knows its language has colors, and `Document.put_notes` marks what a check has found. Both follow the text while the user writes. What a note says shows in a box beside its letter, under the pointer or after `Document.go_to_note`. Only the second kind is an alert, so a screen reader is silent while the pointer moves. A document can have several carets. The newest is the one that the view follows and assistive tools hear. A command works out what every caret does from the same text and hands the buffer one change, so one undo takes it back everywhere. There is no bold text yet.

**A container can take over what Ichor does by itself.** `ui.on_wheel` hears the wheel before the container scrolls. `ui.on_resize` hears of the room inside the padding, before that is drawn. What it changes can give the container another size, so it runs at most four times in one event. Pasted text arrives as `Typed.Paste` and typed text as `Typed.Insert`, because a terminal must not run a pasted line. `Style.grid` puts text into cells of one width.

**Files that the user opens from outside wait until a view can take them.** They arrive as `AppEvent.OpenFiles`, which belongs to no window, and the runtime keeps them. It hands them to `ui.on_open_files` once nothing is in front of such a call, in the window that the user used last. So files that start the app are in its first picture, and none is lost while the user signs in or answers a question.

**A list draws only the rows near the viewport.** `ui.list(mut me, count, { me, i => key }) { ui, me, i => .. }` keeps no table of heights. It remembers one row in view and where that row sits, and lays out the others from there, so nothing that happens further up moves what the user reads. At its very top it holds the top instead of a row, so what comes in there shows, unless it has `follow`. With 100,000 rows a wheel step takes 0.3 ms and a jump to rows that were never shown takes 3 ms, mostly to shape their text (`lab/perf-controls`).

- Two rows never share a key, and a key stays with its row when rows move.
- `ui.local` state in a row is dropped when the row is out of view, unless the row has the focus or gets it back from a menu, is pressed, or has a popover or a modal open. What has to last belongs in the application's state.
- `ListTarget.row` brings a row into view by its index. `ListTarget.key` may ask for the key of every row.
- When the row that the list holds is gone, the list asks for every key once. That takes 13 ms with 1,000,000 rows.

**A tree is a table with an `ichor.Outline` beside the data.** The app says what is in one branch at a time, and `Outline` keeps the rows that show, which branches are open and which rows are chosen. The list below it still draws only what is near the viewport, so a wheel step costs the same with 10,000 rows as with 200,000. Opening a branch moves the rows after it, which takes 0.4 ms near the top of 200,000 (`research/09-api.md`). `Outline.show` goes to a row in closed branches: it asks the app which row leads there, opens that one and goes on inside. If a worker still reads a branch on the way, it returns false, and the app calls it again when the answer lands.

**A color can be a name that each window gives a value.** `ichor.TEXT` and the other defaults are such names, and `ichor.Color.own(n)` is one of the application. They are looked up while the window is painted, with `ui.color`, so styles stay constants and the scene holds only real colors. Everything that puts a color into a scene has to look it up there. `ui.theme(look, light:, dark:)` chooses the look of the window and gives both sets of values. Without it `WindowOptions.appearance` counts, and then the system. When the values change, the view runs once and nothing fades. The renderer fills the window with `ichor.WINDOW` before anything else. `contrast_tests.blood` holds the light values to the ratios of WCAG 2, so a new default color belongs in there. `ichor.testing` reports a name without a value.

**Scroll bars take no room and are no nodes.** One shows at the edge while its content moves and for a second after. The pointer can drag its thumb, or press beside it to move by a page. The thumb of a list goes by rows, because nobody knows how tall the rows are that were never drawn. While the user drags a thumb it keeps its length and stays under the pointer. `Style.bar` is its color, and a clear one means no bar.

**Menus, popovers, tooltips and modals are layers above the rest.** `ui.popover`, `ui.tooltip` and `ui.modal` are called inside the container they belong to, and one is open for as long as the view calls it (`lab/layout_above`). `ui.on_dismiss() { me.menu = false }?` runs on Escape, on a press outside, when the user scrolls a menu that has the focus out of sight, and when the program does, once the focus goes on. A layer without it stays. Clicks, hover and the wheel stop at a layer. One exception is the box with a message in an editor: while it has nothing to scroll, the wheel moves the lines behind it, because text that slides under a resting pointer brings that box along and would stop. A tooltip and such a box open once the pointer has rested for half a second, and the next one opens at once. The wheel opens neither. Keys and actions go on from a menu to the container that opened it, but never past a modal. `focus: true` moves the focus into a popover and keeps it there, which a menu wants and a list of completions does not. In such a popover Up, Down, Home, End, Page Up and Page Down move the focus as Tab does, and like Tab they do not reach what is behind it. `at:` opens a popover at a point of its container, such as where the pointer was pressed. A modal needs a name, because a screen reader says it.

`ui.menu("More") { ui => .. }?` is a button with such a popover, and keeps by itself whether that is open. `ui.entry("Remove") { .. }?` runs its handler and then dismisses the popover around it, and those further out that have entries of their own. So it works in a popover of the application too.

**A control with a value takes it as `mut`, changes only that, and ends the pass.** `ui.checkbox`, `ui.switch`, `ui.radios` and `ui.tabs` do not return that they changed something. Code that follows a change stands in the `catch` of the call, because below it the view would go on with state that is no longer what it was built from (`lab/api_told`, `research/09-api.md`). Radio buttons and tabs are one Tab stop, and the arrow keys choose.

**A tab bar whose tabs hold more than a name leaves the value to the application.** The blocks in `ui.tab_bar` need all of the state, to close a file or to ask about it, so the bar cannot borrow the chosen value. Each `ui.tab` says whether it is the chosen one, and `ui.on_choose` changes that. It hears whether an arrow key did it, because a click may move the focus on into the text and an arrow may not. When a tab closes, the focus goes to the one that is chosen next. A divider never takes over the focus of a control that is gone, because the next arrow key would move it.

**A finder is a field with a list below it, and the application says what fits.** `ichor.Finder` in the state keeps the query, what fits as numbers, and which one is chosen. `me.find.search() { query, hits => .. }` fills it in the view, once for each query, and `wants` and `put` do the same with a worker. The user keeps the row that they went to when a late answer comes, and it goes by its name, because the answer may number everything anew. The keyboard stays in the field, so a screen reader hears of the chosen row through an announcement.

**Several windows show one state.** `ichor.desktop.run_windows` asks the state which windows are open (`ichor.app.Windows`), so a handler opens or closes one by changing the state. Name a window by something that stays, such as the id of its document.

**The program hears Cmd-W and Cmd-M before the system does.** macOS would run its own menu entry first. Instead the key goes through the view, the bindings and `ui.on_key`, and `Ui.left_key` says that nothing used it or is bound to it. `Platform.leave_key` then hands it back, and macOS closes the window or puts it in the Dock. So an app can bind Cmd-W to "Close Tab", also as part of a chord.

**The view asks about unsaved work, and Ichor decides when.** `ui.before_close(mut me.leaving, me.text != me.saved, me.text, me.save_state())` says whether something is unsaved, what, and whether a job is saving. The close button, Cmd-W, Cmd-Q and a logout set `leaving` to `.Asks`, and the view shows its question in a modal. The window closes once nothing is unsaved or `leaving` is `.Yes`, so "Save" only saves, also when a job does it. Quitting asks one window after the other and closes none before all agreed. Once one is answered, the next one that asks comes to the front. A "Cancel" ends the quitting, but a window that the user or its own view wants closed goes on with that. "Don't Save" counts for the content that was given up. When a job, a dialog or another window changes that later, Ichor asks again. It compares hashes, and computes them only while `leaving` is `.Yes`. A window does not close while a save is running or waits for its worker, whatever the user answered, because closing cancels every open job. When the save lands, the window closes, or Ichor asks if something is unsaved then. A save that fails takes "Don't Save" back. Meanwhile quitting goes on to ask the other windows. The argument about the save has no default: an app that forgot it would lose work and never hear of it.

**`ichor.file` keeps a document in a file, and it is a package of its own.** `pkg/ichor` does not know about files. A `TextFile` holds the document, its path and a hash of what the file last said. A save stops with a `Problem` when the user may only read the file, or when the file says something else than it did, also when it is no text any more or cannot be read. The application asks the user and saves again with `anyway`, which goes over that one problem. On a Mac a save fills a copy of the file, because a copy has the Finder tags and `Fs.write` makes a file without them. At most one job writes a file, because two could end in the wrong order. A text that is saved meanwhile waits for the first. What another program writes between the check and the write is lost.

Input is routed by `NodeId`, along the ancestors of the topmost region under the pointer. `ichor.input` returns who receives an event, one step at a time, and calls nothing itself.

`Ui` is one concrete, owned struct. An earlier plan (H1, in `lab/h1` and `lab/api_h1`) made it a service. Passing it explicitly won on every point we measured, in `lab/explicit` and `lab/language_cost`:

| | Service | Explicit `mut ui` |
|---|---|---|
| Cost per node | 4.5 ns at best, before any tree | 2.7 ns, or 8.6 ns with the real retained tree |
| State | `Cell` arrays, and a repeated pass when one fills up | Ordinary arrays |
| Operations with type parameters | Refused by the compiler | Work |
| A view passed to the runtime | Only as a closure written inside `provide` | An ordinary function |
| Purity | A view can use any service | The compiler refuses a view that uses one |

The last row is a guarantee other frameworks lack. A view is passed as a `fn` value, and those "capture no environment or ambient services". A view that reads a file, the network or `std.sys.Clock` does not compile, even inside a closure. There is one known hole: `std.perf.now_ns()` is an ordinary function, so a view can call it and differ from one build to the next. Services remain the way to reach the outside world, in the code that carries out requests and in tests that replace it.

**A handler is a block that ends the input pass.** `ui.button("Remove") { items.remove(i) }?` runs the block when the button is clicked and then leaves every view by way of `fails { Done }`. The build that follows is the first code to see the changed state, so a list that shrank or an index that went stale cannot stop the program. Thread 09 wrote five small applications in three forms (`lab/api_stop`, `lab/api_ui`):

- Changing state in place after `if ui.button(..)` is as short, but stops the program in both of those cases.
- Returning events is as safe, but took about 1.7 times as many lines.
- The chosen form costs 141 instructions per node against 136. Forgetting the `?` is a compile error.

Its weakness is quiet: code after a handler does not run in that pass. "Record what to remove, then remove it after the loop" compiles and does nothing, so remove inside the handler. In a test, `Ui.probe` tells such lost work from a click that had nothing to do. It misses a handler that changes something and leaves the rest for later.

A component that wraps content with handlers in it uses `ui.open` and `ui.close` instead of `ui.column() { .. }`, because Blood refuses to call a block that may fail inside another block. `open` returns a linear token, so a missing `close` does not compile.

Handlers are not stored. Blood can keep a named function beside a payload, but refuses any closure with captures (`lab/reuse/handlers`).

**Identity** is the parent, the call site and a key inside loops. `@caller site: std.Site` supplies the site. The compiler supports it but its `std` does not declare the types yet, so `ichor.site` does.

- Calls on one source line share a site on Linux and match in order. On a Mac each has its own, so nothing may rely on it. Everywhere, all calls share one in an `@inline` function that takes a block or a `@caller site`, and match in order: they have the site of the call to that function. The VM test engine tells them apart, so it can hide a mistake.
- Only calls of one kind match, because a node keeps the focus, a caret or an open menu, and a text must not get those from a field. `site_of(site, .Field)` puts the kind into the upper 16 bits of the address. Every new control needs an entry in `Kind`, `site_of` on its outermost node, and a line in `draw` of `kind_tests.blood`. Nothing reports a missing one.
- A site is an address: good within a run, never saved.
- `--strip-blame` makes every site equal without an error, so the runtime compares two known sites when it starts and stops if they match.
- Only a workspace member may declare the types. An application that has Ichor as a Git submodule makes `ichor.site` one, so it needs no copy.

**The whole view runs again after each input.** With realistic rows, which format strings and compute styles, a full run costs 27 to 30 ns per node, so 1 ms covers about 35,000 nodes. There is no dependency graph: it wins only when nothing changed, and then the runtime does not run the view at all. An editor and a chat with virtual lists take 30 and 21 us (`research/07-state.md`). A component that costs much more than that can be skipped while its input is unchanged: `ui.part(mut row, (on, theme), draw_row)`, built on `ichor.state`. Its view is a `fn` value, so it cannot read anything it did not list and go stale. `Ui` does not offer it yet.

## Text, layout and rendering contract

**Text to layout.** Layout asks for text sizes as data, in two batches: the natural width of each dirty text leaf, then its height and baseline at the width it was given. Text answers from its cache and also returns the range of widths that would give the same lines, so a resize inside that range asks nothing.

**Text to rendering.** A glyph tile is a `u16` rectangle in texels on a numbered page. Mask pages hold 8-bit coverage and color pages hold premultiplied RGBA8.

- The horizontal phase is chosen from the glyph's position in device pixels when it is painted. Scroll offsets snap to device pixels, so scrolling never changes a phase. Under an animated transform a glyph keeps the phase it has at rest.
- A frame's atlas updates run in that frame's command buffer, before its draws. Writing to the texture from the CPU could change a slot that an earlier frame is still drawing.
- Tiles are reused only when a frame begins, before anything is painted, and the atlas `epoch` changes when that happens. A frame that runs out of room while painting adds a page. A cached piece of a scene stores the epoch it was built with, and looks its glyphs up again when that is out of date. Reuse in the middle of a frame would be unsafe: a cached piece that already passed the check could lose a tile to a glyph painted after it.

## Open

- Which thread owns the GPU, and how frames follow the display.
