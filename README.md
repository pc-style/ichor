# Ichor

A GPU-accelerated native UI framework for [Blood](https://blood-lang.org), written in Blood. You can build and test a small app with it today. It is early: windows open only on a Mac, an app takes in Ichor as a [Git submodule](docs/GUIDE.md#set-up), and few controls are ready.

![A list of books with a text field and an open menu](lab/guide/books.png)

A view is a function that draws the state, and a handler is a block that changes it:

```blood lab/guide/adding.blood
fn books(mut ui: ichor.Ui, mut me: Books) {
    try {
        ui.column(pad: ichor.layout.Edges.all(16.0), gap: 12.0) { ui =>
            ui.text("Books: ${me.titles.len()}")
            ui.button("Add") { me.titles.push("Untitled") }?
        }
    } catch { ichor.Done {} => {} }
}
```

A test finds controls by the names that a screen reader says, and runs without a window, also on Linux:

```blood lab/guide/adding.blood
let s = ichor.testing.show(books, Books {})
s.see(.Text, "Books: 0")
s.click(.Button, "Add")
```

- [Building an app with Ichor](docs/GUIDE.md) goes from an empty window to an app with a list, a text field, a menu, a background job and tests. It also says what is missing.
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) has the design and the reasons for it.
- [lab/api_examples](lab/api_examples) has larger examples.
