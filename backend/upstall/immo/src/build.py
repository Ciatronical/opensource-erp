#!/usr/bin/python3
# -*- coding: utf-8 -*-
"""
build.py - baut backend/upstall/immo/company_schema.sql aus den Quelldateien in src/.

Aufruf (nur Python 3 und Standardbibliothek, keine Datenbank nötig):
    python3 build.py            baut ../company_schema.sql
    python3 build.py --check    baut in den Speicher; Exit-Code 1, wenn die vorhandene Datei abweicht
    python3 build.py --stats    Zahl Tabellen/Indizes/Kommentare/Funktionen/Seed-Zeilen
    python3 build.py --lint     prüft Parser-Fallen und Konventionen (Exit-Code 1 bei Befund)
    python3 build.py --out DATEI             schreibt in eine andere Datei (zum Vergleichen)
    python3 build.py --plain                 ohne DO-Bündel, jede Anweisung einzeln (Vergleichszwecke)
    python3 build.py --sync-keys             schreibt "import_order" in 50-seed/_keys.json neu
    python3 build.py --region-pack DE-BB     gibt das Regionspaket aus 50-seed-optional/region_pack_DE-BB als SQL aus (psql -f)

Die Ausgabe ist deterministisch: gleiche Eingabe = byte-gleiche Datei, keine Zeitstempel.
Aufbau der Ausgabe (die Reihenfolge ist für den Upstall-Parser maßgeblich):
    Kopf, Teil 1 CREATE TABLE, Teil 2 CREATE INDEX, Teil 3 COMMENT ON (gebündelt),
    Teil 4 Funktionen/Trigger/Sichten, Teil 5 Stammdaten (aus 50-seed), Teil 6 Nachlauf.
"""
import argparse
import csv
import glob
import json
import os
import re
import sys

SRC = os.path.dirname(os.path.abspath(__file__))
OUT_DEFAULT = os.path.join(os.path.dirname(SRC), 'company_schema.sql')
BAR = '-- ' + '=' * 76

# Anweisungen je Kommentar-DO-Block (zu große Blöcke parst plpgsql unnötig langsam)
COMMENT_CHUNK = 600
COMMENT_TAG = '$immo_comments$'
# Indizes und Seeds: ebenfalls in DO-Blöcken (spart je Anweisung einen Roundtrip und beim Folgelauf die
# Existenzprüfung je Index durch den Parser; CREATE INDEX IF NOT EXISTS prüft in der Datenbank selbst)
INDEX_CHUNK = 300
INDEX_TAG = '$immo_indexes$'
SEED_CHUNK = 25
SEED_TAG = '$immo_seed$'

IBAN_PLATZHALTER = 'DE00 0000 0000 0000 0000 00'
IBAN_RE = re.compile(r'\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){2,7}(?: ?[A-Z0-9]{1,4})?\b')
FORBIDDEN_COL = ('CHECK', 'UNIQUE', 'CONSTRAINT', 'PRIMARY', 'FOREIGN')


def rd(path):
    with open(path, encoding='utf8', newline='') as fh:
        return fh.read()


def files(sub, ext='.sql'):
    return sorted(glob.glob(os.path.join(SRC, sub, '*' + ext)))


# Seed-Fragmente: neben <tabelle>.csv dürfen Pakete <tabelle>.<paket>.csv beisteuern (Paket = p1, p2, ...; Tabellennamen
# enthalten nie einen Punkt). Die Fragmente werden in Namensreihenfolge an die Hauptdatei gehängt.
FRAGMENT_RE = re.compile(r'^(?P<table>[a-z0-9_]+)\.(?P<pkg>[a-z0-9_]+)\.csv$')


def seed_sources(csv_dir='50-seed'):
    """Tabelle -> Liste der CSV-Dateien (Hauptdatei zuerst, dann Fragmente in Namensreihenfolge)"""
    out = {}
    for f in files(csv_dir, '.csv'):
        base = os.path.basename(f)
        m = FRAGMENT_RE.match(base)
        if m:
            out.setdefault(m.group('table'), []).append(f)
        else:
            out.setdefault(base[:-4], []).insert(0, f)
    return out


