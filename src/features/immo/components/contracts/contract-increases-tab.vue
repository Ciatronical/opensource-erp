<!-- src/features/immo/components/contracts/contract-increases-tab.vue -->
<!--
    Reiter „Mieterhöhung“ der Vertragsakte: Möglichkeit nach § 558 (frühester Termin, Höchstbetrag, Sperren) und die Vorgänge des Vertrags.
-->
<template>
    <div class="immo-it">
        <section-card :title="t('immo.contracts.inc.possible')" icon="mdi-trending-up">
            <v-progress-linear v-if="loading" indeterminate />
            <v-alert v-else-if="opt_error" type="info" variant="tonal" density="compact">{{ store.errorText(opt_error) }}</v-alert>
            <template v-else-if="opt">
                <v-alert v-for="b in (opt.blocked || [])" :key="b.code" :type="b.hard ? 'warning' : 'info'" variant="tonal" density="compact" class="immo-it__block">{{ b.message }}<span v-if="b.until"> ({{ t('immo.contracts.inc.until', { date: formatDate(b.until) }) }})</span></v-alert>
                <v-alert v-if="opt.can_request && opt.can_request_now === false" type="info" variant="tonal" density="compact" class="immo-it__block" data-inc="possible-from">{{ t('immo.contracts.inc.possible_from', { date: formatDate(opt.blocked_until || opt.earliest_receipt) }) }}</v-alert>
                <dl class="immo-it__kv">
                    <dt>{{ t('immo.contracts.inc.current') }}</dt><dd>{{ formatMoney(opt.current_rent) }} ({{ formatMoney(opt.current_per_m2) }} {{ t('immo.contracts.inc.per_m2') }})</dd>
                    <dt>{{ t('immo.contracts.inc.earliest') }}</dt><dd>{{ formatDate(opt.earliest_receipt) }} → {{ t('immo.contracts.inc.effective', { date: formatDate(opt.earliest_effective_from) }) }}</dd>
                    <dt>{{ t('immo.contracts.inc.max') }}</dt><dd><strong>{{ formatMoney(opt.max_amount) }}</strong> (+{{ formatMoney(opt.increase_amount) }}, {{ formatPercent(opt.increase_pct) }}) · {{ limit_text }}</dd>
                </dl>
                <p class="immo-it__legal">{{ t('immo.contracts.inc.legal') }}</p>
                <v-btn v-if="can_write" color="primary" variant="flat" prepend-icon="mdi-plus" :disabled="!(opt.can_request_now ?? opt.can_request)" :to="{ name: 'immo-rent-increase-new', query: { contract_id: String(contract_id) } }">{{ t('immo.contracts.inc.start') }}</v-btn>
            </template>
        </section-card>

        <section-card :title="t('immo.contracts.inc.list')" icon="mdi-format-list-bulleted">
            <div v-if="!rows.length" class="immo-it__empty">{{ t('immo.contracts.inc.none') }}</div>
            <v-table v-else density="comfortable">
                <thead><tr><th>{{ t('immo.contracts.inc.kind') }}</th><th>{{ t('immo.contracts.inc.status') }}</th><th class="immo-it__num">{{ t('immo.contracts.inc.old') }}</th><th class="immo-it__num">{{ t('immo.contracts.inc.new') }}</th><th>{{ t('immo.contracts.inc.from') }}</th></tr></thead>
                <tbody>
                    <tr v-for="r in rows" :key="r.key" class="immo-it__row" tabindex="0" @click="open(r)" @keydown.enter="open(r)">
                        <td><router-link :to="{ name: 'immo-rent-increase', params: { id: String(r.key) } }" @click.stop>{{ r.labels.increase_kind_code }}</router-link></td>
                        <td><v-chip size="small" variant="tonal">{{ r.labels.status_code }}</v-chip></td>
                        <td class="immo-it__num">{{ formatMoney(r.values.old_amount) }}</td>
                        <td class="immo-it__num">{{ formatMoney(r.values.approved_amount ?? r.values.requested_amount) }}</td>
                        <td>{{ formatDate(r.values.effective_from) }}</td>
                    </tr>
                </tbody>
            </v-table>
        </section-card>
    </div>
</template>

<script setup>
import { computed, onMounted, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import { formatDate, formatMoney, formatPercent } from '../../composables/useImmoFormat.js'

const props = defineProps({ data: { type: Object, required: true }, contract_id: { type: Number, required: true }, readonly: Boolean })
defineEmits(['changed'])
const { t } = useI18n()
const store = immoStore()
const router = useRouter()
const opt = ref(null)
const opt_error = ref(null)
const rows = ref([])
const loading = ref(false)
const can_write = computed(() => !props.readonly && store.can('rent_increase.write'))
const limit_text = computed(() => opt.value ? catLabel('limit_reasons_immo', opt.value.limit_reason_code, opt.value.limit_reason_code) : '')

function open(r) { router.push({ name: 'immo-rent-increase', params: { id: String(r.key) } }) }
async function load() {
    loading.value = true
    opt_error.value = null
    try {
        const [o, l] = await Promise.allSettled([
            store.immoCall('getRentIncreaseOptions', { contract_id: props.contract_id }),
            store.immoCall('entityList', { entity: 'rent_increases_immo', filter: [{ column: 'contract_id', op: 'eq', value: props.contract_id }], sort: [{ column: 'id', dir: 'desc' }], limit: 100, columns: ['increase_kind_code', 'status_code', 'old_amount', 'requested_amount', 'approved_amount', 'effective_from'] }),
        ])
        opt.value = o.status === 'fulfilled' ? o.value : null
        opt_error.value = o.status === 'rejected' ? o.reason : null
        rows.value = l.status === 'fulfilled' ? (l.value.rows || []) : []
    } finally { loading.value = false }
}
watch(() => props.data, load)
onMounted(load)
</script>

<style scoped>
.immo-it { display: flex; flex-direction: column; gap: var(--oserp-gap-lg); }
.immo-it__kv { display: grid; grid-template-columns: minmax(9rem, max-content) 1fr; gap: var(--oserp-gap-xs) var(--oserp-gap-lg); margin: var(--oserp-gap) 0; }
.immo-it__kv dd { margin: 0; }
.immo-it__block { margin-bottom: var(--oserp-gap-sm); }
.immo-it__legal, .immo-it__empty { color: var(--oserp-text-muted); font-size: 0.875rem; margin-bottom: var(--oserp-gap); }
.immo-it__num { text-align: right; white-space: nowrap; }
.immo-it__row { cursor: pointer; }
.immo-it__row:hover, .immo-it__row:focus-visible { background: var(--oserp-primary-faint); outline: none; }
@media (max-width: 600px) { .immo-it__kv { grid-template-columns: 1fr; } }
</style>
