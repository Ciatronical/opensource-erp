// Prüft die i18n-Schlüssel der Erweiterung immo (src/features/immo).
// Aufruf: node backend/tests/immo/devstack/check_i18n.mjs   Ausgang 1 bei Fehlern.
//  - jeder statisch verwendete Schlüssel muss in ALLEN 21 Sprachdateien vorkommen
//  - dynamische Schlüssel (Vorlagen mit ${..}) werden als Präfix gemeldet und gelten als benutzt
//  - unbenutzte Schlüssel werden gemeldet (nur Hinweis)
//  - Sprachdateien dürfen keine Kopie der deutschen sein (Anteil identischer Werte), Platzhalter {name} müssen erhalten bleiben
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../../..')
const dir = path.join(root, 'src/features/immo')
const langs = 'cs da de en es et fi fr it lt lv nb nl pl pt ro ru sv tr uk zh'.split(' ')
const flat = (o, p = '', out = {}) => { for (const [k, v] of Object.entries(o)) { const kk = p ? p + '.' + k : k; if (v && typeof v === 'object') flat(v, kk, out); else out[kk] = v } return out }
// Sprachdateien: src/features/immo/locales/<sprache>.json UND alle Ordner src/features/immo/**/locales/<sprache>.json (tief zusammengeführt wie in src/i18n/index.js)
const findLocaleDirs = d => fs.readdirSync(d, { withFileTypes: true }).flatMap(e => e.isDirectory() ? (e.name === 'locales' ? [path.join(d, e.name)] : findLocaleDirs(path.join(d, e.name))) : [])
const localeDirs = findLocaleDirs(dir)
const loc = {}
const origin = {}   // Schlüssel -> Datei (für Hinweise bei doppelten Schlüsseln)
let bad = 0
for (const l of langs) {
    loc[l] = {}
    for (const ld of localeDirs) {
        const file = path.join(ld, l + '.json')
        if (!fs.existsSync(file)) { console.log(`FEHLT Datei: ${path.relative(root, file)}`); bad++; continue }
        for (const [k, v] of Object.entries(flat(JSON.parse(fs.readFileSync(file, 'utf8'))))) {
            if (l === 'de' && k in loc[l] && loc[l][k] !== v) { console.log(`DOPPELT ${k}: ${path.relative(root, origin[k])} und ${path.relative(root, file)} (verschiedene Werte, die spätere gewinnt)`); bad++ }
            loc[l][k] = v
            if (l === 'de') origin[k] = file
        }
    }
}
const walk = d => fs.readdirSync(d, { withFileTypes: true }).flatMap(e => e.isDirectory() ? (e.name === 'locales' ? [] : walk(path.join(d, e.name))) : [path.join(d, e.name)])
const files = walk(dir).filter(f => /\.(vue|js)$/.test(f))
for (const extra of ['src/core/router/index.js', 'src/core/composables/navigation.cards.js', 'src/core/constants/routes.js']) files.push(path.join(root, extra))
const used = new Map(); const dyn = new Set()
for (const f of files) {
    const s = fs.readFileSync(f, 'utf8')
    for (const m of s.matchAll(/(['"`])(immo\.[A-Za-z0-9_.${}\-()'\s+?:]*?)\1/g)) {
        const k = m[2]
        if (/^immo\.(layout|dashboard|objects|place|object-detail|parties|party-detail|explorer|entity-list\.view|record\.view|settings|owner_id)$/.test(k) && !/t\(\s*$/.test(s.slice(Math.max(0, m.index - 4), m.index))) continue // Dateinamen der Router-Lader / localStorage
        if (k.includes('${') || /['+]/.test(k)) { dyn.add(k.split(/\$\{|['+]/)[0]); continue }
        if (/\.$/.test(k)) { dyn.add(k); continue }
        if (/_$/.test(k) || /^immo\.\d/.test(k) || k === 'immo.routes.x') { dyn.add(k); continue }   // Präfixe dynamischer Schlüssel, Gesetzesverweise (§ 551), Beispiel im Kommentar
        used.set(k, (used.get(k) || new Set()).add(path.relative(root, f)))
    }
}
const ref = loc.de
for (const [k, fs_] of used) {
    if (k.startsWith('immo.catalog.') || k.startsWith('immo.field.') || k.startsWith('immo.entity.') || k.startsWith('immo.area.')) continue // Rückfall auf Datenbanktext erlaubt
    // fehlt der Schlüssel in de oder en, ist es ein Fehler im Code; fehlt er nur in einer anderen Sprache, ist die Übersetzung offen
    for (const l of langs) if (!(k in loc[l])) { if (l === 'de' || l === 'en') { console.log(`FEHLT ${l}: ${k}  (${[...fs_][0]})`); bad++ } }
}
// Übersetzung offen: je Sprache die Zahl der Schlüssel, die de hat und die Sprache nicht (Rückfall zur Laufzeit: en). --strict macht daraus Fehler.
const strict = process.argv.includes('--strict')
const open_ = {}
for (const l of langs) {
    const miss = Object.keys(ref).filter(k => !(k in loc[l]))
    if (l === 'de' || !miss.length) continue
    open_[l] = miss
    if (l === 'en') { for (const k of miss) console.log(`LUECKE en: ${k}`); bad += miss.length }
    else if (strict) { for (const k of miss.slice(0, 20)) console.log(`LUECKE ${l}: ${k}`); bad += miss.length }
}
if (Object.keys(open_).length) {
    const prefixes = {}
    for (const m of Object.values(open_)) for (const k of m) { const p = k.split('.').slice(0, 3).join('.'); prefixes[p] = (prefixes[p] || 0) + 1 }
    console.log('UEBERSETZUNG OFFEN (Rückfall Englisch): ' + Object.entries(open_).map(([l, m]) => `${l} ${m.length}`).join(', '))
    console.log('  nach Bereich (Summe über alle Sprachen): ' + Object.entries(prefixes).sort((a, b) => b[1] - a[1]).slice(0, 12).map(([p, n]) => `${p} ${n}`).join(', '))
}
for (const l of langs) for (const k of Object.keys(loc[l])) if (!(k in ref)) { console.log(`UEBERZAEHLIG ${l}: ${k}`); bad++ }
// eindeutige Routen-Pfade je Sprache
for (const l of langs) { const seen = {}; for (const [k, v] of Object.entries(loc[l])) if (k.startsWith('immo.routes.')) { if (seen[v]) console.log(`HINWEIS Pfad gleich ${l}: ${k} und ${seen[v]} = ${v} (nur ein Fehler, wenn beide Routen ohne Kennung-Anhang stehen)`); seen[v] = k } }
// Platzhalter
for (const l of langs) for (const [k, v] of Object.entries(loc[l])) {
    if (typeof v !== 'string' || typeof ref[k] !== 'string') continue
    const ph = s => [...s.matchAll(/\{([a-z_0-9]+)\}/gi)].map(m => m[1]).sort().join(',')
    if (ph(v) !== ph(ref[k])) { console.log(`PLATZHALTER ${l}: ${k}: "${v}" <-> "${ref[k]}"`); bad++ }
}
// Kopien des Deutschen
const textKeys = Object.keys(ref).filter(k => typeof ref[k] === 'string' && ref[k].length > 12 && !k.startsWith('immo.routes'))
for (const l of langs) {
    if (l === 'de') continue
    const present = textKeys.filter(k => k in loc[l])
    const same = present.filter(k => loc[l][k] === ref[k]).length
    const share = same / Math.max(present.length, 1)
    console.log(`Kopieanteil ${l}: ${same}/${present.length} (${(share * 100).toFixed(1)} %)`)
    if (share > 0.15) { console.log(`KOPIE ${l}: zu viele deutsche Werte`); bad++ }
}
// unbenutzt
const unused = Object.keys(ref).filter(k => !used.has(k) && ![...dyn].some(p => k.startsWith(p)) && !k.startsWith('immo.routes.'))
if (unused.length) console.log(`HINWEIS ${unused.length} unbenutzte Schlüssel (Auswahl): ` + unused.slice(0, 25).join(', '))
console.log(`dynamische Präfixe: ${[...dyn].join(' ')}`)
console.log(`verwendete Schlüssel: ${used.size}, Schlüssel de: ${Object.keys(ref).length}, Fehler: ${bad}`)
process.exit(bad ? 1 : 0)
