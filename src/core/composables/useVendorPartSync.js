// src/core/composables/useVendorPartSync.js
//
// Artikelabgleich je Lieferant: Lauf starten, abbrechen und den Stand abfragen
// (backend/api/parts/vendor_part_sync.php).

import axios from 'axios'

const API_URL = '/api/parts/'

async function call(action, params = {}, file = null) {
    // Mit Preisdatei als Formular, sonst als JSON
    let body = { action, ...params }
    if (file) {
        body = new FormData()
        body.append('action', action)
        for (const [key, value] of Object.entries(params)) {
            if (value === null || value === undefined) continue
            // Objekte (fetch_settings) gehen als JSON-Text ins Formular
            body.append(key, typeof value === 'object' ? JSON.stringify(value) : String(value))
        }
        body.append('file', file, file.name)
    }
    const res = await axios.post(API_URL, body)
    if (!res.data.success) {
        // text trägt den Fehlercode, payload die Meldung
        const fehler = new Error(res.data.payload || res.data.text || action)
        fehler.code = res.data.text || ''
        throw fehler
    }
    return res.data.payload
}

export function useVendorPartSync() {
    const fetchStatus = (vendor_id) => call('getVendorPartSync', { vendor_id })
    // Protokoll eines Laufs; items: Seite und Filter der Artikelliste (items_page, items_per_page, items_result)
    const fetchLog = (sync_id, items = {}) => call('getVendorPartSyncLog', { sync_id, ...items })
    const start = (params, file = null) => call('startVendorPartSync', params, file)
    const cancel = (sync_id) => call('cancelVendorPartSync', { sync_id })
    // Laufende Abgleiche aller Lieferanten, sonst der zuletzt beendete (Shop-Übersicht)
    const fetchOverview = () => call('getVendorPartSyncOverview')

    // Preiskurven: Rechenbeispiele für ungespeicherte Stützpunkte, speichern, löschen
    const previewCurve = (points) => call('getVendorPartSyncCurvePreview', { points })
    const saveCurve = (curve) => call('saveVendorPartSyncCurve', curve)
    const deleteCurve = (id) => call('deleteVendorPartSyncCurve', { id })

    return { fetchStatus, fetchLog, start, cancel, fetchOverview, previewCurve, saveCurve, deleteCurve }
}
