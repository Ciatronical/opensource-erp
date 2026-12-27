<!-- src/core/components/filemanager/editor/sheet-editor.vue -->
<!--
    Tabellen (XLSX und ODS) im Dateimanager bearbeiten, ohne Server-Dienst.

    Der Baustein liest die Datei in das Modell aus src/core/lib/office/sheet-document.js
    und schreibt beim Speichern nur die Zellen zurück, die der Benutzer angefasst hat;
    alles andere in der Datei (Formatvorlagen, Diagramme, Pivot-Tabellen, weitere Blätter …)
    bleibt unverändert.

    Vertrag mit dem Rahmen:
    - Props: bytes (Uint8Array), name, ext ('xlsx' | 'ods'), readOnly
    - Emits: dirty (Boolean), warnings (Array { code, count?, detail? }), failed (Error)
    - expose: getBytes() → { bytes }, markSaved()
-->
<template>
    <div class="sheet-editor">
        <div class="sheet-editor__toolbar">
            <v-btn icon size="small" variant="text" :disabled="!canEdit || !canUndo" :aria-label="t('FileEditor.sheet.undo')" @click="undo">
                <v-icon>mdi-undo</v-icon>
                <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.sheet.undo') }}</v-tooltip>
            </v-btn>
            <v-btn icon size="small" variant="text" :disabled="!canEdit || !canRedo" :aria-label="t('FileEditor.sheet.redo')" @click="redo">
                <v-icon>mdi-redo</v-icon>
                <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.sheet.redo') }}</v-tooltip>
            </v-btn>
            <span v-if="!readOnly" class="sheet-editor__group" role="group" :aria-label="t('FileEditor.sheet.structure.menuLabel')">
                <v-btn
                    v-for="b in structureButtons"
                    :key="b.kind"
                    icon
                    size="small"
                    variant="text"
                    :disabled="!canStructure"
                    :aria-label="b.label"
                    @click="structure(b.kind)"
                >
                    <v-icon>{{ b.icon }}</v-icon>
                    <v-tooltip activator="parent" location="bottom">{{ structureBlockText || b.label }}</v-tooltip>
                </v-btn>
            </span>
            <span class="sheet-editor__name">{{ selectionName }}</span>
            <v-icon size="small" class="sheet-editor__fx">mdi-function-variant</v-icon>
            <input
                class="sheet-editor__bar"
                type="text"
                spellcheck="false"
                autocomplete="off"
                :value="barText"
                :disabled="!canEdit"
                :placeholder="t('FileEditor.sheet.formulaBar')"
                @focus="onBarFocus"
                @blur="onBarBlur"
                @input="onBarInput"
                @keydown.enter.prevent="commitEdit(1, 0)"
                @keydown.esc.prevent="cancelEdit"
            >
            <v-chip v-if="!canEdit" size="small" variant="tonal" prepend-icon="mdi-lock-outline">
                {{ sheetLocked ? t('FileEditor.sheet.protectedSheet') : t('FileEditor.sheet.readOnly') }}
            </v-chip>
            <v-chip v-if="staleCount" size="small" variant="tonal" prepend-icon="mdi-alert-outline">
                {{ t('FileEditor.sheet.staleCells', { count: staleCount }) }}
            </v-chip>
        </div>

        <div v-if="loadError" class="sheet-editor__failed">{{ t('FileEditor.sheet.loadFailed') }}</div>

        <div
            v-else
            ref="scroller"
            class="sheet-editor__scroller"
            tabindex="0"
            @scroll.passive="onScroll"
            @keydown="onKeydown"
            @copy="onCopy"
            @cut="onCut"
            @paste="onPaste"
        >
            <div v-if="sheet" class="sheet-editor__inner" :style="{ width: innerWidth + 'px', height: innerHeight + 'px' }">
                <div class="sheet-editor__colheads" :style="{ height: HEADER_H + 'px', width: innerWidth + 'px' }">
                    <div class="sheet-editor__corner" :style="{ width: rowHeaderW + 'px' }" @mousedown.stop.prevent="selectAll" />
                    <div
                        v-for="h in colHeads"
                        :key="h.index"
                        class="sheet-editor__head"
                        :class="{ 'is-selected': h.selected }"
                        :style="{ left: h.left + 'px', width: h.width + 'px' }"
                        @mousedown.stop.prevent="selectColumn(h.index, $event)"
                        @contextmenu.prevent.stop="openMenu('col', h.index, $event)"
                    >{{ h.label }}</div>
                </div>
                <div class="sheet-editor__rowheads" :style="{ width: rowHeaderW + 'px' }">
                    <div
                        v-for="h in rowHeads"
                        :key="h.index"
                        class="sheet-editor__head sheet-editor__head--row"
                        :class="{ 'is-selected': h.selected }"
                        :style="{ top: h.top + 'px', height: h.height + 'px' }"
                        @mousedown.stop.prevent="selectRow(h.index, $event)"
                        @contextmenu.prevent.stop="openMenu('row', h.index, $event)"
                    >{{ h.label }}</div>
                </div>
                <div
                    ref="cellsLayer"
                    class="sheet-editor__cells"
                    :style="{ left: rowHeaderW + 'px', top: HEADER_H + 'px', width: colsTotal + 'px', height: rowsTotal + 'px' }"
                    @mousedown="onCellsMouseDown"
                    @dblclick="onCellsDoubleClick"
                >
                    <div
                        v-for="c in cells"
                        :key="c.key"
                        class="sheet-editor__cell"
                        :class="c.cls"
                        :style="c.style"
                        :title="c.title"
                    >{{ c.text }}</div>
                    <div v-if="selectionStyle" class="sheet-editor__selection" :style="selectionStyle" />
                    <div class="sheet-editor__active" :style="activeStyle" />
                    <input
                        v-if="editing && editing.from === 'cell'"
                        ref="editor"
                        v-model="editing.text"
                        class="sheet-editor__editor"
                        :style="activeStyle"
                        type="text"
                        spellcheck="false"
                        autocomplete="off"
                        @keydown.stop="onEditorKeydown"
                        @blur="onEditorBlur"
                    >
                </div>
            </div>
        </div>

        <div
            v-if="menu"
            class="sheet-editor__menu"
            role="menu"
            :style="{ left: menu.x + 'px', top: menu.y + 'px' }"
            @mousedown.stop
            @contextmenu.prevent.stop
        >
            <div v-if="structureBlockText" class="sheet-editor__menu-note">{{ t('FileEditor.sheet.structure.blockedPrefix', { reason: structureBlockText }) }}</div>
            <button
                v-for="b in menuButtons"
                :key="b.kind"
                type="button"
                role="menuitem"
                class="sheet-editor__menu-item"
                :disabled="!canStructure"
                @click="structure(b.kind)"
            >
                <v-icon size="small">{{ b.icon }}</v-icon>
                <span>{{ b.label }}</span>
            </button>
        </div>

        <div class="sheet-editor__tabs" role="tablist">
            <button
                v-for="s in visibleSheets"
                :key="s.index"
                type="button"
                role="tab"
                class="sheet-editor__tab"
                :class="{ 'is-active': s.index === sheetIndex }"
                :aria-selected="s.index === sheetIndex"
                @click="selectSheet(s.index)"
            >
                <v-icon v-if="s.readOnly" size="x-small">mdi-lock-outline</v-icon>
                {{ s.name }}
            </button>
        </div>
    </div>
