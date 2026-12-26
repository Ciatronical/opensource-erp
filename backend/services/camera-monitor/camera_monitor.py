#!/usr/bin/env python3
"""
Kamera-Monitor-Service fuer OpensourceERP.

Liest RTSP-Streams direkt, erkennt Bewegung und Objekte (YOLO/Coral/OpenVINO),
schreibt Events in die DB und benachrichtigt das ERP via pg_notify.
Live-Streams werden von go2rtc bereitgestellt (separater Dienst).

Konfiguration aus der Datenbank (settings.ini -> auth DB -> company DB).
Kameras, Zonen und Regeln aus den Tabellen camera, camera_zone, camera_rule.

Nutzung:
    python3 camera_monitor.py
    # oder mit venv:
    ./venv/bin/python camera_monitor.py

Benoetigt:
    pip install opencv-python-headless numpy psycopg2-binary ultralytics
"""

import base64
import configparser
import json
import os
import select
import signal
import sys
import threading
import time
import uuid
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta
from pathlib import Path

# --- CPU-Deckelung der nativen Thread-Pools ----------------------------------
# OpenCV, NumPy/OpenBLAS und PyTorch dimensionieren ihre Thread-Pools per
# Default auf die CPU-Zahl (hier 14). Bei 6 parallelen Kamera-Workern ergibt
# das massive Ueberbuchung (6 x 14 Threads auf 14 Kernen) → Load > 30, obwohl
# die eigentliche Arbeit (Analyse nur ANALYSIS_FPS/s) gering ist. Wir deckeln
# die Pools VOR dem Import der Bibliotheken; einzelne Operationen laufen
# minimal langsamer, aber ohne Kernkonkurrenz sinkt die Gesamtlast drastisch.
# MUSS vor 'import cv2'/'import numpy' stehen, sonst greifen die Env-Vars nicht.
CPU_THREADS_PER_TASK = 2
for _var in ('OMP_NUM_THREADS', 'OPENBLAS_NUM_THREADS', 'MKL_NUM_THREADS',
             'NUMEXPR_NUM_THREADS', 'VECLIB_MAXIMUM_THREADS'):
    os.environ.setdefault(_var, str(CPU_THREADS_PER_TASK))

import cv2
import numpy as np

# OpenCVs eigener Parallelismus zusaetzlich hart begrenzen.
cv2.setNumThreads(CPU_THREADS_PER_TASK)
import psycopg2
import psycopg2.extras

# --- Pfade -------------------------------------------------------------------

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
if SCRIPT_DIR not in sys.path:
    sys.path.insert(0, SCRIPT_DIR)   # headlight_flash / flash_detector liegen daneben
BACKEND_DIR = os.path.abspath(os.path.join(SCRIPT_DIR, '..', '..'))
SETTINGS_INI = os.path.join(BACKEND_DIR, 'config', 'settings.ini')
# Medien liegen ausserhalb des DocumentRoots (nicht in public/), damit sie
# NICHT ungeschuetzt per HTTP erreichbar sind. Auslieferung nur ueber den
# authentifizierten Endpoint backend/api/camera/media.php.
SNAPSHOT_DIR = os.path.join(BACKEND_DIR, 'data', 'camera-snapshots')
CLIP_DIR = os.path.join(BACKEND_DIR, 'data', 'camera-clips')

# RTSP ueber TCP (zuverlaessiger). 'threads' begrenzt die libav-Decoder-Threads
# pro Stream — ohne das dekodiert ffmpeg jeden Stream mit CPU-Zahl (14) Frame-
# Threads, bei 6 Kameras also ~168 Decoder-Threads allein fuers Einlesen.
os.environ['OPENCV_FFMPEG_CAPTURE_OPTIONS'] = \
    f'rtsp_transport;tcp|threads;{CPU_THREADS_PER_TASK}'

# FFmpeg h264-Dekodierungswarnungen aus dem Log entfernen.
# OpenCV schreibt sie direkt auf C-Level fd 2 (stderr) — Python-Logging kann
# das nicht abfangen. Wir leiten fd 2 nach /dev/null um, sichern aber vorher
# Python-Exceptions auf stdout (damit sie im Journal sichtbar bleiben).
import sys as _sys
_sys.stderr = _sys.stdout          # Python-Tracebacks → stdout → Journal
_devnull = os.open(os.devnull, os.O_WRONLY)
os.dup2(_devnull, 2)               # C-Level fd 2 → /dev/null
os.close(_devnull)
del _sys, _devnull

# --- Globaler Zustand --------------------------------------------------------

running = True
detector = None  # YOLO-Modell (lazy init)
# Zusaetzliche Argumente fuer jeden YOLO-Aufruf (bei OpenVINO: das Rechengeraet).
_yolo_predict_args = {}
OPENVINO_DEVICE = 'intel:gpu'   # Intel-Grafik; dieselbe iGPU dekodiert die Streams (VAAPI)
DETECTOR_LOCK = threading.Lock()

# YOLO-Labels die wir erkennen wollen (COCO-Klassen)
DETECT_LABELS = {
    0: 'person', 1: 'bicycle', 2: 'car', 3: 'motorcycle',
    5: 'bus', 7: 'truck', 14: 'bird', 15: 'cat', 16: 'dog', 17: 'horse',
}

# --- Konfiguration -----------------------------------------------------------

# Wie oft Konfig aus der DB neu geladen wird (Sekunden)
CONFIG_RELOAD_INTERVAL = 60

# Lichtautomatik (Licht bei erkannter Person, in der Alarmzeit das komplette Licht).
# Solange eine Person zu sehen ist, meldet die Kamera sie in diesem Abstand; jede Meldung
# stellt die Zeitschaltung der Lichter neu.
LIGHT_REPORT_INTERVAL = 30
# Sitzt jemand still, gibt es keine Bewegung und damit keine Erkennung. Solange das Licht
# der Kamera brennt, wird deshalb in diesem Abstand auch ohne Bewegung nachgesehen ...
LIGHT_PROBE_INTERVAL = 60
# ... aber nur so lange nach der letzten Person MIT Bewegung: ein Mantel über dem Stuhl,
# den die Erkennung für eine Person hält, darf das Licht nicht den ganzen Tag halten.
LIGHT_PROBE_MAX_AGE = 3600
# So lange gilt die Antwort auf „ist gerade Alarmzeit?" für eine Außenkamera
LIGHT_ALARM_CACHE = 10
# Licht schaltet nur, wer sich bewegt: im Rahmen der Person muss sich mindestens dieser
# Anteil der Bildpunkte geändert haben. Die Erkennung hält auch Gegenstände für Personen
# Gemessen an der Werkstattkamera: Motorkran 0 bis 0,05, einmal 0,10; gehende Personen
# tagsüber ab 0,15, im Nachtbild 0,14 bis 0,33.
LIGHT_MOVE_SHARE = 0.12
# Im Dunkeln ändert ein gehender Mensch nur etwa 1 % des Bildes und bleibt damit oft unter
# der Bewegungsschwelle der Kamera: die Erkennung liefe gar nicht erst. Kameras, die einen
# Raum mit Licht sehen, suchen deshalb schon ab diesem Anteil (Prozent) nach Personen,
# nur für das Licht; Ereignisse und Aufnahmen entstehen weiter erst ab der Schwelle der
# Kamera. Ruhige Bilder liegen unter 0,3 %.
LIGHT_MOTION_PERCENT = 0.3
# Ändert sich mehr als dieser Anteil des ganzen Bildes (Prozent), ist das keine Person,
# sondern ein Lichtwechsel oder die Kamera schaltet zwischen Tag- und Nachtbild um ...
LIGHT_GLOBAL_MOTION = 30.0
# ... und so lange danach zählt keine Bewegung: die Kamera regelt noch nach. Ohne diese
# Pause schaltete das Ausgehen des Lichts das Licht sofort wieder ein.
LIGHT_BLIND_SECONDS = 10
# Wer sich bewegt hat und dann still steht oder sitzt, zählt weiter: sein Rahmen muss sich
# so weit mit dem zuletzt bewegten decken ...
LIGHT_STILL_IOU = 0.5
# ... und wird so lange gemerkt, wie er immer wieder gesehen wird
LIGHT_BOX_KEEP = 300

# Aufbewahrung von Snapshots und Clips. Die Frist kommt je Mandant aus
# defaults_oserp (key 'camera_retention_days', Tage; 0 = nie loeschen) und
# wird unter Videoueberwachung > Einstellungen gepflegt. Der Standardwert gilt
# nur, solange der Mandant noch nichts gespeichert hat.
DEFAULT_RETENTION_DAYS = 30
RETENTION_INTERVAL = 3600       # Sekunden zwischen zwei Aufraeumlaeufen
RETENTION_BATCH = 2000          # Ereignisse pro Transaktion

# Mindest-Score fuer Objekterkennung
DEFAULT_MIN_SCORE = 0.45

# Frames pro Sekunde die analysiert werden (mehr = CPU-Last)
ANALYSIS_FPS = 2

# Bewegungsschwelle (Prozent der Pixel die sich geaendert haben muessen)
MOTION_THRESHOLD_PERCENT = 1.5

# Minimale Objektgroesse in Pixeln
MIN_OBJECT_AREA = 2000

# Video-Aufnahme: Sekunden vor und nach Bewegung
PRE_RECORD_SECONDS = 3
POST_RECORD_SECONDS = 5

# Maximale Clip-Laenge (Sekunden)
MAX_CLIP_DURATION = 120

# Clip-Format
CLIP_CODEC = 'mp4v'
CLIP_EXT = '.mp4'

# Maximale Breite fuer Aufnahmen und den Pre-Record-Ringpuffer.
# Der Puffer haelt PRE_RECORD_SECONDS * Kamera-FPS Frames im Arbeitsspeicher —
# bei einer 4K-Kamera waeren das 25 MB pro Frame und ~1,9 GB pro Kamera.
# Auf 1280 skaliert sind es rund 200 MB, bei fuer Beweiszwecke ausreichender
# Aufloesung (Snapshots werden ohnehin auf dieselbe Breite gerechnet).
RECORD_MAX_WIDTH = 1280

# H.264-Reencoding gedrosselt: EIN gemeinsamer Pool mit wenigen Workern statt
# eines eigenen Threads pro Clip. Ohne diese Deckelung startet jeder fertige
# Clip sofort ein eigenes libx264-ffmpeg — bei Dauerbewegung entstehen Clips
# schneller als sie konvertiert werden, es stauen sich hunderte Threads und
# alle CPU-Kerne laufen voll (Load > 30, Swap voll). MAX_CONVERT_WORKERS
# begrenzt die parallelen Encodes; ueberschuessige Clips warten in der Queue.
MAX_CONVERT_WORKERS = 2
# Threads pro einzelnem libx264-Encode (sonst nutzt ffmpeg alle Kerne).
CONVERT_FFMPEG_THREADS = 2
_convert_pool = ThreadPoolExecutor(
    max_workers=MAX_CONVERT_WORKERS, thread_name_prefix='clip-convert')

# --- Hardware-Dekodierung (Intel iGPU / VAAPI) -------------------------------
# Die Kameras liefern 4K-H.264. Wird das in Software dekodiert, kostet EIN
# Stream ~1 CPU-Kern; bei ~12 Kameras laeuft die Maschine damit voll (Load>30,
# Swap voll). Stattdessen dekodiert und skaliert die Intel-iGPU jeden Stream
# per ffmpeg/VAAPI und liefert kleine BGR-Frames — ~0,2 Kerne pro Stream.
#
# Hinweis: Der reine GPU-Weg (scale_vaapi + h264_vaapi) wirft auf dem iHD-
# Treiber "Cannot allocate memory" (Scaler- und Encoder-Pool zusammen). Daher:
# GPU dekodiert + skaliert, die Frames werden heruntergeladen (hwdownload) und
# als rohes BGR direkt in den Prozess gelesen — KEIN Re-Encode noetig.
HW_DECODE_ENABLED = True
HW_VAAPI_DEVICE = '/dev/dri/renderD128'
HW_FRAME_WIDTH = 1280           # Analyse-/Aufnahme-Aufloesung (aus 4K skaliert)
HW_FRAME_HEIGHT = 720
HW_FRAME_FPS = 10               # 10 fps genuegen fuer Erkennung + Clips; senkt Transcode- UND Python-Last je ~1/3
# Kommt nach dem ffmpeg-Start kein Frame in dieser Zeit, gilt der Stream als tot
# (Kamera offline) — die Quelle meldet dann "nicht offen", damit die Worker-Schleife
# in den Backoff geht statt im Sekundentakt neue ffmpeg-Prozesse zu starten.
HW_FIRST_FRAME_TIMEOUT = 8      # Sekunden auf den ersten Frame
HW_READ_TIMEOUT = 12            # Sekunden im laufenden Betrieb, bevor als haengend gilt


# --- DB-Verbindung aus settings.ini ------------------------------------------

