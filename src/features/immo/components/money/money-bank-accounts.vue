<!-- src/features/immo/components/money/money-bank-accounts.vue -->
<!--
    Bankkonten des Eigentümers im Bank-Eingang: zeigt die verknüpften Konten des ERP (Bank, IBAN, letzter Abruf, offene Umsätze),
    ruft die Umsätze wie im Banking-Modul ab (FinTS mit PIN und TAN) und verknüpft ein Konto des ERP mit dem Eigentümer.
    Erst ein verknüpftes Konto bringt Umsätze in den Bank-Eingang.

    Events: synced({ bank_account_id, imported_count }) nach einem Abruf, changed() nach Verknüpfen oder Lösen
-->
<template>
    <section-card :title="t('immo.money.bank.acc.title')" icon="mdi-bank-outline" class="immo-bank-acc">
        <template v-if="can_manage && linked.length && available.length && !link_open" #actions>
            <v-btn variant="text" size="small" prepend-icon="mdi-plus" @click="openLink">{{ t('immo.money.bank.acc.link_more') }}</v-btn>
        </template>

        <v-progress-linear v-if="loading && !data" indeterminate />
        <v-alert v-else-if="error" type="warning" variant="tonal" density="compact">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <template v-else-if="data">
            <div v-for="a in linked" :key="a.ledger_bank_account_id" class="immo-bank-acc__row">
                <div class="immo-bank-acc__main">
                    <div class="immo-bank-acc__name">
                        {{ a.name || a.bank }}
                        <v-chip size="x-small" variant="tonal">{{ a.purpose_name || a.purpose_code }}</v-chip>
                        <v-chip v-if="!a.use_for_matching" size="x-small" variant="tonal" color="warning">{{ t('immo.money.bank.acc.not_matching') }}</v-chip>
                    </div>
                    <div class="immo-bank-acc__meta">{{ [a.bank, formatIban(a.iban)].filter(Boolean).join(' · ') }}</div>
                    <div class="immo-bank-acc__meta">
                        <template v-if="!a.fints_id">{{ t('immo.money.bank.acc.no_access') }}</template>
                        <template v-else-if="a.last_sync">{{ t('immo.money.bank.acc.last_sync', { date: formatDateTime(a.last_sync) }) }}</template>
                        <template v-else>{{ t('immo.money.bank.acc.never_synced') }}</template>
                        · {{ t('immo.money.bank.acc.open_count', { n: a.open_count || 0 }, a.open_count || 0) }}
                    </div>
                </div>
                <div class="immo-bank-acc__act">
                    <v-btn v-if="a.fints_id" color="primary" variant="flat" prepend-icon="mdi-bank-transfer-in" :loading="sync_id === a.id && fints_loading" :disabled="fints_loading" @click="sync(a)">
                        {{ t('immo.money.bank.acc.sync') }}
                    </v-btn>
                    <v-btn v-else color="primary" variant="flat" prepend-icon="mdi-key-outline" :disabled="!can_manage" @click="fints?.openSetup(a)">
                        {{ t('immo.money.bank.acc.setup') }}
                    </v-btn>
                    <v-menu v-if="can_manage">
                        <template #activator="{ props: menu }">
                            <v-btn v-bind="menu" variant="text" size="small" icon="mdi-dots-vertical" :aria-label="t('immo.money.bank.acc.more')" />
                        </template>
                        <v-list density="compact">
                            <v-list-item v-if="a.fints_id" prepend-icon="mdi-key-outline" :title="t('immo.money.bank.acc.edit_access')" @click="fints?.openSetup(a)" />
                            <v-list-item prepend-icon="mdi-link-off" :title="t('immo.money.bank.acc.unlink')" @click="askUnlink(a)" />
                        </v-list>
                    </v-menu>
                </div>
            </div>

            <v-alert v-if="!linked.length" type="info" variant="tonal" icon="mdi-bank-off-outline" class="immo-bank-acc__none">
                <strong>{{ t('immo.money.bank.acc.none_title') }}</strong><br>
                {{ available.length ? t('immo.money.bank.acc.none_text') : t('immo.money.bank.acc.none_erp') }}
                <template v-if="!available.length" #append>
                    <v-btn size="small" variant="text" :to="{ name: 'banking-overview' }">{{ t('immo.money.bank.acc.to_banking') }}</v-btn>
                </template>
            </v-alert>

            <div v-if="can_manage && available.length && (link_open || !linked.length)" class="immo-bank-acc__link">
                <v-select
                    v-model="link_form.bank_account_id"
                    :items="available_items"
                    item-title="title"
                    item-value="value"
                    :label="t('immo.money.bank.acc.account')"
                    :hint="suggested_hint"
                    persistent-hint
                />
                <v-select v-model="link_form.purpose_code" :items="purpose_items" item-title="title" item-value="value" :label="t('immo.money.bank.acc.purpose')" />
                <div class="immo-bank-acc__link-act">
                    <v-btn v-if="linked.length" variant="text" size="small" @click="link_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" prepend-icon="mdi-link-variant" :loading="busy" :disabled="!link_form.bank_account_id || !link_form.purpose_code" @click="link">
                        {{ t('immo.money.bank.acc.link') }}
                    </v-btn>
                </div>
            </div>
            <p v-if="!can_manage && !linked.length" class="immo-bank-acc__hint">{{ t('immo.money.bank.acc.ask_manager') }}</p>
        </template>

        <fints-sync ref="fints" @synced="onSynced" @config-changed="load" />

        <v-dialog v-model="unlink_open" max-width="480">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.money.bank.acc.unlink_title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="unlink_open = false" /></v-card-title>
                <v-card-text>
                    <p>{{ t('immo.money.bank.acc.unlink_text', { name: unlink_account?.name || unlink_account?.bank }) }}</p>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="unlink_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="busy" @click="unlink">{{ t('immo.money.bank.acc.unlink') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </section-card>
