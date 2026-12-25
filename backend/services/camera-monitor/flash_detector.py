"""Doppel-Lichthupe erkennen.

Eingabe ist das Zellenraster c245: je 16x16-Pixel-Zelle (Bild 1280x720) die Anzahl der Pixel
mit Grauwert >= 245, also die überstrahlte Fläche. Geprüft wird in fünf Schritten:

1. Zeitlich: Die bewegte helle Fläche im Bild (helle Fläche abzüglich dessen, was in den
   letzten Sekunden ohnehin dauernd hell war) zeigt das Muster Tal-Spitze-Tal-Spitze-Tal.
   Gemessen wird gegen die Gerade durch das erste und das letzte Tal, weil die Scheinwerfer
   eines näherkommenden Autos im Bild stetig grösser werden.
2. Räumlich: Zwei Lichtflecken nebeneinander (linker und rechter Scheinwerfer) zeigen beide
   dasselbe Muster.
3. Ruhe davor: Dasselbe Paar hat vor dem ersten Puls nicht schon geflackert. LED-Scheinwerfer,
   die im Kamerabild flimmern, und Feuer pulsieren dauernd, eine Lichthupe genau zweimal.
4. Echte Scheinwerfer: Jeder der beiden Flecken ist in beiden Lichthupen gross genug
   (LAMP_MIN), geht dazwischen nicht aus, wenn er davor und danach leuchtet (LAMP_HOLD), und
   beide stehen in der ersten Lichthupe im selben Abstand zueinander wie in der zweiten
   (PAIR_KEEP). Das trennt Scheinwerfer von Schneeflocken vor der Linse, Glanzlichtern auf
   Lack und hellen Flächen, die an der Schwelle zur Überstrahlung flackern.
5. Tempo: Vom Beginn der ersten bis zum Ende der zweiten Lichthupe vergehen höchstens
   SPAN_MAX_S. Blinker und Warnblinker im üblichen Takt sind langsamer.

Alle Zeitangaben in Sekunden, damit das Verfahren mit jeder Bildrate läuft. Das Verfahren ist
kausal: Gemeldet wird im Schlusstal, also ein Bild nach dem zweiten Puls.

Abgestimmt und geprüft gegen 3.500 Aufnahmen der Torkamera und danach gegen das ganze Archiv
(29.397 Aufnahmen, 27 Tage, Dezember 2026), siehe docs/features/camera.md, Abschnitt
"Tor per Lichthupe öffnen". Die Schritte 4 und 5 sind reine Zusatzbedingungen: Sie können
eine Meldung nur verhindern, nie eine neue erzeugen.
"""
import numpy as np
import cv2

BG_S = 3.0             # was so lange durchgehend hell war, zählt als Hintergrund
PULSE_RATIO = 1.08     # Spitze über der Grundlinie: mindestens dieser Faktor ...
PULSE_ABS = 100        # ... und mindestens so viele Pixel
VALLEY_FRAC = 0.5      # das Tal zwischen den Pulsen fällt mindestens auf diesen Anteil der Pulshöhe zurück
VALLEY_BELOW = 1.0     # und liegt höchstens so weit (Anteil der Pulshöhe) unter der Grundlinie
SLOPE_MAX = 2.0        # Anstieg der Grundlinie über das ganze Muster, als Vielfaches der Pulshöhe
EDGE_S = 0.45          # ein Tal liegt höchstens so weit vor bzw. nach seiner Spitze
PEAK_GAP_MIN_S = 0.15  # Abstand der beiden Spitzen
PEAK_SIM = 2.5         # die beiden Pulse unterscheiden sich höchstens um diesen Faktor
MAX_CANDIDATES = 4     # so viele zeitliche Muster je Bild werden räumlich geprüft
SPOT_CELL = 24         # Zelle gehört zu einem Lichtfleck ab so vielen überstrahlten Pixeln (von 256)
SPOT_MIN = 60          # kleinere Flecken zählen nicht
SPOT_RATIO = 1.12      # jeder der beiden Scheinwerfer pulst mindestens so stark ...
SPOT_ABS = 30          # ... und um mindestens so viele Pixel
PAIR_MIN_DIST = 3.0    # Zellen zwischen den beiden Scheinwerfern
PAIR_MAX_DIST = 30.0
PAIR_MAX_TILT = 1.0    # Höhenversatz höchstens so gross wie der Abstand zur Seite
PAIR_BALANCE = 0.25    # kleinerer Scheinwerfer mindestens dieser Anteil des grösseren
MOVE_SPEED = 35.0      # Zellen je Sekunde, die ein Fleck höchstens wandert
MOVE_SLACK = 2.5
QUIET_S = 1.2          # so lange vor dem ersten Puls darf das Paar nicht schon geflackert haben
QUIET_GAP = 1.5        # ... mindestens aber so viele Pulsabstände (fängt gleichmässiges Flimmern)
QUIET_FRAC = 0.5       # als Flackern zählt ein früherer Puls ab diesem Anteil der Pulshöhe
REFRACTORY_S = 3.0     # Sperrzeit nach einer Meldung
LAMP_MIN = 120         # jeder Scheinwerfer überstrahlt in beiden Lichthupen mindestens so viele Pixel
LAMP_HOLD = 0.5        # leuchtet ein Scheinwerfer davor und danach, dann zwischen den Lichthupen mindestens mit diesem Anteil davon
PAIR_KEEP = 0.75       # Abstand der beiden Scheinwerfer in der ersten Lichthupe: mindestens dieser Anteil des Abstands in der zweiten (und höchstens der Kehrwert)
SPAN_MAX_S = 0.7       # vom Beginn der ersten bis zum Ende der zweiten Lichthupe; Blinker und Warnblinker brauchen länger


