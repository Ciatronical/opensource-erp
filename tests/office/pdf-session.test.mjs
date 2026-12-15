// tests/office/pdf-session.test.mjs
//
// Verlauf und Seitenmodell des PDF-Editors: Rückgängig/Wiederherstellen,
// „ungespeichert“, Seitenoperationen auf Originalseiten, Warnhinweise aus dem Modell.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { createPdfSession, buildModel } from '../../src/core/lib/pdf/session.js'
import { editWarnings } from '../../src/core/lib/pdf/warnings.js'
import { sanitizeText } from '../../src/core/lib/pdf/text.js'

const mark = (page) => ({ type: 'cover', page, a: { x: 0, y: 0 }, b: { x: 10, y: 10 }, color: '#000000' })

test('Verlauf: Rückgängig, Wiederherstellen, neue Operation verwirft den Wiederherstellen-Zweig', () => {
    const s = createPdfSession(2)
    assert.equal(s.isDirty(), false)
    s.push(mark(0)); s.push(mark(1)); s.push(mark(0))
    assert.equal(s.ops().length, 3)
    s.undo(); s.undo()
    assert.equal(s.ops().length, 1)
    s.push(mark(1))
    assert.equal(s.canRedo(), false)
    assert.equal(s.ops().length, 2)
})

test('ungespeichert: erst nach Änderung, nach markSaved wieder sauber, Rückgängig nach dem Speichern ist wieder ungespeichert', () => {
    const s = createPdfSession(2)
    s.push(mark(0))
    assert.equal(s.isDirty(), true)
    s.markSaved()
    assert.equal(s.isDirty(), false)
    s.undo()
    assert.equal(s.isDirty(), true)
    s.redo()
    assert.equal(s.isDirty(), false)
    s.undo()
    s.markSaved()
    s.push(mark(1)); s.undo()
    assert.equal(s.isDirty(), false)
})

test('leerer Text wird nicht aufgenommen', () => {
    const s = createPdfSession(1)
    assert.equal(s.push({ type: 'text', page: 0, x: 1, y: 1, size: 12, color: '#000000', text: '  \n ' }), null)
    assert.equal(s.ops().length, 0)
})

test('Seitenmodell: Operationen beziehen sich auf die Originalseite, auch nach Verschieben', () => {
    const m = buildModel(4, [
        { type: 'move', page: 3, dir: -1 }, // 0 1 3 2
        { type: 'rotate', page: 3, delta: 90 },
        { type: 'rotate', page: 3, delta: 90 },
        { type: 'rotate', page: 3, delta: -90 },
        mark(2),
        { type: 'delete', page: 0 }, // 1 3 2
        { type: 'move', page: 1, dir: 1 }, // 3 1 2... (1 rückt hinter 3? nein: 1 steht vor 3 → 3 1 2)
    ])
    assert.deepEqual(m.pages.map((p) => p.orig), [3, 1, 2])
    assert.equal(m.pages[0].rotate, 90)
    assert.equal(m.pages[2].marks.length, 1)
    assert.deepEqual(m.deleted, [0])
    assert.equal(m.identity, false)
})

test('Seitenmodell: Operationen auf gelöschte Seiten wirken nicht; die letzte Seite bleibt', () => {
    const m = buildModel(2, [{ type: 'delete', page: 0 }, mark(0), { type: 'rotate', page: 0, delta: 90 }, { type: 'delete', page: 1 }])
    assert.deepEqual(m.pages.map((p) => p.orig), [1])
    assert.equal(m.pages[0].marks.length, 0)
    assert.equal(m.covers, 0)
})

test('Seitenmodell: Drehung 4× = unverändert, Verschieben hin und zurück = unverändert', () => {
    const rotated = buildModel(2, [0, 1, 2, 3].map(() => ({ type: 'rotate', page: 0, delta: 90 })))
    assert.equal(rotated.identity, true)
    const moved = buildModel(2, [{ type: 'move', page: 0, dir: 1 }, { type: 'move', page: 0, dir: -1 }])
    assert.equal(moved.identity, true)
})

test('Warnhinweise aus dem Modell: Abdecken und nicht darstellbare Zeichen', () => {
    const m = buildModel(1, [mark(0), mark(0), { type: 'text', page: 0, x: 0, y: 0, size: 12, color: '#000000', text: 'Grüße ✓ 日本' }])
    assert.deepEqual(editWarnings(m), [{ code: 'cover_not_redaction', count: 2 }, { code: 'text_chars', count: 3 }])
    assert.deepEqual(editWarnings(buildModel(1, [])), [])
    assert.deepEqual(sanitizeText('a€b\tc'), { text: 'a€b    c', replaced: 0 })
})
