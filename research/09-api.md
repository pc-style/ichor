# 09. The public API

Reader: anyone who writes a view, a component or a control for Ichor.

**A view is a function of `mut ui` and its state, and a handler is a block on the control that ends the input pass.** The counter is 9 lines, against 17 to 19 in the forms that use messages or events. An index or a length from before a handler is safe to use after it. The price is one quiet mistake: code after a handler does not run together with it.

`pkg/ichor` has this form. Blood 0.0.19. Everything below was compiled and run unless it says otherwise.

```blood
fn counter(mut ui: ichor.Ui, mut n: u64) {
    try {
        ui.column() { ui =>
            ui.text("Count $n")
            ui.button("Add") { n += 1 }?
            ui.button("Reset") { n = 0 }?
        }
    } catch { ichor.Done {} => {} }
}
```

## Write the whole change in the handler

```blood
ui.button("Remove") { let _ = try items.remove(i) }?    // right

ui.button("Remove") { gone = .Some(i) }?                // wrong: compiles, and removes nothing
if gone is .Some(i) { let _ = try items.remove(i) }
```

A handler fails with `Done`, and every view on the way out passes that on. The second line of the wrong form runs only in passes without a click, when `gone` is `.None`. The value that a component returns is lost the same way, so a component reports through a block it is given.

**`Ui.probe` finds this in a test.** It clicks, and if neither the state nor the interface changed, it runs the view again past the handler. If the state changes that time, the result is `.Lost`. A reset of zero gives `.Idle`. Running past the handler is safe there, because nothing changed that could make an index stale. It misses a handler that changes something and leaves the rest for later. The state needs `Eq` and `Clone`.

## The forms compared

| | In place, `if ui.button` | **Block that ends the pass** | Events | Messages | Generated |
|---|---|---|---|---|---|
| Code | `lab/api_ui/apps` | `lab/api_stop` | `lab/api_ui/read` | `lab/api_msg` | `lab/api_gen` |
| Counter, lines | 9 | 9 | 19 | 17 | 13 |
| Searchable list | 23 | 22 | 31 | 33 | 39 |
| Cart | 25 | 25 | 42 | 46 | |
| Login | 26 (a) | 28 | 51 | 43 | |
| Text editor | 13 | 13 | 23 | | |
| Who changes the state | the view | the handler | an update function | an update function | the handler, for its own fields |
| Remove by index in a loop | stops the program | safe | safe | safe | safe |
| Index saved before a handler | stops the program | safe | safe | safe | safe |
| Names to invent per component | none | none | an enum, `out` | an enum | an enum, if it reports |

(a) Without its request function, which the others count. Lines leave out blanks, comments and the namespace. Each form draws the same expected trees from `lab/api_kit`.

**The bug that immediate mode is known for.** With `if ui.button`, the code after a handler sees the new state in the middle of a pass. Two small views show it, and both stop the program (`blood run lab.api_ui.main`, with `loop` or `saved`):

```text
blood trap: bounds_check in lab.api_ui.index_loop at lab/api_ui/main.blood:24: index 2 out of bounds for len 2
```

The same two views are ordinary tests in `lab/api_stop/hazard_tests.blood`, and `pkg/ichor/handler_tests.blood` checks the package itself.

**Why not events or messages.** They are as safe. They cost about 1.7 times the lines, and a small change touches three places: the enum, the view and the update function. What they give in return is a list of everything that can happen, which helps logging and replay. Ichor replays window events instead.

**Why not generated components.** A deriver can write identity, a hash of the inputs and what is kept (`lab/api_gen/part.blood`, 80 lines). It does not shorten the application:

- A struct cannot hold a block that captures, so a component that reports needs an event enum and a trait implementation.
- The parent has to copy its data into the struct. It can hold a borrow, but then it cannot be kept.
- The compiler does not infer the event type. The caller writes `{ e: FruitEvent => .. }`.

**The values design did not compile**, so it has no column. A component that returns a generic description failed with `generic_in_concrete` in three of four apps, and `.map` over borrowed rows failed in the fourth. Another shape may work. I did not look further, because its handlers would have to be data or plain functions, which is the message design again.

**The first plan, `Ui` as a service** (H1, `lab/api_h1`), compiles with nested containers and local state. It lost to `mut ui` on cost, on generic operations and on purity. See `docs/ARCHITECTURE.md`.

## The searchable list, side by side

