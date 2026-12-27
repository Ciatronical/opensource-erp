// tests/office/kernel.test.mjs
//
// Der gemeinsame Kern: jedes echte Paket lässt sich öffnen und wieder
// speichern, ohne dass sich ein Teil ändert.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { openPackage } from '../../src/core/lib/office/package.js'
import { fixtures, load, compareParts } from './helpers.mjs'

for (const ext of ['docx', 'xlsx', 'pptx', 'odt', 'ods', 'odp']) {
    for (const file of fixtures(ext)) {
        test(`Paket unverändert: ${file.source}/${file.name}`, () => {
            const bytes = load(file.path)
            const saved = openPackage(bytes).save()
            const diff = compareParts(bytes, saved)
            assert.deepEqual([diff.equivalent, diff.different, diff.added, diff.removed], [[], [], [], []])
            assert.deepEqual(openPackage(saved).names(), openPackage(bytes).names(), 'Reihenfolge der Teile')
        })

        test(`XML-Rundlauf gleichwertig: ${file.source}/${file.name}`, () => {
            const bytes = load(file.path)
            const pkg = openPackage(bytes)
            for (const name of pkg.names()) {
                if (!/\.(xml|rels)$/i.test(name) || !pkg.readText(name).trim()) continue
                pkg.readXml(name)
                pkg.markXmlChanged(name)
            }
            const diff = compareParts(bytes, pkg.save())
            assert.deepEqual([diff.different, diff.added, diff.removed], [[], [], []])
        })
    }
}

test('OpenDocument: mimetype steht vorn und ist unkomprimiert', () => {
    for (const file of fixtures('odt')) {
        const saved = openPackage(load(file.path)).save()
        // Lokaler Dateikopf: Signatur, dann bei Byte 8 das Verfahren (0 = gespeichert), Name ab Byte 30
        assert.equal(saved[8] | (saved[9] << 8), 0, file.name)
        assert.equal(Buffer.from(saved.subarray(30, 38)).toString(), 'mimetype', file.name)
    }
})
