<!-- src/features/immo/views/contracts/immo.rent-increases.vue -->
<!--
    Mieterhöhungen: „Wo ist eine Erhöhung möglich und wie hoch?“ – Potenzial je Vertrag (frühester Zugang, Wirksamkeit, Kappungsgrenze,
    Vergleichsmiete, Höchstbetrag, Sperren), laufende Vorgänge und Erinnerungen. Rechtsgrundlagen: §§ 557 bis 560 BGB.
-->
<template>
    <div class="immo-lbl">
        <page-header :title="t('immo.contracts.inc.title')" :subtitle="t('immo.contracts.inc.subtitle')">
            <template #actions>
                <v-text-field v-model="as_of" type="date" density="compact" hide-details class="immo-ri__date" :label="t('immo.contracts.inc.as_of')" @update:model-value="load" />
                <v-btn variant="text" size="small" icon="mdi-refresh" :aria-label="t('immo.refresh')" :loading="loading" @click="load" />
            </template>
        </page-header>
        <contracts-subnav current="immo-rent-increases" />

        <v-progress-linear v-if="loading" indeterminate class="immo-ri__progress" />
        <v-alert v-if="error" type="error" variant="tonal" class="immo-ri__alert">{{ store.errorText(error) }}<template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template></v-alert>

        <div class="immo-ri__sums">
            <div class="immo-ri__sum"><span class="immo-ri__sum-label">{{ t('immo.contracts.inc.sum_possible') }}</span><span class="immo-ri__sum-value">{{ possible.length }}</span></div>
            <div class="immo-ri__sum"><span class="immo-ri__sum-label">{{ t('immo.contracts.inc.sum_month') }}</span><span class="immo-ri__sum-value">{{ formatMoney(sum_month) }}</span><span class="immo-ri__sum-sub">{{ t('immo.contracts.inc.sum_year', { amount: formatMoney(sum_month * 12) }) }}</span></div>
            <div class="immo-ri__sum"><span class="immo-ri__sum-label">{{ t('immo.contracts.inc.sum_running') }}</span><span class="immo-ri__sum-value">{{ running.length }}</span></div>
        </div>

        <section-card :title="t('immo.contracts.inc.potential')" icon="mdi-trending-up">
            <p class="immo-ri__hint">{{ t('immo.contracts.inc.potential_hint') }}</p>
            <v-switch v-model="only_possible" color="primary" density="compact" hide-details :label="t('immo.contracts.inc.only_possible')" />
            <div v-if="!loading && !shown.length" class="immo-ri__empty"><v-icon size="x-large">mdi-trending-neutral</v-icon><p>{{ t('immo.contracts.inc.potential_empty') }}</p></div>
            <v-table v-else-if="!display.smAndDown.value" density="comfortable" class="immo-ri__table">
                <thead><tr><th>{{ t('immo.contracts.col.contract') }}</th><th class="immo-ri__num">{{ t('immo.contracts.inc.current') }}</th><th class="immo-ri__num">{{ t('immo.contracts.inc.comparative') }}</th><th class="immo-ri__num">{{ t('immo.contracts.inc.max') }}</th><th class="immo-ri__num">{{ t('immo.contracts.inc.gain') }}</th><th>{{ t('immo.contracts.inc.earliest') }}</th><th /></tr></thead>
                <tbody>
                    <tr v-for="p in shown" :key="p.contract_id">
                        <td><router-link :to="{ name: 'immo-contract', params: { id: String(p.contract_id) }, query: { tab: 'increases' } }">{{ labels.contracts[p.contract_id] || ('#' + p.contract_id) }}</router-link><div class="immo-ri__muted">{{ labels.units[p.unit_id] }}</div></td>
                        <td class="immo-ri__num">{{ formatMoney(p.current_rent) }}<div class="immo-ri__muted">{{ formatMoney(p.current_per_m2) }}/m²</div></td>
                        <td class="immo-ri__num">{{ p.comparative_per_m2 ? formatMoney(p.comparative_per_m2) + '/m²' : t('immo.contracts.inc.no_comparative') }}</td>
                        <td class="immo-ri__num"><strong>{{ formatMoney(p.max_amount) }}</strong><div class="immo-ri__muted">{{ limit_label(p) }}</div></td>
                        <td class="immo-ri__num">+{{ formatMoney(p.potential_amount) }}<div class="immo-ri__muted">{{ formatPercent(p.potential_pct) }}</div></td>
                        <td>{{ formatDate(p.earliest_receipt) }}<div class="immo-ri__muted">{{ t('immo.contracts.inc.effective', { date: formatDate(p.earliest_effective_from) }) }}</div>
                            <v-chip v-if="p.can_request && !requestNow(p)" size="x-small" variant="tonal" color="info" class="immo-ri__chip" data-inc="possible-from">{{ t('immo.contracts.inc.possible_from', { date: formatDate(p.blocked_until || p.earliest_receipt) }) }}</v-chip>
                            <v-chip v-for="b in (p.blocked || [])" :key="b.code" size="x-small" variant="tonal" color="warning" class="immo-ri__chip" :title="b.message">{{ b.message }}</v-chip></td>
                        <td class="immo-ri__act"><v-btn v-if="requestNow(p) && can_write" size="small" color="primary" variant="flat" :to="{ name: 'immo-rent-increase-new', query: { contract_id: String(p.contract_id) } }">{{ t('immo.contracts.inc.prepare') }}</v-btn></td>
                    </tr>
                </tbody>
            </v-table>
            <ul v-else class="immo-ri__cards">
                <li v-for="p in shown" :key="p.contract_id" class="immo-ri__card">
                    <router-link :to="{ name: 'immo-contract', params: { id: String(p.contract_id) }, query: { tab: 'increases' } }">{{ labels.contracts[p.contract_id] || ('#' + p.contract_id) }}</router-link>
                    <div>{{ formatMoney(p.current_rent) }} → <strong>{{ formatMoney(p.max_amount) }}</strong> (+{{ formatMoney(p.potential_amount) }})</div>
                    <div class="immo-ri__muted">{{ t('immo.contracts.inc.earliest') }}: {{ formatDate(p.earliest_receipt) }}</div>
                    <v-chip v-if="p.can_request && !requestNow(p)" size="x-small" variant="tonal" color="info" class="immo-ri__chip" data-inc="possible-from">{{ t('immo.contracts.inc.possible_from', { date: formatDate(p.blocked_until || p.earliest_receipt) }) }}</v-chip>
                    <v-chip v-for="b in (p.blocked || [])" :key="b.code" size="x-small" variant="tonal" color="warning" class="immo-ri__chip">{{ b.message }}</v-chip>
                    <v-btn v-if="requestNow(p) && can_write" size="small" color="primary" variant="flat" :to="{ name: 'immo-rent-increase-new', query: { contract_id: String(p.contract_id) } }">{{ t('immo.contracts.inc.prepare') }}</v-btn>
                </li>
            </ul>
        </section-card>

        <section-card :title="t('immo.contracts.inc.running')" icon="mdi-progress-clock">
            <div v-if="!running.length" class="immo-ri__hint">{{ t('immo.contracts.inc.running_none') }}</div>
            <v-table v-else density="comfortable">
                <thead><tr><th>{{ t('immo.contracts.col.contract') }}</th><th>{{ t('immo.contracts.inc.kind') }}</th><th>{{ t('immo.contracts.inc.status') }}</th><th class="immo-ri__num">{{ t('immo.contracts.inc.new') }}</th><th>{{ t('immo.contracts.inc.deadline') }}</th></tr></thead>
                <tbody>
                    <tr v-for="r in running" :key="r.key" class="immo-ri__row" tabindex="0" @click="open(r)" @keydown.enter="open(r)">
                        <td><router-link :to="{ name: 'immo-rent-increase', params: { id: String(r.key) } }" @click.stop>{{ r.labels.contract_id }}</router-link></td>
                        <td>{{ r.labels.increase_kind_code }}</td>
                        <td><v-chip size="small" variant="tonal">{{ r.labels.status_code }}</v-chip></td>
                        <td class="immo-ri__num">{{ formatMoney(r.values.requested_amount) }}</td>
                        <td>{{ r.values.consent_deadline ? formatDate(r.values.consent_deadline) : '–' }}</td>
                    </tr>
                </tbody>
            </v-table>
        </section-card>

        <section-card v-if="reminders.length" :title="t('immo.contracts.inc.reminders')" icon="mdi-bell-outline">
            <ul class="immo-ri__rem">
                <li v-for="(r, i) in reminders" :key="i"><router-link :to="{ name: 'immo-contract', params: { id: String(r.entity_id) }, query: { tab: 'increases' } }">{{ r.title }}</router-link><span class="immo-ri__muted"> · {{ formatDate(r.due_on) }}</span></li>
            </ul>
        </section-card>
    </div>
