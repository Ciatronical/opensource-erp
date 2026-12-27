<!-- src/core/views/config/tabs/phone-sip.config.vue -->
<!--
    Firmenkonfiguration → Telefon: SIP-Zugänge der Telefonanlage.

    Zwei Listen: Leitungen (Asterisk meldet sich bei Router oder Anbieter an)
    und Telefone (melden sich bei Asterisk an), jeweils mit Zustand. Die
    Einträge stehen in der sip.conf der Telefonanlage; Asterisk liest und
    schreibt sie selbst über sein Manager Interface (phone_sip.php), danach
    lädt es SIP neu. Passwörter kommen nie zurück in die Oberfläche — ein
    leeres Passwortfeld lässt das hinterlegte stehen.

    Die Liste selbst liegt in usePhoneSipAccounts: die Leitungseinstellungen
    darüber bieten daraus die Telefone an, die klingeln sollen.
-->
<template>
    <div class="phone-sip">
        <v-progress-linear v-if="loading" indeterminate color="primary" />

        <v-alert v-else-if="problem" type="info" variant="tonal" density="compact" class="phone-sip__notice">
            {{ problem === 'SIP_CONFIG_UNAVAILABLE' ? t('ConfigView.phoneSip.noSipConf') : t('ConfigView.phoneSip.unreachable') }}
            <template #append>
                <v-btn size="small" variant="text" @click="load">{{ t('ConfigView.phoneSip.retry') }}</v-btn>
            </template>
        </v-alert>

        <template v-else>
            <div v-for="group in groups" :key="group.kind" class="phone-sip__group">
                <div class="phone-sip__group-head">
                    <div>
                        <div class="phone-sip__group-title">{{ t(`ConfigView.phoneSip.${group.kind}.title`) }}</div>
                        <div class="phone-sip__group-desc">{{ t(`ConfigView.phoneSip.${group.kind}.desc`) }}</div>
                    </div>
                    <v-btn color="primary" variant="tonal" size="small" prepend-icon="mdi-plus" @click="openDialog(group.kind)">
                        {{ t(`ConfigView.phoneSip.${group.kind}.add`) }}
                    </v-btn>
                </div>

                <div v-if="!group.accounts.length" class="phone-sip__empty">{{ t(`ConfigView.phoneSip.${group.kind}.empty`) }}</div>

                <div
                    v-for="account in group.accounts"
                    :key="account.name"
                    class="phone-sip__row"
                    role="button"
                    tabindex="0"
                    @click="openDialog(group.kind, account)"
                    @keydown.enter.self="openDialog(group.kind, account)"
                >
                    <v-icon class="phone-sip__icon" :class="{ 'phone-sip__icon--on': account.online }">{{ group.icon }}</v-icon>
                    <div class="phone-sip__text">
                        <div class="phone-sip__name">{{ account.name }}</div>
                        <div class="phone-sip__detail">
                            {{ group.kind === 'line'
                                ? t('ConfigView.phoneSip.line.detail', { username: account.username, host: account.host })
                                : t('ConfigView.phoneSip.phone.detail', { context: account.context }) }}
                        </div>
                    </div>
                    <v-chip v-if="account.online !== null" size="small" variant="tonal" :color="account.online ? 'success' : 'warning'">
                        {{ t(`ConfigView.phoneSip.${group.kind}.${account.online ? 'online' : 'offline'}`) }}
                    </v-chip>
                    <div class="phone-sip__actions" @click.stop>
                        <v-btn icon="mdi-pencil-outline" variant="text" size="small" :title="t('ConfigView.phoneSip.edit')" @click="openDialog(group.kind, account)" />
                        <v-btn icon="mdi-delete-outline" variant="text" size="small" color="error" :title="t('delete')" @click="remove(account)" />
                    </div>
                </div>
            </div>
        </template>

        <v-dialog v-model="dialogOpen" max-width="560" scrollable>
            <v-card v-if="form" :prepend-icon="form.kind === 'line' ? 'mdi-phone-voip' : 'mdi-deskphone'" :title="dialogTitle">
                <v-card-text class="phone-sip__form">
                    <v-text-field
                        v-model="form.name"
                        :label="t('ConfigView.phoneSip.name')"
                        :hint="form.is_new ? t('ConfigView.phoneSip.nameHint') : t('ConfigView.phoneSip.nameFixed')"
                        :error-messages="touched && errors.name ? [errors.name] : []"
                        :readonly="!form.is_new"
                        :autofocus="form.is_new"
                        persistent-hint
                        variant="outlined"
                        density="comfortable"
                    />

                    <template v-if="form.kind === 'line'">
                        <v-text-field
                            v-model="form.host"
                            :label="t('ConfigView.phoneSip.host')"
                            :hint="t('ConfigView.phoneSip.hostHint')"
                            :error-messages="touched && errors.host ? [errors.host] : []"
                            persistent-hint
                            variant="outlined"
                            density="comfortable"
                            prepend-inner-icon="mdi-router-wireless"
                        />
                        <v-text-field
                            v-model="form.username"
                            :label="t('ConfigView.phoneSip.username')"
                            :error-messages="touched && errors.username ? [errors.username] : []"
                            variant="outlined"
                            density="comfortable"
                            prepend-inner-icon="mdi-account-outline"
                            autocomplete="off"
                        />
                    </template>

                    <v-select
                        v-else
                        v-model="form.context"
                        :items="contextItems"
                        :label="t('ConfigView.phoneSip.context')"
                        :hint="t('ConfigView.phoneSip.contextHint')"
                        :error-messages="touched && errors.context ? [errors.context] : []"
                        persistent-hint
                        variant="outlined"
                        density="comfortable"
                        prepend-inner-icon="mdi-phone-outgoing-outline"
                    />

                    <v-text-field
                        v-model="form.secret"
                        :label="t('ConfigView.phoneSip.secret')"
                        :placeholder="form.is_new ? '' : t('ConfigView.phoneSip.secretKeep')"
                        :hint="form.is_new ? t(`ConfigView.phoneSip.${form.kind}.secretHint`) : t('ConfigView.phoneSip.secretKeepHint')"
                        :error-messages="touched && errors.secret ? [errors.secret] : []"
                        :type="showSecret ? 'text' : 'password'"
                        persistent-hint
                        persistent-placeholder
                        variant="outlined"
                        density="comfortable"
                        prepend-inner-icon="mdi-key-outline"
                        autocomplete="new-password"
                    >
                        <template #append-inner>
                            <v-icon :title="t('ConfigView.phoneSip.secretShow')" @click="showSecret = !showSecret">{{ showSecret ? 'mdi-eye-off-outline' : 'mdi-eye-outline' }}</v-icon>
                            <v-icon v-if="form.kind === 'phone'" class="ml-2" :title="t('ConfigView.phoneSip.secretGenerate')" @click="generateSecret">mdi-dice-5-outline</v-icon>
                        </template>
                    </v-text-field>

                    <v-alert v-if="form.is_new" type="info" variant="tonal" density="compact">
                        {{ t(`ConfigView.phoneSip.${form.kind}.newHint`) }}
                    </v-alert>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn @click="dialogOpen = false">{{ t('cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="saving" @click="save">{{ t('save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import axios from 'axios'
import { usePhoneSipAccounts } from '@/core/composables/usePhoneSipAccounts.js'
import * as toasts from '@/core/utils/toasts.js'
import * as alerts from '@/core/utils/alerts.js'

const { t } = useI18n()
const { accounts, contexts, loading, problem, load, linesChanged } = usePhoneSipAccounts()

const dialogOpen = ref(false)
const saving = ref(false)
const touched = ref(false)
const showSecret = ref(false)
const form = ref(null)

onMounted(load)

/** Fehler behalten den Code der API (code) und die Meldung der Telefonanlage (detail) */
async function call(action, data = {}) {
    const response = await axios.post('/api/oserp_config/', { action, ...data })
    if (!response.data.success) {
        const error = new Error(response.data.text)
        error.code = response.data.text
        error.detail = typeof response.data.payload === 'string' ? response.data.payload : ''
        throw error
    }
    return response.data.payload || {}
}

// ── Anzeige ──────────────────────────────────────────────────────────

const groups = computed(() => [
    { kind: 'line', icon: 'mdi-phone-voip', accounts: accounts.value.filter(a => a.kind === 'line') },
    { kind: 'phone', icon: 'mdi-deskphone', accounts: accounts.value.filter(a => a.kind === 'phone') },
])

const dialogTitle = computed(() => form.value.is_new
    ? t(`ConfigView.phoneSip.${form.value.kind}.add`)
    : t(`ConfigView.phoneSip.${form.value.kind}.editTitle`, { name: form.value.name }))

/** Eine eingetragene Leitung, die es nicht mehr in der Liste gibt, bleibt wählbar */
const contextItems = computed(() => [...new Set([...contexts.value, form.value?.context].filter(Boolean))])

// ── Dialog ───────────────────────────────────────────────────────────

const errors = computed(() => {
    const f = form.value
    const taken = f.is_new && accounts.value.some(a => a.name.toLowerCase() === f.name.trim().toLowerCase())
    return {
        // Eine neue Leitung heißt im Wählplan wie hier: Buchstabe oder Ziffer vorn, mindestens zwei Zeichen
        name: !/^[A-Za-z0-9_-]{1,40}$/.test(f.name.trim()) || f.name.trim().toLowerCase() === 'general'
            || (f.is_new && f.kind === 'line' && !/^[A-Za-z0-9].+$/.test(f.name.trim()))
            ? t('ConfigView.phoneSip.nameInvalid')
            : taken ? t('ConfigView.phoneSip.nameTaken') : '',
        host: f.kind !== 'line' || /^[A-Za-z0-9.:_-]{1,253}$/.test(f.host.trim()) ? '' : t('ConfigView.phoneSip.hostInvalid'),
        // Ein > am Anfang verschluckt die Telefonanlage beim Schreiben
        username: f.kind !== 'line' || /^[^\s;,@>][^\s;,@]{0,79}$/.test(f.username.trim()) ? '' : t('ConfigView.phoneSip.usernameInvalid'),
        context: f.kind !== 'phone' || f.context ? '' : t('ConfigView.phoneSip.contextRequired'),
        // Ein Semikolon beginnt in der sip.conf einen Kommentar
        secret: (f.is_new && !f.secret) || /[;\s]/.test(f.secret) || f.secret.startsWith('>') ? t('ConfigView.phoneSip.secretInvalid') : '',
    }
})

function openDialog(kind, account = null) {
    form.value = {
        is_new: !account,
        kind,
        name: account?.name || '',
        host: account?.host || '',
        username: account?.username || '',
        context: account?.context || '',
        secret: '',
    }
    touched.value = false
    showSecret.value = false
    dialogOpen.value = true
}

/** 16 Zeichen ohne verwechselbare (0/O, 1/l/I) */
function generateSecret() {
    const alphabet = 'abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789'
    form.value.secret = Array.from(crypto.getRandomValues(new Uint32Array(16)), n => alphabet[n % alphabet.length]).join('')
    showSecret.value = true
}

async function save() {
    touched.value = true
    if (saving.value || Object.values(errors.value).some(Boolean)) return
    saving.value = true
    try {
        const f = form.value
        await call('saveSipAccount', {
            is_new: f.is_new,
            name: f.name.trim(),
            kind: f.kind,
            host: f.host.trim(),
            username: f.username.trim(),
            context: f.context,
            secret: f.secret,
        })
        dialogOpen.value = false
        toasts.success(t('ConfigView.phoneSip.saved'))
        await reloadAfterChange()
    } catch (e) {
        console.error('SIP-Zugang speichern fehlgeschlagen:', e)
        toasts.error(e.code === 'SIP_NAME_EXISTS' ? t('ConfigView.phoneSip.nameTaken')
            : e.code === 'SIP_LINE_UNKNOWN' ? t('ConfigView.phoneSip.contextUnknown') : failureText(e))
    } finally {
        saving.value = false
    }
}

async function remove(account) {
    // Eine hier angelegte Leitung nimmt ihre Einstellungen und ihren Anrufbeantworter mit
    const own_line = account.kind === 'line' && account.generic
    const answer = await alerts.question(
        t(`ConfigView.phoneSip.${account.kind}.${own_line ? 'deleteConfirmGeneric' : 'deleteConfirm'}`, { name: account.name }),
        t('ConfigView.phoneSip.deleteTitle'),
        t('delete'),
        t('cancel')
    )
    if (!answer.isConfirmed) return
    try {
        const result = await call('deleteSipAccount', { name: account.name })
        if (result.warning === 'VOICEMAIL_CLEANUP_FAILED') toasts.warning(t('ConfigView.phoneSip.deletedMailboxLeft'))
        else toasts.success(t('ConfigView.phoneSip.deleted'))
        if (own_line) linesChanged()
        await reloadAfterChange()
    } catch (e) {
        console.error('SIP-Zugang löschen fehlgeschlagen:', e)
        toasts.error(failureText(e))
    }
}

/** Meldung der Telefonanlage anhängen, wenn sie eine geliefert hat */
function failureText(e) {
    const text = t('ConfigView.phoneSip.saveFailed')
    return e.code === 'SIP_SAVE_FAILED' && e.detail ? `${text} ${e.detail}` : text
}

/** Nach dem Neuladen von SIP dauert es kurz, bis Anmeldungen wieder stehen */
async function reloadAfterChange() {
    await load()
    setTimeout(load, 4000)
}
</script>

<style scoped>
.phone-sip__notice {
    margin: var(--oserp-gap) var(--oserp-gap-lg);
}

.phone-sip__group + .phone-sip__group {
    border-top: 1px solid var(--oserp-border);
}

.phone-sip__group-head {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap) var(--oserp-gap-lg);
}

.phone-sip__group-title {
    font-weight: 600;
}

.phone-sip__group-desc,
.phone-sip__detail,
.phone-sip__empty {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.phone-sip__empty {
    padding: 0 var(--oserp-gap-lg) var(--oserp-gap);
}

.phone-sip__row {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap-sm) var(--oserp-gap-lg);
    border-top: 1px solid var(--oserp-border-soft);
    cursor: pointer;
}

.phone-sip__row:hover,
.phone-sip__row:focus-visible {
    background: var(--oserp-primary-faint);
}

.phone-sip__icon {
    color: var(--oserp-text-muted);
}

.phone-sip__icon--on {
    color: var(--oserp-primary);
}

.phone-sip__text {
    flex: 1 1 auto;
    min-width: 0;
}

.phone-sip__name {
    font-weight: 500;
}

.phone-sip__detail {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
}

.phone-sip__actions {
    display: flex;
    flex: 0 0 auto;
}

.phone-sip__form {
    /* Platz für die Beschriftung im Rahmen des ersten Felds */
    padding-top: var(--oserp-gap) !important;
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-lg);
}

@media (max-width: 600px) {
    .phone-sip__group-head,
    .phone-sip__row {
        flex-wrap: wrap;
    }
}
</style>
