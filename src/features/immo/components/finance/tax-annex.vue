<!-- src/features/immo/components/finance/tax-annex.vue -->
<!-- Anlage-V-Zuarbeit je Eigentümer und Jahr zum Durchsehen und Exportieren (kein Steuerbescheid, keine Steuerberatung) -->
<template>
    <div class="u4-stack">
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
        <template v-if="data">
            <div class="u4-grid">
                <finance-kpi :label="t('immo.finance.annex.income')" :value="formatMoney(data.income_total)" />
                <finance-kpi :label="t('immo.finance.annex.costs')" :value="formatMoney(data.costs_total)" />
                <finance-kpi :label="t('immo.finance.annex.result')" :value="formatMoney(data.result)" :tone="data.result < 0 ? 'warn' : 'good'" />
            </div>
            <v-alert v-for="w in data.warnings || []" :key="w.code" type="warning" variant="tonal" density="compact">{{ w.text }}</v-alert>
            <v-alert v-if="(data.missing_lines || []).length" type="info" variant="tonal" density="compact">{{ t('immo.finance.annex.missing', { n: data.missing_lines.length }) }}</v-alert>
            <section-card :title="t('immo.finance.annex.lines', { year })" icon="mdi-file-table-outline" plain>
                <template #actions>
                    <v-btn class="u4-labelled" size="small" variant="tonal" prepend-icon="mdi-download" @click="export_csv">{{ t('immo.finance.annex.export') }}</v-btn>
                    <v-btn class="u4-labelled" size="small" variant="tonal" prepend-icon="mdi-content-save-outline" :disabled="!store.can('finance.write')" @click="save">{{ t('immo.finance.annex.save') }}</v-btn>
                </template>
                <div class="u4-table-wrap">
                    <table class="u4-table">
                        <thead><tr><th>{{ t('immo.finance.annex.line_no') }}</th><th>{{ t('immo.finance.annex.line') }}</th><th class="u4-num">{{ t('immo.finance.dep.amount') }}</th></tr></thead>
                        <tbody>
                            <template v-for="grp in groups" :key="grp.key">
                                <tr><th colspan="3" class="u4-annex__group">{{ t(grp.income ? 'immo.finance.annex.g_income' : 'immo.finance.annex.g_costs') }}</th></tr>
                                <tr v-for="l in grp.lines" :key="l.group_code" :class="{ 'u4-muted': !l.amount }">
                                    <td>{{ l.line_no ?? '–' }}</td><td>{{ l.name }}</td><td class="u4-num">{{ formatMoney(l.amount) }}</td>
                                </tr>
                            </template>
                        </tbody>
                    </table>
                </div>
            </section-card>
        </template>
        <p class="u4-note u4-note--legal">{{ data?.note || t('immo.finance.annex.note') }} {{ t('immo.finance.tax.no_advice') }}</p>
    </div>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatMoney } from '../../composables/useImmoFormat.js'
import FinanceKpi from './finance-kpi.vue'
import { downloadText, toCsv } from './finance-util.js'
import './finance.css'

const props = defineProps({ owner_id: { type: Number, default: null }, year: { type: Number, required: true } })
const { t } = useI18n()
const store = immoStore()

const data = ref(null)
const loading = ref(false)
const error = ref(null)

const groups = computed(() => [true, false].map(income => ({ key: String(income), income, lines: (data.value?.lines || []).filter(l => l.is_income === income) })).filter(g => g.lines.length))

async function load() {
    if (!props.owner_id) { data.value = null; return }
    loading.value = true
    error.value = null
    try { data.value = await store.immoCall('getImmoTaxAnnexV', { owner_id: props.owner_id, tax_year: props.year }) } catch (e) { error.value = e } finally { loading.value = false }
}
function export_csv() {
    const rows = (data.value?.lines || []).map(l => [l.line_no ?? '', l.name, String(l.amount ?? 0).replace('.', ',')])
    downloadText(`anlage-v-${props.year}.csv`, toCsv([t('immo.finance.annex.line_no'), t('immo.finance.annex.line'), t('immo.finance.dep.amount')], rows))
}
async function save() {
    try { await store.immoCall('calculateImmoTaxForm', { owner_id: props.owner_id, tax_year: props.year, save: true }); toast.success(t('immo.finance.annex.saved')) } catch (e) { store.showError(e) }
}
watch(() => [props.owner_id, props.year], load, { immediate: true })
</script>

<style scoped>
.u4-annex__group { background: var(--oserp-surface-soft); }
</style>