</template>

<script setup>
import '../../components/immo-labels.css'
import { computed, onMounted, reactive, ref } from 'vue'
import { useRouter } from 'vue-router'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import { formatDate, formatMoney, formatPercent } from '../../composables/useImmoFormat.js'
import ContractsSubnav from '../../components/contracts/contracts-subnav.vue'
import { todayIso } from '../../components/contracts/contracts-common.js'

const { t } = useI18n()
const store = immoStore()
const router = useRouter()
const display = useDisplay()
const as_of = ref(todayIso())
const potential = ref([])
const running = ref([])
const reminders = ref([])
const loading = ref(false)
const error = ref(null)
const only_possible = ref(true)
const labels = reactive({ contracts: {}, units: {} })
const can_write = computed(() => store.can('rent_increase.write'))
/** jetzt möglich: Feld der Datenbank (can_request_now), fehlt es, wie bisher can_request */
const requestNow = (p) => !!(p.can_request_now ?? p.can_request)
const possible = computed(() => potential.value.filter(p => p.can_request))
const shown = computed(() => (only_possible.value ? possible.value : potential.value))
const sum_month = computed(() => possible.value.filter(requestNow).reduce((s, p) => s + Number(p.potential_amount || 0), 0))
const limit_label = (p) => catLabel('limit_reasons_immo', p.limit_reason_code, p.limit_reason_code)
const open = (r) => router.push({ name: 'immo-rent-increase', params: { id: String(r.key) } })

