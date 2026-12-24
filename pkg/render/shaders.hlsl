// The shaders for Direct3D 11 and Vulkan. The functions repeat `shape.blood` and `cpu.blood` name for name, as those
// in `shader.blood` do for Metal. The structs are written by hand, because shader model 5 has no 16-bit numbers and no
// enums with fields, and a test holds them against Blood's layout.
//
// Direct3D leaves the first instance of a draw call out of SV_InstanceID and Vulkan adds it, so every call starts at
// instance 0 and `pass_first` says where its slots begin.

// Two 16-bit numbers in each, the first one in the low half.
struct PixelBox { uint xy0; uint xy1; };
struct Tile { uint uv; uint wh; };
struct Corners { float tl; float tr; float br; float bl; };
struct Edges { float top; float right; float bottom; float left; };
struct Transform { float a; float b; float c; float d; float tx; float ty; };
struct Slot { uint index; float opacity; PixelBox pixels; };
struct ScopeRow { Transform to_window; Transform to_local; uint clip; };
struct Clip { float x; float y; float w; float h; Corners radii; Transform to_local; uint parent; };
struct Gradient { uint shape; uint mix; float x0; float y0; float x1; float y1; uint first_stop; uint stop_count; };
struct MixedStop { float c0; float c1; float c2; float a; float at; };
struct Shadow { float x; float y; float w; float h; Corners radii; float blur; uint color; uint scope; };
// `value` is the color or the row of the gradient.
struct Paint { uint tag; uint value; };
struct Quad { float x; float y; float w; float h; Corners radii; Edges border; Paint fill; uint border_color; uint scope; };
struct Crop { float u0; float v0; float u1; float v1; };
struct Image { float x; float y; float w; float h; Corners radii; Crop crop; uint texture_id; float opacity; uint scope; };
struct Glyph { float x; float y; Tile tile; float texel; uint texture_id; uint color; uint scope; };
// `paint` lies at the same place in a fill and in a stroke. `rest` is what only one of them has.
struct Outline { float x; float y; float w; float h; uint ink; Paint paint; uint rest[4]; uint scope; uint first_step; uint step_count; };
struct Patch { uint outline; uint first; PixelBox pixels; };

static const uint LINEAR = 0;
static const uint OKLAB = 1;
static const uint SOLID = 0;