</template>

<script setup>
import { computed, onMounted, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import * as toast from '@/core/utils/toasts.js'
import FintsSync from '@/features/banking/components/fints-sync.component.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatDateTime } from '../../composables/useImmoFormat.js'

const emit = defineEmits(['synced', 'changed'])
const { t } = useI18n()
const store = immoStore()

const data = ref(null)
const loading = ref(false)
const error = ref(null)
const busy = ref(false)
const fints = ref(null)
const sync_id = ref(null)
const link_open = ref(false)
const link_form = reactive({ bank_account_id: null, purpose_code: 'rent_collection' })
const unlink_open = ref(false)
const unlink_account = ref(null)

const can_manage = computed(() => store.can('payment.book'))
const linked = computed(() => data.value?.linked || [])
const available = computed(() => data.value?.available || [])
const fints_loading = computed(() => !!fints.value?.loading)
const available_items = computed(() => available.value.map(a => ({ value: a.id, title: [a.name || a.bank, formatIban(a.iban)].filter(Boolean).join(' · ') })))
const purpose_items = computed(() => (data.value?.purposes || []).map(p => ({ value: p.code, title: p.name || p.code })))
const suggested_hint = computed(() => (available.value.find(a => a.id === link_form.bank_account_id)?.suggested ? t('immo.money.bank.acc.suggested') : ''))

function formatIban(iban) {
    return String(iban || '').replace(/\s/g, '').replace(/(.{4})/g, '$1 ').trim()
}

// Vorbelegung: das Konto mit der IBAN der Bankverbindung des Eigentümers, sonst das einzige Konto
function presetLink() {
    const first = available.value.find(a => a.suggested) || (available.value.length === 1 ? available.value[0] : null)
    link_form.bank_account_id = first?.id ?? null
    link_form.purpose_code = first?.suggested_purpose_code || 'rent_collection'
}

function openLink() { presetLink(); link_open.value = true }

async function load() {
    if (!store.owner_id) return
    loading.value = true
    error.value = null
    try {
        data.value = await store.immoCall('immo_api_bank_accounts_get', { owner_id: store.owner_id })
        if (!linked.value.length) presetLink()
    } catch (e) { error.value = e } finally { loading.value = false }
}

async function link() {
    busy.value = true
    try {
        await store.immoCall('immo_api_bank_account_link', { owner_id: store.owner_id, bank_account_id: link_form.bank_account_id, purpose_code: link_form.purpose_code })
        toast.success(t('immo.money.bank.acc.linked'))
        link_open.value = false
        await load()
        emit('changed')
    } catch (e) { store.showError(e) } finally { busy.value = false }
}

function askUnlink(account) { unlink_account.value = account; unlink_open.value = true }

async function unlink() {
    busy.value = true
    try {
        await store.immoCall('immo_api_bank_account_unlink', { owner_id: store.owner_id, ledger_bank_account_id: unlink_account.value.ledger_bank_account_id })
        toast.success(t('immo.money.bank.acc.unlinked'))
        unlink_open.value = false
        await load()
        emit('changed')
    } catch (e) { store.showError(e) } finally { busy.value = false }
}

function sync(account) { sync_id.value = account.id; fints.value?.openSync(account) }

async function onSynced(result) {
    await load()
    emit('synced', result)
}

onMounted(load)
watch(() => store.owner_id, load)

defineExpose({ load })
</script>

<style scoped>
.immo-bank-acc { margin-bottom: var(--oserp-gap-lg); }
.immo-bank-acc__row { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: var(--oserp-gap) var(--oserp-gap-lg); }
.immo-bank-acc__row + .immo-bank-acc__row { margin-top: var(--oserp-gap); padding-top: var(--oserp-gap); border-top: 1px solid var(--oserp-border-soft); }
.immo-bank-acc__name { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-sm); font-weight: 600; }
.immo-bank-acc__meta { font-size: 0.875rem; color: var(--oserp-text-muted); }
.immo-bank-acc__act { display: flex; align-items: center; gap: var(--oserp-gap-sm); }
.immo-bank-acc__none { margin-bottom: var(--oserp-gap); }
.immo-bank-acc__link { display: grid; grid-template-columns: minmax(240px, 2fr) minmax(180px, 1fr) auto; align-items: start; gap: var(--oserp-gap); margin-top: var(--oserp-gap); }
.immo-bank-acc__link-act { display: flex; align-items: center; gap: var(--oserp-gap-sm); padding-top: var(--oserp-gap-xs); }
.immo-bank-acc__hint { margin: 0; font-size: 0.875rem; color: var(--oserp-text-muted); }
@media (max-width: 800px) {
    .immo-bank-acc__link { grid-template-columns: 1fr; }
}
</style>
