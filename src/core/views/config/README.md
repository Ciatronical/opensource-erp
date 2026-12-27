# Firmenkonfiguration

Route `client-defaults` (`/system/firmenconfig`), Ansicht `client-defaults.view.vue`.
Links die Seiten in Gruppen und die Suche (Strg+K), rechts die gewählte Seite.
Alles wird automatisch gespeichert, einen Speichern-Knopf gibt es nicht.

## Aufbau

| Datei | Aufgabe |
|-------|---------|
| `configCatalog.js` | Gruppen und Seiten der Seitenleiste: welche Abschnitte oder welche eigene Ansicht eine Seite zeigt |
| `configSections.js` | Macht aus den Feldlisten Abschnitte, prüft die Sichtbarkeit |
| `tabs/*Config.js` | Feldlisten: `companyDefaultsConfig` (Tabelle `defaults`), `crm…`, `lxcars…`, `shop…`, `ai…`, `anpr…` und `featuresConfig` (Tabelle `defaults_oserp`) |
| `components/config-sections.vue` | Zeigt Abschnitte als Karten, bindet eigene Bausteine ein (`BLOCKS`) |
| `components/config-field.vue` | Ein Feld als Einstellungszeile (`setting-row`) |
| `tabs/*.tab.vue`, `tabs/*.config.vue` | Seiten und Bausteine mit eigener Bedienung (Mitarbeiter, Auswahllisten, WhatsApp-Vorlagen …) |

## Neues Feld

Eintrag in der passenden Feldliste unter der Überschrift (`type: 'headline'`), zu der es gehört:

```js
{ name: 'sms_sender', type: 'input', size: 11, label: 'crm_fields.smsSender', tooltip: 'crm_fields.smsSender_help' }
```

- `name` ist die Spalte in `defaults` oder der Schlüssel in `defaults_oserp`.
- `type`: `input`, `checkbox`, `select`, `dynamic-select`, `account`, `textarea`, `password`, `path`, `info`, `component`.
  Zugangsschlüssel immer als `password`.
- `tooltip` steht sichtbar unter der Bezeichnung, `help` ist die Langfassung in der Hilfsanzeige.
- `showIf: werte => …` blendet abhängige Felder aus, ihre Werte bleiben erhalten.
- `keywords` ergänzt Suchbegriffe, die nicht im Text stehen.

Suche und Sprungziele entstehen daraus von selbst.

## Neuer Abschnitt, neue Seite

Ein Abschnitt ist eine Überschrift in der Feldliste; damit er erscheint, muss sein
Name in `configCatalog.js` bei einer Seite stehen. Ein unbekannter Name löst dort
beim Laden einen Fehler aus. Titel und Beschreibung der Seiten stehen in den
Sprachdateien unter `ConfigView`.

## Verweise auf Einstellungen

```js
router.push({ name: 'client-defaults', query: { tab: 'lxcars', focus: 'lxcars_yellow_label_printer' } })
```

`focus` nennt ein Feld, `panel` einen Abschnitt. Die Seite wird aus dem Feld ermittelt,
alte Namen (`tab=crm`) funktionieren über `FORMER_TABS` weiter.

## Speichern

Ein geleertes Feld löscht den gespeicherten Wert: Die Ansicht vergleicht mit dem
zuletzt gespeicherten Stand und schickt geleerte Namen getrennt (`cleared`,
`crmCleared`). In `defaults_oserp` steht danach `NULL`, damit die Vorgaben im Code
greifen; wer Einstellungen liest, muss mit `NULL` rechnen (`??`, `COALESCE`).

Felder mit `required: true` und alle vom Typ `password` lassen sich nicht leeren, sie
springen auf den gespeicherten Wert zurück.
