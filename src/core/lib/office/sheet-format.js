// src/core/lib/office/sheet-format.js
//
// Werte, Zahlenformate und Eingaben der Tabellen-Editoren: Anzeigetext nach
// Excel-Formatcode, Datumsrechnung, Auswertung getippter Eingaben (deutsch/englisch).
// Reines JS ohne Browser-APIs.

import * as XLSX from 'xlsx'
import { tokenize, joinTokens, cleanFunctionName } from './sheet-formula.js'

const SSF = XLSX.SSF

export const ERROR_CODES = ['#NULL!', '#DIV/0!', '#VALUE!', '#REF!', '#NAME?', '#NUM!', '#N/A']

/** Fehlerwert einer Zelle */
export function cellError(code) {
    return { error: code }
}

export function isError(value) {
    return value !== null && typeof value === 'object' && typeof value.error === 'string'
}

const isGerman = (locale) => String(locale || '').toLowerCase().startsWith('de')

/** Kurzes Datumsformat der Sprache (entspricht dem eingebauten Excel-Format 14) */
export function shortDateFormat(locale) {
    return isGerman(locale) ? 'dd.mm.yyyy' : 'm/d/yyyy'
}

// ─── Datum ───────────────────────────────────────────────────────────

const DAY_MS = 86400000
const EPOCH_1900 = Date.UTC(1899, 11, 30)

/** Datum (UTC-Bestandteile) → Excel-Seriennummer */
export function serialFromParts(year, month, day, hours = 0, minutes = 0, seconds = 0, date1904 = false) {
    const ms = Date.UTC(year, month - 1, day, hours, minutes, seconds) - EPOCH_1900
    return ms / DAY_MS - (date1904 ? 1462 : 0)
}

/** Seriennummer → { year, month, day, hours, minutes, seconds } */
export function partsFromSerial(serial, date1904 = false) {
    const total = Math.round((serial + (date1904 ? 1462 : 0)) * 86400)
    const days = Math.floor(total / 86400)
    const rest = total - days * 86400
    const d = new Date(EPOCH_1900 + days * DAY_MS)
    return {
        year: d.getUTCFullYear(), month: d.getUTCMonth() + 1, day: d.getUTCDate(),
        hours: Math.floor(rest / 3600), minutes: Math.floor((rest % 3600) / 60), seconds: rest % 60,
    }
}

const pad = (n, len = 2) => String(n).padStart(len, '0')

/** Seriennummer → ISO-Datum für ODS ("2026-12-24" oder mit Uhrzeit) */
export function isoFromSerial(serial, date1904 = false) {
    const p = partsFromSerial(serial, date1904)
    const date = pad(p.year, 4) + '-' + pad(p.month) + '-' + pad(p.day)
    if (Number.isInteger(serial)) return date
    return date + 'T' + pad(p.hours) + ':' + pad(p.minutes) + ':' + pad(p.seconds)
}