def decrypt_password(encrypted_str):
    """Entschluesselt das Passwort aus settings.ini (XOR mit 'k', Base64)."""
    key = ord('k')
    decoded = base64.b64decode(encrypted_str)
    return bytes([b ^ key for b in decoded]).decode('utf-8')


def read_settings_ini():
    """Liest die DB-Verbindungsdaten aus settings.ini."""
    if not os.path.exists(SETTINGS_INI):
        print(f"FEHLER: settings.ini nicht gefunden: {SETTINGS_INI}")
        sys.exit(1)
    config = configparser.ConfigParser()
    config.read(SETTINGS_INI)
    return {
        'host': config.get('database', 'host').strip('"'),
        'port': int(config.get('database', 'port').strip('"')),
        'dbname': config.get('database', 'auth_db').strip('"'),
        'user': config.get('database', 'auth_user').strip('"'),
        'password': decrypt_password(config.get('database', 'auth_pass').strip('"')),
    }


def get_company_databases(auth_conn):
    """Laedt alle Company-DB-Verbindungen aus auth.clients."""
    with auth_conn.cursor(cursor_factory=psycopg2.extras.DictCursor) as cur:
        cur.execute(
            "SELECT id, name, dbhost, dbport, dbname, dbuser, dbpasswd "
            "FROM auth.clients ORDER BY id"
        )
        return [dict(row) for row in cur.fetchall()]


def connect_company_db(client):
    """Verbindet sich mit einer Company-DB."""
    return psycopg2.connect(
        host=client['dbhost'] or 'localhost',
        port=int(client['dbport'] or 5432),
        database=client['dbname'],
        user=client['dbuser'],
        password=client['dbpasswd'],
    )


def is_camera_enabled(company_conn):
    """
    Prueft ob die Videoueberwachung fuer diese Company aktiviert ist.

    Massgeblich ist feature_nvr — der Schalter unter Einstellungen > Funktionen.
    'camera' in der features-Liste wird aus Kompatibilitaet weiter akzeptiert.
    """
    with company_conn.cursor() as cur:
        cur.execute(
            "SELECT EXISTS (SELECT 1 FROM information_schema.tables "
            "WHERE table_name = 'camera')"
        )
        if not cur.fetchone()[0]:
            return False
        # Test-Klone (background_services_disabled) bedient der Dienst gar nicht:
        # weder Aufnahme noch Regeln, damit nie von selbst ein Tor schaltet.
        cur.execute("""
            SELECT coalesce(bool_or(
                       CASE WHEN key = 'feature_nvr' THEN value IN ('1', 'true', 't')
                            ELSE value LIKE '%camera%' END
                   ), false)
                   AND NOT EXISTS (SELECT 1 FROM defaults_oserp
                                   WHERE key = 'background_services_disabled'
                                     AND value IN ('1', 't', 'true'))
            FROM defaults_oserp
            WHERE key IN ('feature_nvr', 'features')
        """)
        return bool(cur.fetchone()[0])


# --- Snapshot-/Clip-Verwaltung -----------------------------------------------

def ensure_snapshot_dir():
    """Snapshot-Verzeichnis erstellen."""
    Path(SNAPSHOT_DIR).mkdir(parents=True, exist_ok=True)


def ensure_clip_dir():
    """Clip-Verzeichnis erstellen."""
    Path(CLIP_DIR).mkdir(parents=True, exist_ok=True)


def _is_frame_corrupt(frame):
    """
    Einfache Korruptionspruefung: ein stark beschaedigter H264-Frame
    zeigt oft blockweise identische Bereiche (Freeze-Frame-Effekt) oder
    extrem viele einfarbige 8x8-Bloecke. Wir prufen die Varianz.
    """
    gray = cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY)
    # Laplacian-Varianz: sehr niedriger Wert = unschaerfer/artefaktreicher Frame
    var = cv2.Laplacian(gray, cv2.CV_64F).var()
    return var < 5.0  # Schwellwert; echte Bilder haben typisch > 50


def save_snapshot(frame, event_id):
    """Frame als JPEG speichern (max 1280px breit). Gibt URL-Pfad zurueck."""
    ensure_snapshot_dir()
    filename = f"{event_id}.jpg"
    filepath = os.path.join(SNAPSHOT_DIR, filename)
    h, w = frame.shape[:2]
    if w > 1280:
        scale = 1280 / w
        frame = cv2.resize(frame, (1280, int(h * scale)), interpolation=cv2.INTER_AREA)
    cv2.imwrite(filepath, frame, [cv2.IMWRITE_JPEG_QUALITY, 85])
    return f"/camera-snapshots/{filename}"


def scale_for_record(frame):
    """
    Frame auf Aufnahmebreite bringen.

    Analysiert wird weiterhin das Original in voller Aufloesung — nur was in
    den Ringpuffer und in den Clip wandert, wird verkleinert. Das entscheidet
    ueber den Arbeitsspeicherbedarf des Dienstes.
    """
    h, w = frame.shape[:2]
    if w <= RECORD_MAX_WIDTH:
        return frame
    scale = RECORD_MAX_WIDTH / w
    return cv2.resize(frame, (RECORD_MAX_WIDTH, int(h * scale)), interpolation=cv2.INTER_AREA)


class RingBuffer:
    """
    Ring-Buffer fuer Pre-Recording.
    Speichert die letzten N Sekunden an Frames im Speicher,
    damit bei Bewegungsbeginn die Aufnahme rueckwirkend starten kann.
    """

    def __init__(self, max_seconds=PRE_RECORD_SECONDS, fps=ANALYSIS_FPS):
        self.max_frames = max(1, int(max_seconds * fps))
        self.frames = []

    def add(self, frame):
        """Frame hinzufuegen (aelteste werden verworfen)."""
        self.frames.append(frame.copy())
        if len(self.frames) > self.max_frames:
            self.frames.pop(0)

    def get_all(self):
        """Alle gespeicherten Frames zurueckgeben."""
        return list(self.frames)

    def clear(self):
        self.frames.clear()


class ClipRecorder:
    """
    Nimmt einen Video-Clip auf solange Bewegung erkannt wird.
    Schreibt Pre-Buffer + Live-Frames + Post-Buffer in eine MP4-Datei.
    """

    def __init__(self, event_id, frame_size, fps=ANALYSIS_FPS, post_record_seconds=POST_RECORD_SECONDS):
        self.event_id = event_id
        self.fps = fps
        self.frame_size = frame_size  # (width, height)
        self.writer = None
        self.filepath = None
        self.url_path = None
        self.frame_count = 0
        self.max_frames = int(MAX_CLIP_DURATION * fps)
        self.post_motion_frames = 0
        self.post_motion_limit = int(post_record_seconds * fps)
        self.motion_ended = False
        self.finished = False

        self._init_writer()

    def _init_writer(self):
        ensure_clip_dir()
        filename = f"{self.event_id}{CLIP_EXT}"
        self.filepath = os.path.join(CLIP_DIR, filename)
        self.url_path = f"/camera-clips/{filename}"
        fourcc = cv2.VideoWriter_fourcc(*CLIP_CODEC)
        self.writer = cv2.VideoWriter(
            self.filepath, fourcc, self.fps,
            self.frame_size
        )

    def write_frame(self, frame):
        """Frame in den Clip schreiben. Gibt False zurueck wenn fertig."""
        if self.finished or self.writer is None:
            return False

        # Frame auf Zielgroesse bringen (falls noetig)
        h, w = frame.shape[:2]
        if (w, h) != self.frame_size:
            frame = cv2.resize(frame, self.frame_size)

        self.writer.write(frame)
        self.frame_count += 1

        # Max-Laenge erreicht?
        if self.frame_count >= self.max_frames:
            self.finish()
            return False

        # Post-Motion: noch einige Frames nach Bewegungsende aufnehmen
        if self.motion_ended:
            self.post_motion_frames += 1
            if self.post_motion_frames >= self.post_motion_limit:
                self.finish()
                return False

        return True

    def write_pre_buffer(self, frames):
        """Frames aus dem Pre-Record-Buffer schreiben."""
        for frame in frames:
            self.write_frame(frame)

    def signal_motion_end(self):
        """Bewegung ist vorbei — noch Post-Buffer aufnehmen, dann beenden."""
        if not self.motion_ended:
            self.motion_ended = True
            self.post_motion_frames = 0

    def signal_motion_resume(self):
        """Bewegung wieder erkannt — Post-Buffer abbrechen."""
        self.motion_ended = False
        self.post_motion_frames = 0

    def finish(self):
        """Aufnahme beenden, dann per ffmpeg zu browser-kompatiblem H.264 konvertieren."""
        if self.finished:
            return
        self.finished = True
        if self.writer:
            self.writer.release()
            self.writer = None
        duration = self.frame_count / max(1, self.fps)
        print(f"[CLIP] {self.event_id}: {duration:.1f}s ({self.frame_count} Frames) -> {self.filepath}")
        if self.frame_count > 0:
            # In den gedrosselten Pool geben statt pro Clip einen Thread zu
            # starten — verhindert den ffmpeg-/Thread-Stau bei Dauerbewegung.
            _convert_pool.submit(self._convert_h264)

    def _convert_h264(self):
        """mp4v -> H.264 (browser-kompatibel, moov atom vorne für Streaming).

        Bevorzugt den Hardware-Encoder der iGPU (h264_vaapi) — der Reencode
        landet damit auf der GPU statt auf der CPU (libx264 kostet bei vielen
        Bewegungs-Clips mehrere Kerne). Faellt bei Problemen auf libx264 zurueck.
        """
        import subprocess, shutil
        if not shutil.which('ffmpeg'):
            return
        tmp = self.filepath + '.h264.mp4'

        hw_cmd = [
            'ffmpeg', '-y', '-vaapi_device', HW_VAAPI_DEVICE,
            '-i', self.filepath,
            '-vf', 'format=nv12,hwupload',
            '-c:v', 'h264_vaapi', '-b:v', '2M',
            '-movflags', '+faststart', tmp,
        ]
        sw_cmd = [
            'ffmpeg', '-y', '-threads', str(CONVERT_FFMPEG_THREADS),
            '-i', self.filepath,
            '-c:v', 'libx264', '-preset', 'fast', '-crf', '23',
            '-threads', str(CONVERT_FFMPEG_THREADS),
            '-pix_fmt', 'yuv420p',   # Kompatibel mit allen Browsern
            '-movflags', '+faststart', tmp,
        ]
        use_hw = HW_DECODE_ENABLED and os.path.exists(HW_VAAPI_DEVICE)
        candidates = [hw_cmd, sw_cmd] if use_hw else [sw_cmd]

        for cmd in candidates:
            try:
                result = subprocess.run(cmd, capture_output=True, timeout=120)
                if result.returncode == 0 and os.path.exists(tmp) and os.path.getsize(tmp) > 0:
                    os.replace(tmp, self.filepath)
                    return
            except Exception as e:
                print(f"[CLIP] ffmpeg-Konvertierung fehlgeschlagen: {e}")
            if os.path.exists(tmp):
                os.unlink(tmp)   # Fehlversuch aufraeumen, dann naechster Kandidat

    @property
    def clip_url(self):
        return self.url_path if self.frame_count > 0 else None


# --- Objekterkennung mit automatischer Hardware-Erkennung --------------------
#
# Kaskade:
#   1. Google Coral USB TPU   (~100 Inferenzen/s, ~30€ USB-Stick)
#   2. Intel iGPU / OpenVINO  (gemessen ~15 Inferenzen/s bei rund 1/5 der CPU-Last, kostenlos)
#   3. CPU-Fallback            (~10 Inferenzen/s)
#
# Keine Konfiguration noetig — wird automatisch erkannt.

# Erkannter Backend-Typ (wird beim ersten Aufruf gesetzt)
_detection_backend = None  # 'coral', 'openvino', 'yolo_cpu', False

# Coral-spezifisch
_coral_interpreter = None
_coral_labels = None


def _is_coral_usb_connected():
    """
    Prueft ob ein Google Coral USB physisch eingesteckt ist (per lsusb).
    Funktioniert OHNE installiertes pycoral.
    Coral USB Vendor:Product IDs: 1a6e:089a (Global Unichip) oder 18d1:9302 (Google)
    """
    try:
        import subprocess
        result = subprocess.run(['lsusb'], capture_output=True, text=True, timeout=5)
        for line in result.stdout.splitlines():
            if '1a6e:089a' in line or '18d1:9302' in line or 'Global Unichip' in line or 'Google Inc.' in line:
                return True
    except Exception:
        pass
    return False


def _detect_coral_available():
    """Prueft ob ein Google Coral USB Accelerator angeschlossen und nutzbar ist."""
    coral_plugged_in = _is_coral_usb_connected()

    try:
        from pycoral.utils.edgetpu import list_edge_tpus
        devices = list_edge_tpus()
        if devices:
            print(f"[HW] Google Coral erkannt: {len(devices)} TPU(s)")
            return True
    except ImportError:
        if coral_plugged_in:
            print("[HW] ⚠ Google Coral USB erkannt, aber pycoral ist NICHT installiert!")
            print("[HW]   → pip install pycoral tflite-runtime")
            print("[HW]   Falle zurueck auf naechstes Backend...")
        return False
    except Exception:
        pass

    if coral_plugged_in:
        print("[HW] ⚠ Google Coral USB erkannt, aber konnte nicht initialisiert werden.")
        print("[HW]   → pip install pycoral tflite-runtime")

    return False


