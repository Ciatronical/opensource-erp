// src/features/immo/components/documents/documents.lib.js
/**
 * Hilfen des Bereichs Dokumente, KI-Auslesung und Schriftverkehr
 *
 * Nur Aufbereitung für die Anzeige und der Transport der Dateien; Fachlogik liegt in der Datenbank.
 */
import axios from 'axios'
import './documents-touch.css'
import { ImmoError, immoStore } from '../../stores/immo.store.js'
import { loadEntityTypes } from '../../composables/useImmoRefs.js'

/** Reihenfolge der Bezugsarten in der Auswahl (bevorzugt vorn; weitere folgen alphabetisch) */
export const PREFERRED_LINK_TYPES = ['building', 'unit', 'contract', 'meter_point', 'meter_device', 'loan', 'owner', 'plot', 'party', 'supply_contract', 'settlement', 'insurance_policy', 'energy_certificate']

/** Stufen des Fließbands je Dokument */
export const FLOW_STEPS = ['uploaded', 'extracting', 'proposal', 'done']

/**
 * Stufe des Fließbands aus Dokument- und Auslesungszustand
 *
 * @param {string} document_status status_code des Dokuments
 * @param {string} [extraction_status] status_code der letzten Auslesung
 * @return {{ index: number, error: boolean, archived: boolean }}
 */
export function flowState(document_status, extraction_status = '') {
    if (document_status === 'error') return { index: 1, error: true, archived: false }
    if (document_status === 'archived') return { index: 3, error: false, archived: true }
    if (document_status === 'confirmed' || ['applied'].includes(extraction_status)) return { index: 3, error: false, archived: false }
    if (['proposed', 'in_review', 'partially_applied'].includes(extraction_status) || document_status === 'extracted') return { index: 2, error: false, archived: false }
    if (['extracting', 'classifying'].includes(document_status)) return { index: 1, error: false, archived: false }
    return { index: 0, error: false, archived: false }
}

/** Dateiart aus dem MIME-Typ */
export const isPdf = (mime) => /pdf/i.test(mime || '')
export const isImage = (mime) => /^image\//i.test(mime || '')
export const isText = (mime) => /^text\/plain/i.test(mime || '')
export const isXml = (mime, name = '') => /xml/i.test(mime || '') || /\.xml$/i.test(name || '')

/** Dateigröße lesbar (KB/MB) */
export function fileSize(bytes) {
    const n = Number(bytes)
    if (!n) return ''
    if (n < 1024) return `${n} B`
    if (n < 1048576) return `${(n / 1024).toFixed(0)} KB`
    return `${(n / 1048576).toFixed(1)} MB`
}

/**
 * Datei hochladen (multipart, immoDocumentUpload)
 *
 * @param {File} file
 * @param {Object} payload document_type_code, title, owner_id, doc_date, main_entity_type, main_entity_id, links[]
 * @return {Promise<{document_id:number, duplicate:boolean}>}
 * @throws {ImmoError}
 */
export async function uploadDocument(file, payload = {}) {
    const form = new FormData()
    form.append('action', 'immoDocumentUpload')
    form.append('file', file)
    form.append('payload', JSON.stringify(payload))
    let res
    try {
        res = await axios.post('/api/immo/', form)
    } catch (e) {
        const d = e?.response?.data
        throw new ImmoError(d?.text || 'IMMO_NETWORK', d?.payload?.message, d?.payload?.params)
    }
    if (!res.data?.success) throw new ImmoError(res.data?.text || 'IMMO_INTERNAL', res.data?.payload?.message, res.data?.payload?.params)
    return res.data.payload?.results || {}
}

/** Datei eines Dokuments als Blob holen (inline: nur PDF/Bild/Text, sonst Anhang) */
export async function fetchDocumentBlob(document_id, disposition = 'inline') {
    const res = await axios.post('/api/immo/', { action: 'immoDocumentDownload', document_id, disposition }, { responseType: 'blob' })
    return res.data
}

/** Datei speichern lassen (Anhang) */
export async function saveDocumentFile(doc) {
    const blob = await fetchDocumentBlob(doc.id, 'attachment')
    const url = URL.createObjectURL(blob)
    const a = document.createElement('a')
    a.href = url
    a.download = doc.original_name || doc.title || `document-${doc.id}`
    a.click()
    URL.revokeObjectURL(url)
}

