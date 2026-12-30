<!-- src/core/components/scheduled/scheduled.dialog.vue -->
<!--
    Geplante Nachrichten des angemeldeten Mitarbeiters (Später senden): was
    noch wartet, was gescheitert ist und was in den letzten 30 Tagen hinausging
    oder storniert wurde. Je Nachricht: Zeit ändern, jetzt senden, stornieren;
    bei WhatsApp, SMS und Telegram auch den Text ändern. Hängt einmal in der Navigationsleiste,
    geöffnet über useScheduled.openScheduledList().
-->
<template>
    <v-dialog v-model="listOpen" max-width="780" scrollable>
        <v-card class="scheduled">
            <v-card-title class="scheduled__head">
                <v-icon>mdi-send-clock-outline</v-icon>
                <span>{{ t('Scheduled.title') }}</span>
                <v-spacer />
                <v-btn icon="mdi-close" size="x-small" variant="text" :title="t('Scheduled.close')" @click="listOpen = false" />
            </v-card-title>

            <div class="scheduled__tabs">
                <v-btn-toggle v-model="tab" mandatory color="primary" variant="outlined" divided>
                    <v-btn value="open" size="large">
                        {{ t('Scheduled.tabOpen') }}
                        <span v-if="openItems.length" class="scheduled__count">{{ openItems.length }}</span>
                    </v-btn>
                    <v-btn value="done" size="large">{{ t('Scheduled.tabDone') }}</v-btn>
                </v-btn-toggle>
                <v-spacer />
                <v-btn icon="mdi-refresh" variant="text" :loading="loading" :title="t('Scheduled.refresh')" @click="load" />
            </div>

            <v-card-text class="scheduled__body">
                <v-alert v-if="error" type="error" variant="tonal" density="compact" closable class="mb-3" @click:close="error = ''">{{ error }}</v-alert>

                <div v-if="!shown.length && !loading" class="scheduled__empty">
                    <v-icon size="56">mdi-send-clock-outline</v-icon>
                    <div class="scheduled__empty-title">{{ tab === 'open' ? t('Scheduled.emptyOpen') : t('Scheduled.emptyDone') }}</div>
                    <div v-if="tab === 'open'">{{ t('Scheduled.emptyHint') }}</div>
                </div>

                <article v-for="m in shown" :key="m.id" class="scheduled__item" :class="'scheduled__item--' + m.status">
                    <div class="scheduled__row">
                        <v-icon class="scheduled__channel" :class="'scheduled__channel--' + channelOf(m)">{{ CHANNEL_ICONS[channelOf(m)] }}</v-icon>
                        <div class="scheduled__main">
                            <div class="scheduled__recipient">{{ m.recipient }}</div>
                            <div v-if="m.channel === 'email'" class="scheduled__subject">{{ m.subject || t('Scheduled.noSubject') }}</div>
                        </div>
                        <div class="scheduled__when">
                            <div class="scheduled__when-time">{{ formatWhen(m.status === 'sent' ? m.sent_at : m.send_at) }}</div>
                            <div class="scheduled__status" :class="'scheduled__status--' + m.status">{{ t('Scheduled.status.' + m.status) }}</div>
                        </div>
                    </div>

                    <!-- Messenger: Text ändern, solange die Nachricht wartet -->
                    <div v-if="editId === m.id" class="scheduled__edit">
                        <v-textarea v-model="editText" rows="3" auto-grow variant="outlined" hide-details autofocus />
                        <div class="scheduled__actions">
                            <v-btn color="primary" variant="flat" prepend-icon="mdi-check" :disabled="!editText.trim()" :loading="busy === m.id" @click="change(m, 'text', { message: editText })">{{ t('Scheduled.saveText') }}</v-btn>
                            <v-btn variant="text" @click="editId = 0">{{ t('Scheduled.cancelEdit') }}</v-btn>
                        </div>
                    </div>
                    <div v-else-if="m.preview" class="scheduled__preview">{{ m.preview }}</div>

                    <div v-if="m.attachments.length" class="scheduled__files">
                        <v-icon size="18">mdi-paperclip</v-icon>
                        {{ m.attachments.join(', ') }}
                    </div>

                    <div v-if="m.status === 'failed'" class="scheduled__error">
                        <v-icon size="20">mdi-alert-circle-outline</v-icon>
                        <span>{{ m.error || t('Scheduled.unknownError') }}</span>
                    </div>
                    <div v-else-if="m.status === 'pending' && m.whatsapp_window === false" class="scheduled__hint">
                        <v-icon size="20">mdi-information-outline</v-icon>
                        <span>{{ t('Scheduled.windowClosedShort') }}</span>
                    </div>

                    <div v-if="(m.status === 'pending' || m.status === 'failed') && editId !== m.id" class="scheduled__actions">
                        <send-later-button
                            :label="m.status === 'failed' ? t('Scheduled.planAgain') : t('Scheduled.changeTime')"
                            location="bottom start"
                            :loading="busy === m.id"
                            @schedule="change(m, 'time', { send_at: $event })"
                        />
                        <v-btn variant="tonal" color="primary" prepend-icon="mdi-send" :disabled="busy === m.id" @click="change(m, 'now')">{{ t('Scheduled.sendNow') }}</v-btn>
                        <v-btn v-if="!['email', 'whatsapp_document'].includes(m.channel) && m.status === 'pending'" variant="text" color="primary" prepend-icon="mdi-pencil-outline" @click="startEdit(m)">{{ t('Scheduled.editText') }}</v-btn>
                        <v-spacer />
                        <!-- Stornieren mit zweitem Klick: Die Nachricht ist danach weg -->
                        <v-btn
                            :variant="confirmId === m.id ? 'flat' : 'text'"
                            color="error"
                            prepend-icon="mdi-delete-outline"
                            :disabled="busy === m.id"
                            @click="cancel(m)"
                        >
                            {{ confirmId === m.id ? t('Scheduled.cancelConfirm') : (m.status === 'failed' ? t('Scheduled.discard') : t('Scheduled.cancel')) }}
                        </v-btn>
                    </div>
                </article>
            </v-card-text>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { ref, computed, watch } from 'vue'
