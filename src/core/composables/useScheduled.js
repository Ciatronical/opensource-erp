// src/core/composables/useScheduled.js
//
// Später senden: gemeinsamer Zustand der geplanten Nachrichten des angemeldeten
// Mitarbeiters. Geplant wird über scheduleMessage() aus den Sendedialogen; die
// Liste (scheduled.dialog.vue) hängt einmal in der Navigationsleiste. Der
// Hintergrunddienst meldet jeden Versand über den Ereignisstrom — daraus
// entstehen die Einblendungen „gesendet" bzw. „nicht gesendet".

import { ref, computed } from 'vue'
import axios from 'axios'
import { onServerEvent } from '@/core/composables/sseClient.js'
import * as toast from '@/core/utils/toasts.js'
import i18n from '@/i18n'
import { oserpStore } from '@/core/stores/oserp.store.js'
import { isOn } from '@/core/views/config/configSections.js'

const t = (key, values) => i18n.global.t(key, values)

/** Liste „Geplante Nachrichten" offen? */
export const listOpen = ref(false)
/** Wartende Nachrichten in Kurzform: { id, channel, recipient, send_at } */
export const pending = ref([])
/** Gescheiterte Nachrichten in Kurzform: { id, channel, recipient, subject, error, send_at } */
export const failed = ref([])
/** Zählt bei jeder Änderung hoch — die offene Liste lädt dann neu */
export const changes = ref(0)

export const pendingCount = computed(() => pending.value.length)
export const failedCount = computed(() => failed.value.length)

let unsubscribe = null
// Die Navigationsleiste wird mit jeder Seite neu eingehängt: Was schon gemeldet
// wurde, bleibt deshalb hier stehen und nicht am Lebenszyklus der Leiste
let loaded = false
const announcedFailed = new Set()

/**
 * Zeitpunkt lesbar: „heute 18:00", „morgen 08:00", sonst „Mo., 04.01. 08:00"
 *
 * @param {string|Date} value
 * @returns {string}
 */
export function formatWhen(value) {
    const date = value instanceof Date ? value : new Date(value)
    if (Number.isNaN(date.getTime())) return ''
    const locale = i18n.global.locale.value || 'de'
    const time = date.toLocaleTimeString(locale, { hour: '2-digit', minute: '2-digit' })
    const day = d => new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime()
    const diff = Math.round((day(date) - day(new Date())) / 86400000)
    if (diff === 0) return t('Scheduled.today') + ' ' + time
    if (diff === 1) return t('Scheduled.tomorrow') + ' ' + time
    const sameYear = date.getFullYear() === new Date().getFullYear()
    return date.toLocaleDateString(locale, { weekday: 'short', day: '2-digit', month: '2-digit', ...(sameYear ? {} : { year: 'numeric' }) }) + ' ' + time
}

// Nachtruhe: In dieser Zeit soll von selbst nichts beim Kunden ankommen.
// Einstellbar in der Firmenkonfiguration (Kommunikation → Sendezeiten,
// Schlüssel send_night_* in defaults_oserp); ohne Eintrag gelten diese Werte.
const NIGHT_FROM = '20:00'
const NIGHT_UNTIL = '08:00'

/**
 * Uhrzeit „HH:MM" in Minuten seit Mitternacht
 *
 * @param {*} value    gespeicherter Wert, darf fehlen oder unlesbar sein
 * @param {string} fallback Uhrzeit, die dann gilt
 * @returns {number}
 */
function minutesOf(value, fallback) {
    const match = /^(\d{1,2}):(\d{2})/.exec(String(value ?? '')) || /^(\d{1,2}):(\d{2})/.exec(fallback)
    const minutes = Number(match[1]) * 60 + Number(match[2])
    return minutes < 1440 ? minutes : minutesOf(null, fallback)
}

/**
 * Nachtruhe der Firma
 *
 * @returns {{enabled: boolean, from: number, until: number}} Zeiten in Minuten seit Mitternacht
 */
export function nightRest() {
    const config = oserpStore().session?.company_config?.defaults_oserp || {}
    const hold = config.send_night_hold
    return {
        enabled: hold === undefined || hold === null || hold === '' || isOn(hold),
        from: minutesOf(config.send_night_from, NIGHT_FROM),
        until: minutesOf(config.send_night_until, NIGHT_UNTIL),
    }
}

/**
 * Vorbelegung des Felds „Sendezeit": während der Nachtruhe deren Ende (ohne
 * Einstellung 20 bis 8 Uhr → 8 Uhr), sonst leer (= sofort senden). Wer nachts
 * arbeitet, schickt so nicht versehentlich mitten in der Nacht etwas hinaus;
 * das Feld lässt sich leeren.
 *
 * @param {Date} [now] Zeitpunkt, für den gefragt wird
 * @returns {string} ISO-Zeit oder ''
 */
