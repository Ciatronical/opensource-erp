<!-- src/core/components/filemanager/editor/slides-editor.vue -->
<!--
    Präsentationen (PPTX und ODP) im Dateimanager bearbeiten, ohne Server-Dienst.

    Der Baustein liest die Datei in das Modell aus src/core/lib/office/slides-load.js
    und ändert beim Speichern nur das, was der Benutzer angefasst hat (Absätze eines
    Textfelds, Lage einer Form, Reihenfolge der Folien). Master, Layouts, Themen,
    Animationen, Diagramme, SmartArt, Medien, Notizen und nicht angefasste Folien
    bleiben Byte für Byte erhalten; was der Editor nicht versteht, zeigt er als
    Platzhalter und meldet es als Warnung.

    Vertrag mit dem Rahmen:
    - Props: bytes (Uint8Array), name, ext ('pptx' | 'odp'), readOnly
    - Emits: dirty (Boolean), warnings (Array { code, count?, detail? }), failed (Error)
    - expose: getBytes() → { bytes }, markSaved()
-->
<template>
    <div ref="rootEl" class="slides-editor" tabindex="-1" @keydown="onKeydown">
        <div class="slides-editor__toolbar">
            <v-btn icon size="small" variant="text" :disabled="!canUndo" :aria-label="t('FileEditor.slides.undo')" @click="undo">
                <v-icon>mdi-undo</v-icon>
                <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.slides.undo') }}</v-tooltip>
            </v-btn>
            <v-btn icon size="small" variant="text" :disabled="!canRedo" :aria-label="t('FileEditor.slides.redo')" @click="redo">
                <v-icon>mdi-redo</v-icon>
                <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.slides.redo') }}</v-tooltip>
            </v-btn>

            <span class="slides-editor__sep" />

            <v-btn
                v-for="f in FORMATS"
                :key="f.prop"
                icon
                size="small"
                :variant="fmt[f.prop] ? 'tonal' : 'text'"
                :disabled="!canFormat"
                :aria-label="t('FileEditor.slides.' + f.prop)"
                @mousedown.prevent
                @click="applyFormat(f.prop)"
            >
                <v-icon>{{ f.icon }}</v-icon>
                <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.slides.' + f.prop) }}</v-tooltip>
            </v-btn>

            <span class="slides-editor__sep" />

            <v-btn icon size="small" variant="text" :disabled="readOnly || !slide" :aria-label="t('FileEditor.slides.addTextbox')" @click="addTextbox">
                <v-icon>mdi-text-box-plus-outline</v-icon>
                <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.slides.addTextbox') }}</v-tooltip>
            </v-btn>
            <v-btn icon size="small" variant="text" :disabled="readOnly || selected < 0" :aria-label="t('FileEditor.slides.deleteShape')" @click="deleteShape">
                <v-icon>mdi-delete-outline</v-icon>
                <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.slides.deleteShape') }}</v-tooltip>
            </v-btn>

            <span class="slides-editor__sep" />

            <v-menu location="bottom start">
                <template #activator="{ props: menuProps }">
                    <v-btn v-bind="menuProps" icon size="small" variant="text" :disabled="readOnly" :aria-label="t('FileEditor.slides.newSlide')">
                        <v-icon>mdi-plus-box-outline</v-icon>
                        <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.slides.newSlide') }}</v-tooltip>
                    </v-btn>
                </template>
                <v-list density="compact">
                    <v-list-item :title="t('FileEditor.slides.layoutSame')" @click="addSlide(null)" />
                    <v-divider v-if="layouts.length" />
                    <v-list-item v-for="layout in layouts" :key="layout.key" :title="layout.name" @click="addSlide(layout.key)" />
                </v-list>
            </v-menu>
            <v-btn icon size="small" variant="text" :disabled="readOnly || !slide" :aria-label="t('FileEditor.slides.duplicateSlide')" @click="duplicateSlide">
                <v-icon>mdi-content-copy</v-icon>
                <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.slides.duplicateSlide') }}</v-tooltip>
            </v-btn>
            <v-btn icon size="small" variant="text" :disabled="readOnly || slides.length < 2" :aria-label="t('FileEditor.slides.deleteSlide')" @click="deleteSlide">
                <v-icon>mdi-trash-can-outline</v-icon>
                <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.slides.deleteSlide') }}</v-tooltip>
            </v-btn>
            <v-btn icon size="small" variant="text" :disabled="readOnly || current <= 0" :aria-label="t('FileEditor.slides.moveUp')" @click="moveSlide(-1)">
                <v-icon>mdi-arrow-up</v-icon>
                <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.slides.moveUp') }}</v-tooltip>
            </v-btn>
            <v-btn icon size="small" variant="text" :disabled="readOnly || current >= slides.length - 1" :aria-label="t('FileEditor.slides.moveDown')" @click="moveSlide(1)">
                <v-icon>mdi-arrow-down</v-icon>
                <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.slides.moveDown') }}</v-tooltip>
            </v-btn>
        </div>

        <div v-if="loadError" class="slides-editor__failed">{{ t('FileEditor.slides.loadFailed') }}</div>

        <div v-else-if="doc" class="slides-editor__body">
            <VueDraggable
                v-model="order"
                class="slides-editor__thumbs"
                :disabled="readOnly"
                :animation="150"
                @update="onThumbMoved"
            >
                <div
                    v-for="i in order"
                    :key="i"
                    class="slides-editor__thumb"
                    :class="{ 'slides-editor__thumb--active': i === current }"
                    :aria-label="t('FileEditor.slides.slideOf', { n: i + 1, total: slides.length })"
                    @click="goTo(i)"
                >
                    <span class="slides-editor__thumbno">{{ i + 1 }}</span>
                    <slides-canvas
                        :slide="slides[i]"
                        :width="doc.width"
                        :height="doc.height"
                        :scale="thumbScale"
                        :url-for="urlFor"
                    />
                </div>
            </VueDraggable>

            <div ref="stageEl" class="slides-editor__stage" @pointerdown.self="onStageClick">
                <slides-canvas
                    ref="canvas"
                    :slide="slide"
                    :width="doc.width"
                    :height="doc.height"
                    :scale="scale"
                    :url-for="urlFor"
                    :read-only="readOnly"
                    :selected="selected"
                    interactive
                    @select="onSelect"
                    @commit="onCommit"
                    @move="onMove"
                    @selection="onSelection"
                    @format="applyFormat"
                />
            </div>
        </div>

        <div v-if="doc" class="slides-editor__status">
            <span>{{ t('FileEditor.slides.slideOf', { n: current + 1, total: slides.length }) }}</span>
            <span v-if="slide && slide.layoutName" class="slides-editor__muted">{{ slide.layoutName }}</span>
            <span v-if="slide && !slide.shapes.length" class="slides-editor__muted">{{ t('FileEditor.slides.emptySlide') }}</span>
        </div>
    </div>
