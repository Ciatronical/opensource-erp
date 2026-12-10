#!/usr/bin/python3
# -*- coding: utf-8 -*-
"""
compare_db.py - vergleicht zwei Datenbanken (Schema und Stammdaten) vollständig.

Aufruf:
    python3 compare_db.py <datenbank_a> <datenbank_b> [--tables-like MUSTER] [--seed-like MUSTER] [--details N]

Beide Datenbanken müssen auf dem lokalen PostgreSQL liegen (Zugang wie die Tests: Host/Port/Benutzer aus
den Umgebungsvariablen PGHOST/PGPORT/PGUSER, Standard localhost/5432/postgres; Passwort aus PGPASSWORD oder ~/.pgpass).
Es wird nur gelesen. Aus Sicherheitsgründen müssen die Namen mit oserp_immo_ beginnen.

Verglichen werden (Schema public):
    Tabellen (Art, Persistenz, Optionen), Spalten (Name, Typ, Standardwert, NOT NULL, Identity/Generated,
    Reihenfolge), Constraints (Definitionstext), Indizes (Definition), Kommentare (Tabellen, Spalten,
    Funktionen, Sichten), Funktionen (vollständige Definition samt Quelltext), Trigger (Definition, Zustand),
    Sichten (Definition), Sequenzen (Namen, Typ, Schrittweite)
    und für alle Tabellen, die --seed-like entsprechen (Standard %_immo), die Zeileninhalte ohne
    Zeitstempelspalten (timestamp/timestamptz) - Zeilen als JSON, sortiert.
Exit-Code 0 = gleichwertig, 1 = Abweichungen (werden aufgelistet).
"""
import argparse
import json
import os
import subprocess
import sys


def pg_env():
    env = dict(os.environ)
    if 'PGPASSWORD' not in env:
        host = env.get('PGHOST', 'localhost')
        user = env.get('PGUSER', 'postgres')
        try:
            for line in open(os.path.expanduser('~/.pgpass'), encoding='utf8'):
                p = line.rstrip('\n').split(':')
                if len(p) >= 5 and p[0] in (host, '*') and p[3] in (user, '*'):
                    env['PGPASSWORD'] = p[4]
                    break
        except OSError:
            pass
    return env


def psql_rows(db, sql):
    """führt SQL aus, das je Zeile ein JSON-Objekt liefert (row_to_json), und gibt die Objekte zurück"""
    env = pg_env()
    cmd = ['psql', '-X', '-At', '-v', 'ON_ERROR_STOP=1',
           '-h', env.get('PGHOST', 'localhost'), '-p', env.get('PGPORT', '5432'), '-U', env.get('PGUSER', 'postgres'),
           '-d', db, '-f', '-']
    r = subprocess.run(cmd, input=sql, capture_output=True, text=True, env=env, encoding='utf8')
    if r.returncode != 0:
        raise SystemExit('psql-Fehler in %s: %s' % (db, r.stderr.strip()[:500]))
    return [json.loads(l) for l in r.stdout.split('\n') if l.strip()]


def q(sql_inner):
    return 'SELECT row_to_json(x) FROM (%s) x' % sql_inner


NS = "n.nspname = 'public'"

