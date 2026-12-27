<!-- src/core/components/filemanager/editor/pdf-editor.vue -->
<!--
    PDF-Editor für den Dateimanager: Seiten ansehen, markieren (Pfeil, Kreis,
    Rechteck, Freihandstift), Text setzen, Stellen abdecken sowie Seiten drehen,
    löschen und umsortieren — direkt im Browser, ohne Dienst.

    Ein PDF ist kein Fließtext: der vorhandene Inhalt wird nie verändert. Die
    Bearbeitung ist nicht-destruktiv und besteht aus einer Liste von Operationen
    auf dem Original (src/core/lib/pdf/session.js); jede Markierung ist sofort
    übernommen und einzeln rückgängig zu machen. Erst beim Speichern schreibt
    pdf-lib die Markierungen als Vektorgrafik beziehungsweise Text in den
    Seiteninhalt (src/core/lib/pdf/write.js) — nichts wird gerastert.
    Angezeigt wird mit pdf.js (render.js); gerendert werden nur die Seiten im
    Sichtfeld.

    Grenzen, die als Warnung gemeldet werden: verschlüsselte Dateien werden nicht
    geöffnet; Signaturen werden durch Speichern ungültig; Formulare bleiben
    erhalten, sind hier aber nicht ausfüllbar; „Abdecken“ schwärzt nicht (der Text
    darunter bleibt in der Datei); PDF/A kann seine Konformität verlieren.
    Ohne Änderung kommen die Originalbytes unverändert zurück.

    Vertrag mit dem Rahmen:
      Props   bytes (Uint8Array), name, ext (klein, ohne Punkt), readOnly
      Emits   dirty (Boolean), warnings ([{ code, count?, detail? }]), failed (Error mit code)
      expose  getBytes() → { bytes }, markSaved()
