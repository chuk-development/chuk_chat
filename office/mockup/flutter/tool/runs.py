"""Print the vertical (or horizontal) runs of 'ink' along one pixel column (row)
in the web and flutter screenshot, to compare positions exactly.

  python3 tool/runs.py <shot.png> x=<X> [y0 y1]   # column X, rows y0..y1
  python3 tool/runs.py <shot.png> y=<Y> [x0 x1]   # row Y, columns x0..x1
"""
import sys
from pathlib import Path

from PIL import Image

repo = Path(__file__).resolve().parents[4]
name, axis = sys.argv[1], sys.argv[2]
a, b = (int(v) for v in sys.argv[3:5]) if len(sys.argv) > 4 else (0, None)


def runs(path):
    im = Image.open(path).convert('RGB')
    w, h = im.size
    k, v = axis.split('=')
    v = int(v)
    end = b if b is not None else (h if k == 'x' else w)
    px = [im.getpixel((v, i) if k == 'x' else (i, v)) for i in range(a, end)]
    bg = px[0]
    out, start = [], None
    for i, p in enumerate(px + [bg]):
        ink = max(abs(p[c] - bg[c]) for c in range(3)) > 24
        if ink and start is None:
            start = i
        elif not ink and start is not None:
            out.append(f'{a + start}-{a + i - 1}')
            start = None
    return ' '.join(out)


for side in ('web', 'flutter'):
    print(f'{side:8}', runs(repo / '_scratch/office-mockup' / side / name))