def read_seed_rows(paths):
    """Kopfzeile (Vereinigung der Spalten in Reihenfolge des ersten Auftretens) und Zeilen als Listen von Dicts.
    Fragmente dürfen eine Teilmenge der Spalten der Hauptdatei führen; fehlende Zellen sind leer (= NULL bzw. DEFAULT)."""
    header, rows, origin = [], [], []
    for p in paths:
        with open(p, encoding='utf8', newline='') as fh:
            rdr = csv.reader(fh)
            h = next(rdr, None)
            if h is None:
                continue
            for c in h:
                if c not in header:
                    header.append(c)
            for r in rdr:
                rows.append(dict(zip(h, r)) if len(r) == len(h) else {'__bad__': r})
                origin.append((p, len(h)))
    return header, rows, origin


# ---------------------------------------------------------------------------
# SQL-Hilfen (bilden den PHP-Parser aus backend/api/update/update.php nach)
# ---------------------------------------------------------------------------
def strip_comments_php(sql):
    """wie parseCreateTableStatements/parseOtherSqlStatements: erst -- dann /* */ entfernen"""
    sql = re.sub(r'--[^\n]*', '', sql)
    return re.sub(r'/\*.*?\*/', '', sql, flags=re.S)


def split_statements_php(sql):
    """Port von splitSqlStatements(): an ';' trennen, ausser in '...' und $tag$...$tag$"""
    out, cur = [], []
    in_dq, tag, in_sq = False, '', False
    n, i = len(sql), 0
    while i < n:
        c = sql[i]
        if not in_dq and c == "'":
            if in_sq and i + 1 < n and sql[i + 1] == "'":
                cur.append("''")
                i += 2
                continue
            in_sq = not in_sq
            cur.append(c)
            i += 1
            continue
        if in_sq:
            cur.append(c)
            i += 1
            continue
        if c == '$' and not in_dq:
            e = sql.find('$', i + 1)
            if e != -1:
                pot = sql[i:e + 1]
                if re.fullmatch(r'\$[a-zA-Z0-9_]*\$', pot):
                    in_dq, tag = True, pot
                    cur.append(pot)
                    i = e + 1
                    continue
        elif in_dq and c == '$' and sql.startswith(tag, i):
            cur.append(tag)
            i += len(tag)
            in_dq, tag = False, ''
            continue
        if c == ';' and not in_dq:
            cur.append(c)
            out.append(''.join(cur).strip())
            cur = []
        else:
            cur.append(c)
        i += 1
    if ''.join(cur).strip():
        out.append(''.join(cur).strip())
    return out


def _skip_literal(sql, i):
    """Index hinter dem '...'-Literal, das bei sql[i] beginnt"""
    n = len(sql)
    j = i + 1
    while j < n:
        if sql[j] == "'":
            if j + 1 < n and sql[j + 1] == "'":
                j += 2
                continue
            return j + 1
        j += 1
    return n


def literals(sql):
    """alle '...'-Literale als (Offset, Inhalt); Kommentare ausserhalb von Literalen werden übersprungen"""
    lits, i, n = [], 0, len(sql)
    while i < n:
        c = sql[i]
        if c == '-' and sql.startswith('--', i):
            j = sql.find('\n', i)
            i = n if j == -1 else j
        elif c == '/' and sql.startswith('/*', i):
            j = sql.find('*/', i + 2)
            i = n if j == -1 else j + 2
        elif c == "'":
            j = _skip_literal(sql, i)
            lits.append((i, sql[i + 1:j - 1]))
            i = j
        else:
            i += 1
    return lits


def code_without_literals(sql):
    """SQL ohne Kommentare und ohne Inhalt der '...'-Literale (Suche nach Schlüsselwörtern/Operatoren)"""
    out, i, n = [], 0, len(sql)
    while i < n:
        c = sql[i]
        if c == '-' and sql.startswith('--', i):
            j = sql.find('\n', i)
            i = n if j == -1 else j
        elif c == '/' and sql.startswith('/*', i):
            j = sql.find('*/', i + 2)
            i = n if j == -1 else j + 2
        elif c == "'":
            out.append("''")
            i = _skip_literal(sql, i)
        else:
            out.append(c)
            i += 1
    return ''.join(out)


TABLE_RE = re.compile(r'^CREATE TABLE IF NOT EXISTS (\w+) \(.*?^\);$', re.M | re.S)


