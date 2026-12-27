// src/core/lib/image/browser.js
//
// Was nur der Browser kann: JPEG/WebP/GIF/BMP dekodieren (createImageBitmap,
// wendet die EXIF-Ausrichtung an), JPEG/WebP über Canvas schreiben, Text in
// eine Ebene zeichnen und lange Rechnungen in einem Web Worker erledigen.
// Wird von der Oberfläche eingebunden, nicht von den reinen Funktionen.

import { applyOpsAsync } from './ops.js'

function makeCanvas(width, height) {
    if (typeof OffscreenCanvas !== 'undefined') return new OffscreenCanvas(width, height)
    const canvas = document.createElement('canvas')
    canvas.width = width
    canvas.height = height
    return canvas
}

/** Bild per Browser dekodieren (RGBA, nicht vormultipliziert angefordert) */
async function decode(bytes, mime) {
    const blob = new Blob([bytes], { type: mime })
    const bitmap = await createImageBitmap(blob, { premultiplyAlpha: 'none', imageOrientation: 'from-image' })
    try {
        const canvas = makeCanvas(bitmap.width, bitmap.height)
        const ctx = canvas.getContext('2d', { willReadFrequently: true })
        ctx.drawImage(bitmap, 0, 0)
        const d = ctx.getImageData(0, 0, bitmap.width, bitmap.height)
        return { width: d.width, height: d.height, data: d.data }
    } finally {
        bitmap.close()
    }
}

/** Bild als JPEG/WebP kodieren */
async function encode(image, mime, quality) {
    const canvas = makeCanvas(image.width, image.height)
    const ctx = canvas.getContext('2d')
    if (mime === 'image/jpeg') {
        // JPEG kennt keine Transparenz: auf Weiß legen
        ctx.fillStyle = '#fff'
        ctx.fillRect(0, 0, image.width, image.height)
        const tmp = makeCanvas(image.width, image.height)
        tmp.getContext('2d').putImageData(new ImageData(image.data, image.width, image.height), 0, 0)
        ctx.drawImage(tmp, 0, 0)
    } else {
        ctx.putImageData(new ImageData(image.data, image.width, image.height), 0, 0)
    }
    const blob = canvas.convertToBlob
        ? await canvas.convertToBlob({ type: mime, quality })
        : await new Promise(resolve => canvas.toBlob(resolve, mime, quality))
    if (!blob || blob.type !== mime) throw new Error('encode')
    return new Uint8Array(await blob.arrayBuffer())
}

/**
 * Operationen in voller Auflösung rechnen: im Web Worker, und wenn der sich
 * nicht starten lässt, in Scheiben im Hauptthread.
 */
function render(original, ops, onProgress) {
    let worker
    try {
        worker = new Worker(new URL('./render-worker.js', import.meta.url), { type: 'module' })
    } catch (e) {
        return applyOpsAsync(original, ops, 1, onProgress)
    }
    return new Promise((resolve, reject) => {
        const id = 1
        const fallback = () => {
            worker.terminate()
            applyOpsAsync(original, ops, 1, onProgress).then(resolve, reject)
        }
        worker.onerror = fallback
        worker.onmessageerror = fallback
        worker.onmessage = event => {
            const m = event.data
            if (m.progress) {
                if (onProgress) onProgress(m.progress[0], m.progress[1])
            } else if (m.error) {
                worker.terminate()
                reject(new Error(m.error))
            } else {
                worker.terminate()
                resolve(m.image)
            }
        }
        // Kopie des Originals, damit die Sitzung ihr Bild behält
        worker.postMessage({ id, original: { width: original.width, height: original.height, data: new Uint8ClampedArray(original.data) }, ops })
    })
}

export const browserPlatform = { decode, encode, render }

/**
 * Text in eine transparente Ebene zeichnen (mehrzeilig)
 *
 * @param {object} o
 * @param {string} o.text
 * @param {number} o.size Schriftgröße in Pixeln
 * @param {string} o.color CSS-Farbe
 * @param {boolean} [o.bold]
 * @param {string} [o.family]
 * @returns {{width:number,height:number,data:Uint8ClampedArray}}
 */
export function rasterizeText({ text, size, color, bold = false, family = 'sans-serif' }) {
    const lines = String(text).split('\n')
    const font = `${bold ? 'bold ' : ''}${Math.max(1, Math.round(size))}px ${family}`
    const probe = makeCanvas(1, 1).getContext('2d')
    probe.font = font
    const lineHeight = Math.round(size * 1.25)
    const width = Math.max(1, Math.ceil(Math.max(...lines.map(l => probe.measureText(l).width))) + 2)
    const height = Math.max(1, lineHeight * lines.length)
    const canvas = makeCanvas(width, height)
    const ctx = canvas.getContext('2d', { willReadFrequently: true })
    ctx.font = font
    ctx.fillStyle = color
    ctx.textBaseline = 'middle'
    lines.forEach((line, i) => ctx.fillText(line, 1, lineHeight * i + lineHeight / 2))
    const d = ctx.getImageData(0, 0, width, height)
    return { width, height, data: d.data }
}
