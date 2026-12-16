// tests/office/ui/szenarien.mjs
//
// Was der Oberflächentest je Dateiart tut: öffnen, mit Maus und Tastatur
// bearbeiten, speichern — und das gespeicherte Ergebnis mit den Bibliotheken
// und mit LibreOffice bzw. den PDF-Werkzeugen gegenprüfen.

import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { loadDocx } from '../../../src/core/lib/office/text-docx.js'
import { loadOdt } from '../../../src/core/lib/office/text-odt.js'
import { loadSheetDocument } from '../../../src/core/lib/office/sheet-load.js'
import { loadSlidesDocument } from '../../../src/core/lib/office/slides-load.js'
import { compareParts, hasLibreOffice, libreOfficeConvert } from '../helpers.mjs'

const KINDS = {
    docx: 'text', odt: 'text',
    xlsx: 'sheet', ods: 'sheet',
    pptx: 'slides', odp: 'slides',
    png: 'image', jpg: 'image', jpeg: 'image', webp: 'image', gif: 'image', bmp: 'image',
    pdf: 'pdf',
}
export const kindOf = (ext) => KINDS[ext] || null

const MARKER = 'QXZ4711'
const sleep = (ms) => new Promise((done) => setTimeout(done, ms))

// ─────────────────────────────── Helfer ───────────────────────────────

/** Mit einem Werkzeug außerhalb (pdftotext, identify …) auf eine Datei schauen */
function withFile(bytes, name, run) {
    const dir = mkdtempSync(join(tmpdir(), 'oserp-ui-test-'))
    try {
        const path = join(dir, name)
        writeFileSync(path, bytes)
        return run(path, dir)
    } finally {
        rmSync(dir, { recursive: true, force: true })
    }
}

const pdfText = (bytes) => withFile(bytes, 'a.pdf', (path) => execFileSync('pdftotext', [path, '-'], { stdio: 'pipe', maxBuffer: 256 * 1024 * 1024 }).toString('utf8'))

/** Text, wie LibreOffice die Datei druckt (ohne Leerraum: Umbrüche dürfen Wörter trennen) */
const printed = (bytes, ext) => pdfText(libreOfficeConvert(bytes, ext, 'pdf')).replace(/\s+/g, '')

/** Warten, bis der Editor da ist — oder der Rahmen meldet, dass er die Datei nicht öffnen kann */
async function waitForEditor(ctx, selector) {
    const { page } = ctx
    await page.waitForFunction((sel) => {
        const state = document.querySelector('.file-editor__state p')
        return !!document.querySelector(sel) || !!state
    }, { timeout: 60000 }, selector)
    const failed = await page.evaluate(() => document.querySelector('.file-editor__state p')?.innerText || '')
    if (failed) throw new Error('Editor meldet: ' + failed)
    const hints = await page.evaluate(() => [...document.querySelectorAll('.file-editor__warnings li')].map((li) => li.innerText.trim()))
    if (hints.length) ctx.step('Hinweise: ' + hints.join(' / '))
    // Ein Hinweis darf nie ein unübersetzter Schlüssel oder Code sein
    for (const hint of hints) assert.ok(/\s/.test(hint) && !hint.startsWith('FileEditor.'), 'Hinweis ohne Text: ' + hint)
}

/** Sichtbaren, benutzbaren Knopf suchen: nach Beschriftung, title oder aria-label */
async function findButton(page, label, scope = 'body') {
    return page.evaluateHandle((text, sel) => {
        const visible = (el) => el.getClientRects().length > 0
        const buttons = [...document.querySelectorAll(sel + ' button, ' + sel + ' .v-btn')].filter(visible)
        // Beschriftung, title oder aria-label; ein angehängtes Tastenkürzel („Rückgängig (Strg+Z)“) zählt mit
        const matches = (value) => !!value && (value.trim() === text || value.trim().startsWith(text + ' ('))
        return buttons.find((b) => matches(b.innerText) || matches(b.getAttribute('title')) || matches(b.getAttribute('aria-label'))) || null
    }, label, scope)
}

async function clickButton(ctx, label, scope) {
    // Die Oberfläche zeichnet nach einem Klick erst neu: kurz auf den Knopf warten
    let el = null
    for (let i = 0; i < 30 && !el; i++) {
        el = (await findButton(ctx.page, label, scope)).asElement()
        if (!el) await sleep(100)
    }
    assert.ok(el, 'Knopf nicht gefunden: ' + label)
    const disabled = await el.evaluate((b) => b.disabled || b.classList.contains('v-btn--disabled'))
    assert.ok(!disabled, 'Knopf ist ausgegraut: ' + label)
    await el.click()
    await sleep(120)
}

