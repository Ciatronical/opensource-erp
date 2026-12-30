<!-- src/core/views/email/components/email-compose.dialog.vue -->
<!--
    E-Mail verfassen: neu, antworten, allen antworten, weiterleiten.

    - Kopf wie in einem Mailprogramm: Von, An (Cc/Bcc bei Bedarf), Betreff —
      Empfänger als Chips mit Vorschlägen aus Kunden, Lieferanten, Ansprechpersonen.
    - Text mit Formatierung (fett, Listen, Links); die Signatur des Mitarbeiters
      steht schon drin, bei Antworten über dem Zitat.
    - „Mit KI formulieren“: Stichworte genügen, die KI schreibt den Text —
      bei einer Antwort mit Blick auf die Nachricht des Absenders.
    - Dateien anhängen, auf den Dialog ziehen oder aus der Zwischenablage einfügen.
    - Eine neue Nachricht wird laufend im Browser zwischengespeichert.
    - Vor dem Senden: Hinweis bei fehlendem Betreff oder vergessenem Anhang.
    - Strg+Enter sendet.
-->
<template>
    <v-dialog
        :model-value="modelValue"
        :fullscreen="full || mobile"
        max-width="1040"
        persistent
        scrollable
        @update:model-value="$emit('update:modelValue', $event)"
        @keydown.ctrl.enter.prevent="send()"
        @keydown.meta.enter.prevent="send()"
    >
        <v-card
            class="compose"
            :class="{ 'compose--drop': dragOver }"
            @dragover.prevent="onDragOver"
            @dragleave.prevent="dragOver = false"
            @drop.prevent="onDrop"
            @paste="onPaste"
        >
            <!-- Kopfzeile -->
            <div class="compose__head">
                <v-icon size="small">{{ modeIcon }}</v-icon>
                <span class="compose__title">{{ draft.subject || t('EmailView.compose.title.' + (draft.origin_mode || 'new')) }}</span>
                <span v-if="savedAt && isNew" class="compose__saved">
                    <v-icon size="x-small">mdi-content-save-check-outline</v-icon>
                    {{ restored ? t('EmailView.compose.draftRestored') : t('EmailView.compose.draftSaved') }}
                </span>
                <v-spacer />
                <v-btn
                    v-if="!mobile"
                    :icon="full ? 'mdi-arrow-collapse' : 'mdi-arrow-expand'"
                    size="x-small"
                    variant="text"
                    :title="full ? t('EmailView.compose.exitFullscreen') : t('EmailView.compose.fullscreen')"
                    @click="full = !full"
                />
                <v-btn icon="mdi-close" size="x-small" variant="text" :title="t('EmailView.close')" @click="close" />
            </div>

            <v-card-text class="compose__body">
                <!-- Adressfelder: Beschriftung links, Feld ohne Rahmen -->
                <div class="compose__fields">
                    <div v-if="fromAccount.address" class="compose__field">
                        <label>{{ t('EmailView.from') }}</label>
                        <div class="compose__from">
                            <strong v-if="context.from_name">{{ context.from_name }}</strong>
                            <!-- Mehrere Postfächer: Absender wählbar, vorbelegt mit dem gerade geöffneten -->
                            <v-menu v-if="sendAccounts.length > 1">
                                <template #activator="{ props: menu }">
                                    <button type="button" class="compose__from-pick" v-bind="menu">
                                        <span>{{ fromAccount.address }}</span>
                                        <v-icon size="small">mdi-menu-down</v-icon>
                                    </button>
                                </template>
                                <v-list density="compact">
                                    <v-list-item
                                        v-for="account in sendAccounts"
                                        :key="account.id"
                                        :active="account.id === fromAccount.id"
                                        :title="account.address"
                                        :subtitle="account.kind === 'own' ? t('EmailView.accounts.own') : (account.name !== account.address ? account.name : '')"
                                        @click="from = account.id"
                                    />
                                </v-list>
                            </v-menu>
                            <span v-else>{{ fromAccount.address }}</span>
                        </div>
                    </div>

                    <div v-for="field in visibleFields" :key="field" class="compose__field">
                        <label :for="'compose-' + field">{{ t('EmailView.' + field) }}</label>
                        <v-combobox
                            :id="'compose-' + field"
                            :ref="el => { if (field === 'to') toField = el }"
                            v-model="draft[field]"
                            :items="suggestions"
                            item-title="title"
                            :loading="searching && activeField === field"
                            :placeholder="draft[field].length ? '' : t('EmailView.compose.recipientPlaceholder')"
                            variant="plain"
                            density="compact"
                            hide-details
                            multiple
                            chips
                            closable-chips
                            hide-no-data
                            no-filter
                            return-object
                            :delimiters="[',', ';']"
                            @focus="activeField = field"
                            @update:model-value="refocus(field)"
                            @update:search="onSearch"
                        >
                            <template #chip="{ props: chipProps, item }">
                                <v-chip
                                    v-bind="chipProps"
                                    size="small"
                                    :color="recipientOf(entryOf(item)) ? 'primary' : 'error'"
                                    variant="tonal"
                                    :prepend-icon="chipIcon(entryOf(item))"
                                    :title="recipientOf(entryOf(item))?.email || t('EmailView.compose.invalidAddress', { address: entryTitle(item) })"
                                >
                                    {{ recipientOf(entryOf(item))?.name || entryTitle(item) }}
                                </v-chip>
                            </template>
                            <template #item="{ props: itemProps, item }">
                                <v-list-item
                                    v-bind="itemProps"
                                    :title="entryOf(item).name"
                                    :subtitle="entryOf(item).email"
                                    :prepend-icon="entryOf(item).type === 'vendor' ? 'mdi-truck-outline' : 'mdi-account-outline'"
                                >
                                    <template #append>
                                        <span class="compose__number">{{ entryOf(item).number }}</span>
                                    </template>
                                </v-list-item>
                            </template>
                        </v-combobox>
                        <div v-if="field === 'to'" class="compose__toggles">
                            <button v-if="!show.cc" type="button" @click="show.cc = true">{{ t('EmailView.cc') }}</button>
                            <button v-if="!show.bcc" type="button" @click="show.bcc = true">{{ t('EmailView.bcc') }}</button>
                        </div>
                    </div>

                    <div class="compose__field">
                        <label for="compose-subject">{{ t('EmailView.subject') }}</label>
                        <input id="compose-subject" v-model="draft.subject" type="text" class="compose__subject" autocomplete="off">
                    </div>
                </div>

                <!-- Mit KI formulieren -->
                <div v-if="showAi" class="compose__ai">
                    <v-icon size="small" color="primary">mdi-creation-outline</v-icon>
                    <v-text-field
                        ref="aiField"
                        v-model="aiText"
                        :placeholder="t(hasOwnText ? 'EmailView.compose.ai.placeholderRevise' : 'EmailView.compose.ai.placeholder')"
                        variant="plain"
                        density="compact"
                        hide-details
                        single-line
                        :disabled="aiBusy"
                        @keydown.enter.exact.prevent.stop="runAi"
                    />
                    <v-btn color="primary" variant="tonal" size="small" :loading="aiBusy" :disabled="!aiText.trim() && !hasOwnText" @click="runAi">
                        {{ t(hasOwnText && !aiText.trim() ? 'EmailView.compose.ai.improve' : 'EmailView.compose.ai.run') }}
                    </v-btn>
                    <v-btn v-if="aiUndo !== null" variant="text" size="small" @click="undoAi">{{ t('EmailView.undo') }}</v-btn>
                    <v-btn icon="mdi-close" size="x-small" variant="text" :title="t('EmailView.close')" @click="showAi = false" />
                </div>

                <!-- Nur Text: schlichtes Schreibfeld, die Nachricht geht ohne Formatierung hinaus -->
                <textarea
                    v-if="plain"
                    ref="plainField"
                    v-model="plainText"
                    class="compose__plain"
                    :placeholder="t('EmailView.compose.bodyPlaceholder')"
                    :aria-label="t('EmailView.body')"
                    :style="{ minHeight: (full || mobile ? 420 : 320) + 'px' }"
                />
                <HtmlEditorComponent
                    v-else
                    ref="editor"
                    v-model="draft.body"
                    class="compose__editor"
                    toolbar="full"
                    :placeholder="t('EmailView.compose.bodyPlaceholder')"
                    :min-height="full || mobile ? 360 : 280"
                    :max-height="0"
                />

                <!-- Anhänge -->
                <div v-if="draft.attachments.length" class="compose__attachments">
                    <div v-for="(att, i) in draft.attachments" :key="i" class="compose__file">
                        <v-icon size="small">{{ fileIcon(att) }}</v-icon>
                        <div class="compose__file-text">
                            <div class="compose__file-name">{{ att.filename }}</div>
                            <div class="compose__muted">{{ formatSize(att.size) }}</div>
                        </div>
                        <v-btn icon="mdi-close" size="x-small" variant="text" :title="t('EmailView.compose.removeAttachment')" @click="draft.attachments.splice(i, 1)" />
                    </div>
                </div>

                <v-alert v-if="confirm" type="warning" variant="tonal" density="compact">
                    {{ confirm }}
                    <template #append>
                        <v-btn size="small" variant="text" @click="send(true)">{{ t('EmailView.compose.sendAnyway') }}</v-btn>
                    </template>
                </v-alert>
                <v-alert v-if="error" type="error" variant="tonal" density="compact" closable @click:close="error = ''">{{ error }}</v-alert>

                <div v-if="dragOver" class="compose__drophint">
                    <v-icon size="48">mdi-paperclip</v-icon>
                    {{ t('EmailView.compose.dropHere') }}
                </div>
            </v-card-text>

            <!-- Fußzeile: Senden vorn, Werkzeuge daneben -->
            <div class="compose__actions">
                <!-- Steht eine Sendezeit im Feld daneben, wird geplant statt gesendet -->
                <v-btn color="primary" variant="flat" size="large" :prepend-icon="sendAt ? 'mdi-send-clock-outline' : 'mdi-send'" class="compose__send" :loading="sending" :disabled="!canSend" @click="send()">
                    {{ sendAt ? t('Scheduled.sendLater') : t('EmailView.send') }}
                </v-btn>
                <send-time-field v-model="sendAt" :disabled="sending" />
                <v-btn icon="mdi-paperclip" variant="text" :title="t('EmailView.compose.attach')" @click="fileInput.click()" />
                <input ref="fileInput" type="file" multiple hidden @change="onFiles($event.target.files); $event.target.value = ''">
                <v-btn
                    v-if="context.ai_available"
                    variant="text"
                    color="primary"
                    prepend-icon="mdi-creation-outline"
                    @click="openAi"
                >
                    {{ t('EmailView.compose.ai.button') }}
                </v-btn>
                <v-btn variant="text" prepend-icon="mdi-draw-pen" @click="signatureDialog = true">
                    {{ t('EmailView.compose.signature') }}
                </v-btn>
                <!-- Formatiert oder nur Text; die Wahl gilt auch für die nächste E-Mail -->
                <v-btn-toggle :model-value="plain" mandatory density="compact" variant="outlined" color="primary" divided class="compose__mode" @update:model-value="setPlain">
                    <v-btn :value="false" size="small" prepend-icon="mdi-format-color-text" :title="t('EmailView.compose.modeHtmlHint')">{{ t('EmailView.compose.modeHtml') }}</v-btn>
                    <v-btn :value="true" size="small" prepend-icon="mdi-text-long" :title="t('EmailView.compose.modePlainHint')">{{ t('EmailView.compose.modePlain') }}</v-btn>
                </v-btn-toggle>
                <span v-if="totalSize" class="compose__muted">
                    {{ t('EmailView.compose.attachmentTotal', { count: draft.attachments.length, size: formatSize(totalSize) }) }}
                </span>
                <v-spacer />
                <span class="compose__muted compose__hint">{{ t('EmailView.compose.sendHint') }}</span>
                <v-btn icon="mdi-delete-outline" variant="text" :title="t('EmailView.compose.discard')" @click="discard" />
            </div>
        </v-card>

        <!-- Signatur bearbeiten -->
        <v-dialog v-model="signatureDialog" max-width="720" scrollable>
            <v-card>
                <div class="compose__head">
                    <v-icon size="small">mdi-draw-pen</v-icon>
                    <span class="compose__title">{{ t('EmailView.compose.signatureTitle') }}</span>
                    <v-spacer />
                    <v-btn icon="mdi-close" size="x-small" variant="text" :title="t('EmailView.close')" @click="signatureDialog = false" />
                </div>
                <v-card-text class="compose__body">
                    <EmailSignatureEditor v-if="signatureDialog" @saved="onSignatureSaved" />
                </v-card-text>
            </v-card>
        </v-dialog>
    </v-dialog>
