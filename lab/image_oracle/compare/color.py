"""color.py ORACLE [FILE...], or color.py make DIRECTORY: holds the colors of `ichor.image.decode` against LittleCMS, which Pillow brings with it.

Without files it makes PNG and JPEG files itself, whose profiles have every kind of curve and several sets of primaries.
"make" writes them into a directory, for damage.py.
Each file is converted to sRGB with relative colorimetric intent. It prints the largest difference of a channel and the
share of pixels that differ by more than 1. Needs pillow and numpy."""
import io, os, struct, subprocess, sys, tempfile
import numpy as np
from PIL import Image, ImageCms

D50 = np.array([0.9642, 1.0, 0.8249])
BRADFORD = np.array([[0.8951, 0.2664, -0.1614], [-0.7502, 1.7135, 0.0367], [0.0389, -0.0685, 1.0296]])
PRIMARIES = {  # x and y of red, green, blue and white.
    'srgb': (.64, .33, .30, .60, .15, .06, .3127, .3290), 'p3': (.68, .32, .265, .69, .15, .06, .3127, .3290),
    'adobe': (.64, .33, .21, .71, .15, .06, .3127, .3290), 'rec2020': (.708, .292, .17, .797, .131, .046, .3127, .3290),
    'prophoto': (.7347, .2653, .1596, .8404, .0366, .0001, .3457, .3585), 'old monitor': (.625, .34, .28, .595, .155, .07, .2831, .2971)}

def s15(v): return struct.pack('>i', round(v * 65536))
def columns(xy):
    """The three columns of a profile, adapted to its white as ICC asks."""
    xyz = lambda x, y: np.array([x / y, 1, (1 - x - y) / y]); white = xyz(*xy[6:])
    m = np.stack([xyz(*xy[i:i + 2]) for i in (0, 2, 4)], 1); m = m * np.linalg.solve(m, white)
    return np.linalg.inv(BRADFORD) @ np.diag((BRADFORD @ D50) / (BRADFORD @ white)) @ BRADFORD @ m

def table(f, n): return b'curv' + bytes(4) + struct.pack('>I', n) + b''.join(struct.pack('>H', round(65535 * f(i / (n - 1)))) for i in range(n))
def para(kind, *v): return b'para' + bytes(4) + struct.pack('>HH', kind, 0) + b''.join(s15(x) for x in v)
def srgb(x): return x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4
CURVES = {'straight': b'curv' + bytes(8), 'gamma 1.8': b'curv' + bytes(4) + struct.pack('>IH', 1, round(1.8 * 256)), 'gamma 2.2': b'curv' + bytes(4) + struct.pack('>IH', 1, round(2.2 * 256)),
    'table of 1024': table(srgb, 1024), 'table of 2': table(lambda x: x, 2), 'table of 17': table(lambda x: x ** 2.4, 17), 'table with black': table(lambda x: 0.02 + 0.98 * x ** 2.2, 256),
    'para 0': para(0, 2.4), 'para 1': para(1, 2.0, 1 / 1.1, 0.1 / 1.1), 'para 2': para(2, 2.0, 0.96, 0.02, 0.0396), 'para 3': para(3, 2.4, 1 / 1.055, 0.055 / 1.055, 1 / 12.92, 0.04045),
    'para 4': para(4, 2.2, 0.95, 0.03, 0.2, 0.1, 0.0438, 0.0269)}

def profile(m, curves, version=0x04300000):
    """An ICC profile with the columns `m` and a curve for each of red, green and blue."""
    tags = [(b'desc', b'mluc' + bytes(4) + struct.pack('>II', 1, 12) + b'enUS' + struct.pack('>II', 2, 28) + b'\0a'), (b'cprt', b'mluc' + bytes(4) + struct.pack('>II', 1, 12) + b'enUS' + struct.pack('>II', 2, 28) + b'\0a'), (b'wtpt', b'XYZ ' + bytes(4) + b''.join(s15(v) for v in D50))]
    for i, c in enumerate((b'r', b'g', b'b')): tags += [(c + b'XYZ', b'XYZ ' + bytes(4) + b''.join(s15(v) for v in m[:, i])), (c + b'TRC', curves[i])]
    at = 132 + 12 * len(tags); index = b''; body = b''
    for name, data in tags:
        data += bytes(-len(data) % 4); index += name + struct.pack('>II', at + len(body), len(data)); body += data
    out = bytearray(bytes(128) + struct.pack('>I', len(tags)) + index + body)
    struct.pack_into('>I', out, 0, len(out)); struct.pack_into('>I', out, 8, version); out[12:24] = b'mntrRGB XYZ '; out[36:40] = b'acsp'; out[68:80] = b''.join(s15(v) for v in D50)
    return bytes(out)

