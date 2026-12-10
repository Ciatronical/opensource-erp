// src/features/immo/composables/useImmoProcess.js

import { ref } from 'vue'
import { immoStore } from '../stores/immo.store.js'

/**
 * Vorgänge: Vorlagen und Schrittdefinitionen (Daten der Vorgangsmaschine), Symbole und Farben,
 * Ableitung der Eingabefelder eines Schritts aus den Verweisen der übrigen Schritte.
 */

export const STEP_ICONS = {
    input: 'mdi-form-textbox', decision: 'mdi-source-branch', document_in: 'mdi-file-upload-outline',
    document_out: 'mdi-file-document-edit-outline', dispatch: 'mdi-send-check-outline', deadline: 'mdi-calendar-clock-outline',
    check: 'mdi-scale-balance', payment: 'mdi-cash-fast', posting: 'mdi-book-open-page-variant-outline',
    ai_extract: 'mdi-creation-outline', notify: 'mdi-bell-outline', wait_external: 'mdi-timer-sand',
    sub_process: 'mdi-sitemap-outline', review: 'mdi-account-check-outline',
}

export const STATUS_ICONS = {
    open: 'mdi-circle-outline', in_progress: 'mdi-progress-clock', waiting: 'mdi-timer-sand', blocked: 'mdi-lock-outline',
    done: 'mdi-check-circle', skipped: 'mdi-debug-step-over', not_applicable: 'mdi-minus-circle-outline', failed: 'mdi-alert-circle-outline',
    cancelled: 'mdi-close-circle-outline',
}

export const STATUS_COLORS = {
    open: undefined, in_progress: 'primary', waiting: 'warning', blocked: 'error', done: 'success', skipped: undefined,
    not_applicable: undefined, failed: 'error', cancelled: undefined, planned: undefined, paused: 'warning',
}

export const PROCESS_FINAL = ['done', 'cancelled']
export const STEP_CLOSED = ['done', 'skipped', 'not_applicable', 'cancelled']

const templates = ref(null)
let templates_promise = null
const steps_cache = {}
let forms_promise = null

const TEMPLATE_COLUMNS = ['code', 'version', 'name', 'description', 'area_code', 'anchor_entity_type', 'legal_basis', 'default_due_days', 'is_published', 'active', 'sort']
const STEP_COLUMNS = ['template_version', 'step_no', 'code', 'name', 'description', 'step_kind_code', 'is_mandatory', 'form_code', 'letter_type_code', 'document_type_code',
    'rule_code', 'deadline_type_code', 'deadline_offset_days', 'deadline_anchor', 'target_function', 'assignee_role_code', 'sub_template_code', 'legal_ref',
    'deadline_rule_code', 'is_gate', 'result_map', 'applies_when', 'next_rules', 'depends_on', 'wait_event_code', 'emits_event_code', 'target_entity', 'for_each_path', 'auto_start_sub']

/** Alle Vorlagen (jeweils die neueste Fassung), einmal geladen */
export function loadTemplates(force = false) {
    if (templates.value && !force) return Promise.resolve(templates.value)
    if (!templates_promise || force) {
        templates_promise = immoStore().immoCall('entityList', { entity: 'process_templates_immo', limit: 500, columns: TEMPLATE_COLUMNS, sort: [{ column: 'sort', dir: 'asc' }] })
            .then(res => {
                const latest = {}
                for (const r of res.rows || []) {
                    const v = r.values
                    if (v.active === false || v.is_published === false) continue
                    if (!latest[v.code] || latest[v.code].version < v.version) latest[v.code] = { ...v, key: r.key }
                }
                templates.value = Object.values(latest).sort((a, b) => (a.sort ?? 0) - (b.sort ?? 0))
                return templates.value
            })
            .catch(e => { templates_promise = null; throw e })
    }
    return templates_promise
}

export function templateByCode(code) {
    return (templates.value || []).find(t => t.code === code) || null
}

