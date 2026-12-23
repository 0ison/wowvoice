"""Draw the panel icons (white 32x32 TGA with alpha). Run from repo root."""
import math
from pathlib import Path
import struct

N, SS = 32, 6

def tri(x, y, left, right):
    return left <= x <= right and abs(y-.5) <= .34*(right-x)/(right-left)

def arc(x, y, cx, r, w, half):
    dx, dy = x-cx, y-.5
    return abs(math.hypot(dx, dy)-r) <= w and dx > 0 and abs(math.atan2(dy, dx)) <= half

def gear(x, y):
    d, a = math.hypot(x-.5, y-.5), math.atan2(y-.5, x-.5)
    return .14 <= d <= (.42 if math.cos(8*a) > 0 else .31)

def replay(x, y):
    dx, dy = x-.5, y-.52
    ring = abs(math.hypot(dx, dy)-.29) <= .055 and not (dx > 0 and dy < 0)
    return ring or (.48 <= x <= .74 and abs(y-.23) <= .17*(.74-x)/.26)

SHAPES = {  # y grows downwards
    'Play': lambda x, y: tri(x, y, .24, .82),
    'Pause': lambda x, y: .18 <= y <= .82 and (.24 <= x <= .42 or .58 <= x <= .76),
    'Next': lambda x, y: tri(x, y, .16, .68) or (.70 <= x <= .82 and .18 <= y <= .82),
    'Stop': lambda x, y: .22 <= x <= .78 and .22 <= y <= .78,
    'Gear': gear,
    'Replay': replay,
    'Speaker': lambda x, y: (.10 <= x <= .30 and .37 <= y <= .63)
        or (.26 <= x <= .50 and abs(y-.5) <= .13+(x-.26)*.95)
        or arc(x, y, .46, .18, .035, .8) or arc(x, y, .46, .34, .035, .8),
}

out = Path('WowVoice/Icons')
out.mkdir(exist_ok=True)
for name, shape in SHAPES.items():
    data = bytearray(struct.pack('<BBBHHBHHHHBB', 0, 0, 2, 0, 0, 0, 0, 0, N, N, 32, 8))
    for row in range(N-1, -1, -1):  # TGA rows go bottom-up
        for col in range(N):
            hit = sum(bool(shape((col+(i+.5)/SS)/N, (row+(j+.5)/SS)/N))
                      for i in range(SS) for j in range(SS))
            data += bytes((255, 255, 255, round(255*hit/SS**2)))
    (out / f'{name}.tga').write_bytes(data)
