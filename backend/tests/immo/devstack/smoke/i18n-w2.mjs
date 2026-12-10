// Prüfung der Übersetzungen der Bereiche Zähler, Ankauf/Finanzen/Betrieb und Dokumente/Schriftverkehr (Kürzel w2).
// Aufruf: node backend/tests/immo/devstack/smoke/i18n-w2.mjs [--areas=meters,finance,documents] [--strict]
// check_i18n.mjs liest nur src/features/immo/locales/; hier werden ALLE Sprachdateien des Moduls (auch die je Bereich) zusammengeführt.
// Je Sprache: fehlende benutzte Schlüssel, geänderte Platzhalter, verbotene Zeichen ("|", "@"), Anteil unübersetzter (mit dem Deutschen/Englischen identischer) Texte.
// Ausgang 1 mit --strict, wenn irgendeine Sprache etwas fehlt; sonst nur Bericht (Pflichtschlüssel de/en immer geprüft).
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../../../..')
const mod = path.join(root, 'src/features/immo')
const args = Object.fromEntries(process.argv.slice(2).map(a => { const [k, v] = a.replace(/^--/, '').split('='); return [k, v ?? true] }))
const areas = args.areas ? String(args.areas).split(',') : ['meters', 'finance', 'documents']
const LANGS = 'cs da de en es et fi fr it lt lv nb nl pl pt ro ru sv tr uk zh'.split(' ')
const flat = (o, p = '', out = {}) => { for (const [k, v] of Object.entries(o)) { const kk = p ? p + '.' + k : k; if (v && typeof v === 'object') flat(v, kk, out); else out[kk] = v } return out }
const walkDirs = d => fs.readdirSync(d, { withFileTypes: true }).flatMap(e => e.isDirectory() ? walkDirs(path.join(d, e.name)) : [path.join(d, e.name)])
const localeFiles = walkDirs(mod).filter(f => /\/locales\/[a-z]{2}\.json$/.test(f))
const loc = Object.fromEntries(LANGS.map(l => [l, {}]))
for (const f of localeFiles) { const l = path.basename(f, '.json'); if (loc[l]) Object.assign(loc[l], flat(JSON.parse(fs.readFileSync(f, 'utf8')))) }
let failures = 0
for (const area of areas) {
    const files = [...walkDirs(path.join(mod, 'views', area)), ...walkDirs(path.join(mod, 'components', area))].filter(f => /\.(vue|js)$/.test(f) && !/\/locales\//.test(f))
    const used = new Set(), prefixes = new Set()
    for (const f of files) {
        const s = fs.readFileSync(f, 'utf8')
        for (const m of s.matchAll(/(['"`])(immo\.[A-Za-z0-9_.${}\-]*?)\1/g)) {
            const k = m[2]
            if (k.includes('${')) { prefixes.add(k.split('${')[0]); continue }
            if (k.endsWith('.')) { if (k !== 'immo.round.') prefixes.add(k); continue }   // immo.round. ist ein Routenname-Präfix
            if (/^immo\.(catalog|field|entity|area|word|field_help)\./.test(k)) continue
            if (/^immo\.(documents\.review\.conf_|round\.)/.test(k)) continue   // Funktionsnamen im Quelltext, keine Schlüssel
            used.add(k)
        }
    }
    prefixes.delete('immo.round.')   // Routenname-Präfix, kein Textschlüssel
    const own = Object.keys(loc.de).filter(k => localeFiles.some(f => f.includes(`/views/${area}/`)) && k.startsWith('immo.' + area + '.'))
    console.log(`\n== ${area}: ${used.size} feste Schlüssel im Code, ${prefixes.size} Schlüsselfamilien, ${own.length} Texte in de`)
    const missDe = [...used].filter(k => !(k in loc.de)), missEn = [...used].filter(k => !(k in loc.en))
    if (missDe.length || missEn.length) { failures++; console.log(`FEHLER de/en fehlen: ${[...new Set([...missDe, ...missEn])].slice(0, 12).join(' ')}`) }
    const noFamily = [...prefixes].filter(p => !Object.keys(loc.de).some(k => k.startsWith(p)))
    if (noFamily.length) { failures++; console.log(`FEHLER Schlüsselfamilien ohne Einträge: ${noFamily.join(' ')}`) }
    for (const l of LANGS) {
        if (l === 'de') continue
        const missing = [...used].filter(k => !(k in loc[l]))
        const famMissing = Object.keys(loc.de).filter(k => [...prefixes].some(p => k.startsWith(p)) && !(k in loc[l]))
        const ph = x => (String(x).match(/\{\w+\}/g) || []).sort().join()
        const badPh = Object.entries(loc[l]).filter(([k, v]) => k.startsWith('immo.' + area + '.') && typeof loc.de[k] === 'string' && ph(v) !== ph(loc.de[k]))
        const badCh = Object.entries(loc[l]).filter(([k, v]) => k.startsWith('immo.' + area + '.') && !k.startsWith('immo.routes') && /[|@]/.test(String(v)))
        const mine = Object.keys(loc.de).filter(k => k.startsWith('immo.' + area + '.'))
        const same = l === 'en' ? 0 : mine.filter(k => k in loc[l] && loc[l][k] === loc.de[k] && String(loc.de[k]).length > 12).length
        const total = mine.length
        const miss = missing.length + famMissing.length
        if (badPh.length || badCh.length) failures++
        if (miss || badPh.length || badCh.length || same > total * 0.1) console.log(`${l}: fehlen ${miss}/${total}, Platzhalterfehler ${badPh.length}, verbotene Zeichen ${badCh.length}, wie deutsch ${same}${badPh.length ? '  z. B. ' + badPh[0][0] : ''}`)
        if (miss && args.strict) failures++
    }
}
console.log(failures ? `\nFEHLER: ${failures}` : '\nÜbersetzungen der geprüften Bereiche vollständig')
process.exit(failures ? 1 : 0)