</template>

<script>
import { computed, markRaw, nextTick, onBeforeUnmount, onMounted, ref, shallowRef, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import { loadSheetDocument } from '@/core/lib/office/sheet-load.js'
import { Axis } from '@/core/lib/office/sheet-axis.js'
import { colName, shiftFormula, cellName } from '@/core/lib/office/sheet-formula.js'
import { isError } from '@/core/lib/office/sheet-format.js'

/** Höhe der Spaltenköpfe in Pixeln */
const HEADER_H = 24
/** Zusätzliche leere Zeilen und Spalten hinter dem benutzten Bereich, damit man Daten ergänzen kann */
const EXTRA_ROWS = 100
const EXTRA_COLS = 10
const MIN_ROWS = 200
const MIN_COLS = 26
const MAX_ROWS = 1048576
const MAX_COLS = 16384
/** Zellen außerhalb des sichtbaren Bereichs, die zusätzlich gezeichnet werden */
const OVERSCAN = 2

/** Text mit Tabulatoren und Zeilenumbrüchen (Excel/LibreOffice) → Zeilen von Zellen */
function parseTabular(text) {
    const rows = []
    let row = []
    let cell = ''
    let quoted = false
    let i = 0
    const src = text.replace(/\r\n/g, '\n').replace(/\r/g, '\n')
    while (i < src.length) {
        const ch = src[i]
        if (quoted) {
            if (ch === '"') {
                if (src[i + 1] === '"') { cell += '"'; i += 2; continue }
                quoted = false
            } else {
                cell += ch
            }
        } else if (ch === '"' && cell === '') {
            quoted = true
        } else if (ch === '\t') {
            row.push(cell); cell = ''
        } else if (ch === '\n') {
            row.push(cell); rows.push(row); row = []; cell = ''
        } else {
            cell += ch
        }
        i++
    }
    if (cell !== '' || row.length) { row.push(cell); rows.push(row) }
    return rows
}

function quoteCell(text) {
    return /[\t\n\r"]/.test(text) ? '"' + text.replace(/"/g, '""') + '"' : text
}

export default {
    name: 'SheetEditor',
    props: {
        bytes: { type: Uint8Array, required: true },
        name: { type: String, default: '' },
        ext: { type: String, default: 'xlsx' },
        readOnly: { type: Boolean, default: false },
    },
    emits: ['dirty', 'warnings', 'failed'],
    setup(props, { emit, expose }) {
        const { t, te, locale } = useI18n()

        // Das Modell ist groß und ändert sich laufend: nicht reaktiv machen, sondern über "tick" neu zeichnen
        const doc = shallowRef(null)
        const tick = ref(0)
        const loadError = ref(false)
        const sheetIndex = ref(0)
        const scroller = ref(null)
        const cellsLayer = ref(null)
        const editor = ref(null)

        const scrollTop = ref(0)
        const scrollLeft = ref(0)
        const viewW = ref(800)
        const viewH = ref(500)

        const active = ref({ row: 0, col: 0 })
        const focus = ref({ row: 0, col: 0 })
        const editing = ref(null)
        let internalClip = null
        let dragging = false

        let version = 0
        let savedVersion = 0
        const dirty = ref(false)
        let lastWarnings = ''

        const bump = () => { tick.value++ }
        /** Kontextmenü an den Zeilen-/Spaltenköpfen: { axis: 'row' | 'col', x, y } */
        const menu = ref(null)

        const sheet = computed(() => { tick.value; return doc.value?.sheets[sheetIndex.value] || null })
        const visibleSheets = computed(() => { tick.value; return (doc.value?.sheets || []).filter((s) => !s.hidden) })
        const sheetLocked = computed(() => !!sheet.value?.readOnly)
        const canEdit = computed(() => !props.readOnly && !!sheet.value && !sheet.value.readOnly)
        const canUndo = computed(() => { tick.value; return !!doc.value?.canUndo })
        const canRedo = computed(() => { tick.value; return !!doc.value?.canRedo })

        // ─────────────────── Zeilen und Spalten einfügen / löschen ───────────────────

        /** Warum an diesem Blatt keine Zeilen/Spalten eingefügt oder gelöscht werden können (oder null) */
        const structureBlock = computed(() => {
            tick.value
            if (!doc.value || !sheet.value) return null
            if (props.readOnly) return { code: 'readOnly' }
            return doc.value.structureProblem(sheetIndex.value)
        })
        const canStructure = computed(() => !!sheet.value && !structureBlock.value)
        const structureBlockText = computed(() => {
            const b = structureBlock.value
            if (!b) return ''
            const key = 'FileEditor.sheet.structure.blocked.' + b.code
            return te(key) ? t(key) : t('FileEditor.sheet.structure.blocked.structure_other')
        })

        /**
         * Zeilen/Spalten, auf die sich Einfügen und Löschen beziehen: die markierten. Ist eine ganze Spalte
         * (oder ein ganzes Blatt) markiert, zählt für Zeilen nur die aktive Zeile, und umgekehrt.
         */
        const rowSel = computed(() => {
            const s = selection.value
            const whole = s.r1 === 0 && s.r2 >= rowCount.value - 1
            return whole ? { from: active.value.row, to: active.value.row } : { from: s.r1, to: s.r2 }
        })
        const colSel = computed(() => {
            const s = selection.value
            const whole = s.c1 === 0 && s.c2 >= colCount.value - 1
            return whole ? { from: active.value.col, to: active.value.col } : { from: s.c1, to: s.c2 }
        })

        const STRUCTURE_KINDS = [
            { kind: 'rowAbove', icon: 'mdi-table-row-plus-before', axis: 'row' },
            { kind: 'rowBelow', icon: 'mdi-table-row-plus-after', axis: 'row' },
            { kind: 'rowDelete', icon: 'mdi-table-row-remove', axis: 'row' },
            { kind: 'colLeft', icon: 'mdi-table-column-plus-before', axis: 'col' },
            { kind: 'colRight', icon: 'mdi-table-column-plus-after', axis: 'col' },
            { kind: 'colDelete', icon: 'mdi-table-column-remove', axis: 'col' },
        ]
        const structureButtons = computed(() => STRUCTURE_KINDS.map((k) => {
            const n = k.axis === 'row' ? rowSel.value.to - rowSel.value.from + 1 : colSel.value.to - colSel.value.from + 1
            return { ...k, label: t('FileEditor.sheet.structure.' + k.kind, { count: n }, n) }
        }))
        const menuButtons = computed(() => structureButtons.value.filter((b) => b.axis === menu.value?.axis))

        function structure(kind) {
            menu.value = null
            if (!canStructure.value) return
            if (editing.value && !commitEdit()) return
            const r = rowSel.value
            const c = colSel.value
            const rows = r.to - r.from + 1
            const cols = c.to - c.from + 1
            const sh = sheetIndex.value
            const d = doc.value
            try {
                if (kind === 'rowAbove') d.insertRows(sh, r.from, rows)
                else if (kind === 'rowBelow') d.insertRows(sh, r.to + 1, rows)
                else if (kind === 'rowDelete') d.deleteRows(sh, r.from, rows)
                else if (kind === 'colLeft') d.insertCols(sh, c.from, cols)
                else if (kind === 'colRight') d.insertCols(sh, c.to + 1, cols)
                else d.deleteCols(sh, c.from, cols)
            } catch (err) {
                reportError(err)
                bump()
                return
            }
            // Auswahl: die neuen Zeilen/Spalten, nach dem Löschen die Stelle, an der sie waren
            const lastRow = rowCount.value - 1
            const lastCol = colCount.value - 1
            if (kind === 'rowAbove') { active.value = { row: r.from, col: 0 }; focus.value = { row: r.from + rows - 1, col: lastCol } }
            else if (kind === 'rowBelow') { active.value = { row: r.to + 1, col: 0 }; focus.value = { row: r.to + rows, col: lastCol } }
            else if (kind === 'colLeft') { active.value = { row: 0, col: c.from }; focus.value = { row: lastRow, col: c.from + cols - 1 } }
            else if (kind === 'colRight') { active.value = { row: 0, col: c.to + 1 }; focus.value = { row: lastRow, col: c.to + cols } }
            else if (kind === 'rowDelete') { active.value = { row: r.from, col: active.value.col }; focus.value = { ...active.value } }
            else { active.value = { row: active.value.row, col: c.from }; focus.value = { ...active.value } }
            changed()
            nextTick(() => scroller.value?.focus({ preventScroll: true }))
        }

        function openMenu(axis, index, e) {
            if (props.readOnly) return
            if (editing.value && !commitEdit()) return
            const s = selection.value
            const wholeRows = s.c1 === 0 && s.c2 >= colCount.value - 1
            const wholeCols = s.r1 === 0 && s.r2 >= rowCount.value - 1
            if (axis === 'row' && !(wholeRows && index >= s.r1 && index <= s.r2)) selectRow(index, { shiftKey: false })
            if (axis === 'col' && !(wholeCols && index >= s.c1 && index <= s.c2)) selectColumn(index, { shiftKey: false })
            menu.value = { axis, x: Math.max(0, Math.min(e.clientX, window.innerWidth - 280)), y: Math.max(0, Math.min(e.clientY, window.innerHeight - 160)) }
        }

        function closeMenu() {
            if (menu.value) menu.value = null
        }

        function onMenuKey(e) {
            if (e.key === 'Escape') closeMenu()
        }

        // ───────────────────────────── Achsen ─────────────────────────────

        const colAxis = computed(() => {
            tick.value
            const s = sheet.value
            return s ? new Axis(Math.max(s.defaultColWidth, 40), s.colWidths) : new Axis(64)
        })
        const rowAxis = computed(() => {
            tick.value
            const s = sheet.value
            return s ? new Axis(Math.max(s.defaultRowHeight, 22), s.rowHeights) : new Axis(22)
        })
        const rowCount = computed(() => Math.min(MAX_ROWS, Math.max(MIN_ROWS, (sheet.value?.rowCount || 0) + EXTRA_ROWS)))
        const colCount = computed(() => Math.min(MAX_COLS, Math.max(MIN_COLS, (sheet.value?.colCount || 0) + EXTRA_COLS)))
        const rowsTotal = computed(() => rowAxis.value.total(rowCount.value))
        const colsTotal = computed(() => colAxis.value.total(colCount.value))
        const rowHeaderW = computed(() => 16 + String(rowCount.value).length * 9)
        const innerWidth = computed(() => rowHeaderW.value + colsTotal.value)
        const innerHeight = computed(() => HEADER_H + rowsTotal.value)

        // ───────────────────────── Sichtbarer Ausschnitt ─────────────────────────

        const range = computed(() => {
            const r0 = Math.max(0, rowAxis.value.indexAt(scrollTop.value, rowCount.value) - OVERSCAN)
            const r1 = Math.min(rowCount.value - 1, rowAxis.value.indexAt(scrollTop.value + viewH.value, rowCount.value) + OVERSCAN)
            const c0 = Math.max(0, colAxis.value.indexAt(scrollLeft.value, colCount.value) - OVERSCAN)
            const c1 = Math.min(colCount.value - 1, colAxis.value.indexAt(scrollLeft.value + viewW.value, colCount.value) + OVERSCAN)
            return { r0, r1, c0, c1 }
        })

        const selection = computed(() => ({
            r1: Math.min(active.value.row, focus.value.row),
            r2: Math.max(active.value.row, focus.value.row),
            c1: Math.min(active.value.col, focus.value.col),
            c2: Math.max(active.value.col, focus.value.col),
        }))

        const selectionName = computed(() => {
            const s = selection.value
            const a = cellName(s.r1, s.c1)
            return s.r1 === s.r2 && s.c1 === s.c2 ? a : a + ':' + cellName(s.r2, s.c2)
        })

        const colHeads = computed(() => {
            const { c0, c1 } = range.value
            const out = []
            for (let c = c0; c <= c1; c++) {
                const w = colAxis.value.size(c)
                if (!w) continue
                out.push({
                    index: c, label: colName(c), left: rowHeaderW.value + colAxis.value.offset(c), width: w,
                    selected: c >= selection.value.c1 && c <= selection.value.c2,
                })
            }
            return out
        })

        const rowHeads = computed(() => {
            const { r0, r1 } = range.value
            const out = []
            for (let r = r0; r <= r1; r++) {
                const h = rowAxis.value.size(r)
                if (!h) continue
                out.push({
                    index: r, label: String(r + 1), top: rowAxis.value.offset(r), height: h,
                    selected: r >= selection.value.r1 && r <= selection.value.r2,
                })
            }
            return out
        })

        /** Rechteck einer Zelle (bei verbundenen Zellen des ganzen Verbunds) in Pixeln der Zellfläche */
        function geometry(row, col) {
            const merge = sheet.value?.mergeAt(row, col)
            const r = merge ? merge.row : row
            const c = merge ? merge.col : col
            const rs = merge ? merge.rowSpan : 1
            const cs = merge ? merge.colSpan : 1
            const left = colAxis.value.offset(c)
            const top = rowAxis.value.offset(r)
            return { left, top, width: colAxis.value.offset(c + cs) - left, height: rowAxis.value.offset(r + rs) - top }
        }

        const cells = computed(() => {
            tick.value
            const s = sheet.value
            if (!s) return []
            const { r0, r1, c0, c1 } = range.value
            const out = []
            const seen = new Set()
            const push = (row, col) => {
                const merge = s.mergeAt(row, col)
                const tr = merge ? merge.row : row
                const tc = merge ? merge.col : col
                const key = tr * MAX_COLS + tc
                if (seen.has(key)) return
                seen.add(key)
                const cell = s.get(tr, tc)
                const g = geometry(tr, tc)
                if (!g.width || !g.height) return
                const cls = []
                const style = { left: g.left + 'px', top: g.top + 'px', width: g.width + 'px', height: g.height + 'px' }
                let title = ''
                if (cell) {
                    const st = cell.style
                    if (st) {
                        if (st.bold) style.fontWeight = '600'
                        if (st.italic) style.fontStyle = 'italic'
                        if (st.color) style.color = st.color
                        if (st.bg) style.background = st.bg
                        if (st.align) style.textAlign = st.align
                        if (st.wrap) cls.push('is-wrap')
                    }
                    if (!st?.align) {
                        if (typeof cell.v === 'number') style.textAlign = 'right'
                        else if (typeof cell.v === 'boolean' || isError(cell.v)) style.textAlign = 'center'
                    }
                    if (cell.stale) { cls.push('is-stale'); title = t('FileEditor.sheet.cellStale') }
                    if (cell.ro) { cls.push('is-locked'); title = t('FileEditor.sheet.cellReadOnly') }
                    if (isError(cell.v)) cls.push('is-error')
                }
                if (merge) cls.push('is-merged')
                out.push({ key, cls, style, title, text: cell ? cell.text : '' })
            }
            for (let r = r0; r <= r1; r++) for (let c = c0; c <= c1; c++) push(r, c)
            // Verbunde, deren Anfang außerhalb des gezeichneten Ausschnitts liegt
            for (const m of s.merges) {
                const inRange = m.row >= r0 && m.row <= r1 && m.col >= c0 && m.col <= c1
                const hits = m.row <= r1 && m.row + m.rowSpan - 1 >= r0 && m.col <= c1 && m.col + m.colSpan - 1 >= c0
                if (!inRange && hits) push(m.row, m.col)
            }
            return out
        })

        const selectionStyle = computed(() => {
            const s = selection.value
            if (s.r1 === s.r2 && s.c1 === s.c2) return null
            const left = colAxis.value.offset(s.c1)
            const top = rowAxis.value.offset(s.r1)
            return {
                left: left + 'px', top: top + 'px',
                width: colAxis.value.offset(s.c2 + 1) - left + 'px', height: rowAxis.value.offset(s.r2 + 1) - top + 'px',
            }
        })

        const activeStyle = computed(() => {
            tick.value
            const g = geometry(active.value.row, active.value.col)
            return { left: g.left + 'px', top: g.top + 'px', width: g.width + 'px', height: g.height + 'px' }
        })

        const staleCount = computed(() => {
            tick.value
            return doc.value ? doc.value.getWarnings().find((w) => w.code === 'formula_stale')?.count || 0 : 0
        })

        const barText = computed(() => {
            tick.value
            if (editing.value) return editing.value.text
            return doc.value ? doc.value.inputText(sheetIndex.value, active.value.row, active.value.col) : ''
        })

        // ───────────────────────────── Laden ─────────────────────────────

        const lang = () => String(locale.value || 'en').slice(0, 2).toLowerCase()

        function emitWarnings(force = false) {
            if (!doc.value) return
            const list = doc.value.getWarnings()
            const signature = JSON.stringify(list)
            if (force || signature !== lastWarnings) {
                lastWarnings = signature
                emit('warnings', list)
            }
        }

        function load() {
            loadError.value = false
            editing.value = null
            try {
                const d = loadSheetDocument(props.bytes, props.ext, { locale: lang() })
                doc.value = markRaw(d)
                const first = d.sheets.findIndex((s) => !s.hidden)
                sheetIndex.value = first < 0 ? 0 : first
                active.value = { row: 0, col: 0 }
                focus.value = { row: 0, col: 0 }
                version = 0
                savedVersion = 0
                setDirty()
                bump()
                lastWarnings = ''
                emitWarnings(true)
            } catch (err) {
                doc.value = null
                loadError.value = true
                emit('failed', err)
            }
        }

        function setDirty() {
            const next = version !== savedVersion
            if (next !== dirty.value) {
                dirty.value = next
                emit('dirty', next)
            }
        }

        function changed() {
            version++
            setDirty()
            bump()
            emitWarnings()
        }

        // ───────────────────────────── Navigation ─────────────────────────────

        function ensureVisible(row, col) {
            const el = scroller.value
            if (!el) return
            const top = rowAxis.value.offset(row)
            const bottom = rowAxis.value.offset(row + 1)
            const left = colAxis.value.offset(col)
            const right = colAxis.value.offset(col + 1)
            const h = el.clientHeight - HEADER_H
            const w = el.clientWidth - rowHeaderW.value
            if (top < el.scrollTop) el.scrollTop = top
            else if (bottom > el.scrollTop + h) el.scrollTop = bottom - h
            if (left < el.scrollLeft) el.scrollLeft = left
            else if (right > el.scrollLeft + w) el.scrollLeft = right - w
        }

        function moveTo(row, col, extend = false) {
            const r = Math.max(0, Math.min(rowCount.value - 1, row))
            const c = Math.max(0, Math.min(colCount.value - 1, col))
            focus.value = { row: r, col: c }
            if (!extend) active.value = { row: r, col: c }
            ensureVisible(r, c)
        }

        /** Bis zum Rand des Datenblocks springen (Strg+Pfeil) */
        function jump(dr, dc) {
            const s = sheet.value
            let r = focus.value.row
            let c = focus.value.col
            const filled = (rr, cc) => { const x = s.get(rr, cc); return !!x && (x.v !== null || !!x.f) }
            const limitR = rowCount.value - 1
            const limitC = colCount.value - 1
            const inside = (rr, cc) => rr >= 0 && cc >= 0 && rr <= limitR && cc <= limitC
            if (filled(r, c) && inside(r + dr, c + dc) && filled(r + dr, c + dc)) {
                while (inside(r + dr, c + dc) && filled(r + dr, c + dc)) { r += dr; c += dc }
            } else {
                r += dr; c += dc
                while (inside(r, c) && !filled(r, c)) {
                    if ((dr && (r === 0 || r === limitR)) || (dc && (c === 0 || c === limitC))) break
                    r += dr; c += dc
                }
            }
            return { row: Math.max(0, Math.min(limitR, r)), col: Math.max(0, Math.min(limitC, c)) }
        }

        // ───────────────────────────── Bearbeiten ─────────────────────────────

        function startEdit(text, from = 'cell') {
            if (!canEdit.value) return
            const cell = sheet.value.get(active.value.row, active.value.col)
            const merge = sheet.value.mergeAt(active.value.row, active.value.col)
            if (cell?.ro || (merge && (merge.row !== active.value.row || merge.col !== active.value.col))) {
                toast.warning(t('FileEditor.sheet.errors.cell_readonly'))
                return
            }
            const initial = text !== undefined ? text : doc.value.inputText(sheetIndex.value, active.value.row, active.value.col)
            editing.value = { text: initial, original: doc.value.inputText(sheetIndex.value, active.value.row, active.value.col), from }
            if (from === 'cell') {
                nextTick(() => {
                    const el = editor.value
                    if (!el) return
                    el.focus()
                    if (text === undefined) el.select()
                    else el.setSelectionRange(initial.length, initial.length)
                })
            }
        }

        function reportError(err) {
            const code = err?.code
            const key = 'FileEditor.sheet.errors.' + code
            const blocked = 'FileEditor.sheet.structure.blocked.' + code
            if (code && te(key)) toast.error(t(key))
            else if (code && te(blocked)) toast.error(t('FileEditor.sheet.structure.blockedPrefix', { reason: t(blocked) }))
            else toast.error(err?.message || t('FileEditor.sheet.errors.generic'))
        }

        function commitEdit(dr = 0, dc = 0) {
            const e = editing.value
            if (!e) return true
            editing.value = null
            try {
                // unveränderte Eingabe ändert nichts (und soll weder Rückgängig-Schritt noch "ungespeichert" erzeugen)
                if (e.text !== e.original) {
                    doc.value.setCell(sheetIndex.value, active.value.row, active.value.col, e.text)
                    changed()
                }
            } catch (err) {
                reportError(err)
                bump()
                return false
            }
            if (dr || dc) moveTo(active.value.row + dr, active.value.col + dc)
            nextTick(() => scroller.value?.focus({ preventScroll: true }))
            return true
        }

        function cancelEdit() {
            editing.value = null
            nextTick(() => scroller.value?.focus({ preventScroll: true }))
        }

        function onEditorKeydown(e) {
            if (e.key === 'Enter') { e.preventDefault(); commitEdit(e.shiftKey ? -1 : 1, 0) }
            else if (e.key === 'Tab') { e.preventDefault(); commitEdit(0, e.shiftKey ? -1 : 1) }
            else if (e.key === 'Escape') { e.preventDefault(); cancelEdit() }
        }

        function onEditorBlur(e) {
            // Klick in die Formelleiste: Bearbeitung dorthin übergeben statt abzuschließen
            if (editing.value?.from === 'cell' && e.relatedTarget?.classList?.contains('sheet-editor__bar')) {
                editing.value.from = 'bar'
                return
            }
            if (editing.value) commitEdit()
        }

        function onBarFocus() {
            if (!editing.value) startEdit(undefined, 'bar')
        }

        function onBarBlur() {
            if (editing.value?.from === 'bar') commitEdit()
        }

        function onBarInput(e) {
            if (!editing.value) startEdit(e.target.value, 'bar')
            else editing.value.text = e.target.value
        }

        function clearSelection() {
            if (!canEdit.value) return
            const s = selection.value
            const sh = sheet.value
            const entries = []
            const area = (s.r2 - s.r1 + 1) * (s.c2 - s.c1 + 1)
            if (area <= sh.cells.size) {
                for (let r = s.r1; r <= s.r2; r++) for (let c = s.c1; c <= s.c2; c++) { const x = sh.get(r, c); if (x && !x.ro && (x.v !== null || x.f)) entries.push({ row: r, col: c, input: '' }) }
            } else {
                for (const [key, x] of sh.cells) {
                    const r = Math.floor(key / MAX_COLS)
                    const c = key % MAX_COLS
                    if (r >= s.r1 && r <= s.r2 && c >= s.c1 && c <= s.c2 && !x.ro && (x.v !== null || x.f)) entries.push({ row: r, col: c, input: '' })
                }
            }
            if (!entries.length) return
            try {
                doc.value.setCells(sheetIndex.value, entries)
                changed()
            } catch (err) {
                reportError(err)
            }
        }

        function undo() {
            commitEdit()
            const group = doc.value.undo()
            if (group?.structure) {
                if (group.sheet !== sheetIndex.value) selectSheet(group.sheet)
                changed()
            } else if (group) {
                const first = group.find((c) => c.sheet === sheetIndex.value) || group[0]
                if (first.sheet !== sheetIndex.value) selectSheet(first.sheet)
                moveTo(first.row, first.col)
                changed()
            }
        }

        function redo() {
            commitEdit()
            const group = doc.value.redo()
            if (group?.structure) {
                if (group.sheet !== sheetIndex.value) selectSheet(group.sheet)
                changed()
            } else if (group) {
                const first = group.find((c) => c.sheet === sheetIndex.value) || group[0]
                if (first.sheet !== sheetIndex.value) selectSheet(first.sheet)
                moveTo(first.row, first.col)
                changed()
            }
        }

        // ───────────────────────────── Zwischenablage ─────────────────────────────

        function selectionText() {
            const s = selection.value
            const sh = sheet.value
            // nur bis zum benutzten Bereich, damit eine markierte Spalte nicht eine Million Zeilen liefert
            const r2 = Math.min(s.r2, Math.max(sh.maxRow, s.r1))
            const c2 = Math.min(s.c2, Math.max(sh.maxCol, s.c1))
            const lines = []
            const grid = []
            for (let r = s.r1; r <= r2; r++) {
                const parts = []
                const gridRow = []
                for (let c = s.c1; c <= c2; c++) {
                    const x = sh.get(r, c)
                    parts.push(quoteCell(x ? x.text : ''))
                    gridRow.push(x ? { f: x.f, text: x.text } : { f: null, text: '' })
                }
                lines.push(parts.join('\t'))
                grid.push(gridRow)
            }
            return { text: lines.join('\n'), grid, origin: { row: s.r1, col: s.c1 } }
        }

        function onCopy(e) {
            if (editing.value) return
            const { text, grid, origin } = selectionText()
            e.clipboardData.setData('text/plain', text)
            e.preventDefault()
            internalClip = { text, grid, origin }
        }

        function onCut(e) {
            if (editing.value) return
            onCopy(e)
            clearSelection()
        }

        function onPaste(e) {
            if (editing.value || !canEdit.value) return
            const text = e.clipboardData?.getData('text/plain')
            if (text == null || text === '') return
            e.preventDefault()
            const rows = parseTabular(text.endsWith('\n') ? text.slice(0, -1) : text)
            if (!rows.length) return
            const entries = []
            const sel = selection.value
            const sameAsInternal = internalClip && internalClip.text === (text.endsWith('\n') ? text.slice(0, -1) : text)
            const height = rows.length
            const width = Math.max(...rows.map((r) => r.length))
            // eine einzelne Zelle füllt eine größere Markierung
            const fillAll = height === 1 && width === 1 && (sel.r2 > sel.r1 || sel.c2 > sel.c1)
            const rEnd = fillAll ? sel.r2 : sel.r1 + height - 1
            const cEnd = fillAll ? sel.c2 : sel.c1 + width - 1
            if (rEnd >= MAX_ROWS || cEnd >= MAX_COLS) { toast.error(t('FileEditor.sheet.errors.out_of_range')); return }
            for (let r = sel.r1; r <= rEnd; r++) {
                for (let c = sel.c1; c <= cEnd; c++) {
                    const sr = fillAll ? 0 : r - sel.r1
                    const sc = fillAll ? 0 : c - sel.c1
                    let input = rows[sr]?.[sc]
                    if (input === undefined) continue
                    const src = sameAsInternal ? internalClip.grid[sr]?.[sc] : null
                    if (src?.f) input = '=' + shiftFormula(src.f, r - (internalClip.origin.row + sr), c - (internalClip.origin.col + sc))
                    const target = sheet.value.get(r, c)
                    if (target?.ro) continue
                    entries.push({ row: r, col: c, input })
                }
            }
            try {
                doc.value.setCells(sheetIndex.value, entries)
                changed()
                active.value = { row: sel.r1, col: sel.c1 }
                focus.value = { row: rEnd, col: cEnd }
            } catch (err) {
                reportError(err)
            }
        }

        // ───────────────────────────── Maus ─────────────────────────────

        function pointToCell(e) {
            const rect = cellsLayer.value.getBoundingClientRect()
            const row = rowAxis.value.indexAt(e.clientY - rect.top, rowCount.value)
            const col = colAxis.value.indexAt(e.clientX - rect.left, colCount.value)
            const merge = sheet.value?.mergeAt(row, col)
            return merge ? { row: merge.row, col: merge.col } : { row, col }
        }

        function onCellsMouseDown(e) {
            if (e.button !== 0) return
            if (editing.value && e.target === editor.value) return
            if (editing.value && !commitEdit()) return
            const p = pointToCell(e)
            if (e.shiftKey) focus.value = p
            else { active.value = p; focus.value = p }
            dragging = true
            scroller.value?.focus({ preventScroll: true })
            e.preventDefault()
        }

        function onMouseMove(e) {
            if (!dragging || !cellsLayer.value) return
            focus.value = pointToCell(e)
        }

        function onMouseUp() {
            dragging = false
        }

        function onCellsDoubleClick(e) {
            const p = pointToCell(e)
            active.value = p
            focus.value = p
            startEdit()
        }

        function selectColumn(col, e) {
            if (editing.value && !commitEdit()) return
            const last = rowCount.value - 1
            if (e.shiftKey) focus.value = { row: last, col }
            else { active.value = { row: 0, col }; focus.value = { row: last, col } }
            scroller.value?.focus({ preventScroll: true })
        }

        function selectRow(row, e) {
            if (editing.value && !commitEdit()) return
            const last = colCount.value - 1
            if (e.shiftKey) focus.value = { row, col: last }
            else { active.value = { row, col: 0 }; focus.value = { row, col: last } }
            scroller.value?.focus({ preventScroll: true })
        }

        function selectAll() {
            active.value = { row: 0, col: 0 }
            focus.value = { row: rowCount.value - 1, col: colCount.value - 1 }
        }

        function selectSheet(index) {
            if (editing.value && !commitEdit()) return
            sheetIndex.value = index
            active.value = { row: 0, col: 0 }
            focus.value = { row: 0, col: 0 }
            nextTick(() => {
                if (scroller.value) { scroller.value.scrollTop = 0; scroller.value.scrollLeft = 0 }
                onScroll()
                bump()
            })
        }

        // ───────────────────────────── Tastatur ─────────────────────────────

        function onKeydown(e) {
            if (!doc.value || editing.value) return
            const ctrl = e.ctrlKey || e.metaKey
            const key = e.key
            const f = focus.value
            const pageRows = Math.max(1, Math.floor((viewH.value - HEADER_H) / rowAxis.value.defaultSize))
            if (ctrl && !e.altKey) {
                const k = key.toLowerCase()
                if (k === 'z') { e.preventDefault(); if (e.shiftKey) redo(); else undo(); return }
                if (k === 'y') { e.preventDefault(); redo(); return }
                if (k === 'a') { e.preventDefault(); selectAll(); return }
            }
            const arrows = { ArrowUp: [-1, 0], ArrowDown: [1, 0], ArrowLeft: [0, -1], ArrowRight: [0, 1] }
            if (arrows[key]) {
                e.preventDefault()
                const [dr, dc] = arrows[key]
                if (ctrl) {
                    const target = jump(dr, dc)
                    moveTo(target.row, target.col, e.shiftKey)
                } else {
                    moveTo(f.row + dr, f.col + dc, e.shiftKey)
                }
                return
            }
            if (key === 'Tab') { e.preventDefault(); moveTo(active.value.row, active.value.col + (e.shiftKey ? -1 : 1)); return }
            if (key === 'Enter') {
                e.preventDefault()
                if (e.shiftKey) moveTo(active.value.row - 1, active.value.col)
                else if (canEdit.value) startEdit()
                else moveTo(active.value.row + 1, active.value.col)
                return
            }
            if (key === 'F2') { e.preventDefault(); startEdit(); return }
            if (key === 'Delete' || key === 'Backspace') { e.preventDefault(); clearSelection(); return }
            if (key === 'Home') { e.preventDefault(); moveTo(ctrl ? 0 : f.row, 0, e.shiftKey); return }
            if (key === 'End') {
                e.preventDefault()
                const s = sheet.value
                if (ctrl) moveTo(Math.max(s.maxRow, 0), Math.max(s.maxCol, 0), e.shiftKey)
                else moveTo(f.row, Math.max(s.maxCol, 0), e.shiftKey)
                return
            }
            if (key === 'PageDown') { e.preventDefault(); moveTo(f.row + pageRows, f.col, e.shiftKey); return }
            if (key === 'PageUp') { e.preventDefault(); moveTo(f.row - pageRows, f.col, e.shiftKey); return }
            if (key === 'Escape') { internalClip = null; return }
            // Lostippen überschreibt die Zelle
            if (!ctrl && !e.altKey && key.length === 1 && canEdit.value) {
                e.preventDefault()
                active.value = { row: active.value.row, col: active.value.col }
                focus.value = { ...active.value }
                startEdit(key)
            }
        }

        // ───────────────────────────── Rollen und Größe ─────────────────────────────

        function onScroll() {
            const el = scroller.value
            if (!el) return
            closeMenu()
            scrollTop.value = el.scrollTop
            scrollLeft.value = el.scrollLeft
        }

        let observer = null
        function measure() {
            const el = scroller.value
            if (!el) return
            viewW.value = el.clientWidth
            viewH.value = el.clientHeight
        }

        onMounted(() => {
            measure()
            if (typeof ResizeObserver !== 'undefined' && scroller.value) {
                observer = new ResizeObserver(measure)
                observer.observe(scroller.value)
            }
            window.addEventListener('mousemove', onMouseMove)
            window.addEventListener('mouseup', onMouseUp)
            window.addEventListener('mousedown', closeMenu)
            window.addEventListener('keydown', onMenuKey)
            window.addEventListener('blur', closeMenu)
            scroller.value?.focus({ preventScroll: true })
        })

        onBeforeUnmount(() => {
            observer?.disconnect()
            window.removeEventListener('mousemove', onMouseMove)
            window.removeEventListener('mouseup', onMouseUp)
            window.removeEventListener('mousedown', closeMenu)
            window.removeEventListener('keydown', onMenuKey)
            window.removeEventListener('blur', closeMenu)
        })

        load()
        watch(() => props.bytes, () => { load(); nextTick(measure) })

        // ───────────────────────────── Vertrag mit dem Rahmen ─────────────────────────────

        expose({
            /** Datei im Originalformat (ein offener Zelleintrag wird vorher übernommen) */
            async getBytes() {
                if (!doc.value) throw new Error('no document')
                commitEdit()
                return { bytes: doc.value.toBytes() }
            },
            /** Der Rahmen hat erfolgreich gespeichert */
            markSaved() {
                savedVersion = version
                setDirty()
            },
        })

        return {
            t, HEADER_H, doc, loadError, sheetIndex, sheet, visibleSheets, scroller, cellsLayer, editor,
            sheetLocked, canEdit, canUndo, canRedo, editing, staleCount, barText, selectionName,
            rowHeaderW, colsTotal, rowsTotal, innerWidth, innerHeight, colHeads, rowHeads, cells, selectionStyle, activeStyle,
            onScroll, onKeydown, onCopy, onCut, onPaste, onCellsMouseDown, onCellsDoubleClick,
            selectColumn, selectRow, selectAll, selectSheet, undo, redo,
            menu, canStructure, structureBlockText, structureButtons, menuButtons, structure, openMenu,
            commitEdit, cancelEdit, onEditorKeydown, onEditorBlur, onBarFocus, onBarBlur, onBarInput,
        }
    },
}
</script>

<style>
.sheet-editor {
    display: flex;
    flex-direction: column;
    width: 100%;
    height: 100%;
    min-height: 0;
    background: var(--oserp-surface);
}

.sheet-editor__toolbar {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap-xs) var(--oserp-gap);
    border-bottom: 1px solid var(--oserp-border);
    background: var(--oserp-section-head-bg);
}

.sheet-editor__group {
    display: inline-flex;
    align-items: center;
    padding-left: var(--oserp-gap-sm);
    margin-left: var(--oserp-gap-xs);
    border-left: 1px solid var(--oserp-border);
}

.sheet-editor__menu {
    position: fixed;
    z-index: 2400;
    min-width: 14em;
    max-width: 22em;
    padding: var(--oserp-gap-xs);
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius-sm);
    background: var(--oserp-surface);
}

