<!-- src/features/immo/components/meters/immo-round-proposal.vue -->
<!--
    Vorschlag aus einem Zählerfoto zum Bestätigen oder Korrigieren (A22): erkannte Zählernummer und Zuordnung, je Register der
    erkannte Wert mit Einheit und Vertrauen, Stichtag. Ein Vorschlag ist nie eine Tatsache: erst „Übernehmen“ erzeugt die
    Ablesung (confirmReadingProposal). Auffällige Werte brauchen eine Begründung (IMMO_NEEDS_CONFIRMATION), ein erkannter
    Gerätewechsel ausdrücklich eine Entscheidung.

    Props: proposal, point (zugeordnete Messstelle oder null), points (zur Auswahl, wenn nicht zugeordnet), key_date, show_point (Name zeigen)
    Events: changed (Vorschlag wurde übernommen oder abgelehnt)
-->
<template>
    <article class="rp" :class="{ 'rp--done': all_done }">
        <header class="rp__head">
            <v-icon icon="mdi-image-search-outline" size="small" />
            <div class="rp__title">
                <strong v-if="show_point && point">{{ point.name }}</strong>
                <strong v-else-if="show_point">{{ t('immo.meters.round.unassigned') }}</strong>
                <span class="rp__meta">
                    <template v-if="proposal.recognized_meter_no">{{ t('immo.meters.round.recognized_no', { no: proposal.recognized_meter_no }) }}</template>
                    <template v-else>{{ t('immo.meters.round.no_number') }}</template>
                    <template v-if="proposal.overall_confidence !== null && proposal.overall_confidence !== undefined"> · {{ t('immo.meters.round.confidence', { pct: pct(proposal.overall_confidence) }) }}</template>
                </span>
            </div>
            <v-btn v-if="proposal.document_id" icon="mdi-image-outline" size="small" variant="text" :aria-label="t('immo.meters.round.show_photo')" @click="preview = { id: proposal.document_id, title: t('immo.meters.round.photo') }" />
        </header>

        <v-alert v-if="!point" type="warning" variant="tonal" density="compact" class="rp__alert">
            {{ t('immo.meters.round.not_matched') }}
            <v-select v-model="assigned_point_id" :items="point_items" :label="t('immo.meters.round.assign')" density="compact" hide-details class="mt-2" />
        </v-alert>
        <v-alert v-if="proposal.suggest_exchange" type="warning" variant="tonal" density="compact" class="rp__alert">
            {{ t('immo.meters.round.exchange') }}
            <v-checkbox v-model="exchange" :label="t('immo.meters.round.exchange_confirm')" hide-details density="compact" />
        </v-alert>
        <v-alert v-if="proposal.display_error" type="info" variant="tonal" density="compact" class="rp__alert">{{ t('immo.meters.round.display_error', { code: proposal.display_error }) }}</v-alert>

        <ul class="rp__values">
            <li v-for="v in proposal.values" :key="v.id" class="rp__value" :class="`rp__value--${v.status}`">
                <div class="rp__label">
                    <span>{{ v.register_type_code ? catLabel('register_types_immo', v.register_type_code, v.register_type_code) : t('immo.meters.round.value') }}</span>
                    <v-chip v-if="v.confidence !== null && v.confidence !== undefined" size="x-small" variant="tonal" :color="Number(v.confidence) >= 0.9 ? 'success' : 'warning'">{{ pct(v.confidence) }} %</v-chip>
                    <v-chip v-if="v.status === 'confirmed'" size="x-small" variant="flat" color="success">{{ t('immo.meters.round.confirmed') }}</v-chip>
                    <v-chip v-else-if="v.status === 'rejected'" size="x-small" variant="tonal">{{ t('immo.meters.round.rejected') }}</v-chip>
                </div>
                <template v-if="open_status(v)">
                    <p v-if="v.raw_text && v.raw_text !== String(v.value)" class="rp__raw">{{ t('immo.meters.round.raw', { text: v.raw_text }) }}</p>
                    <div class="rp__edit">
                        <v-text-field v-model="edit[v.id]" inputmode="decimal" :label="t('immo.meters.read.value')" :suffix="unitSymbol(v.unit_code || point?.unit_code)" density="comfortable" hide-details class="rp__input" :aria-label="t('immo.meters.round.value_of', { name: point?.name || '' })" />
                        <v-text-field v-model="date_of[v.id]" type="date" :label="t('immo.meters.read.date')" density="comfortable" hide-details class="rp__date" />
                    </div>
                    <v-textarea v-if="needs[v.id]" v-model="reason[v.id]" rows="2" auto-grow :label="t('immo.meters.round.reason')" :hint="t('immo.meters.round.reason_hint')" persistent-hint class="mt-2" />
                    <ul v-if="needs[v.id]" class="rp__findings">
                        <li v-for="(f, i) in needs[v.id]" :key="i"><v-icon :icon="SEVERITY[f.severity_code]?.icon || 'mdi-alert-outline'" :color="SEVERITY[f.severity_code]?.color" size="small" /> {{ f.message }}</li>
                    </ul>
                    <v-alert v-if="errors[v.id]" type="error" variant="tonal" density="compact" class="mt-2">{{ errors[v.id] }}</v-alert>
                    <div class="rp__actions">
                        <v-btn class="meters-labelled" color="primary" variant="flat" :loading="busy === v.id" :disabled="!store.can('reading.confirm')" prepend-icon="mdi-check" @click="confirm(v)">{{ needs[v.id] ? t('immo.meters.round.confirm_with_reason') : t('immo.meters.round.confirm') }}</v-btn>
                        <v-btn class="meters-labelled" variant="text" :disabled="!store.can('reading.confirm')" prepend-icon="mdi-close" @click="reject(v)">{{ t('immo.meters.round.reject') }}</v-btn>
                    </div>
                </template>
                <p v-else class="rp__final">{{ v.value !== null ? formatNumber(v.value, 4) + ' ' + unitSymbol(v.unit_code) : '' }}</p>
            </li>
        </ul>
        <immo-doc-preview-dialog :model-value="!!preview" :doc="preview" @update:model-value="preview = null" />
    </article>