</template>

<script>
import { computed, markRaw, nextTick, onBeforeUnmount, onMounted, ref, shallowRef, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { VueDraggable } from 'vue-draggable-plus'
import * as toast from '@/core/utils/toasts.js'
import { loadSlidesDocument } from '@/core/lib/office/slides-load.js'
import SlidesCanvas from './slides-canvas.vue'

const FORMATS = [
    { prop: 'bold', icon: 'mdi-format-bold' },
    { prop: 'italic', icon: 'mdi-format-italic' },
    { prop: 'underline', icon: 'mdi-format-underline' },
]

/** Breite einer Vorschau in der Folienleiste (Pixel) */
const THUMB_WIDTH = 150
/** Rand um die Folie in der Mitte (Pixel) */
const STAGE_PAD = 32

export default {
    name: 'SlidesEditor',
    components: { SlidesCanvas, VueDraggable },
    props: {
        bytes: { type: Uint8Array, required: true },
        name: { type: String, default: '' },
        ext: { type: String, default: 'pptx' },
        readOnly: { type: Boolean, default: false },
    },
    emits: ['dirty', 'warnings', 'failed'],
    setup(props, { emit, expose }) {
        const { t } = useI18n()

        // Das Modell ist groß und ändert sich laufend: nicht reaktiv machen, sondern über "tick" neu zeichnen
        const doc = shallowRef(null)
        const tick = ref(0)
        const loadError = ref(false)
        const current = ref(0)
        const selected = ref(-1)
        const order = ref([])
        const fmt = ref({ bold: false, italic: false, underline: false })
        const layouts = ref([])
        const canvas = ref(null)
        const stageEl = ref(null)
        const rootEl = ref(null)
        const stage = ref({ w: 800, h: 500 })
        let dirty = false
        let pendingNew = -1
        let observer = null

        const slides = computed(() => { tick.value; return doc.value ? doc.value.slides : [] })
        const slide = computed(() => slides.value[current.value] || null)
        const canUndo = computed(() => { tick.value; return !!doc.value && doc.value.canUndo && !props.readOnly })
        const canRedo = computed(() => { tick.value; return !!doc.value && doc.value.canRedo && !props.readOnly })
        const canFormat = computed(() => !props.readOnly && !!slide.value && selected.value >= 0 && slide.value.shapes[selected.value]?.kind === 'text')
        const thumbScale = computed(() => (doc.value ? THUMB_WIDTH / doc.value.width : 0.2))
        const scale = computed(() => {
            if (!doc.value) return 1
            const s = Math.min((stage.value.w - STAGE_PAD * 2) / doc.value.width, (stage.value.h - STAGE_PAD * 2) / doc.value.height)
            return Math.max(0.1, Math.min(3, s))
        })

        // ── Bilder als Blob-Adressen ─────────────────────────────────────

        const urlCache = new WeakMap()
        const urlList = []
        function urlFor(image) {
            if (!image) return ''
            let url = urlCache.get(image.bytes)
            if (!url) {
                url = URL.createObjectURL(new Blob([image.bytes], { type: image.mime }))
                urlCache.set(image.bytes, url)
                urlList.push(url)
            }
            return url
        }

        // ── Laden ────────────────────────────────────────────────────────

        function emitDirty() {
            const next = !!doc.value && doc.value.dirty
            if (next !== dirty) {
                dirty = next
                emit('dirty', next)
            }
        }

        function load() {
            loadError.value = false
            pendingNew = -1
            try {
                const d = loadSlidesDocument(props.bytes, props.ext)
                doc.value = markRaw(d)
                layouts.value = typeof d.listLayouts === 'function' ? d.listLayouts() : []
                current.value = 0
                selected.value = -1
                order.value = d.slides.map((_, i) => i)
                tick.value++
                dirty = false
                emit('dirty', false)
                emit('warnings', d.warnings)
            } catch (err) {
                doc.value = null
                loadError.value = true
                emit('failed', err)
            }
        }

        /** Nach jeder Änderung des Modells: Anzeige auffrischen, Auswahl prüfen, Dirty melden */
        function changed() {
            tick.value++
            const list = doc.value.slides
            if (current.value >= list.length) current.value = Math.max(0, list.length - 1)
            if (selected.value >= (list[current.value]?.shapes.length || 0)) selected.value = -1
            order.value = list.map((_, i) => i)
            emitDirty()
        }

        /** Änderung ausführen; Fehler werden als Meldung gezeigt, das Modell bleibt dann unverändert */
        function attempt(fn) {
            try {
                return fn()
            } catch (err) {
                if (err?.code === 'last_slide') toast.warning(t('FileEditor.slides.lastSlide'))
                else toast.error(t('FileEditor.slides.actionFailed'))
                return false
            } finally {
                changed()
            }
        }

        // ── Bearbeiten ───────────────────────────────────────────────────

        /** Ein neues, noch leeres Textfeld wieder entfernen, wenn nichts hineingeschrieben wurde */
        function dropEmptyNew() {
            if (pendingNew < 0) return
            const id = pendingNew
            pendingNew = -1
            const shape = slide.value?.shapes[id]
            if (shape && shape.paragraphs.every((p) => !p.text.length) && doc.value.canUndo) {
                doc.value.undo()
                changed()
            }
        }

        function commitEdit() {
            return canvas.value ? canvas.value.commitEdit() : false
        }

        function onSelect(id) {
            if (id !== pendingNew) dropEmptyNew()
            selected.value = id
            if (id < 0) fmt.value = { bold: false, italic: false, underline: false }
        }

        function onCommit({ id, items }) {
            if (props.readOnly) return
            attempt(() => doc.value.applyParagraphs(current.value, id, items))
            if (pendingNew === id && items.some((i) => i.text.length)) pendingNew = -1
        }

        function onMove({ id, rect }) {
            if (props.readOnly) return
            attempt(() => doc.value.moveShape(current.value, id, rect))
        }

        function onSelection(info) {
            const first = info.ranges[0]
            if (!first || !doc.value) return
            fmt.value = doc.value.rangeFormat(current.value, info.id, first.para, first.start, first.end)
        }

        function addTextbox() {
            if (props.readOnly || !slide.value) return
            commitEdit()
            dropEmptyNew()
            const w = doc.value.width
            const h = doc.value.height
            const id = attempt(() => doc.value.addTextbox(current.value, { x: w * 0.1, y: h * 0.4, w: w * 0.8, h: Math.max(40, h * 0.1) }, ''))
            if (typeof id === 'number' && id >= 0) {
                pendingNew = id
                selected.value = id
                canvas.value?.focusShape(id)
            }
        }

        function deleteShape() {
            if (props.readOnly || selected.value < 0) return
            commitEdit()
            const id = selected.value
            selected.value = -1
            pendingNew = -1
            attempt(() => doc.value.deleteShape(current.value, id))
        }

        /** Fett/kursiv/unterstrichen: Auswahl im Text, sonst Wort an der Schreibmarke, sonst ganzes Textfeld */
        function applyFormat(prop) {
            if (props.readOnly || !canFormat.value) return
            const info = canvas.value?.selectionInfo() || null
            commitEdit()
            const id = selected.value
            const shape = doc.value.slides[current.value]?.shapes[id]
            if (!shape || !shape.paragraphs) return
            let ranges
            if (info && !info.collapsed) {
                ranges = info.ranges
            } else if (info) {
                // Schreibmarke ohne Auswahl: das Wort darunter
                const r = info.ranges[0]
                const text = shape.paragraphs[r.para]?.text || ''
                let s = r.start
                let e = r.end
                while (s > 0 && /[\p{L}\p{N}_]/u.test(text[s - 1])) s--
                while (e < text.length && /[\p{L}\p{N}_]/u.test(text[e])) e++
                ranges = [{ para: r.para, start: s, end: e }]
            } else {
                ranges = shape.paragraphs.map((p, para) => ({ para, start: 0, end: p.text.length }))
            }
            attempt(() => doc.value.formatRanges(current.value, id, ranges, prop))
            if (info) {
                canvas.value?.restoreSelection(id, info.from, info.to)
                const r = info.ranges[0]
                fmt.value = doc.value.rangeFormat(current.value, id, r.para, r.start, r.end)
            }
        }

        function undo() {
            if (!doc.value) return
            commitEdit()
            pendingNew = -1
            doc.value.undo()
            changed()
        }

        function redo() {
            if (!doc.value) return
            commitEdit()
            doc.value.redo()
            changed()
        }

        // ── Folien ───────────────────────────────────────────────────────

        function goTo(i) {
            if (i === current.value) return
            commitEdit()
            dropEmptyNew()
            current.value = i
            selected.value = -1
        }

        function addSlide(layout) {
            commitEdit()
            dropEmptyNew()
            if (attempt(() => doc.value.addSlide(current.value, layout || undefined))) {
                current.value++
                selected.value = -1
            }
        }

        function duplicateSlide() {
            commitEdit()
            dropEmptyNew()
            if (attempt(() => doc.value.duplicateSlide(current.value))) {
                current.value++
                selected.value = -1
            }
        }

        function deleteSlide() {
            commitEdit()
            pendingNew = -1
            attempt(() => doc.value.deleteSlide(current.value))
            selected.value = -1
        }

        function moveSlide(delta) {
            commitEdit()
            dropEmptyNew()
            const to = current.value + delta
            if (to < 0 || to >= slides.value.length) return
            if (attempt(() => doc.value.moveSlide(current.value, to))) current.value = to
        }

        function onThumbMoved({ oldIndex, newIndex }) {
            commitEdit()
            const was = current.value
            const done = attempt(() => doc.value.moveSlide(oldIndex, newIndex))
            if (!done) return
            if (was === oldIndex) current.value = newIndex
            else if (oldIndex < was && was <= newIndex) current.value = was - 1
            else if (newIndex <= was && was < oldIndex) current.value = was + 1
        }

        function onStageClick() {
            canvas.value?.blur()
            onSelect(-1)
        }

        // ── Tastatur ─────────────────────────────────────────────────────

        function onKeydown(event) {
            if (!doc.value) return
            const mod = event.ctrlKey || event.metaKey
            const key = event.key.toLowerCase()
            const inEdit = !!event.target?.closest?.('[contenteditable="true"]')
            if (mod && (key === 'z' || key === 'y')) {
                // Mit ungesicherter Eingabe im Textfeld gilt das Rückgängig des Browsers
                if (inEdit && canvas.value?.isEditDirty()) return
                event.preventDefault()
                if (props.readOnly) return
                if (key === 'y' || event.shiftKey) redo()
                else undo()
                return
            }
            if (inEdit || mod || event.altKey || props.readOnly) return
            if ((key === 'delete' || key === 'backspace') && selected.value >= 0) {
                event.preventDefault()
                deleteShape()
            } else if (key.startsWith('arrow') && selected.value >= 0) {
                const shape = slide.value.shapes[selected.value]
                if (!shape || shape.movable === false || shape.readonly) return
                event.preventDefault()
                const step = event.shiftKey ? 10 : 1
                const dx = key === 'arrowleft' ? -step : key === 'arrowright' ? step : 0
                const dy = key === 'arrowup' ? -step : key === 'arrowdown' ? step : 0
                attempt(() => doc.value.moveShape(current.value, selected.value, { x: shape.x + dx, y: shape.y + dy }))
            } else if (key === 'pagedown' || key === 'pageup') {
                event.preventDefault()
                goTo(Math.max(0, Math.min(slides.value.length - 1, current.value + (key === 'pagedown' ? 1 : -1))))
            }
        }

        // ── Größe der Bühne, Aufräumen ───────────────────────────────────

        function measure() {
            const el = stageEl.value
            if (el) stage.value = { w: el.clientWidth, h: el.clientHeight }
        }

        onMounted(() => {
            measure()
            if (typeof ResizeObserver !== 'undefined' && stageEl.value) {
                observer = new ResizeObserver(measure)
                observer.observe(stageEl.value)
            }
        })

        watch(stageEl, () => nextTick(measure))

        onBeforeUnmount(() => {
            observer?.disconnect()
            for (const url of urlList) URL.revokeObjectURL(url)
        })

        load()
        watch(() => props.bytes, () => { load(); nextTick(measure) })

        // ── Vertrag mit dem Rahmen ───────────────────────────────────────

        expose({
            /** Datei im Originalformat (eine offene Texteingabe wird vorher übernommen) */
            async getBytes() {
                if (!doc.value) throw new Error('no document')
                commitEdit()
                dropEmptyNew()
                return { bytes: doc.value.toBytes() }
            },
            /** Der Rahmen hat erfolgreich gespeichert */
            markSaved() {
                doc.value?.markSaved()
                emitDirty()
            },
        })

        return {
            t, FORMATS, doc, loadError, current, selected, order, fmt, layouts, canvas, stageEl, rootEl,
            slides, slide, canUndo, canRedo, canFormat, thumbScale, scale, urlFor,
            onSelect, onCommit, onMove, onSelection, addTextbox, deleteShape, applyFormat, undo, redo,
            goTo, addSlide, duplicateSlide, deleteSlide, moveSlide, onThumbMoved, onStageClick, onKeydown,
        }
    },
}
</script>

<style>
.slides-editor {
    display: flex;
    flex-direction: column;
    width: 100%;
    height: 100%;
    min-height: 0;
    background: var(--oserp-surface);
    outline: none;
}

.slides-editor__toolbar {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: var(--oserp-gap-xs);
    padding: var(--oserp-gap-xs) var(--oserp-gap);
    border-bottom: 1px solid var(--oserp-border);
    background: var(--oserp-section-head-bg);
}

.slides-editor__sep {
    align-self: stretch;
    width: 1px;
    margin: var(--oserp-gap-xs) var(--oserp-gap-sm);
    background: var(--oserp-border);
}

.slides-editor__failed {
    padding: var(--oserp-gap-xl);
    color: var(--oserp-text-muted);
}

.slides-editor__body {
    display: flex;
    flex: 1;
    min-height: 0;
}

.slides-editor__thumbs {
    display: flex;
    flex: none;
    flex-direction: column;
    gap: var(--oserp-gap);
    width: 200px;
    padding: var(--oserp-gap);
    overflow-y: auto;
    border-right: 1px solid var(--oserp-border);
    background: var(--oserp-surface-soft);
}

.slides-editor__thumb {
    position: relative;
    display: flex;
    flex: none;
    gap: var(--oserp-gap-xs);
    align-items: flex-start;
    padding: var(--oserp-gap-xs);
    border: 2px solid transparent;
    border-radius: var(--oserp-radius-sm);
    cursor: pointer;
}

.slides-editor__thumb--active {
    border-color: var(--oserp-primary);
    background: var(--oserp-primary-soft);
}

.slides-editor__thumb .slides-canvas {
    border: 1px solid var(--oserp-border);
    pointer-events: none;
}

.slides-editor__thumbno {
    min-width: 1.2em;
    color: var(--oserp-text-muted);
    font-size: 0.75em;
}

.slides-editor__stage {
    display: flex;
    flex: 1;
    align-items: center;
    justify-content: center;
    min-width: 0;
    overflow: auto;
    background: var(--oserp-surface-soft);
}

.slides-editor__stage > .slides-canvas {
    box-shadow: 0 1px 6px var(--oserp-border);
}

.slides-editor__status {
    display: flex;
    gap: var(--oserp-gap-lg);
    padding: var(--oserp-gap-xs) var(--oserp-gap);
    border-top: 1px solid var(--oserp-border);
    background: var(--oserp-section-head-bg);
    font-size: 0.8125em;
}

.slides-editor__muted {
    color: var(--oserp-text-muted);
}
</style>
