// src/features/immo/components/dashboard/useDashboard.js
// Daten der Startseite: ALLE Karten in EINEM immoBatch-Aufruf. Der Batch ist "alles oder nichts"; fehlt eine Fachfunktion
// (IMMO_FUNCTION_UNKNOWN, noch nicht ausgerollt), nennt der Fehler sie, sie wird aus der Liste genommen und der Aufruf wiederholt.
// Im Normalfall bleibt es bei einem einzigen Aufruf. Fehlende Funktionen stehen danach in `missing`.

import { reactive, ref } from 'vue'
import { immoStore } from '../../stores/immo.store.js'

// Fehlende Fachfunktionen merkt sich die Sitzung; sie werden nicht bei jedem Öffnen erneut versucht
// (zusätzlich 10 Minuten in sessionStorage, damit ein Neuladen der Seite nicht erneut probiert)
const KEY = 'immo_dashboard_missing'
const known_missing = new Set()
try {
    const saved = JSON.parse(sessionStorage.getItem(KEY) || 'null')
    if (saved && Date.now() - saved.at < 600000) saved.fns.forEach(f => known_missing.add(f))
} catch { /* kein Speicher */ }
const remember = () => { try { sessionStorage.setItem(KEY, JSON.stringify({ at: Date.now(), fns: [...known_missing] })) } catch { /* ignorieren */ } }

// key -> Aktion + Nutzlast; owner_id (gewählter Eigentümer) wirkt nur dort, wo die Antwort ihn kennt
const calls = (owner_id) => [
    { key: 'today', fn: 'immo_process_today', payload: {} },
    { key: 'reminders', fn: 'immoRemindersList', payload: {} },
    { key: 'clarifications', fn: 'immoClarificationsList', payload: {} },
    { key: 'dunning', fn: 'immo_api_dunning_proposals', payload: {} },
    { key: 'inbox', fn: 'immo_api_payment_inbox', payload: {} },
    { key: 'extractions', fn: 'entityList', payload: { entity: 'ai_extractions_immo', filter: { status_code: ['proposed', 'in_review'] }, limit: 1 } },
    { key: 'potential', fn: 'getRentPotential', payload: {} },
    { key: 'open_items', fn: 'immo_api_open_items', payload: {} },
    { key: 'radar', fn: 'getImmoLoanFixRadar', payload: {} },
    { key: 'tariff', fn: 'getTariffOverview', payload: {} },
    ...(owner_id ? [{ key: 'kpis', fn: 'getImmoKpis', payload: { entity_type: 'owner', entity_id: Number(owner_id) } }] : []),
]

export function useDashboard() {
    const store = immoStore()
    const loading = ref(false)
    const error = ref(null)
    const data = reactive({})
    const missing = ref([])
    const loaded = ref(false)

    async function load() {
        loading.value = true
        error.value = null
        const gone = [...known_missing].map(fn => calls(store.owner_id).find(c => c.fn === fn)?.key).filter(Boolean)
        let list = calls(store.owner_id).filter(c => !known_missing.has(c.fn))
        try {
            for (let round = 0; round < 12; round++) {
                try {
                    const res = await store.immoBatch(list.map(c => ({ fn: c.fn, payload: c.payload })))
                    list.forEach((c, i) => { data[c.key] = res[i] ?? null })
                    break
                } catch (e) {
                    const fn = e?.params?.function
                    const hit = e?.code === 'IMMO_FUNCTION_UNKNOWN' ? list.find(c => c.fn === fn) : null
                    if (!hit) throw e
                    gone.push(hit.key)
                    known_missing.add(hit.fn)
                    remember()
                    data[hit.key] = null
                    list = list.filter(c => c !== hit)
                }
            }
        } catch (e) {
            error.value = e
        } finally {
            missing.value = gone
            loading.value = false
            loaded.value = true
        }
    }
    return { data, loading, error, missing, loaded, load }
}
