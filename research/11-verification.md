# 11. Verification: how an Ichor app is tested

**An Ichor app can be explored by itself: `ichor.testing` presses everything on screen in every order, checks rules after each step, and prints the shortest way to a failure as a test.** On the real `ichor.Ui` it checks a component with 15,000 to 25,000 different screens completely in about ten seconds. It has found seven bugs in Ichor's own fields, lists and menus, which are fixed now, and two in radio buttons and tabs.

This works because Blood keeps views pure and Ichor keeps all of its state in one value that can be copied and compared. Most of this report is about what that allows, what it costs, and where a green result says less than it seems to.

Blood 0.0.19, 8-vCPU orb, x64 Linux. A claim without a mark was run here, and the experiment is named beside it. **Read** means it comes from source code only. **Unverified** means neither. Times are single runs, and `research/12-performance.md` shows that the same binary varies by up to 2 times.

## The largest component we can check completely

`states` are screens that differ in anything that can matter later. `steps` are the inputs tried.

| What | States | Steps | Time | Memory |
|---|---:|---:|---:|---:|
| Real `Ui`, 5 tasks with 2 buttons each | 3,273 | 38,119 | 0.9 s | 91 MB |
| **Real `Ui`, 6 tasks** | **15,583** | **209,707** | **5.4 s** | **493 MB** |
| Real `Ui`, 7 tasks | 91,785 | 1,389,207 | 41 s | 3.0 GB |
| Real `Ui`, file search with 3 files | 2,332 | 34,536 | 1.4 s | 94 MB |
| Real `Ui`, file search with 4 files | 23,035 | 359,650 | 16.3 s | 1.0 GB |
| Toy interface, 12 switches | 61,441 | 991,248 | 5.9 s | 25 MB |
| Toy interface, 13 switches | 131,073 | 2,244,625 | 14.1 s | 66 MB |
| `verify` model, state in bits | 14,155,776 | | 8.0 s | 1.5 GB |
| `verify` model, state with a `Vec` | 3,145,728 | | 4.4 s | 0.7 GB |

Release builds: `lab.testing_ui.main TASKS` and `lab.testing_toy.main SWITCHES`. The file search is the test in `lab/api_examples/files_tests.blood` with 3 and 4 files, a window 200 points high, `states: 100000` and `--release`; its memory was measured in a program that did the same. The two model rows come from an earlier program, now `lab/testing/panel_tests.blood` with a smaller size.

- **In `blood test` the same work takes about 4 times as long**, because it builds without optimization: 5 tasks take 3.8 s. For a larger component use `blood test --release`.
- **Size grows by multiplication.** One more task means 4 to 6 times as many states. Explore a dialog, a menu or a list with three rows, not a whole window. All flaws in this report showed with 1 to 6 rows.
- **Give the rows of a list a height in whole pixels.** A list moves by whole pixels and keeps the part that is left over, which differs with the way there. With rows 30 points high, dragging cards took 6,990 states. With 30.3 points it was not done after 200,000 states, 40 s and 6.3 GB. The states do differ: a row is drawn at -40 in one and at -40.22 in another. (`lab.testing_hunt.main 32 99 200000 0`)
- **A hand-written model reaches several hundred times further**, but checks only the model. Use it for a protocol, and exploring for the interface.

## What a test looks like

```blood
let s = open_notes(.None)          // ichor.testing.show(view, state, size) for an app on ichor.Ui
s.click(.Button, "Rename", within: "Rent")
s.type_text("Bills")
s.click(.Button, "Save")
s.finish("rename to Bills", .Failed("Offline"))
s.see(.Alert, "Offline")
s.press("Escape")
s.gone(.Dialog, "Rename")
s.wait(3000)
```

A control is found by its role and the name that a screen reader says. `within:` and `nth:` choose among several. No step takes a position or a test ID. A step that cannot be done says why and shows the screen, here for a misspelled name:

```text
no button "Renam" within "Rent"; there is "Rename", "Delete", "Rename", "Delete", "Add"
on screen
  window "Notes" 0,0 320x240
    list "Notes" 8,8 176x56
      item "Milk" 8,8 176x24
        text "Milk" 8,8 32x20
        button "Rename" 48,8 64x24
```

It also refuses a control that is disabled, out of sight or behind something that takes the pointer there, and an answer that nobody waits for.

Other steps are `press`, `drag`, `hold`, `move_to`, `drop_on`, `wheel`, `scroll_to`, `compose` and `commit` for input methods, `resize`, `leave` and `come_back`, and `close`, after which `closed` says whether the view let the window go. Time stands still except in `wait`. (`lab/testing_ui/parts_tests.blood`, `lab/testing_toy/search_tests.blood`)

Two more entries need no list of steps:

```blood
ichor.testing.explore(app, app.start(state), rules)   // fails when a rule breaks
ichor.testing.prove(app, app.start(state), rules)     // also fails when it could not visit every screen
```

**Every step is also checked for mistakes that no rule names:**

| Mistake | Where it is planted and found |
|---|---|
| Work after a handler that never runs, because the handler ends the pass | `tasks_tests.blood` |
| A view that changes something when it is only drawn again | `draws_tests.blood` |
| Two rows with one key | `parts_tests.blood` |
| State or focus that goes to the next row, or to the second call of a helper, when the first one goes | `rows_tests.blood` |
| The picture changed and nobody asked for a new one. Not checked while exploring | No test. With every redraw request taken out of `ichor`, 22 of 38 tests failed with this message |

**The last but one knows a row by its texts.** It compares the boxes that one call draws in one container, before and after the step. If the texts of one now stand in another, and the state or the focus stayed, it names both: `the focus went from "Ada" to "Bob"`. It finds a row number as the key, a loop without `keyed`, and a helper called twice, each in 2 steps.

- It was silent over 3.2 million steps in 24 setups of `lab/testing_hunt`, whose rows have ids. With row numbers as keys in 20 of them, 15 fail. In three of the others no row goes. In the last two it goes through its own menu, and the focus comes back from there.
- To count the boxes is not enough. That blames a view that always calls the helper once and sometimes a second time after it, which is right.
- It says nothing if two of the rows read the same, if a number in a text of its own counts them, if a helper shows A or B in one place, if a plain loop is only sorted, or about how far a row is scrolled.
- It can be wrong in a list of two rows whose texts say only what state they are in, such as "More" and "Less".
- It costs 0 to 2 percent of the time to explore, and up to 23 percent where rows open in place.

`basics()` holds five rules for every app: controls have names, focus is never lost, Escape closes the top dialog, a dialog blocks what is behind it, and nothing overflows. An app adds its own as a function of the screen before, the step, and the screen after.

## Exploring finds what a click test misses

The notes app in `lab/testing_toy` has three planted flaws. One ordinary click test passes with each of them in place (`a click test passes with every flaw in place`). Exploring finds all three, the worst in 6 steps, and prints this:

```text
answers match the draft: the answer to "rename to a" closed a dialog that said ""
This is the shortest way there:

test "answers match the draft" {
    let s = open_notes(flaw)
    s.always(notes_rules())
    s.click(.Button, "Rename", within: "Milk")
    s.type_text("a")
    s.click(.Button, "Save")
    s.click(.Button, "Cancel")
    s.click(.Button, "Rename", within: "Milk")
    s.finish("rename to a", .Done("rename to a"))
}
```

The first two lines come from the `setup:` option. The tree of the last screen follows. The printed test is in `notes_tests.blood` line for line: it passes on the correct app and fails on the flawed one at the last step. The corrected app is proved.

It works the same on the real `Ui`:

