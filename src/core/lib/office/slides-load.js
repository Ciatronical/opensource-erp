// src/core/lib/office/slides-load.js
//
// Einstieg für die Präsentations-Editoren: wählt je nach Endung PPTX oder ODP.

import { OfficeError } from './package.js'
import { loadPptx } from './pptx.js'
import { loadOdp } from './odp.js'

/**
 * Präsentation laden.
 *
 * @param {Uint8Array} bytes Inhalt der Datei
 * @param {string} ext 'pptx' oder 'odp' (klein, ohne Punkt)
 * @returns {import('./slides-core.js').SlidesDocument}
 */
export function loadSlidesDocument(bytes, ext) {
    switch (String(ext).toLowerCase()) {
        case 'pptx': case 'pptm': case 'potx': return loadPptx(bytes)
        case 'odp': case 'otp': return loadOdp(bytes)
        default: throw new OfficeError('unsupported_format', 'Format wird nicht unterstützt: ' + ext)
    }
}

export { loadPptx, loadOdp }
export { SlidesDocument, FIELD_CHAR, BREAK_CHAR } from './slides-core.js'
