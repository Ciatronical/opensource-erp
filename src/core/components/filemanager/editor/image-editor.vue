<!-- src/core/components/filemanager/editor/image-editor.vue -->
<!--
    Bildeditor für den Dateimanager: Zuschneiden, Drehen, Spiegeln, Begradigen,
    Skalieren, Helligkeit/Kontrast, Farbkorrektur, Text, einfache Filter und
    Markieren (Pfeil, Kreis, Rechteck, Freihandstift) — direkt im Browser, ohne
    Ebenen. Das Markieren folgt dem Vorbild der Auftragsbilder
    (order-images.editor.dialog.vue): Form und Farbe wählen, auf dem Bild ziehen,
    fertig — jeder Strich ist sofort übernommen und einzeln rückgängig zu machen.

    Die Bearbeitung ist nicht-destruktiv: das Original bleibt unverändert, der
    Verlauf ist eine Liste von Operationen (src/core/lib/image/). Angezeigt wird
    eine verkleinerte Kopie (flüssige Regler auch bei großen Fotos); die volle
    Auflösung wird erst beim Speichern gerechnet, in einem Web Worker.

    Gespeichert wird im Originalformat: PNG verlustfrei mit fast-png (nicht über
    Canvas), JPEG/WebP über den Browser (verlustbehaftet, wird als Warnung
    gemeldet). Ohne Änderung kommen die Originalbytes unverändert zurück.

    Vertrag mit dem Rahmen:
      Props   bytes (Uint8Array), name, ext (klein, ohne Punkt), readOnly
      Emits   dirty (Boolean), warnings ([{ code, count?, detail? }]), failed (Error)
      expose  getBytes() → { bytes, ext? }, markSaved()
