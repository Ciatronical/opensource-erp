<!-- src/features/immo/components/finance/prospect-diligence.vue -->
<!-- Due-Diligence-Checkliste (Prüfpunkte mit Stand, Unterlage, Befund) und Risikobericht mit Ampel -->
<template>
    <div class="u4-stack">
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>

        <div v-if="!loading && !items.length" class="u4-empty">
            <v-icon size="x-large">mdi-clipboard-check-outline</v-icon>
            <p>{{ t('immo.finance.dd.empty') }}</p>
            <p class="u4-small">{{ t('immo.finance.dd.empty_hint') }}</p>
            <v-btn class="u4-labelled" v-if="store.can('prospect.write')" color="primary" variant="flat" prepend-icon="mdi-playlist-plus" :loading="busy" @click="init">{{ t('immo.finance.dd.init') }}</v-btn>
        </div>

        <template v-if="items.length">
            <section-card :title="t('immo.finance.dd.report')" icon="mdi-shield-search">
                <div v-if="report" class="u4-grid">
                    <finance-kpi :label="t('immo.finance.dd.light')" :tone="{ red: 'bad', yellow: 'warn', green: 'good' }[report.traffic_light]">
                        <span class="u4-dot" :class="`u4-dot--${report.traffic_light}`" />{{ t(`immo.finance.dd.light_${report.traffic_light}`) }}
                    </finance-kpi>
                    <finance-kpi :label="t('immo.finance.dd.open_risks')" :value="open_risks.length" />
                    <finance-kpi :label="t('immo.finance.dd.risk_cost')" :value="formatMoney(report.open_risk_cost)" />
                    <finance-kpi :label="t('immo.finance.dd.price_effect')" :value="formatMoney(report.price_effect_total)" />
                    <finance-kpi :label="t('immo.finance.dd.missing_core')" :value="(report.missing_core_documents || []).length" :tone="(report.missing_core_documents || []).length ? 'warn' : 'good'" />
                </div>
                <ul v-if="open_risks.length" class="u4-card-list">
                    <li v-for="r in open_risks" :key="r.id" class="u4-card">
                        <div class="u4-row"><span class="u4-card__title u4-grow">{{ r.title }}</span><v-chip size="small" variant="tonal">{{ catLabel('check_severities_immo', r.severity) }}</v-chip></div>
                        <span class="u4-small">{{ r.description }}</span>
                        <span v-if="r.cost_estimate" class="u4-small">{{ t('immo.finance.dd.est_cost') }}: {{ formatMoney(r.cost_estimate) }}</span>
                    </li>
                </ul>
                <p class="u4-note">{{ t('immo.finance.dd.report_note') }}</p>
            </section-card>

            <section-card v-for="g in groups" :key="g.code" :title="g.name" icon="mdi-format-list-checks">
                <ul class="u4-card-list">
                    <li v-for="it in g.items" :key="it.key" class="u4-card">
                        <div class="u4-row">
                            <span class="u4-card__title u4-grow">{{ it.name }}</span>
                            <v-select
                                :model-value="it.status_code" :items="status_items" density="compact" hide-details class="u4-dd-status" :aria-label="t('immo.finance.dd.status')"
                                :disabled="!store.can('prospect.write')" @update:model-value="set(it, { status_code: $event })"
                            />
                        </div>
                        <div class="u4-row u4-small">
                            <span v-if="it.document_id" class="u4-muted"><v-icon icon="mdi-paperclip" size="x-small" /> {{ t('immo.finance.dd.has_doc') }}</span>
                            <span v-if="it.finding_severity_code" class="u4-muted">{{ catLabel('check_severities_immo', it.finding_severity_code) }}</span>
                            <v-spacer />
                            <v-btn class="u4-labelled" size="x-small" variant="text" prepend-icon="mdi-paperclip" @click="upload_for = it; upload_open = true">{{ t('immo.finance.dd.doc') }}</v-btn>
                            <v-btn class="u4-labelled" size="x-small" variant="text" prepend-icon="mdi-alert-outline" @click="finding_open(it)">{{ t('immo.finance.dd.finding') }}</v-btn>
                        </div>
                    </li>
                </ul>
            </section-card>
        </template>

        <immo-upload-dialog v-model="upload_open" :link="{ entity_type: 'prospect', entity_id: prospect_id }" @uploaded="uploaded" />

        <v-dialog v-model="finding.open" max-width="520">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.finance.dd.finding') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="finding.open = false" /></v-card-title>
                <v-card-text class="u4-stack">
                    <v-select v-model="finding.severity" :items="severity_items" :label="t('immo.finance.dd.severity')" />
                    <v-textarea v-model="finding.text" rows="3" :label="t('immo.finance.dd.finding_text')" />
                    <div class="u4-fields">
                        <v-text-field v-model="finding.cost" type="number" min="0" :label="t('immo.finance.dd.est_cost')" suffix="€" />
                        <v-text-field v-model="finding.price_effect" type="number" :label="t('immo.finance.dd.price_effect_item')" suffix="€" />
                    </div>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="finding.open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :disabled="!finding.severity || !finding.text" @click="save_finding">{{ t('immo.save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, onMounted, reactive, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatMoney } from '../../composables/useImmoFormat.js'
