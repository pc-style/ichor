//! Probes behind research/03-gpui.md. Copy to `crates/gpui/src/ichor_probe.rs` in GPUI at 3a887c8,
//! add `#[cfg(test)] mod ichor_probe;` at the end of `gpui.rs` (earlier breaks its macros), and run
//! `cargo test -p gpui --lib ichor_probe -- --nocapture --test-threads=1`.
use crate::{
    self as gpui, AppContext as _, Context, Entity, FocusHandle, HitboxBehavior,
    InteractiveElement as _, IntoElement, KeyBinding, KeyContext, Keymap, Keystroke, Modifiers,
    MouseButton, MouseMoveEvent, ParentElement as _, Render, StatefulInteractiveElement as _,
    StyleRefinement, Styled as _, TestAppContext, Window, actions, canvas, div, point, px,
};
use std::{cell::Cell, rc::Rc};

actions!(ichor_probe, [Exact, Longer]);

type Count = Rc<Cell<usize>>;

fn bump(count: &Count) {
    count.set(count.get() + 1)
}

/// A cached view that counts its renders and stacks cached children.
struct Node {
    renders: Count,
    children: Vec<Entity<Node>>,
    hover: bool,
}

impl Render for Node {
    fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
        bump(&self.renders);
        let row = || StyleRefinement::default().w_full().h(px(40.));
        let mut body = div().id("body").size_full().flex().flex_col();
        if self.hover {
            body = body.hover(|style| style.bg(crate::red()));
        }
        body.children(self.children.iter().map(|child| child.clone().cached(row())))
    }
}

struct Root {
    child: Entity<Node>,
    handle: FocusHandle,
}

impl Render for Root {
    fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
        div()
            .size_full()
            .track_focus(&self.handle)
            .child(self.child.clone().cached(StyleRefinement::default().size_full()))
    }
}

/// root > trunk > [leaf (hover style), sibling, sibling]
fn tree(cx: &mut TestAppContext) -> (Vec<Count>, Entity<Root>, Entity<Node>, crate::VisualTestContext) {
    let counts: Vec<Count> = (0..4).map(|_| Count::default()).collect();
    let made = counts.clone();
    let leaf = Rc::new(std::cell::RefCell::new(None));
    let slot = leaf.clone();
    let (root, cx) = cx.add_window_view(move |_, cx| {
        let mut node = |ix: usize, children, hover| {
            let renders = made[ix].clone();
            cx.new(|_| Node { renders, children, hover })
        };
        let leaf = node(1, vec![], true);
        slot.replace(Some(leaf.clone()));
        let children = vec![leaf, node(2, vec![], false), node(3, vec![], false)];
        let child = node(0, children, false);
        Root { child, handle: cx.focus_handle() }
    });
    let leaf = leaf.borrow().clone().unwrap();
    (counts, root, leaf, cx)
}

fn take(counts: &[Count]) -> Vec<usize> {
    counts.iter().map(|count| count.replace(0)).collect()
}

#[gpui::test]
fn what_each_change_renders(cx: &mut TestAppContext) {
    let (counts, root, leaf, mut cx) = tree(cx);
    cx.run_until_parked_with_frame();
    println!("first frame            [trunk, leaf, sib, sib] = {:?}", take(&counts));
    leaf.update(&mut cx, |_, cx| cx.notify());
    cx.run_until_parked_with_frame();
    println!("notify(leaf)           [trunk, leaf, sib, sib] = {:?}", take(&counts));
    cx.simulate_mouse_move(point(px(5.), px(100.)), None, Modifiers::none());
    cx.run_until_parked_with_frame();
    take(&counts);
    cx.simulate_mouse_move(point(px(5.), px(5.)), None, Modifiers::none());
    cx.run_until_parked_with_frame();
    println!("pointer enters leaf    [trunk, leaf, sib, sib] = {:?}", take(&counts));
    let handle = root.read_with(&cx, |root, _| root.handle.clone());
    cx.update(|window, cx| window.focus(&handle, cx));
    cx.run_until_parked_with_frame();
    println!("focus moves            [trunk, leaf, sib, sib] = {:?}", take(&counts));
    cx.simulate_keystrokes("a");
    cx.run_until_parked_with_frame();
    println!("key after mouse        [trunk, leaf, sib, sib] = {:?}", take(&counts));
    cx.simulate_mouse_move(point(px(5.), px(6.)), None, Modifiers::none());
    cx.run_until_parked_with_frame();
    println!("mouse after key        [trunk, leaf, sib, sib] = {:?}", take(&counts));
}

