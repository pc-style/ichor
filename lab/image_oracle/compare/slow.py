"""slow.py ORACLE [NAME]: hands `ichor.image.decode` small files built to cost much time or memory. Random damage does not find these.

Prints for each its size, how it ended, the time and the most memory of the process. Needs Linux."""
import os, resource, struct, subprocess, sys, tempfile, threading, time, zlib

def chunk(tag, body): return struct.pack('>I', len(body)) + tag + body + struct.pack('>I', zlib.crc32(tag + body))
def png(w, h, depth, color, inside, interlace=0, before=b'', parts=None):
    out = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, depth, color, 0, 0, interlace)) + before
    return out + b''.join(chunk(b'IDAT', p) for p in parts or [inside]) + chunk(b'IEND', b'')
def zeros(n, level=9):
    """A deflate stream of n zero bytes."""
    c = zlib.compressobj(level); out = []; step = bytes(1 << 20)
    while n: k = min(n, 1 << 20); out.append(c.compress(step[:k])); n -= k
    return b''.join(out) + c.flush()
def raw_size(w, h, bits): return h * (1 + (w * bits + 7) // 8)

class Bits:
    """Writes bits of deflate, lowest first."""
    def __init__(s): s.v = 0; s.n = 0; s.out = bytearray()
    def put(s, v, n):
        s.v |= v << s.n; s.n += n
        while s.n >= 8: s.out.append(s.v & 255); s.v >>= 8; s.n -= 8
    def end(s):
        if s.n: s.out.append(s.v & 255)
        return bytes(s.out)

def many_blocks(count, kind, raw):
    """A deflate stream of `raw` after blocks that hold nothing, so that starting a block is all the work."""
    b = Bits(); b.put(0x78, 8); b.put(0x01, 8)
    for i in range(count):
        if kind == 'fixed': b.put(0, 1); b.put(1, 2); b.put(0, 7)
        elif kind == 'dynamic':
            # 257 literal lengths and one distance: codes 0 and 256 have length 1, written with run lengths.
            b.put(0, 1); b.put(2, 2); b.put(0, 5); b.put(0, 5); b.put(14, 4)
            order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1]
            for s in order: b.put({18: 1, 1: 1}.get(s, 0), 3)
            # Code 1 is '0' and code 18 is '1'.
            b.put(0, 1)                                 # symbol 0: length 1
            b.put(1, 1); b.put(138 - 11, 7)             # 138 zeros
            b.put(1, 1); b.put(117 - 11, 7)             # 117 zeros, up to 255
            b.put(0, 1)                                 # symbol 256: length 1
            b.put(0, 1)                                 # distance 0: length 1
            b.put(1, 1)                                 # end of block
    b.put(1, 1); b.put(0, 2)  # A stored block with everything.
    return b.end() + struct.pack('<HH', len(raw), len(raw) ^ 0xFFFF) + raw + struct.pack('>I', zlib.adler32(raw))

def segment(tag, body): return bytes([0xFF, tag]) + struct.pack('>H', len(body) + 2) + body
def jpeg(w, h, factors, scans, progressive=True, restart=0, adobe=None):
    """A JPEG whose tables have one code of one bit, so that a scan of zeros is as short as it can be."""
    out = b'\xff\xd8'
    if adobe is not None: out += segment(0xEE, b'Adobe\0\x64\0\0\0\0' + bytes([adobe]))
    out += segment(0xDB, b'\0' + bytes([1] * 64))
    out += segment(0xC2 if progressive else 0xC0, struct.pack('>BHHB', 8, h, w, len(factors)) + b''.join(bytes([i + 1, f, 0]) for i, f in enumerate(factors)))
    if restart: out += segment(0xDD, struct.pack('>H', restart))
    return out + b''.join(scans) + b'\xff\xd9'
def table(kind, symbol): return segment(0xC4, bytes([kind]) + bytes([1] + [0] * 15) + bytes([symbol]))
def scan(parts, first, last, high, low, data): return segment(0xDA, bytes([len(parts)]) + b''.join(bytes([c, 0]) for c in parts) + bytes([first, last, high << 4 | low])) + data