def _detect_openvino_available():
    """Prueft ob OpenVINO installiert und eine Intel-GPU verfuegbar ist."""
    try:
        import openvino
    except ImportError:
        return False
    try:
        devices = openvino.Core().available_devices
    except Exception as e:
        print(f"[HW] OpenVINO {openvino.__version__} erkannt, Geraeteabfrage fehlgeschlagen: {e}")
        return False
    print(f"[HW] OpenVINO {openvino.__version__} erkannt, Geraete: {', '.join(devices)}")
    # Ohne GPU-Geraet (fehlender OpenCL-Treiber intel-opencl-icd) rechnet OpenVINO
    # auf der CPU — gemessen langsamer als PyTorch direkt. Dann lieber CPU-Backend.
    if not any(d.startswith('GPU') for d in devices):
        print("[HW] Keine Intel-GPU fuer OpenVINO verfuegbar (intel-opencl-icd installiert?).")
        return False
    return True


def _init_coral():
    """Google Coral TPU initialisieren."""
    global _coral_interpreter, _coral_labels

    from pycoral.utils.edgetpu import make_interpreter
    from pycoral.utils.dataset import read_label_file

    # Coral braucht ein TFLite-Modell (nicht das YOLO .pt Format)
    # EfficientDet-Lite oder SSD MobileNet — vorcompiliert fuer Coral
    model_path = os.path.join(SCRIPT_DIR, 'ssd_mobilenet_v2_coco_quant_postprocess_edgetpu.tflite')
    labels_path = os.path.join(SCRIPT_DIR, 'coco_labels.txt')

    if not os.path.exists(model_path):
        print("[CORAL] Modell nicht gefunden — lade herunter...")
        _download_coral_model(model_path, labels_path)

    _coral_interpreter = make_interpreter(model_path)
    _coral_interpreter.allocate_tensors()

    if os.path.exists(labels_path):
        _coral_labels = read_label_file(labels_path)
    else:
        _coral_labels = {}

    print("[CORAL] Modell geladen, TPU bereit.")


def _download_coral_model(model_path, labels_path):
    """Coral-Modell und Labels herunterladen (einmalig, ~4 MB)."""
    import urllib.request

    model_url = (
        'https://github.com/google-coral/test_data/raw/master/'
        'ssd_mobilenet_v2_coco_quant_postprocess_edgetpu.tflite'
    )
    labels_url = (
        'https://github.com/google-coral/test_data/raw/master/'
        'coco_labels.txt'
    )

    print(f"[CORAL] Lade Modell: {model_url}")
    urllib.request.urlretrieve(model_url, model_path)
    print(f"[CORAL] Lade Labels: {labels_url}")
    urllib.request.urlretrieve(labels_url, labels_path)
    print("[CORAL] Download abgeschlossen.")


def _detect_with_coral(frame, min_score=DEFAULT_MIN_SCORE):
    """Objekterkennung mit Google Coral TPU."""
    from pycoral.adapters.detect import get_objects
    from pycoral.adapters.common import input_size

    # Input-Groesse des Modells
    inf_w, inf_h = input_size(_coral_interpreter)
    frame_h, frame_w = frame.shape[:2]

    # Frame auf Modell-Groesse skalieren
    resized = cv2.resize(frame, (inf_w, inf_h))
    # BGR -> RGB
    rgb = cv2.cvtColor(resized, cv2.COLOR_BGR2RGB)

    # Inferenz
    from pycoral.adapters.common import set_input
    set_input(_coral_interpreter, rgb)
    _coral_interpreter.invoke()

    objects = get_objects(_coral_interpreter, score_threshold=min_score)

    # COCO-Labels auf unsere Labels mappen
    coco_to_label = {
        0: 'person', 1: 'bicycle', 2: 'car', 3: 'motorcycle',
        5: 'bus', 7: 'truck', 14: 'bird', 15: 'cat', 16: 'dog', 17: 'horse',
    }

    detections = []
    for obj in objects:
        label = coco_to_label.get(obj.id)
        if label is None:
            # Auch Label-Name pruefen (Coral liefert manchmal Text-Labels)
            name = _coral_labels.get(obj.id, '').lower()
            for cid, lbl in coco_to_label.items():
                if lbl == name:
                    label = lbl
                    break
            if label is None:
                continue

        score = float(obj.score)

        # Bounding-Box auf Original-Frame-Groesse umrechnen
        bbox = obj.bbox
        x1 = int(bbox.xmin * frame_w / inf_w)
        y1 = int(bbox.ymin * frame_h / inf_h)
        x2 = int(bbox.xmax * frame_w / inf_w)
        y2 = int(bbox.ymax * frame_h / inf_h)

        area = (x2 - x1) * (y2 - y1)
        if area < MIN_OBJECT_AREA:
            continue

        detections.append({
            'label': label,
            'score': round(score, 3),
            'box': (x1, y1, x2, y2),
        })

    return detections


def _init_yolo(use_openvino=False):
    """YOLO-Modell initialisieren (OpenVINO oder CPU)."""
    global detector

    from ultralytics import YOLO
    _yolo_predict_args.clear()

    # YOLO/PyTorch sonst mit CPU-Zahl (14) Intra-Op-Threads — deckeln.
    try:
        import torch
        torch.set_num_threads(CPU_THREADS_PER_TASK)
    except Exception:
        pass

    if use_openvino:
        # OpenVINO: YOLO exportiert automatisch ins OpenVINO-Format
        model_path = os.path.join(SCRIPT_DIR, 'yolov8n.pt')
        openvino_path = os.path.join(SCRIPT_DIR, 'yolov8n_openvino_model')

        if not os.path.exists(model_path):
            print("[YOLO] Lade yolov8n.pt (erstes Mal, ~6 MB)...")
            model = YOLO('yolov8n.pt')
        else:
            model = YOLO(model_path)

        if not os.path.exists(openvino_path):
            print("[OPENVINO] Exportiere YOLO -> OpenVINO (einmalig)...")
            model.export(format='openvino')

        detector = YOLO(openvino_path, task='detect')
        # Das Geraet muss bei JEDEM Aufruf mitgegeben werden: ohne 'intel:gpu'
        # laesst ultralytics das OpenVINO-Modell auf der CPU rechnen.
        _yolo_predict_args['device'] = OPENVINO_DEVICE
        print(f"[OPENVINO] YOLO geladen, Geraet {OPENVINO_DEVICE}.")
    else:
        model_path = os.path.join(SCRIPT_DIR, 'yolov8n.pt')
        if not os.path.exists(model_path):
            print("[YOLO] Lade yolov8n.pt (erstes Mal, ~6 MB)...")
            detector = YOLO('yolov8n.pt')
        else:
            detector = YOLO(model_path)
        print("[YOLO] Modell geladen (CPU-Modus).")

    # Warmup: einmal mit Dummy-Frame aufrufen damit PyTorch alle internen
    # Strukturen initialisiert bevor Worker-Threads parallel darauf zugreifen.
    _dummy = np.zeros((480, 640, 3), dtype=np.uint8)
    detector(_dummy, verbose=False, **_yolo_predict_args)
    print("[YOLO] Warmup abgeschlossen.")


def _detect_with_yolo(frame, min_score=DEFAULT_MIN_SCORE):
    """Objekterkennung mit YOLO (OpenVINO oder CPU)."""
    results = detector(frame, verbose=False, conf=min_score, **_yolo_predict_args)
    detections = []
    for r in results:
        for box in r.boxes:
            cls_id = int(box.cls[0])
            label = DETECT_LABELS.get(cls_id)
            if label is None:
                continue
            score = float(box.conf[0])
            x1, y1, x2, y2 = box.xyxy[0].tolist()
            area = (x2 - x1) * (y2 - y1)
            if area < MIN_OBJECT_AREA:
                continue
            detections.append({
                'label': label,
                'score': round(score, 3),
                'box': (int(x1), int(y1), int(x2), int(y2)),
            })
    return detections


def _init_detection_backend():
    """
    Automatische Hardware-Erkennung und Initialisierung.
    Wird einmal beim ersten detect_objects()-Aufruf ausgefuehrt.
    """
    global _detection_backend

    print("[HW] Suche beste verfuegbare KI-Hardware...")

    # 1. Google Coral USB TPU
    if _detect_coral_available():
        try:
            _init_coral()
            _detection_backend = 'coral'
            print("[HW] ✓ Backend: Google Coral USB TPU (~100 Inf./s)")
            return
        except Exception as e:
            print(f"[HW] Coral-Init fehlgeschlagen: {e}")

    # 2. Intel OpenVINO (iGPU)
    if _detect_openvino_available():
        try:
            _init_yolo(use_openvino=True)
            _detection_backend = 'openvino'
            print("[HW] ✓ Backend: Intel iGPU via OpenVINO")
            return
        except Exception as e:
            print(f"[HW] OpenVINO-Init fehlgeschlagen: {e}")
            _yolo_predict_args.clear()

    # 3. CPU-Fallback (YOLO direkt)
    try:
        _init_yolo(use_openvino=False)
        _detection_backend = 'yolo_cpu'
        print("[HW] ✓ Backend: CPU (~10 Inf./s)")
        return
    except ImportError:
        print("[HW] ultralytics nicht installiert.")
    except Exception as e:
        print(f"[HW] YOLO-Init fehlgeschlagen: {e}")

    _detection_backend = False
    print("[HW] ✗ Kein KI-Backend verfuegbar — nur Bewegungserkennung aktiv.")


_detection_warmed = False


def warm_up_detection():
    """Modell laden, sobald die erste Kamera läuft, statt bei der ersten Bewegung.

    Das Laden dauert einige Sekunden (gemessen 4,6 s). Ohne Vorladen wartete die erste
    Person nach einem Dienststart so lange auf ihr Licht. Läuft einmal, im Hintergrund.
    """
    global _detection_warmed
    if _detection_warmed:
        return
    _detection_warmed = True

    def load():
        try:
            detect_objects(np.zeros((480, 640, 3), dtype=np.uint8))
        except Exception as e:
            print(f"[HW] Vorladen der Erkennung fehlgeschlagen: {e}")

    threading.Thread(target=load, daemon=True).start()


def detect_objects(frame, min_score=DEFAULT_MIN_SCORE):
    """
    Objekte im Frame erkennen.
    Waehlt automatisch das beste verfuegbare Backend.
    Gibt Liste von dicts zurueck: [{'label': 'person', 'score': 0.87, 'box': (x1,y1,x2,y2)}, ...]
    """
    global _detection_backend

    # Lazy-Init (einmalig, Thread-safe)
    if _detection_backend is None:
        with DETECTOR_LOCK:
            if _detection_backend is None:
                _init_detection_backend()

    # Inferenz serialisieren: Alle Kamera-Threads teilen sich ein einziges
    # Modell. Weder das YOLO-Objekt von ultralytics noch der Coral-Interpreter
    # sind thread-safe — parallele Aufrufe stuerzen im nativen Code ab
    # (SIGFPE/SIGSEGV). Ein Backend schafft ohnehin nur eine Inferenz zur Zeit.
    with DETECTOR_LOCK:
        if _detection_backend == 'coral':
            return _detect_with_coral(frame, min_score)
        elif _detection_backend in ('openvino', 'yolo_cpu'):
            return _detect_with_yolo(frame, min_score)
        else:
            return []


# --- Bewegungserkennung -------------------------------------------------------