def split_columns(body):
    """Spaltendefinitionen eines Tabellenkörpers (Komma ausserhalb von Klammern und Literalen)"""
    parts, depth, cur, inq = [], 0, [], False
    for ch in body:
        if ch == "'":
            inq = not inq
        if not inq:
            if ch == '(':
                depth += 1
            elif ch == ')':
                depth -= 1
            elif ch == ',' and depth == 0:
                parts.append(''.join(cur).strip())
                cur = []
                continue
        cur.append(ch)
    if ''.join(cur).strip():
        parts.append(''.join(cur).strip())
    return parts


def table_columns(block):
    inner = block[block.index('(') + 1:block.rindex(')')]
    cols = []
    for p in split_columns(inner):
        m = re.match(r'(\w+)\s', p)
        if m and m.group(1).upper() not in FORBIDDEN_COL:
            cols.append(m.group(1))
    return cols


# ---------------------------------------------------------------------------
# Quellen lesen
# ---------------------------------------------------------------------------
class Quellen:
    def __init__(self):
        self.header = rd(os.path.join(SRC, '00-header.sql'))
        self.table_files = []     # (Dateiname, Text)
        self.tables = []          # (Name, Block) in Reihenfolge
        for f in files('10-tables'):
            txt = rd(f)
            self.table_files.append((os.path.basename(f), txt))
            for m in TABLE_RE.finditer(txt):
                self.tables.append((m.group(1), m.group(0)))
        self.index_files = [(os.path.basename(f), rd(f)) for f in files('20-indexes')]
        self.comment_files = [(os.path.basename(f), rd(f)) for f in files('30-comments')]
        self.function_files = [(os.path.basename(f), rd(f)) for f in files('40-functions')]
        self.post = rd(os.path.join(SRC, '60-post.sql'))
        kp = os.path.join(SRC, '50-seed', '_keys.json')
        self.keys = json.loads(rd(kp)) if os.path.exists(kp) else {'tables': {}}

    def index_statements(self):
        return [l for _, txt in self.index_files for l in txt.split('\n') if l.strip() and not l.startswith('--')]

    def comment_groups(self):
        """je Datei die COMMENT ON-Zeilen"""
        return [(n, [l for l in txt.split('\n') if l.strip() and not l.startswith('--')]) for n, txt in self.comment_files]


# ---------------------------------------------------------------------------
# Stammdaten (Teil 5)
# ---------------------------------------------------------------------------
def seed_literal(v, info, col):
    t = info['type']
    if v is None or v == '':
        if info['notnull']:
            return 'DEFAULT' if info['default'] else ("''" if t in ('text', 'character varying') else 'NULL')
        return 'NULL'
    if t in ('integer', 'bigint', 'smallint'):
        if not re.fullmatch(r'-?\d+', v):
            raise SystemExit('%s: keine Ganzzahl: %r' % (col, v))
        return v
    if t == 'numeric':
        if not re.fullmatch(r'-?\d+(\.\d+)?', v):
            raise SystemExit('%s: keine Zahl: %r' % (col, v))
        return v
    if t == 'boolean':
        if v.lower() not in ('true', 'false'):
            raise SystemExit('%s: kein Boolean: %r' % (col, v))
        return v.lower()
    s = v.replace("'", "''")
    # Parser-Fallen: -- und /* in Literalen durch Verkettung trennen
    s = s.replace('--', "-'||'-").replace('/*', "/'||'*")
    while '--' in s:
        s = s.replace('--', "-'||'-")
    return "'" + s + "'"


