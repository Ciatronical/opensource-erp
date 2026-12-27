// src/core/lib/office/text-common.js
//
// Gemeinsamer Teil von text-docx.js und text-odt.js: der Abgleich zwischen dem
// Dokument im Editor und dem XML der Datei.
//
// Grundsatz: Jeder Absatz im Editor weiß, aus welchem Absatz der Datei er
// stammt (src). Beim Speichern wird jeder Absatz mit seinem Stand beim Laden
// verglichen. Ist er gleich, bleibt sein XML unangetastet — mit allem, was der
// Editor daran nicht versteht. Nur geänderte Absätze werden neu geschrieben,
// neue aus ihrem Nachbarn abgeleitet, gelöschte entfernt.

/** Ganzzahliges Attribut eines Editor-Knotens (oder null) */
export function intAttr(node, name) {
    const value = node?.attrs?.[name]
    return Number.isInteger(value) ? value : null
}

/** Zeichenformat-Marke eines Textstücks: { run, link, bold, italic, underline, strike } */
export function readMarks(node) {
    const out = { rid: null, hid: null, bold: false, italic: false, underline: false, strike: false }
    for (const mark of node.marks || []) {
        if (mark.type === 'run') out.rid = Number.isInteger(mark.attrs?.rid) ? mark.attrs.rid : null
        else if (mark.type === 'link') out.hid = Number.isInteger(mark.attrs?.hid) ? mark.attrs.hid : null
        else if (mark.type in out) out[mark.type] = true
    }
    return out
}

/**
 * Kennzeichen des Inhalts eines Absatzes. Zwei Absätze mit gleichem Kennzeichen
 * ergeben dasselbe XML — unabhängig davon, wie der Editor den Text gerade in
 * Stücke teilt oder in welcher Reihenfolge er Marken aufzählt.
 */
export function inlineSignature(content) {
    const out = []
    let last = null
    for (const node of content || []) {
        if (node.type === 'text') {
            const marks = readMarks(node)
            const key = [marks.rid ?? '', marks.hid ?? '', +marks.bold, +marks.italic, +marks.underline, +marks.strike].join(',')
            if (last && last.key === key) {
                last.text += node.text
            } else {
                last = { key, text: node.text }
                out.push(last)
            }
        } else {
            last = null
            out.push(node.type === 'atom' ? { atom: intAttr(node, 'aid') } : { node: node.type })
        }
    }
    return JSON.stringify(out.map((piece) => (piece.key !== undefined ? [piece.key, piece.text] : piece)))
}

/** Kennzeichen eines Absatzes: Ausrichtung, Überschriftsebene, Inhalt */
export function paragraphSignature(node) {
    return (node.attrs?.align || 'left') + '|' + (node.attrs?.level || 0) + '|' + inlineSignature(node.content)
}

/** Textstück an den Inhalt eines Absatzes anhängen; gleich formatierte Nachbarn verschmelzen */
export function pushText(inline, text, marks) {
    if (!text) return
    const last = inline[inline.length - 1]
    if (last && last.type === 'text' && JSON.stringify(last.marks || []) === JSON.stringify(marks)) {
        last.text += text
        return
    }
    inline.push(marks.length ? { type: 'text', text, marks } : { type: 'text', text })
}

/** Marken eines Textstücks für den Editor aufbauen */
export function buildMarks({ rid = null, css = null, hid = null, href = '', bold = false, italic = false, underline = false, strike = false }) {
    const marks = []
    if (bold) marks.push({ type: 'bold' })
    if (italic) marks.push({ type: 'italic' })
    if (strike) marks.push({ type: 'strike' })
    if (underline) marks.push({ type: 'underline' })
    if (rid != null) marks.push({ type: 'run', attrs: { rid, css } })
    if (hid != null) marks.push({ type: 'link', attrs: { hid, href } })
    return marks
}

/**
 * Zustand eines gelesenen Dokuments, auf dem der Abgleich arbeitet.
 *
 *   blocks      src → { type, el, unit, container, sig, … }   Absätze, Tabellen, geschützte Abschnitte
 *   rows        Zeilenkennung → { el, table, cells: [{ el, container }] }
 *   containers  Kennung → [src …]   was in welchem Behälter liegt (Dokumentrumpf, Tabellenzelle), in Reihenfolge
 */
export function createState() {
    return {
        blocks: [],
        rows: [],
        /** Tabellenzellen: { el, container, row (Zeilenkennung), col (Spalte beim Laden) } */
        cells: [],
        /** Textrahmen: { el (Element, das die Absätze enthält), container, mirrors? } */
        boxes: [],
        claimedBoxes: new Set(),
        containers: new Map(),
        runs: [],
        atoms: [],
        links: [],
        claimed: new Set(),
        claimedRows: new Set(),
        emittedAnchors: new Set(),
        nextContainer: 0,
        dirty: false,
    }
}