async function buttonState(page, label) {
    const handle = await findButton(page, label)
    const el = handle.asElement()
    if (!el) return 'fehlt'
    return (await el.evaluate((b) => b.disabled || b.classList.contains('v-btn--disabled'))) ? 'aus' : 'an'
}

/** Speichern über den Knopf im Kopf des Editors; wartet, bis der Stand auf dem Server liegt */
async function save(ctx) {
    const before = ctx.saves() + (ctx.copy() ? 1 : 0)
    assert.equal(await buttonState(ctx.page, 'Speichern'), 'an', '„Speichern“ ist nach der Änderung benutzbar')
    await clickButton(ctx, 'Speichern')
    const started = Date.now()
    while (ctx.saves() + (ctx.copy() ? 1 : 0) === before) {
        if (Date.now() - started > 60000) throw new Error('Speichern kam nicht beim Server an')
        const toast = await ctx.page.evaluate(() => window.__toasts().filter((item) => item.icon === 'error').map((item) => item.title + ' ' + item.text).join(' | '))
        if (toast) throw new Error('Fehlermeldung beim Speichern: ' + toast)
        await sleep(100)
    }
    await ctx.page.waitForFunction(() => [...document.querySelectorAll('.file-editor__head .v-chip')].some((chip) => chip.innerText.includes('Gespeichert')), { timeout: 15000 })
    assert.equal(await buttonState(ctx.page, 'Speichern'), 'aus', 'nach dem Speichern gibt es nichts mehr zu speichern')
    ctx.step('gespeichert')
}

/** Mitte eines Elements anklicken */
async function clickAt(page, handle, fx = 0.5, fy = 0.5, options = {}) {
    const box = await handle.boundingBox()
    assert.ok(box, 'Element ist nicht sichtbar')
    await page.mouse.click(box.x + box.width * fx, box.y + box.height * fy, options)
}

/** Mit der Maus ziehen (in Schritten, wie eine Hand) */
async function drag(page, from, to, steps = 12) {
    await page.mouse.move(from.x, from.y)
    await page.mouse.down()
    for (let i = 1; i <= steps; i++) await page.mouse.move(from.x + (to.x - from.x) * i / steps, from.y + (to.y - from.y) * i / steps)
    await page.mouse.up()
    await sleep(120)
}

function allText(node) {
    let text = ''
    for (const child of node.content || []) text += child.type === 'text' ? child.text : allText(child)
    return text
}

function findAll(node, type, found = []) {
    for (const child of node.content || []) {
        if (child.type === type) found.push(child)
        findAll(child, type, found)
    }
    return found
}

// ─────────────────────────────── Text ───────────────────────────────

