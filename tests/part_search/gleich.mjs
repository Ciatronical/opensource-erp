// tests/part_search/gleich.mjs
//
// Dieselbe Rechnung dreimal: „Wann kommt die Menge, wie viel ist bekannt lieferbar, reicht es nicht?“
// steht in der Datenbank (part_search_qty_arrival_lxcars, part_search_tiers_stock_lxcars), in PHP
// (partSearchQtyArrival in backend/api/part_search/part_search.php) und in JavaScript
// (arrivalForQty, tiersStock, offerArrival in usePartSearchBasket.js). Die Anzeige im Browser,
// die Entscheidung des Servers und die Übersicht des Bestellkorbs dürfen nicht auseinanderlaufen.
//
// Der Test erzeugt mit festem Samen 2000 Fälle (0 bis 5 Staffeln, mit und ohne Menge, „mehr als“,
// gleiche Ankunftstage, Menge 0, Dezimalmengen, Staffeln ohne Ankunft, dazu Mengenformen wie '5.',
// '.5', '1e3', ' 4', '2\n', '+2', '2,5', arabische Ziffern, true, [], {}), dazu gesuchte Mengen in Sonderform, und
// vergleicht je Fall Ankunftstag, „reicht nicht“ (short: bekannte Menge
// kleiner als gewünscht) und bekannte lieferbare Menge. Die Datenbank wird nur gelesen
// (BEGIN READ ONLY, am Ende ROLLBACK).
//
// Aufruf: node tests/part_search/gleich.mjs [Firmen-DB]     (Vorgabe: ap_dev)
// Zugang wie bei psql: PGHOST, PGPORT, PGUSER, PGPASSWORD oder ~/.pgpass (Vorgabe localhost, postgres)
// Abweichungen, die nur PHP betreffen und von einer Staffelmenge in Sonderform
// ('5.', '.5', '1e3', ' 4', …) kommen, stehen getrennt als „PHP-Sonderform“ — sie gelten ebenfalls als Fehler.

import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { spawnSync } from 'node:child_process'

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '../..')
const database = process.argv[2] || 'ap_dev'
if (/^ap_rebuild$/.test(database)) { console.error('FEHLER: nicht gegen die Produktion'); process.exit(2) }
const NOW = '2026-12-24 12:00'
const COUNT_PLAIN = 1500
const COUNT_FORMS = 500
const COUNT_QTY_FORMS = 400

// ── Fälle (fester Samen) ──
let seed = 12345
const rnd = () => (seed = (seed * 1664525 + 1013904223) >>> 0) / 4294967296
const pick = list => list[Math.floor(rnd() * list.length)]
const days = ['2026-12-28', '2026-12-29', '2026-12-30', '2027-01-04', '2027-01-05']
const forms = ['4', '4.5', ' 4', 'abc', '1e3', -1, true, '', null, '.5', '5.', '0', '00.50', '3 ',
               '2\n', ' 2', '2 ', '+2', '2.0', '02', '1e1', '2,5', '\u0663', '2\n\n', '\n2', '2\t', false, [], {}, [2], { qty: 2 }, ['2'], [[3]], { qty: '2' }]
// gesuchte Menge in Sonderform: PHP bereinigt sie mit partSearchQty() (die Datenbank sieht nur die bereinigte Zahl: mindestens 1,
// kaufmännisch gerundet, höchstens 9999), JavaScript (wantedQuantity) bekommt den Rohwert und muss auf dasselbe kommen
const qtyForms = ['2\n', ' 2', '2 ', '+2', '2.0', '02', '1e1', '2,5', '\u0663', 'abc', '', null, true, {}, '3', '1e9',
                  0, '0', -3, '-3', [], false, 2.5, 2.4, '2.5', 0.5, 0.49, 1.5, 10000, 9999.5, '9999.4', 1e12, '1e999', '  7 ', '-0.4', '.5', '5.', [2], { qty: 2 }, '0x1A', 'Infinity', ' ']
