// src/features/immo/components/finance/finance-util.js
// Kleine Helfer der Bereiche Ankauf, Finanzen und Betrieb (keine Fachlogik: gerechnet wird in der Datenbank)

/** Zahl oder null (leere Eingabe, Text, Komma als Dezimaltrenner) */
export function num(value) {
    if (value === null || value === undefined || value === '') return null
    const n = typeof value === 'number' ? value : Number(String(value).replace(',', '.'))
    return Number.isFinite(n) ? n : null
}

/** Objekt ohne leere Werte (null, '', undefined) */
export function compact(obj) {
    return Object.fromEntries(Object.entries(obj).filter(([, v]) => v !== null && v !== undefined && v !== ''))
}

/** Heutiges Datum als JJJJ-MM-TT (lokale Zeit) */
export function today() {
    const d = new Date()
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
}

/** Datum plus Tage (JJJJ-MM-TT) */
export function addDays(iso, days) {
    const d = new Date((iso || today()) + 'T00:00:00')
    d.setDate(d.getDate() + days)
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
}

/** Tage von heute bis zum Datum (negativ = vorbei) */
export function daysUntil(iso) {
    if (!iso) return null
    const a = new Date(today() + 'T00:00:00')
    const b = new Date(String(iso).slice(0, 10) + 'T00:00:00')
    return Math.round((b - a) / 86400000)
}

/** Ampel aus Zustandscodes der Datenbank (overdue/due/upcoming ...) */
export function stateDot(state) {
    if (['overdue', 'red', 'urgent', 'expired', 'exceeded', 'blocking'].includes(state)) return 'red'
    if (['due', 'yellow', 'soon', 'warning', 'near_limit', 'check', 'unknown'].includes(state)) return 'yellow'
    if (['upcoming', 'green', 'ok', 'done', 'watching', 'valid'].includes(state)) return 'green'
    return ''
}

/** Verzögert eine Funktion (Live-Rechnung) */
export function debounce(fn, ms = 400) {
    let timer = null
    const wrapped = (...args) => { clearTimeout(timer); timer = setTimeout(() => fn(...args), ms) }
    wrapped.cancel = () => clearTimeout(timer)
    return wrapped
}

/** Datei (Blob) herunterladen, z. B. CSV-Export */
export function downloadText(name, text, type = 'text/csv;charset=utf-8') {
    const blob = new Blob(['﻿' + text], { type })
    const a = document.createElement('a')
    a.href = URL.createObjectURL(blob)
    a.download = name
    document.body.appendChild(a)
    a.click()
    a.remove()
    setTimeout(() => URL.revokeObjectURL(a.href), 1000)
}

/** Zeilen als CSV (Semikolon, Anführungszeichen) */
export function toCsv(header, rows) {
    const q = v => `"${String(v ?? '').replace(/"/g, '""')}"`
    return [header, ...rows].map(r => r.map(q).join(';')).join('\n')
}