def _dynamic_mass(c, i, n_bg):
    bg = c[max(0, i - n_bg):i + 1].min(axis=0)
    return float(np.maximum(c[i] - bg, 0).sum())


def _shape(x, idx, ratio, absolute):
    """Höhe des kleineren Pulses über der Grundlinie, wenn die fünf Werte
    (Tal, Spitze, Tal, Spitze, Tal) eine Doppel-Lichthupe bilden, sonst None.
    x: die fünf Werte, idx: ihre Bildnummern."""
    x1, xp1, x2, xp2, x3 = x
    v1, p1, v2, p2, v3 = idx
    step = (x3 - x1) / (v3 - v1)
    base_p1 = x1 + step * (p1 - v1)
    base_v2 = x1 + step * (v2 - v1)
    base_p2 = x1 + step * (p2 - v1)
    e1, e2, ev = xp1 - base_p1, xp2 - base_p2, x2 - base_v2
    if e1 < absolute or e2 < absolute:
        return None
    if e1 < (ratio - 1.0) * base_p1 or e2 < (ratio - 1.0) * base_p2:
        return None
    low = min(e1, e2)
    if max(e1, e2) > PEAK_SIM * low:
        return None
    if ev > VALLEY_FRAC * low or ev < -VALLEY_BELOW * low:
        return None
    if abs(x3 - x1) > SLOPE_MAX * low:
        return None
    return low


def _patterns(xs, i, fps):
    """Zeitliche Muster, die im Bild i ihr Schlusstal haben. Liste (höhe, (v1, p1, v2, p2, v3)),
    das deutlichste zuerst."""
    n_edge = max(1, int(EDGE_S * fps + 1e-6))
    gap_min = max(2, int(np.ceil(PEAK_GAP_MIN_S * fps - 1e-6)))
    v3 = i
    out = []
    top = -1.0
    for p2 in range(v3 - 1, max(-1, v3 - n_edge - 1), -1):
        # Spitze 2 ist das höchste Bild zwischen sich und dem Schlusstal
        if xs[p2] <= top:
            continue
        top = xs[p2]
        if xs[p2] - xs[v3] < 0.5 * PULSE_ABS:
            continue
        for p1 in range(p2 - gap_min, max(-1, p2 - 2 * n_edge - 1), -1):
            v2 = p1 + 1 + int(np.argmin(xs[p1 + 1:p2]))
            if v2 - p1 > n_edge or p2 - v2 > n_edge:
                continue
            if xs[p1] < xs[p1:v2 + 1].max() or xs[p2] < xs[v2:p2 + 1].max():
                continue
            if xs[p1] - xs[v2] < 0.5 * PULSE_ABS:
                continue
            # Tal 1: das nächste Bild vor der Spitze, mit dem das Muster stimmt
            for v1 in range(p1 - 1, max(-1, p1 - n_edge - 1), -1):
                idx = (v1, p1, v2, p2, v3)
                h = _shape([xs[k] for k in idx], idx, PULSE_RATIO, PULSE_ABS)
                if h is not None:
                    out.append((h, idx))
                    break
    out.sort(key=lambda o: -o[0])
    return out


