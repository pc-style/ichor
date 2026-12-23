"""chrome.py EXE TEXTS FONT PIXELS [R,G,B]: draws each line of TEXTS with a color font in Chrome's canvas and with EXE
(lab.text_oracle.main), and says how far the premultiplied pixels are apart. Needs agent-browser, numpy and a font that
has every line as one glyph."""
import http.server, json, subprocess, sys, threading
import numpy as np
exe, texts_path, font, px = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
ink = sys.argv[5] if len(sys.argv) > 5 else '0,0,0'
texts = [l for l in open(texts_path, encoding='utf8').read().split('\n') if l]
cell, cols, batch = px * 2, 40, 800
page = f'''<!doctype html><meta charset=utf8><body><script>
(async()=>{{const t={json.dumps(texts)};const f=new FontFace('E','url(/font.ttf)');await f.load();document.fonts.add(f);
for(let s=0;s<t.length;s+={batch}){{const p=t.slice(s,s+{batch}),c=document.createElement('canvas');
c.width={cols * cell};c.height=Math.ceil(p.length/{cols})*{cell};
const x=c.getContext('2d',{{willReadFrequently:true}});x.font='{px}px E';x.fillStyle='rgb({ink})';
p.forEach((e,i)=>x.fillText(e,(i%{cols})*{cell}+{px // 4},Math.floor(i/{cols})*{cell}+{px + px // 4}));
await fetch('/put?'+s,{{method:'POST',body:x.getImageData(0,0,c.width,c.height).data}});}}
await fetch('/done',{{method:'POST'}})}})()</script>'''
sheets, done = {}, threading.Event()
class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_): pass
    def do_GET(self):
        is_font = self.path == '/font.ttf'
        self.send_response(200)
        self.send_header('content-type', 'font/ttf' if is_font else 'text/html')
        self.end_headers()
        self.wfile.write(open(font, 'rb').read() if is_font else page.encode())
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get('content-length') or 0))
        if self.path == '/done': done.set()
        else: sheets[int(self.path.split('?')[1])] = np.frombuffer(body, np.uint8).reshape(-1, cols * cell, 4)
        self.send_response(200)
        self.end_headers()
server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
subprocess.run(['agent-browser', 'open', f'http://127.0.0.1:{server.server_port}/'], stdout=subprocess.DEVNULL, timeout=40)
assert done.wait(60), 'no answer from Chrome'
theirs = np.zeros((len(texts), cell, cell, 4), int)
for at, sheet in sheets.items():
    for i in range(min(batch, len(texts) - at)):
        r, c = divmod(i, cols)
        theirs[at + i] = sheet[r * cell:(r + 1) * cell, c * cell:(c + 1) * cell]
theirs[..., :3] = (theirs[..., :3] * theirs[..., 3:] + 127) // 255
raw = subprocess.run([exe, 'cells', texts_path, font, str(px), *ink.split(',')], capture_output=True, check=True).stdout
ours = np.frombuffer(raw, np.uint8).reshape(theirs.shape).astype(int)
off = np.abs(theirs - ours)
drawn = np.maximum((np.maximum(theirs[..., 3], ours[..., 3]) > 0).sum((1, 2)), 1)
mean = off.sum((1, 2, 3)) / (4 * drawn)
print('texts', len(texts), 'mean %.2f' % mean.mean(), 'worst text %.2f' % mean.max(), 'blank here', int((ours[..., 3].max((1, 2)) == 0).sum()), 'blank there', int((theirs[..., 3].max((1, 2)) == 0).sum()))
for i in np.argsort(-mean)[:10]: print('  %.2f' % mean[i], texts[i], [hex(ord(c)) for c in texts[i]])
