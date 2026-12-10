// Schlüsselprüfung des Bereichs Finanzen/Ankauf/Betrieb (Kürzel u4): jeder in den Dateien benutzte Schlüssel muss in de und en vorkommen
// (zusammen mit den übrigen Sprachdateien des Moduls); Routen- und Reiter-Schlüssel müssen in allen Sprachen stehen.
// Aufruf: node backend/tests/immo/devstack/smoke/finance-i18n.mjs     Ausgang: 0 = sauber
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../../../..')
const immo = path.join(root, 'src/features/immo')
const flat = (o, p = '', out = {}) => { for (const [k, v] of Object.entries(o)) { const kk = p ? p + '.' + k : k; if (v && typeof v === 'object') flat(v, kk, out); else out[kk] = v } return out }
const walk = d => fs.readdirSync(d, { withFileTypes: true }).flatMap(e => (e.isDirectory() ? walk(path.join(d, e.name)) : [path.join(d, e.name)]))
const localeFiles = walk(immo).filter(f => /\/locales\/[a-z]{2}\.json$/.test(f))
const keysOf = lang => Object.assign({}, ...localeFiles.filter(f => f.endsWith(`/${lang}.json`)).map(f => flat(JSON.parse(fs.readFileSync(f, 'utf8')))))
const have = { de: keysOf('de'), en: keysOf('en') }
const files = [...walk(path.join(immo, 'components/finance')), ...walk(path.join(immo, 'views/finance'))].filter(f => f.endsWith('.vue'))
let bad = 0
const used = new Set()
const dynamic = new Set()
for (const f of files) {
    const s = fs.readFileSync(f, 'utf8')
    for (const m of s.matchAll(/\b(?:t|te|immoLabel)\(\s*['"`](immo\.[A-Za-z0-9_.]+)(\$\{)?/g)) (m[2] ? dynamic : used).add(m[1])
    for (const m of s.matchAll(/['"](immo\.finance\.[A-Za-z0-9_.]+)['"]/g)) used.add(m[1])
}
for (const k of [...used].sort()) for (const l of ['de', 'en']) if (!(k in have[l])) { bad++; console.log(`FEHLT ${l}: ${k}`) }
// dynamische Schlüssel: mindestens ein Eintrag je Präfix
for (const k of dynamic) if (!Object.keys(have.de).some(x => x.startsWith(k))) { bad++; console.log(`FEHLT de (dynamisch): ${k}…`) }
// Routen und Reiter in allen Sprachen
for (const f of localeFiles.filter(f => f.includes('views/finance/'))) {
    const d = flat(JSON.parse(fs.readFileSync(f, 'utf8')))
    for (const k of ['acquisition', 'prospect', 'finance', 'loan', 'operations', 'handover']) if (!d[`immo.routes.${k}`]) { bad++; console.log(`FEHLT Route ${k}: ${path.basename(f)}`) }
    for (const k of ['acquisition', 'finance', 'operations']) if (!d[`immo.nav.${k}`]) { bad++; console.log(`FEHLT Reiter ${k}: ${path.basename(f)}`) }
}
// Platzhalter und verbotene Zeichen
for (const lang of ['de', 'en']) for (const [k, v] of Object.entries(have[lang])) if (k.startsWith('immo.finance.') && /[|@]/.test(v)) { bad++; console.log(`ZEICHEN ${lang}: ${k}`) }
// gleiche Platzhalter in de und en
for (const [k, v] of Object.entries(have.de)) if (k.startsWith('immo.finance.') && have.en[k]) {
    const ph = s => [...s.matchAll(/\{(\w+)\}/g)].map(m => m[1]).sort().join(',')
    if (ph(v) !== ph(have.en[k])) { bad++; console.log(`PLATZHALTER ${k}: de {${ph(v)}} en {${ph(have.en[k])}}`) }
}
const unused = Object.keys(have.de).filter(k => k.startsWith('immo.finance.') && !used.has(k) && ![...dynamic].some(d => k.startsWith(d)))
console.log(`${used.size} Schlüssel benutzt, ${dynamic.size} dynamische Präfixe, ${bad} Fehler, ${unused.length} ungenutzte Schlüssel`)
if (unused.length) console.log('Ungenutzt: ' + unused.join(' '))
process.exit(bad ? 1 : 0)