-->
<template>
    <div class="image-editor">
        <div class="image-editor__bar">
            <div v-if="!readOnly" class="image-editor__group">
                <v-btn
                    icon
                    size="small"
                    variant="text"
                    :disabled="!canUndo"
                    :aria-label="t('FileEditor.image.undo')"
                    @click="undo"
                >
                    <v-icon>mdi-undo</v-icon>
                    <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.image.undoTip') }}</v-tooltip>
                </v-btn>
                <v-btn
                    icon
                    size="small"
                    variant="text"
                    :disabled="!canRedo"
                    :aria-label="t('FileEditor.image.redo')"
                    @click="redo"
                >
                    <v-icon>mdi-redo</v-icon>
                    <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.image.redoTip') }}</v-tooltip>
                </v-btn>
            </div>

            <div v-if="!readOnly" class="image-editor__group image-editor__tools">
                <v-btn
                    v-for="item in toolButtons"
                    :key="item.id"
                    size="small"
                    variant="text"
                    class="image-editor__tool"
                    :class="{ 'image-editor__tool--active': tool === item.id }"
                    :prepend-icon="item.icon"
                    :disabled="!ready"
                    @click="item.action"
                >
                    {{ t('FileEditor.image.tools.' + item.id) }}
                </v-btn>
            </div>

            <v-spacer />

            <v-switch
                v-if="canPngCopy"
                v-model="saveAsPng"
                density="compact"
                hide-details
                class="image-editor__switch"
                :label="t('FileEditor.image.saveAsPng')"
            />

            <span v-if="ready" class="image-editor__info">
                {{ t('FileEditor.image.sizeInfo', { width: full.width, height: full.height }) }}
                · {{ Math.round(displayScale * 100) }} %
            </span>

            <div class="image-editor__group">
                <v-btn icon size="small" variant="text" :disabled="!ready" :aria-label="t('FileEditor.image.zoomOut')" @click="zoomBy(1 / 1.25)">
                    <v-icon>mdi-magnify-minus-outline</v-icon>
                    <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.image.zoomOut') }}</v-tooltip>
                </v-btn>
                <v-btn icon size="small" variant="text" :disabled="!ready" :aria-label="t('FileEditor.image.zoomIn')" @click="zoomBy(1.25)">
                    <v-icon>mdi-magnify-plus-outline</v-icon>
                    <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.image.zoomIn') }}</v-tooltip>
                </v-btn>
                <v-btn icon size="small" variant="text" :disabled="!ready" :aria-label="t('FileEditor.image.zoomFit')" @click="zoomFit">
                    <v-icon>mdi-fit-to-screen-outline</v-icon>
                    <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.image.zoomFit') }}</v-tooltip>
                </v-btn>
                <v-btn icon size="small" variant="text" :disabled="!ready" :aria-label="t('FileEditor.image.zoom100')" @click="zoom100">
                    <v-icon>mdi-numeric-1-box-outline</v-icon>
                    <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.image.zoom100') }}</v-tooltip>
                </v-btn>
            </div>
        </div>

        <!-- Regler des gewählten Werkzeugs -->
        <div v-if="tool && !readOnly" class="image-editor__options">
            <template v-if="tool === 'crop'">
                <v-btn-toggle v-model="crop.ratio" mandatory density="compact" variant="outlined" divided>
                    <v-btn v-for="r in ratios" :key="r" :value="r" size="small">{{ ratioLabel(r) }}</v-btn>
                </v-btn-toggle>
                <v-btn
                    v-if="crop.ratio !== 'free' && crop.ratio !== '1:1'"
                    size="small"
                    variant="text"
                    icon
                    :aria-label="t('FileEditor.image.crop.swap')"
                    @click="swapRatio"
                >
                    <v-icon>mdi-phone-rotate-landscape</v-icon>
                    <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.image.crop.swap') }}</v-tooltip>
                </v-btn>
                <span class="image-editor__hint">
                    {{ t('FileEditor.image.crop.selection', { width: Math.round(crop.w), height: Math.round(crop.h) }) }}
                </span>
            </template>

            <template v-else-if="tool === 'resize'">
                <v-btn-toggle v-model="resizing.unit" mandatory density="compact" variant="outlined" divided>
                    <v-btn value="px" size="small">{{ t('FileEditor.image.resize.px') }}</v-btn>
                    <v-btn value="percent" size="small">{{ t('FileEditor.image.resize.percent') }}</v-btn>
                </v-btn-toggle>
                <v-text-field
                    :model-value="resizeShown('w')"
                    type="number"
                    min="1"
                    density="compact"
                    hide-details
                    variant="outlined"
                    class="image-editor__number"
                    :label="t('FileEditor.image.resize.width')"
                    @update:model-value="v => setResize('w', v)"
                />
                <v-btn
                    icon
                    size="small"
                    variant="text"
                    :aria-pressed="resizing.lock"
                    :aria-label="t('FileEditor.image.resize.keepRatio')"
                    :class="{ 'image-editor__tool--active': resizing.lock }"
                    @click="resizing.lock = !resizing.lock"
                >
                    <v-icon>{{ resizing.lock ? 'mdi-link-variant' : 'mdi-link-variant-off' }}</v-icon>
                    <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.image.resize.keepRatio') }}</v-tooltip>
                </v-btn>
                <v-text-field
                    :model-value="resizeShown('h')"
                    type="number"
                    min="1"
                    density="compact"
                    hide-details
                    variant="outlined"
                    class="image-editor__number"
                    :label="t('FileEditor.image.resize.height')"
                    @update:model-value="v => setResize('h', v)"
                />
                <span class="image-editor__hint">
                    {{ t('FileEditor.image.resize.result', { width: resizing.w, height: resizing.h }) }}
                </span>
            </template>

            <template v-else-if="tool === 'light' || tool === 'color' || tool === 'straighten'">
                <div v-for="s in sliders" :key="s.key" class="image-editor__slider">
                    <span class="image-editor__slider-label">{{ t('FileEditor.image.' + tool + '.' + s.key) }}</span>
                    <v-slider
                        v-model="params[s.key]"
                        :min="s.min"
                        :max="s.max"
                        :step="s.step"
                        density="compact"
                        hide-details
                        class="image-editor__range"
                    />
                    <span class="image-editor__slider-value">{{ formatValue(params[s.key], s) }}</span>
                </div>
                <v-btn size="small" variant="text" prepend-icon="mdi-restore" @click="resetParams">
                    {{ t('FileEditor.image.reset') }}
                </v-btn>
            </template>

            <template v-else-if="tool === 'filter'">
                <v-btn-toggle v-model="filter.name" density="compact" variant="outlined" divided>
                    <v-btn v-for="f in filterNames" :key="f" :value="f" size="small">{{ t('FileEditor.image.filter.' + f) }}</v-btn>
                </v-btn-toggle>
                <div v-if="filter.name === 'blur' || filter.name === 'sharpen'" class="image-editor__slider">
                    <span class="image-editor__slider-label">{{ t('FileEditor.image.filter.strength') }}</span>
                    <v-slider
                        v-if="filter.name === 'blur'"
                        v-model="filter.blur"
                        :min="0.5"
                        :max="20"
                        :step="0.5"
                        density="compact"
                        hide-details
                        class="image-editor__range"
                    />
                    <v-slider
                        v-else
                        v-model="filter.sharpen"
                        :min="0.2"
                        :max="3"
                        :step="0.1"
                        density="compact"
                        hide-details
                        class="image-editor__range"
                    />
                </div>
            </template>

            <template v-else-if="tool === 'text'">
                <v-textarea
                    v-model="text.value"
                    rows="1"
                    auto-grow
                    max-rows="4"
                    density="compact"
                    hide-details
                    variant="outlined"
                    autofocus
                    class="image-editor__text-input"
                    :label="t('FileEditor.image.text.label')"
                />
                <div class="image-editor__slider">
                    <span class="image-editor__slider-label">{{ t('FileEditor.image.text.size') }}</span>
                    <v-slider
                        v-model="text.size"
                        :min="8"
                        :max="textMaxSize"
                        :step="1"
                        density="compact"
                        hide-details
                        class="image-editor__range"
                    />
                    <span class="image-editor__slider-value">{{ text.size }} px</span>
                </div>
                <label class="image-editor__color">
                    <span>{{ t('FileEditor.image.text.color') }}</span>
                    <input v-model="text.color" type="color">
                </label>
                <v-btn
                    size="small"
                    variant="outlined"
                    icon
                    :aria-pressed="text.bold"
                    :aria-label="t('FileEditor.image.text.bold')"
                    :class="{ 'image-editor__tool--active': text.bold }"
                    @click="text.bold = !text.bold"
                >
                    <v-icon>mdi-format-bold</v-icon>
                    <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.image.text.bold') }}</v-tooltip>
                </v-btn>
                <span class="image-editor__hint">{{ t('FileEditor.image.text.hint') }}</span>
            </template>

            <template v-else-if="tool === 'mark'">
                <v-btn-toggle v-model="mark.shape" mandatory density="compact" variant="outlined" divided color="primary">
                    <v-btn v-for="item in markShapes" :key="item.value" :value="item.value" size="small" :prepend-icon="item.icon">
                        {{ t('FileEditor.image.mark.' + item.value) }}
                    </v-btn>
                </v-btn-toggle>
                <div class="image-editor__swatches" role="radiogroup" :aria-label="t('FileEditor.image.mark.color')">
                    <button
                        v-for="c in markColors"
                        :key="c"
                        type="button"
                        role="radio"
                        class="image-editor__swatch"
                        :class="{ 'image-editor__swatch--active': c === mark.color }"
                        :style="{ background: c }"
                        :aria-checked="c === mark.color"
                        :aria-label="t('FileEditor.image.mark.color')"
                        @click="mark.color = c"
                    />
                    <label class="image-editor__color">
                        <input v-model="mark.color" type="color" :aria-label="t('FileEditor.image.mark.color')">
                    </label>
                </div>
                <v-btn-toggle v-model="mark.thick" mandatory density="compact" variant="outlined" divided color="primary">
                    <v-btn :value="false" size="small" :aria-label="t('FileEditor.image.mark.thin')">
                        <v-icon size="small">mdi-minus</v-icon>
                        <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.image.mark.thin') }}</v-tooltip>
                    </v-btn>
                    <v-btn :value="true" size="small" :aria-label="t('FileEditor.image.mark.thick')">
                        <v-icon>mdi-minus-thick</v-icon>
                        <v-tooltip activator="parent" location="bottom">{{ t('FileEditor.image.mark.thick') }}</v-tooltip>
                    </v-btn>
                </v-btn-toggle>
                <span class="image-editor__hint">{{ t('FileEditor.image.mark.hint') }}</span>
            </template>

            <v-spacer />
            <!-- Markieren: jeder Strich ist sofort übernommen, es gibt nichts anzuwenden -->
            <v-btn v-if="tool === 'mark'" size="small" variant="flat" color="primary" prepend-icon="mdi-check" @click="cancelTool">
                {{ t('FileEditor.image.mark.done') }}
            </v-btn>
            <template v-else>
                <v-btn size="small" variant="text" @click="cancelTool">{{ t('FileEditor.image.cancel') }}</v-btn>
                <v-btn size="small" variant="flat" color="primary" prepend-icon="mdi-check" :disabled="!canApply" @click="applyTool">
                    {{ t('FileEditor.image.apply') }}
                </v-btn>
            </template>
        </div>

        <div ref="stage" class="image-editor__stage" @wheel.prevent="onWheel">
            <v-progress-circular v-if="loading" indeterminate class="image-editor__center" />
            <div v-else-if="errorText" class="image-editor__center image-editor__error">
                <v-icon size="32">mdi-image-broken-variant</v-icon>
                <span>{{ errorText }}</span>
            </div>
            <div
                v-else
                class="image-editor__sheet"
                :class="{ 'image-editor__sheet--grid': tool === 'straighten' }"
                :style="sheetStyle"
            >
                <canvas ref="canvas" class="image-editor__canvas" :class="{ 'image-editor__canvas--pixels': displayScale > 2 }" />

                <!-- Auswahlrahmen beim Zuschneiden -->
                <div v-if="tool === 'crop'" class="image-editor__overlay">
                    <div
                        class="image-editor__crop"
                        :style="cropStyle"
                        @pointerdown="startDrag('move', $event)"
                    >
                        <span
                            v-for="h in handles"
                            :key="h"
                            class="image-editor__handle"
                            :class="'image-editor__handle--' + h"
                            @pointerdown.stop="startDrag(h, $event)"
                        />
                    </div>
                </div>

                <!-- Markieren: Zeichenfläche über dem Bild (zeigt den Strich, solange gezogen wird) -->
                <canvas
                    v-if="tool === 'mark'"
                    ref="markCanvas"
                    class="image-editor__mark"
                    @pointerdown="markDown"
                    @pointermove="markMove"
                    @pointerup="markUp"
                    @pointercancel="markCancel"
                />

                <!-- Text, bis zum Anwenden verschiebbar -->
                <div v-if="tool === 'text'" class="image-editor__overlay">
                    <div
                        class="image-editor__text"
                        :style="textStyle"
                        @pointerdown="startDrag('text', $event)"
                    >{{ text.value || t('FileEditor.image.text.label') }}</div>
                </div>
            </div>
        </div>

        <div v-if="saving" class="image-editor__saving">
            <span>{{ t('FileEditor.image.saving') }}</span>
            <v-progress-linear :model-value="progress * 100" :indeterminate="progress === 0" />
        </div>
    </div>