</template>

<script setup>
import { ref, reactive, computed, watch, nextTick } from 'vue'
import axios from 'axios'
import { useI18n } from 'vue-i18n'
import { useDisplay } from 'vuetify'
import * as toast from '@/core/utils/toasts.js'
import HtmlEditorComponent from '@/core/components/html.editor.component.vue'
import EmailSignatureEditor from '@/core/components/email-signature.editor.vue'
import SendTimeField from '@/core/components/scheduled/send-time.field.vue'
import { scheduleMessage, nightDefaultSendAt } from '@/core/composables/useScheduled.js'

const DRAFT_KEY = 'oserp-email-draft'
const PLAIN_KEY = 'oserp-email-plain'
const QUOTE_STYLE = 'margin:0 0 0 8px;padding-left:10px;border-left:3px solid #cbd5e1;color:#475569'

const props = defineProps({
    modelValue: { type: Boolean, default: false },
    /**
     * Vorbelegung: {to[], cc[], subject, quote_html, quote_text, attachments[],
     * in_reply_to, references, origin_uid, origin_folder, origin_mode}
     * quote_html steht unter der Signatur (Zitat bzw. weitergeleitete Nachricht),
     * quote_text ist dieselbe Nachricht als Text — Grundlage für den KI-Entwurf.
     */
    initial: { type: Object, default: () => ({}) },
    /** Postfach, aus dem der Dialog geöffnet wurde (0 = das eigene) — Vorgabe für den Absender */
    accountId: { type: Number, default: 0 },
})
const emit = defineEmits(['update:modelValue', 'sent'])
const { t } = useI18n()
const { smAndDown: mobile } = useDisplay()

