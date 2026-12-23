//! The screens of `main.blood` built with GPUI, for research/12-performance.md. `run.sh` puts this file into a
//! copy of GPUI at 3a887c8 and builds it. Data, sizes, colors, font and events are the same in both files, so
//! change both. The text field is the one from GPUI's `examples/input.rs`, which `run.sh` copies to `field.rs`.
//!
//! On a Mac it runs with GPUI's Metal renderer: `offscreen WAY CASE LOG` as fast as it goes, and
//! `window WAY CASE LOG` with one step for each refresh of the display. `mac.rs` holds that part.
use std::{
    alloc::{GlobalAlloc, Layout, System},
    borrow::Cow,
    hint::black_box,
    ops::Range,
    sync::atomic::{AtomicU64, Ordering::Relaxed},
    time::Instant,
};

use gpui::{
    AnyWindowHandle, App, Bounds, ClipboardItem, Context, CursorStyle, Div, ElementId,
    ElementInputHandler, Entity, EntityInputHandler, FocusHandle, Focusable, GlobalElementId,
    KeyBinding, Keystroke, LayoutId, ListAlignment, ListOffset, ListState, Modifiers, MouseButton,
    MouseDownEvent, MouseMoveEvent, MouseUpEvent, PaintQuad, Pixels, PlatformInput, Point,
    ScrollDelta, ScrollEvent, ScrollStrategy, ShapedLine, SharedString, Stateful, Style,
    StyleRefinement, TestAppContext, TextRun, UTF16Selection, UnderlineStyle,
    UniformListScrollHandle, Window, actions, div, fill, hsla, list, point, prelude::*, px,
    relative, rgb, rgba, size, uniform_list, white,
};
use unicode_segmentation::*;

include!("field.rs");

/// Counts what is asked of the system's allocator, with a plain load and store so that it costs next to nothing.
struct Counting;
static ALLOCS: AtomicU64 = AtomicU64::new(0);

unsafe impl GlobalAlloc for Counting {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        ALLOCS.store(ALLOCS.load(Relaxed) + 1, Relaxed);
        unsafe { System.alloc(layout) }
    }
    unsafe fn dealloc(&self, at: *mut u8, layout: Layout) {
        unsafe { System.dealloc(at, layout) }
    }
    unsafe fn realloc(&self, at: *mut u8, layout: Layout, size: usize) -> *mut u8 {
        ALLOCS.store(ALLOCS.load(Relaxed) + 1, Relaxed);
        unsafe { System.realloc(at, layout, size) }
    }
}

#[global_allocator]
static ALLOCATOR: Counting = Counting;

const FILES: usize = 10_000;
const COLUMNS: usize = 20;
const LINE: f32 = 21.;
const GAP: f32 = 4.;
const REPS: usize = 9;
const PANEL: u32 = 0x202020;
const RAISED: u32 = 0x2c2c2c;
const FAINT: u32 = 0x808080;
const TEXT: u32 = 0xe6e6e6;
const TINTS: [u32; 8] = [
    0x7a3b3b, 0x3b7a3b, 0x3b3b7a, 0x7a7a3b, 0x7a3b7a, 0x3b7a7a, 0x5a5a5a, 0x8a5a2a,
];
const STATES: [&str; 3] = ["changed", "same", "new"];
const LETTERS: &[u8; 26] = b"etaoinshrdlucmfwypvbgkjqxz";

struct Rng(u64);

impl Rng {
    fn below(&mut self, n: u64) -> u64 {
        self.0 = (self.0 * 1_103_515_245 + 12_345) & 0x7fff_ffff;
        (self.0 >> 8) % n
    }
}

struct File {
    name: SharedString,
    size: SharedString,
    kind: usize,
    state: usize,
}

fn files() -> Vec<File> {
    let mut rng = Rng(7);
    (0..FILES)
        .map(|_| {
            let mut name = String::new();
            let mut left = 3 + rng.below(7);
            for _ in 0..16 + rng.below(32) {
                if left == 0 {
                    name.push(' ');
                    left = 3 + rng.below(7);
                } else {
                    let (a, b) = (rng.below(26), rng.below(26));
                    name.push(LETTERS[a.min(b) as usize] as char);
                    left -= 1;
                }
            }
            let size = format!("{} KB", 100 + rng.below(900));
            let kind = rng.below(8) as usize;
            File {
                name: name.into(),
                size: size.into(),
                kind,
                state: rng.below(3) as usize,
            }
        })
        .collect()
}

