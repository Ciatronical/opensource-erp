<!-- src/features/immo/components/finance/tax-capex.vue -->
<!-- Investitionen und Erhaltungsaufwand: Einordnung, 15-Prozent-Grenze (anschaffungsnahe Herstellungskosten), Verteilung nach § 82b EStDV -->
<template>
    <div class="u4-stack">
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>

        <section-card v-for="w in watches" :key="w.acquisition_id" :title="t('immo.finance.capex.ank_title', { title: w.title })" icon="mdi-speedometer">
            <div class="u4-row">
                <span><span class="u4-dot" :class="`u4-dot--${{ ok: 'green', watching: 'green', near_limit: 'yellow', exceeded: 'red' }[w.ank.status] || ''}`" />{{ t(`immo.finance.capex.ank_state.${w.ank.status}`) }}</span>
                <span class="u4-grow u4-small u4-muted">{{ t('immo.finance.capex.window', { from: formatDate(w.ank.window_from), to: formatDate(w.ank.window_to) }) }}</span>
            </div>
            <div class="u4-bar" role="progressbar" :aria-valuenow="w.ank.ratio_pct" aria-valuemin="0" :aria-valuemax="w.ank.threshold_pct">
                <div class="u4-bar__fill" :class="{ 'u4-bar__fill--warn': w.ank.ratio_pct >= w.ank.warn_pct, 'u4-bar__fill--bad': w.ank.ratio_pct >= w.ank.threshold_pct }" :style="{ width: Math.min(100, (w.ank.ratio_pct / w.ank.threshold_pct) * 100) + '%' }" />
            </div>
            <p class="u4-small">
                {{ t('immo.finance.capex.ank_text', { ratio: formatPercent(w.ank.ratio_pct), limit: formatPercent(w.ank.threshold_pct), left: formatMoney(w.ank.remaining_before_exceeding) }) }}
            </p>
            <p class="u4-note u4-note--legal">{{ t('immo.finance.capex.ank_legal') }} {{ w.ank.legal_ref }}</p>
        </section-card>

        <section-card :title="t('immo.finance.capex.list')" icon="mdi-hammer-wrench" plain>
            <template #actions><v-btn class="u4-labelled" v-if="store.can('finance.write')" size="small" variant="tonal" prepend-icon="mdi-plus" @click="open_form">{{ t('immo.finance.capex.add') }}</v-btn></template>
            <div v-if="!capex.length && !loading" class="u4-empty"><p>{{ t('immo.finance.capex.empty') }}</p><p class="u4-small">{{ t('immo.finance.capex.empty_hint') }}</p></div>
            <div v-else class="u4-table-wrap">
                <table class="u4-table">
                    <thead><tr><th>{{ t('immo.finance.capex.title') }}</th><th>{{ t('immo.finance.capex.paid_on') }}</th><th class="u4-num">{{ t('immo.finance.capex.amount') }}</th><th>{{ t('immo.finance.capex.class') }}</th><th /></tr></thead>
                    <tbody>
                        <tr v-for="c in capex" :key="c.id">
                            <td>{{ c.title }}</td>
                            <td>{{ formatDate(c.paid_on) }}</td>
                            <td class="u4-num">{{ formatMoney(c.amount_net) }}</td>
                            <td>
                                <span v-if="c.class_code">{{ catLabel('expenditure_classes_immo', c.class_code) }}</span>
                                <span v-else class="u4-muted">{{ t('immo.finance.capex.unclassified') }}</span>
                                <span v-if="c.suggested_class_code && c.suggested_class_code !== c.class_code" class="u4-small u4-muted"> ({{ t('immo.finance.capex.suggested', { name: catLabel('expenditure_classes_immo', c.suggested_class_code) }) }})</span>
                            </td>
                            <td class="u4-num">
                                <v-btn size="x-small" variant="text" :disabled="!store.can('finance.admin')" @click="classify(c)">{{ t('immo.finance.capex.classify') }}</v-btn>
                                <v-btn size="x-small" variant="text" @click="distribute(c)">{{ t('immo.finance.capex.distribute') }}</v-btn>
                            </td>
                        </tr>
                    </tbody>
                </table>
            </div>
        </section-card>

        <v-dialog v-model="form_open" max-width="560" :fullscreen="display.xs.value">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.finance.capex.add') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="form_open = false" /></v-card-title>
                <v-card-text class="u4-stack">
                    <v-text-field v-model="form.title" :label="t('immo.finance.capex.title')" autofocus />
                    <immo-field v-model="form.building_id" :column="building_column" entity="capital_expenditures_immo" :label_text="t('immo.finance.capex.building')" :error="errors.building_id" />
                    <v-select v-model="form.acquisition_id" :items="acq_items" :label="t('immo.finance.dep.acquisition')" clearable />
                    <div class="u4-fields">
                        <v-text-field v-model="form.amount_net" type="number" min="0" :label="t('immo.finance.capex.amount')" suffix="€" />
                        <v-text-field v-model="form.paid_on" type="date" :label="t('immo.finance.capex.paid_on')" />
                        <v-text-field v-model="form.performed_to" type="date" :label="t('immo.finance.capex.performed_to')" />
                    </div>
                    <v-checkbox v-model="form.is_extension" :label="t('immo.finance.capex.is_extension')" hide-details color="primary" />
                    <v-checkbox v-model="form.is_recurring_maintenance" :label="t('immo.finance.capex.is_recurring')" hide-details color="primary" />
                    <v-alert v-if="form_error" type="error" variant="tonal" density="compact">{{ store.errorText(form_error) }}</v-alert>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="form_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :disabled="!form.title || !form.amount_net" @click="save">{{ t('immo.save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <v-dialog v-model="class_open" max-width="520">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.finance.capex.classify') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="class_open = false" /></v-card-title>
                <v-card-text class="u4-stack">
                    <v-select v-model="class_code" :items="class_items" :label="t('immo.finance.capex.class')" />
                    <p v-if="class_info" class="u4-note">{{ class_info }}</p>
                    <p class="u4-note u4-note--legal">{{ t('immo.finance.capex.class_legal') }}</p>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="class_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :disabled="!class_code" @click="confirm_class">{{ t('immo.save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <v-dialog v-model="dist_open" max-width="480">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.finance.capex.distribute') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="dist_open = false" /></v-card-title>
                <v-card-text class="u4-stack">
                    <p class="u4-note u4-note--legal">{{ t('immo.finance.capex.dist_legal') }}</p>
                    <div class="u4-fields">
                        <v-select v-model="dist.years" :items="[2, 3, 4, 5]" :label="t('immo.finance.capex.dist_years')" @update:model-value="run_dist" />
                        <v-text-field v-model="dist.start_year" type="number" :label="t('immo.finance.capex.dist_start')" @update:model-value="run_dist" />
                    </div>
                    <v-alert v-if="dist_error" type="error" variant="tonal" density="compact">{{ store.errorText(dist_error) }}</v-alert>
                    <table v-if="dist.plan.length" class="u4-table"><tbody><tr v-for="p in dist.plan" :key="p.year"><td>{{ p.year }}</td><td class="u4-num">{{ formatMoney(p.amount) }}</td></tr></tbody></table>
                </v-card-text>
                <v-card-actions><v-spacer /><v-btn variant="text" @click="dist_open = false">{{ t('immo.close') }}</v-btn></v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, reactive, ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatMoney, formatPercent } from '../../composables/useImmoFormat.js'