const emptyDraft = () => ({
    to: [], cc: [], bcc: [], subject: '', body: '', attachments: [],
    in_reply_to: '', references: '', origin_uid: 0, origin_folder: '', origin_mode: '', quote_text: '',
})
const draft = reactive(emptyDraft())
const context = reactive({ loaded: false, from_address: '', from_name: '', signature: '', ai_available: false, accounts: [] })
// Absender: Postfach, über das gesendet wird (0 = das eigene)
const from = ref(0)
const sendAccounts = computed(() => (context.accounts || []).filter(account => account.address))
const fromAccount = computed(() => sendAccounts.value.find(account => account.id === from.value)
    || { id: 0, name: '', address: context.from_address })
const show = reactive({ cc: false, bcc: false })
const full = ref(false)
const sending = ref(false)
const error = ref('')
const confirm = ref('')
const restored = ref(false)
const savedAt = ref(0)
const dragOver = ref(false)
const fileInput = ref(null)
const editor = ref(null)
let toField = null

// Nur-Text-Modus: Geschrieben wird in plainText; draft.body läuft als HTML mit,
// damit Entwurf, KI, Signatur und die Prüfungen vor dem Senden unverändert arbeiten
const plain = ref(false)
const plainText = ref('')
const plainField = ref(null)
let plainHtml = null   // zuletzt aus plainText erzeugtes HTML — unterscheidet eigene von fremden Änderungen an draft.body

const suggestions = ref([])
const searching = ref(false)
const activeField = ref('to')
let searchTimer = null