def seed_sql(q, table_order, csv_dir='50-seed'):
    """je Tabelle ein INSERT (Reihenfolge = CREATE TABLE-Reihenfolge); liefert ([(Tabelle, Zeilen, SQL)], Zeilen, Tabellen)"""
    out = []
    total = 0
    n_tables = 0
    keys = q.keys.get('tables', {})
    csvs = seed_sources(csv_dir)
    for t in table_order:
        if t not in csvs:
            continue
        kd = keys[t]
        header, rows, _ = read_seed_rows(csvs[t])
        rows = [r for r in rows if '__bad__' not in r]
        lk = kd.get('lookup')
        fields = [lk['column'] if (lk and h == lk['csv_column']) else h for h in header]
        ci = kd['columns']
        eg = kd.get('empty_text_if_all_null')
        vals = []
        for r in rows:
            cells = []
            empty = bool(eg) and not any(r.get(k) for k in eg['columns'])
            for h, k in zip(header, fields):
                v = r.get(h)
                if lk and h == lk['csv_column']:
                    cells.append('(SELECT x.id FROM %s x WHERE x.%s = %s ORDER BY x.valid_from DESC LIMIT 1)' % (
                        lk['table'], lk['by'], seed_literal(v, {'type': 'text', 'notnull': True, 'default': False}, k)))
                    continue
                if eg and empty and k == eg['set']:
                    cells.append("''")
                    continue
                if kd['mode'] == 'insert_where_not_exists':
                    x = seed_literal(v, dict(ci[k], notnull=False), t + '.' + k)
                    ty = {'timestamp with time zone': 'timestamptz', 'character varying': 'text'}.get(ci[k]['type'], ci[k]['type'])
                    cells.append('CAST(%s AS %s)' % (x, ty))
                else:
                    cells.append(seed_literal(v, ci[k], t + '.' + k))
            vals.append('    (' + ', '.join(cells) + ')')
        total += len(vals)
        n_tables += 1
        mode, key = kd['mode'], kd['key']
        if mode == 'insert_where_not_exists':
            cond = ' AND '.join('x.%s IS NOT DISTINCT FROM v.%s' % (k, k) for k in key)
            sql = ('INSERT INTO %s (%s)\nSELECT v.* FROM (VALUES\n' % (t, ', '.join(fields))
                   + ',\n'.join(vals)
                   + '\n) AS v(%s)\nWHERE NOT EXISTS (SELECT 1 FROM %s x WHERE %s);\n' % (', '.join(fields), t, cond))
        else:
            tgt = '(' + ', '.join(key) + ')' + (' WHERE ' + kd['where'] if kd.get('where') else '')
            if mode == 'update_if_system_revision':
                setcols = [k for k in fields if k not in key and k != 'is_system']
                sql = ('INSERT INTO %s AS t (%s) VALUES\n' % (t, ', '.join(fields)) + ',\n'.join(vals)
                       + '\nON CONFLICT %s DO UPDATE SET ' % tgt + ', '.join('%s = EXCLUDED.%s' % (k, k) for k in setcols)
                       + '\nWHERE t.is_system AND COALESCE(t.seed_revision, 0) < EXCLUDED.seed_revision;\n')
            else:
                sql = ('INSERT INTO %s (%s) VALUES\n' % (t, ', '.join(fields)) + ',\n'.join(vals)
                       + '\nON CONFLICT %s DO NOTHING;\n' % tgt)
        out.append((t, len(vals), sql))
    return out, total, n_tables


SEED_HEAD = """-- Quelle: 50-seed/*.csv und 50-seed/_keys.json (build.py erzeugt die INSERT-Anweisungen).
-- Idempotent: läuft bei jedem Update. Kataloge: ON CONFLICT DO NOTHING (neue Zeilen kommen an,
-- Änderungen des Mandanten bleiben). Rechtsdaten und Vorlagen mit seed_revision: Systemzeilen
-- werden nur aktualisiert, wenn die Version im Seed höher ist; Mandantenzeilen nie.
-- Es gibt bewusst keine company_data/*.csv (Import nur in leere Tabellen, würde doppeln).
"""


# ---------------------------------------------------------------------------
# Zusammenbau
# ---------------------------------------------------------------------------
def do_blocks(stmts, tag, chunk):
    """Anweisungen in DO-Blöcke mit eigenem Dollar-Tag bündeln (jede Anweisung endet mit ';')"""
    out = []
    for i in range(0, len(stmts), chunk):
        out.append('DO %s\nBEGIN\n%s\nEND\n%s;\n' % (tag, '\n'.join(stmts[i:i + chunk]), tag))
    return ''.join(out)


def bundle_comments(groups, plain):
    out = []
    for name, lines in groups:
        if not lines:
            continue
        out.append('\n-- %s (%d Anweisungen)\n' % (name, len(lines)))
        out.append('\n'.join(lines) + '\n' if plain else do_blocks(lines, COMMENT_TAG, COMMENT_CHUNK))
    return ''.join(out)


