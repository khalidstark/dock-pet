#!/usr/bin/env python3
"""Cut the combined sheet (12 animations x 7 frames on a noisy background) into clean strips in ../app/Resources."""
import json, os, sys
import numpy as np
from PIL import Image
from scipy import ndimage as ndi

W = os.path.dirname(os.path.abspath(__file__)); RES = os.path.join(W, '..', 'app', 'Resources')
im = Image.open(os.path.join(W, 'manus', 'sheet1.png')).convert('RGBA'); a = np.asarray(im).copy()
mask = a[..., 3] >= 235
lab, n = ndi.label(mask)
sizes = ndi.sum(mask, lab, range(1, n + 1))
ROWS = [(20, 180), (195, 360), (372, 528), (540, 710)]
COLS = [(0, 700), (700, 1400), (1400, 2172)]
NAMES = [['walk', 'idle2', 'wave'], ['talk', 'think2', 'angry'], ['sleep', 'wake', 'laptop2'], ['celebrate', 'hoodie_idle', 'hoodie_walk']]
FPS = {'walk': 9, 'hoodie_walk': 6, 'hoodie_idle': 4, 'talk': 8, 'wave': 9, 'angry': 9, 'sleep': 6, 'wake': 7, 'celebrate': 10}
objs = ndi.find_objects(lab)
big = [(i + 1, o) for i, o in enumerate(objs) if sizes[i] >= 1500]
small = [(i + 1, o) for i, o in enumerate(objs) if 12 <= sizes[i] < 1500]
print('big', len(big), 'small', len(small))
meta_p = os.path.join(RES, 'sprites.json'); meta = json.load(open(meta_p))
BODY = None
report = []
for r, (y0, y1) in enumerate(ROWS):
    for c, (x0, x1) in enumerate(COLS):
        name = NAMES[r][c]
        fr = [(i, o) for i, o in big if y0 <= (o[0].start + o[0].stop) / 2 < y1 and x0 <= (o[1].start + o[1].stop) / 2 < x1]
        fr.sort(key=lambda t: t[1][1].start)
        boxes = []
        for i, o in fr:
            m = lab == i
            # effects floating near this frame (steam, sparkles) belong to it
            bx0, bx1, by0, by1 = o[1].start, o[1].stop, o[0].start, o[0].stop
            for j, so in small:
                cx, cy = (so[1].start + so[1].stop) / 2, (so[0].start + so[0].stop) / 2
                if bx0 - 14 <= cx <= bx1 + 14 and y0 <= cy < by1 and name in ('angry', 'think2', 'sleep', 'wake', 'celebrate'):
                    m |= lab == j
            ys, xs = np.where(m)
            boxes.append((m, xs.min(), xs.max() + 1, ys.min(), ys.max() + 1))
        report.append((name, len(boxes), [b[2] - b[1] for b in boxes]))
        if not boxes: continue
        ground = max(b[4] for b in boxes)
        # centre each frame on its lower body so raised arms don't shove him sideways
        def cxof(b):
            m, bx0, bx1, by0, by1 = b
            low = m[by0 + int((by1 - by0) * 0.7):by1, bx0:bx1]
            xs = np.where(low.any(0))[0]
            return bx0 + (xs.min() + xs.max() + 1) / 2 if len(xs) and name not in ('sleep',) else (bx0 + bx1) / 2
        half = int(max(max(cxof(b) - b[1], b[2] - cxof(b)) for b in boxes)) + 4
        top = min(b[3] for b in boxes) - 3
        fw, fh = half * 2, ground - top + 2
        strip = Image.new('RGBA', (fw * len(boxes), fh))
        for k, b in enumerate(boxes):
            m, bx0, bx1, by0, by1 = b
            cut = a[by0:by1, bx0:bx1].copy(); cut[..., 3] = np.where(m[by0:by1, bx0:bx1], 255, 0)
            strip.paste(Image.fromarray(cut), (k * fw + half - int(round(cxof(b) - bx0)), by0 - top))
        if name == 'idle2': BODY = boxes[0][4] - boxes[0][3]
        if name in ('idle2', 'think2', 'laptop2'): continue      # the smoother existing sheets are kept for these
        strip.save(os.path.join(RES, name + '.png'))
        meta[name] = {'file': name + '.png', 'frameW': int(fw), 'frameH': int(fh), 'frames': len(boxes), 'cols': len(boxes),
                      'fps': FPS.get(name, 8), 'baseline': int(ground - top), 'bodyH': 0}
        rv = Image.new('RGB', (strip.width * 2, strip.height * 2), (60, 120, 125)); s2 = strip.resize(rv.size, Image.NEAREST); rv.paste(s2, (0, 0), s2)
        rv.save(os.path.join(W, 'review', 'm_' + name + '.jpg'), quality=90)
