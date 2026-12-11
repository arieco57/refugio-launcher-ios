# The main thread's stack size, in the executable's LC_MAIN (what Apple's `ld -stack_size` writes):
#   stacksize.py <executable> <bytes, 0x... allowed>
import struct, sys
path, size = sys.argv[1], int(sys.argv[2], 0)
with open(path, 'r+b') as f:
    magic, _, _, _, ncmds, _, _, _ = struct.unpack('<8I', f.read(32))
    assert magic == 0xfeedfacf, 'not a 64-bit Mach-O'
    for _ in range(ncmds):
        at = f.tell()
        cmd, length = struct.unpack('<II', f.read(8))
        if cmd == 0x80000028:           # LC_MAIN: entryoff, stacksize
            f.seek(at + 16); f.write(struct.pack('<Q', size))
            sys.exit(0)
        f.seek(at + length)
sys.exit('no LC_MAIN')