```blood
// Chosen form
pub fn search(mut ui: go.Ui, mut me: Search) fails { go.Done } {
    ui.col(gap: .S) { ui =>
        ui.field("Search", mut me.query)?
        let shown: u64 = 0
        for i in 0..me.items.len() {
            if !me.items[i].name.contains(me.query) { continue }
            let id = me.items[i].id
            shown += 1
            ui.keyed(id) { ui =>
                ui.text(if me.picked == .Some(id) { "> ${me.items[i].name}" } else { me.items[i].name })
                ui.button("Remove") { let _ = try me.items.remove(i) }?
                ui.on_click() { me.picked = .Some(id) }?
            }
        }
        ui.text("$shown of ${me.items.len()}")
    }
}
```

```blood
// Messages
pub enum SearchMsg { Query(str), Pick(u64), Remove(u64) }

pub fn search(me: Search, mut v: tm.View<SearchMsg>) {
    v.col(gap: .S) { mut v =>
        v.field("Search", me.query) { s => .Query(s.clone()) }
        let shown: u64 = 0
        for item in me.items {
            if !item.name.contains(me.query) { continue }
            shown += 1
            v.keyed(item.id) { mut v =>
                v.text(if me.picked == .Some(item.id) { "> ${item.name}" } else { item.name })
                v.button("Remove", .Remove(item.id))
                v.on_click(.Pick(item.id))
            }
        }
        v.text("$shown of ${me.items.len()}")
    }
}

pub fn search_on(mut me: Search, move msg: SearchMsg, mut _cmds: tm.Cmds<SearchMsg>) {
    match move msg {
        .Query(s) => me.query = s
        .Pick(id) => me.picked = .Some(id)
        .Remove(id) => me.items.retain { i => i.id != id }
    }
}
```

One point goes to messages here: they can write `for item in me.items`. The chosen form needs an index, because Blood refuses to change a list inside a loop over it.

## What a reader must know

1. `?` goes on controls and on your own components, never on containers. The compiler enforces both.
2. The view of a window stands in `try { .. } catch { ichor.Done {} => {} }`. A stored `fn` cannot fail, and Blood charges the failure to the caller, so no helper can hide it. `blood lint` warns about it once per view (`empty_catch_swallow`).
3. A loop needs `ui.keyed(key)` around each turn. It adds no box.
4. A handler cannot use `ui`.

### Extracting a component

Move the lines into a function, add `fails { ichor.Done }`, and put `?` on the call. State goes in as `mut`, down to one field: `stepper(mut ui, mut line.count)?`. Nothing is registered and no type changes. Four cases need more:

- **It reports to its parent:** it takes a block. `confirm(mut ui, "Clear?") { me.items.clear() }?`
- **It takes two blocks that change the same state:** it has to be `@inline`, or the call is refused with `call_aliases`. If one block only reads the state and the other changes it, `@inline` did not help, and the state has to be passed through to the blocks.
- **It edits an item and can also remove it:** it takes the whole list and the index, `item(mut ui, mut me, i)?`. Blood refuses to lend it `mut me.items[i]` together with a block that changes `me.items`, with or without `@inline`. This ties the component to its list.
- **It wraps content that may hold buttons:** it cannot hand that content to `ui.column() { .. }`, because Blood refuses to call a block that may fail inside another block. It uses the open form instead. The token is `linear`, so a missing `close` does not compile.

```blood
@inline
fn card(mut ui: ichor.Ui, title: str, body: (mut ichor.Ui) -> () fails E) fails E {
    let box = ui.open(.Column, gap: 4.0)
    defer ui.close(move box)
    ui.text(title)
    body(mut ui)?
}
```

## What the compiler says

Compiled against `pkg/ichor`, one mistake at a time. Shortened to the first sentence.

| Mistake | Message |
|---|---|
| Wrong type, `ui.text(n)` | `type_mismatch: expected str, found u64` |
| Missing state, `step(mut ui)?` | `argument_arity_mismatch: expected 2 arguments, got 1: match the signature` |
| Handler kept for later | `unsupported closure: a closure is second-class: pass a closure literal directly as a call argument` |
| Handler changes the list it is drawn from | `aliased_loop_source: cannot mutate me while iterating over it` |
| Missing service, a view that reads the clock | `service_wiring: this call needs std.sys.Clock, which the enclosing definition does not hold` |
| Missing `?` | `unhandled_failure: ichor.Ui.button raises ichor.Done, which is not handled here` |
| State passed without `mut` | `cannot_mutate_immutable_borrow: this parameter is a read borrow` |
| Misspelled style, `colour:` | `extra_struct_field: colour` |
| Handler that uses `ui` | `call_aliases: this call's arguments alias one another` |
| The old `if ui.button("+") { .. }` | `argument_arity_mismatch: expected 5 arguments, got 2` |
| `?` on a container | `type_mismatch: the operand of ? is a call that can fail` |
| A list in `ui.local`, or a struct without the derive | `trait_impl: no impl of the required trait for std.Vec<u64>` |
| Duplicate key | nothing |

