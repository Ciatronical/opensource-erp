<!-- src/features/immo/views/contracts/immo.contract.vue -->
<!--
    Vertragsakte: Kopf mit Parteien, Objekt, Laufzeit und Status; Reiter für Miete, Mieterhöhung, Kündigung, Kaution,
    Zahlungen, Dokumente, Schriftverkehr, Fristen, Klärungspunkte, Rechtsprüfung und Verlauf.
    Alle Daten kommen mit einem Aufruf (getLease); die Reiter laden ihre Zusatzdaten erst beim Öffnen.
-->
<template>
    <div class="immo-lbl">
        <page-header :title="head_title" :subtitle="head_subtitle" :back-to="{ name: 'immo-contracts' }">
            <v-chip v-if="contract" size="small" variant="tonal" :color="status_color">{{ status_label }}</v-chip>
            <template #actions>
                <v-btn variant="text" size="small" icon="mdi-refresh" :aria-label="t('immo.refresh')" :loading="loading" @click="load" />
                <v-btn v-if="contract && store.can('contract.write') && !is_closed" variant="tonal" size="small" prepend-icon="mdi-pencil-outline" @click="edit_open = true">{{ t('immo.contracts.akte.edit_head') }}</v-btn>
                <v-btn variant="tonal" size="small" prepend-icon="mdi-scale-balance" @click="compliance_open = true">{{ t('immo.contracts.akte.check') }}</v-btn>
            </template>
        </page-header>

        <v-progress-linear v-if="loading && !data" indeterminate />
        <v-alert v-else-if="missing" type="info" variant="tonal">{{ t('immo.contracts.akte.not_found') }}</v-alert>
        <v-alert v-else-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>

        <template v-else-if="data">
            <div class="immo-ak__cards">
                <div class="immo-ak__card">
                    <span class="immo-ak__card-label">{{ t('immo.contracts.akte.rent_today') }}</span>
                    <span class="immo-ak__card-value">{{ rent_ok ? formatMoney(data.rent.total) : '–' }}</span>
                    <span class="immo-ak__card-sub">{{ rent_ok ? t('immo.contracts.akte.rent_net', { amount: formatMoney(net_rent) }) : t('immo.contracts.akte.no_rent') }}</span>
                </div>
                <div class="immo-ak__card">
                    <span class="immo-ak__card-label">{{ t('immo.contracts.akte.term') }}</span>
                    <span class="immo-ak__card-value">{{ formatDate(contract.valid_from) }}</span>
                    <span class="immo-ak__card-sub">{{ contract.valid_to ? t('immo.contracts.akte.until', { date: formatDate(contract.valid_to) }) : t('immo.contracts.open_ended') }}</span>
                </div>
                <div class="immo-ak__card">
                    <span class="immo-ak__card-label">{{ t('immo.contracts.akte.deposit') }}</span>
                    <span class="immo-ak__card-value">{{ deposit ? formatMoney(deposit.balance) : '–' }}</span>
                    <span class="immo-ak__card-sub">{{ deposit ? t('immo.contracts.akte.deposit_of', { amount: formatMoney(deposit.amount_agreed) }) : t('immo.contracts.akte.no_deposit') }}</span>
                </div>
                <div class="immo-ak__card">
                    <span class="immo-ak__card-label">{{ t('immo.contracts.akte.reminders') }}</span>
                    <span class="immo-ak__card-value">{{ reminders.length }}</span>
                    <span class="immo-ak__card-sub">{{ reminders.length ? t('immo.contracts.akte.reminders_open') : t('immo.contracts.akte.reminders_none') }}</span>
                </div>
            </div>

            <v-alert v-if="next_step" type="info" variant="tonal" density="compact" class="immo-ak__next" icon="mdi-lightbulb-on-outline">
                <strong>{{ t('immo.contracts.akte.next') }}</strong> {{ next_step.text }}
                <template #append><v-btn v-if="next_step.edit && store.can('contract.write')" size="small" variant="text" @click="edit_open = true">{{ t('immo.contracts.akte.edit_head') }}</v-btn><v-btn v-else-if="next_step.tab" size="small" variant="text" @click="tab = next_step.tab">{{ t('immo.contracts.akte.next_go') }}</v-btn></template>
            </v-alert>

            <v-tabs v-model="tab" class="immo-ak__tabs" show-arrows density="comfortable">
                <v-tab v-for="x in tabs" :key="x.key" :value="x.key" :prepend-icon="x.icon">{{ t(`immo.contracts.tab.${x.key}`) }}</v-tab>
            </v-tabs>

            <v-window v-model="tab" :touch="false" class="immo-ak__window">
                <v-window-item value="overview">
                    <contract-overview-tab v-if="seen.has('overview')" :data="data" :contract_id="contract.id" :readonly="is_closed" @changed="load" />
                </v-window-item>
                <v-window-item value="rent">
                    <contract-rent-tab v-if="seen.has('rent')" :data="data" :contract_id="contract.id" :readonly="is_closed" @changed="load" @open-increase="go_increase" />
                </v-window-item>
                <v-window-item value="increases">
                    <contract-increases-tab v-if="seen.has('increases')" :data="data" :contract_id="contract.id" :readonly="is_closed" @changed="load" />
                </v-window-item>
                <v-window-item value="termination">
                    <contract-termination-tab v-if="seen.has('termination')" :data="data" :contract_id="contract.id" :readonly="is_closed" @changed="load" />
                </v-window-item>
                <v-window-item value="deposit">
                    <contract-deposit-tab v-if="seen.has('deposit')" :data="data" :contract_id="contract.id" :readonly="is_closed" @changed="load" />
                </v-window-item>
                <v-window-item value="payments">
                    <contract-payments-tab v-if="seen.has('payments')" :contract_id="contract.id" />
                </v-window-item>
                <v-window-item v-for="k in attachment_tabs" :key="k" :value="k">
                    <section-card v-if="seen.has(k)" :title="t(`immo.contracts.tab.${k}`)" :icon="tabs.find(x => x.key === k)?.icon">
                        <immo-attachment-tab :kind="k === 'letters' ? 'documents' : k" entity_type="contract" :entity_id="contract.id" />
                    </section-card>
                </v-window-item>
                <v-window-item value="letters">
                    <contract-letters-tab v-if="seen.has('letters')" :contract_id="contract.id" />
                </v-window-item>
                <v-window-item value="compliance">
                    <section-card v-if="seen.has('compliance')" :title="t('immo.contracts.tab.compliance')" icon="mdi-scale-balance">
                        <immo-compliance-panel entity_type="contract" :entity_id="contract.id" auto_run />
                    </section-card>
                </v-window-item>
            </v-window>
        </template>

        <immo-entity-dialog v-model="edit_open" entity="contracts_immo" :id="contract?.id" @saved="load" />
        <immo-compliance-dialog v-model="compliance_open" entity_type="contract" :entity_id="Number(route.params.id)" />
    </div>