def bundle_indexes(files_, plain):
    out = []
    for name, txt in files_:
        lines = [l for l in txt.split('\n') if l.strip() and not l.startswith('--')]
        out.append('\n-- Indizes %s (%d Anweisungen)\n' % (name[:-4], len(lines)))
        out.append('\n'.join(lines) + '\n' if plain else do_blocks(lines, INDEX_TAG, INDEX_CHUNK))
    return ''.join(out)


def bundle_seeds(seeds, plain):
    if plain:
        return ''.join('\n-- %s (%d Zeilen)\n%s' % x for x in seeds)
    out = []
    for i in range(0, len(seeds), SEED_CHUNK):
        part = seeds[i:i + SEED_CHUNK]
        out.append('\n-- %s\n' % ', '.join('%s (%d)' % (t, n) for t, n, _ in part))
        out.append('DO %s\nBEGIN\n%s\nEND\n%s;\n' % (SEED_TAG, '\n'.join(sql.rstrip('\n') for _, _, sql in part), SEED_TAG))
    return ''.join(out)


def build(plain=False):
    q = Quellen()
    idx = q.index_statements()
    seed_text, seed_rows, seed_tables = seed_sql(q, [t for t, _ in q.tables])
    head = q.header.replace('@N@', str(len(q.tables))).replace('@I@', str(len(idx)))
    parts = [head.rstrip('\n') + '\n']
    parts.append('\n%s\n-- TEIL 1: TABELLEN (Eltern vor Kindern, Reihenfolge der Dateien in 10-tables)\n%s\n' % (BAR, BAR))
    for _, txt in q.table_files:
        parts.append('\n' + txt.rstrip('\n') + '\n')
    parts.append('\n%s\n-- TEIL 2: INDIZES (in DO-Blöcken gebündelt)\n%s\n' % (BAR, BAR))
    parts.append(bundle_indexes(q.index_files, plain))
    parts.append('\n%s\n-- TEIL 3: KOMMENTARE (in DO-Blöcke gebündelt: weniger Roundtrips beim Update)\n%s\n' % (BAR, BAR))
    parts.append(bundle_comments(q.comment_groups(), plain))
    parts.append('\n%s\n-- TEIL 4: FUNKTIONEN, TRIGGER, SICHTEN (Dateien in 40-functions)\n%s\n' % (BAR, BAR))
    for name, txt in q.function_files:
        parts.append('\n-- Quelle: 40-functions/%s\n' % name + txt.rstrip('\n') + '\n')
    parts.append('\n%s\n-- TEIL 5: STAMMDATEN (Kataloge und Rechtsdaten, in DO-Blöcken gebündelt)\n%s\n' % (BAR, BAR))
    parts.append(SEED_HEAD)
    parts.append(bundle_seeds(seed_text, plain))
    parts.append('\n' + q.post.rstrip('\n') + '\n')
    info = {'tables': len(q.tables), 'indexes': len(idx), 'seed_rows': seed_rows, 'seed_tables': seed_tables}
    return ''.join(parts), q, info


# ---------------------------------------------------------------------------
# --stats
# ---------------------------------------------------------------------------
def stats(text, q, info):
    cg = q.comment_groups()
    n_t = sum(1 for _, l in cg for x in l if x.startswith('COMMENT ON TABLE'))
    n_c = sum(1 for _, l in cg for x in l if x.startswith('COMMENT ON COLUMN'))
    core = ''.join(t for _, t in q.function_files)
    print('Tabellen:      %d' % info['tables'])
    print('Indizes:       %d' % info['indexes'])
    print('Kommentare:    %d (Tabellen %d, Spalten %d)' % (n_t + n_c, n_t, n_c))
    print('Funktionen:    %d (Sichten %d, Trigger-Anweisungen %d)' % (
        len(re.findall(r'^CREATE OR REPLACE FUNCTION ', core, re.M)),
        len(re.findall(r'^CREATE VIEW ', core, re.M)),
        len(re.findall(r'^\s*CREATE (?:CONSTRAINT )?TRIGGER ', core, re.M))))
    print('Seed-Tabellen: %d' % info['seed_tables'])
    print('Seed-Zeilen:   %d' % info['seed_rows'])
    print('Ausgabe:       %d Bytes, %d Zeilen' % (len(text.encode('utf8')), text.count('\n')))


