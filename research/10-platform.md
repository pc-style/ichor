# 10. Platform

`ichor.platform` opens windows and delivers events. It has three parts: a service that programs use, an AppKit implementation, and a headless one for tests. This says what we chose, against what, and what a Mac showed.

**Verified** means a test or a run named here shows it. Unless it says otherwise, runs were on one Mac satellite: macOS 27.3, arm64, one 60 Hz display at scale 2, with input posted as system events. **Read** means it comes from the source of another project. **Unverified** means neither.

## Decisions

| Question | Choice |
|---|---|
| Foreign code on macOS | None. No C or Objective-C file |
| Main loop | Blood owns it and pulls events from AppKit |
| Live resize | AppKit's own loop calls the program's handler |
| Frames | One `Frame` for each request, from the display link |
| Windows and surfaces | `linear`, closed together |
| Testing | `Platform.Headless`, `Platform.Record`, `Platform.Replay` |

## AppKit needs no Objective-C file

Blood's `objc` package can build classes at run time, so the view, the window delegate and the accessibility elements are Blood functions with C names (verified, `pkg/platform/mac_layer.blood`). That includes `NSTextInputClient`, where AppKit passes and expects `NSRange` and `NSRect` by value.

Our macOS files have 3,200 lines of Blood. Blood's own `pkg/ui` has 7,285 lines of Objective-C for the same job (read, `shell_mac.m` and `a11y_mac.m`), GPUI 13,109 lines of Rust and Rune 13,384 (read, `wc -l`). They all do more than we do, so the numbers show scale and not quality.

Five facts about Blood 0.0.19 cost time (verified, each by a failing run):

- An object handle is never nil. What may be nil has to be `Option<Obj>`, or the call traps.
- `@objc_super` starts above the class it is given. It wants our class, not `NSView`.
- The linker drops a `@c_fn` whose address nobody reads, so `mac_start` reads them all.
- Only a `@c_fn` can provide `std.Unsafe` without asking every program for it.
- The system compares some constants by address. A string with the text of `NSRunLoopCommonModes` gives a display link that never fires.

A program needs `allow_ffi` for `ichor.platform`, and for `ichor.desktop` if it uses that.

## Blood owns the loop, and AppKit may still call in

`Platform.pump` calls `nextEventMatchingMask` and hands each event to the program. `pkg/ui` does the same (read, `shell_mac.m:2907`). GPUI and Rune give the thread to `[NSApp run]` and live in callbacks (read, `gpui_platform_macos/src/platform.rs:568`, `rune-window/src/macos/event_loop.rs:783`).

Pulling keeps `main` an ordinary function: the program's state is a local value, and `close` runs at the end of a block. But AppKit runs loops of its own during a live resize and in menus, and `pump` does not return until they end. So the handler is also called from inside them:

1. A callback from AppKit changes a `std.hot` box and puts events in a queue. It never calls AppKit while it holds the box, because AppKit may call back.
2. In an ordinary turn, `pump` empties the queue.
3. A resize step, a display refresh and a wake empty it at once, wherever AppKit is.

The handler never runs inside itself. A `pump` deadline goes unnoticed while AppKit runs its loop, but `Waker.wake` gets through: 28 of 28 wakes arrived while a window's corner was being dragged, at most 110 ms apart (verified, `lab/platform_work`).

## A logout waits for the program, which can say no

