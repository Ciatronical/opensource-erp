// src/core/lib/image/session.js
//
// Eine Bearbeitungssitzung für ein Bild: öffnen, nicht-destruktiv bearbeiten
// (Operationsliste auf dem Original, siehe history.js), Vorschau auf
// verkleinerter Kopie, Speichern im Originalformat. Reine Logik ohne DOM; was
// nur der Browser kann (JPEG/WebP/GIF/BMP lesen und JPEG/WebP schreiben), kommt
// als `platform` herein (siehe browser.js).
//
// platform = {
//   decode(bytes, mime) → Promise<Bild>               (RGBA, nicht vormultipliziert)
//   encode(bild, mime, quality) → Promise<Uint8Array>
//   render?(original, ops, onProgress) → Promise<Bild>   (z. B. im Web Worker)
// }

import { createHistory } from './history.js'
import { applyOp, applyOps, applyOpsAsync, outputSize } from './ops.js'
import { resize } from './resample.js'
import { decodePng, encodePng } from './png.js'
import { detectFormat, inspectJpeg, inspectWebp, gifFrameCount, MIME } from './format.js'

/** Längste Kante der Vorschau in Pixeln */
export const PREVIEW_MAX = 1600
const CACHE_MAX = 12
const JPEG_QUALITY = 0.95
const WEBP_QUALITY = 0.95

function fail(code, message) {
    return Object.assign(new Error(message || code), { code })
}

/**
 * Bild öffnen
 *
 * @param {Uint8Array} bytes Dateiinhalt
 * @param {object} [options]
 * @param {string} [options.ext] Dateiendung (klein, ohne Punkt) als Rückfall bei der Formaterkennung
 * @param {object} options.platform siehe oben
 * @param {number} [options.previewMax] längste Kante der Vorschau
 * @returns {Promise<object>} Sitzung
 * @throws {Error} mit `code`: 'svg' (kein Rasterbild), 'animated', 'png_invalid', 'unsupported', 'decode'
 */
