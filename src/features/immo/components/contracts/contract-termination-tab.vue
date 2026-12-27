<!-- src/features/immo/components/contracts/contract-termination-tab.vue -->
<!--
    Reiter „Kündigung“: Terminrechner mit Rechtsgrundlage (beide Seiten), Kündigung erfassen (Formprüfung durch die Rechtsprüfung),
    Widerspruch/Härte, Anwenden ins Vertragsende und Folgeschritte (Auszug, Kautionsabrechnung, Schlussabrechnung) als Vorgang.
-->
<template>
    <div class="immo-tm">
        <section-card :title="t('immo.contracts.term.calc')" icon="mdi-calculator-variant-outline">
            <p class="immo-tm__hint">{{ t('immo.contracts.term.calc_hint') }}</p>
            <v-row density="compact">
                <v-col cols="12" sm="6" md="3"><v-select v-model="calc.side_code" :items="side_items" :label="t('immo.contracts.term.side')" /></v-col>
                <v-col cols="12" sm="6" md="3"><v-select v-model="calc.termination_kind_code" :items="kind_items" :label="t('immo.contracts.term.kind')" /></v-col>
                <v-col cols="12" sm="6" md="3"><v-text-field v-model="calc.receipt_on" type="date" :label="t('immo.contracts.term.receipt')" :hint="t('immo.contracts.term.receipt_hint')" persistent-hint /></v-col>
                <v-col cols="12" sm="6" md="3"><v-text-field v-model="calc.requested_end" type="date" :label="t('immo.contracts.term.wish')" clearable /></v-col>
            </v-row>
            <v-progress-linear v-if="calc_loading" indeterminate />
            <v-alert v-else-if="calc_error" type="warning" variant="tonal" density="compact">{{ store.errorText(calc_error) }}</v-alert>
            <div v-else-if="result" class="immo-tm__result">
                <div class="immo-tm__big">
                    <span class="immo-tm__big-label">{{ t('immo.contracts.term.earliest_end') }}</span>
                    <span class="immo-tm__big-value">{{ formatDate(result.earliest_end || result.end_date) }}</span>
                    <span class="immo-tm__big-sub">{{ result.notice_months != null ? t('immo.contracts.term.months', { n: result.notice_months }) + ' · ' : '' }}{{ result.rule_name }}</span>
                </div>
                <dl class="immo-tm__kv">
                    <dt>{{ t('immo.contracts.term.legal') }}</dt><dd>{{ result.legal_ref || '–' }}</dd>
                    <dt>{{ t('immo.contracts.term.cutoff') }}</dt><dd>{{ result.cutoff_on ? formatDate(result.cutoff_on) : '–' }}</dd>
                    <dt>{{ t('immo.contracts.term.latest_receipt') }}</dt><dd>{{ result.latest_receipt_for_end ? formatDate(result.latest_receipt_for_end) : '–' }}<span v-if="calc.requested_end" class="immo-tm__muted"> ({{ t('immo.contracts.term.for_wish', { date: formatDate(calc.requested_end) }) }})</span></dd>
                    <dt>{{ t('immo.contracts.term.tenure') }}</dt><dd>{{ result.tenure_years !== null && result.tenure_years !== undefined ? t('immo.contracts.term.years', { n: formatNumber(result.tenure_years, 1) }) : '–' }}</dd>
                    <dt>{{ t('immo.contracts.term.form') }}</dt><dd>{{ result.form_code ? catLabel('notice_forms_immo', result.form_code) : '–' }}</dd>
                    <dt>{{ t('immo.contracts.term.reason') }}</dt><dd>{{ result.reason_required ? t('immo.contracts.term.reason_yes') : t('immo.contracts.term.reason_no') }}</dd>
                </dl>
                <v-alert v-if="result.min_term_applied" type="info" variant="tonal" density="compact" class="immo-tm__alert">{{ t('immo.contracts.term.min_term') }}</v-alert>
                <v-alert v-for="(h, hi) in (result.hints || [])" :key="hi" type="info" variant="tonal" density="compact" class="immo-tm__alert">{{ hint_text(h) }}</v-alert>
            </div>
            <template #actions>
                <v-btn v-if="can_term" color="primary" variant="flat" prepend-icon="mdi-plus" @click="open_new">{{ t('immo.contracts.term.new') }}</v-btn>
            </template>
        </section-card>

        <section-card :title="t('immo.contracts.term.list')" icon="mdi-calendar-remove-outline">
            <div v-if="!rows.length" class="immo-tm__hint">{{ t('immo.contracts.term.none') }}</div>
            <ul v-else class="immo-tm__list">
                <li v-for="r in rows" :key="r.key" class="immo-tm__item">
                    <div class="immo-tm__item-head">
                        <strong>{{ r.labels.termination_kind_code }}</strong>
                        <v-chip size="x-small" variant="tonal">{{ r.labels.side_code }}</v-chip>
                        <v-chip size="x-small" variant="tonal" :color="r.values.status_code === 'effective' ? 'success' : undefined">{{ r.labels.status_code }}</v-chip>
                    </div>
                    <div class="immo-tm__muted">
                        <template v-if="r.values.received_on">{{ t('immo.contracts.term.received', { date: formatDate(r.values.received_on) }) }} · </template>
                        <template v-if="r.values.end_date">{{ t('immo.contracts.term.ends', { date: formatDate(r.values.end_date) }) }}</template>
                        <template v-else>{{ t('immo.contracts.term.no_end') }}</template>
                    </div>
                    <div class="immo-tm__actions">
                        <v-btn v-if="can_term && r.values.status_code !== 'effective' && r.values.status_code !== 'void'" size="small" variant="tonal" prepend-icon="mdi-pencil-outline" @click="edit(r)">{{ t('immo.contracts.term.edit') }}</v-btn>
                        <v-btn size="small" variant="tonal" prepend-icon="mdi-scale-balance" @click="check_id = r.key; check_open = true">{{ t('immo.contracts.akte.check') }}</v-btn>
                        <v-btn v-if="can_term && !r.values.applied_at && r.values.end_date && r.values.status_code !== 'void'" color="primary" variant="flat" prepend-icon="mdi-check" :loading="busy === r.key" @click="apply(r)">{{ t('immo.contracts.term.apply') }}</v-btn>
                        <v-btn v-if="r.values.applied_at" size="small" variant="tonal" prepend-icon="mdi-playlist-play" :loading="busy === 'p' + r.key" @click="start_followup">{{ t('immo.contracts.term.followup') }}</v-btn>
                        <v-btn size="small" variant="text" prepend-icon="mdi-handshake-outline" @click="more_id = r.key; more_open = true">{{ t('immo.contracts.term.more') }}</v-btn>
                    </div>
                </li>
            </ul>
            <v-alert v-if="apply_msg" type="success" variant="tonal" density="compact" class="immo-tm__alert">{{ apply_msg }}</v-alert>
        </section-card>

        <v-dialog v-model="form_open" max-width="680" :fullscreen="display.smAndDown.value" scrollable>
            <v-card>
                <v-card-title class="d-flex align-center">{{ form.id ? t('immo.contracts.term.edit') : t('immo.contracts.term.new') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="form_open = false" /></v-card-title>
                <v-card-text>
                    <v-alert v-if="form_error" type="error" variant="tonal" density="compact" class="immo-tm__alert">{{ form_error }}</v-alert>
                    <p class="immo-tm__lead">{{ t('immo.contracts.term.form_lead') }}</p>
                    <v-row density="compact">
                        <v-col cols="12" sm="6"><v-select v-model="form.side_code" :items="side_items" :label="t('immo.contracts.term.side')" :error-messages="ferr.side_code" /></v-col>
                        <v-col cols="12" sm="6"><v-text-field v-model="form.received_on" type="date" :label="t('immo.contracts.term.receipt')" :hint="t('immo.contracts.term.receipt_hint')" persistent-hint /></v-col>
                        <v-col cols="12" sm="6"><v-select v-model="form.termination_kind_code" :items="kind_items" :label="t('immo.contracts.term.kind')" /></v-col>
                        <v-col cols="12" sm="6"><v-text-field v-model="form.requested_end" type="date" :label="t('immo.contracts.term.wish')" :hint="t('immo.contracts.term.wish_hint')" persistent-hint clearable /></v-col>
                        <v-col v-if="form.side_code === 'lessor'" cols="12"><v-textarea v-model="form.reason_text" rows="2" auto-grow :label="t('immo.contracts.term.reason_text')" :hint="t('immo.contracts.term.reason_hint')" persistent-hint /></v-col>
                        <v-col v-if="form.side_code === 'lessor'" cols="12"><v-switch v-model="form.objection_notice_given" color="primary" :label="t('immo.contracts.term.objection_notice')" :hint="t('immo.contracts.term.objection_hint')" persistent-hint /></v-col>
                    </v-row>
                    <details class="immo-tm__more" :open="!!(form.contract_party_id || form.reason_code || form.dispatched_on || form.delivery_note)">
                        <summary>{{ t('immo.form.advanced') }}</summary>
                        <v-row density="compact">
                            <v-col cols="12"><v-select v-model="form.contract_party_id" :items="party_items" :label="t('immo.contracts.term.party')" clearable /></v-col>
                            <v-col cols="12"><v-select v-model="form.reason_code" :items="reason_items" :label="t('immo.contracts.term.reason_code')" clearable /></v-col>
                            <v-col v-if="form.side_code !== 'lessor'" cols="12"><v-textarea v-model="form.reason_text" rows="2" auto-grow :label="t('immo.contracts.term.reason_text')" /></v-col>
                            <v-col cols="12" sm="6"><v-text-field v-model="form.declared_on" type="date" :label="t('immo.contracts.term.declared')" /></v-col>
                            <v-col cols="12" sm="6"><v-text-field v-model="form.dispatched_on" type="date" :label="t('immo.contracts.term.dispatched')" /></v-col>
                            <v-col cols="12"><v-text-field v-model="form.delivery_note" :label="t('immo.contracts.term.delivery')" /></v-col>
                        </v-row>
                    </details>
                    <v-alert v-if="saved_calc" type="info" variant="tonal" density="compact" class="immo-tm__alert">
                        {{ t('immo.contracts.term.saved_end', { date: formatDate(saved_calc.earliest_end || saved_calc.end_date) }) }}
                    </v-alert>
                </v-card-text>
                <v-card-actions class="immo-tm__actions"><v-spacer /><v-btn variant="text" size="large" @click="form_open = false">{{ t('immo.cancel') }}</v-btn><v-btn color="primary" variant="flat" size="large" :loading="saving" @click="save">{{ t('immo.save') }}</v-btn></v-card-actions>
            </v-card>
        </v-dialog>

        <immo-entity-dialog v-model="more_open" entity="terminations_immo" :id="more_id" @saved="load" />
        <immo-compliance-dialog v-model="check_open" entity_type="termination" :entity_id="check_id || 0" />
    </div>
</template>

<script setup>
import { computed, onMounted, reactive, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { catItems, catLabel } from '../../composables/useImmoCatalog.js'
import { formatDate, formatNumber } from '../../composables/useImmoFormat.js'
import { immoLabel } from '../../composables/useImmoFormat.js'
import ImmoEntityDialog from '../immo-entity-dialog.vue'
import ImmoComplianceDialog from '../compliance/immo-compliance-dialog.vue'
import { todayIso } from './contracts-common.js'

const props = defineProps({ data: { type: Object, required: true }, contract_id: { type: Number, required: true }, readonly: Boolean })
const emit = defineEmits(['changed'])
const { t } = useI18n()
const store = immoStore()
const router = useRouter()
const display = useDisplay()

const calc = reactive({ side_code: 'lessor', termination_kind_code: 'ordinary', receipt_on: todayIso(), requested_end: '' })
const result = ref(null)
const calc_error = ref(null)
const calc_loading = ref(false)
const rows = ref([])
const busy = ref(null)
const apply_msg = ref('')
const form_open = ref(false)
const form = reactive({})
const ferr = reactive({})
const form_error = ref('')
const saved_calc = ref(null)
const saving = ref(false)
const more_open = ref(false)
const more_id = ref(null)
const check_open = ref(false)
const check_id = ref(null)

const can_term = computed(() => !props.readonly && store.can('contract.terminate'))
const side_items = computed(() => catItems('lease_sides_immo').filter(x => x.value !== 'both'))
const kind_items = computed(() => catItems('termination_kinds_immo'))
const reason_items = computed(() => catItems('termination_reasons_immo'))
const party_items = computed(() => (props.data.parties || []).map(p => ({ value: p.id, title: `${p.name} (${catLabel('role_types_immo', p.role_type_code)})` })))
const hint_text = (h) => (typeof h === 'string' ? immoLabel(`immo.contracts.term.hint.${h}`, h) : (h.text || immoLabel(`immo.contracts.term.hint.${h.code}`, h.code)))

let timer = null
async function recalc() {
    calc_loading.value = true
    calc_error.value = null
    try {
        result.value = await store.immoCall('getNoticeDate', { contract_id: props.contract_id, side_code: calc.side_code, termination_kind_code: calc.termination_kind_code, receipt_on: calc.receipt_on || undefined, requested_end: calc.requested_end || undefined })
    } catch (e) { result.value = null; calc_error.value = e } finally { calc_loading.value = false }
}
async function load() {
    try {
        rows.value = (await store.immoCall('entityList', { entity: 'terminations_immo', filter: [{ column: 'contract_id', op: 'eq', value: props.contract_id }], sort: [{ column: 'id', dir: 'desc' }], limit: 50, columns: ['termination_kind_code', 'side_code', 'status_code', 'received_on', 'end_date', 'applied_at'] })).rows || []
    } catch { rows.value = [] }
}
function open_new() {
    Object.keys(form).forEach(k => delete form[k])
    Object.assign(form, { side_code: calc.side_code, termination_kind_code: calc.termination_kind_code, received_on: calc.receipt_on, requested_end: calc.requested_end || null, declared_on: todayIso() })
    saved_calc.value = null; form_error.value = ''
    Object.keys(ferr).forEach(k => delete ferr[k])
    form_open.value = true
}
async function edit(r) {
    const g = await store.immoCall('entityGet', { entity: 'terminations_immo', id: r.key })
    Object.keys(form).forEach(k => delete form[k])
    Object.assign(form, { id: r.key }, g.values)
    saved_calc.value = null; form_error.value = ''
    form_open.value = true
}
async function save() {
    saving.value = true
    form_error.value = ''
    Object.keys(ferr).forEach(k => delete ferr[k])
    try {
        const keys = ['id', 'side_code', 'termination_kind_code', 'contract_party_id', 'reason_code', 'reason_text', 'declared_on', 'dispatched_on', 'received_on', 'requested_end', 'delivery_note', 'objection_notice_given']
        const payload = { contract_id: props.contract_id }
        for (const k of keys) if (form[k] !== undefined) payload[k] = form[k] === '' ? null : form[k]
        const res = await store.immoCall('saveTermination', payload)
        saved_calc.value = res.termination?.calculation || null
        form.id = res.termination_id
        await load()
        emit('changed')
        if (!saved_calc.value) form_open.value = false
    } catch (e) {
        Object.assign(ferr, store.fieldErrors(e))
        form_error.value = store.errorText(e)
    } finally { saving.value = false }
}
async function apply(r) {
    busy.value = r.key
    apply_msg.value = ''
    try {
        await store.immoCall('applyTermination', { termination_id: r.key })
        apply_msg.value = t('immo.contracts.term.applied')
        await load()
        emit('changed')
    } catch (e) { store.showError(e) } finally { busy.value = null }
}
async function start_followup() {
    busy.value = 'p'
    try {
        const res = await store.immoCall('immo_process_start', { template_code: 'tenant_move_out', entity_type: 'contract', entity_id: props.contract_id })
        const id = res.process_id || res.process?.id || res.id
        if (id) router.push({ name: 'immo-process', params: { id: String(id) } })
        else router.push({ name: 'immo-processes' })
    } catch (e) { store.showError(e) } finally { busy.value = null }
}

watch(calc, () => { clearTimeout(timer); timer = setTimeout(recalc, 300) }, { deep: true })
onMounted(() => { recalc(); load() })
</script>

<style scoped>
.immo-tm { display: flex; flex-direction: column; gap: var(--oserp-gap-lg); }
.immo-tm__hint, .immo-tm__muted { color: var(--oserp-text-muted); font-size: 0.875rem; }
.immo-tm__hint { margin-bottom: var(--oserp-gap); }
.immo-tm__result { margin-top: var(--oserp-gap); }
.immo-tm__big { display: flex; flex-direction: column; padding: var(--oserp-gap-lg); background: var(--oserp-primary-faint); border-radius: var(--oserp-radius); margin-bottom: var(--oserp-gap); }
.immo-tm__big-label, .immo-tm__big-sub { color: var(--oserp-text-muted); font-size: 0.875rem; }
.immo-tm__big-value { font-size: 1.75rem; font-weight: 600; }
.immo-tm__kv { display: grid; grid-template-columns: minmax(9rem, max-content) 1fr; gap: var(--oserp-gap-xs) var(--oserp-gap-lg); margin: 0; }
.immo-tm__kv dd { margin: 0; }
.immo-tm__alert { margin-top: var(--oserp-gap); }
.immo-tm__list { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: var(--oserp-gap); }
.immo-tm__item { padding: var(--oserp-gap); border: 1px solid var(--oserp-border-soft); border-radius: var(--oserp-radius-sm); }
.immo-tm__item-head { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-sm); }
.immo-tm__actions { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); margin-top: var(--oserp-gap-sm); }
@media (max-width: 600px) { .immo-tm__kv { grid-template-columns: 1fr; } }
.immo-tm__lead { margin: 0 0 var(--oserp-gap); font-size: 1.05rem; }
.immo-tm__more { margin-top: var(--oserp-gap); }
.immo-tm__more summary { cursor: pointer; min-height: 40px; color: var(--oserp-primary); font-weight: 600; }
.immo-tm__actions { padding: var(--oserp-gap) var(--oserp-gap-lg) var(--oserp-gap-lg); }
</style>