#[gpui::test]
fn screen_reader_disables_caching(cx: &mut TestAppContext) {
    let (counts, _, leaf, mut cx) = tree(cx);
    cx.simulate_accessibility_activation();
    cx.run_until_parked_with_frame();
    take(&counts);
    leaf.update(&mut cx, |_, cx| cx.notify());
    cx.run_until_parked_with_frame();
    println!("notify(leaf) with a11y [trunk, leaf, sib, sib] = {:?}", take(&counts));
}

/// A thumb that captures the pointer on press and redraws while it is dragged.
struct Thumb {
    moves: Count,
}

impl Render for Thumb {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let moves = self.moves.clone();
        let this = cx.entity();
        canvas(
            |bounds, window, _| {
                let mut thumb = bounds;
                thumb.size = crate::size(px(20.), px(20.));
                window.insert_hitbox(thumb, HitboxBehavior::Normal)
            },
            move |_, hitbox, window, _| {
                let pressed = hitbox.clone();
                window.on_mouse_event(move |_: &crate::MouseDownEvent, phase, window, _| {
                    if phase.bubble() && pressed.is_hovered(window) {
                        window.capture_pointer(pressed.id);
                    }
                });
                window.on_mouse_event(move |_: &MouseMoveEvent, phase, window, cx| {
                    if phase.bubble() && hitbox.is_hovered(window) {
                        bump(&moves);
                        this.update(cx, |_, cx| cx.notify());
                    }
                });
            },
        )
        .size_full()
    }
}

#[gpui::test]
fn capture_is_lost_when_the_view_redraws(cx: &mut TestAppContext) {
    let moves = Count::default();
    let (_, mut cx) = cx.add_window_view({
        let moves = moves.clone();
        move |_, _| Thumb { moves }
    });
    cx.run_until_parked_with_frame();
    cx.simulate_mouse_down(point(px(5.), px(5.)), MouseButton::Left, Modifiers::none());
    for x in [100., 110., 120., 130.] {
        cx.simulate_mouse_move(point(px(x), px(5.)), MouseButton::Left, Modifiers::none());
        cx.run_until_parked_with_frame();
    }
    let captured = cx.update(|window, _| window.captured_hitbox().is_some());
    println!("4 captured moves, window still says captured={captured}, delivered = {}", moves.get());
}

struct Many {
    calls: Count,
}

impl Render for Many {
    fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
        div().size_full().flex().flex_col().children((0..1000).map(|_| {
            let calls = self.calls.clone();
            canvas(|_, _, _| (), move |_, _, window, _| {
                window.on_mouse_event(move |_: &MouseMoveEvent, _, _, _| bump(&calls))
            })
            .h(px(1.))
        }))
    }
}

#[gpui::test]
fn every_listener_runs_for_every_move(cx: &mut TestAppContext) {
    let calls = Count::default();
    let (_, mut cx) = cx.add_window_view({
        let calls = calls.clone();
        move |_, _| Many { calls }
    });
    cx.run_until_parked_with_frame();
    calls.set(0);
    cx.simulate_mouse_move(point(px(5.), px(5.)), None, Modifiers::none());
    println!("1000 elements, 1 move, listener calls = {}", calls.get());
}

#[test]
fn a_shallow_chord_delays_a_deep_binding() {
    let stack = [KeyContext::parse("Workspace").unwrap(), KeyContext::parse("Editor").unwrap()];
    let key = [Keystroke::parse("ctrl-k").unwrap()];
    for deep_first in [true, false] {
        let deep = KeyBinding::new("ctrl-k", Exact, Some("Editor"));
        let shallow = KeyBinding::new("ctrl-k left", Longer, Some("Workspace"));
        let keymap = Keymap::new(if deep_first { vec![deep, shallow] } else { vec![shallow, deep] });
        let (bindings, pending) = keymap.bindings_for_input(&key, &stack);
        println!("deep_first={deep_first}: exact={} waits={pending}", bindings.len());
    }
}
