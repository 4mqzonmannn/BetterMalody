# Mach-O の LC_LOAD_DYLIB のうち、指定パスの compatibility_version を 1.0.0 に書き換える (AppKit→UIKit 張り替え後の dyld 版チェック対策)
import struct, sys
path, target = sys.argv[1], sys.argv[2].encode()
b = bytearray(open(path, 'rb').read())
magic, _, _, _, ncmds, _, _, _ = struct.unpack_from('<IiiIIIII', b, 0)
assert magic == 0xfeedfacf
off = 32; n = 0
for _ in range(ncmds):
    cmd, size = struct.unpack_from('<II', b, off)
    if cmd in (0xc, 0x80000018, 0x8):  # LOAD_DYLIB, LOAD_WEAK_DYLIB
        name_off = struct.unpack_from('<I', b, off + 8)[0]
        name = bytes(b[off + name_off: off + size]).split(b'\0')[0]
        if name == target:
            struct.pack_into('<I', b, off + 20, 0x10000); n += 1
    off += size
open(path, 'wb').write(b)
print('patched', n)