.sheet-editor__menu-note {
    padding: var(--oserp-gap-xs) var(--oserp-gap-sm);
    color: var(--oserp-text-muted);
    font-size: 0.85em;
}

.sheet-editor__menu-item {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
    width: 100%;
    padding: var(--oserp-gap-xs) var(--oserp-gap-sm);
    border: 0;
    border-radius: var(--oserp-radius-sm);
    background: transparent;
    color: inherit;
    font: inherit;
    font-size: 0.875em;
    text-align: left;
    cursor: pointer;
}

.sheet-editor__menu-item:hover:not(:disabled) {
    background: var(--oserp-surface-soft);
}

.sheet-editor__menu-item:disabled {
    color: var(--oserp-text-muted);
    cursor: not-allowed;
}

.sheet-editor__name {
    min-width: 5em;
    padding: var(--oserp-gap-xs) var(--oserp-gap-sm);
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius-sm);
    background: var(--oserp-surface);
    text-align: center;
    font-size: 0.875em;
}

.sheet-editor__fx {
    color: var(--oserp-text-muted);
}

.sheet-editor__bar {
    flex: 1;
    min-width: 0;
    padding: var(--oserp-gap-xs) var(--oserp-gap-sm);
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius-sm);
    background: var(--oserp-surface);
    color: inherit;
    font: inherit;
    font-size: 0.875em;
}

