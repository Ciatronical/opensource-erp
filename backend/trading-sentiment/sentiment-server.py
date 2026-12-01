#!/usr/bin/env python3
"""
Stimmungsdienst des Handelssystems (FinBERT, lokal, CPU)
========================================================

Dauerhaft laufender HTTP-Dienst, der ein kleines Klassifikationsmodell fuer
Finanztexte EINMAL in den RAM laedt und Schlagzeilen einzeln bewertet:
je Text die Wahrscheinlichkeiten positiv / negativ / neutral.

Das ist kein Sprachmodell: es schreibt keinen Text und befolgt keine
Anweisungen, es ordnet nur ein. Dafuer braucht es wenig Speicher und
Bruchteile einer Sekunde je Schlagzeile, sodass die Engine jede neue
Schlagzeile sofort bewerten kann (backend/api/trading/lib/news.php).

Aufruf:
    POST http://127.0.0.1:3004/score
    Body (JSON): {"texts": ["Schlagzeile 1", "Schlagzeile 2", ...]}

Antwort (JSON):
    {"ok": true, "model": "ProsusAI/finbert",
     "scores": [{"positive": 0.02, "negative": 0.91, "neutral": 0.07}, ...]}

Healthcheck:
    GET http://127.0.0.1:3004/health  ->  {"ok": true, "model": "...", "ready": true}

Konfiguration ueber Umgebungsvariablen:
    SENTIMENT_PORT     Port (Standard 3004)
    SENTIMENT_MODEL    Modell von Hugging Face (Standard "ProsusAI/finbert",
                       englische Finanztexte). Jedes Klassifikationsmodell mit
                       den Klassen positive/negative/neutral passt.
    SENTIMENT_THREADS  Rechenkerne (Standard 2) — bewusst wenig, der Dienst
                       teilt sich den Rechner mit Kameras und Datenbank
"""

import json
import os
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import torch
from transformers import AutoModelForSequenceClassification, AutoTokenizer

PORT = int(os.environ.get("SENTIMENT_PORT", "3004"))
MODEL_NAME = os.environ.get("SENTIMENT_MODEL", "ProsusAI/finbert")
THREADS = max(1, int(os.environ.get("SENTIMENT_THREADS", "2")))

# Schutz vor Speicher-DoS: Anzahl und Laenge der Texte sind begrenzt.
MAX_BYTES = 1024 * 1024
MAX_TEXTS = 500
MAX_CHARS = 600
MAX_TOKENS = 128
BATCH = 16

torch.set_num_threads(THREADS)

print(f"[sentiment] Lade Modell '{MODEL_NAME}' ({THREADS} Kerne) ...", flush=True)
tokenizer = AutoTokenizer.from_pretrained(MODEL_NAME)
model = AutoModelForSequenceClassification.from_pretrained(MODEL_NAME)
model.eval()
LABELS = {i: str(name).lower() for i, name in model.config.id2label.items()}
if set(LABELS.values()) != {"positive", "negative", "neutral"}:
    raise SystemExit(f"[sentiment] Modell '{MODEL_NAME}' hat nicht die Klassen positive/negative/neutral: {LABELS}")
print(f"[sentiment] Modell geladen, lausche auf 127.0.0.1:{PORT}", flush=True)

# Ein Durchlauf zur Zeit: mehrere gleichzeitige Anfragen wuerden sich nur die Kerne streitig machen.
lock = threading.Lock()


def score(texts):
    """Liefert je Text die Wahrscheinlichkeiten der drei Klassen."""
    out = []
    with lock, torch.no_grad():
        for start in range(0, len(texts), BATCH):
            batch = tokenizer(texts[start:start + BATCH], padding=True, truncation=True,
                              max_length=MAX_TOKENS, return_tensors="pt")
            probs = torch.softmax(model(**batch).logits, dim=-1).tolist()
            for row in probs:
                out.append({LABELS[i]: round(p, 4) for i, p in enumerate(row)})
    return out


class Handler(BaseHTTPRequestHandler):
    # Stiller Logger -> systemd-journal nicht zumuellen.
    def log_message(self, fmt, *args):
        pass

    def _json(self, code, payload):
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/health":
            self._json(200, {"ok": True, "model": MODEL_NAME, "ready": True})
        else:
            self._json(404, {"ok": False, "error": "NOT_FOUND"})

    def do_POST(self):
        if self.path != "/score":
            self._json(404, {"ok": False, "error": "NOT_FOUND"})
            return
        length = int(self.headers.get("Content-Length", "0") or "0")
        if length <= 0:
            self._json(400, {"ok": False, "error": "EMPTY_BODY"})
            return
        if length > MAX_BYTES:
            self._json(413, {"ok": False, "error": "TOO_LARGE"})
            return
        try:
            texts = json.loads(self.rfile.read(length).decode("utf-8")).get("texts")
        except Exception:  # noqa: BLE001 - kaputter Rumpf darf nicht crashen
            texts = None
        if not isinstance(texts, list) or len(texts) > MAX_TEXTS or not all(isinstance(t, str) for t in texts):
            self._json(400, {"ok": False, "error": "BAD_REQUEST"})
            return
        try:
            scores = score([t[:MAX_CHARS] for t in texts]) if texts else []
            self._json(200, {"ok": True, "model": MODEL_NAME, "scores": scores})
        except Exception as exc:  # noqa: BLE001 - Fehler als JSON zurueckmelden
            self._json(500, {"ok": False, "error": "SCORE_FAILED", "detail": str(exc)})


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
