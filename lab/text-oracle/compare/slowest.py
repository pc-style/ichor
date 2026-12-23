"""slowest.py ORACLE: the slowest work that a font made for it can ask of the text engine, in milliseconds.

Each font keeps just inside one limit of `pkg/text`, or runs into it as late as it can. Random damage does not find
these. Run it in the repository's root. Needs fonttools."""
import os, struct, subprocess, sys, tempfile, time
from fontTools.ttLib import TTFont

FONTS = 'pkg/text/fonts/'
INTER, HEBREW, EMOJI = (FONTS + n for n in ('Inter-Regular.ttf', 'NotoSansHebrew-Regular.ttf', 'NotoColorEmoji-Subset.ttf'))
W = lambda *v: b''.join(struct.pack('>H', x & 0xFFFF) for x in v)
L = lambda *v: b''.join(struct.pack('>I', x) for x in v)
U24 = lambda v: struct.pack('>I', v)[1:]

def swap(path, tables):
    """A font with new tables at its end, in place of its own or of `name`."""
    d = bytearray(open(path, 'rb').read()); n = struct.unpack_from('>H', d, 4)[0]
    row = lambda tag: next((12 + i*16 for i in range(n) if d[12+i*16:16+i*16] == tag), None)
    for tag, body in tables.items():
        d += b'\0' * (-len(d) % 4); at = row(tag) or row(b'name'); d[at:at+4] = tag
        struct.pack_into('>II', d, at + 8, len(d), len(body)); d += body
    return d, row

def glyph_of(path, c): f = TTFont(path); return f.getReverseGlyphMap()[f.getBestCmap()[ord(c)]]

def layout(lookups, feature):
    """A table with one feature that runs all lookups for every script."""
    n = len(lookups); at = 2 + 2*n; list_ = W(n)
    for l in lookups: list_ += W(at); at += len(l)
    return W(1, 0, 10, 30, 42 + 2*n) + W(1) + b'DFLT' + W(8, 4, 0, 0, 0xFFFF, 1, 0) + W(1) + feature + W(8, 0, n, *range(n)) + list_ + b''.join(lookups)

def lookup(kind, body, marks=False):
    """A lookup with one subtable, which can leave out the marks that GDEF's first set does not have."""
    return W(kind, 16, 1, 10, 0) + body if marks else W(kind, 0, 1, 8) + body

def shaping():
    f, o, acute = (glyph_of(INTER, c) for c in 'fó'); one = W(1, 1, f); classes = W(2, 5000) + b''.join(W(3000 + i, 3000 + i, 1) for i in range(5000))
    # 30,000 times the same ligature or rule, of which only the last of 64 glyphs does not fit.
    ligatures = W(1, 8, 1, 14) + one + W(30000) + W(60002) * 30000 + W(o, 64) + W(f) * 62 + W(o)
    rules = W(2, 10, 16, 1, 16 + len(classes)) + one + classes + W(30000) + W(60002) * 30000 + W(64, 0) + W(0) * 62 + W(1)
    # A context that calls the next lookup 15,000 times.
    calls = W(3, 1, 15000, 60008) + W(0, 1) * 15000 + one
    held = [g for g in range(0, 8000, 2) if g != acute]
    sets = L(0x10002) + W(14, 0, 0, 0, 22) + W(1, acute, 1, 3) + W(1, 1) + L(8) + W(2, len(held)) + b''.join(W(g, g, 1) for g in held)
    no, sub, pos = {b'GPOS': b'\0' * 4}, lambda *l: {b'GPOS': b'\0' * 4, b'GSUB': layout(l, b'liga')}, lambda *l: {b'GSUB': b'\0' * 4, b'GPOS': layout(l, b'kern')}
    marks = 'f' + '́' * 1999
    yield 'ligatures that nearly fit, 2,000 letters', sub(lookup(4, ligatures)), 'f' * 2000
    yield 'contexts that nearly fit, 2,000 letters', sub(lookup(5, rules)), 'f' * 2000
    yield 'marks to search a set for, 2,000 of them', {b'GDEF': sets, **sub(lookup(5, calls), lookup(5, W(3, 2, 0, 10, 10) + one, True))}, marks
    yield 'the same in kerning', {b'GDEF': sets, **pos(lookup(7, calls), lookup(2, W(1, 10, 4, 0, 0) + one, True))}, marks
    nothing = sub(lookup(5, calls), lookup(1, W(1, 6, 0, 1, 1, o)))
    yield '2,000 runs of one letter', nothing, 'f\t' * 2000
    yield '20,000 runs of one letter', nothing, 'f\t' * 20000

def color(layer):
    """A glyph for the grinning face that paints a layer over all of itself, again and again."""
    g = glyph_of(EMOJI, '\U0001F600'); me = bytes([1, 255]) + L(0); at = 4 + 4 * 255
    layers = L(255) + L(at) * 254 + L(at + len(layer)) + layer + me; clips = bytes([1]) + L(1) + W(g, g) + U24(12) + bytes([1]) + W(0, -200, 1010, 810)
    base = L(1) + W(g) + L(10) + me; end = 34 + len(clips)
    return {b'CPAL': W(0, 1, 1, 1) + L(14) + W(0) + bytes([0, 0, 255, 128]), b'COLR': W(1, 0) + L(0, 0) + W(0) + L(end, end + len(base), 34, 0, 0) + clips + base + layers}

def curves():
    """150 glyphs of 65,400 points, half of them the middle of a curve."""
    n = 65400; x = [300 if i // 60 % 2 == 0 else -300 for i in range(n)]
    heavy = W(1, 0, 0, 0, 0, n - 1, 0) + bytes([1, 0]) * (n // 2) + W(*x) + W(900, -900) * (n // 2); heavy += b'\0' * (-len(heavy) % 4)
    again = W(-1, 0, 0, 0, 0, 2, 1, 0); loca = [0, 0] + [len(heavy) + i * len(again) for i in range(150)]
    d, row = swap(HEBREW, {b'loca': L(*loca), b'glyf': heavy + again * 149})
    struct.pack_into('>H', d, struct.unpack_from('>I', d, row(b'head') + 8)[0] + 50, 1)
    return d

def run(exe, work, font, *args):
    open(work + '/font', 'wb').write(font); start = time.time()
    p = subprocess.run([exe, *(work + a if a.startswith('/') else a for a in args)], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    return f'{(time.time() - start) * 1000:6.0f} ms' + ('' if p.returncode == 0 else ' FAILED ' + p.stderr.decode()[:200])

if __name__ == '__main__':
    with tempfile.TemporaryDirectory() as work:
        for name, tables, text in shaping():
            open(work + '/text', 'w', encoding='utf-8').write(text + '\n')
            print(run(sys.argv[1], work, swap(INTER, tables)[0], 'shape', '/text', 'auto', '/font'), name)
        open(work + '/text', 'w', encoding='utf-8').write('\U0001F600\n')
        stops = bytes([2]) + W(2, 0, 0, 0x3000, 0x2000, 0, 0x3000)
        for name, layer in (('plain color', bytes([2]) + W(0, 0x3000)), ('a sweep gradient', bytes([8]) + U24(12) + W(500, 300, 0, 0x3000) + stops)):
            for pixels in ('48', '1000'):
                print(run(sys.argv[1], work, swap(EMOJI, color(layer))[0], 'cells', '/text', '/font', pixels, '0', '0', '0'), f'one glyph of {name}, {pixels} pixels')
        for pixels in ('16', '48'): print(run(sys.argv[1], work, curves(), 'raster', '/font', pixels, '0'), f'150 glyphs of curves, {pixels} pixels')