def _spots(frame):
    """Lichtflecken eines Bildes als Liste (zeile, spalte, masse)."""
    mask = (frame >= SPOT_CELL).astype(np.uint8)
    if not mask.any():
        return []
    n, lab = cv2.connectedComponents(mask, connectivity=8)
    out = []
    for k in range(1, n):
        sel = lab == k
        w = frame[sel].astype(np.float64)
        m = float(w.sum())
        if m < SPOT_MIN:
            continue
        rr, cc = np.nonzero(sel)
        out.append((float((rr * w).sum() / m), float((cc * w).sum() / m), m))
    return out


def _follow(spots, r, c, lim):
    """Derselbe Fleck in einem anderen Bild: der nächste innerhalb der möglichen Wanderung.
    Ohne Fleck in Reichweite gilt die Stelle als dunkel (Masse 0)."""
    best = None
    for (sr, sc, m) in spots:
        d = ((sr - r) ** 2 + (sc - c) ** 2) ** 0.5
        if d <= lim and (best is None or d < best[0]):
            best = (d, sr, sc, m)
    if best is None:
        return r, c, 0.0
    return best[1], best[2], best[3]


def _reach(frames, dt):
    return MOVE_SLACK + MOVE_SPEED * abs(frames) * dt


def _pulsing_pair(idx, dt, spots_of):
    """Zwei Lichtflecken nebeneinander, die beide das Muster zeigen.
    Rückgabe ((zeile, spalte), (zeile, spalte)) im Bild der zweiten Spitze oder None."""
    v1, p1, v2, p2, v3 = idx
    good = []
    for (r, col, m_p2) in spots_of(p2):
        _, _, m_v3 = _follow(spots_of(v3), r, col, _reach(v3 - p2, dt))
        r2, c2, m_v2 = _follow(spots_of(v2), r, col, _reach(p2 - v2, dt))
        r1, c1, m_p1 = _follow(spots_of(p1), r2, c2, _reach(v2 - p1, dt))
        _, _, m_v1 = _follow(spots_of(v1), r1, c1, _reach(p1 - v1, dt))
        h = _shape((m_v1, m_p1, m_v2, m_p2, m_v3), idx, SPOT_RATIO, SPOT_ABS)
        if h is None:
            continue
        # Ein Scheinwerfer, kein Glanzlicht: in beiden Lichthupen gross genug ...
        if min(m_p1, m_p2) < LAMP_MIN:
            continue
        # ... und wer davor und danach leuchtet, geht dazwischen nicht aus
        if m_v2 < LAMP_HOLD * min(m_v1, m_v3):
            continue
        good.append((r, col, m_p2, h, r1, c1))
    for i in range(len(good)):
        for j in range(i + 1, len(good)):
            (ra, ca, ma, ha, ra1, ca1), (rb, cb, mb, hb, rb1, cb1) = good[i], good[j]
            dr, dc = abs(ra - rb), abs(ca - cb)
            dist = (dr * dr + dc * dc) ** 0.5
            if not (PAIR_MIN_DIST <= dist <= PAIR_MAX_DIST and dr <= PAIR_MAX_TILT * max(dc, 1.0)
                    and min(ma, mb) >= PAIR_BALANCE * max(ma, mb)):
                continue
            # Beide Scheinwerfer waren schon in der ersten Lichthupe da, im selben Abstand.
            # Schneeflocken vor der Linse sind in jedem Bild andere.
            dist1 = ((ra1 - rb1) ** 2 + (ca1 - cb1) ** 2) ** 0.5
            if not (PAIR_KEEP * dist <= dist1 <= dist / PAIR_KEEP):
                continue
            if _span(idx, dt, spots_of, ((ra, ca), (rb, cb))) > SPAN_MAX_S + 1e-9:
                continue
            if _quiet_before(idx, dt, spots_of, ((ra, ca, ha), (rb, cb, hb))):
                return (ra, ca), (rb, cb)
    return None