class MotionDetector:
    """
    Einfache Bewegungserkennung per Frame-Differenz.
    Arbeitet auf verkleinertem Graustufenbild fuer Performance.
    """

    def __init__(self, threshold_percent=MOTION_THRESHOLD_PERCENT):
        self.prev_gray = None
        self.threshold_percent = threshold_percent
        self.last_mask = None       # geänderte Bildpunkte des letzten Vergleichs (320x240)
        self.last_percent = 0.0     # ihr Anteil am ganzen Bild in Prozent

    def detect(self, frame):
        """
        Gibt True zurueck wenn Bewegung erkannt wurde.
        Gibt zusaetzlich die Bounding-Boxes der Bewegungsbereiche zurueck.
        """
        small = cv2.resize(frame, (320, 240))
        gray = cv2.cvtColor(small, cv2.COLOR_BGR2GRAY)
        gray = cv2.GaussianBlur(gray, (21, 21), 0)

        if self.prev_gray is None:
            self.prev_gray = gray
            self.last_mask, self.last_percent = None, 0.0
            return False, []

        delta = cv2.absdiff(self.prev_gray, gray)
        self.prev_gray = gray

        thresh = cv2.threshold(delta, 25, 255, cv2.THRESH_BINARY)[1]
        thresh = cv2.dilate(thresh, None, iterations=2)

        total_pixels = thresh.shape[0] * thresh.shape[1]
        motion_pixels = cv2.countNonZero(thresh)
        motion_percent = (motion_pixels / total_pixels) * 100
        self.last_mask, self.last_percent = thresh, motion_percent

        if motion_percent < self.threshold_percent:
            return False, []

        contours, _ = cv2.findContours(thresh, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
        boxes = []
        scale_x = frame.shape[1] / 320
        scale_y = frame.shape[0] / 240
        for c in contours:
            if cv2.contourArea(c) < 200:
                continue
            x, y, w, h = cv2.boundingRect(c)
            boxes.append((
                int(x * scale_x), int(y * scale_y),
                int((x + w) * scale_x), int((y + h) * scale_y)
            ))
        return True, boxes


# --- Zonen-Pruefung ----------------------------------------------------------

def point_in_polygon(px, py, polygon):
    """Punkt-in-Polygon Test (Ray-Casting)."""
    n = len(polygon)
    inside = False
    j = n - 1
    for i in range(n):
        xi, yi = polygon[i]
        xj, yj = polygon[j]
        if ((yi > py) != (yj > py)) and (px < (xj - xi) * (py - yi) / (yj - yi) + xi):
            inside = not inside
        j = i
    return inside


def box_center(box):
    """Mittelpunkt einer Bounding-Box."""
    x1, y1, x2, y2 = box
    return ((x1 + x2) / 2, (y1 + y2) / 2)


def motion_share(mask, box, frame_w, frame_h):
    """Anteil der geänderten Bildpunkte im Rahmen einer Erkennung (0.0 bis 1.0).

    mask ist die Maske der Bewegungserkennung (verkleinertes Bild), box der Rahmen im
    vollen Bild.
    """
    if mask is None or frame_w <= 0 or frame_h <= 0:
        return 0.0
    mh, mw = mask.shape[:2]
    x1 = max(0, min(mw - 1, int(box[0] * mw / frame_w)))
    y1 = max(0, min(mh - 1, int(box[1] * mh / frame_h)))
    x2 = max(x1 + 1, min(mw, int(box[2] * mw / frame_w)))
    y2 = max(y1 + 1, min(mh, int(box[3] * mh / frame_h)))
    part = mask[y1:y2, x1:x2]
    return float(cv2.countNonZero(part)) / float(part.size) if part.size else 0.0


def box_iou(a, b):
    """Überdeckung zweier Rahmen (Schnittfläche durch Gesamtfläche, 0.0 bis 1.0)."""
    w = min(a[2], b[2]) - max(a[0], b[0])
    h = min(a[3], b[3]) - max(a[1], b[1])
    if w <= 0 or h <= 0:
        return 0.0
    inter = w * h
    union = (a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - inter
    return inter / union if union > 0 else 0.0


def detection_in_zone(detection_box, zone_coords, frame_w, frame_h):
    """
    Prueft ob eine Erkennung in der Zone liegt.
    Zone-Koordinaten sind normalisiert (0.0-1.0).

    Massgeblich ist der Fusspunkt (Mitte der Unterkante), nicht der Mittelpunkt
    der Box: eine Zone beschreibt eine Bodenflaeche, und dort steht das Objekt.
    Der Mittelpunkt einer stehenden Person liegt im Bild deutlich hoeher und
    damit oft schon ausserhalb der Flaeche, auf der sie steht.
    """
    x1, _, x2, y2 = detection_box
    nx, ny = ((x1 + x2) / 2) / frame_w, y2 / frame_h
    return point_in_polygon(nx, ny, zone_coords)


# --- Kamera-Worker -----------------------------------------------------------

class HwFrameSource:
    """RTSP-Quelle mit VAAPI-Hardware-Dekodierung auf der Intel-iGPU.

    Ersetzt cv2.VideoCapture: ffmpeg dekodiert den 4K-Stream auf der GPU,
    skaliert ihn und liefert fertige BGR-Frames ueber eine Pipe. Damit laeuft
    die teure H.264-Dekodierung NICHT in Software. Schnittstelle (isOpened /
    read / get / release) ist zu cv2.VideoCapture kompatibel, sodass die
    Worker-Schleife unveraendert bleibt.
    """

    def __init__(self, stream_url, width=HW_FRAME_WIDTH, height=HW_FRAME_HEIGHT,
                 fps=HW_FRAME_FPS, device=HW_VAAPI_DEVICE):
        self.stream_url = stream_url
        self.width = int(width)
        self.height = int(height)
        self.fps = int(fps)
        self.device = device
        self._frame_bytes = self.width * self.height * 3
        self._proc = None
        self._fd = None
        self._first_frame = None
        self._open()

    def _open(self):
        import subprocess
        cmd = [
            'ffmpeg', '-hide_banner', '-loglevel', 'error', '-nostdin',
            '-init_hw_device', f'vaapi=va:{self.device}',
            '-hwaccel', 'vaapi', '-hwaccel_device', 'va',
            '-hwaccel_output_format', 'vaapi', '-filter_hw_device', 'va',
            '-rtsp_transport', 'tcp', '-i', self.stream_url,
            # fps-Drossel als ERSTER Filter: ueberzaehlige Frames werden noch als
            # GPU-Surface verworfen, bevor sie skaliert oder nach RAM kopiert werden.
            # Die Reihenfolge ist zwingend: mit scale_vaapi VOR fps bricht ffmpeg
            # (6.1, iHD 24.1) reproduzierbar nach rund 51 s mit "Failed to sync
            # surface ... operation failed" ab — der Worker verband sich dadurch
            # etwa einmal pro Minute neu (Frame-Fehler — reconnect).
            '-vf', f'fps={self.fps},scale_vaapi={self.width}:{self.height},hwdownload,format=nv12',
            '-an', '-f', 'rawvideo', '-pix_fmt', 'bgr24', '-',
        ]
        try:
            # bufsize=0: unbuffert, damit os.read auf dem Roh-fd sauber funktioniert.
            self._proc = subprocess.Popen(
                cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, bufsize=0)
            self._fd = self._proc.stdout.fileno()
        except Exception as e:
            print(f"[HwFrameSource] ffmpeg-Start fehlgeschlagen: {e}")
            self._proc = None
            return
        # Ersten Frame verifizieren: kommt in HW_FIRST_FRAME_TIMEOUT keiner, ist der
        # Stream tot (Kamera offline) — Quelle als NICHT offen behandeln (Backoff).
        self._first_frame = self._read_frame(HW_FIRST_FRAME_TIMEOUT)
        if self._first_frame is None:
            self.release()

    def _read_frame(self, timeout):
        """Genau einen Frame mit Timeout lesen. None bei Timeout/EOF/Fehler."""
        if self._proc is None or self._fd is None:
            return None
        remaining = self._frame_bytes
        chunks = []
        while remaining > 0:
            r, _, _ = select.select([self._fd], [], [], timeout)
            if not r:
                return None   # Timeout — kein Frame rechtzeitig
            try:
                part = os.read(self._fd, remaining)
            except OSError:
                return None
            if not part:
                return None   # EOF — ffmpeg beendet
            chunks.append(part)
            remaining -= len(part)
        buf = b''.join(chunks)
        # .copy(): np.frombuffer liefert ein schreibgeschuetztes Array; nachfolgende
        # OpenCV-Operationen (z. B. Zeichnen) brauchen aber beschreibbaren Speicher.
        return np.frombuffer(buf, np.uint8).reshape(self.height, self.width, 3).copy()

    def isOpened(self):
        return self._proc is not None and self._proc.poll() is None

    def read(self):
        """Einen Frame lesen. Rueckgabe (True, frame) wie cv2.VideoCapture."""
        # Der beim Oeffnen bereits verifizierte erste Frame wird zuerst geliefert.
        if self._first_frame is not None:
            frame = self._first_frame
            self._first_frame = None
            return True, frame
        if not self.isOpened():
            return False, None
        frame = self._read_frame(HW_READ_TIMEOUT)
        if frame is None:
            return False, None
        return True, frame

    def get(self, prop):
        if prop == cv2.CAP_PROP_FPS:
            return float(self.fps)
        return 0.0

    def release(self):
        if self._proc is None:
            return
        try:
            self._proc.terminate()
            try:
                self._proc.wait(timeout=3)
            except Exception:
                self._proc.kill()
        except Exception:
            pass
        self._proc = None


def open_stream(stream_url):
    """Frame-Quelle oeffnen: Hardware (VAAPI) wenn aktiviert, sonst OpenCV/Software."""
    if HW_DECODE_ENABLED and os.path.exists(HW_VAAPI_DEVICE):
        src = HwFrameSource(stream_url)
        if src.isOpened():
            return src
        # Hardware-Start scheiterte (Kamera offline, oder beim Boot starten alle
        # Streams gleichzeitig und der erste Frame kommt nicht rechtzeitig).
        # KEIN Rueckfall auf Software: cv2 dekodiert dann den vollen 4K-Stream
        # mit 25 fps auf der CPU und bleibt dabei, bis der Stream abreisst — das
        # hat den Rechner lahmgelegt. Die geschlossene Quelle geht zurueck, der
        # Worker wartet (Backoff) und versucht die Hardware erneut.
        src.release()
        print("[HW] VAAPI-Start fehlgeschlagen — neuer Versuch nach Wartezeit.")
        return src
    return cv2.VideoCapture(stream_url, cv2.CAP_FFMPEG)


class CameraWorker(threading.Thread):
    """
    Thread pro Kamera: liest RTSP-Stream, erkennt Bewegung + Objekte,
    nimmt Video-Clips auf, schreibt Events in die DB.

    Aufnahme-Logik:
    1. Ring-Buffer speichert staendig die letzten PRE_RECORD_SECONDS Frames
    2. Bei Bewegung + Objekterkennung: neues Event + Clip-Aufnahme starten
       → Pre-Buffer wird in den Clip geschrieben (rueckwirkend)
       → Solange Bewegung erkannt wird: weiter aufnehmen
    3. Bewegung endet: noch POST_RECORD_SECONDS weiter aufnehmen, dann Clip beenden
    4. Clip-URL wird in der DB gespeichert
    """

    def __init__(self, camera_config, company_conn_params, zones, rules):
        super().__init__(daemon=True)
        self.cam = camera_config
        self.conn_params = company_conn_params
        self.zones = zones
        self.rules = rules
        self.name = f"cam-{self.cam['cam_key']}"
        # Einzelner Worker kann gestoppt werden, ohne den ganzen Dienst zu beenden
        # (Kamera deaktiviert, Einstellungen geaendert, Mandant abgeschaltet).
        self._stop_event = threading.Event()
        self.motion_threshold  = float(self.cam.get('motion_threshold') or MOTION_THRESHOLD_PERCENT)
        self.cam_min_score     = float(self.cam.get('min_score') or DEFAULT_MIN_SCORE)
        self.record_clips      = bool(self.cam.get('record_clips', True))
        self.cam_fps           = int(self.cam.get('analysis_fps') or ANALYSIS_FPS)
        self.pre_record_secs   = int(self.cam.get('pre_record_secs') or PRE_RECORD_SECONDS)
        self.post_record_secs  = int(self.cam.get('post_record_secs') or POST_RECORD_SECONDS)
        self.motion = MotionDetector(self.motion_threshold)
        self.ring_buffer = RingBuffer(max_seconds=self.pre_record_secs, fps=self.cam_fps)
        self._db_conn = None  # Persistente DB-Verbindung
        self.record_fps = 15.0  # Wird nach Stream-Connect aktualisiert
        self.active_events = {}   # label -> {event_id, started_at, last_seen, recorder, ...}
        self.rule_cooldowns = {}  # rule_id -> last_triggered datetime
        self.frame_size = None    # (width, height) — wird beim ersten Frame gesetzt
        self.record_size = None   # (width, height) der Aufnahme (auf RECORD_MAX_WIDTH begrenzt)
        # Lichthupen-Messung nur, wenn eine aktive Regel sie braucht — sonst keine Mehrlast
        self.flash_enabled = self._needs_flash()
        self.flash = None              # FlashWatcher je Stream-Verbindung
        self._flash_last_event = 0.0   # time.monotonic() des letzten Lichthupen-Ereignisses
        self._flash_last_error = 0.0
        # Überwachungszonen grenzen ein, was die Kamera meldet; Alarmbereiche der
        # Lichtautomatik (purpose = alarm) tun das nicht.
        self.has_detect_zones = any(
            z.get('coordinates') and z.get('purpose') != 'alarm' for z in self.zones)
        # Lichtautomatik: None = aus oder diese Kamera ist nicht beteiligt
        self.light = self.cam.get('light')
        self.light_zones = [z for z in self.zones
                            if z.get('coordinates') and z.get('purpose') == 'alarm']
        self._light_last_report = 0.0   # time.monotonic() der letzten Meldung
        self._light_last_person = 0.0   # ... der letzten Person mit Bewegung im Bild
        self._light_last_probe = 0.0    # ... des letzten Nachsehens ohne Bewegung
        self._light_alarm = False       # Alarmzeit laut letzter Abfrage
        self._light_alarm_at = -1e9     # time.monotonic() dieser Abfrage
        self._light_busy = threading.Lock()
        self._light_blind_until = 0.0   # bis dahin zählt keine Bewegung (Lichtwechsel)
        self._light_boxes = []          # [Rahmen, zuletzt gesehen] der Personen, die sich bewegt haben

    def _needs_flash(self):
        """True, wenn eine aktive Regel für diese Kamera das Label headlight_flash hat."""
        for rule in self.rules:
            if not rule.get('active', True):
                continue
            if rule.get('camera_id') and rule['camera_id'] != self.cam.get('id'):
                continue
            if 'headlight_flash' in (rule.get('labels') or []):
                return True
        return False

    def stop(self):
        """Worker beenden (Stream schliessen, laufende Clips sauber abschliessen)."""
        self._stop_event.set()

    @property
    def _active(self):
        return running and not self._stop_event.is_set()

    def run(self):
        cam_name = self.cam['cam_key']
        stream_url = self.cam.get('stream_url', '')

        if not stream_url:
            print(f"[{cam_name}] Keine Stream-URL konfiguriert — ueberspringe.")
            return

        print(f"[{cam_name}] Starte Stream: {stream_url}")
        frame_interval = 1.0 / self.cam_fps
        consecutive_errors = 0

        while self._active:
            cap = open_stream(stream_url)
            if not cap.isOpened():
                consecutive_errors += 1
                wait = min(30, 5 * consecutive_errors)
                print(f"[{cam_name}] Stream nicht erreichbar — Retry in {wait}s")
                self._stop_event.wait(wait)
                continue

            consecutive_errors = 0

            # Echte Kamera-FPS ermitteln (fuer korrekten VideoWriter)
            cam_real_fps = cap.get(cv2.CAP_PROP_FPS)
            if not (5 <= cam_real_fps <= 60):
                cam_real_fps = 15.0
            self.record_fps = cam_real_fps

            # Ring-Buffer mit echter FPS neu initialisieren
            self.ring_buffer = RingBuffer(max_seconds=self.pre_record_secs, fps=cam_real_fps)

            print(f"[{cam_name}] Stream verbunden. ({cam_real_fps:.0f} fps)")

            last_analysis = 0
            frame_count = 0
            self.flash = None
            if self.flash_enabled:
                try:
                    import headlight_flash
                    self.flash = headlight_flash.FlashWatcher()
                except Exception as e:
                    print(f"[{cam_name}] Lichthupen-Messung nicht verfügbar: {e}")

            while self._active and cap.isOpened():
                ret, frame = cap.read()
                if not ret:
                    print(f"[{cam_name}] Frame-Fehler — reconnect...")
                    break

                frame_count += 1

                # Frame-Groesse beim ersten Frame merken
                if self.frame_size is None:
                    h, w = frame.shape[:2]
                    self.frame_size = (w, h)

                # Lichthupen-Messung auf JEDEM Bild; Zeit = Bildnummer / FPS, damit
                # Verzögerungen in der Analyse die Zeitachse nicht verbiegen.
                self._flash_feed(frame, frame_count / cam_real_fps)

                # Ohne Aufnahme wird weder skaliert noch gepuffert
                if self.record_clips:
                    rec_frame = scale_for_record(frame)
                    if self.record_size is None:
                        rh, rw = rec_frame.shape[:2]
                        self.record_size = (rw, rh)

                    self.ring_buffer.add(rec_frame)

                    # Laufende Aufnahmen mit echtem FPS fuettern
                    for ev in self.active_events.values():
                        recorder = ev.get('recorder')
                        if recorder and not recorder.finished:
                            recorder.write_frame(rec_frame)

                now = time.time()
                if now - last_analysis < frame_interval:
                    continue
                last_analysis = now

                try:
                    self._analyze_frame(frame, cam_name)
                except Exception as e:
                    print(f"[{cam_name}] Analyse-Fehler: {e}")

            # Stream unterbrochen: alle aktiven Recorder beenden
            self._finish_all_recorders()
            cap.release()
            if self._active:
                self._stop_event.wait(2)

        # Worker beendet: DB-Verbindung freigeben
        if self._db_conn is not None and not self._db_conn.closed:
            try:
                self._db_conn.close()
            except Exception:
                pass
        print(f"[{cam_name}] Worker beendet.")

    def _analyze_frame(self, frame, cam_name):
        """Frame analysieren: Bewegung -> Objekterkennung -> Events + Aufnahme."""
        has_motion, motion_boxes = self.motion.detect(frame)

        if not has_motion:
            # Bewegung vorbei: aktive Recorder in Post-Motion-Phase setzen
            for ev in self.active_events.values():
                recorder = ev.get('recorder')
                if recorder and not recorder.finished and not ev.get('flash'):
                    recorder.signal_motion_end()
            # Abgelaufene Events beenden
            self._end_stale_events()
            if not self._light_small_motion(frame):
                self._light_probe(frame)
            return

        # Lichtwechsel: auch merken, wenn die Erkennung in diesem Bild nichts findet
        self._light_motion_seen()

        # Objekterkennung (nur wenn Bewegung)
        detections = detect_objects(frame, self.cam_min_score)

        # Auch ohne Objekterkennung: Bewegung in laufende Recorder melden
        for ev in self.active_events.values():
            recorder = ev.get('recorder')
            if recorder and not recorder.finished and recorder.motion_ended and not ev.get('flash'):
                recorder.signal_motion_resume()

        if not detections:
            return

        frame_h, frame_w = frame.shape[:2]

        # Licht zuerst: es soll angehen, bevor Standbild und Aufnahme angelegt sind
        self._light_person(detections, frame_w, frame_h, motion_mask=self.motion.last_mask)

        for det in detections:
            label = det['label']
            score = det['score']
            box = det['box']

            # Zonen pruefen
            matched_zones = []
            in_detect_zone = False
            for zone in self.zones:
                if zone.get('coordinates') and detection_in_zone(box, zone['coordinates'], frame_w, frame_h):
                    matched_zones.append(zone['zone_key'])
                    if zone.get('purpose') != 'alarm':
                        in_detect_zone = True

            # Hat die Kamera gezeichnete Zonen, zaehlt nur, was in einer davon
            # steht — so loesen z. B. die Strasse hinter dem Hof oder geparkte
            # Autos am Rand keine Ereignisse und Aufnahmen aus. Kameras ohne
            # Zonen ueberwachen weiterhin das ganze Bild. Alarmbereiche der
            # Lichtautomatik grenzen nichts ein.
            if not in_detect_zone and self.has_detect_zones:
                continue

            event_key = f"{label}"
            now = datetime.now()

            if event_key in self.active_events:
                # Bestehendes Event aktualisieren
                ev = self.active_events[event_key]
                ev['last_seen'] = now
                ev['score'] = max(ev['score'], score)
                ev['zones'] = list(set(ev['zones'] + matched_zones))
                self._update_event(ev)

                # Recorder: Bewegung laeuft weiter
                recorder = ev.get('recorder')
                if recorder and not recorder.finished and recorder.motion_ended:
                    recorder.signal_motion_resume()

            else:
                # Neues Event + Aufnahme starten
                event_id = str(uuid.uuid4())[:12]
                # Korrupten Frame vermeiden: letzten sauberen Frame aus Ring-Buffer nehmen
                snap_frame = frame
                if _is_frame_corrupt(frame):
                    clean = [f for f in reversed(self.ring_buffer.get_all()) if not _is_frame_corrupt(f)]
                    if clean:
                        snap_frame = clean[0]
                snapshot_url = save_snapshot(snap_frame, event_id)

                # Clip-Recorder starten mit Pre-Buffer (nur wenn record_clips aktiv)
                recorder = None
                if self.record_clips and self.record_size:
                    recorder = ClipRecorder(event_id, self.record_size, self.record_fps,
                                            post_record_seconds=self.post_record_secs)
                    pre_frames = self.ring_buffer.get_all()
                    recorder.write_pre_buffer(pre_frames)

                ev = {
                    'event_id': event_id,
                    'camera_id': self.cam.get('id'),
                    'camera_name': cam_name,
                    'label': label,
                    'zones': matched_zones,
                    'score': score,
                    'snapshot_url': snapshot_url,
                    'clip_url': '',
                    'started_at': now,
                    'last_seen': now,
                    'recorder': recorder,
                }
                self.active_events[event_key] = ev
                self._insert_event(ev)
                self._check_rules(ev)

    # --- Lichtautomatik -------------------------------------------------------

    def _light_motion_seen(self):
        """Lichtwechsel merken: ändert sich fast das ganze Bild, zählt eine Weile keine Bewegung."""
        if self.light and self.motion.last_percent >= LIGHT_GLOBAL_MOTION:
            self._light_blind_until = time.monotonic() + LIGHT_BLIND_SECONDS

    def _light_present(self, persons, frame_w, frame_h, motion_mask, now):
        """Welche erkannten Personen zählen für das Licht? Liefert (bewegte, stille).

        Die Erkennung hält auch Gegenstände für Personen. Deshalb zählt nur, wer sich
        bewegt (LIGHT_MOVE_SHARE), und nicht in den Sekunden nach einem Lichtwechsel.
        Wer sich bewegt hat und dann still steht oder sitzt, zählt als „still" weiter,
        solange sein Rahmen am selben Platz bleibt: nur in Räumen mit Licht und höchstens
        LIGHT_PROBE_MAX_AGE nach der letzten Bewegung.
        """
        self._light_boxes = [b for b in self._light_boxes if now - b[1] <= LIGHT_BOX_KEEP]
        can_move = motion_mask is not None and now >= self._light_blind_until
        still_ok = bool(self.light.get('inside') and self._light_last_person
                        and now - self._light_last_person <= LIGHT_PROBE_MAX_AGE)
        moving, still = [], []
        for d in persons:
            if can_move and motion_share(motion_mask, d['box'], frame_w, frame_h) >= LIGHT_MOVE_SHARE:
                moving.append(d)
                continue
            if not still_ok:
                continue
            for known in self._light_boxes:
                if box_iou(d['box'], known[0]) >= LIGHT_STILL_IOU:
                    known[0], known[1] = d['box'], now
                    still.append(d)
                    break
        for d in moving:
            self._light_boxes = [k for k in self._light_boxes if box_iou(d['box'], k[0]) < 0.3]
            self._light_boxes.append([d['box'], now])
        return moving, still

    def _light_person(self, detections, frame_w, frame_h, motion_mask=None):
        """Person im Bild an die Lichtautomatik melden (höchstens alle LIGHT_REPORT_INTERVAL s).

        Eine Kamera, die einen Raum mit Licht sieht, meldet jede Person. Eine Kamera
        ohne Licht (außen) meldet nur Personen in einem ihrer Alarmbereiche, und nur in
        der Alarmzeit. Was dann angeht, entscheidet die Datenbank (camera_light_claim).
        motion_mask ist die Maske der Bewegungserkennung zu diesem Bild; ohne Maske
        (Nachsehen ohne Bewegung) zählen nur Personen, die sich vorher bewegt haben.
        Eine Störung hier darf Aufnahme und Erkennung nie anhalten.
        """
        if not self.light:
            return
        try:
            persons = [d for d in detections if d['label'] == 'person']
            if not persons:
                return
            now = time.monotonic()
            moving, still = self._light_present(persons, frame_w, frame_h, motion_mask, now)
            present = moving or still
            if not present:
                return
            zone_keys = []
            if not self.light.get('inside'):
                for zone in self.light_zones:
                    if any(detection_in_zone(d['box'], zone['coordinates'], frame_w, frame_h) for d in present):
                        zone_keys.append(zone['zone_key'])
                if not zone_keys:
                    return
            # Nur stille Personen: wie das Nachsehen, verlängert in der Alarmzeit nichts
            probe = not moving
            if moving:
                self._light_last_person = now
            if self._light_last_report and now - self._light_last_report < LIGHT_REPORT_INTERVAL:
                return
            if not self.light.get('inside'):
                # Außenkameras schalten nur in der Alarmzeit. Die Antwort gilt 10 Sekunden,
                # sonst fragte eine Person im Alarmbereich tagsüber zweimal je Sekunde die DB.
                if now - self._light_alarm_at > LIGHT_ALARM_CACHE:
                    self._light_alarm = self._light_alarm_active()
                    self._light_alarm_at = now
                if not self._light_alarm:
                    return
            self._light_last_report = now
            event_id = (self.active_events.get('person') or {}).get('event_id', '')
            threading.Thread(
                target=self._light_call, args=(zone_keys, probe, event_id), daemon=True
            ).start()
        except Exception as e:
            print(f"[{self.name}] Lichtautomatik: {e}")

    def _light_small_motion(self, frame):
        """Bewegung unter der Schwelle der Kamera: trotzdem nach Personen suchen, nur fürs Licht.

        Nur Kameras, die einen Raum mit Licht sehen (LIGHT_MOTION_PERCENT). Liefert True,
        wenn gesucht wurde; dann entfällt das Nachsehen ohne Bewegung für dieses Bild.
        """
        if not self.light or not self.light.get('inside'):
            return False
        if self.motion.last_mask is None or self.motion.last_percent < LIGHT_MOTION_PERCENT:
            return False
        try:
            detections = detect_objects(frame, self.cam_min_score)
            frame_h, frame_w = frame.shape[:2]
            self._light_person(detections, frame_w, frame_h, motion_mask=self.motion.last_mask)
        except Exception as e:
            print(f"[{self.name}] Lichtautomatik (kleine Bewegung): {e}")
        return True

    def _light_probe(self, frame):
        """Ohne Bewegung nachsehen, ob noch jemand im Raum ist (stilles Sitzen am Schreibtisch).

        Nur Kameras, die einen Raum mit Licht sehen, nur solange ihr Licht noch brennen
        kann, und höchstens LIGHT_PROBE_MAX_AGE nach der letzten Person mit Bewegung.
        In der Alarmzeit verlängert das Nachsehen nichts (camera_light_claim, p_probe).
        """
        if not self.light or not self.light.get('inside'):
            return
        now = time.monotonic()
        if now - self._light_last_probe < LIGHT_PROBE_INTERVAL:
            return
        hold = int(self.light.get('minutes') or 15) * 60 + LIGHT_PROBE_INTERVAL
        if not self._light_last_report or now - self._light_last_report > hold:
            return
        if not self._light_last_person or now - self._light_last_person > LIGHT_PROBE_MAX_AGE:
            return
        self._light_last_probe = now
        try:
            detections = detect_objects(frame, self.cam_min_score)
            frame_h, frame_w = frame.shape[:2]
            self._light_person(detections, frame_w, frame_h)
        except Exception as e:
            print(f"[{self.name}] Lichtautomatik (Nachsehen): {e}")

    def _light_alarm_active(self):
        """Gilt gerade die Alarmzeit? Bei einer DB-Störung: nein (kein Licht statt Dauerlicht)."""
        conn = self._db()
        if not conn:
            return False
        try:
            with conn.cursor() as cur:
                cur.execute("SELECT camera_alarm_active()")
                row = cur.fetchone()
                return bool(row and row[0])
        except Exception as e:
            print(f"[{self.name}] Alarmzeit nicht lesbar: {e}")
            self._db_conn = None
            return False

    def _light_call(self, zone_keys, probe, event_id):
        """Lichter über das PHP-CLI schalten (dort liegen Geräteprotokoll und Schaltprotokoll)."""
        if not self._light_busy.acquire(blocking=False):
            return   # der vorige Aufruf läuft noch (ein Gerät antwortet nicht)
        try:
            run_camera_light(self.conn_params['database'], [
                f"--camera={self.cam.get('id')}",
                f"--zones={','.join(zone_keys)}",
                f"--event={event_id or ''}",
            ] + (['--probe'] if probe else []))
        finally:
            self._light_busy.release()

    def _flash_feed(self, frame, ts):
        """Bild an die Lichthupen-Messung geben. Eine Störung hier darf Aufnahme
        und Erkennung nie anhalten."""
        if self.flash is None:
            return
        try:
            self._flash_finalize()
            hit = self.flash.feed(frame, ts)
            if hit:
                self._on_headlight_flash(frame, hit)
        except Exception as e:
            nowm = time.monotonic()
            if nowm - self._flash_last_error > 60:
                self._flash_last_error = nowm
                print(f"[{self.cam['cam_key']}] Lichthupen-Messung gestört: {e}")

    def _flash_finalize(self):
        """Lichthupen-Ereignisse beenden, sobald ihr Clip fertig ist.

        Bewegung steuert sie nicht: ein stehendes Auto erzeugt keine, und
        _end_stale_events läuft nur ohne Bewegung.
        """
        ev = self.active_events.get('headlight_flash')
        if not ev:
            return
        recorder = ev.get('recorder')
        if recorder is not None:
            if not recorder.finished:
                return
        elif time.monotonic() - ev['flash_started'] < self.post_record_secs:
            return
        del self.active_events['headlight_flash']
        self._finalize_event(ev, datetime.now())

    def _on_headlight_flash(self, frame, hit):
        """Doppel-Lichthupe gemeldet: Fahrzeug bestätigen, Zonen bestimmen, Ereignis anlegen."""
        import headlight_flash
        cam_name = self.cam['cam_key']
        nowm = time.monotonic()
        if nowm - self._flash_last_event < 10:
            return

        # Fahrzeug JETZT erkennen: ein stehendes Auto löst keine Bewegung und damit
        # keinen YOLO-Lauf aus, alte Boxen gibt es nicht.
        detections = detect_objects(frame, self.cam_min_score)
        vehicle = headlight_flash.pick_vehicle(detections, hit['x'], hit['y'])
        if vehicle is None:
            print(f"[{cam_name}] Lichthupe bei ({hit['x']}, {hit['y']}) ohne Fahrzeug an der Stelle — verworfen")
            return

        frame_h, frame_w = frame.shape[:2]
        matched_zones = [z['zone_key'] for z in self.zones
                         if z.get('coordinates')
                         and detection_in_zone(vehicle['box'], z['coordinates'], frame_w, frame_h)]
        if not matched_zones and any(z.get('coordinates') for z in self.zones):
            print(f"[{cam_name}] Lichthupe, Fahrzeug steht in keiner Zone — verworfen")
            return

        # Ein noch laufendes Lichthupen-Ereignis (lange Nachlaufzeit) zuerst abschließen
        old = self.active_events.pop('headlight_flash', None)
        if old:
            if old.get('recorder') and not old['recorder'].finished:
                old['recorder'].finish()
            self._finalize_event(old, datetime.now())

        self._flash_last_event = nowm
        now = datetime.now()
        event_id = str(uuid.uuid4())[:12]
        snap_frame = frame
        if _is_frame_corrupt(frame):
            clean = [f for f in reversed(self.ring_buffer.get_all()) if not _is_frame_corrupt(f)]
            if clean:
                snap_frame = clean[0]
        snapshot_url = save_snapshot(snap_frame, event_id)

        recorder = None
        if self.record_clips and self.record_size:
            recorder = ClipRecorder(event_id, self.record_size, self.record_fps,
                                    post_record_seconds=self.post_record_secs)
            recorder.write_pre_buffer(self.ring_buffer.get_all())
            # Nachlauf sofort starten; Bewegung verlängert den Clip nicht
            recorder.signal_motion_end()

        ev = {
            'event_id': event_id,
            'camera_id': self.cam.get('id'),
            'camera_name': cam_name,
            'label': 'headlight_flash',
            'zones': matched_zones,
            'score': 1.0,
            'snapshot_url': snapshot_url,
            'clip_url': '',
            'started_at': now,
            'last_seen': now,
            'recorder': recorder,
            'flash': True,
            'flash_started': nowm,
        }
        self.active_events['headlight_flash'] = ev
        zone_txt = ', '.join(matched_zones) if matched_zones else 'ohne Zone'
        print(f"[{cam_name}] Lichthupe erkannt (Zone {zone_txt})")
        self._insert_event(ev)
        self._check_rules(ev)

    def _db(self):
        """Persistente DB-Verbindung — reconnect bei Bedarf."""
        try:
            if self._db_conn is None or self._db_conn.closed:
                self._db_conn = psycopg2.connect(**self.conn_params)
                self._db_conn.autocommit = True
        except Exception as e:
            print(f"[{self.name}] DB-Reconnect Fehler: {e}")
            self._db_conn = None
        return self._db_conn

    def _insert_event(self, ev):
        """Neues Event in die DB schreiben + pg_notify."""
        conn = self._db()
        if not conn:
            return
        try:
            with conn.cursor() as cur:
                cur.execute("""
                    INSERT INTO camera_event
                        (event_id, camera_id, camera_name, label, zones, score,
                         snapshot_url, started_at)
                    VALUES (%s, %s, %s, %s, %s, %s, %s, %s)
                    ON CONFLICT (event_id) DO NOTHING
                """, (
                    ev['event_id'], ev['camera_id'], ev['camera_name'],
                    ev['label'], ev['zones'], ev['score'],
                    ev['snapshot_url'], ev['started_at'],
                ))
                payload = json.dumps({
                    'type': 'camera_event',
                    'event': 'new',
                    'camera': ev['camera_name'],
                    'label': ev['label'],
                    'zones': ev['zones'],
                    'score': ev['score'],
                    'event_id': ev['event_id'],
                })
                cur.execute("SELECT pg_notify('camera_event', %s)", (payload,))
            print(f"[{ev['camera_name']}] Event: {ev['label']} ({ev['score']:.0%})")
        except Exception as e:
            print(f"[{ev['camera_name']}] DB-Insert Fehler: {e}")
            self._db_conn = None

    def _update_event(self, ev):
        """Event in der DB aktualisieren (Score, Zonen)."""
        conn = self._db()
        if not conn:
            return
        try:
            with conn.cursor() as cur:
                cur.execute("""
                    UPDATE camera_event SET
                        score = GREATEST(score, %s),
                        zones = %s
                    WHERE event_id = %s
                """, (ev['score'], ev['zones'], ev['event_id']))
        except Exception as e:
            print(f"[{ev['camera_name']}] DB-Update Fehler: {e}")
            self._db_conn = None

    def _end_stale_events(self):
        """Events beenden die > 10s nicht mehr gesehen wurden."""
        now = datetime.now()
        stale_keys = []
        for key, ev in self.active_events.items():
            recorder = ev.get('recorder')
            if ev.get('flash'):
                continue   # Lichthupen-Ereignisse beendet _flash_finalize selbst

            # Recorder fertig? → Event beenden
            if recorder and recorder.finished:
                stale_keys.append(key)
                self._finalize_event(ev, now)
                continue

            # Kein Recorder oder zu lange nicht gesehen → Event beenden
            if (now - ev['last_seen']).total_seconds() > 10:
                stale_keys.append(key)
                if recorder and not recorder.finished:
                    recorder.finish()
                self._finalize_event(ev, now)

        for key in stale_keys:
            del self.active_events[key]

    def _finalize_event(self, ev, end_time):
        """Event in der DB abschliessen (Endzeit + Clip-URL)."""
        recorder = ev.get('recorder')
        clip_url = recorder.clip_url if recorder else None

        conn = self._db()
        if not conn:
            return
        try:
            with conn.cursor() as cur:
                cur.execute("""
                    UPDATE camera_event SET
                        ended_at = %s,
                        clip_url = CASE WHEN %s IS NOT NULL THEN %s ELSE clip_url END
                    WHERE event_id = %s
                """, (end_time, clip_url, clip_url, ev['event_id']))
        except Exception as e:
            print(f"[{ev['camera_name']}] DB-Finalize Fehler: {e}")
            self._db_conn = None

    def _finish_all_recorders(self):
        """Alle aktiven Recorder beenden (z.B. bei Stream-Abbruch)."""
        now = datetime.now()
        for key, ev in list(self.active_events.items()):
            recorder = ev.get('recorder')
            if recorder and not recorder.finished:
                recorder.finish()
            self._finalize_event(ev, now)
        self.active_events.clear()

    def _check_rules(self, ev):
        """Regeln pruefen und Aktionen ausloesen."""
        now = datetime.now()
        current_time = now.strftime('%H:%M:%S')
        current_dow = now.weekday()  # 0=Mo, ... 6=So
        # Umrechnung auf JS-Konvention: 0=So, 1=Mo, ..., 6=Sa
        js_dow = (current_dow + 1) % 7

        for rule in self.rules:
            # Cooldown pruefen
            rule_id = rule['id']
            cooldown = rule.get('cooldown_seconds', 300)
            last = self.rule_cooldowns.get(rule_id)
            if last and (now - last).total_seconds() < cooldown:
                continue

            # Kamera pruefen
            if rule.get('camera_id') and rule['camera_id'] != ev.get('camera_id'):
                continue

            # Label pruefen
            rule_labels = rule.get('labels', [])
            if rule_labels and ev['label'] not in rule_labels:
                continue
            # Zweite Absicherung: Ein Tor öffnet nur auf die Lichthupe, nie auf ein
            # gewöhnliches Erkennungsereignis (auch nicht bei leeren oder falschen Labels)
            if rule.get('action') == 'switch_device' and ev['label'] != 'headlight_flash':
                continue

            # Zone pruefen
            if rule.get('zone_key'):
                if rule['zone_key'] not in ev.get('zones', []):
                    continue

            # Score pruefen
            if ev['score'] < rule.get('min_score', 0.7):
                continue

            # Schaltregeln und Regeln mit „Arbeitszeit der Firma“ prüft die Datenbank
            # (camera_rule_claim): Arbeitszeit aus der Konfiguration, Feiertage und der
            # Testbetrieb gelten dort sofort, ohne dass der Dienst neu laden muss.
            by_db = rule.get('claim_fn') and (
                rule.get('action') == 'switch_device' or rule.get('business_hours'))
            if by_db:
                status = self._claim_rule_db(rule, ev)
                if status == 'cooldown':
                    self.rule_cooldowns[rule_id] = now
                if status != 'ok':
                    if status != 'cooldown':
                        print(f"[REGEL] '{rule['name']}' gilt jetzt nicht ({status}): {ev['label']} an {ev['camera_name']}")
                    continue
                self.rule_cooldowns[rule_id] = now
            else:
                # Zeitfenster pruefen
                time_from = rule.get('time_from')
                time_to = rule.get('time_to')
                if time_from and time_to:
                    tf = str(time_from)
                    tt = str(time_to)
                    if tf <= tt:
                        if current_time < tf or current_time > tt:
                            continue
                    else:
                        if current_time < tf and current_time > tt:
                            continue

                # Wochentag pruefen
                rule_days = rule.get('days_of_week', [])
                if rule_days and str(js_dow) not in [str(d) for d in rule_days]:
                    continue

                # Regel matched! Wartezeit zusaetzlich in der DB pruefen und zaehlen.
                self.rule_cooldowns[rule_id] = now
                if not self._claim_rule(rule):
                    continue
            print(f"[REGEL] '{rule['name']}' ausgeloest: {ev['label']} an {ev['camera_name']}")

            action = rule.get('action', 'notify')
            self._execute_action(action, rule, ev)

    def _execute_action(self, action, rule, ev):
        """Regelaktion ausfuehren."""
        config = rule.get('action_config', {})
        if isinstance(config, str):
            try:
                config = json.loads(config)
            except:
                config = {}

        zones_str = ', '.join(ev.get('zones', []))
        message = config.get('message', f"Kamera {ev['camera_name']}: {ev['label']} erkannt")
        if zones_str:
            message += f" in Zone {zones_str}"

        if action == 'notify':
            conn = self._db()
            if conn:
                try:
                    payload = json.dumps({
                        'type': 'camera_alert',
                        'rule': rule['name'],
                        'camera': ev['camera_name'],
                        'label': ev['label'],
                        'zones': ev.get('zones', []),
                        'message': message,
                        'snapshot_url': ev.get('snapshot_url', ''),
                    })
                    with conn.cursor() as cur:
                        cur.execute("SELECT pg_notify('camera_event', %s)", (payload,))
                except Exception as e:
                    print(f"[REGEL] Notify-Fehler: {e}")
                    self._db_conn = None

        elif action == 'log':
            print(f"[LOG] {message}")

        elif action in ('whatsapp', 'email', 'switch_device'):
            # Versand im Hintergrund, damit die Bildanalyse nicht wartet
            threading.Thread(
                target=self._send_via_php, args=(rule, message, ev), daemon=True
            ).start()

    def _claim_rule(self, rule):
        """Wartezeit in der DB pruefen, Ausloesung vermerken und zaehlen.

        Ein UPDATE fuer alles: gilt ueber alle Kameras und Neustarts hinweg,
        und zwei gleichzeitige Ereignisse loesen nicht beide aus.
        Rueckgabe False = Wartezeit laeuft noch.
        """
        # Schalten ist nicht umkehrbar (Tor fährt): bei DB-Störung lieber nicht
        # schalten. Alle anderen Aktionen bleiben fail-open (Meldung lieber doppelt).
        fail_open = rule.get('action') != 'switch_device'
        conn = self._db()
        if not conn:
            return fail_open
        try:
            with conn.cursor() as cur:
                cur.execute("""
                    UPDATE camera_rule
                    SET last_triggered_at = NOW(), trigger_count = trigger_count + 1
                    WHERE id = %s
                      AND (last_triggered_at IS NULL
                           OR last_triggered_at + cooldown_seconds * INTERVAL '1 second' <= NOW())
                    RETURNING id
                """, (rule['id'],))
                return cur.fetchone() is not None
        except psycopg2.errors.UndefinedColumn:
            # Spalte trigger_count fehlt noch (Schema-Update laeuft erst bei der
            # naechsten Anmeldung) — Regel trotzdem ausloesen, nur ohne Zaehler.
            return fail_open
        except Exception as e:
            print(f"[REGEL] Zaehler-Fehler: {e}")
            self._db_conn = None
            return fail_open

    def _claim_rule_db(self, rule, ev):
        """Regel in der Datenbank beanspruchen (camera_rule_claim): Wochentag, Uhrzeit oder
        Arbeitszeit, Feiertag, Testbetrieb und Wartezeit in einem Aufruf.

        Rueckgabe 'ok' oder der Grund, warum die Regel jetzt nicht gilt.
        """
        # Schalten ist nicht umkehrbar (Tor fährt): bei DB-Störung lieber nicht schalten.
        # Alle anderen Aktionen bleiben fail-open (Meldung lieber einmal zu viel).
        fail = 'ok' if rule.get('action') != 'switch_device' else 'error'
        conn = self._db()
        if not conn:
            return fail
        try:
            with conn.cursor() as cur:
                cur.execute("SELECT camera_rule_claim(%s, %s)", (rule['id'], ev.get('event_id')))
                row = cur.fetchone()
                return (row[0] if row else None) or fail
        except Exception as e:
            print(f"[REGEL] Pruefung in der Datenbank fehlgeschlagen: {e}")
            self._db_conn = None
            return fail

    def _release_rule(self, rule):
        """Wartezeit einer Regel zurücknehmen (Schalten ist fehlgeschlagen oder wurde verweigert)."""
        self.rule_cooldowns.pop(rule['id'], None)
        conn = self._db()
        if not conn:
            return
        try:
            with conn.cursor() as cur:
                cur.execute("""
                    UPDATE camera_rule
                    SET last_triggered_at = NULL, trigger_count = GREATEST(trigger_count - 1, 0)
                    WHERE id = %s
                """, (rule['id'],))
        except Exception as e:
            print(f"[REGEL] Wartezeit zurücknehmen fehlgeschlagen: {e}")
            self._db_conn = None

    def _send_via_php(self, rule, message, ev):
        """WhatsApp, E-Mail oder Geräteschaltung (switch_device) über das PHP-CLI ausführen.

        Zugangsdaten, 24h-Fenster, Vorlagen und SMTP liegen in den PHP-Modulen.
        """
        import subprocess
        cmd = [
            'php', os.path.join(BACKEND_DIR, 'cli', 'camera-rule-action.php'),
            f"--db={self.conn_params['database']}",
            f"--rule={rule['id']}",
            f"--message={message}",
            f"--event={ev.get('event_id', '')}",
        ]
        try:
            result = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
            out = (result.stdout or result.stderr or '').strip()
            print(f"[REGEL] {out or 'Versand: keine Rueckmeldung'}")
            if result.returncode != 0 and rule.get('action') == 'switch_device':
                # Das Tor hat sich nicht bewegt: die Wartezeit nicht verbrauchen,
                # sonst wird ein zweites Hupen direkt danach verschluckt
                self._release_rule(rule)
        except Exception as e:
            print(f"[REGEL] Versand-Fehler: {e}")


# --- Konfiguration aus DB laden -----------------------------------------------

def load_cameras(conn):
    """Aktive Kameras mit Erkennungs-Einstellungen laden."""
    with conn.cursor(cursor_factory=psycopg2.extras.DictCursor) as cur:
        cur.execute("""
            SELECT id, name, cam_key, stream_url, location, active, sort_order,
                COALESCE(motion_threshold, 1.5)  AS motion_threshold,
                COALESCE(min_score, 0.45)        AS min_score,
                COALESCE(record_clips, true)      AS record_clips,
                COALESCE(analysis_fps, 2)         AS analysis_fps,
                COALESCE(pre_record_secs, 3)      AS pre_record_secs,
                COALESCE(post_record_secs, 5)     AS post_record_secs
            FROM camera WHERE active ORDER BY sort_order, name
        """)
        return [dict(row) for row in cur.fetchall()]


def load_zones(conn, camera_id):
    """Zonen einer Kamera laden (mit Polygon-Koordinaten falls gesetzt)."""
    with conn.cursor(cursor_factory=psycopg2.extras.DictCursor) as cur:
        try:
            # purpose über to_jsonb: die Spalte fehlt, bis das Schema-Update gelaufen ist
            cur.execute(
                "SELECT z.id, z.name, z.zone_key, z.color, z.coordinates, "
                "COALESCE(to_jsonb(z)->>'purpose', 'detect') AS purpose "
                "FROM camera_zone z WHERE z.camera_id = %s ORDER BY z.id",
                (camera_id,)
            )
        except Exception:
            cur.execute("SELECT id, name, zone_key, color FROM camera_zone WHERE camera_id = %s ORDER BY id", (camera_id,))
        zones = []
        for row in cur.fetchall():
            zone = dict(row)
            # coordinates: [[x,y], ...] normalisiert (0.0-1.0) oder None
            coords = zone.get('coordinates')
            if coords and isinstance(coords, str):
                try:
                    import json as _json
                    coords = _json.loads(coords)
                except Exception:
                    coords = None
            zone['coordinates'] = coords if (coords and len(coords) >= 3) else None
            zones.append(zone)
        return zones


def load_rules(conn):
    """Aktive Regeln laden."""
    with conn.cursor(cursor_factory=psycopg2.extras.DictCursor) as cur:
        cur.execute("""
            SELECT r.*, z.zone_key,
                   to_regprocedure('camera_rule_claim(integer,text)') IS NOT NULL AS claim_fn
            FROM camera_rule r
            LEFT JOIN camera_zone z ON z.id = r.zone_id
            WHERE r.active
            ORDER BY r.id
        """)
        rules = []
        for row in cur.fetchall():
            rule = dict(row)
            # Aendert sich bei jeder Ausloesung — darf nicht in die Signatur
            # einfliessen, sonst startet der Worker nach jedem Alarm neu. Aus demselben
            # Grund die feste Reihenfolge (ORDER BY): ein UPDATE verschiebt die Zeile
            # sonst in der Ergebnisliste.
            rule.pop('last_triggered_at', None)
            rule.pop('trigger_count', None)
            # Den Testbetrieb liest camera_rule_claim bei jeder Auslösung frisch; in der
            # Signatur würde jedes Ein- und Ausschalten alle Kameras neu verbinden.
            rule.pop('debug_until', None)
            # PostgreSQL-Arrays zu Python-Listen
            if isinstance(rule.get('labels'), str):
                rule['labels'] = [x.strip('" ') for x in rule['labels'].strip('{}').split(',') if x.strip()]
            if isinstance(rule.get('days_of_week'), str):
                rule['days_of_week'] = [x.strip() for x in rule['days_of_week'].strip('{}').split(',') if x.strip()]
            if isinstance(rule.get('action_config'), str):
                try:
                    rule['action_config'] = json.loads(rule['action_config'])
                except:
                    rule['action_config'] = {}
            rules.append(rule)
        return rules


def load_light(conn):
    """Lichtautomatik des Mandanten laden.

    None = ausgeschaltet oder das Schema-Update steht noch aus. Sonst die Leuchtdauer,
    ob gerade die Alarmzeit nach der Uhr gilt, und die Kameras, die einen Raum mit
    Licht sehen.
    """
    with conn.cursor() as cur:
        cur.execute("""
            SELECT to_regprocedure('camera_light_claim(integer,text[],boolean)') IS NOT NULL
               AND to_regclass('camera_light_camera') IS NOT NULL
        """)
        if not cur.fetchone()[0]:
            return None
        cur.execute("""
            SELECT camera_light_enabled(), camera_light_minutes(),
                   camera_alarm_active() AND camera_alarm_test_until() IS NULL,
                   COALESCE((SELECT array_agg(DISTINCT lc.camera_id ORDER BY lc.camera_id)
                               FROM camera_light_camera lc
                               JOIN camera_device d ON d.id = lc.device_id
                              WHERE d.kind = 'light' AND d.active), '{}')
        """)
        enabled, minutes, alarm, inside = cur.fetchone()
    if not enabled:
        return None
    return {'minutes': int(minutes), 'alarm': bool(alarm), 'inside': list(inside or [])}


def run_camera_light(database, args):
    """backend/cli/camera-light.php aufrufen; seine Meldungen stehen danach im Journal."""
    import subprocess
    cmd = ['php', os.path.join(BACKEND_DIR, 'cli', 'camera-light.php'), f"--db={database}"] + args
    try:
        result = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
        out = (result.stdout or result.stderr or '').strip()
        if out:
            print(f"[LICHT] {out}")
    except Exception as e:
        print(f"[LICHT] Aufruf fehlgeschlagen: {e}")


# Je Mandant: galt beim letzten Durchlauf die Alarmzeit? Beim Wechsel auf „ja" (und beim
# ersten Durchlauf nach dem Start) wird einmal aufgeräumt; ob das für diese Alarmzeit
# schon geschehen ist, weiß die Datenbank (camera_light_sweep_claim).
_light_alarm_seen = {}


def light_sweep(client, light):
    """Zu Beginn der Alarmzeit die Lichter ausschalten lassen, die ohne Zeitschaltung brennen."""
    alarm = bool(light and light['alarm'])
    before = _light_alarm_seen.get(client['id'])
    _light_alarm_seen[client['id']] = alarm
    if alarm and not before:
        threading.Thread(
            target=run_camera_light, args=(client['dbname'], ['--sweep']), daemon=True
        ).start()


# --- Hauptprogramm ------------------------------------------------------------

# Zuletzt gemeldeter Fehler je Mandant — verhindert, dass eine dauerhaft
# fehlende Datenbank das Journal bei jedem Durchlauf zumuellt.
_client_errors = {}


def get_retention_days(company_conn):
    """Aufbewahrungsfrist des Mandanten in Tagen (0 = nie loeschen)."""
    with company_conn.cursor() as cur:
        cur.execute("SELECT value FROM defaults_oserp WHERE key = 'camera_retention_days'")
        row = cur.fetchone()
    if row is None or row[0] is None or str(row[0]).strip() == '':
        return DEFAULT_RETENTION_DAYS
    try:
        return max(0, int(str(row[0]).strip()))
    except ValueError:
        return DEFAULT_RETENTION_DAYS


def _remove_media(event_id):
    """Snapshot und Clip eines Ereignisses loeschen. Gibt Anzahl Dateien zurueck."""
    removed = 0
    name = os.path.basename(str(event_id))
    for directory, ext in ((SNAPSHOT_DIR, '.jpg'), (CLIP_DIR, CLIP_EXT)):
        try:
            os.unlink(os.path.join(directory, name + ext))
            removed += 1
        except FileNotFoundError:
            pass
        except OSError as e:
            print(f"[Aufbewahrung] {name}{ext} nicht loeschbar: {e}")
    return removed


def cleanup_company_media(client):
    """
    Abgelaufene Medien eines Mandanten entfernen.

    Die Ereignisse selbst bleiben als Protokoll erhalten; nur snapshot_url und
    clip_url werden geleert, damit die Oberflaeche keine toten Medien anbietet.
    Gibt die Frist in Tagen zurueck (0 = unbegrenzt), oder None wenn der
    Mandant keine Kamera-Tabellen hat.
    """
    conn = connect_company_db(client)
    try:
        with conn.cursor() as cur:
            cur.execute("SELECT to_regclass('camera_event') IS NOT NULL "
                        "AND to_regclass('defaults_oserp') IS NOT NULL")
            if not cur.fetchone()[0]:
                return None
        conn.commit()

        # Nur Mandanten mit eingeschalteter Videoueberwachung raeumen auf. Das
        # Medienverzeichnis ist mandantenuebergreifend, und die Test-DB ist ein
        # Klon der Produktion mit DENSELBEN Ereignis-IDs: mit eigener (kuerzerer)
        # Frist loeschte sie sonst die Clips, die die Produktion noch behalten will.
        if not is_camera_enabled(conn):
            conn.commit()
            return None
        conn.commit()

        days = get_retention_days(conn)
        conn.commit()
        if days <= 0:
            return 0

        events = files = 0
        while running:
            with conn.cursor() as cur:
                cur.execute("""
                    UPDATE camera_event SET snapshot_url = NULL, clip_url = NULL
                    WHERE id IN (
                        SELECT id FROM camera_event
                        WHERE started_at < NOW() - make_interval(days => %s)
                          AND (snapshot_url IS NOT NULL OR clip_url IS NOT NULL)
                        ORDER BY started_at
                        LIMIT %s
                    )
                    RETURNING event_id
                """, (days, RETENTION_BATCH))
                rows = cur.fetchall()
            conn.commit()
            if not rows:
                break
            events += len(rows)
            for (event_id,) in rows:
                if event_id:
                    files += _remove_media(event_id)

        if events:
            print(f"[{client['name']}] Aufbewahrung {days} Tage: "
                  f"{events} Ereignisse bereinigt, {files} Dateien geloescht.")
        return days
    finally:
        conn.close()


def sweep_orphaned_media(max_days):
    """
    Dateien entfernen, die aelter als die laengste Frist aller Mandanten sind
    und damit zu keinem Ereignis mehr gehoeren (z.B. nach einem DB-Restore
    oder einem abgebrochenen Lauf).
    """
    cutoff = time.time() - max_days * 86400
    removed = 0
    for directory in (SNAPSHOT_DIR, CLIP_DIR):
        if not os.path.isdir(directory):
            continue
        with os.scandir(directory) as it:
            for entry in it:
                if not running:
                    return removed
                try:
                    if entry.is_file(follow_symlinks=False) and entry.stat().st_mtime < cutoff:
                        os.unlink(entry.path)
                        removed += 1
                except OSError:
                    pass
    if removed:
        print(f"[Aufbewahrung] {removed} verwaiste Dateien aelter als {max_days} Tage geloescht.")
    return removed


def run_retention(auth_settings):
    """Ein Aufraeumlauf ueber alle Mandanten."""
    auth_conn = psycopg2.connect(**auth_settings)
    try:
        auth_conn.autocommit = True
        clients = get_company_databases(auth_conn)
    finally:
        auth_conn.close()

    limits = []
    complete = True
    for client in clients:
        if not running:
            return
        try:
            days = cleanup_company_media(client)
        except psycopg2.OperationalError as e:
            # Mandant ohne Datenbank (Altbestand in auth.clients) hat keine Medien.
            # Alles andere (DB gerade nicht erreichbar) laesst die Frist offen.
            if 'does not exist' in str(e):
                continue
            complete = False
            print(f"[{client['name']}] Aufbewahrung uebersprungen: {str(e).strip()}")
            continue
        except Exception as e:
            # Frist dieses Mandanten unbekannt -> seine Dateien nicht anfassen
            complete = False
            print(f"[{client['name']}] Aufbewahrung uebersprungen: {str(e).strip()}")
            continue
        if days is not None:
            limits.append(days)

    # Verwaiste Dateien nur loeschen, wenn jede Frist bekannt und begrenzt ist:
    # das Verzeichnis ist mandantenuebergreifend, die laengste Frist gewinnt.
    if complete and limits and min(limits) > 0:
        sweep_orphaned_media(max(limits))


def retention_loop(auth_settings):
    """Hintergrund-Thread: raeumt alle RETENTION_INTERVAL Sekunden auf."""
    while running:
        try:
            run_retention(auth_settings)
        except Exception as e:
            print(f"[Aufbewahrung] Lauf fehlgeschlagen: {str(e).strip()}")
        for _ in range(RETENTION_INTERVAL):
            if not running:
                return
            time.sleep(1)


def _report_client_error(client_name, message):
    """Fehler nur melden, wenn er sich geaendert hat."""
    if _client_errors.get(client_name) != message:
        _client_errors[client_name] = message
        print(f"[{client_name}] {message}")


def _clear_client_error(client_name):
    if _client_errors.pop(client_name, None) is not None:
        print(f"[{client_name}] Datenbank wieder erreichbar.")


def collect_company_cameras(client):
    """
    Soll-Zustand eines Mandanten ermitteln: welche Kamera-Worker muessten laufen?

    Liefert {worker_key: spec}. Leer, wenn die Videoueberwachung fuer den
    Mandanten aus ist, die DB nicht erreichbar ist oder keine Kamera mit
    Stream-URL aktiv ist. Die Signatur im Spec deckt Kamera-Einstellungen,
    Zonen und Regeln ab — aendert sie sich, wird der Worker neu gestartet.
    """
    try:
        conn = connect_company_db(client)
        conn.autocommit = True
    except Exception as e:
        _report_client_error(client['name'], f"DB-Verbindungsfehler: {str(e).strip()}")
        return {}

    _clear_client_error(client['name'])

    try:
        if not is_camera_enabled(conn):
            return {}

        cameras = load_cameras(conn)
        if not cameras:
            return {}

        rules = load_rules(conn)
        light = load_light(conn)
        light_sweep(client, light)
        conn_params = {
            'host': client['dbhost'] or 'localhost',
            'port': int(client['dbport'] or 5432),
            'database': client['dbname'],
            'user': client['dbuser'],
            'password': client['dbpasswd'],
        }

        specs = {}
        for cam in cameras:
            if not cam.get('stream_url'):
                continue
            zones = load_zones(conn, cam['id'])
            # Beteiligt ist eine Kamera, die einen Raum mit Licht sieht oder einen Alarmbereich hat
            inside = bool(light) and cam['id'] in light['inside']
            cam['light'] = ({'inside': inside, 'minutes': light['minutes']}
                            if light and (inside or any(z.get('purpose') == 'alarm' and z.get('coordinates') for z in zones))
                            else None)
            specs[f"{client['id']}:{cam['cam_key']}"] = {
                'client': client['name'],
                'camera': cam,
                'zones': zones,
                'rules': rules,
                'conn_params': conn_params,
                'signature': json.dumps([cam, zones, rules], sort_keys=True, default=str),
            }
        return specs
    except Exception as e:
        _report_client_error(client['name'], f"Konfiguration nicht lesbar: {str(e).strip()}")
        return {}
    finally:
        conn.close()


def collect_desired_workers(auth_conn):
    """Soll-Zustand ueber alle Mandanten hinweg."""
    desired = {}
    for client in get_company_databases(auth_conn):
        desired.update(collect_company_cameras(client))
    return desired


def supervise(auth_settings):
    """
    Hauptschleife: gleicht alle CONFIG_RELOAD_INTERVAL Sekunden den Soll-Zustand
    aus der Datenbank mit den laufenden Workern ab.

    Dadurch greifen neue Kameras, geaenderte Zonen und Regeln sowie der
    Schalter unter Einstellungen > Funktionen ohne Neustart des Dienstes.
    """
    workers = {}   # worker_key -> {'signature': str, 'worker': CameraWorker}
    auth_conn = None
    idle_reported = False

    while running:
        try:
            if auth_conn is None or auth_conn.closed:
                auth_conn = psycopg2.connect(**auth_settings)
                auth_conn.autocommit = True
            desired = collect_desired_workers(auth_conn)
        except Exception as e:
            print(f"Auth-DB nicht erreichbar: {e} — naechster Versuch in {CONFIG_RELOAD_INTERVAL}s")
            if auth_conn is not None:
                try:
                    auth_conn.close()
                except Exception:
                    pass
                auth_conn = None
            desired = None

        if desired is not None:
            # Worker stoppen: Kamera weg, Konfiguration geaendert oder Thread tot
            for key in list(workers):
                entry = workers[key]
                if not entry['worker'].is_alive():
                    print(f"[{key}] Worker unerwartet beendet — wird neu gestartet.")
                    del workers[key]
                elif key not in desired:
                    print(f"[{key}] Kamera entfernt oder deaktiviert — Worker wird gestoppt.")
                    entry['worker'].stop()
                    del workers[key]
                elif desired[key]['signature'] != entry['signature']:
                    print(f"[{key}] Konfiguration geaendert — Worker wird neu gestartet.")
                    entry['worker'].stop()
                    del workers[key]

            # Worker starten: neue Kameras und Neustarts
            for key, spec in desired.items():
                if key in workers:
                    continue
                worker = CameraWorker(spec['camera'], spec['conn_params'], spec['zones'], spec['rules'])
                worker.start()
                workers[key] = {'signature': spec['signature'], 'worker': worker}
                warm_up_detection()
                print(f"[{spec['client']}] Kamera {spec['camera']['cam_key']} gestartet.")

            if not workers and not idle_reported:
                print(f"Keine aktive Kamera — Pruefung alle {CONFIG_RELOAD_INTERVAL}s")
            idle_reported = not workers

        for _ in range(CONFIG_RELOAD_INTERVAL):
            if not running:
                break
            time.sleep(1)

    for entry in workers.values():
        entry['worker'].stop()
    for entry in workers.values():
        entry['worker'].join(timeout=5)

    if auth_conn is not None and not auth_conn.closed:
        auth_conn.close()


def main():
    global running

    print("=" * 60)
    print("OpensourceERP Kamera-Monitor")
    print("=" * 60)

    # Graceful Shutdown
    def signal_handler(sig, frame):
        global running
        print("\nBeende...")
        running = False

    signal.signal(signal.SIGINT, signal_handler)
    signal.signal(signal.SIGTERM, signal_handler)

    settings = read_settings_ini()
    print(f"Auth-DB: {settings['host']}:{settings['port']}/{settings['dbname']}")
    print(f"Konfiguration wird alle {CONFIG_RELOAD_INTERVAL}s neu eingelesen.\n")

    threading.Thread(target=retention_loop, args=(settings,),
                     name='retention', daemon=True).start()

    supervise(settings)

    print("Alle Worker beendet.")


if __name__ == '__main__':
    main()