</template>

<script setup>
import '../../components/immo-labels.css'
import { computed, onMounted, reactive, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import { formatDate, formatMoney } from '../../composables/useImmoFormat.js'
import ImmoEntityDialog from '../../components/immo-entity-dialog.vue'
import ImmoAttachmentTab from '../../components/immo-attachment-tab.vue'
import ImmoComplianceDialog from '../../components/compliance/immo-compliance-dialog.vue'
import ImmoCompliancePanel from '../../components/compliance/immo-compliance-panel.vue'
import ContractOverviewTab from '../../components/contracts/contract-overview-tab.vue'
import ContractRentTab from '../../components/contracts/contract-rent-tab.vue'
import ContractIncreasesTab from '../../components/contracts/contract-increases-tab.vue'
import ContractTerminationTab from '../../components/contracts/contract-termination-tab.vue'
import ContractDepositTab from '../../components/contracts/contract-deposit-tab.vue'
import ContractPaymentsTab from '../../components/contracts/contract-payments-tab.vue'
import ContractLettersTab from '../../components/contracts/contract-letters-tab.vue'
import { daysUntil, loadContractTypes } from '../../components/contracts/contracts-common.js'

const route = useRoute()
const router = useRouter()
const { t } = useI18n()
const store = immoStore()

const data = ref(null)
const reminders = ref([])
const loading = ref(false)
const error = ref(null)
const missing = ref(false)
const edit_open = ref(false)
const compliance_open = ref(false)
const tab = ref(String(route.query.tab || 'overview'))
const seen = reactive(new Set([tab.value]))

const tabs = [
    { key: 'overview', icon: 'mdi-card-account-details-outline' },
    { key: 'rent', icon: 'mdi-cash-multiple' },
    { key: 'increases', icon: 'mdi-trending-up' },
    { key: 'termination', icon: 'mdi-calendar-remove-outline' },
    { key: 'deposit', icon: 'mdi-safe-square-outline' },
    { key: 'payments', icon: 'mdi-bank-transfer' },
    { key: 'documents', icon: 'mdi-file-document-outline' },
    { key: 'letters', icon: 'mdi-email-outline' },
    { key: 'deadlines', icon: 'mdi-calendar-clock' },
    { key: 'clarifications', icon: 'mdi-help-circle-outline' },
    { key: 'compliance', icon: 'mdi-scale-balance' },
    { key: 'history', icon: 'mdi-history' },
]
const attachment_tabs = ['documents', 'deadlines', 'clarifications', 'history']

const contract = computed(() => data.value?.contract || null)
const is_land_lease_type = computed(() => /^(land_lease|ground_lease)/.test(contract.value?.contract_type_code || ''))
const deposit = computed(() => (data.value?.deposits || [])[0] || null)
const rent_ok = computed(() => data.value?.rent?.ok !== false && data.value?.rent?.total !== undefined)
const net_rent = computed(() => (data.value?.rent?.items || []).filter(x => x.counts_as_net_cold_rent || is_land_lease_type.value && x.item_type_code !== 'prepayment_operating').reduce((s, x) => s + Number(x.monthly_amount || 0), 0))
const is_closed = computed(() => ['ended', 'cancelled'].includes(contract.value?.status_code))
const status_label = computed(() => catLabel('contract_statuses_immo', contract.value?.status_code))
const status_color = computed(() => ({ active: 'success', offered: 'info', terminated: 'warning', cancelled: 'error' })[contract.value?.status_code])
const head_title = computed(() => contract.value ? [contract.value.contract_no, contract.value.title].filter(Boolean).join(' · ') || ('#' + contract.value.id) : t('immo.contracts.akte.title'))
const head_subtitle = computed(() => {
    if (!contract.value) return ''
    const names = (data.value.parties || []).filter(p => !p.valid_to || p.valid_to >= (data.value.as_of || '')).map(p => `${p.name} (${catLabel('role_types_immo', p.role_type_code)})`)
    return [catLabel('contract_types_immo', contract.value.contract_type_code), names.join(', ')].filter(Boolean).join(' – ')
})

// Nächster sinnvoller Schritt: sagt dem Verwalter, was jetzt zu tun ist
const next_step = computed(() => {
    if (!data.value) return null
    const r = reminders.value[0]
    if (!(data.value.parties || []).length) return { text: t('immo.contracts.next.no_parties'), tab: 'overview' }
    if (!(data.value.items || []).length) return { text: t('immo.contracts.next.no_items'), tab: 'rent' }
    if (!contract.value.signed_on && contract.value.status_code === 'active') return { text: t('immo.contracts.next.unsigned'), tab: 'overview', edit: true }
    if (r) {
        const days = daysUntil(r.due_on)
        return { text: `${r.title} – ${days !== null && days < 0 ? t('immo.contracts.next.overdue', { n: -days }) : formatDate(r.due_on)}`, tab: ['deposit_installment'].includes(r.reminder_type) ? 'deposit' : (String(r.reminder_type).includes('increase') || String(r.reminder_type).includes('index') ? 'increases' : null) }
    }
    return null
})

async function load() {
    loading.value = true
    error.value = null
    missing.value = false
    try {
        await loadContractTypes()
        const id = Number(route.params.id)
        data.value = await store.immoCall('getLease', { contract_id: id })
        // Gewinn-Anzeige und Eigentümerwahl im Kopf: ohne Auswahl den Eigentümer dieses Vertrags übernehmen
        if (!store.owner_id && data.value?.contract?.owner_id) store.setOwner(data.value.contract.owner_id)
        try { reminders.value = (await store.immoCall('getLeaseReminders', { contract_id: id })).reminders || [] } catch { reminders.value = [] }
    } catch (e) {
        if (e.code === 'IMMO_NOT_FOUND') missing.value = true
        else error.value = e
    } finally {
        loading.value = false
    }
}
function go_increase(q) { router.push({ name: 'immo-rent-increase-new', query: { contract_id: String(contract.value.id), ...q } }) }

watch(tab, (k) => { seen.add(k); router.replace({ query: { ...route.query, tab: k === 'overview' ? undefined : k } }) })
watch(() => route.query.tab, (k) => { const next = String(k || 'overview'); if (next !== tab.value) tab.value = next })
watch(() => route.params.id, () => load())
onMounted(load)
</script>

<style scoped>
.immo-ak__cards { display: flex; flex-wrap: wrap; gap: var(--oserp-gap); margin-bottom: var(--oserp-gap-lg); }
.immo-ak__card { flex: 1 1 11rem; display: flex; flex-direction: column; padding: var(--oserp-gap) var(--oserp-gap-lg); background: var(--oserp-surface); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); }
.immo-ak__card-label { color: var(--oserp-text-muted); font-size: 0.8125rem; }
.immo-ak__card-value { font-size: 1.375rem; font-weight: 600; }
.immo-ak__card-sub { color: var(--oserp-text-muted); font-size: 0.8125rem; }
.immo-ak__next { margin-bottom: var(--oserp-gap-lg); }
.immo-ak__tabs { border-bottom: 1px solid var(--oserp-border-soft); }
.immo-ak__window { padding-top: var(--oserp-gap-lg); }
</style>