// The compiler for Direct3D does not know these attributes.
#ifdef VULKAN
#define VK(x) [[vk::x]]
[[vk::push_constant]] cbuffer PassBuffer {
#else
#define VK(x)
cbuffer PassBuffer : register(b0) {
#endif
    // Where the target lies in the window, and its size, in pixels.
    float2 pass_at;
    float2 pass_size;
    // Pixels per point.
    float pass_scale;
    uint pass_first;
    // Where the picture of a group lies in the window.
    float2 pass_origin;
};
VK(binding(0)) StructuredBuffer<Slot> slots : register(t0);
VK(binding(1)) StructuredBuffer<ScopeRow> scopes : register(t1);
VK(binding(2)) StructuredBuffer<Clip> clips : register(t2);
VK(binding(3)) StructuredBuffer<Gradient> gradients : register(t3);
VK(binding(4)) StructuredBuffer<MixedStop> stops : register(t4);
VK(binding(5)) StructuredBuffer<Shadow> shadows : register(t5);
VK(binding(6)) StructuredBuffer<Quad> quads : register(t6);
VK(binding(7)) StructuredBuffer<Image> images : register(t7);
VK(binding(8)) StructuredBuffer<Glyph> glyphs : register(t8);
VK(binding(9)) StructuredBuffer<Outline> outlines : register(t9);
VK(binding(10)) StructuredBuffer<Patch> patches : register(t10);
// Four bytes of coverage in each, the first one lowest.
VK(binding(11)) StructuredBuffer<uint> coverage : register(t11);
// In a set of its own, because it changes between the draws of a pass.
VK(binding(0, 1)) Texture2D<float4> page : register(t12);

float2 halves(uint n) { return float2(n & 0xffff, n >> 16); }

struct Varying {
    float4 position : SV_Position;
    nointerpolation uint index : INDEX;
    nointerpolation float opacity : OPACITY;
};

float4 on_target(float2 p) { return float4(p.x / pass_size.x * 2.0 - 1.0, 1.0 - p.y / pass_size.y * 2.0, 0.0, 1.0); }

float4 place(Slot s, uint corner) {
    float2 a = halves(s.pixels.xy0);
    float2 b = halves(s.pixels.xy1);
    return on_target(float2((corner & 1) != 0 ? b.x : a.x, (corner & 2) != 0 ? b.y : a.y) - pass_at);
}

// Every kind of primitive is drawn as the box of pixels its slot names.
Varying slot_vertex(uint corner : SV_VertexID, uint instance : SV_InstanceID) {
    Slot s = slots[pass_first + instance];
    Varying o;
    o.position = place(s, corner);
    o.index = s.index;
    o.opacity = s.opacity;
    return o;
}

struct Lens { Transform map; float kx; float ky; };

Lens lens(Transform t, float scale) {
    Lens l;
    l.map = t;
    l.map.a = t.a / scale;
    l.map.b = t.b / scale;
    l.map.c = t.c / scale;
    l.map.d = t.d / scale;
    l.kx = 1.0 / sqrt(l.map.a * l.map.a + l.map.c * l.map.c);
    l.ky = 1.0 / sqrt(l.map.b * l.map.b + l.map.d * l.map.d);
    return l;
}

float2 apply(Transform t, float2 p) { return float2(t.a * p.x + t.c * p.y + t.tx, t.b * p.x + t.d * p.y + t.ty); }

float unit(float x) { return min(max(x, 0.0), 1.0); }

float arc(Lens l, float straight, float x, float y, float rx, float ry) {
    if (rx <= 0.0 || ry <= 0.0) return straight;
    float ux = x / rx;
    float uy = y / ry;
    float k = sqrt(ux * ux + uy * uy);
    float nx = ux / rx;
    float ny = uy / ry;
    float gx = l.map.a * nx + l.map.b * ny;
    float gy = l.map.c * nx + l.map.d * ny;
    return min(straight, unit(0.5 - k * (k - 1.0) / sqrt(gx * gx + gy * gy)));
}

float rounded(Lens l, float x, float y, float w, float h, Corners r, Edges cut) {
    float across = unit((x - cut.left) * l.kx + 0.5) + unit((w - cut.right - x) * l.kx + 0.5) - 1.0;
    float down = unit((y - cut.top) * l.ky + 0.5) + unit((h - cut.bottom - y) * l.ky + 0.5) - 1.0;
    if (across <= 0.0 || down <= 0.0) return 0.0;
    float straight = across * down;
    if (x < r.tl && y < r.tl) return arc(l, straight, x - r.tl, y - r.tl, r.tl - cut.left, r.tl - cut.top);
    if (x > w - r.tr && y < r.tr) return arc(l, straight, x - w + r.tr, y - r.tr, r.tr - cut.right, r.tr - cut.top);
    if (x > w - r.br && y > h - r.br) return arc(l, straight, x - w + r.br, y - h + r.br, r.br - cut.right, r.br - cut.bottom);
    if (x < r.bl && y > h - r.bl) return arc(l, straight, x - r.bl, y - h + r.bl, r.bl - cut.left, r.bl - cut.bottom);
    return straight;
}

// `ichor.scene.EVEN`.
static const uint EVEN = 0xffffffff;

static const float SQRT_HALF = 0.70710678;
static const float NODES[3] = { 0.23861919, 0.66120939, 0.93246951 };
static const float WEIGHTS[3] = { 0.46791393, 0.36076157, 0.17132449 };

float erf(float x) {
    float a = abs(x);
    float p = 1.0 + (0.278393 + (0.230389 + (0.000972 + 0.078108 * a) * a) * a) * a;
    float q = p * p;
    float v = 1.0 - 1.0 / (q * q);
    return x < 0.0 ? -v : v;
}

float indent(float r, float v) {
    if (v >= r) return 0.0;
    return r - sqrt(max(v * (2.0 * r - v), 0.0));
}

float row(float x, float y, float w, float h, Corners r, float sx, float sy, float v) {
    float left = max(indent(r.tl, v), indent(r.bl, h - v));
    float right = w - max(indent(r.tr, v), indent(r.br, h - v));
    float d = (y - v) * sy;
    return exp(-d * d) * (erf((x - left) * sx) - erf((x - right) * sx));
}

float band(float x, float y, float w, float h, Corners r, float sx, float sy, float from, float to) {
    float reach = 3.0 * SQRT_HALF / sy;
    float a = max(from, y - reach);
    float b = min(to, y + reach);
    if (a >= b) return 0.0;
    float half_width = (b - a) * 0.5;
    float mid = (a + b) * 0.5;
    float sum = 0.0;
    for (int i = 0; i < 3; i++) {
        sum += WEIGHTS[i] * (row(x, y, w, h, r, sx, sy, mid - NODES[i] * half_width) + row(x, y, w, h, r, sx, sy, mid + NODES[i] * half_width));
    }
    return sum * half_width * sy * 0.5 * 0.56418958;
}

float blurred_by_rows(float x, float y, float w, float h, Corners r, float sx, float sy) {
    float top = max(r.tl, r.tr);
    float bottom = max(top, h - max(r.bl, r.br));
    float middle = 0.25 * (erf((y - top) * sy) - erf((y - bottom) * sy)) * (erf(x * sx) - erf((x - w) * sx));
    return unit(middle + band(x, y, w, h, r, sx, sy, 0.0, top) + band(x, y, w, h, r, sx, sy, bottom, h));
}

float blurred(Lens l, float x, float y, float w, float h, Corners r, float sigma) {
    float sx = SQRT_HALF / sqrt(sigma * sigma + 1.0 / (12.0 * l.kx * l.kx));
    float sy = SQRT_HALF / sqrt(sigma * sigma + 1.0 / (12.0 * l.ky * l.ky));
    bool left = x < w * 0.5;
    bool above = y < h * 0.5;
    float near = above ? (left ? r.tl : r.tr) : (left ? r.bl : r.br);
    float out_x = near - (left ? x : w - x);
    float out_y = near - (above ? y : h - y);
    if (out_y > out_x) {
        Corners turned;
        turned.tl = r.tl;
        turned.tr = r.bl;
        turned.br = r.br;
        turned.bl = r.tr;
        return blurred_by_rows(y, x, h, w, turned, sy, sx);
    }
    return blurred_by_rows(x, y, w, h, r, sx, sy);
}

float4 channels(uint c) { return float4(c & 255, (c >> 8) & 255, (c >> 16) & 255, c >> 24) / 255.0; }

float4 tint(uint color, float amount) {
    float4 c = channels(color);
    float a = c.a * amount;
    return float4(c.rgb * a, a);
}

Edges no_inset() {
    Edges e;
    e.top = 0.0;
    e.right = 0.0;
    e.bottom = 0.0;
    e.left = 0.0;
    return e;
}

float clip_at(uint id, float2 pixel) {
    float amount = 1.0;
    while (id != 0 && amount > 0.0) {
        Clip clip = clips[id];
        Lens l = lens(clip.to_local, pass_scale);
        float2 p = apply(l.map, pixel);
        amount *= rounded(l, p.x - clip.x, p.y - clip.y, clip.w, clip.h, clip.radii, no_inset());
        id = clip.parent;
    }
    return amount;
}

float encode(float x) {
    float v = unit(x);
    return v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1.0 / 2.4) - 0.055;
}

