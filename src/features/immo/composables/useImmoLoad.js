// src/features/immo/composables/useImmoLoad.js

import { ref } from 'vue'
import { immoStore } from '../stores/immo.store.js'

/**
 * Lädt eine Aktion mit Lade-, Fehler- und „Funktion fehlt“-Zustand
 *
 * @param {string} fn - Aktionsname
 * @param {Function|Object} payload - Nutzlast oder Funktion, die sie liefert
 * @param {string} key - Schlüssel der Liste in der Antwort
 * @return {{items, data, loading, error, missing, load}}
 */
export function useImmoLoad(fn, payload = {}, key = '') {
    const store = immoStore()
    const items = ref([])
    const data = ref(null)
    const loading = ref(false)
    const error = ref(null)
    const missing = ref(false)

    async function load() {
        loading.value = true
        error.value = null
        missing.value = false
        try {
            const res = await store.immoCall(fn, typeof payload === 'function' ? payload() : payload)
            data.value = res
            items.value = key ? (res[key] || []) : []
        } catch (e) {
            if (e.isMissing) missing.value = true
            else error.value = e
            items.value = []
        } finally {
            loading.value = false
        }
    }
    return { items, data, loading, error, missing, load }
}
