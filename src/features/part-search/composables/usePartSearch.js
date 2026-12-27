// src/features/part-search/composables/usePartSearch.js
//
// Online-Teilesuche: Aufrufe an /api/part_search/, die zeilenweise Suche und
// die Verbindung zur Browser-Erweiterung (Aufzeichnen, Suche im eigenen
// Browser). Beschreibung: dev/teilesuche.md

import axios from 'axios'
import { reactive } from 'vue'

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

/** Benutzer oder Firma haben gewechselt, während eine Anfrage lief: ihr Ergebnis gehört nicht mehr in die Ansicht (keine Meldung) */
export class PartSearchSessionChanged extends PartSearchApiError {
    constructor() {
        super({ text: 'SESSION_CHANGED' })
    }
}

/**
 * Text für den Benutzer aus einem Fehler: Meldungen des Servers und der Erweiterung bleiben wörtlich, Netzfehler,
 * Zeitüberschreitung, Serverfehler und unlesbare Antworten (sonst nur englischer Rohtext wie „Network Error“) werden übersetzt;
 * ein Abbruch durch den Benutzer ergibt keinen Text.
 *
 * @param {Error} error der gefangene Fehler
 * @param {Function} t Übersetzer aus useI18n()
 * @param {string} [fallback] Text, wenn der Fehler keinen eigenen hat
 * @returns {string}
 */