</template>

<script>
import { computed, nextTick, onBeforeUnmount, onMounted, reactive, ref, shallowRef, toRaw, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import { openImageSession } from '@/core/lib/image/session.js'
import { browserPlatform, rasterizeText } from '@/core/lib/image/browser.js'
import { outputSize } from '@/core/lib/image/ops.js'
import { rasterizeShape, shapeIsVisible } from '@/core/lib/image/draw.js'
import { fitRatio, moveRect, resizeRect } from '@/core/lib/image/crop-rect.js'

/** Größte Kantenlänge und größte Pixelzahl, die beim Skalieren erlaubt sind */
const MAX_SIDE = 16384
const MAX_PIXELS = 100e6
/** Zoomgrenzen (Bildschirmpixel je Bildpixel) */
const ZOOM_MIN = 0.02
const ZOOM_MAX = 32

const RATIOS = ['free', '1:1', '4:3', '16:9', 'original']
const HANDLES = ['nw', 'n', 'ne', 'e', 'se', 's', 'sw', 'w']
const FILTERS = ['grayscale', 'sepia', 'invert', 'blur', 'sharpen']

/** Formen des Markierwerkzeugs */
const MARK_SHAPES = [
    { value: 'arrow', icon: 'mdi-arrow-top-right' },
    { value: 'ellipse', icon: 'mdi-ellipse-outline' },
    { value: 'rect', icon: 'mdi-rectangle-outline' },
    { value: 'pen', icon: 'mdi-draw' },
]
// Markierfarben, die sich auf Fotos abheben (wie bei den Auftragsbildern) — keine Farben der Oberfläche
const MARK_COLORS = ['#e53935', '#fdd835', '#ffffff', '#111111']

const SLIDERS = {
    light: [
        { key: 'brightness', min: -100, max: 100, step: 1 },
        { key: 'contrast', min: -100, max: 100, step: 1 },
    ],
    color: [
        { key: 'saturation', min: -100, max: 100, step: 1 },
        { key: 'temperature', min: -100, max: 100, step: 1 },
        { key: 'tint', min: -100, max: 100, step: 1 },
        { key: 'gamma', min: 0.2, max: 3, step: 0.05 },
    ],
    straighten: [
        { key: 'angle', min: -45, max: 45, step: 0.1, unit: '°' },
    ],
}

const NEUTRAL = {
    light: { brightness: 0, contrast: 0 },
    color: { saturation: 0, temperature: 0, tint: 0, gamma: 1 },
    straighten: { angle: 0 },
}

export default {
    name: 'ImageEditor',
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
        /** Zählt jede Änderung des Verlaufs hoch, damit abgeleitete Werte neu rechnen */
        const revision = ref(0)
        const loading = ref(true)
        const errorText = ref('')
        const saving = ref(false)
        const progress = ref(0)
        const saveAsPng = ref(false)
        const tool = ref('')

        const stage = ref(null)
        const canvas = ref(null)
        const stageBox = reactive({ w: 0, h: 0 })
        const view = reactive({ fit: true, zoom: 1 })

        const light = reactive({ ...NEUTRAL.light })
        const color = reactive({ ...NEUTRAL.color })
        const straighten = reactive({ ...NEUTRAL.straighten })
        const filter = reactive({ name: '', blur: 3, sharpen: 1 })
        const crop = reactive({ x: 0, y: 0, w: 0, h: 0, ratio: 'free', swap: false })
        const resizing = reactive({ unit: 'px', lock: true, w: 0, h: 0 })
        const text = reactive({ value: '', size: 48, color: '#000000', bold: false, x: 0, y: 0 })
        const mark = reactive({ shape: 'arrow', color: MARK_COLORS[0], thick: false })
        const markCanvas = ref(null)

        const ready = computed(() => !!session.value && !loading.value && !errorText.value)
        const full = computed(() => {
            revision.value
            return session.value ? session.value.size() : { width: 0, height: 0 }
        })
        const canUndo = computed(() => { revision.value; return !!session.value && session.value.canUndo() })
        const canRedo = computed(() => { revision.value; return !!session.value && session.value.canRedo() })
        const canPngCopy = computed(() => {
            return !props.readOnly && ready.value && (session.value.format === 'jpeg' || session.value.format === 'webp')
        })

        // ───────────────────────── Operation in Arbeit ─────────────────────────

        const params = computed(() => ({ light, color, straighten })[tool.value] || {})
        const sliders = computed(() => SLIDERS[tool.value] || [])

        const isNeutral = (kind) => Object.keys(NEUTRAL[kind]).every(k => params.value[k] === NEUTRAL[kind][k])

        /** Die Operation, die „Anwenden“ übernehmen würde (null = nichts zu tun oder keine Reglerwerkzeug) */
        const pendingOp = computed(() => {
            switch (tool.value) {
                case 'light':
                    return isNeutral('light') ? null : { type: 'light', brightness: light.brightness, contrast: light.contrast }
                case 'color':
                    return isNeutral('color') ? null : { type: 'color', ...color }
                case 'straighten':
                    return straighten.angle ? { type: 'straighten', angle: straighten.angle } : null
                case 'filter':
                    if (!filter.name) return null
                    return { type: 'filter', name: filter.name, amount: filter.name === 'blur' ? filter.blur : filter.sharpen }
                default:
                    return null
            }
        })

        const canApply = computed(() => {
            switch (tool.value) {
                case 'crop': return crop.w >= 1 && crop.h >= 1
                case 'resize': return resizing.w >= 1 && resizing.h >= 1 && (resizing.w !== full.value.width || resizing.h !== full.value.height)
                case 'text': return text.value.trim().length > 0
                default: return !!pendingOp.value
            }
        })

        // ───────────────────────── Anzeige ─────────────────────────

        /** Größe dessen, was gerade gezeigt wird (beim Begradigen kleiner als das Bild) */
        const shown = computed(() => {
            const f = full.value
            return pendingOp.value && pendingOp.value.type === 'straighten' ? outputSize(pendingOp.value, f.width, f.height) : f
        })

        const fitScale = computed(() => {
            if (!shown.value.width || !stageBox.w || !stageBox.h) return 1
            return Math.min(stageBox.w / shown.value.width, stageBox.h / shown.value.height, 4)
        })
        /** Bildschirmpixel je Bildpixel (Bildpixel = Pixel der vollen Auflösung) */
        const displayScale = computed(() => view.fit ? fitScale.value : view.zoom)

        const sheetStyle = computed(() => ({
            width: Math.max(1, shown.value.width * displayScale.value) + 'px',
            height: Math.max(1, shown.value.height * displayScale.value) + 'px',
        }))

        let drawQueued = false
        function draw() {
            drawQueued = false
            const s = session.value
            const el = canvas.value
            if (!s || !el) return
            const img = pendingOp.value ? s.previewWith(pendingOp.value) : s.preview()
            if (el.width !== img.width || el.height !== img.height) {
                el.width = img.width
                el.height = img.height
            }
            el.getContext('2d').putImageData(new ImageData(img.data, img.width, img.height), 0, 0)
        }
        function scheduleDraw() {
            if (drawQueued) return
            drawQueued = true
            nextTick(() => requestAnimationFrame(draw))
        }
        watch([revision, pendingOp, ready, () => tool.value === 'straighten'], scheduleDraw, { flush: 'post' })

        // ───────────────────────── Zoom ─────────────────────────

        function zoomBy(factor, cx, cy) {
            const el = stage.value
            if (!el) return
            const old = displayScale.value
            const next = Math.min(ZOOM_MAX, Math.max(ZOOM_MIN, old * factor))
            const rect = el.getBoundingClientRect()
            const ax = (cx ?? rect.left + rect.width / 2) - rect.left
            const ay = (cy ?? rect.top + rect.height / 2) - rect.top
            const px = ax + el.scrollLeft
            const py = ay + el.scrollTop
            view.fit = false
            view.zoom = next
            nextTick(() => {
                el.scrollLeft = px * (next / old) - ax
                el.scrollTop = py * (next / old) - ay
            })
        }
        function zoomFit() { view.fit = true }
        function zoom100() { view.fit = false; view.zoom = 1 }
        function onWheel(e) {
            if (!ready.value) return
            zoomBy(e.deltaY < 0 ? 1.15 : 1 / 1.15, e.clientX, e.clientY)
        }

        let observer = null
        function measureStage() {
            const el = stage.value
            if (!el) return
            const cs = getComputedStyle(el)
            stageBox.w = Math.max(1, el.clientWidth - parseFloat(cs.paddingLeft) - parseFloat(cs.paddingRight))
            stageBox.h = Math.max(1, el.clientHeight - parseFloat(cs.paddingTop) - parseFloat(cs.paddingBottom))
        }

        // ───────────────────────── Laden, Rückmeldung an den Rahmen ─────────────────────────

        let lastDirty = false
        let lastWarnings = ''
        /** Meldet „ungespeichert“ und Warnungen, wenn sie sich geändert haben */
        function sync() {
            const s = session.value
            if (!s) return
            const dirty = s.isDirty()
            if (dirty !== lastDirty) {
                lastDirty = dirty
                emit('dirty', dirty)
            }
            const warnings = s.warnings()
            const key = JSON.stringify(warnings)
            if (key !== lastWarnings) {
                lastWarnings = key
                emit('warnings', warnings)
            }
        }

        function errorMessage(e) {
            const key = 'FileEditor.image.error.' + (e && e.code)
            return te(key) ? t(key) : t('FileEditor.image.error.unknown')
        }

        let loadId = 0
        async function load() {
            const id = ++loadId
            loading.value = true
            errorText.value = ''
            tool.value = ''
            session.value = null
            saveAsPng.value = false
            try {
                const s = await openImageSession(toRaw(props.bytes), { ext: props.ext, platform: browserPlatform })
                if (id !== loadId) return
                session.value = s
                lastDirty = false
                lastWarnings = ''
                revision.value++
                view.fit = true
                loading.value = false
                await nextTick()
                measureStage()
                scheduleDraw()
                sync()
            } catch (e) {
                if (id !== loadId) return
                loading.value = false
                errorText.value = errorMessage(e)
                emit('failed', e instanceof Error ? e : new Error(String(e)))
            }
        }

        watch(() => props.bytes, (bytes) => {
            // Nach dem Speichern lädt der Rahmen dieselben Bytes oft neu: dann Verlauf behalten
            if (session.value && session.value.matchesBase(toRaw(bytes))) return
            load()
        })

        function changed() {
            revision.value++
            sync()
        }

        // ───────────────────────── Werkzeuge ─────────────────────────

        function resetParams() {
            Object.assign(params.value, NEUTRAL[tool.value])
        }

        function openTool(id) {
            if (tool.value === id) return cancelTool()
            tool.value = id
            const f = full.value
            if (id === 'crop') {
                crop.ratio = 'free'
                crop.swap = f.height > f.width
                Object.assign(crop, { x: 0, y: 0, w: f.width, h: f.height })
            } else if (id === 'resize') {
                Object.assign(resizing, { unit: 'px', lock: true, w: f.width, h: f.height })
            } else if (id === 'filter') {
                filter.name = ''
            } else if (id === 'text') {
                text.value = ''
                text.size = Math.max(12, Math.round(f.height / 12))
                text.x = Math.round(f.width * 0.08)
                text.y = Math.round(f.height * 0.08)
            } else if (NEUTRAL[id]) {
                Object.assign(params.value, NEUTRAL[id])
            }
        }

        function cancelTool() {
            tool.value = ''
        }

        function push(op) {
            session.value.push(op)
            tool.value = ''
            changed()
        }

        function rotate(quarter) {
            if (!ready.value) return
            tool.value = ''
            session.value.push({ type: 'rotate', quarter })
            changed()
        }
        function flip(axis) {
            if (!ready.value) return
            tool.value = ''
            session.value.push({ type: 'flip', axis })
            changed()
        }

        const toolButtons = computed(() => [
            { id: 'crop', icon: 'mdi-crop', action: () => openTool('crop') },
            { id: 'rotateLeft', icon: 'mdi-rotate-left', action: () => rotate(-1) },
            { id: 'rotateRight', icon: 'mdi-rotate-right', action: () => rotate(1) },
            { id: 'flipH', icon: 'mdi-flip-horizontal', action: () => flip('h') },
            { id: 'flipV', icon: 'mdi-flip-vertical', action: () => flip('v') },
            { id: 'straighten', icon: 'mdi-angle-acute', action: () => openTool('straighten') },
            { id: 'resize', icon: 'mdi-resize', action: () => openTool('resize') },
            { id: 'light', icon: 'mdi-brightness-6', action: () => openTool('light') },
            { id: 'color', icon: 'mdi-palette-outline', action: () => openTool('color') },
            { id: 'filter', icon: 'mdi-image-filter-black-white', action: () => openTool('filter') },
            { id: 'mark', icon: 'mdi-draw', action: () => openTool('mark') },
            { id: 'text', icon: 'mdi-format-text', action: () => openTool('text') },
        ])

        function applyTool() {
            if (!canApply.value) return
            const f = full.value
            switch (tool.value) {
                case 'crop': {
                    const x = Math.round(crop.x)
                    const y = Math.round(crop.y)
                    const w = Math.max(1, Math.min(f.width - x, Math.round(crop.w)))
                    const h = Math.max(1, Math.min(f.height - y, Math.round(crop.h)))
                    if (x === 0 && y === 0 && w === f.width && h === f.height) return cancelTool()
                    return push({ type: 'crop', x, y, width: w, height: h })
                }
                case 'resize':
                    if (resizing.w > MAX_SIDE || resizing.h > MAX_SIDE || resizing.w * resizing.h > MAX_PIXELS) {
                        return toast.error(t('FileEditor.image.resize.tooBig'))
                    }
                    return push({ type: 'resize', width: resizing.w, height: resizing.h })
                case 'text': {
                    const layer = rasterizeText({ text: text.value, size: text.size, color: text.color, bold: text.bold })
                    return push({ type: 'composite', x: Math.round(text.x), y: Math.round(text.y), layer })
                }
                default:
                    return push({ ...pendingOp.value })
            }
        }

        function undo() {
            if (!session.value || !session.value.canUndo()) return
            if (tool.value !== 'mark') tool.value = ''
            session.value.undo()
            changed()
        }
        function redo() {
            if (!session.value || !session.value.canRedo()) return
            if (tool.value !== 'mark') tool.value = ''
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

        watch(saveAsPng, (value) => {
            if (!session.value) return
            session.value.setAsPng(value)
            sync()
        })

        // ───────────────────────── Zuschneiden ─────────────────────────

        const ratios = RATIOS
        const handles = HANDLES
        const ratioLabel = (r) => r === 'free' ? t('FileEditor.image.crop.free') : r === 'original' ? t('FileEditor.image.crop.original') : r

        /** Breite / Höhe des festen Seitenverhältnisses; null = frei */
        const ratioValue = computed(() => {
            if (crop.ratio === 'free') return null
            if (crop.ratio === 'original') return full.value.width / full.value.height
            const [a, b] = crop.ratio.split(':').map(Number)
            return crop.swap && a !== b ? b / a : a / b
        })

        function onRatio() {
            if (ratioValue.value) Object.assign(crop, fitRatio(full.value.width, full.value.height, ratioValue.value))
        }
        watch(() => crop.ratio, onRatio)
        function swapRatio() {
            crop.swap = !crop.swap
            onRatio()
        }

        const cropStyle = computed(() => {
            const k = displayScale.value
            return { left: crop.x * k + 'px', top: crop.y * k + 'px', width: crop.w * k + 'px', height: crop.h * k + 'px' }
        })
        const textStyle = computed(() => {
            const k = displayScale.value
            return {
                left: text.x * k + 'px',
                top: text.y * k + 'px',
                fontSize: Math.max(1, text.size * k) + 'px',
                color: text.color,
                fontWeight: text.bold ? 'bold' : 'normal',
            }
        })

        // Ziehen mit der Maus (Rahmen, Griffe, Text)
        let drag = null
        function startDrag(mode, e) {
            if (e.button !== undefined && e.button !== 0) return
            e.preventDefault()
            drag = { mode, x0: e.clientX, y0: e.clientY, rect: { x: crop.x, y: crop.y, w: crop.w, h: crop.h }, tx: text.x, ty: text.y }
            window.addEventListener('pointermove', onDragMove)
            window.addEventListener('pointerup', endDrag)
            window.addEventListener('pointercancel', endDrag)
        }
        function onDragMove(e) {
            if (!drag) return
            const k = displayScale.value || 1
            const dx = (e.clientX - drag.x0) / k
            const dy = (e.clientY - drag.y0) / k
            const { width: W, height: H } = full.value
            if (drag.mode === 'text') {
                text.x = Math.round(drag.tx + dx)
                text.y = Math.round(drag.ty + dy)
            } else if (drag.mode === 'move') {
                Object.assign(crop, moveRect(drag.rect, dx, dy, W, H))
            } else {
                Object.assign(crop, resizeRect(drag.rect, drag.mode, dx, dy, W, H, ratioValue.value, Math.max(1, 4 / k)))
            }
        }
        function endDrag() {
            drag = null
            window.removeEventListener('pointermove', onDragMove)
            window.removeEventListener('pointerup', endDrag)
            window.removeEventListener('pointercancel', endDrag)
        }

        // ───────────────────────── Markieren ─────────────────────────

        /** Strichstärke in Bildpixeln: wächst mit dem Bild, damit sie auf jedem Foto gleich wirkt */
        function markWidth() {
            const base = Math.max(full.value.width, full.value.height) / 220
            return Math.max(1, Math.round(base * (mark.thick ? 2.2 : 1)))
        }

        /** Zeiger → Pixel der vollen Auflösung */
        function markPoint(e) {
            const rect = markCanvas.value.getBoundingClientRect()
            const f = full.value
            return {
                x: Math.round((e.clientX - rect.left) * f.width / (rect.width || 1) * 10) / 10,
                y: Math.round((e.clientY - rect.top) * f.height / (rect.height || 1) * 10) / 10,
            }
        }

        /** Der Strich in Arbeit auf der Zeichenfläche (in der Auflösung der Vorschau) */
        function drawDraft() {
            const el = markCanvas.value
            const base = canvas.value
            if (!el || !base) return
            if (el.width !== base.width || el.height !== base.height) {
                el.width = base.width
                el.height = base.height
            }
            const ctx = el.getContext('2d')
            ctx.clearRect(0, 0, el.width, el.height)
            if (!draft) return
            // Maßstab der Vorschau gegenüber der vollen Auflösung (auch nach Zuschneiden/Skalieren)
            const k = el.width / (full.value.width || 1)
            const r = rasterizeShape(draft, k, el)
            if (r) ctx.putImageData(new ImageData(r.layer.data, r.layer.width, r.layer.height), r.x, r.y)
        }

        let draft = null
        function markDown(e) {
            if ((e.button !== undefined && e.button > 0) || saving.value || !ready.value) return
            e.preventDefault()
            markCanvas.value.setPointerCapture?.(e.pointerId)
            const p = markPoint(e)
            draft = { type: 'draw', shape: mark.shape, color: mark.color, width: markWidth(), a: p, b: p, points: [p] }
        }
        function markMove(e) {
            if (!draft) return
            const p = markPoint(e)
            draft.b = p
            if (draft.shape === 'pen') {
                // Punkte, die fast aufeinander liegen, bringen nichts und machen die Rechnung langsam
                const last = draft.points[draft.points.length - 1]
                if (Math.hypot(p.x - last.x, p.y - last.y) >= Math.max(1, draft.width / 4)) draft.points.push(p)
            }
            drawDraft()
        }
        function markUp() {
            if (!draft) return
            const op = draft
            draft = null
            drawDraft()
            if (op.shape !== 'pen') delete op.points
            // Ein bloßer Tipp ohne Bewegung ist keine Markierung
            if (!shapeIsVisible(op)) return
            session.value.push(op)
            changed()
        }
        function markCancel() {
            draft = null
            drawDraft()
        }

        // ───────────────────────── Skalieren ─────────────────────────

        function resizeShown(axis) {
            const px = resizing[axis]
            if (resizing.unit === 'px') return px
            const base = axis === 'w' ? full.value.width : full.value.height
            return Math.round(px / base * 10000) / 100
        }
        function setResize(axis, raw) {
            const v = Number(raw)
            if (!(v > 0)) return
            const f = full.value
            const base = axis === 'w' ? f.width : f.height
            const px = Math.max(1, Math.round(resizing.unit === 'px' ? v : v / 100 * base))
            resizing[axis] = px
            if (resizing.lock) {
                if (axis === 'w') resizing.h = Math.max(1, Math.round(px * f.height / f.width))
                else resizing.w = Math.max(1, Math.round(px * f.width / f.height))
            }
        }

        // ───────────────────────── Text, Regleranzeige ─────────────────────────

        const textMaxSize = computed(() => Math.max(64, Math.round(full.value.height / 2)))
        function formatValue(v, s) {
            const n = Math.round(v * 100) / 100
            return s.unit ? n + s.unit : String(n)
        }

        // ───────────────────────── Speichern ─────────────────────────

        /**
         * Aktuellen Stand als Datei: bei Änderungen in voller Auflösung gerechnet
         *
         * @returns {Promise<{ bytes: Uint8Array, ext?: string }>} `ext` nur, wenn das Format wechselt
         */
        async function getBytes() {
            if (!session.value) throw new Error('image-not-loaded')
            if (props.readOnly) return { bytes: toRaw(props.bytes) }
            saving.value = true
            progress.value = 0
            try {
                const r = await session.value.getBytes((done, total) => { progress.value = total ? done / total : 0 })
                if (r.warnings.length) emit('warnings', [...session.value.warnings(), ...r.warnings])
                return r.ext ? { bytes: r.bytes, ext: r.ext } : { bytes: r.bytes }
            } finally {
                saving.value = false
            }
        }

        /** Der Rahmen hat gespeichert: dieser Stand gilt jetzt als unverändert */
        function markSaved() {
            if (!session.value) return
            session.value.markSaved()
            lastWarnings = ''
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
            window.removeEventListener('keydown', onKey)
            endDrag()
            loadId++
        })

        return {
            t,
            // Zustand
            ready, loading, errorText, saving, progress, saveAsPng, tool, full, canUndo, canRedo, canPngCopy,
            stage, canvas, view,
            light, color, straighten, filter, crop, resizing, text, params, sliders,
            mark, markCanvas, markShapes: MARK_SHAPES, markColors: MARK_COLORS,
            markDown, markMove, markUp, markCancel,
            // Anzeige
            displayScale, sheetStyle, cropStyle, textStyle, ratios, handles, filterNames: FILTERS, toolButtons,
            canApply, textMaxSize,
            // Aktionen
            zoomBy, zoomFit, zoom100, onWheel, undo, redo, cancelTool, applyTool, resetParams,
            ratioLabel, swapRatio, startDrag, resizeShown, setResize, formatValue,
        }
    },
}
</script>

