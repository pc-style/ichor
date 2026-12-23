// The part of `gpui.rs` that runs only on a Mac: it notes when each step begins and when its event is handled.
// `probe.m` notes the rest, and `lab/perf-gpui-mac` puts the two together.

use gpui::{WindowBounds, WindowOptions};

/// Steps in a window. Every case repeats itself within them.
const FRAMES: usize = 480;
/// Of a window that fits on the display of a Mac satellite, which has 1280 by 800 points.
const HEIGHT: f32 = 640.;

unsafe extern "C" {
    fn clock_gettime_nsec_np(clock: i32) -> u64;
}

/// The clock of the probe and of the display, `CLOCK_UPTIME_RAW`.
fn now() -> u64 {
    unsafe { clock_gettime_nsec_np(8) }
}

fn on_a_mac() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let [mode, way, name, log] = args.as_slice() else {
        panic!("usage: offscreen|window uniform|any|cached CASE LOG");
    };
    let kind = match way.as_str() {
        "any" => Kind::Any,
        "cached" => Kind::Cached,
        _ => Kind::Uniform,
    };
    let case = CASES.into_iter().find(|c| c.name == *name).unwrap();
    match mode.as_str() {
        "window" => in_a_window(case, kind, log.clone()),
        _ => offscreen(case, kind, log),
    }
}

fn offscreen(case: Case, kind: Kind, log: &str) {
    let (mut marks, mut shows) = (String::new(), String::new());
    for rep in 0..REPS {
        let mut rig = Rig::new(case, kind);
        for i in 0..case.steps {
            let start = now();
            rig.phase_input(i);
            let handled = now();
            rig.phase_scene();
            marks += &format!("step {rep} {i} {start} {handled} {}\n", now());
            rig.rest();
        }
        shows = rig.describe();
    }
    std::fs::write(log, format!("{shows}\n{marks}")).unwrap();
}

struct Drive {
    case: Case,
    screen: Screen,
    /// The steps to come, and which of them count.
    steps: Vec<(usize, bool)>,
    marks: String,
    log: String,
}

impl Drive {
    /// Runs at the start of a frame, which then draws and shows what this step changed.
    fn tick(mut self, window: &mut Window, cx: &mut App) {
        let Some((i, counts)) = self.steps.pop() else {
            let extent = window.viewport_size();
            let shows = format!(
                "{}, window {} x {} at {}, active {}",
                describe(&self.screen, window, cx),
                f32::from(extent.width),
                f32::from(extent.height),
                window.scale_factor(),
                window.is_window_active(),
            );
            std::fs::write(&self.log, format!("{shows}\n{}", self.marks)).unwrap();
            cx.quit();
            return;
        };
        let start = now();
        act(self.case.name, &self.screen, i, window, cx);
        let handled = now();
        if counts {
            self.marks += &format!("step 0 {i} {start} {handled} {handled}\n");
        }
        window.on_next_frame(move |window, cx| self.tick(window, cx));
    }
}

fn in_a_window(case: Case, kind: Kind, log: String) {
    gpui_platform::application().run(move |cx| {
        prepare(cx);
        if kind == Kind::Cached {
            open(
                case,
                log,
                Screen::Lines,
                move |_, cx| cx.new(|cx| Lines::new(case.lines, cx)),
                cx,
            );
        } else if case.lines > 0 {
            open(
                case,
                log,
                Screen::Cells,
                move |_, cx| cx.new(|_| Cells::new(case.lines)),
                cx,
            );
        } else {
            open(
                case,
                log,
                Screen::Browser,
                move |window, cx| cx.new(|cx| Browser::new(kind, window, cx)),
                cx,
            );
        }
        cx.activate(true);
    });
}

fn open<V: Render>(
    case: Case,
    log: String,
    screen: fn(Entity<V>) -> Screen,
    make: impl FnOnce(&mut Window, &mut App) -> Entity<V> + 'static,
    cx: &mut App,
) {
    // With the title bar, unlike in Ichor.
    let extent = size(px(1200.), px(HEIGHT + 32.));
    let bounds = Bounds::centered(None, extent, cx);
    let options = WindowOptions {
        window_bounds: Some(WindowBounds::Windowed(bounds)),
        // GPUI draws 30 times a second in a window that is not in front. Ichor has no such limit.
        inactive_frame_interval: None,
        low_power_frame_interval: None,
        thermal_frame_interval: None,
        ..Default::default()
    };
    cx.open_window(options, move |window, cx| {
        let view = make(window, cx);
        let mut steps: Vec<_> = warm_steps(case.name).map(|i| (i, false)).collect();
        steps.extend((0..FRAMES).map(|i| (i, true)));
        steps.reverse();
        let drive = Drive {
            case,
            screen: screen(view.clone()),
            steps,
            marks: String::new(),
            log,
        };
        window.on_next_frame(move |window, cx| {
            point_at(500., window, cx);
            window.on_next_frame(move |window, cx| drive.tick(window, cx));
        });
        view
    })
    .detach_and_log_err(cx);
}