async function textScenario(ctx) {
    const { page, ext, original } = ctx
    const open = ext === 'docx' ? loadDocx : loadOdt
    const before = open(original)
    await waitForEditor(ctx, '.text-editor__page .ProseMirror')
    await sleep(300)

    // Was die Bibliothek liest, steht auch auf dem Bildschirm
    const shown = await page.evaluate(() => document.querySelector('.text-editor__page .ProseMirror').innerText)
    const expected = findAll(before.content, 'paragraph').map((p) => allText(p).trim()).filter((text) => text.length > 3)
    const squeeze = (text) => text.replace(/\s+/g, '')
    const shownText = squeeze(shown)
    // Je Textstück prüfen: zwischen den Stücken eines Absatzes können Felder und Platzhalter stehen
    const pieces = findAll(before.content, 'paragraph').flatMap((p) => (p.content || []).filter((item) => item.type === 'text').map((item) => item.text.trim())).filter((text) => text.length > 3)
    const missing = pieces.filter((text) => !shownText.includes(squeeze(text)))
    assert.equal(missing.length, 0, 'Text fehlt in der Anzeige: ' + missing.slice(0, 3).join(' | '))
    ctx.step(`geöffnet: ${expected.length} Absätze mit Text, ${findAll(before.content, 'table').length} Tabellen, ${findAll(before.content, 'box').length} Textrahmen`)
    await ctx.shot('offen')
    assert.equal(await buttonState(page, 'Speichern'), 'aus', 'ohne Änderung ist nichts zu speichern')

    // 1. In den ersten Absatz mit Text klicken und tippen — in einem leeren
    //    Dokument (frisch angelegt über „Neues Textdokument") in den ersten Absatz
    const paragraph = await page.evaluateHandle(() => {
        const all = [...document.querySelectorAll('.text-editor__page .ProseMirror p, .text-editor__page .ProseMirror h1, .text-editor__page .ProseMirror h2, .text-editor__page .ProseMirror h3')]
            .filter((el) => !el.closest('[contenteditable="false"]'))
        return all.find((el) => el.innerText.trim().length > 3) || all[0] || null
    })
    assert.ok(paragraph.asElement(), 'kein Absatz zum Hineinklicken')
    await paragraph.asElement().evaluate((el) => el.scrollIntoView({ block: 'center' }))
    await clickAt(page, paragraph.asElement(), 0.5, 0.5)
    await page.keyboard.press('End')
    await page.keyboard.type(' ' + MARKER, { delay: 5 })
    ctx.step('getippt: ' + MARKER)

    // 2. Rückgängig und Wiederherstellen über die Knöpfe
    await clickButton(ctx, 'Rückgängig', '.text-editor__bar')
    let now = await page.evaluate(() => document.querySelector('.text-editor__page .ProseMirror').innerText)
    assert.ok(!now.includes(MARKER), 'Rückgängig nimmt die Eingabe zurück')
    await clickButton(ctx, 'Wiederherstellen', '.text-editor__bar')
    now = await page.evaluate(() => document.querySelector('.text-editor__page .ProseMirror').innerText)
    assert.ok(now.includes(MARKER), 'Wiederherstellen bringt sie zurück')

    // 3. Tabelle: Spalte rechts und Zeile darunter einfügen, neue Zellen beschriften
    let tableEdit = null
    const cell = await page.evaluateHandle(() => {
        for (const table of document.querySelectorAll('.text-editor__page .ProseMirror table')) {
            if (table.hasAttribute('data-fixed')) continue
            const cells = [...table.querySelectorAll('td, th')]
            if (cells.length < 2 || cells.some((c) => c.colSpan > 1 || c.rowSpan > 1)) continue
            return cells[0].querySelector('p') || cells[0]
        }
        return null
    })
    if (cell.asElement()) {
        await cell.asElement().evaluate((el) => el.scrollIntoView({ block: 'center' }))
        await clickAt(page, cell.asElement(), 0.5, 0.5)
        const size = () => page.evaluate(() => {
            const sel = window.getSelection()
            const table = (sel.anchorNode?.nodeType === 1 ? sel.anchorNode : sel.anchorNode?.parentElement)?.closest('table')
            return table ? [table.rows.length, table.rows[0].cells.length] : null
        })
        const start = await size()
        assert.ok(start, 'Cursor steht in der Tabelle')
        const debug = async (label) => {
            if (!process.env.UI_DEBUG) return
            ctx.step(label + ': ' + await page.evaluate(() => {
                const sel = window.getSelection()
                const node = sel.anchorNode?.nodeType === 1 ? sel.anchorNode : sel.anchorNode?.parentElement
                const table = node?.closest('table')
                const cellEl = node?.closest('td, th')
                return JSON.stringify({ aktiv: document.activeElement?.className?.slice(0, 40), zelle: cellEl ? [cellEl.parentElement.rowIndex, cellEl.cellIndex] : null, tabelle: table ? [...table.rows].map((r) => [...r.cells].map((c) => c.innerText.trim())) : null })
            }))
        }
        await debug('nach Klick')
        await clickButton(ctx, 'Spalte rechts', '.text-editor__bar')
        await debug('nach Spalte rechts')
        await page.keyboard.press('Tab')
        await debug('nach Tab')
        await page.keyboard.type('SPALTE' + MARKER, { delay: 5 })
        await debug('nach Tippen')
        await clickButton(ctx, 'Zeile darunter', '.text-editor__bar')
        await debug('nach Zeile darunter')
        await page.keyboard.press('ArrowDown')
        await page.keyboard.type('ZEILE' + MARKER, { delay: 5 })
        await debug('nach zweitem Tippen')
        const end = await size()
        assert.deepEqual(end, [start[0] + 1, start[1] + 1], 'Tabelle hat eine Zeile und eine Spalte mehr')
        tableEdit = { start, end }
        ctx.step(`Tabelle ${start[0]}×${start[1]} → ${end[0]}×${end[1]} (Spalte rechts, Zeile darunter)`)
    }
    await ctx.shot('bearbeitet')

    await save(ctx)

    // ── Gegenprüfung des gespeicherten Stands ──
    const saved = ctx.saved()
    const diff = compareParts(original, saved)
    const main = ext === 'docx' ? ['word/document.xml'] : ['content.xml', 'styles.xml']
    const foreign = [...diff.different, ...diff.added, ...diff.removed].filter((part) => !main.includes(part))
    assert.deepEqual(foreign, [], 'nur der Inhalt der Datei ist geändert')
    const after = open(saved)
    const afterText = findAll(after.content, 'paragraph').map((p) => allText(p))
    assert.ok(afterText.some((text) => text.endsWith(MARKER)), 'die Eingabe steht in der gespeicherten Datei')
    // Alle übrigen Absätze stehen noch da
    const afterSet = new Set(afterText.map((text) => squeeze(text)))
    const lost = expected.filter((text) => !afterSet.has(squeeze(text)) && !afterText.some((now2) => squeeze(now2).startsWith(squeeze(text))))
    assert.deepEqual(lost, [], 'kein Absatz ist verloren gegangen')
    if (tableEdit) {
        assert.ok(afterText.includes('SPALTE' + MARKER), 'neue Spalte ist gespeichert')
        assert.ok(afterText.includes('ZEILE' + MARKER), 'neue Zeile ist gespeichert')
    }
    assert.equal(findAll(after.content, 'box').length, findAll(before.content, 'box').length, 'Textrahmen sind erhalten')
    if (hasLibreOffice()) {
        const text = printed(saved, ext)
        assert.ok(text.includes(MARKER), 'LibreOffice zeigt die Eingabe')
        if (tableEdit) assert.ok(text.includes('SPALTE' + MARKER) && text.includes('ZEILE' + MARKER), 'LibreOffice zeigt die neuen Zellen')
        ctx.step('LibreOffice öffnet das Ergebnis und zeigt die Änderungen')
    }
}