const showAi = ref(false)
const aiText = ref('')
const aiBusy = ref(false)
const aiUndo = ref(null)
const aiField = ref(null)

const signatureDialog = ref(false)

const modeIcon = computed(() => ({ reply: 'mdi-reply', replyAll: 'mdi-reply-all', forward: 'mdi-share' }[draft.origin_mode] || 'mdi-email-edit-outline'))
const visibleFields = computed(() => ['to', ...(show.cc ? ['cc'] : []), ...(show.bcc ? ['bcc'] : [])])
const totalSize = computed(() => draft.attachments.reduce((sum, a) => sum + (a.size || 0), 0))
// Nur eine neue Nachricht wird zwischengespeichert — Antworten hängen an ihrer Ursprungsnachricht
const isNew = computed(() => !draft.origin_mode)
const ownText = computed(() => htmlToText(splitBody(draft.body).own))
const hasOwnText = computed(() => ownText.value.trim().length > 0)
// Sendezeit (Später senden): leer = sofort
const sendAt = ref('')

const canSend = computed(() => draft.to.length > 0 && (draft.subject.trim() !== '' || ownText.value.trim() !== '' || draft.attachments.length > 0))

// ---------- Text, Signatur, Zitat ----------
const escapeHtml = (text) => String(text).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')

function htmlToText(html) {
    const doc = new DOMParser().parseFromString(String(html || '').replace(/<(br|\/p|\/div|\/li)\b[^>]*>/gi, '$&\n'), 'text/html')
    return (doc.body?.textContent || '').replace(/\n{3,}/g, '\n\n').trim()
}

// Der Editor behält unbekannte Attribute nicht — die Signatur wird deshalb am
// Trenner „--“ erkannt (üblicher Signaturtrenner, den auch Mailprogramme kennen)
const SIGNATURE_MARK = /<p>--\s*<\/p>/
const QUOTE_MARK = /<p>[^<]*<\/p>\s*<blockquote|<blockquote|<p>-{4,}/
const signatureBlock = (signature) => htmlToText(signature) ? `<p>--</p>${signature}` : ''

/** HTML → Text für den Nur-Text-Modus: Absätze durch Leerzeile getrennt, Zitate mit „> “ */
function htmlToPlain(html) {
    const doc = new DOMParser().parseFromString(String(html || ''), 'text/html')
    doc.querySelectorAll('blockquote').forEach(quote => {
        const block = doc.createElement('div')
        block.textContent = htmlToPlain(quote.innerHTML).trim().split('\n').map(line => (line ? '> ' + line : '>')).join('\n') + '\n'
        quote.replaceWith(block)
    })
    doc.querySelectorAll('li').forEach(li => li.prepend('• '))
    const marked = doc.body.innerHTML
        .replace(/<br\b[^>]*>/gi, '\n')
        .replace(/<\/(p|h[1-6]|ul|ol|table)>/gi, '$&\n\n')
        .replace(/<\/(div|li|tr)>/gi, '$&\n')
    const text = new DOMParser().parseFromString(`<pre>${marked}</pre>`, 'text/html').body.textContent || ''
    return text.replace(/\n{3,}/g, '\n\n').replace(/\s+$/, '')
}

/** Text → HTML: Leerzeile trennt Absätze, „>“-Zeilen werden zum Zitat, „--“ bleibt der Signaturtrenner */
function plainToHtml(text) {
    const paragraph = (lines) => `<p>${lines.map(escapeHtml).join('<br>')}</p>`
    let html = ''
    let quote = ''
    for (const block of String(text || '').replace(/\r/g, '').split(/\n[ \t]*\n/)) {
        const lines = block.split('\n')
        if (lines.every(line => line.startsWith('>')) && block.trim() !== '') {
            quote += paragraph(lines.map(line => line.replace(/^> ?/, '')))
            continue
        }
        if (quote) { html += `<blockquote>${quote}</blockquote>`; quote = '' }
        html += block.trim() === '' ? '<p></p>' : paragraph(lines)
    }
    return html + (quote ? `<blockquote>${quote}</blockquote>` : '')
}

/** Text zerlegen in eigenen Teil, Signatur und Zitat (bzw. weitergeleitete Nachricht) */
function splitBody(html) {
    const body = String(html || '')
    const sigAt = body.search(SIGNATURE_MARK)
    const rest = sigAt >= 0 ? body.slice(sigAt) : body
    const quoteRel = rest.search(QUOTE_MARK)
    const quoteAt = quoteRel >= 0 ? (sigAt >= 0 ? sigAt : 0) + quoteRel : -1
    const ownEnd = sigAt >= 0 ? sigAt : (quoteAt >= 0 ? quoteAt : body.length)
    return {
        own: body.slice(0, ownEnd),
        signature: sigAt >= 0 ? body.slice(sigAt, quoteAt >= 0 ? quoteAt : body.length) : '',
        quote: quoteAt >= 0 ? body.slice(quoteAt) : '',
    }
}

function initialBody() {
    const quote = props.initial?.quote_html || ''
    return `<p></p>${signatureBlock(context.signature)}${quote}`
}

// ---------- Formatiert / nur Text ----------
function setPlain(value) {
    if (value === plain.value) return
    if (value) {
        plainHtml = null
        plainText.value = htmlToPlain(draft.body)
    }
    plain.value = value
    try { localStorage.setItem(PLAIN_KEY, value ? '1' : '0') } catch { /* ohne Merken */ }
    nextTick(() => { growPlain(); focusEditor() })
}

