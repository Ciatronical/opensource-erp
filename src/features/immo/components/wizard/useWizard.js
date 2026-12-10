// src/features/immo/components/wizard/useWizard.js
// Zustand und Aufrufe des Assistenten "Haus anlegen". Der Entwurf liegt in der Datenbank (startWizard / saveWizardStep /
// validateWizard / applyWizard); die Oberfläche hält nur die Eingaben je Schritt und speichert beim Weitergehen.

import { computed, reactive, ref } from 'vue'
import { immoStore } from '../../stores/immo.store.js'
import { catItems, ensureCatalog } from '../../composables/useImmoCatalog.js'

// Schritte der Oberfläche -> Schritt-Codes des Entwurfs (setup_steps_immo), die dabei gespeichert werden
export const WIZARD_STEPS = [
    { key: 'owner', icon: 'mdi-account-tie-outline', saves: [] },
    { key: 'plot', icon: 'mdi-map-outline', saves: ['plot'] },
    { key: 'building', icon: 'mdi-home-city-outline', saves: ['master'] },
    { key: 'units', icon: 'mdi-door', saves: ['units'] },
    { key: 'heating', icon: 'mdi-radiator', saves: ['heating', 'hot_water'] },
    { key: 'meters', icon: 'mdi-counter', saves: ['media', 'more_meters'] },
    { key: 'costs', icon: 'mdi-format-list-bulleted-type', saves: ['cost_types'] },
    { key: 'tenants', icon: 'mdi-account-key-outline', saves: [] },
    { key: 'summary', icon: 'mdi-clipboard-check-outline', saves: [] },
]

const clone = (x) => JSON.parse(JSON.stringify(x ?? null))
const obj = (x) => (x && typeof x === 'object' && !Array.isArray(x) ? x : {})   // PHP liefert leere Objekte als []