<style>
.image-editor {
    position: relative;
    display: flex;
    flex-direction: column;
    width: 100%;
    height: 100%;
    min-height: 0;
    background: var(--oserp-surface-soft);
}

.image-editor__bar,
.image-editor__options {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap-xs) var(--oserp-gap);
    border-bottom: 1px solid var(--oserp-border);
}

.image-editor__bar {
    background: var(--oserp-section-head-bg);
}

.image-editor__options {
    background: var(--oserp-surface);
}

.image-editor__group {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-xs);
}

.image-editor__tools {
    padding-left: var(--oserp-gap-sm);
    border-left: 1px solid var(--oserp-border);
}

.image-editor__tool {
    border-radius: var(--oserp-radius-sm);
}

.image-editor__tool--active {
    background: var(--oserp-primary-soft);
    color: var(--oserp-primary-strong);
}

.image-editor__switch {
    flex: none;
}

.image-editor__info,
.image-editor__hint {
    color: var(--oserp-text-muted);
    font-size: 0.875rem;
    white-space: nowrap;
}

.image-editor__number {
    width: 7.5rem;
    flex: none;
}

.image-editor__text-input {
    min-width: 14rem;
    max-width: 22rem;
}

.image-editor__slider {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
    min-width: 16rem;
}

.image-editor__slider-label {
    min-width: 6rem;
    font-size: 0.875rem;
}

