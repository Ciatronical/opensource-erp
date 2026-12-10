// src/core/stores/serviceLicense.store.js
//
// Servicevertrag: Stand des Lizenzschlüssels der Firma und je Funktion
// (Werkstattplaner, Kundenportal), ob der Hinweis „Servicevertrag nötig"
// fällig ist. Geprüft wird auf dem Server (backend/api/lib/license.php) —
// hier wird nur das Ergebnis gehalten, für den Hinweis nach dem Anmelden,
// den Balken in der Funktion und die Karte in der Firmenkonfiguration.

import { defineStore } from 'pinia'
import { ref, computed } from 'vue'
import axios from 'axios'
import { ApiError } from '@/core/utils/error.js'
import { oserpStore } from '@/core/stores/oserp.store.js'

// So lange gilt ein geladener Stand, bevor beim nächsten Öffnen neu gefragt wird
const MAX_AGE_MS = 5 * 60 * 1000

export const serviceLicenseStore = defineStore('serviceLicenseStore', () => {
    const oserp = oserpStore()

    const info = ref(null)
    const loading = ref(false)
    let loadedAt = 0
    let loadedFor = null
    let pending = null

    /** Firma und Benutzer, für die der Stand gilt */
    function owner() {
        return `${oserp.session.client || ''}:${oserp.session.user || ''}`
    }

    /**
     * Stand laden. Ohne force nur, wenn noch keiner da ist, er zu alt ist
     * oder Firma bzw. Benutzer gewechselt haben.
     */
    async function load(force = false) {
        const who = owner()
        if (!force && info.value && loadedFor === who && Date.now() - loadedAt < MAX_AGE_MS) return info.value
        if (pending) return pending
        loading.value = true
        pending = axios.post('/api/oserp_config/', { action: 'getServiceLicense' })
            .then((response) => {
                if (!response.data.success) throw new ApiError('ApiError', response.data.text, 'getServiceLicense')
                info.value = response.data.payload?.license || null
                loadedAt = Date.now()
                loadedFor = who
                return info.value
            })
            .finally(() => { pending = null; loading.value = false })
        return pending
    }

    /**
     * Lizenzschlüssel eintragen (leer = entfernen).
     * @returns {Promise<string>} SAVED, REMOVED oder der Fehlercode des Servers
     */
    async function save(key) {
        const response = await axios.post('/api/oserp_config/', { action: 'saveServiceLicense', key })
        if (response.data.success) {
            info.value = response.data.payload?.license || null
            loadedAt = Date.now()
            loadedFor = owner()
        }
        return response.data.text
    }

    /** off | valid | grace | trial | unlicensed */
    function featureState(name) {
        return info.value?.features?.[name]?.state || 'off'
    }

    /** Eingeschaltete Funktionen, für die der Hinweis fällig ist */
    const unlicensed = computed(() => Object.entries(info.value?.features || {})
        .filter(([, f]) => f.state === 'unlicensed')
        .map(([name]) => name))

    const shopUrl = computed(() => info.value?.shop_url || '')

    return { info, loading, load, save, featureState, unlicensed, shopUrl }
})
