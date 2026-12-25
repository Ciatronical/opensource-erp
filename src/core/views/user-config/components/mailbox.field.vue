<!-- src/core/views/user-config/components/mailbox.field.vue -->
<!--
    Benutzereinstellungen → Mein Postfach.

    Das eigene Postfach des angemeldeten Mitarbeiters. Ist eines eingerichtet,
    steht es im E-Mail-Programm als „Mein Postfach" neben dem Hauptpostfach der
    Firma und den weiteren E-Mail-Adressen. Ohne eigenes Postfach arbeitet der
    Mitarbeiter im Hauptpostfach. Rechnungen, Mahnungen und andere Belege gehen
    in jedem Fall über das Hauptpostfach der Firma.

    Eingegeben werden nur Adresse und Passwort: Der Server wird automatisch
    ermittelt (emailAutoconfig), die Anmeldung beim Speichern geprüft
    (saveOwnMailbox). Das Passwort geht nur beim Speichern zum Server, liegt dort
    verschlüsselt und kommt nie zurück.
-->
<template>
    <div class="own-mailbox">
        <v-progress-linear v-if="loading" indeterminate color="primary" />

        <template v-else-if="!form">
            <!-- Eingerichtet: Adresse und Aktionen -->
            <div v-if="mailbox.email_address" class="own-mailbox__row">
                <div class="own-mailbox__icon"><v-icon>mdi-account-circle-outline</v-icon></div>
                <div class="own-mailbox__text">
                    <div class="own-mailbox__address">{{ mailbox.email_address }}</div>
                    <div class="own-mailbox__summary">{{ t('OwnMailbox.active') }}</div>
                </div>
                <div class="own-mailbox__actions">
                    <v-btn variant="text" size="small" prepend-icon="mdi-open-in-new" :to="{ name: 'emails', query: { account: 0 } }">{{ t('OwnMailbox.open') }}</v-btn>
                    <v-btn variant="text" size="small" prepend-icon="mdi-pencil-outline" @click="openForm()">{{ t('OwnMailbox.edit') }}</v-btn>
                    <v-btn variant="text" size="small" color="error" prepend-icon="mdi-delete-outline" @click="remove()">{{ t('OwnMailbox.remove') }}</v-btn>
                </div>
            </div>

            <!-- Nicht eingerichtet: sagen, wo der Mitarbeiter gerade arbeitet -->
            <div v-else class="own-mailbox__empty">
                <p>{{ companyLabel ? t('OwnMailbox.none', { mailbox: companyLabel }) : t('OwnMailbox.noneUnnamed') }}</p>
                <v-btn color="primary" variant="tonal" prepend-icon="mdi-plus" @click="openForm()">{{ t('OwnMailbox.add') }}</v-btn>
            </div>
            <p class="own-mailbox__hint">{{ t('OwnMailbox.hint') }}</p>
        </template>

        <!-- Formular -->
        <form v-else class="own-mailbox__form" @submit.prevent="submit()">
            <v-text-field
                v-model="form.email"
                :label="t('OwnMailbox.email')"
                :error-messages="touched && errors.email ? [errors.email] : []"
                type="email"
                variant="outlined"
                density="comfortable"
                prepend-inner-icon="mdi-at"
                autocomplete="off"
                autofocus
            />
            <v-text-field
                v-model="form.password"
                :label="t('OwnMailbox.password')"
                :hint="hasPassword ? t('OwnMailbox.passwordKeep') : ''"
                :persistent-hint="hasPassword"
                :error-messages="touched && errors.password ? [errors.password] : []"
                :type="showPassword ? 'text' : 'password'"
                :append-inner-icon="showPassword ? 'mdi-eye-off-outline' : 'mdi-eye-outline'"
                variant="outlined"
                density="comfortable"
                prepend-inner-icon="mdi-key-outline"
                autocomplete="new-password"
                @click:append-inner="showPassword = !showPassword"
            />

            <!-- Servereinstellungen: werden automatisch ermittelt, hier nur zum Nachsehen und Korrigieren -->
            <div>
                <button type="button" class="own-mailbox__server-toggle" :aria-expanded="showServer" @click="showServer = !showServer">
                    <v-icon size="small">{{ showServer ? 'mdi-chevron-down' : 'mdi-chevron-right' }}</v-icon>
                    <span>{{ t('OwnMailbox.server') }}</span>
                    <span v-if="!showServer" class="own-mailbox__server-summary">{{ form.imap_host ? serverText : t('OwnMailbox.serverAuto') }}</span>
                </button>
                <div v-if="showServer" class="own-mailbox__server">
                    <div class="own-mailbox__pair">
                        <v-text-field
                            v-model="form.imap_host"
                            :label="t('OwnMailbox.imapHost')"
                            :error-messages="touched && errors.imap_host ? [errors.imap_host] : []"
                            variant="outlined"
                            density="comfortable"
                        />
                        <v-text-field v-model.number="form.imap_port" :label="t('OwnMailbox.port')" type="number" variant="outlined" density="comfortable" />
                    </div>
                    <v-select v-model="form.imap_encryption" :items="encryptionItems" :label="t('OwnMailbox.encryption')" variant="outlined" density="comfortable" hide-details />
                    <v-text-field v-model="form.username" :label="t('OwnMailbox.username')" variant="outlined" density="comfortable" hide-details autocomplete="off" />
                    <div class="own-mailbox__pair">
                        <v-text-field
                            v-model="form.smtp_host"
                            :label="t('OwnMailbox.smtpHost')"
                            :hint="t('OwnMailbox.smtpHostHint')"
                            persistent-hint
                            variant="outlined"
                            density="comfortable"
                        />
                        <v-text-field v-model.number="form.smtp_port" :label="t('OwnMailbox.port')" type="number" variant="outlined" density="comfortable" />
                    </div>
                    <v-select v-model="form.smtp_encryption" :items="encryptionItems" :label="t('OwnMailbox.smtpEncryption')" variant="outlined" density="comfortable" hide-details />
                    <div>
                        <v-btn size="small" variant="text" prepend-icon="mdi-magnify-scan" :disabled="busy || !!errors.email" @click="detectAgain">
                            {{ t('OwnMailbox.detect') }}
                        </v-btn>
                    </div>
                </div>
            </div>

            <v-alert v-if="notice" :type="notice.type" variant="tonal" density="compact">
                {{ notice.text }}
                <div v-if="notice.details" class="own-mailbox__details">{{ notice.details }}</div>
            </v-alert>
            <div v-else-if="stage" class="own-mailbox__stage">
                <v-progress-circular indeterminate size="16" width="2" color="primary" />
                {{ t(`OwnMailbox.stage.${stage}`) }}
            </div>

            <div class="own-mailbox__buttons">
                <v-btn color="primary" variant="flat" type="submit" :loading="busy">{{ t('OwnMailbox.checkAndSave') }}</v-btn>
                <v-btn variant="text" :disabled="busy" @click="form = null">{{ t('cancel') }}</v-btn>
                <v-spacer />
                <v-btn v-if="canSkipTest" variant="text" :disabled="busy" @click="submit(true)">{{ t('OwnMailbox.saveUnchecked') }}</v-btn>
            </div>
        </form>
    </div>