// ───────────────────────────── Tabellen ─────────────────────────────

const colName = (col) => {
    let name = ''
    for (let n = col + 1; n > 0; n = Math.floor((n - 1) / 26)) name = String.fromCharCode(65 + (n - 1) % 26) + name
    return name
}

async function sheetScenario(ctx) {
    const { page, ext, original } = ctx
    await waitForEditor(ctx, '.sheet-editor__cells')
    await sleep(300)
    const before = loadSheetDocument(original, ext, { locale: 'de' })
    const activeName = await page.evaluate(() => document.querySelector('.sheet-editor__tab.is-active')?.innerText.trim() || '')
    const sheet = before.sheets.find((s) => s.name === activeName) || before.sheets[0]
    ctx.step(`geöffnet: ${before.sheets.length} Blatt/Blätter, angezeigt „${sheet.name}“ mit ${sheet.cells.size} Zellen`)
    await ctx.shot('offen')
    assert.equal(await buttonState(page, 'Speichern'), 'aus', 'ohne Änderung ist nichts zu speichern')

    // Was die Bibliothek liest, steht in den Zellen auf dem Bildschirm (erste sichtbare Texte)
    const shown = await page.evaluate(() => [...document.querySelectorAll('.sheet-editor__cell')].map((cell) => cell.innerText.trim()).filter(Boolean))
    const firstTexts = [...sheet.cells.values()].filter((cell) => typeof cell.v === 'string' && cell.v.trim() && !cell.f).slice(0, 3).map((cell) => cell.text ?? cell.v)
    if (firstTexts.length && shown.length) assert.ok(firstTexts.some((text) => shown.some((s) => s && String(text).startsWith(s.slice(0, 12)))), 'Zelltext steht in der Anzeige')

    if (sheet.readOnly) {
        ctx.step('Blatt ist geschützt: nur Ansicht geprüft')
        return
    }

    // Zwei freie Zellen nebeneinander im sichtbaren Bereich
    const inMerge = (row, col) => sheet.merges.some((m) => row >= m.row && row < m.row + m.rowSpan && col >= m.col && col < m.col + m.colSpan)
    // Die Zahl soll in eine Zelle ohne geerbtes Format (Datumsspalte u.ä.), sonst zeigt die Zelle sie zu Recht anders an
    const plain = (row, col) => !sheet.get(row, col)?.fmt && !before.adapter.cellBase?.(before, sheet, row, col)
    const free = (row, col) => !sheet.get(row, col)?.text && !sheet.get(row, col + 1)?.text && !sheet.get(row, col)?.f && !sheet.get(row, col + 1)?.f && !inMerge(row, col) && !inMerge(row, col + 1)
    let target = null
    for (const want of [plain, () => true]) {
        for (let row = 1; row < 14 && !target; row++) {
            for (let col = 0; col < 5 && !target; col++) {
                if (free(row, col) && want(row, col) && want(row, col + 1)) target = { row, col }
            }
        }
    }
    if (!target) target = { row: Math.min(sheet.maxRow + 1, 13), col: 0 }
    const ref = colName(target.col) + (target.row + 1)

    // Zelle anklicken: Schnittpunkt aus Spaltenkopf und Zeilenkopf
    const point = await page.evaluate((letter, number) => {
        const heads = [...document.querySelectorAll('.sheet-editor__head')]
        const col = heads.find((h) => !h.classList.contains('sheet-editor__head--row') && h.innerText.trim() === letter)
        const row = heads.find((h) => h.classList.contains('sheet-editor__head--row') && h.innerText.trim() === String(number))
        if (!col || !row) return null
        const c = col.getBoundingClientRect()
        const r = row.getBoundingClientRect()
        return { x: c.left + Math.min(c.width / 2, 30), y: r.top + r.height / 2, rowHead: { x: r.left + r.width / 2, y: r.top + r.height / 2 } }
    }, colName(target.col), target.row + 1)
    assert.ok(point, 'Zelle ' + ref + ' ist sichtbar')
    await page.mouse.click(point.x, point.y)
    await sleep(150)
    assert.equal(await page.evaluate(() => document.querySelector('.sheet-editor__name').innerText.trim()), ref, 'angeklickte Zelle ist ausgewählt')

    // Zahl tippen, mit Tab zur Nachbarzelle, dort eine Formel
    await page.keyboard.type('4711,25', { delay: 5 })
    await page.keyboard.press('Tab')
    await page.keyboard.type('=' + ref + '*2', { delay: 5 })
    await page.keyboard.press('Enter')
    await sleep(200)
    const cellText = () => page.evaluate(() => [...document.querySelectorAll('.sheet-editor__cell')].map((cell) => cell.innerText.trim()).filter(Boolean))
    let texts = await cellText()
    assert.ok(texts.some((text) => /^4\.?711,25/.test(text)), 'eingegebene Zahl wird angezeigt: ' + texts.slice(0, 8).join(' | '))
    assert.ok(texts.some((text) => /^9\.?422,50?/.test(text)), 'Formelergebnis 9422,5 wird angezeigt')
    ctx.step(`${ref} = 4711,25 und ${colName(target.col + 1)}${target.row + 1} = ${ref}*2 → 9422,5 angezeigt`)

    // Rückgängig / Wiederherstellen
    await clickButton(ctx, 'Rückgängig', '.sheet-editor__toolbar')
    texts = await cellText()
    assert.ok(!texts.some((text) => /^9\.?422,50?/.test(text)), 'Rückgängig nimmt die Formel zurück')
    await clickButton(ctx, 'Wiederherstellen', '.sheet-editor__toolbar')
    texts = await cellText()
    assert.ok(texts.some((text) => /^9\.?422,50?/.test(text)), 'Wiederherstellen bringt sie zurück')

    // Zeile darüber einfügen (über den Zeilenkopf) und Spalte links einfügen — sofern die Tabelle das zulässt
    let rowShift = 0
    let colShift = 0
    await page.mouse.click(point.rowHead.x, point.rowHead.y)
    await sleep(150)
    if (await buttonState(page, 'Zeile darüber einfügen') === 'an') {
        await clickButton(ctx, 'Zeile darüber einfügen', '.sheet-editor__toolbar')
        rowShift = 1
        await page.mouse.click(point.x, point.y)
        await sleep(100)
        if (await buttonState(page, 'Spalte links einfügen') === 'an') {
            await clickButton(ctx, 'Spalte links einfügen', '.sheet-editor__toolbar')
            colShift = 1
        }
        ctx.step(`Zeile darüber eingefügt${colShift ? ', Spalte links eingefügt' : ''}`)
    } else {
        const reason = await page.evaluate(() => document.querySelector('.sheet-editor__group')?.getAttribute('title') || '')
        ctx.step('Zeilen/Spalten einfügen ist hier gesperrt (Knöpfe ausgegraut)' + (reason ? ': ' + reason : ''))
    }
    await ctx.shot('bearbeitet')

    await save(ctx)

    // ── Gegenprüfung ──
    const saved = ctx.saved()
    const after = loadSheetDocument(saved, ext, { locale: 'de' })
    const sheetAfter = after.sheets[sheet.index]
    const row = target.row + rowShift
    const col = target.col + colShift
    assert.equal(sheetAfter.get(row, col)?.v, 4711.25, 'Zahl steht in der gespeicherten Datei')
    assert.equal(sheetAfter.get(row, col + 1)?.v, 9422.5, 'Formelergebnis steht in der gespeicherten Datei')
    assert.ok(sheetAfter.get(row, col + 1)?.f, 'die Formel ist als Formel gespeichert')
    // Alle bisherigen Zellen stehen mit gleichem Wert an ihrer (verschobenen) Stelle
    let moved = 0
    for (const [key, cell] of sheet.cells) {
        if (cell.v == null || cell.v === '') continue
        const r = Math.floor(key / 16384)
        const c = key % 16384
        const now = sheetAfter.get(r >= target.row ? r + rowShift : r, c >= target.col ? c + colShift : c)
        const same = now && (now.v === cell.v || (typeof cell.v === 'number' && typeof now.v === 'number' && Math.abs(now.v - cell.v) < 1e-9 * Math.max(1, Math.abs(cell.v))) || JSON.stringify(now.v) === JSON.stringify(cell.v))
        assert.ok(same, `Zelle ${colName(c)}${r + 1} hat ihren Wert behalten (${JSON.stringify(cell.v)} → ${JSON.stringify(now?.v)})`)
        moved++
    }
    ctx.step(`${moved} bestehende Zellen unverändert wiedergefunden`)
    if (hasLibreOffice() && sheet.index === 0) {
        const csv = libreOfficeConvert(saved, ext, 'csv').toString('utf8')
        assert.ok(/4\.?711[.,]25/.test(csv), 'LibreOffice zeigt die Zahl')
        assert.ok(/9\.?422[.,]5/.test(csv), 'LibreOffice rechnet die Formel zum selben Ergebnis')
        ctx.step('LibreOffice öffnet das Ergebnis: Zahl und Formelergebnis stimmen')
    }
}

