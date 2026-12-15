<!-- src/features/immo/views/contracts/immo.contracts.vue -->
<!--
    Vertragsliste: Miete, Gewerbe, Pacht (wir erhalten / wir zahlen), Stellplatz, Schuppen.
    Filter nach Richtung, Art, Status, Haus und Stichtag; Summe der Soll-Miete getrennt nach Einnahmen und Ausgaben.
    Die Miete je Vertrag kommt aus getRentAt (Stand am Stichtag), Parteien und Gegenstände aus den Vertragstabellen.
-->
<template>
    <div class="immo-lbl">
        <page-header v-if="!embedded" :title="t('immo.contracts.title')" :subtitle="t('immo.contracts.subtitle')">
            <template #actions>
                <v-btn variant="text" size="small" icon="mdi-refresh" :aria-label="t('immo.refresh')" :loading="loading" @click="load" />
                <v-btn v-if="store.can('contract.write')" color="primary" variant="flat" prepend-icon="mdi-plus" :to="{ name: 'immo-contract-new' }">{{ t('immo.contracts.new') }}</v-btn>
            </template>
        </page-header>
        <contracts-subnav v-if="!embedded" current="immo-contracts" />

        <div class="immo-cl__sums">
            <div class="immo-cl__sum"><span class="immo-cl__sum-label">{{ t('immo.contracts.sum.count') }}</span><span class="immo-cl__sum-value">{{ total }}</span></div>
            <div class="immo-cl__sum"><span class="immo-cl__sum-label">{{ t('immo.contracts.sum.income') }}</span><span class="immo-cl__sum-value">{{ formatMoney(sums.income_net) }}</span><span class="immo-cl__sum-sub">{{ t('immo.contracts.sum.total_incl', { amount: formatMoney(sums.income_total) }) }}</span></div>
            <div class="immo-cl__sum"><span class="immo-cl__sum-label">{{ t('immo.contracts.sum.expense') }}</span><span class="immo-cl__sum-value">{{ formatMoney(sums.expense_net) }}</span><span class="immo-cl__sum-sub">{{ t('immo.contracts.sum.total_incl', { amount: formatMoney(sums.expense_total) }) }}</span></div>
        </div>

        <section-card :title="t('immo.contracts.filter.title')" icon="mdi-filter-outline">
            <div class="immo-cl__dir" role="group" :aria-label="t('immo.contracts.filter.direction')">
                <v-btn v-for="d in directions" :key="d.value" size="small" :variant="direction === d.value ? 'flat' : 'tonal'" :color="direction === d.value ? 'primary' : undefined" :aria-pressed="direction === d.value" @click="direction = d.value">{{ t(d.title) }}</v-btn>
            </div>
            <v-row density="compact">
                <v-col cols="12" sm="6" md="3"><v-text-field v-model="search" :label="t('immo.contracts.filter.search')" prepend-inner-icon="mdi-magnify" clearable @keydown.enter="reload" /></v-col>
                <v-col cols="12" sm="6" md="3"><v-select v-model="types" :items="type_items" :label="t('immo.contracts.filter.type')" multiple chips closable-chips clearable /></v-col>
                <v-col cols="12" sm="6" md="3"><v-select v-model="statuses" :items="status_items" :label="t('immo.contracts.filter.status')" multiple chips closable-chips clearable /></v-col>
                <v-col v-if="!scope" cols="12" sm="6" md="3"><contracts-lookup v-model="building_id" entity="buildings_immo" :label="t('immo.contracts.filter.building')" clearable /></v-col>
                <v-col cols="12" sm="6" md="3"><v-text-field v-model="on_date" type="date" :label="t('immo.contracts.filter.on_date')" :hint="t('immo.contracts.filter.on_date_hint')" persistent-hint clearable /></v-col>
            </v-row>
        </section-card>

        <v-progress-linear v-if="loading" indeterminate class="immo-cl__progress" />
        <v-alert v-if="error" type="error" variant="tonal" class="immo-cl__alert">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>

        <div v-if="!loading && !error && !rows.length" class="immo-cl__empty">
            <v-icon size="x-large">mdi-file-sign</v-icon>
            <p>{{ t('immo.contracts.empty') }}</p>
            <p class="immo-cl__hint">{{ t('immo.contracts.empty_hint') }}</p>
            <v-btn v-if="store.can('contract.write')" color="primary" variant="flat" prepend-icon="mdi-plus" :to="{ name: 'immo-contract-new' }">{{ t('immo.contracts.new') }}</v-btn>
        </div>

        <template v-else-if="rows.length">
            <v-table v-if="!display.smAndDown.value" class="immo-cl__table" density="comfortable">
                <thead>
                    <tr>
                        <th>{{ t('immo.contracts.col.contract') }}</th>
                        <th>{{ t('immo.contracts.col.counterpart') }}</th>
                        <th>{{ t('immo.contracts.col.objects') }}</th>
                        <th>{{ t('immo.contracts.col.term') }}</th>
                        <th class="immo-cl__num">{{ t('immo.contracts.col.net_rent') }}</th>
                        <th class="immo-cl__num">{{ t('immo.contracts.col.total') }}</th>
                        <th>{{ t('immo.contracts.col.status') }}</th>
                    </tr>
                </thead>
                <tbody>
                    <tr v-for="r in rows" :key="r.id" class="immo-cl__row" tabindex="0" @click="open(r)" @keydown.enter="open(r)">
                        <td>
                            <router-link :to="{ name: 'immo-contract', params: { id: String(r.id) } }" class="immo-cl__link" @click.stop>{{ r.contract_no || ('#' + r.id) }}</router-link>
                            <div class="immo-cl__title">{{ r.title }}</div>
                            <v-chip size="x-small" variant="tonal" :prepend-icon="r.direction === 'expense' ? 'mdi-arrow-up-bold-outline' : 'mdi-arrow-down-bold-outline'">{{ r.type_label }}</v-chip>
                        </td>
                        <td>{{ r.counterpart }}</td>
                        <td>{{ r.objects }}</td>
                        <td>{{ formatDate(r.valid_from) }} – {{ r.valid_to ? formatDate(r.valid_to) : t('immo.contracts.open_ended') }}</td>
                        <td class="immo-cl__num">{{ r.net === null ? '–' : formatMoney(r.net) }}</td>
                        <td class="immo-cl__num">{{ r.total === null ? '–' : formatMoney(r.total) }}</td>
                        <td><v-chip size="small" variant="tonal" :color="status_color(r.status_code)">{{ r.status_label }}</v-chip></td>
                    </tr>
                </tbody>
            </v-table>
            <ul v-else class="immo-cl__cards">
                <li v-for="r in rows" :key="r.id" class="immo-cl__card" tabindex="0" @click="open(r)" @keydown.enter="open(r)">
                    <div class="immo-cl__card-head"><span class="immo-cl__link">{{ r.contract_no || ('#' + r.id) }}</span><v-chip size="x-small" variant="tonal" :color="status_color(r.status_code)">{{ r.status_label }}</v-chip></div>
                    <div class="immo-cl__title">{{ r.title }}</div>
                    <div>{{ r.counterpart }}<template v-if="r.objects"> · {{ r.objects }}</template></div>
                    <div class="immo-cl__card-foot"><span>{{ r.type_label }}</span><strong>{{ r.total === null ? '–' : formatMoney(r.total) }}</strong></div>
                </li>
            </ul>
            <v-pagination v-if="pages > 1" v-model="page" :length="pages" density="comfortable" class="immo-cl__pages" @update:model-value="load" />
        </template>
    </div>