export function partSearchErrorText(error, t, fallback = '') {
    if (error instanceof PartSearchSessionChanged) return ''
    if (error instanceof PartSearchApiError || error instanceof PartSearchBrowserError) return error.message || fallback
    const code = String(error?.code || '')
    const message = String(error?.message || '')
    // Abbruch durch den Benutzer (Suche beendet, Seite verlassen): kein Fehler
    if (['AbortError', 'CanceledError'].includes(error?.name) || code === 'ERR_CANCELED' || /^(canceled|cancelled|the (user|operation) (aborted|was aborted)\b.*)$/i.test(message.trim())) return ''
    // Unlesbare Antwort (JSON.parse an einer Zeile des Stroms, HTML statt JSON): die Bibliothek nennt englischen Rohtext
    if (error instanceof SyntaxError) return t('PartSearch.error.invalid')
    if (code === 'ERR_NETWORK' || (error?.name === 'TypeError' && /fetch|network|load failed/i.test(message))) return t('PartSearch.error.network')
    if (['ECONNABORTED', 'ETIMEDOUT', 'ERR_TIMEOUT'].includes(code) || error?.name === 'TimeoutError') return t('PartSearch.error.timeout')
    const status = error?.response?.status || Number(/^HTTP (\d{3})$/.exec(message)?.[1]) || 0
    if (status) return t('PartSearch.error.server', { status })
    return message || fallback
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

/**
 * Ist die Erweiterung in diesem Browser geladen? search: sie kann auch im Portal
 * suchen (ältere Fassungen konnten nur aufzeichnen); cart: sie kann Teile im
 * Portal in den Warenkorb legen.
 */
export const extension = reactive({ ready: false, search: false, cart: false, version: '' })

/**
 * Älteste Fassung der Erweiterung, die im Portal suchen und Teile in den Warenkorb legen darf. Fassungen davor
 * drücken beim Suchen und Einlegen Knöpfe weniger streng und gelten als veraltet. Mit jeder Änderung an pilot.js,
 * cart.js oder search.js, die das Drücken sicherer macht, zusammen mit der Version in beiden Manifesten anheben
 * (tests/part_search/erweiterung.mjs prüft, dass die Manifeste nicht dahinter zurückliegen).
 */
export const EXTENSION_MIN = '1.6'

/** Ist die geladene Erweiterung älter als EXTENSION_MIN (oder nennt sie keine Version)? */
export const extensionOutdated = () => !extension.version || versionOlder(extension.version, EXTENSION_MIN)
let watching = false

/** Fragt nach der Erweiterung; sie meldet sich auch von selbst, sobald sie geladen wird */
export function watchExtension() {
    if (!watching) {
        watching = true
        window.addEventListener('message', event => {
            if (event.source !== window || event.origin !== window.location.origin || event.data?.from !== 'oserp-extension') return
            if (event.data.type === 'ready') Object.assign(extension, { ready: true, search: !!event.data.search, cart: !!event.data.cart, version: String(event.data.version || '') })
        })
    }
    post({ type: 'ping' })
}

/** Fehler der Suche im eigenen Browser: status wie bei den Quellen (extension_missing, portal_login, …) */
export class PartSearchBrowserError extends Error {
    constructor(status, message = '') {
        super(message)
        this.status = status
    }
}

let searchCounter = 0

/**
 * Lässt die Erweiterung eine Teilenummer im Portal nachschlagen, in dem der
 * Benutzer in diesem Browser angemeldet ist
 *
 * @param {{url: string, number: string, expect?: string[], page?: boolean, learn?: boolean}} job
 *        Auftrag vom Server (client) mit der Nummer; learn: alles mitschneiden (Einrichtung)
 * @returns {{promise: Promise<string>, cancel: Function}} promise: Mitschnitt als JSON für
 *          readPartSearchCapture bzw. learnPartSearchSource; scheitert mit PartSearchBrowserError
 */
export function searchInBrowser(job) {
    const id = `s${Date.now()}-${++searchCounter}`
    let listener = null
    let timer = null
    let finish = null
    const end = () => {
        window.removeEventListener('message', listener)
        clearTimeout(timer)
    }
    const promise = (async () => {
        watchExtension()
        // Die Antwort auf die Nachfrage kommt sofort; ohne sie ist die Erweiterung nicht da
        for (let i = 0; i < 8 && !extension.ready; i++) await new Promise(resolve => setTimeout(resolve, 100))
        if (!extension.ready) throw new PartSearchBrowserError('extension_missing')
        if (!extension.search || extensionOutdated()) throw new PartSearchBrowserError('extension_old')
        const text = await new Promise((resolve, reject) => {
            finish = reject
            listener = event => {
                if (event.source !== window || event.origin !== window.location.origin || event.data?.from !== 'oserp-extension') return
                if (event.data.type === 'searched' && event.data.id === id) resolve(String(event.data.capture || ''))
            }
            window.addEventListener('message', listener)
            // Die Erweiterung gibt von selbst auf; das hier greift nur, wenn sie mittendrin verschwindet
            timer = setTimeout(() => reject(new PartSearchBrowserError('timeout')), job.learn ? 80_000 : 50_000)
            post({ type: 'search', id, job })
        }).finally(end)
        let capture = null
        try { capture = JSON.parse(text) } catch { /* unten */ }
        if (!capture) throw new PartSearchBrowserError('browser_error')
        // Abgebrochen wird nur von hier aus; alles andere bewertet der Server
        if (!capture.ok && capture.status === 'cancelled') throw new PartSearchBrowserError('cancelled')
        return text
    })()
    return {
        promise,
        cancel() {
            post({ type: 'cancel_search', id })
            finish?.(new PartSearchBrowserError('cancelled'))
        },
    }
}

/** Startet die Aufzeichnung im Portal */
export const startRecording = (url, texts) => post({ type: 'record', url, texts })
export const cancelRecording = () => post({ type: 'cancel' })

/**
 * Browser, in dem OSERP gerade läuft: Firefox bekommt eine eigene Fassung der
 * Erweiterung und eine eigene Anleitung, alles andere die für Chrome und Edge.
 */
export const extensionBrowser = /firefox|fxios/i.test(navigator.userAgent) ? 'firefox' : 'chrome'

/** Seite des Browsers, auf der die Erweiterung geladen wird (lässt sich nicht verlinken) */
export const extensionPage = extensionBrowser === 'firefox' ? 'about:debugging#/runtime/this-firefox' : 'chrome://extensions'

/** Lädt die Erweiterung, zugeschnitten auf diesen Browser und die Adresse dieser Installation */
export async function downloadExtension() {
    const { data } = await axios.post(API, { action: 'downloadPartSearchExtension', origin: window.location.origin, browser: extensionBrowser }, { responseType: 'blob' })
    if (data.type !== 'application/zip') throw new PartSearchApiError(JSON.parse(await data.text()))
    saveFile(data, `oserp-teilesuche-${extensionBrowser}.zip`)
}

/**
 * Signierte Firefox-Fassung der Erweiterung: signed, version, url (relativ, ein echter Link
 * löst die Installation aus), pending (Mozilla prüft noch), source_version
 */
export const signedExtension = reactive({ loaded: false, signed: false, version: '', url: '', pending: false })

/** Fragt, ob für diese Adresse eine von Mozilla signierte Fassung bereitliegt (nur Firefox) */
export async function loadSignedExtension() {
    if (extensionBrowser !== 'firefox') return
    const { results } = await partSearchCall('getPartSearchExtension', { origin: window.location.origin })
    Object.assign(signedExtension, { loaded: true, signed: !!results?.signed, version: results?.version || '', url: results?.url || '', pending: !!results?.pending })
}

/** Ist Version a älter als Version b? Zahlen mit Punkten, fehlende Stellen zählen als 0 */
export function versionOlder(a, b) {
    const x = String(a).split('.').map(Number)
    const y = String(b).split('.').map(Number)
    for (let i = 0; i < Math.max(x.length, y.length); i++) {
        const d = (x[i] || 0) - (y[i] || 0)
        if (d) return d < 0
    }
    return false
}

/** Legt Daten als Datei auf dem Rechner des Benutzers ab */
export function saveFile(blob, name) {
    const link = document.createElement('a')
    link.href = URL.createObjectURL(blob)
    link.download = name
    link.click()
    setTimeout(() => URL.revokeObjectURL(link.href), 10_000)
}
