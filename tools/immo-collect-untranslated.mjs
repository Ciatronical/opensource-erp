#!/usr/bin/env node
// Gibt je Sprache die englischen Immo-Texte aus, die noch übersetzt werden müssen und im
// Übersetzungsspeicher fehlen. Ergebnis: <speicher-verzeichnis>/todo/<sprache>.json
// Format: { "<englischer Text>": "<deutscher Text desselben Schlüssels>" } (Deutsch als Massstab)
// Aufruf: node tools/immo-collect-untranslated.mjs <speicher-verzeichnis>
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const LANGS = 'cs da es et fi fr it lt lv nb nl pl pt ro ru sv tr uk zh'.split(' ')
const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', 'src', 'features', 'immo')
const root = process.env.IMMO_ROOT ? path.resolve(process.env.IMMO_ROOT) : ROOT
const memDir = process.argv[2]
if (!memDir) {
  console.error('Aufruf: node tools/immo-collect-untranslated.mjs <speicher-verzeichnis>')
  process.exit(1)
}
function findLocaleDirs(dir, out = []) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    if (!e.isDirectory()) continue
    const p = path.join(dir, e.name)
    if (e.name === 'locales' && fs.existsSync(path.join(p, 'en.json'))) out.push(p)
    else findLocaleDirs(p, out)
  }
  return out.sort()
}
function flat(o, p = [], r = new Map()) {
  for (const k of Object.keys(o)) {
    const v = o[k]
    if (v && typeof v === 'object') flat(v, [...p, k], r)
    else r.set([...p, k].join('\u0001'), v)
  }
  return r
}
/** Texte, die in jeder Sprache gleich bleiben dürfen */
function invariant(v) {
  if (typeof v !== 'string') return true
  const s = v.replace(/\{[^{}]*\}/g, '').replace(/&[#\w]+;/g, '')
  if (!/\p{L}/u.test(s)) return true // Zahlen, Zeichen, reine Platzhalter
  if (/^\s*(OK|ok)\s*$/.test(s)) return true
  if (/^\s*§/.test(s)) return true
  if (/^@:[\w.]+$/.test(v.trim())) return true // reiner Verweis
  return false
}
const readJson = (f) => JSON.parse(fs.readFileSync(f, 'utf8'))
const dirs = findLocaleDirs(root)
fs.mkdirSync(path.join(memDir, 'todo'), { recursive: true })
for (const lang of LANGS) {
  const mf = path.join(memDir, lang + '.json')
  const memory = fs.existsSync(mf) ? readJson(mf) : {}
  const todo = {}
  let all = 0
  const seen = new Set()
  for (const dir of dirs) {
    const en = flat(readJson(path.join(dir, 'en.json')))
    const de = fs.existsSync(path.join(dir, 'de.json')) ? flat(readJson(path.join(dir, 'de.json'))) : new Map()
    const cf = path.join(dir, lang + '.json')
    const cur = fs.existsSync(cf) ? flat(readJson(cf)) : new Map()
    for (const [k, ev] of en) {
      if (k.split('\u0001').includes('routes')) continue
      if (invariant(ev)) continue
      const c = cur.get(k)
      if (c !== undefined && c !== ev) continue
      if (!seen.has(ev)) {
        seen.add(ev)
        all++
      }
      if (memory[ev] === undefined && todo[ev] === undefined) todo[ev] = de.get(k) ?? ''
    }
  }
  fs.writeFileSync(path.join(memDir, 'todo', lang + '.json'), JSON.stringify(todo, null, 2) + '\n')
  console.log(`${lang}: offen ${Object.keys(todo).length} von ${all} zu übersetzenden Texten`)
}
