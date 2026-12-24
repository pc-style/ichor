# Ichor

Ichor is a GPU-accelerated native UI framework written in Blood, an alternative to GPUI and Rune meant for code editors, terminals and complex desktop apps. Blood is early pre-alpha, so every design decision rests on what the pinned compiler does, shown by a compiled experiment.

## Toolchain

- Blood is pinned to `0.0.21`. `.agents/setup` installs it with Clang 19 and puts `blood` on `PATH`.
- Reference sources are in `~/ref/{blood,gpui,rune}` at pinned commits. Cite them as `gpui/crates/gpui/src/window.rs:120`.
- Read `~/ref/blood/skills/blood/SKILL.md` before writing Blood, and `references/{language,errors,traps}.md` beside it when the compiler refuses something. `blood guide TOPIC` works offline.
- Inner loop: `blood test pkg/NAME`. Before each push: `blood check && blood test`, which must both pass.
- `blood lint` exits 1 on `main` because of about 120 known pieces of advice. Run it too, and leave none in the code you changed.

## Rules

- The framework is written in Blood. Foreign code is limited to thin platform bridges and shaders, and `docs/FOREIGN.md` lists every such file with its reason.
- No dependency on `pkg/ui`, GPUI or Rune. Low-level Blood packages such as `objc`, `gpu`, `shader`, `verify` and `motion` are fine when the reason is written down. `vt`, a terminal emulator in pure Blood, and `pty`, which starts a program on a pseudo-terminal, are allowed only in `lab/terminal`: they spare us writing both again, and an app built with Ichor must not get them. `vt` brings Blood's `ui.tokens` with it, which our code does not use.
- Never assume a feature works because another language has it. Compile it. Mark each claim in a report as verified (with the experiment) or unverified.
- A type that views write by name, such as `ichor.Color`, is declared in the namespace `ichor`, whichever package it is in.
- Logical points are `f32`. Device pixels exist only in the renderer.
- Code that runs every frame allocates nothing once warm, and a test proves it.
- Whatever new thing `Ui` remembers between events goes into `Ui.kept` (`pkg/ichor/inspect.blood`). If it is missing there, exploring takes two different screens for one and says nothing.
- A new control gets an entry in `Kind` (`pkg/ichor/ui.blood`), `site_of(site, .Name)` on its outermost node, and a line in `draw` of `kind_tests.blood`. Without it, it can take over the focus or caret of another control on the same source line.
- In a test with a `seed`, write `verify.property(seed: seed.wrapping_mul(1_000_003), ..)`. Trial `k` gets the seed plus `k`, and `blood test` calls the test with the seeds 0 to 7, so with `seed: seed` most trials are the same ones again.
- `blood test --seeds` and `--fuzz` remember a failure only on the machine that found it. Write the case down as a test, or every other machine stays green.
- Commit tests for behavior callers rely on. Delete scratch experiments, or keep them in `lab/` when a report cites them.
- Follow `~/ref/blood/docs/blood-style.md`: `pub` on exports, `priv` on helpers, a `///` doc on each public item.

## Traps

- In generic code, call a trait method by its trait: `Measure.width(m, ..)`, not `m.width(..)`. A dot call becomes ambiguous as soon as any trait in the workspace has a method of that name, also in a package you do not depend on.
- `blood check` does not find everything that a build does. Run `blood test` too.
- The user runs the tests on a Mac, where shortcuts use Cmd instead of Ctrl. A test that presses one says which: `Ui.new(size, 1.0, false)` for Ctrl, `true` for Cmd. Setting `mac_keys` later is not enough, because `Ui.new` binds Copy and Undo.
- Two calls on one source line share a site on Linux and not on a Mac. A test that needs one site puts both into an `@inline` function with a `@caller` site.

## Hot loops

Measured in `research/12-performance.md`, section 1.

- Put `@inline` on every helper that takes a closure. In a large program the call is otherwise not inlined and costs about 8 times as much.
- Put `@inline(always)` on small functions that a walk over all nodes calls. `@inline` is only a hint, and in a large program the compiler ignores it.
- Put integer math that runs for each element in a small `@overflow(wrap)` function. Overflow checks stop vectorization.
- Bind views of a table's arrays before the loop. Read with `v[i]` or `get_view`, never `v.get(i)`, which clones.
- Build what you ship and what you compare with `--release --lto full`. Frames then take 9% to 26% fewer instructions, and a change no longer moves the cost of code it does not touch.
- Compare instruction counts (`valgrind --tool=cachegrind`), not times: the same binary varies by up to 2 times here. `blood bench --compare` does not catch regressions on our machines.

## Layout

| Path | Holds |
|---|---|
| `pkg/NAME` | A framework package named `ichor.NAME` |
| `lab/NAME` | Compiled experiments a report cites, in a package named `lab.NAME` |
| `research/NN-topic.md` | Findings, at most about 250 lines |
| `site` | The website. `npm run build` makes its pages from `docs/`, so edit those. A new `##` section in the guide needs a line in `site/pages.mjs` |
| `docs/ARCHITECTURE.md` | Current decisions and open questions, owned by the lead thread |

## Working together

- Each thread has its own machine. Only pushed commits reach other threads.
- Work on the branch `t/TOPIC` named in your brief and push it often. The lead thread merges to `main`; do not push `main` yourself.
- Merge `origin/main` into your branch before you report. Never rebase or amend a commit you have pushed, and never force-push, also not on your own branch. Edit only the paths your brief gives you. To change another area, message the lead.
- Do the work yourself. Do not use the Task tool or create threads.
- Use only the user's Claude subscription and included orb time. Never enable or buy a paid service. Included orb time covers a Mac satellite, but at a much higher rate than Linux, so only the rendering and platform threads start one. Ask the lead if you need something run on a Mac.
- A `.Blood` dependency changes the root `package.lock`. Run `blood pkg lock` and commit the result with the dependency. The lead runs it again on every merge, so do not resolve lock conflicts by hand.