float4 oklab_to_srgb(float4 c) {
    if (c.a <= 0.0) return float4(0.0, 0.0, 0.0, 0.0);
    float3 lab = c.rgb / c.a;
    float l = lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z;
    float m = lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z;
    float s = lab.x - 0.0894841775 * lab.y - 1.2914855480 * lab.z;
    float l3 = l * l * l;
    float m3 = m * m * m;
    float s3 = s * s * s;
    return float4(encode(4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3) * c.a,
                  encode(-1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3) * c.a,
                  encode(-0.0041960863 * l3 - 0.7034186147 * m3 + 1.7076147010 * s3) * c.a,
                  c.a);
}

float4 stop_channels(MixedStop s) { return float4(s.c0, s.c1, s.c2, s.a); }

float4 gradient_at(Gradient g, float x, float y, float w, float h) {
    float dx = (g.x1 - g.x0) * w;
    float dy = (g.y1 - g.y0) * h;
    float fx = x - g.x0 * w;
    float fy = y - g.y0 * h;
    float span = dx * dx + dy * dy;
    float t = 1.0;
    if (span > 0.0) t = g.shape == LINEAR ? (fx * dx + fy * dy) / span : sqrt((fx * fx + fy * fy) / span);
    uint first = g.first_stop;
    uint end = first + g.stop_count;
    uint i = first;
    while (i < end && t >= stops[i].at) i++;
    float4 c;
    if (i == first) c = stop_channels(stops[first]);
    else if (i == end) c = stop_channels(stops[end - 1]);
    else {
        MixedStop a = stops[i - 1];
        MixedStop b = stops[i];
        float k = (t - a.at) / (b.at - a.at);
        c = stop_channels(a) + (stop_channels(b) - stop_channels(a)) * k;
    }
    return g.mix == OKLAB ? oklab_to_srgb(c) : c;
}