</template>

<script setup>
import { computed, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import axios from 'axios'
import * as toasts from '@/core/utils/toasts.js'
import * as alerts from '@/core/utils/alerts.js'

const { t } = useI18n()

const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/

const loading = ref(true)
/** Gespeichertes eigenes Postfach (email_address, email_imap_host …), leer = keines */
const mailbox = ref({})
const hasPassword = ref(false)
/** Hauptpostfach der Firma: {address, name} */
const company = ref({})

const form = ref(null)
const touched = ref(false)
const showPassword = ref(false)
const showServer = ref(false)
const busy = ref(false)
/** Was gerade läuft: detect (Server ermitteln) | save (prüfen und speichern) */
const stage = ref('')
const notice = ref(null)
const canSkipTest = ref(false)
/** Adresse, zu der die Servereinstellungen im Formular gehören */
const serverFor = ref('')

onMounted(load)

/** Antwort der E-Mail-API auspacken; Fehler als Exception mit der Meldung des Servers */
async function api(payload) {
    const { data } = await axios.post('/api/email/', payload)
    if (!data.success) throw new Error(typeof data.payload === 'string' ? data.payload : (data.text || ''))
    return data.payload || {}
}

async function load() {
    try {
        const data = await api({ action: 'getOwnMailbox' })
        mailbox.value = data.mailbox || {}
        hasPassword.value = !!data.has_password
        company.value = data.company || {}
    } catch (e) {
        console.error('Eigenes Postfach laden fehlgeschlagen:', e)
        toasts.error(t('OwnMailbox.loadFailed'))
    } finally {
        loading.value = false
    }
}

/** Hauptpostfach der Firma, wie es im E-Mail-Programm heißt */
const companyLabel = computed(() => company.value.name || company.value.address || '')

const encryptionItems = computed(() => [
    { value: 'ssl', title: 'SSL/TLS' },
    { value: 'starttls', title: 'STARTTLS' },
    { value: 'none', title: t('OwnMailbox.encryptionNone') },
])

const emailOf = f => f.email.trim().toLowerCase()

const serverText = computed(() => {
    const f = form.value
    const encryption = encryptionItems.value.find(item => item.value === f.imap_encryption)?.title || f.imap_encryption
    return `${f.imap_host}:${f.imap_port} (${encryption})`
})

const errors = computed(() => {
    const f = form.value
    return {
        email: EMAIL_PATTERN.test(emailOf(f)) ? '' : t('OwnMailbox.emailInvalid'),
        password: f.password || hasPassword.value ? '' : t('OwnMailbox.passwordRequired'),
        // Ein leerer Server ist nur ein Fehler, wenn er von Hand gepflegt wird — sonst wird er ermittelt
        imap_host: showServer.value && !f.imap_host.trim() && serverFor.value === emailOf(f) ? t('OwnMailbox.imapHostRequired') : '',
    }
})

function openForm() {
    const m = mailbox.value
    form.value = {
        email: m.email_address || '',
        password: '',
        username: m.email_username || '',
        imap_host: m.email_imap_host || '',
        imap_port: Number(m.email_imap_port) || 993,
        imap_encryption: m.email_imap_encryption || 'ssl',
        smtp_host: m.email_smtp_host || '',
        smtp_port: Number(m.email_smtp_port) || 465,
        smtp_encryption: m.email_smtp_encryption || 'ssl',
    }
    serverFor.value = m.email_imap_host ? emailOf(form.value) : ''
    touched.value = false
    showPassword.value = false
    showServer.value = false
    notice.value = null
    canSkipTest.value = false
    stage.value = ''
}

/**
 * Servereinstellungen zur Adresse ermitteln und ins Formular eintragen
 * @returns {Promise<{imap: boolean, smtp: boolean}>} was gefunden wurde
 */
async function detect() {
    const f = form.value
    const email = emailOf(f)
    const { data } = await axios.post('/api/email/', { action: 'emailAutoconfig', email })
    const { imap, smtp } = (data.success && data.payload) || {}
    if (imap?.host) {
        Object.assign(f, { imap_host: imap.host, imap_port: Number(imap.port) || 993, imap_encryption: imap.encryption || 'ssl', username: imap.username || email })
    }
    if (smtp?.host) {
        Object.assign(f, { smtp_host: smtp.host, smtp_port: Number(smtp.port) || 465, smtp_encryption: smtp.encryption || 'ssl' })
    }
    return { imap: !!imap?.host, smtp: !!smtp?.host }
}

async function detectAgain() {
    busy.value = true
    stage.value = 'detect'
    notice.value = null
    try {
        const found = await detect()
        serverFor.value = emailOf(form.value)
        if (!found.imap || !found.smtp) notice.value = { type: 'warning', text: t('OwnMailbox.serverNotFound') }
    } catch (e) {
        console.error('Servereinstellungen ermitteln fehlgeschlagen:', e)
        notice.value = { type: 'warning', text: t('OwnMailbox.serverNotFound') }
    } finally {
        busy.value = false
        stage.value = ''
    }
}

/** Server ermitteln, Anmeldung prüfen, speichern — bleibt beim ersten Schritt stehen, der nicht klappt */
async function submit(skipTest = false) {
    touched.value = true
    if (busy.value || Object.values(errors.value).some(Boolean)) return
    busy.value = true
    notice.value = null
    try {
        // Neue oder geänderte Adresse: Server ermitteln — ausser er wird gerade von Hand gepflegt
        const f = form.value
        if (!f.imap_host.trim() || (serverFor.value !== emailOf(f) && !showServer.value)) {
            stage.value = 'detect'
            let found = { imap: false, smtp: false }
            try { found = await detect() } catch (e) { console.error('Servereinstellungen ermitteln fehlgeschlagen:', e) }
            serverFor.value = emailOf(f)
            // Was nicht gefunden wurde, gehört womöglich noch zur vorigen Adresse
            if (!found.smtp) f.smtp_host = ''
            if (!found.imap) {
                f.imap_host = ''
                showServer.value = true
                notice.value = { type: 'warning', text: t('OwnMailbox.serverNotFound') }
                return
            }
        }

        stage.value = 'save'
        const result = await api({
            action: 'saveOwnMailbox',
            email_address: emailOf(f),
            email_username: f.username.trim() || emailOf(f),
            password: f.password,
            email_imap_host: f.imap_host.trim(),
            email_imap_port: Number(f.imap_port) || 993,
            email_imap_encryption: f.imap_encryption,
            email_smtp_host: f.smtp_host.trim(),
            email_smtp_port: Number(f.smtp_port) || 465,
            email_smtp_encryption: f.smtp_encryption,
            skip_test: skipTest,
        })
        if (!result.ok) {
            showServer.value = true
            canSkipTest.value = true
            notice.value = { type: 'error', text: t('OwnMailbox.testFailed'), details: result.message }
            return
        }
        form.value = null
        await load()
        toasts.success(t('OwnMailbox.saved'))
    } catch (e) {
        console.error('Eigenes Postfach speichern fehlgeschlagen:', e)
        notice.value = { type: 'error', text: t('OwnMailbox.saveFailed'), details: e.message }
    } finally {
        busy.value = false
        stage.value = ''
    }
}

async function remove() {
    const answer = await alerts.question(
        t('OwnMailbox.removeConfirm', { address: mailbox.value.email_address }),
        t('OwnMailbox.removeTitle'),
        t('OwnMailbox.remove'),
        t('cancel')
    )
    if (!answer.isConfirmed) return
    try {
        await api({ action: 'deleteOwnMailbox' })
        await load()
        toasts.success(t('OwnMailbox.removed'))
    } catch (e) {
        console.error('Eigenes Postfach entfernen fehlgeschlagen:', e)
        toasts.error(t('OwnMailbox.removeFailed'))
    }
}
</script>

<style scoped>
.own-mailbox {
    max-width: 60ch;
}

.own-mailbox__row {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: var(--oserp-gap);
}

.own-mailbox__icon {
    display: inline-flex;
    flex: 0 0 auto;
    align-items: center;
    justify-content: center;
    width: 2.5rem;
    height: 2.5rem;
    border-radius: 50%;
    background: var(--oserp-primary-soft);
    color: var(--oserp-primary-strong);
}

.own-mailbox__text {
    flex: 1 1 auto;
    min-width: 0;
}

.own-mailbox__address {
    font-weight: 500;
    overflow-wrap: anywhere;
}

.own-mailbox__summary,
.own-mailbox__hint {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.own-mailbox__hint {
    margin: var(--oserp-gap) 0 0;
}

.own-mailbox__actions {
    display: flex;
    flex-wrap: wrap;
    gap: var(--oserp-gap-xs);
}

.own-mailbox__empty {
    display: flex;
    flex-direction: column;
    align-items: flex-start;
    gap: var(--oserp-gap);
}

.own-mailbox__empty p {
    margin: 0;
}

.own-mailbox__form {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-lg);
    padding-top: var(--oserp-gap-sm);
}

.own-mailbox__server-toggle {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-xs);
    width: 100%;
    padding: var(--oserp-gap-xs) 0;
    border: 0;
    background: none;
    font-size: 0.875rem;
    font-weight: 600;
    color: var(--oserp-text-muted);
    text-align: left;
    cursor: pointer;
}

.own-mailbox__server-summary {
    margin-left: var(--oserp-gap-sm);
    font-weight: 400;
    overflow-wrap: anywhere;
}

.own-mailbox__server {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap);
    margin-top: var(--oserp-gap-sm);
}

.own-mailbox__pair {
    display: grid;
    grid-template-columns: 2fr 1fr;
    gap: var(--oserp-gap);
}

.own-mailbox__details {
    margin-top: var(--oserp-gap-xs);
    font-size: 0.8125rem;
    overflow-wrap: anywhere;
}

.own-mailbox__stage {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
    font-size: 0.875rem;
    color: var(--oserp-text-muted);
}

.own-mailbox__buttons {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: var(--oserp-gap-sm);
}
</style>
