"""damage.py ORACLE raw|ours|profile COUNT SEED KEEP FILE...: damages pictures at random and decodes each.

Case N of a seed is always the same file. It runs with 2 GB of address space and 20 seconds. It prints a trap, a time
over two seconds, more than 600 MB, and a damaged PNG that Pillow reads too but with other pixels (DIFFERS), and keeps
that file in the directory KEEP. The last line sums up. With "ours" it runs `ichor.image.decode` and compares no pixels.
PNG checksums are repaired in most cases: without that nearly every damaged file is refused at the first checksum.
With "profile" it damages only the color profile, repairs all checksums, and runs `ichor.image.decode`. Then each file has
to give a picture: with the colors of the file as they are, with those of the sound profile, or with others that a
profile can still say (how far those are from right is in the last line). Take files from "color.py make".
Needs pillow and numpy, and Linux for the memory limit."""
import collections, multiprocessing, os, random, resource, struct, subprocess, sys, tempfile, time, zlib

def chunks(d):
    out = []; at = 8
    while at + 12 <= len(d):
        n = struct.unpack_from('>I', d, at)[0]
        if at + 12 + n > len(d): break
        out.append([bytes(d[at+4:at+8]), bytes(d[at+8:at+8+n])]); at += 12 + n
    return out

def scramble(b, r, ways):
    """Damages the bytes of one part in place."""
    if not b: b += bytes(r.randrange(256) for _ in range(r.randrange(1, 9))); ways.append('grow'); return
    way = r.choice(['bytes', 'bytes', 'near', 'cut', 'copy', 'fill', 'word', 'grow']); ways.append(way)
    if way == 'bytes':
        for _ in range(r.choice([1, 1, 3, 10, 40])): b[r.randrange(len(b))] = r.choice([0, 255, 1, 128, r.randrange(256)])
    elif way == 'near':
        i = r.randrange(min(len(b), 24)); b[i] = (b[i] + r.choice([1, -1, 2, 128, 64])) & 255
    elif way == 'cut': del b[r.randrange(len(b)):]
    elif way == 'copy':
        n = r.randrange(1, min(len(b), 4096) + 1); a = r.randrange(len(b) - n + 1); c = r.randrange(len(b) - n + 1); b[c:c+n] = b[a:a+n]
    elif way == 'fill':
        n = r.randrange(1, min(len(b), 4096) + 1); a = r.randrange(len(b) - n + 1); b[a:a+n] = bytes([r.choice([0, 1, 255])]) * n
    elif way == 'word' and len(b) >= 2:
        i = r.randrange(min(len(b) - 1, 64)); struct.pack_into('>H', b, i, r.choice([0, 1, 0xFFFF, 0x7FFF, 0x8000, r.randrange(65536)]))
    elif way == 'grow':
        i = r.randrange(len(b) + 1); b[i:i] = bytes(r.randrange(256) for _ in range(r.choice([1, 2, 50, 3000])))