float4 paint_at(Paint paint, float x, float y, float w, float h) {
    if (paint.tag == SOLID) return tint(paint.value, 1.0);
    return gradient_at(gradients[paint.value], x, y, w, h);
}

// The average of four texels. Reading them one by one keeps the weights exact, where a sampler rounds them to 1/256.
float4 smooth(float2 at, float2 lo, float2 hi, bool outside) {
    float2 f = floor(at - 0.5);
    float2 k = at - 0.5 - f;
    float4 sum = float4(0.0, 0.0, 0.0, 0.0);
    for (int j = 0; j < 2; j++) {
        for (int i = 0; i < 2; i++) {
            float2 texel = f + float2(i, j);
            if (outside && (any(texel < lo) || any(texel > hi))) continue;
            float weight = (i == 1 ? k.x : 1.0 - k.x) * (j == 1 ? k.y : 1.0 - k.y);
            sum += page.Load(int3(int2(clamp(texel, lo, hi)), 0)) * weight;
        }
    }
    return sum;
}

float snap(float x) { return floor(x + 0.515625); }

// Most glyphs, and boxes that are plain but for a color that lets something through, have a color of their own at
// every pixel of their slot. The vertex shader finds those, and the pixel shader then does no more than return it. The
// tolerance is below `SLIVER`, so a slot has no pixel that such an edge only grazes.
bool whole(float4 edges) { return all(abs(edges - round(edges)) < 0.001); }

// `Bounds.pixels`.
float4 pixels_of(float4 b) { return float4(floor(b.xy + 0.00390625), ceil(b.zw - 0.00390625)); }

bool square(Corners r) { return r.tl == 0.0 && r.tr == 0.0 && r.br == 0.0 && r.bl == 0.0; }

// Whether clip `id` and those around it cut only between pixels. The slot is already cut to them.
bool cuts_between_pixels(uint id) {
    while (id != 0) {
        Clip c = clips[id];
        Transform t = c.to_local;
        if (t.b != 0.0 || t.c != 0.0 || !square(c.radii)) return false;
        if (!whole(float4((c.x - t.tx) / t.a, (c.y - t.ty) / t.d, (c.x + c.w - t.tx) / t.a, (c.y + c.h - t.ty) / t.d) * pass_scale)) return false;
        id = c.parent;
    }
    return true;
}

struct InkVarying {
    float4 position : SV_Position;
    nointerpolation float4 ink : INK;
};

// What `DrawList` calls plain needs nothing but its color.
InkVarying plain_vertex(uint corner : SV_VertexID, uint instance : SV_InstanceID) {
    Slot s = slots[pass_first + instance];
    InkVarying o;
    o.position = place(s, corner);
    o.ink = tint(quads[s.index].fill.value, 1.0);
    return o;
}

float4 plain_fragment(InkVarying v) : SV_Target { return v.ink; }

struct PlainVarying {
    float4 position : SV_Position;
    nointerpolation uint index : INDEX;
    nointerpolation float opacity : OPACITY;
    // When `plain`, every pixel is `ink`, for a glyph times the texel at the pixel plus `shift`.
    nointerpolation uint plain : PLAIN;
    nointerpolation float4 ink : INK;
    nointerpolation float2 shift : SHIFT;
};

PlainVarying quad_vertex(uint corner : SV_VertexID, uint instance : SV_InstanceID) {
    Slot s = slots[pass_first + instance];
    Quad q = quads[s.index];
    ScopeRow scope = scopes[q.scope];
    Transform t = scope.to_window;
    bool plain = q.fill.tag == SOLID && t.b == 0.0 && t.c == 0.0 && square(q.radii)
        && q.border.top == 0.0 && q.border.right == 0.0 && q.border.bottom == 0.0 && q.border.left == 0.0
        && whole(float4(t.a * q.x + t.tx, t.d * q.y + t.ty, t.a * (q.x + q.w) + t.tx, t.d * (q.y + q.h) + t.ty) * pass_scale)
        && cuts_between_pixels(scope.clip);
    PlainVarying o;
    o.position = place(s, corner);
    o.index = s.index;
    o.opacity = s.opacity;
    o.plain = plain ? 1 : 0;
    o.ink = plain ? tint(q.fill.value, 1.0) * s.opacity : float4(0.0, 0.0, 0.0, 0.0);
    o.shift = float2(0.0, 0.0);
    return o;
}