// ─────────────────────────── Präsentationen ───────────────────────────

const slidesText = (doc) => doc.slides.map((slide) => slide.shapes.map((shape) => (shape.paragraphs || []).map((p) => p.text).join('\n')).join('\n')).join('\n')

async function slidesScenario(ctx) {
    const { page, ext, original } = ctx
    await waitForEditor(ctx, '.slides-canvas--interactive .slides-canvas__page')
    await sleep(400)
    const before = loadSlidesDocument(original, ext)
    ctx.step(`geöffnet: ${before.slides.length} Folien`)
    await ctx.shot('offen')
    assert.equal(await buttonState(page, 'Speichern'), 'aus', 'ohne Änderung ist nichts zu speichern')

    // In den ersten Text der Folie klicken und tippen
    const text = await page.evaluateHandle(() => [...document.querySelectorAll('.slides-canvas--interactive .slides-shape__text[contenteditable="true"]')].find((el) => el.innerText.trim().length > 1) || null)
    const hasText = !!text.asElement()
    if (hasText) {
        await clickAt(page, text.asElement(), 0.5, 0.5)
        await sleep(100)
        await clickAt(page, text.asElement(), 0.5, 0.5)
        await page.keyboard.down('Control')
        await page.keyboard.press('End')
        await page.keyboard.up('Control')
        await page.keyboard.type(' ' + MARKER, { delay: 5 })
        await page.keyboard.press('Escape')
        await sleep(200)
        ctx.step('in den Folientext getippt: ' + MARKER)
    } else {
        // Folie nur aus Bildern, Tabellen oder Diagrammen: dann wird nur das neue Textfeld geprüft
        ctx.step('erste Folie hat keinen Text zum Hineintippen')
    }

    // Neues Textfeld anlegen und beschriften
    if (await buttonState(page, 'Textfeld hinzufügen') === 'an') {
        await clickButton(ctx, 'Textfeld hinzufügen', '.slides-editor__toolbar')
        await sleep(200)
        await page.keyboard.type('FELD' + MARKER, { delay: 5 })
        await page.keyboard.press('Escape')
        await sleep(200)
        ctx.step('Textfeld hinzugefügt und beschriftet')
    }
    await ctx.shot('bearbeitet')
    await save(ctx)

    const saved = ctx.saved()
    const after = loadSlidesDocument(saved, ext)
    const textAfter = slidesText(after)
    assert.equal(after.slides.length, before.slides.length, 'gleiche Folienzahl')
    if (hasText) assert.ok(textAfter.includes(' ' + MARKER), 'die Eingabe steht in der gespeicherten Datei')
    assert.ok(textAfter.includes('FELD' + MARKER), 'das neue Textfeld ist gespeichert')
    // Die übrigen Folien sind unverändert
    for (let i = 1; i < before.slides.length; i++) {
        const one = (doc) => doc.slides[i].shapes.map((shape) => (shape.paragraphs || []).map((p) => p.text).join('\n')).join('\n')
        assert.equal(one(after), one(before), `Folie ${i + 1} ist unverändert`)
    }
    if (hasLibreOffice()) {
        const text2 = printed(saved, ext)
        assert.ok(text2.includes(MARKER) && text2.includes('FELD' + MARKER), 'LibreOffice zeigt die Änderungen')
        ctx.step('LibreOffice öffnet das Ergebnis und zeigt die Änderungen')
    }
}

