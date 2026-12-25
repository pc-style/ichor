# Foreign code

Every file that is not Blood, and why it has to exist. Nothing in `lab/` is part of the framework or built with it.

| File | Language | Reason |
|---|---|---|
| `lab/gpui/ichor_probe.rs` | Rust | Runs inside GPUI to observe how GPUI behaves. Evidence for `research/03-gpui.md`. |
| `lab/perf-gpui/gpui.rs` | Rust | The screens of `lab/perf-gpui/main.blood` built with GPUI, to compare the cost of a frame. Evidence for `research/12-performance.md`. |
| `lab/perf-gpui/run.sh`, `mac.sh` | Shell | Build and measure both programs of that comparison, one of them with cargo. Evidence for `research/12-performance.md`. |
| `lab/perf-gpui/mac.rs` | Rust | The part of `gpui.rs` that runs GPUI with Metal and in a real window. |
| `lab/perf-gpui/probe.m` | Objective-C | Loaded into both programs on a Mac. It notes when Metal and the display finish a frame, which Metal tells only to Objective-C blocks. |
| `lab/perf-gpui/ichor.patch` | Diff | Changes the renderer for a measurement only, so that it does not read the picture back. Evidence for `research/12-performance.md`. |
| `lab/text-oracle/compare/*.py` | Python | Compare our glyphs, pixels and times with HarfBuzz, FreeType and Chrome, which have Python bindings or a command line. `damage.py` and `slowest.py` make broken and slow fonts with fonttools. Evidence for `research/08-text.md`. |
| `lab/text-oracle/compare/harfbuzz.sh` | Shell | Runs the HarfBuzz comparison over 21 pairs of a font and a range of characters. Evidence for `research/08-text.md`. |
| `lab/image_oracle/compare/*.py` | Python | Compare our decoded pictures with Pillow, which has no other interface, and write damaged and slow files. Evidence for `research/14-images.md`. |
| `lab/render_icons/run.sh`, `truth.sh`, `big.py` | Shell, Python | Have Chrome draw the same icons as we do, and write large hostile files. Evidence for `research/05-rendering.md`. |
| `lab/render_waits/probe.m`, `run.sh` | Objective-C, Shell | Loaded into a Blood program on a Mac to time its waits for a drawable, without a hook in the renderer. Evidence for `research/05-rendering.md`. |
| `lab/render_systems/has.m`, `run.sh`, `apps.sh`, `find.js` | Objective-C, Shell, JavaScript | Look up every macOS call and symbol that we use, and drive our programs with real input, on the macOS that runs them. In Blood the first would need the bindings that it is there to check. Evidence for `research/05-rendering.md`. |
| `pkg/render/shader.blood`, the `FUNCTIONS` string | Metal Shading Language | The GPU runs nothing else. Blood's `shader` package cannot express textures or arrays of structs. The structs in it are generated from Blood declarations, so their layouts cannot drift. |
| `pkg/render/shaders.hlsl` | HLSL | The same shaders for Vulkan and Direct3D 11, which run nothing else. Their compilers make `pkg/vulkan/spirv.blood` and `pkg/direct3d/dxbc.blood` from it. Its structs are written by hand, and a test compares the length of each with Blood's. |
| `pkg/vulkan/spirv.sh` | Shell | Runs that compiler, which has only a command line. Nobody needs it to build an app. |
| `pkg/direct3d/dxbc.ps1` | PowerShell | Runs the compiler for Direct3D, which exists only on Windows. Nobody needs it to build an app. |
| `lab/windows/try.ps1`, `drag.ps1` | PowerShell | Use apps on Windows with real mouse and keyboard input from outside, and take pictures of the screen. |
| `lab/render_failures/gpu.blood`, the `KERNELS` string | Metal Shading Language | Two small kernels, to see what Metal reports about work that fails. Evidence for `research/05-rendering.md`. |
| `pty.c` of Blood's package `pty`, fetched and not copied | C | Starts the shell of `lab/terminal` on a pseudo-terminal: between `fork` and `exec` only a few C calls are safe, and Blood code is not among them. Only `lab/terminal` depends on it, so no app built with Ichor contains it. |
| `site/pages.mjs`, `blume.config.ts`, `pages/index.astro`, `theme.css` | JavaScript, TypeScript, Astro, CSS | The website. Blume, which builds it, runs on Node. No app contains any of it. |

These Blood files call C functions that come with the system. Files that belong to AppKit and Metal are in `pkg/objc`, `pkg/platform` and `pkg/render`, those for Vulkan in `pkg/vulkan`, those for Direct3D in `pkg/direct3d`, those for Win32 in `pkg/platform/win_sys.blood`, and those for X11 in `pkg/platform/x11_sys.blood`, which also names libxkbcommon for the character of a key and the calls of libc for the socket of D-Bus. The messages of D-Bus are written in Blood, in `pkg/dbus`, without libdbus.

| File | Functions | Reason |
|---|---|---|
| `pkg/inspect/site.blood` | `memcpy`, `strlen` | Reads the record that the compiler keeps of a call, which is where the inspector gets the file and the line. `std.Site` says nothing but its address. A program that ships does not depend on this package. |