import { catItems, catLabel } from '../../composables/useImmoCatalog.js'
import ImmoUploadDialog from '../immo-upload-dialog.vue'
import FinanceKpi from './finance-kpi.vue'
import { num } from './finance-util.js'
import './finance.css'

const props = defineProps({ prospect_id: { type: [Number, String], required: true } })
const emit = defineEmits(['changed'])
const { t } = useI18n()
const store = immoStore()

const raw = ref([])
const types = ref({})
const group_names = ref({})
const report = ref(null)
const loading = ref(false)
const busy = ref(false)
const error = ref(null)
const upload_open = ref(false)
const upload_for = ref(null)
const finding = reactive({ open: false, item: null, severity: null, text: '', cost: '', price_effect: '' })

const status_items = computed(() => catItems('dd_item_statuses_immo'))
const severity_items = computed(() => catItems('check_severities_immo'))
const items = computed(() => raw.value.map(r => ({ key: r.key, ...r.values, name: types.value[r.values.item_type_code]?.name || r.labels?.item_type_code || r.label, group_code: types.value[r.values.item_type_code]?.group_code })))
const groups = computed(() => {
    const out = new Map()
    for (const it of items.value) {
        const code = it.group_code || ''
        if (!out.has(code)) out.set(code, { code, name: group_names.value[code] || '', items: [] })
        out.get(code).items.push(it)
    }
    return [...out.values()]
})
const open_risks = computed(() => (report.value?.risks || []).filter(r => r.status !== 'mitigated'))

async function load() {
    loading.value = true
    error.value = null
    try {
        const [dd, ty, gr, rep] = await store.immoBatch([
            { fn: 'entityList', payload: { entity: 'prospect_dd_items_immo', filter: { prospect_id: Number(props.prospect_id) }, limit: 200, sort: 'id' } },
            { fn: 'entityList', payload: { entity: 'dd_item_types_immo', limit: 200 } },
            { fn: 'entityList', payload: { entity: 'dd_groups_immo', limit: 50 } },
            { fn: 'getImmoProspectRiskReport', payload: { prospect_id: Number(props.prospect_id), save: false } },
        ])
        raw.value = dd.rows || []
        types.value = Object.fromEntries((ty.rows || []).map(r => [r.key, { name: catLabel('dd_item_types_immo', r.key, r.label), group_code: r.values.group_code }]))
        group_names.value = Object.fromEntries((gr.rows || []).map(r => [r.key, catLabel('dd_groups_immo', r.key, r.label)]))
        report.value = rep
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}

async function init() {
    busy.value = true
    try { await store.immoCall('initImmoProspectDd', { prospect_id: Number(props.prospect_id) }, { toast: true }); await load(); emit('changed') } catch { /* Fehler als Einblendung gezeigt */ } finally { busy.value = false }
}
async function set(it, values) {
    try {
        await store.immoCall('setImmoProspectDd', { dd_item_id: it.key, ...values })
        await load()
        emit('changed')
    } catch (e) { store.showError(e) }
}
async function uploaded(out) {
    if (upload_for.value && out?.document_id) await set(upload_for.value, { document_id: out.document_id, status_code: ['open', 'requested'].includes(upload_for.value.status_code) ? 'received' : upload_for.value.status_code })
}
function finding_open(it) {
    Object.assign(finding, { open: true, item: it, severity: it.finding_severity_code || null, text: '', cost: '', price_effect: '' })
}
async function save_finding() {
    await set(finding.item, {
        status_code: 'risk', finding_severity_code: finding.severity, finding_text: finding.text,
        ...(num(finding.cost) !== null ? { estimated_cost: num(finding.cost) } : {}), ...(num(finding.price_effect) !== null ? { price_effect: num(finding.price_effect) } : {}),
    })
    finding.open = false
}

onMounted(load)
</script>

<style scoped>
.u4-dd-status { max-width: 14rem; min-width: 10rem; }
</style>