/** Block im Zustand eintragen; liefert seine Kennung (src) */
export function addBlock(st, containerId, block) {
    const src = st.blocks.length
    st.blocks.push({ ...block, src, container: containerId })
    if (!st.containers.has(containerId)) st.containers.set(containerId, [])
    st.containers.get(containerId).push(src)
    return src
}

/** Neue Behälter-Kennung (für Tabellenzellen) */
export function newContainer(st) {
    const id = 'c' + (st.nextContainer++)
    st.containers.set(id, [])
    return id
}

/**
 * Inhalt eines Behälters (Dokumentrumpf oder Tabellenzelle) mit dem Editor
 * abgleichen.
 *
 * @param {Element} containerEl  XML-Element des Behälters
 * @param {string}  containerId  seine Kennung
 * @param {Array}   nodes        Blöcke aus dem Editor (JSON)
 * @param {Object}  st           Zustand (createState)
 * @param {Object}  ad           Format-Anpassung:
 *     paragraph(node, tpl, st, isNew) → Element       Absatz schreiben (tpl = Block, aus dem er stammt; darf fehlen)
 *     insert(el, tpl, cursor, containerEl, st) → Einheit   neues Element hinter cursor einhängen
 *     move(block, cursor, containerEl, st) → Einheit  vorhandenen Block hinter cursor umhängen
 *     remove(block, containerEl, st)                  Block entfernen
 *     syncTable(block, node, st)                      Tabelle abgleichen
 *     newTable(node, tplBlock, st) → Element          Tabelle neu schreiben
 * @param {Object}  [opts]
 * @param {Object}  [opts.fallback] Block, der neuen Absätzen als Vorlage dient, wenn der Behälter keinen eigenen hat
 */
export function syncBlocks(containerEl, containerId, nodes, st, ad, opts = {}) {
    const originals = st.containers.get(containerId) || []
    const position = new Map(originals.map((src, index) => [src, index]))
    const firstParagraph = originals.map((src) => st.blocks[src]).find((block) => block.type === 'paragraph')
    let cursor = null
    let lastPosition = -1
    let lastParagraph = null

    for (const node of nodes || []) {
        // Textrahmen sind vorab abgeglichen (syncBoxes); in der Datei hängen sie an ihrem Ankerabsatz
        if (node.type === 'box') continue
        const src = intAttr(node, 'src')
        const block = src != null && src >= 0 ? st.blocks[src] : null
        const sameKind = !!block && block.type === node.type
        const own = sameKind && !st.claimed.has(src) && block.container === containerId

        if (own) {
            st.claimed.add(src)
            if (node.type === 'paragraph') {
                if (paragraphSignature(node) !== block.sig) {
                    const fresh = ad.paragraph(node, block, st, false)
                    block.el.parentNode.replaceChild(fresh, block.el)
                    if (block.unit === block.el) block.unit = fresh
                    block.el = fresh
                    st.dirty = true
                }
                lastParagraph = block
            } else if (node.type === 'table') {
                ad.syncTable(block, node, st)
            }
            // Reihenfolge: steht der Block jetzt weiter vorn als ein bereits gesetzter, wurde er verschoben
            const pos = position.get(src)
            if (pos < lastPosition) {
                block.unit = ad.move(block, cursor, containerEl, st)
                st.dirty = true
            } else {
                lastPosition = pos
            }
            cursor = block.unit
            continue
        }

        // Leerer Platzhalter-Absatz (src −1) eines Behälters ohne Absatz: steht nur im Editor
        if (src === -1 && node.type === 'paragraph' && !(node.content || []).length) continue

        // Neuer Block: kopiert, geteilt, eingefügt oder aus einem anderen Behälter hierher verschoben
        let el = null
        let tpl = null
        if (node.type === 'paragraph') {
            tpl = sameKind ? block : (lastParagraph || firstParagraph || opts.fallback || null)
            el = ad.paragraph(node, tpl, st, true)
            if (tpl) lastParagraph = tpl
        } else if (node.type === 'table') {
            el = ad.newTable(node, sameKind ? block : null, st)
        } else if (node.type === 'locked' && sameKind) {
            el = block.el.cloneNode(true)
        }
        if (!el) continue
        cursor = ad.insert(el, tpl, cursor, containerEl, st)
        st.dirty = true
    }

    for (const src of originals) {
        if (st.claimed.has(src)) continue
        ad.remove(st.blocks[src], containerEl, st)
        st.dirty = true
    }
}

