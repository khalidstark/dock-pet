#!/usr/bin/env python3
"""Key the green-screen clips in out/ and write sprite sheets (PNG grid, 10 columns) + sprites.json into ../app/Resources.
Every clip starts from the same frame, so one fixed crop keeps the character the same size and on the same ground line."""
import glob, json, os, subprocess, sys, tempfile
import numpy as np
from PIL import Image

W = os.path.dirname(os.path.abspath(__file__)); RES = os.path.join(W, '..', 'app', 'Resources')
CROP = (610, 250, 1310, 960)      # x0, y0, x1, y1 in the 1920x1080 clip
FEET_Y, HEAD_Y = 936, 296         # ground line and top of the hair when standing
BODY = 240                        # standing height in the sheet, px
FPS, COLS = 12, 10
sc = BODY / (FEET_Y - HEAD_Y)

def key(a):
    r, g, b = a[..., 0], a[..., 1], a[..., 2]
    d = g - np.maximum(r, b)
    alpha = np.clip((70 - d) / 40, 0, 1)
    g2 = np.minimum(g, np.maximum(r, b) + 12)
    return np.dstack([r, g2, b, alpha * 255]).astype(np.uint8)

meta_p = os.path.join(RES, 'sprites.json')
meta = json.load(open(meta_p)) if os.path.exists(meta_p) else {}
for clip in sys.argv[1:]:
    name = os.path.splitext(os.path.basename(clip))[0].replace('pet_', '')
    tmp = tempfile.mkdtemp()
    subprocess.run(['ffmpeg', '-v', 'error', '-i', clip, '-vf', f'fps={FPS},scale=1920:1080', f'{tmp}/%03d.png'], check=True)
    fr = []
    for p in sorted(glob.glob(f'{tmp}/*.png')):
        k = Image.fromarray(key(np.asarray(Image.open(p).convert('RGB')).astype(np.float32))).crop(CROP)
        fr.append(k.resize((round(k.width * sc), round(k.height * sc)), Image.LANCZOS))
    fw, fh = fr[0].size; rows = -(-len(fr) // COLS)
    sheet = Image.new('RGBA', (fw * COLS, fh * rows))
    for i, f in enumerate(fr):
        sheet.paste(f, ((i % COLS) * fw, (i // COLS) * fh))
    sheet.save(os.path.join(RES, name + '.png'))
    meta[name] = {'file': name + '.png', 'frameW': fw, 'frameH': fh, 'frames': len(fr), 'cols': COLS, 'fps': FPS,
                  'baseline': round((FEET_Y - CROP[1]) * sc), 'bodyH': BODY}
    rv = Image.new('RGB', sheet.size, (40, 60, 70)); rv.paste(sheet, (0, 0), sheet)
    rv.save(os.path.join(W, 'review', name + '.jpg'), quality=85)
    print(name, len(fr), 'frames', fw, 'x', fh)
json.dump(meta, open(meta_p, 'w'), indent=1)
