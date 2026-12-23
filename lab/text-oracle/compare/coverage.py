"""coverage.py EXE FONT PIXELS COUNT: how far our coverage and that of FreeType are, for the first COUNT glyphs, from the
same glyph drawn 16 times larger by FreeType and averaged. Levels of 255."""
import sys,subprocess,numpy as np,freetype as ft
exe,font,px,top=sys.argv[1],sys.argv[2],int(sys.argv[3]),int(sys.argv[4])
S=16; big=ft.Face(font); big.set_char_size(px*S*64,0,72,72); small=ft.Face(font); small.set_char_size(px*64,0,72,72)
def grid(b,l,t,box,k):
    x0,y0,w,h=box; a=np.zeros((h*k,w*k)); 
    if b.width and b.rows:
        s=np.array(b.buffer,np.uint8).reshape(b.rows,b.pitch)[:,:b.width]; r=y0*k-t; c=l-x0*k; a[r:r+b.rows,c:c+b.width]=s
    return a
E={'ours':[],'FreeType':[]}
for l in subprocess.run([exe,'raster',font,str(px),'0'],capture_output=True,text=True).stdout.splitlines():
    p=l.split(' '); g,w,h,left,tp=map(int,p[:5])
    if g>=top or w==0: continue
    box=(left-2,tp+2,w+4,h+4)
    big.load_glyph(g,ft.FT_LOAD_NO_HINTING|ft.FT_LOAD_RENDER|ft.FT_LOAD_NO_BITMAP); s=big.glyph
    t=grid(s.bitmap,s.bitmap_left,s.bitmap_top,box,S).reshape(h+4,S,w+4,S).mean((1,3))
    small.load_glyph(g,ft.FT_LOAD_NO_HINTING|ft.FT_LOAD_RENDER|ft.FT_LOAD_NO_BITMAP); s=small.glyph
    f=grid(s.bitmap,s.bitmap_left,s.bitmap_top,box,1)
    o=np.zeros((h+4,w+4)); o[2:2+h,2:2+w]=np.frombuffer(bytes.fromhex(p[5]),np.uint8).reshape(h,w)
    for n,a in (('ours',o),('FreeType',f)):
        d=np.abs(a-t); E[n].append((d.max(),d.sum(),(t>0).sum()))
for n,e in E.items(): e=np.array(e); print(font.split('/')[-1],px,n,'glyphs',len(e),'max',e[:,0].max().round(1),'mean over ink %.3f'%(e[:,1].sum()/e[:,2].sum()))