def damage_png(d, r, ways):
    parts = chunks(d)
    for _ in range(r.choice([1, 1, 1, 2, 4])):
        way = r.choice(['part', 'part', 'raw', 'raw', 'size', 'mode', 'drop', 'twice', 'swap', 'split', 'junk'])
        i = r.randrange(len(parts)); ways.append(way)
        if way == 'part':
            i = r.choice([j for j, p in enumerate(parts) if p[0] in (b'IHDR', b'PLTE', b'tRNS', b'IDAT')] or [i])
            ways.append(parts[i][0].decode('latin1')); b = bytearray(parts[i][1]); scramble(b, r, ways); parts[i][1] = bytes(b)
        elif way == 'raw':  # Damages the filtered rows, and packs them again as a sound stream.
            where = [j for j, p in enumerate(parts) if p[0] == b'IDAT']
            try: raw = bytearray(zlib.decompress(b''.join(parts[j][1] for j in where)))
            except zlib.error: continue
            scramble(raw, r, ways); parts[where[0]][1] = zlib.compress(bytes(raw), r.choice([0, 1, 6, 9]))
            for j in reversed(where[1:]): del parts[j]
        elif way in ('size', 'mode') and parts[0][0] == b'IHDR' and len(parts[0][1]) == 13:
            b = bytearray(parts[0][1])
            if way == 'size': struct.pack_into('>I', b, r.choice([0, 4]), r.choice([0, 1, 5, 8191, 65535, 65536, 0x7FFFFFFF, 0xFFFFFFFF, r.randrange(1, 9000), max(0, struct.unpack_from('>I', b, 0)[0] + r.choice([-1, 1, 8]))]) & 0xFFFFFFFF)
            else: b[r.choice([8, 9, 12])] = r.choice([0, 1, 2, 3, 4, 6, 8, 16])
            parts[0][1] = bytes(b)
        elif way == 'drop' and len(parts) > 1: del parts[i]
        elif way == 'twice': parts.insert(r.randrange(len(parts) + 1), list(parts[i]))
        elif way == 'swap': j = r.randrange(len(parts)); parts[i], parts[j] = parts[j], parts[i]
        elif way == 'split' and parts[i][0] == b'IDAT':
            b = parts[i][1]; cuts = sorted(r.randrange(len(b) + 1) for _ in range(r.choice([1, 5, 300]))); parts[i:i+1] = [[b'IDAT', b[x:y]] for x, y in zip([0] + cuts, cuts + [len(b)])]
        elif way == 'junk': parts.insert(r.randrange(len(parts) + 1), [r.choice([b'tEXt', b'ABCD', b'iCCP', b'acTL', b'fdAT', b'\0\0\0\0']), bytes(r.randrange(256) for _ in range(r.randrange(40)))])
    out = bytearray(d[:8])
    for tag, body in parts: out += struct.pack('>I', len(body)) + tag + body + struct.pack('>I', zlib.crc32(tag + body))
    if r.random() < 0.15: scramble(out, r, ways); ways.append('whole')
    return out

def damage_jpeg(d, r, ways):
    segments = []; at = 2; scans = []  # Start and length of each segment, and of the coded data after a scan header.
    while at + 4 <= len(d):
        if d[at] != 0xFF: at += 1; continue
        tag = d[at + 1]
        if tag in (0, 0xFF) or 0xD0 <= tag <= 0xD9: at += 1 if tag == 0xFF else 2; continue
        n = struct.unpack_from('>H', d, at + 2)[0]; segments.append((tag, at, n + 2)); at += n + 2
        if tag == 0xDA:
            start = at
            while at + 1 < len(d) and not (d[at] == 0xFF and d[at + 1] not in (0, 0xFF) and not 0xD0 <= d[at + 1] <= 0xD7): at += 1
            scans.append((start, at - start))
    for _ in range(r.choice([1, 1, 1, 2, 4])):
        way = r.choice(['part', 'part', 'part', 'part', 'coded', 'coded', 'size', 'length', 'drop', 'twice', 'marker', 'whole']); ways.append(way)
        read = [s for s in segments if s[0] in (0xC0, 0xC1, 0xC2, 0xC4, 0xDB, 0xDA, 0xDD, 0xE1) and s[1] + s[2] <= len(d)] or [(0, 0, len(d))]
        tag, at, n = r.choice(read)
        if way in ('part', 'coded'):
            if way == 'coded' and scans: at, n = r.choice(scans); at -= 4; n += 4
            else: ways.append('%02X' % tag)
            b = bytearray(d[at+4:at+n]); size = len(b); scramble(b, r, ways); d[at+4:at+4+size] = b
            if way == 'part' and r.random() < 0.8 and at + 4 <= len(d): struct.pack_into('>H', d, at + 2, min(65535, len(b) + 2))
        elif way == 'size':
            frame = [s for s in read if 0xC0 <= s[0] <= 0xC2]
            if frame and frame[0][1] + 9 <= len(d): struct.pack_into('>H', d, frame[0][1] + r.choice([5, 7]), r.choice([0, 1, 8, 65535, 65500, 8000, r.randrange(1, 9000)]))
        elif way == 'length' and at + 4 <= len(d): struct.pack_into('>H', d, at + 2, r.choice([0, 1, 2, 3, n - 3, n - 1, 65535, r.randrange(65536)]) & 0xFFFF)
        elif way == 'drop': del d[at:at+n]
        elif way == 'twice': to = r.choice(read)[1]; d[to:to] = d[at:at+n]
        elif way == 'marker': i = r.randrange(2, len(d) - 1) if len(d) > 4 else 0; d[i:i+2] = bytes([0xFF, r.choice([0xD0, 0xD3, 0xD7, 0xD9, 0xDA, 0xC4, 0xC0, 0xC2, 0xDD, 0xDC, 0xFF, 0])])
        elif way == 'whole': scramble(d, r, ways)
        if len(d) < 8: break
    return d

