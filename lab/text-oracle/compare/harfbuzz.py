"""harfbuzz.py EXE FILE DIRECTION FONT...: compares every run that EXE (lab.text_oracle.main) shapes with HarfBuzz."""
import sys,subprocess,uharfbuzz as hb,unicodedata
exe,path,direction,*fonts=sys.argv[1:]
r=subprocess.run([exe,'shape',path,direction,*fonts],capture_output=True,text=True)
if r.returncode: print('exit',r.returncode,r.stderr[-2000:]); sys.exit(1)
faces=[hb.Face(hb.Blob.from_file_path(f)) for f in fonts]
F=[hb.Font(f) for f in faces]
lines=open(path,encoding='utf-8',newline='\n').read().split('\n')
from fontTools.ttLib import TTFont
cm=[TTFont(f,fontNumber=0,lazy=True).getBestCmap() for f in fonts]
gid=[TTFont(f,lazy=True).getReverseGlyphMap() for f in fonts]
up0=faces[0].upem
IGN=set([0xAD,0x34F,0x61C,0x115F,0x1160,0x17B4,0x17B5,0x3164,0xFEFF,0xFFA0]+list(range(0x180B,0x1810))+list(range(0x200B,0x2010))+list(range(0x202A,0x202F))+list(range(0x2060,0x2070))+list(range(0xFE00,0xFE10))+list(range(0xE0000,0xE1000)))
good=bad=glyphs=0
for l in r.stdout.splitlines():
    p=l.split(' '); n,f,level,a,b=map(int,p[:5]); width=float(p[5]); raw=lines[n].encode()
    seg=raw[a:b].decode()
    if seg in '\t\n\r': continue
    mine=[]
    for g in p[6:]:
        i,rest=g.split('@'); by,xy=rest.split(':'); x,y=xy.split(',')
        mine.append((int(i),int(by),float(x),float(y)))
    k=up0/faces[f].upem
    buf=hb.Buffer(); full=raw.decode(); ca=len(raw[:a].decode()); cb=len(raw[:b].decode())
    buf.add_str(full,ca,cb-ca)
    buf.direction='rtl' if level&1 else 'ltr'
    buf.guess_segment_properties(); buf.direction='rtl' if level&1 else 'ltr'
    buf.flags=hb.BufferFlags.REMOVE_DEFAULT_IGNORABLES if hasattr(hb,'BufferFlags') else 0
    buf.cluster_level=hb.BufferClusterLevel.MONOTONE_CHARACTERS
    hb.shape(F[f],buf)
    space=gid[f][cm[f][32]] if 32 in cm[f] else -1
    x=0; theirs=[]
    for i,q in zip(buf.glyph_infos,buf.glyph_positions):
        if i.codepoint!=space: theirs.append((i.codepoint,len(full[:i.cluster].encode()),(x+q.x_offset)*k,-q.y_offset*k))
        x+=q.x_advance
    same=len(mine)==len(theirs) and all(m[0]==t[0] and abs(m[2]-t[2])<=1.01 and abs(m[3]-t[3])<=1.01 for m,t in zip(mine,theirs)) and abs(width-x*k)<=1.01
    glyphs+=len(theirs)
    if same: good+=1
    else:
        bad+=1
        if bad<=12:
            print('LINE',n,'font',f,'level',level,repr(seg),'width',width,x*k)
            for j in range(max(len(mine),len(theirs))):
                m=mine[j] if j<len(mine) else None; t=theirs[j] if j<len(theirs) else None
                if m is None or t is None or m[0]!=t[0] or abs(m[2]-t[2])>1.01 or abs(m[3]-t[3])>1.01: print('   ',j,'ours',m,'hb',t)
print(path.split('/')[-1],direction,'runs same',good,'different',bad,'glyphs',glyphs)