/** ISO-Datum (ODS "2026-12-24" oder "…T10:30:00") → Seriennummer oder null */
export function serialFromIso(text, date1904 = false) {
    const m = /^(-?\d{4,})-(\d{2})-(\d{2})(?:T(\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?)?$/.exec(text)
    if (!m) return null
    return serialFromParts(+m[1], +m[2], +m[3], +(m[4] || 0), +(m[5] || 0), +(m[6] || 0), date1904)
}

/** ODS-Zeitdauer "PT10H30M00S" → Anteil eines Tages */
export function dayFractionFromDuration(text) {
    const m = /^P(?:(\d+)D)?T?(?:(\d+)H)?(?:(\d+)M)?(?:(\d+(?:\.\d+)?)S)?$/.exec(text)
    if (!m) return null
    return ((+(m[1] || 0)) * 86400 + (+(m[2] || 0)) * 3600 + (+(m[3] || 0)) * 60 + (+(m[4] || 0))) / 86400
}

export function durationFromDayFraction(fraction) {
    const total = Math.round(fraction * 86400)
    const hours = Math.floor(total / 3600)
    return 'PT' + pad(hours) + 'H' + pad(Math.floor((total % 3600) / 60)) + 'M' + pad(total % 60) + 'S'
}

// ─── Anzeige ─────────────────────────────────────────────────────────

/** Ist der Formatcode ein Datums- oder Zeitformat? */
export function isDateFormat(fmt) {
    if (!fmt || fmt === 'General') return false
    try { return !!SSF.is_date(fmt) } catch { return false }
}

// Der Punkt zwischen Datumsteilen ("dd.mm.yyyy") gilt in SSF als Dezimalpunkt und löst einen Fehler aus
function escapeDateDots(fmt) {
    let out = ''
    let quoted = false
    let bracket = false
    for (let i = 0; i < fmt.length; i++) {
        const ch = fmt[i]
        if (ch === '"') quoted = !quoted
        else if (ch === '[') bracket = true
        else if (ch === ']') bracket = false
        if (ch === '.' && !quoted && !bracket && fmt[i - 1] !== '\\') {
            // Sekundenbruchteile ("ss.00") bleiben
            if (/[sS]$/.test(out) && fmt[i + 1] === '0') { out += ch; continue }
            out += '\\.'
            continue
        }
        out += ch
    }
    return out
}

/** Abschnitt eines Formatcodes, der für Text gilt („pos;neg;null;Text“ oder ein einzelner Abschnitt mit @), sonst '' */
function textSection(fmt) {
    const parts = []
    let part = ''
    let quoted = false
    for (const ch of fmt) {
        if (ch === '"') quoted = !quoted
        if (ch === ';' && !quoted) { parts.push(part); part = '' } else part += ch
    }
    parts.push(part)
    const last = parts.length === 4 ? parts[3] : parts.length === 1 ? parts[0] : ''
    return last.replace(/"[^"]*"/g, '').includes('@') ? last : ''
}

function swapSeparators(text) {
    return text.replace(/[.,]/g, (ch) => (ch === '.' ? ',' : '.'))
}

/**
 * Wert nach Excel-Formatcode als Text, wie die Zelle angezeigt wird.
 *
 * @param {*} value Zahl, Text, Wahrheitswert, Fehler oder null
 * @param {string|null} fmt Excel-Formatcode (null = Standard)
 * @param {{ date1904?: boolean, locale?: string }} [options]
 */
export function formatValue(value, fmt, options = {}) {
    const { date1904 = false, locale = 'en' } = options
    if (value === null || value === undefined) return ''
    if (isError(value)) return value.error
    if (typeof value === 'boolean') return isGerman(locale) ? (value ? 'WAHR' : 'FALSCH') : (value ? 'TRUE' : 'FALSE')
    if (typeof value === 'string') {
        // Text-Abschnitt mit festem Zusatz („"Nr. "@“): selten, aber dann gehört er zur Anzeige
        if (fmt && /"[^"]+"/.test(textSection(fmt))) {
            try { return SSF.format(fmt, value) } catch { /* unten: der Text selbst */ }
        }
        return value
    }
    if (!Number.isFinite(value)) return '#NUM!'
    const code = fmt && fmt !== 'General' ? fmt : 'General'
    const date = code !== 'General' && isDateFormat(code)
    let text
    try {
        text = SSF.format(date ? escapeDateDots(code) : code, value, { date1904 })
    } catch {
        try { text = SSF.format('General', value) } catch { text = String(value) }
        if (date) return '#'.repeat(10)
    }
    if (date && /^[#]+$/.test(text)) return text
    if (!date && isGerman(locale) && /^[-+()\s\d.,%€$A-Za-z"']*$/.test(text)) text = swapSeparators(text)
    return text
}

// ─── Eingabe ─────────────────────────────────────────────────────────

const GERMAN_FUNCTIONS = {
    SUMME: 'SUM', MITTELWERT: 'AVERAGE', WENN: 'IF', ANZAHL: 'COUNT', ANZAHL2: 'COUNTA', RUNDEN: 'ROUND',
    HEUTE: 'TODAY', JETZT: 'NOW', UND: 'AND', ODER: 'OR', NICHT: 'NOT', SVERWEIS: 'VLOOKUP', WVERWEIS: 'HLOOKUP',
    ZÄHLENWENN: 'COUNTIF', SUMMEWENN: 'SUMIF', WENNFEHLER: 'IFERROR', VERKETTEN: 'CONCATENATE', LÄNGE: 'LEN',
    GROSS: 'UPPER', KLEIN: 'LOWER', LINKS: 'LEFT', RECHTS: 'RIGHT', TEIL: 'MID', WURZEL: 'SQRT', POTENZ: 'POWER',
    ABRUNDEN: 'ROUNDDOWN', AUFRUNDEN: 'ROUNDUP', GANZZAHL: 'INT', REST: 'MOD', JAHR: 'YEAR', MONAT: 'MONTH',
    TAG: 'DAY', DATUM: 'DATE', ZUFALLSZAHL: 'RAND', WAHR: 'TRUE', FALSCH: 'FALSE', INDEX: 'INDEX', VERGLEICH: 'MATCH',
    SUMMENPRODUKT: 'SUMPRODUCT', PRODUKT: 'PRODUCT', BETRAG: 'ABS', ISTZAHL: 'ISNUMBER', ISTTEXT: 'ISTEXT',
    ISTLEER: 'ISBLANK', ISTFEHLER: 'ISERROR', WECHSELN: 'SUBSTITUTE', GLÄTTEN: 'TRIM', TEXT: 'TEXT', WERT: 'VALUE',
    MEDIAN: 'MEDIAN', ZEILE: 'ROW', SPALTE: 'COLUMN', WOCHENTAG: 'WEEKDAY', IDENTISCH: 'EXACT', FINDEN: 'FIND',
}

/** Datum aus getipptem Text: { serial, hint } oder null */
function parseDateText(text, locale, date1904) {
    const german = isGerman(locale)
    let m
    let y, mo, d
    let rest = ''
    if ((m = /^(\d{4})-(\d{1,2})-(\d{1,2})(?:[ T](.+))?$/.exec(text))) {
        y = +m[1]; mo = +m[2]; d = +m[3]; rest = m[4] || ''
    } else if (german && (m = /^(\d{1,2})\.(\d{1,2})\.(\d{2}|\d{4})?(?:\s+(.+))?$/.exec(text))) {
        d = +m[1]; mo = +m[2]; y = m[3] == null ? new Date().getFullYear() : +m[3]; if (m[3] && m[3].length === 2) y += y < 30 ? 2000 : 1900
        rest = m[4] || ''
    } else if (!german && (m = /^(\d{1,2})\/(\d{1,2})(?:\/(\d{2}|\d{4}))?(?:\s+(.+))?$/.exec(text))) {
        mo = +m[1]; d = +m[2]; y = m[3] == null ? new Date().getFullYear() : +m[3]; if (m[3] && m[3].length === 2) y += y < 30 ? 2000 : 1900
        rest = m[4] || ''
    } else {
        return null
    }
    if (mo < 1 || mo > 12 || d < 1 || d > new Date(Date.UTC(y, mo, 0)).getUTCDate()) return null
    let h = 0; let mi = 0; let s = 0
    if (rest) {
        const t = /^(\d{1,2}):(\d{2})(?::(\d{2}))?$/.exec(rest.trim())
        if (!t || +t[1] > 23 || +t[2] > 59) return null
        h = +t[1]; mi = +t[2]; s = +(t[3] || 0)
    }
    return { serial: serialFromParts(y, mo, d, h, mi, s, date1904), hint: rest ? 'datetime' : 'date' }
}

function parseNumberText(text, locale) {
    const german = isGerman(locale)
    const re = german
        ? /^[+-]?(?:\d{1,3}(?:\.\d{3})+|\d+)?(?:,\d+)?(?:[eE][+-]?\d+)?$/
        : /^[+-]?(?:\d{1,3}(?:,\d{3})+|\d+)?(?:\.\d+)?(?:[eE][+-]?\d+)?$/
    if (!re.test(text) || !/\d/.test(text)) return null
    const plain = german ? text.replace(/\./g, '').replace(',', '.') : text.replace(/,/g, '')
    const value = Number(plain)
    return Number.isFinite(value) ? value : null
}

/**
 * Formeltext aus der Eingabe in die einheitliche Schreibweise bringen:
 * Funktionsnamen und Bezüge groß, ";" als Trenner angenommen (bei deutscher
 * Sprache dann mit Dezimalkomma), deutsche Funktionsnamen der häufigsten Funktionen.
 *
 * @param {string} body Formel ohne "="
 */
export function normalizeFormulaInput(body, locale = 'en') {
    let tokens = tokenize(body)
    const hasSemicolon = tokens.some((t) => t.type === 'op' && t.text === ';')
        && !body.includes('{')
    if (hasSemicolon) {
        if (isGerman(locale)) {
            // Dezimalkommas zuerst umsetzen: Solange das Semikolon noch Trenner ist, sind Kommas zwischen Ziffern Dezimalzeichen
            tokens = tokenize(body.replace(/("(?:[^"]|"")*")|(\d),(\d)/g, (all, str, a, b) => (str ? str : a + '.' + b)))
        }
        tokens = tokens.map((t) => (t.type === 'op' && t.text === ';' ? { ...t, text: ',' } : t))
    }
    return joinTokens(tokens.map((t) => {
        if (t.type === 'func' || t.type === 'bool') {
            const up = t.text.toUpperCase()
            const mapped = isGerman(locale) && GERMAN_FUNCTIONS[up] ? GERMAN_FUNCTIONS[up] : up
            return { ...t, text: mapped }
        }
        if (t.type === 'ref') {
            const cut = t.ref.sheetRaw == null ? 0 : t.ref.sheetRaw.length + 1
            return { ...t, text: t.text.slice(0, cut) + t.text.slice(cut).toUpperCase() }
        }
        return t
    }))
}

/**
 * Getippte Eingabe auswerten.
 *
 * @param {string} text Eingabe wie getippt
 * @param {{ locale?: string, date1904?: boolean }} [options]
 * @returns {{ kind: 'empty' } | { kind: 'formula', formula: string } | { kind: 'text'|'number'|'bool'|'date', value: *, hint?: string }}
 *   hint: 'date' | 'datetime' | 'time' | 'percent' | 'currency:€' … — gewünschtes Zahlenformat, falls die Zelle noch keines hat
 */
export function parseInput(text, options = {}) {
    const { locale = 'en', date1904 = false } = options
    if (text == null || text === '') return { kind: 'empty' }
    if (text.startsWith("'")) return { kind: 'text', value: text.slice(1) }
    if (text.startsWith('=') && text.length > 1) return { kind: 'formula', formula: normalizeFormulaInput(text.slice(1), locale) }
    const trimmed = text.trim()
    if (trimmed === '') return { kind: 'text', value: text }
    if (/^(true|wahr)$/i.test(trimmed)) return { kind: 'bool', value: true }
    if (/^(false|falsch)$/i.test(trimmed)) return { kind: 'bool', value: false }
    const plain = parseNumberText(trimmed, locale)
    if (plain !== null) return { kind: 'number', value: plain }
    let m = /^(.+?)\s*%$/.exec(trimmed)
    if (m) {
        const v = parseNumberText(m[1], locale)
        if (v !== null) return { kind: 'number', value: Math.round(v * 1e12) / 1e12 / 100, hint: /[.,]\d/.test(m[1]) ? 'percent2' : 'percent' }
    }
    m = /^(?:([€$])\s*(.+)|(.+?)\s*([€$]|EUR))$/.exec(trimmed)
    if (m) {
        const v = parseNumberText((m[2] ?? m[3]).trim(), locale)
        const symbol = m[1] || (m[4] === 'EUR' ? '€' : m[4])
        if (v !== null) return { kind: 'number', value: v, hint: 'currency:' + symbol }
    }
    const date = parseDateText(trimmed, locale, date1904)
    if (date) return { kind: 'date', value: date.serial, hint: date.hint }
    m = /^(\d{1,2}):(\d{2})(?::(\d{2}))?$/.exec(trimmed)
    if (m && +m[1] < 24 && +m[2] < 60) return { kind: 'date', value: (+m[1] * 3600 + +m[2] * 60 + +(m[3] || 0)) / 86400, hint: 'time' }
    return { kind: 'text', value: text }
}

/** Zahlenformat (Excel-Code) zu einem Eingabehinweis aus parseInput */
export function formatForHint(hint, locale = 'en') {
    if (hint === 'date') return shortDateFormat(locale)
    if (hint === 'datetime') return shortDateFormat(locale) + ' hh:mm'
    if (hint === 'time') return 'hh:mm:ss'
    if (hint === 'percent') return '0%'
    if (hint === 'percent2') return '0.00%'
    if (hint && hint.startsWith('currency:')) return '#,##0.00 "' + hint.slice(9) + '"'
    return null
}

/** Name einer Funktion ohne Herstellervorsatz (für Prüfungen der Unterstützung) */
export { cleanFunctionName }