async function load() {
    loading.value = true
    error.value = null
    try {
        const [pot, run, rem] = await Promise.allSettled([
            store.immoCall('getRentPotential', { as_of: as_of.value || undefined }),
            store.immoCall('entityList', { entity: 'rent_increases_immo', filter: [{ column: 'status_code', op: 'not_in', value: ['effective', 'withdrawn', 'void', 'lapsed', 'superseded'] }], sort: [{ column: 'id', dir: 'desc' }], limit: 100, columns: ['contract_id', 'increase_kind_code', 'status_code', 'requested_amount', 'consent_deadline'] }),
            store.immoCall('getLeaseReminders', { as_of: as_of.value || undefined }),
        ])
        if (pot.status === 'rejected') throw pot.reason
        potential.value = pot.value.items || []
        running.value = run.status === 'fulfilled' ? (run.value.rows || []) : []
        reminders.value = rem.status === 'fulfilled' ? (rem.value.reminders || []).filter(r => /increase|index|step|consent|suit/.test(r.reminder_type)) : []
        const cids = [...new Set(potential.value.map(p => p.contract_id))]
        const uids = [...new Set(potential.value.map(p => p.unit_id).filter(Boolean))]
        const [c, u] = await Promise.all([
            cids.length ? store.immoCall('entityLookup', { entity: 'contracts_immo', ids: cids }) : { items: [] },
            uids.length ? store.immoCall('entityLookup', { entity: 'units_immo', ids: uids }) : { items: [] },
        ])
        labels.contracts = Object.fromEntries((c.items || []).map(i => [i.key, i.label]))
        labels.units = Object.fromEntries((u.items || []).map(i => [i.key, i.label]))
    } catch (e) { error.value = e } finally { loading.value = false }
}
onMounted(load)
</script>

<style scoped>
.immo-ri__date { max-width: 11rem; }
.immo-ri__progress, .immo-ri__alert { margin: var(--oserp-gap) 0; }
.immo-ri__sums { display: flex; flex-wrap: wrap; gap: var(--oserp-gap); margin-bottom: var(--oserp-gap-lg); }
.immo-ri__sum { flex: 1 1 12rem; display: flex; flex-direction: column; padding: var(--oserp-gap) var(--oserp-gap-lg); background: var(--oserp-surface); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); }
.immo-ri__sum-label, .immo-ri__sum-sub, .immo-ri__muted, .immo-ri__hint { color: var(--oserp-text-muted); font-size: 0.8125rem; }
.immo-ri__sum-value { font-size: 1.375rem; font-weight: 600; }
.immo-ri__hint { margin-bottom: var(--oserp-gap); }
.immo-ri__table { margin-top: var(--oserp-gap); }
.immo-ri__num { text-align: right; white-space: nowrap; }
.immo-ri__act { text-align: right; white-space: nowrap; }
.immo-ri__chip { margin: var(--oserp-gap-xs) var(--oserp-gap-xs) 0 0; max-width: 18rem; }
.immo-ri__row { cursor: pointer; }
.immo-ri__row:hover, .immo-ri__row:focus-visible { background: var(--oserp-primary-faint); outline: none; }
.immo-ri__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap); padding: var(--oserp-gap-xl); color: var(--oserp-text-muted); text-align: center; }
.immo-ri__cards, .immo-ri__rem { list-style: none; margin: var(--oserp-gap) 0 0; padding: 0; display: flex; flex-direction: column; gap: var(--oserp-gap); }
.immo-ri__card { display: flex; flex-direction: column; gap: var(--oserp-gap-xs); padding: var(--oserp-gap); border: 1px solid var(--oserp-border-soft); border-radius: var(--oserp-radius-sm); }
.immo-ri__card .v-btn { align-self: flex-start; }
</style>