| App | Planted flaw | Steps to it | Correct app |
|---|---|---:|---|
| Tasks | A task counts twice | 2 | proved |
| Finder, with jobs | Deleting the last letter keeps the old results | 5 | proved, 480 states |
| Finder, with jobs | Saves what is typed when the answer comes, not what was sent | 6 | the same |
| Drawer that fades out | Opens again with its old content | 4 | proved |
| File search of `lab/api_examples` | The chosen result is not brought into view | 1 | proved, 567 states with 2 files. Also with 3 and 4 |

**How it searches.** It visits screens breadth first, so the first failure is also the shortest, and says so. If there are more screens than `states:` (5,000), random walks follow, and a failure is shrunk by leaving steps out. With breadth-first search cut to 20 states, 20 of 20 seeds shrank to the shortest 5 steps.

**It can also show that code does nothing.** I took out the line of the file search that closes the menu when another result is chosen. Exploring again gave the same 567 states and no broken rule: with 2 files and these keys the framework already closes that menu.

## Bugs found in Ichor itself

`lab/testing_hunt` explores fields, lists and menus while rows are added, removed and locked from outside. Rules found the first six, and the comparison of a list with a column the last.

| What a person saw | Steps | Fix |
|---|---:|---|
| A field that was disabled while composing kept the unfinished text for good | 3 | 44ac775 |
| A dragged row vanished when it was scrolled out of view, and the app never heard the drag end | 3 | e7d56bc |
| A menu that scrolled away with its row kept the keyboard, and Enter pressed an item nobody could see | 3 | 26d4469 |
| Typing did not scroll the field back into view | 3 | a2f1573 |
| Unfinished text came back when a popover was reopened before it had faded out | 4 | 97970ba |
| Tab to a row that was not drawn yet left it out of view | 4 | c730630 |
| The focus went back a row after the row above was removed | 5 | 915b740 |

Each has a test in `lab/testing_ui/found_tests.blood`.

**Comparing with something simpler finds more than rules do.** These ran on current `main`:

- A text field against a 40-line editor: every key in every state with up to 4 letters, 17,764 states and 249,020 steps, no difference (`lab.testing_hunt.main 4 96 30000 0`). The first version of this check missed a wrong editor on purpose. It needed probes that type after each step, because a wrong caret does not show.
- A list against the same rows in a plain column: 76,756 steps, 13,639 of them with the dragged row out of sight, no difference. Before the fixes it failed after 744 steps. (`32 95 12000 40`)
- Two equal states against each other, to test the explorer itself: 98,414 pairs in 24 setups did the same on every next step (`60 98 1500 0`).
- What a screen reader heard of changes against what a new one is told: 120 setups, 100 walks of 40 steps and more in each, no difference (`CASE 94 WALKS STEPS`).
- Moves that are interrupted at any moment against springs worked out in steps of a millisecond, the glyph atlas against a list of rectangles, and an old window against a new one, pixel by pixel. These are tests in `pkg/motion`, `pkg/text` and `lab/testing_pixels`.
- Radio buttons and tabs whose choices change, turn around and lock follow four rules in 14 setups, 11 of them explored completely (`CASE 99 20000 150`, cases 70 to 83).
- Letters typed in an open menu, while entries that begin alike are renamed, removed and locked, in 8 setups: all explored completely, with 632 to 2,190 states, no fault (`CASE 99 5000 0 [f]`, cases 120 to 127).
- An editor against its document, with undo, clipboard, unfinished text, drags and changes by the program in any order, and on a page with other controls in 20 setups: no fault (`editor_random_tests.blood`, and `CASE 99 15000 200`, cases 100 to 119).
- Closing and quitting with several windows, while menus, file dialogs and jobs write into any of them, against a list of what the user gave up: 24,000 and 18,000 different walks on current `main`, no fault. Before, it found work lost after "Don't Save", which is why `before_close` now takes the work itself (`leave_random_tests.blood` and `menu_random_tests.blood` in `pkg/app`).
- Entries of the menu bar and dialogs about files, while jobs change the papers they are for and the user closes the window, in 8 setups, 4 of them explored completely with 6,696 or 10,640 states. A dialog went away when the list scrolled away from its row (`CASE 99 20000 300 [f]`, cases 140 to 147).
- A table against `Simple`, which chooses rows one key at a time: clicks, keys, letters and the menu of a row, while rows are sorted, filtered and removed, and the edges of columns that come and go. It found keys that chose rows behind an open menu (`table_random_tests.blood`, where each `FAULT` marks a step that is left out until that is fixed).
- Pictures in rows, in a menu and in boxes that fade out, at changing sizes and scales, with every third frame lost: no fault (`image_random_tests.blood`).
- The lines under what a check has found against the letters one by one: old answers, undoing, unfinished text, changes by the program, a lock, other documents and the wheel. A row that is empty but for unfinished text gets no line from a note around it (`note_tests.blood`, marked `FAULT`). `put_notes` also takes the answer about another document, if this one had at least as many changes.
- The two panes of `lab/guide_panes`, whose divider `prove` drags by 20 points: 672 states in 0.9 seconds, and 38 with `drag: 1000`. Two panes that take shares, in a window 801 wide, have 127 states, and three have 1,510 with `drag: 150`. Exploring those ends because a drag and the way back give the same number again.