-->
<template>
    <div class="pdf-editor" :aria-busy="loading">
        <div class="pdf-editor__bar">
            <div v-if="!readOnly" class="pdf-editor__group">
                <v-btn
                    icon
                    size="small"
                    variant="text"
                    :disabled="!canUndo"
                    :aria-label="t('FileEditor.pdf.undo')"
                    @click="undo"
                >
                    <v-icon>mdi-undo</v-icon>
                    <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.pdf.undoTip') }}</v-tooltip>
                </v-btn>
                <v-btn
                    icon
                    size="small"
                    variant="text"
                    :disabled="!canRedo"
                    :aria-label="t('FileEditor.pdf.redo')"
                    @click="redo"
                >
                    <v-icon>mdi-redo</v-icon>
                    <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.pdf.redoTip') }}</v-tooltip>
                </v-btn>
            </div>

            <div v-if="!readOnly" class="pdf-editor__group pdf-editor__tools">
                <v-btn
                    v-for="item in TOOLS"
                    :key="item.id"
                    size="small"
                    variant="text"
                    class="pdf-editor__tool"
                    :class="{ 'pdf-editor__tool--active': tool === item.id }"
                    :prepend-icon="item.icon"
                    :aria-pressed="tool === item.id"
                    :disabled="!ready"
                    @click="selectTool(item.id)"
                >
                    {{ t('FileEditor.pdf.tools.' + item.id) }}
                </v-btn>
            </div>

            <v-spacer />

            <span v-if="ready" class="pdf-editor__info">
                {{ t('FileEditor.pdf.pageOf', { page: currentPage, count: pageList.length }) }}
                · {{ Math.round(zoom * 100) }} %
            </span>

            <div class="pdf-editor__group">
                <v-btn icon size="small" variant="text" :disabled="!ready" :aria-label="t('FileEditor.pdf.zoomOut')" @click="zoomBy(1 / 1.25)">
                    <v-icon>mdi-magnify-minus-outline</v-icon>
                    <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.pdf.zoomOut') }}</v-tooltip>
                </v-btn>
                <v-btn icon size="small" variant="text" :disabled="!ready" :aria-label="t('FileEditor.pdf.zoomIn')" @click="zoomBy(1.25)">
                    <v-icon>mdi-magnify-plus-outline</v-icon>
                    <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.pdf.zoomIn') }}</v-tooltip>
                </v-btn>
                <v-btn icon size="small" variant="text" :disabled="!ready" :aria-label="t('FileEditor.pdf.zoomFit')" @click="zoomFit">
                    <v-icon>mdi-fit-to-page-outline</v-icon>
                    <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.pdf.zoomFit') }}</v-tooltip>
                </v-btn>
            </div>
        </div>

        <!-- Optionen des gewählten Werkzeugs -->
        <div v-if="tool && !readOnly" class="pdf-editor__options">
            <div class="pdf-editor__swatches" role="group" :aria-label="t('FileEditor.pdf.color.label')">
                <button
                    v-for="c in swatches"
                    :key="c.value"
                    type="button"
                    class="pdf-editor__swatch"
                    :class="{ 'pdf-editor__swatch--active': activeColor === c.value }"
                    :style="{ background: c.value }"
                    :aria-label="t('FileEditor.pdf.color.' + c.id)"
                    :aria-pressed="activeColor === c.value"
                    @click="setColor(c.value)"
                >
                    <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.pdf.color.' + c.id) }}</v-tooltip>
                </button>
            </div>

            <v-btn-toggle
                v-if="isShapeTool"
                v-model="thick"
                mandatory
                density="compact"
                variant="outlined"
                divided
            >
                <v-btn :value="false" size="small">{{ t('FileEditor.pdf.thin') }}</v-btn>
                <v-btn :value="true" size="small">{{ t('FileEditor.pdf.thick') }}</v-btn>
            </v-btn-toggle>

            <v-select
                v-if="tool === 'text'"
                v-model="textSize"
                :items="TEXT_SIZES"
                density="compact"
                hide-details
                variant="outlined"
                class="pdf-editor__size"
                :label="t('FileEditor.pdf.textSize')"
            />

            <span class="pdf-editor__hint">{{ t('FileEditor.pdf.hint.' + tool) }}</span>
        </div>

        <div ref="stage" class="pdf-editor__stage" @scroll.passive="onScroll">
            <v-progress-circular v-if="loading" indeterminate class="pdf-editor__center" />
            <div v-else-if="errorText" class="pdf-editor__center pdf-editor__error">
                <v-icon size="32">mdi-file-alert-outline</v-icon>
                <span>{{ errorText }}</span>
            </div>
            <div v-else class="pdf-editor__pages">
                <div
                    v-for="(entry, index) in pageList"
                    :key="entry.orig"
                    :ref="(el) => setPageEl(entry.orig, el)"
                    class="pdf-editor__page"
                >
                    <div class="pdf-editor__page-head" :style="{ width: entry.slot.width * zoom + 'px' }">
                        <span class="pdf-editor__page-label">{{ t('FileEditor.pdf.page', { page: index + 1 }) }}</span>
                        <template v-if="!readOnly">
                            <v-btn icon size="x-small" variant="text" :aria-label="t('FileEditor.pdf.rotateLeft')" @click="rotatePage(entry.orig, -1)">
                                <v-icon>mdi-rotate-left</v-icon>
                                <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.pdf.rotateLeft') }}</v-tooltip>
                            </v-btn>
                            <v-btn icon size="x-small" variant="text" :aria-label="t('FileEditor.pdf.rotateRight')" @click="rotatePage(entry.orig, 1)">
                                <v-icon>mdi-rotate-right</v-icon>
                                <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.pdf.rotateRight') }}</v-tooltip>
                            </v-btn>
                            <v-btn icon size="x-small" variant="text" :disabled="index === 0" :aria-label="t('FileEditor.pdf.moveUp')" @click="movePage(entry.orig, -1)">
                                <v-icon>mdi-arrow-up</v-icon>
                                <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.pdf.moveUp') }}</v-tooltip>
                            </v-btn>
                            <v-btn icon size="x-small" variant="text" :disabled="index === pageList.length - 1" :aria-label="t('FileEditor.pdf.moveDown')" @click="movePage(entry.orig, 1)">
                                <v-icon>mdi-arrow-down</v-icon>
                                <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.pdf.moveDown') }}</v-tooltip>
                            </v-btn>
                            <v-btn icon size="x-small" variant="text" :disabled="pageList.length < 2" :aria-label="t('FileEditor.pdf.deletePage')" @click="deletePage(entry.orig)">
                                <v-icon>mdi-trash-can-outline</v-icon>
                                <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.pdf.deletePage') }}</v-tooltip>
                            </v-btn>
                        </template>
                    </div>
                    <pdf-page-view
                        :renderer="renderer"
                        :orig="entry.orig"
                        :base="entry.base"
                        :extra="entry.rotate"
                        :zoom="zoom"
                        :marks="entry.marks"
                        :draft="draft && draft.page === entry.orig ? draft : null"
                        :active="!readOnly && !!tool"
                        :editor="editor && editor.page === entry.orig ? editor : null"
                        :placeholder="t('FileEditor.pdf.textPlaceholder')"
                        @pointer="onPointer"
                        @text-input="onTextInput"
                        @text-commit="commitText"
                        @text-cancel="cancelText"
                        @render-error="onRenderError(entry.orig)"
                    />
                </div>
            </div>
        </div>

        <div v-if="saving" class="pdf-editor__saving">
            <span>{{ t('FileEditor.pdf.saving') }}</span>
            <v-progress-linear indeterminate />
        </div>
    </div>
