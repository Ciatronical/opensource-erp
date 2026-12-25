"""Lichthupen-Messung: Merkmale je Bild + FlashWatcher.

Ohne Datenbank und ohne ffmpeg einzeln testbar. Das eigentliche Erkennungs-
verfahren steht in flash_detector.detect_ex(feat, fps, since); dieses Modul liefert
nur die Merkmale, das gleitende Zeitfenster und die Entprellung.
"""

import time
from collections import deque

import cv2
import numpy as np

import flash_detector

GRID_W, GRID_H, CELL = 80, 45, 16          # 1280x720 in 16x16-Zellen
FEATURE_KEYS = ('gray', 'c200', 'c225', 'c245', 'c252', 'sat_color')
WATCH_KEYS = ('c245',)                      # mehr braucht das Erkennungsverfahren nicht

WINDOW_SECONDS = 8.0        # Länge des Merkmalsfensters: Hintergrund (3 s) + Muster + Ruhezeit davor
LOCKOUT_SECONDS = 4.0       # Sperrzeit nach einer Auslösung
DETECT_INTERVAL = 0.3       # detect() höchstens alle 0,3 s; das Fenster hält die Vergangenheit,
                            # eine Lichthupe wird dadurch nur verzögert, nie verpasst
MIN_CONTEXT_SECONDS = 1.0   # Auslösungen ganz am Fensteranfang haben keinen Vorlauf


def _cells(m):
    """Summe je 16x16-Zelle. m ist uint8 (Grauwerte oder 0/1), Ergebnis int32 [45,80]."""
    a = cv2.reduce(m.reshape(GRID_H * CELL * GRID_W, CELL), 1, cv2.REDUCE_SUM,
                   dtype=cv2.CV_32S).reshape(GRID_H * CELL, GRID_W)
    return a.reshape(GRID_H, CELL, GRID_W).sum(axis=1, dtype=np.int32)