bool is_native(Glyph g, Transform t) {
    float k = g.texel * pass_scale;
    return t.b == 0.0 && t.c == 0.0 && abs(t.a * k - 1.0) < 0.001 && abs(t.d * k - 1.0) < 0.001;
}

// The pixel at which a glyph that is as large as its texels begins.
float2 glyph_at_pixel(Glyph g, Transform t) { return float2(snap((t.a * g.x + t.tx) * pass_scale), snap((t.d * g.y + t.ty) * pass_scale)); }

PlainVarying glyph_vertex(uint corner : SV_VertexID, uint instance : SV_InstanceID) {
    Slot s = slots[pass_first + instance];
    Glyph g = glyphs[s.index];
    ScopeRow scope = scopes[g.scope];
    Transform t = scope.to_window;
    bool plain = (g.texture_id >> 30) == 0 && is_native(g, t) && cuts_between_pixels(scope.clip);
    PlainVarying o;
    o.position = place(s, corner);
    o.index = s.index;
    o.opacity = s.opacity;
    o.plain = plain ? 1 : 0;
    o.ink = tint(g.color, 1.0) * s.opacity;
    o.shift = halves(g.tile.uv) - glyph_at_pixel(g, t) + pass_at;
    return o;
}

// Finds the slot of a glyph that has none: the pixels it touches, cut to the clips around it. A turned clip cuts it only
// in the pixel shader. What is hidden gets an empty box.
PlainVarying direct_vertex(uint corner : SV_VertexID, uint instance : SV_InstanceID) {
    uint index = pass_first + instance;
    Glyph g = glyphs[index];
    ScopeRow scope = scopes[g.scope];
    Transform t = scope.to_window;
    bool native = is_native(g, t);
    bool plain = (g.texture_id >> 30) == 0 && native;
    float2 size = halves(g.tile.wh);
    float2 at = glyph_at_pixel(g, t);
    float4 box = float4(at, at + size);
    if (!native) {
        size *= g.texel;
        float2 p = apply(t, float2(g.x, g.y));
        float2 across = float2(t.a, t.b) * size.x;
        float2 down = float2(t.c, t.d) * size.y;
        box = pixels_of(float4(p + min(across, 0.0) + min(down, 0.0), p + max(across, 0.0) + max(down, 0.0)) * pass_scale);
    }
    uint id = scope.clip;
    while (id != 0) {
        Clip c = clips[id];
        Transform m = c.to_local;
        if (m.b == 0.0 && m.c == 0.0) {
            float4 edges = float4((c.x - m.tx) / m.a, (c.y - m.ty) / m.d, (c.x + c.w - m.tx) / m.a, (c.y + c.h - m.ty) / m.d) * pass_scale;
            plain = plain && square(c.radii) && whole(edges);
            float4 cut = pixels_of(float4(min(edges.xy, edges.zw), max(edges.xy, edges.zw)));
            box = float4(max(box.xy, cut.xy), min(box.zw, cut.zw));
        } else plain = false;
        id = c.parent;
    }
    box.zw = max(box.xy, box.zw);
    PlainVarying o;
    o.position = on_target(float2((corner & 1) != 0 ? box.z : box.x, (corner & 2) != 0 ? box.w : box.y) - pass_at);
    o.index = index;
    o.opacity = 1.0;
    o.plain = plain ? 1 : 0;
    o.ink = tint(g.color, 1.0);
    o.shift = halves(g.tile.uv) - at + pass_at;
    return o;
}

float4 shadow_fragment(Varying v) : SV_Target {
    Shadow it = shadows[v.index];
    ScopeRow scope = scopes[it.scope];
    float2 pixel = v.position.xy + pass_at;
    Lens l = lens(scope.to_local, pass_scale);
    float2 p = apply(l.map, pixel) - float2(it.x, it.y);
    float amount = it.blur > 0.0 ? blurred(l, p.x, p.y, it.w, it.h, it.radii, it.blur * 0.5)
                                 : rounded(l, p.x, p.y, it.w, it.h, it.radii, no_inset());
    return tint(it.color, amount * clip_at(scope.clip, pixel)) * v.opacity;
}

