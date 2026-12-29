// core/composables/useSoftwareUpdateHint.js
//
// Hinweis „neue Programmversion“ für das Systemmenü.
//
// Die Navigationsleiste hängt in jeder Ansicht — der Stand wird deshalb einmal
// je Sitzung geholt und danach höchstens alle sechs Stunden. Das Backend
// (softwareUpdateHint in api/update/software.php) fragt die neueste Version
// ebenfalls nur so selten ab.

import { reactive } from 'vue'
import axios from 'axios'

const ALTER_MS = 6 * 60 * 60 * 1000

export const softwareUpdateHint = reactive({
    installed: null,
    available: null,
    update_available: false,
    may_update: false,
    auto_result: null,
})

let geladen = 0
let laeuft = null

/**
 * Hinweis laden, wenn er fehlt oder älter als sechs Stunden ist
 *
 * @param {boolean} frisch sofort neu laden (nach einem Update, nach „Verstanden“)
 */
export function loadSoftwareUpdateHint(frisch = false) {
    if (laeuft) return laeuft
    if (!frisch && geladen && Date.now() - geladen < ALTER_MS) return Promise.resolve()
    laeuft = axios.post('/api/update/', { action: 'softwareUpdateHint' })
        .then(({ data }) => {
            if (data?.success && data.payload) {
                Object.assign(softwareUpdateHint, data.payload)
                geladen = Date.now()
            }
        })
        // Der Hinweis ist Beiwerk: ohne Netz oder Anmeldung bleibt das Menü, wie es ist
        .catch(() => {})
        .finally(() => { laeuft = null })
    return laeuft
}