# ---------------------------------------------------------------------------
# --lint
# ---------------------------------------------------------------------------
def lint(text, q, info):
    errs = []
    err = errs.append
    names = [t for t, _ in q.tables]
    if len(set(names)) != len(names):
        err('Tabelle doppelt definiert: %s' % sorted({n for n in names if names.count(n) > 1}))
    pos = {t: i for i, t in enumerate(names)}

    # was der Parser aus der Gesamtdatei als Tabellen liest (erstes ");" beendet die Tabelle)
    stripped = strip_comments_php(text)
    php_tables = re.findall(r'CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?(\w+)\s*\((.*?)\);', stripped, re.I | re.S)
    if [n for n, _ in php_tables] != names:
        err('Parser findet andere Tabellen als die Quelle (";)" im Tabellenkörper?): Parser %d, Quelle %d' % (len(php_tables), len(names)))
    src = dict(q.tables)
    for n, body in php_tables:
        blk = src.get(n)
        if blk is not None and strip_comments_php('(' + body + ');') != strip_comments_php(blk[blk.index('('):]):
            err('%s: Parser schneidet den Tabellenkörper anders als die Quelle' % n)

    for t, blk in q.tables:
        inner = blk[blk.index('(') + 1:blk.rindex(')')]
        if ');' in inner:
            err('%s: ");" im Tabellenkörper' % t)
        for p in split_columns(inner):
            m = re.match(r'(\w+)\s', p)
            if m and m.group(1).upper() not in FORBIDDEN_COL and re.match(r'(?i)(check|unique|constraint|primary|foreign)', m.group(1)):
                err('%s: Spaltenname beginnt mit verbotenem Wort: %s' % (t, m.group(1)))
        flat = code_without_literals(inner)
        for cm in re.finditer(r'(?i)CHECK\s*\(', flat):
            depth, end = 0, None
            for i, ch in enumerate(flat[cm.end() - 1:], start=cm.end() - 1):
                if ch == '(':
                    depth += 1
                elif ch == ')':
                    depth -= 1
                    if depth == 0:
                        end = i
                        break
            body = flat[cm.end():end]
            if re.search(r'(?i)\bIN\s*\(', body) and re.search(r"(?i)\bIN\s*\(\s*''", body):
                err('%s: CHECK mit IN-Liste von Texten (Wertemengen gehören in Katalogtabellen): CHECK (%s)' % (t, body[:70]))
        for ref in re.findall(r'REFERENCES\s+(\w+)', inner):
            if ref != t and ref in pos and pos[ref] > pos[t]:
                err('%s: Fremdschlüssel auf später definierte Tabelle %s' % (t, ref))

    allcode = code_without_literals(text)
    if re.search(r'(?im)^\s*ALTER\s+TABLE\b', allcode):
        err('ALTER TABLE in der Datei (verboten, der Parser ergänzt Spalten selbst)')
    if re.search(r'(?i)INSERT\s+INTO\s+defaults_oserp', allcode):
        err('INSERT INTO defaults_oserp (verboten)')
    for name, txt in q.function_files + [('60-post.sql', q.post)]:
        c = code_without_literals(txt)
        for m in re.finditer(r'\?', c):
            err('%s: "?" ausserhalb von Literalen (PDO-Platzhalter), Zeile %d' % (name, c[:m.start()].count('\n') + 1))
    for off, lit in literals(text):
        if '--' in lit or '/*' in lit:
            err('"--" oder "/*" in einem Literal (Zeile %d): %s' % (text[:off].count('\n') + 1, lit[:60]))
            break

    # Kommentare
    cols_of = {t: table_columns(b) for t, b in q.tables}
    tcomm, ccomm = set(), []
    for name, lines in q.comment_groups():
        for l in lines:
            if not (l.startswith('COMMENT ON ') and l.rstrip().endswith(';')):
                err('30-comments/%s: keine einzelne COMMENT ON-Zeile: %s' % (name, l[:60]))
                continue
            if COMMENT_TAG in l:
                err('30-comments/%s: Bündel-Tag im Text: %s' % (name, l[:60]))
            m = re.match(r"COMMENT ON TABLE (\w+) IS '", l)
            if m:
                tcomm.add(m.group(1))
                continue
            m = re.match(r"COMMENT ON COLUMN (\w+)\.(\w+) IS '", l)
            if m:
                ccomm.append((m.group(1), m.group(2)))
            else:
                err('30-comments/%s: unbekannte Anweisung: %s' % (name, l[:60]))
    for t in names:
        if t not in tcomm:
            err('%s: kein COMMENT ON TABLE' % t)
    for t in sorted(tcomm - set(names)):
        err('COMMENT ON TABLE für unbekannte Tabelle %s' % t)
    for t, c in ccomm:
        if t not in cols_of:
            err('COMMENT ON COLUMN für unbekannte Tabelle %s.%s' % (t, c))
        elif c not in cols_of[t]:
            err('COMMENT ON COLUMN %s.%s: Spalte existiert nicht' % (t, c))

    # Indizes
    inames = []
    for l in q.index_statements():
        m = re.match(r'CREATE (?:UNIQUE )?INDEX IF NOT EXISTS (\w+) ON (\w+) ', l)
        if not m or not l.rstrip().endswith(';'):
            err('20-indexes: unerwartete Zeile: %s' % l[:80])
            continue
        inames.append(m.group(1))
        if m.group(2) not in pos:
            err('20-indexes: Tabelle %s unbekannt (%s)' % (m.group(2), m.group(1)))
    for l in q.index_statements():
        if INDEX_TAG in l:
            err('20-indexes: Bündel-Tag im Text: %s' % l[:60])
    if len(set(inames)) != len(inames):
        err('Indexname doppelt: %s' % sorted({n for n in inames if inames.count(n) > 1})[:5])

    # Seeds
    for t, n, sql in seed_sql(q, names)[0]:
        if SEED_TAG in sql:
            err('50-seed/%s.csv: Bündel-Tag im Text' % t)
    keys = q.keys.get('tables', {})
    csvs = seed_sources()
    for t, paths in csvs.items():
        if t not in pos:
            err('50-seed/%s.csv: keine Tabelle %s' % (t, t))
            continue
        if t not in keys:
            err('50-seed/%s.csv: kein Eintrag in _keys.json' % t)
            continue
        kd = keys[t]
        lk = kd.get('lookup')
        seen = {}
        main_header = None
        for f in paths:
            label = os.path.basename(f)
            is_fragment = bool(FRAGMENT_RE.match(label))
            with open(f, encoding='utf8', newline='') as fh:
                rdr = csv.reader(fh)
                header = next(rdr, None)
                if header is None:
                    err('50-seed/%s: leere Datei' % label)
                    continue
                if not is_fragment:
                    main_header = header
                elif main_header is not None and not set(header) <= set(main_header):
                    err('50-seed/%s: Spalten %s stehen nicht in der Hauptdatei %s.csv' % (label, sorted(set(header) - set(main_header)), t))
                real = [lk['column'] if (lk and h == lk['csv_column']) else h for h in header]
                for h, r_ in zip(header, real):
                    if r_ not in cols_of[t]:
                        err('50-seed/%s: Spalte %s fehlt in der Tabelle' % (label, h))
                    if r_ not in kd['columns'] and not (lk and r_ == lk['column']):
                        err('50-seed/%s: Spalte %s ohne Typangabe in _keys.json' % (label, r_))
                for k in kd['key']:
                    if k not in real:
                        err('50-seed/%s: Schlüsselspalte %s steht nicht in der CSV' % (label, k))
                if kd['mode'] not in ('do_nothing', 'update_if_system_revision', 'insert_where_not_exists'):
                    err('_keys.json %s: unbekannter Modus %s' % (t, kd['mode']))
                for i, r in enumerate(rdr, start=2):
                    if len(r) != len(header):
                        err('50-seed/%s Zeile %d: %d statt %d Zellen' % (label, i, len(r), len(header)))
                        continue
                    if all(k in real for k in kd['key']):
                        kv = tuple(r[real.index(k)] for k in kd['key'])
                        if kv in seen:
                            err('50-seed/%s Zeile %d: Schlüssel %s doppelt (auch in %s Zeile %d)' % (label, i, kv, seen[kv][0], seen[kv][1]))
                        else:
                            seen[kv] = (label, i)
    for t in keys:
        if t not in csvs:
            err('_keys.json: Eintrag %s ohne CSV' % t)
    order = [t for t in names if t in csvs]
    if q.keys.get('import_order') != order:
        err('_keys.json import_order weicht von der Tabellenreihenfolge ab (python3 build.py --sync-keys)')

    # IBAN-ähnliche Zeichenfolgen in allen Quellen (ausser dem Platzhalter)
    paths = glob.glob(os.path.join(SRC, '*.sql')) + glob.glob(os.path.join(SRC, '*.md'))
    for sub in ('10-tables', '20-indexes', '30-comments', '40-functions', '50-seed', 'tools'):
        paths += glob.glob(os.path.join(SRC, sub, '*'))
    paths += glob.glob(os.path.join(SRC, '50-seed-optional', '*', '*.csv'))
    paths += glob.glob(os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(SRC))), 'tests', 'immo', 'sql', '*.sql'))
    for path in sorted(paths):
        if not os.path.isfile(path):
            continue
        t = rd(path).replace(IBAN_PLATZHALTER, '')
        for m in IBAN_RE.finditer(t):
            digits = sum(ch.isdigit() for ch in m.group(0))
            if digits >= 8 and len(m.group(0).replace(' ', '')) >= 15:
                err('%s: IBAN-ähnliche Zeichenfolge %s' % (os.path.relpath(path, SRC), m.group(0)))
                break
    return errs