watch(plainText, (text) => {
    if (!plain.value) return
    plainHtml = plainToHtml(text)
    draft.body = plainHtml
    nextTick(growPlain)
})

// KI, Signatur und „Rückgängig“ schreiben nach draft.body — im Nur-Text-Modus nachziehen
watch(() => draft.body, (body) => {
    if (plain.value && body !== plainHtml) {
        plainHtml = body
        plainText.value = htmlToPlain(body)
    }
})

/** Das Schreibfeld wächst mit dem Text; geblättert wird im Dialog, nicht im Feld */
function growPlain() {
    const el = plainField.value
    if (!el) return
    el.style.height = 'auto'
    el.style.height = el.scrollHeight + 2 + 'px'
}

async function loadContext() {
    if (context.loaded) return
    try {
        const resp = await axios.post('/api/email/', { action: 'getComposeContext' })
        if (resp.data.success) Object.assign(context, resp.data.payload, { loaded: true })
    } catch { /* ohne Absenderzeile und Signatur weiterarbeiten */ }
}

watch(() => props.modelValue, async (open) => {
    if (!open) return
    error.value = ''
    confirm.value = ''
    // Sendezeit: tagsüber leer (sofort), nachts der nächste Morgen
    sendAt.value = nightDefaultSendAt()
    restored.value = false
    savedAt.value = 0
    showAi.value = false
    aiText.value = ''
    aiUndo.value = null
    await loadContext()
    from.value = sendAccounts.value.some(account => account.id === props.accountId) ? props.accountId : 0

    const initial = JSON.parse(JSON.stringify(props.initial || {}))
    Object.assign(draft, emptyDraft(), {
        ...initial,
        to: initial.to || [], cc: initial.cc || [], bcc: initial.bcc || [],
        attachments: initial.attachments || [],
        body: initialBody(),
    })
    delete draft.quote_html
    const prefilled = draft.to.length || draft.subject
    if (isNew.value && !prefilled) restoreDraft()
    show.cc = draft.cc.length > 0
    show.bcc = draft.bcc.length > 0

    // Zuletzt gewählter Modus; im Nur-Text-Modus den Text aus dem Entwurf bilden
    try { plain.value = localStorage.getItem(PLAIN_KEY) === '1' } catch { plain.value = false }
    plainHtml = null
    plainText.value = plain.value ? htmlToPlain(draft.body) : ''
    nextTick(growPlain)

    // Antwort: gleich losschreiben; neue Nachricht: zuerst der Empfänger
    nextTick(() => setTimeout(() => {
        if (draft.to.length) focusEditor()
        else toField?.focus()
    }, 120))
})

// Nach der Auswahl eines Vorschlags bleibt der Fokus sonst in der Liste —
// der nächste Empfänger soll sich gleich weitertippen lassen
function refocus(field) {
    suggestions.value = []
    nextTick(() => document.getElementById('compose-' + field)?.focus())
}

function focusEditor() {
    if (plain.value) {
        plainField.value?.focus()
        plainField.value?.setSelectionRange(0, 0)
        plainField.value?.closest('.v-card-text')?.scrollTo({ top: 0 })
        return
    }
    const el = editor.value?.$el?.querySelector('.ProseMirror')
    if (!el) return
    el.focus()
    // Schreibmarke in den ersten (leeren) Absatz — über Signatur und Zitat
    setTimeout(() => {
        const range = document.createRange()
        range.setStart(el.firstElementChild || el, 0)
        range.collapse(true)
        const selection = window.getSelection()
        selection.removeAllRanges()
        selection.addRange(range)
    }, 30)
    el.closest('.v-card-text')?.scrollTo({ top: 0 })
}

// ---------- Zwischenspeicher ----------
watch(draft, () => {
    confirm.value = ''
    if (!props.modelValue || !isNew.value) return
    if (!draft.to.length && !draft.subject && !hasOwnText.value) return
    try {
        // Ohne Anhänge: zu groß für den Zwischenspeicher des Browsers
        localStorage.setItem(DRAFT_KEY, JSON.stringify({ ...draft, attachments: [] }))
        savedAt.value = Date.now()
    } catch { /* Speicher voll oder gesperrt — dann eben ohne Zwischenspeicher */ }
}, { deep: true })

function restoreDraft() {
    try {
        const saved = JSON.parse(localStorage.getItem(DRAFT_KEY) || 'null')
        if (saved && (saved.to?.length || saved.subject || htmlToText(splitBody(saved.body).own))) {
            Object.assign(draft, emptyDraft(), saved, { attachments: [] })
            restored.value = true
            nextTick(() => { savedAt.value = Date.now() })
        }
    } catch { /* unlesbarer Entwurf — verwerfen */ }
}

function clearSaved() {
    try { localStorage.removeItem(DRAFT_KEY) } catch { /* nichts zu tun */ }
    savedAt.value = 0
}

function discard() {
    if (isNew.value) clearSaved()
    close()
}

function close() {
    emit('update:modelValue', false)
}

