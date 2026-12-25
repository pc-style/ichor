# Building an app with Ichor

This guide builds a small app from an empty window: a list of books, with a text field, a menu for each book, and a job that looks up the author in the background. Tests click through it as a person would.

![The finished app: a field for a title, two books, and an open menu](../lab/guide/books.png)

You should be able to read Blood. You do not need to know Ichor or any other user interface framework. All code here comes from programs in [`lab/guide`](../lab/guide), [`lab/guide_window`](../lab/guide_window), [`lab/guide_files`](../lab/guide_files), [`lab/guide_photo`](../lab/guide_photo) and [`lab/guide_inspect`](../lab/guide_inspect), and [a test keeps it that way](#how-this-page-stays-true).

## What Ichor cannot do yet

Ichor is an early version, so check this list first.

- Apps run on a Mac with Apple silicon and, since December 2026, on Linux with X11 and Vulkan 1.1 and on Windows 11 with Direct3D 11. Desktops with Wayland show them through XWayland. On a screen with scale 2, text is sharp there only if the desktop lets X11 programs draw all pixels themselves. GNOME 48 does so with the setting `xwayland-native-scaling`, which is off by default. Sway cannot, and enlarges the picture.
- On Linux these do nothing yet: files cannot be dropped on a window, and no menu bar shows. The screen reader Orca says windows, buttons, menus and the names of other controls. It does not say yet what is in a field, the value of a slider, or which row of a table or a tree is selected. The dialogs for files and the choice of light or dark come from the portal of the desktop, `xdg-desktop-portal`, which GNOME, KDE and most others bring along. Without one, a dialog answers as if the user had cancelled, and the app looks light. An input method, as for Japanese, shows unfinished text in a window of its own, and a trackpad scrolls in steps like a wheel. An app that is opened with a file, as from "Open With", does not hear of it. X11 lets every other program read the keys, also while the user types a password. Ichor has only run on a Linux machine without a graphics card, where a program plays the GPU.
- On Microsoft Windows no menu bar shows, screen readers hear nothing, a trackpad scrolls in lines, and there is no command that packs an app: you pass on the `.exe` with its fonts beside it. A console may flash when an app starts. Ichor has only run on Windows Server 2025, which has the desktop of Windows 11, without a graphics card. Nobody has tried an input method there, a display with another scale than 100%, a graphics driver that restarts, or Windows 10. Blood calls its own support for Windows experimental.
- Ichor works as a Git submodule, not as a Git dependency. It opens windows through `std.Unsafe`, which Blood 0.0.19 refuses to every package that it fetches, whatever you grant.
- An app brings its own fonts. Inter and JetBrains Mono are in `pkg/text/fonts`, with their licenses. Without a font, text shows as blocks. For emoji, add [Noto Color Emoji](https://github.com/googlefonts/noto-emoji/blob/v2.051/fonts/Noto-COLRv1.ttf), 5 MB, as one more `FontFile` with `font: .Custom(1)`, and ship its license with it. Other emoji fonts, such as the one of macOS, do not work yet.
- `ui.editor` takes several carets, but no drag selects a column of text. It colors code in common languages, such as Rust, Python and C, but has no bold or italic text. It draws a line under each error that your app tells it about, and shows what is wrong there.
- Pictures are PNG or JPEG. A photo straight from an iPhone is usually HEIC, and Ichor does not open it.
- These controls are ready: text, paragraphs with links, pictures, buttons, checkboxes, switches, radio buttons, tabs, sliders, selects, progress bars, text fields, a text editor, lists, tables, trees, dividers between panes, menus, a palette that finds things by name, popovers, modals and tooltips. Others, such as a date picker, you build yourself.
- The user can select text in fields, in editors and [where your app allows it](#16-write-text-with-links), but not across the rows of a list, a table or a tree. Outside of fields and editors that takes the pointer, because Shift with the arrow keys does nothing there. A screen reader reads that text, and does not say what is selected.
- In a table or a tree the user cannot move or hide a column, choose rows by dragging over them, or drag rows to another place.
- macOS warns everybody who downloads your app, unless you sign it with a certificate from Apple. Ichor has a command for that, but nobody has tried it with a real certificate, as [section 20](#sign-it-for-other-peoples-macs) says.
- A window takes files from Finder, but no pictures or text from a browser or from Photos. Nothing can be dragged out of it.
- The menu bar has no Help menu. "Open Recent" is empty after each new version of an app that has no certificate, as [section 14](#list-the-files-that-were-open-last) says.
- VoiceOver has been through the books, the panes, the note and the tree of files of this guide with the keyboard alone, and through no larger app. It has also read a menu with a submenu, a select and a menu of the right mouse button. Nobody has tried a second display that is real, or 120 Hz.

## Set up

Install [Blood](https://github.com/anomalyco/blood) 0.0.21, the only version that Ichor is tested with. On a Mac it needs the Xcode Command Line Tools 16.3 or newer, because packing an app fails with older ones. On Linux it needs Clang and a few libraries, on Debian and Ubuntu `sudo apt install clang libx11-dev libxcursor-dev libxrandr-dev libxkbcommon-dev libvulkan-dev`. Tests need them too. On Windows it needs LLVM and the Visual Studio Build Tools with the C++ workload. Your app has a Git repository of its own, with Ichor in it as a submodule. Run these in its root:

```sh
git submodule add https://github.com/pc-style/ichor.git ichor
echo 'Workspace { members: ["app", "ichor/pkg/*"] }' > workspace.blood
cp -r ichor/lab/guide_window app    # the program of section 1
blood pkg lock
blood pkg fetch                     # gets the packages that Ichor uses
blood test app
```

The `Workspace` line makes Ichor's packages part of your project, next to your own in `app`. Commit `package.lock`, and put `.blood/` into `.gitignore`. Whoever clones your app needs `git clone --recurse-submodules`.

Always name the folder in `blood test app`. A bare `blood test` also runs Ichor's own tests, and about 40 of them then fail because they look for their files in `pkg` of your repository.

The finished app of this guide comes with the submodule. Run these in the folder `ichor`:

```sh
blood pkg fetch
blood test lab/guide          # its tests
blood run guide.books.main    # opens it
```

## 1. Open a window

A program that uses Ichor is a view and a `main`:

```blood lab/guide_window/main.blood
struct Books {}

impl ichor.View for Books {
    fn view(mut _me: Books, mut ui: ichor.Ui) fails { ichor.Done } {
        ui.text("No books yet")
    }
}

pub fn main() needs { std.sys.Fs } fails { std.sys.IoError, ichor.platform.Refused, ichor.text.FontError } {
    let setup = ichor.app.Setup { fonts: [ichor.app.FontFile { data: std.sys.Fs.read("pkg/text/fonts/Inter-Regular.ttf")? }] }
    let options = ichor.platform.WindowOptions { title: "Books", size: ichor.Size { w: 420.0, h: 360.0 } }
    provide { ichor.desktop.Native } {
        let _ = ichor.desktop.run(options, Books {}, move setup)?
    }
}
```

`Books` is the **state** of the app, which is still empty. Its `view` says what the window shows, and gets the interface, `ui`.

`main` reads a font and opens the window. The path of the font starts at the folder you run the program in. In your app, change it to `ichor/pkg/text/fonts/Inter-Regular.ttf`, and `blood run guide.window.main` in the root of your repository opens the window. `run` returns when the user closes the window, and gives back the state as they left it. `provide { ichor.desktop.Native }` lets the program call macOS, or X11 and Vulkan on Linux. Only `main` can do that.

For a title that follows the state, such as the name of the open file, the view calls `ui.window_title(me.file)`. It counts instead of the `title` in the options for as long as every run of the view calls it. A test reads it with `s.see(.Window, "notes.txt")`.

The program is a package, and this is all of its `package.blood`. Give yours another `name`, and change `entry` together with the `namespace` in `main.blood`:

```blood lab/guide_window/package.blood
Package {
    name: "lab.guide_window"
    entry: "guide.window.main"
    deps: [Dep { name: "ichor.desktop", allow_ffi: true }, Dep { name: "ichor.testing" }]
    // Blood asks for this before `main` may provide the Mac, and for `allow_ffi` to link it.
    ffi: Ffi {}
}
```

`main` stays the same until section 11, so the next sections leave it out.

## 2. Change the state in a handler

The app keeps its data in one struct, and a button changes it:

```blood lab/guide/adding.blood
@derive(Eq, Hash)
struct Books { titles: Vec<str> = [] }

impl ichor.View for Books {
    fn view(mut me: Books, mut ui: ichor.Ui) fails { ichor.Done } {
        ui.column(pad: ichor.Edges.all(16.0), gap: 12.0) { ui =>
            ui.text("Books: ${me.titles.len()}")
            ui.button("Add") { me.titles.push("Untitled") }?
        }
    }
}
```

The block after `ui.button("Add")` is its **handler**. It changes `me` directly. Nothing has to be told that `me` changed, because after each handler Ichor runs the view again and draws the result.

**A handler ends the run of the view.** Ichor calls `view` for two reasons. To draw, it runs the whole function and no handler. To deliver a click, it runs the function until it reaches the button that was clicked, runs the handler, and stops there. So the lines below a handler never see a state that changed halfway.

`?` is how the view stops. A button fails with `ichor.Done` after its handler ran, `?` passes that on, and Ichor ends it. Two rules follow:

- Write `?` after everything that has a handler, such as `ui.button`, `ui.field` and `ui.on_key`.
- Write no `?` after a container such as `ui.column`. It passes on what is inside it.

A handler cannot use `ui`. It changes the state, and the view shows the result.

## 3. Test it with clicks

`ichor.testing.show` opens a view without a window, also on Linux:

```blood lab/guide/adding.blood
test "each click adds a book" {
    let s = ichor.testing.show(ichor.view, Books {})
    s.see(.Text, "Books: 0")
    s.click(.Button, "Add")
    s.click(.Button, "Add")
    s.see(.Text, "Books: 2")
}
```

A test names a control by its role and by the name that a screen reader says. It needs no position and no test ID. If a step cannot be done, because the button is missing, disabled or behind something, the test fails and prints what is on the screen.

The state needs `@derive(Eq)` for this, and `Hash` for the tests of sections 7, 8 and 14. `blood test app` runs the tests.

## 4. Take text

A text field edits a `str` that belongs to the app:

```blood lab/guide/typing.blood
@derive(Eq, Hash)
struct Books {
    titles: Vec<str> = []
    draft: str = ""
}

fn Books.add(mut me: Books) {
    if me.draft.is_empty() { return }
    me.titles.push(me.draft.clone())
    me.draft.clear()
}

impl ichor.View for Books {
    fn view(mut me: Books, mut ui: ichor.Ui) fails { ichor.Done } {
        ui.column(pad: ichor.Edges.all(16.0), gap: 12.0) { ui =>
            ui.on_key() { k =>
                let enter = k.is_press(.Enter)
                if enter { me.add() }
                enter
            }?
            ui.field("Title", mut me.draft, focus: true)?
            ui.button("Add", focus_on_click: false, disabled: me.draft.is_empty()) { me.add() }?
            ui.text("Books: ${me.titles.len()}")
        }
    }
}
```

`ui.field` takes care of the caret, the selection, copying, undo and input methods. To empty the field, the app empties `me.draft`. `"Title"` is the field's name, and it shows while the field is empty. `focus: true` puts the keyboard in the field when the window opens.

`ui.on_key` belongs to the container around it, here the column. A key goes first to the control that has the focus, then outwards from container to container, until a handler returns true. The field has no use for Enter, so the column gets it.

Enter and Space press the button that has the focus, if the user can tell which one that is: it has an outline, which shows from the first key until the next click. After a click elsewhere, Enter goes on to the containers and to a [default button](#13-ask-before-unsaved-work-is-lost). If none of these uses it, the button only gets its outline back. A button that was just clicked answers Space.

With `focus_on_click: false` the keyboard stays in the field when somebody clicks "Add", and they can type the next title.

A test types like this:

```blood lab/guide/typing.blood
s.type_text("Dune")
s.press("Enter")
s.see(.Text, "Books: 1")
assert s.find(.TextField, "Title").value == ""
```

## 5. Take a longer text

`ui.field` holds one line. For notes about a book there is `ui.editor`, with as many lines as the user likes:

```blood lab/guide/writing.blood
@derive(Eq, Hash)
struct Notes {
    text: ichor.edit.Document
    /// What the file says.
    file: str
}

fn open(file: str) -> Notes { Notes { text: ichor.edit.Document.new(file), file: file.clone() } }

fn Notes.save(mut me: Notes) {
    me.file = me.text.read()
    me.text.mark_saved(me.text.stamp())
}

impl ichor.View for Notes {
    fn view(mut me: Notes, mut ui: ichor.Ui) fails { ichor.Done } {
        ui.column(width: .Fill(1.0), height: .Fill(1.0), pad: ichor.Edges.all(16.0), gap: 12.0) { ui =>
            ui.on_key() { k =>
                let saves = k.down && k.name is .Enter && (k.mods.ctrl || k.mods.meta)
                if saves { me.save() }
                saves
            }?
            ui.editor("Notes", mut me.text, focus: true)?
            ui.button("Save", focus_on_click: false, disabled: me.text.is_saved()) { me.save() }?
        }
    }
}
```

A **document** is the text together with the caret, the selection and what can be undone. It belongs to the app, like the `str` of a field. `Document.new` makes one from a text, and `read` copies the whole text out again, so call `read` to save and not in every run of the view. **Do not put a document in an `Option`**: `ui.editor` has to change it, and Blood lets nothing change what `if x is .Some(d)` takes out. For a text that loads later, keep an empty document and a `bool` that says whether it has loaded.

The editor fills the height that it is given, so the column around it needs one. Only the lines near the visible part are drawn, so a text may have a hundred thousand of them. Long lines wrap.

For code, `numbers: true` shows the number of each line on its left, and `style: ichor.Style { font: .Mono, ..ichor.EDITOR }` sets the text in the app's `Mono` font. A press on a number puts the caret at the start of its line. Screen readers and tests do not find the numbers, because they are not part of the text.

**With `wrap: false` long lines scroll sideways instead**, and the line numbers stay in place. The caret, a place that you select and a note that you go to come into view with some of the text beside them, and so does a drag beyond the edge. How far the text scrolls follows the widest line that was drawn so far. So the bar at the bottom can get shorter on the way through a long file, because nobody measures all of its lines ahead.

Code gets colors when the document knows its language: `ichor.edit.Document.new(file, language: "rs")`. That is the name of a language, such as `"rust"`, or the ending of a file name without the dot. Text in a language that Ichor does not know stays plain, and `ichor.edit.knows_language(name)` tells which ones it knows. `colors: ichor.CodeColors { comment: GREEN }` changes some of the colors. The others go by the window. After a jump to the end of a long file the text is there at once, and its colors can come a few pictures later.

To mark what a compiler has found, call `me.text.put_notes(found, stamp)`. Each `ichor.edit.Note` says which bytes it is about, whether it is an error, a warning or a hint, and why, and the editor draws a line under those bytes. A check takes a while, so run it in a job, and keep `me.text.stamp()` when you ask for it. That number names what the text says. The notes then go to where their text is now, whatever the user wrote meanwhile. When `put_notes` returns false, too much has changed since or the user has opened another file, and you check again. A note moves with its text and goes when its first or its last character does.

The editor shows what a note says in a box beside its letter, once the pointer has rested there for half a second. `me.text.go_to_note()` takes the caret to the next note and shows that box too, and `go_to_note(true)` goes back to the one before. Bind a key to it. Here that is Cmd and ', as in Xcode, and Shift goes back:

```blood lab/guide/writing.blood
impl ichor.View for Source {
    fn view(mut me: Source, mut ui: ichor.Ui) fails { ichor.Done } {
        ui.column(width: .Fill(1.0), height: .Fill(1.0)) { ui =>
            ui.on_key() { k =>
                let goes = k.down && k.base == "'" && (k.mods.ctrl || k.mods.meta)
                if goes { let _ = me.text.go_to_note(k.mods.shift) }
                goes
            }?
            ui.editor("Source", mut me.text, focus: true, numbers: true, wrap: false, indent: "    ", style: ichor.Style { font: .Mono, border: 0.0, radius: 0.0, ring: ichor.Color {}, ..ichor.EDITOR })?
        }
    }
}
```

Escape closes the box, and only the next Escape goes outwards. The box also goes with the next edit or step of the caret. A screen reader reads the message out after `go_to_note`, and not when the pointer rests on a letter. For a list of all messages there is `me.text.notes()`, and for a line at the bottom of the window `me.text.note_at(byte)`, which returns the worst note there.

An editor that fills its window needs no outline to show that it has the focus. `ring: ichor.Color {}` takes that away, as here. The style of the box is `note_box`: start from `..ichor.NOTE_BOX`.

**Enter starts a new line here.** Tab, Escape, and Enter with Ctrl or Cmd still go outwards, so the column gets Cmd+Enter and saves.

**For code, set `indent` to what Tab writes**, such as `"    "` or `"\t"`. Tab then moves the selected lines in, Shift+Tab moves them out, and Enter begins the new line as far in as the one before. Without a selection, Tab writes spaces up to the next column. **To leave the editor with the keyboard, press Escape and then Tab** or Shift+Tab. Anything else that the user does there gives Tab back to the text. Nobody can guess that, so say it where your users look for help. `me.text.indent("    ")` does the same as Tab, for a menu.

**The user can write in several places at once.** A click with Option, or Alt on Linux, adds a caret or takes away the one that is there. Cmd+D, or Ctrl+D on Linux, selects the word at the caret, and each further press adds the next place that reads exactly the same. Cmd+Option with Up or Down, or Shift+Alt on Linux, adds a caret in the line above or below. What the user then types, deletes, indents or pastes happens at every caret, and one undo takes it back everywhere. A copy of several selections has a line for each, and a paste with as many lines as there are carets gives one to each. Escape goes back to the first caret before it goes outwards.

For a menu, `me.text.select_next()` does what Cmd+D does. `me.text.place(byte, add: true)` adds a caret, `me.text.carets()` lists them all, and `me.text.selection()` is the newest. That is the one that the view follows and a screen reader hears. If your app binds Cmd+D to an action of its own, the editor does not get it.

`is_saved` compares no text. `mark_saved` notes which text is in the file, by its stamp. After an undo back to that text, "Save" is disabled again. This `save` is done at once, but a real file is written by a job, as in section 11. Then keep the stamp when you ask for the job, and call `mark_saved` with it when the answer lands, because the user may have gone on writing. Section 13 shows how to ask before the window closes: there, `!me.text.is_saved()` says that something is not saved, and `me.text.stamp()` names what would be lost.

To put the keyboard into the text from elsewhere, such as a list of files, keep an `ichor.FocusTarget` in the state, beginning with `ichor.FocusTarget.new()`, pass it as `target:`, and call its `focus()`. `ui.field` takes one too. A container with `ui.on_text` or with rows to choose takes it with `ui.focus_on(me.to_map)`. **With several documents in tabs, give each one its own target.** With one for all of them, every text that opens would answer the call that was for the one before.

To change the text from the program, call `me.text.edit(..)`: what the user is reading stays in place, and they can undo it. An editor at the very beginning of its text stays there and shows what is added above.

When another program has changed the file, read it again and call `me.text.replace(new)`. Only what differs changes, so the caret, the notes and what the user is reading stay in place, and one undo brings back what they had. Then call `me.text.mark_saved(me.text.stamp())`, because the text is what the file says.

For the notes of another book, put another document into the state, and put a key around the editor with `ui.keyed(book.id) { ui => .. }`. It then opens at the caret of that document.

A test types and presses keys as before. `Main` stands for Cmd on a Mac and for Ctrl elsewhere:

```blood lab/guide/writing.blood
s.press("Main+a")
s.type_text("Read it")
s.press("Enter")
s.type_text("twice.")
assert s.find(.TextField, "Notes").value == "Read it\ntwice."
```

## 6. Show a list

Each book becomes a row with buttons of its own. Two books may have the same title, so a book gets an `id`:

```blood lab/guide/listing.blood
@derive(Eq, Hash)
struct Book { id: u64, title: str, read: bool = false }

@derive(Eq, Hash)
struct Books {
    all: Vec<Book> = []
    next: u64 = 1
    draft: str = ""
}
```

The list goes into the column, below the field. The column now needs `width: .Fill(1.0), height: .Fill(1.0)` to take up the window, because a list fills the room that it is given:

```blood lab/guide/listing.blood
ui.list(mut me, me.all.len(), { me, i => me.all[i].id }) { ui, me, i => book(mut ui, mut me, i)? }
```

`ui.list` takes the state, the number of rows, and the key of row `i`. Its block draws row `i`. Only the rows near the visible part are drawn, so a list may have a hundred thousand of them. **The key says which book a row shows.** When rows move, the focus and everything else that belongs to a row follows its key. Use an id that a book keeps, never its place in the list. To show only some of the books, count and draw only those: a row that draws nothing still counts, and hundreds of them hide what comes after.

**A list that is scrolled holds the first row in view**, so nothing jumps when books come or go above it. At its very top it stays at the top instead, and shows what comes in there, also after you sort the books. `follow: true` is for a chat or a log: such a list starts at its end and stays there while rows are added. It holds its row at the top as well, because that is where older messages come in.

The block gets the state back as `me`, so a handler in a row can change the list itself:

```blood lab/guide/listing.blood
/// The row of one book.
fn book(mut ui: ichor.Ui, mut me: Books, i: u64) fails { ichor.Done } {
    let (title, read) = (me.all[i].title.clone(), me.all[i].read)
    ui.row(width: .Fill(1.0), gap: 8.0, align_y: .Center) { ui =>
        ui.role(.Item, title)
        ui.text(if read { "$title (read)" } else { title }, width: .Fill(1.0))
        ui.button(if read { "Unread" } else { "Read" }) { me.all[i].read = !read }?
        ui.button("Remove") { let _ = me.all.try_remove(i) }?
    }
}
```

`book` is a **component**, which is a function like any other. One that contains handlers says `fails { ichor.Done }`, and its caller writes `?`. You can cut lines out of a view and put them in such a function at any time. If one container calls it twice, give each call [a key](#a-component-twice-in-one-container).

`ui.role` tells screen readers what the row is and what it is called. A list gets its name from `ui.list(.., name: "Books")`, which nothing shows. VoiceOver then says "Books list", and its user goes in once and is among the titles and the buttons. Tests use the names too:

```blood lab/guide/listing.blood
s.click(.Button, "Read", within: "Emma")
s.see(.Text, "Emma (read)")
```

For a few items that are always in view, a loop does as well. Give each turn its key with `ui.keyed(key) { ui => .. }`.

## 7. Open a menu

Two buttons in every row are a lot. The row now ends in one button that opens a menu, drawn by `menu(mut ui, mut me, i)?`:

```blood lab/guide/menu.blood
/// A button, and the menu it opens.
fn menu(mut ui: ichor.Ui, mut me: Books, i: u64) fails { ichor.Done } {
    let read = me.all[i].read
    ui.menu("More", align: .End) { ui =>
        ui.entry(if read { "Mark as unread" } else { "Mark as read" }) { me.all[i].read = !read }?
        ui.submenu("Move") { ui =>
            ui.entry("Up", disabled: i == 0) { me.all.swap(i, i - 1) }?
            ui.entry("Down", disabled: i + 1 == me.all.len()) { me.all.swap(i, i + 1) }?
        }
        ui.entry("Remove") { let _ = me.all.try_remove(i) }?
    }
}
```

`ui.menu` draws the button and, while it is open, the menu. The arrow keys move through the entries, and typing the first letters of one jumps to it. Picking an entry runs its handler and closes the menu, and Escape or a click outside closes it too. Then the keyboard goes back to "More". `align: .End` lines up the right edges.

Enter picks only an entry that looks chosen. Opened by key, the menu starts at its first entry. After a click none is chosen, until the user moves the pointer onto one or presses an arrow key.

`ui.submenu` is an entry that opens another menu beside it: with a click, with the Right arrow, or when the pointer rests on it for a moment. The Left arrow closes it again. A test does both by name, and lets the time pass:

```blood lab/guide/menu.blood
s.move_to(.Button, "Move")
s.wait(200)
s.click(.Button, "Down")
```

Each row remembers for itself whether its menu is open. `Books` does not have to know, because only the screen cares. For such a value of your own there is `ui.local<bool>() { ui, open => .. }`. What has to last belongs in `Books`, because a row that is scrolled far out of view loses its local values.

A menu is a popover, and `ui.popover` opens one with any content, for as long as the view calls it. Use it for a menu that the right mouse button opens, as [`files.blood`](../lab/api_examples/files.blood) does. For a question that blocks the whole window, use `ui.modal`. Both keep to the same rule: after a click Enter presses none of their buttons, until Tab goes to one. A text field at the top has the focus at once.

The program for this section leaves out the text field, and is then small enough to check completely:

```blood lab/guide/menu.blood
test "no order of clicks and keys breaks a rule" {
    let app = ichor.testing.app(ichor.view)
    ichor.testing.prove(app, app.start(sample()), ichor.testing.basics())
}
```

`prove` clicks everything on the screen, and presses Tab, Enter and Escape, in every order. It passes when it has seen every screen that can come up. After each step it checks the rules in `basics()`, such as that the focus is never lost and every control has a name. If a rule breaks, it prints the shortest way there, as a test that you can paste.

## 8. Offer choices

Two controls above the list say which books it shows and in what order. Both edit a value of the app, as the text field does:

```blood lab/guide/choosing.blood
ui.row(width: .Fill(1.0), gap: 16.0, align_y: .Center) { ui =>
    ui.checkbox("Unread only", mut me.unread)?
    ui.select("Order", mut me.order, [(.Added, "As added"), (.Title, "By title")]) catch { done => {
        me.sort()
        fail done
    } }
}
```

A select takes its choices as pairs of a value and the name to show. The value can be of any type that is `Eq`, `Hash` and `Clone`, here an enum:

```blood lab/guide/choosing.blood
@derive(Copy, Eq, Hash)
enum Order { Added, Title }
```

The checkbox needs no more than `?`, because the view asks `me.unread` each time it draws. It counts the books to show, and gives the list only those:

```blood lab/guide/choosing.blood
let shown = [i for i in 0..me.all.len() if !me.unread || !me.all[i].read]
ui.list(mut me, shown.len(), { me, i => me.all[shown[i]].id }) { ui, me, i => book(mut ui, mut me, shown[i])? }
```

**When something else has to follow a change, do it in a `catch`.** The control changes `me.order` and then ends the run of the view, like any handler. So a `me.sort()` on the line below would never run after a change. In the `catch` it does, and `fail done` ends the run as `?` would have.

These are the controls that edit a value. All of them work with the keyboard alone, and take `disabled: true`.

| For | Call |
|---|---|
| Something to tick, alone or among others. `mixed: true` shows that only some are ticked | `ui.checkbox(name, mut on)?` |
| Something to turn on and off that takes effect at once | `ui.switch(name, mut on)?` |
| A few values that are all in view. `across: true` puts them side by side | `ui.radios(name, mut value, choices)?` |
| More values, in a menu | `ui.select(name, mut value, choices)?` |
| The part of a window to show. The view draws what belongs to it. For tabs that close, see below | `ui.tabs(name, mut value, choices)?` |
| A number. `step: 1.0` keeps it whole | `ui.slider(name, mut at, from: 9.0, to: 24.0)?` |

A checkbox and a switch show their name. The others give theirs only to screen readers and tests, so put a `ui.text` beside them where the choices do not speak for themselves. `ui.progress(name, done, to: all)` shows how far something is. It has no handler, so it takes no `?`.

A test picks a choice by its name. The entries of a select are radio buttons to it, as they are to a screen reader:

```blood lab/guide/choosing.blood
s.click(.Select, "Order")
s.click(.Radio, "By title")
assert s.find(.Select, "Order").value == "By title"
```

### Tabs that close

The tabs of `ui.tabs` only have names. When each needs a close button, a mark or an icon, put a `ui.tab` for each into a `ui.tab_bar`, and draw in it what you like:

```blood lab/guide/tabbing.blood
ui.tab_bar("Notes") { ui =>
    for i in 0..me.all.len() {
        ui.keyed(me.all[i].id) { ui =>
            let (name, saved) = (me.all[i].name.clone(), me.all[i].text == me.all[i].saved)
            ui.tab(if saved { name } else { "$name, not saved" }, me.all[i].id == me.front) { ui =>
                ui.on_choose() { _ => me.front = me.all[i].id }?
                ui.text(name)
                if !saved { ui.text("●", text_size: 9.0) }
                ui.close_button("Close $name") { me.close(i) }?
            }
        }
    }
}
```

The first argument of `ui.tab` is what a screen reader says in place of the text in the tab, so say there what the dot means. The second one says whether the tab is the chosen one.

The Left and Right arrows choose a tab, and Delete closes it. When the front tab closes, set `me.front` to another one, and the focus goes there too. Tabs that find no room scroll.

**A click can move the focus on to what the tab shows, but an arrow key must not,** or the next one would no longer be for the tabs. So `on_choose` hears which it was. In the code editor of `lab/studio` it is `{ how => if how is .Arrow { me.bring(i) } else { me.write_in(i) } }`, and `write_in` also puts the caret in the file.

## 9. Show a table

A table shows several facts about each book, one in each column. This program is one of its own, whose books have an author and a number of pages. An enum says which columns there are, and a constant what they look like:

```blood lab/guide/sorting.blood
/// What a column is known by.
@derive(Copy, Eq, Hash)
enum By { Title, Author, Pages }

const COLUMNS: [ichor.Column<By>; 3] = [
    ichor.Column { id: .Title, name: "Title", least: 120.0 }
    ichor.Column { id: .Author, name: "Author", width: 140.0 }
    ichor.Column { id: .Pages, name: "Pages", width: 80.0, align: .End }
]
```

"Title" has no `width`, so it takes the room that the others leave, but never less than `least`. The user can drag the edge of a column, click its name to sort by it, and choose rows. The app owns what comes of that, in two values:

```blood lab/guide/sorting.blood
@derive(Eq, Hash)
struct Books {
    all: Vec<Book> = []
    columns: ichor.Columns<By> = ichor.Columns.by(.Title)
    chosen: ichor.Chosen = ichor.Chosen.new()
}
```

The table is a header above a `ui.list`. The header stays while the rows scroll:

```blood lab/guide/sorting.blood
ui.table("Books") { ui =>
    ui.heads(mut me.columns, COLUMNS, cells) catch { done => {
        me.sort()
        fail done
    } }
    ui.on_pick() { p => me.pick(p) }?
    ui.on_letters() { word => me.find(word) }?
    ui.list(mut me, me.all.len(), { me, i => me.all[i].id }, style: cells.rows(), show: me.chosen.show) { ui, me, i => book(mut ui, me, i, cells) }
}
```

`cells` says how wide each column is. The view gets it above the table with `let cells = ui.cells(me.columns, COLUMNS)`. Each cell of a row names its column by its place in `COLUMNS`:

```blood lab/guide/sorting.blood
/// The row of one book, with a cell for each column.
fn book(mut ui: ichor.Ui, me: Books, i: u64, cells: ichor.Cells) {
    let on = me.chosen.has(me.all[i].id)
    ui.row(if on { CHOSEN } else { ROW }) { ui =>
        ui.role(.Row, me.all[i].title, selected: .Some(on))
        ui.cell(cells, 0, me.all[i].title)
        ui.cell(cells, 1, me.all[i].author)
        ui.write_cell(cells, 2) { out => out.push("${me.all[i].pages}") }
    }
}
```

`ui.write_cell` is for a text that is put together, such as a number. `ui.cell_box(cells, 0) { ui => .. }` takes anything else, such as a checkbox. The style `ROW` has `width: .Fill(1.0)`, so the cells line up with the header.

**Ichor does not sort your books.** A click on a name only changes `me.columns`, and the `catch` sorts, as with the select in section 8. A second click on the same name turns the order around. A table that shows its first rows shows the first rows of the new order, too:

```blood lab/guide/sorting.blood
fn Books.sort(mut me: Books) {
    match me.columns.sort ?? .Title {
        .Title => me.all.sort_by({ a, b => Ord.cmp(a.title, b.title) })
        .Author => me.all.sort_by({ a, b => Ord.cmp(a.author, b.author) })
        .Pages => me.all.sort_by({ a, b => Ord.cmp(a.pages, b.pages) })
    }
    if me.columns.down { me.all.reverse() }
}
```

`ui.on_pick` hears of everything that chooses rows: a click, also with Cmd or Shift, the arrow keys, "Select All" in the Edit menu, and a screen reader. `Chosen` knows what each of them means, and only asks for the key of a row, the same as in the list:

```blood lab/guide/sorting.blood
fn Books.pick(mut me: Books, p: ichor.Pick) {
    me.chosen.pick(p, me.all.len()) { i => me.all[i].id }
}

/// Goes to the book that begins with what was typed.
fn Books.find(mut me: Books, word: str) -> bool {
    me.chosen.find(word, me.all.len(), { i => me.all[i].title }) { i => me.all[i].id }
}
```

`ui.on_letters` hears of letters that are typed while the rows have the focus. `find` goes to the next title that begins with them, as in the Finder. It looks at the titles one by one, which takes about a millisecond for 100,000 of them.

Because `Chosen` holds keys, the same books stay chosen in another order. A key also stays when its book goes away, so whatever removes books lets go of them:

```blood lab/guide/sorting.blood
fn Books.remove(mut me: Books) {
    me.all.retain({ b => !me.chosen.has(b.id) })
    me.pick(.Nothing)
}
```

`me.chosen.len()` says how many are chosen, and `me.chosen.keys()` which. For a table in which only one row can be chosen, write `ui.on_pick(one: true)`. A double click or Enter arrives as the pick `.Open`. `Chosen` does nothing with it, so open the book yourself if `p is .Open`: `me.chosen.current()` is its key.

The right button chooses the book under the pointer before a menu opens there. If that book is one of several chosen ones, they all stay chosen. `ui.menu` opens beside its button, so a menu at the pointer is a `ui.popover(at: ..)`. [`search.blood`](../lab/state_table/search.blood) has one that removes the chosen files.

**Let such a menu keep the rows that it was opened for.** The user cannot choose others behind an open menu, but a screen reader and your own background work can. "Remove" would then take rows that nobody meant. `Chosen` is a value, so copy it when the menu opens:

```blood lab/state_table/search.blood
ui.on_pointer(.Right) { p => if p.kind is .Down {
    me.menu = .Some((id, p.at))
    me.about = me.chosen.clone()
} }?
```

What the menu says and does then goes by the copy:

```blood lab/state_table/search.blood
/// Removes the files that the menu is about.
fn Files.remove(mut me: Files) {
    me.all.retain({ f => !me.about.has(f.id) })
    me.menu = .None
```

If your program moves the row to where nobody sees the menu, Ichor calls `ui.on_dismiss`, as for Escape. If it removes the row, the menu goes too, but nothing calls `ui.on_dismiss`. Set `me.menu` to `.None` there yourself, or the menu opens again when the row comes back.

A test finds the header and the rows by their names:

```blood lab/guide/sorting.blood
s.click(.ColumnHeader, "Pages")
s.click(.Row, "Persuasion")
s.press("Shift+Down")
s.click(.Button, "Remove")
s.gone(.Row, "Dune")
s.see(.Row, "Emma")
```

`prove` needs to know about `me.chosen.show`, with which a pick asks the list to bring a row into view. It counts how often that happened, so without this line hardly any screen would come back, and the test would give up:

```blood lab/guide/sorting.blood
app.targets = { me, calls => calls.list(mut me.chosen.show) }
```

## 10. Give it a look

A style is a value. Colors and styles are constants with names, and other styles build on them:

```blood lab/guide/books.blood
const ACCENT: ichor.Color = ichor.Color.hex(0x2d54c2)
const ACCENT_LIT: ichor.Color = ichor.Color.hex(0x3f68d4)
```

```blood lab/guide/books.blood
const ROW: ichor.Style = ichor.Style {
    width: .Fill(1.0)
    pad: ichor.Edges.xy(12.0, 8.0)
    gap: 8.0
    align_y: .Center
    radius: 8.0
    fill: PANEL
    hover: ichor.Tint { fill: LIT }
}
const PRIMARY: ichor.Style = ichor.Style { fill: ACCENT, color: ichor.ON_ACCENT, hover: ichor.Tint { fill: ACCENT_LIT }, ..ichor.BUTTON }
```

`..ichor.BUTTON` takes everything else from the look that buttons have anyway. `hover`, `pressed` and `disabled` hold the colors for those states.

A container takes a style as a whole, `ui.row(ROW) { .. }`, or single fields, `ui.row(gap: 8.0) { .. }`. A button takes one beside its other options:

```blood lab/guide/books.blood
ui.button("Add", focus_on_click: false, disabled: me.draft.is_empty(), style: PRIMARY) { me.add() }?
```

`align_x` and `align_y` say where the children of a container go, and where the text of a text or a button goes in a box that is larger than it needs. `ichor.BUTTON` has both at `.Center`. For a button with its text at the left, write `align_x: .Start`. What is inside a container does not take them over.

### A component around other content

A card, or anything else that is drawn around what a caller passes in, takes a block. Its container is opened and closed by hand:

```blood lab/api_examples/look.blood
/// A panel around content that may hold buttons.
@inline
pub fn card(mut ui: ichor.Ui, body: (mut ichor.Ui) -> () fails E) fails E {
    let box = ui.open(.Column, CARD)
    defer ui.close(move box)
    body(mut ui)?
}
```

**Such a component needs `@inline`.** Without it, each call with a button in its block is refused with `unhandled_failure: the callee forwards its caller's failures`.

With `ui.column(CARD) { ui => body(mut ui)? }` this would not compile, because Blood calls no block that can fail inside another one. A handler such as that of a button makes the block one that can fail.

### A box that does everything itself

A map, a chart or a terminal draws its own content, for example in a `ui.canvas`, and also has to work out for itself what other controls leave to Ichor. These calls belong to the container around them, like `ui.on_key`:

- `ui.on_wheel() { w => me.turn(w) }?` hears the wheel and the trackpad, and returns whether it used the event. The innermost box that uses it or can scroll goes first, and keeps the whole gesture. **A box that only scrolls needs `scroll_y: true` and no handler.** `w.unit` says whether `w.dy` is in lines or in points.
- `ui.on_pointer() { p => me.select_to(p.at) }?` hears a press, the drag that follows and its end. `ui.on_drag_beyond() { way => me.scroll_line(way.y) }?` beside it goes on while the user holds the button still beyond the edge: 20 times a second it scrolls one step, and after each step `on_pointer` hears the drag again. Return whether there was something to scroll, so that nothing runs at the end. `way.y` is -1 above the box and 1 below it.
- `ui.on_resize() { size => me.fit(size) }?` hears how much room there is inside the padding, before the first picture and again whenever that changes. Ordinary containers need no such call, because `.Fill`, `.Hug` and `.Fixed` follow the window by themselves.
- `ui.on_active() { active => if active { me.look_again() } }?` hears whether the window has the keyboard: once when the container appears, and then whenever the user goes to another window or comes back. Use it to look at files again that another program may have changed.
- `ui.cell_size(font: .Mono, text_size: 13.0)` is the room for one letter with `grid: true`. Divide what `on_resize` says by it to learn how many columns and lines fit.
- `ui.focus_on(me.to_map)` gives this container the keyboard once for each `me.to_map.focus()`. To have it from the start, make that call where you make the state. A container that takes no keys is left alone.
- `ui.on_text(caret) { t => .. }?` gets what the user types as `.Insert(text)` and what they paste as `.Paste(text)`. Most views treat both alike, with `match t { .Insert(text) | .Paste(text) => .., .Compose(_) => .. }`. **A handler that asks only `if t is .Insert(text)` loses what is pasted.** In a terminal the two differ, because a pasted line must not run as if the user had pressed Enter.
- `grid: true` in a style, together with `font: .Mono`, puts each letter in a cell of the same width and a wide character in two, so that columns stay in line in any language.

### Light and dark

**A window is light or dark as the system is**, and so is all that Ichor draws by itself: the window, text, buttons, fields and menus. You need no code for that.

It works because these colors are names. `ichor.TEXT` is nearly black in a light window and nearly white in a dark one. Your styles can use the same names, such as `ichor.CONTROL` for the fill of a button, or `ichor.ACCENT` for what is chosen and `ichor.ON_ACCENT` for the text on it. [`colors.blood`](../pkg/ichor/colors.blood) has them all.

For a color of your own, make a name with `ichor.Color.own` and say what it is in each look:

```blood lab/guide/looks.blood
const CARD: ichor.Color = ichor.Color.own(0)
```

```blood lab/guide/looks.blood
const DAY: ichor.Colors = ichor.LIGHT
    .with(CARD, ichor.Color.hex(0xe4ecfa))
```

```blood lab/guide/looks.blood
const NIGHT: ichor.Colors = ichor.DARK
    .with(CARD, ichor.Color.hex(0x22304a))
```

`.with` can also change a name of Ichor, such as `ichor.ACCENT`. Then change `ACCENT_HOVER` and `ACCENT_PRESSED` too, or a default button turns blue under the pointer. The first line of the view says which colors count:

```blood lab/guide/looks.blood
ui.theme(me.look, light: DAY, dark: NIGHT)
```

`me.look` is an `Option<ichor.event.Appearance>` in the state, for an app that lets the user choose. `.None` means "like the system". An app without such a choice writes `ui.theme(.None, light: DAY, dark: NIGHT)`. The title bar and the dialogs of the window go along.

**An app whose own colors are always dark has to say so**, with `appearance: .Some(.Dark)` in its `WindowOptions`. The books do that, because `PAPER` and `PANEL` are fixed colors. Otherwise a light system brings dark text, and nobody can read it.

A name has no red, green or blue to work with. Ask for its value first: `ui.color(ichor.TEXT).with_alpha(0.5)`.

What is no color can ask the system, such as a picture that has a second version for the night:

```blood lab/guide/looks.blood
let look = me.look ?? ui.appearance()
```

The view runs again when the user changes the system. A test switches it too:

```blood lab/guide/looks.blood
s.system_look(.Dark)
s.see(.Text, "Good night")
```

### More contrast

**Some users turn on "Increase contrast" in the accessibility settings of macOS, and Ichor then draws its own colors more clearly.** Pale text gets darker in a light window and lighter in a dark one, buttons and menu entries get an edge, and the ring around what has the focus gets wider. You need no code for that, and it changes while the app runs.

A color of your own stays as it is, unless you say what it should be for these users:

```blood lab/guide/looks.blood
.with(HINT, ichor.Color.hex(0x5c6b82), contrast: .Some(ichor.Color.hex(0x35415a)))
```

Text needs a contrast of 7 to 1 with what is behind it to help them, and an edge 4.5 to 1. A box that only its fill sets apart can have an edge that nobody else sees:

```blood lab/guide/looks.blood
border: 1.0, border_color: ichor.CONTRAST_EDGE
```

In a test, `s.system_contrast(true)` turns it on. The test does not judge your colors, so look at your app once with the setting on.

## 11. Work in the background

A view cannot read a file, use the network or look at the clock. It asks for a job, a worker does the job on another thread, and the answer comes back into the state.

A job is a plain value that says what the worker has to know. A book keeps the open question, and later its answer, in a `Fetch`:

```blood lab/guide/books.blood
@derive(Eq, Hash)
struct Book {
    id: u64
    title: str
    read: bool = false
    author: ichor.work.Fetch<str> = .Idle
}

/// What a worker is asked: who wrote the book with this title. It answers with a name.
@derive(Eq, Hash)
pub struct WhoWrote { title: str }
```

The app keeps one `Asks`, which collects the jobs until Ichor hands them to a worker:

```blood lab/guide/books.blood
@derive(Eq, Hash)
pub struct Books {
    all: Vec<Book> = []
    next: u64 = 1
    draft: str = ""
    pub asks: ichor.work.Asks<WhoWrote>
}

fn Books.new() -> Books { Books { asks: ichor.work.Asks.new() } }
```

A new entry in the menu calls `look_up`, which asks. The row shows how far it is:

```blood lab/guide/books.blood
fn Books.look_up(mut me: Books, i: u64) {
    me.all[i].author.ask(mut me.asks, WhoWrote { title: me.all[i].title.clone() })
}
```

```blood lab/guide/books.blood
match me.all[i].author {
    .Idle => {}
    .Waiting(_) => ui.text("Looking it up", text_size: 12.0, color: QUIET)
    .Ready(name) => ui.text(name, text_size: 12.0, color: QUIET)
}
```

The app says how to collect its jobs and where an answer goes. Every question has a ticket, and `land` returns true at the `Fetch` that holds it. An answer that nobody waits for any more never arrives:

```blood lab/guide/books.blood
impl ichor.work.Program<WhoWrote, str> for Books {
    fn take_asks(mut me: Books) -> ichor.work.Asks<WhoWrote> { me.asks.take() }
    fn land(mut me: Books, mut _kept: ichor.state.Locals, ticket: ichor.state.Ticket, move answer: str) {
        for i in 0..me.all.len() { if me.all[i].author.land(ticket, answer.clone()) { return } }
    }
}
```

`find_author` does the work. Only this function may be slow. When the answer is no longer wanted, `stop` says so:

```blood lab/guide/books.blood
/// Runs on a worker. This one waits a second and knows two books. Yours would ask a server.
fn find_author(job: WhoWrote, stop: std.tasks.CancelSource) -> str needs { std.tasks.Tasks } {
    if stop.token().wait_timeout(1_000_000_000) { return "" }
    match job.title {
        "Dune" => "Frank Herbert"
        "Emma" => "Jane Austen"
        _ => "Nobody knows"
    }
}
```

A worker can use files with `std.sys.Fs` and start programs with `std.sys.Process`. It cannot read environment variables, because Blood does not share `std.sys.Env` between threads. Read what you need in `main`, such as the home folder, and pass it along in the job.

`main` provides `std.tasks.PoolTasks` next to `ichor.desktop.Native`. It starts two workers around the window, and calls `run_jobs` in place of `run`:

```blood lab/guide/books.blood
let _ = ichor.work.staff<WhoWrote, str, Books>({ orders, done =>
    ichor.work.serve(2, orders, done) { move job, stop => find_author(job, stop) }
}) { desk => ichor.desktop.run_jobs(options, Books.new(), move setup, mut desk)? }
```

In a test no worker runs. The test gives the answers, in the order it likes:

```blood lab/guide/books.blood
test "the answer lands at the book that it was asked for" {
    let s = ichor.testing.show_jobs(ichor.view, sample(), job_name, answer)
    s.click(.Button, "More", within: "Dune")
    s.click(.Button, "Who wrote it?")
    s.see(.Text, "Looking it up", within: "Dune")
    s.click(.Button, "More", within: "Emma")
    s.click(.Button, "Who wrote it?")
    s.finish("who wrote Emma", .Done("Jane Austen"))
    s.see(.Text, "Jane Austen", within: "Emma")
    s.see(.Text, "Looking it up", within: "Dune")
}
```

`job_name` says what the test calls a job, and `answer` turns `.Done(..)` or `.Failed(..)` into what a worker would return.

## 12. Show a photo

The photo in [`lab/guide_photo`](../lab/guide_photo) comes from a file that the user chooses. `blood run guide.photo.main` opens it on a Mac. `ui.image` shows a picture. A large photo can take more than a second to decode, so a worker reads the file, and the app has room for the photo before it arrives. The package `ichor.image` decodes PNG and JPEG. Add `Dep { name: "ichor.image" }` to your `package.blood`.

The answer of the job is a picture, or a text that says why there is none:

```blood lab/guide_photo/main.blood
@derive(Eq, Hash)
enum Loaded { Photo(ichor.Picture), Nothing(str) }
```

```blood lab/guide_photo/main.blood
/// Runs on a worker. The window is 800 points wide, which is 1,600 pixels on a Retina display.
fn load(job: Load) -> Loaded needs { std.sys.Fs } {
    try { .Photo(ichor.image.decode(std.sys.Fs.read(job.path)?, longest: 1600)?) } catch {
        ichor.image.Error.TooLarge { .. } => .Nothing("This photo is too large.")
        ichor.image.Error.Damaged | ichor.image.Error.Unsupported => .Nothing("This file is damaged, or it is no PNG or JPEG.")
        std.sys.IoError { .. } => .Nothing("This file cannot be read.")
    }
}
```

`longest` is the longer side in pixels. Pass about what you show, because a larger picture only takes memory. **The default of 4,096 is meant for one photo and not for a grid.** With it, 30 photos of 12 megapixels take 1,950 MB of your state. Decoded at 400 pixels, they take 19 MB. Whatever is in the file, `decode` gives a picture or an error.

The view draws a frame of a fixed size, and in it a text or the photo. So nothing around the photo moves when it arrives:

```blood lab/guide_photo/main.blood
const FRAME: ichor.Style = ichor.Style { width: .Fill(1.0), height: .Fixed(240.0), align_x: .Center, align_y: .Center }
```

```blood lab/guide_photo/main.blood
ui.column(FRAME) { ui =>
    match me.photo {
        .Ready(.Photo(p)) => ui.image(p, "Holiday photo", width: .Fill(1.0), height: .Fill(1.0))
        .Ready(.Nothing(why)) => ui.text(why)
        .Waiting(_) => ui.text("Loading")
        .Idle => ui.text("Drop a photo here")
    }
}
```

The whole photo shows, as large as it fits. `fit: .Cover` fills the frame instead and cuts off what sticks out, and `radius: 8.0` rounds the corners. A screen reader says the name. Leave it empty for a picture that only decorates.

Know three things about photos:

- **Ichor draws in sRGB.** `decode` converts a file whose color profile says something else, such as Display P3, which many phones and Macs use. The strongest reds and greens of such a photo lose some of their color, because sRGB cannot show them.
- **A photo takes memory in your state and on the GPU.** In the state it is a little more than 5 bytes for each pixel, or 10 MB at 1,600 by 1,200, because a picture holds smaller copies of itself. The GPU gets the copy that fits the size on the screen, so a small one costs little there. Photos that leave the screen may stay on the GPU for a while. All of those together take at most 64 MB.
- **Decoding a large photo takes up to 480 MB**, and each worker decodes one at a time. So start two workers for photos and not eight.

### Take a photo that the user drops

`ui.on_drop` takes files that the user drags from Finder and drops on the container around the call. Here that is the whole window, and `open` asks for the photo as before:

```blood lab/guide_photo/main.blood
ui.on_drop() { d => me.open(d.paths[0]) }?
```

While the user holds files over the container, it has an outline in the `ring` color of its style. Of several containers inside each other, the innermost one with an `ui.on_drop` gets the files, and nothing behind a modal or a menu does. To take none for a while, leave the call out.

**Anything can be dropped: a folder, or a file of another kind.** `load` answers with a text then, and the window shows it. A keyboard cannot drop, so offer `ui.open_files` for the same, as in [section 14](#14-fill-the-menu-bar-and-ask-for-a-file).

A test drops on whatever lies in the container, and fails if nothing there takes files:

```blood lab/guide_photo/main.blood
s.drop_files(.Text, "On the beach", ["/photos"])
s.finish("load /photos", .Failed("This file cannot be read."))
```

`prove` and `explore` drop what you pass in `files` on every such place.

### Open a photo from Finder

A double click in Finder, "Open With", a drop on the icon of the app and `open -a Photo beach.jpg` all come to `ui.on_open_files`, whether the app is running or starts because of it:

```blood lab/guide_photo/main.blood
ui.on_open_files() { paths => me.open(paths[0]) }?
```

**No file is lost.** The files wait while the view has no such call, for example before the user has signed in, and while a modal or a file dialog is open. So the block never runs in the middle of "Save changes?". When several files came meanwhile, they arrive together.

This app shows one photo, so it takes the first path. An app with tabs opens each one, and goes to the tab that is there if the file is open already.

**In an app with several windows, the one that the user used last gets the files**, among those that can take them now. It comes to the front. If your block opens a new window for the files, that one is in front instead.

A test opens files the same way, and `prove` and `explore` open what you pass in `files`:

```blood lab/guide_photo/main.blood
s.open_files(["beach.jpg"])
```

macOS offers the app only for files that its `bundle.json` names, as in [section 20](#say-which-files-the-app-opens). The user can still open any file or folder with it, so expect some that the app cannot read.

### Photos in a list

A clone of a picture copies its pixels, which takes about 3 ms for each million of them. In a list, `land` should therefore look for the row whose `Fetch` says `awaits(ticket)`, and only then move the answer there.

## 13. Ask before unsaved work is lost

The books are gone when the window closes, because nothing saves them. An app that saves can ask first. This one is a small note with a button that saves its text. `leaving` is an `ichor.Leaving` in the state, and starts as `.No`:

```blood lab/guide/unsaved.blood
ui.before_close(mut me.leaving, me.text != me.saved, me.text, .Idle)
if me.leaving is .Asks { ask(mut ui, mut me)? }
```

`ui.before_close` says whether there is unsaved work, what it is, and whether a job is saving. This note is saved at once, so no job ever is: `.Idle`. When somebody wants the window closed, Ichor sets `leaving` to `.Asks`, and the view shows its question:

```blood lab/guide/unsaved.blood
fn ask(mut ui: ichor.Ui, mut me: Note) fails { ichor.Done } {
    ui.modal("Save changes?") { ui =>
        ui.on_dismiss() { me.leaving = .No }?
        ui.text("Your changes are lost if you don't save them.")
        ui.row(gap: 8.0) { ui =>
            ui.default_button("Save") { me.save() }?
            ui.button("Don't Save") { me.leaving = .Yes }?
            ui.button("Cancel") { me.leaving = .No }?
        }
    }
}
```

**"Save" only saves.** The window closes by itself once nothing is unsaved. If a job does the saving, the question stays open until the answer lands, and after an error the user can choose again.

**Enter saves, because "Save" is an `ui.default_button`.** It has the color `ichor.ACCENT`, and Enter presses it from anywhere in the question. After Tab has gone to "Don't Save", that one has an outline and gets Enter itself. The Enter that opened a question never answers it. Make the button a default that most people want, and never one like "Delete", which cannot be undone.

A window can have a default button too, such as "Sign in" below two fields. An editor, a table, and an `ui.on_key` around the focus get Enter before it. Without a default button, Enter in a modal presses nothing until Tab goes to a button.

**An app that saves in a job has to say what the job is doing**, or it loses work: closing the window stops the jobs, also a save that still waits for its worker. The last argument is therefore an `ichor.Saving`. While it is `.Running`, the window does not close, also not after "Don't Save" or when nothing is unsaved. It closes when the answer lands. If something is unsaved then, because the save has `.Failed` or the user undid a change meanwhile, Ichor asks first. Section 14 shows this.

**"Don't Save" gives up what the third argument says, and nothing else.** A job can still add a line while a second document is asked about. The text is then another one, and Ichor asks about it again. So pass everything that would be lost, as a tuple if it is more than one thing. For an `ichor.edit.Document` pass `me.doc.stamp()`, because the caret counts in its hash. A document in a `Vec` needs a name first, or the compiler refuses the call: `let text = me.docs[i].text`.

The close button, Cmd-W, Cmd-Q and a logout all ask this way. With several windows, quitting asks one after the other. After one "Cancel" all of them stay open, and none has lost its text. Without unsaved work, and without a job that saves, the window closes at once.

A test closes the window like this:

```blood lab/guide/unsaved.blood
s.close()
s.click(.Button, "Cancel")
assert !s.closed()
```

```blood lab/guide/unsaved.blood
s.close()
s.press("Enter")
assert s.closed() && s.state().app.saved == "Milk"
```

## 14. Fill the menu bar and ask for a file

The note in [`lab/guide_files`](../lab/guide_files) is kept in a file that the user chooses. `blood run guide.files.main` opens it, on Linux and Windows without a menu bar. What the menu bar can ask for is an enum, `ui.menu_bar` says where each entry stands, and `ui.on_action` says what it does:

```blood lab/guide_files/main.blood
@derive(Copy, ichor.Action)
enum Act { Save, SaveAs }
```

```blood lab/guide_files/main.blood
ui.menu_bar() { bar =>
    bar.menu("File") { bar =>
        bar.entry("Save", Act.Save)
        bar.entry("Save As…", Act.SaveAs)
    }
    bar.edit()
}
```

```blood lab/guide_files/main.blood
if me.text != me.saved { ui.on_action(Act.Save) { me.save() }? }
ui.on_action(Act.SaveAs) { me.naming = true }?
```

**An entry is disabled while nothing takes its action.** So "Save" is gray until there is something to save. Put these handlers next to the outermost container, as here. One inside a container hears its action only while the focus is in there too.

`bar.edit()` adds the usual Edit menu, which works in every text field. An app without `ui.menu_bar` has that menu anyway. macOS puts a menu with the name of the app in front, with "Hide" and "Quit".

**The last menu is Window, and every app has it.** Cmd-W closes the window as its close button does, so `ui.before_close` asks there too. Cmd-M puts the window in the Dock. While a modal is open, Cmd-W does nothing. Ctrl-Cmd-F and Globe-F switch full screen. macOS takes these two before `ui.on_key` hears them, unless an entry of your own menus shows the key.

An app that needs one of these keys binds it, for example Cmd-W to close a tab. The key is then the app's, also while there is no tab to close, and the user closes the window by its button or from the Window menu. Give the action an entry in the menu bar as well. Otherwise "Close" still shows Cmd-W next to it.

A key is tied to the action, and the menu shows it next to the entry. `main` passes this function as `start` in its `Setup`:

```blood lab/guide_files/main.blood
/// Ties keys to the actions, with Cmd on a Mac and Ctrl elsewhere.
fn keys(mut ui: ichor.Ui) {
    let main = ichor.event.Mods { meta: ui.mac_keys, ctrl: !ui.mac_keys }
    ui.bind([ichor.input.Stroke { key: .Char('s'), mods: main }], Act.Save)
    ui.bind([ichor.input.Stroke { key: .Char('s'), mods: ichor.event.Mods { shift: true, ..main } }], Act.SaveAs)
}
```

A key without a character goes by its name, such as `.Name(.Backspace)`. A key that counts only in one part of the window needs a tag: declare `const LIST: ichor.input.Tag = ichor.input.Tag { id: 1 }`, call `ui.tag(LIST)` in that container, and pass `.Some(LIST)` to `ui.bind` as the third argument, without a label. The key then works while the focus is in there.

The system's dialog is open for as long as the view calls `ui.save_file`:

```blood lab/guide_files/main.blood
if me.naming {
    ui.save_file(me.path ?? "Note.txt", types: ["txt", "md"]) { path =>
        me.naming = false
        if path is .Some(p) { me.write(p) }
    }?
}
```

The path is `.None` when the user cancels. **Set `me.naming = false` in both cases**, or the dialog opens again at once. A test tells you when you forget it.

**With `types`, a name without one of these endings gets one**, and only then does macOS ask whether to replace a file. "shopping" becomes "shopping.txt", and "shopping.md" stays. The dialog can show the name without its ending, but the path always has one. The ending of the name that you suggest goes first, and otherwise the first of the list. On a Mac the user can also type an ending that means the same type, such as "jpeg" for "jpg", and keeps it.

`ui.open_files` is the dialog for opening, and gives a list of paths, which is empty when the user cancels. The photo of section 12 uses it:

```blood lab/guide_photo/main.blood
if me.choosing {
    ui.open_files(types: ["png", "jpg", "jpeg"]) { paths =>
        me.choosing = false
        if !paths.is_empty() { me.open(paths[0]) }
    }?
}
```

**Here `types` makes all other files gray**, in capitals or not, and a link counts as the file that it leads to. On Linux the dialog leaves them out, goes by the name of the link, and opens again when the user types the path of one. Name the same endings as in [`bundle.json`](#say-which-files-the-app-opens), without a dot. An ending says nothing about what is in the file, so `load` still has to answer for a damaged one.

The dialog only chooses. A job writes the file, as in section 11, and answers with what it wrote:

```blood lab/guide_files/main.blood
match answer {
    // The user can have written more since, so this is what was written, and not `me.text`.
    .Ok(done) => { me.path = .Some(done.path.clone()); me.saved = done.text.clone(); me.problem = "" }
    .Err(why) => { me.problem = why.clone() }
}
```

**Not every way to write a file leaves it as the user had it.** `std.sys.Fs.write_atomic` would take the right to run from a script, and put a file in the place of a link. So the worker does this:

```blood lab/guide_files/main.blood
/// Puts a text into a file. Whatever goes wrong, the file has all of the old text or all of the new one.
fn replace(path: str, text: str) needs { std.sys.Fs } fails { std.sys.IoError } {
    // Behind a link, this is the file that it leads to.
    let file = std.sys.Fs.resolve(path)?
    let bytes = std.bytes.of_str(text)
    // `write` keeps the mode of a file, but makes a new one that only its owner can read.
    if std.sys.Fs.exists(file)? { std.sys.Fs.write(file, bytes)? } else { std.sys.Fs.write_durable(file, bytes, .Stable)? }
}
```

**This also changes a read-only file**, because `write` puts a new file in the place of the old one. An editor should ask first. For a text that the user edits in `ui.editor`, use [`ichor.file`](#save-several-files): it does all of this and asks.

**`main` starts one worker for this**, with `serve(1, ..)`. With two, the older of two quick saves could be written last, and the file would hold the older text.

`path` and `saved` change only here. After an error, "Save" therefore asks for a file again, and nobody takes the note for saved.

**The window must not close before the job is done.** The `Fetch` knows how far it is, and `ui.before_close` hears it from there:

```blood lab/guide_files/main.blood
/// What Ichor has to know before the window closes.
fn Note.save_state(me: Note) -> ichor.Saving {
    match me.saving { .Waiting(_) => .Running, .Ready(.Err(_)) => .Failed, _ => .Idle }
}
```

```blood lab/guide_files/main.blood
ui.before_close(mut me.leaving, me.text != me.saved, me.text, me.save_state())
```

So the first save below still gets into the file, and "Don't Save" gives up only the eggs. When the save fails, the question comes back:

```blood lab/guide_files/main.blood
s.type_text("Milk")
s.press("Main+s")
s.type_text(", eggs")
s.close()
s.click(.Button, "Don't Save")
s.gone(.Dialog, "Save changes?")
assert !s.closed()
s.finish("write /a.txt", .Failed("The disk is full."))
s.click(.Button, "Save", within: "Save changes?")
```

While the window waits, nothing tells the user why it is still there. So show a word such as "Saving" while `me.saving.waiting()`. The window waits for every job in front of the save too. Cancel one that nobody needs any more once `me.leaving` is `.Yes`.

On a Mac the dialog hangs from the top of the window. Until the user answers it, the window takes no clicks or keys, and the entries of the app are disabled. If the user logs out meanwhile, the question of section 13 appears under the dialog. They answer the dialog first and then see the question. If they chose a file, the window closes by itself once the note is written. On Linux the dialog is a window of its own, that of the desktop, and the window behind it takes no clicks or keys either.

A test chooses entries and answers the dialog:

```blood lab/guide_files/main.blood
s.type_text("Milk")
s.choose("Save")
s.pick(["/notes/shopping.txt"])
s.finish("write /notes/shopping.txt", .Failed("The disk is full."))
s.see(.Text, "The disk is full.")
```

`s.pick` fails for a file that the dialog shows in gray, and adds the ending to a name to save, as macOS does. `s.cancel_dialog()` cancels it, and `s.entry("Save").enabled` says whether an entry can be chosen. `prove` and `explore` use the menu bar too when you pass `menus: true`.

### List the files that were open last

`bar.recent_files()` is the submenu "Open Recent", and `ui.recent_file` puts a file into it. The photo of section 12 has both:

```blood lab/guide_photo/main.blood
ui.menu_bar() { bar =>
    bar.menu("File") { bar =>
        bar.entry("Open…", Act.Open)
        bar.recent_files()
    }
}
if me.photo is .Ready(.Photo(_)) { ui.recent_file(me.path) }
```

**Call `ui.recent_file` for as long as the file is open.** The build that names it for the first time puts it in front. Here that waits until the worker has decoded the photo, so a file that is no photo never gets into the list. An app with tabs calls it for each of them.

**The file that the user chooses comes to `ui.on_open_files`**, like one from Finder, so the app needs nothing else for it. While the view has no such call, or a modal or a dialog is in front, the files are gray.

macOS keeps the list, up to ten files, also while the app is not running. It follows a file that was renamed and leaves out one that is gone. "Clear Menu" empties it, and files that are still open stay out until they are opened again. The menu of the app in the Dock shows the same files.

**An app without a certificate starts with an empty list after each new version.** Building the same version again keeps it. In a small test program, a certificate kept the list across versions, also one that we had made ourselves. So sign the app as in [section 20](#sign-it-for-other-peoples-macs) if its users should keep theirs.

In a test the list starts empty and has the files that the app named:

```blood lab/guide_photo/main.blood
s.choose("beach.jpg", within: "Open Recent")
```

`prove` and `explore` choose from it too when you pass `menus: true`.

### Save several files

An `ichor.file.TextFile` is a document together with its file. It does what every app with files needs:

- It has only one save on its way. A text that the user saves meanwhile goes after that, so an older text never ends up over a newer one.
- It overwrites nothing that another program wrote, unless the user says so.
- The file keeps its mode, and a link stays a link. On a Mac it also keeps its Finder tags, its other attributes and the date when it was made.
- It knows what `ui.before_close` has to hear.

**A save on a Mac does lose some things.** An access control list never survives, because Blood 0.0.19 has no call that copies one. The Finder tags and other attributes are lost for a read-only file that the user saves anyway, and on a disk that cannot clone files. APFS can, and HFS+ cannot.

Add `Dep { name: "ichor.file" }` to your `package.blood`. [`lab/studio`](../lab/studio) is an editor with tabs, and each tab has one of these. A worker writes the file, and the app only says what to tell the user when the disk refuses:

```blood lab/studio/disk.blood
.Write(w) => .Wrote(w.run() catch { std.sys.IoError { .. } => .Err(.Failed("Could not save ${name_of(w.path)}.")) })
```

`Job.Write` holds an `ichor.file.Write`, and `Reply.Wrote` a `Result<ichor.file.Wrote, ichor.file.Problem>`. Saving asks for that job:

```blood lab/studio/studio.blood
me.tabs[i].file.save(mut me.asks, Job.Write, anyway: anyway)
```

The answer goes to each file until one says that it was meant. `land` also needs `Job.Write`, because the next save may start there:

```blood lab/studio/studio.blood
for i in 0..me.tabs.len() {
    if !me.tabs[i].file.land(mut me.asks, ticket, done, Job.Write) { continue }
```

Before the window closes, each file says whether something would be lost. `is_safe` is also true for a text that is on its way into the file:

```blood lab/studio/view.blood
let (unsaved, stamp, saving) = (!me.tabs[i].file.is_safe(), me.tabs[i].file.text.stamp(), me.tabs[i].file.saving())
ui.keyed(me.tabs[i].id) { ui => ui.before_close(mut me.tabs[i].leaving, unsaved, stamp, saving) }
```

**After you have read a file, say what it said.** `TextFile.new(path, document, ichor.file.name_text(text))` begins with that, and `file.take(text, ..)` takes in a text that you read later. Without a name there must be no such file yet, and a save stops at one that is there.

**`file.problem` says why a save did not go on.** The text is still in the document then, and counts as unsaved:

| Problem | What to offer |
|---|---|
| `.Locked`: the user may only read the file | "Save Anyway" |
| `.Changed`: the file says something else than when it was last read or written | "Save Anyway", and to read it again |
| `.Failed(why)`: the disk refused | To save again |

For "Save Anyway", call `save` with `anyway: true`. It goes over the problem that the user has read, and over no other. A file that is read-only and has changed asks about each of them once.

**Keep "Save Anyway" where it is when the notice changes.** A look at the disk can find a change while the user moves to the button. In the studio "Read Again" comes in to the left of it, because in the same place that click would replace the text.

**A tab can close while its save is on its way, but its `TextFile` has to stay.** The studio moves such a tab into a second `Vec`, `closed`, and calls `ui.before_close` for it with `.Running`. So the window waits, and when the save fails, the tab comes back with its text.

**To save a text under another name, make it a new file.** Wait until `saving` is not `.Running`, set `file.path`, `file.seen = 0` and `file.lost = true`, and save. `lost` says that the file has nothing of the text, so all of it counts as unsaved. If there is a file with that name already, the answer is `.Changed`.

### Notice what other programs write

A `git checkout` or a formatter can change a file while it is open in your app. [`outside.blood`](../lab/studio/outside.blood) has everything that `lab/studio` does about that. A worker looks at the open files when the window gets the keyboard, and then every second for as long as it has it:

```blood lab/studio/view.blood
ui.on_active() { active =>
    me.awake = active
    me.watch(0)
    if active {
        me.files.follow(mut me.asks)
        me.renew_names()
    } else { me.names_old = true }
}?
```

Each answer asks for the next look, so this needs no clock:

```blood lab/studio/outside.blood
if me.awake && !files.is_empty() { me.watching.ask(mut me.asks, .Check(files), after: after) }
```

```blood lab/studio/studio.blood
.Checked(news) => if me.watching.land(ticket, true) {
    for n in move news { me.take_news(move n) }
    me.watch(PAUSE)
}
```

**A look reads no file that nobody has touched.** The worker compares only the size, the times and the number of the file with those of the look before. When one of them differs, it reads the file and compares the text with what the tab last read or wrote. So a save of your own is no news, and neither is a formatter that changed nothing.

**A file counts only after it has rested.** Many programs write a file in several steps, or take it away and put a new one in its place. So the worker waits 0.3 seconds, reads, and drops the answer if anything has happened to the file since before the wait. The next look finds it again.

What follows depends on the tab:

- Without unsaved work it takes the new text over with `Document.replace`. The caret and the lines on the screen stay where they are, and one undo brings the old text back.
- With unsaved work nothing in it changes. The app says that the file has changed, and offers "Save Anyway" and "Read Again".
- When the file is gone or no text any more, the text stays and counts as unsaved. For a file that is no text, "Save Anyway" goes over what is there, and `Studio.save` notes `.Changed` for that. After a file is gone it does not, because another one in its place is news to the user. The text also stays when the file is suddenly empty, because `make > log` empties it long before it writes anything. Once there is text in it, the tab takes that over.

**The tree looks only when the window gets the keyboard.** `me.files.follow` has a worker read the folders that are open, and a closed one is read when it opens. This is one job for all of them, so a file that the user opens meanwhile does not wait behind a hundred others. A row keeps its key as long as its file is there, so what is open, chosen and in view stays. A folder that could not be read is left out of the answer and keeps its rows. When nothing has changed, nothing is drawn.

**The names in the palette wait until somebody needs them.** Finding them takes a walk through all folders. So the app only notes that the window was away, and `me.renew_names` reads them again when the palette opens the next time. Until the answer is here, the palette finds the old ones.

In a test, `s.wait(1_000)` lets the pause pass, `s.finish` answers the look, and `s.leave()` and `s.come_back()` take the keyboard away and give it back.

### Find things by name

An app with many files, books or commands can let the user type a few letters of the name instead of looking for it. `ui.finder` is that palette: a field, and below it what fits.

![A field with the letter e in it, and below it three books, the first one chosen](../lab/guide/finding.png)

The app keeps an `ichor.Finder` in its state, opens it with `me.find.start()`, and says what fits:

```blood lab/guide/finding.blood
me.find.search() { query, hits =>
    for i in 0..me.titles.len() { if fits(me.titles[i], query) { hits.push(i) } }
}
```

**`hits` are numbers, with the best one first.** Here they are places in `me.titles`. The block runs once for each query, and not each time the view does. When the titles change, call `me.find.forget()`, and it runs again. For letters that need not stand together, `lab/studio` ranks the names with Blood's package `fuzzy`.

The first block of `ui.finder` names one of them, for screen readers and tests, and no two should have the same name. The second one draws its row:

```blood lab/guide/finding.blood
ui.finder("Go to book", mut me.find, { i => me.titles[i] }) { ui, i, _ => ui.text(me.titles[i]) } catch { done => {
    if me.find.take() is .Some(i) { me.front = i }
    fail done
} }
```

`take` says what the user picked, with Enter or a click. The palette is closed by then. Up, Down, Page Up and Page Down move through the rows while the user types on. Escape and a click outside close it. It lies over the upper part of the container around the call, so call it in the outermost one.

The chosen row has `ichor.ACCENT` behind it, and its text is `ichor.ON_ACCENT`. The last argument of the second block says whether the row is chosen. Look at it before you give a text a color of its own: gray is hard to read on `ichor.ACCENT`.

A test opens it with a key and types:

```blood lab/guide/finding.blood
s.press("Main+p")
s.type_text("e")
assert s.find(.Item, "Dune").selected == .Some(true)
s.press("Down")
s.press("Enter")
s.see(.Text, "Reading Emma")
```

For `prove` and `explore` the palette needs the same line as a table: `app.targets = { me, calls => calls.list(mut me.find.show) }`.

**A search that takes long belongs into a job.** Then leave out `search`. `me.find.wants()` gives the query, once, whenever somebody has to look: ask for it after `start` and in the `catch` above. When the answer lands, hand it to `me.find.put(hits)`. Until then the old rows stay, and none of them looks chosen. The user keeps the row that they went to, by its name, also when the answer has other numbers. An Enter that came too early picks the best row of the answer, and `put` returns it.

`ui.shortcut` writes the key of an action as people do, "⌘P" on a Mac and "Ctrl+P" elsewhere. Show it beside a button or in the row of a command:

```blood lab/guide/finding.blood
ui.text(ui.shortcut(Act.Find), color: ichor.PLACEHOLDER)
```

## 15. Split the window into panes

[`lab/guide_panes`](../lab/guide_panes) shows the titles on the left, and what the chosen book is about on the right. `blood run guide.panes.main` opens it on a Mac. A pane is an ordinary container in a row or a column, and `ui.divider` between two of them is the line that the user drags:

```blood lab/guide_panes/main.blood
ui.row(width: .Fill(1.0), height: .Fill(1.0)) { ui =>
    ui.column(ichor.Style { width: .Fixed(me.side), min_width: 120.0, ..PANE }) { ui => titles(mut ui, mut me)? }
    ui.divider("Titles", mut me.side)?
    ui.column(ichor.Style { width: .Fill(1.0), min_width: 200.0, ..PANE }) { ui => about(mut ui, me) }
}
```

**The size of the pane is a number in your state**, here `side: f32`. The divider changes that number, and the pane is drawn with it. So you can save it, and a pane that you hide with an `if` comes back as wide as it was.

A drag stops at the `min_width` of each pane, and at the `max_width` of the one that it sizes. In a column those are `min_height` and `max_height`. Tab stops at a divider too, and then the arrow keys, Home and End move it. Its name is that of the pane that it sizes, and only screen readers and tests get to see it.

For a pane on the right or at the bottom, write `ui.divider("Terminal", mut me.terminal, after: true)?`. The divider then sizes the pane after it. Two panes that share their room draw with `.Fill(me.left)` and `.Fill(1.0 - me.left)`, and their divider takes `mut me.left`. Panes can hold other panes.

**Give the window a `min_size`.** When the window gets narrower, the pane with `.Fill` gives way first and then the others, down to their minimums. `me.side` stays as it is, and in a wider window the pane has that width again. Below the sum of the minimums the last pane is cut off:

```blood lab/guide_panes/main.blood
/// Both panes at their smallest, and the line between them.
const SMALLEST: ichor.Size = ichor.Size { w: 120.0 + 1.0 + 200.0, h: 200.0 }
```

```blood lab/guide_panes/main.blood
let options = ichor.platform.WindowOptions { title: "Books", size: ichor.Size { w: 520.0, h: 360.0 }, min_size: SMALLEST }
```

A test drags the divider by its name:

```blood lab/guide_panes/main.blood
s.drag(.Splitter, "Titles", 40, 0)
assert s.state().app.side == 200.0
```

## 16. Write text with links

`ui.text` draws all of its text alike. `ui.paragraph` puts pieces together that look different and wrap as one text:

```blood lab/guide/reading.blood
fn help(mut ui: ichor.Ui, mut me: Library) fails { ichor.Done } {
    ui.paragraph(width: .Fill(1.0)) { ui =>
        ui.span("Press ")
        ui.span("Enter", KEY)
        ui.span(" to add a book. You have read ")
        ui.span("${me.read} of ${me.all}", weight: 700)
        ui.span(". What to read next is in ")
        ui.link("our tips") { me.page = .Tips }?
        ui.span(".")
    }
}
```

The spaces are part of the text, so write them into the pieces. Of a style, a span uses the font, `text_size`, `weight`, `color`, `fill` and `radius`. The rest belongs to the paragraph:

```blood lab/guide/reading.blood
const KEY: ichor.Style = ichor.Style { font: .Mono, text_size: 13.0, fill: ichor.CONTROL, radius: 4.0 }
```

`weight: 700` needs a bold font. Without one, the text looks the same as before.

**What a link does is up to you.** Its handler changes the state, like that of a button. Ichor has no call yet that opens a web address in a browser. The user reaches a link with Tab and follows it with Enter or Space, and the pointer becomes a hand over it. Outside a paragraph, `ui.link` is a text of its own:

```blood lab/guide/reading.blood
ui.link("Back") { me.page = .Shelf }?
```

Links look like `ichor.LINK`. As with buttons, a style of your own replaces all of that, so write `style: ichor.Style { weight: 700, ..ichor.LINK }` to change one thing.

A test finds a paragraph by the whole of its text, and a link by its own:

```blood lab/guide/reading.blood
s.see(.Text, "Press Enter to add a book. You have read 1 of 2. What to read next is in our tips.")
s.click(.Link, "our tips")
```

**A paragraph takes only spans and links.** This compiles, and stops the program as soon as the view runs:

```blood lab/guide/reading.blood
ui.paragraph() { ui =>
    ui.span("You are done? ")
    ui.button("Mark as read") { me.read += 1 }?
}
```

```text lab/guide/reading.blood
requires_violation in ichor:ichor.paragraph_has_only_spans_and_links
```

The lines below that message name the view. Put the button next to the paragraph, or make it a link.

**Users can select and copy text once you allow it.** By itself, only the text in fields and editors can be selected. For the rest, call this in the container:

```blood lab/guide/reading.blood
ui.selectable()
```

A drag then selects across all texts, paragraphs and links in that container. Two quick clicks select a word, and three a whole text. Ctrl+C copies and Ctrl+A selects everything in the container, or Cmd+C and Cmd+A on a Mac. A link still takes a click, as long as the pointer moves by less than 4 points. Not selected are the names of buttons, and what is in fields, tables, trees and lists whose rows can be chosen.

**A `ui.list` in the container joins in**, as for a chat or a log. The selection goes on over rows that are out of view, and Ctrl+C copies all of them. Your view runs a few more times for that, to read their texts. If you remove the row where the selection ends, it ends at the next row that is left. A list with `follow` stays where it is while the user holds the button down on its text.

A menu can offer the same. `ui.action_entry` needs no handler, and so no `?`:

```blood lab/guide/reading.blood
ui.menu("Text") { ui =>
    ui.action_entry("Copy", ichor.Edit.Copy)
    ui.action_entry("Select all", ichor.Edit.SelectAll)
}
```

An action entry works on what had the keyboard before the menu opened. Here that is the text, and it can be a field or an editor as well. "Copy" is disabled while nothing is selected. Put a menu like this into the container with the text. A press on a button outside takes the keyboard there, and then nothing is selected any more.

A test looks at the clipboard in the state:

```blood lab/guide/reading.blood
s.click(.Button, "Copy")
assert s.state().clipboard == .Some("Read what you like.\nBack")
```

## 17. Show files as a tree

A tree is a table whose rows can be in one another. [`lab/guide_tree`](../lab/guide_tree) shows the files in a folder, and `blood run guide.tree.main` opens it on a Mac. A worker reads each folder when the user opens it, as in [section 11](#11-work-in-the-background).

The state holds all files in one `Vec` that only grows. So the place of a file in there never changes, and the program uses it as the key. A folder has the keys of what is in it:

```blood lab/guide_tree/main.blood
struct File {
    name: str
    path: str
    folder: bool
    inside: Vec<u64> = []
    /// Reading the folder. The answer is what went wrong, if anything did.
    reading: ichor.work.Fetch<Option<str>> = .Idle
}
```

**Beside the files the app keeps an `ichor.Outline`.** It knows which folders are open, which rows show and which are chosen. What is in a folder it asks the app, one folder at a time:

```blood lab/guide_tree/main.blood
/// What the folder with this key holds, or for `None` what is at the top.
fn inside(all: Vec<File>, folder: Option<u64>, mut out: Vec<ichor.Child>) {
    for k in all[folder ?? 0].inside { out.push(ichor.Child { key: k, branch: all[k].folder }) }
}
```

The view is that of a table, with `ui.tree` around it and `ui.branch` in each row. `ui.branch` moves the name to its level and draws the triangle of a folder:

```blood lab/guide_tree/main.blood
ui.tree("Files") { ui =>
    ui.on_pick(one: true) { p => me.pick(p) }?
    ui.on_letters() { word => me.tree.find(word) { key => me.all[key].name } }?
    ui.list(mut me, me.tree.len(), { me, i => me.tree.row(i).key }, show: me.tree.chosen.show) { ui, me, i =>
        file(mut ui, me, me.tree.row(i))
    }
}
```

```blood lab/guide_tree/main.blood
fn file(mut ui: ichor.Ui, me: Files, row: ichor.OutlineRow) {
    let on = me.tree.chosen.has(row.key)
    ui.row(if on { CHOSEN } else { LINE }) { ui =>
        ui.role(.Row, me.all[row.key].name, selected: .Some(on))
        ui.branch(row)
        ui.text(me.all[row.key].name)
        match me.all[row.key].reading {
            .Waiting(_) => ui.text("Reading", color: ichor.PLACEHOLDER)
            .Ready(.Some(why)) => ui.text(why, color: ichor.PLACEHOLDER)
            _ => {}
        }
    }
}
```

Opening and closing are picks too. They come from the triangle and from the arrow keys. Right opens the current folder, or goes to the first file in it. Left closes it, or goes to the folder around the current file. `Outline.pick` does all that, and asks for the files in a folder when it opens. This is the moment to have it read:

```blood lab/guide_tree/main.blood
fn Files.pick(mut me: Files, p: ichor.Pick) {
    me.wanted = .None
    me.tree.pick(p) { folder, out =>
        read(mut me.all, mut me.asks, folder ?? 0)
        inside(me.all, folder, mut out)
    }
}
```

```blood lab/guide_tree/main.blood
/// Asks for what is in a folder, unless that is known or a worker is at it.
fn read(mut all: Vec<File>, mut asks: ichor.work.Asks<Read>, k: u64) {
    if all[k].reading is .Waiting(_) | .Ready(.None) { return }
    all[k].reading.ask(mut asks, Read { path: all[k].path.clone() })
}
```

**A folder opens at once, and says "Reading" until its files are there.** When the answer lands, `fill` lists the rows again. Call it whenever a folder holds something else than before, for example after your app has added a file:

```blood lab/guide_tree/main.blood
fn land(mut me: Files, mut _kept: ichor.state.Locals, ticket: ichor.state.Ticket, move answer: Result<Vec<Found>, str>) {
    let problem: Option<str> = if answer is .Err(why) { .Some(why.clone()) } else { .None }
    for k in 0..me.all.len() {
        if !me.all[k].reading.land(ticket, problem.clone()) { continue }
        if answer is .Ok(found) { for f in found { me.add(k, f) } }
        me.tree.fill() { folder, out => inside(me.all, folder, mut out) }
        return me.seek()
    }
}
```

**The user can close a folder before it was read, and you need no code for that.** The answer still lands at the folder. `fill` lists no rows for it, because it is closed. When it opens again, its files show at once:

```blood lab/guide_tree/main.blood
s.press("Right")
s.press("Left")
s.finish("read home/books", .Done("dune.txt emma.txt"))
s.gone(.Row, "dune.txt")
s.press("Right")
s.see(.Row, "dune.txt")
```

If a folder could not be read, its row says why. Opening it once more reads it again.

A folder that closes lets go of the chosen files in it, so nobody deletes a file that does not show. If the current file was one of them, the folder is chosen in its place. What is chosen elsewhere stays.

### Go to a file

The program has a field for a path. Enter in it calls `seek`, which chooses that file, scrolls to it and opens the folders around it:

```blood lab/guide_tree/main.blood
/// Goes on to the path that is wanted, as far as its folders have been read.
fn Files.seek(mut me: Files) {
    let path = me.wanted.clone() ?? return
    let there = me.tree.show({ key => way(me.all[key].path, path) }) { folder, out =>
        read(mut me.all, mut me.asks, folder ?? 0)
        inside(me.all, folder, mut out)
    }
    if there || !me.all.any({ f => f.reading.waiting() }) { me.wanted = .None }
}

/// What a row with the path `at` is to the one with the path `to`.
fn way(at: str, to: str) -> ichor.Where { if at == to { .Here } else if to.starts_with("$at/") { .Inside } else { .Elsewhere } }
```

The tree knows only the rows in open folders. So `show` asks about those from the top down, and goes into the one that says `.Inside`. The second block is the one that `pick` has.

**`show` returns whether it came to the file.** If it did not, a worker may still be reading a folder on the way, and nothing is chosen yet. So keep the path, and call `show` again when a folder has landed, as `land` does above. Once no folder is on its way any more, there is no such file.

**Give the path up when the user picks something else,** as `pick` does. Otherwise a folder that lands late would take them away from there. The focus stays where it is, here in the field.

To know which row the keys go on from, ask `me.tree.current()`. It is `None` when that row is gone from the data.

### Keys, long names and columns

Each key may show only once in the tree. If the same file can be in two folders, give it a key for each place, as this program does. If a folder still has itself in it, with the same key, its row shows in there with a triangle, and pressing that does nothing. So a mistake in the data, or a link that leads back up, does not open folders without end. Both rows are chosen together, because the tree takes them for one.

A row that is wider than the tree makes it scroll sideways. For a long name that ends in "…" instead, write `ui.text(name, max_lines: 1, width: .Fill(1.0), min_width: 1.0)`.

With `ui.heads` a tree has columns, as in [section 9](#9-show-a-table). `ui.branch` and the name then go into a `ui.cell_box` for the first one. For `prove` the tree needs the same line as a table. An app with jobs has one more `app` in it:

```blood lab/guide_tree/main.blood
app.app.targets = { me, calls => calls.list(mut me.tree.chosen.show) }
```

## 18. Let a test look for trouble

The whole app can add books without end, so no test can visit every screen. `explore` visits as many as you allow, then goes on at random:

```blood lab/guide/books.blood
test "whatever the user does, no rule breaks" {
    let app = ichor.testing.job_app(ichor.view, job_name, answer)
    let _ = ichor.testing.explore(app, app.start(sample()), ichor.testing.basics(), states: 1_000, walks: 20)
}
```

It also answers jobs late, or with an error. You can add rules of your own for what must always be true on the screen. **A rule sees only the screen**, and neither your state nor that the window has closed. So it cannot find lost work. For that, write a test that takes random steps from `s.now().choices(..)` and looks at `s.state()` and `s.closed()` after each. [How an Ichor app is tested](../research/11-verification.md) shows how.

## 19. Ask the window why it looks as it does

The inspector shows what is behind anything in the running window. Press Cmd-Alt-I, or Ctrl-Shift-I on Linux, point at something and click:

![The books beside the inspector, which shows the title that was clicked](../lab/guide/inspect.png)

From top to bottom, the sheet shows:

- the line of your code that made it, and the containers around it, which you can click too
- its box and padding, its style, and for colors and fonts the container they come from
- the words of a text that look different from the rest of it
- its role, name and key, and what it takes, such as clicks or keys
- what the last frame cost, without the work of the GPU

**Until you click, the app hears nothing of the pointer**, so a menu stays open while you look into it. After the click the app works as usual beside the sheet. "Pick" starts again, and "Close" or Cmd-Alt-I twice closes the sheet. It never shows a password or how long one is.

**An app that you ship does not contain the inspector**, because the inspector comes with a `main` of its own. Move what `main` does into a function that both can call:

```blood lab/guide/books.blood
pub fn main() needs { std.sys.Fs, std.sys.Process } fails { std.sys.IoError, ichor.platform.Refused, ichor.text.FontError } {
    provide { std.tasks.PoolTasks, ichor.desktop.Native } { start()? }
}

/// Opens the window. `lab.guide_inspect` calls it too.
pub fn start() needs { std.sys.Fs, std.sys.Process, std.tasks.Tasks, ichor.desktop.Native } fails { std.sys.IoError, ichor.platform.Refused, ichor.text.FontError } {
```

The other `main` provides `ichor.inspect.Native`, and that is the only difference:

```blood lab/guide_inspect/main.blood
pub fn main() needs { std.sys.Fs, std.sys.Process } fails { std.sys.IoError, ichor.platform.Refused, ichor.text.FontError } {
    provide { std.tasks.PoolTasks, ichor.inspect.Native } { guide.books.start()? }
}
```

It is in a small package that depends on the app. Add its folder to `members` in `workspace.blood`:

```blood lab/guide_inspect/package.blood
Package {
    name: "lab.guide_inspect"
    entry: "guide.inspect.main"
    deps: [Dep { name: "lab.guide", allow_ffi: true }, Dep { name: "ichor.inspect", allow_ffi: true }]
    // Blood asks for this before `main` may provide the Mac, and for `allow_ffi` to link it.
    ffi: Ffi {}
}
```

`blood run guide.inspect.main` opens the finished app of this guide with the inspector. The app's own package has to name its `entry`, as in section 1, or Blood does not build this one.

## 20. Build it for others

While you work, `blood run` is right. For the app that you give to others, let the compiler look at the whole program at once:

```sh
blood build --release --lto full guide.books.main -o books
```

On a Mac, `--lto full` made the CPU part of a picture 7% to 17% faster in [eight test screens](../research/12-performance.md), and the finished app of this guide a little smaller. From an empty cache its build took 9 seconds instead of 4.

### Make a .app

A `.app` opens with a double click and has a name and an icon in the Dock. Describe it in a `bundle.json`. The finished app of this guide has this one:

```json lab/guide/bundle.json
{
  "name": "Books",
  "id": "com.example.books",
  "version": "1.0",
  "entry": "guide.books.main",
  "icon": "lab/guide/icon.png",
  "files": ["pkg/text/fonts/Inter-Regular.ttf", "pkg/text/fonts/Inter-LICENSE.txt"]
}
```

`id` tells the system which app this is, so keep it the same in later versions. `icon` is a square PNG, best with 1024 pixels on each side. All paths start at the root of your repository. Then name the folder with the `bundle.json`, on a Mac:

```sh
blood run ichor.bundle.main -- lab/guide    # makes Books.app in this folder
```

It builds the program with the flags above. Run it again for a new version: the `Books.app` that is there stays whole until the new one is ready.

**A `.app` does not run in your repository, so a plain path finds nothing there.** List each file that the program reads in `files`, and ask `ichor.app.resource` where it is. In the app it is inside the `.app`, and with `blood run` it is the path as you wrote it:

```blood lab/guide/books.blood
let font = ichor.app.resource("pkg/text/fonts/Inter-Regular.ttf")?
let setup = ichor.app.Setup { fonts: [ichor.app.FontFile { data: std.sys.Fs.read(font)? }] }
```

If the app closes as soon as it opens, run `Books.app/Contents/MacOS/Books` in a terminal and read why. It names a file that is missing.

If you ship Inter or JetBrains Mono, list their license files too. Both licenses ask that they come along with the font.

The app is for Macs with Apple silicon and macOS 15 or newer. We have tried it on macOS 15.8, 26.7 and 27.3.

### Pack it for Linux

The same command on Linux makes an archive from the same `bundle.json`:

```sh
blood run ichor.bundle.main -- lab/guide    # makes books-1.0-linux-x86_64.tar.gz in this folder
```

The last word of `id` names the folder in it and the program, here `books`. Whoever gets the archive unpacks it where the app should stay, and starts it or puts it into the menu of the desktop:

```sh
tar xf books-1.0-linux-x86_64.tar.gz
books/books
books/install.sh             # books/install.sh --remove takes it out of the menu again
```

`install.sh` needs no administrator. It writes one file, `~/.local/share/applications/com.example.books.desktop`, which names the app where it lies, so run it again after you move the folder. A new version goes over the old folder and keeps its place in the menu. `ichor.app.resource` finds the files of the app in `resources` beside the program.

**The archive does not hold the system's own libraries.** The app needs glibc 2.34 or newer, `libX11`, `libXcursor`, `libXrandr`, `libxkbcommon`, the Vulkan loader `libvulkan`, and a Vulkan driver, for which most systems have Mesa. A new desktop of Ubuntu, Debian or Fedora comes with all of them. `install.sh` says which libraries are missing. On a small system, install them yourself:

| System | Command |
|---|---|
| Debian, Ubuntu | `sudo apt install libx11-6 libxcursor1 libxrandr2 libxkbcommon0 libvulkan1 mesa-vulkan-drivers` |
| Fedora | `sudo dnf install libX11 libXcursor libXrandr libxkbcommon vulkan-loader mesa-vulkan-drivers` |

We built the app of this guide on Debian 13 and started it from its menu entry on Ubuntu 22.04, Debian 12 and Fedora 45, in containers that share an X server and draw without a graphics card. It runs on the kind of processor that you build on. Systems with another C library, such as Alpine, cannot start it. The menu does not offer the app for files yet, so `opens` below is for macOS only.

### Say which files the app opens

The [photo of section 12](#open-a-photo-from-finder) opens files from Finder. Its `bundle.json` says which ones:

```json lab/guide_photo/bundle.json
"opens": { "files": ["png", "jpg", "jpeg"] }
```

| Field | What it names | What macOS does |
|---|---|---|
| `files` | Endings of files that other apps open too | Offers the app under "Open With", and lets files of these types be dropped on its icon. A double click still opens the app that it opened before |
| `own` | Endings of files that only your app makes | Opens them with your app on a double click, and calls them "Photo Document" |
| `folders` | `true` if the app opens folders | Offers the app for folders |

macOS notices a new app when it first shows up in Finder. While you work on it, open a file with `open -a ./Photo.app beach.jpg`.

### What people see who download it

**macOS does not open a downloaded copy with a double click.** It says that Apple could not verify that the app is free of malware, and offers to move it to the Trash. Whoever trusts you gets around that once:

1. Close the message with Done.
2. Open System Settings, then Privacy & Security, and press Open Anyway next to the name of the app.
3. Press Open Anyway again, and enter the password of an administrator.

The app that you built yourself opens on your Mac without any of this.

### Sign it for other people's Macs

**Nobody has tried this with a real certificate yet.** Below is what we know and what we don't.

macOS leaves the message out if you signed the app and Apple checked it. For that you need a membership in the Apple Developer Program, which costs money, and two things in your keychain:

1. A "Developer ID Application" certificate. Xcode makes one in its settings, under your account.
2. A profile for `notarytool`, which keeps your Apple account under a name that you choose. `xcrun notarytool store-credentials` asks for what it needs.

Then name the profile when you make the app:

```sh
blood run ichor.bundle.main -- lab/guide --notarize my-profile
```

The command signs the app, sends it to Apple, waits for the answer and puts it into the app. If a step fails, it says which one, and the `Books.app` from before stays. If you have several certificates, add `--certificate` and the SHA-1 of one, which `security find-identity -v -p codesigning` shows. The command prints neither your profile nor your certificate, and nothing that a tool says which was told one of them.

These steps contact Apple. Without `--notarize`, none of them runs:

| Step | What Apple gets |
|---|---|
| `codesign --timestamp` | A hash of the signature. Apple sends back the time |
| `notarytool submit` | The whole app in a zip, and the account of your profile |
| `notarytool log`, only if Apple refuses the app | The number of the upload, and the account |
| `stapler staple` | A hash of the app. Apple sends back its answer about it |

The command also lists your certificates with `security find-identity -v`, which leaves out those that are not valid. We do not know whether macOS asks Apple for that.

Pack the finished app for a download with `ditto -c -k --keepParent Books.app Books.zip`.

Our tests replace Apple's tools. They show the order of the steps and what happens when one fails. On a Mac we signed the app of this guide without a certificate, but with the hardened runtime that Apple asks for. It opened, drew and took text, also Japanese, and needed no entitlement.

**Only a real certificate can show the rest:** that Apple accepts the app, that `notarytool` answers in the form that the command reads, that `stapler` finds the answer, and that a downloaded copy then opens with a double click. The command cannot give an app entitlements, which one that uses the camera or the microphone needs.

## Mistakes that the compiler does not catch

These compile. For the first six, a test tells you: `show`, `prove` and `explore` look for them after every step. The code is in [`mistakes.blood`](../lab/guide/mistakes.blood).

### Work after a handler

```blood lab/guide/mistakes.blood
let clicked = false
ui.button("Add") { clicked = true }?
// A click never gets here.
if clicked { me.titles.push("Untitled") }
```

The handler ends the run, so the last line does nothing. Put the whole change into the handler. A test says:

```text lab/guide/mistakes.blood
would have changed the state, but a handler ends the pass: move it into the handler
```

**No test notices when the handler does half of the work** and only the other half comes after it. The same goes for code after `ui.field`: typing ends the run there. If something follows from the text, such as search results, compute it above the field, where the next run gets to it.

### A view that changes the state while it draws

```blood lab/guide/mistakes.blood
me.drawn += 1
ui.text("Drawn ${me.drawn} times")
```

Ichor decides when to run a view, so this number means nothing. Change the state in handlers. A view may put a value right that would come out the same each time, such as an index that has become too large.

### Two rows with the same key

```blood lab/guide/mistakes.blood
for title in me.titles { ui.keyed(title) { ui => ui.text(title) } }
```

With two books called "Dune", the focus and the local values of one row can end up in the other. A test says:

```text lab/guide/mistakes.blood
rows have keys of their own: two rows of one loop have the key Dune
```

### A key that says where a row is

```blood lab/guide/mistakes.blood
ui.list(mut me, me.titles.len(), { _, i => i }) { ui, me, i => row(mut ui, mut me, i)? }
```

The keys differ, but when the first book is removed, the second takes over its key. If a menu was open in the first row, it is now open in the second. A test says:

```text lab/guide/mistakes.blood
because it stayed in its place when they moved: give each row, or each call of a helper, a key that goes with it, such as an id
```

A test knows rows by their texts, so it says nothing where two of them read the same.

### A component twice in one container

```blood lab/guide/mistakes.blood
if !me.titles.is_empty() { folder(mut ui, "New")? }
folder(mut ui, "Old")?
```

Both calls run the same lines, so Ichor tells what they draw apart only by its order. When the first folder goes away, the second takes its place: if "New" was open, "Old" is open now. With fields in them, the focus and the next letter go to the wrong one. A test says the same as about the key above. Give each call a key:

```blood lab/guide/mistakes.blood
if !me.titles.is_empty() { ui.keyed("new") { ui => folder(mut ui, "New")? } }
ui.keyed("old") { ui => folder(mut ui, "Old")? }
```

### A color without a value

```blood lab/guide/mistakes.blood
ui.theme(.None, light: ichor.LIGHT.with(PANEL, ichor.Color.hex(0xffffff)))
```

`PANEL` is `ichor.Color.own(0)`, and only the light look says what that is. In a dark window it is bright magenta. A test says so in either look:

```text lab/guide/mistakes.blood
every color has a value: ichor.Color.own(0) has no value in a dark window
```

### Text that nobody can read

```blood lab/guide/mistakes.blood
ui.button("Add", style: ichor.Style { fill: BLUE, ..ichor.BUTTON }) { me.titles.push("Untitled") }?
```

`BLUE` is a fixed color, but the text comes from `ichor.BUTTON`. In a light window it is nearly black, and too dark for this blue. **Whoever sets a `fill` should set the `color` too.** The blue of Ichor has a color that goes with it:

```blood lab/guide/mistakes.blood
ui.button("Sort", style: ichor.Style { fill: ichor.ACCENT, color: ichor.ON_ACCENT, ..ichor.BUTTON }) { me.titles.sort() }?
```

The same happens to a page with a dark `fill` in an app that names no look, as [section 10](#10-give-it-a-look) explains. No test notices either, so look at your app once in each look.

### A job that nobody cancels

A `Fetch` that goes away with its book does not stop its job. Cancel it first:

```blood lab/guide/books.blood
fn Books.remove(mut me: Books, i: u64) {
    me.all[i].author.cancel(mut me.asks)
    let _ = me.all.try_remove(i)
}
```

A test can check that nothing is left with `assert s.now().pending.is_empty()`.

**A job that saves is the exception.** If it still waits for a worker, `cancel` stops it, and what the user saved never gets into the file. Let it finish before you remove its document.

## What the compiler says

Mistakes that are easy to make in a view, with the start of each message:

| Message | What it means |
|---|---|
| `unhandled_failure: ichor.Ui.button raises ichor.Done` | `?` is missing after the button. |
| `unhandled_failure: ichor.Done is not handled here` | The component lacks `fails { ichor.Done }`. |
| `type_mismatch: the operand of ? is a call that can fail` | There is a `?` after a container. Take it out. |
| `block_expand: a block that raises an uncaught failure cannot be called inside a closure` | A component passes its block on to `ui.column` or another container. [Open the container by hand](#a-component-around-other-content). |
| `unhandled_failure: the callee forwards its caller's failures` | A component that takes a block lacks `@inline`. |
| `call_aliases: this call's arguments alias one another` | A handler uses `ui`. It can only change the state. |
| `aliased_loop_source: cannot mutate me while iterating over it` | A handler changes the `Vec` that the loop around it goes through. Loop over `0..me.all.len()`. |
| `cannot_mutate_immutable_borrow` | The component takes its state without `mut`. |
| `service_wiring: this call needs std.sys.Fs` | A view reads a file. Ask for a job. |
| `native link failed`, then `Undefined symbols for architecture arm64` | The dependency on `ichor.desktop` lacks `allow_ffi: true`. Only a Mac says so. |
| `foreign symbol 'objc:release' is @target(os = "macos")` | The program opens a window, and you are not on a Mac. |

## Where to look next

| For | See |
|---|---|
| A long list with a search field, arrow keys and a drawing | [`files.blood`](../lab/api_examples/files.blood) |
| A table with a search field and a menu for the right button | [`search.blood`](../lab/state_table/search.blood) |
| A form with a password and messages about mistakes | [`login.blood`](../lab/api_examples/login.blood) |
| Settings with every control of section 8 | [`prefs.blood`](../lab/api_examples/prefs.blood) |
| A component that wraps content, such as a card | [`look.blood`](../lab/api_examples/look.blood) |
| Several windows with one state | [`windows.blood`](../pkg/app/windows.blood) |
| Keyboard shortcuts | [`action.blood`](../pkg/ichor/action.blood) |
| Things that fade, grow and move | [`motion.blood`](../pkg/ichor/motion.blood) |
| How Ichor works inside, and why | [`ARCHITECTURE.md`](ARCHITECTURE.md) |

## How this page stays true

Each block of code names the program that it comes from, after the three backquotes in the source of this page. [`guide_tests.blood`](../lab/guide/guide_tests.blood) reads this page and fails when a block is not in that program line for line. The programs themselves are compiled and tested like the rest of the repository. So `blood test` fails when Ichor changes and this page does not.

The test does not check the text between the blocks, the table of compiler messages or the pictures. `blood run lab.guide_picture.main` draws the pictures again.