import { catItems, catLabel } from '../../composables/useImmoCatalog.js'
import ImmoField from '../immo-field.vue'
import { compact, num, today } from './finance-util.js'
import './finance.css'

const props = defineProps({ owner_id: { type: Number, default: null } })
const { t } = useI18n()
const display = useDisplay()
const store = immoStore()

const capex = ref([])
const watches = ref([])
const acquisitions = ref([])
const loading = ref(false)
const error = ref(null)
const form_open = ref(false)
const form_error = ref(null)
const errors = reactive({})
const building_column = computed(() => ({ name: 'building_id', kind: 'reference', required: false, ref: { type: 'table', entity: 'buildings_immo' }, label: t('immo.finance.capex.building') }))
const form = reactive({ title: '', building_id: null, acquisition_id: null, amount_net: '', paid_on: '', performed_to: '', is_extension: false, is_recurring_maintenance: false })
const class_open = ref(false)
const class_code = ref(null)
const class_target = ref(null)
const class_defs = ref({})
const dist_open = ref(false)
const dist = reactive({ id: null, years: 3, start_year: new Date().getFullYear(), plan: [] })
const dist_error = ref(null)

const acq_items = computed(() => acquisitions.value.map(a => ({ value: a.id, title: a.title || `#${a.id}` })))
const class_items = computed(() => catItems('expenditure_classes_immo'))
const class_info = computed(() => class_defs.value[class_code.value] || '')