// ---------- Empfänger ----------
function onSearch(value) {
    clearTimeout(searchTimer)
    if (!value || value.length < 2) {
        suggestions.value = []
        return
    }
    searching.value = true
    searchTimer = setTimeout(async () => {
        try {
            const resp = await axios.post('/api/email/', { action: 'searchCvEmails', query: value })
            const rows = resp.data.success ? (resp.data.payload || []) : []
            suggestions.value = rows.flatMap(row => row.emails.map(email => ({
                title: `${row.name} <${email}>`, name: row.name, email, type: row.type, number: row.number,
            })))
        } catch {
            suggestions.value = []
        } finally {
            searching.value = false
        }
    }, 250)
}

// Slot-Eintrag der Auswahlliste → unser Eintrag (Vorschlag als Objekt oder getippter Text);
// je nach Vuetify-Version steckt er in .raw oder wird direkt übergeben
const entryOf = (item) => (item && typeof item === 'object' && 'raw' in item ? item.raw : item) ?? ''
const entryTitle = (item) => { const e = entryOf(item); return typeof e === 'object' ? (e.title || e.email || '') : String(e) }

/** Vorschlag (Objekt) oder getippter Text → {email, name}; null bei ungültiger Adresse */
function recipientOf(entry) {
    if (entry && typeof entry === 'object') entry = entry.email ? `${entry.name || ''} <${entry.email}>` : entry.title
    const value = String(entry || '').trim()
    const m = value.match(/^(.*)<\s*([^<>\s]+)\s*>$/)
    const email = (m ? m[2] : value).trim()
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return null
    return { email, name: m ? m[1].trim().replace(/^"|"$/g, '') : '' }
}

function chipIcon(entry) {
    if (!recipientOf(entry)) return 'mdi-alert-circle-outline'
    if (entry?.type === 'vendor') return 'mdi-truck-outline'
    if (entry?.type === 'customer') return 'mdi-account-outline'
    return undefined
}

function recipients(list) {
    const parsed = list.map(recipientOf)
    const invalid = list.filter((_, i) => !parsed[i]).map(e => (typeof e === 'object' ? e.title : e))
    if (invalid.length) throw new Error(t('EmailView.compose.invalidAddress', { address: invalid.join(', ') }))
    return parsed
}

// ---------- Anhänge ----------
function onFiles(files) {
    for (const file of Array.from(files || [])) {
        const reader = new FileReader()
        reader.onload = () => {
            draft.attachments.push({
                filename: file.name || 'datei',
                content_type: file.type || 'application/octet-stream',
                size: file.size,
                content_base64: String(reader.result).split(',')[1] || '',
            })
        }
        reader.readAsDataURL(file)
    }
}

function onDragOver(event) {
    if (Array.from(event.dataTransfer?.types || []).includes('Files')) dragOver.value = true
}

function onDrop(event) {
    dragOver.value = false
    onFiles(event.dataTransfer?.files)
}

function onPaste(event) {
    // Dateien aus der Zwischenablage (Bildschirmfoto, kopierte Datei) werden Anhänge
    const files = Array.from(event.clipboardData?.files || [])
    if (!files.length) return
    event.preventDefault()
    onFiles(files)
}

function fileIcon(att) {
    const type = att.content_type || ''
    if (type.includes('pdf')) return 'mdi-file-pdf-box'
    if (type.startsWith('image/')) return 'mdi-file-image-outline'
    if (/zip|compressed/.test(type)) return 'mdi-folder-zip-outline'
    if (/sheet|excel|csv/.test(type)) return 'mdi-file-table-outline'
    return 'mdi-file-outline'
}

function formatSize(bytes) {
    if (!bytes) return ''
    if (bytes < 1024) return bytes + ' B'
    if (bytes < 1048576) return Math.round(bytes / 1024) + ' KB'
    return (bytes / 1048576).toFixed(1) + ' MB'
}

// ---------- KI ----------
function openAi() {
    showAi.value = true
    nextTick(() => aiField.value?.focus())
}

/** Eigenen Teil des Textes ersetzen; Signatur und Zitat bleiben stehen */
function replaceOwn(html) {
    const parts = splitBody(draft.body)
    draft.body = html + parts.signature + parts.quote
}

async function runAi() {
    if (aiBusy.value || (!aiText.value.trim() && !hasOwnText.value)) return
    aiBusy.value = true
    error.value = ''
    try {
        const first = draft.to[0]
        const resp = await axios.post('/api/email/', {
            action: 'draftEmailAi',
            instruction: aiText.value,
            draft: ownText.value,
            original: draft.quote_text || '',
            recipient: recipientOf(first)?.name || '',
        })
        if (!resp.data.success) {
            error.value = resp.data.text || t('EmailView.compose.ai.failed')
            return
        }
        aiUndo.value = draft.body
        replaceOwn(resp.data.payload.html)
        aiText.value = ''
    } catch (err) {
        error.value = err.message || String(err)
    } finally {
        aiBusy.value = false
    }
}

function undoAi() {
    if (aiUndo.value === null) return
    draft.body = aiUndo.value
    aiUndo.value = null
}

// ---------- Signatur ----------
/** Signatur geändert: in der offenen Nachricht austauschen bzw. einfügen */
function onSignatureSaved(signature) {
    const parts = splitBody(draft.body)
    draft.body = (parts.own || '<p></p>') + signatureBlock(signature.html) + parts.quote
    context.signature = signature.html
}

// ---------- Senden ----------
/**
 * Nachricht senden — sofort oder, wenn im Feld „Sendezeit" etwas steht, zum
 * gewählten Zeitpunkt (Später senden)
 *
 * @param {boolean} force Rückfrage wurde mit „Trotzdem senden" beantwortet
 */
