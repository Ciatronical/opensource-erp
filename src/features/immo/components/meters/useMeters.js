import './meters-buttons.css'
// src/features/immo/components/meters/useMeters.js
// Hilfen des Bereichs Zähler: Baum umordnen, Eichfrist, Hinweise, Belege hoch- und herunterladen.

import axios from 'axios'
import { immoStore, ImmoError } from '../../stores/immo.store.js'
import { immoLabel } from '../../composables/useImmoFormat.js'

/** Entitätsarten der Dokumentverknüpfung (so nennt sie die Dokumentenschicht) */
export const LINK_POINT = 'meter_point'
export const LINK_DEVICE = 'meter_device'

const ICONS = {
    electricity: 'mdi-flash-outline', gas: 'mdi-fire', lpg: 'mdi-gas-cylinder', oil: 'mdi-barrel', pellets: 'mdi-pine-tree', wood_chips: 'mdi-pine-tree',
    district_heat: 'mdi-radiator', heat: 'mdi-thermometer-lines', water_cold: 'mdi-water-outline', water_hot: 'mdi-water-thermometer-outline',
    sewage: 'mdi-water-pump', waste: 'mdi-delete-outline',
}
export const mediumIcon = (code) => ICONS[code] || 'mdi-counter'

/** Alle Knoten eines Baums flach (mit Vorfahr), in Anzeigereihenfolge */
export function flattenTree(nodes, parent = null, out = []) {
    for (const n of nodes || []) {
        out.push({ node: n, parent })
        flattenTree(n.children, n, out)
    }
    return out
}

/**
 * Anzeigebaum: Die Datenbank hängt Hauptzähler und Unterzähler als Posten unter die virtuelle Rest-Messstelle.
 * Für den Hausverwalter ist es natürlicher, den Hauptzähler oben zu zeigen, die Unterzähler darunter und den Rest daneben.
 * Umgeordnet wird nur, wenn genau ein Posten positiv ist und alle anderen negativ (Hauptzähler minus Unterzähler);
 * jeder andere Aufbau bleibt, wie er gespeichert ist.
 */
export function presentationTree(nodes) {
    return (nodes || []).map(reorder)
}
function reorder(node) {
    const kids = (node.children || [])
    const is_rest = node.point?.point_kind_code === 'virtual' && kids.length >= 2
    const pos = kids.filter(k => Number(k.coefficient) > 0)
    const neg = kids.filter(k => Number(k.coefficient) < 0)
    if (is_rest && pos.length === 1 && neg.length === kids.length - 1 && Number(pos[0].coefficient) === 1) {
        const main = pos[0]
        const rest = { ...node, children: [], as_rest: true, rest_terms: kids }
        return { ...main, children: [...(main.children || []).map(reorder), ...neg.map(k => ({ ...reorder(k), shown_coefficient: k.coefficient })), rest] }
    }
    return { ...node, children: kids.map(reorder) }
}

/** Zustand der Eichfrist eines Geräts zum Stichtag: expired | soon | ok | unknown */
export function calibrationState(device, on = new Date(), soon_months = 12) {
    const until = device?.calibration_valid_until
    if (!until) return { state: 'unknown', until: null }
    const d = new Date(until + 'T00:00:00')
    const t = new Date(on)
    if (d < t) return { state: 'expired', until }
    const lim = new Date(t); lim.setMonth(lim.getMonth() + soon_months)
    return { state: d <= lim ? 'soon' : 'ok', until }
}

/** Erklärung eines Befundcodes der Verbrauchsberechnung (Rückfall: der Code selbst) */
export const findingText = (code) => immoLabel(`immo.meters.finding.${code}`, String(code).replace(/_/g, ' '))

/** Schweregrad -> Farbe/Symbol */
export const SEVERITY = {
    blocking: { color: 'error', icon: 'mdi-alert-octagon-outline' },
    warning: { color: 'warning', icon: 'mdi-alert-outline' },
    info: { color: 'info', icon: 'mdi-information-outline' },
}

/** Datum als JJJJ-MM-TT (lokal) */
export const isoDate = (d = new Date()) => {
    const x = new Date(d)
    return `${x.getFullYear()}-${String(x.getMonth() + 1).padStart(2, '0')}-${String(x.getDate()).padStart(2, '0')}`
}
export const addDays = (iso, n) => { const d = new Date(iso + 'T00:00:00'); d.setDate(d.getDate() + n); return isoDate(d) }
export const daysBetween = (a, b) => Math.round((new Date(b + 'T00:00:00') - new Date(a + 'T00:00:00')) / 86400000)