async function load() {
    if (!props.owner_id) { capex.value = []; watches.value = []; return }
    loading.value = true
    error.value = null
    try {
        const [c, a, cl] = await store.immoBatch([
            { fn: 'getImmoCapex', payload: { owner_id: props.owner_id } },
            { fn: 'getImmoAcquisitions', payload: { owner_id: props.owner_id } },
            { fn: 'entityList', payload: { entity: 'expenditure_classes_immo', limit: 50, columns: ['code', 'name', 'legal_ref', 'note'] } },
        ])
        capex.value = c.capex || []
        acquisitions.value = a.acquisitions || []
        class_defs.value = Object.fromEntries((cl.rows || []).map(r => [r.key, [r.values.legal_ref, r.values.note].filter(Boolean).join(': ')]))
        const per = acquisitions.value.length ? await store.immoBatch(acquisitions.value.map(x => ({ fn: 'getImmoCapex', payload: { owner_id: props.owner_id, acquisition_id: x.id } }))) : []
        watches.value = per.map((r, i) => ({ acquisition_id: acquisitions.value[i].id, title: acquisitions.value[i].title || `#${acquisitions.value[i].id}`, ank: r.ank_15pct })).filter(w => w.ank && w.ank.threshold_pct)
    } catch (e) { error.value = e } finally { loading.value = false }
}
function open_form() { Object.assign(form, { title: '', building_id: null, acquisition_id: null, amount_net: '', paid_on: today(), performed_to: '', is_extension: false, is_recurring_maintenance: false }); form_error.value = null; form_open.value = true }
async function save() {
    form_error.value = null
    try {
        await store.immoCall('saveImmoCapex', { capex: compact({ ...form, owner_id: props.owner_id, amount_net: num(form.amount_net), is_extension: form.is_extension || null, is_recurring_maintenance: form.is_recurring_maintenance || null }) })
        form_open.value = false
        await load()
    } catch (e) { form_error.value = e; Object.assign(errors, store.fieldErrors(e)) }
}
function classify(c) { class_target.value = c; class_code.value = c.class_code || c.suggested_class_code || null; class_open.value = true }
async function confirm_class() {
    try { await store.immoCall('confirmImmoCapexClass', { capex_id: class_target.value.id, class_code: class_code.value }); class_open.value = false; await load() } catch (e) { store.showError(e) }
}
function distribute(c) { dist.id = c.id; dist.plan = []; dist_error.value = null; dist_open.value = true; run_dist() }
async function run_dist() {
    dist_error.value = null
    try { dist.plan = (await store.immoCall('distributeImmoCapex', { expenditure_id: dist.id, distribution_years: Number(dist.years), start_year: Number(dist.start_year) })).plan || [] } catch (e) { dist.plan = []; dist_error.value = e }
}
watch(() => props.owner_id, load, { immediate: true })
</script>
