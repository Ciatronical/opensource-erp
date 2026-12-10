<!-- src/features/immo/components/documents/immo-extraction-review.vue -->
<!--
    Vorschlags-Prüfung (Herzstück): die ausgelesenen Felder eines Dokuments mit Vertrauenswert und Fundstelle.
    Je Feld übernehmen, ändern, verwerfen, später entscheiden oder als Klärungspunkt anlegen. Nichts wird ohne
    ausdrückliche Entscheidung geschrieben; übernommene Werte behalten ihren Herkunftsnachweis (Dokument, Seite, Zitat).
    Gruppiert nach Ziel-Datensatz (z. B. Kostenbeleg, Ablesung, Preisstand bei einer Versorgerrechnung).

    Props: extraction_id, document { id, title, document_type_code }
    Events: applied(result), goto_page(Seite)
-->
<template>
    <div class="immo-xr">
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <template v-else-if="extraction">
            <div class="immo-xr__head">
                <v-chip size="small" variant="tonal">{{ catLabel('extraction_statuses_immo', extraction.status_code, extraction.status_code) }}</v-chip>
                <v-chip v-if="extraction.overall_confidence != null" size="small" variant="tonal">{{ t('immo.documents.review.overall', { value: formatPercent(Number(extraction.overall_confidence) * 100) }) }}</v-chip>
                <v-chip v-if="extraction.model" size="small" variant="text">{{ extraction.model }}</v-chip>
            </div>
            <p class="immo-xr__kind">{{ kind_hint }}</p>
            <p v-if="summary.length" class="immo-xr__summary">
                <span v-for="s in summary" :key="s.table" class="immo-xr__sum-item"><v-icon icon="mdi-arrow-right-bold-box-outline" size="small" /> {{ s.label }}: {{ s.n }}</span>
            </p>

            <v-alert v-if="result" :type="result.failed?.length ? 'warning' : 'success'" variant="tonal" density="compact" class="mb-3">
                {{ t('immo.documents.review.result', { applied: result.applied ?? 0, skipped: result.skipped ?? 0 }) }}
                <ul v-if="result.failed?.length" class="immo-xr__failed"><li v-for="(f, i) in result.failed" :key="i">{{ failed_text(f) }}</li></ul>
                <span v-if="result.clarifications?.length"> {{ t('immo.documents.review.clarified', { n: result.clarifications.length }) }}</span>
            </v-alert>

            <v-alert v-if="!proposals.length" type="info" variant="tonal" density="compact">{{ t('immo.documents.review.empty') }}</v-alert>

            <section v-for="p in proposals" :key="p.id" class="immo-xr__group">
                <header class="immo-xr__group-head">
                    <div>
                        <h3 class="immo-xr__group-title">{{ group_title(p) }}</h3>
                        <p class="immo-xr__target">
                            <template v-if="p.resulting_id">
                                {{ t('immo.documents.review.created') }}
                                <immo-ref-link :entity_type="type_of(p.target_table)" :entity_id="p.resulting_id" />
                            </template>
                            <template v-else-if="p.existing_id">
                                {{ t('immo.documents.review.updates') }}
                                <immo-ref-link :entity_type="type_of(p.target_table)" :entity_id="p.existing_id" />
                            </template>
                            <template v-else>{{ t('immo.documents.review.new_record', { name: table_name(p.target_table) }) }}</template>
                            <span v-if="p.write_mode_code && catLabel('extraction_write_modes_immo', p.write_mode_code, '')" class="immo-xr__mode"> · {{ catLabel('extraction_write_modes_immo', p.write_mode_code, '') }}</span>
                        </p>
                    </div>
                    <v-btn v-if="editable && !p.resulting_id" size="x-small" variant="text" prepend-icon="mdi-close" @click="reject_group(p)">{{ t('immo.documents.review.reject_group') }}</v-btn>
                </header>

                <ul class="immo-xr__fields">
                    <li v-for="f in p.fields" :key="f.id" class="immo-xr__field" :class="[`immo-xr__field--${confidence_class(f)}`, { 'immo-xr__field--done': f.apply_state_code === 'applied' }]" :data-field="f.field_key">
                        <div class="immo-xr__label">
                            <span class="immo-xr__name">{{ field_name(f) }}</span>
                            <v-icon v-if="f.is_legal_critical" icon="mdi-scale-balance" size="x-small" :title="t('immo.documents.review.legal_critical')" :aria-label="t('immo.documents.review.legal_critical')" />
                        </div>
                        <div class="immo-xr__value">
                            <template v-if="state_of(f).decision === 'edited' && editable">
                                <v-text-field v-model="state_of(f).user_value" :type="input_type(f)" :label="t('immo.documents.review.your_value')" autofocus />
                            </template>
                            <template v-else>
                                <strong>{{ shown_value(f) }}</strong>
                                <span v-if="f.current_value_text != null && f.differs_from_current" class="immo-xr__current">{{ t('immo.documents.review.current', { value: show(f, f.current_value_text) }) }}</span>
                            </template>
                        </div>
                        <div class="immo-xr__meta">
                            <v-chip v-if="f.confidence != null" size="x-small" variant="tonal" :color="conf_color(f)">{{ t(`immo.documents.review.conf_${confidence_class(f)}`, { value: formatPercent(Number(f.confidence) * 100) }) }}</v-chip>
                            <v-chip v-if="f.quote_verified === false" size="x-small" variant="tonal" color="warning">{{ t('immo.documents.review.quote_unverified') }}</v-chip>
                            <button v-if="f.source_quote || f.source_page" type="button" class="immo-xr__source" :title="t('immo.documents.review.show_in_doc')" @click="emit('goto_page', f.source_page || 1)">
                                <v-icon icon="mdi-format-quote-open" size="x-small" />
                                {{ t('immo.documents.review.source', { doc: document.title || ('#' + document.id), page: f.source_page || '–' }) }}<template v-if="f.source_quote">: „{{ f.source_quote }}“</template>
                            </button>
                            <span v-else class="immo-xr__source immo-xr__source--none">{{ t('immo.documents.review.no_source') }}</span>
                        </div>
                        <div class="immo-xr__decide">
                            <span v-if="f.apply_state_code === 'applied'" class="immo-xr__applied"><v-icon icon="mdi-check-circle" size="small" /> {{ t('immo.documents.review.applied') }}</span>
                            <span v-else-if="f.apply_state_code === 'failed'" class="immo-xr__failed-note"><v-icon icon="mdi-alert-circle-outline" size="small" /> {{ failed_text({ error: f.apply_error }) }}</span>
                            <v-btn-toggle v-else-if="editable" :model-value="state_of(f).decision" density="compact" variant="outlined" divided @update:model-value="set_decision(f, $event)">
                                <v-btn v-for="d in main_decisions" :key="d.code" :value="d.code" size="small" :prepend-icon="d.icon" :title="t(`immo.documents.decision.${d.code}`)" :aria-label="t(`immo.documents.decision.${d.code}`)" :data-decision="d.code">
                                    <span class="immo-xr__dec-text">{{ t(`immo.documents.decision.${d.code}`) }}</span>
                                </v-btn>
                                <v-menu>
                                    <template #activator="{ props: mp }">
                                        <v-btn v-bind="mp" size="small" icon="mdi-dots-horizontal" :aria-label="t('immo.documents.review.more')" />
                                    </template>
                                    <v-list density="compact">
                                        <v-list-item v-for="d in more_decisions" :key="d.code" :title="t(`immo.documents.decision.${d.code}`)" @click="set_decision(f, d.code)" />
                                    </v-list>
                                </v-menu>
                            </v-btn-toggle>
                            <span v-else class="immo-xr__readonly">{{ catLabel('field_decisions_immo', f.decision_code, f.decision_code) }}</span>
                        </div>
                    </li>
                </ul>
            </section>

            <div v-if="editable && proposals.length" class="immo-xr__foot">
                <span class="immo-xr__count">{{ t('immo.documents.review.decided', { done: decided_count, total: open_fields.length }) }}</span>
                <v-spacer />
                <v-btn variant="tonal" size="small" prepend-icon="mdi-check-all" :disabled="!sure_fields.length" data-test="accept-sure" @click="accept_sure">{{ t('immo.documents.review.accept_sure', { n: sure_fields.length }) }}</v-btn>
                <v-btn color="primary" variant="flat" prepend-icon="mdi-content-save-check-outline" :loading="applying" :disabled="!decided_count || !store.can('ai.apply')" data-test="apply" @click="apply">{{ t('immo.documents.review.apply') }}</v-btn>
            </div>
            <p v-if="!store.can('ai.apply')" class="immo-xr__hint">{{ t('immo.documents.review.no_right') }}</p>
        </template>
    </div>