async function send(force = false) {
    if (sending.value || !canSend.value) return
    error.value = ''
    let to, cc, bcc
    try {
        to = recipients(draft.to)
        cc = recipients(draft.cc)
        bcc = recipients(draft.bcc)
    } catch (err) {
        error.value = err.message
        return
    }
    if (!force) {
        // Die zwei häufigsten Versehen abfangen
        if (!draft.subject.trim()) {
            confirm.value = t('EmailView.compose.missingSubject')
            return
        }
        if (!draft.attachments.length && /\b(anhang|anbei|angehängt|beigefügt|attached|attachment)\b/i.test(ownText.value)) {
            confirm.value = t('EmailView.compose.missingAttachment')
            return
        }
    }
    confirm.value = ''
    sending.value = true
    try {
        // Zitate mit Inline-Stil: Mailprogramme der Empfänger kennen unser Stylesheet nicht
        const html = draft.body.replace(/<blockquote>/g, `<blockquote style="${QUOTE_STYLE}">`)
        // „Beantwortet“/„Weitergeleitet“ lässt sich nur im Postfach der Ursprungsnachricht setzen
        const origin = fromAccount.value.id === props.accountId
        const message = {
            account_id: fromAccount.value.id,
            to, cc, bcc,
            from_name: context.from_name || '',
            signature_included: true,   // steht schon im Text — auch wenn der Benutzer sie dort gelöscht hat
            subject: draft.subject,
            // Nur Text: ohne HTML-Teil — die Nachricht kommt als reine Textmail an
            body_html: plain.value ? '' : `<div style="font-family:Arial,Helvetica,sans-serif;font-size:14px;line-height:1.5">${html}</div>`,
            body_text: plain.value ? plainText.value.trim() : htmlToText(draft.body),
            attachments: draft.attachments.map(({ filename, content_type, content_base64 }) => ({ filename, content_type, content_base64 })),
            in_reply_to: draft.in_reply_to,
            references: draft.references,
            origin_uid: origin ? draft.origin_uid : 0,
            origin_folder: draft.origin_folder,
            origin_mode: draft.origin_mode === 'forward' ? 'forward' : (draft.origin_mode ? 'reply' : ''),
        }
        if (sendAt.value) {
            // Geplant statt gesendet: Die Ursprungsnachricht gilt erst mit dem Versand als beantwortet
            const planned = await scheduleMessage('email', sendAt.value, message)
            if (!planned.ok) {
                error.value = planned.error
                return
            }
            if (isNew.value) clearSaved()
            close()
            return
        }
        const resp = await axios.post('/api/email/', { action: 'sendEmail', ...message })
        if (!resp.data.success) {
            error.value = resp.data.text || t('EmailView.compose.sendFailed')
            return
        }
        if (isNew.value) clearSaved()
        toast.success(t('EmailView.compose.sent'))
        emit('sent', { ...draft, origin_uid: origin ? draft.origin_uid : 0 })
        close()
    } catch (err) {
        error.value = err.message || String(err)
    } finally {
        sending.value = false
    }
}

defineExpose({ escapeHtml })
</script>

<style scoped>
.compose {
    position: relative;
    border-radius: 14px !important;
    overflow: hidden;
}

.compose--drop {
    outline: 2px dashed var(--oserp-primary);
    outline-offset: -4px;
}

/* Kopf in der Akzentfarbe: Der Dialog wirkt wie ein eigenes Fenster, nicht wie eine graue Maske */
.compose__head {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
    min-height: 52px;
    padding: var(--oserp-gap-sm) var(--oserp-gap) var(--oserp-gap-sm) var(--oserp-gap-lg);
    background: linear-gradient(135deg, var(--oserp-primary), var(--oserp-primary-strong));
    color: var(--oserp-on-primary);
}

.compose__head .compose__saved {
    color: inherit;
    opacity: 0.85;
}

.compose__title {
    font-size: 1.0625rem;
    font-weight: 600;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
}

.compose__saved,
.compose__muted,
.compose__number {
    font-size: 0.75rem;
    color: var(--oserp-text-muted);
    white-space: nowrap;
}

.compose__saved {
    display: inline-flex;
    align-items: center;
    gap: var(--oserp-gap-xs);
}

.compose__body {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap-xs) var(--oserp-gap-lg) var(--oserp-gap) !important;
    background: rgb(var(--v-theme-surface));
    color: rgb(var(--v-theme-on-surface));
}

/* Adressfelder: Zeilen mit Trennlinie statt umrandeter Kästen */
.compose__field {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap);
    min-height: 52px;
    border-bottom: 1px solid var(--oserp-border-soft);
}

.compose__field > label {
    flex: 0 0 72px;
    font-size: 0.875rem;
    font-weight: 600;
    color: var(--oserp-primary);
}

.compose__field:focus-within {
    border-bottom-color: var(--oserp-primary);
}

.compose__field :deep(.v-field__input) {
    padding-top: var(--oserp-gap-xs);
    padding-bottom: var(--oserp-gap-xs);
    min-height: 40px;
    align-items: center;
}

.compose__from {
    display: flex;
    flex-wrap: wrap;
    gap: var(--oserp-gap-sm);
    font-size: 0.9375rem;
}

.compose__from span {
    opacity: 0.75;
}

.compose__from-pick {
    display: inline-flex;
    align-items: center;
    padding: 0;
    border: 0;
    background: none;
    font: inherit;
    color: inherit;
    cursor: pointer;
}

