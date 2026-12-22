# Foreign code

Every file that is not Blood, and why it has to exist. Nothing in `lab/` is part of the framework or built with it.

| File | Language | Reason |
|---|---|---|
| `lab/gpui/ichor_probe.rs` | Rust | Runs inside GPUI to observe how GPUI behaves. Evidence for `research/03-gpui.md`. |
| `pkg/render/shader.blood`, the `FUNCTIONS` string | Metal Shading Language | The GPU runs nothing else. Blood's `shader` package cannot express textures or arrays of structs. The structs in it are generated from Blood declarations, so their layouts cannot drift. |
