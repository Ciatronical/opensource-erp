<!-- src/features/immo/views/billing/immo.billing.vue -->
<!--
    Abrechnungen: je Haus und Jahr eine Zeile mit Status, Frist (§ 556 Abs. 3 BGB) als Ampel, Zustellstand und offenen Punkten.
    Häuser, für die das abgelaufene Jahr noch nicht abgerechnet ist, stehen als offene Aufgabe in der Liste.
    Quelle: getSettlementDeadlineOverview; fehlt sie in der Datenbank, getSettlementCockpit (dieselbe Zeilenform wird daraus gebildet).
-->
<template>
    <div class="immo-bill immo-lbl">
        <page-header :title="t('immo.bill.title')" :subtitle="t('immo.bill.subtitle')">
            <template #actions>
                <v-btn variant="tonal" prepend-icon="mdi-history" class="immo-bill-touch" :disabled="!store.can('settlement.finalize')" @click="legacy_open = true">{{ t('immo.bill.legacy.button') }}</v-btn>
                <v-btn variant="tonal" prepend-icon="mdi-calendar-multiple-check" class="immo-bill-touch" :disabled="!store.can('settlement.calculate')" @click="year_open = true">{{ t('immo.bill.year.button') }}</v-btn>
                <v-btn color="primary" variant="flat" prepend-icon="mdi-plus" class="immo-bill-touch" data-bill="create" :disabled="!store.can('settlement.calculate')" @click="openCreate({})">{{ t('immo.bill.create.button') }}</v-btn>
            </template>
        </page-header>

        <billing-owner-gate>
            <v-alert v-if="!store.can('settlement.read')" type="warning" variant="tonal">{{ t('immo.bill.no_right') }}</v-alert>
            <template v-else>
                <section-card :title="t('immo.bill.list.title')" icon="mdi-calculator-variant-outline">
                    <template #actions>
                        <v-select v-model="year" :items="year_items" item-title="title" item-value="value" :label="t('immo.bill.list.year')" density="compact" hide-details class="immo-bill__year" />
                    </template>

                    <v-progress-linear v-if="loading" indeterminate />
                    <v-alert v-if="error" type="error" variant="tonal" class="mb-3">
                        {{ store.errorText(error) }}
                        <template #append><v-btn variant="text" class="immo-bill-touch" @click="load">{{ t('immo.retry') }}</v-btn></template>
                    </v-alert>

                    <div v-if="!loading && !error" class="immo-bill__counts">
                        <v-chip v-for="a in ['red', 'yellow', 'green', 'done']" :key="a" :color="AMPEL_COLOR[a]" variant="tonal" :prepend-icon="AMPEL_ICON[a]" :class="{ 'immo-bill__count--zero': !counts[a] }">
                            {{ t(`immo.bill.counts.${a}`, { n: counts[a] || 0 }) }}
                        </v-chip>
                    </div>

                    <v-alert v-if="todo_rows.length" type="warning" variant="tonal" icon="mdi-clipboard-list-outline" class="immo-bill__todo">
                        <strong>{{ t('immo.bill.todo.title', { n: todo_rows.length }, todo_rows.length) }}</strong>
                        <div class="immo-bill__todo-text">{{ t('immo.bill.todo.text') }}</div>
                    </v-alert>

                    <div v-if="!loading && !error && !rows.length" class="immo-bill__empty">
                        <v-icon size="48" color="primary">mdi-calculator-variant-outline</v-icon>
                        <p>{{ t('immo.bill.list.empty') }}</p>
                        <v-btn color="primary" variant="flat" prepend-icon="mdi-plus" class="immo-bill-touch" :disabled="!store.can('settlement.calculate')" @click="openCreate({})">{{ t('immo.bill.create.button') }}</v-btn>
                    </div>

                    <ul v-else class="immo-bill__rows">
                        <li v-for="(r, i) in rows" :key="(r.settlement_id || 'n') + '-' + r.building_id + '-' + i" class="immo-bill__row" :class="{ 'immo-bill__row--todo': !r.settlement_id }" :data-settlement-id="r.settlement_id || ''">
                            <div class="immo-bill__house">
                                <router-link v-if="r.settlement_id" :to="{ name: 'immo-settlement', params: { id: String(r.settlement_id) } }" class="immo-bill__name">{{ r.name }}</router-link>
                                <span v-else class="immo-bill__name">{{ r.name }}</span>
                                <span class="immo-bill__period">{{ formatDate(r.period_from) }} – {{ formatDate(r.period_to) }}</span>
                            </div>
                            <div class="immo-bill__status">
                                <billing-status-chip v-if="r.status_code" :code="r.status_code" :name="r.status_name" />
                                <v-chip v-else size="small" variant="tonal" color="warning" prepend-icon="mdi-clipboard-alert-outline">{{ t('immo.bill.list.not_started') }}</v-chip>
                                <v-chip v-if="r.is_imported" size="small" variant="outlined" prepend-icon="mdi-history">{{ t('immo.bill.list.imported') }}</v-chip>
                            </div>
                            <div class="immo-bill__deadline" v-show="r.settlement_id || r.deadline_on">
                                <v-chip v-if="deliveryUnknown(r)" size="small" variant="tonal" color="warning" prepend-icon="mdi-help-circle-outline" data-bill="delivery-unknown">{{ t('immo.bill.list.delivery_unknown') }}</v-chip>
                                <billing-ampel v-else :ampel="r.ampel" :days_left="r.days_left" />
                                <span v-if="!deliveryUnknown(r)" class="immo-bill__sub">{{ t('immo.bill.list.deadline', { date: formatDate(r.deadline_on) }) }}</span>
                            </div>
                            <div class="immo-bill__delivery">
                                <template v-if="r.tenant_count">{{ t('immo.bill.list.delivered', { n: r.delivered_count, total: r.tenant_count }) }}</template>
                                <span v-else class="immo-bill__sub">–</span>
                            </div>
                            <div class="immo-bill__open">
                                <v-chip v-if="r.todo_count" size="small" color="warning" variant="tonal">{{ t('immo.bill.list.todo', { n: r.todo_count }) }}</v-chip>
                                <span v-else-if="r.settlement_id" class="immo-bill__sub">{{ t('immo.bill.list.nothing_open') }}</span>
                            </div>
                            <div class="immo-bill__go">
                                <v-btn v-if="r.settlement_id" variant="tonal" size="small" append-icon="mdi-chevron-right" class="immo-bill-touch" :to="{ name: 'immo-settlement', params: { id: String(r.settlement_id) } }">{{ t('immo.bill.list.open') }}</v-btn>
                                <v-btn v-else color="primary" variant="flat" size="small" prepend-icon="mdi-plus" class="immo-bill-touch" :disabled="!store.can('settlement.calculate')" @click="openCreate({ building_id: r.building_id, billing_group_id: r.billing_group_id, year: yearOf(r) })">{{ t('immo.bill.list.start') }}</v-btn>
                            </div>
                        </li>
                    </ul>

                    <!-- Früher nacherfasste Abrechnungen sind sonst erst nach Jahrwahl zu sehen -->
                    <v-expansion-panels v-if="!year && earlier.length" variant="accordion" class="immo-bill__earlier" data-bill="earlier">
                        <v-expansion-panel>
                            <v-expansion-panel-title>{{ t('immo.bill.list.earlier_title', { n: earlier.length }) }}</v-expansion-panel-title>
                            <v-expansion-panel-text>
                                <ul class="immo-bill-list">
                                    <li v-for="e in earlier" :key="e.id" class="immo-bill-list__item" data-bill="earlier-row">
                                        <router-link :to="{ name: 'immo-settlement', params: { id: String(e.id) } }" class="immo-bill__name">{{ e.title }}</router-link>
                                        <span class="immo-bill__sub">{{ formatDate(e.period_from) }} – {{ formatDate(e.period_to) }}</span>
                                        <v-chip size="small" variant="outlined" prepend-icon="mdi-history">{{ t('immo.bill.list.imported') }}</v-chip>
                                        <span class="immo-bill__sub">{{ e.status }}</span>
                                    </li>
                                </ul>
                            </v-expansion-panel-text>
                        </v-expansion-panel>
                    </v-expansion-panels>
                </section-card>
            </template>
        </billing-owner-gate>

        <billing-create-dialog v-model="create_open" :preset="create_preset" @created="onCreated" />
        <billing-year-dialog v-model="year_open" :year_default="year || undefined" @created="onYearCreated" />
        <billing-legacy-dialog v-model="legacy_open" @imported="onImported" />
    </div>