import axios from 'axios'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import { listOpen, changes, loadNotices, formatWhen } from '@/core/composables/useScheduled.js'
import SendLaterButton from '@/core/components/scheduled/send-later.button.vue'

const { t, te } = useI18n()

// Kanalfamilie eines Eintrags (whatsapp_file → whatsapp, sms_document → sms) und ihr Symbol
const CHANNEL_ICONS = { email: 'mdi-email-outline', whatsapp: 'mdi-whatsapp', sms: 'mdi-message-text-outline', telegram: 'mdi-send-circle-outline' }
const channelOf = m => String(m.channel || '').split('_')[0]

const items = ref([])
const loading = ref(false)
const error = ref('')
const tab = ref('open')
const busy = ref(0)
const confirmId = ref(0)
const editId = ref(0)
const editText = ref('')
let confirmTimer = null

const openItems = computed(() => items.value.filter(m => ['pending', 'sending', 'failed'].includes(m.status)))
const shown = computed(() => (tab.value === 'open' ? openItems.value : items.value.filter(m => ['sent', 'cancelled'].includes(m.status))))

async function load() {
    loading.value = true
    try {
        const resp = await axios.post('/api/scheduled/', { action: 'getScheduledMessages' })
        if (resp.data.success) items.value = resp.data.payload?.results || []
        else error.value = resp.data.text || t('Scheduled.loadFailed')
    } catch (err) {
        error.value = err?.message || t('Scheduled.loadFailed')
    } finally {
        loading.value = false
    }
}

/**
 * Nachricht ändern: time (neuer Zeitpunkt), now (sofort), cancel, text
 */
async function change(m, mode, extra = {}) {
    busy.value = m.id
    error.value = ''
    try {
        const resp = await axios.post('/api/scheduled/', { action: 'updateScheduledMessage', id: m.id, mode, ...extra })
        if (!resp.data.success) {
            const code = resp.data.text || ''
            error.value = te('Scheduled.errors.' + code) ? t('Scheduled.errors.' + code) : (resp.data.payload || code)
            return
        }
        if (mode === 'time') toast.success(t('Scheduled.timeChanged', { when: formatWhen(extra.send_at) }))
        else if (mode === 'now') toast.success(t('Scheduled.sendingNow'))
        else if (mode === 'cancel') toast.success(t('Scheduled.cancelled'))
        editId.value = 0
        confirmId.value = 0
        await Promise.all([load(), loadNotices()])
    } catch (err) {
        error.value = err?.message || String(err)
    } finally {
        busy.value = 0
    }
}

