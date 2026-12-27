// src/core/lib/image/render-worker.js
//
// Web Worker: rechnet eine Operationsliste in voller Auflösung, damit die
// Oberfläche beim Speichern nicht einfriert.

import { applyOps } from './ops.js'

self.onmessage = event => {
    const { id, original, ops } = event.data
    try {
        const image = applyOps(original, ops, 1, (done, total) => self.postMessage({ id, progress: [done, total] }))
        self.postMessage({ id, image }, [image.data.buffer])
    } catch (e) {
        self.postMessage({ id, error: (e && e.message) || String(e) })
    }
}
