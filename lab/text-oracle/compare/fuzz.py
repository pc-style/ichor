"""fuzz.py SEED COUNT OUT BLOCKS FONT: random words from the font's characters in the given hex ranges."""
import sys,random,unicodedata
from fontTools.ttLib import TTFont
seed,count,out,blocks,font=sys.argv[1:]
random.seed(int(seed)); cm=TTFont(font,lazy=True).getBestCmap()
rs=[tuple(int(x,16) for x in b.split('-')) for b in blocks.split(',')]
cs=[c for a,b in rs for c in range(a,b+1) if c in cm and unicodedata.category(chr(c))[0]!='C' and c not in(9,10,13)]
marks=[c for c in cs if unicodedata.category(chr(c))[0]=='M']; base=[c for c in cs if c not in set(marks)]
L=[]
for _ in range(int(count)):
    s=''
    for _ in range(random.randint(1,6)):
        for _ in range(random.randint(1,8)):
            s+=chr(random.choice(base))
            while marks and random.random()<.25: s+=chr(random.choice(marks))
        s+=' '
    L.append(s.strip() or 'x')
open(out,'w',encoding='utf-8',newline='\n').write('\n'.join(L)+'\n')