/** Bezugsarten (Entitätstypen mit allow_documents), bevorzugte zuerst; einmal geladen */
let link_types_promise = null
export function loadLinkTypes() {
    if (!link_types_promise) {
        link_types_promise = Promise.all([
            loadEntityTypes(),
            immoStore().immoCall('entityList', { entity: 'entity_types_immo', limit: 500, columns: ['code', 'name', 'table_name', 'allow_documents'], filter: [{ column: 'allow_documents', op: 'eq', value: true }] }),
        ]).then(([, res]) => {
            const rows = (res.rows || []).map(r => ({ code: r.values.code, name: r.values.name, table_name: r.values.table_name }))
            const rank = (c) => { const i = PREFERRED_LINK_TYPES.indexOf(c); return i < 0 ? 999 : i }
            return rows.sort((a, b) => rank(a.code) - rank(b.code) || a.name.localeCompare(b.name))
        }).catch(e => { link_types_promise = null; throw e })
    }
    return link_types_promise
}

/**
 * Text eines Schreibens für die Anzeige zerlegen, ohne HTML zu übernehmen
 *
 * Absätze und Zeilenumbrüche bleiben, alle übrigen Tags entfallen, Platzhalter <%code%> werden als eigene Stücke markiert.
 *
 * @param {string} html Text vom Server (HTML-sicher gerendert, mit <%code%>)
 * @return {Array<Array<{text?: string, placeholder?: string}>>} Absätze mit Stücken
 */
export function letterParagraphs(html) {
    if (!html) return []
    const marked = String(html)
        .replace(/<%((?:block:)?[a-z0-9_]+)%>/gi, (_m, code) => `\u0001${code}\u0002`)
        .replace(/<br\s*\/?>/gi, '\n')
        .replace(/<p[\s>]/gi, m => '\n\n' + m)
        .replace(/<\/(p|div|li|h[1-6])>/gi, '\n\n')
    const doc = new DOMParser().parseFromString(marked, 'text/html')
    const text = doc.body.textContent || ''
    return text.split(/\n{2,}/).map(p => p.replace(/^\n+|\n+$/g, '')).filter(p => p.length).map(p => {
        const parts = []
        const re = /\u0001([^\u0002]+)\u0002/g
        let last = 0
        let m
        while ((m = re.exec(p))) {
            if (m.index > last) parts.push({ text: p.slice(last, m.index) })
            parts.push({ placeholder: m[1] })
            last = m.index + m[0].length
        }
        if (last < p.length) parts.push({ text: p.slice(last) })
        return parts
    })
}

/** Text eines Schreibens als einfacher Text (für Bearbeitungsfelder) */
export function letterPlainText(html) {
    return letterParagraphs(html).map(par => par.map(s => s.placeholder ? `<%${s.placeholder}%>` : s.text).join('')).join('\n\n')
}

/** Einfachen Text zurück in Absätze (HTML-maskiert), Platzhalter bleiben erhalten */
export function letterToHtml(text) {
    const esc = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
    return String(text || '').split(/\n{2,}/).filter(p => p.trim().length).map(p => {
        if (/^\s*<%block:[a-z0-9_]+%>\s*$/i.test(p)) return p.trim()   // Textbaustein steht für sich (bringt eigene Absätze mit)
        const safe = esc(p).replace(/&lt;%((?:block:)?[a-z0-9_]+)%&gt;/gi, '<%$1%>').replace(/\n/g, '<br>')
        return `<p>${safe}</p>`
    }).join('')
}

/**
 * Strukturierte E-Rechnung (XML nach UN/CEFACT CII oder UBL) im Browser lesen – ohne KI
 *
 * @param {string} xml Dateiinhalt
 * @return {Object|null} Daten für immoEinvoicePropose { vendor, invoice, amounts, positions, customer_no, ... } oder null
 */
