// src/core/lib/office/package.js
//
// Office-Dateien (DOCX, XLSX, PPTX, ODT, ODS, ODP) sind ZIP-Pakete aus vielen
// Einzelteilen. Die eingebauten Editoren ändern nur die Teile, die sie
// verstehen; alle anderen gehen Byte für Byte unverändert zurück ins Paket.
// Darauf beruht die Format-Treue: was der Editor nicht anfasst, kann er nicht
// beschädigen.
//
// Läuft im Browser und unter Node (Tests: tests/office/).

import { unzipSync, zipSync, strFromU8, strToU8 } from 'fflate'
import { parseXml, serializeXml } from './xml.js'

/**
 * Paket öffnen.
 *
 * @param {Uint8Array} bytes Inhalt der Datei
 * @returns {OfficePackage}
 */
export function openPackage(bytes) {
    let files
    try {
        files = unzipSync(bytes)
    } catch (err) {
        throw new OfficeError('not_a_package', 'Die Datei ist kein lesbares Office-Paket: ' + (err?.message || err))
    }
    return new OfficePackage(files)
}

/** Fehler mit festem Code; die Oberfläche übersetzt den Code (FileEditor.errors.<code>) */
export class OfficeError extends Error {
    constructor(code, message) {
        super(message || code)
        this.name = 'OfficeError'
        this.code = code
    }
}

export class OfficePackage {
    constructor(files) {
        /** Name → Uint8Array, in der Reihenfolge des Originals */
        this.files = new Map(Object.entries(files))
        /** Namen der Teile, die seit dem Öffnen geändert, ergänzt oder entfernt wurden */
        this.changed = new Set()
        this._xml = new Map()
    }

    has(name) {
        return this.files.has(name)
    }

    names() {
        return [...this.files.keys()]
    }

    /** Rohinhalt eines Teils (oder null) */
    read(name) {
        return this.files.get(name) || null
    }

    readText(name) {
        const data = this.files.get(name)
        return data ? strFromU8(data) : null
    }

    /**
     * Teil als XML-Dokument. Mehrfaches Lesen liefert dasselbe Objekt; nach
     * Änderungen daran markXmlChanged(name) aufrufen.
     */
    readXml(name) {
        if (this._xml.has(name)) return this._xml.get(name).doc
        const text = this.readText(name)
        if (text == null) return null
        const doc = parseXml(text)
        this._xml.set(name, { doc, text })
        return doc
    }

    /** Das über readXml geholte Dokument wurde geändert und gehört beim Speichern neu geschrieben */
    markXmlChanged(name) {
        if (!this._xml.has(name)) throw new Error('markXmlChanged: Teil nicht als XML geöffnet: ' + name)
        this.changed.add(name)
    }

    /** Teil neu anlegen oder ersetzen */
    write(name, data) {
        this.files.set(name, typeof data === 'string' ? strToU8(data) : data)
        this._xml.delete(name)
        this.changed.add(name)
    }

    remove(name) {
        if (this.files.delete(name)) {
            this._xml.delete(name)
            this.changed.add(name)
        }
    }

    /**
     * Paket wieder zusammensetzen. Unveränderte Teile behalten ihren Inhalt
     * Byte für Byte; nur geänderte XML-Teile werden neu geschrieben.
     *
     * @returns {Uint8Array}
     */
    save() {
        for (const name of this.changed) {
            const entry = this._xml.get(name)
            if (entry && this.files.has(name)) {
                this.files.set(name, strToU8(serializeXml(entry.doc, entry.text)))
            }
        }
        const out = {}
        // OpenDocument verlangt: "mimetype" zuerst und unkomprimiert
        if (this.files.has('mimetype')) out.mimetype = [this.files.get('mimetype'), { level: 0 }]
        for (const [name, data] of this.files) {
            if (name === 'mimetype') continue
            out[name] = [data, { level: name.endsWith('/') ? 0 : 6 }]
        }
        return zipSync(out)
    }
}