</template>

<script setup>
import { computed, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import { ImmoError, immoStore } from '../../stores/immo.store.js'
import { entityLabel, fieldLabel, formatDate, formatMoney, formatNumber, formatPercent } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import { loadEntityTypes } from '../../composables/useImmoRefs.js'
import ImmoRefLink from '../immo-ref-link.vue'

const props = defineProps({ extraction_id: { type: [Number, String], required: true }, document: { type: Object, required: true } })
const emit = defineEmits(['applied', 'goto_page'])
const { t, te } = useI18n()
const store = immoStore()

// Schwellen für die Einstufung des Vertrauens (Anzeige); verbindlich ist immer die Entscheidung des Prüfers
const SURE = 0.9
const CHECK = 0.7
const main_decisions = [
    { code: 'accepted', icon: 'mdi-check' },
    { code: 'edited', icon: 'mdi-pencil-outline' },
    { code: 'rejected', icon: 'mdi-close' },
]
const more_decisions = [{ code: 'skipped' }, { code: 'clarify' }]

const extraction = ref(null)
const proposals = ref([])
const loading = ref(false)
const applying = ref(false)
const error = ref(null)
const result = ref(null)
const states = reactive({})
const types = ref({})

const editable = computed(() => ['proposed', 'in_review', 'partially_applied'].includes(extraction.value?.status_code))
const all_fields = computed(() => proposals.value.flatMap(p => p.fields || []))
const open_fields = computed(() => all_fields.value.filter(f => f.apply_state_code !== 'applied' && f.target_column))
const decided_count = computed(() => open_fields.value.filter(f => state_of(f).decision && state_of(f).decision !== 'pending').length)
const sure_fields = computed(() => open_fields.value.filter(f => is_sure(f) && (!state_of(f).decision || state_of(f).decision === 'pending')))

const summary = computed(() => {
    const m = new Map()
    for (const p of proposals.value) m.set(p.target_table, (m.get(p.target_table) || 0) + (p.fields || []).length)
    return [...m.entries()].map(([table, n]) => ({ table, n, label: entityLabel(table, store.entityInfo(table)?.name || table) }))
})

const kind_hint = computed(() => {
    const k = `immo.documents.review.kind.${props.document.document_type_code}`
    return te(k) ? t(k) : t('immo.documents.review.kind.generic')
})

function state_of(f) {
    if (!states[f.id]) states[f.id] = { decision: f.decision_code && f.decision_code !== 'pending' ? f.decision_code : null, user_value: f.user_value ?? f.value_text ?? '' }
    return states[f.id]
}
const is_sure = (f) => Number(f.confidence) >= SURE && !f.is_legal_critical && f.quote_verified !== false
const confidence_class = (f) => f.confidence == null ? 'low' : Number(f.confidence) >= SURE ? 'sure' : Number(f.confidence) >= CHECK ? 'check' : 'low'
const conf_color = (f) => ({ sure: 'success', check: 'warning', low: 'error' })[confidence_class(f)]
const type_of = (table) => Object.values(types.value).find(x => x.table_name === table)?.code || ''
const field_name = (f) => fieldLabel(f.target_table, f.target_column || f.field_key, f.field_key)
const table_name = (table) => entityLabel(table, store.entityInfo(table)?.name || table)
const group_title = (p) => p.label || table_name(p.target_table)

function show(f, raw) {
    if (raw === null || raw === undefined || raw === '') return '–'
    switch (f.data_type_code) {
        case 'date': return formatDate(raw)
        case 'money': return formatMoney(raw)
        case 'percent': return formatPercent(raw)
        case 'decimal': case 'number': case 'area': case 'integer': return formatNumber(raw, 4)
        case 'bool': case 'boolean': return t(String(raw) === 'true' ? 'immo.yes' : 'immo.no')
        default: return String(raw)
    }
}
const shown_value = (f) => show(f, f.user_value ?? f.value_text)
const input_type = (f) => f.data_type_code === 'date' ? 'date' : 'text'

function set_decision(f, code) {
    const s = state_of(f)
    s.decision = code || null
    if (code === 'edited' && !s.user_value) s.user_value = f.value_text ?? ''
}
function accept_sure() { for (const f of sure_fields.value) state_of(f).decision = 'accepted' }
function reject_group(p) {
    for (const f of p.fields || []) if (f.apply_state_code !== 'applied') state_of(f).decision = 'rejected'
}

/** Fehlercode einer nicht übernommenen Angabe als lesbarer Text (sonst der Text des Servers) */
function failed_text(f) {
    const raw = typeof f === 'string' ? f : (f?.error || f?.error_code || '')
    return /^IMMO_[A-Z_]+$/.test(raw) ? store.errorText(new ImmoError(raw)) : raw
}

async function load() {
    loading.value = true
    error.value = null
    try {
        types.value = await loadEntityTypes()
        const res = await store.immoCall('immoAiExtractionGet', { extraction_id: Number(props.extraction_id) })
        extraction.value = res.extraction
        proposals.value = res.proposals || []
        for (const k of Object.keys(states)) delete states[k]
    } catch (e) { error.value = e } finally { loading.value = false }
}

async function apply() {
    const decisions = []
    for (const f of open_fields.value) {
        const s = state_of(f)
        if (!s.decision || s.decision === 'pending') continue
        const d = { field_id: f.id, decision: s.decision }
        if (s.decision === 'edited') d.user_value = String(s.user_value ?? '')
        decisions.push(d)
    }
    applying.value = true
    try {
        const res = await store.immoCall('immoAiExtractionApply', { extraction_id: Number(props.extraction_id), decisions })
        result.value = res
        const text = t('immo.documents.review.applied_toast', { n: res.applied ?? 0 })
        if (res.failed?.length || !res.applied) toast.warning(text); else toast.success(text)
        emit('applied', res)
        const keep = res
        await load()
        result.value = keep
    } catch (e) {
        store.showError(e)
        // Eine Entscheidung mit ungültigem Wert bleibt am Feld stehen; der Prüfer kann sie ändern
    } finally { applying.value = false }
}

watch(() => props.extraction_id, load, { immediate: true })
defineExpose({ reload: load })
</script>

<style scoped>
.immo-xr__head { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs); margin-bottom: var(--oserp-gap-sm); }
.immo-xr__kind { margin: 0 0 var(--oserp-gap-sm); color: var(--oserp-text-muted); }
.immo-xr__summary { display: flex; flex-wrap: wrap; gap: var(--oserp-gap); margin: 0 0 var(--oserp-gap); font-size: 0.9em; }
.immo-xr__group { border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); margin-bottom: var(--oserp-gap); background: var(--oserp-surface); }
.immo-xr__group-head { display: flex; justify-content: space-between; align-items: flex-start; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-sm) var(--oserp-gap); background: var(--oserp-section-head-bg); border-radius: var(--oserp-radius) var(--oserp-radius) 0 0; }
.immo-xr__group-title { margin: 0; font-size: var(--oserp-section-title-size); font-weight: var(--oserp-section-title-weight); }
.immo-xr__target { margin: 0; color: var(--oserp-text-muted); font-size: 0.85em; }
.immo-xr__fields { list-style: none; margin: 0; padding: 0; }
.immo-xr__field { display: grid; grid-template-columns: minmax(0, 1.1fr) minmax(0, 1.4fr) minmax(0, 2fr) auto; gap: var(--oserp-gap-sm); align-items: center; padding: var(--oserp-gap-sm) var(--oserp-gap); border-top: 1px solid var(--oserp-border-soft); }
.immo-xr__field--done { background: var(--oserp-surface-soft); }
.immo-xr__label { display: flex; align-items: center; gap: var(--oserp-gap-xs); }
.immo-xr__name { font-weight: 600; }
.immo-xr__current { display: block; color: var(--oserp-text-muted); font-size: 0.85em; }
.immo-xr__meta { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-xs); font-size: 0.85em; min-width: 0; }
.immo-xr__source { background: none; border: 0; padding: 0; text-align: left; color: var(--oserp-primary); cursor: pointer; font: inherit; overflow-wrap: anywhere; }
.immo-xr__source:hover { text-decoration: underline; }
.immo-xr__source--none { color: var(--oserp-text-muted); cursor: default; }
.immo-xr__source--none:hover { text-decoration: none; }
.immo-xr__applied { color: var(--oserp-primary-strong); }
.immo-xr__failed-note { color: rgb(var(--v-theme-error)); font-size: 0.85em; }
.immo-xr__foot { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-sm); position: sticky; bottom: 0; padding: var(--oserp-gap-sm) 0; background: var(--oserp-paper); }
.immo-xr__hint, .immo-xr__count { color: var(--oserp-text-muted); font-size: 0.9em; }
.immo-xr__failed { margin: var(--oserp-gap-xs) 0 0; padding-left: var(--oserp-gap-lg); }
.immo-xr__failed li { overflow-wrap: anywhere; }
@media (max-width: 1100px) { .immo-xr__field { grid-template-columns: minmax(0, 1fr); } }
@media (min-width: 1101px) and (max-width: 1500px) { .immo-xr__dec-text { display: none; } }
</style>
