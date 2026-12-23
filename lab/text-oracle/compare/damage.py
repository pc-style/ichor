"""damage.py ORACLE COUNT SEED KEEP FONT...: damages fonts at random and puts each to every use of `oracle use`.

A.ttf+B.ttf stands for a collection of both, with tables they have in common stored once. Case N of a seed is
always the same font. It runs with 2 GB of address space and 20 seconds. It prints a trap, a time over two seconds,
more than 300 MB, and a change to a long line that was not shaped like the whole line (DIFFERS), and keeps that font
in the directory KEEP. The last line sums up. Needs fonttools, and Linux for the memory limit."""
import collections, multiprocessing, os, random, resource, struct, subprocess, sys, tempfile, time

def text_for(path, face):
    """Four lines with characters of the font: common ones, marks and a random pick."""
    from fontTools.ttLib import TTFont
    import unicodedata
    known = sorted(c for c in TTFont(path, fontNumber=face).getBestCmap() if c > 32 and unicodedata.category(chr(c)) not in ('Cc', 'Cs')) or [65]
    marks = [c for c in known if unicodedata.category(chr(c))[0] == 'M'] or known
    letters = [c for c in known if unicodedata.category(chr(c)) in ('Lo', 'Ll')] or known
    r = random.Random(1)
    pick = lambda xs, n: ''.join(chr(r.choice(xs)) + (' ' if i % 7 == 6 else '') for i in range(n))
    marked = ''.join(chr(r.choice(letters)) + chr(r.choice(marks)) for _ in range(20))
    return '\n'.join(['AVA fi office -> != 1/2 10', pick(letters, 40), marked, pick(known, 40)]) + '\n'

def faces(d):
    """Where the table directory of each face starts."""
    return struct.unpack_from('>%dI' % struct.unpack_from('>I', d, 8)[0], d, 12) if d[:4] == b'ttcf' else (0,)

def tables(d, at):
    return [(bytes(d[at+12+i*16:at+16+i*16]), at+12+i*16, *struct.unpack_from('>II', d, at+20+i*16)) for i in range(struct.unpack_from('>H', d, at+4)[0])]

