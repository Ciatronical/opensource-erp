<!-- src/core/views/config/tabs/email-accounts.config.vue -->
<!--
    Firmenkonfiguration → E-Mail: Weitere E-Mail-Adressen.

    Zusätzliche Postfächer der Firma neben dem Firmenpostfach. Jede Adresse steht
    im E-Mail-Programm neben dem eigenen Postfach — lesen, beantworten, von dieser
    Adresse senden. Wählbar ist nur, ob dort außerdem Eingangsrechnungen abgeholt
    werden: Dann holt die Belegsuche die Anhänge (PDF, E-Rechnung) ab und stellt
    sie unter „Magisch Buchen" als Buchungsvorschlag bereit.

    Gespeichert wird in beleg_quellen (Typ Postfach, eigene Zugangsdaten;
    config.purposes enthält invoices, wenn Rechnungen abgeholt werden). Adressen
    mit Rechnungseingang stehen deshalb auch unter Buchhaltung → Belege.
    Eingegeben werden nur Adresse und Passwort: Der Server
    wird wie beim Firmenpostfach automatisch ermittelt (emailAutoconfig) und die
    Anmeldung vor dem Speichern geprüft. Das Passwort geht nur beim Speichern
    zum Server und kommt nie zurück.
-->
<template>
    <div class="email-accounts">
        <v-progress-linear v-if="loading" indeterminate color="primary" />

        <template v-else>
            <v-alert v-if="hasInvoiceAccounts && !settings.enabled" type="info" variant="tonal" density="compact" class="email-accounts__notice">
                {{ t('ConfigView.emailAccounts.scheduleOff') }}
                <template #append>
                    <v-btn size="small" variant="text" :to="scheduleTarget">{{ t('ConfigView.emailAccounts.scheduleOn') }}</v-btn>
                </template>
            </v-alert>

            <div v-if="!accounts.length" class="email-accounts__empty">
                <v-icon size="40">mdi-email-plus-outline</v-icon>
                <p>{{ t('ConfigView.emailAccounts.empty') }}</p>
                <v-btn color="primary" variant="flat" prepend-icon="mdi-plus" @click="openDialog()">{{ t('ConfigView.emailAccounts.add') }}</v-btn>
            </div>

            <template v-else>
                <div
                    v-for="account in accounts"
                    :key="account.id"
                    class="email-accounts__row"
                    :class="{ 'email-accounts__row--off': !account.active }"
                    role="button"
                    tabindex="0"
                    @click="openDialog(account)"
                    @keydown.enter.self="openDialog(account)"
                >
                    <div class="email-accounts__icon">
                        <v-icon>{{ fetchesInvoices(account) ? ICON_INVOICES : ICON_MAILBOX }}</v-icon>
                    </div>
                    <div class="email-accounts__text">
                        <div class="email-accounts__address">{{ addressOf(account) }}</div>
                        <div class="email-accounts__summary">{{ summaryOf(account) }}</div>
                    </div>
                    <div class="email-accounts__chips">
                        <v-chip v-if="account.last_status === 'error'" size="small" color="error" variant="tonal" prepend-icon="mdi-alert-circle-outline" :title="account.last_message || ''">
                            {{ t('ConfigView.emailAccounts.error') }}
                        </v-chip>
                    </div>
                    <div class="email-accounts__actions" @click.stop>
                        <v-switch
                            :model-value="account.active"
                            :aria-label="t('ConfigView.emailAccounts.switchLabel')"
                            color="primary"
                            density="compact"
                            hide-details
                            inset
                            @update:model-value="value => toggle(account, value)"
                        />
                        <v-btn
                            icon="mdi-open-in-new"
                            variant="text"
                            size="small"
                            :title="t('ConfigView.emailAccounts.openMailbox')"
                            :disabled="!account.active"
                            :to="{ name: 'emails', query: { account: account.id } }"
                        />
                        <v-btn
                            v-if="fetchesInvoices(account)"
                            icon="mdi-email-sync-outline"
                            variant="text"
                            size="small"
                            :title="t('ConfigView.emailAccounts.fetchNow')"
                            :loading="fetchingId === account.id"
                            :disabled="!account.active || (fetchingId !== null && fetchingId !== account.id)"
                            @click="fetchNow(account)"
                        />
                        <v-btn icon="mdi-pencil-outline" variant="text" size="small" :title="t('ConfigView.emailAccounts.edit')" @click="openDialog(account)" />
                        <v-btn icon="mdi-delete-outline" variant="text" size="small" color="error" :title="t('delete')" @click="remove(account)" />
                    </div>
                </div>
                <div class="email-accounts__foot">
                    <v-btn color="primary" variant="tonal" prepend-icon="mdi-plus" @click="openDialog()">{{ t('ConfigView.emailAccounts.add') }}</v-btn>
                    <span v-if="settings.enabled && hasInvoiceAccounts" class="email-accounts__schedule">{{ t('ConfigView.emailAccounts.schedule', { time: settings.time }) }}</span>
                </div>
            </template>
        </template>

        <v-dialog v-model="dialogOpen" max-width="560" scrollable :persistent="busy">
            <v-card v-if="form" prepend-icon="mdi-email-plus-outline" :title="form.id ? t('ConfigView.emailAccounts.edit') : t('ConfigView.emailAccounts.add')">
                <v-card-text class="email-accounts__form">
                    <v-text-field
                        v-model="form.email"
                        :label="t('ConfigView.emailAccounts.email')"
                        :error-messages="touched && errors.email ? [errors.email] : []"
                        type="email"
                        variant="outlined"
                        density="comfortable"
                        prepend-inner-icon="mdi-at"
                        autocomplete="off"
                        autofocus
                    />
                    <v-text-field
                        v-model="form.secret"
                        :label="t('ConfigView.emailAccounts.password')"
                        :hint="form.has_secret ? t('ConfigView.emailAccounts.passwordKeep') : ''"
                        :persistent-hint="form.has_secret"
                        :error-messages="touched && errors.secret ? [errors.secret] : []"
                        :type="showPassword ? 'text' : 'password'"
                        :append-inner-icon="showPassword ? 'mdi-eye-off-outline' : 'mdi-eye-outline'"
                        variant="outlined"
                        density="comfortable"
                        prepend-inner-icon="mdi-key-outline"
                        autocomplete="new-password"
                        @click:append-inner="showPassword = !showPassword"
                    />
                    <!-- Im E-Mail-Programm steht jede Adresse; wählbar ist nur der Rechnungseingang -->
                    <div class="email-accounts__purposes">
                        <div class="email-accounts__hint">
                            <v-icon size="small">{{ ICON_MAILBOX }}</v-icon>
                            <span>{{ t('ConfigView.emailAccounts.purposes.mailbox.desc') }}</span>
                        </div>
                        <label class="email-accounts__purpose" :class="{ 'email-accounts__purpose--on': form.invoices }">
                            <v-checkbox-btn v-model="form.invoices" color="primary" density="compact" />
                            <v-icon>{{ ICON_INVOICES }}</v-icon>
                            <span class="email-accounts__purpose-text">
                                <strong>{{ t('ConfigView.emailAccounts.purposes.invoices.option') }}</strong>
                                <span>{{ t('ConfigView.emailAccounts.purposes.invoices.desc') }}</span>
                            </span>
                        </label>
                    </div>
                    <v-text-field
                        v-model="form.name"
                        :label="t('ConfigView.emailAccounts.name')"
                        :placeholder="t('ConfigView.emailAccounts.namePlaceholder')"
                        variant="outlined"
                        density="comfortable"
                        hide-details
                    />

                    <!-- Servereinstellungen: werden automatisch ermittelt, hier nur zum Nachsehen und Korrigieren -->
                    <div>
                        <button type="button" class="email-accounts__server-toggle" :aria-expanded="showServer" @click="showServer = !showServer">
                            <v-icon size="small">{{ showServer ? 'mdi-chevron-down' : 'mdi-chevron-right' }}</v-icon>
                            <span>{{ t('ConfigView.emailAccounts.server') }}</span>
                            <span v-if="!showServer" class="email-accounts__server-summary">{{ form.host ? serverText : t('ConfigView.emailAccounts.serverAuto') }}</span>
                        </button>
                        <div v-if="showServer" class="email-accounts__server">
                            <div class="email-accounts__pair">
                                <v-text-field
                                    v-model="form.host"
                                    :label="t('ConfigView.emailAccounts.host')"
                                    :error-messages="touched && errors.host ? [errors.host] : []"
                                    variant="outlined"
                                    density="comfortable"
                                />
                                <v-text-field v-model.number="form.port" :label="t('ConfigView.emailAccounts.port')" type="number" variant="outlined" density="comfortable" />
                            </div>
                            <v-select v-model="form.encryption" :items="encryptionItems" :label="t('ConfigView.emailAccounts.encryption')" variant="outlined" density="comfortable" hide-details />
                            <v-text-field v-model="form.username" :label="t('ConfigView.emailAccounts.username')" variant="outlined" density="comfortable" hide-details autocomplete="off" />
                            <v-text-field v-model="form.folder" :label="t('ConfigView.emailAccounts.folder')" placeholder="INBOX" variant="outlined" density="comfortable" hide-details />
                            <!-- Postausgang zum Senden aus dem E-Mail-Programm; darf leer bleiben (Hinweis am Feld) -->
                            <div class="email-accounts__pair">
                                <v-text-field
                                    v-model="form.smtp_host"
                                    :label="t('ConfigView.emailAccounts.smtpHost')"
                                    :hint="t('ConfigView.emailAccounts.smtpHostHint')"
                                    persistent-hint
                                    variant="outlined"
                                    density="comfortable"
                                />
                                <v-text-field v-model.number="form.smtp_port" :label="t('ConfigView.emailAccounts.port')" type="number" variant="outlined" density="comfortable" />
                            </div>
                            <v-select v-model="form.smtp_encryption" :items="encryptionItems" :label="t('ConfigView.emailAccounts.smtpEncryption')" variant="outlined" density="comfortable" hide-details />
                            <div>
                                <v-btn size="small" variant="text" prepend-icon="mdi-magnify-scan" :disabled="busy || !!errors.email" @click="detectAgain">
                                    {{ t('ConfigView.emailAccounts.detect') }}
                                </v-btn>
                            </div>
                        </div>
                    </div>

                    <v-alert v-if="notice" :type="notice.type" variant="tonal" density="compact">
                        {{ notice.text }}
                        <div v-if="notice.details" class="email-accounts__details">{{ notice.details }}</div>
                    </v-alert>
                    <div v-else-if="stage" class="email-accounts__stage">
                        <v-progress-circular indeterminate size="16" width="2" color="primary" />
                        {{ t(`ConfigView.emailAccounts.stage.${stage}`) }}
                    </div>
                </v-card-text>
                <v-card-actions>
                    <v-btn v-if="canSkipTest" :disabled="busy" @click="submit(true)">{{ t('ConfigView.emailAccounts.saveUnchecked') }}</v-btn>
                    <v-spacer />
                    <v-btn :disabled="busy" @click="dialogOpen = false">{{ t('cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="busy" @click="submit()">{{ t('ConfigView.emailAccounts.checkAndSave') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { useRouter } from 'vue-router'
import axios from 'axios'
import { useMagicBooking } from '@/features/accounting/composables/useMagicBooking.js'
import * as toasts from '@/core/utils/toasts.js'
import * as alerts from '@/core/utils/alerts.js'

const { t, locale } = useI18n()
const router = useRouter()
const magic = useMagicBooking()

const ICON_MAILBOX = 'mdi-email-open-outline'
const ICON_INVOICES = 'mdi-file-document-arrow-right-outline'
const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/

/** Dorthin führt „Einschalten": Schalter der täglichen Belegsuche unter Buchhaltung → Belege */
const scheduleTarget = { name: 'client-defaults', query: { tab: 'receipts', focus: 'belegsuche_enabled' } }

const accounts = ref([])
const settings = ref({})
const loading = ref(true)
const fetchingId = ref(null)

const dialogOpen = ref(false)
const form = ref(null)
const touched = ref(false)
const showPassword = ref(false)
const showServer = ref(false)
const busy = ref(false)
/** Was gerade läuft: detect (Server ermitteln) | test (Anmeldung prüfen) | save */
const stage = ref('')
const notice = ref(null)
const canSkipTest = ref(false)
/** Adresse, zu der die Servereinstellungen im Formular gehören */
const serverFor = ref('')

onMounted(async () => {
    await load()
    loading.value = false
})

async function load() {
    try {
        const payload = await magic.fetchSources({ mailboxes: true })
        accounts.value = payload.sources || []
        settings.value = payload.settings || {}
    } catch (e) {
        console.error('Weitere E-Mail-Adressen laden fehlgeschlagen:', e)
        toasts.error(t('ConfigView.emailAccounts.loadFailed'))
    }
}

// ── Anzeige ──────────────────────────────────────────────────────────

/**
 * Holt die Belegsuche hier Rechnungen ab? Steht als „invoices" in config.purposes
 * (backend: BQ_PURPOSES); Belegquellen aus der Zeit vor den Verwendungen kennen die
 * Liste nicht und sind Rechnungseingänge.
 */
function fetchesInvoices(account) {
    const stored = account.config?.purposes
    return !Array.isArray(stored) || stored.includes('invoices')
}

const hasInvoiceAccounts = computed(() => accounts.value.some(fetchesInvoices))

/** Adresse des Postfachs; ältere Belegquellen kennen nur den Benutzernamen */
function addressOf(account) {
    const config = account.config || {}
    return config.email || (String(config.username || '').includes('@') ? config.username : account.name)
}

function formatDateTime(value) {
    const date = new Date(String(value).replace(' ', 'T'))
    if (isNaN(date.getTime())) return String(value)
    return new Intl.DateTimeFormat(locale.value, { day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit' }).format(date)
}

function summaryOf(account) {
    const invoices = fetchesInvoices(account)
    const parts = [(invoices ? ['mailbox', 'invoices'] : ['mailbox']).map(key => t(`ConfigView.emailAccounts.purposes.${key}.title`)).join(' + ')]
    if (account.name && account.name !== addressOf(account)) parts.push(account.name)
    if (!account.active) parts.push(t('ConfigView.emailAccounts.paused'))
    else if (!invoices) return parts.join(' · ')
    else if (account.last_run_at) {
        parts.push(t('ConfigView.emailAccounts.lastRun', { when: formatDateTime(account.last_run_at) }))
        const count = Number(account.imported_total) || 0
        parts.push(t('ConfigView.emailAccounts.documents', { count }, count))
    } else parts.push(t('ConfigView.emailAccounts.never'))
    return parts.join(' · ')
}

// ── Dialog ───────────────────────────────────────────────────────────

const encryptionItems = computed(() => [
    { value: 'ssl', title: 'SSL/TLS' },
    { value: 'starttls', title: 'STARTTLS' },
    { value: 'none', title: t('ConfigView.emailAccounts.encryptionNone') },
])

const emailOf = f => f.email.trim().toLowerCase()

const serverText = computed(() => {
    const f = form.value
    const encryption = encryptionItems.value.find(item => item.value === f.encryption)?.title || f.encryption
    return `${f.host}:${f.port} (${encryption})`
})

const errors = computed(() => {
    const f = form.value
    const email = emailOf(f)
    return {
        email: !EMAIL_PATTERN.test(email)
            ? t('ConfigView.emailAccounts.emailInvalid')
            : accounts.value.some(a => a.id !== f.id && addressOf(a).toLowerCase() === email) ? t('ConfigView.emailAccounts.emailDuplicate') : '',
        secret: f.secret || f.has_secret ? '' : t('ConfigView.emailAccounts.passwordRequired'),
        // Ein leerer Server ist nur ein Fehler, wenn er von Hand gepflegt wird — sonst wird er ermittelt
        host: showServer.value && !f.host.trim() && serverFor.value === email ? t('ConfigView.emailAccounts.hostRequired') : '',
    }
})

function openDialog(account = null) {
    const config = account?.config || {}
    form.value = {
        id: account?.id || null,
        email: account ? addressOf(account) : '',
        secret: '',
        has_secret: !!account?.has_secret,
        invoices: account ? fetchesInvoices(account) : true,
        name: account && account.name !== addressOf(account) ? account.name : '',
        host: config.host || '',
        port: Number(config.port) || 993,
        encryption: config.encryption || 'ssl',
        username: config.username || '',
        folder: config.folder || 'INBOX',
        smtp_host: config.smtp_host || '',
        smtp_port: Number(config.smtp_port) || 465,
        smtp_encryption: config.smtp_encryption || 'ssl',
        active: account ? account.active : true,
    }
    serverFor.value = account && config.host ? emailOf(form.value) : ''
    touched.value = false
    showPassword.value = false
    showServer.value = false
    notice.value = null
    canSkipTest.value = false
    stage.value = ''
    dialogOpen.value = true
}

/**
 * Servereinstellungen zur Adresse ermitteln und ins Formular eintragen
 * @param {{imap?: boolean, smtp?: boolean}} want welche Teile gebraucht werden — nur die werden überschrieben
 * @returns {Promise<{imap: boolean, smtp: boolean}>} was gefunden wurde
 */
async function detect(want = { imap: true, smtp: true }) {
    const email = emailOf(form.value)
    const { data } = await axios.post('/api/email/', { action: 'emailAutoconfig', email })
    const { imap, smtp } = (data.success && data.payload) || {}
    if (want.imap && imap?.host) {
        Object.assign(form.value, {
            host: imap.host,
            port: Number(imap.port) || 993,
            encryption: imap.encryption || 'ssl',
            username: imap.username || email,
        })
    }
    if (want.smtp && smtp?.host) {
        Object.assign(form.value, {
            smtp_host: smtp.host,
            smtp_port: Number(smtp.port) || 465,
            smtp_encryption: smtp.encryption || 'ssl',
        })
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
        if (!found.imap || !found.smtp) notice.value = { type: 'warning', text: t('ConfigView.emailAccounts.serverNotFound') }
    } catch (e) {
        console.error('Servereinstellungen ermitteln fehlgeschlagen:', e)
        notice.value = { type: 'warning', text: t('ConfigView.emailAccounts.serverNotFound') }
    } finally {
        busy.value = false
        stage.value = ''
    }
}

/** Formular → Belegquelle, wie die Datenbank sie speichert */
function sourceOf(f) {
    const email = emailOf(f)
    return {
        id: f.id,
        type: 'imap',
        name: f.name.trim() || email,
        active: f.active,
        secret: f.secret,
        config: {
            use_company_mailbox: false,
            email,
            // Im E-Mail-Programm steht jede Adresse; der Rechnungseingang kommt dazu
            purposes: f.invoices ? ['invoices', 'mailbox'] : ['mailbox'],
            host: f.host.trim(),
            port: Number(f.port) || 993,
            encryption: f.encryption,
            username: f.username.trim() || email,
            folder: f.folder.trim() || 'INBOX',
            // Ein leerer Postausgang wird nicht gespeichert — der Server ermittelt ihn dann beim Senden
            smtp_host: f.smtp_host.trim(),
            smtp_port: Number(f.smtp_port) || 465,
            smtp_encryption: f.smtp_encryption,
        },
    }
}

/** Server ermitteln, Anmeldung prüfen, speichern — bleibt beim ersten Schritt stehen, der nicht klappt */
async function submit(skipTest = false) {
    touched.value = true
    if (busy.value || Object.values(errors.value).some(Boolean)) return
    busy.value = true
    notice.value = null
    try {
        // Neue oder geänderte Adresse: Server ermitteln — ausser er wird gerade von Hand gepflegt.
        // Adressen aus der Zeit vor dem E-Mail-Programm fehlt nur der Postausgang.
        const f = form.value
        const needImap = !f.host.trim() || (serverFor.value !== emailOf(f) && !showServer.value)
        const needSmtp = needImap || (!f.smtp_host.trim() && !showServer.value)
        if (needImap || needSmtp) {
            stage.value = 'detect'
            let found = { imap: false, smtp: false }
            try { found = await detect({ imap: needImap, smtp: needSmtp }) } catch (e) { console.error('Servereinstellungen ermitteln fehlgeschlagen:', e) }
            serverFor.value = emailOf(f)
            // Was nicht gefunden wurde, gehört womöglich noch zur vorigen Adresse — leeren und von Hand eintragen lassen
            if (needImap && !found.imap) f.host = ''
            if (needSmtp && !found.smtp) f.smtp_host = ''
            // Ohne Posteingang geht nichts; ein fehlender Postausgang hält das Speichern nicht auf
            if (needImap && !found.imap) {
                showServer.value = true
                notice.value = { type: 'warning', text: t('ConfigView.emailAccounts.serverNotFound') }
                return
            }
        }

        const source = sourceOf(f)
        if (!skipTest) {
            stage.value = 'test'
            const result = await magic.testSource(source)
            if (!result.ok) {
                showServer.value = true
                canSkipTest.value = true
                notice.value = { type: 'error', text: t('ConfigView.emailAccounts.testFailed'), details: result.message }
                return
            }
        }

        stage.value = 'save'
        await magic.saveSource(source)
        await load()
        dialogOpen.value = false
        toasts.success(t('ConfigView.emailAccounts.saved'))
    } catch (e) {
        console.error('E-Mail-Adresse speichern fehlgeschlagen:', e)
        notice.value = { type: 'error', text: t('ConfigView.emailAccounts.saveFailed'), details: e.message }
    } finally {
        busy.value = false
        stage.value = ''
    }
}

// ── Liste ────────────────────────────────────────────────────────────

async function toggle(account, active) {
    try {
        await magic.saveSource({ id: account.id, type: account.type, name: account.name, active: !!active, config: account.config, secret: '' })
    } catch (e) {
        console.error('E-Mail-Adresse umschalten fehlgeschlagen:', e)
        toasts.error(t('ConfigView.emailAccounts.saveFailed'))
    }
    await load()
}

async function fetchNow(account) {
    fetchingId.value = account.id
    try {
        const result = await magic.runSearch({ source_id: account.id })
        const count = Number(result.imported) || 0
        const source = (result.sources || []).find(s => Number(s.id) === Number(account.id))
        if (source?.status === 'error') toasts.error(source.message || t('ConfigView.emailAccounts.fetchFailed'))
        else if (count > 0) {
            toasts.clickable(
                t('ConfigView.emailAccounts.fetchDone', { count }, count),
                t('ConfigView.emailAccounts.openProposals'),
                () => router.push({ name: 'accounting-magic' })
            )
        } else toasts.info(t('ConfigView.emailAccounts.fetchNone'))
    } catch (e) {
        console.error('Postfach abrufen fehlgeschlagen:', e)
        toasts.error(t('ConfigView.emailAccounts.fetchFailed'))
    } finally {
        fetchingId.value = null
    }
    await load()
}

async function remove(account) {
    const answer = await alerts.question(
        t('ConfigView.emailAccounts.deleteConfirm', { name: addressOf(account) }),
        t('ConfigView.emailAccounts.deleteTitle'),
        t('delete'),
        t('cancel')
    )
    if (!answer.isConfirmed) return
    try {
        await magic.deleteSource(account.id)
        await load()
        toasts.success(t('ConfigView.emailAccounts.deleted'))
    } catch (e) {
        console.error('E-Mail-Adresse löschen fehlgeschlagen:', e)
        toasts.error(t('ConfigView.emailAccounts.deleteFailed'))
    }
}
</script>

<style scoped>
.email-accounts__notice {
    margin: var(--oserp-gap) var(--oserp-gap-lg);
}

/* ── Liste ── */
.email-accounts__row {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-lg);
    padding: var(--oserp-gap) var(--oserp-gap-lg);
    cursor: pointer;
}

.email-accounts__row + .email-accounts__row {
    border-top: 1px solid var(--oserp-border-soft);
}

.email-accounts__row:hover,
.email-accounts__row:focus-visible {
    background: var(--oserp-primary-faint);
}

.email-accounts__row--off .email-accounts__icon,
.email-accounts__row--off .email-accounts__text {
    opacity: 0.5;
}

.email-accounts__icon {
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

.email-accounts__text {
    flex: 1 1 auto;
    min-width: 0;
}

.email-accounts__address {
    font-weight: 500;
    overflow-wrap: anywhere;
}

.email-accounts__summary {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.email-accounts__chips,
.email-accounts__actions {
    display: flex;
    flex: 0 0 auto;
    align-items: center;
    gap: var(--oserp-gap-xs);
}

.email-accounts__foot {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap) var(--oserp-gap-lg);
    border-top: 1px solid var(--oserp-border-soft);
}

.email-accounts__schedule {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.email-accounts__empty {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap-xl);
    color: var(--oserp-text-muted);
}

.email-accounts__empty p {
    margin: 0;
}

/* ── Dialog ── */
.email-accounts__form {
    /* Platz für die Beschriftung im Rahmen des ersten Felds */
    padding-top: var(--oserp-gap) !important;
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-lg);
}

.email-accounts__purposes {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-sm);
}

.email-accounts__hint {
    display: flex;
    align-items: flex-start;
    gap: var(--oserp-gap-sm);
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.email-accounts__hint > .v-icon {
    margin-top: 0.125rem;
}

.email-accounts__purpose {
    display: flex;
    align-items: flex-start;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap-sm) var(--oserp-gap);
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius);
    cursor: pointer;
}

.email-accounts__purpose--on {
    border-color: var(--oserp-primary);
    background: var(--oserp-primary-faint);
}

.email-accounts__purpose > .v-icon {
    margin-top: var(--oserp-gap-xs);
    color: var(--oserp-primary-strong);
}

.email-accounts__purpose-text {
    display: flex;
    flex-direction: column;
    min-width: 0;
}

.email-accounts__purpose-text span {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.email-accounts__server-toggle {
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

.email-accounts__server-summary {
    margin-left: var(--oserp-gap-sm);
    font-weight: 400;
    overflow-wrap: anywhere;
}

.email-accounts__server {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap);
    margin-top: var(--oserp-gap-sm);
}

.email-accounts__pair {
    display: grid;
    grid-template-columns: 2fr 1fr;
    gap: var(--oserp-gap);
}

.email-accounts__details {
    margin-top: var(--oserp-gap-xs);
    font-size: 0.8125rem;
    overflow-wrap: anywhere;
}

.email-accounts__stage {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
    font-size: 0.875rem;
    color: var(--oserp-text-muted);
}

@media (max-width: 600px) {
    .email-accounts__row {
        flex-wrap: wrap;
    }

    .email-accounts__actions {
        margin-left: auto;
    }
}
</style>
