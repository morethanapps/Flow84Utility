"""Offline oracle only. Never import HID modules or invoke the flasher."""
import hashlib, struct, sys
from pathlib import Path
root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root/'Reference/lofree-flow-via/tools'))
import oe915

def image(minutes):
    buf = bytearray(oe915.load_stock())
    for off in (0x15d70, 0x20460):
        assert buf[off:off+4] == bytes.fromhex('004c1d00')
        struct.pack_into('<I', buf, off, minutes * 60 * 3200)
    return oe915.seal(buf)

if __name__ == '__main__':
    stock = oe915.load_stock()
    sha = lambda data: hashlib.sha256(data).hexdigest()
    print(len(stock),sha(stock[8192:]),sha(stock[0x22819:0x22883]),sha(oe915.BOOT_DESCRIPTOR))
    for m in (10,30,60,120,240):
        data=image(m)
        reports=list(oe915.upgrade_reports(data))
        print(m,sha(data),len(reports),sha(b''.join(reports)))
        print([(hex(i),hex(x),hex(y)) for i,(x,y) in enumerate(zip(stock,data)) if x!=y])
    target=root/'build/oracle'
    target.mkdir(exist_ok=True,parents=True)
    (target/'60.bin').write_bytes(image(60))