// ─────────────────────────────── Bilder ───────────────────────────────

/** Bild im Browser dekodieren: Maße und Zahl der kräftig roten Pixel */
async function imageFacts(page, bytes) {
    return page.evaluate(async (base64) => {
        const raw = Uint8Array.from(atob(base64), (ch) => ch.charCodeAt(0))
        const bitmap = await createImageBitmap(new Blob([raw]))
        const canvas = new OffscreenCanvas(bitmap.width, bitmap.height)
        const g = canvas.getContext('2d')
        g.drawImage(bitmap, 0, 0)
        const data = g.getImageData(0, 0, bitmap.width, bitmap.height).data
        let red = 0
        for (let i = 0; i < data.length; i += 4) if (data[i] > 190 && data[i + 1] < 90 && data[i + 2] < 90 && data[i + 3] > 200) red++
        return { width: bitmap.width, height: bitmap.height, red }
    }, Buffer.from(bytes).toString('base64'))
}

const magic = (bytes) => (bytes[0] === 0x89 && bytes[1] === 0x50 ? 'png' : bytes[0] === 0xff && bytes[1] === 0xd8 ? 'jpeg' : bytes.slice(0, 4).toString('latin1') === 'RIFF' ? 'webp' : 'anderes')

async function imageScenario(ctx) {
    const { page, original } = ctx
    await waitForEditor(ctx, '.image-editor canvas')
    await page.waitForFunction(() => !!document.querySelector('.image-editor__info'), { timeout: 60000 })
    await sleep(300)
    const before = await imageFacts(page, original)
    ctx.step(`geöffnet: ${before.width} × ${before.height} Pixel (${magic(original)})`)
    await ctx.shot('offen')
    assert.equal(await buttonState(page, 'Speichern'), 'aus', 'ohne Änderung ist nichts zu speichern')

    // 1. Rechts drehen
    await clickButton(ctx, 'Rechts drehen', '.image-editor__bar')
    await sleep(400)
    const info = await page.evaluate(() => document.querySelector('.image-editor__info').innerText)
    assert.ok(info.includes(String(before.height)) && info.indexOf(String(before.height)) < info.lastIndexOf(String(before.width)), 'Maße nach dem Drehen getauscht: ' + info)

    // 2. Markieren: Pfeil und Kreis auf das Bild ziehen
    await clickButton(ctx, 'Markieren', '.image-editor__bar')
    await page.waitForSelector('.image-editor__mark', { timeout: 10000 })
    await sleep(200)
    const box = await (await page.$('.image-editor__mark')).boundingBox()
    const at = (fx, fy) => ({ x: box.x + box.width * fx, y: box.y + box.height * fy })
    await drag(page, at(0.25, 0.3), at(0.7, 0.6))
    const circle = (await findButton(page, 'Kreis', '.image-editor__options')).asElement()
    if (circle) {
        await circle.click()
        await sleep(100)
        await drag(page, at(0.2, 0.65), at(0.5, 0.9))
    }
    await ctx.shot('markiert')
    // Ein Strich zurück und wieder vor
    await clickButton(ctx, 'Rückgängig', '.image-editor__bar')
    await clickButton(ctx, 'Wiederherstellen', '.image-editor__bar')
    await clickButton(ctx, 'Fertig', '.image-editor__options')
    ctx.step('rechts gedreht, Pfeil und Kreis eingezeichnet')

    await save(ctx)
    const copy = ctx.copy()
    const saved = copy ? copy[1].bytes : ctx.saved()
    if (copy) ctx.step('als Kopie gespeichert: ' + copy[0])
    else assert.equal(magic(saved), magic(original), 'das Dateiformat bleibt')
    const after = await imageFacts(page, saved)
    assert.deepEqual([after.width, after.height], [before.height, before.width], 'gespeichertes Bild ist gedreht')
    assert.ok(after.red > before.red + Math.max(40, Math.round(Math.max(after.width, after.height) / 4)), `rote Markierung ist im gespeicherten Bild (${before.red} → ${after.red} rote Pixel)`)
    ctx.step(`gespeichert als ${magic(saved)}, ${after.width} × ${after.height} Pixel, Markierung enthalten`)
}

