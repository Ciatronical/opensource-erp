<!-- src/features/immo/views/money/immo.money-dunning.vue -->
<!--
    Mahnwesen: Mahnvorschläge mit Stufe, Zinsen (Rechenweg sichtbar), Gebühr und Hinweis auf den kündigungsrelevanten Rückstand;
    Mahnung anlegen, Mahnschreiben erzeugen (Schriftverkehr, Entwurf), Zahlungsvereinbarung (Raten, Stundung), Ausbuchen mit
    Begründung, Mietminderung erfassen. Bereits angelegte Mahnungen mit Versandstand.
    Rechtsgrundlage: § 286 BGB (Verzug), § 288 BGB (Verzugszinsen), § 543 Abs. 2 Satz 1 Nr. 3 und § 569 Abs. 3 BGB (Kündigung wegen Zahlungsverzug).
-->
<template>
    <div class="immo-lbl">
        <page-header :title="t('immo.money.dunning.title')" :subtitle="t('immo.money.dunning.subtitle')">
            <template #actions>
                <v-btn variant="text" size="small" prepend-icon="mdi-scale-balance" :disabled="!store.owner_id" @click="compliance_open = true">{{ t('immo.money.legal_check') }}</v-btn>
                <v-btn variant="tonal" size="small" prepend-icon="mdi-refresh" :loading="loading" @click="load">{{ t('immo.refresh') }}</v-btn>
            </template>
        </page-header>
        <money-tabs :counts="{ dunning: proposals.length }" />

        <money-owner-gate>
            <v-alert v-if="!store.can('dunning.write')" type="warning" variant="tonal">{{ t('immo.money.no_right') }}</v-alert>
            <template v-else>
                <v-alert v-if="focus_contract" type="info" variant="tonal" density="compact" class="mb-3" closable @click:close="clearFocus">{{ t('immo.money.dunning.focus') }}</v-alert>
                <v-progress-linear v-if="loading && !data" indeterminate />
                <v-alert v-else-if="error" type="error" variant="tonal">
                    {{ store.errorText(error) }}
                    <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
                </v-alert>
                <template v-else>
                    <div v-if="!proposals.length" class="immo-money-dn__empty">
                        <v-icon size="x-large">mdi-email-check-outline</v-icon>
                        <p class="immo-money-dn__empty-title">{{ t('immo.money.dunning.none') }}</p>
                        <p>{{ t('immo.money.dunning.none_hint') }}</p>
                    </div>
                    <article v-for="p in proposals" :key="p.contract_id" class="immo-money-dn__card">
                        <header class="immo-money-dn__head">
                            <div>
                                <router-link class="immo-money-dn__who" :to="{ name: 'immo-money-account', params: { id: String(p.contract_id) } }">{{ p.party }}</router-link>
                                <div class="immo-money-dn__meta">{{ names[p.contract_id] }} · {{ t('immo.money.dunning.days', { n: p.days_overdue }) }} · {{ formatDate(p.oldest_due) }}</div>
                            </div>
                            <div class="immo-money-dn__total">
                                <span>{{ t('immo.money.dunning.total') }}</span>
                                <strong><money-amount :value="p.total" /></strong>
                            </div>
                        </header>

                        <v-alert v-if="p.arrears?.threshold_reached" type="warning" variant="tonal" density="compact" icon="mdi-gavel" class="mb-3">
                            <strong>{{ t('immo.money.accounts.law543') }}</strong>: {{ t('immo.money.dunning.threshold', { months: formatNumber(p.arrears.arrears_months, 1), terms: p.arrears.terms, rent: formatMoney(p.arrears.monthly_rent) }) }}
                        </v-alert>
                        <v-alert v-if="p.payment_plan_id" type="info" variant="tonal" density="compact" class="mb-3">{{ t('immo.money.dunning.has_plan') }}</v-alert>
                        <v-alert v-for="(b, i) in p.blocked || []" :key="i" type="warning" variant="tonal" density="compact" class="mb-2">{{ blockedText(b) }}</v-alert>
                        <v-alert v-if="p.warning" type="warning" variant="tonal" density="compact" class="mb-2">{{ p.warning }}</v-alert>

                        <div class="immo-money-dn__sums">
                            <div><span>{{ t('immo.money.dunning.principal') }}</span><money-amount :value="p.open" /></div>
                            <div><span>{{ t('immo.money.dunning.interest') }}</span><money-amount :value="p.interest" /></div>
                            <div><span>{{ t('immo.money.dunning.fee') }}</span><money-amount :value="p.fee" /></div>
                        </div>

                        <details class="immo-money-dn__calc">
                            <summary>{{ t('immo.money.dunning.calc') }}</summary>
                            <p class="immo-money-dn__calc-text">{{ t('immo.money.dunning.calc_text', { rule: ruleText(p), base: formatNumber(p.base_rate_pct, 4) }) }}</p>
                            <v-table density="compact">
                                <thead><tr><th>{{ t('immo.money.plan.item') }}</th><th class="text-end">{{ t('immo.money.plan.due') }}</th><th class="text-end">{{ t('immo.money.dunning.default_since') }}</th><th class="text-end">{{ t('immo.money.accounts.days') }}</th><th class="text-end">{{ t('immo.money.account.open') }}</th><th class="text-end">{{ t('immo.money.dunning.interest') }}</th><th /></tr></thead>
                                <tbody>
                                    <tr v-for="c in p.charges" :key="c.charge_id">
                                        <td>{{ kindLabel(c.kind) }}</td>
                                        <td class="text-end">{{ formatDate(c.due_date) }}</td>
                                        <td class="text-end">{{ formatDate(c.default_since) }}</td>
                                        <td class="text-end">{{ c.days_overdue }}</td>
                                        <td class="text-end"><money-amount :value="c.open" /></td>
                                        <td class="text-end"><money-amount :value="c.interest" /></td>
                                        <td class="text-end"><v-btn size="x-small" variant="text" icon="mdi-eraser" :aria-label="t('immo.money.charge.writeoff_title')" :title="t('immo.money.charge.writeoff_title')" @click="openWriteoff(p, c)" /></td>
                                    </tr>
                                </tbody>
                            </v-table>
                        </details>

                        <v-row density="compact" class="mt-2 immo-money-dn__form">
                            <v-col cols="12" sm="5">
                                <v-select v-model="form[p.contract_id].level_code" :items="level_items" :label="t('immo.money.dunning.level')" hide-details />
                            </v-col>
                            <v-col cols="6" sm="3"><v-text-field v-model="form[p.contract_id].pay_days" type="number" min="1" :label="t('immo.money.dunning.pay_days')" hide-details /></v-col>
                            <v-col cols="6" sm="4"><v-text-field v-model="form[p.contract_id].fee" type="number" min="0" step="0.01" :label="t('immo.money.dunning.fee')" :hint="levelHint(form[p.contract_id].level_code)" persistent-hint /></v-col>
                        </v-row>
                        <p v-if="level_info[form[p.contract_id].level_code]?.legal_ref" class="immo-money-dn__law">{{ level_info[form[p.contract_id].level_code].legal_ref }}</p>
                        <p v-if="level_info[form[p.contract_id].level_code]?.needs_proof_of_delivery" class="immo-money-dn__law"><v-icon size="small">mdi-email-fast-outline</v-icon> {{ t('immo.money.dunning.proof') }}</p>

                        <footer class="immo-money-dn__act">
                            <v-btn color="primary" variant="flat" prepend-icon="mdi-file-document-plus-outline" :loading="busy_contract === p.contract_id" @click="create(p)">{{ t('immo.money.dunning.create') }}</v-btn>
                            <v-btn variant="tonal" size="small" prepend-icon="mdi-calendar-clock" @click="openPlan(p)">{{ t('immo.money.account.plan') }}</v-btn>
                            <v-btn variant="tonal" size="small" prepend-icon="mdi-arrow-down-bold-box-outline" @click="openReduction(p)">{{ t('immo.money.account.reduction') }}</v-btn>
                        </footer>
                    </article>

                    <section-card :title="t('immo.money.dunning.issued')" icon="mdi-email-multiple-outline" plain class="mt-4">
                        <div v-if="!issued.length" class="immo-money-dn__empty-small">{{ t('immo.money.dunning.issued_none') }}</div>
                        <div v-else class="immo-money-dn__scroll">
                            <v-table density="compact">
                                <thead><tr><th>{{ t('immo.money.date') }}</th><th>{{ t('immo.money.contract') }}</th><th>{{ t('immo.money.dunning.level') }}</th><th class="text-end">{{ t('immo.money.dunning.total') }}</th><th>{{ t('immo.money.dunning.pay_by') }}</th><th>{{ t('immo.money.status') }}</th><th /></tr></thead>
                                <tbody>
                                    <tr v-for="d in issued" :key="d.key">
                                        <td>{{ formatDate(d.values.dunning_date) }}</td>
                                        <td><router-link :to="{ name: 'immo-money-account', params: { id: String(d.values.contract_id) } }">{{ d.labels.contract_id }}</router-link></td>
                                        <td>{{ d.labels.level_code }}</td>
                                        <td class="text-end"><money-amount :value="d.values.total_amount" /></td>
                                        <td>{{ formatDate(d.values.pay_by_date) }}</td>
                                        <td><v-chip size="x-small" variant="tonal">{{ d.labels.status_code }}</v-chip></td>
                                        <td class="text-end">
                                            <v-btn size="x-small" variant="text" prepend-icon="mdi-email-edit-outline" :loading="busy_letter === d.key" @click="letter(d)">{{ t('immo.money.dunning.letter') }}</v-btn>
                                            <v-menu>
                                                <template #activator="{ props: m }"><v-btn v-bind="m" icon="mdi-dots-vertical" size="x-small" variant="text" :aria-label="t('immo.money.actions')" /></template>
                                                <v-list density="compact">
                                                    <v-list-item v-if="['draft', 'issued'].includes(d.values.status_code)" prepend-icon="mdi-send-check-outline" :title="t('immo.money.dunning.mark_sent')" @click="settle(d, 'sent')" />
                                                    <v-list-item v-if="['draft', 'issued', 'sent'].includes(d.values.status_code)" prepend-icon="mdi-check-circle-outline" :title="t('immo.money.dunning.mark_settled')" @click="settle(d, 'settled')" />
                                                    <v-list-item v-if="d.values.status_code !== 'cancelled' && d.values.status_code !== 'settled'" prepend-icon="mdi-undo" :title="t('immo.money.dunning.withdraw')" @click="openWithdraw(d)" />
                                                </v-list>
                                            </v-menu>
                                        </td>
                                    </tr>
                                </tbody>
                            </v-table>
                        </div>
                    </section-card>
                </template>
            </template>
        </money-owner-gate>

        <v-dialog v-model="withdraw_open" max-width="480">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.money.dunning.withdraw') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="withdraw_open = false" /></v-card-title>
                <v-card-text><v-textarea v-model="withdraw_reason" rows="2" auto-grow :label="t('immo.money.reason')" autofocus /></v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="withdraw_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="busy" :disabled="withdraw_reason.trim().length < 3" @click="withdraw">{{ t('immo.money.dunning.withdraw') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <v-dialog v-model="done_open" max-width="520">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.money.dunning.created_title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="done_open = false" /></v-card-title>
                <v-card-text>
                    <p>{{ t('immo.money.dunning.created_text', { total: formatMoney(done?.total), date: formatDate(done?.pay_by_date) }) }}</p>
                    <v-alert v-if="done?.termination_threshold_reached" type="warning" variant="tonal" density="compact" icon="mdi-gavel">{{ t('immo.money.dunning.created_543') }}</v-alert>
                    <p v-if="letter_result" class="mt-3"><v-icon size="small" color="success">mdi-check-circle-outline</v-icon> {{ t('immo.money.dunning.letter_done') }}
                        <router-link :to="{ name: 'immo-record', params: { entity: 'communications_immo', id: String(letter_result) } }">{{ t('immo.money.dunning.letter_open') }}</router-link></p>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="done_open = false">{{ t('immo.close') }}</v-btn>
                    <v-btn v-if="!letter_result" color="primary" variant="flat" prepend-icon="mdi-email-edit-outline" :loading="busy_letter === 'new'" @click="letterFor(done)">{{ t('immo.money.dunning.letter') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <money-charge-dialog v-model="writeoff_open" mode="writeoff" :charge="writeoff_charge" @done="load" />
        <money-plan-dialog v-model="plan_open" :contract_id="dlg_contract" @done="load" />
        <money-reduction-dialog v-model="reduction_open" :contract_id="dlg_contract" @done="load" />
        <immo-compliance-dialog v-if="store.owner_id" v-model="compliance_open" entity_type="owner" :entity_id="store.owner_id" :title="t('immo.money.legal_check')" />
    </div>
</template>

<script setup>
import '../../components/immo-labels.css'
import { computed, onMounted, reactive, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import i18n from '@/i18n/index.js'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import MoneyTabs from '../../components/money/money-tabs.vue'
import MoneyOwnerGate from '../../components/money/money-owner-gate.vue'
import MoneyAmount from '../../components/money/money-amount.vue'
import MoneyChargeDialog from '../../components/money/money-charge-dialog.vue'
import MoneyPlanDialog from '../../components/money/money-plan-dialog.vue'
import MoneyReductionDialog from '../../components/money/money-reduction-dialog.vue'
import ImmoComplianceDialog from '../../components/compliance/immo-compliance-dialog.vue'
import { formatDate, formatMoney, formatNumber } from '../../composables/useImmoFormat.js'
import { ensureCatalog } from '../../composables/useImmoCatalog.js'
import { kindLabel, parseAmount, useMoneyRun } from '../../composables/useMoney.js'

const { t } = useI18n()
const route = useRoute()
const router = useRouter()
const { store, busy, run } = useMoneyRun()

const data = ref(null)
const loading = ref(false)
const error = ref(null)
const names = ref({})
const issued = ref([])
const levels = ref([])
const form = reactive({})
const busy_contract = ref(null)
const busy_letter = ref(null)
const compliance_open = ref(false)

const focus_contract = computed(() => (route.query.contract ? Number(route.query.contract) : null))
const proposals = computed(() => (data.value?.items || []).filter(p => !focus_contract.value || p.contract_id === focus_contract.value))
const level_items = computed(() => levels.value.map(l => ({ value: l.code, title: l.name })))
const level_info = computed(() => Object.fromEntries(levels.value.map(l => [l.code, l])))
const levelHint = (code) => (level_info.value[code] ? t('immo.money.dunning.fee_default', { fee: formatMoney(level_info.value[code].default_fee) }) : '')
function ruleText(p) {
    const key = `immo.money.dunning.rule.${p.interest_rule_code}`
    return i18n.global.te(key) ? t(key) : String(p.interest_rule_code || '')
}
function blockedText(b) {
    const code = typeof b === 'string' ? b : (b?.code || b?.reason || '')
    const key = `immo.money.dunning.blocked.${code}`
    return i18n.global.te(key) ? t(key) : (typeof b === 'string' ? b : (b?.text || code))
}
function clearFocus() { router.replace({ name: 'immo-money-dunning' }) }

async function load() {
    if (!store.owner_id) return
    loading.value = true
    error.value = null
    try {
        const [props, lv, iss] = await store.immoBatch([
            { fn: 'immo_api_dunning_proposals', payload: { owner_id: store.owner_id } },
            { fn: 'entityList', payload: { entity: 'dunning_levels_immo', limit: 50, columns: ['name', 'level_no', 'days_after_due', 'default_fee', 'is_warning', 'needs_proof_of_delivery', 'template_code', 'legal_ref'], sort: [{ column: 'level_no', dir: 'asc' }] } },
            { fn: 'entityList', payload: { entity: 'dunnings_immo', filter: [{ column: 'owner_id', op: 'eq', value: store.owner_id }], limit: 30, columns: ['contract_id', 'level_code', 'status_code', 'dunning_date', 'pay_by_date', 'total_amount'], sort: [{ column: 'dunning_date', dir: 'desc' }, { column: 'id', dir: 'desc' }] } },
        ])
        data.value = props
        levels.value = (lv.rows || []).map(r => ({ code: r.key, name: r.values.name, default_fee: r.values.default_fee, is_warning: r.values.is_warning, needs_proof_of_delivery: r.values.needs_proof_of_delivery, template_code: r.values.template_code, legal_ref: r.values.legal_ref }))
        issued.value = (iss.rows || []).map(r => ({ ...r, labels: Array.isArray(r.labels) ? {} : r.labels, values: Array.isArray(r.values) ? {} : r.values }))
        for (const p of props.items || []) {
            if (!form[p.contract_id]) form[p.contract_id] = { level_code: p.level_code, pay_days: 14, fee: '' }
        }
        const ids = (props.items || []).map(p => p.contract_id)
        if (ids.length) {
            const l = await store.immoCall('entityLookup', { entity: 'contracts_immo', ids, limit: 200 })
            names.value = Object.fromEntries((l.items || []).map(i => [i.key, i.label]))
        }
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}

// Mahnung anlegen
const done = ref(null)
const done_open = ref(false)
const letter_result = ref(null)
async function create(p) {
    busy_contract.value = p.contract_id
    const f = form[p.contract_id]
    const payload = { contract_id: p.contract_id, level_code: f.level_code, pay_days: Number(f.pay_days) || 14 }
    if (parseAmount(f.fee) !== null) payload.fee = parseAmount(f.fee)
    const res = await run('immo_api_dunning_create', payload)
    busy_contract.value = null
    if (res) {
        done.value = { ...res, contract_id: p.contract_id }
        letter_result.value = null
        done_open.value = true
        await load()
    }
}

// Mahnschreiben (Schriftverkehr, spät gebunden): Entwurf aus der Vorlage der Stufe
async function letterFor(d) {
    busy_letter.value = 'new'
    const tpl = level_info.value[d.level_code]?.template_code
    const res = await run('immo_api_immo_communication_draft', { type_code: 'letter', template_code: tpl || 'dunning_notice', owner_id: store.owner_id, entity: { contract_id: d.contract_id, dunning_id: d.dunning_id } })
    busy_letter.value = null
    if (res) letter_result.value = res.results?.[0]?.communication_id || res.communication_ids?.[0] || res.communication_id || null
}
async function letter(row) {
    busy_letter.value = row.key
    const level = row.values.level_code
    const tpl = level_info.value[level]?.template_code
    const res = await run('immo_api_immo_communication_draft', { type_code: 'letter', template_code: tpl || 'dunning_notice', owner_id: store.owner_id, entity: { contract_id: row.values.contract_id, dunning_id: row.key } }, t('immo.money.dunning.letter_done'))
    busy_letter.value = null
    if (res) {
        const id = res.results?.[0]?.communication_id || res.communication_ids?.[0]
        if (id) router.push({ name: 'immo-record', params: { entity: 'communications_immo', id: String(id) } })
    }
}

async function settle(d, status) {
    const res = await run('immo_api_dunning_settle', { dunning_id: d.key, status_code: status }, t('immo.money.saved'))
    if (res) await load()
}
const withdraw_open = ref(false)
const withdraw_reason = ref('')
const withdraw_sel = ref(null)
function openWithdraw(d) { withdraw_sel.value = d; withdraw_reason.value = ''; withdraw_open.value = true }
async function withdraw() {
    const res = await run('immo_api_dunning_cancel', { dunning_id: withdraw_sel.value.key, reason: withdraw_reason.value.trim() }, t('immo.money.dunning.withdrawn'))
    if (res) { withdraw_open.value = false; await load() }
}

// Ausbuchen / Zahlungsplan / Minderung
const writeoff_open = ref(false)
const writeoff_charge = ref(null)
function openWriteoff(p, c) {
    writeoff_charge.value = { id: c.charge_id, label: `${p.party} · ${kindLabel(c.kind)} · ${formatDate(c.due_date)}`, open: c.open }
    writeoff_open.value = true
}
const dlg_contract = ref(null)
const plan_open = ref(false)
const reduction_open = ref(false)
function openPlan(p) { dlg_contract.value = p.contract_id; plan_open.value = true }
function openReduction(p) { dlg_contract.value = p.contract_id; reduction_open.value = true }

watch(() => store.owner_id, load)
onMounted(() => { ['dunning_levels_immo', 'charge_kinds_immo', 'write_off_reasons_immo', 'payment_plan_kinds_immo', 'reduction_kinds_immo', 'reduction_bases_immo'].forEach(ensureCatalog); load() })
</script>

<style scoped>
.immo-money-dn__card { margin-bottom: var(--oserp-gap-lg); padding: var(--oserp-gap-lg); background: var(--oserp-surface); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); }
.immo-money-dn__head { display: flex; flex-wrap: wrap; justify-content: space-between; gap: var(--oserp-gap); margin-bottom: var(--oserp-gap); }
.immo-money-dn__who { font-size: 1.0625rem; font-weight: 600; color: inherit; }
.immo-money-dn__meta { font-size: 0.875rem; color: var(--oserp-text-muted); }
.immo-money-dn__total { display: flex; flex-direction: column; align-items: flex-end; font-size: 0.8125rem; color: var(--oserp-text-muted); }
.immo-money-dn__total strong { font-size: 1.375rem; color: inherit; }
.immo-money-dn__sums { display: flex; flex-wrap: wrap; gap: var(--oserp-gap) var(--oserp-gap-xl); margin-bottom: var(--oserp-gap); }
.immo-money-dn__sums div { display: flex; flex-direction: column; font-size: 0.8125rem; color: var(--oserp-text-muted); }
.immo-money-dn__sums div > :last-child { font-size: 1rem; color: inherit; }
.immo-money-dn__calc { margin-bottom: var(--oserp-gap); }
.immo-money-dn__calc summary { cursor: pointer; font-size: 0.875rem; }
.immo-money-dn__calc-text { margin: var(--oserp-gap-sm) 0; font-size: 0.8125rem; color: var(--oserp-text-muted); }
.immo-money-dn__law { margin: var(--oserp-gap-xs) 0 0; font-size: 0.8125rem; color: var(--oserp-text-muted); }
.immo-money-dn__act { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); margin-top: var(--oserp-gap); }
.immo-money-dn__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-xl); text-align: center; color: var(--oserp-text-muted); }
.immo-money-dn__empty-title { margin: 0; font-size: 1.125rem; font-weight: 600; color: inherit; }
.immo-money-dn__empty-small { padding: var(--oserp-gap-lg); color: var(--oserp-text-muted); text-align: center; }
.immo-money-dn__scroll { overflow-x: auto; }
</style>