</template>

<script setup>
import { computed, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatNumber } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import ImmoDocPreviewDialog from './immo-doc-preview-dialog.vue'
import { isoDate, parseNumber, SEVERITY, unitSymbol } from './useMeters.js'

const props = defineProps({
    proposal: { type: Object, required: true }, point: { type: Object, default: null }, points: { type: Array, default: () => [] },
    key_date: { type: String, default: '' }, show_point: { type: Boolean, default: false },
})
const emit = defineEmits(['changed'])
const { t } = useI18n()
const store = immoStore()

const edit = reactive({})
const date_of = reactive({})
const reason = reactive({})
const needs = reactive({})
const errors = reactive({})
const busy = ref(null)
const exchange = ref(false)
const preview = ref(null)
const assigned_point_id = ref(null)

const point_items = computed(() => props.points.map(p => ({ value: p.meter_point_id ?? p.id, title: p.name })))
const open_status = (v) => ['proposed', 'reviewed'].includes(v.status)
const all_done = computed(() => !props.proposal.values.some(open_status))
const pct = (x) => Math.round(Number(x) * 100)

watch(() => props.proposal, (p) => {
    for (const v of p.values) {
        if (edit[v.id] === undefined) edit[v.id] = v.value !== null && v.value !== undefined ? String(v.value).replace('.', ',') : ''
        if (date_of[v.id] === undefined) date_of[v.id] = v.key_date || props.key_date || isoDate()
    }
}, { immediate: true, deep: true })

function overrides(v) {
    const o = { value: parseNumber(edit[v.id]), reading_date: date_of[v.id] }
    if (assigned_point_id.value && !props.point) o.meter_point_id = assigned_point_id.value
    if (props.proposal.suggest_exchange) o[exchange.value ? 'exchange' : 'exchange_declined'] = true
    if (reason[v.id]) o.confirm_reason = reason[v.id]
    return o
}

async function confirm(v) {
    errors[v.id] = ''
    busy.value = v.id
    try {
        await store.immoCall('confirmReadingProposal', { proposal_value_id: v.id, overrides: overrides(v) })
        needs[v.id] = null
        emit('changed')
    } catch (e) {
        if (e.code === 'IMMO_NEEDS_CONFIRMATION') {
            needs[v.id] = e.params?.findings?.length ? e.params.findings : [{ message: e.message, severity_code: 'warning' }]
        } else if (e.code === 'IMMO_NOT_MATCHED') {
            errors[v.id] = t('immo.meters.round.not_matched')
        } else {
            errors[v.id] = store.errorText(e)
        }
    } finally {
        busy.value = null
    }
}

async function reject(v) {
    busy.value = v.id
    try {
        await store.immoCall('rejectReadingProposal', { proposal_value_id: v.id, reason: reason[v.id] || undefined })
        emit('changed')
    } catch (e) {
        errors[v.id] = store.errorText(e)
    } finally {
        busy.value = null
    }
}
</script>

<style scoped>
.rp { border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); padding: var(--oserp-gap); background: var(--oserp-surface); }
.rp--done { background: var(--oserp-surface-soft); }
.rp__head { display: flex; align-items: center; gap: var(--oserp-gap); }
.rp__title { flex: 1 1 auto; min-width: 0; display: flex; flex-direction: column; }
.rp__meta { color: var(--oserp-text-muted); font-size: 0.85rem; }
.rp__alert { margin-top: var(--oserp-gap-sm); }
.rp__values { list-style: none; padding: 0; margin: var(--oserp-gap) 0 0; display: flex; flex-direction: column; gap: var(--oserp-gap); }
.rp__value { border-top: 1px solid var(--oserp-border-soft); padding-top: var(--oserp-gap); }
.rp__label { display: flex; align-items: center; gap: var(--oserp-gap-sm); font-weight: var(--oserp-section-title-weight); margin-bottom: var(--oserp-gap-xs); }
.rp__raw { color: var(--oserp-text-muted); font-size: 0.85rem; margin-bottom: var(--oserp-gap-xs); }
.rp__edit { display: flex; gap: var(--oserp-gap); flex-wrap: wrap; }
.rp__input { flex: 2 1 12rem; }
.rp__date { flex: 1 1 10rem; }
.rp__actions { display: flex; gap: var(--oserp-gap); flex-wrap: wrap; margin-top: var(--oserp-gap); }
.rp__findings { list-style: none; padding: 0; margin: var(--oserp-gap-sm) 0 0; display: flex; flex-direction: column; gap: var(--oserp-gap-xs); font-size: 0.9rem; }
.rp__final { color: var(--oserp-text-muted); }
</style>