def _span(idx, dt, spots_of, pair):
    """Dauer vom Beginn der ersten bis zum Ende der zweiten Lichthupe in Sekunden, gemessen an
    der Summe beider Scheinwerfer auf halber Höhe. Blinker und Warnblinker (höchstens 120 mal
    je Minute) brauchen für zweimal Aufleuchten mindestens 0,75 s."""
    v1, p1, v2, p2, v3 = idx
    lim = _reach(1, dt)
    total = {}
    for (r0, c0) in pair:
        r, col = r0, c0
        for k in range(p2, v1 - 1, -1):
            r, col, m = _follow(spots_of(k), r, col, lim)
            total[k] = total.get(k, 0.0) + m
        r, col = r0, c0
        for k in range(p2 + 1, v3 + 1):
            r, col, m = _follow(spots_of(k), r, col, lim)
            total[k] = total.get(k, 0.0) + m
    half1 = total[v1] + 0.5 * (total[p1] - total[v1])
    start = next((k for k in range(v1 + 1, p1 + 1) if total[k] >= half1), p1)
    half2 = total[v3] + 0.5 * (total[p2] - total[v3])
    end = next((k for k in range(p2 + 1, v3 + 1) if total[k] < half2), v3)
    return (end - start) * dt


def _prior_pulse(seq, need):
    """Gibt es in der Reihe eine Spitze, die beidseitig um mindestens `need` herausragt?"""
    n = len(seq)
    if n < 3:
        return False
    left = [seq[0]] * n
    for k in range(1, n):
        left[k] = min(left[k - 1], seq[k])
    right = [seq[-1]] * n
    for k in range(n - 2, -1, -1):
        right[k] = min(right[k + 1], seq[k])
    return any(seq[k] - max(left[k], right[k]) >= need for k in range(1, n - 1))


def _quiet_before(idx, dt, spots_of, pair):
    """Das Paar hat vor dem ersten Puls nicht schon geflackert. Verworfen wird nur, wenn beide
    Scheinwerfer vorher schon gepulst haben; ein einzelnes Aufblitzen auf einer Seite
    (Spiegelung beim Einfahren) stört nicht."""
    v1, p1, v2, p2, v3 = idx
    span = max(QUIET_S, QUIET_GAP * (p2 - p1) * dt)
    first = max(0, v1 - int(round(span / dt)))
    lim = _reach(1, dt)
    flicker = 0
    for (r, col, height) in pair:
        series = []
        for k in range(p2, first - 1, -1):
            r, col, m = _follow(spots_of(k), r, col, lim)
            if k <= v1:
                series.append(m)
        if _prior_pulse(series[::-1], QUIET_FRAC * max(height, SPOT_ABS)):
            flicker += 1
    return flicker < 2


def detect_ex(feat, fps, since=0.0):
    """Doppel-Lichthupen im Abschnitt. Rückgabe: Liste {'t', 'row', 'col'}; t in Sekunden ab dem
    ersten Bild, row/col = Mitte zwischen den beiden Scheinwerfern (in Zellen des Rasters).
    since: nur Meldungen ab dieser Zeit suchen (spart Rechenzeit im laufenden Betrieb)."""
    c = feat['c245'].astype(np.int32)
    T = len(c)
    dt = 1.0 / fps
    n_bg = max(1, int(round(BG_S * fps)))
    n_need = int(round(4 * EDGE_S * fps)) + 3
    first = max(0, int(np.floor(since * fps)) - n_need)
    xs = np.zeros(T)
    for i in range(first, T):
        xs[i] = _dynamic_mass(c, i, n_bg)
    cache = {}

    def spots_of(k):
        if k not in cache:
            cache[k] = _spots(c[k])
        return cache[k]

    out = []
    last = -1e9
    for i in range(max(first + 4, int(np.ceil(since * fps - 1e-6))), T):
        t = i * dt
        if t - last < REFRACTORY_S:
            continue
        for (_, idx) in _patterns(xs, i, fps)[:MAX_CANDIDATES]:
            if idx[0] < first:
                continue
            pair = _pulsing_pair(idx, dt, spots_of)
            if pair:
                (ra, ca), (rb, cb) = pair
                out.append({'t': t, 'row': (ra + rb) / 2.0, 'col': (ca + cb) / 2.0})
                last = t
                break
    return out


def detect(feat, fps):
    """Auslösezeitpunkte in Sekunden ab dem ersten Bild des Abschnitts."""
    return [o['t'] for o in detect_ex(feat, fps)]