.image-editor__slider-value {
    min-width: 3.5rem;
    text-align: right;
    color: var(--oserp-text-muted);
    font-variant-numeric: tabular-nums;
}

.image-editor__range {
    flex: 1;
    min-width: 8rem;
}

.image-editor__color {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
    font-size: 0.875rem;
}

.image-editor__color input {
    width: 2.5rem;
    height: 2rem;
    padding: 0;
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius-sm);
    background: var(--oserp-surface);
}

.image-editor__stage {
    position: relative;
    display: flex;
    flex: 1;
    min-height: 0;
    padding: var(--oserp-gap-lg);
    overflow: auto;
}

.image-editor__center {
    margin: auto;
}

.image-editor__error {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: var(--oserp-gap-sm);
    color: var(--oserp-text-muted);
    text-align: center;
}

/* Bild mit Schachbrett dahinter (Transparenz) */
.image-editor__sheet {
    position: relative;
    flex: none;
    margin: auto;
    border: 1px solid var(--oserp-border);
    background-color: var(--oserp-surface);
    background-image:
        conic-gradient(var(--oserp-border-soft) 25%, transparent 0 50%, var(--oserp-border-soft) 0 75%, transparent 0);
    background-size: var(--oserp-gap-lg) var(--oserp-gap-lg);
    user-select: none;
    touch-action: none;
}