// ──────────────────────────────── PDF ────────────────────────────────

const pdfInfo = (bytes) => withFile(bytes, 'a.pdf', (path) => {
    const out = execFileSync('pdfinfo', ['-f', '1', '-l', '999', path], { stdio: 'pipe' }).toString('utf8')
    return {
        pages: Number(/^Pages:\s+(\d+)/m.exec(out)?.[1] || 0),
        rotations: [...out.matchAll(/^Page\s+(\d+) rot:\s+(\d+)/gm)].map((m) => Number(m[2])),
    }
})

/** Text je Seite */
const pdfPages = (bytes, count) => withFile(bytes, 'a.pdf', (path) => Array.from({ length: count }, (_, i) => execFileSync('pdftotext', ['-f', String(i + 1), '-l', String(i + 1), path, '-'], { stdio: 'pipe' }).toString('utf8').replace(/\s+/g, ' ').trim()))

async function pdfScenario(ctx) {
    const { page, original } = ctx
    await waitForEditor(ctx, '.pdf-page__canvas')
    await sleep(800)
    const before = pdfInfo(original)
    const textBefore = pdfPages(original, before.pages)
    const pagesShown = await page.evaluate(() => document.querySelectorAll('.pdf-editor__page').length)
    assert.equal(pagesShown, before.pages, 'alle Seiten werden angezeigt')
    ctx.step(`geöffnet: ${before.pages} Seite(n)`)
    await ctx.shot('offen')
    assert.equal(await buttonState(page, 'Speichern'), 'aus', 'ohne Änderung ist nichts zu speichern')
    // Die erste Seite ist gezeichnet (nicht leer)
    const painted = await page.evaluate(() => {
        const canvas = document.querySelector('.pdf-page__canvas')
        const data = canvas.getContext('2d').getImageData(0, 0, canvas.width, canvas.height).data
        let dark = 0
        for (let i = 0; i < data.length; i += 16) if (data[i + 3] > 0 && data[i] + data[i + 1] + data[i + 2] < 600) dark++
        return dark
    })
    assert.ok(painted > 20, 'die Seite ist gezeichnet')

    const marks = await page.$('.pdf-page__marks')
    const box = await marks.boundingBox()
    const height = Math.min(box.height, 700)
    const at = (fx, fy) => ({ x: box.x + box.width * fx, y: box.y + height * fy })

    // 1. Pfeil
    await clickButton(ctx, 'Pfeil', '.pdf-editor__bar')
    await drag(page, at(0.55, 0.15), at(0.8, 0.3))
    // 2. Abdecken
    await clickButton(ctx, 'Abdecken', '.pdf-editor__bar')
    await drag(page, at(0.6, 0.45), at(0.85, 0.55))
    // 3. Text
    await clickButton(ctx, 'Text', '.pdf-editor__bar')
    const spot = at(0.55, 0.7)
    await page.mouse.click(spot.x, spot.y)
    await sleep(200)
    await page.keyboard.type('Vermerk ' + MARKER, { delay: 5 })
    await page.keyboard.press('Enter')
    await sleep(200)
    ctx.step('Pfeil gezogen, Fläche abgedeckt, Text „Vermerk ' + MARKER + '“ gesetzt')
    // Rückgängig nimmt den Text zurück, Wiederherstellen bringt ihn wieder
    await clickButton(ctx, 'Rückgängig', '.pdf-editor__bar')
    await clickButton(ctx, 'Wiederherstellen', '.pdf-editor__bar')

    // 4. Seiten: erste Seite rechts drehen; bei mehreren Seiten die letzte löschen
    const rotate = await page.$('.pdf-editor__page [aria-label="Seite nach rechts drehen"]')
    await rotate.click()
    await sleep(500)
    let deleted = false
    if (before.pages > 1) {
        const buttons = await page.$$('.pdf-editor__page [aria-label="Seite löschen"]')
        await buttons[buttons.length - 1].evaluate((b) => b.scrollIntoView({ block: 'center' }))
        await buttons[buttons.length - 1].click()
        await sleep(500)
        deleted = true
        assert.equal(await page.evaluate(() => document.querySelectorAll('.pdf-editor__page').length), before.pages - 1, 'eine Seite weniger in der Anzeige')
    }
    ctx.step('Seite 1 nach rechts gedreht' + (deleted ? ', letzte Seite gelöscht' : ''))
    await page.evaluate(() => document.querySelector('.pdf-editor__stage').scrollTo(0, 0))
    await sleep(300)
    await ctx.shot('bearbeitet')

    await save(ctx)

    const saved = ctx.saved()
    const after = pdfInfo(saved)
    assert.equal(after.pages, before.pages - (deleted ? 1 : 0), 'Seitenzahl der gespeicherten Datei')
    assert.equal(after.rotations[0], ((before.rotations[0] || 0) + 90) % 360, 'Seite 1 ist in der Datei gedreht')
    const textAfter = pdfPages(saved, after.pages)
    assert.ok(textAfter[0].includes(MARKER), 'der Vermerk steht als Text auf Seite 1')
    // Der bisherige Text jeder verbliebenen Seite ist noch da
    const words = (text) => text.split(' ').filter((w) => w.length > 3)
    for (let i = 0; i < after.pages; i++) {
        const now = new Set(words(textAfter[i]))
        const lost = words(textBefore[i]).filter((w) => !now.has(w))
        assert.ok(lost.length <= words(textBefore[i]).length * 0.02, `Text von Seite ${i + 1} ist erhalten (fehlt: ${lost.slice(0, 5).join(', ')})`)
    }
    ctx.step(`gespeichert: ${after.pages} Seite(n), Seite 1 um 90° gedreht, Vermerk per pdftotext gefunden, vorhandener Text erhalten`)
}

export const SCENARIOS = { text: textScenario, sheet: sheetScenario, slides: slidesScenario, image: imageScenario, pdf: pdfScenario }