export function nightDefaultSendAt(now = new Date()) {
    const { enabled, from, until } = nightRest()
    if (!enabled || from === until) return ''
    const minute = now.getHours() * 60 + now.getMinutes()
    // Über Mitternacht (20 bis 8 Uhr) oder innerhalb eines Tages (0 bis 6 Uhr)
    const night = from > until ? (minute >= from || minute < until) : (minute >= from && minute < until)
    if (!night) return ''
    const morning = new Date(now)
    if (minute >= until) morning.setDate(morning.getDate() + 1)
    morning.setHours(Math.floor(until / 60), until % 60, 0, 0)
    return morning.toISOString()
}

/**
 * Kurzstand laden und melden, was sich seit dem letzten Stand getan hat
 *
 * @param {Object} [event] Ereignis des Hintergrunddienstes { id, status }
 */
export async function loadNotices(event = null) {
    try {
        const resp = await axios.post('/api/scheduled/', { action: 'getScheduledNotices' })
        if (!resp.data.success) return
        const before = pending.value.find(m => m.id === event?.id)
        pending.value = resp.data.payload?.pending || []
        failed.value = resp.data.payload?.failed || []
        changes.value++

        const fresh = failed.value.filter(m => !announcedFailed.has(m.id))
        fresh.forEach(m => announcedFailed.add(m.id))
        if (!loaded) {
            // Nach dem Anmelden: was in der Zwischenzeit scheiterte, darf nicht untergehen
            loaded = true
            if (fresh.length) {
                toast.clickable(t('Scheduled.failedTitle'), t('Scheduled.failedSummary', { count: fresh.length }, fresh.length), openScheduledList, { timer: 12000, icon: 'error' })
            }
            return
        }
        if (event?.status === 'sent' && before) {
            toast.success(t('Scheduled.sentNotice', { recipient: before.recipient || '' }))
        }
        for (const m of fresh) {
            toast.clickable(t('Scheduled.failedTitle'), t('Scheduled.failedNotice', { recipient: m.recipient || '', error: m.error || '' }), openScheduledList, { timer: 15000, icon: 'error' })
        }
    } catch { /* Modul noch nicht eingerichtet (Schema-Update steht aus) */ }
}

/**
 * Nachricht planen statt sofort senden
 *
 * @param {string} channel email | whatsapp
 * @param {string} sendAt  Sendezeitpunkt (ISO 8601)
 * @param {Object} payload Aufrufdaten der Sendefunktion des Kanals (ohne action)
 * @returns {Promise<{ok: boolean, error?: string}>}
 */
export async function scheduleMessage(channel, sendAt, payload) {
    try {
        const resp = await axios.post('/api/scheduled/', { action: 'scheduleMessage', channel, send_at: sendAt, payload })
        if (!resp.data.success) {
            const code = resp.data.text || ''
            const error = i18n.global.te('Scheduled.errors.' + code) ? t('Scheduled.errors.' + code) : (resp.data.payload || code || t('Scheduled.planFailed'))
            return { ok: false, error: typeof error === 'string' ? error : t('Scheduled.planFailed') }
        }
        const message = resp.data.payload || {}
        toast.clickable(t('Scheduled.plannedTitle'), t('Scheduled.plannedNotice', { when: formatWhen(message.send_at || sendAt), recipient: message.recipient || '' }), openScheduledList, { timer: 7000, icon: 'success' })
        // WhatsApp: Ist das kostenlose Fenster dann zu, geht die Nachricht als Vorlage oder SMS
        if (channel === 'whatsapp' && message.whatsapp_window === false) {
            toast.warning(t('Scheduled.windowClosed'), { timer: 12000 })
        }
        loadNotices()
        return { ok: true }
    } catch (err) {
        return { ok: false, error: err?.message || t('Scheduled.planFailed') }
    }
}

export function openScheduledList() {
    listOpen.value = true
}

/** Beim Einhängen der Navigationsleiste: Stand laden, Ereignisse abonnieren */
export function startScheduled() {
    if (unsubscribe) return
    loadNotices()
    unsubscribe = onServerEvent('message', (event) => {
        try {
            const data = JSON.parse(event.data)
            if (data.table === 'scheduled_messages') loadNotices(data)
        } catch { /* kein JSON */ }
    })
}

export function stopScheduled() {
    if (unsubscribe) unsubscribe()
    unsubscribe = null
}