def damage_profile(d, r, ways):
    """Damages the color profile alone, or how it is packed."""
    def scrambled(icc):
        for _ in range(r.choice([1, 1, 2, 4])):
            # Half of the time where the numbers for the colors are, behind the header and the list of parts.
            if r.random() < 0.5 and len(icc) > 200: i = r.randrange(128, len(icc)); icc[i] = r.randrange(256); ways.append('one byte')
            else: scramble(icc, r, ways)
        return bytes(icc)
    if d[:4] == b'\x89PNG':
        parts = chunks(d); i = [p[0] for p in parts].index(b'iCCP'); name, packed = parts[i][1].split(b'\0', 1)
        how = r.choice(['inside', 'inside', 'inside', 'packed', 'checksum']); ways.append(how)
        if how == 'inside': parts[i][1] = name + b'\0\0' + zlib.compress(scrambled(bytearray(zlib.decompress(packed[1:]))))
        elif how == 'packed': b = bytearray(parts[i][1]); scramble(b, r, ways); parts[i][1] = bytes(b)
        out = bytearray(d[:8])
        for k, (tag, body) in enumerate(parts): out += struct.pack('>I', len(body)) + tag + body + struct.pack('>I', zlib.crc32(tag + body) ^ (how == 'checksum' and k == i))
        return out
    at = 2; icc = b''; rest = bytearray(d[:2])
    while d[at + 1] != 0xDA:
        n = struct.unpack_from('>H', d, at + 2)[0]; body = d[at + 4:at + 2 + n]
        if d[at + 1] == 0xE2 and body[:12] == b'ICC_PROFILE\0': icc += body[14:]
        else: rest += d[at:at + 2 + n]
        at += 2 + n
    how = r.choice(['inside', 'inside', 'inside', 'numbers']); ways.append(how)
    if how == 'inside': icc = scrambled(bytearray(icc))
    size = r.choice([65519, 65519, 5000, 700]); cut = [icc[i:i + size] for i in range(0, len(icc), size)][:255] or [b'']
    parts = [bytearray(b'ICC_PROFILE\0' + bytes([i + 1, len(cut)]) + c) for i, c in enumerate(cut)]
    if how == 'numbers':
        i = r.randrange(len(parts)); what = r.choice(['drop', 'twice', 'number', 'short', 'swap']); ways.append(what)
        if what == 'drop': del parts[i]
        elif what == 'twice': parts.insert(i, parts[i])
        elif what == 'number': parts[i][r.choice([12, 13])] = r.choice([0, 1, 2, 255, r.randrange(256)])
        elif what == 'short': del parts[i][r.randrange(len(parts[i])):]
        else: r.shuffle(parts)
    return rest[:2] + b''.join(b'\xff\xe2' + struct.pack('>H', len(p) + 2) + p for p in parts) + rest[2:] + d[at:]

def key_too_big(d):
    """Whether the clear color of a PNG has bits that its samples have not. The standard says to ignore them, and Pillow does not."""
    found = dict(reversed(chunks(d))); head, key = found.get(b'IHDR', b''), found.get(b'tRNS', b'')
    return len(head) == 13 and len(key) >= 2 and head[9] in (0, 2) and any(k >> head[8] for k in struct.unpack_from(f'>{len(key) // 2}H', key))

def limit(): resource.setrlimit(resource.RLIMIT_AS, (2 << 30, 2 << 30))

def compare(path, out):
    import numpy as np, warnings
    from PIL import Image
    warnings.simplefilter('ignore')
    d = open(out, 'rb').read(); w, h = struct.unpack('<II', d[:8]); ours = np.frombuffer(d, np.uint8, offset=8).reshape(h, w, 4)
    try: theirs = np.asarray(Image.open(path).convert('RGBA'))
    except Exception: return True
    if theirs.shape != ours.shape: return False
    clear = (ours[..., 3] == 0) & (theirs[..., 3] == 0)
    return bool(((ours == theirs).all(-1) | clear).all())

def decoded(exe, d, name):
    """The colors that `ichor.image.decode` makes of `d`."""
    import numpy as np
    open(name, 'wb').write(d); subprocess.run([exe, 'ours', name, '16384', name + '.raw'], check=True, stdout=subprocess.DEVNULL)
    return np.fromfile(name + '.raw', np.uint8).astype(int)