def damage(d, face, r):
    """Damages a face of a font in place, one to four times, and names the ways."""
    ways = []
    start = faces(d)[face]; found = tables(d, start)
    all_tables = [t for t in found if t[3] > 8 and t[2] + t[3] <= len(d)]
    # Most bytes are outlines, so pick the table before the place in it. Tables the engine never reads teach nothing.
    deep = [t for t in all_tables if t[0] in (b'GSUB', b'GPOS', b'GDEF', b'glyf', b'loca', b'CFF ', b'COLR', b'cmap', b'kern')]
    read = deep * 4 + [t for t in all_tables if t[0] in (b'head', b'hhea', b'hmtx', b'maxp', b'OS/2', b'post', b'CPAL')]
    # The directory, and the header of a collection, have no row of their own.
    read += [(b'directory', None, start, 12 + 16 * len(found))] + [(b'ttcf', None, 0, 12 + 4 * len(faces(d)))] * 4 * (d[:4] == b'ttcf')
    for _ in range(r.choice([1, 1, 1, 2, 4])):
        tag, row, at, size = r.choice(read)
        head = min(size, r.choice([64, 400, size]))
        word = at + (r.randrange(head - 4) & ~1)
        way = r.choice(['bytes', 'bytes', 'count', 'count', 'count', 'offset', 'offset', 'wide', 'cut', 'copy', 'fill'] + ['place', 'length', 'swap'] * (row is not None))
        if way == 'bytes':
            for _ in range(r.choice([1, 3, 10, 40, 200])): d[at + r.randrange(head)] = r.choice([0, 255, 1, r.randrange(256)])
        elif way == 'count':
            v = struct.unpack_from('>H', d, word)[0]
            struct.pack_into('>H', d, word, r.choice([0, 1, 0xFFFF, 0xFFFF, 0x7FFF, 0x8000, v + 1, v - 1, v * 2, v * 256]) & 0xFFFF)
        elif way == 'offset':  # Back to the start, onto itself or near by: this makes loops.
            struct.pack_into('>H', d, word, r.choice([0, 2, 4, 8, 10, word - at, size, r.randrange(64), r.randrange(65536)]) & 0xFFFF)
        elif way == 'wide':
            struct.pack_into('>I', d, word, r.choice([0, 1, 0xFFFFFFFF, 0x7FFFFFFF, 0x80000000, size, len(d), r.randrange(size), 0x10000 * r.randrange(65536)]))
        elif way == 'cut': del d[r.choice([r.randrange(len(d)), at, at + r.randrange(size), 12 + r.randrange(200)]):]
        elif way == 'place': struct.pack_into('>I', d, row + 8, r.choice([0, len(d) - 1, len(d) - 8, 0xFFFFFFF0, at + 1, at + 2, at + r.randrange(64), r.choice(all_tables)[2], r.randrange(len(d))]))
        elif way == 'length': struct.pack_into('>I', d, row + 12, r.choice([0, 1, 4, size - 1, size // 2, size * 2, len(d) - at, len(d), 0xFFFFFFFF, r.randrange(size)]))
        elif way == 'copy':
            n = r.randrange(1, min(size, 4096)); a = at + r.randrange(size - n + 1); b = at + r.randrange(size - n + 1); d[b:b+n] = d[a:a+n]
        elif way == 'fill':
            n = r.randrange(1, min(size, 4096)); a = at + r.randrange(size - n + 1); d[a:a+n] = bytes([r.choice([0, 1, 255])]) * n
        elif way == 'swap':
            other = r.choice([t for t in read if t[1] is not None]); d[row:row+4], d[other[1]:other[1]+4] = other[0], tag
        ways.append(way + ' ' + tag.decode('latin1'))
        if way == 'cut': break
    return ways

def limit(): resource.setrlimit(resource.RLIMIT_AS, (2 << 30, 2 << 30))

def one(job):
    exe, seed, n, name, path, texts, keep, work = job
    r = random.Random(f'{seed}/{n}'); d = bytearray(open(path, 'rb').read()); face = r.randrange(len(texts)); text = texts[face]
    ways = damage(d, face, r)
    if len(texts) > 1 and r.random() < 0.05: face = r.choice([len(texts), 0xFFFFFFFF])
    font = f'{work}/{os.getpid()}.ttf'; open(font, 'wb').write(d)
    out, err = open(font + '.out', 'w+b'), open(font + '.err', 'w+b')
    start = time.time(); p = subprocess.Popen([exe, 'use', font, str(face), text], stdout=out, stderr=err, preexec_fn=limit)
    timer = __import__('threading').Timer(20, p.kill); timer.start()
    _, status, used = os.wait4(p.pid, 0); timer.cancel(); p.returncode = os.waitstatus_to_exitcode(status); took = time.time() - start
    out.seek(0); err.seek(0); said = err.read().decode('latin1')
    if p.returncode == 0:
        words, _, said = out.read().decode().partition(' DIFFERENT '); end = 'DIFFERS' if said else 'used'; spent = [int(x) for x in words.split()[:4]]
    elif said.startswith('blood failure:'): end = 'refused'; spent = [0] * 4
    else: end = 'BROKE'; spent = [0] * 4
    if end in ('BROKE', 'DIFFERS') or took > 2 or used.ru_maxrss > 300000:
        kept = f'{keep}/{seed}-{n}.ttf'; os.makedirs(keep, exist_ok=True); open(kept, 'wb').write(d)
        print(end, f'{took:.2f} s {used.ru_maxrss // 1024} MB', name, 'face', face, kept, ways, spent, said[:300].replace('\n', ' '), flush=True)
    return end, took, used.ru_maxrss, spent, name, n, ways

def prepare(work, fonts):
    """Writes the collections and a text for each face: names, paths and texts."""
    given = []
    for i, f in enumerate(fonts):
        path = f
        if '+' in f:
            from fontTools.ttLib import TTCollection, TTFont
            both = TTCollection(); both.fonts = [TTFont(p) for p in f.split('+')]; path = f'{work}/{i}.ttc'; both.save(path)
        texts = []
        for face in range(len(faces(open(path, 'rb').read()))):
            texts.append(f'{work}/{i}-{face}.txt'); open(texts[-1], 'w', encoding='utf-8').write(text_for(path, face))
        given.append(('+'.join(os.path.basename(p) for p in f.split('+')), path, texts))
    return given

if __name__ == '__main__':
    exe, count, seed, keep, fonts = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5:]
    work = tempfile.mkdtemp(prefix='damage')
    # Linux counts the size of the process that starts a program as memory of the program, so this one stays small.
    with multiprocessing.Pool(1) as pool: given = pool.apply(prepare, (work, fonts))
    jobs = ((exe, seed, n, *given[n % len(given)], keep, work) for n in range(count))
    start = time.time(); ends = collections.Counter(); hit = collections.Counter(); worst = {}; peak = (0,)
    with multiprocessing.Pool() as pool:
        for end, took, memory, spent, font, n, ways in pool.imap_unordered(one, jobs, 16):
            ends[end] += 1; peak = max(peak, (memory // 1024, font, n))
            for w in ways: hit[w.split(' ', 1)[1]] += 1
            for name, v in zip(('process', 'load', 'text', 'glyph at 24', 'glyph at 1000'), (int(took * 1000), *spent)): worst[name] = max(worst.get(name, (0,)), (v, font, n))
    print(f'{count} cases in {time.time() - start:.0f} s:', dict(ends), '; slowest in ms:', worst, '; most MB:', peak)
    print('tables hit:', dict(hit.most_common()))
    __import__('shutil').rmtree(work)
