import sys,struct
from pathlib import Path
from capstone import *
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'Reference/lofree-flow-via/tools'))
import oe915
b=oe915.load_stock()
cs=Cs(CS_ARCH_ARM,CS_MODE_THUMB)
cs.skipdata=True
def listing(a,n):
    for i,_,m,o in cs.disasm_lite(b[a:a+n],a):
        if '[pc,' in o:
            l=(i+4)&~3
            l+=int(o.split('#')[1].split(']')[0],0)
            o+=f' ; {l:x} -> {int.from_bytes(b[l:l+4],"little"):x}'
        yield (i,m,o)
if __name__=='__main__':
    for arg in sys.argv[1:]:
        if ':' in arg:
            for i,m,o in listing(*[int(x,16) for x in arg.split(':')]):print('%05x'%i,m,o)
        else:
            print(arg, [hex(i) for i,m,o in listing(0x2000,0x22370) if o=='#0x'+arg or o.endswith('-> '+arg) or ('; '+arg+' ->') in o])