.sheet-editor__bar:focus {
    outline: 2px solid var(--oserp-primary);
    outline-offset: -1px;
}

.sheet-editor__failed {
    padding: var(--oserp-gap-xl);
    color: var(--oserp-text-muted);
}

.sheet-editor__scroller {
    position: relative;
    flex: 1;
    min-height: 0;
    overflow: auto;
    outline: none;
    font-size: 0.875em;
}

.sheet-editor__inner {
    position: relative;
}

.sheet-editor__colheads {
    position: sticky;
    top: 0;
    z-index: 4;
    background: var(--oserp-section-head-bg);
    border-bottom: 1px solid var(--oserp-border);
}

.sheet-editor__corner {
    position: sticky;
    left: 0;
    z-index: 5;
    height: 100%;
    background: var(--oserp-section-head-bg);
    border-right: 1px solid var(--oserp-border);
}

.sheet-editor__rowheads {
    position: sticky;
    left: 0;
    z-index: 3;
    height: 0;
}

.sheet-editor__head {
    position: absolute;
    top: 0;
    bottom: 0;
    display: flex;
    align-items: center;
    justify-content: center;
    background: var(--oserp-section-head-bg);
    border-right: 1px solid var(--oserp-border);
    color: var(--oserp-text-muted);
    font-size: 0.85em;
    user-select: none;
    cursor: pointer;
    box-sizing: border-box;
}