QUERIES = {
    'Tabellen': ("SELECT c.relname AS name, c.relkind AS kind, c.relpersistence AS persistence, "
                 "COALESCE(array_to_string(c.reloptions, ','), '') AS options, c.relispartition AS partition "
                 "FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace "
                 "WHERE " + NS + " AND c.relkind IN ('r', 'p') AND c.relname LIKE %(like)s ORDER BY 1"),
    'Spalten': ("SELECT c.relname AS tabelle, a.attnum AS nr, a.attname AS name, format_type(a.atttypid, a.atttypmod) AS typ, "
                "a.attnotnull AS not_null, COALESCE(pg_get_expr(d.adbin, d.adrelid), '') AS standardwert, "
                "a.attidentity AS identity, a.attgenerated AS generated, a.attcollation::regcollation::text AS collation "
                "FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid JOIN pg_namespace n ON n.oid = c.relnamespace "
                "LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum "
                "WHERE " + NS + " AND c.relkind IN ('r', 'p') AND a.attnum > 0 AND NOT a.attisdropped AND c.relname LIKE %(like)s ORDER BY 1, 2"),
    'Constraints': ("SELECT c.relname AS tabelle, k.conname AS name, k.contype AS art, pg_get_constraintdef(k.oid) AS definition, "
                    "k.convalidated AS validiert, k.condeferrable AS aufschiebbar, k.condeferred AS aufgeschoben "
                    "FROM pg_constraint k JOIN pg_class c ON c.oid = k.conrelid JOIN pg_namespace n ON n.oid = c.relnamespace "
                    "WHERE " + NS + " AND c.relname LIKE %(like)s ORDER BY 1, 2"),
    'Indizes': ("SELECT tablename AS tabelle, indexname AS name, indexdef AS definition FROM pg_indexes "
                "WHERE schemaname = 'public' AND tablename LIKE %(like)s ORDER BY 1, 2"),
    'Kommentare Tabellen/Spalten': ("SELECT c.relname AS tabelle, COALESCE(a.attname, '') AS spalte, d.description AS text "
                                    "FROM pg_description d JOIN pg_class c ON c.oid = d.objoid AND d.classoid = 'pg_class'::regclass "
                                    "JOIN pg_namespace n ON n.oid = c.relnamespace "
                                    "LEFT JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum = d.objsubid AND d.objsubid > 0 "
                                    "WHERE " + NS + " AND c.relkind IN ('r', 'p', 'v') AND c.relname LIKE %(like)s ORDER BY 1, 2"),
    'Funktionen': ("SELECT p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' AS name, "
                   "pg_get_functiondef(p.oid) AS definition, p.prokind AS art, p.provolatile AS volatilitaet, "
                   "p.prosecdef AS security_definer, COALESCE(array_to_string(p.proconfig, ','), '') AS config "
                   "FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace "
                   "WHERE " + NS + " AND p.prokind IN ('f', 'p') AND p.proname LIKE %(flike)s ORDER BY 1"),
    'Kommentare Funktionen': ("SELECT p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' AS name, d.description AS text "
                              "FROM pg_description d JOIN pg_proc p ON p.oid = d.objoid AND d.classoid = 'pg_proc'::regclass "
                              "JOIN pg_namespace n ON n.oid = p.pronamespace WHERE " + NS + " AND p.proname LIKE %(flike)s ORDER BY 1"),
    'Trigger': ("SELECT c.relname AS tabelle, t.tgname AS name, pg_get_triggerdef(t.oid) AS definition, t.tgenabled AS zustand "
                "FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid JOIN pg_namespace n ON n.oid = c.relnamespace "
                "WHERE " + NS + " AND NOT t.tgisinternal AND c.relname LIKE %(like)s ORDER BY 1, 2"),
    'Sichten': ("SELECT c.relname AS name, pg_get_viewdef(c.oid, true) AS definition, COALESCE(array_to_string(c.reloptions, ','), '') AS options "
                "FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace "
                "WHERE " + NS + " AND c.relkind IN ('v', 'm') AND c.relname LIKE %(like)s ORDER BY 1"),
    'Sequenzen': ("SELECT c.relname AS name, format_type(s.seqtypid, NULL) AS typ, s.seqstart AS start, s.seqincrement AS schritt, "
                  "s.seqmax AS maximum, s.seqcycle AS zyklus "
                  "FROM pg_sequence s JOIN pg_class c ON c.oid = s.seqrelid JOIN pg_namespace n ON n.oid = c.relnamespace "
                  "WHERE " + NS + " AND c.relname LIKE %(slike)s ORDER BY 1"),
}


def fill(sql, params):
    out = sql
    for k, v in params.items():
        out = out.replace('%(' + k + ')s', "'" + v.replace("'", "''") + "'")
    return out


def diff_lists(name, a, b, key_fields, details):
    """vergleicht zwei Listen von Dicts; Schlüssel = key_fields; liefert Zahl der Abweichungen"""
    def key(r):
        return tuple(str(r[k]) for k in key_fields)
    da = {key(r): r for r in a}
    db_ = {key(r): r for r in b}
    only_a = [k for k in da if k not in db_]
    only_b = [k for k in db_ if k not in da]
    changed = [k for k in da if k in db_ and da[k] != db_[k]]
    n = len(only_a) + len(only_b) + len(changed)
    print('%-30s A=%-6d B=%-6d %s' % (name, len(a), len(b), 'gleich' if n == 0 else '%d Abweichung(en)' % n))
    for k in only_a[:details]:
        print('    nur in A: %s' % (k,))
    for k in only_b[:details]:
        print('    nur in B: %s' % (k,))
    for k in changed[:details]:
        diffs = [f for f in da[k] if da[k][f] != db_[k].get(f)]
        print('    anders  : %s' % (k,))
        for f in diffs[:3]:
            print('        %s: A=%s | B=%s' % (f, str(da[k][f])[:160], str(db_[k].get(f))[:160]))
    return n


