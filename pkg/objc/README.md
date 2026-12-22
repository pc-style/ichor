# objc

A copy of Blood's `pkg/objc` at `anomalyco/blood` revision `e586e2d8076a789720155edb95ad0f23c80dc050` (0.0.19), under its MIT license in `LICENSE`.

It is copied because its class builder needs `std.Unsafe`, which Blood refuses to a fetched dependency. The package keeps the name `objc` because the compiler knows some of its types by that name.

Left out: `block.blood`, `weak.blood` and the tests. The files that are here are unchanged, so an update is a new copy.
