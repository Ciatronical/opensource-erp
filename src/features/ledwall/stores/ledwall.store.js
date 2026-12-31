// src/features/ledwall/stores/ledwall.store.js

import { defineStore } from 'pinia'
import { ref } from 'vue'
import axios from 'axios'

/**
 * Zustand der Erweiterung „LED-Anzeige“
 *
 * ledwall_devices: alle Anzeigen der Firma mit ihren Texten (ledwall_texts).
 * Jede ändernde Aktion der Schnittstelle liefert diesen Stand vollständig
 * zurück — apply() übernimmt ihn, nachgeladen wird nie.
 */
export const ledwallStore = defineStore('ledwallStore', () => {
    const ledwall_devices = ref([])
    const loaded = ref(false)

    /**
     * Ruft eine Aktion der Schnittstelle auf
     *
     * @param {string} action - Name der API-Funktion
     * @param {Object} data - Parameter
     * @returns {Promise<any>} results der Antwort
     * @throws {Error} mit code (Fehlerkennung des Backends) und Meldung
     */
    async function call(action, data = {}) {
        const response = await axios.post('/api/ledwall/', { action, ...data })
        if (!response.data.success) {
            const payload = response.data.payload
            const error = new Error(typeof payload === 'string' && payload ? payload : response.data.text || action)
            error.code = String(response.data.text || '').split(':')[0]
            throw error
        }
        return response.data.payload?.results ?? null
    }

    /**
     * Ruft eine Aktion auf, die den vollständigen Stand liefert, und übernimmt ihn
     *
     * @param {string} action - Name der API-Funktion
     * @param {Object} data - Parameter
     * @returns {Promise<Array>} ledwall_devices
     */
    async function apply(action, data = {}) {
        const results = await call(action, data)
        ledwall_devices.value = results?.ledwall_devices ?? []
        loaded.value = true
        return ledwall_devices.value
    }

    const load = () => apply('getLedwall')

    return { ledwall_devices, loaded, call, apply, load }
})