/// Which of GPUI's ways builds the screen.
#[derive(Clone, Copy, PartialEq)]
enum Kind {
    /// `uniform_list`: measures one row and takes all others to be as tall.
    Uniform,
    /// `list`: measures every row it draws, as `ui.list` does.
    Any,
    /// A cached view for each line of cells.
    Cached,
}

struct Browser {
    files: Vec<File>,
    shown: Vec<u32>,
    find: Entity<TextInput>,
    picked: usize,
    kind: Kind,
    uniform: UniformListScrollHandle,
    any: ListState,
    renders: usize,
}

impl Browser {
    fn new(kind: Kind, window: &mut Window, cx: &mut Context<Self>) -> Self {
        let find = cx.new(|cx| TextInput {
            focus_handle: cx.focus_handle(),
            content: "".into(),
            placeholder: "Search".into(),
            selected_range: 0..0,
            selection_reversed: false,
            marked_range: None,
            last_layout: None,
            last_bounds: None,
            is_selecting: false,
        });
        let focus = find.read(cx).focus_handle.clone();
        window.focus(&focus, cx);
        let mut seen: SharedString = "".into();
        cx.observe(&find, move |me: &mut Self, find, cx| {
            let text = find.read(cx).content.clone();
            if text != seen {
                me.shown = filter(&me.files, &text);
                me.any.reset(me.shown.len());
                seen = text;
            }
            cx.notify();
        })
        .detach();
        let files = files();
        let shown = filter(&files, "");
        Self {
            files,
            shown,
            find,
            picked: usize::MAX,
            kind,
            uniform: UniformListScrollHandle::new(),
            // As much above and below the viewport as `ui.list` draws: a quarter of its height.
            any: ListState::new(FILES, ListAlignment::Top, px(240.)),
            renders: 0,
        }
    }

    fn row(&self, i: usize, cx: &mut Context<Self>) -> Stateful<Div> {
        let id = self.shown[i] as usize;
        let file = &self.files[id];
        div()
            .id(id)
            .flex()
            .flex_row()
            .items_center()
            .w_full()
            .h(px(32.))
            .px(px(12.))
            .gap(px(12.))
            .when(self.picked == id, |row| row.bg(rgb(RAISED)))
            .hover(|style| style.bg(rgb(RAISED)))
            .on_click(cx.listener(move |me, _, _, cx| {
                me.picked = id;
                cx.notify();
            }))
            .child(
                div()
                    .flex_none()
                    .size(px(16.))
                    .rounded(px(4.))
                    .bg(rgb(TINTS[file.kind])),
            )
            .child(div().flex_1().child(file.name.clone()))
            .child(
                div()
                    .flex_none()
                    .w(px(80.))
                    .text_color(rgb(FAINT))
                    .child(file.size.clone()),
            )
            .child(div().flex_none().w(px(80.)).child(STATES[file.state]))
    }
}

/// The work of the application, the same in both programs. Counted apart.
#[inline(never)]
fn filter(files: &[File], text: &str) -> Vec<u32> {
    (0..files.len() as u32)
        .filter(|&i| files[i as usize].name.contains(text))
        .collect()
}

impl Render for Browser {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        self.renders += 1;
        let count = self.shown.len();
        root()
            .child(
                div()
                    .flex_none()
                    .w_full()
                    .h(px(40.))
                    .px(px(12.))
                    .py(px(3.))
                    .child(self.find.clone()),
            )
            .child(match self.kind {
                Kind::Uniform => uniform_list(
                    "files",
                    count,
                    cx.processor(|me, range: Range<usize>, _, cx| {
                        range.map(|i| me.row(i, cx)).collect()
                    }),
                )
                .track_scroll(&self.uniform)
                .flex_1()
                .into_any_element(),
                _ => list(
                    self.any.clone(),
                    cx.processor(|me, i: usize, _, cx| me.row(i, cx).into_any_element()),
                )
                .flex_1()
                .into_any_element(),
            })
    }
}

struct Cells {
    values: Vec<u64>,
    turn: usize,
    renders: usize,
}