const cases = []
for (let i = 0; i < COUNT_PLAIN + COUNT_FORMS + COUNT_QTY_FORMS; i++) {
    const withForms = i >= COUNT_PLAIN && i < COUNT_PLAIN + COUNT_FORMS
    const withQtyForm = i >= COUNT_PLAIN + COUNT_FORMS
    const tiers = []
    for (let j = Math.floor(rnd() * 6); j > 0; j--) {
        const tier = {}
        if (rnd() < 0.8) { tier.firm = true; tier.date = pick(days) }   // sonst keine Ankunft
        const r = rnd()
        if (r < 0.55) tier.qty = pick([0, 1, 2, 3, 5, 10, 100, 9998, 9999, 10000])
        else if (r < 0.65) tier.qty = pick([0.5, 2.5, 1.25])
        else if (withForms && r < 0.85) tier.qty = pick(forms)
        if (rnd() < 0.15) tier.more = true
        tiers.push(tier)
    }
    cases.push(withQtyForm ? { tiers, raw: pick(qtyForms), qty: 1 } : { tiers, qty: pick([0, 1, 1, 2, 3, 5, 7, 10, 50, 0.5, 2.5, 100, 1000, 9999]) })
}

// ── gesuchte Menge: PHP bereinigt sie (Datenbank und Vergleich rechnen mit dem Ergebnis) ──
{
    const tmp0 = fs.mkdtempSync(path.join(os.tmpdir(), 'oserp-gleich-'))
    const file = path.join(tmp0, 'qty.php')
    fs.writeFileSync(path.join(tmp0, 'raw.json'), JSON.stringify(cases.map(c => ('raw' in c ? c.raw : c.qty))))
    fs.writeFileSync(file, `<?php
require ${JSON.stringify(root + '/backend/api/part_search/part_search.php')};
$raw = json_decode(file_get_contents($argv[1]), true);
echo json_encode(array_map(fn($q) => partSearchQty(['qty' => $q]), $raw));
`)
    const r = spawnSync('php', [file, path.join(tmp0, 'raw.json')], { encoding: 'utf8', maxBuffer: 1 << 28 })
    fs.rmSync(tmp0, { recursive: true, force: true })
    if (r.status !== 0) { console.error('FEHLER: PHP (Menge)\n' + r.stderr + r.stdout); process.exit(1) }
    const cleaned = JSON.parse(r.stdout)
    cases.forEach((c, i) => { if ('raw' in c) c.qty = cleaned[i] })
}

// ── Datenbank ──
const sql = `BEGIN READ ONLY;
SELECT jsonb_agg(jsonb_build_object('tiers', r.t, 'arrival', r.a, 'stock', r.st) ORDER BY r.n) FROM (
  SELECT c.n,
         part_search_arrivals_lxcars(NULL, jsonb_build_array(c.tiers), TIMESTAMP '${NOW}') -> 0 AS t,
         part_search_qty_arrival_lxcars(part_search_arrivals_lxcars(NULL, jsonb_build_array(c.tiers), TIMESTAMP '${NOW}') -> 0, c.qty, NULL, NULL, TIMESTAMP '${NOW}') AS a,
         part_search_tiers_stock_lxcars(c.tiers) AS st
    FROM (SELECT o.ordinality AS n, o.v -> 'tiers' AS tiers, (o.v ->> 'qty')::numeric AS qty
            FROM jsonb_array_elements($J$${JSON.stringify(cases)}$J$::jsonb) WITH ORDINALITY AS o(v, ordinality)) c
) r;
ROLLBACK;
`
const psql = spawnSync('psql', ['-h', process.env.PGHOST || 'localhost', '-U', process.env.PGUSER || 'postgres', '-X', '-A', '-t', '-q', '-v', 'ON_ERROR_STOP=1', '-d', database],
    { input: sql, encoding: 'utf8', maxBuffer: 1 << 28 })
if (psql.status !== 0) { console.error('FEHLER: Datenbank', database, '\n' + psql.stderr); process.exit(1) }
const db = JSON.parse(psql.stdout.split('\n').find(line => line.startsWith('[')))
if (db.length !== cases.length) { console.error('FEHLER: Datenbank lieferte', db.length, 'statt', cases.length, 'Fälle'); process.exit(1) }
cases.forEach((c, i) => { c.tiers = db[i].tiers || []; c.db = { arrival: db[i].arrival, stock: db[i].stock === null ? null : Number(db[i].stock) } })

