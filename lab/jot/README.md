# Jot

A small Mac app for a folder of Markdown notes, built with the public API of Ichor only. Choose a folder, filter the notes by typing, and write. It creates, renames and trashes notes, opens a `.md` file from Finder, and asks before it closes with unsaved text.

```sh
blood run jot.main                        # opens it, only on a Mac
blood test lab/jot                        # also on Linux
blood run ichor.bundle.main -- lab/jot    # makes Jot.app in this folder, only on a Mac
```

What to look at:

| File | Shows |
|---|---|
| [view.blood](view.blood) | The window: menu bar, shortcuts, own colors for light and dark, a list with a filter, an editor, and questions in modals |
| [notes.blood](notes.blood) | The state, and what happens to it. Each note saves through an `ichor.file.TextFile`, so a file that another program has changed is never overwritten unasked |
| [disk.blood](disk.blood) | The jobs that a worker does with files, away from the main thread |
| [main.blood](main.blood), [bundle.json](bundle.json) | Fonts, the window, the worker, and the packed app |
| [sim_tests.blood](sim_tests.blood) | Tests with a disk that is a value: single cases, `ichor.testing.explore`, and random walks that look for lost text |
| [disk_tests.blood](disk_tests.blood) | The jobs on real files |

Jot shows no emoji, because it brings no font for them. [Building an app with Ichor](../../docs/GUIDE.md) says how to add one.