</template>

<script setup>
import '../../components/immo-labels.css'
import { computed, onMounted, reactive, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { catItems, catLabel } from '../../composables/useImmoCatalog.js'
import { formatDate, formatMoney } from '../../composables/useImmoFormat.js'
import ContractsSubnav from '../../components/contracts/contracts-subnav.vue'
import ContractsLookup from '../../components/contracts/contracts-lookup.vue'
import { contract_types, loadContractTypes, typeCodes, todayIso, isLandLease } from '../../components/contracts/contracts-common.js'

// Eingebettet in die Objektakte (Haus, Einheit, Grundstück, Eigentümer): scope = { type, id } begrenzt die Liste auf dieses Objekt,
// embedded blendet Kopf und Unterleiste aus.
const props = defineProps({ scope: { type: Object, default: null }, embedded: { type: Boolean, default: false } })
const { t } = useI18n()
const store = immoStore()
const router = useRouter()
const route = useRoute()
const display = useDisplay()

const TENANT_ROLES = ['tenant', 'co_tenant', 'lessee', 'subtenant', 'occupant']
const LANDLORD_ROLES = ['landlord', 'lessor']
const PER_PAGE = 20

const rows = ref([])
const total = ref(0)
const page = ref(1)
const loading = ref(false)
const error = ref(null)
const search = ref('')
const direction = ref('all')
const types = ref([])
const statuses = ref(['draft', 'offered', 'active', 'terminated'])
const building_id = ref(props.scope?.type === 'building' ? Number(props.scope.id) : (!props.scope && Number(route.query.building)) || null)   // ?building= kommt aus dem Menü des Hauses
const on_date = ref('')
const sums = reactive({ income_net: 0, income_total: 0, expense_net: 0, expense_total: 0 })

const directions = [
    { value: 'all', title: 'immo.contracts.filter.dir_all' },
    { value: 'income', title: 'immo.contracts.filter.dir_income' },
    { value: 'expense', title: 'immo.contracts.filter.dir_expense' },
]
const pages = computed(() => Math.max(1, Math.ceil(total.value / PER_PAGE)))
const type_items = computed(() => typeCodes(x => direction.value === 'all' || x.direction_code === direction.value).map(c => ({ value: c, title: catLabel('contract_types_immo', c, contract_types.value?.[c]?.name) })))
const status_items = computed(() => catItems('contract_statuses_immo'))
const status_color = (code) => ({ active: 'success', draft: 'default', offered: 'info', terminated: 'warning', ended: 'default', cancelled: 'error' })[code]

function open(r) { router.push({ name: 'immo-contract', params: { id: String(r.id) } }) }
function reload() { page.value = 1; load() }

async function building_contract_ids() {
    const sc = props.scope
    if (sc && sc.type !== 'building' && sc.type !== 'owner') {
        // Einheit oder Grundstück: Verträge, deren Gegenstand genau dieses Objekt ist
        const col = sc.type === 'unit' ? 'unit_id' : 'plot_id'
        const objs = await store.immoCall('entityList', { entity: 'contract_objects_immo', filter: [{ column: col, op: 'eq', value: Number(sc.id) }], limit: 500, columns: ['contract_id'] })
        return [...new Set((objs.rows || []).map(r => r.values.contract_id))]
    }
    if (!building_id.value) return null
    const units = await store.immoCall('entityList', { entity: 'units_immo', filter: [{ column: 'building_id', op: 'eq', value: building_id.value }], limit: 500, columns: ['name'] })
    const unit_ids = (units.rows || []).map(u => u.key)
    const objs = await store.immoCall('entityList', { entity: 'contract_objects_immo', filter: [{ column: 'building_id', op: 'eq', value: building_id.value }], limit: 500, columns: ['contract_id'] })
    const by_unit = unit_ids.length ? await store.immoCall('entityList', { entity: 'contract_objects_immo', filter: [{ column: 'unit_id', op: 'in', value: unit_ids }], limit: 500, columns: ['contract_id'] }) : { rows: [] }
    return [...new Set([...(objs.rows || []), ...(by_unit.rows || [])].map(r => r.values.contract_id))]
}

async function load() {
    loading.value = true
    error.value = null
    try {
        await loadContractTypes()
        const filter = []
        const allowed = types.value.length ? types.value : typeCodes(x => direction.value === 'all' || x.direction_code === direction.value)
        filter.push({ column: 'contract_type_code', op: 'in', value: allowed.length ? allowed : ['-'] })
        if (statuses.value.length) filter.push({ column: 'status_code', op: 'in', value: statuses.value })
        const ids = await building_contract_ids()
        if (props.scope?.type === 'owner') filter.push({ column: 'owner_id', op: 'eq', value: Number(props.scope.id) })
        if (ids) filter.push({ column: 'id', op: 'in', value: ids.length ? ids : [0] })
        const payload = { entity: 'contracts_immo', filter, limit: PER_PAGE, offset: (page.value - 1) * PER_PAGE, sort: [{ column: 'contract_no', dir: 'asc' }], columns: ['contract_no', 'title', 'contract_type_code', 'status_code', 'valid_from', 'valid_to', 'owner_id'] }
        if (search.value) payload.search = search.value
        if (on_date.value) payload.on_date = on_date.value
        const res = await store.immoCall('entityList', payload)
        total.value = res.total || 0
        const list = res.rows || []
        const cids = list.map(r => r.key)
        const day = on_date.value || todayIso()
        let parties = [], objects = []
        if (cids.length) {
            const [pp, oo] = await store.immoBatch([
                { fn: 'entityList', payload: { entity: 'contract_parties_immo', filter: [{ column: 'contract_id', op: 'in', value: cids }], limit: 500, columns: ['contract_id', 'party_id', 'role_type_code', 'is_primary', 'valid_from', 'valid_to'] } },
                { fn: 'entityList', payload: { entity: 'contract_objects_immo', filter: [{ column: 'contract_id', op: 'in', value: cids }], limit: 500, columns: ['contract_id', 'unit_id', 'building_id', 'plot_id', 'object_role_code', 'valid_from', 'valid_to'] } },
            ])
            parties = pp.rows || []
            objects = oo.rows || []
        }
        const rents = await Promise.allSettled(cids.map(id => store.immoCall('getRentAt', { contract_id: id, date: day })))
        const active_on = (v) => (!v.valid_from || v.valid_from <= day) && (!v.valid_to || v.valid_to >= day)
        sums.income_net = sums.income_total = sums.expense_net = sums.expense_total = 0
        rows.value = list.map((r, i) => {
            const v = r.values
            const dir = contract_types.value?.[v.contract_type_code]?.direction_code
            const mine = parties.filter(p => p.values.contract_id === r.key && active_on(p.values))
            const want = dir === 'expense' ? LANDLORD_ROLES : TENANT_ROLES
            const cp = mine.filter(p => want.includes(p.values.role_type_code)).sort((a, b) => Number(b.values.is_primary) - Number(a.values.is_primary))
            const counterpart = cp.map(p => p.labels.party_id).join(', ')
            const objs = objects.filter(o => o.values.contract_id === r.key && active_on(o.values)).map(o => o.labels.unit_id || o.labels.building_id || o.labels.plot_id).filter(Boolean).join(', ')
            const rent = rents[i].status === 'fulfilled' ? rents[i].value : null
            const net = rent ? (rent.items || []).filter(x => x.counts_as_net_cold_rent || (isLandLease(v.contract_type_code) && !/^prepayment|^flat_rate/.test(x.item_type_code))).reduce((s, x) => s + Number(x.monthly_amount || 0), 0) : null
            const sum_total = rent ? Number(rent.total || 0) : null
            if (rent && ['active', 'terminated'].includes(v.status_code)) {
                if (dir === 'expense') { sums.expense_net += net; sums.expense_total += sum_total } else if (dir === 'income') { sums.income_net += net; sums.income_total += sum_total }
            }
            return { id: r.key, ...v, direction: dir, type_label: r.labels.contract_type_code, status_label: r.labels.status_code, counterpart, objects: objs, net, total: sum_total }
        })
    } catch (e) {
        error.value = e
        rows.value = []
    } finally {
        loading.value = false
    }
}

let first = true
watch([direction, types, statuses, building_id, on_date], () => { if (first) return; reload() })
onMounted(async () => { await load(); first = false })
</script>

<style scoped>
.immo-cl__sums { display: flex; flex-wrap: wrap; gap: var(--oserp-gap); margin-bottom: var(--oserp-gap-lg); }
.immo-cl__sum { flex: 1 1 12rem; display: flex; flex-direction: column; padding: var(--oserp-gap) var(--oserp-gap-lg); background: var(--oserp-surface); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); }
.immo-cl__sum-label { color: var(--oserp-text-muted); font-size: 0.8125rem; }
.immo-cl__sum-value { font-size: 1.375rem; font-weight: 600; }
.immo-cl__sum-sub { color: var(--oserp-text-muted); font-size: 0.8125rem; }
.immo-cl__dir { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); margin-bottom: var(--oserp-gap); }
.immo-cl__progress { margin: var(--oserp-gap) 0; }
.immo-cl__alert { margin: var(--oserp-gap) 0; }
.immo-cl__table { margin-top: var(--oserp-gap-lg); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); }
.immo-cl__row { cursor: pointer; }
.immo-cl__row:hover, .immo-cl__row:focus-visible { background: var(--oserp-primary-faint); outline: none; }
.immo-cl__num { text-align: right; white-space: nowrap; }
.immo-cl__link { color: var(--oserp-primary); font-weight: 600; text-decoration: none; }
.immo-cl__title { color: var(--oserp-text-muted); font-size: 0.875rem; }
.immo-cl__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap); padding: var(--oserp-gap-xl); text-align: center; color: var(--oserp-text-muted); }
.immo-cl__hint { max-width: 36rem; font-size: 0.875rem; }
.immo-cl__cards { list-style: none; padding: 0; margin: var(--oserp-gap-lg) 0 0; display: flex; flex-direction: column; gap: var(--oserp-gap); }
.immo-cl__card { padding: var(--oserp-gap) var(--oserp-gap-lg); background: var(--oserp-surface); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); cursor: pointer; }
.immo-cl__card-head, .immo-cl__card-foot { display: flex; justify-content: space-between; align-items: center; gap: var(--oserp-gap); }
.immo-cl__card-foot { color: var(--oserp-text-muted); margin-top: var(--oserp-gap-xs); }
.immo-cl__pages { margin-top: var(--oserp-gap-lg); }
</style>
