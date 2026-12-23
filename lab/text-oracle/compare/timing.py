"""timing.py TEXTFILE FONT REPEATS: how long HarfBuzz takes for the first 10,000 lines. Prints the fastest repeat."""
import sys, time
import uharfbuzz as hb
lines = open(sys.argv[1]).read().splitlines()[:10000]
font = hb.Font(hb.Face(hb.Blob.from_file_path(sys.argv[2])))
best = bare = 1e9
for _ in range(int(sys.argv[3])):
    for shape in (True, False):
        t = time.perf_counter()
        for l in lines:
            b = hb.Buffer(); b.add_str(l); b.guess_segment_properties()
            if shape: hb.shape(font, b, {})
        t = time.perf_counter() - t
        if shape: best = min(best, t)
        else: bare = min(bare, t)
print(f"HarfBuzz {hb.version_string()}: {best*1e3:.1f} ms, of which buffers {bare*1e3:.1f} ms")
