#!/usr/bin/env python3
"""Erzeugt api-functions.json (maschinenlesbare Liste aller API-Funktionen) aus der Testdatenbank.

Aufruf: python3 tools/gen_api_functions.py [datenbank] [ausgabe]
Quelle: api_functions_immo (Freigabeliste), pg_proc (Quelltext, Kommentar, Parameter). Die Nutzlastfelder werden aus dem Quelltext der Funktion und
der von ihr aufgerufenen Fachfunktion gelesen (immo_pj_*-Zugriffe, ->>-Zugriffe, Parameterliste); "pflicht" ist eine Näherung aus den Meldungen
der Parameterprüfung. Die Datenbank muss mit oserp_immo_ beginnen. Zugang über ~/.pgpass.
"""
import json, os, re, subprocess, sys, glob

DB = sys.argv[1] if len(sys.argv) > 1 else 'oserp_immo_test'
OUT = sys.argv[2] if len(sys.argv) > 2 else os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'api-functions.json')
SEED = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '50-seed')
assert DB.startswith('oserp_immo_'), 'nur Datenbanken mit Präfix oserp_immo_'

def pg_user():
    with open(os.path.expanduser('~/.pgpass')) as f:
        return f.readline().split(':')[3]

def q(sql):
    r = subprocess.run(['psql', '-h', 'localhost', '-U', pg_user(), '-d', DB, '-At', '-F', '\x1f', '-R', '\x1e', '-c', sql], capture_output=True, text=True, check=True)
    return [row.split('\x1f') for row in r.stdout.strip('\n\x1e').split('\x1e') if row != '']

TYPES = {'int': 'integer', 'text': 'text', 'date': 'date', 'bool': 'boolean', 'num': 'number', 'jsonb': 'object', 'json': 'object', 'ts': 'timestamp', 'arr': 'array'}
EXAMPLE = {'integer': 1, 'text': 'Beispiel', 'date': '2026-01-31', 'boolean': True, 'number': 100.0, 'object': {}, 'array': [], 'timestamp': '2026-01-31T10:00:00'}

def sqltype(t):
    t = t.lower()
    if t.startswith(('int', 'bigint', 'smallint', 'serial')): return 'integer'
    if t.startswith(('numeric', 'decimal', 'double', 'real')): return 'number'
    if t.startswith('bool'): return 'boolean'
    if t.startswith('date'): return 'date'
    if t.startswith('timestamp'): return 'timestamp'
    if t.startswith('jsonb') or t.startswith('json'): return 'object'
    if t.endswith('[]'): return 'array'
    return 'text'

# Paket je Seed-Fragment
pkg = {}
for f in sorted(glob.glob(os.path.join(SEED, 'api_functions_immo*.csv'))):
    stem = os.path.basename(f).split('.')[-2] if f.count('.') > 1 else 'basis'
    for line in open(f, encoding='utf-8').read().splitlines()[1:]:
        if line.strip():
            pkg[line.split(',')[0]] = stem

rows = q("SELECT function_name, name, min_role_code, writes::text FROM api_functions_immo WHERE active ORDER BY sort, function_name")
procs = {}
for name, src, args, desc in q("SELECT proname, prosrc, pg_get_function_arguments(oid), COALESCE(obj_description(oid, 'pg_proc'), '') FROM pg_proc WHERE proname LIKE 'immo%' AND pronamespace = 'public'::regnamespace"):
    procs.setdefault(name, []).append((src, args, desc))

PJ = re.compile(r"immo_(?:p\d_)?pj_(int|text|date|bool|num|jsonb|ts|arr)\w*\(\s*\w+\s*,\s*'([a-z_0-9]+)'")
ARG = re.compile(r"immo_process_arg\(\s*\w+\s*,\s*'([a-z_0-9]+)'")
GET = re.compile(r"\b(?:p|p_payload|p_data)\s*->>?\s*'([a-z_0-9]+)'")
CALL = re.compile(r"\b(immo_[a-z0-9_]+)\s*\(")
RIGHT = re.compile(r"immo_api_check(?:_entity)?\(\s*'([a-z_.]+)'")
OKKEYS = re.compile(r"immo_ok\(\s*jsonb_build_object\(([^;]*?)\)\s*\)", re.S)
WRAP = re.compile(r"immo_api_wrap\([^;]*?,\s*'([a-z_0-9]+)'\s*\)", re.S)
REQ = re.compile(r"immo_raise\(\s*'(?:param|invalid_input)'[^;]*?'fields'\s*,\s*jsonb_build_array\(([^)]*)\)", re.S)

def fields_of(src, found):
    for kind, key in PJ.findall(src): found.setdefault(key, TYPES[kind])
    for key in ARG.findall(src): found.setdefault(key, 'text')
    for key in GET.findall(src): found.setdefault(key, 'text')

