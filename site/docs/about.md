---
title: About Ichor
description: Who makes Ichor, what it is for, how it was built, and which license it has.
---

Ichor is a native user interface framework for [Blood](https://github.com/anomalyco/blood), written in Blood. It draws with Metal on a Mac, shapes and rasterizes text itself, and speaks to VoiceOver. There is no WebView in it, and it does not depend on another UI framework.

It is made for code editors, terminals and other desktop apps with a lot on the screen. The repository has one of each: a [code editor](https://github.com/pc-style/ichor/tree/main/lab/studio), a [terminal](https://github.com/pc-style/ichor/tree/main/lab/terminal) and a [notes app](https://github.com/pc-style/ichor/tree/main/lab/jot).

## Who makes it

[pcstyle](https://github.com/pc-style) started Ichor in December 2026. Most of the code was written by AI agents that he directed. More than 1,800 tests run before each change goes in, and measurements against GPUI and other frameworks are in the [research notes](https://github.com/pc-style/ichor/tree/main/research).

## How far it is

Ichor is an early version. Windows open on a Mac with Apple silicon and, with fewer features, on Linux. Only Blood 0.0.21 is supported. Read [what it cannot do yet](/guide/limits) before you build something on it.

## License

Ichor has the MIT license. The fonts, icons and Unicode data that come with it keep their own licenses, which are next to the files.
