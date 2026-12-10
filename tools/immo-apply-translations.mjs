#!/usr/bin/env node
// Spielt Übersetzungen aus einem Übersetzungsspeicher in die Immo-Locale-Dateien ein.
// Aufruf: node tools/immo-apply-translations.mjs <speicher-verzeichnis> [--dry-run]
// Speicher: <verzeichnis>/<sprache>.json = { "<englischer Text>": "<Übersetzung>" }
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const LANGS = 'cs da es et fi fr it lt lv nb nl pl pt ro ru sv tr uk zh'.split(' ')
const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', 'src', 'features', 'immo')

const args = process.argv.slice(2)
const dry = args.includes('--dry-run')
const memDir = args.find((a) => !a.startsWith('--'))
const root = process.env.IMMO_ROOT ? path.resolve(process.env.IMMO_ROOT) : ROOT
if (!memDir) {
  console.error('Aufruf: node tools/immo-apply-translations.mjs <speicher-verzeichnis> [--dry-run]')
  process.exit(1)
}

/** Alle Ordner mit einer en.json unterhalb von root, die "locales" heissen. */
export function findLocaleDirs(dir, out = []) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    if (!e.isDirectory()) continue
    const p = path.join(dir, e.name)
    if (e.name === 'locales' && fs.existsSync(path.join(p, 'en.json'))) out.push(p)
    else findLocaleDirs(p, out)
  }
  return out.sort()
}

/** Verschachteltes Objekt -> flache Liste [pfad[], wert] */
function flatten(o, p = [], r = []) {
  for (const k of Object.keys(o)) {
    const v = o[k]
    if (v && typeof v === 'object') flatten(v, [...p, k], r)
    else r.push([[...p, k], v])
  }
  return r
}
function getPath(o, p) {
  for (const k of p) {
    if (o == null || typeof o !== 'object') return undefined
    o = o[k]
  }
  return o
}
function setPath(o, p, v) {
  for (let i = 0; i < p.length - 1; i++) o = o[p[i]] ??= {}
  o[p[p.length - 1]] = v
}
const placeholders = (s) => (String(s).match(/\{[^{}]*\}/g) || []).sort().join(',')
const pipes = (s) => (String(s).match(/\|/g) || []).length
const links = (s) => (String(s).match(/@[.:][a-zA-Z]?:?[\w.]+/g) || []).sort().join(',')
const entities = (s) => (String(s).match(/&[#\w]+;/g) || []).sort().join(',')
const newlines = (s) => (String(s).match(/\n/g) || []).length
function checkEntry(en, tr) {
  if (typeof tr !== 'string' || tr.trim() === '') return 'leer'
  if (placeholders(en) !== placeholders(tr)) return `Platzhalter abweichend (${placeholders(en)} <> ${placeholders(tr)})`
  if (pipes(en) !== pipes(tr)) return `Anzahl "|" abweichend (${pipes(en)} <> ${pipes(tr)})`
  if (links(en) !== links(tr)) return 'Verweise (@:) abweichend'
  if (entities(en) !== entities(tr)) return 'HTML-Entitäten abweichend'
  if (newlines(en) !== newlines(tr)) return 'Zeilenumbrüche abweichend'
  return null
}

const readJson = (f) => JSON.parse(fs.readFileSync(f, 'utf8'))
const dirs = findLocaleDirs(root)
let totalErr = 0
for (const lang of LANGS) {
  const memFile = path.join(memDir, lang + '.json')
  const memory = fs.existsSync(memFile) ? readJson(memFile) : {}
  const stat = { gesetzt: 0, englisch: 0, unveraendert: 0, fehler: 0, dateien: 0, neu: 0 }
  for (const dir of dirs) {
    const enText = fs.readFileSync(path.join(dir, 'en.json'), 'utf8')
    const en = JSON.parse(enText)
    const indent = (enText.match(/^\n?\{\n( +|\t)/) || [])[1] || '    '
    const file = path.join(dir, lang + '.json')
    const exists = fs.existsSync(file)
    const cur = exists ? readJson(file) : {}
    const out = {}
    for (const [p, enVal] of flatten(en)) {
      const curVal = getPath(cur, p)
      let val = curVal
      const isRoutes = p.includes('routes')
      if (isRoutes) {
        if (val !== undefined) setPath(out, p, val)
        else setPath(out, p, enVal)
        continue
      }
      if (curVal === undefined || curVal === enVal) {
        const tr = memory[enVal]
        if (tr === undefined) {
          stat.englisch++
          val = enVal
        } else {
          const err = checkEntry(enVal, tr)
          if (err) {
            stat.fehler++
            totalErr++
            console.log(`  FEHLER ${lang} ${path.relative(root, dir)} ${p.join('.')}: ${err} — übersprungen`)
            val = enVal
          } else {
            stat.gesetzt++
            val = tr
          }
        }
      } else stat.unveraendert++
      setPath(out, p, val)
    }
    // Schlüssel, die nur in der Sprachdatei stehen, hinten anhängen (nichts verlieren)
    for (const [p, v] of flatten(cur)) if (getPath(en, p) === undefined) setPath(out, p, v)
    const text = JSON.stringify(out, null, indent) + '\n'
    const old = exists ? fs.readFileSync(file, 'utf8') : null
    if (old !== text) {
      stat.dateien++
      if (!exists) stat.neu++
      if (!dry) fs.writeFileSync(file, text)
    }
  }
  console.log(
    `${lang}: gesetzt ${stat.gesetzt} / weiterhin englisch ${stat.englisch} / unverändert ${stat.unveraendert}` +
      (stat.fehler ? ` / fehlerhaft ${stat.fehler}` : '') +
      ` — Dateien ${dry ? 'zu ändern' : 'geändert'}: ${stat.dateien}${stat.neu ? ` (davon neu: ${stat.neu})` : ''}`,
  )
}
console.log(dry ? 'Trockenlauf — nichts geschrieben.' : 'Fertig.')
process.exit(totalErr ? 2 : 0)