impl Cells {
    fn new(lines: usize) -> Self {
        let count = COLUMNS * lines;
        Self {
            values: (0..count).map(|i| Self::value(0, i, count)).collect(),
            turn: 0,
            renders: 0,
        }
    }

    /// Always six digits. `count` is how many numbers the screen shows, and none comes twice in the turns of a case.
    fn value(turn: usize, i: usize, count: usize) -> u64 {
        ((turn * count + i) as u64 * 7919) % 900_000 + 100_000
    }
}

fn root() -> Div {
    div()
        .flex()
        .flex_col()
        .size_full()
        .bg(rgb(PANEL))
        .font_family("Inter")
        .text_size(px(14.))
        .line_height(px(21.))
        .text_color(rgb(TEXT))
}

fn cells(values: &[u64], line: usize, turn: usize) -> Div {
    div()
        .flex()
        .flex_row()
        .flex_none()
        .gap(px(GAP))
        .children((0..COLUMNS).map(|column| {
            div()
                .flex()
                .flex_none()
                .items_center()
                .justify_center()
                .w(px(56.))
                .h(px(LINE))
                .bg(rgb(TINTS[(line * COLUMNS + column + turn) % 8]))
                .child(values[column].to_string())
        }))
}

impl Render for Cells {
    fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
        self.renders += 1;
        root().gap(px(GAP)).children(
            self.values
                .chunks(COLUMNS)
                .enumerate()
                .map(|(line, values)| cells(values, line, self.turn)),
        )
    }
}

/// The cells once more, with a view for each line that GPUI keeps until the line changes.
struct Lines(Vec<Entity<Line>>);

impl Lines {
    fn new(lines: usize, cx: &mut App) -> Self {
        let count = COLUMNS * lines;
        Self(
            (0..lines)
                .map(|line| {
                    let values = (0..COLUMNS)
                        .map(|i| Cells::value(0, line * COLUMNS + i, count))
                        .collect();
                    cx.new(|_| Line {
                        values,
                        line,
                        turn: 0,
                    })
                })
                .collect(),
        )
    }
}

struct Line {
    values: Vec<u64>,
    line: usize,
    turn: usize,
}

impl Render for Line {
    fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
        cells(&self.values, self.line, self.turn)
    }
}

impl Render for Lines {
    fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
        let style = || StyleRefinement::default().flex_none().w_full().h(px(LINE));
        root()
            .gap(px(GAP))
            .children(self.0.iter().map(|line| line.clone().cached(style())))
    }
}

#[derive(Clone)]
enum Screen {
    Browser(Entity<Browser>),
    Cells(Entity<Cells>),
    Lines(Entity<Lines>),
}

/// The font of the screens and the keys of the field.
fn prepare(cx: &mut App) {
    cx.text_system()
        .add_fonts(vec![Cow::Borrowed(
            include_bytes!("Inter-Regular.ttf").as_slice(),
        )])
        .unwrap();
    cx.bind_keys([
        KeyBinding::new("backspace", Backspace, None),
        KeyBinding::new("delete", Delete, None),
        KeyBinding::new("left", Left, None),
        KeyBinding::new("right", Right, None),
        KeyBinding::new("shift-left", SelectLeft, None),
        KeyBinding::new("shift-right", SelectRight, None),
        KeyBinding::new("ctrl-a", SelectAll, None),
        KeyBinding::new("ctrl-v", Paste, None),
        KeyBinding::new("ctrl-c", Copy, None),
        KeyBinding::new("ctrl-x", Cut, None),
        KeyBinding::new("home", Home, None),
        KeyBinding::new("end", End, None),
    ]);
}

struct Rig {
    case: &'static str,
    screen: Screen,
    window: AnyWindowHandle,
    cx: TestAppContext,
}

#[derive(Clone, Copy)]
struct Case {
    name: &'static str,
    steps: usize,
    /// Lines of cells. Without any the window shows the list.
    lines: usize,
}

impl Case {
    /// Higher than usual if the cells need it.
    fn height(self) -> f32 {
        (self.lines as f32 * (LINE + GAP)).max(1000.)
    }
}

