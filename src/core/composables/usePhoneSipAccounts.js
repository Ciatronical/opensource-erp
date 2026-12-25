// src/core/composables/usePhoneSipAccounts.js
//
// SIP-Zugänge der Telefonanlage (Leitungen und Telefone) — einmal geladen, von
// beiden Abschnitten der Firmenkonfiguration → Telefon gemeinsam genutzt: Die
// SIP-Liste pflegt sie, die Leitungseinstellungen bieten daraus die Telefone
// an, die klingeln sollen. Ein neu angelegtes Telefon steht dort sofort bereit.

import { ref } from 'vue'
import axios from 'axios'

const accounts = ref([])
const contexts = ref([])
const loading = ref(false)
/** Fehlercode der API (z. B. SIP_CONFIG_UNAVAILABLE), leer = geladen */
const problem = ref('')
const loaded = ref(false)
/**
 * Zähler: steigt, wenn mit einer Leitung auch ihre Einstellungen gelöscht
 * wurden. Die Leitungsübersicht beobachtet ihn und lädt sich neu.
 */
const linesVersion = ref(0)

let pending = null

/** Lädt die Zugänge; gleichzeitige Aufrufe teilen sich eine Anfrage */
function load() {
    if (pending) return pending
    loading.value = true
    pending = axios.post('/api/oserp_config/', { action: 'getSipAccounts' })
        .then((response) => {
            if (!response.data.success) throw Object.assign(new Error(response.data.text), { code: response.data.text })
            accounts.value = response.data.payload?.accounts || []
            contexts.value = response.data.payload?.contexts || []
            problem.value = ''
            loaded.value = true
        })
        .catch((e) => {
            problem.value = e.code || 'AMI_CONNECTION_FAILED'
        })
        .finally(() => {
            loading.value = false
            pending = null
        })
    return pending
}

/** Nach dem Löschen einer Leitung aufrufen, deren Einstellungen der Server mit entfernt hat */
function linesChanged() {
    linesVersion.value++
}

export function usePhoneSipAccounts() {
    return { accounts, contexts, loading, problem, loaded, load, linesVersion, linesChanged }
}