## An app that runs for days

`lab.testing_soak.main KIND STEPS` changes one kind of thing in every step: row keys, texts, text sizes, menus, lists, pictures, drawings, fades, typing, windows with jobs, or all in turn. Each kind ran for 1 to 3 million steps. That is 2 to 7 hours at 120 pictures a second. **Three things would have stopped such an app, and are fixed:**

| What the app does | Before | Now |
|---|---|---|
| Text changes its size in every picture, as in a zoom | The glyph atlas had 563 pages of 1 MB after 6,000 pictures, and grew on | 16 pages, or what the last two pictures need |
| A line of 4,000 letters shows now and then | 306 MB, room for the longest line in each of 1,500 places | 11 MB |
| It builds its view for every picture | The count of view runs ended after 4.3 billion, and the program with it. At 1 to 3 runs a picture that is after 138 to 414 days | The count starts again |

For the last one, the count began 3 runs before its end in all tests of `pkg/ichor`. That showed a second fault: a menu opened after the end lay behind a dialog opened before it.

What stays in memory has these limits. The time for a step was the same at the end as at the beginning.

| What | Limit |
|---|---|
| Undo of one editor | 64 MB. The whole program then takes 131 MB, because arrays grow by doubling |
| Undo of one field | 64 KB (read) |
| Nodes | **1.5 KB for each node of the most there ever were.** 100,000 rows shown once leave 157 MB. Steps are as quick as before |
| Shaped texts | About 6 MB, and what the last pictures use |
| Pictures out of sight | 64 MB of textures (read) |

One count still ends: a document stops the program at its change number 4.3 billion. A log that gets 120 changes a second is there after 414 days, and typing never.

**Not verified:** what a real GPU keeps, and whether macOS queues events faster than a slow program takes them.

## What the runtime has to guarantee

`Stage` in `pkg/testing/stage.blood` is the whole interface between testing and a runtime. The toy interface and `ichor.Ui` both implement it, and nothing else in `pkg/testing` knows which one it drives, apart from the two adapters `app.blood` and `jobs.blood`.

1. **All state is one value that can be copied and compared**: the app's own state and what `Ui` keeps beside it. `Ui.kept` in `pkg/ichor/inspect.blood` lists the second part. A new thing that `Ui` remembers has to be added there, or exploring silently treats two different screens as one.
2. **The same state and input give the same state.** Views are plain `fn` values, and Blood refuses one that reads a clock or a file.
3. **Time comes in with each event**, and the next timer can be asked for.
4. **Outside work is a value** that names what it asks for, and its answer is an input like a click.
5. **Every control has a role, a name and a place**, from the same data that a screen reader gets.
6. **Counters that only grow must not reach the comparison.** Undo history, request numbers and the calls of a `ListTarget` or `FocusTarget` each made exploring endless until they were left out or counted anew.