/// The same names and steps as in `main.blood`.
const CASES: [Case; 10] = [
    Case {
        name: "wheel",
        steps: 120,
        lines: 0,
    },
    Case {
        name: "back",
        steps: 120,
        lines: 0,
    },
    Case {
        name: "jump",
        steps: 60,
        lines: 0,
    },
    Case {
        name: "type",
        steps: 60,
        lines: 0,
    },
    Case {
        name: "hover",
        steps: 60,
        lines: 0,
    },
    Case {
        name: "cells",
        steps: 60,
        lines: 25,
    },
    Case {
        name: "tints",
        steps: 60,
        lines: 25,
    },
    Case {
        name: "one",
        steps: 60,
        lines: 25,
    },
    Case {
        name: "one-2k",
        steps: 60,
        lines: 100,
    },
    Case {
        name: "one-5k",
        steps: 60,
        lines: 250,
    },
];

/// The steps to run before those that count, at places and with numbers that those do not use.
fn warm_steps(case: &str) -> Range<usize> {
    match case {
        "type" => 0..12,
        "back" => 0..80,
        _ => 1000..1080,
    }
}

fn point_at(y: f32, window: &mut Window, cx: &mut App) {
    let event = MouseMoveEvent {
        position: point(px(600.), px(y)),
        pressed_button: None,
        modifiers: Modifiers::default(),
    };
    window.dispatch_event(PlatformInput::MouseMove(event), cx);
}

fn wheel(dy: f32, window: &mut Window, cx: &mut App) {
    let event = ScrollEvent {
        position: point(px(600.), px(500.)),
        delta: ScrollDelta::Pixels(point(px(0.), px(dy))),
        modifiers: Modifiers::default(),
        touch_phase: Default::default(),
        source: Default::default(),
    };
    window.dispatch_event(PlatformInput::Scroll(event), cx);
}

/// Step `i` of a case, up to the frame that it asks for.
fn act(case: &str, screen: &Screen, i: usize, window: &mut Window, cx: &mut App) {
    match (case, screen) {
        ("wheel", _) => wheel(-60., window, cx),
        ("back", _) => wheel(if i % 40 >= 20 { 60. } else { -60. }, window, cx),
        ("jump", Screen::Browser(view)) => {
            let far = (i * 3_819 + 1_100) % (FILES - 40);
            view.update(cx, |me, cx| {
                match me.kind {
                    Kind::Uniform => me.uniform.scroll_to_item(far, ScrollStrategy::Top),
                    _ => me.any.scroll_to(ListOffset {
                        item_ix: far,
                        offset_in_item: px(0.),
                    }),
                }
                cx.notify();
            });
        }
        ("hover", _) => point_at((72 + 32 * (i % 16)) as f32, window, cx),
        ("type", _) => {
            let turn = i % 6;
            let key = if turn < 3 {
                ["e", "t", "a"][turn]
            } else {
                "backspace"
            };
            let keystroke = Keystroke {
                modifiers: Modifiers::default(),
                key: key.into(),
                key_char: (turn < 3).then(|| key.into()),
            };
            window.dispatch_keystroke(keystroke, cx);
        }
        (case, Screen::Cells(view)) => view.update(cx, |me, cx| {
            match case {
                "cells" => {
                    me.turn = i;
                    let count = me.values.len();
                    for (k, value) in me.values.iter_mut().enumerate() {
                        *value = Cells::value(i, k, count);
                    }
                }
                "tints" => me.turn = i,
                _ => {
                    let count = me.values.len();
                    me.values[i * 37 % count] = Cells::value(i, 0, count);
                }
            }
            cx.notify();
        }),
        (case, Screen::Lines(view)) => {
            let lines = view.read(cx).0.clone();
            let count = COLUMNS * lines.len();
            let changed = i * 37 % count;
            for (k, line) in lines.iter().enumerate() {
                if case.starts_with("one") && k != changed / COLUMNS {
                    continue;
                }
                line.update(cx, |me, cx| {
                    match case {
                        "cells" => {
                            me.turn = i;
                            for (c, value) in me.values.iter_mut().enumerate() {
                                *value = Cells::value(i, k * COLUMNS + c, count);
                            }
                        }
                        "tints" => me.turn = i,
                        _ => me.values[changed % COLUMNS] = Cells::value(i, 0, count),
                    }
                    cx.notify();
                });
            }
        }
        (case, _) => panic!("no case {case}"),
    }
}