# ---------------------------------------------------------------------------
def sync_keys():
    q = Quellen()
    csvs = set(seed_sources())
    q.keys['import_order'] = [t for t, _ in q.tables if t in csvs]
    kp = os.path.join(SRC, '50-seed', '_keys.json')
    with open(kp, 'w', encoding='utf8', newline='\n') as fh:
        json.dump(q.keys, fh, ensure_ascii=False, indent=1)
        fh.write('\n')
    print('import_order: %d Tabellen' % len(q.keys['import_order']))


def main():
    ap = argparse.ArgumentParser(description='Baut ../company_schema.sql aus den Quelldateien (siehe README.md)')
    ap.add_argument('--check', action='store_true', help='nur prüfen, ob company_schema.sql aktuell ist (Exit 1 bei Abweichung)')
    ap.add_argument('--stats', action='store_true')
    ap.add_argument('--lint', action='store_true')
    ap.add_argument('--sync-keys', action='store_true')
    ap.add_argument('--region-pack', metavar='CODE', help='Regionspaket (z. B. DE-BB) als SQL auf der Standardausgabe')
    ap.add_argument('--out')
    ap.add_argument('--plain', action='store_true', help='keine DO-Bündel: jede Anweisung einzeln (nur für Vergleiche)')
    a = ap.parse_args()
    if a.sync_keys:
        sync_keys()
        return 0
    if a.region_pack:
        q = Quellen()
        sub = os.path.join('50-seed-optional', 'region_pack_' + a.region_pack)
        if not os.path.isdir(os.path.join(SRC, sub)):
            raise SystemExit('Regionspaket %s nicht gefunden (%s)' % (a.region_pack, sub))
        out, rows, n = seed_sql(q, [t for t, _ in q.tables], sub)
        sys.stdout.write('-- Regionspaket %s: %d Zeilen in %d Tabellen (erzeugt von build.py --region-pack)\nBEGIN;\n%s\nCOMMIT;\n' % (
            a.region_pack, rows, n, ''.join('\n-- %s (%d Zeilen)\n%s' % x for x in out)))
        return 0
    text, q, info = build(a.plain)
    if a.stats:
        stats(text, q, info)
        return 0
    if a.lint:
        errs = lint(text, q, info)
        for e in errs:
            print('LINT', e)
        print('lint: %d Befund(e)' % len(errs))
        return 1 if errs else 0
    target = a.out or OUT_DEFAULT
    if a.check:
        if not os.path.exists(target) or rd(target) != text:
            print('company_schema.sql weicht von der Quelle ab - python3 src/build.py ausführen')
            return 1
        print('company_schema.sql ist aktuell')
        return 0
    with open(target, 'w', encoding='utf8', newline='\n') as fh:
        fh.write(text)
    print('%s geschrieben (%d Tabellen, %d Indizes, %d Seed-Zeilen)' % (target, info['tables'], info['indexes'], info['seed_rows']))
    return 0


if __name__ == '__main__':
    sys.exit(main())
