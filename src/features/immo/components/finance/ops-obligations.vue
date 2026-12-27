<!-- src/features/immo/components/finance/ops-obligations.vue -->
<!-- Pflichten- und Wartungskalender: Fälligkeiten, "Erledigt" mit Nachweis-Dokument, Wiederholung wird serverseitig fortgeschrieben -->
<template>
    <div class="u4-stack">
        <div class="u4-row">
            <v-btn-toggle v-model="horizon" mandatory density="compact" variant="outlined" divided @update:model-value="load">
                <v-btn v-for="h in [90, 365, 730]" :key="h" :value="h" size="small">{{ t('immo.finance.ops.horizon', { n: h }) }}</v-btn>
            </v-btn-toggle>
            <v-spacer />
            <v-btn class="u4-labelled" v-if="store.can('operations.write')" size="small" variant="tonal" prepend-icon="mdi-plus" @click="new_open = true">{{ t('immo.finance.ops.new_obligation') }}</v-btn>
        </div>
        <div v-if="data" class="u4-grid">
            <finance-kpi :label="t('immo.finance.ops.overdue')" :value="data.counts.overdue" :tone="data.counts.overdue ? 'bad' : ''" />
            <finance-kpi :label="t('immo.finance.ops.due')" :value="data.counts.due" :tone="data.counts.due ? 'warn' : ''" />
            <finance-kpi :label="t('immo.finance.ops.upcoming')" :value="data.counts.upcoming" />
            <finance-kpi :label="t('immo.finance.ops.unknown')" :value="data.counts.unknown" />
        </div>
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
        <div v-if="data && !data.items.length" class="u4-empty"><v-icon size="x-large">mdi-calendar-check-outline</v-icon><p>{{ t('immo.finance.ops.no_obligations') }}</p></div>
        <ul class="u4-card-list">
            <li v-for="o in data?.items || []" :key="o.obligation_id" class="u4-card" :data-obligation-id="o.obligation_id">
                <div class="u4-row">
                    <span class="u4-dot" :class="`u4-dot--${dot(o.state)}`" :title="o.state" />
                    <span class="u4-card__title u4-grow">{{ o.name }}</span>
                    <immo-ref-link v-if="o.building_id" entity_type="building" :entity_id="o.building_id" />
                    <span class="u4-small">{{ o.due_on ? formatDate(o.due_on) : t('immo.finance.ops.no_date') }}</span>
                </div>
                <div class="u4-small u4-muted">
                    {{ t(`immo.finance.ops.state.${o.state}`) }}<template v-if="o.days_left !== null && o.days_left !== undefined"> · {{ o.days_left < 0 ? t('immo.finance.ops.days_ago', { n: Math.abs(o.days_left) }) : t('immo.finance.ops.days', { n: o.days_left }) }}</template>
                    <template v-if="o.legal_ref"> · {{ o.legal_ref }}</template>
                    <template v-if="o.last_done_on"> · {{ t('immo.finance.ops.last', { date: formatDate(o.last_done_on) }) }}</template>
                </div>
                <div class="u4-row u4-row--end"><v-btn class="u4-labelled" color="primary" variant="flat" prepend-icon="mdi-check" :disabled="!store.can('operations.write')" @click="open_done(o)">{{ t('immo.finance.ops.mark_done') }}</v-btn></div>
            </li>
        </ul>

        <v-dialog v-model="done.open" max-width="500" :fullscreen="display.xs.value">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.finance.ops.mark_done') }}: {{ done.o?.name }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="done.open = false" /></v-card-title>
                <v-card-text class="u4-stack">
                    <v-text-field v-model="done.done_on" type="date" :max="today()" :label="t('immo.finance.ops.done_on')" />
                    <v-select v-model="done.result_code" :items="catItems('obligation_results_immo')" :label="t('immo.finance.ops.result') + ' *'" />
                    <div class="u4-row">
                        <v-btn class="u4-labelled" size="small" variant="tonal" prepend-icon="mdi-paperclip" @click="upload_open = true">{{ t('immo.finance.ops.proof') }}</v-btn>
                        <span v-if="done.proof_document_id" class="u4-small"><v-icon icon="mdi-check" size="x-small" /> {{ t('immo.finance.ops.proof_attached') }}</span>
                    </div>
                    <v-alert v-if="done.error" type="error" variant="tonal" density="compact">{{ store.errorText(done.error) }}</v-alert>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="done.open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :disabled="!done.done_on || !done.result_code" @click="record">{{ t('immo.save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
        <immo-upload-dialog v-model="upload_open" :link="{ entity_type: 'obligation', entity_id: done.o?.obligation_id }" @uploaded="e => { done.proof_document_id = e.document_id; upload_open = false }" />
        <immo-entity-dialog v-model="new_open" entity="obligations_immo" :defaults="building_id ? { building_id: Number(building_id) } : {}" :title="t('immo.finance.ops.new_obligation')" @saved="load" />
    </div>
</template>

<script setup>
import { onMounted, reactive, ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate } from '../../composables/useImmoFormat.js'
import { catItems, ensureCatalog } from '../../composables/useImmoCatalog.js'
import ImmoUploadDialog from '../immo-upload-dialog.vue'
import ImmoEntityDialog from '../immo-entity-dialog.vue'
import ImmoRefLink from '../immo-ref-link.vue'
import FinanceKpi from './finance-kpi.vue'
import { compact, today } from './finance-util.js'
import './finance.css'

const props = defineProps({ building_id: { type: [Number, String], default: null } })
const { t } = useI18n()
const display = useDisplay()
const store = immoStore()

const data = ref(null)
const horizon = ref(365)
const loading = ref(false)
const error = ref(null)
const upload_open = ref(false)
const new_open = ref(false)
const done = reactive({ open: false, o: null, done_on: '', result_code: null, proof_document_id: null, error: null })

const dot = s => (s === 'overdue' ? 'red' : s === 'due' ? 'yellow' : s === 'upcoming' ? 'green' : 'yellow')
async function load() {
    loading.value = true
    error.value = null
    try { data.value = (await store.immoCall('immoObligationsDue', compact({ horizon_days: horizon.value, building_id: props.building_id ? Number(props.building_id) : null }))) } catch (e) { error.value = e } finally { loading.value = false }
}
async function open_done(o) {
    await ensureCatalog('obligation_results_immo')
    Object.assign(done, { open: true, o, done_on: today(), result_code: catItems('obligation_results_immo')[0]?.value ?? null, proof_document_id: null, error: null })
}
async function record() {
    done.error = null
    try {
        await store.immoCall('immoObligationRecord', { obligation_id: done.o.obligation_id, done_on: done.done_on, result_code: done.result_code, options: compact({ proof_document_id: done.proof_document_id }) })
        done.open = false
        toast.success(t('immo.finance.ops.recorded'))
        load()
    } catch (e) { done.error = e }
}
watch(() => props.building_id, load)
onMounted(load)
</script>
