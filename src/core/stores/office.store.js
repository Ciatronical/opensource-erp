// src/core/stores/office.store.js
//
// Office-Dokumente im Browser bearbeiten (Collabora Online, wie in OpenCloud).
// Hält, ob ein Editor erreichbar ist und welche Dateitypen er kann — die Liste
// kommt vom Editor selbst (backend/api/customer_vendor/office.php → officeInfo),
// nicht aus dem Code. Geöffnet wird je Datei über einen Zugriffsschlüssel,
// den der Server ausstellt; Ablauf: backend/api/lib/office.php.

import { defineStore } from 'pinia'
import { ref, computed } from 'vue'
import axios from 'axios'
import { ApiError } from '@/core/utils/error.js'
import { oserpStore } from '@/core/stores/oserp.store.js'

const API_URL = '/api/customer_vendor/'

/** Fehlerantwort des Servers: text = Fehlercode, payload = Meldung für den Benutzer */
function apiError(data) {
    const message = typeof data.payload === 'string' ? data.payload : (data.text || '')
    return new ApiError('ApiError', data.text, message)
}

// So lange gilt ein geladener Stand, bevor beim nächsten Öffnen neu gefragt wird
const MAX_AGE_MS = 5 * 60 * 1000

export const officeStore = defineStore('officeStore', () => {
    const oserp = oserpStore()

    /** { enabled, extensions: { docx: 'writer', … }, new_types: [{ ext, app }] } */
    const info = ref({ enabled: false, extensions: {}, new_types: [] })
    let loadedAt = 0
    let loadedFor = null
    let pending = null
    let pendingFor = null

    const enabled = computed(() => !!info.value.enabled)
    const new_types = computed(() => info.value.new_types || [])
    /** Eingebaute Editoren (file-editor.vue) auch dann zuerst, wenn Collabora läuft */
    const builtin_first = computed(() => !!info.value.builtin_first)

    /**
     * Stand laden. Ohne force nur, wenn noch keiner da ist, er zu alt ist
     * oder die Firma gewechselt hat.
     */
    async function load(force = false) {
        const who = oserp.session.client || ''
        if (!force && loadedAt && loadedFor === who && Date.now() - loadedAt < MAX_AGE_MS) return info.value
        // Eine laufende Anfrage nur mitbenutzen, wenn sie für dieselbe Firma gestellt wurde
        if (pending && pendingFor === who) return pending
        const stillCurrent = () => who === (oserp.session.client || '')
        const request = axios.post(API_URL, { action: 'officeInfo' })
            .then((response) => {
                if (!response.data.success) throw new ApiError('ApiError', response.data.text, 'officeInfo')
                // Firma inzwischen gewechselt: diese Antwort gehört zur alten
                if (!stillCurrent()) return info.value
                info.value = response.data.payload
                loadedAt = Date.now()
                loadedFor = who
                return info.value
            })
            .catch(() => {
                // Ohne Editor bleibt der Dateimanager wie er ist — kein Fehler für den Benutzer.
                // Ein einzelner Fehlversuch (Netz, Zeitüberschreitung) schaltet einen bereits
                // geladenen Stand derselben Firma aber nicht ab: sonst verschwände ein gerade
                // geöffneter Editor.
                if (stillCurrent() && (!loadedAt || loadedFor !== who)) {
                    info.value = { enabled: false, extensions: {}, new_types: [] }
                }
                return info.value
            })
            .finally(() => { if (pending === request) pending = null })
        pending = request
        pendingFor = who
        return request
    }

    /**
     * Wird diese Datei im Office-Editor bearbeitet?
     *
     * Ja, wenn der Editor die Endung bearbeiten kann — außer bei reinen Text-
     * und Bilddateien: die öffnet der Dateimanager selbst (Texteditor, Vorschau).
     *
     * @param {Object} entry Eintrag des Dateimanagers (type, extension, mime_type)
     */
    function handles(entry) {
        if (!enabled.value || entry?.type !== 'file') return false
        const ext = String(entry.extension || '').toLowerCase()
        if (!info.value.extensions?.[ext]) return false
        const mime = String(entry.mime_type || '')
        return !mime.startsWith('text/') && !mime.startsWith('image/')
    }

    /**
     * Datei zum Bearbeiten öffnen.
     *
     * @param {Object} target { cv_id, src } oder { c_id }
     * @param {string} path   Pfad im Dateimanager
     * @returns {Promise<Object>} { url, access_token, access_token_ttl, name, can_write, editor_origin }
     */
    async function open(target, path, lang) {
        const response = await axios.post(API_URL, { action: 'officeOpen', ...target, path, lang })
        if (!response.data.success) throw apiError(response.data)
        return response.data.payload
    }

    /**
     * Neues leeres Dokument anlegen und zum Bearbeiten öffnen.
     *
     * @param {Object} target { cv_id, src } oder { c_id }
     * @param {string} path   Zielordner im Dateimanager
     * @param {string} name   Dateiname ohne Endung
     * @param {string} ext    Dateiendung aus new_types
     */
    async function create(target, path, name, ext, lang) {
        const response = await axios.post(API_URL, { action: 'officeCreate', ...target, path, name, ext, lang })
        if (!response.data.success) throw apiError(response.data)
        return response.data.payload
    }

    return { info, enabled, new_types, builtin_first, load, handles, open, create }
})