</template>

<script setup>
import '../../components/immo-labels.css'
import { computed, onMounted, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import * as toast from '@/core/utils/toasts.js'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate } from '../../composables/useImmoFormat.js'
import BillingOwnerGate from '../../components/billing/billing-owner-gate.vue'
import BillingAmpel from '../../components/billing/billing-ampel.vue'
import BillingStatusChip from '../../components/billing/billing-status-chip.vue'
import BillingCreateDialog from '../../components/billing/billing-create-dialog.vue'
import BillingYearDialog from '../../components/billing/billing-year-dialog.vue'
import BillingLegacyDialog from '../../components/billing/billing-legacy-dialog.vue'
import { AMPEL_COLOR, AMPEL_ICON, ensureBillingCatalogs, yearChoices } from '../../components/billing/billing.lib.js'

const { t } = useI18n()
const store = immoStore()
const router = useRouter()

const year = ref(null)   // null = "Offene und letztes Jahr" (Voreinstellung der Datenbank)
const year_items = computed(() => [{ title: t('immo.bill.list.year_open'), value: null }, ...yearChoices(6).map(y => ({ title: String(y), value: y }))])
const rows = ref([])
const counts = ref({})
const loading = ref(false)
const error = ref(null)

const create_open = ref(false)
const create_preset = ref({})
const year_open = ref(false)
const legacy_open = ref(false)

