"""Generate seek points for the 2.4.3 PlayMusic API. Run from repo root."""
import ctypes as c
import hashlib
from pathlib import Path
import re
import struct
import sys
import zipfile

class Page(c.Structure):
    _fields_ = [('header', c.c_void_p), ('hlen', c.c_long),
                ('body', c.c_void_p), ('blen', c.c_long)]

checksum = c.CDLL('libogg.so.0').ogg_page_checksum_set
checksum.argtypes = [c.POINTER(Page)]
checksum.restype = None

def pages(data):
    pos = 0
    while pos < len(data):
        assert data[pos:pos+4] == b'OggS'
        h = 27 + data[pos+26]
        size = h + sum(data[pos+27:pos+h])
        yield data[pos:pos+size], struct.unpack_from('<q', data, pos+6)[0], h
        pos += size

def build(data, key, root):
    stream = list(pages(data))
    assert data[29:35] == b'vorbis' and stream[1][1] == 0
    rate = struct.unpack_from('<I', data, 40)[0]
    points = []
    for i in range(4, len(stream), 2):
        start = stream[i-1][1]
        if stream[i][0][5] & 1 or stream[-1][1]-start < rate//2:
            continue
        out = bytearray(stream[0][0]+stream[1][0])
        for number, (raw, end, h) in enumerate(stream[i:], 2):
            page = bytearray(raw)
            struct.pack_into('<q', page, 6, end-start)
            struct.pack_into('<II', page, 18, number, 0)
            ptr = c.addressof(c.c_char.from_buffer(page))
            checksum(c.byref(Page(ptr, h, ptr+h, len(page)-h)))
            out.extend(page)
        # First packet primes the Vorbis overlap (512 samples at 16 kHz).
        assert data[56] == 0xaa and rate == 16000
        points.append(round((start+512)/rate, 4))
        folder = root / key[:-1].zfill(5)[:2]
        folder.mkdir(exist_ok=True)
        (folder / f'{key}_{len(points)}.ogg').write_bytes(out)
    return points

if __name__ == '__main__':
    source = Path(sys.argv[1])
    with source.open('rb') as f:
        if hashlib.file_digest(f,'sha256').hexdigest() != 'dd954a150ebd5e8e193edeb8b6605af381b7327b1386d82539c61ce8dafb8725':
            sys.exit('Expected WowVoice-bc-2.4.3.zip v1.0')
    root = Path('WowVoice/Resume')
    root.mkdir(exist_ok=True)
    lines = ['WowVoiceResume = {']
    with zipfile.ZipFile(source) as z:
        # Only import unmodified resources. Never overwrite the patched player.
        for filename in ('Durations.lua', 'Hash.lua', 'Index.lua', 'License.lua'):
            z.extract('WowVoice/' + filename, '.')
        Path('WowVoiceSounds').mkdir(exist_ok=True)
        for name in z.namelist():
            if name.startswith('WowVoiceSounds/') and name.endswith('.toc'):
                z.extract(name, '.')
            match = re.fullmatch(r'WowVoiceSounds/(\d+[apc])\.ogg',name)
            if match:
                key = match[1]
                data = z.read(name)
                Path(name).write_bytes(data)
                points = build(data, key, root)
                if points:
                    lines.append('["%s"]={%s},' % (key, ','.join(map(str,points))))
    Path('WowVoice/Resume.lua').write_text('\n'.join(lines)+'\n}\n')