def eob_scans(w, h, planes, times, factor=0x11):
    """Progressive scans that say 'nothing here' for 32,767 blocks at a time."""
    blocks = ((w + 7) // 8) * ((h + 7) // 8); out = [table(0, 0), table(0x10, 0xE0)]
    mcus = blocks; dc = bytes((mcus * planes + 7) // 8)
    out.append(scan(range(1, planes + 1), 0, 0, 0, 1, dc)); runs = (blocks + 32766) // 32767
    bits = ''.join('0' + '1' * 13 + '0' for _ in range(runs)); bits += '1' * (-len(bits) % 8)
    coded = int(bits, 2).to_bytes(len(bits) // 8, 'big').replace(b'\xff', b'\xff\0')
    for i in range(times): out.append(scan([1 + i % planes], 1 + (i // planes) % 63, 1 + (i // planes) % 63, 0, 0, coded))
    return out

def files():
    yield 'png: 50 MP claimed, no data', png(8000, 6250, 8, 6, zlib.compress(b''))
    yield 'png: 67 MP claimed, no data', png(8192, 8192, 8, 6, zlib.compress(b''))
    yield 'png: 4 GP claimed', png(65535, 65535, 1, 0, zlib.compress(b''))
    yield 'png: 50 MP of zeros, RGBA', png(8000, 6250, 8, 6, zeros(raw_size(8000, 6250, 32)))
    yield 'png: 50 MP of zeros, 1 bit', png(8000, 6250, 1, 0, zeros(raw_size(8000, 6250, 1)))
    yield 'png: 44 MP of zeros, RGB of 16 bits', png(8000, 5500, 16, 2, zeros(raw_size(8000, 5500, 48)))
    yield 'png: one column, 50 M high', png(1, 50_000_000, 8, 6, zeros(raw_size(1, 50_000_000, 32)))
    yield 'png: one row, 50 M wide', png(50_000_000, 1, 8, 6, zeros(raw_size(50_000_000, 1, 32)))
    yield 'png: 10 times more data than pixels', png(100, 100, 8, 6, zeros(400_000_000))
    yield 'png: 1 M empty blocks, fixed', png(100, 100, 8, 6, many_blocks(1_000_000, 'fixed', bytes(raw_size(100, 100, 32))))
    yield 'png: 1 M empty blocks, dynamic', png(100, 100, 8, 6, many_blocks(1_000_000, 'dynamic', bytes(raw_size(100, 100, 32))))
    yield 'png: 1 M empty IDAT', png(10, 10, 8, 6, b'', parts=[b''] * 1_000_000 + [zeros(raw_size(10, 10, 32))])
    yield 'png: packed text of 1 GB', png(10, 10, 8, 6, zeros(raw_size(10, 10, 32)), before=chunk(b'zTXt', b'a\0\0' + zeros(1 << 30)))
    yield 'png: packed profile of 1 GB', png(10, 10, 8, 6, zeros(raw_size(10, 10, 32)), before=chunk(b'iCCP', b'a\0\0' + zeros(1 << 30)))
    w, h = 8000, 6250
    yield 'jpeg: 50 MP claimed, no data', jpeg(w, h, [0x11] * 3, [table(0, 0), table(0x10, 0), scan([1, 2, 3], 0, 63, 0, 0, b'')], False)
    yield 'jpeg: 50 MP claimed, progressive, no data', jpeg(w, h, [0x11] * 3, [table(0, 0), scan([1, 2, 3], 0, 0, 0, 0, b'')])
    yield 'jpeg: 50 MP flat, progressive 4:4:4', jpeg(w, h, [0x11] * 3, eob_scans(w, h, 3, 0))
    yield 'jpeg: 50 MP flat, 60 empty scans', jpeg(w, h, [0x11] * 3, eob_scans(w, h, 3, 60))
    yield 'jpeg: 50 MP flat, CMYK, 60 empty scans', jpeg(w, h, [0x11] * 4, eob_scans(w, h, 4, 60), adobe=0)
    yield 'jpeg: 50 MP flat, 1000 empty scans', jpeg(w, h, [0x11] * 3, eob_scans(w, h, 3, 1000))
    yield 'jpeg: 16 MP flat, 60 empty scans', jpeg(4000, 4000, [0x11] * 3, eob_scans(4000, 4000, 3, 60))
    yield 'jpeg: 65500 by 760', jpeg(65500, 760, [0x11] * 3, eob_scans(65500, 760, 3, 0))
    yield 'jpeg: gray, blocks of 4 by 4', jpeg(w, h, [0x44], eob_scans(w, h, 1, 0))
    yield 'jpeg: 100,000 tables', jpeg(16, 16, [0x11], [table(0, 0), table(0x10, 0)] * 100_000 + [scan([1], 0, 63, 0, 0, b'\0' * 4)], False)

def limit(): resource.setrlimit(resource.RLIMIT_AS, (4 << 30, 4 << 30))
work = tempfile.mkdtemp(prefix='slow')
for name, data in files():
    if len(sys.argv) > 2 and sys.argv[2] not in name: continue
    path = f'{work}/f'; open(path, 'wb').write(data); err = open(work + '/err', 'w+b'); start = time.time()
    p = subprocess.Popen([sys.argv[1], 'ours', path], stdout=err, stderr=err, preexec_fn=limit)
    timer = threading.Timer(60, p.kill); timer.start(); _, status, used = os.wait4(p.pid, 0); timer.cancel(); took = time.time() - start
    err.seek(0); said = err.read().decode('latin1').strip().replace('\n', ' ')[:90]
    print(f'{name:45} {len(data):>10} bytes  {took:6.2f} s {used.ru_maxrss // 1024:>5} MB  {os.waitstatus_to_exitcode(status)} {said}', flush=True)
__import__('shutil').rmtree(work)