// ── PHP ──
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'oserp-gleich-'))
const phpFile = path.join(tmp, 'php.php')
fs.writeFileSync(path.join(tmp, 'cases.json'), JSON.stringify(cases.map(c => ({ tiers: c.tiers, qty: c.qty }))))
fs.writeFileSync(phpFile, `<?php
require ${JSON.stringify(root + '/backend/api/part_search/part_search.php')};
$cases = json_decode(file_get_contents($argv[1]), true);
echo json_encode(array_map(fn($c) => partSearchQtyArrival($c['tiers'], (float)$c['qty']), $cases));
`)
const php = spawnSync('php', [phpFile, path.join(tmp, 'cases.json')], { encoding: 'utf8', maxBuffer: 1 << 28 })
fs.rmSync(tmp, { recursive: true, force: true })
if (php.status !== 0) { console.error('FEHLER: PHP\n' + php.stderr + php.stdout); process.exit(1) }
const phpResult = JSON.parse(php.stdout)

// ── JavaScript ──
// GLEICH_JS: andere Fassung der Datei (nur für die Gegenprobe gegen einen alten Stand)
const js = await import(process.env.GLEICH_JS || root + '/src/features/part-search/composables/usePartSearchBasket.js')

// ── Vergleich ──
const same = (a, b) => (a === null || a === undefined ? b === null || b === undefined : b !== null && b !== undefined && Math.abs(Number(a) - Number(b)) < 1e-9)
const special = tiers => tiers.some(t => t && t.qty !== undefined && !(typeof t.qty === 'number' || /^\d+(\.\d+)?$/.test(String(t.qty))))
const failures = { plain: [], php_special: [] }
let checks = 0
cases.forEach((c, i) => {
    const p = phpResult[i]
    const wantedRaw = 'raw' in c ? c.raw : c.qty
    // Zeilen ohne 'raw' sind Mengen einer Korbzeile (Dezimalmengen erlaubt, nicht gerundet)
    const exact = !('raw' in c)
    const j = js.offerArrival({ tiers: c.tiers }, wantedRaw, exact)
    const dbShort = c.db.stock !== null && c.db.stock < c.qty
    const jsStock = js.tiersStock(c.tiers)
    const rows = [
        ['Ankunft JS/DB', j.arrival, c.db.arrival, false], ['Ankunft PHP/DB', p.arrival, c.db.arrival, true],
        ['Menge JS/DB', jsStock, c.db.stock, false], ['Menge offerArrival/DB', j.stock, c.db.stock, false], ['Menge PHP/DB', p.stock, c.db.stock, true],
        ['short JS/DB', j.short, dbShort, false], ['short PHP/DB', p.short, dbShort, true],
        ['arrivalForQty/offerArrival', js.arrivalForQty(c.tiers, wantedRaw, exact), j.arrival, false],
    ]
    for (const [name, a, b, isPhp] of rows) {
        checks++
        const equal = typeof a === 'boolean' || typeof b === 'boolean' ? a === b : name.startsWith('Ankunft') || name.startsWith('arrivalFor') ? (a ?? null) === (b ?? null) : same(a, b)
        if (!equal) failures[isPhp && special(c.tiers) ? 'php_special' : 'plain'].push({ i, name, qty: 'raw' in c ? { raw: c.raw, cleaned: c.qty } : c.qty, tiers: JSON.stringify(c.tiers.map(t => ({ qty: t.qty, arrival: t.arrival, more: t.more }))), a, b })
    }
})

const lines = [...new Set(cases.map(c => c.tiers.length))].sort().join('/')
console.log(`ok ${cases.length} Fälle (Samen 12345, ${lines} Staffeln, ${COUNT_FORMS} davon mit Mengenformen, ${COUNT_QTY_FORMS} mit gesuchter Menge in Sonderform), ${checks} Vergleiche: Datenbank ${database}, PHP, JavaScript`)
const shown = list => list.slice(0, 8).forEach(f => console.log('   ', JSON.stringify(f)))
if (failures.plain.length) { console.log(`FEHLER: ${failures.plain.length} Abweichungen`); shown(failures.plain) }
if (failures.php_special.length) { console.log(`FEHLER (PHP-Sonderform der Staffelmenge, nur PHP weicht ab): ${failures.php_special.length} Abweichungen`); shown(failures.php_special) }
if (failures.plain.length || failures.php_special.length) process.exit(1)
console.log('Alles in Ordnung')