.compose__toggles {
    display: flex;
    gap: var(--oserp-gap-sm);
}

.compose__toggles button {
    border: 0;
    background: none;
    color: var(--oserp-text-muted);
    font: inherit;
    font-size: 0.8125rem;
    cursor: pointer;
}

.compose__toggles button:hover {
    color: var(--oserp-primary);
    text-decoration: underline;
}

.compose__subject {
    flex: 1;
    min-width: 0;
    border: 0;
    outline: 0;
    background: transparent;
    color: inherit;
    font: inherit;
    font-size: 1.0625rem;
    font-weight: 600;
}

.compose__ai {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap-xs) var(--oserp-gap-sm) var(--oserp-gap-xs) var(--oserp-gap);
    border: 1px solid var(--oserp-primary);
    border-radius: var(--oserp-radius);
    background: var(--oserp-primary-faint);
}

.compose__ai :deep(.v-field__input) {
    padding-top: 0;
    padding-bottom: 0;
}

/* Editor ohne Kasten: Der Text steht frei auf der Fläche wie auf einem Blatt, die
   Werkzeugleiste ist ein eigener, gut greifbarer Balken darüber */
.compose .compose__editor {
    border: 0;
    border-radius: 0;
    box-shadow: none;
    background: transparent;
}

.compose .compose__editor :deep(.html-editor__toolbar) {
    gap: 4px;
    padding: 6px 10px;
    border: 1px solid var(--oserp-primary-soft);
    border-radius: 12px;
    background: var(--oserp-primary-faint);
}

/* Knöpfe der Werkzeugleiste: groß genug, um sie sicher zu treffen */
.compose .compose__editor :deep(.html-editor__toolbar .v-btn-group) {
    height: 40px;
    gap: 2px;
    overflow: visible;
}

.compose .compose__editor :deep(.html-editor__toolbar .v-btn) {
    min-width: 40px;
    height: 40px;
    padding: 0 8px;
    border-radius: 8px !important;
    font-size: 0.9375rem;
}

.compose .compose__editor :deep(.html-editor__toolbar .v-btn .v-icon) {
    font-size: 22px;
}

.compose .compose__editor :deep(.html-editor__toolbar .v-btn:hover) {
    background: var(--oserp-primary-soft);
}

.compose .compose__editor :deep(.html-editor__toolbar .html-editor__block-btn) {
    min-width: 150px;
}

.compose .compose__editor :deep(.html-editor__toolbar .v-divider) {
    align-self: center;
    height: 24px;
}

.compose .compose__editor :deep(.html-editor__content) {
    padding: 20px 4px 8px;
    font-size: 1rem;
    line-height: 1.65;
    letter-spacing: normal;
    color: rgb(var(--v-theme-on-surface));
}

/* Nur-Text-Modus: dasselbe Blatt, ohne Werkzeugleiste */
.compose__plain {
    flex: 0 0 auto;
    width: 100%;
    padding: 12px 4px 8px;
    border: 0;
    outline: 0;
    resize: none;
    overflow: hidden;
    background: transparent;
    color: rgb(var(--v-theme-on-surface));
    font: inherit;
    font-size: 1rem;
    line-height: 1.65;
    letter-spacing: normal;
}

.compose__plain::placeholder {
    color: var(--oserp-text-muted);
}

.compose__mode {
    height: 34px;
    margin-left: var(--oserp-gap-sm);
}

.compose__send {
    min-width: 132px;
    font-weight: 600;
}

/* Zitat: Strich in der Akzentfarbe, Text in normaler Schrift — grau wirkte die ganze Antwort blass.
   Der Selektor muss die Vorgabe des Editors (.tiptap blockquote, 70 % Deckkraft) übertreffen. */
.compose .compose__editor :deep(.tiptap blockquote) {
    margin: 0 0 0 var(--oserp-gap-sm);
    padding-left: var(--oserp-gap);
    border-left: 3px solid var(--oserp-primary);
    color: inherit;
}

.compose__attachments {
    display: flex;
    flex-wrap: wrap;
    gap: var(--oserp-gap-sm);
}

.compose__file {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
    max-width: 280px;
    padding: var(--oserp-gap-xs) var(--oserp-gap-xs) var(--oserp-gap-xs) var(--oserp-gap-sm);
    border: 1px solid var(--oserp-border-soft);
    border-radius: var(--oserp-radius-sm);
    background: var(--oserp-surface-soft);
}

.compose__file-text {
    min-width: 0;
}

.compose__file-name {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    font-size: 0.8125rem;
    font-weight: 500;
}

.compose__drophint {
    position: absolute;
    inset: 0;
    z-index: 2;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: var(--oserp-gap-sm);
    background: var(--oserp-primary-soft);
    color: var(--oserp-primary);
    font-weight: 600;
    pointer-events: none;
}

.compose__actions {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-xs);
    flex-wrap: wrap;
    padding: var(--oserp-gap) var(--oserp-gap) var(--oserp-gap) var(--oserp-gap-lg);
    border-top: 1px solid var(--oserp-primary-soft);
    background: var(--oserp-primary-faint);
}

.compose__hint {
    margin-right: var(--oserp-gap-sm);
}

@media (max-width: 600px) {
    .compose__hint {
        display: none;
    }

    .compose__field > label {
        flex-basis: 48px;
    }
}
</style>