def seed_data(db, like):
    """Zeilen aller passenden Tabellen mit einem einzigen psql-Aufruf: {Tabelle: sortierte JSON-Zeilen ohne Zeitstempelspalten}"""
    cols = psql_rows(db, q(
        "SELECT c.relname AS t, a.attname AS c FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid "
        "JOIN pg_namespace n ON n.oid = c.relnamespace WHERE " + NS + " AND c.relkind = 'r' AND c.relname LIKE "
        + fill('%(like)s', {'like': like}) + " AND a.attnum > 0 AND NOT a.attisdropped "
        "AND a.atttypid NOT IN ('timestamp'::regtype, 'timestamptz'::regtype) ORDER BY 1, a.attnum"))
    tabs = {}
    for r in cols:
        tabs.setdefault(r['t'], []).append(r['c'])
    for r in psql_rows(db, q("SELECT c.relname AS t FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE " + NS
                             + " AND c.relkind = 'r' AND c.relname LIKE " + fill('%(like)s', {'like': like}))):
        tabs.setdefault(r['t'], [])
    parts = []
    for t, cs in sorted(tabs.items()):
        if cs:
            parts.append("SELECT '%s' AS t, row_to_json(x)::text AS r FROM (SELECT %s FROM \"%s\") x" % (t, ', '.join('"%s"' % c for c in cs), t))
    out = {t: [] for t in tabs}
    if parts:
        for r in psql_rows(db, 'SELECT row_to_json(y) FROM (' + ' UNION ALL '.join(parts) + ') y'):
            out[r['t']].append(json.dumps(json.loads(r['r']), sort_keys=True, ensure_ascii=False))
    for t in out:
        out[t].sort()
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('db_a')
    ap.add_argument('db_b')
    ap.add_argument('--tables-like', default='%', help='SQL-LIKE-Muster für Tabellen/Sichten/Trigger (Standard: alle)')
    ap.add_argument('--func-like', default='%', help='SQL-LIKE-Muster für Funktionsnamen (Standard: alle)')
    ap.add_argument('--seq-like', default='%', help='SQL-LIKE-Muster für Sequenzen (Standard: alle)')
    ap.add_argument('--seed-like', default='%\\_immo', help='Tabellen, deren Zeilen verglichen werden (Standard %%\\_immo)')
    ap.add_argument('--details', type=int, default=8, help='Zahl der aufgelisteten Abweichungen je Kategorie')
    a = ap.parse_args()
    for d in (a.db_a, a.db_b):
        if not d.startswith('oserp_immo_'):
            raise SystemExit('Nur Datenbanken oserp_immo_* (gelesen: %s)' % d)
    params = {'like': a.tables_like, 'flike': a.func_like, 'slike': a.seq_like}
    keys = {
        'Tabellen': ['name'], 'Spalten': ['tabelle', 'name'], 'Constraints': ['tabelle', 'name'],
        'Indizes': ['tabelle', 'name'], 'Kommentare Tabellen/Spalten': ['tabelle', 'spalte'], 'Funktionen': ['name'],
        'Kommentare Funktionen': ['name'], 'Trigger': ['tabelle', 'name'], 'Sichten': ['name'], 'Sequenzen': ['name'],
    }
    total = 0
    for name, sql in QUERIES.items():
        ra = psql_rows(a.db_a, q(fill(sql, params)))
        rb = psql_rows(a.db_b, q(fill(sql, params)))
        total += diff_lists(name, ra, rb, keys[name], a.details)
    # Spaltenreihenfolge: Nummer je Tabelle als Folge der Namen (Lücken durch gelöschte Spalten egal)
    ca = psql_rows(a.db_a, q(fill(QUERIES['Spalten'], params)))
    cb = psql_rows(a.db_b, q(fill(QUERIES['Spalten'], params)))

    def order(rows):
        o = {}
        for r in rows:
            o.setdefault(r['tabelle'], []).append(r['name'])
        return o
    oa, ob = order(ca), order(cb)
    bad = [t for t in oa if t in ob and oa[t] != ob[t]]
    print('%-30s %s' % ('Spaltenreihenfolge', 'gleich' if not bad else '%d Tabelle(n) abweichend: %s' % (len(bad), bad[:a.details])))
    total += len(bad)
    # Zeileninhalte
    da_, db_ = seed_data(a.db_a, a.seed_like), seed_data(a.db_b, a.seed_like)
    ta, tb = list(da_), list(db_)
    n_rows = n_diff = 0
    only = sorted(set(ta) ^ set(tb))
    if only:
        print('Tabellen nur auf einer Seite (Zeilenvergleich): %s' % only[:a.details])
        total += len(only)
    for t in sorted(set(ta) & set(tb)):
        ra, rb = da_[t], db_[t]
        n_rows += len(ra)
        if ra != rb:
            n_diff += 1
            sa, sb = set(ra), set(rb)
            print('  Zeilen anders in %s: A=%d B=%d, nur A=%d, nur B=%d' % (t, len(ra), len(rb), len(sa - sb), len(sb - sa)))
            for x in sorted(sa - sb)[:2]:
                print('      nur A: %s' % x[:200])
            for x in sorted(sb - sa)[:2]:
                print('      nur B: %s' % x[:200])
    print('%-30s %d Tabellen, %d Zeilen (A), %s' % ('Zeileninhalte', len(set(ta) & set(tb)), n_rows,
                                                 'gleich' if n_diff == 0 else '%d Tabelle(n) abweichend' % n_diff))
    total += n_diff
    print('\nErgebnis: %s' % ('GLEICHWERTIG' if total == 0 else '%d Abweichung(en)' % total))
    return 0 if total == 0 else 1


if __name__ == '__main__':
    sys.exit(main())