/** Schrittdefinitionen einer Vorlagenfassung: Liste nach step_no */
export async function loadTemplateSteps(template_code, version) {
    const key = `${template_code}:${version || ''}`
    if (!steps_cache[key]) {
        const filter = [{ column: 'template_code', op: 'eq', value: template_code }]
        steps_cache[key] = immoStore().immoCall('entityList', { entity: 'process_template_steps_immo', limit: 500, filter, columns: STEP_COLUMNS, sort: [{ column: 'step_no', dir: 'asc' }] })
            .then(res => (res.rows || []).map(r => r.values).filter(v => !version || v.template_version === version))
            .catch(e => { delete steps_cache[key]; throw e })
    }
    return steps_cache[key]
}

/** Formulardefinitionen (Code -> {name, description, entity_type_code}) */
export function loadForms() {
    if (!forms_promise) {
        forms_promise = immoStore().immoCall('entityList', { entity: 'form_definitions_immo', limit: 500, columns: ['code', 'name', 'description', 'entity_type_code'] })
            .then(res => Object.fromEntries((res.rows || []).map(r => [r.values.code, r.values])))
            .catch(() => ({}))
    }
    return forms_promise
}

/** Pfade der Form <schritt>.<result|input>.<schlüssel> in einem beliebigen Wert (Bedingung, Karte, Text) sammeln */
function collectPaths(value, out) {
    if (value === null || value === undefined) return
    if (typeof value === 'string') {
        const m = value.match(/^([a-z0-9_]+)\.(result|input)\.([a-z0-9_.]+)$/i)
        if (m) out.push({ step: m[1], part: m[2], key: m[3].split('.')[0], value_type: null })
        return
    }
    if (Array.isArray(value)) { value.forEach(v => collectPaths(v, out)); return }
    if (typeof value === 'object') {
        if (typeof value.path === 'string') {
            const m = value.path.match(/^([a-z0-9_]+)\.(result|input)\.([a-z0-9_]+)/i)
            if (m) out.push({ step: m[1], part: m[2], key: m[3], value_type: typeof value.value })
        }
        for (const k in value) collectPaths(value[k], out)
    }
}

/**
 * Felder, die ein Schritt für spätere Schritte liefern muss (z. B. Zugangsdatum für eine Frist)
 *
 * @param {Object[]} steps - alle Schrittdefinitionen der Vorlage
 * @param {string} step_code
 * @return {Array<{part: 'input'|'result', key: string, kind: string, required: boolean}>}
 */
export function providedFields(steps, step_code) {
    const found = []
    for (const s of steps) {
        if (s.code === step_code) continue
        collectPaths(s.deadline_anchor, found)
        collectPaths(s.applies_when, found)
        collectPaths(s.result_map, found)
        collectPaths(s.for_each_path, found)
    }
    const map = new Map()
    for (const f of found) {
        if (f.step !== step_code) continue
        const id = `${f.part}.${f.key}`
        if (!map.has(id)) map.set(id, { part: f.part, key: f.key, kind: kindOfKey(f.key, f.value_type), required: false })
    }
    for (const s of steps) {
        if (typeof s.deadline_anchor === 'string' && map.has(s.deadline_anchor.split('.').slice(1, 3).join('.')) && s.deadline_anchor.startsWith(step_code + '.')) {
            map.get(s.deadline_anchor.split('.').slice(1, 3).join('.')).required = true
        }
    }
    return [...map.values()]
}

function kindOfKey(key, value_type) {
    if (value_type === 'boolean') return 'boolean'
    if (value_type === 'number') return 'number'
    if (/(_on|_date|_at)$/.test(key) || /^date/.test(key)) return 'date'
    if (/(_amount|_count|_total|_pct|^amount|^count)$/.test(key) || /^(amount|count)/.test(key)) return 'number'
    if (/^(is_|has_)/.test(key)) return 'boolean'
    return 'text'
}

/** Beschreibung einer Bedingung als Satz-Bausteine für „Wartet auf …“ (Schrittcode aus depends_on) */
export function dependencyCodes(step) {
    return Array.isArray(step?.depends_on) ? step.depends_on : []
}
