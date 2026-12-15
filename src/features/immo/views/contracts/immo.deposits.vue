<!-- src/features/immo/views/contracts/immo.deposits.vue -->
<!--
    Kautionen: Übersicht je Eigentümer – vereinbart, gehalten, offen, Abgleich mit dem Kautionskonto im Hauptbuch (Kautionsprüfer).
    Die Bewegungen selbst pflegt man in der Vertragsakte (Reiter Kaution). Rechtsgrundlage: § 551 BGB (Höchstgrenze, Raten, getrennte Anlage).
-->
<template>
    <div class="immo-lbl">
        <page-header :title="t('immo.contracts.depo.title')" :subtitle="t('immo.contracts.depo.subtitle')">
            <template #actions>
                <v-btn variant="text" size="small" icon="mdi-refresh" :aria-label="t('immo.refresh')" :loading="loading" @click="load" />
            </template>
        </page-header>
        <contracts-subnav current="immo-deposits" />

        <v-row density="compact">
            <v-col v-if="!store.owner_id" cols="12" sm="6" md="4"><contracts-lookup v-model="owner_id" entity="owners_immo" :label="t('immo.contracts.depo.owner')" @update:model-value="load" /></v-col>
            <v-col cols="12" sm="6" md="3"><v-text-field v-model="on" type="date" :label="t('immo.contracts.filter.on_date')" @update:model-value="load" /></v-col>
        </v-row>

        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal">{{ store.errorText(error) }}<template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template></v-alert>
        <v-alert v-else-if="!owner_id" type="info" variant="tonal" icon="mdi-lightbulb-on-outline">{{ t('immo.contracts.depo.pick_owner') }}</v-alert>

        <template v-else-if="data">
            <div class="immo-dpo__sums">
                <div class="immo-dpo__sum"><span>{{ t('immo.contracts.depo.agreed') }}</span><strong>{{ formatMoney(agreed_total) }}</strong></div>
                <div class="immo-dpo__sum"><span>{{ t('immo.contracts.depo.held') }}</span><strong>{{ formatMoney(data.held_total) }}</strong></div>
                <div class="immo-dpo__sum"><span>{{ t('immo.contracts.depo.ledger') }}</span><strong>{{ formatMoney(data.ledger_balance) }}</strong><small>{{ data.ledger_chart_accno ? t('immo.contracts.depo.account', { n: data.ledger_chart_accno }) : '' }}</small></div>
                <div class="immo-dpo__sum" :class="{ 'immo-dpo__sum--warn': Number(data.difference) !== 0 }"><span>{{ t('immo.contracts.depo.diff') }}</span><strong>{{ formatMoney(data.difference) }}</strong></div>
            </div>
            <v-alert v-if="Number(data.difference) !== 0" type="warning" variant="tonal" density="compact" class="immo-dpo__gap">{{ t('immo.contracts.depo.diff_hint') }}</v-alert>

            <section-card :title="t('immo.contracts.depo.list')" icon="mdi-safe-square-outline">
                <div v-if="!data.deposits.length" class="immo-dpo__empty">{{ t('immo.contracts.depo.empty') }}</div>
                <v-table v-else density="comfortable">
                    <thead><tr><th>{{ t('immo.contracts.col.contract') }}</th><th class="immo-dpo__num">{{ t('immo.contracts.depo.agreed') }}</th><th class="immo-dpo__num">{{ t('immo.contracts.depo.held') }}</th><th>{{ t('immo.contracts.depo.findings') }}</th></tr></thead>
                    <tbody>
                        <tr v-for="d in data.deposits" :key="d.deposit_id" class="immo-dpo__row" tabindex="0" @click="open(d)" @keydown.enter="open(d)">
                            <td><router-link :to="{ name: 'immo-contract', params: { id: String(d.contract_id) }, query: { tab: 'deposit' } }" @click.stop>{{ d.contract_no || ('#' + d.contract_id) }}</router-link></td>
                            <td class="immo-dpo__num">{{ formatMoney(d.agreed) }}</td>
                            <td class="immo-dpo__num">{{ formatMoney(d.held) }}</td>
                            <td><v-chip v-for="f in d.findings" :key="f.code" size="x-small" variant="tonal" color="warning" class="immo-dpo__chip">{{ finding_text(f) }}</v-chip><span v-if="!d.findings.length" class="immo-dpo__ok"><v-icon size="small" color="success">mdi-check</v-icon></span></td>
                        </tr>
                    </tbody>
                </v-table>
            </section-card>
        </template>
    </div>
</template>

<script setup>
import '../../components/immo-labels.css'
import { computed, onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatMoney, immoLabel } from '../../composables/useImmoFormat.js'
import ContractsSubnav from '../../components/contracts/contracts-subnav.vue'
import ContractsLookup from '../../components/contracts/contracts-lookup.vue'

const { t } = useI18n()
const store = immoStore()
const router = useRouter()
const owner_id = ref(store.owner_id || null)
const on = ref('')
const data = ref(null)
const loading = ref(false)
const error = ref(null)
const agreed_total = computed(() => (data.value?.deposits || []).reduce((s, d) => s + Number(d.agreed || 0), 0))
const finding_text = (f) => immoLabel(`immo.contracts.depo.f_${f.code}`, f.code) + (f.missing ? ` (${formatMoney(f.missing)})` : '')
const open = (d) => router.push({ name: 'immo-contract', params: { id: String(d.contract_id) }, query: { tab: 'deposit' } })

async function load() {
    if (!owner_id.value) { data.value = null; return }
    loading.value = true
    error.value = null
    try { data.value = await store.immoCall('immo_api_deposit_check', { owner_id: owner_id.value, on: on.value || undefined }) } catch (e) { error.value = e; data.value = null } finally { loading.value = false }
}
onMounted(load)
</script>

<style scoped>
.immo-dpo__sums { display: flex; flex-wrap: wrap; gap: var(--oserp-gap); margin: var(--oserp-gap-lg) 0; }
.immo-dpo__sum { flex: 1 1 11rem; display: flex; flex-direction: column; padding: var(--oserp-gap) var(--oserp-gap-lg); background: var(--oserp-surface); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); }
.immo-dpo__sum--warn { background: var(--oserp-surface-soft); border-color: var(--oserp-primary); }
.immo-dpo__sum span, .immo-dpo__sum small { color: var(--oserp-text-muted); font-size: 0.8125rem; }
.immo-dpo__sum strong { font-size: 1.375rem; }
.immo-dpo__gap { margin-bottom: var(--oserp-gap-lg); }
.immo-dpo__num { text-align: right; white-space: nowrap; }
.immo-dpo__row { cursor: pointer; }
.immo-dpo__row:hover, .immo-dpo__row:focus-visible { background: var(--oserp-primary-faint); outline: none; }
.immo-dpo__chip { margin-right: var(--oserp-gap-xs); }
.immo-dpo__empty { color: var(--oserp-text-muted); }
</style>
