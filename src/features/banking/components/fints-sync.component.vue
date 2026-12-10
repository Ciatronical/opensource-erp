<!-- src/features/banking/components/fints-sync.component.vue -->
<!--
    Bankabruf über FinTS als wiederverwendbarer Baustein: Zugang einrichten, PIN abfragen (auf Wunsch verschlüsselt merken),
    TAN eingeben oder Freigabe in der Banking-App abwarten. Die Seite, die ihn einbindet, zeigt nur ihre Knöpfe und ruft
    openSync(account) bzw. openSetup(account) auf.

    account: { id, name, iban, bank_code, fints_id, has_saved_pin } (Zeile aus bank_accounts mit den Angaben des Abrufs)
    Events: synced({ bank_account_id, imported_count }), config-changed({ bank_account_id })
    Nach außen: openSync(account), openSetup(account), loading
-->
<template>
    <!-- Zugang -->
    <v-dialog v-model="show_setup" max-width="560" persistent>
        <v-card rounded="xl">
            <v-card-title class="pa-4">{{ t('BankingView.fints.title') }}</v-card-title>
            <v-divider />
            <v-card-text class="pa-4">
                <div class="text-body-2 text-disabled mb-3">{{ setup_account?.name }} — {{ formatIban(setup_account?.iban) }}</div>
                <v-text-field v-model="fints_form.fints_bank_code" :label="t('BankingView.fints.bankCode')" class="mb-3" @update:model-value="onBankCodeChange" />
                <v-text-field
                    v-model="fints_form.fints_url"
                    :label="t('BankingView.fints.url')"
                    :hint="fints_bank_name ? t('BankingView.fints.urlAutodetected', { bank: fints_bank_name }) : t('BankingView.fints.urlHint')"
                    persistent-hint
                    class="mb-3"
                />
                <v-text-field v-model="fints_form.fints_username" :label="t('BankingView.fints.username')" autocomplete="off" class="mb-3" />
                <v-select v-model="fints_form.fints_tan_mode" :label="t('BankingView.fints.tanMode')" :items="FINTS_TAN_MODES" :hint="t('BankingView.fints.tanModeHint')" persistent-hint clearable class="mb-3" />
                <v-text-field v-model="fints_form.sync_from_date" :label="t('BankingView.fints.syncFromDate')" type="date" />
            </v-card-text>
            <v-card-actions class="pa-4">
                <v-btn v-if="fints_form.existing" color="error" variant="text" :disabled="saving" @click="removeSetup">{{ t('BankingView.fints.delete') }}</v-btn>
                <v-spacer />
                <v-btn variant="text" @click="show_setup = false">{{ t('BankingView.sync.cancel') }}</v-btn>
                <v-btn color="primary" variant="elevated" :loading="saving" :disabled="!fints_form.fints_url || !fints_form.fints_bank_code || !fints_form.fints_username" @click="saveSetup">
                    {{ t('BankingView.fints.save') }}
                </v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>

    <!-- PIN -->
    <v-dialog v-model="show_pin" max-width="420" persistent>
        <v-card rounded="xl">
            <v-card-title class="pa-4">{{ t('BankingView.sync.title') }}</v-card-title>
            <v-divider />
            <v-card-text class="pa-4">
                <div class="text-body-2 text-disabled mb-3">{{ sync_account?.name }} — {{ formatIban(sync_account?.iban) }}</div>
                <password-field v-model="sync_pin" :label="t('BankingView.sync.pin')" :hint="t('BankingView.sync.pinHint')" persistent-hint autocomplete="off" class="mb-3" @keyup.enter="runSync" />
                <div class="d-flex align-center">
                    <v-checkbox v-model="remember_pin" :label="t('BankingView.sync.rememberPin')" density="compact" hide-details />
                    <v-btn v-if="sync_account?.has_saved_pin" size="x-small" variant="text" color="error" class="ml-2" @click="deleteSavedPin">{{ t('BankingView.sync.deletePin') }}</v-btn>
                </div>
            </v-card-text>
            <v-card-actions class="pa-4">
                <v-spacer />
                <v-btn variant="text" @click="closePin">{{ t('BankingView.sync.cancel') }}</v-btn>
                <v-btn color="primary" variant="elevated" :loading="banking.loading.value" :disabled="!sync_pin" @click="runSync">{{ t('BankingView.sync.start') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>

    <!-- TAN -->
    <v-dialog v-model="show_tan" max-width="420" persistent>
        <v-card rounded="xl">
            <v-card-title class="pa-4">{{ banking.tanChallenge.decoupled ? t('BankingView.tan.titleDecoupled') : t('BankingView.tan.title') }}</v-card-title>
            <v-divider />
            <v-card-text class="pa-4">
                <div v-if="banking.tanChallenge.challenge" class="mb-3">
                    <div class="text-caption text-disabled">{{ t('BankingView.tan.challenge') }}</div>
                    <div class="text-body-1 font-weight-medium">{{ banking.tanChallenge.challenge }}</div>
                </div>
                <v-alert v-if="banking.tanChallenge.decoupled" type="info" variant="tonal" density="compact">
                    {{ banking.tanChallenge.message || t('BankingView.tan.decoupledHint') }}
                </v-alert>
                <v-text-field v-else v-model="tan_input" :label="t('BankingView.tan.tanInput')" type="text" inputmode="numeric" autocomplete="one-time-code" @keyup.enter="submitTan" />
            </v-card-text>
            <v-card-actions class="pa-4">
                <v-spacer />
                <v-btn variant="text" @click="cancelTan">{{ t('BankingView.tan.cancel') }}</v-btn>
                <v-btn color="primary" variant="elevated" :loading="banking.loading.value" @click="submitTan">
                    {{ banking.tanChallenge.decoupled ? t('BankingView.tan.continue') : t('BankingView.tan.submit') }}
                </v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { onBeforeUnmount, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import PasswordField from '@/core/components/password-field.vue'
import * as alerts from '@/core/utils/alerts.js'
import { useBanking, FINTS_TAN_MODES } from '../composables/useBanking.js'

const emit = defineEmits(['synced', 'config-changed'])
const { t } = useI18n()
const banking = useBanking()

function formatIban(iban) {
    return String(iban || '').replace(/\s/g, '').replace(/(.{4})/g, '$1 ').trim()
}

// ── Zugang einrichten ─────────────────────────────────────
const show_setup = ref(false)
const setup_account = ref(null)
const saving = ref(false)
const fints_bank_name = ref('')
const fints_form = reactive({ bank_account_id: null, fints_url: '', fints_bank_code: '', fints_username: '', fints_tan_mode: '', sync_from_date: '', existing: false })

async function autofillUrl(bank_code) {
    const bank = await banking.fetchFintsUrlByBlz(bank_code).catch(() => null)
    if (bank?.url) { fints_form.fints_url = bank.url; fints_bank_name.value = bank.name || '' }
    else { fints_bank_name.value = '' }
}

function onBankCodeChange(bank_code) { if (!fints_form.fints_url && bank_code) autofillUrl(bank_code) }

async function openSetup(account) {
    setup_account.value = account
    Object.assign(fints_form, { bank_account_id: account.id, fints_bank_code: String(account.bank_code || '').replace(/\s/g, ''), fints_url: '', fints_username: '', fints_tan_mode: '', sync_from_date: '', existing: false })
    fints_bank_name.value = ''
    try {
        const config = await banking.fetchFintsConfig(account.id)
        if (config) {
            Object.assign(fints_form, {
                fints_url: config.fints_url || '', fints_bank_code: config.fints_bank_code || fints_form.fints_bank_code, fints_username: config.fints_username || '',
                fints_tan_mode: config.fints_tan_mode || '', sync_from_date: config.sync_from_date || '', existing: true
            })
        }
        if (!fints_form.fints_url && fints_form.fints_bank_code) await autofillUrl(fints_form.fints_bank_code)
    } catch (e) { alerts.error(e.message) }
    show_setup.value = true
}

async function saveSetup() {
    saving.value = true
    try {
        await banking.saveFintsConfig({
            bank_account_id: fints_form.bank_account_id, fints_url: fints_form.fints_url.trim(), fints_bank_code: fints_form.fints_bank_code.trim(),
            fints_username: fints_form.fints_username.trim(), fints_tan_mode: fints_form.fints_tan_mode || null, sync_from_date: fints_form.sync_from_date || null
        })
        show_setup.value = false
        alerts.success(t('BankingView.alerts.fintsConfigSaved'))
        emit('config-changed', { bank_account_id: fints_form.bank_account_id })
    } catch (e) { alerts.error(e.message) } finally { saving.value = false }
}

async function removeSetup() {
    saving.value = true
    try {
        await banking.deleteFintsConfig(fints_form.bank_account_id)
        show_setup.value = false
        alerts.success(t('BankingView.alerts.fintsConfigDeleted'))
        emit('config-changed', { bank_account_id: fints_form.bank_account_id })
    } catch (e) { alerts.error(e.message) } finally { saving.value = false }
}

// ── Umsätze abrufen ───────────────────────────────────────
const show_pin = ref(false)
const show_tan = ref(false)
const sync_account = ref(null)
const sync_pin = ref('')
const remember_pin = ref(true)
const tan_input = ref('')
let poll_timer = null

function openSync(account) {
    sync_account.value = account
    remember_pin.value = true
    if (!account.has_saved_pin) { sync_pin.value = ''; show_pin.value = true; return }
    banking.loadBankingPin(account.id)
        .then(pin => {
            if (pin) { sync_pin.value = pin; runSync() } else { sync_pin.value = ''; show_pin.value = true }
        })
        .catch(() => { sync_pin.value = ''; show_pin.value = true })
}

function closePin() { sync_pin.value = ''; show_pin.value = false }

function cancelTan() { show_tan.value = false; sync_pin.value = ''; tan_input.value = '' }

async function deleteSavedPin() {
    try {
        await banking.deleteBankingPin(sync_account.value.id)
        sync_account.value = { ...sync_account.value, has_saved_pin: false }
        alerts.info(t('BankingView.sync.pinDeleted'))
        emit('config-changed', { bank_account_id: sync_account.value.id })
    } catch (e) { alerts.error(e.message) }
}

function finish(imported_count) {
    const bank_account_id = sync_account.value.id
    if (remember_pin.value) banking.saveBankingPin(bank_account_id, sync_pin.value).catch(() => {})
    show_pin.value = false
    show_tan.value = false
    sync_pin.value = ''
    tan_input.value = ''
    if (imported_count > 0) alerts.success(t('BankingView.alerts.syncSuccess', { count: imported_count }))
    else alerts.info(t('BankingView.alerts.syncNoNew'))
    emit('synced', { bank_account_id, imported_count: imported_count || 0 })
}

async function runSync() {
    if (!sync_pin.value || banking.loading.value) return
    try {
        const result = await banking.syncTransactions(sync_account.value.id, sync_pin.value, null, null)
        if (result.tanRequired) {
            show_pin.value = false
            tan_input.value = ''
            show_tan.value = true
            if (banking.tanChallenge.decoupled) startPolling()
        } else {
            finish(result.importedCount)
        }
    } catch (e) {
        // Mit gemerkter PIN lief der Abruf ohne Dialog: nach einem Fehler die PIN abfragen, statt stumm zu scheitern
        alerts.error(e.message)
        if (!show_pin.value && !show_tan.value) { sync_pin.value = ''; show_pin.value = true }
    }
}

function stopPolling() { if (poll_timer) { clearTimeout(poll_timer); poll_timer = null } }

// Freigabe in der Banking-App: alle zwei Sekunden nachfragen, bis die Bank bestätigt oder der Dialog geschlossen wird
function startPolling() {
    stopPolling()
    const tick = async () => {
        if (!show_tan.value) { stopPolling(); return }
        try {
            const result = await banking.submitTan(sync_account.value.id, '', sync_pin.value)
            if (result.tanRequired) { poll_timer = setTimeout(tick, 2000); return }
            stopPolling()
            finish(result.importedCount)
        } catch (e) { stopPolling(); cancelTan(); alerts.error(e.message) }
    }
    poll_timer = setTimeout(tick, 2000)
}

async function submitTan() {
    const decoupled = banking.tanChallenge.decoupled
    if (!decoupled && !tan_input.value) return
    stopPolling()
    try {
        const result = await banking.submitTan(sync_account.value.id, decoupled ? '' : tan_input.value, sync_pin.value)
        if (result.tanRequired) { if (decoupled) startPolling(); return }
        finish(result.importedCount)
    } catch (e) { alerts.error(e.message) }
}

watch(show_tan, open => { if (!open) stopPolling() })
onBeforeUnmount(stopPolling)

defineExpose({ openSync, openSetup, loading: banking.loading })
</script>