The app adds two things. Its state needs `@derive(Eq, Hash)`. If it holds a `ListTarget` or a `FocusTarget`, the test names it:

```blood
app.targets = { me, calls => calls.list(mut me.results); calls.field(mut me.to_name) }
```

Without that line, the test of the file search fails, because it has not come to an end after 5,000 states. With it, 567 states prove the example. Where the number of calls does matter, such as a list that changes to another target, exploring starts over with the real counts and says "passed", not "proved". (`lab/testing_ui/targets_tests.blood`)

## Record and replay, and golden text

Every test records its input events. `s.session()` can be saved as JSON and replayed, and each frame is compared by a hash of the scene. A replay on a changed app names the first input whose frame differs (`a session saved as JSON replays to the same frames`). The same holds on the real `Ui` (`tasks_tests.blood`).

Tree, layout and scene each print as text, and `golden(got, want)` fails with the lines that differ:

```text
window "Search" 0,0 320x240
  textfield "Query" = "a" focused 8,8 160x24
  alert "Offline" 8,72 56x20
  button "Try again" 8,100 88x24
```

A picture that differs while its text does not would be a renderer bug. Comparing pixels belongs to the renderer's tests.

## What Blood gives us

| Tool | Result | Use it for |
|---|---|---|
| Property test with `std.Tape` | Runs only on the VM, 8 cases by default. A rounding bug in a row layout **passed the default run** | Pure functions, with `--seeds` or `--fuzz` |
| `--seeds 5000` | Found it at case 15, shrunk to six small numbers in 63 tries, 1.4 s in all. Each case of a `std.Tape` differs | Before a push |
| `--fuzz 10s` | 176,384 cases. Guided by coverage. Finds a lost update between two saves at case 2 | Parsers, layout, text |
| `--replay TOKEN` | Repeats one printed case in 1.4 s | Debugging |
| `verify.property` | Runs natively inside a plain test, 20,000 trials with one seed | The usual test run |
| `verify` exploring | See the first table. Also 500,003 states of a small model in 0.9 s, unoptimized | Protocols |
| `verify` liveness | 500,003 states in 1.0 s. Finds a save that never ends when errors are forgotten | "It ends at some point" |
| `verify` statecharts | Draws the model as a Mermaid diagram | Documents |
| `verify` `refine` | Holds an app against a model through its screen, in every state of the app. 163 states 0.08 s, 1,003 states 0.5 s, 5,003 states 3.4 s, unoptimized | An app that has to follow a protocol |
| `verify` `conform` | The same, but starts over for each step: 163 states 1.9 s | Code that cannot save and restore its state |
| Replaced clock, files, disk faults | Work. A 3,600 s sleep takes no time | Services and platform code |
| Simulated network | Two answers came in the wrong order in 100 of 200 seeds, 26 us a run, the same each time | Clients |
| `Tasks.Deterministic` | `fiber_seed` picks the order, but only on the VM. Native runs each task to its end | Races between tasks |
| `@budget` | Heap allocations and steps both work, and the trap names the line | A warm frame allocates nothing |

All in `lab/testing` and `lab/testing_toy/rename_model_tests.blood`. Things to know:

- **More seeds are not more trials unless they are far apart.** `blood test` calls a test that takes a `seed` with 0 to 7, and trial `k` of `verify.property` uses the seed plus `k`. With `seed: seed`, 8 seeds of 250 trials made 2,000 trials, of which 506 differed. With `seed: seed.wrapping_mul(1_000_003)` all 2,000 do. Correcting this made a test of `pkg/motion` fail that had passed all along. Its model was wrong there, not the code: it took a value for arrived 6 microseconds early (`turns_tests.blood`).
- **A failure that `--seeds` or `--fuzz` finds is remembered on that machine.** The next plain `blood test` tries it first and fails, until the test changes or its entry in `.blood/store-main/test-witnesses` is removed. That folder is not in Git, so another machine stays green. Write the case down as a test.
- A broken `@budget` ends the test process, so that it breaks cannot itself be a test. `std.test.expect_trap_kind` needs the `.Ffi` capability.
- `refine` needs a value that can be saved, restored and compared. `NotesSut` in `rename_model_tests.blood` shows how to build one from `ichor.testing.Run`. A whole `Screen` does not work, because the compiler refuses to store the view in it.
- A trait method cannot declare `needs`, so nothing generic can call a view that uses a service. A pure adapter can (`h1_tests.blood`), which we no longer need because `Ui` is a value.
- `blood test --update` cannot rewrite a text block, so golden texts are pasted by hand.

### A model of the race

`rename_model_tests.blood` models a rename dialog that saves in the background, in four designs. The correct one is proved over all 13 states:

- Accepting any answer while open breaks in 6 steps, as exploring finds in the notes app.
- **Accepting answers only while saving, which looks like a fix, still breaks**, in 8 steps: save, cancel, open, save again, and the first answer arrives.
- Forgetting to handle an error keeps the rule but never ends, which only liveness shows.

The notes app follows the correct model in every state, through its screen. With a flaw planted, `refine` finds the late answer in 6 steps and a dialog that ignores Escape in 5.

## Compared with GPUI and Rune

Read, not run. Ichor's column is verified above.

| | GPUI | Rune | Ichor |
|---|---|---|---|
| Finds a control by | A position, or a debug name (`gpui/crates/gpui/src/app/test_context.rs:582`, `:639`) | A position, or an element's key (`rune/crates/rune-devtools/src/tooling/events.rs:11`) | Role and name |
| Time and tasks | One seeded scheduler (`gpui/crates/gpui/src/test.rs:51`) | Fixed virtual clock in its headless tools (`rune/ARCHITECTURE.md:135`) | Virtual, moved by the test |
| Tries things by itself | Random element trees, to test GPUI (`gpui/crates/gpui/src/randomized_element_tree.rs`) | Not found | Any app, with the shortest failure |
| Can prove a rule for a component | Not found | Not found | Yes, within the sizes above |

GPUI runs a test under many seeds (`gpui/crates/gpui_macros/src/test.rs:48`), which tries orders of tasks. Ichor treats each answer as a step, so exploring covers those orders without seeds.

## Limits: what "proved" does not say

"Proved" means every screen reachable **with the inputs tried**: one letter, a few keys, one wheel distance. Beyond that:

- Exploring waits only until the next timer. It acts before and after an exit animation, not in the middle.
- Positions of a running move or enter animation are not compared, nor the pointer, a held key, or an unfinished wheel gesture.
- Two equal jobs that wait at the same time can be confused. Exploring notices this and says "passed".
- A copy of a target that `targets` does not name can hide a screen. So can a list that goes to another target and back within one event.
- **A handler that does half of the work, with the rest after it, is not noticed.** To run the view on past the handler and compare finds it, but also ends the test of correct apps: the handler removes a row, and the view goes on with the old count (`files.blood`, `books.blood`, `menu.blood`). If steps that remove something are left out, a view that picks its rows before the button that hides some still stops. A trap cannot be caught in a test, so there is no check.
- A trap in the app ends the test before anything is printed. Set `trace: true`, and the last line shows the way.
- "Escape closes the top dialog" does not fit a dialog that has to be answered. Leave that rule out there.

**Not verified:**

- Anything on macOS, or with a real input method, clipboard or screen reader. All of it is imitated.
- Rows of different heights in the list comparison, and orders that sort rows during a drag. None of those setups was explored to its end.
- Right-to-left text, emoji and accents in the field comparison, and placing the caret with the mouse there.
- Most setups of the hunt were stopped at 1,500 to 40,000 states. They passed; they are not proved.
- Whether other people can write good rules quickly. Only I have used this.
