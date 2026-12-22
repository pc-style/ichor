# What Blood 0.0.19 refuses where GPUI leans on Rust

Each snippet is a whole file of a package with the manifest `Package { name: "probe" }`. The line above it is what `blood test` says.

## A closure in a local

`unsupported closure: a closure is second-class`

```blood
namespace probe
test "t" {
    let f = { x: u64 => x + 1 }
    assert f(1) == 2
}
```

## A closure in a field

`unsupported closure: a closure is second-class`

```blood
namespace probe
struct Button { on_click: (mut u64) -> () }
fn press(b: Button, mut n: u64) { b.on_click(mut n) }
test "t" {
    let n: u64 = 0
    press(Button { on_click: { mut x: u64 => x += 1 } }, mut n)
    assert n == 1
}
```

## A closure in a list

`unsupported closure: a closure is second-class`

```blood
namespace probe
fn keep(mut v: Vec<u64 -> u64>, f: u64 -> u64) { v.push(f) }
test "t" {
    let v: Vec<u64 -> u64> = []
    keep(mut v, { x => x + 1 })
    assert v.len() == 1
}
```

## A capturing closure as an fn value

`unsupported closure: a closure is second-class`

```blood
namespace probe
struct Handler { run: fn(u64) -> u64 }
test "t" {
    let k: u64 = 3
    let h = Handler { run: { x: u64 => x + k } }
    let run = h.run
    assert run(1) == 4
}
```

## A function with needs as an fn value

`second_class_closure`: cannot pass a named `fn` that declares `needs { ... }`

```blood
namespace probe
struct Handler { run: fn(u64) -> u64 }
fn clocked(x: u64) -> u64 needs { std.sys.Clock } { x + std.sys.Clock.now().to_u64() }
test "t" { provide { std.sys.Clock.Fixed } {
    let h = Handler { run: clocked }
    let run = h.run
    assert run(1) == 1
} }
```

## An fn type with needs

`syntax_error`: expected comma, newline or `}`

```blood
namespace probe
struct Handler { run: fn(u64) -> u64 needs { std.sys.Clock } }
fn clocked(x: u64) -> u64 needs { std.sys.Clock } { x + 1 }
test "t" { provide { std.sys.Clock.Fixed } {
    let h = Handler { run: clocked }
    let run = h.run
    assert run(1) == 2
} }
```

## A trait object

`unsupported_type`: Blood has no trait objects yet

```blood
namespace probe
trait View { fn event(mut v: Self, e: u64); }
struct Slot { view: Box<dyn View> }
fn go(mut s: Slot) { () }
test "t" { assert true }
```

## An item and its table lent at once

`aliased_call_arguments`: argument 2 uses the same place argument 1 lends `mut`

```blood
namespace probe
struct Table { items: Vec<u64> }
fn edit(mut item: u64, mut t: Table) { item += t.items.len() }
test "t" {
    let t = Table { items: [1, 2] }
    edit(mut t.items[0], mut t)
    assert t.items[0] == 3
}
```

## A recursive generic predicate

`unsupported link: generic_in_concrete`

```blood
namespace probe
@derive(Copy, Eq) enum Ctx { A, B }
enum When<C> { Is(C), Not(When<C>), Both(When<C>, When<C>) }
fn holds<C: std.Eq>(w: When<C>, c: C) -> bool {
    match w {
        .Is(x) => x == c
        .Not(a) => !holds<C>(a, c)
        .Both(a, b) => holds<C>(a, c) && holds<C>(b, c)
    }
}
test "t" {
    let w: When<Ctx> = When<Ctx>.Not(When<Ctx>.Is(Ctx.A))
    assert holds<Ctx>(w, Ctx.B)
}
```

## A generic operation in a service

`not_built_yet`: service

```blood
namespace probe
service Ui { fn action<A: std.Eq>(a: A) -> bool; }
layer Ui.No: Ui { fn action<A: std.Eq>(a: A) -> bool { a == a } }
test "t" { provide { Ui.No } { assert Ui.action(3u64) } }
```

## A generic service

`syntax_error`: expected `{`, found `<`

```blood
namespace probe
service Acts<A> { fn is(a: A) -> bool; }
layer Acts.Seven: Acts<u64> { fn is(a: u64) -> bool { a == 7 } }
test "t" { provide { Acts.Seven } { assert Acts.is(7) } }
```

## A generic layer

`syntax_error`: expected `:`, found `<`

```blood
namespace probe
service Ui { fn tag(raw: u32) -> bool; }
layer Ui.Of<T>(move xs: Vec<T>): Ui { fn tag(raw: u32) -> bool { xs.len() > 0 } }
test "t" { provide { Ui.Of<u64>([3]) } { assert Ui.tag(1) } }
```
