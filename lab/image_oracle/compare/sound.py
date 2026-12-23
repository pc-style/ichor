"""sound.py ORACLE FILE...: decodes pictures with Blood's decoder and with Pillow, and compares every pixel.

It adds about 1,500 generated files: PNG in every color type, depth, row filter and interlacing, JPEG in every
sampling, mode and scan order, at sizes around the widths of vectors and blocks. A PNG must be the same to the
bit. A JPEG may differ by TOLERANCE in a channel, and the largest difference is printed. Needs pillow and numpy."""
import collections, io, multiprocessing, os, random, struct, subprocess, sys, tempfile, zlib
import numpy as np
from PIL import Image

TOLERANCE = 0
SIZES = [(1, 1), (2, 3), (3, 2), (7, 9), (8, 8), (9, 7), (15, 17), (16, 16), (17, 15), (31, 5), (33, 33), (63, 3), (65, 40), (100, 1), (1, 100), (129, 66), (257, 19)]

def chunk(tag, body): return struct.pack('>I', len(body)) + tag + body + struct.pack('>I', zlib.crc32(tag + body))

def filtered(rows, bpp, kind, r):
    """Applies a row filter of the PNG format, written from the text of the standard."""
    out = bytearray(); prior = bytes(len(rows[0])) if rows else b''
    for row in rows:
        k = r.randrange(5) if kind == 5 else kind
        out.append(k)
        for i, x in enumerate(row):
            a = row[i - bpp] if i >= bpp else 0; b = prior[i]; c = prior[i - bpp] if i >= bpp else 0
            if k == 4:
                p = a + b - c; pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                guess = a if pa <= pb and pa <= pc else b if pb <= pc else c
            else: guess = (0, a, b, (a + b) // 2)[k]
            out.append((x - guess) & 255)
        prior = row
    return bytes(out)

def png(w, h, color, depth, interlace, kind, key, level, parts, r):
    """A PNG of smooth and noisy samples, packed by hand so that every legal kind of file appears."""
    channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[color]; top = (1 << depth) - 1; entries = min(256, 1 << depth)
    colors = r.randrange(1, entries + 1) if color == 3 else 0
    limit = colors - 1 if color == 3 else top
    flat = r.random() < 0.3
    samples = [[[r.randint(0, limit) if not flat else (x * 7 + y * 3 + c) % (limit + 1) for c in range(channels)] for x in range(w)] for y in range(h)]
    def pack(pixels):
        bits = 0; n = 0
        for p in pixels:
            for s in p: bits = bits << depth | s; n += depth
        pad = -n % 8
        return (bits << pad).to_bytes((n + pad) // 8, 'big')
    bpp = max(1, channels * depth // 8); raw = b''
    passes = [(0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4), (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2)] if interlace else [(0, 0, 1, 1)]
    for x0, y0, dx, dy in passes:
        rows = [pack(samples[y][x0::dx]) for y in range(y0, h, dy)]
        if rows and rows[0]: raw += filtered(rows, bpp, kind, r)
    out = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, depth, color, 0, 0, interlace))
    if color == 3:
        out += chunk(b'PLTE', bytes(r.randrange(256) for _ in range(3 * colors)))
        if key: out += chunk(b'tRNS', bytes(r.randrange(256) for _ in range(r.randrange(1, colors + 1))))
    elif key and color in (0, 2): out += chunk(b'tRNS', b''.join(struct.pack('>H', s) for s in samples[0][0]))
    z = zlib.compress(raw, level); at = 0
    while at < len(z):
        n = len(z) if parts == 1 else r.randrange(0, 40); out += chunk(b'IDAT', z[at:at + n]); at += n
    return out + chunk(b'IEND', b'')

def picture(w, h, mode, r):
    """Smooth ramps with noise, so that JPEG has both flat blocks and edges."""
    g = np.random.default_rng(r.randrange(1 << 30)); y, x = np.mgrid[0:h, 0:w]; n = len(mode) if mode != 'L' else 1
    a = np.stack([127 + 120 * np.sin(x / (5 + 3 * c) + y / 11) for c in range(n)], -1) + g.normal(0, r.choice([0, 5, 60]), (h, w, n))
    a = np.clip(a, 0, 255).astype(np.uint8)
    return Image.fromarray(a[..., 0] if n == 1 else a, mode)

def generated(folder):
    r = random.Random(7); made = []
    def put(name, data): made.append(f'{folder}/{name}'); open(made[-1], 'wb').write(data)
    n = 0
    for color, depths in ((0, (1, 2, 4, 8, 16)), (2, (8, 16)), (3, (1, 2, 4, 8)), (4, (8, 16)), (6, (8, 16))):
        for depth in depths:
            for interlace in (0, 1):
                for kind in range(6):
                    for key in (0, 1):
                        for w, h in r.sample(SIZES, 3):
                            put(f'{n}-c{color}d{depth}i{interlace}f{kind}k{key}-{w}x{h}.png', png(w, h, color, depth, interlace, kind, key, r.choice([0, 1, 6, 9]), r.choice([1, 1, 2]), r)); n += 1
    for mode in ('L', 'RGB', 'CMYK'):
        for w, h in SIZES:
            for sampling in ((0, 1, 2) if mode == 'RGB' else (0,)):
                for progressive in (False, True):
                    for more in ({}, {'restart_marker_blocks': 3}, {'optimize': True, 'quality': 100}, {'quality': 5}):
                        b = io.BytesIO(); picture(w, h, mode, r).save(b, 'JPEG', **{'quality': 85, 'progressive': progressive, 'subsampling': sampling, **more}); put(f'{n}-{mode}s{sampling}p{int(progressive)}-{w}x{h}.jpg', b.getvalue()); n += 1
    return made

def one(job):
    exe, path = job
    out = tempfile.mktemp(); p = subprocess.run([exe, 'raw', path, out], capture_output=True, text=True)
    ours = None
    if p.returncode == 0:
        d = open(out, 'rb').read(); os.unlink(out); w, h = struct.unpack('<II', d[:8]); ours = np.frombuffer(d, np.uint8, offset=8).reshape(h, w, 4)
    try: theirs = np.asarray(Image.open(path).convert('RGBA'))
    except Exception as e: theirs = None; why = f'{type(e).__name__}: {e}'
    kind = 'png' if open(path, 'rb').read(4) == b'\x89PNG' else 'jpeg'
    name = os.path.basename(path)
    if ours is None and theirs is None: return kind + ' refused by both', name, 0, ''
    if ours is None: return kind + ' REFUSED', name, 0, p.stderr.strip()[:200]
    if theirs is None: return kind + ' read by us only', name, 0, why
    if ours.shape != theirs.shape: return kind + ' SIZE', name, 0, f'{ours.shape} {theirs.shape}'
    # What is behind a wholly clear pixel is not seen.
    off = np.abs(ours.astype(int) - theirs).max(-1); off[(ours[..., 3] == 0) & (theirs[..., 3] == 0)] = 0
    most = int(off.max()); return kind + (' same' if most == 0 else ' DIFFERS'), name, most, f'{int((off > 0).sum())} of {off.size} pixels'

if __name__ == '__main__':
    folder = tempfile.mkdtemp(prefix='sound'); files = sys.argv[2:] + generated(folder); ends = collections.Counter(); most = collections.Counter()
    with multiprocessing.Pool() as pool:
        for end, name, off, more in pool.imap(one, [(sys.argv[1], f) for f in files], 16):
            ends[end] += 1; most[end] = max(most[end], off)
            if not end.endswith(('same', 'both')): print(end, name, off, more)
    print(len(files), 'files:', dict(ends), '; largest difference:', dict(most))
    __import__('shutil').rmtree(folder)
