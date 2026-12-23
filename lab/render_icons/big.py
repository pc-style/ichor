# big.py OUT: writes files of about 1 MB, each made to cost as much as it can, and OUT/list.txt with their names
# for `lab.render_icons check`.
import os
import sys

out = os.path.abspath(sys.argv[1])
os.makedirs(out, exist_ok=True)
N = 1_000_000
head = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">'

def fill(piece):
    return piece * (N // len(piece))

files = {
 'zigzag': head+'<path d="M0 0'+fill('L24 24 0 24 24 0 ')+'"/></svg>',
 'curves': head+'<path d="M0 0'+fill('c1e5-1e5-1e5 1e5 0 0')+'"/></svg>',
 'arcs': head+'<path d="M0 0'+fill('a9 9 0 1 1 1 1a9 9 0 1 1-1-1')+'"/></svg>',
 'shapes': head.replace('fill="none"','fill="currentColor"')+fill('<path d="M0 0L24 24 0 24 24 0"/>')+'</svg>',
 'groups': head+fill('<path opacity=".5" d="M0 0L24 24"/>')+'</svg>',
 'attributes': '<svg viewBox="0 0 24 24" '+' '.join(f'a{i}=""' for i in range(100000))+'></svg>',
 'unseen': '<svg viewBox="0 0 24 24" '+' '.join(f'data-{i}=""' for i in range(80000))+'></svg>',
 'comments': fill('<!---->')+head+'</svg>',
 'open-comment': head+'<!--'+'-'*N,
 'open-quote': head+'<path d="'+'0'*N,
 'digits': head+'<path d="M'+'1'*N+' 0"/></svg>',
 'small-digits': head+'<path d="M0.'+'0'*N+'1 0L9 9"/></svg>',
 'exponent': head+'<path d="M1e'+'9'*N+' 0"/></svg>',
 'nested': head+fill('<g>'),
 'spaces': head+'<path d="M'+' '*N+'1 1L9 9"/></svg>',
 'long-name': '<'+'x'*N+'>',
 'points': head+'<polygon points="'+fill('0,0 24,24 0,24 ')+'"/></svg>',
}
with open(out+'/list.txt','w') as l:
    for k,v in files.items():
        open(f'{out}/{k}.svg','w').write(v); l.write(f'{out}/{k}.svg\n')
