#!/usr/bin/env python3
"""Aufnahmen offline durch dieselbe Lichthupen-Erkennung schicken (FlashWatcher).

    venv/bin/python flash_replay.py <clip.mp4|Verzeichnis|Liste.txt> [--jobs N] [--yolo] [--json aus.json]

Je Aufnahme werden die Auslösungen (Zeit in s, Position in Pixeln) ausgegeben.
Mit --yolo wird zusätzlich das Fahrzeug an der Position bestätigt (langsam).
"""

import argparse
import json
import os
import sys
import time

os.environ.setdefault('OMP_NUM_THREADS', '1')
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import cv2

cv2.setNumThreads(1)

import headlight_flash as hf


def collect(path):
    if os.path.isdir(path):
        return sorted(os.path.join(path, n) for n in os.listdir(path) if n.endswith('.mp4'))
    if path.endswith('.txt'):
        with open(path) as f:
            return [ln.strip() for ln in f if ln.strip() and not ln.startswith('#')]
    return [path]


def replay(args):
    path, use_yolo = args
    res = {'clip': os.path.basename(path), 'hits': [], 'frames': 0, 'error': None}
    t0 = time.time()
    try:
        cap = cv2.VideoCapture(path)
        fps = cap.get(cv2.CAP_PROP_FPS)
        if not (1 <= (fps or 0) <= 120):
            fps = 10.0
        w = hf.FlashWatcher()
        i = 0
        while True:
            ok, frame = cap.read()
            if not ok:
                break
            hit = w.feed(frame, i / fps)
            i += 1
            if hit:
                h = {'t': round(hit['t'], 2), 'x': hit['x'], 'y': hit['y']}
                if use_yolo:
                    import camera_monitor as cm
                    dets = cm.detect_objects(frame, cm.DEFAULT_MIN_SCORE)
                    v = hf.pick_vehicle(dets, hit['x'], hit['y'])
                    h['vehicle'] = {'label': v['label'], 'box': v['box']} if v else None
                res['hits'].append(h)
        cap.release()
        res['frames'] = i
        res['fps'] = fps
        res['feat_ms'] = round(w.stat_feat_ms, 1)
        res['detect_ms'] = round(w.stat_detect_ms, 2)
    except Exception as e:
        res['error'] = str(e)
    res['seconds'] = round(time.time() - t0, 1)
    return res


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('source')
    ap.add_argument('--jobs', type=int, default=1)
    ap.add_argument('--yolo', action='store_true')
    ap.add_argument('--json')
    a = ap.parse_args()
    clips = collect(a.source)
    jobs = max(1, min(a.jobs, 6))
    work = [(c, a.yolo) for c in clips]
    results = []
    t0 = time.time()
    if jobs == 1 or len(work) == 1:
        it = map(replay, work)
    else:
        import multiprocessing as mp
        pool = mp.Pool(jobs)
        it = pool.imap_unordered(replay, work, chunksize=4)
    for r in it:
        results.append(r)
        if r['error']:
            print(f"{r['clip']}: FEHLER {r['error']}")
        elif r['hits']:
            for h in r['hits']:
                extra = ''
                if 'vehicle' in h:
                    extra = ' Fahrzeug=' + (f"{h['vehicle']['label']} {h['vehicle']['box']}" if h['vehicle'] else 'keines')
                print(f"{r['clip']}: Lichthupe t={h['t']}s x={h['x']} y={h['y']}{extra}")
    n_hit = sum(1 for r in results if r['hits'])
    print(f"{len(results)} Aufnahmen, {n_hit} mit Auslösung, {sum(len(r['hits']) for r in results)} Auslösungen, "
          f"{time.time() - t0:.0f} s")
    if a.json:
        with open(a.json, 'w') as f:
            json.dump(results, f, indent=1)


if __name__ == '__main__':
    main()