/** Textrahmen im Zustand eintragen; liefert seine Kennung (src des Rahmens im Editor) */
export function addBox(st, box) {
    st.boxes.push(box)
    return st.boxes.length - 1
}

/**
 * Inhalt aller Textrahmen abgleichen — vor dem übrigen Dokument, innere Rahmen
 * zuerst. Der Rahmen selbst steht in der Datei als erhaltenes Stück in seinem
 * Ankerabsatz; wird dieser Absatz später neu geschrieben, nimmt er den Rahmen
 * samt dem hier schon geänderten Inhalt mit.
 *
 * @param {Array}  nodes Blöcke aus dem Editor (JSON), beliebig tief
 * @param {Object} st    Zustand
 * @param {Object} ad    Format-Anpassung (wie syncBlocks); optional boxSynced(box, st)
 * @returns {boolean} ob sich in einem der Rahmen etwas geändert hat
 */
export function syncBoxes(nodes, st, ad) {
    let changed = false
    for (const node of nodes || []) {
        const inner = node.content ? syncBoxes(node.content, st, ad) : false
        changed = changed || inner
        if (node.type !== 'box') continue
        const id = intAttr(node, 'src')
        const box = id != null ? st.boxes[id] : null
        if (!box || st.claimedBoxes.has(id)) continue
        st.claimedBoxes.add(id)
        const before = st.dirty
        st.dirty = false
        syncBlocks(box.el, box.container, node.content, st, ad)
        const own = st.dirty
        // Auch wenn nur ein innerer Rahmen geändert ist: Abbilder des äußeren (Ersatzdarstellung) nachziehen
        if ((own || inner) && ad.boxSynced) ad.boxSynced(box, st)
        st.dirty = own || before
        changed = changed || own
    }
    return changed
}

/** Zelle im Zustand eintragen; liefert ihre Kennung (src der Zelle im Editor) */
export function addCell(st, cell) {
    st.cells.push(cell)
    return st.cells.length - 1
}

/**
 * Hat der Editor Spalten eingefügt oder gelöscht? Liefert dann die neue
 * Spaltenfolge: je Spalte die Nummer der ursprünglichen Spalte oder null für
 * eine neue. Sonst null — dann gehören die Zellen wie bisher der Reihe nach
 * zu den Zellen der Datei.
 *
 * Spalten ändern sich nur in schlichten Tabellen (keine verbundenen Zellen,
 * `block.simple`) und nur, wenn alle bestehenden Zeilen dieselbe Änderung
 * zeigen; alles andere wäre keine Spaltenänderung, sondern ein Durcheinander,
 * das die Datei nicht abbilden kann.
 */
function planColumns(block, node, st, ad) {
    if (!block.simple || !ad.syncColumns) return null
    let plan = null
    const seen = new Set()
    for (const rowNode of node.content || []) {
        const id = intAttr(rowNode, 'src')
        const row = id != null ? st.rows[id] : null
        if (!row || row.table !== block.src || seen.has(id)) continue
        seen.add(id)
        const cells = rowNode.content || []
        if (cells.some((cell) => (Number(cell.attrs?.colspan) || 1) > 1 || (Number(cell.attrs?.rowspan) || 1) > 1)) return null
        let map = cells.map((cell) => {
            const cellId = intAttr(cell, 'src')
            const known = cellId != null ? st.cells[cellId] : null
            return known && known.row === id ? known.col : null
        })
        // Zellen ohne Herkunft, aber in gleicher Zahl: unverändert (der Reihe nach)
        if (map.every((col) => col == null)) {
            if (cells.length !== row.cells.length) return null
            map = cells.map((_, index) => index)
        }
        // Dieselbe Zelle zweimal oder in anderer Reihenfolge (Einfügen aus der Zwischenablage): keine Spaltenänderung
        const kept = map.filter((col) => col != null)
        if (kept.some((col, index) => index > 0 && col <= kept[index - 1])) return null
        const key = map.join(',')
        if (plan && plan.key !== key) return null
        plan = { key, map }
    }
    if (!plan || !plan.map.length) return null
    const { map } = plan
    if (map.length === block.cols && map.every((col, index) => col === index)) return null
    return map
}

/** Zellen einer bestehenden Zeile nach der neuen Spaltenfolge abgleichen */
function syncCells(row, rowNode, map, st, ad) {
    const old = row.cells
    const cells = rowNode.content || []
    const next = []
    let cursor = null
    map.forEach((col, index) => {
        if (col != null) {
            const cell = old[col]
            syncBlocks(cell.el, cell.container, cells[index].content, st, ad)
            next.push(cell)
            cursor = cell.el
            return
        }
        // Neue Zelle: sieht aus wie die Nachbarzelle links, sonst wie die rechts
        const left = map.slice(0, index).reverse().find((c) => c != null)
        const right = map.slice(index + 1).find((c) => c != null)
        const made = ad.newCell(cells[index], old[left ?? right ?? 0] || null, st)
        ad.insertCell(made.el, cursor, row, st)
        next.push(made)
        cursor = made.el
    })
    for (const cell of old) {
        if (!next.includes(cell)) ad.removeCell(cell, row, st)
    }
    row.cells = next
}

