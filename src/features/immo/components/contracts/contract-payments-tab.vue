<!-- src/features/immo/components/contracts/contract-payments-tab.vue -->
<!--
    Reiter „Zahlungen“: Mietkonto des Vertrags (Bereich Geld, spät gebunden). Fehlt die Funktion, kommt ein Hinweis statt eines Fehlers.
-->
<template>
    <section-card :title="t('immo.contracts.pay.title')" icon="mdi-bank-transfer">
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-else-if="missing" type="info" variant="tonal">{{ t('immo.contracts.pay.missing') }}</v-alert>
        <v-alert v-else-if="error" type="error" variant="tonal">{{ store.errorText(error) }}</v-alert>
        <template v-else>
            <p class="immo-pay__hint">{{ t('immo.contracts.pay.hint') }}</p>
            <div v-if="!lines.length" class="immo-pay__empty">{{ t('immo.contracts.pay.empty') }}</div>
            <v-table v-else density="compact">
                <thead><tr><th>{{ t('immo.contracts.pay.date') }}</th><th>{{ t('immo.contracts.pay.text') }}</th><th class="immo-pay__num">{{ t('immo.contracts.pay.debit') }}</th><th class="immo-pay__num">{{ t('immo.contracts.pay.credit') }}</th><th class="immo-pay__num">{{ t('immo.contracts.pay.balance') }}</th></tr></thead>
                <tbody>
                    <tr v-for="(l, i) in lines" :key="i">
                        <td>{{ formatDate(l.date || l.booked_on || l.due_on) }}</td>
                        <td>{{ l.text || l.title || l.label || l.kind || '' }}</td>
                        <td class="immo-pay__num">{{ l.debit !== undefined && l.debit !== null ? formatMoney(l.debit) : '' }}</td>
                        <td class="immo-pay__num">{{ l.credit !== undefined && l.credit !== null ? formatMoney(l.credit) : '' }}</td>
                        <td class="immo-pay__num">{{ l.balance !== undefined && l.balance !== null ? formatMoney(l.balance) : '' }}</td>
                    </tr>
                </tbody>
            </v-table>
        </template>
    </section-card>
</template>

<script setup>
import { computed, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatMoney } from '../../composables/useImmoFormat.js'

const props = defineProps({ contract_id: { type: Number, required: true } })
const { t } = useI18n()
const store = immoStore()
const data = ref(null)
const loading = ref(false)
const missing = ref(false)
const error = ref(null)
const lines = computed(() => data.value?.lines || data.value?.rows || data.value?.entries || data.value?.items || [])

onMounted(async () => {
    loading.value = true
    try { data.value = await store.immoCall('immo_api_account_statement', { contract_id: props.contract_id }) } catch (e) { if (e.isMissing) missing.value = true; else error.value = e } finally { loading.value = false }
})
</script>

<style scoped>
.immo-pay__hint, .immo-pay__empty { color: var(--oserp-text-muted); font-size: 0.875rem; margin-bottom: var(--oserp-gap); }
.immo-pay__num { text-align: right; white-space: nowrap; }
</style>