The first eight say what is wrong. The next four are refused, but a newcomer will not understand why. We cannot change them, so the guide should list them.

**A duplicate key shows only at run time, so a test has to look for it.** Two rows of a loop with one key match in order. After the first is removed, the second takes over its node, and with it the scroll offset, focus and local state. After `ui.check_keys()`, each build leaves the first such pair in `ui.twin`, with the key as text and the call site of `keyed`. Turned off, it costs `keyed` 3 instructions, out of about 511 for a warm row with one text. It cannot cost nothing, because Blood has no constant that differs between test and release builds.

The rows of two different loops may use the same keys. `keyed` mixes in its own call site, so they keep separate nodes.

## Cost

| | In place | Block that ends the pass |
|---|---|---|
| Instructions per node (`lab/api_stop_cost`, callgrind) | 136 | 141 |
| Time per node | about 8.8 ns | about 9.2 ns |

A warm build allocates nothing, which `ui_tests` proves with a budget. Text is what allocates in practice (`lab/api_text`, per call, unchanged text too long to store inline):

| Form | Instructions | Allocations |
|---|---:|---:|
| `ui.text("... $i ...")` | 467 | 1 |
| `ui.write() { t => t.push("... $i ...") }` | 540 | 1 |
| `ui.write()` with one `push` per piece | 251 | 0 |
| Kept in the state, `ui.text(me.line)` | 73 | 0 |

Write short text plainly. Keep long text in the state. Use `ui.write` in pieces for long text that changes in every frame. In `pkg/ichor` that allocates nothing even while it changes.

## Who owns state

- **The application owns its state** as an ordinary struct, and lends each component the part it may change. It needs `std.Storable`, so it cannot hold borrows or `fn` values.
- **State of one component**, such as whether a row is unfolded, comes from `ui.local<bool>() { ui, open => .. }`. It starts at the type's default, follows the row's key, and goes with the container around it or when a build does not reach the call. The values live in the cells of `ichor.state`, which thread 01 measured at 14 to 22 ns per call. My version with `std.hot` boxes worked in `lab/api_stop`, but was slower and needed a stored `fn`, and with that in it Blood treats `Ui` as something that can hold a borrow.
- **A request is state too:** `me.page.ask(mut me.asks, Job.Load(url))` in a handler, from `lab/language_work`. I tested a form of my own in `lab/api_stop`, `me.known.ask(AccountExists { .. })`. It ties the answer's type to the question, but the runtime would have to search the state for questions, and it cannot cancel.

## Styling

**A style is a struct, a design system is a set of constants, and a variant is a struct update.**

```blood
const PRIMARY: ichor.Style = ichor.Style { fill: ACCENT, hover: ichor.Tint { fill: ACCENT_LIT, color: WHITE }, ..ichor.BUTTON }
fn wide(s: ichor.Style) -> ichor.Style { ichor.Style { width: .Fill(1.0), ..s } }

ui.column(gap: 8.0, width: .Fill(1.0)) { ui =>
    ui.button("Save", style: PRIMARY) { me.save() }?
    ui.button("Wide", style: wide(PRIMARY), disabled: !ready) { me.send() }?
}
```

- **Typed:** labels fill the trailing struct, and a wrong name does not compile. There are no strings.
- **Short names:** `Color`, `Edges`, `Point`, `Size` and `Rect` are in `ichor`, next to `Style`. `ichor.scene`, `ichor.layout` and `ichor.core` declare them there, because those packages need them too and Blood has no aliases.
- **Tokens:** constants. A color in them can be a name, such as `ichor.TEXT` or `ichor.Color.own(0)`, and `ui.theme` says what it is in a light and in a dark window.
- **States:** `hover`, `pressed`, `disabled` and `ring` are fields of the style. The painter picks one, so moving the pointer does not run the view. `BUTTON` and `FIELD` bring `disabled` colors that let the background through, so they fit light and dark windows.

**`align_x` and `align_y` place the text of a text or a button too**, each line of it. One pair of names does for both, because nothing has children and text of its own. `BUTTON` and `TAB` center theirs, and an `ENTRY` of a menu starts at the left. Layout decides how far down the text starts (`Layout.content_span`), so the letters, the caret, the selection, clicks and the baseline of a row all go by one rule.

In a box that is too short, centered text sticks out as far above as below. Text at the top still starts at the top, because a paragraph that is cut should show its beginning. Only `End` shows the end.

A `Tint` has the names `fill`, `color` and `border_color` of the style, and what it leaves out stays as it is. `pressed` goes on top of `hover`. What `on_pointer` holds, such as a slider or a divider, keeps both until the button is up, wherever the pointer goes, and nothing beside it lights up meanwhile. A button goes out when the pointer leaves it, because letting go there does not press it. `color` reaches the text inside the node too, so a hovered row lights up its labels.

