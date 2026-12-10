#!/usr/bin/env python3
"""Test der Seed-Fragmente von build.py (50-seed/<tabelle>.<paket>.csv).

Arbeitet auf einer Kopie des Quellverzeichnisses; das Original bleibt unberührt. Geprüft wird:
  1. Fragment mit neuer Zeile und Teilmenge der Spalten: Lint ohne Fehler, Zeile steht im erzeugten SQL
  2. Fragment mit doppeltem Schlüssel (gegen die Hauptdatei): Lint meldet einen Fehler
  3. zwei Fragmente mit gleichem Schlüssel: Lint meldet einen Fehler
Aufruf: python3 backend/tests/immo/test_seed_fragments.py
"""
import os, shutil, subprocess, sys, tempfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..', 'upstall', 'immo', 'src'))
TABLE = 'public_holidays_immo'          # Schlüssel (region_code, holiday_date)


def run(src, *args):
    return subprocess.run([sys.executable, os.path.join(src, 'build.py'), *args], capture_output=True, text=True)


def main():
    tmp = tempfile.mkdtemp(prefix='immo-frag-')
    fails = []
    try:
        src = os.path.join(tmp, 'src')
        shutil.copytree(ROOT, src, ignore=shutil.ignore_patterns('__pycache__'))
        seed = os.path.join(src, '50-seed')
        with open(os.path.join(seed, TABLE + '.csv'), encoding='utf-8') as f:
            header = f.readline().rstrip('\n')
        base = run(src, '--lint')
        if base.returncode != 0:
            fails.append('Ausgangslage nicht lintfrei: ' + (base.stdout + base.stderr)[:300])

        # 1. neue Zeile, Teilmenge der Spalten
        frag = os.path.join(seed, TABLE + '.zzfrag.csv')
        with open(frag, 'w', encoding='utf-8') as f:
            f.write('region_code,holiday_date,name\nDE,2099-12-31,Testfeiertag Fragment\n')
        r = run(src, '--lint')
        if r.returncode != 0:
            fails.append('1: Fragment mit Spaltenteilmenge wird abgelehnt: ' + (r.stdout + r.stderr)[:300])
        out = os.path.join(tmp, 'out.sql')
        r = run(src, '--out', out)
        if r.returncode != 0 or 'Testfeiertag Fragment' not in open(out, encoding='utf-8').read():
            fails.append('1: Zeile des Fragments fehlt im erzeugten SQL')

        # 2. doppelter Schlüssel gegen die Hauptdatei
        with open(os.path.join(seed, TABLE + '.csv'), encoding='utf-8') as f:
            f.readline()
            first = f.readline().rstrip('\n').split(',')
        with open(frag, 'w', encoding='utf-8') as f:
            f.write('region_code,holiday_date,name\n%s,%s,Dublette\n' % (first[0], first[1]))
        r = run(src, '--lint')
        if r.returncode == 0:
            fails.append('2: doppelter Schlüssel (Hauptdatei und Fragment) wird nicht gemeldet')

        # 3. zwei Fragmente, gleicher Schlüssel
        with open(frag, 'w', encoding='utf-8') as f:
            f.write('region_code,holiday_date,name\nDE,2099-12-30,Eins\n')
        with open(os.path.join(seed, TABLE + '.zzfrag2.csv'), 'w', encoding='utf-8') as f:
            f.write('region_code,holiday_date,name\nDE,2099-12-30,Zwei\n')
        r = run(src, '--lint')
        if r.returncode == 0:
            fails.append('3: doppelter Schlüssel (zwei Fragmente) wird nicht gemeldet')

        # 4. Fragment mit unbekannter Spalte
        os.remove(os.path.join(seed, TABLE + '.zzfrag2.csv'))
        with open(frag, 'w', encoding='utf-8') as f:
            f.write('region_code,holiday_date,gibt_es_nicht\nDE,2099-12-29,x\n')
        r = run(src, '--lint')
        if r.returncode == 0:
            fails.append('4: unbekannte Spalte im Fragment wird nicht gemeldet')
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    if fails:
        print('FEHLGESCHLAGEN'); [print('  -', x) for x in fails]
        return 1
    print('OK Seed-Fragmente: Teilmenge der Spalten, doppelte Schlüssel (Haupt/Fragment, Fragment/Fragment), unbekannte Spalte')
    return 0


if __name__ == '__main__':
    sys.exit(main())