.sheet-editor__head--row {
    top: auto;
    bottom: auto;
    left: 0;
    right: 0;
    border-right: 1px solid var(--oserp-border);
    border-bottom: 1px solid var(--oserp-border);
}

.sheet-editor__head.is-selected {
    background: var(--oserp-primary-soft);
    color: inherit;
    font-weight: 600;
}

.sheet-editor__cells {
    position: absolute;
    cursor: cell;
    background-color: var(--oserp-surface);
}

.sheet-editor__cell {
    position: absolute;
    box-sizing: border-box;
    padding: 0 var(--oserp-gap-xs);
    overflow: hidden;
    white-space: nowrap;
    text-overflow: clip;
    line-height: 1.6;
    border-right: 1px solid var(--oserp-border-soft);
    border-bottom: 1px solid var(--oserp-border-soft);
    user-select: none;
    display: flex;
    align-items: center;
}

.sheet-editor__cell.is-wrap {
    white-space: pre-wrap;
    word-break: break-word;
}

.sheet-editor__cell.is-merged {
    background-color: var(--oserp-surface);
}

.sheet-editor__cell.is-locked {
    color: var(--oserp-text-muted);
    background-image: repeating-linear-gradient(135deg, transparent 0 6px, var(--oserp-border-soft) 6px 7px);
}