export function useWizard() {
    const store = immoStore()
    const lookups = reactive({ templates: [], drafts: [], building_types: [], tenure_types: [], heating_types: [], hot_water_kinds: [], occupancy: [], unit_types: [] })
    const loading = ref(false)
    const saving = ref(false)
    const draft = reactive({ id: null, revision: null, owner_id: null, template_code: null, name: '', effective_from: '', expired: false })
    const steps = reactive({ plot: {}, master: {}, units: [], heating: {}, hot_water: {}, media: [], more_meters: [], cost_types: [] })
    const template = ref(null)

    const asOptions = (res) => (res?.items || []).map(i => ({ value: i.key, title: i.label }))

    /** Alles, was der Start braucht, in einem Aufruf: Vorlagen, offene Entwürfe, Auswahllisten */
    async function loadStart() {
        loading.value = true
        try {
            const look = (entity) => ({ fn: 'entityLookup', payload: { entity, q: '', limit: 100 } })
            const res = await store.immoBatch([
                { fn: 'getSetupTemplates', payload: { mode: 'create_building' } },
                { fn: 'entityList', payload: { entity: 'setup_drafts_immo', filter: { is_completed: false }, limit: 20, sort: '-id' } },
                look('building_types_immo'), look('tenure_types_immo'), look('heating_types_immo'), look('hot_water_kinds_immo'),
                look('occupancy_statuses_immo'), look('unit_types_immo'),
            ])
            lookups.templates = res[0]?.templates || []
            lookups.drafts = (res[1]?.rows || []).map(r => ({ id: r.key, name: r.values?.name || r.label, step: r.values?.current_step_code }))
            lookups.building_types = asOptions(res[2]); lookups.tenure_types = asOptions(res[3]); lookups.heating_types = asOptions(res[4])
            lookups.hot_water_kinds = asOptions(res[5]); lookups.occupancy = asOptions(res[6]); lookups.unit_types = asOptions(res[7])
        } finally {
            loading.value = false
        }
    }

    function applyTemplate(def) {
        const d = obj(def)
        template.value = d
        steps.plot = { ...obj(d.plot) }; delete steps.plot.ask; delete steps.plot.parcels
        steps.master = { ...obj(d.building) }; delete steps.master.ask
        steps.units = (d.units || []).map(u => { const c = { ...u }; delete c.ask; return c })
        steps.heating = { ...obj(d.heating) }; delete steps.heating.ask
        steps.hot_water = { ...obj(d.hot_water) }
        steps.media = clone(d.media) || []
        steps.more_meters = clone(d.more_meters) || []
        steps.cost_types = clone(d.cost_types) || []
    }

    /** Entwurf anlegen (Eigentümer und Vorlage stehen danach fest) */
    async function start({ owner_id, template_code, effective_from, name }) {
        const tpl = lookups.templates.find(x => x.code === template_code)
        const res = await store.immoCall('startWizard', { mode: 'create_building', template_code: template_code || undefined, owner_id, effective_from: effective_from || undefined, name: name || undefined })
        Object.assign(draft, { id: res.draft_id, revision: res.revision, owner_id, template_code: template_code || null, name: name || tpl?.name || '', effective_from: effective_from || '', expired: false })
        applyTemplate(tpl?.definition)
        return res
    }

    /** Entwurf fortsetzen: Eingaben aus der Datenbank übernehmen */
    async function resume(draft_id) {
        const res = await store.immoCall('getWizard', { draft_id: Number(draft_id) })
        const d = res.draft || {}, x = res.details || {}
        Object.assign(draft, { id: d.id, revision: x.revision, owner_id: x.owner_id, template_code: x.template_code, name: d.name, effective_from: x.effective_from || '', expired: !!res.expired })
        applyTemplate(obj(d.payload).template)
        const saved = obj(obj(d.payload).steps)
        for (const k of Object.keys(steps)) if (saved[k] !== undefined) steps[k] = Array.isArray(steps[k]) ? (Array.isArray(saved[k]) ? saved[k] : []) : { ...obj(saved[k]) }
        return d.current_step_code
    }

    /** Schritte der Oberfläche speichern (je Entwurfs-Schritt ein Aufruf, Revision läuft mit) */
    async function save(step_key) {
        const def = WIZARD_STEPS.find(s => s.key === step_key)
        if (!def?.saves.length || !draft.id) return
        saving.value = true
        try {
            for (const code of def.saves) {
                const key = code === 'master' ? 'master' : code
                const res = await store.immoCall('saveWizardStep', { draft_id: draft.id, step: code, payload: await step_payload(code, key), expected_revision: draft.revision })
                draft.revision = res.revision
            }
        } finally {
            saving.value = false
        }
    }

    // Zusätzliche Zähler: die Datenbank verlangt je Messstelle eine eindeutige Kennung (key) und das Medium.
    // "kind" der Vorlage wird nur übernommen, wenn es eine Zählerklasse der Metadaten ist (meter_classes_immo); sonst ist es eine
    // freie Fachbezeichnung der Vorlage und wird nicht weitergegeben.
    async function keyed_meters(list) {
        await ensureCatalog('meter_classes_immo')
        const classes = new Set(catItems('meter_classes_immo').map(o => o.value))
        return (clone(list) || []).map(({ kind, ...m }, i) => ({
            ...m,
            ...(kind && classes.has(kind) ? { kind } : {}),
            key: m.key || m.code || `${String(m.medium_code || m.medium || 'ZS').toUpperCase().replace(/_/g, '')}-Z${i + 1}`,
            medium: m.medium || m.medium_code,
        }))
    }
    const step_payload = async (code, key) => code === 'more_meters' ? await keyed_meters(steps.more_meters) : (clone(steps[key]) ?? {})

    const validate = () => store.immoCall('validateWizard', { draft_id: draft.id })

    /** Vorschau: die ausführliche Fassung (setupBuilding mit dry_run), sonst nur die Prüfung des Entwurfs */
    async function preview() {
        const val = await validate()
        let rich = null
        if (val.valid) {
            try {
                rich = await store.immoCall('setupBuilding', { ...(await payload()), dry_run: true })
            } catch (e) {
                if (!e.isMissing) throw e   // fehlt die Funktion, bleibt es bei der Prüfung des Entwurfs
            }
        }
        const dry = val.valid ? await store.immoCall('applyWizard', { draft_id: draft.id, dry_run: true }) : null
        return { validation: val, rich, dry }
    }

    /** Nutzlast von setupBuilding aus den Eingaben (gleicher Aufbau, den die Datenbank aus dem Entwurf bildet) */
    async function payload() {
        const b = { ...clone(steps.master), units: clone(steps.units), media: clone(steps.media), heating: clone(steps.heating), hot_water: clone(steps.hot_water), more_meters: await keyed_meters(steps.more_meters), cost_types: clone(steps.cost_types) }
        return { tag: `wizard:${draft.id}`, owner_id: draft.owner_id, effective_from: draft.effective_from || undefined, plot: steps.plot?.name ? clone(steps.plot) : undefined, buildings: [b] }
    }

    const apply = () => store.immoCall('applyWizard', { draft_id: draft.id, dry_run: false })
    const reset = () => { Object.assign(draft, { id: null, revision: null, owner_id: null, template_code: null, name: '', effective_from: '', expired: false }); applyTemplate({}) }

    const unit_refs = computed(() => steps.units.map(u => ({ value: String(u.unit_no ?? u.name), title: u.name })))
    return { lookups, loading, saving, draft, steps, template, loadStart, start, resume, save, validate, preview, apply, reset, payload, unit_refs }
}