float4 quad_fragment(PlainVarying v) : SV_Target {
    if (v.plain != 0) return v.ink;
    Quad q = quads[v.index];
    ScopeRow scope = scopes[q.scope];
    float2 pixel = v.position.xy + pass_at;
    Lens l = lens(scope.to_local, pass_scale);
    float2 p = apply(l.map, pixel) - float2(q.x, q.y);
    float outer = rounded(l, p.x, p.y, q.w, q.h, q.radii, no_inset());
    if (outer <= 0.0) return float4(0.0, 0.0, 0.0, 0.0);
    float4 ink = paint_at(q.fill, p.x, p.y, q.w, q.h);
    if (q.border.top != 0.0 || q.border.right != 0.0 || q.border.bottom != 0.0 || q.border.left != 0.0) {
        float inner = rounded(l, p.x, p.y, q.w, q.h, q.radii, q.border);
        float4 edge = tint(q.border_color, 1.0 - min(inner / outer, 1.0));
        ink = edge + ink * (1.0 - edge.a);
    }
    return ink * (outer * clip_at(scope.clip, pixel)) * v.opacity;
}

float4 outline_fragment(Varying v) : SV_Target {
    Patch part = patches[v.index];
    Outline it = outlines[part.outline];
    ScopeRow scope = scopes[it.scope];
    float2 pixel = v.position.xy + pass_at;
    float2 p = apply(lens(scope.to_local, pass_scale).map, pixel) - float2(it.x, it.y);
    float amount = 1.0;
    if (part.first != EVEN) {
        uint left = part.pixels.xy0 & 0xffff;
        uint2 at = uint2(pixel) - uint2(left, part.pixels.xy0 >> 16);
        uint byte_at = part.first + at.y * ((part.pixels.xy1 & 0xffff) - left) + at.x;
        amount = float((coverage[byte_at >> 2] >> ((byte_at & 3) * 8)) & 255) / 255.0;
    }
    return paint_at(it.paint, p.x, p.y, it.w, it.h) * (amount * clip_at(scope.clip, pixel)) * v.opacity;
}

float4 image_fragment(Varying v) : SV_Target {
    Image it = images[v.index];
    ScopeRow scope = scopes[it.scope];
    float2 pixel = v.position.xy + pass_at;
    Lens l = lens(scope.to_local, pass_scale);
    float2 p = apply(l.map, pixel) - float2(it.x, it.y);
    float amount = it.opacity * rounded(l, p.x, p.y, it.w, it.h, it.radii, no_inset());
    uint wide;
    uint high;
    page.GetDimensions(wide, high);
    float2 size = float2(wide, high);
    float2 from = float2(it.crop.u0, it.crop.v0);
    float2 to = float2(it.crop.u1, it.crop.v1);
    float2 lo = floor(min(from, to) * size + 0.001);
    float2 hi = ceil(max(from, to) * size - 0.001) - 1.0;
    float4 texel = smooth((from + (to - from) * (p / float2(it.w, it.h))) * size, lo, hi, false);
    return texel * (amount * clip_at(scope.clip, pixel)) * v.opacity;
}

float4 glyph_texel(Glyph it, ScopeRow scope, float2 pixel) {
    float2 origin = halves(it.tile.uv);
    float2 size = halves(it.tile.wh);
    if (is_native(it, scope.to_window)) {
        float2 at = pixel - glyph_at_pixel(it, scope.to_window);
        if (any(at < 0.0) || any(at >= size)) return float4(0.0, 0.0, 0.0, 0.0);
        return page.Load(int3(int2(origin + at), 0));
    }
    float2 p = apply(lens(scope.to_local, pass_scale).map, pixel);
    return smooth(origin + (p - float2(it.x, it.y)) / it.texel, origin, origin + size - 1.0, true);
}

float4 glyph_fragment(PlainVarying v) : SV_Target {
    if (v.plain != 0) return v.ink * page.Load(int3(int2(v.position.xy + v.shift), 0)).r;
    Glyph it = glyphs[v.index];
    ScopeRow scope = scopes[it.scope];
    float2 pixel = v.position.xy + pass_at;
    float4 texel = glyph_texel(it, scope, pixel);
    float amount = clip_at(scope.clip, pixel) * v.opacity;
    // The top two bits of a texture id are zero for a page of coverage, which has one channel.
    if ((it.texture_id >> 30) == 0) return tint(it.color, texel.r * amount);
    return texel * (channels(it.color).a * amount);
}

// A group's picture lies pixel on pixel over its place in the target.
float4 group_fragment(Varying v) : SV_Target { return page.Load(int3(int2(v.position.xy + pass_at - pass_origin), 0)) * v.opacity; }
