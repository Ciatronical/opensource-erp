// src/features/banking/composables/useTse.js
//
// TSE im Kassenbuch: Stand der Sicherheitseinrichtung, Signaturstand der
// Kassenbuchzeilen, Tagesabschluss und DSFinV-K-Export.

import { ref, computed } from 'vue'
import axios from 'axios'
import { openBase64Pdf, downloadBase64File } from '@/core/utils/download.js'

const API_URL = '/api/banking/'

/**
 * Schlüssel einer Kassenbewegung: Belegnummer, Betrag und Datum. Die
 * acc_trans_id taugt nicht, weil der Faktura-Editor Zahlungen beim Speichern
 * neu schreibt (siehe tse_cash_legs in der Schema-Datei).
 *
 * @param {string} beleg     Belegnummer des Kassenbuchs
 * @param {number|string} amount Betrag aus Sicht der Kasse
 * @param {string} transdate Buchungsdatum (YYYY-MM-DD)
 * @returns {string}
 */
function legKey(beleg, amount, transdate) {
    return `${beleg ?? ''}|${Number(amount).toFixed(2)}|${String(transdate ?? '').slice(0, 10)}`
}

/**
 * Composable für die TSE einer Kasse
 */
export function useTse() {

    const overview   = ref(null)      // Ergebnis von getTseOverview
    const signatures = ref([])        // geltende Aufzeichnungen des Zeitraums
    const closings   = ref([])        // Tagesabschlüsse der Kasse
    const loading    = ref(false)
    const busy       = ref(false)

    const secured   = computed(() => !!overview.value?.secured)
    const device    = computed(() => overview.value?.device ?? null)
    const outage    = computed(() => overview.value?.outage ?? null)
    const drivers   = computed(() => overview.value?.drivers ?? [])
    const certified = computed(() =>
        !!drivers.value.find(d => d.name === device.value?.driver)?.certified)

    const signatureMap = computed(() => {
        const map = new Map()
        for (const s of signatures.value) map.set(legKey(s.beleg, s.amount, s.transdate), s)
        return map
    })

    /**
     * Aufzeichnung der TSE zu einer Zeile des Kassenbuchs.
     *
     * @param {object} row Zeile aus getCashTransactions
     * @returns {object|null}
     */
    function signatureFor(row) {
        return signatureMap.value.get(legKey(row.reference, row.amount, row.transdate)) ?? null
    }

    /**
     * Stand und Signaturen einer Kasse laden.
     *
     * @param {number} registerId Kassakonto-ID (= chart.id)
     * @param {string|null} fromDate Von-Datum des angezeigten Zeitraums
     * @param {string|null} toDate   Bis-Datum des angezeigten Zeitraums
     */
    async function load(registerId, fromDate = null, toDate = null) {
        if (!registerId) return
        loading.value = true
        try {
            // Erst die Übersicht: sie holt liegen gebliebene Vorgänge nach
            const res = await axios.post(API_URL, { action: 'getTseOverview', cash_register_id: registerId })
            overview.value = res.data?.success ? res.data.payload : null
            if (!overview.value?.registers?.includes(registerId)) {
                signatures.value = []
                return
            }
            const sig = await axios.post(API_URL, {
                action: 'getTseSignatures', cash_register_id: registerId, from_date: fromDate, to_date: toDate,
            })
            signatures.value = sig.data?.success ? (sig.data.payload.signatures ?? []) : []
        } finally {
            loading.value = false
        }
    }

    /**
     * Eine Aktion ausführen und die Antwort zurückgeben; setzt busy.
     *
     * @param {string} action API-Aktion
     * @param {object} data   Parameter
     * @returns {Promise<object>} Antwort {success, text, payload}
     */
    async function call(action, data = {}) {
        busy.value = true
        try {
            const res = await axios.post(API_URL, { action, ...data })
            return res.data ?? { success: false }
        } catch (e) {
            return { success: false, text: e.message }
        } finally {
            busy.value = false
        }
    }

    const activate   = (driver, name, chartIds, config = {}) =>
        call('activateTse', { driver, name, chart_ids: chartIds, config })
    const deactivate = () => call('deactivateTse')
    const simulateOutage = enabled => call('setTseOutageSimulation', { enabled })

    /**
     * Tagesabschluss der Kasse.
     *
     * @param {number} registerId Kassakonto-ID
     * @param {number|null} countedBalance gezählter Bestand
     * @param {Array<{value:number,count:number}>} counts Zählprotokoll
     * @param {string} note Bemerkung
     */
    const closeDay = (registerId, countedBalance, counts, note) =>
        call('closeCashDay', { cash_register_id: registerId, counted_balance: countedBalance, counts, note })

    async function loadClosings(registerId) {
        const res = await call('getCashClosings', { cash_register_id: registerId })
        closings.value = res.success ? (res.payload.closings ?? []) : []
    }

    /** Antwort mit PDF öffnen; liefert die Antwort für die Fehlerbehandlung */
    async function openPdf(action, data) {
        const res = await call(action, data)
        if (res.success) openBase64Pdf(res.payload.data, res.payload.filename)
        return res
    }

    const openReceipt    = id => openPdf('getTseReceiptPdf', { id })
    const openClosingPdf = id => openPdf('getCashClosingPdf', { id })

    /**
     * DSFinV-K-Paket der Tagesabschlüsse eines Zeitraums herunterladen.
     *
     * @param {number} registerId Kassakonto-ID
     * @param {string|null} fromDate Von-Datum
     * @param {string|null} toDate   Bis-Datum
     */
    async function exportDsfinvk(registerId, fromDate, toDate) {
        const res = await call('getDsfinvkExport', { cash_register_id: registerId, from_date: fromDate, to_date: toDate })
        if (res.success) downloadBase64File(res.payload.data, res.payload.filename, res.payload.mime)
        return res
    }

    return {
        overview, signatures, closings, loading, busy,
        secured, device, outage, drivers, certified,
        signatureFor, load, activate, deactivate, simulateOutage,
        closeDay, loadClosings, openReceipt, openClosingPdf, exportDsfinvk,
    }
}