export function parseEinvoiceXml(xml) {
    let doc
    try { doc = new DOMParser().parseFromString(xml, 'application/xml') } catch { return null }
    if (!doc || doc.getElementsByTagName('parsererror').length) return null
    const all = (node, name) => Array.from(node.getElementsByTagName('*')).filter(e => e.localName === name)
    const first = (node, name) => all(node, name)[0] || null
    const txt = (node, name) => (node && first(node, name)?.textContent || '').trim() || null
    const child = (node, name) => Array.from(node?.children || []).find(e => e.localName === name) || null
    const date = (s) => {
        if (!s) return null
        const d = String(s).trim()
        return /^\d{8}$/.test(d) ? `${d.slice(0, 4)}-${d.slice(4, 6)}-${d.slice(6, 8)}` : d.slice(0, 10)
    }
    const root = doc.documentElement
    if (root.localName === 'CrossIndustryInvoice') {
        const head = first(root, 'ExchangedDocument')
        const trade = first(root, 'ApplicableHeaderTradeAgreement')
        const settle = first(root, 'ApplicableHeaderTradeSettlement')
        const sum = first(root, 'SpecifiedTradeSettlementHeaderMonetarySummation')
        const seller = child(trade, 'SellerTradeParty')
        const period = first(root, 'BillingSpecifiedPeriod')
        const positions = all(root, 'IncludedSupplyChainTradeLineItem').map(li => ({
            description: txt(li, 'Name'),
            quantity: txt(li, 'BilledQuantity'),
            unit: first(li, 'BilledQuantity')?.getAttribute('unitCode') || null,
            unit_price: txt(first(li, 'NetPriceProductTradePrice') || li, 'ChargeAmount'),
            net_amount: txt(li, 'LineTotalAmount'),
            tax_rate: txt(li, 'RateApplicablePercent'),
        }))
        return {
            vendor: { name: txt(seller, 'Name') },
            invoice: {
                number: txt(head, 'ID'),
                date: date(txt(first(head, 'IssueDateTime') || head, 'DateTimeString')),
                service_from: date(txt(first(period || root, 'StartDateTime') || period, 'DateTimeString')),
                service_to: date(txt(first(period || root, 'EndDateTime') || period, 'DateTimeString')),
            },
            amounts: { net: txt(sum, 'TaxBasisTotalAmount'), tax: txt(sum, 'TaxTotalAmount'), gross: txt(sum, 'GrandTotalAmount'), tax_rate: txt(settle, 'RateApplicablePercent') },
            positions,
        }
    }
    if (root.localName === 'Invoice') {
        const supplier = first(root, 'AccountingSupplierParty')
        const total = first(root, 'LegalMonetaryTotal')
        const period = first(root, 'InvoicePeriod')
        const positions = all(root, 'InvoiceLine').map(li => ({
            description: txt(li, 'Name') || txt(li, 'Description'),
            quantity: txt(li, 'InvoicedQuantity'),
            unit: first(li, 'InvoicedQuantity')?.getAttribute('unitCode') || null,
            unit_price: txt(first(li, 'Price'), 'PriceAmount'),
            net_amount: txt(li, 'LineExtensionAmount'),
            tax_rate: txt(li, 'Percent'),
        }))
        return {
            vendor: { name: txt(first(supplier || root, 'PartyName'), 'Name') || txt(supplier, 'RegistrationName') },
            invoice: { number: (child(root, 'ID')?.textContent || '').trim() || null, date: date(txt(root, 'IssueDate')), service_from: date(txt(period, 'StartDate')), service_to: date(txt(period, 'EndDate')) },
            amounts: { net: txt(total, 'TaxExclusiveAmount'), tax: txt(first(root, 'TaxTotal'), 'TaxAmount'), gross: txt(total, 'PayableAmount') || txt(total, 'TaxInclusiveAmount'), tax_rate: txt(first(root, 'TaxCategory'), 'Percent') },
            positions,
        }
    }
    return null
}

/**
 * Dokumente nach Titel oder Dateiname suchen (für Auswahlfelder)
 *
 * entityLookup filtert Dokumente nicht nach dem Suchtext, deshalb die allgemeine Liste mit Suche.
 *
 * @param {string} q Suchtext
 * @param {number} [limit] Höchstzahl der Treffer
 * @return {Promise<Array<{key: number, label: string}>>}
 */
export async function searchDocuments(q, limit = 15) {
    const payload = { entity: 'documents_immo', limit, columns: ['title', 'original_name'], sort: [{ column: 'id', dir: 'desc' }] }
    if (q) payload.search = q
    const res = await immoStore().immoCall('entityList', payload)
    return (res.rows || []).map(r => ({ key: r.key, label: r.values.title || r.values.original_name || r.label || `#${r.key}` }))
}