/**
 * Zeilen (und Spalten) einer Tabelle abgleichen. Ohne Spaltenänderung gehören
 * die Zellen einer Zeile der Reihe nach zu den Zellen der Datei.
 *
 * @param {Object} block Tabellenblock ({ el, rows: [Zeilenkennung …], simple, cols })
 * @param {Object} node  Tabelle aus dem Editor
 * @param {Object} ad    Format-Anpassung, zusätzlich:
 *     newRow(node, tplRow, st) → Element             Zeile aus einer Vorlagezeile neu schreiben
 *     insertRow(rowEl, cursorRowEl, block, st)       Zeile hinter cursor (oder als erste) einhängen
 *     removeRow(row, st)                             Zeile entfernen
 *   und für Spalten (alle vier oder keine):
 *     newCell(node, tplCell, st) → { el, container } Zelle aus einer Vorlagezelle neu schreiben
 *     insertCell(cellEl, cursorCellEl, row, st)      Zelle hinter cursor (oder als erste) einhängen
 *     removeCell(cell, row, st)                      Zelle entfernen
 *     syncColumns(block, map, st)                    Spaltenraster und -breiten der Tabelle anpassen
 */
export function syncRows(block, node, st, ad) {
    const columns = planColumns(block, node, st, ad)
    const position = new Map(block.rows.map((id, index) => [id, index]))
    let cursor = null
    let lastPosition = -1
    let lastRow = null

    for (const rowNode of node.content || []) {
        const id = intAttr(rowNode, 'src')
        const row = id != null ? st.rows[id] : null
        const own = !!row && row.table === block.src && !st.claimedRows.has(id)

        if (own) {
            st.claimedRows.add(id)
            const cells = rowNode.content || []
            if (columns) {
                syncCells(row, rowNode, columns, st, ad)
            } else {
                row.cells.forEach((cell, index) => {
                    // Zellen, die der Editor nicht mehr hat, bleiben wie sie sind
                    if (cells[index]) syncBlocks(cell.el, cell.container, cells[index].content, st, ad)
                })
            }
            const pos = position.get(id)
            if (pos < lastPosition) {
                ad.insertRow(row.el, cursor, block, st)
                st.dirty = true
            } else {
                lastPosition = pos
            }
            cursor = row.el
            lastRow = row
            continue
        }

        const tpl = (row && row.table === block.src ? row : null) || lastRow || st.rows[block.rows[0]] || null
        const el = ad.newRow(rowNode, tpl, st)
        ad.insertRow(el, cursor, block, st)
        cursor = el
        st.dirty = true
    }

    for (const id of block.rows) {
        if (st.claimedRows.has(id)) continue
        ad.removeRow(st.rows[id], st)
        st.dirty = true
    }

    // Zuletzt das Spaltenraster: dann stehen alle Zeilen (auch neue) schon in der neuen Form da
    if (columns) {
        ad.syncColumns(block, columns, st)
        block.cols = columns.length
        st.dirty = true
    }
}

/** Länge mit Einheit (ODF: "2.5cm", "1in", "12pt") in Millimeter */
export function lengthToMm(value) {
    const match = /^(-?[\d.]+)\s*(mm|cm|in|pt|pc|px)?$/.exec(String(value || '').trim())
    if (!match) return null
    const n = parseFloat(match[1])
    switch (match[2]) {
        case 'cm': return n * 10
        case 'in': return n * 25.4
        case 'pt': return n * 25.4 / 72
        case 'pc': return n * 25.4 / 6
        case 'px': return n * 25.4 / 96
        default: return n
    }
}

/** Dateiendung eines Bildes → MIME-Typ, den der Browser anzeigen kann (sonst null) */
export function imageMime(path) {
    const ext = String(path).split('.').pop().toLowerCase()
    return {
        png: 'image/png', jpg: 'image/jpeg', jpeg: 'image/jpeg', gif: 'image/gif',
        bmp: 'image/bmp', webp: 'image/webp', svg: 'image/svg+xml',
    }[ext] || null
}

/** Warnungen zählen: { code → count } → [{ code, count }] in fester Reihenfolge */
export function warningList(counts) {
    return Object.entries(counts)
        .filter(([, count]) => count > 0)
        .map(([code, count]) => ({ code, count }))
}