</template>

<script>
import { computed, nextTick, onBeforeUnmount, onMounted, reactive, ref, shallowRef, toRaw, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import PdfPageView from './pdf-page-view.vue'
import { inspectPdf } from '@/core/lib/pdf/inspect.js'
import { createPdfSession } from '@/core/lib/pdf/session.js'
import { applyOps } from '@/core/lib/pdf/write.js'
import { editWarnings } from '@/core/lib/pdf/warnings.js'
import { baseSize, displaySize, normRotation } from '@/core/lib/pdf/geometry.js'
import { openRenderer } from '@/core/lib/pdf/render.js'

const ZOOM_MIN = 0.1
const ZOOM_MAX = 6
/** Rand der Bühne und Abstand der Seiten (Pixel), für das Einpassen */
const STAGE_PADDING = 32
/** Obergrenze für „Einpassen“: breiter wird eine Seite nicht gezogen, sonst sieht man nur einen Ausschnitt */
const FIT_MAX = 1.5

/** Werkzeuge: Formen wie im Bildeditor, dazu Text und Abdecken */
const TOOLS = [
    { id: 'arrow', icon: 'mdi-arrow-top-right' },
    { id: 'ellipse', icon: 'mdi-ellipse-outline' },
    { id: 'rect', icon: 'mdi-rectangle-outline' },
    { id: 'pen', icon: 'mdi-draw' },
    { id: 'text', icon: 'mdi-format-text' },
    { id: 'cover', icon: 'mdi-rectangle' },
]
const SHAPE_TOOLS = ['arrow', 'ellipse', 'rect', 'pen']
// Markierfarben (Daten, keine Farben der Oberfläche): wie bei den Auftragsbildern
const SWATCHES = [
    { id: 'red', value: '#e53935' },
    { id: 'yellow', value: '#fdd835' },
    { id: 'white', value: '#ffffff' },
    { id: 'black', value: '#000000' },
]
const COVER_SWATCHES = SWATCHES.filter((c) => c.id === 'white' || c.id === 'black')
/** Strichstärken in PDF-Punkten */
const WIDTH_THIN = 2
const WIDTH_THICK = 5
const TEXT_SIZES = [10, 12, 14, 18, 24, 36, 48]

export default {
    name: 'PdfEditor',
    components: { PdfPageView },
    props: {
        /** Dateiinhalt */
        bytes: { type: Uint8Array, required: true },
        name: { type: String, default: '' },
        /** Dateiendung, klein, ohne Punkt */
        ext: { type: String, default: '' },
        readOnly: { type: Boolean, default: false },
    },
    emits: ['dirty', 'warnings', 'failed'],
    setup(props, { emit, expose }) {
        const { t, te } = useI18n()

        // ───────────────────────── Zustand ─────────────────────────

        const session = shallowRef(null)
        const renderer = shallowRef(null)
        /** Zählt jede Änderung des Verlaufs hoch, damit abgeleitete Werte neu rechnen */
        const revision = ref(0)
        const loading = ref(true)
        const errorText = ref('')
        const saving = ref(false)
        const info = shallowRef(null)
        const openWarnings = shallowRef([])
        const failedPages = reactive(new Set())

        const tool = ref('')
        const color = ref(SWATCHES[0].value)
        const coverColor = ref('#ffffff')
        const thick = ref(false)
        const textSize = ref(14)
        const draft = shallowRef(null)
        const editor = shallowRef(null)

        const stage = ref(null)
        const stageWidth = ref(0)
        const view = reactive({ fit: true, zoom: 1 })
        const currentPage = ref(1)
        const pageEls = new Map()

        const ready = computed(() => !!session.value && !loading.value && !errorText.value)
        const model = computed(() => {
            revision.value
            return session.value ? session.value.model() : { pages: [], covers: 0 }
        })
        /** Seiten in Ausgabereihenfolge mit Größen für die Anzeige */
        const pageList = computed(() => {
            const pages = info.value ? info.value.pages : []
            return model.value.pages.map((p) => {
                const base = baseSize(pages[p.orig])
                const rotate = normRotation(p.rotate)
                return { orig: p.orig, rotate, base, slot: displaySize(base, rotate), marks: p.marks }
            })
        })
        const canUndo = computed(() => (revision.value, !!session.value && session.value.canUndo()))
        const canRedo = computed(() => (revision.value, !!session.value && session.value.canRedo()))

        const isShapeTool = computed(() => SHAPE_TOOLS.includes(tool.value))
        const swatches = computed(() => (tool.value === 'cover' ? COVER_SWATCHES : SWATCHES))
        const activeColor = computed(() => (tool.value === 'cover' ? coverColor.value : color.value))
        function setColor(value) {
            if (tool.value === 'cover') coverColor.value = value
            else color.value = value
            if (editor.value) editor.value = { ...editor.value, color: value }
        }

        // ───────────────────────── Zoom ─────────────────────────

        const fitZoom = computed(() => {
            const widest = pageList.value.reduce((m, p) => Math.max(m, p.slot.width), 0)
            if (!widest || !stageWidth.value) return 1
            return Math.min(FIT_MAX, Math.max(ZOOM_MIN, (stageWidth.value - STAGE_PADDING * 2) / widest))
        })
        const zoom = computed(() => (view.fit ? fitZoom.value : view.zoom))

        function zoomBy(factor) {
            const next = Math.min(ZOOM_MAX, Math.max(ZOOM_MIN, zoom.value * factor))
            view.fit = false
            view.zoom = next
        }
        function zoomFit() {
            view.fit = true
        }

        let observer = null
        function measureStage() {
            if (stage.value) stageWidth.value = stage.value.clientWidth
        }

        // ───────────────────────── Seitenzahl beim Scrollen ─────────────────────────

        let scrollFrame = 0
        function onScroll() {
            if (scrollFrame) return
            scrollFrame = requestAnimationFrame(() => {
                scrollFrame = 0
                updateCurrentPage()
            })
        }
        function updateCurrentPage() {
            const el = stage.value
            if (!el) return
            // Erste Seite, deren Unterkante unterhalb eines Drittels der sichtbaren Höhe liegt
            const line = el.scrollTop + el.clientHeight / 3
            const list = pageList.value
            for (let i = 0; i < list.length; i++) {
                const node = pageEls.get(list[i].orig)
                if (node && node.offsetTop + node.offsetHeight > line) {
                    currentPage.value = i + 1
                    return
                }
            }
            currentPage.value = list.length || 1
        }
        function setPageEl(orig, el) {
            if (el) pageEls.set(orig, el)
            else pageEls.delete(orig)
        }

        // ───────────────────────── Laden ─────────────────────────

        function errorMessage(e) {
            const key = 'FileEditor.pdf.error.' + (e && e.code)
            return te(key) ? t(key) : t('FileEditor.pdf.error.unknown')
        }

        let loadId = 0
        let baseBytes = null
        async function load() {
            const id = ++loadId
            loading.value = true
            errorText.value = ''
            tool.value = ''
            draft.value = null
            editor.value = null
            failedPages.clear()
            session.value = null
            if (renderer.value) { renderer.value.destroy(); renderer.value = null }
            try {
                const raw = toRaw(props.bytes)
                const opened = await inspectPdf(raw)
                const r = await openRenderer(raw).catch((e) => {
                    throw Object.assign(new Error(e && e.message ? e.message : 'pdf.js'), { code: e && e.name === 'PasswordException' ? 'encrypted' : 'invalid' })
                })
                if (id !== loadId) { r.destroy(); return }
                baseBytes = raw
                info.value = { pages: opened.pages, count: opened.pageCount }
                openWarnings.value = opened.warnings
                renderer.value = r
                session.value = createPdfSession(opened.pageCount)
                lastDirty = false
                lastWarnings = ''
                revision.value++
                view.fit = true
                currentPage.value = 1
                loading.value = false
                await nextTick()
                measureStage()
                sync()
            } catch (e) {
                if (id !== loadId) return
                loading.value = false
                errorText.value = errorMessage(e)
                const err = e instanceof Error ? e : new Error(String(e))
                if (!err.code) err.code = 'invalid'
                emit('failed', err)
            }
        }

        const sameBytes = (a, b) => {
            if (a === b) return true
            if (!a || !b || a.length !== b.length) return false
            for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) return false
            return true
        }
        watch(() => props.bytes, (bytes) => {
            // Nach dem Speichern lädt der Rahmen dieselben Bytes oft neu: dann Verlauf behalten
            if (session.value && sameBytes(baseBytes, toRaw(bytes))) return
            load()
        })

        // ───────────────────────── Meldungen an den Rahmen ─────────────────────────

        let lastDirty = false
        let lastWarnings = ''
        function sync() {
            if (!session.value) return
            const dirty = session.value.isDirty()
            if (dirty !== lastDirty) {
                lastDirty = dirty
                emit('dirty', dirty)
            }
            const list = [...openWarnings.value, ...editWarnings(model.value)]
            if (failedPages.size) list.push({ code: 'render_failed', count: failedPages.size })
            const key = JSON.stringify(list)
            if (key !== lastWarnings) {
                lastWarnings = key
                emit('warnings', list)
            }
        }
        function changed() {
            revision.value++
            sync()
        }
        function onRenderError(orig) {
            if (failedPages.has(orig)) return
            failedPages.add(orig)
            sync()
        }

        // ───────────────────────── Verlauf ─────────────────────────

        function undo() {
            if (!session.value || !session.value.canUndo()) return
            commitText()
            session.value.undo()
            changed()
        }
        function redo() {
            if (!session.value || !session.value.canRedo()) return
            session.value.redo()
            changed()
        }
        function onKey(e) {
            if (props.readOnly || !(e.ctrlKey || e.metaKey) || e.altKey) return
            const el = e.target
            if (el && (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA' || el.isContentEditable)) return
            const k = e.key.toLowerCase()
            if (k === 'z' && !e.shiftKey) undo()
            else if (k === 'y' || (k === 'z' && e.shiftKey)) redo()
            else return
            e.preventDefault()
        }

        // ───────────────────────── Werkzeuge und Markieren ─────────────────────────

        function selectTool(id) {
            commitText()
            draft.value = null
            tool.value = tool.value === id ? '' : id
        }

        const markWidth = () => (thick.value ? WIDTH_THICK : WIDTH_THIN)

        /** Ist das mehr als ein bloßer Tipp? */
        function isVisible(op) {
            if (op.type === 'cover') return Math.abs(op.b.x - op.a.x) > 2 && Math.abs(op.b.y - op.a.y) > 2
            if (op.shape === 'pen') {
                let length = 0
                for (let i = 1; i < op.points.length; i++) length += Math.hypot(op.points[i].x - op.points[i - 1].x, op.points[i].y - op.points[i - 1].y)
                return length > op.width
            }
            return Math.hypot(op.b.x - op.a.x, op.b.y - op.a.y) > op.width * 2
        }

        function onPointer({ phase, point, orig }) {
            if (props.readOnly || !tool.value || saving.value) return
            if (tool.value === 'text') {
                if (phase === 'down') openText(orig, point)
                return
            }
            if (phase === 'down') {
                commitText()
                draft.value = tool.value === 'cover'
                    ? { type: 'cover', page: orig, color: coverColor.value, a: point, b: point }
                    : { type: 'draw', page: orig, shape: tool.value, color: color.value, width: markWidth(), a: point, b: point, points: [point] }
                return
            }
            const d = draft.value
            if (!d || d.page !== orig) return
            if (phase === 'move') {
                const next = { ...d, b: point }
                if (d.shape === 'pen') {
                    // Punkte, die fast aufeinander liegen, bringen nichts
                    const last = d.points[d.points.length - 1]
                    if (Math.hypot(point.x - last.x, point.y - last.y) >= Math.max(0.5, d.width / 4)) next.points = [...d.points, point]
                }
                draft.value = next
            } else if (phase === 'up') {
                const op = { ...d, b: point }
                if (d.shape === 'pen') {
                    op.points = [...d.points, point]
                } else {
                    delete op.points
                }
                draft.value = null
                if (!isVisible(op)) return
                session.value.push(op)
                changed()
            } else {
                draft.value = null
            }
        }

        // ───────────────────────── Text ─────────────────────────

        function openText(orig, point) {
            commitText()
            const page = pageList.value.find((p) => p.orig === orig)
            // Der Text steht in der Anzeige aufrecht: gegen die Drehung der Seite gedreht ablegen
            const rot = normRotation(360 - (page ? page.rotate : 0))
            editor.value = { page: orig, x: point.x, y: point.y, size: textSize.value, color: color.value, rot, text: '' }
        }
        function onTextInput(value) {
            if (editor.value) editor.value = { ...editor.value, text: value }
        }
        function commitText() {
            const e = editor.value
            if (!e) return
            editor.value = null
            if (!e.text.trim() || !session.value) return
            session.value.push({ type: 'text', page: e.page, x: e.x, y: e.y, size: e.size, color: e.color, rot: e.rot, text: e.text })
            changed()
        }
        function cancelText() {
            editor.value = null
        }
        watch(textSize, (v) => {
            if (editor.value) editor.value = { ...editor.value, size: v }
        })

        // ───────────────────────── Seiten ─────────────────────────

        function rotatePage(orig, delta) {
            commitText()
            session.value.rotatePage(orig, delta)
            changed()
        }
        function movePage(orig, dir) {
            commitText()
            session.value.movePage(orig, dir)
            changed()
        }
        function deletePage(orig) {
            commitText()
            if (session.value.deletePage(orig)) changed()
        }

        // ───────────────────────── Speichern ─────────────────────────

        /**
         * Aktuellen Stand als Datei. Ohne Änderung kommen die Originalbytes zurück.
         *
         * @returns {Promise<{ bytes: Uint8Array }>}
         */
        async function getBytes() {
            if (!session.value) throw new Error('pdf-not-loaded')
            if (props.readOnly) return { bytes: toRaw(props.bytes) }
            commitText()
            saving.value = true
            try {
                const r = await applyOps(toRaw(props.bytes), session.value.ops())
                return { bytes: r.bytes }
            } finally {
                saving.value = false
            }
        }

        /** Der Rahmen hat gespeichert: dieser Stand gilt jetzt als unverändert */
        function markSaved() {
            if (!session.value) return
            session.value.markSaved()
            sync()
        }

        expose({ getBytes, markSaved })

        onMounted(() => {
            observer = new ResizeObserver(measureStage)
            if (stage.value) observer.observe(stage.value)
            window.addEventListener('keydown', onKey)
            load()
        })
        onBeforeUnmount(() => {
            if (observer) observer.disconnect()
            if (scrollFrame) cancelAnimationFrame(scrollFrame)
            window.removeEventListener('keydown', onKey)
            if (renderer.value) renderer.value.destroy()
            loadId++
        })

        return {
            t,
            TOOLS, TEXT_SIZES,
            // Zustand
            ready, loading, errorText, saving, tool, thick, textSize, draft, editor, stage, renderer,
            pageList, currentPage, zoom, canUndo, canRedo, isShapeTool, swatches, activeColor,
            // Aktionen
            zoomBy, zoomFit, onScroll, setPageEl, undo, redo, selectTool, setColor,
            onPointer, onTextInput, commitText, cancelText, onRenderError,
            rotatePage, movePage, deletePage,
        }
    },
}
</script>

<style>
.pdf-editor {
    position: relative;
    display: flex;
    flex-direction: column;
    width: 100%;
    height: 100%;
    min-height: 0;
    background: var(--oserp-surface-soft);
}

.pdf-editor__bar,
.pdf-editor__options {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap-xs) var(--oserp-gap);
    border-bottom: 1px solid var(--oserp-border);
}

.pdf-editor__bar {
    background: var(--oserp-section-head-bg);
}

.pdf-editor__options {
    background: var(--oserp-surface);
}

.pdf-editor__group {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-xs);
}