def frame_features(frame_bgr, keys=FEATURE_KEYS):
    """Merkmale eines BGR-Bildes. Bitgleich zum Datensatz, an dem das Verfahren geprüft wurde.

    gray: mittlerer Grauwert je Zelle (uint8); cNNN: Pixel je Zelle mit
    Grauwert >= NNN; sat_color: Pixel mit Grauwert >= 245 und Sättigung < 40.
    Mit keys lässt sich die Berechnung auf die benötigten Merkmale beschränken.
    """
    f = frame_bgr
    if f.shape[1] != 1280 or f.shape[0] != 720:
        f = cv2.resize(f, (1280, 720), interpolation=cv2.INTER_AREA)
    g = cv2.cvtColor(f, cv2.COLOR_BGR2GRAY)
    out = {}
    if 'gray' in keys:
        out['gray'] = (_cells(g) // 256).astype(np.uint8)
    for k in (200, 225, 245, 252):
        if 'c%d' % k in keys:
            out['c%d' % k] = _cells((g >= k).view(np.uint8)).astype(np.uint16)
    if 'sat_color' in keys:
        bright = g >= 245
        if bright.any():
            hsv = cv2.cvtColor(f, cv2.COLOR_BGR2HSV)
            out['sat_color'] = _cells((bright & (hsv[..., 1] < 40)).view(np.uint8)).astype(np.uint16)
        else:
            out['sat_color'] = np.zeros((GRID_H, GRID_W), np.uint16)
    return out


class FlashWatcher:
    """Hält die Merkmale der letzten Sekunden und meldet Doppel-Lichthupen."""

    def __init__(self, window_seconds=WINDOW_SECONDS, lockout_seconds=LOCKOUT_SECONDS,
                 detect_interval=DETECT_INTERVAL):
        self.window_seconds = window_seconds
        self.lockout_seconds = lockout_seconds
        self.detect_interval = detect_interval
        self.ts = deque()
        self.feats = deque()
        self.frame_size = (1280, 720)
        self.last_trigger = None      # absoluter Zeitstempel der letzten gemeldeten Auslösung
        self.last_detect = 0.0
        self.stat_feat_ms = 0.0       # gleitender Mittelwert, ms je Bild
        self.stat_detect_ms = 0.0
        self.stat_detect_calls = 0

    def reset(self):
        self.ts.clear()
        self.feats.clear()
        self.last_detect = 0.0

    def feed(self, frame_bgr, ts):
        """Ein Bild einspeisen. Gibt bei Auslösung {'t', 'x', 'y'} zurück, sonst None."""
        self.frame_size = (frame_bgr.shape[1], frame_bgr.shape[0])
        t0 = time.perf_counter()
        feat = frame_features(frame_bgr, WATCH_KEYS)
        self.stat_feat_ms += ((time.perf_counter() - t0) * 1000 - self.stat_feat_ms) * 0.05

        # Zeitsprung rückwärts oder Lücke > Fenster (Stream-Neustart): neu beginnen
        if self.ts and (ts <= self.ts[-1] or ts - self.ts[-1] > self.window_seconds / 2):
            self.reset()
        self.ts.append(ts)
        self.feats.append(feat)
        while self.ts and ts - self.ts[0] > self.window_seconds:
            self.ts.popleft()
            self.feats.popleft()

        if len(self.ts) < 8 or ts - self.last_detect < self.detect_interval:
            return None
        if self.ts[-1] - self.ts[0] < MIN_CONTEXT_SECONDS + 0.5:
            return None
        since = self.last_detect
        self.last_detect = ts
        return self._detect(since)

    def _detect(self, since):
        """since: absoluter Zeitstempel der vorigen Prüfung; ältere Bilder sind schon geprüft."""
        n = len(self.ts)
        span = self.ts[-1] - self.ts[0]
        fps = (n - 1) / span if span > 0 else 10.0
        feat = {k: np.stack([f[k] for f in self.feats]) for k in WATCH_KEYS}
        t_start = self.ts[0]
        t0 = time.perf_counter()
        # Ein Bild Überlappung, damit an der Nahtstelle zweier Prüfungen nichts durchrutscht
        trigs = flash_detector.detect_ex(feat, fps, max(0.0, since - t_start - 1.5 / fps))
        self.stat_detect_ms += ((time.perf_counter() - t0) * 1000 - self.stat_detect_ms) * 0.2
        self.stat_detect_calls += 1
        w, h = self.frame_size
        for trig in sorted(trigs, key=lambda o: o['t']):
            if trig['t'] < MIN_CONTEXT_SECONDS:
                continue
            t_abs = t_start + trig['t']
            if self.last_trigger is not None and t_abs - self.last_trigger < self.lockout_seconds:
                continue
            self.last_trigger = t_abs
            # Mitte zwischen den beiden Scheinwerfern, in Pixeln des Bildes
            x = int(round((trig['col'] + 0.5) / GRID_W * w))
            y = int(round((trig['row'] + 0.5) / GRID_H * h))
            return {'t': t_abs, 'x': x, 'y': y}
        return None


VEHICLE_LABELS = ('car', 'truck', 'bus', 'motorcycle')
VEHICLE_BOX_GROW = 0.2      # Fahrzeug-Box um 20 % erweitern


def pick_vehicle(detections, x, y):
    """Fahrzeug, dessen (um 20 % erweiterte) Box die Lichthupen-Position enthält.

    Bei mehreren Treffern gewinnt das Fahrzeug mit dem nächsten Boxmittelpunkt.
    Gibt die Erkennung (dict mit 'box') oder None zurück.
    """
    best, best_d = None, None
    for det in detections:
        if det.get('label') not in VEHICLE_LABELS:
            continue
        x1, y1, x2, y2 = det['box']
        gw, gh = (x2 - x1) * VEHICLE_BOX_GROW / 2, (y2 - y1) * VEHICLE_BOX_GROW / 2
        if x1 - gw <= x <= x2 + gw and y1 - gh <= y <= y2 + gh:
            d = ((x1 + x2) / 2 - x) ** 2 + ((y1 + y2) / 2 - y) ** 2
            if best is None or d < best_d:
                best, best_d = det, d
    return best