/* Hilfslinien beim Begradigen */
.image-editor__sheet--grid::after {
    content: '';
    position: absolute;
    inset: 0;
    pointer-events: none;
    background-image:
        linear-gradient(var(--oserp-border) 1px, transparent 1px),
        linear-gradient(90deg, var(--oserp-border) 1px, transparent 1px);
    background-size: 10% 10%;
}

.image-editor__canvas {
    display: block;
    width: 100%;
    height: 100%;
}

.image-editor__canvas--pixels {
    image-rendering: pixelated;
}

.image-editor__overlay {
    position: absolute;
    inset: 0;
    overflow: hidden;
}

/* Zeichenfläche des Markierwerkzeugs: liegt deckungsgleich über dem Bild */
.image-editor__mark {
    position: absolute;
    inset: 0;
    width: 100%;
    height: 100%;
    cursor: crosshair;
    touch-action: none;
}

.image-editor__swatches {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
}

.image-editor__swatch {
    width: 1.75rem;
    height: 1.75rem;
    padding: 0;
    border: 2px solid var(--oserp-border);
    border-radius: 50%;
    cursor: pointer;
}

.image-editor__swatch--active {
    border-color: var(--oserp-primary);
    box-shadow: 0 0 0 2px var(--oserp-primary-soft);
}

