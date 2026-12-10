// src/features/immo/composables/useImmoFormat.js

import i18n from '@/i18n/index.js'
import { immoStore } from '../stores/immo.store.js'

/**
 * Bezeichnungen und Formatierung der Immoabrechnung
 *
 * Bezeichnungen von Tabellen, Spalten und Katalogwerten kommen aus der Datenbank (deutsch);
 * die Oberfläche übersetzt über immo.entity.<tabelle>, immo.field.<tabelle>.<spalte>,
 * immo.catalog.<tabelle>.<code>, immo.area.<code> und fällt auf den Text der Datenbank zurück.
 */

/** EINE Hilfsfunktion: Schlüssel übersetzen, sonst Rückfall */
export function immoLabel(key, fallback = '') {
    const g = i18n.global
    return g.te(key) ? g.t(key) : (fallback || '')
}

export const entityLabel = (entity, fallback) => immoLabel(`immo.entity.${entity}`, fallback || entity)
/**
 * Technische Tabellennamen aus Datenbanktexten entfernen: "(parties_immo)" entfällt, "aus regions_immo" wird zum
 * Namen der Tabelle ("aus Regionen").
 */
export function untech(text) {
    if (!text) return text
    return String(text)
        .replace(/\s*\(\s*[a-z][a-z0-9_]*_immo\s*\)/g, '')
        .replace(/\b([a-z][a-z0-9]*(?:_[a-z0-9]+)*_immo)\b/g, (m, t) => {
            let n = ''
            try { n = immoStore().entityInfo(t)?.name || '' } catch { /* Store noch nicht bereit */ }
            return entityLabel(t, n || t.replace(/_immo$/, '').replace(/_/g, ' '))
        })
}

const cap = (w) => w.charAt(0).toUpperCase() + w.slice(1)

/**
 * Spalten ohne Kommentar bekommen von der Datenbank eine englische Rückfallbezeichnung ("Received On", "Zipcode").
 * Erkennt diese Form und übersetzt Wort für Wort über immo.word.<wort>; alles andere bleibt unverändert.
 */
function genericLabel(column, label) {
    const base = String(column).replace(/_(code|id)$/, '')
    if (!label || label !== base.split('_').map(cap).join(' ')) return label
    if (i18n.global.te(`immo.word.${base}`)) return i18n.global.t(`immo.word.${base}`)
    const words = base.split('_').filter(w => w !== 'is').map(w => immoLabel(`immo.word.${w}`, cap(w)))
    if (!words.length) return label
    return cap(words.join(' ').replace(/\s+/g, ' ').trim())
}

export const fieldLabel = (entity, column, fallback) => {
    const key = `immo.field.${entity}.${column}`
    return i18n.global.te(key) ? i18n.global.t(key) : untech(genericLabel(column, fallback || column))
}

/**
 * Hilfetext zu einer Spalte aus dem Kommentar der Datenbank (nur deutsch vorhanden).
 * Doppelt zur Bezeichnung, technische Verweise "(parties_immo)" und "NULL" werden entfernt; leer = kein Hinweis.
 */
export function fieldHelp(entity, column, label, help) {
    const key = `immo.field_help.${entity}.${column}`
    if (i18n.global.te(key)) return i18n.global.t(key)
    if (!help || locale() !== 'de') return ''
    const norm = (x) => String(x).toLowerCase().replace(/[\s.:*]+$/g, '').trim()
    let h = String(help).trim()
    h = untech(h)
    const l = String(label || '').replace(/\s*\*$/, '')
    if (l && norm(h).startsWith(norm(l))) h = h.slice(l.length).replace(/^[\s,;:–-]+/, '')
    h = h.replace(/\s*\([^()]*(_immo|\.id\b|\bemployee\b|\bproject\b|\bdepartment\b|\bregions\b|\bTrigger\b|\bDB\b)[^()]*\)/gi, '')
    h = h.replace(/\b\w+_immo\b/g, '').replace(/\bNULL\s*=\s*/g, 'leer = ').replace(/\bNULL\b/g, 'leer')
    h = h.replace(/^\((.*)\)$/, '$1').replace(/\s+/g, ' ').replace(/[\s,;:]+$/, '').trim()
    if (!h || norm(h) === norm(l)) return ''
    return cap(h)
}
export const catalogLabel = (table, code, fallback) => immoLabel(`immo.catalog.${table}.${code}`, fallback ?? String(code ?? ''))
export const areaLabel = (code, fallback) => immoLabel(`immo.area.${code}`, fallback || code)

