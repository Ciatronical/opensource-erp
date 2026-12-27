<!-- src/features/immo/views/money/immo.money-close.vue -->
<!--
    Periodenabschluss mit Sperre: Zeitraum wählen, Prüfliste ansehen (Vorschau), festschreiben. Danach sind Sollstellungen und
    Buchungen im Zeitraum gesperrt (Unveränderbarkeit, § 146 Abs. 4 AO, GoBD). Wiedereröffnen nur mit Begründung (mindestens 10 Zeichen);
    jede Wiedereröffnung steht im Protokoll.
-->
<template>
    <div class="immo-lbl">
        <page-header :title="t('immo.money.close.title')" :subtitle="t('immo.money.close.subtitle')" />
        <money-tabs />

        <money-owner-gate>
            <v-alert v-if="!store.can('period.close')" type="warning" variant="tonal">{{ t('immo.money.no_right') }}</v-alert>
            <template v-else>
                <section-card :title="t('immo.money.close.new')" icon="mdi-lock-clock">
                    <v-row density="compact">
                        <v-col cols="12" sm="4"><v-select v-model="kind" :items="kind_items" :label="t('immo.money.close.kind')" hide-details /></v-col>
                        <v-col cols="6" sm="4"><v-text-field v-model="from" type="date" :label="t('immo.money.charges.from')" hide-details /></v-col>
                        <v-col cols="6" sm="4"><v-text-field v-model="to" type="date" :label="t('immo.money.charges.to')" hide-details /></v-col>
                    </v-row>
                    <div class="immo-money-cl__btns">
                        <v-btn variant="tonal" prepend-icon="mdi-clipboard-check-outline" :loading="busy && !check" :disabled="!from || !to" @click="preview">{{ t('immo.money.close.check') }}</v-btn>
                    </div>
                    <template v-if="check">
                        <v-table density="compact" class="mt-3">
                            <tbody>
                                <tr><td>{{ t('immo.money.close.charges') }}</td><td class="text-end">{{ check.checklist?.charges }}</td></tr>
                                <tr><td>{{ t('immo.money.close.gross') }}</td><td class="text-end"><money-amount :value="check.checklist?.charges_gross" /></td></tr>
                                <tr :class="{ 'immo-money-cl__warn': Number(check.checklist?.open_receivables_at_end) > 0 }"><td>{{ t('immo.money.close.open') }}</td><td class="text-end"><money-amount :value="check.checklist?.open_receivables_at_end" /></td></tr>
                            </tbody>
                        </v-table>
                        <v-alert v-if="Number(check.checklist?.open_receivables_at_end) > 0" type="warning" variant="tonal" density="compact" class="mt-3">{{ t('immo.money.close.open_warn') }}</v-alert>
                        <v-alert type="info" variant="tonal" density="compact" class="mt-3">{{ t('immo.money.close.effect') }}</v-alert>
                        <v-btn color="primary" variant="flat" class="mt-3" prepend-icon="mdi-lock-outline" :loading="busy" @click="confirm_open = true">{{ t('immo.money.close.go') }}</v-btn>
                    </template>
                    <p class="immo-money-cl__law">{{ t('immo.money.close.law') }}</p>
                </section-card>

                <section-card :title="t('immo.money.close.list')" icon="mdi-history" plain class="mt-4">
                    <div v-if="!closings.length" class="immo-money-cl__none">{{ t('immo.money.close.none') }}</div>
                    <v-table v-else density="compact">
                        <thead><tr><th>{{ t('immo.money.close.kind') }}</th><th>{{ t('immo.money.close.period') }}</th><th>{{ t('immo.money.status') }}</th><th>{{ t('immo.money.close.closed_on') }}</th><th /></tr></thead>
                        <tbody>
                            <tr v-for="c in closings" :key="c.key">
                                <td>{{ catLabel('period_kinds_immo', c.values.period_kind_code, c.values.period_kind_code) }}</td>
                                <td>{{ formatDate(c.values.period_from) }} – {{ formatDate(c.values.period_to) }}</td>
                                <td><v-chip size="x-small" variant="tonal" :color="c.values.status_code === 'closed' ? 'success' : undefined" :prepend-icon="c.values.status_code === 'closed' ? 'mdi-lock-outline' : 'mdi-lock-open-outline'">{{ c.values.status_code === 'closed' ? t('immo.money.close.state_closed') : t('immo.money.close.state_open') }}</v-chip></td>
                                <td>{{ formatDate(c.values.closed_on) }}</td>
                                <td class="text-end"><v-btn v-if="c.values.status_code === 'closed'" size="x-small" variant="tonal" prepend-icon="mdi-lock-open-variant-outline" @click="openReopen(c)">{{ t('immo.money.close.reopen') }}</v-btn></td>
                            </tr>
                        </tbody>
                    </v-table>
                </section-card>
            </template>
        </money-owner-gate>

        <v-dialog v-model="confirm_open" max-width="480">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.money.close.confirm_title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="confirm_open = false" /></v-card-title>
                <v-card-text>{{ t('immo.money.close.confirm_text', { from: formatDate(from), to: formatDate(to) }) }}</v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="confirm_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="busy" @click="doClose">{{ t('immo.money.close.go') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <v-dialog v-model="reopen_open" max-width="500">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.money.close.reopen') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="reopen_open = false" /></v-card-title>
                <v-card-text>
                    <v-textarea v-model="reopen_reason" rows="2" auto-grow :label="t('immo.money.reason')" :hint="t('immo.money.close.reason_hint')" persistent-hint autofocus />
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="reopen_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="busy" :disabled="reopen_reason.trim().length < 10" @click="reopen">{{ t('immo.money.close.reopen') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import '../../components/immo-labels.css'
import { computed, onMounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import MoneyTabs from '../../components/money/money-tabs.vue'
import MoneyOwnerGate from '../../components/money/money-owner-gate.vue'
import MoneyAmount from '../../components/money/money-amount.vue'
import { formatDate } from '../../composables/useImmoFormat.js'
import { catItems, catLabel, ensureCatalog } from '../../composables/useImmoCatalog.js'
import { monthEnd, monthStart, addMonths, todayIso, useMoneyRun } from '../../composables/useMoney.js'

const { t } = useI18n()
const { store, busy, run } = useMoneyRun()
const prev_month = addMonths(monthStart(todayIso()), -1)
const kind = ref('month')
const from = ref(prev_month)
const to = ref(monthEnd(prev_month))
const check = ref(null)
const closings = ref([])
const confirm_open = ref(false)
const reopen_open = ref(false)
const reopen_reason = ref('')
const reopen_sel = ref(null)
const kind_items = computed(() => catItems('period_kinds_immo'))

async function loadList() {
    if (!store.owner_id) return
    try {
        const res = await store.immoCall('entityList', { entity: 'period_closings_immo', filter: [{ column: 'owner_id', op: 'eq', value: store.owner_id }], limit: 50, columns: ['period_kind_code', 'period_from', 'period_to', 'status_code', 'closed_on'], sort: [{ column: 'period_from', dir: 'desc' }] })
        closings.value = (res.rows || []).map(r => ({ ...r, values: Array.isArray(r.values) ? {} : r.values }))
    } catch (e) { store.showError(e) }
}
async function preview() {
    check.value = await run('immo_api_close_period', { owner_id: store.owner_id, period_from: from.value, period_to: to.value, period_kind_code: kind.value, dry_run: true })
}
async function doClose() {
    const res = await run('immo_api_close_period', { owner_id: store.owner_id, period_from: from.value, period_to: to.value, period_kind_code: kind.value, dry_run: false }, t('immo.money.close.done'))
    confirm_open.value = false
    if (res) { check.value = null; await loadList() }
}
function openReopen(c) { reopen_sel.value = c; reopen_reason.value = ''; reopen_open.value = true }
async function reopen() {
    const res = await run('immo_period_reopen', { closing_id: reopen_sel.value.key, reason: reopen_reason.value.trim() }, t('immo.money.close.reopened'))
    if (res) { reopen_open.value = false; await loadList() }
}
watch([from, to, kind], () => { check.value = null })
watch(() => store.owner_id, loadList)
onMounted(() => { ensureCatalog('period_kinds_immo'); loadList() })
</script>

<style scoped>
.immo-money-cl__btns { margin-top: var(--oserp-gap); }
.immo-money-cl__warn td { color: rgb(var(--v-theme-warning)); }
.immo-money-cl__law { margin: var(--oserp-gap) 0 0; font-size: 0.8125rem; color: var(--oserp-text-muted); }
.immo-money-cl__none { padding: var(--oserp-gap-lg); text-align: center; color: var(--oserp-text-muted); }
</style>
