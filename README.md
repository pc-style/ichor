# Ichor

[![BloodPkg](https://bloodpkg.org/badge/pc-style/ichor.svg)](https://bloodpkg.org/pkg/pc-style/ichor/)

A GPU-accelerated native UI framework for [Blood](https://github.com/anomalyco/blood), written in Blood. The docs are at **[ichor.pcstyle.dev](https://ichor.pcstyle.dev)**.

It has text fields, a code editor, long lists, tables, trees, menus, dialogs and VoiceOver support. It is early: windows open on a Mac with Apple silicon and, with fewer features, on Linux and Windows, Blood 0.0.21 is the only supported compiler, and an app takes in Ichor as a [Git submodule](docs/GUIDE.md#set-up). [What Ichor cannot do yet](docs/GUIDE.md#what-ichor-cannot-do-yet) has the whole list.

![A list of books with a text field and an open menu](lab/guide/books.png)

A view draws the state, and a handler is a block that changes it:

```blood lab/guide/adding.blood
impl ichor.View for Books {
    fn view(mut me: Books, mut ui: ichor.Ui) fails { ichor.Done } {
        ui.column(pad: ichor.Edges.all(16.0), gap: 12.0) { ui =>
            ui.text("Books: ${me.titles.len()}")
            ui.button("Add") { me.titles.push("Untitled") }?
        }
    }
}
```

A test finds controls by the names that a screen reader says, and runs without a window, also on Linux:

```blood lab/guide/adding.blood
let s = ichor.testing.show(ichor.view, Books {})
s.see(.Text, "Books: 0")
s.click(.Button, "Add")
```

- [Building an app with Ichor](docs/GUIDE.md) goes from an empty window to an app with a list, a text field, a menu, a background job and tests. It also says what is missing.
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) has the design and the reasons for it.
- [lab/api_examples](lab/api_examples) has larger examples.
- [site](site) is the website. It makes its pages from the guide, and each push to `main` on GitHub deploys it.

## License

[MIT](LICENSE). The fonts, icons and Unicode data in the repository keep their own licenses, which are next to the files.