function locale() {
    const l = i18n.global.locale
    return (typeof l === 'string' ? l : l?.value) || 'de'
}

/** ISO-Datum (JJJJ-MM-TT) nach Sprache */
export function formatDate(value) {
    if (!value) return ''
    const d = new Date(String(value).length <= 10 ? value + 'T00:00:00' : value)
    return isNaN(d) ? String(value) : new Intl.DateTimeFormat(locale()).format(d)
}

export function formatDateTime(value) {
    if (!value) return ''
    const d = new Date(value)
    return isNaN(d) ? String(value) : new Intl.DateTimeFormat(locale(), { dateStyle: 'short', timeStyle: 'short' }).format(d)
}

export function formatMoney(value, currency = 'EUR') {
    if (value === null || value === undefined || value === '') return ''
    const n = Number(value)
    return isNaN(n) ? String(value) : new Intl.NumberFormat(locale(), { style: 'currency', currency }).format(n)
}

export function formatNumber(value, digits = 2) {
    if (value === null || value === undefined || value === '') return ''
    const n = Number(value)
    return isNaN(n) ? String(value) : new Intl.NumberFormat(locale(), { maximumFractionDigits: digits }).format(n)
}

export function formatPercent(value) {
    if (value === null || value === undefined || value === '') return ''
    const n = Number(value)
    return isNaN(n) ? String(value) : new Intl.NumberFormat(locale(), { maximumFractionDigits: 4 }).format(n) + ' %'
}

/**
 * Anzeigewert einer Zelle nach Spaltenart
 *
 * @param {Object} column - Spalte aus den Metadaten
 * @param {*} value
 * @param {Object} labels - labels der Zeile (Klartext für Kataloge und Verweise)
 */
export function formatValue(column, value, labels = {}, entity = '') {
    if (value === null || value === undefined || value === '') return ''
    switch (column.kind) {
        case 'date': return formatDate(value)
        case 'datetime': return formatDateTime(value)
        case 'money': return formatMoney(value)
        case 'number': return formatNumber(value)
        case 'percent': return formatPercent(value)
        case 'boolean': return i18n.global.t(value ? 'immo.yes' : 'immo.no')
        case 'json': case 'list': return Array.isArray(value) ? value.join(', ') : JSON.stringify(value)
        case 'choice': {
            const table = column.ref?.entity
            return table ? catalogLabel(table, value, labels[column.name] ?? String(value)) : (labels[column.name] ?? String(value))
        }
        case 'reference': return labels[column.name] ?? ('#' + value)
        default: return String(value)
    }
}

/** Ziel einer Suche/Verknüpfung als Route-Objekt (kein Pfad-String) */
export function immoEntityRoute(entity, id) {
    const named = {
        parties_immo: 'immo-party', owners_immo: 'immo-owner', plots_immo: 'immo-plot',
        buildings_immo: 'immo-building', units_immo: 'immo-unit', processes_immo: 'immo-process',
        // Fachansichten der Bereiche (Verträge, Zähler, Geld, Dokumente, Ankauf und Finanzen)
        contracts_immo: 'immo-contract', rent_increases_immo: 'immo-rent-increase', meter_points_immo: 'immo-meter-point',
        reading_rounds_immo: 'immo-reading-round', documents_immo: 'immo-document', communications_immo: 'immo-letter',
        loans_immo: 'immo-loan', prospects_immo: 'immo-prospect',
    }
    // Bezeichnungen, die der Server als Art liefert (contract, meter_point …), führen zur selben Fachansicht
    const alias = { contract: 'contracts_immo', rent_increase: 'rent_increases_immo', meter_point: 'meter_points_immo', document: 'documents_immo', communication: 'communications_immo', loan: 'loans_immo', prospect: 'prospects_immo' }
    entity = alias[entity] || entity
    if (named[entity]) return { name: named[entity], params: { id: String(id) } }
    return { name: 'immo-record', params: { entity, id: String(id) } }
}

/** Ziel eines Treffers der globalen Suche: {entity, key} */
export function searchHitRoute(hit) {
    return immoEntityRoute(hit.entity, hit.key)
}
