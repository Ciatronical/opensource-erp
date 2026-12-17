// src/features/part-search/composables/usePartSearch.js
//
// Online-Teilesuche: Aufrufe an /api/part_search/, die zeilenweise Suche und
// die Verbindung zur Browser-Erweiterung. Beschreibung: dev/teilesuche.md

import axios from 'axios'

const API = '/api/part_search/'

// Größer wird keine brauchbare Aufzeichnung; schützt Browser und Server
const MAX_RECORDING = 60_000_000
const MAX_RESPONSE = 3_000_000

/** Fehler der API mit Kennung und Einzelheiten (status, message, notes) */
export class PartSearchApiError extends Error {
    constructor(data) {
        const payload = data?.payload
        const details = payload && typeof payload === 'object' ? payload : { message: payload }
        super(details.message || data?.text || '')
        this.code = data?.text || ''
        this.status = details.status || ''
    }
}

/**
 * Ruft eine Funktion der Teilesuche auf
 *
 * @param {string} action Name der API-Funktion
 * @param {object} data Parameter
 * @returns {Promise<object>} payload
 */
export async function partSearchCall(action, data = {}) {
    const { data: answer } = await axios.post(API, { action, ...data })
    if (!answer?.success) throw new PartSearchApiError(answer)
    return answer.payload ?? {}
}

/**
 * Sucht ein Teil; onEvent bekommt jede Zeile, sobald sie eintrifft
 *
 * @param {object} params query, c_id, from ('web' | 'ai')
 * @param {Function} onEvent Empfänger der Ereignisse (start, source, stage, done)
 * @param {AbortSignal} signal bricht die Suche auch auf dem Server ab
 */
export async function partSearchStream(params, onEvent, signal) {
    const response = await fetch(API, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        credentials: 'same-origin',
        body: JSON.stringify({ action: 'searchPartsOnline', ...params }),
        signal,
    })
    if (!response.ok || !response.body) throw new Error(`HTTP ${response.status}`)
    const reader = response.body.getReader()
    const decoder = new TextDecoder()
    let buffer = ''
    const handle = line => {
        if (!line.trim()) return
        const event = JSON.parse(line)
        // Abgelehnt, bevor die Suche begann (Rechte, Schalter, Schema)
        if (event.success === false) throw new PartSearchApiError(event)
        onEvent(event)
    }
    for (;;) {
        const { done, value } = await reader.read()
        buffer += decoder.decode(value || new Uint8Array(), { stream: !done })
        const lines = buffer.split('\n')
        buffer = lines.pop()
        lines.forEach(handle)
        if (done) break
    }
    handle(buffer)
}

/**
 * Kürzt eine HAR-Datei auf das, was zum Lernen gebraucht wird
 *
 * Bilder, Schriften und Skripte bleiben auf dem Rechner des Benutzers.
 *
 * @param {File} file HAR-Datei aus den Entwicklerwerkzeugen
 * @returns {Promise<object>} Aufzeichnung für learnPartSearchSource
 */
export async function readHar(file) {
    const har = JSON.parse(await file.text())
    if (!Array.isArray(har?.log?.entries)) throw new Error('no-har')
    const entries = []
    let size = 0
    for (const { request, response } of har.log.entries) {
        const content = response?.content || {}
        if (!request || /^(image|font|audio|video)\/|css|javascript/i.test(content.mimeType || '')) continue
        const text = (content.text || '').length > MAX_RESPONSE ? '' : content.text
        size += (text || '').length
        if (size > MAX_RECORDING) break
        entries.push({
            request: { method: request.method, url: request.url, headers: request.headers, postData: request.postData },
            response: { status: response.status, headers: response.headers, content: { mimeType: content.mimeType, encoding: content.encoding, text } },
        })
    }
    return { log: { entries } }
}

// ── Browser-Erweiterung ──

const post = message => window.postMessage({ from: 'oserp-page', ...message }, window.location.origin)

/** Hört auf die Erweiterung; liefert die Funktion zum Abmelden */
export function onExtension(handler) {
    const listener = event => {
        if (event.source === window && event.origin === window.location.origin && event.data?.from === 'oserp-extension') handler(event.data)
    }
    window.addEventListener('message', listener)
    post({ type: 'ping' })
    return () => window.removeEventListener('message', listener)
}

/** Startet die Aufzeichnung im Portal */
export const startRecording = (url, texts) => post({ type: 'record', url, texts })
export const cancelRecording = () => post({ type: 'cancel' })

/** Lädt die Erweiterung, zugeschnitten auf die Adresse dieser Installation */
export async function downloadExtension() {
    const { data } = await axios.post(API, { action: 'downloadPartSearchExtension', origin: window.location.origin }, { responseType: 'blob' })
    if (data.type !== 'application/zip') throw new PartSearchApiError(JSON.parse(await data.text()))
    const link = document.createElement('a')
    link.href = URL.createObjectURL(data)
    link.download = 'oserp-teilesuche-erweiterung.zip'
    link.click()
    setTimeout(() => URL.revokeObjectURL(link.href), 10_000)
}
