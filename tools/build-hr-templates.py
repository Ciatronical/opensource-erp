#!/usr/bin/env python3
"""
Baut die mitgelieferten Vorlagen für Personalschreiben.

Quelle:  dev/hr-vorlagen/*.html           (eine Datei je Vorlage)
         dev/hr-vorlagen/_teile/*.html    (Textteile, die mehrere Vorlagen nutzen)
Ziel:    backend/upstall/crm/company_data/hr_document_template_defaults.csv
         und der Stand der Vorlagen in backend/upstall/crm/company_schema.sql

Die CSV ist der Seed der Tabelle hr_document_template_defaults und wird beim
Schema-Update eingespielt. Sie von Hand zu pflegen ist mühsam (ein Vertrag je
Zeile, Eingabefelder als JSON) — deshalb stehen die Vorlagen lesbar unter
dev/hr-vorlagen/ und dieses Skript erzeugt die CSV.

Aufbau einer Vorlage:

    ---
    { "key": "warning_late", "category": "warning", "name": "…", "description": "…",
      "subject": "Abmahnung", "signature_mode": "letter", "receipt": true, "sortkey": 110,
      "hiring": false, "employment_types": "",
      "fields": [ { "key": "incident_date", "label": "Datum", "type": "date", "required": true } ] }
    ---
    <p>{{greeting}}</p>
    <p>… am {{incident_date}} …</p>
    {{> abmahnung_schluss}}

{{schlüssel}}   Baustein: Stammdaten (siehe hrLetterValues in personnel.php) oder
                ein Eingabefeld der Vorlage. Wird zu
                <span data-placeholder="schlüssel">Bezeichnung</span>.
{{> name}}      fügt dev/hr-vorlagen/_teile/name.html ein.

Feldtypen: text, textarea, date, time, number, money, select, checkbox.
  default   Vorgabe; "=schlüssel" übernimmt eine Stammdaten-Angabe (raw)
  options   Auswahl: [{ "label": …, "text": … }] — text wird eingesetzt
  text      Ankreuzfeld: dieser Text erscheint, wenn es angekreuzt ist
  if        Feld nur zeigen, wenn dieses Ankreuzfeld gesetzt ist
  sets      Eingabe beim Ablegen in die Stammdaten übernehmen (Spalte)
  context   "receipt_date": Änderung berechnet die Kündigungsfrist neu

Aufruf:  python3 tools/build-hr-templates.py
"""

import csv
import hashlib
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / 'dev' / 'hr-vorlagen'
TARGET = ROOT / 'backend' / 'upstall' / 'crm' / 'company_data' / 'hr_document_template_defaults.csv'
SCHEMA = ROOT / 'backend' / 'upstall' / 'crm' / 'company_schema.sql'
LOCALE = ROOT / 'src' / 'core' / 'views' / 'hr' / 'locales' / 'de.json'

COLUMNS = ['key', 'category', 'name', 'description', 'subject', 'body', 'signature_mode', 'receipt',
           'sortkey', 'fields', 'hiring', 'employment_types', 'version']
FIELD_TYPES = {'text', 'textarea', 'date', 'time', 'number', 'money', 'select', 'checkbox'}


def fail(message):
    sys.exit('build-hr-templates: ' + message)


