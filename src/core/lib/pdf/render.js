// src/core/lib/pdf/render.js
//
// Seiten anzeigen mit pdf.js (Apache-2.0). Nur im Browser (Vite): der Worker und
// die mitgelieferten Daten (Standardschriften, WASM-Decoder) werden als eigene
// Dateien gebaut und vom selben Server geladen — kein CDN, nichts von außen.
//
// pdf.js bekommt eine Kopie der Bytes (es reicht sie an den Worker weiter und
// leert dabei den Puffer). Die Anzeige nutzt die Ausgangsansicht der Seite
// (eigenes /Rotate); die zusätzliche Drehung des Editors dreht der Baustein
// per CSS.
//
// Nicht eingebunden: die CMaps (nur für nicht eingebettete CJK-Schriften nötig, ~1,7 MB).

import * as pdfjs from 'pdfjs-dist'
import workerUrl from 'pdfjs-dist/build/pdf.worker.min.mjs?url'

const fontUrls = import.meta.glob('/node_modules/pdfjs-dist/standard_fonts/*.{pfb,ttf}', { query: '?url', import: 'default', eager: true })
const wasmUrls = import.meta.glob('/node_modules/pdfjs-dist/wasm/*.wasm', { query: '?url', import: 'default', eager: true })

/** Dateiname → URL */
function byName(map) {
    const out = {}
    for (const [path, url] of Object.entries(map)) out[path.split('/').pop()] = url
    return out
}
const FILES = { standardFontDataUrl: byName(fontUrls), wasmUrl: byName(wasmUrls) }

/** Liefert die Hilfsdateien von pdf.js aus den mitgebauten Dateien statt von einer Adresse im Netz */
class LocalBinaryDataFactory {
    async fetch({ kind, filename }) {
        const url = FILES[kind] && FILES[kind][filename]
        if (!url) throw new Error(`pdf.js-Datei nicht mitgeliefert: ${kind} ${filename}`)
        const response = await fetch(url)
        if (!response.ok) throw new Error(`pdf.js-Datei nicht ladbar: ${filename}`)
        return new Uint8Array(await response.arrayBuffer())
    }
}

/** Größte Zahl Bildpunkte je Seitenbild (Speicherschutz bei starkem Zoom) */
const MAX_PIXELS = 16e6

/**
 * Dokument zum Anzeigen öffnen.
 *
 * @param {Uint8Array} bytes
 * @returns {Promise<{
 *   pageCount: number,
 *   render(orig: number, canvas: HTMLCanvasElement, scale: number): { promise: Promise<void>, cancel(): void },
 *   destroy(): void
 * }>}
 *   scale = Bildschirmpixel je PDF-Punkt (ohne devicePixelRatio, das rechnet render() selbst ein)
 */
export async function openRenderer(bytes) {
    pdfjs.GlobalWorkerOptions.workerSrc = workerUrl
    const task = pdfjs.getDocument({
        data: bytes.slice(),
        useWorkerFetch: false,
        BinaryDataFactory: LocalBinaryDataFactory,
        cMapUrl: undefined,
        standardFontDataUrl: 'local/',
        wasmUrl: 'local/',
        isEvalSupported: false,
        enableXfa: false,
        verbosity: 0,
    })
    const doc = await task.promise
    return {
        pageCount: doc.numPages,
        render(orig, canvas, scale) {
            let current = null
            let cancelled = false
            const promise = (async () => {
                const page = await doc.getPage(orig + 1)
                if (cancelled) return
                const dpr = Math.min(window.devicePixelRatio || 1, 2)
                const base = page.getViewport({ scale: 1 })
                let k = scale * dpr
                const pixels = base.width * k * (base.height * k)
                if (pixels > MAX_PIXELS) k *= Math.sqrt(MAX_PIXELS / pixels)
                const viewport = page.getViewport({ scale: k })
                canvas.width = Math.max(1, Math.floor(viewport.width))
                canvas.height = Math.max(1, Math.floor(viewport.height))
                current = page.render({ canvas, viewport })
                try {
                    await current.promise
                } catch (e) {
                    if (e && e.name === 'RenderingCancelledException') return
                    throw e
                }
            })()
            return {
                promise,
                cancel() {
                    cancelled = true
                    if (current) current.cancel()
                },
            }
        },
        destroy() {
            task.destroy()
        },
    }
}