for name in sum(NAMES, []):
    if name in meta: meta[name]['bodyH'] = int(BODY)

# ---- the larger "think" sheet: 8 frames on a baked-in checkerboard
g = np.asarray(Image.open(os.path.join(W, 'manus', 'think_gemini.jpg')).convert('RGB')).astype(np.float32)
mx, mn = g.max(-1), g.min(-1)
grey = ((mx - mn) < 26) & (mx > 85) & (mx < 235)                 # checkerboard greys
gl, gn = ndi.label(grey)
edge = np.unique(np.concatenate([gl[0], gl[-1], gl[:, 0], gl[:, -1]]))
bg = np.isin(gl, edge[edge > 0])
fg = ndi.binary_opening(~bg, iterations=2)
fl, fn = ndi.label(fg)
fs = ndi.sum(fg, fl, range(1, fn + 1))
fg = np.isin(fl, [i + 1 for i, v in enumerate(fs) if v >= 400])
fg = ndi.binary_fill_holes(fg)
fl, fn = ndi.label(fg)
fs = ndi.sum(fg, fl, range(1, fn + 1)); fo = ndi.find_objects(fl)
chars = sorted([i for i in range(fn) if fs[i] >= 20000], key=lambda i: fo[i][1].start)
masks = [fl == i + 1 for i in chars]
for i in range(fn):                                              # light bulbs go with the nearest character
    if fs[i] < 20000:
        cx = (fo[i][1].start + fo[i][1].stop) / 2
        k = min(range(len(chars)), key=lambda k: abs((fo[chars[k]][1].start + fo[chars[k]][1].stop) / 2 - cx))
        masks[k] |= fl == i + 1
ys = np.where(fg.any(1))[0]; top, ground = ys.min() - 4, ys.max() + 2
body = fo[chars[0]][0].stop - fo[chars[0]][0].start
sc = 240 / body
half = max(fo[i][1].stop - fo[i][1].start for i in chars) // 2 + 10
fw, fh = int(half * 2 * sc), int((ground - top) * sc)
strip = Image.new('RGBA', (fw * len(chars), fh))
for k, i in enumerate(chars):
    cx = (fo[i][1].start + fo[i][1].stop) // 2
    x0 = max(0, cx - half); m = masks[k][top:ground, x0:cx + half]
    rgba = np.dstack([g[top:ground, x0:cx + half], m * 255]).astype(np.uint8)
    c2 = Image.fromarray(rgba).resize((int(rgba.shape[1] * sc), fh), Image.LANCZOS)
    strip.paste(c2, (k * fw, 0))
strip.save(os.path.join(RES, 'think.png'))
meta['think'] = {'file': 'think.png', 'frameW': fw, 'frameH': fh, 'frames': len(chars), 'cols': len(chars), 'fps': 4, 'baseline': fh - 2, 'bodyH': 240}
rv = Image.new('RGB', strip.size, (60, 120, 125)); rv.paste(strip, (0, 0), strip); rv.save(os.path.join(W, 'review', 'm_think.jpg'), quality=90)

json.dump(meta, open(meta_p, 'w'), indent=1)
for r in report: print(*r)
print('standing height', BODY)