def main():
    labels = json.loads(LOCALE.read_text(encoding='utf-8'))['HrView']['personnel']['placeholders']
    parts = {p.stem: p.read_text(encoding='utf-8').strip() for p in sorted((SOURCE / '_teile').glob('*.html'))}

    def include(text, name):
        def insert(match):
            part = match.group(1)
            if part not in parts:
                fail(f'{name}: Textteil „{part}“ fehlt in _teile/')
            return parts[part]
        return re.sub(r'\{\{>\s*([a-z0-9_]+)\s*\}\}', insert, text)

    def spans(text, field_labels, name):
        def insert(match):
            key = match.group(1)
            label = field_labels.get(key) or labels.get(key)
            if not label:
                fail(f'{name}: Baustein „{key}“ ist weder Eingabefeld noch Stammdaten-Baustein')
            return f'<span data-placeholder="{key}">{label}</span>'
        return re.sub(r'\{\{([a-z0-9_]+)\}\}', insert, text)

    rows = []
    keys = set()
    for path in sorted(SOURCE.glob('*.html')):
        match = re.match(r'\s*---\n(.*?)\n---\n(.*)', path.read_text(encoding='utf-8'), re.S)
        if not match:
            fail(f'{path.name}: Kopf (--- JSON ---) fehlt')
        try:
            meta = json.loads(match.group(1))
        except json.JSONDecodeError as error:
            fail(f'{path.name}: Kopf ist kein gültiges JSON ({error})')
        if meta['key'] in keys:
            fail(f'{path.name}: Schlüssel „{meta["key"]}“ doppelt')
        keys.add(meta['key'])

        fields = meta.get('fields', [])
        field_labels = {}
        for field in fields:
            if field.get('type') not in FIELD_TYPES:
                fail(f'{path.name}: Feld „{field.get("key")}“ hat unbekannten Typ „{field.get("type")}“')
            field_labels[field['key']] = field['label']
        for field in fields:
            if 'text' in field:
                field['text'] = spans(include(field['text'], path.name), field_labels, path.name)
            for option in field.get('options', []):
                if 'text' in option:
                    option['text'] = spans(option['text'], field_labels, path.name)
            if field.get('if') and field['if'] not in field_labels:
                fail(f'{path.name}: Feld „{field["key"]}“ hängt an unbekanntem Feld „{field["if"]}“')

        body = spans(include(match.group(2), path.name), field_labels, path.name)
        # Eine Zeile je Absatz genügt dem Editor; Zeilenumbrüche der Quelle entfallen
        body = re.sub(r'>\s*\n\s*<', '><', body.strip())
        body = re.sub(r'\s*\n\s*', ' ', body)

        # Jedes Eingabefeld muss im Text (oder im Text eines Ankreuzfelds) vorkommen
        haystack = body + ' '.join(f.get('text', '') + ' '.join(o.get('text', '') for o in f.get('options', [])) for f in fields)
        for field in fields:
            if f'data-placeholder="{field["key"]}"' not in haystack and not field.get('sets') and not field.get('context'):
                fail(f'{path.name}: Eingabefeld „{field["key"]}“ kommt im Text nicht vor')

        rows.append({
            'key': meta['key'], 'category': meta['category'], 'name': meta['name'],
            'description': meta.get('description', ''), 'subject': meta.get('subject', ''), 'body': body,
            'signature_mode': meta.get('signature_mode', 'letter'),
            'receipt': 'true' if meta.get('receipt') else 'false',
            'sortkey': meta.get('sortkey', 500),
            # \u0022 statt \": der CSV-Import (fgetcsv) liest \" als maskiertes Anführungszeichen
            'fields': json.dumps(fields, ensure_ascii=False, separators=(',', ':')).replace('\\"', '\\u0022'),
            'hiring': 'true' if meta.get('hiring') else 'false',
            'employment_types': meta.get('employment_types', ''),
        })

    rows.sort(key=lambda row: (row['sortkey'], row['name']))

    # Stand der Vorlagen: steht in jeder Zeile und im Schema. Weicht er in einer
    # Datenbank ab, leert das Schema-Update die Tabelle und spielt die CSV neu ein
    # (Seed-CSV kommen sonst nur in leere Tabellen).
    version = hashlib.sha256(json.dumps(rows, ensure_ascii=False, sort_keys=True).encode('utf-8')).hexdigest()[:12]
    for row in rows:
        row['version'] = version
    schema = SCHEMA.read_text(encoding='utf-8')
    marker = r"(DELETE FROM hr_document_template_defaults WHERE version IS DISTINCT FROM ')[^']*(';)"
    if not re.search(marker, schema):
        fail('Zeile mit dem Stand der Vorlagen fehlt in company_schema.sql')
    SCHEMA.write_text(re.sub(marker, lambda m: m.group(1) + version + m.group(2), schema), encoding='utf-8')
    with TARGET.open('w', encoding='utf-8', newline='') as handle:
        writer = csv.DictWriter(handle, fieldnames=COLUMNS, lineterminator='\n')
        writer.writeheader()
        writer.writerows(rows)
    print(f'{len(rows)} Vorlagen → {TARGET.relative_to(ROOT)} (Stand {version})')


if __name__ == '__main__':
    main()