.pdf-editor__tools {
    padding-left: var(--oserp-gap-sm);
    border-left: 1px solid var(--oserp-border);
}

.pdf-editor__tool {
    border-radius: var(--oserp-radius-sm);
}

.pdf-editor__tool--active {
    background: var(--oserp-primary-soft);
    color: var(--oserp-primary-strong);
}

.pdf-editor__info,
.pdf-editor__hint {
    color: var(--oserp-text-muted);
    font-size: 0.875rem;
    white-space: nowrap;
}

.pdf-editor__hint {
    white-space: normal;
}

.pdf-editor__size {
    width: 7.5rem;
    flex: none;
}

.pdf-editor__swatches {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
}

.pdf-editor__swatch {
    width: 1.75rem;
    height: 1.75rem;
    padding: 0;
    border: 2px solid var(--oserp-border);
    border-radius: 50%;
    cursor: pointer;
}

.pdf-editor__swatch--active {
    border-color: var(--oserp-primary);
    box-shadow: 0 0 0 2px var(--oserp-primary-soft);
}

.pdf-editor__stage {
    position: relative;
    display: flex;
    flex: 1;
    min-height: 0;
    padding: var(--oserp-gap-lg);
    overflow: auto;
}

.pdf-editor__center {
    margin: auto;
}

.pdf-editor__error {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: var(--oserp-gap-sm);
    color: var(--oserp-text-muted);
    text-align: center;
}

.pdf-editor__pages {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-lg);
    margin: 0 auto;
    min-width: min-content;
}

.pdf-editor__page {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: var(--oserp-gap-xs);
}

.pdf-editor__page-head {
    display: flex;
    align-items: center;
    justify-content: flex-end;
    gap: var(--oserp-gap-xs);
    min-width: 12rem;
}

.pdf-editor__page-label {
    margin-right: auto;
    color: var(--oserp-text-muted);
    font-size: 0.875rem;
}

.pdf-editor__saving {
    position: absolute;
    inset: auto 0 0 0;
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-xs);
    padding: var(--oserp-gap) var(--oserp-gap-lg);
    background: var(--oserp-surface);
    border-top: 1px solid var(--oserp-border);
}
</style>