/** Zahl aus Eingabe mit Komma oder Punkt; leer/ungültig = null */
export function parseNumber(text) {
    if (text === null || text === undefined || text === '') return null
    if (typeof text === 'number') return Number.isFinite(text) ? text : null
    const s = String(text).trim().replace(/\s/g, '')
    const n = /,/.test(s) && /\./.test(s) ? Number(s.replace(/\./g, '').replace(',', '.')) : Number(s.replace(',', '.'))
    return Number.isFinite(n) ? n : null
}

/**
 * Datei als Beleg hochladen (immoDocumentUpload, multipart)
 *
 * @param {File} file
 * @param {Object} payload - document_type_code, title, doc_date, links[{entity_type, entity_id}]
 * @return {Promise<{document_id:number, duplicate:boolean}>}
 */
export async function uploadMeterDocument(file, payload) {
    const form = new FormData()
    form.append('action', 'immoDocumentUpload')
    form.append('file', file)
    form.append('payload', JSON.stringify(payload))
    let res
    try {
        res = await axios.post('/api/immo/', form)
    } catch (e) {
        throw new ImmoError(e?.response?.data?.text || 'IMMO_NETWORK', e?.response?.data?.payload?.message || e?.message, e?.response?.data?.payload?.params)
    }
    if (!res.data?.success) throw new ImmoError(res.data?.text || 'IMMO_INTERNAL', res.data?.payload?.message, res.data?.payload?.params)
    return res.data.payload?.results || {}
}

/** Beleg laden; liefert einen Blob (Vorschau inline, Download als Anhang) */
export async function fetchDocumentBlob(document_id, disposition = 'inline') {
    const res = await axios.post('/api/immo/', { action: 'immoDocumentDownload', document_id, disposition }, { responseType: 'blob' })
    return res.data
}

/** Beleg speichern (Browser-Download) */
export async function saveDocument(doc) {
    try {
        const blob = await fetchDocumentBlob(doc.id, 'attachment')
        const url = URL.createObjectURL(blob)
        const a = document.createElement('a')
        a.href = url
        a.download = doc.original_name || doc.title || `document-${doc.id}`
        a.click()
        URL.revokeObjectURL(url)
    } catch {
        immoStore().showError({ code: 'IMMO_FILE_MISSING' })
    }
}

/** Zeigt die Vorschau (Bild oder PDF) im Browser: Art aus dem Typ des Belegs */
export const previewKind = (mime) => (/^image\//.test(mime || '') ? 'image' : /pdf$/.test(mime || '') ? 'pdf' : /^text\//.test(mime || '') ? 'text' : null)

const UNIT_SYMBOLS = { kwh: 'kWh', mwh: 'MWh', gj: 'GJ', kw: 'kW', m3: 'm³', m2: 'm²', l: 'l', kg: 'kg', t: 't', m3_per_h: 'm³/h', celsius: '°C', percent: '%', permille: '‰' }
/** Kurzzeichen einer Einheit (kWh, m³ …); unbekannte Einheiten erscheinen mit ihrem Code */
export const unitSymbol = (code) => UNIT_SYMBOLS[code] || (code || '')

/** Jahre von-bis zu [{year, from, to}] (volle Kalenderjahre) */
export function yearRanges(last_year, count) {
    const out = []
    for (let y = last_year; y > last_year - count; y--) out.push({ year: y, from: `${y}-01-01`, to: `${y}-12-31` })
    return out
}

/** Ableseweisen: was der Verwalter wählt, und was daraus an Ableseart und Herkunft in die Datenbank geht */
export const READ_MODES = [
    { key: 'manual', reading_kind_code: 'read', source_code: 'manual', icon: 'mdi-eye-outline' },
    { key: 'tenant', reading_kind_code: 'read', source_code: 'tenant', icon: 'mdi-account-outline' },
    { key: 'remote', reading_kind_code: 'read', source_code: 'remote', icon: 'mdi-wifi' },
    { key: 'estimated', reading_kind_code: 'estimated', source_code: 'estimate', icon: 'mdi-chart-bell-curve' },
    { key: 'interim', reading_kind_code: 'interim_tenant', source_code: 'manual', icon: 'mdi-account-switch-outline' },
]
export const readMode = (key) => READ_MODES.find(m => m.key === key) || READ_MODES[0]