/* Auswahlrahmen: Außenbereich wird abgedunkelt */
.image-editor__crop {
    position: absolute;
    border: 2px solid var(--oserp-primary);
    box-shadow: 0 0 0 100vmax color-mix(in srgb, var(--oserp-paper-ink) 55%, transparent);
    cursor: move;
    box-sizing: border-box;
}

.image-editor__handle {
    position: absolute;
    width: var(--oserp-gap);
    height: var(--oserp-gap);
    margin: calc(var(--oserp-gap) / -2);
    border: 2px solid var(--oserp-primary);
    border-radius: var(--oserp-radius-sm);
    background: var(--oserp-surface);
    box-sizing: border-box;
}

.image-editor__handle--nw { left: 0; top: 0; cursor: nwse-resize; }
.image-editor__handle--n { left: 50%; top: 0; cursor: ns-resize; }
.image-editor__handle--ne { left: 100%; top: 0; cursor: nesw-resize; }
.image-editor__handle--e { left: 100%; top: 50%; cursor: ew-resize; }
.image-editor__handle--se { left: 100%; top: 100%; cursor: nwse-resize; }
.image-editor__handle--s { left: 50%; top: 100%; cursor: ns-resize; }
.image-editor__handle--sw { left: 0; top: 100%; cursor: nesw-resize; }
.image-editor__handle--w { left: 0; top: 50%; cursor: ew-resize; }

.image-editor__text {
    position: absolute;
    white-space: pre;
    line-height: 1.25;
    font-family: sans-serif;
    cursor: move;
    outline: 1px dashed var(--oserp-primary);
}

.image-editor__saving {
    position: absolute;
    inset: 0;
    display: flex;
    flex-direction: column;
    justify-content: center;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap-xl);
    background: color-mix(in srgb, var(--oserp-surface) 85%, transparent);
}
</style>