/// What is on the screen, to compare with the other program.
fn describe(screen: &Screen, window: &Window, cx: &App) -> String {
    let rows = match screen {
        Screen::Browser(view) => {
            let me = view.read(cx);
            let top = match me.kind {
                Kind::Uniform => {
                    let y = -f32::from(me.uniform.0.borrow().base_handle.offset().y);
                    format!("{} + {}", (y / 32.) as usize, y % 32.)
                }
                _ => {
                    let top = me.any.logical_scroll_top();
                    format!("{} + {}", top.item_ix, f32::from(top.offset_in_item))
                }
            };
            format!("{} rows, top {top}", me.shown.len())
        }
        Screen::Cells(view) => format!("first {}", view.read(cx).values[0]),
        Screen::Lines(view) => format!("first {}", view.read(cx).0[0].read(cx).values[0]),
    };
    let scene = window.ichor_scene();
    let glyphs = scene.monochrome_sprites.len() + scene.subpixel_sprites.len();
    format!(
        "{rows}, {} boxes, {glyphs} glyphs, {} draws",
        scene.quads.len(),
        scene.batches().count()
    )
}

impl Rig {
    fn new(case: Case, kind: Kind) -> Self {
        let builder =
            TestAppContext::builder().with_text_system(gpui_platform::current_text_system());
        #[cfg(target_os = "macos")]
        let builder = builder.with_renderer_factory(gpui_platform::current_headless_renderer);
        let mut cx = builder.build();
        cx.update(prepare);
        let extent = size(px(1200.), px(case.height()));
        let (screen, window) = if kind == Kind::Cached {
            let window = cx.open_window(extent, |_, cx| Lines::new(case.lines, cx));
            (Screen::Lines(window.entity(&cx).unwrap()), window.into())
        } else if case.lines > 0 {
            let window = cx.open_window(extent, |_, _| Cells::new(case.lines));
            (Screen::Cells(window.entity(&cx).unwrap()), window.into())
        } else {
            let window = cx.open_window(extent, |window, cx| Browser::new(kind, window, cx));
            (Screen::Browser(window.entity(&cx).unwrap()), window.into())
        };
        let mut rig = Self {
            case: case.name,
            screen,
            window,
            cx,
        };
        rig.settle();
        rig.window
            .update(&mut rig.cx, |_, window, cx| point_at(500., window, cx))
            .unwrap();
        rig.settle();
        for i in warm_steps(case.name) {
            rig.step(i);
        }
        rig
    }

    /// Runs what the scheduler has left and the frames it asks for.
    fn settle(&mut self) {
        for _ in 0..4 {
            self.cx.run_until_parked_with_frame();
        }
    }

    /// What happened: an event, or new data.
    #[inline(never)]
    fn phase_input(&mut self, i: usize) {
        let (case, screen) = (self.case, &self.screen);
        self.window
            .update(&mut self.cx, |_, window, cx| {
                act(case, screen, i, window, cx)
            })
            .unwrap();
    }

    /// The frame that the event asked for, up to a sorted scene. Presenting it throws it away.
    #[inline(never)]
    fn phase_scene(&mut self) {
        assert!(self.cx.run_frame(), "nothing asked for a frame");
    }

    /// Groups the scene into draw calls, which a renderer does as it draws.
    #[inline(never)]
    fn phase_batches(&mut self) -> usize {
        self.window
            .update(&mut self.cx, |_, window, _| {
                window.ichor_scene().batches().count()
            })
            .unwrap()
    }

    fn step(&mut self, i: usize) {
        self.phase_input(i);
        self.phase_scene();
        black_box(self.phase_batches());
        self.rest();
    }

    /// Tasks that are left when the picture is finished. Not part of the time.
    fn rest(&mut self) {
        self.cx.run_until_parked();
    }

    fn renders(&self) -> usize {
        self.cx.read(|cx| match &self.screen {
            Screen::Browser(view) => view.read(cx).renders,
            Screen::Cells(view) => view.read(cx).renders,
            Screen::Lines(_) => 0,
        })
    }

    fn describe(&mut self) -> String {
        let screen = &self.screen;
        self.window
            .update(&mut self.cx, |_, window, cx| describe(screen, window, cx))
            .unwrap()
    }
}

// Callgrind collects inside these, which the steps before those that count do not call.