const earlier = ref([])
/** Zustelldatum unbekannt: Feld der Datenbank (deadline_state), sonst bei nacherfasster Abrechnung ohne Zustellung dieselbe Anzeige */
const deliveryUnknown = (r) => r.deadline_state ? r.deadline_state === 'delivery_unknown' : (!!r.is_imported && !!r.settlement_id && !r.delivered_count)
const todo_rows = computed(() => rows.value.filter(r => !r.settlement_id))
const yearOf = (r) => Number(String(r.period_to || '').slice(0, 4)) || undefined

async function load() {
    if (!store.owner_id) return
    loading.value = true; error.value = null
    try {
        const res = await store.immoCall('getSettlementDeadlineOverview', { owner_id: store.owner_id, ...(year.value ? { year: year.value } : {}) })
        rows.value = (res.rows || []).map(r => ({ ...r, name: r.building_name }))
        counts.value = res.counts || {}
        await loadEarlier()
    } catch (e) {
        error.value = e
        rows.value = []
    } finally {
        loading.value = false
    }
}

/** Nacherfasste Abrechnungen, die in der Standardliste (offene und letztes Jahr) nicht stehen */
async function loadEarlier() {
    earlier.value = []
    if (year.value) return
    try {
        const res = await store.immoCall('entityList', { entity: 'settlements_immo', limit: 100, sort: [{ column: 'period_from', dir: 'desc' }],
            filter: [{ column: 'owner_id', op: 'eq', value: store.owner_id }, { column: 'is_imported', op: 'eq', value: true }],
            columns: ['billing_group_id', 'period_from', 'period_to', 'status_code'] })
        const shown = new Set(rows.value.map(r => Number(r.settlement_id)).filter(Boolean))
        earlier.value = (res.rows || []).filter(r => !shown.has(Number(r.key))).map(r => ({
            id: r.key, period_from: r.values?.period_from, period_to: r.values?.period_to,
            title: r.labels?.billing_group_id || `#${r.key}`, status: r.labels?.status_code || r.values?.status_code,
        })).filter(r => r.status !== 'cancelled' && r.status !== 'Storniert')
    } catch { earlier.value = [] }
}

function openCreate(preset) { create_preset.value = preset; create_open.value = true }
function onCreated(id) { toast.success(t('immo.bill.create.created')); if (id) router.push({ name: 'immo-settlement', params: { id: String(id) } }); else load() }
function onYearCreated(created) { toast.success(t('immo.bill.year.created', { n: created.length })); load() }
function onImported(id) { toast.success(t('immo.bill.legacy.created')); if (id) router.push({ name: 'immo-settlement', params: { id: String(id) } }); else load() }

watch([() => store.owner_id, year], load)
onMounted(() => { ensureBillingCatalogs(); load() })
</script>

<style scoped>
.immo-bill { display: flex; flex-direction: column; gap: var(--oserp-gap-lg); }
.immo-bill-touch { min-height: 44px; }
.immo-bill__earlier { margin-top: var(--oserp-gap); }
.immo-bill__year { min-width: 200px; max-width: 260px; }
.immo-bill__counts { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); margin-bottom: var(--oserp-gap); }
.immo-bill__count--zero { opacity: 0.55; }
.immo-bill__todo { margin-bottom: var(--oserp-gap); }
.immo-bill__todo-text { font-size: 0.875rem; }
.immo-bill__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap); padding: var(--oserp-gap-xl); text-align: center; color: var(--oserp-text-muted); }
.immo-bill__rows { margin: 0; padding: 0; list-style: none; display: flex; flex-direction: column; }
.immo-bill__row { display: grid; grid-template-columns: minmax(200px, 2.2fr) minmax(150px, 1.2fr) minmax(170px, 1.4fr) minmax(110px, 0.9fr) minmax(110px, 0.9fr) auto; gap: var(--oserp-gap); align-items: center; padding: var(--oserp-gap) 0; border-bottom: 1px solid var(--oserp-border-soft); }
.immo-bill__row:last-child { border-bottom: 0; }
.immo-bill__row--todo { background: var(--oserp-surface-soft); padding-inline: var(--oserp-gap); border-radius: var(--oserp-radius-sm); }
.immo-bill__house { display: flex; flex-direction: column; min-width: 0; }
.immo-bill__name { font-weight: 600; overflow-wrap: anywhere; }
.immo-bill__period, .immo-bill__sub { font-size: 0.8125rem; color: var(--oserp-text-muted); }
.immo-bill__status, .immo-bill__deadline { display: flex; flex-direction: column; align-items: flex-start; gap: var(--oserp-gap-xs); }
.immo-bill__status { flex-direction: row; flex-wrap: wrap; }
.immo-bill__go { display: flex; justify-content: flex-end; }
@media (max-width: 959px) {
    .immo-bill__row { grid-template-columns: 1fr 1fr; }
    .immo-bill__house { grid-column: 1 / -1; }
    .immo-bill__go { grid-column: 1 / -1; justify-content: stretch; }
    .immo-bill__go :deep(.v-btn) { width: 100%; }
}
</style>
