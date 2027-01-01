<!-- src/features/banking/components/bank-access-dialog.component.vue -->
<!--
    Bankzugang eines Kontos einrichten: Zugangsart wählen (FinTS mit PIN/TAN oder EBICS mit Schlüsseln) und die
    gewählte einrichten. Beide Zugänge können eingerichtet bleiben; benutzt wird der zuletzt gespeicherte bzw. der
    über „Diese Zugangsart benutzen“ gewählte.

    EBICS läuft in vier Schritten: Zugangsdaten speichern → Schlüssel erzeugen und senden → INI-Brief an die Bank →
    Freischaltung prüfen (Bankschlüssel abholen).

    Nach außen: open(account) mit account = { id, name, iban, bank_code }
    Events: changed({ bank_account_id }) nach jeder Änderung am Zugang
-->
<template>
    <v-dialog v-model="show" max-width="720" persistent scrollable>
        <v-card rounded="xl">
            <BankDialogHead icon="mdi-bank-check" @close="show = false">{{ t('BankingView.access.title') }}</BankDialogHead>

            <v-card-text class="pa-5 bank-access">
                <div class="text-body-1 mb-4"><strong>{{ account?.name }}</strong> — {{ formatIban(account?.iban) }}</div>

                <!-- Zugangsart -->
                <div class="bank-access__label">{{ t('BankingView.access.type') }}</div>
                <v-btn-toggle v-model="access" mandatory divided color="primary" variant="outlined" class="bank-access__toggle mb-2">
                    <v-btn value="fints" size="large" data-test="access-fints">
                        <v-icon start>mdi-cellphone-key</v-icon>{{ t('BankingView.access.fints') }}
                        <v-icon v-if="used === 'fints'" end color="success">mdi-check-circle</v-icon>
                    </v-btn>
                    <v-btn value="ebics" size="large" data-test="access-ebics">
                        <v-icon start>mdi-key-chain</v-icon>{{ t('BankingView.access.ebics') }}
                        <v-icon v-if="used === 'ebics'" end color="success">mdi-check-circle</v-icon>
                    </v-btn>
                </v-btn-toggle>
                <div class="text-body-2 mb-4">{{ access === 'ebics' ? t('BankingView.access.ebicsHint') : t('BankingView.access.fintsHint') }}</div>

                <v-alert v-if="canSwitch" type="info" variant="tonal" density="comfortable" class="mb-4">
                    <div class="d-flex align-center flex-wrap ga-3">
                        <span>{{ t('BankingView.access.otherInUse', { type: used === 'ebics' ? t('BankingView.access.ebics') : t('BankingView.access.fints') }) }}</span>
                        <v-spacer />
                        <v-btn color="primary" variant="flat" :loading="busy" data-test="access-use" @click="useAccess">{{ t('BankingView.access.useThis') }}</v-btn>
                    </div>
                </v-alert>

                <v-progress-linear v-if="loading" indeterminate color="primary" class="mb-4" />

                <!-- ── FinTS ── -->
                <div v-show="access === 'fints' && !loading">
                    <v-text-field v-model="fints_form.fints_bank_code" variant="outlined" :label="t('BankingView.fints.bankCode')" class="mb-3" @update:model-value="onBankCodeChange" />
                    <v-text-field
                        v-model="fints_form.fints_url"
                        variant="outlined"
                        :label="t('BankingView.fints.url')"
                        :hint="fints_bank_name ? t('BankingView.fints.urlAutodetected', { bank: fints_bank_name }) : t('BankingView.fints.urlHint')"
                        persistent-hint
                        class="mb-3"
                    />
                    <v-text-field v-model="fints_form.fints_username" variant="outlined" :label="t('BankingView.fints.username')" autocomplete="off" class="mb-3" />
                    <v-select v-model="fints_form.fints_tan_mode" variant="outlined" :label="t('BankingView.fints.tanMode')" :items="FINTS_TAN_MODES" :hint="t('BankingView.fints.tanModeHint')" persistent-hint clearable class="mb-3" />
                    <v-text-field v-model="fints_form.sync_from_date" variant="outlined" :label="t('BankingView.fints.syncFromDate')" type="date" hide-details />
                </div>

                <!-- ── EBICS ── -->
                <div v-show="access === 'ebics' && !loading">
                    <v-alert v-if="ebics_config?.status === 'active'" type="success" variant="tonal" density="comfortable" class="mb-4" data-test="ebics-active">
                        {{ t('BankingView.ebics.activeInfo') }}
                        <span v-if="ebics_config.keys_valid_until"> {{ t('BankingView.ebics.keysValidUntil', { date: formatDate(ebics_config.keys_valid_until) }) }}</span>
                    </v-alert>
                    <v-alert v-if="ebics_config?.last_sync_error" type="warning" variant="tonal" density="comfortable" class="mb-4">
                        {{ t('BankingView.ebics.lastSyncError') }} {{ ebics_config.last_sync_error }}
                    </v-alert>

                    <div class="bank-access__label">{{ t('BankingView.ebics.contractData') }}</div>
                    <div class="text-body-2 mb-3">{{ connectionLocked ? t('BankingView.ebics.connectionLocked') : t('BankingView.ebics.contractHint') }}</div>
                    <v-form ref="ebics_form_ref" @submit.prevent>
                        <v-text-field v-model="ebics_form.ebics_url" variant="outlined" :label="t('BankingView.ebics.url')" :rules="[rules.required, rules.url]" :disabled="connectionLocked" placeholder="https://" class="mb-1" data-test="ebics-url" />
                        <v-row density="compact">
                            <v-col cols="12" sm="4">
                                <v-text-field v-model="ebics_form.ebics_host_id" variant="outlined" :label="t('BankingView.ebics.hostId')" :rules="[rules.required]" :disabled="connectionLocked" data-test="ebics-host" />
                            </v-col>
                            <v-col cols="12" sm="4">
                                <v-text-field v-model="ebics_form.ebics_partner_id" variant="outlined" :label="t('BankingView.ebics.partnerId')" :rules="[rules.required]" :disabled="connectionLocked" data-test="ebics-partner" />
                            </v-col>
                            <v-col cols="12" sm="4">
                                <v-text-field v-model="ebics_form.ebics_user_id" variant="outlined" :label="t('BankingView.ebics.userId')" :rules="[rules.required]" :disabled="connectionLocked" data-test="ebics-user" />
                            </v-col>
                        </v-row>
                        <v-row density="compact">
                            <v-col cols="12" sm="7">
                                <v-select v-model="ebics_form.statement_type" variant="outlined" :label="t('BankingView.ebics.statementType')" :items="statement_types" hide-details />
                            </v-col>
                            <v-col cols="12" sm="5">
                                <v-text-field v-model="ebics_form.sync_from_date" variant="outlined" :label="t('BankingView.fints.syncFromDate')" type="date" hide-details />
                            </v-col>
                        </v-row>
                        <v-checkbox v-model="ebics_form.vop_optout" :label="t('BankingView.ebics.vopOptout')" :hint="t('BankingView.ebics.vopOptoutHint')" persistent-hint color="primary" class="mt-2" />
                    </v-form>

                    <!-- Schritte der Einrichtung -->
                    <template v-if="ebics_config && ebics_config.status !== 'active'">
                        <v-divider class="my-4" />
                        <div class="bank-access__label">{{ t('BankingView.ebics.setupTitle') }}</div>

                        <div class="bank-access__step" :class="{ 'bank-access__step--done': true }">
                            <v-icon color="success" size="28">mdi-check-circle</v-icon>
                            <div><div class="bank-access__step-title">{{ t('BankingView.ebics.step1') }}</div></div>
                        </div>

                        <div class="bank-access__step">
                            <v-icon :color="keysSent ? 'success' : 'primary'" size="28">{{ keysSent ? 'mdi-check-circle' : 'mdi-numeric-2-circle' }}</v-icon>
                            <div class="flex-grow-1">
                                <div class="bank-access__step-title">{{ t('BankingView.ebics.step2') }}</div>
                                <template v-if="!keysSent">
                                    <div class="text-body-2 mb-3">{{ t('BankingView.ebics.step2Hint') }}</div>
                                    <template v-if="!ebics_config.has_keys">
                                        <password-field v-model="sign_password" variant="outlined" :label="t('BankingView.ebics.signPassword')" :hint="t('BankingView.ebics.signPasswordHint')" persistent-hint autocomplete="new-password" class="mb-3" data-test="ebics-pw" />
                                        <password-field v-model="sign_password_repeat" variant="outlined" :label="t('BankingView.ebics.signPasswordRepeat')" :error-messages="passwordError" autocomplete="new-password" class="mb-3" data-test="ebics-pw2" />
                                    </template>
                                    <v-btn color="primary" variant="flat" size="large" :loading="busy" :disabled="!ebics_config.has_keys && !passwordOk" data-test="ebics-init" @click="sendKeys">
                                        <v-icon start>mdi-key-arrow-right</v-icon>{{ t('BankingView.ebics.sendKeys') }}
                                    </v-btn>
                                </template>
                            </div>
                        </div>

                        <div class="bank-access__step" :class="{ 'bank-access__step--waiting': !keysSent }">
                            <v-icon :color="keysSent ? 'primary' : undefined" size="28">mdi-numeric-3-circle</v-icon>
                            <div class="flex-grow-1">
                                <div class="bank-access__step-title">{{ t('BankingView.ebics.step3') }}</div>
                                <template v-if="keysSent">
                                    <div class="text-body-2 mb-3">{{ t('BankingView.ebics.step3Hint') }}</div>
                                    <v-btn color="primary" variant="flat" size="large" :loading="letterBusy" data-test="ebics-letter" @click="openLetter">
                                        <v-icon start>mdi-file-pdf-box</v-icon>{{ t('BankingView.ebics.openLetter') }}
                                    </v-btn>
                                </template>
                            </div>
                        </div>

                        <div class="bank-access__step" :class="{ 'bank-access__step--waiting': !keysSent }">
                            <v-icon :color="keysSent ? 'primary' : undefined" size="28">mdi-numeric-4-circle</v-icon>
                            <div class="flex-grow-1">
                                <div class="bank-access__step-title">{{ t('BankingView.ebics.step4') }}</div>
                                <template v-if="keysSent">
                                    <div class="text-body-2 mb-3">{{ t('BankingView.ebics.step4Hint') }}</div>
                                    <v-btn color="primary" variant="flat" size="large" :loading="busy" data-test="ebics-activate" @click="activate">
                                        <v-icon start>mdi-check-decagram</v-icon>{{ t('BankingView.ebics.activate') }}
                                    </v-btn>
                                </template>
                            </div>
                        </div>
                    </template>

                    <!-- Bankschlüssel zum Vergleich -->
                    <template v-if="ebics_config?.bank_key_hashes">
                        <v-divider class="my-4" />
                        <div class="bank-access__label">{{ t('BankingView.ebics.bankKeys') }}</div>
                        <div class="text-body-2 mb-2">{{ t('BankingView.ebics.bankKeysHint') }}</div>
                        <div class="bank-access__hash" data-test="ebics-hash-x"><span>{{ t('BankingView.ebics.bankKeyX') }}</span><code>{{ ebics_config.bank_key_hashes.x }}</code></div>
                        <div class="bank-access__hash"><span>{{ t('BankingView.ebics.bankKeyE') }}</span><code>{{ ebics_config.bank_key_hashes.e }}</code></div>
                    </template>
                </div>
            </v-card-text>

            <v-card-actions class="pa-4">
                <template v-if="access === 'fints'">
                    <v-btn v-if="fints_form.existing" color="error" variant="text" size="large" :disabled="busy" @click="removeFints">{{ t('BankingView.access.remove') }}</v-btn>
                </template>
                <template v-else>
                    <v-btn v-if="ebics_config" color="error" variant="text" size="large" :disabled="busy" data-test="ebics-remove" @click="removeEbics">{{ t('BankingView.access.remove') }}</v-btn>
                    <v-btn v-if="ebics_config?.has_keys" color="error" variant="text" size="large" :disabled="busy" data-test="ebics-reset" @click="resetEbics">{{ t('BankingView.ebics.reset') }}</v-btn>
                </template>
                <v-spacer />
                <v-btn variant="text" size="large" @click="show = false">{{ t('BankingView.common.close') }}</v-btn>
                <v-btn v-if="access === 'fints'" color="primary" variant="flat" size="large" :loading="busy" :disabled="!fints_form.fints_url || !fints_form.fints_bank_code || !fints_form.fints_username" @click="saveFints">
                    {{ t('BankingView.fints.save') }}
                </v-btn>
                <v-btn v-else color="primary" variant="flat" size="large" :loading="busy" data-test="ebics-save" @click="saveEbics">{{ t('BankingView.fints.save') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { computed, reactive, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import Swal from 'sweetalert2'
import PasswordField from '@/core/components/password-field.vue'
import * as alerts from '@/core/utils/alerts.js'
import BankDialogHead from './bank-dialog-head.component.vue'
import { useBanking, FINTS_TAN_MODES } from '../composables/useBanking.js'

const emit = defineEmits(['changed'])
const { t, locale } = useI18n()
const banking = useBanking()

const SIGN_PASSWORD_MIN = 8

const show = ref(false)
const loading = ref(false)
const busy = ref(false)
const letterBusy = ref(false)
const account = ref(null)
const access = ref('fints')

function formatIban(iban) {
    return String(iban || '').replace(/\s/g, '').replace(/(.{4})/g, '$1 ').trim()
}
function formatDate(date) {
    return date ? new Date(date).toLocaleDateString(locale.value) : ''
}
function changed() {
    emit('changed', { bank_account_id: account.value.id })
}

// ── FinTS ─────────────────────────────────────────────────
const fints_bank_name = ref('')
const fints_form = reactive({ fints_url: '', fints_bank_code: '', fints_username: '', fints_tan_mode: '', sync_from_date: '', existing: false })

async function autofillUrl(bank_code) {
    const bank = await banking.fetchFintsUrlByBlz(bank_code).catch(() => null)
    if (bank?.url) { fints_form.fints_url = bank.url; fints_bank_name.value = bank.name || '' }
    else { fints_bank_name.value = '' }
}
function onBankCodeChange(bank_code) { if (!fints_form.fints_url && bank_code) autofillUrl(bank_code) }

async function saveFints() {
    busy.value = true
    try {
        await banking.saveFintsConfig({
            bank_account_id: account.value.id, fints_url: fints_form.fints_url.trim(), fints_bank_code: String(fints_form.fints_bank_code).trim(),
            fints_username: fints_form.fints_username.trim(), fints_tan_mode: fints_form.fints_tan_mode || null, sync_from_date: fints_form.sync_from_date || null
        })
        fints_form.existing = true
        // Gespeichert heißt gewählt: ein eingerichteter EBICS-Zugang bleibt, wird aber nicht mehr benutzt
        if (ebics_config.value?.enabled) {
            await banking.setBankAccess(account.value.id, 'fints')
            ebics_config.value = { ...ebics_config.value, enabled: false }
        }
        alerts.success(t('BankingView.alerts.fintsConfigSaved'))
        changed()
    } catch (e) { alerts.error(e.message) } finally { busy.value = false }
}

async function removeFints() {
    busy.value = true
    try {
        await banking.deleteFintsConfig(account.value.id)
        Object.assign(fints_form, { fints_url: '', fints_username: '', fints_tan_mode: '', sync_from_date: '', existing: false })
        alerts.success(t('BankingView.alerts.fintsConfigDeleted'))
        changed()
    } catch (e) { alerts.error(e.message) } finally { busy.value = false }
}

// ── EBICS ─────────────────────────────────────────────────
const ebics_config = ref(null)
const ebics_form_ref = ref(null)
const ebics_form = reactive({ ebics_url: '', ebics_host_id: '', ebics_partner_id: '', ebics_user_id: '', statement_type: 'camt053', vop_optout: false, sync_from_date: '' })
const sign_password = ref('')
const sign_password_repeat = ref('')

const statement_types = computed(() => [
    { value: 'camt053', title: t('BankingView.ebics.statementCamt053') },
    { value: 'camt052', title: t('BankingView.ebics.statementCamt052') },
])

const rules = {
    required: v => !!String(v || '').trim() || t('BankingView.ebics.required'),
    // Nur verschlüsselt; unverschlüsselt ausschließlich zu einem Testserver auf dem eigenen Rechner
    url: v => /^https:\/\//i.test(v || '') || /^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?(\/|$)/i.test(v || '') || t('BankingView.ebics.urlInvalid'),
}

// Zu diesen Verbindungsdaten liegen schon Schlüssel bei der Bank: erst nach dem Zurücksetzen änderbar
const connectionLocked = computed(() => !!ebics_config.value?.has_keys)
const keysSent = computed(() => ['keys_sent', 'active'].includes(ebics_config.value?.status))
const passwordOk = computed(() => sign_password.value.length >= SIGN_PASSWORD_MIN && sign_password.value === sign_password_repeat.value)
const passwordError = computed(() => {
    if (!sign_password_repeat.value) return ''
    if (sign_password.value.length < SIGN_PASSWORD_MIN) return t('BankingView.ebics.signPasswordTooShort', { n: SIGN_PASSWORD_MIN })
    return sign_password.value === sign_password_repeat.value ? '' : t('BankingView.ebics.signPasswordMismatch')
})

// Benutzte Zugangsart: EBICS, wenn dort eingeschaltet, sonst FinTS, sofern eingerichtet
const used = computed(() => ebics_config.value?.enabled ? 'ebics' : (fints_form.existing ? 'fints' : null))
// Die angezeigte Zugangsart ist eingerichtet, benutzt wird aber die andere
const canSwitch = computed(() => !loading.value && used.value && used.value !== access.value
    && (access.value === 'ebics' ? !!ebics_config.value : fints_form.existing))

function fillEbicsForm(config) {
    Object.assign(ebics_form, {
        ebics_url: config?.ebics_url || '', ebics_host_id: config?.ebics_host_id || '', ebics_partner_id: config?.ebics_partner_id || '',
        ebics_user_id: config?.ebics_user_id || '', statement_type: config?.statement_type || 'camt053', vop_optout: !!config?.vop_optout,
        sync_from_date: config?.sync_from_date || ''
    })
}

async function saveEbics() {
    const { valid } = await ebics_form_ref.value.validate()
    if (!valid) return
    busy.value = true
    try {
        ebics_config.value = await banking.saveEbicsConfig({
            bank_account_id: account.value.id, ebics_url: ebics_form.ebics_url.trim(), ebics_host_id: ebics_form.ebics_host_id.trim(),
            ebics_partner_id: ebics_form.ebics_partner_id.trim(), ebics_user_id: ebics_form.ebics_user_id.trim(),
            statement_type: ebics_form.statement_type, vop_optout: ebics_form.vop_optout, sync_from_date: ebics_form.sync_from_date || null
        })
        fillEbicsForm(ebics_config.value)
        alerts.success(t('BankingView.ebics.saved'))
        changed()
    } catch (e) { alerts.error(e.message) } finally { busy.value = false }
}

async function sendKeys() {
    busy.value = true
    try {
        ebics_config.value = await banking.initializeEbics(account.value.id, sign_password.value)
        sign_password.value = ''; sign_password_repeat.value = ''
        alerts.success(t('BankingView.ebics.keysSent'))
        changed()
    } catch (e) {
        alerts.error(e.message)
        // Die Schlüssel können schon erzeugt sein, auch wenn das Senden scheiterte
        ebics_config.value = await banking.fetchEbicsConfig(account.value.id).catch(() => ebics_config.value)
    } finally { busy.value = false }
}

async function openLetter() {
    letterBusy.value = true
    try {
        const letter = await banking.fetchEbicsLetter(account.value.id)
        const bytes = Uint8Array.from(atob(letter.base64), c => c.charCodeAt(0))
        const url = URL.createObjectURL(new Blob([bytes], { type: letter.mime }))
        const link = document.createElement('a')
        link.href = url
        link.download = letter.filename
        document.body.appendChild(link)
        link.click()
        link.remove()
        setTimeout(() => URL.revokeObjectURL(url), 60000)
    } catch (e) { alerts.error(e.message) } finally { letterBusy.value = false }
}

async function activate() {
    busy.value = true
    try {
        ebics_config.value = await banking.activateEbics(account.value.id)
        alerts.success(t('BankingView.ebics.activated'))
        changed()
    } catch (e) { alerts.error(e.message) } finally { busy.value = false }
}

async function confirm(title, text) {
    const result = await Swal.fire({ title, text, icon: 'warning', showCancelButton: true, confirmButtonText: title, cancelButtonText: t('BankingView.sync.cancel') })
    return result.isConfirmed
}

async function resetEbics() {
    if (!await confirm(t('BankingView.ebics.reset'), t('BankingView.ebics.resetConfirm'))) return
    busy.value = true
    try {
        ebics_config.value = await banking.resetEbicsKeys(account.value.id)
        alerts.info(t('BankingView.ebics.resetDone'))
        changed()
    } catch (e) { alerts.error(e.message) } finally { busy.value = false }
}

async function removeEbics() {
    if (!await confirm(t('BankingView.access.remove'), t('BankingView.ebics.removeConfirm'))) return
    busy.value = true
    try {
        await banking.deleteEbicsConfig(account.value.id)
        ebics_config.value = null
        fillEbicsForm(null)
        alerts.info(t('BankingView.ebics.removed'))
        changed()
    } catch (e) { alerts.error(e.message) } finally { busy.value = false }
}

// Die angezeigte, bereits eingerichtete Zugangsart benutzen
async function useAccess() {
    busy.value = true
    try {
        await banking.setBankAccess(account.value.id, access.value)
        ebics_config.value = ebics_config.value ? { ...ebics_config.value, enabled: access.value === 'ebics' } : null
        alerts.success(t('BankingView.access.switched'))
        changed()
    } catch (e) { alerts.error(e.message) } finally { busy.value = false }
}

// ── Öffnen ────────────────────────────────────────────────
async function open(bank_account) {
    account.value = bank_account
    Object.assign(fints_form, { fints_bank_code: String(bank_account.bank_code || '').replace(/\s/g, ''), fints_url: '', fints_username: '', fints_tan_mode: '', sync_from_date: '', existing: false })
    fints_bank_name.value = ''
    ebics_config.value = null
    fillEbicsForm(null)
    sign_password.value = ''; sign_password_repeat.value = ''
    access.value = 'fints'
    loading.value = true
    show.value = true
    try {
        const [fints, ebics] = await Promise.all([banking.fetchFintsConfig(bank_account.id), banking.fetchEbicsConfig(bank_account.id)])
        if (fints) {
            Object.assign(fints_form, {
                fints_url: fints.fints_url || '', fints_bank_code: fints.fints_bank_code || fints_form.fints_bank_code, fints_username: fints.fints_username || '',
                fints_tan_mode: fints.fints_tan_mode || '', sync_from_date: fints.sync_from_date || '', existing: true
            })
        }
        ebics_config.value = ebics
        fillEbicsForm(ebics)
        // Angezeigt wird die benutzte Zugangsart; ohne FinTS die eingerichtete EBICS-Seite
        access.value = ebics && (ebics.enabled || !fints) ? 'ebics' : 'fints'
        if (!fints_form.fints_url && fints_form.fints_bank_code) await autofillUrl(fints_form.fints_bank_code)
    } catch (e) { alerts.error(e.message) } finally { loading.value = false }
}

defineExpose({ open })
</script>

<style scoped>
.bank-access__label {
    color: rgb(var(--v-theme-primary));
    font-weight: 600;
    margin-bottom: var(--oserp-gap-xs, 4px);
}
.bank-access__toggle {
    width: 100%;
}
.bank-access__toggle :deep(.v-btn) {
    flex: 1 1 50%;
    text-transform: none;
}
.bank-access__step {
    display: flex;
    align-items: flex-start;
    gap: var(--oserp-gap, 12px);
    padding: var(--oserp-gap, 12px) 0;
}
.bank-access__step--waiting {
    opacity: 0.55;
}
.bank-access__step-title {
    font-weight: 600;
    line-height: 28px;
}
.bank-access__hash {
    display: flex;
    flex-direction: column;
    margin-bottom: var(--oserp-gap-sm, 8px);
}
.bank-access__hash code {
    font-size: 0.85rem;
    word-break: break-all;
    background: var(--oserp-surface-soft, rgba(0, 0, 0, 0.04));
    border-radius: var(--oserp-radius-sm, 6px);
    padding: var(--oserp-gap-xs, 4px) var(--oserp-gap-sm, 8px);
}
</style>
