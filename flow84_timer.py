"""Offline investigation for Flow84 OE915 v2.52, repository a9b3cd0.
python3 flow84_timer.py stock/CompxUpgradeBinFile.bin [--out candidate.bin]
https://github.com/vsydorenko91/lofree-flow-via/tree/a9b3cd0a00b0bbc483e2f589208400f941828653
Read-only by default. --out creates a new experimental image, never overwrites.
No hardware I/O. This timer's role and clock rate require physical verification.
"""
# Evidence (addresses equal offsets for the stock application):
# 1bfb0 / 1bfc6: matrix changes set or clear 40039f. 2036a..20372:
# when set, call 15d34 to rearm 4002e4. 202f2..202fa initializes twice.
# 1bb90 and 1c3f0 test expiration. 5b0c reads 82601c (rate inferred).
# This tests only the timer, not its callers, radio, power states or USB.
# tools/flash.py at a9b3cd0 rejects equal-size images. Do not flash this file.
import argparse, hashlib, struct, zlib
from pathlib import Path

SHA = '7c061d9ce66c0b45e7d9f02e5d467af78cd537a88529b90fccb5dbf6dbccc7de'
SITES = (0x15d70, 0x20460)
MASK = 0xfffffff
TIMER = 0x4002e4
def check(ok):
    if not ok:
        raise ValueError("Unexpected firmware or test result")
def word(d,p):
    return struct.unpack_from('<I',d,p)[0]
def digest(d):
    return hashlib.sha256(d).hexdigest()
def seal(d):
    struct.pack_into('>I',d,0x1e2,zlib.crc32(d[0x2000:]) ^ 0xffffffff)
    n = word(d,4)
    check(8 <= n < 0x2000)
    struct.pack_into('<I',d,0,(0x55555555-sum(d[8:n])) & 0xffffffff)

# Minimal Thumb interpreter restricted to the two stock routines. The clock
# call is stubbed. Only the top-level return is needed, so stack is elided.
def run(d,pc,now,mem,arg=0):
    r = [TIMER,arg]+[0]*6
    for _ in range(64):
        op = struct.unpack_from('<H',d,pc)[0]
        pc += 2
        a,b = op & 7,(op>>3)&7
        k = (op>>8)&7
        if op in (0xb570,0xb510): continue
        elif op in (0xbd70,0xbd10): return r[0]
        elif op == 0xf7ef or op == 0xf7e8:
            lo=struct.unpack_from('<H',d,pc)[0]
            check(pc+2+((op&2047)-2048)*4096+(lo&2047)*2==0x5b0c)
            pc+=2
            r[0]=now
        elif op & 0xf800 == 0x4800: r[k]=word(d,((pc+2)&~3)+4*(op&255))
        elif op & 0xf800 == 0x2000: r[k]=op&255
        elif op & 0xf800 == 0: r[a]=r[b]<<((op>>6)&31)
        elif op & 0xf800 == 0x2800: x,y=r[k],op&255
        elif op & 0xffc0 == 0x4280: x,y=r[a],r[b]
        elif op & 0xf000 == 0xd000:
            if {0:x==y,9:x<=y,3:x<y}[(op>>8)&15]:
                pc+=2+2*(op&255)
        elif op & 0xffc0 == 0x4240: r[a]=-r[b]
        elif op & 0xffc0 == 0x4380: r[a]&=~r[b]
        elif op & 0xfe00 == 0x1800: r[a]=r[b]+r[(op>>6)&7]
        elif op & 0xfe00 == 0x1a00: r[a]=r[b]-r[(op>>6)&7]
        elif op == 0x1e40: r[0]-=1
        elif op & 0xffc0 == 0x6000: mem[r[b]]=r[a]
        elif op & 0xffc0 == 0x6800: r[a]=mem[r[b]]
        else: raise ValueError(hex(op))
        r=[v&0xffffffff for v in r]
    raise ValueError("No return")

def verify(d,ticks):
    for site,load in zip(SITES,(0x15d5e,0x202f6)):
        for i,addr in enumerate((site,site+4)):
            pc=load+i*2
            ins=word(d,pc)&65535
            check(ins>>8==0x49-i and ((pc+4)&~3)+4*(ins&255)==addr)
        check(word(d,site+4)==TIMER and word(d,site)==ticks)
        for start in (0,123456,MASK-ticks,MASK-100):
            mem={}
            run(d,0x15c34,start,mem,word(d,site))
            # Stock subtracts 0xfffffff on wrap, hence a one-tick difference.
            delay=ticks+int(start+ticks>MASK)
            check(mem[TIMER]==(start+delay)&MASK)
            for elapsed in (0,1920000-1,1920000,delay-1,delay,delay+1):
                tmp=mem.copy()
                now=(start+elapsed)&MASK
                check(run(d,0x1cffc,now,tmp)==int(elapsed>=delay))
                if elapsed>=delay:
                    check(tmp[TIMER]==0xf0000000 and run(d,0x1cffc,now,tmp)==0)
    print('PASS',ticks,'ticks / assumed 3200 Hz =',ticks/3200,'s')
def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('stock',type=Path)
    p.add_argument('--out',type=Path)
    args=p.parse_args()
    raw=args.stock.read_bytes()
    check(digest(raw)==SHA)
    verify(raw,1920000)
    d=bytearray(raw)
    seal(d)
    check(d==raw)
    for site in SITES: struct.pack_into('<I',d,site,11520000)
    seal(d)
    verify(d,11520000)
    diff=[i for i,(a,b) in enumerate(zip(raw,d)) if a!=b]
    check([i for i in diff if i>=8192]==[s+j for s in SITES for j in (1,2)])
    print('Changed file offsets:',*[hex(i) for i in diff])
    print('Candidate SHA256:',digest(d))
    if args.out:
        with args.out.open('xb') as f: f.write(d)
if __name__=='__main__': main()
