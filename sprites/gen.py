#!/usr/bin/env python3
"""Generate the dock pet's character clips from shots.json -> out/<id>.mp4 (Higgsfield, Kling image-to-video).

usage: python gen.py [shot_id ...]     (no ids = every shot not generated yet)

Each shot is {id, model, from, args, usd}; `from` is an image in out/ used as the first frame.
Spend is logged in out/spend.json and nothing is submitted past BUDGET.
The key (HF_KEY=id:secret) is read from the environment or from KEY_FILE and is never printed.
"""
import json, os, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor

BUDGET = 2.00                                   # hard stop for the pet's sprites
KEY_FILE = os.path.expanduser("~/Documents/video-editor-bassam/projects/tecc-trailer/.env.local")
W = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(W, "out"); os.makedirs(OUT, exist_ok=True)
SPEND = os.path.join(OUT, "spend.json")

if not os.environ.get("HF_KEY") and os.path.exists(KEY_FILE):
    for line in open(KEY_FILE):
        line = line.strip()
        if line.startswith("HF_KEY="):
            os.environ["HF_KEY"] = line.split("=", 1)[1].strip().strip("'\"")

import higgsfield_client as hf  # noqa: E402  (reads HF_KEY at import)


def spent():
    return json.load(open(SPEND)) if os.path.exists(SPEND) else {"total": 0.0, "items": []}


def ext(s):
    return "mp4" if "video" in s["model"] else "jpg"


def path(sid, e):
    return os.path.join(OUT, f"{sid}.{e}")


def upload(sid):
    cache_p = os.path.join(OUT, "uploads.json")
    cache = json.load(open(cache_p)) if os.path.exists(cache_p) else {}
    if sid not in cache:
        for attempt in range(4):
            try:
                cache[sid] = hf.upload_file(path(sid, "jpg"))
                break
            except Exception:
                if attempt == 3:
                    raise
                time.sleep(3 * (attempt + 1))
        json.dump(cache, open(cache_p, "w"), indent=1)
    return cache[sid]


def first_url(r):
    for k in ("images", "videos"):
        if r.get(k):
            return r[k][0].get("url")
    for k in ("image", "video"):
        if isinstance(r.get(k), dict):
            return r[k].get("url")
    return None


def run(s):
    args = dict(s["args"])
    if s.get("from"):
        args["image_url"] = upload(s["from"])
    try:
        r = hf.subscribe(s["model"], arguments=args)
    except Exception as e:                       # failed / nsfw / cancelled are not charged
        return s["id"], "ERROR " + type(e).__name__ + ": " + str(e)[:300]
    url = first_url(r)
    if not url:
        return s["id"], "NO URL " + json.dumps(r)[:300]
    with open(os.path.join(OUT, "results.jsonl"), "a") as f:  # keep the URL even if the download fails
        f.write(json.dumps({"id": s["id"], "url": url, "t": time.time()}) + "\n")
    subprocess.run(["curl", "-sL", "--fail", "-o", path(s["id"], ext(s)), url], check=True)
    return s["id"], "OK " + path(s["id"], ext(s))


def main():
    shots = json.load(open(os.path.join(W, "shots.json")))
    want = sys.argv[1:]
    todo = [s for s in shots if s["id"] in want] if want else \
           [s for s in shots if not os.path.exists(path(s["id"], ext(s)))]
    sp = spent(); est = sum(s["usd"] for s in todo)
    print(f"{len(todo)} shots, est ${est:.2f}, spent so far ${sp['total']:.2f}", flush=True)
    if sp["total"] + est > BUDGET:
        sys.exit(f"refused: would exceed ${BUDGET:.2f}")
    for s in todo:
        if s.get("from"):
            upload(s["from"])
    with ThreadPoolExecutor(6) as ex:
        for sid, msg in ex.map(run, todo):
            s = next(x for x in todo if x["id"] == sid)
            if msg.startswith("OK"):
                sp["total"] = round(sp["total"] + s["usd"], 4)
                sp["items"].append({"id": sid, "model": s["model"], "usd": s["usd"], "t": time.strftime("%H:%M:%S")})
                json.dump(sp, open(SPEND, "w"), indent=1)
            print(sid, msg, flush=True)
    print(f"spent ${sp['total']:.2f}", flush=True)


if __name__ == "__main__":
    main()