def compare(oracle, data, name):
    im = Image.open(io.BytesIO(data)); icc = im.info.get('icc_profile'); rgba = im.convert('RGBA')
    rgb = rgba.convert('RGB') if icc is None else ImageCms.profileToProfile(rgba.convert('RGB'), ImageCms.ImageCmsProfile(io.BytesIO(icc)), ImageCms.createProfile('sRGB'), renderingIntent=1, flags=0x100)
    a = np.asarray(rgba)[..., 3:].astype(int); want = (np.asarray(rgb).astype(int) * a + 127) // 255
    with tempfile.TemporaryDirectory() as d:
        open(d + '/in', 'wb').write(data); subprocess.run([oracle, 'ours', d + '/in', '16384', d + '/out'], check=True, stdout=subprocess.DEVNULL)
        raw = open(d + '/out', 'rb').read()
    w, h = struct.unpack_from('<II', raw); got = np.frombuffer(raw, np.uint8, offset=8).reshape(h, w, 4)[..., :3].astype(int)
    if got.shape != want.shape: print(f'{name}: another size'); return 255
    diff = np.abs(got - want).max(2); plain = np.abs((np.asarray(rgba)[..., :3].astype(int) * a + 127) // 255 - want)
    print(f'{name:42} largest difference {diff.max():3}, more than 1 in {(diff > 1).mean() * 100:.3f} % ; without conversion {plain.max():3}, on average {plain.mean():.1f}')
    return diff.max()

def samples():
    """Names and bytes of the files with profiles."""
    r = np.random.default_rng(1); noise = r.integers(0, 256, (128, 128, 4), np.uint8); noise[:64, :, 3] = 255
    noise[:16, :, :3] = np.repeat(np.arange(2048).reshape(16, 128, 1) % 256, 3, 2)
    cases = [(p, c, (CURVES[c],) * 3) for p in PRIMARIES for c in ('para 3', 'gamma 2.2')] + [('p3', c, (CURVES[c],) * 3) for c in CURVES if c not in ('para 3', 'gamma 2.2')]
    for p, c, curves in cases + [('adobe', 'three curves', (CURVES['gamma 1.8'], CURVES['table of 17'], CURVES['para 4']))]:
        out = io.BytesIO(); Image.fromarray(noise).save(out, 'PNG', icc_profile=profile(columns(PRIMARIES[p]), curves)); yield f'{p}, {c}.png', out.getvalue()
    smooth = Image.fromarray(noise[32:40, :8, :3]).resize((128, 128)); curve = CURVES['para 3']
    # The second one is too long for one segment.
    for name, curves in (('short', (curve,) * 3), ('long', (table(srgb, 4096), table(srgb, 20000), table(srgb, 30000)))):
        out = io.BytesIO(); smooth.save(out, 'JPEG', quality=95, icc_profile=profile(columns(PRIMARIES['p3']), curves), subsampling=0); yield f'{name} profile.jpg', out.getvalue()

if __name__ == '__main__':
    if sys.argv[1] == 'make':
        os.makedirs(sys.argv[2], exist_ok=True)
        for name, data in samples(): open(f'{sys.argv[2]}/{name}', 'wb').write(data)
        sys.exit()
    files = ((os.path.basename(f), open(f, 'rb').read()) for f in sys.argv[2:]) if sys.argv[2:] else samples()
    print('worst', max(compare(sys.argv[1], data, name) for name, data in files))
