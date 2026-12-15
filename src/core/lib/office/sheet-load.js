// src/core/lib/office/sheet-load.js
//
// Einstieg für den Tabelleneditor: Datei öffnen (XLSX oder ODS) und als
// SheetDocument bereitstellen.

import { OfficeError } from './package.js'
import { SheetDocument } from './sheet-document.js'
import { createXlsxAdapter } from './xlsx.js'
import { createOdsAdapter } from './ods.js'

/**
 * Tabelle laden.
 *
 * @param {Uint8Array} bytes Inhalt der Datei
 * @param {string} ext 'xlsx' oder 'ods' (klein, ohne Punkt)
 * @param {{ locale?: string }} [options] locale: 'de' oder 'en' (Eingabe und Anzeige von Zahlen/Datum)
 * @returns {SheetDocument}
 */
export function loadSheetDocument(bytes, ext, options = {}) {
    if (ext === 'xlsx' || ext === 'xlsm') return new SheetDocument(createXlsxAdapter(bytes), options)
    if (ext === 'ods') return new SheetDocument(createOdsAdapter(bytes), options)
    throw new OfficeError('unsupported_format', 'Nur XLSX und ODS werden unterstützt: ' + ext)
}