.sheet-editor__cell.is-stale::after {
    content: '';
    position: absolute;
    top: 0;
    right: 0;
    border-top: 8px solid var(--oserp-primary);
    border-left: 8px solid transparent;
}

.sheet-editor__cell.is-error {
    color: var(--oserp-text-muted);
}

.sheet-editor__selection {
    position: absolute;
    box-sizing: border-box;
    background: var(--oserp-primary-soft);
    opacity: 0.45;
    pointer-events: none;
}

.sheet-editor__active {
    position: absolute;
    box-sizing: border-box;
    border: 2px solid var(--oserp-primary);
    pointer-events: none;
}

.sheet-editor__editor {
    position: absolute;
    box-sizing: border-box;
    padding: 0 var(--oserp-gap-xs);
    border: 2px solid var(--oserp-primary);
    background: var(--oserp-surface);
    color: inherit;
    font: inherit;
    outline: none;
}

.sheet-editor__tabs {
    display: flex;
    gap: var(--oserp-gap-xs);
    overflow-x: auto;
    padding: var(--oserp-gap-xs) var(--oserp-gap);
    border-top: 1px solid var(--oserp-border);
    background: var(--oserp-section-head-bg);
}

.sheet-editor__tab {
    display: inline-flex;
    align-items: center;
    gap: var(--oserp-gap-xs);
    padding: var(--oserp-gap-xs) var(--oserp-gap);
    border: 1px solid transparent;
    border-radius: var(--oserp-radius-sm);
    background: transparent;
    color: inherit;
    font: inherit;
    font-size: 0.875em;
    white-space: nowrap;
    cursor: pointer;
}

.sheet-editor__tab:hover {
    background: var(--oserp-surface-soft);
}

.sheet-editor__tab.is-active {
    border-color: var(--oserp-border);
    background: var(--oserp-surface);
    font-weight: 600;
}
</style>