SOUND = {}
def colors_of(exe, path, name, got):
    """What became of the colors in a file whose profile is damaged, and how far other ones are from right on average."""
    if path not in SOUND:
        d = open(path, 'rb').read()
        # A profile in another space than red, green and blue does not count.
        if d[:4] == b'\x89PNG': bare = bytearray(d[:8]) + b''.join(struct.pack('>I', len(b)) + t + b + struct.pack('>I', zlib.crc32(t + b)) for t, b in chunks(d) if t != b'iCCP')
        else: bare = d.replace(b'ICC_PROFILE\0', b'ICC_PROFILE.')
        SOUND[path] = decoded(exe, d, name + '.s'), decoded(exe, bare, name + '.s')
    right, plain = SOUND[path]
    if (got == right).all(): return 'read as before', 0
    if (got == plain).all(): return 'read as sRGB', 0
    return 'read with other colors', float(abs(got - right).mean())

def one(job):
    exe, how, seed, n, path, keep, work = job
    r = random.Random(f'{seed}/{n}'); d = bytearray(open(path, 'rb').read()); ways = []
    is_png = d[:4] == b'\x89PNG'; d = (damage_profile if how == 'profile' else damage_png if is_png else damage_jpeg)(d, r, ways)
    name = f'{work}/{os.getpid()}'; open(name, 'wb').write(d)
    err = open(name + '.err', 'w+b'); start = time.time()
    p = subprocess.Popen([exe, 'ours', name, '16384', name + '.raw'] if how == 'profile' else [exe, how, name] + [name + '.raw'] * (how == 'raw'), stdout=subprocess.DEVNULL, stderr=err, preexec_fn=limit)
    timer = __import__('threading').Timer(20, p.kill); timer.start()
    _, status, used = os.wait4(p.pid, 0); timer.cancel(); p.returncode = os.waitstatus_to_exitcode(status); took = time.time() - start
    err.seek(0); said = err.read().decode('latin1')
    off = 0
    if p.returncode == 0 and how == 'ours': end = 'read'
    elif p.returncode == 0 and how == 'profile':
        import numpy as np
        end, off = colors_of(exe, path, name, np.fromfile(name + '.raw', np.uint8).astype(int))
    elif p.returncode == 0: end = 'read' if not is_png or key_too_big(d) or compare(name, name + '.raw') else 'DIFFERS'; os.unlink(name + '.raw')
    elif said.startswith('blood failure:'): end = 'refused ' + said.split(':', 1)[1].split()[0].split('.')[-1].strip('({')
    else: end = 'BROKE'
    if how == 'profile' and not end.startswith('read'): end = 'BROKE'
    if end in ('BROKE', 'DIFFERS') or took > 2 or used.ru_maxrss > 600000:
        kept = f'{keep}/{seed}-{n}' + ('.png' if is_png else '.jpg'); os.makedirs(keep, exist_ok=True); open(kept, 'wb').write(d)
        print(end, f'{took:.2f} s {used.ru_maxrss // 1024} MB', os.path.basename(path), kept, ways, p.returncode, said[:300].replace('\n', ' '), flush=True)
    return ('png ' if is_png else 'jpeg ') + end, took, used.ru_maxrss, os.path.basename(path), n, ways, off

if __name__ == '__main__':
    exe, how, count, seed, keep, files = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4], sys.argv[5], sys.argv[6:]
    work = tempfile.mkdtemp(prefix='damage'); start = time.time(); ends = collections.Counter(); hit = collections.Counter(); slow = most = far = (0,)
    with multiprocessing.Pool() as pool:
        for end, took, memory, name, n, ways, off in pool.imap_unordered(one, ((exe, how, seed, n, files[n % len(files)], keep, work) for n in range(count)), 16):
            ends[end] += 1; slow = max(slow, (round(took, 2), name, n)); most = max(most, (memory // 1024, name, n)); far = max(far, (round(off, 1), name, n))
            for w in ways: hit[w] += 1
    print(f'{count} cases in {time.time() - start:.0f} s:', dict(ends), '; slowest in s:', slow, '; most MB:', most)
    print('ways:', dict(hit.most_common()))
    if how == 'profile': print('colors furthest from right, 0..255 on average:', far)
    __import__('shutil').rmtree(work)
