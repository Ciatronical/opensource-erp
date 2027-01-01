// src/features/ledwall/stores/ledwall.store.js

import { defineStore } from 'pinia'
import { ref, reactive } from 'vue'
import axios from 'axios'

// Grösse eines Stücks beim Hochladen: bleibt unter dem kleinsten üblichen Upload-Limit von PHP (2 MB)
const uploadChunkSize = 1.5 * 1024 * 1024

/**
 * Zustand der Erweiterung „LED-Anzeige“
 *
 * ledwall_devices: alle Anzeigen der Firma mit ihren Seiten (ledwall_pages)
 * und deren Bereichen (ledwall_areas). ledwall_files: die Mediathek.
 * Jede ändernde Aktion der Schnittstelle liefert diesen Stand vollständig
 * zurück — apply() übernimmt ihn, nachgeladen wird nie.
 */
export const ledwallStore = defineStore('ledwallStore', () => {
    const ledwall_devices = ref([])
    const ledwall_files = ref([])
    const fonts = ref([])
    const thumbnails = reactive({})   // Datei-ID → Vorschaubild (Data-URL)
    const loaded = ref(false)

    /**
     * Ruft eine Aktion der Schnittstelle auf
     *
     * @param {string} action - Name der API-Funktion
     * @param {Object|FormData} data - Parameter
     * @returns {Promise<any>} results der Antwort
     * @throws {Error} mit code (Fehlerkennung des Backends) und Meldung
     */
    async function call(action, data = {}) {
        if (data instanceof FormData) data.append('action', action)
        const response = await axios.post('/api/ledwall/', data instanceof FormData ? data : { action, ...data })
        if (!response.data.success) {
            const payload = response.data.payload
            const error = new Error(typeof payload === 'string' && payload ? payload : response.data.text || action)
            error.code = String(response.data.text || '').split(':')[0]
            throw error
        }
        return response.data.payload?.results ?? null
    }

    /**
     * Übernimmt den vollständigen Stand aus einer Antwort
     *
     * @param {Object} results - Antwort mit ledwall_devices und ledwall_files
     * @returns {Object} dieselbe Antwort (trägt je nach Aktion ledwall_page_id oder ledwall_file_id)
     */
    function take(results) {
        ledwall_devices.value = results?.ledwall_devices ?? []
        ledwall_files.value = results?.ledwall_files ?? []
        loaded.value = true
        return results ?? {}
    }

    /**
     * Ruft eine Aktion auf, die den vollständigen Stand liefert, und übernimmt ihn
     *
     * @param {string} action - Name der API-Funktion
     * @param {Object} data - Parameter
     * @returns {Promise<Object>} Antwort
     */
    async function apply(action, data = {}) {
        return take(await call(action, data))
    }

    const load = () => apply('getLedwall')

    // ── Schreibzugriffe: streng nacheinander, damit ältere Stände keine neueren überholen ──
    let queue = Promise.resolve()

    /**
     * Reiht eine ändernde Aktion ein
     *
     * @param {string} action - API-Funktion, die den vollständigen Stand liefert
     * @param {Object} data - Parameter
     * @returns {Promise<Object>} Antwort nach der Aktion
     */
    function mutate(action, data) {
        const run = queue.then(() => apply(action, data))
        queue = run.catch(() => {})
        return run
    }

    // Seiten-Karten melden hier an, wie sie wartende Eingaben sofort speichern
    const flushers = new Set()

    /** Speichert alle noch wartenden Eingaben sofort und wartet, bis alles geschrieben ist */
    async function flush() {
        flushers.forEach(flusher => flusher())
        await queue
    }

    /**
     * Lädt eine Datei in Stücken in die Mediathek
     *
     * @param {File} file - Bild, GIF-Animation oder Video
     * @param {Function} onProgress - Rückmeldung (Anteil 0–1)
     * @returns {Promise<number>} ID der neuen Datei
     */
    async function upload(file, onProgress = () => {}) {
        const upload_id = Array.from(crypto.getRandomValues(new Uint8Array(16)), byte => byte.toString(16).padStart(2, '0')).join('')
        let offset = 0
        do {
            const end = Math.min(file.size, offset + uploadChunkSize)
            const form = new FormData()
            form.append('upload_id', upload_id)
            form.append('offset', offset)
            form.append('total_size', file.size)
            form.append('last', end >= file.size ? 1 : 0)
            form.append('name', file.name)
            form.append('file', file.slice(offset, end), 'part')
            const results = await call('uploadLedwallFile', form)
            offset = end
            onProgress(file.size ? offset / file.size : 1)
            if (end >= file.size) return take(results).ledwall_file_id
        } while (offset < file.size)
        return null
    }

    /**
     * Vorschaubild einer Datei der Mediathek; einmal geholt, dann aus dem Speicher
     *
     * @param {number} id - ID der Datei
     * @returns {Promise<string>} Data-URL, leer bei Fehler
     */
    async function thumbnail(id) {
        if (!(id in thumbnails)) {
            thumbnails[id] = ''
            try {
                thumbnails[id] = (await call('getLedwallFileThumbnail', { id })).image
            } catch (e) {
                delete thumbnails[id]
                return ''
            }
        }
        return thumbnails[id]
    }

    /** Schriftarten des Servers; einmal je Sitzung */
    async function loadFonts() {
        if (!fonts.value.length) fonts.value = (await call('getLedwallFonts')).fonts
        return fonts.value
    }

    return { ledwall_devices, ledwall_files, fonts, thumbnails, loaded, call, apply, load, mutate, flushers, flush, upload, thumbnail, loadFonts }
})