Named colors are looked up when the window is painted, and not by the renderer, which the lab also tried. A theme change therefore runs the view once. That costs about 1 ms for 35,000 nodes, and a theme rarely changes.

## A menu closes when an entry is picked

```blood
ui.menu("More", align: .End) { ui =>
    ui.entry("Mark as read") { me.all[i].read = true }?
    ui.entry("Remove") { me.remove(i) }?
}
```

This took 17 lines with `ui.local`, `ui.popover` and `ui.on_dismiss`, and every handler had to say `open = false`.

- **`ui.entry` is a button that then dismisses the popover around it,** through that popover's `on_dismiss`. So entries also work in a popover that the application opens, such as a menu for the right mouse button.
- **It goes on to the popovers further out that have entries of their own.** That tells a menu in a menu from a menu in a panel of settings, without an option.
- **The handler runs before the menu closes,** because without the menu the view would not come to the handler. If it removes the row of the menu, `on_dismiss` does not run.
- **Enter and Space only press what the user can see marked.** A menu that a click opened has the focus itself, because the ring shows only for a user at the keyboard. Before, its first entry had the focus unseen: Enter ran it, and Down went to the second one. The trial on a Mac found that. When the pointer is on an entry, that one is lit, so Enter picks it and the arrow keys go on from it, as on macOS. A menu opened by key starts at its first entry. The same holds for submenus and for a select without a chosen value.
- **It is one rule for all layers that take the focus,** so also for a modal and a popover with a form. When one opens and the ring would not show, the layer has the focus itself until Tab, or until an arrow key in a popover. So a "Save changes?" that a click opens does not save on Enter. After a key it opens with the ring on its first control. A field or an editor at the top gets the focus at once, because its caret shows where typing goes. A [default button](#a-default-button-takes-enter-from-anywhere-in-its-layer) shows by its color that it takes Enter, so it works at once.
- **`ui.menu` takes no `?`,** because a click on its button changes only what `menu` keeps, and the rest of the view may run on.

## A control with a value does not say that it changed

```blood
ui.checkbox("Show hidden files", mut me.hidden)?
ui.checkbox(tag, mut has) catch { done => { me.toggle(tag); fail done } }    // something follows the change
```

**`if ui.checkbox(..)? { me.save() }` compiles, but it brings back the bug that ending the pass took away.** To return `true` in the pass that changes the value, the control has to let that pass run on, and then the rest of the view sees what the `if` changed. Saving a setting goes well. A task that is archived when it is ticked stops the program (`blood run lab.api_told.main`):

```text
blood trap: bounds_check in lab.api_told:lab.api_told.tasks at lab/api_told/main.blood:38: index 1 out of bounds for len 1
```

- **The next call cannot end the pass in its place.** The view reads `me.all[i]` for the arguments of that call, before the call runs.
- **A second pass that only reports the change has the same fault,** because nothing marks the end of the `if`.
- **The block cannot be an option of the same call.** Blood 0.0.19 gives a trailing block no default (`argument_arity_mismatch`).
- **A block that gets the new value works:** `ui.checkbox_to(tag, has) { on => me.set(tag, on) }?`. It ends the pass and borrows nothing twice. But it needs a second function for each control, so it is not built.

`Ui.probe` answers `.Lost` for work that stands below the control instead of in the `catch`.

## Choices are pairs of a value and its name

**`ui.select("Order", mut me.order, [(.Added, "As added"), (.Title, "By title")])?`**, and the same for `radios` and `tabs`. The value has any type that is `Eq`, `Hash` and `Clone`. Blood takes that type from `me.order`, so a choice is just `.Added`, and one that the type lacks does not compile. The entries of a select are radio buttons to a test and a screen reader.

## Tabs that hold more than a name

`ui.tabs` takes a text for each tab. For the open files of an editor, `ui.tab_bar` holds one `ui.tab` for each, with whatever its block draws (`pkg/ichor/tab_bar.blood`):

```blood
ui.tab(if saved { name } else { "$name, not saved" }, me.tabs[i].id == me.front) { ui =>
    ui.on_choose() { how => if how is .Arrow { me.bring(i) } else { me.write_in(i) } }?
    ui.text(name)
    if !saved { ui.text("●", text_size: 9.0) }
    ui.close_button("Close $name") { me.close(i) }?
}
```

**The bar does not take the chosen value as `mut`,** as `ui.tabs` does. `me.front` would then be lent to the bar while its blocks need all of `me`, to close a file or to ask about it. So each tab says whether it is the chosen one, and `on_choose` changes that.

- **`on_choose` hears whether it was an arrow key.** A click on a tab puts the caret in its text. If an arrow did the same, the next arrow would move the caret and not go on to the next tab. An ordinary `on_click` could not tell the two apart.
- **Tab stops at the bar once, and never at a close button.** W3C has it so too. The keyboard closes a tab with Delete or Backspace, which press its button. Holding the key closes only one, and after a click the first press only shows which tab has the focus.
- **When a tab closes, the focus goes to the one that is chosen next,** also when a question came in between. So several can be closed in a row. If the focus was in the text of the tab, it goes on to the text that takes its place. This needs no code, and `lab/studio` no longer moves the focus itself when a tab closes.
- **A screen reader hears the first argument of `ui.tab`,** such as "main.blood, not saved". There is no state of its own for unsaved work. The words belong to the application, which may be in another language.
- **Tabs that find no room scroll.** They do not get narrower. A tab that is chosen comes into view, by scrolling the bar and nothing around it. A mouse wheel that only turns up and down scrolls sideways there. The bar shows no scroll bar, because that would lie over the tabs and take presses.

`lab/studio` had 27 lines for its bar and has 18 now, with the arrow keys, Delete and the scrolling that it lacked. Not there: moving a tab by dragging it, and tabs that shrink.

## A submenu is an entry that opens a menu

**`ui.submenu("Move to") { ui => .. }` stands among the entries of a menu,** and picking an entry in it closes both menus by the rule above.

- **It waits 150 ms for the pointer to rest,** both to open and to close when the pointer is on another entry. The way into a submenu often leads across other entries, and a hand on its way does not rest that long.
- **A click on its entry never closes it.** A pointer that comes to click has often rested there already, so the click would close what had just opened.
- **The Right arrow opens it and the Left arrow closes the innermost one.** In the outermost menu, Left goes on to the view around it, such as a tree.
- **The last thing the user did decides.** A key that moves the focus, or opens or closes a menu, ends the wait of the pointer. It begins again when the pointer moves. So a pointer that only lies on "Turn" does not close a "Move" that was opened by key.
- **A menu has one submenu open at a time,** and it shows. When its entry is out of sight, a key or a screen reader first scrolls there. When the user or the program moves the entry of an open one out of sight, it closes. `ui.menu` and `ui.select` scroll to their button in the same way before they open.
- **A press does what the user saw.** When it closes a submenu, the focus goes back to the entry, but the menu does not scroll to that entry first, or something else would be under the pointer.
- **A menu in which nothing can be picked has the focus itself,** so Left and Escape close it and the focus goes back to the entry. Before, the focus was on nothing, which `ichor.testing.prove` found in the guide's program with a single book.

## Letters typed in a menu go to an entry

**Typing "sa" in an open menu, submenu or select moves the focus to the first entry that begins with it,** large or small. A second without a letter, or a key that moves the focus, ends the word. The rules are those of the lists in a browser, with two additions:

- **Space belongs to the word only if a name goes on with it.** After "new", Space leads on to "New file". After "n" it picks the entry, as it does without a word.
- **A letter that leads to no name is left out.** So "sxa" finds "Save" too, and what `Ui.kept` has to hold is never longer than a name.
- The same letter again goes to the next entry that begins with it, and around.
- **An open menu keeps all letters from what is around it,** also from the text of an editor and from shortcuts that are a plain letter. They would work on something behind the menu. This is new only for popovers with entries. Without any, letters still go on.
- In a `ui.list` inside a menu, only the rows that are drawn can be found, because only the view knows the names of the others.
- An accent has to be typed: "e" does not find "Écrire".

## Page Up and Page Down ask the list for a row

**`ui.page(at)` says which rows lie one page before and after row `at`,** because only the list knows how many rows fit.

```blood
let page = ui.page(me.at)
ui.on_key() { k => me.key(k, page) }?
// in Files.key
.PageUp => me.choose(page.up)
.PageDown => me.choose(page.down)
```

- **It answers with rows, not with a count,** because rows differ in height. `down` is the last row that is wholly in view. If `at` is that row or is out of view, `down` is the row one viewport further. The list knows the heights of the rows it drew and takes the average for others, so among tall rows a page can pass one that was never in view. Both stop at the ends of the list.
- **It asks the list inside the container around the call,** as `ui.on_key` belongs to that container. Arrow keys can only move through one list, so its keys already have a container of their own. With several lists it is the first. Asking by the `ListTarget` fails, because two lists can hold equal ones.
- **It comes before the handler,** because a handler cannot use `ui` (`call_aliases`).
- It tells what the last build drew, so it is for handlers and not for text on the screen. Before the first build both rows are `at`.

## A handler moves the focus through the state

**`me.to_password.focus()` in a handler, and `target: me.to_password` on the field.** A `FocusTarget` only counts calls, and the interface remembers which call was answered at which place in the view. It goes by place and not by node, or a field that comes back into a list would take the focus for an old call. Blood has no counter that all targets could share, and `@caller` is refused in the default of a struct field, so two records' targets can look the same. A field that goes on to another record therefore needs `ui.keyed` with that record's key.

## Enter and Space press only what shows that it has the focus

The outline goes with a click, but the focus stays where it was. So a click on an empty place, on the close button or in the menu bar left a button that Enter pressed unseen. A click on "Remove eggs" was the worst: the row went, the focus went on to a button of the next row, and Enter pressed that one.

- **With an outline the control takes the key.** An entry that the pointer lights in an open menu counts as well.
- **Without one, Enter is for the containers around the control.** Then comes the default button of the layer, and then a button that was just clicked. Any other only gets its outline back, and the next Enter presses it.
- **Space goes to a button that was just clicked,** and otherwise only brings the outline back.
- **A tool that moves the focus shows the outline,** because whoever uses one is not at the mouse.
- **The box of a menu or a modal never has an outline,** also while it has the focus itself. Nothing in it would be pressed.

`Ui.kept` has whether the last click was on the control with the focus, because the same screen goes on in another way with it.

**A divider does not inherit the focus of a control that is gone.** The next arrow key would move it, and the user never went there. The focus goes on to the control after it, or back to the one before. Tab still stops at the divider.

## A default button takes Enter from anywhere in its layer

```blood
ui.modal("Save changes?") { ui =>
    ui.default_button("Save") { me.save() }?
    ui.button("Don't Save") { me.leaving = .Yes }?
}
```

It is a call of its own and not an option of `ui.button`, because it differs in what the keyboard does and in its color. The color is what tells the user that Enter works, so the two belong together.

- **Whatever else uses Enter goes first:** a control with an outline, an editor, a table, and an `ui.on_key` around the focus. A button that was only clicked comes after it, because "Save" still looks like the answer to Enter then.
- **Each layer has its own.** Enter in a modal without one presses nothing, also not in the window behind it. The layer is fixed before any handler runs, so the Enter that opens a question never answers it. A held key presses nothing, and neither does the Enter that ends a word in an input method.
- **A disabled one keeps Enter.** Otherwise Enter would press whatever was clicked last, only because a form is not filled in yet.
- **A modal that a key opened begins at its default button,** unless a field comes first. It used to begin at the first control. With "Don't Save" in front, as macOS orders them, the outline would stand there and Enter would throw the work away.
- **Two in one layer is a mistake that the types do not show.** Enter presses the first. `ichor.testing.basics()` reports it with both names.

`ACCENT_HOVER` and `ACCENT_PRESSED` are darker than `ACCENT` in both looks, because white text on a lighter blue falls below 4.5 to 1. White on them has 5.45 and 6.32.

## Ichor as a Git dependency

**An app takes in Ichor as a Git submodule, because Blood 0.0.19 lets no fetched package use `std.Unsafe`.** `ichor.platform` and `objc` need it in 79 definitions to talk to macOS, so a Git dependency could never open a window. The compiler refuses it with "an external dependency may never hold" it, whatever the app grants, and Blood's HEAD `6e4a2f6` still does.

**Look at this again when Blood lets a fetched package use `std.Unsafe`.** I tried the rest in a scratch clone. Apps in another repository then had Ichor as a Git dependency, passed their tests on Linux, and drew a picture without a window. This is what else had to change:

| Refused in a fetched package | What worked |
|---|---|
| `ichor.site` declares names in `std` | `site: Site = Site { raw: std.dbg_site() }` instead of `@caller site: std.Site`, in front of a trailing block |
| `ichor.testing` calls `dbg` | The report goes into the failed assertion, which shows only about 200 bytes of it |
| `ichor.testing` reaches the FFI of `ichor.platform` through `ichor.work` | `Waker` moves to `ichor.event` |
| `ichor.work` starts threads | The app writes `Grant { via: ["ichor.testing", "ichor.work"], caps: [.Scheduler] }`, and each of our manifests on the way passes it on |

The short names, such as `ichor.Color`, need one more step. A fetched package may declare names only under its own, so `ichor.scene` could not declare that one. A single package `ichor` with all of our namespaces may, which I tried with a small one. No name in an application would change.

With only the first change, all 821 tests passed and a build of 1,000 rows took 0.7% fewer instructions. No call in a view changed. A component that hands on its own call site has to pass it by hand, and `std.dbg_site` is public but undocumented. I did not run all tests with the four changes together, and did not try the 68 callback names that an app with a window would have to list.

## Panes are containers with a divider between them

`pkg/ichor/divider.blood` has it, and `lab/guide_panes` an application with one.

```text
ui.row(ROOM) { ui =>
    ui.column(width: .Fixed(me.side), min_width: 160.0, height: .Fill(1.0)) { ui => files(mut ui, mut me)? }
    ui.divider("Side bar", mut me.side)?
    ui.column(width: .Fill(1.0), min_width: 300.0, height: .Fill(1.0)) { ui => editor(mut ui, mut me)? }
}
```

**The application owns the size, as a plain `f32`.** It is the number that the pane is drawn with: points for `.Fixed(me.side)`, a share for `.Fill(me.left)`. So it can be saved, and a pane that is hidden with `if` comes back as wide as it was. `after: true` sizes the pane behind the divider, for a panel on the right or at the bottom. Panes nest without anything more.

**The smallest sizes are those of the panes,** `min_width` and `min_height`. The divider reads them and stops there, and also where the other panes have no more to give.

**A maximum holds for the pane that the divider sizes, and between two shares for the other one too.** Past that only the number would go on, and the next change of the window would show it. A `.Fixed` pane gets smaller past the maximum of its neighbor, and room stays free behind. To stop there would be a trap in a wide window that has such room from the start: the user could make the pane larger and never smaller again.

**In a narrow window layout takes from the panes, and the number stays.** With 240, 300 and 200 points as above and an outline on the right:

| Window | Files, 240, at least 160 | Middle, at least 300 | Outline, 200, at least 120 |
|---:|---:|---:|---:|
| 1,200 | 240 | 758 | 200 |
| 742 | 240 | 300 | 200 |
| 662 | 180 | 300 | 180 |
| 500 | 160 | 300 | 120, and its right edge is outside the window |

A wider window gives it all back. A drag goes on from what shows and not from the number. Below the sum of the minimums the last pane is cut off. A view cannot hide one then, because it does not know the size of the window and does not run for a new one. The application should set the smallest size of its window (`min_size`).

**A divider between shares lands exactly under the pointer.** Layout works out where each pane ends and rounds that down to a unit of 1/64 point. A share that ends a pane right on a unit can come out one short, and one more after each drag there and back. So `Ui.aim_between` aims at the middle of a unit. For the pane after the divider that is half a unit less and not more. With three panes that take shares, half a unit alone is wrong: the units count from where the panes before the two end, and a pane at its minimum or maximum has no part in it. A random test drags two and three panes in five ways and compares the place and the number after each way back.

**Keys:** the two arrows across the divider move it by 10 points, Home and End as far as it goes, and it is one Tab stop. A press leaves the focus where it was. A drag that is cancelled puts the size back. W3C also has Enter close and reopen the pane. That stays with the application, which knows how else the pane is shown.

**The pointer finds a thin line three points to each side.** `Ui.place` lists that strip after the last pane, so it lies over the panes and under popovers, menus and modals. It is cut off at the container around the panes. A scroll bar at the edge of the pane before it can be grabbed in 10 of its 13 points. The thumb is drawn from 2 to 8 points from the edge, or to 11 under the pointer, so the divider takes the nearest one of its 6 points. A line of 7 points or more has no strip.

**A tool hears a `Splitter`** with the size of its pane in points, and moves it with `Action.Step`. Up always makes the pane larger, also when it is the one after the divider.

One call that holds both panes does not work: a block that uses `me` beside `mut me.side` is refused with `call_aliases`, and two blocks after one call are a syntax error.

## A tree is a list of the rows that show

`pkg/ichor/outline.blood` has it, and `lab/guide_tree` an application whose folders a job reads. The view is that of a table with one more line:

```text
fn Project.pick(mut me: Project, p: ichor.Pick) { me.tree.pick(p) { of, out => inside(me.all, of, mut out) } }

ui.tree("Files") { ui =>
    ui.on_pick() { p => me.pick(p) }?
    ui.on_letters() { word => me.tree.find(word) { key => me.all[key].name } }?
    ui.list(mut me, me.tree.len(), { me, i => me.tree.row(i).key }, show: me.tree.chosen.show) { ui, me, i =>
        let row = me.tree.row(i)
        let on = me.tree.chosen.has(row.key)
        ui.row(if on { CHOSEN } else { LINE }) { ui =>
            ui.role(.Row, me.all[row.key].name, selected: .Some(on))
            ui.branch(row)
            ui.text(me.all[row.key].name)
        }
    }
}
```

**The application keeps an `ichor.Outline` beside its data.** It holds the rows that show, the keys of the open branches, and the `Chosen` rows. The block adds what is in one branch, as keys. It is asked only when a branch opens, or for every open one in `me.tree.fill() { .. }` after the data changed. So a folder can be read when it opens, with a `fill` when its files are there. If the user closes it before that, the application needs no code: `fill` lists nothing of a closed branch. A branch that closes and opens again shows what was open in it.

**One handler hears everything,** as in a table. `Pick.Fold { row: Option<u64>, open: bool }` opens and closes. The triangle and tools name a row. Right and Left send `None`, the current row, and `Outline.pick` knows the rest: Right opens a branch, or goes to its first child, and Left closes it, or goes to the branch around. In a `ui.table` both keys go on to what is around it.

**A press on the triangle counts when the button goes down,** like a press on a row, and chooses nothing. `ui.branch` has no handler of its own. `on_pick` looks where the triangle of the row was drawn, and takes the whole height of the row. In a tree with columns `ui.branch` goes in the first cell.

**Closing a branch lets go of the rows in it.** AppKit does so too ("a collapsed item's children lose their status as being selected"). Otherwise a user could delete a row that does not show. Three cases are decided here:

- If the current row was in it, the keys go on from the branch, and the branch is chosen in its place. Rows that are chosen elsewhere stay.
- If the current row had been taken out of the choice with Command, the keys still go on from the branch, but it is not chosen.
- If the current row is elsewhere, only the rows in the branch are let go. If a range began in there, Shift goes on from the branch.

**A tree of 202,020 rows costs what a list of them costs.** `lab/api_tree`, built with `--release --lto full`, 1,200 × 1,000 points at scale 2, with a picture each step, in microseconds:

| | 10,101 rows | 202,020 rows |
|---|---:|---:|
| A wheel notch in a plain `ui.list` | 14 | 14 |
| A wheel notch in the tree | 19 | 19 |
| An arrow key | 36 | 36 |
| Open or close a branch of 100 near the top | 209 | 380 |
| Open or close a branch of 10,100 at the top | 183 | 407 |
| `fill` with every branch open, without a picture | 78 | 3,185 |

A row that shows takes 24 bytes. Opening and closing move those after it, which is what grows. One branch of 200,000 rows opens in 4.2 ms and closes in 0.6 ms. Scrolling allocates 27 times a notch in the list and in the tree, for texts that the cache does not hold yet. With texts that it holds, a notch and an arrow allocate nothing, which a test proves.

**What a tool hears:** the role `Tree` holds the `Row`s, and `Entry.branch` has the level, the place and the number of rows in the same branch. W3C asks for all three when rows are missing. `State.expanded` says whether the branch is open, and `Action.Expand(bool)` arrives as a `Pick.Fold`. Right and Left report other selected rows only when they chose one: the list is then asked for another row than before.

What Blood refuses: a block cannot be handed on to a second function (`block_expand`), so `pick` asks for children in a loop, as `Chosen.pick` does. For the same reason `Outline.find` cannot call `Chosen.find` (`call_aliases`), and has the same loop. The block can use other fields, such as `me.all`, but no method of all of `me`.

**A branch does not open inside itself.** Each key may show once, as in a list, but data can be wrong, and a link can lead back up. `fill` and `pick` leave a row closed when an open branch around it has the same key. They compare only with the branches around, so that costs by the depth. Both rows count as chosen then, and `check_keys` finds them in a test.

**`Outline.show` goes to a row in branches that are closed.** The tree has no rows for those, so it cannot find the way alone. It asks the application about the rows that it has, from the top down, and opens the one that says `.Inside`:

```blood
let there = f.tree.show({ k => way(f.all[k].path, path) }) { folder, out => look_in(mut f.all, mut asks, f.root, folder, mut out) }
```

- **The other form names the key and says what is around each one:** `show(k, { k => f.all[k].around })`. It is shorter where every item knows its parent. But a file in a folder that nobody has read has no key yet, so `lab/studio` would still have to walk through the folders itself. With `way` its part went from 40 lines to 18.
- **It returns whether it came to the row.** If not, the application calls it again when a folder was read. It should give up when the user picks something else.
- **It chooses the row and scrolls to it, and leaves the focus alone.** The palette of the studio opens a file and puts the caret in its text, while the tree shows where the file is.
- **`Outline.current()` is the current row only while it shows.** `chosen.current()` can name a row that is gone from the data, because `Chosen` has no rows. Asking costs a look at every row then, so it is not for every frame.

Not there: dragging rows, and opening a branch together with all that is in it.

## Not verified

- Command palette, text editor and multi-window app are not written in any of the forms. `lab/api_examples` has a cart, a searchable list with a menu, and a login form that waits for a server.
- The generated design has only the counter and the searchable list, and I counted no cost for it.
- A large application. The longest view in the examples has about 20 lines.
- The field with a real input method, dead keys in a secret field, and VoiceOver.