#[inline(never)]
fn counted_input(rig: &mut Rig, i: usize) {
    rig.phase_input(i)
}

#[inline(never)]
fn counted_scene(rig: &mut Rig) {
    rig.phase_scene()
}

#[inline(never)]
fn counted_batches(rig: &mut Rig) -> usize {
    rig.phase_batches()
}

#[inline(never)]
fn counted_rest(rig: &mut Rig) {
    rig.rest()
}

#[inline(never)]
fn counted_filter(files: &[File], text: &str) -> usize {
    filter(files, text).len()
}

fn at(sorted: &[u64], percent: usize) -> String {
    let ns = sorted[(sorted.len() - 1) * percent / 100];
    format!("{:.1}", ns as f64 / 1000.)
}

#[cfg(target_os = "macos")]
include!("mac.rs");

fn main() {
    assert!(!cfg!(debug_assertions));
    #[cfg(target_os = "macos")]
    return on_a_mac();
    #[cfg(not(target_os = "macos"))]
    on_linux();
}

fn on_linux() {
    let args: Vec<String> = std::env::args()
        .skip(1)
        .filter(|a| a != "--bench")
        .collect();
    let kind = match args.first().map(String::as_str) {
        Some("any") => Kind::Any,
        Some("cached") => Kind::Cached,
        _ => Kind::Uniform,
    };
    let counting = args.get(1).is_some_and(|a| a == "count");
    let only = args.last().filter(|a| CASES.iter().any(|c| c.name == **a));
    if counting && args.last().is_some_and(|a| a == "filter") {
        let files = files();
        for text in ["e", "et", "eta", "et", "e", ""] {
            black_box(counted_filter(&files, text));
        }
        println!("6 steps; what the keys of `type` filter");
        return;
    }
    if !counting {
        println!(
            "  case     mean   median      p95    worst    input    scene  batches  allocs renders"
        );
    }
    for case in CASES {
        let is_cells = case.lines > 0;
        if only.is_some_and(|name| name != case.name)
            || (kind == Kind::Any && is_cells)
            || (kind == Kind::Cached && !is_cells)
        {
            continue;
        }
        if counting {
            let mut rig = Rig::new(case, kind);
            for i in 0..case.steps {
                counted_input(&mut rig, i);
                counted_scene(&mut rig);
                black_box(counted_batches(&mut rig));
                counted_rest(&mut rig);
            }
            println!("{} steps; {}", case.steps, rig.describe());
            continue;
        }
        let mut parts = vec![[u64::MAX; 3]; case.steps];
        let (mut allocs, mut renders, mut shows) = (0, 0, String::new());
        for rep in 0..REPS {
            let mut rig = Rig::new(case, kind);
            let ran = rig.renders();
            let mut made = 0;
            for (i, best) in parts.iter_mut().enumerate() {
                let before = ALLOCS.load(Relaxed);
                let t0 = Instant::now();
                rig.phase_input(i);
                let t1 = Instant::now();
                rig.phase_scene();
                let t2 = Instant::now();
                black_box(rig.phase_batches());
                let t3 = Instant::now();
                made += ALLOCS.load(Relaxed) - before;
                for (best, time) in best.iter_mut().zip([t1 - t0, t2 - t1, t3 - t2]) {
                    *best = (*best).min(time.as_nanos() as u64);
                }
                rig.rest();
            }
            if rep == 0 {
                (allocs, renders, shows) = (made, rig.renders() - ran, rig.describe());
            }
        }
        let sorted = |of: &dyn Fn(&[u64; 3]) -> u64| {
            let mut all: Vec<u64> = parts.iter().map(of).collect();
            all.sort();
            all
        };
        let total = sorted(&|p| p.iter().sum());
        println!(
            "{:>6}{:>9.1}{:>9}{:>9}{:>9}{:>9}{:>9}{:>9}{:>8}{:>8.2}  {shows}",
            case.name,
            total.iter().sum::<u64>() as f64 / 1000. / case.steps as f64,
            at(&total, 50),
            at(&total, 95),
            at(&total, 100),
            at(&sorted(&|p| p[0]), 50),
            at(&sorted(&|p| p[1]), 50),
            at(&sorted(&|p| p[2]), 50),
            allocs / case.steps as u64,
            renders as f64 / case.steps as f64,
        );
    }
}