def analyse(fn):
    entries = procs.get(fn, [])
    found, required, rights, resp = {}, set(), [], []
    todo = [(fn, 0)]
    seen = set()
    while todo:
        name, depth = todo.pop(0)
        if name in seen or name not in procs: continue
        seen.add(name)
        for src, args, desc in procs[name]:
            jsonb_only = re.fullmatch(r'\s*\w+ jsonb(?: DEFAULT [^,]+)?\s*', args or '') is not None
            if not jsonb_only and depth == 0 and args:
                for a in re.split(r',\s*(?![^()]*\))', args):
                    m = re.match(r'\s*(?:IN\s+)?(\w+)\s+([\w\[\]() ,]+?)(\s+DEFAULT\s+.*)?$', a.strip())
                    if m and m.group(1) not in ('p_employee', 'p_employee_id'):
                        key = re.sub(r'^p_', '', m.group(1))
                        found.setdefault(key, sqltype(m.group(2)))
                        if not m.group(3): required.add(key)
            fields_of(src, found)
            rights += [r for r in RIGHT.findall(src) if r not in rights]
            for ks in OKKEYS.findall(src):
                resp += [k for k in re.findall(r"'([a-z_0-9]+)'\s*,", ks)[::2] if k not in resp]
            resp += [k for k in WRAP.findall(src) if k not in resp]
            for rq in REQ.findall(src):
                required |= set(re.findall(r"'([a-z_0-9]+)'", rq))
            if depth < 2:
                for c in CALL.findall(src):
                    if c != name and c not in ('immo_api_check', 'immo_api_wrap', 'immo_ok', 'immo_raise') and not c.startswith(('immo_pj_', 'immo_p2_pj', 'immo_api_check')):
                        todo.append((c, depth + 1))
    return found, sorted(required & set(found)), rights, resp[:12]

def guess(k):
    if k.endswith('_id') or k in ('id', 'year', 'limit', 'offset', 'month'): return 'integer'
    if k.endswith(('_date', '_on', '_from', '_to')) or k in ('today', 'as_of', 'from', 'to'): return 'date'
    if k.startswith(('is_', 'with_', 'only_', 'include_')) or k in ('dry_run', 'confirm', 'calculate', 'apply'): return 'boolean'
    if k.endswith(('_amount', '_pct', '_rate')) or k in ('amount', 'price'): return 'number'
    if k.endswith('_ids') or k in ('items', 'rows', 'lines', 'steps'): return 'array'
    return 'text'

out = []
for fn, name, role, writes in rows:
    found, required, rights, resp = analyse(fn)
    desc = next((d for _, _, d in procs.get(fn, []) if d), '')
    if not rights:
        m = re.search(r'Recht ([a-z_]+\.[a-z_]+)', desc)
        if m: rights = [m.group(1)]
    # Die Kommentarangabe {feld, feld?} ist maßgeblich, wenn vorhanden
    mb = re.search(r'\{([^{}]+)\}', desc)
    if mb and re.match(r'\s*[a-z_0-9]+\??\s*(,|$)', mb.group(1)):
        spec = [x.strip() for x in mb.group(1).split(',') if x.strip()]
        found2, required = {}, []
        for x in spec:
            k = x.rstrip('?')
            found2[k] = found.get(k) if found.get(k) and found.get(k) != 'text' else guess(k)
            if not x.endswith('?'): required.append(k)
        found = found2
    for k in ('employee_id', 'p_employee'): found.pop(k, None)
    payload = [{'feld': k, 'typ': t, 'pflicht': k in required} for k, t in sorted(found.items(), key=lambda kv: (kv[0] not in required, kv[0]))]
    example = {f['feld']: EXAMPLE[f['typ']] for f in payload if f['pflicht'] or len(payload) <= 4}
    # @testdata {...} aus dem Funktionskommentar ist maßgeblich (gültiges JSON); fehlende Felder werden aus dem Beispiel ergänzt
    td = None
    mt = re.search(r'@testdata\s*(\{.*\})\s*$', desc, re.S)
    if mt:
        try:
            td = json.loads(mt.group(1))
        except ValueError:
            td = None
    if isinstance(td, dict):
        example = td
        known = {f['feld'] for f in payload}
        for k, v in td.items():
            if k not in known:
                t = 'integer' if isinstance(v, int) and not isinstance(v, bool) else 'number' if isinstance(v, float) else 'boolean' if isinstance(v, bool) else 'array' if isinstance(v, list) else 'object' if isinstance(v, dict) else 'text'
                payload.append({'feld': k, 'typ': t, 'pflicht': False})
    out.append({
        'name': name, 'sql_function': fn, 'bereich': pkg.get(fn, 'basis'),
        'zugriff': 'schreibt' if writes in ('t', 'true') else 'liest', 'mindestrolle': role,
        'recht': rights[0] if rights else None, 'beschreibung': desc,
        'payload': payload,
        'antwort': {'ok': True, 'data': {k: '...' for k in resp}} if resp else {'ok': True, 'data': {}},
        'beispiel': example, 'beispiel_quelle': 'testdata' if isinstance(td, dict) else 'abgeleitet',
        'aufruf': "SELECT immo_api('%s', '%s'::jsonb, <employee_id>)" % (fn, json.dumps(example, ensure_ascii=False)),
    })
with open(OUT, 'w', encoding='utf-8') as f:
    json.dump({'hinweis': 'Erzeugt mit tools/gen_api_functions.py aus api_functions_immo und dem Quelltext; Nutzlastfelder und Pflicht sind aus dem Quelltext abgeleitet (Näherung).',
               'anzahl': len(out), 'funktionen': out}, f, ensure_ascii=False, indent=1)
    f.write('\n')
print(sum(1 for o in out if o['beispiel_quelle'] == 'testdata'), 'Beispiele aus @testdata;', len(out), 'Funktionen,', sum(1 for o in out if o['recht']), 'mit Recht,', sum(1 for o in out if o['payload']), 'mit Nutzlastfeldern,', sum(1 for o in out if o['beschreibung']), 'mit Beschreibung')