function cancel(m) {
    if (confirmId.value !== m.id) {
        confirmId.value = m.id
        clearTimeout(confirmTimer)
        confirmTimer = setTimeout(() => { confirmId.value = 0 }, 4000)
        return
    }
    clearTimeout(confirmTimer)
    change(m, 'cancel')
}

function startEdit(m) {
    editId.value = m.id
    editText.value = m.preview || ''
}

watch(listOpen, (open) => {
    if (!open) return
    tab.value = 'open'
    editId.value = 0
    confirmId.value = 0
    error.value = ''
    load()
})
// Der Hintergrunddienst hat gesendet oder ein anderes Fenster hat geändert
watch(changes, () => { if (listOpen.value && !busy.value) load() })
</script>

<style scoped>
.scheduled {
    border-radius: 14px !important;
    overflow: hidden;
}

/* Kopf in der Akzentfarbe wie der Verfassen-Dialog */
.scheduled__head {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
    min-height: 52px;
    padding: var(--oserp-gap-sm) var(--oserp-gap) var(--oserp-gap-sm) var(--oserp-gap-lg);
    background: linear-gradient(135deg, var(--oserp-primary), var(--oserp-primary-strong));
    color: var(--oserp-on-primary);
    font-weight: 600;
}

.scheduled__tabs {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap) var(--oserp-gap-lg);
    background: var(--oserp-primary-faint);
    border-bottom: 1px solid var(--oserp-border-soft);
}

.scheduled__count {
    margin-left: var(--oserp-gap-sm);
    min-width: 24px;
    padding: 0 var(--oserp-gap-sm);
    border-radius: 12px;
    background: var(--oserp-primary);
    color: var(--oserp-on-primary);
    font-size: 0.8rem;
    line-height: 24px;
}

.scheduled__body {
    min-height: 240px;
    padding: var(--oserp-gap-lg) !important;
}

.scheduled__empty {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap-xl) var(--oserp-gap-lg);
    text-align: center;
}

.scheduled__empty .v-icon {
    color: var(--oserp-primary);
}

.scheduled__empty-title {
    font-size: 1.1rem;
    font-weight: 600;
}

.scheduled__item {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap) var(--oserp-gap-lg);
    border: 1px solid var(--oserp-border);
    border-left: 4px solid var(--oserp-primary);
    border-radius: var(--oserp-radius);
    background: var(--oserp-surface);
}

.scheduled__item + .scheduled__item {
    margin-top: var(--oserp-gap);
}

.scheduled__item--failed {
    border-left-color: rgb(var(--v-theme-error));
}

.scheduled__item--sent {
    border-left-color: rgb(var(--v-theme-success));
}

.scheduled__item--cancelled {
    border-left-color: var(--oserp-border);
}

.scheduled__row {
    display: flex;
    align-items: flex-start;
    gap: var(--oserp-gap);
}

.scheduled__channel {
    margin-top: 2px;
    color: var(--oserp-primary);
}

.scheduled__channel--whatsapp {
    color: #25a244;
}

.scheduled__channel--telegram {
    color: #229ed9;
}

.scheduled__main {
    flex: 1;
    min-width: 0;
}

.scheduled__recipient {
    font-weight: 600;
    overflow-wrap: anywhere;
}

.scheduled__subject {
    overflow-wrap: anywhere;
}

.scheduled__when {
    text-align: right;
    white-space: nowrap;
}

.scheduled__when-time {
    font-size: 1.05rem;
    font-weight: 600;
    color: var(--oserp-primary);
}

.scheduled__status {
    font-size: 0.85rem;
    font-weight: 500;
}

.scheduled__status--failed {
    color: rgb(var(--v-theme-error));
}

.scheduled__status--sent {
    color: rgb(var(--v-theme-success));
}

.scheduled__preview {
    display: -webkit-box;
    overflow: hidden;
    white-space: pre-line;
    -webkit-box-orient: vertical;
    -webkit-line-clamp: 3;
    line-clamp: 3;
}

.scheduled__files,
.scheduled__error,
.scheduled__hint {
    display: flex;
    align-items: flex-start;
    gap: var(--oserp-gap-sm);
    overflow-wrap: anywhere;
}

.scheduled__error {
    color: rgb(var(--v-theme-error));
    font-weight: 500;
}

.scheduled__hint {
    color: rgb(var(--v-theme-warning));
}

.scheduled__actions {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-sm);
}

.scheduled__edit {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-sm);
}
</style>