export async function openImageSession(bytes, { ext = '', platform, previewMax = PREVIEW_MAX } = {}) {
    const format = detectFormat(bytes, ext)
    if (format === 'svg') throw fail('svg', 'SVG ist kein Rasterbild')
    if (format === 'unknown') throw fail('unsupported', 'Unbekanntes Bildformat')

    let original
    let pngMeta = null
    const baseWarnings = []
    if (format === 'png') {
        const r = decodePng(bytes)
        original = r.image
        pngMeta = r.meta
        baseWarnings.push(...r.warnings)
    } else {
        if (format === 'gif' && gifFrameCount(bytes) > 1) throw fail('animated', 'Animiertes GIF')
        let webp = null
        let jpeg = null
        if (format === 'webp') {
            webp = inspectWebp(bytes)
            if (webp.animated) throw fail('animated', 'Animiertes WebP')
        }
        if (format === 'jpeg') jpeg = inspectJpeg(bytes)
        try {
            original = await platform.decode(bytes, MIME[format] || 'application/octet-stream')
        } catch (e) {
            throw fail('decode', 'Bild nicht lesbar: ' + (e && e.message))
        }
        if (format === 'jpeg') {
            baseWarnings.push({ code: 'jpeg_recompress', when: 'changed' })
            const lost = ['exif', 'xmp', 'icc'].filter(k => jpeg[k])
            if (lost.length) baseWarnings.push({ code: 'metadata_lost', detail: lost.join(', '), when: 'changed' })
        } else if (format === 'webp') {
            baseWarnings.push({ code: webp.lossless ? 'webp_lossless_uncertain' : 'webp_recompress', when: 'changed' })
            const lost = ['exif', 'xmp', 'icc'].filter(k => webp[k])
            if (lost.length) baseWarnings.push({ code: 'metadata_lost', detail: lost.join(', '), when: 'changed' })
        } else {
            baseWarnings.push({ code: 'format_converted', detail: format, when: 'always' })
        }
    }

    const writeFormat = ['png', 'jpeg', 'webp'].includes(format) ? format : 'png'
    const history = createHistory()

    // Vorschau: verkleinerte Kopie, Maßstab gegenüber der vollen Auflösung
    const longest = Math.max(original.width, original.height)
    const scale = longest > previewMax ? previewMax / longest : 1
    const previewBase = scale === 1 ? original : resize(original, original.width * scale, original.height * scale)

    const cache = new Map([['', previewBase]])
    let fullCache = null // { key, image }

    let baseBytes = bytes
    let baseFormat = format
    let asPng = false
    let savedAsPng = false

    function remember(key, image) {
        cache.set(key, image)
        while (cache.size > CACHE_MAX) {
            for (const k of cache.keys()) {
                if (k !== '' && k !== history.key()) { cache.delete(k); break }
            }
        }
    }

    /** Vorschau nach den ersten `count` gültigen Operationen */
    function previewAt(count = history.count()) {
        const ops = history.ops()
        let n = count
        while (n > 0 && !cache.has(history.key(n))) n--
        let cur = cache.get(history.key(n))
        for (let i = n; i < count; i++) {
            cur = applyOp(cur, ops[i], scale)
            remember(history.key(i + 1), cur)
        }
        return cur
    }

    function size() {
        let s = { width: original.width, height: original.height }
        for (const op of history.ops()) s = outputSize(op, s.width, s.height)
        return s
    }

    function isDirty() {
        return history.isDirty() || asPng !== savedAsPng
    }

    function warnings() {
        const dirty = isDirty()
        const out = baseWarnings.filter(w => w.when === 'always' || dirty).map(({ when, ...w }) => w)
        if (asPng && format !== 'png') {
            // Bewusste PNG-Kopie: kein Qualitätsverlust durch Neukodieren mehr
            return out.filter(w => !['jpeg_recompress', 'webp_recompress', 'webp_lossless_uncertain'].includes(w.code))
        }
        return out
    }

    async function renderFull(onProgress) {
        const key = history.key()
        if (fullCache && fullCache.key === key) return fullCache.image
        const ops = history.ops()
        let image
        if (platform && platform.render) image = await platform.render(original, ops, onProgress)
        else if (ops.length > 1) image = await applyOpsAsync(original, ops, 1, onProgress)
        else image = applyOps(original, ops, 1, onProgress)
        fullCache = { key, image }
        return image
    }

    let lastSaved = null // { bytes, format } des zuletzt ausgelieferten Ergebnisses

    return {
        format,
        writeFormat,
        original: { width: original.width, height: original.height },
        /** Maßstab der Vorschau (Vorschaupixel je Pixel in voller Auflösung) */
        scale,
        history,
        size,
        previewAt,
        /** Vorschau des aktuellen Stands */
        preview: () => previewAt(),
        /** Vorschau des aktuellen Stands mit einer noch nicht übernommenen Operation */
        previewWith: op => applyOp(previewAt(), op, scale),
        push(op) {
            const stored = history.push(op)
            fullCache = null
            return stored
        },
        undo: () => history.undo(),
        redo: () => history.redo(),
        canUndo: () => history.canUndo(),
        canRedo: () => history.canRedo(),
        isDirty,
        warnings,
        /** Beim Speichern als PNG-Kopie ablegen (für JPEG/WebP verlustfrei) */
        setAsPng(flag) {
            asPng = !!flag && format !== 'png'
        },
        asPng: () => asPng,

        /**
         * Ergebnis als Bytes. Ohne Änderung: die Originalbytes, unverändert.
         *
         * @param {(done:number,total:number)=>void} [onProgress]
         * @returns {Promise<{ bytes: Uint8Array, ext?: string, warnings: object[] }>}
         *   `ext` nur, wenn das Format gegenüber der Quelle wechselt; `warnings`
         *   nennt Besonderheiten genau dieses Schreibvorgangs.
         */
        async getBytes(onProgress) {
            if (!isDirty()) {
                lastSaved = { bytes: baseBytes, format: baseFormat }
                return { bytes: baseBytes, ext: baseFormat !== format ? baseFormat : undefined, warnings: [] }
            }
            const image = await renderFull(onProgress)
            const target = asPng ? 'png' : writeFormat
            let out
            let extra = []
            if (target === 'png') {
                const r = encodePng(image, pngMeta)
                out = r.bytes
                extra = r.warnings
            } else {
                out = await platform.encode(image, MIME[target], target === 'jpeg' ? JPEG_QUALITY : WEBP_QUALITY)
            }
            lastSaved = { bytes: out, format: target }
            return { bytes: out, ext: target !== format ? target : undefined, warnings: extra }
        },

        /** Sind das die Bytes des aktuellen Ausgangsstands (z. B. nach dem Speichern erneut geladen)? */
        matchesBase(other) {
            if (other === baseBytes) return true
            if (!other || other.length !== baseBytes.length) return false
            for (let i = 0; i < other.length; i++) if (other[i] !== baseBytes[i]) return false
            return true
        },

        /** Der Rahmen hat das zuletzt gelieferte Ergebnis gespeichert: das ist jetzt der Stand „unverändert“ */
        markSaved() {
            if (lastSaved) {
                baseBytes = lastSaved.bytes
                baseFormat = lastSaved.format
            }
            history.markSaved()
            savedAsPng = asPng
        },
    }
}