The Dock, a script, a logout and a restart send a quit event and wait for its answer. Asked through `terminate:`, we could only answer "cancelled", since our loop has to return first. macOS then says "NAME interrupted restart", and goes on once the process is gone (verified with a real logout and a real restart). `NSTerminateLater` does not help, because AppKit ends the process after a yes (Apple's documentation, not run).

So the platform takes the quit event itself, keeps it with `suspendCurrentAppleEvent`, and answers yes when the `Platform` layer ends, or no when the program calls `refuse_quit` (`pkg/platform/mac_quit.blood`, verified with `lab/platform_quit` and `lab/platform_leave`):

- The program hears `QuitRequested` in its pump as before, `run` returns the state, and a program can save after that, inside or outside `provide`. A real restart waited for 5 s of saving inside and 10 s outside.
- While the user holds a window's edge, the event comes once they let go.
- macOS waits 45 s and then says that the program failed to quit. The logout goes on if it quits later.
- After a no, macOS says "NAME interrupted restart" and offers Cancel and Try Again. If the program ends while that notice is open, the restart goes on.
- One no answers everybody who waits. Two callers at once both heard -128, "the user cancelled".

`ui.before_close` builds "Save changes?" on this, for the close button, Command-Q and a logout alike (`pkg/ichor/leave.blood`). `Platform.raise` brings the window with the question to the front, also out of the Dock. `lab/platform_leave` has two windows with unsaved text and went through two real restarts:

1. "Don't Save" in the first window brought up the question in the second. "Cancel" there stopped the restart, and both windows kept their text.
2. "Save" in both ended the program with both texts saved, and the Mac restarted.

"Don't Save" stays in the state until every window has agreed, and Ichor takes it back after a no. It also does so when a handler ran in any window while another one asked, and then asks again, because that handler may have changed any document (`pkg/app/leave_tests.blood`).

Work that arrives late is not lost either (verified with `lab/platform_leave`, for Command-Q, a quit event and a real restart). The first window had agreed to close, and then its text changed: once through the answer of a job that ran for 8 s, once through a file chosen in a dialog that was open before the quit. Each time Ichor asked about the first window again after the second. While a file dialog covers a window, the question of that window is behind it, and shows once the dialog is closed.

## The menu bar follows the window, and dialogs are sheets

`ui.menu_bar`, `ui.open_files` and `ui.save_file` say what the window wants, and the platform carries it out with `NSMenu`, `NSSavePanel` and `NSOpenPanel`, in Blood too (`pkg/platform/mac_menu.blood`, `mac_files.blood`). These hold on a Mac (verified, `lab/platform_bar` and `lab/guide_files`):

- Each entry and each key ran its action once. That includes Command-D, which means one thing in the first row of a window and another elsewhere.
- The bar changes in place while a menu is open: a title changed ten times a second under the open menu, and a submenu opened as fast as one in Finder, after about 245 ms. A bar with other entries is built once no menu is open, because emptying an open one would close it.
- Switching windows brings the other bar. Command-Q and Command-\` are left to AppKit.
- While Japanese composes, Command-D goes to the input method and nothing runs. Choosing the entry by mouse keeps the unfinished text and then runs it once.
- With keys only, the open dialog gave one file, two chosen with Shift-Down and three with Command-A, and the window took keys again right after.
- Under a dialog the entries of the program are disabled, and the Edit entries work in its name field. Jobs and frames go on. Its answer comes once, or an empty one after Cancel.
- After a quit event under a dialog, the dialog stays. Once it was cancelled, the question about unsaved work showed, and "Save" there wrote the text and closed the window.

**`types` limits a dialog in two ways, because `allowedContentTypes` fits only one of them** (verified, macOS 27.3.1, `lab/guide_photo` and `lab/platform_bar`, and with a plain Swift program where it says so):

- To open, it is too loose: with txt it also takes md, py, log and csv, which macOS counts as plain text (Swift). So a delegate, `IchorChooser`, answers `panel:shouldEnableURL:` by the ending. It looks behind links and Finder aliases first, and the program gets the path of the real file. Folders stay open to the user, and packages such as an app are gray.
- "Go to Folder" gets past the gray. `panel:validateURL:error:` stops that, and the dialog says "“b.md” is not a .png, .jpg or .jpeg file." and stays.
- To save, `allowedContentTypes` adds the ending of the suggested name before AppKit asks about replacing a file. Without one in the suggestion, AppKit takes its own favorite, such as jpeg for jpg (Swift), so Ichor completes the suggestion first. The name field showed "Plan Two" for the suggested "Plan Two.txt", and the path had the ending.
- AppKit also accepts another ending of the same type, such as foo.jpeg for jpg (Swift). A test does not: there it becomes foo.jpeg.jpg.
- When the user chooses a file, a link to it and an alias of it together, the program gets the same path three times.

**"Open Recent" shows the list that AppKit keeps for each program**, through `NSDocumentController` and without any `NSDocument` (`pkg/platform/mac_recent.blood`). The view names the files that it has open, and the program tells the platform of each new one. Seen with `lab/guide_photo` and `lab/platform_open` as `.app` (verified, macOS 27.3.1):

- The submenu is filled each time it opens. A renamed file then had its new name, a deleted one was missing, and one that came back was there again. An assistive tool that reads the submenu while it is closed can get the old entries.
- A choice arrives as `AppEvent.OpenFiles`, and went to the window in front. The files were gray in a window that opens none, under a modal and under a dialog.
- The list was there after a restart and after building the same program again. "Clear Menu" emptied it, also for the next start. The menu in the Dock had the same files.
- **Signed ad hoc, version 1.1 started with an empty list.** With a certificate that we had made ourselves, a Swift program kept its list. The likely reason is that an ad hoc signature names one exact build, which we have not proven.
- `menuHasKeyEquivalent:forEvent:target:action:` answers no. AppKit's documentation says that it fills a menu with a delegate for every key otherwise. We did not measure that.

**Command-W and Command-M are in a Window menu of ours**, the last one in every bar. "Close" is there and not under File, because only the program knows which of its menus that is. System Settings and Calculator have it there too, TextEdit under File (verified, macOS 27.3). AppKit adds the list of windows, "Close All" and the entries for tiling by itself.

Both keys go to the program before AppKit's menu sees them, and `Platform.leave_key` gives back those that nothing used or is bound to. The answer has to come inside AppKit's call, as with dropped files. Asking the program and not only its keymap keeps chords such as Command-K Command-W whole, and an `ui.on_key` that uses the key. Compared with a plain Swift app with the usual menus (verified, `lab/platform_close` and `lab/guide_files`):

| State | Command-W | Command-M |
|---|---|---|
| Nothing open, or a field with the focus | Asks to close | Dock |
| Japanese unfinished in the field | Asks to close. Ichor keeps the word, so it counts as unsaved | Dock |
| Sheet in AppKit, `ui.modal` in Ichor | Nothing | Dock |
| Dialog to open files | Cancels the dialog | Dock, with the dialog |
| Dialog to save | Nothing | Dock, with the dialog |
| Popover in AppKit, open menu in Ichor | Nothing | Nothing |

In Ichor we did not try Command-M in an unfinished word or under a dialog to save.

Whether "Save changes?" starts with the ring on "Save" depends on how it opened, because Enter must not answer what nobody chose. AppKit handles a click on the close button or in the menu bar itself, so `Ui` never sees the pointer. It takes `CloseRequested` and `WindowEvent.Action` for a click, unless the event right before was a key that it left to the system (verified, macOS 27.3.1, `lab/guide_files` and `lab/studio`):

| Opened by | Ring | Enter |
|---|---|---|
| Command-W | On "Save" | Saves |
| The close button, "Close" or "Close Tab" in the menu bar | None | Does nothing until Tab |
| Command-Q | On "Save" if the user typed last | Saves |

`QuitRequested` does not say how the user quit. After typing, "Quit" chosen with the mouse and a logout therefore show the ring too (read from the code, not tried).

`lab/studio` binds Command-W to "Close Tab". The key closed tabs and asked about an unsaved one. With no tab left it did nothing, and the window stayed.

One difference is left: AppKit disables "Close" and the close button under a sheet. Ichor's modal leaves both enabled, and they ask `ui.before_close` as always.

A window in the Dock comes back by a click there, from the Window menu, and by itself when somebody quits and it has a question. "Close All" (Command-Option-W) presses every close button at once: the window without unsaved work closed while the other one asked.

Three facts about AppKit cost time:

- After a sheet, AppKit gave the keyboard to no window. That hit our window after a dialog, and the open dialog after its own "Go to Folder" (Command-Shift-G). AppKit asks `isRunning` first, and that is false because `[NSApp run]` never runs here. Our application is a subclass that answers yes. In a plain Swift program that pulls events, this answer alone cured it, and calling `updateWindows` did not (verified, macOS 27.3.1).
- Command-Q does nothing under a sheet, but a quit event from the Dock or a logout arrives.
- The first of two windows that open at the start never becomes key, so AppKit never says that it is not. It blinked a caret behind the other one. The platform now says `Focused(false)` for every window that opens, and AppKit tells when one gets the keyboard.

## VoiceOver reads a table whose rows come and go

A `ui.table` has nodes only for the rows near the viewport. AppKit gets those as the rows, together with the number of all rows and the true index of each (verified with an `AXUIElement` client and VoiceOver on 5,000 rows, `lab/platform_table`):

- VoiceOver says "file 2 column 1, row 2", and "Size 51 KB" when it enters another column. It walked from row 2 to 20, past the 13 rows that existed at first, and each row it read became the selected one.
- A tool can add a row to the selection, take one out, set several or none, and sort by pressing a header. Selecting tells it `AXSelectedRowsChanged`. AppKit has no notification for sorting.
- VoiceOver selects by index: it asks for entry 13 of `AXRows` alone. When we answered with the rows that have nodes, it selected file 15 while it read file 14, and then none. `accessibilityArrayAttributeValues:index:maxCount:` now goes by the number of the row.
- Counting only the rows with nodes, as WebKit does for web pages, was worse. VoiceOver skipped row 14 and stuck at row 16. It did not read `AXARIARowIndex` either.

One limit remains. A tool that reads the whole of `AXRows` gets only the rows with nodes, although the count says 5,000.

## What VoiceOver hears, and in which order

These runs had VoiceOver as a user has it, started at login or with Command-F5. Started from a shell by its binary, it does not bring windows to the front, and a test of the first point below passes when it should fail.

- **The layout notice comes last but one.** On `AXLayoutChanged`, VoiceOver looks for the element under its cursor. If that is gone, it focuses one next to it and makes that window the main one. After "Don't Save" in one window it so took the user back from the next window, which had just been raised to ask. The platform now posts the notice after the program is done with the event (`mac_access_tell`).
- **Alerts come last.** VoiceOver read the editor again over an alert that was posted before the layout notice. In the right order it says the message of the next error after F8, and the texts inside an alert without a name (verified, `lab/platform_alert`).
- **AppKit has two questions about what a tool may set.** After a no from `isAccessibilitySelectorAllowed:` it asks `accessibilityIsAttributeSettable:`, and its own answer there is yes for each setter that the class has. A tool heard that it may write the value of a button and of a disabled field. Both now say no.
- A tool can set the selection of a field while Japanese composes. The unfinished text stays as typed, and the letters that the tool asked for are selected (verified with an `AXUIElement` client).
- VoiceOver says the text of a tooltip after the name of its button, and says nothing more for one that repeats the name. This run alone had it started from a shell.
- It reads a paragraph with links in parts, says "link" once for each, and Control-Option-Space follows it. For a link that wraps it frames the first line. Its rotor had no list of links.

## Photos

A JPEG of 12 megapixels, stored on its side, showed upright, in full and in the right colors (verified, `lab/platform_photo`). A worker decoded it in 50 ms, to the same pixels as on Linux. The idle window took no CPU afterwards. VoiceOver says "Holiday photo, image", and does not find a picture without a name.

## Files from Finder go to the innermost place

`ui.on_drop` takes files that the user drags onto its container, and `Platform.set_takes_files` tells the platform whether something under the pointer wants them. AppKit asks for that answer inside its call, so the event goes to the program before the call returns, as with a step of a live resize. The drop itself waits in the queue, because Finder waits for that call to end.

Dragged from Finder with the real pointer (verified, `lab/platform_drop`):

- One file, three files with a folder, and a name with a space or `é` all arrived with their paths. The outline sat on the innermost container that takes files.
- After Escape, after leaving the window and over a place that takes nothing, no outline stayed and nothing arrived.
- The view may change under a resting pointer. When the inner container stopped taking files, the outline moved to the outer one, and a modal that opened took it away.
- With Command held, Finder only offers to move the files. Ichor takes them only as a copy, so they stay where they are.
- A popover in front of the container covers the outline, and takes no files itself.
- An open file dialog keeps files from the window behind it. Dropped on the dialog itself, a file gets selected there, which macOS does.
- A window behind Finder shows the outline too, and macOS brings it to the front while the files rest. A plain AppKit window that accepts files does the same.
- A folder from the Desktop arrived in a `.app` made by `ichor.bundle`. A scratch program in one could list the folder.

The outline costs one more instruction for each node, 0.05% of all instructions in our benchmark (verified, `ichor.bench`).

## Files opened from outside come before the first picture

`application:openURLs:` on our delegate gets every way to open a file, and AppKit answers the Apple event. The program hears `AppEvent.OpenFiles`, which belongs to no window, because files can start a program before it has one.

**AppKit delivers the event that started the program only when it is first asked for an event.** We asked for the first time after the window had shown, and 9 of 10 openings showed one picture without the files. Now `mac_start` asks once before any window exists, and none of 10 did (verified, `lab/platform_open`, recorded with `screencapture -v`). Starting without a file takes as long as before: medians of 123 and 126 ms, against 123 ms.

`ichor.app` keeps the files until a view can take them: it calls `ui.on_open_files`, and no modal or file dialog is in front. Of several windows, the one used last gets them. Tried with the real Finder and Dock (verified, macOS 27.3.1, `lab/platform_open` and `lab/guide_photo` as `.app`):

- A double click, "Open With", a drop on the icon in the Dock and `open -a`, with the app closed and running. Three files with a folder came as one event, and three `open` commands at once started one app, which got all three files.
- Files that came under a modal, under a file dialog and before the view had a call arrived afterwards.
- The window that got the files came out of the Dock and in front of the other one. When the program opened a new window for them, the old one stayed in the Dock.
- The last used window had a question open, so the other window got the files. With a question in both, they went to the one that the user answered first.

`opens` in `bundle.json` becomes `CFBundleDocumentTypes`. File endings are enough, without declaring types of our own. With the rank `Alternate`, TextEdit, Xcode and Preview stayed the default for `txt`, `md` and `png`. With `Owner`, a double click on a new ending opened our app.

`Platform.show` brings a window forward without activating the program. AppKit activates it by itself for opened files.

## A window can choose its look

macOS draws a white title bar in light mode, also above a dark window. `WindowOptions.appearance` chooses one, and `.None` follows the system (verified, `lab/platform_windows` and `lab.window_files`). `ui.theme` changes it while the window is open, together with the colors, and an open file dialog follows its window (verified, `lab/platform_look`).

`Platform.appearance` and its event stay about the system. A view hears only when its own look changes, which a window that chose one never does, so the platform observes the application instead. With one light and one dark window open, switching the system brought one event, and opening them brought none (verified, `lab/platform_windows`).

## A window shows with its first picture in it

`Platform.open` makes the window, and the next `pump` shows it. If the program has asked for a frame by then, `pump` first sends it one with `live: true`, presents that in the transaction, and shows the window after it. `ichor.app` always asks. The display link gave its first frame only 20 to 50 ms after `makeKeyAndOrderFront` (verified, scratch program). We did not try whether it fires at all for a window that is not on the screen, and do not depend on it.

Before, the window showed first and stood empty until that frame. Ten openings of each program, recorded with `screencapture -v` (verified, macOS 27.3.1, release builds):

| Program | Opened empty before | After | On the screen before | After |
|---|---|---|---|---|
| `lab/guide_window`, light | 8 of 10, white | 0 of 10 | 129 ms | 141 ms |
| `lab/studio` | 10 of 10, gray | 0 of 10 | 131 ms | 141 ms |
| Second window of `lab/language_windows` | 0 of 9 | 0 of 10 | | |
| `Books.app` from the guide, by `open` | 1 of 10 | 0 of 10 | | |

The times run from the start of the process until the window is in the window server's list, as the median of 20. The window was empty for about 33 ms in `guide_window` and 50 ms in the studio, so the first content now comes sooner. The recorder leaves frames out, most of all for `Books.app`, so its zeros say less than the pictures of `guide_window` and the studio.

- **The window shows whatever becomes of the picture.** With a `draw` that always fails it showed after 127 ms, and with one that takes 2 s after 2.1 s. The Metal renderer waits a second at most for each thing that can hang. A program that asks for no frame gets its window at once, as before.
- **Focus and order stay.** The events of three windows came in the same order, apart from `Focused(false)`, which each window now hears first. So a window that opens in an active application has no caret in its first picture. VoiceOver said the same as before for four programs, for example "Note window Note edit text has keyboard focus".
- **What a program shows while it loads is now seen.** The studio opens with "Loading" for two or three frames, where the gray window hid it.
- A window that opens while AppKit runs a loop of its own, as in a menu, shows when that loop ends (read from the code).

## Live resize draws in step with the window

During a live resize each frame has `live: true` and is presented with `presentsWithTransaction`, so the picture and the window's edge change together. `pkg/ui` does the same (read, `shell_mac.m:12`), and GPUI does it for the frames AppKit asks for (read, `window.rs:3865`).

Before every live frame went through the transaction, 2 of 268 recorded frames were wrong: one with a white gap, one with content wider than the window. In the app afterwards, the content reached the right edge within 2 points in all 199 recorded frames, at 117 widths (verified, `lab/window`). That script did not check the bottom edge.

## Full screen and a second display need the picture in the same step

AppKit resizes the view twice in one transaction when a window goes to or from full screen: once without its title bar, once to its new size. We presented a picture for each, and the first could stay for the whole animation, about 24 frames. Now nothing is drawn from `windowWillEnterFullScreen:` or `windowWillExitFullScreen:` until `windowDidEndLiveResize:`, which comes before the animation starts. If AppKit gives up, `windowDidFailToEnterFullScreen:` ends the wait. It passes the window itself and not a notice.

When a window jumps to a display with another scale, `viewDidChangeBackingProperties` draws at once too. Before, the old picture showed at half or twice its size for about one refresh.

| Verified with recordings of `lab.render_waits`, macOS 27.3 | Before | Now |
|---|---|---|
| Full screen changes with the old picture | 9 of 28 (thread 05), 4 of 4 entering in a second run | 0 of 20 (thread 05), 0 of 12 |
| Jumps to a display with another scale with the old picture | 6 of 12 | 0 of 12 (thread 05) |

In 2 of those 12 changes a single frame at the start had a gap of 7 points at the right edge. We have not looked for its cause.

The second display was a virtual one of scale 1 beside the built-in one of scale 2. Dragged slowly over the border and back, a window changed its scale once each way, and every recorded picture had the size of its display. A still window that lay at the border drew nothing. Dragging an edge kept its pace, 215 to 221 frames for 4 seconds of dragging, against 218 to 241 before, and the first picture still comes with the window.

Thread 05 saw the same on macOS 15.8.5 and 26.7.4: all 16 full screen changes were right on each. We have not seen AppKit fail to enter full screen. A test library called the delegate as AppKit would, and the picture came at once.

**Control-Command-F** is in our Window menu. AppKit adds "Enter Full Screen" by itself, but then only Globe-F works. Unlike Command-W and Command-M, this key goes to the menu before the program hears it, unless a menu of the program shows it.

## Frames and idle time

`request_frame` asks for one frame. A display link runs only while somebody asks (verified):

| Program | Result |
|---|---|
| Animation, 600 frames | 10.0 s |
| Idle window, 20 s | 0.00 s of CPU |
| Idle window with a blinking caret, 20 s | 0.09 s |
| Search in 10,000 files, 96 keys in 11.6 s | 0.67 s |
| List of 200,000 rows, 300 trackpad steps in 3.5 s | 0.47 s |

## Text input

`set_text_input` turns the input method on and says where the caret is. Compositions arrive as `Compose` and end with `Commit`. Japanese, Pinyin and dead keys work, and the Japanese candidate list opens at the text (verified, `lab/platform_field`). A Return that only closes the list of candidates does the same in TextEdit.

Three rules came from failures:

- A held key does not go to the input method outside a composition. macOS would offer accents instead of repeating it.
- In a composition, a key stays with the input method if that says it handled it and no command came back.
- With the input method off, as in a password field, AppKit reports Option-E and then E as "e". The platform asks the keyboard layout through `UCKeyTranslate` and gets "é" (verified). Backspace takes back a dead key that waits and leaves the text alone (verified).

A press with Control is one of the right button until it ends, also when the user lets go of Control first (verified, `lab/platform_alert`).

macOS can ask to replace a part of the text. A range inside the composition is honoured as `NSTextView` does it: the new text takes its place, only that part stays marked, and the rest is kept (verified, `lab/platform_ranges`). Ranges into other text depend on whether the input method can read it. The same input was given to our field, which shows it none, and to a plain `NSTextInputClient` that shows all of it (verified on macOS 27.3.1):

| Input | Our field | A view that shows its text |
|---|---|---|
| Dead keys, emoji picker, Pinyin, Zhuyin | no range | no range |
| Japanese | no range | a committed word, when Kana is pressed twice to convert it again |
| Korean, Vietnamese Simple Telex | a composition, no range | no composition: each key replaces the committed syllable or word |
| Held key, accent popup | the key repeats, no popup | the letter before the caret |
| Two spaces for a full stop, corrections | none | none; `NSTextView` does these itself |

So in none of these did a range into committed text reach us. If one did, the platform would insert the text at the caret. Showing the text would bring converting again and the accent popup, and Korean and Vietnamese would then need those ranges to work at all.

`set_secret_input` hides the keys from other programs while a password field has the focus. macOS counts these claims per program, so the platform holds at most one, and only while the window that asked has the keyboard (verified, `lab/platform_field`, `lab/platform_windows` and `lab/window_login`):

- An event tap in another program saw no key typed in the password field, and saw those typed in the field beside it.
- The claim ends when the focus leaves the field, the field is disabled, another window or program comes forward, or the window is hidden, minimised or closed. It also ends when the program is killed.
- The first click on a window behind only brings it forward. A password field that had the focus still has it then, so the keys are hidden until the next click.

## Linear windows work, with one cost

`Window` and `Surface` are `linear`, and `Platform.close` takes both. Forgetting to close one and using one after closing it are both refused (verified with scratch programs, `linear_not_consumed` and `use_after_move`). So nothing can draw to a window that is gone.

The cost shows with two windows: if opening the second one can fail, the first has to be closed by hand on that path. `errdefer` followed by an explicit close is refused in 0.0.19 (verified).

`Surface.native` gives the renderer a `CAMetalLayer`. The renderer sets its device, pixel format and `drawableSize`, and the platform sets the rest.

## A `.app` starts in `/` and is stopped at the door

Verified on macOS 27.3 with `blood run ichor.bundle.main -- lab/guide`, which took 10 seconds:

- Opened from Finder, a program runs in the folder `/`, so no path of the repository works. `ichor.app.resource` starts at `std.sys.Process.self_path()` instead, which also names the `.app` of a program that is started by hand.
- Name and icon come up in Finder, in the Dock and in the menu ("Quit Books"), also with `&` and `'` in the name.
- Blood builds for macOS 15.0 or newer unless `MACOSX_DEPLOYMENT_TARGET` says otherwise, so `Info.plist` asks for 15.0.
- Packing needs Xcode 16.3 or newer. With 15.4 to 16.2, `--lto full` fails (verified by thread 05, `research/05-rendering.md`).
- `exchange` swaps the new app for the old one in one step on APFS. A wrong entry or a broken icon leaves the old one whole and signed.
- A zip with the mark of a download passes the mark on to the app. A double click then shows "Apple could not verify", with Move to Trash and Done. System Settings offers Open Anyway, asks once more, and then wants the password of an administrator. The satellite has no password we know, so we have not seen the app open after that.

## Signing for other Macs is built, but no real certificate has tried it

`blood run ichor.bundle.main -- FOLDER --notarize PROFILE` looks for the certificate, builds, signs with `codesign --options runtime --timestamp`, zips with `ditto`, sends the zip with `notarytool submit --wait`, and staples. The tests replace all tools (`pkg/bundle/bundle_tests.blood`).

- The new app grows as `.Books.app.new/Books.app`. Apple's tools go by the name of the app, so it has its real one from the start.
- `codesign` gets the SHA-1 of the certificate and not its name. Verified with a certificate we made ourselves. With a SHA-1 that it does not know, its message repeats it, so the command never shows what `codesign` or `notarytool` says when it was told who signs.
- The command goes by `"status": "Accepted"` in the answer of `notarytool`, and not by its exit code. We found no page of Apple that says what the code is for a refused app.
- An app with the hardened runtime opened, drew, and took keys and Japanese from the input method, without an entitlement (verified on macOS 27.3 with an ad hoc signature). It links only frameworks of the system. A zip made by `ditto` kept the signature.
- `security find-identity -v` leaves out certificates that are not valid. We do not know whether it asks Apple about them.
- The reworked folder was tried on macOS 27.3 without `--notarize`: a second build took the place of the first, and a build that failed left the old app whole and signed.
- `stapler` asks Apple's server by the hash of the app (seen once, with the app of the guide, which has no answer there).

Unverified, because it needs an account: whether Apple accepts the app, the form of what `notarytool` answers and logs, stapling, and the double click on a downloaded copy.

## A session can be replayed

`Platform.Record` writes down every answer and event of a session as JSON, and `Platform.Replay` gives them back. A headless session replays exactly (verified, `pkg/platform/session_tests.blood`).

So does a session from a Mac (verified, `lab/platform_mac/replay_tests.blood`). In 14 s the user typed, scrolled, wrote Japanese with the input method, dragged the window's corner through 79 sizes, switched to dark and back, copied, pasted and quit. On Linux the same program printed the same 9,300 bytes about it, and recording the replay gave the same file. The file is as the Mac wrote it.

## The first windows on Linux

`pkg/platform/x11.blood` was tried on Xvfb with openbox, with Mesa's Vulkan on the CPU and its validation layer on, which reported nothing. `xdotool` played the user. No real graphics card, trackpad or desktop has seen it.

- 34 programs with a window build, and 30 of them opened. Two of the others read a font that only macOS has, and two were started without the argument they need. Books, the login form, several windows, the code editor and the terminal were used with pointer and keys.
- Accents of dead keys, a Polish layout with AltGr, shortcuts on a Russian layout, key repeat, and 1 MB pasted from another program arrive whole.
- An idle window and a minimized one use no measurable CPU time in 5 s and 2 s.
- 300 clicks as fast as `xdotool` sends them all count, and 40 single ones each showed within 120 ms.
- `Xft.dpi` sets the scale, also while a program runs. Without a window manager the window takes the keyboard itself.
- `xdotool type` loses letters that the layout lacks, because it changes the layout for each. `xdotool getwindowgeometry` is wrong by the title bar under openbox, so aim with `mousemove --window`.

## The Linux desktop over D-Bus

`pkg/dbus` has the messages of D-Bus in Blood, and `x11_bus.blood` the socket, which `x_wait` listens to beside the X server. A program asks the portal, `xdg-desktop-portal`, and so works with any desktop that has one. Tried with `dbus-daemon` 1.16, the portal 1.20.3 and its GTK dialogs 1.15.3 under openbox. The dialogs of GNOME and KDE were not tried.

- **Every type survives the way through the daemon.** `busctl` sent `lab/platform_bus` one value of each and got the same back, also a text of 100 kB. A type with a letter of two bytes, which another program can send, used to stop ours; random damage in a test found that.
- **The first picture has the right look.** The answer of the portal was there before the program asked in 20 of 20 starts. The wait ends after 100 ms, also with a bus that never answers. When no program had used the portal yet, it took longer to start than that, and the program opened light and turned dark. Changes of light, contrast and animations arrive once each.
- **A bus that is missing, ends or sends nonsense** leaves a program that runs, looks light, and uses no measurable CPU time.
- **Saving never replaces a file unasked.** The portal asks that only for the name that was typed. "one" becomes `one.txt` here, so if that exists, the dialog opens again with the full name, and then asks. It also opens again when the user types the path of a file that does not fit.
- When the portal is killed under an open dialog, the program hears that the user cancelled, and the next dialog starts the portal again. When the window closes, its dialog goes.
- Until the answer, the window behind takes no keys or clicks, as on macOS. It can be closed.
- Portals before 2025 do not know `reduced-motion`. GNOME's switch for animations, `enable-animations`, is read as well. KDE's own setting is not.

**Files dropped on a window** come over XDND (`x11_drop.blood`), tried with `lab/platform_drop` and the file manager PCManFM 1.4.0. The boxes show their outlines, and several files with a folder arrive together, with accents, spaces and `#` in their names. 8 of 8 drops arrived when the button was let go 30 ms after the last move. Escape, leaving the window, a modal and an open file dialog all keep the files away. When the file manager is killed while it drags, the outline goes. Text and links from Chrome are refused. If a box begins to take files while they already rest on it, they have to move once more, because the other program asks only then.

**Precise scrolling** comes over XInput 2 (`x11_scroll.blood`). A device counts how far it scrolled, and says how much of that is one notch, which moves the content by 3 lines as before. Tried on Xorg 21.1.16 with its `inputtest` driver, which a script moves like a trackpad and a mouse. No real trackpad has been tried.

- 200 steps of 1/40 notch end on the same picture as 5 notches of a wheel, in a list of 200,000 rows, and a single step of 1/24 notch already moves it.
- The counts go on while the pointer is over other windows, so they are asked for whenever it enters. After 10 notches elsewhere, the next small step moves by that step only. Each device has counts of its own, so changing from the trackpad to the mouse loses nothing.
- The server also sends a button for each full notch. Those carry a mark and are dropped. The wheel of `xdotool`, which has only buttons, still works.
- X11 does not say when the fingers leave the trackpad. So there is no momentum, and a gesture that reaches the end of an inner list goes on in the one around it, which it does not on macOS.
- The first step of a device that is plugged in while the pointer rests in the window is lost by design. That was not tried.

## What Wayland and Win32 would need

All of this section is unverified.

| Part | Wayland | Win32 |
|---|---|---|
| `pump` | `poll` on the display and an `eventfd`, then dispatch | `MsgWaitForMultipleObjectsEx`, then dispatch |
| Loops of the system | None | `DefWindowProc` runs one during a move or resize, so the handler is called from inside, as on macOS |
| `Waker` | Write to the `eventfd` | Post a message to a hidden window, which that loop also delivers |
| `Frame` | `wl_surface.frame`, which stops by itself for a hidden window | Waitable swap chain, and a timer during the system's loop |
| Scale | `fractional-scale-v1`, known only after the window shows, so it arrives as `Resized` | `WM_DPICHANGED` |
| Text input | `text-input-v3` | Text Services Framework, or IMM32 to begin with |
| `NativeSurface` | Display and surface pointers for Vulkan | `HWND` |
| Dropped files | `wl_data_device`, answered with `wl_data_offer.accept` | `IDropTarget`, which wants its answer at once, as AppKit does |
| `raise` | `xdg-activation-v1`, which the desktop may ignore | `SetForegroundWindow`, which often only flashes the taskbar |
| `OpenFiles` | A new process with the paths as arguments, or `org.freedesktop.Application` on D-Bus | A new process with the paths as arguments, so the program has to pass them to the one that runs |
| `refuse_quit` | No protocol. The session manager of the desktop asks over D-Bus | `WM_QUERYENDSESSION` wants its answer at once, so refuse with a reason and ask the user after that |

Two things do not fit the interface yet, both on Wayland:

- `clipboard()` answers at once, but Wayland hands the text over through a pipe from another program. It would have to block, or become an event.
- Some desktops leave the title bar to the program. The platform would need calls to start a move or a resize from the program's own title bar.

Wayland also leaves repeating a held key to the program, which `pump` can do with a timer.

## Open

- The menu bar has no Help menu and no Services. "Open Recent" shows no icons next to the files, and nobody tried it with a file on a network drive that is away. A menu that a program calls Help comes before Window, and in AppKit apps it comes after. Wayland and Win32 have no menu bar of the system, so Ichor would have to draw it there. A key that the user changed in System Settings for an entry is not looked up.
- VoiceOver was tried with small programs only, and its cursor was moved by script commands and not by its keys. In `lab/platform_bar` it said "Once, dimmed, button" when that button became disabled under its cursor, so no notice is missing for that.
- A window takes files and nothing else: no text or pictures from a browser, and no promised files, as Photos and Mail give them. Nothing can be dragged out.
- `open -g` should leave a program in the background. One with a single window stays there. With several windows, AppKit's own handler activates it before we hear of the files, which a plain AppKit app did not show, and we have not found out why. A program that `open -g` starts always comes to the front, because we activate it at the start.
- Files of an `own` type have a blank page as their icon in Finder.
- macOS asks before a program reads the Desktop. On the satellite it did not ask, even for a file that nobody had dropped, so we have not seen that a drop alone gives a `.app` the right to read.
- Not tried on a Mac: dictation (the satellite has no microphone), text replacements and inline predictions (none appeared, also not in `NSTextView`), 120 Hz, a real second display, and a person at the keyboard and trackpad.
