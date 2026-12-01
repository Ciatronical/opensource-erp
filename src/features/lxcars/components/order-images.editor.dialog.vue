<!-- src/features/lxcars/components/order-images.editor.dialog.vue -->
<!--
    Bild am Auftrag markieren (docs/features/lxcars.md → Bilder und Videos am Auftrag)

    Bewusst einfach: Pfeil, Kreis, Rechteck und Freihandstift in vier Farben,
    dazu Rückgängig. Gezeichnet wird mit Maus, Finger oder Stift direkt auf dem
    Bild. Die Zeichenfläche rechnet in den Pixeln des Originals, die Anzeige
    skaliert nur – das gespeicherte Bild ist so scharf wie das Original.

    Speichern ersetzt das Bild am Auftrag; der Server hebt das unbearbeitete
    Original auf (saveOrderImageEdit), der Betrachter kann es zurückholen.
-->
<template>
    <v-dialog :model-value="modelValue" fullscreen persistent @update:model-value="requestClose" @keydown.esc="requestClose">
        <v-card class="order-editor" tabindex="0" @keydown.ctrl.z.prevent="undo" @keydown.meta.z.prevent="undo">
            <div class="order-editor__bar">
                <v-btn-toggle v-model="tool" mandatory density="comfortable" variant="outlined" divided color="primary">
                    <v-btn v-for="item in TOOLS" :key="item.value" :value="item.value" :title="t(item.label)">
                        <v-icon>{{ item.icon }}</v-icon>
                        <span class="order-editor__tool-label">{{ t(item.label) }}</span>
                    </v-btn>
                </v-btn-toggle>

                <div class="order-editor__colors" role="radiogroup" :aria-label="t('OrderImages.editorColor')">
                    <button
                        v-for="c in COLORS"
                        :key="c"
                        type="button"
                        role="radio"
                        class="order-editor__color"
                        :class="{ 'order-editor__color--active': c === color }"
                        :style="{ background: c }"
                        :aria-checked="c === color"
                        :title="t('OrderImages.editorColor')"
                        @click="color = c"
                    />
                </div>

                <v-btn-toggle v-model="thick" mandatory density="comfortable" variant="outlined" divided color="primary">
                    <v-btn :value="false" :title="t('OrderImages.editorThin')"><v-icon size="small">mdi-minus</v-icon></v-btn>
                    <v-btn :value="true" :title="t('OrderImages.editorThick')"><v-icon>mdi-minus-thick</v-icon></v-btn>
                </v-btn-toggle>

                <v-btn variant="text" prepend-icon="mdi-undo" :disabled="!shapes.length" @click="undo">
                    {{ t('OrderImages.editorUndo') }}
                </v-btn>

                <v-spacer />

                <v-btn variant="text" :disabled="saving" @click="requestClose">{{ t('OrderImages.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" prepend-icon="mdi-check" :loading="saving" :disabled="!shapes.length" @click="save">
                    {{ t('OrderImages.editorSave') }}
                </v-btn>
            </div>

            <div ref="stage" class="order-editor__stage">
                <v-progress-circular v-if="!loaded && !loadError" indeterminate color="primary" />
                <p v-if="loadError" class="order-editor__hint">{{ t('OrderImages.editorLoadError') }}</p>
                <canvas
                    v-show="loaded"
                    ref="canvas"
                    class="order-editor__canvas"
                    @pointerdown="onDown"
                    @pointermove="onMove"
                    @pointerup="onUp"
                    @pointercancel="onUp"
                />
            </div>
            <!-- Bleibt als Zeile stehen: sonst spränge das Bild beim ersten Strich -->
            <p class="order-editor__hint order-editor__hint--bottom" :class="{ 'order-editor__hint--hidden': !loaded || shapes.length > 0 }">
                {{ t('OrderImages.editorHint') }}
            </p>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { ref, watch, nextTick } from 'vue'
import { useI18n } from 'vue-i18n'
import { lxcarsStore } from '@/features/lxcars/stores/lxcars.store.js'
import * as toast from '@/core/utils/toasts.js'
import * as alerts from '@/core/utils/alerts.js'

const props = defineProps({
    modelValue: { type: Boolean, default: false },
    /** Zeile aus oe_images_lxcars (nur Bilder) */
    image: { type: Object, default: null },
})
const emit = defineEmits(['update:modelValue', 'saved'])

const { t } = useI18n()
const carsStore = lxcarsStore()

const TOOLS = [
    { value: 'arrow', icon: 'mdi-arrow-top-right', label: 'OrderImages.editorArrow' },
    { value: 'ellipse', icon: 'mdi-ellipse-outline', label: 'OrderImages.editorCircle' },
    { value: 'rect', icon: 'mdi-rectangle-outline', label: 'OrderImages.editorRect' },
    { value: 'pen', icon: 'mdi-draw', label: 'OrderImages.editorPen' },
]
// Markierfarben, die sich auf Fotos abheben – keine Farben der Oberfläche
const COLORS = ['#e53935', '#fdd835', '#ffffff', '#111111']

/** Dateiendung → Format, in dem der Browser das Bild zurückschreibt (muss zum Original passen) */
const EXPORT_TYPES = { jpg: 'image/jpeg', jpeg: 'image/jpeg', png: 'image/png', webp: 'image/webp' }

const stage = ref(null)
const canvas = ref(null)
const tool = ref('arrow')
const color = ref(COLORS[0])
const thick = ref(false)
const shapes = ref([])
const loaded = ref(false)
const loadError = ref(false)
const saving = ref(false)

let img = null
let draft = null

// ===== Laden =====

watch(() => props.modelValue, async (open) => {
    if (!open) return
    shapes.value = []
    draft = null
    loaded.value = false
    loadError.value = false
    img = new Image()
    img.onload = async () => {
        await nextTick()
        const c = canvas.value
        if (!c) return
        c.width = img.naturalWidth
        c.height = img.naturalHeight
        loaded.value = true
        render()
    }
    img.onerror = () => { loadError.value = true }
    img.src = carsStore.orderImageUrl(props.image)
})

// ===== Zeichnen =====

/** Strichstärke in Bildpixeln: wächst mit dem Bild, damit sie auf jedem Foto gleich wirkt */
function lineWidth(isThick) {
    const c = canvas.value
    const base = Math.max(c.width, c.height) / 220
    return Math.max(3, Math.round(base * (isThick ? 2.2 : 1)))
}

/** Zeiger → Bildpixel */
function point(ev) {
    const c = canvas.value
    const rect = c.getBoundingClientRect()
    return {
        x: (ev.clientX - rect.left) * c.width / rect.width,
        y: (ev.clientY - rect.top) * c.height / rect.height,
    }
}

function drawShape(ctx, s) {
    ctx.save()
    ctx.strokeStyle = s.color
    ctx.fillStyle = s.color
    ctx.lineWidth = s.width
    ctx.lineCap = 'round'
    ctx.lineJoin = 'round'
    // Schatten, damit die Markierung auch auf gleichfarbigem Grund sichtbar bleibt
    ctx.shadowColor = 'rgba(0, 0, 0, 0.55)'
    ctx.shadowBlur = s.width
    const { a, b } = s
    if (s.tool === 'pen') {
        ctx.beginPath()
        s.points.forEach((p, i) => (i ? ctx.lineTo(p.x, p.y) : ctx.moveTo(p.x, p.y)))
        ctx.stroke()
    } else if (s.tool === 'rect') {
        ctx.strokeRect(Math.min(a.x, b.x), Math.min(a.y, b.y), Math.abs(b.x - a.x), Math.abs(b.y - a.y))
    } else if (s.tool === 'ellipse') {
        ctx.beginPath()
        ctx.ellipse((a.x + b.x) / 2, (a.y + b.y) / 2, Math.abs(b.x - a.x) / 2, Math.abs(b.y - a.y) / 2, 0, 0, Math.PI * 2)
        ctx.stroke()
    } else {
        // Pfeil: Schaft bis kurz vor die Spitze, damit die Spitze spitz bleibt
        const angle = Math.atan2(b.y - a.y, b.x - a.x)
        const head = s.width * 4.5
        const neck = { x: b.x - Math.cos(angle) * head * 0.8, y: b.y - Math.sin(angle) * head * 0.8 }
        ctx.beginPath()
        ctx.moveTo(a.x, a.y)
        ctx.lineTo(neck.x, neck.y)
        ctx.stroke()
        ctx.beginPath()
        ctx.moveTo(b.x, b.y)
        ctx.lineTo(b.x - Math.cos(angle - 0.45) * head, b.y - Math.sin(angle - 0.45) * head)
        ctx.lineTo(b.x - Math.cos(angle + 0.45) * head, b.y - Math.sin(angle + 0.45) * head)
        ctx.closePath()
        ctx.fill()
    }
    ctx.restore()
}

function render() {
    const c = canvas.value
    if (!c || !img) return
    const ctx = c.getContext('2d')
    ctx.clearRect(0, 0, c.width, c.height)
    ctx.drawImage(img, 0, 0, c.width, c.height)
    for (const s of shapes.value) drawShape(ctx, s)
    if (draft) drawShape(ctx, draft)
}

function onDown(ev) {
    if (ev.button > 0 || saving.value) return
    canvas.value.setPointerCapture(ev.pointerId)
    const p = point(ev)
    draft = { tool: tool.value, color: color.value, width: lineWidth(thick.value), a: p, b: p, points: [p] }
}

function onMove(ev) {
    if (!draft) return
    const p = point(ev)
    draft.b = p
    if (draft.tool === 'pen') draft.points.push(p)
    render()
}

function onUp() {
    if (!draft) return
    const s = draft
    draft = null
    // Ein bloßer Tipp ohne Bewegung ist keine Markierung
    const moved = s.tool === 'pen'
        ? s.points.length > 2
        : Math.hypot(s.b.x - s.a.x, s.b.y - s.a.y) > s.width * 2
    if (moved) shapes.value.push(s)
    render()
}

function undo() {
    shapes.value.pop()
    render()
}

// ===== Speichern und Schließen =====

async function save() {
    if (!shapes.value.length || saving.value) return
    saving.value = true
    try {
        const ext = (props.image.filename || '').split('.').pop().toLowerCase()
        const type = EXPORT_TYPES[ext] || 'image/jpeg'
        const blob = await new Promise(resolve => canvas.value.toBlob(resolve, type, 0.9))
        // Kann der Browser das Format nicht schreiben, liefert er PNG – das lehnt der Server ab
        if (!blob || blob.type !== type) throw new Error(t('OrderImages.editorFormatError'))
        const row = await carsStore.saveOrderImageEdit(props.image.id, blob)
        emit('saved', row)
        emit('update:modelValue', false)
    } catch (e) {
        toast.error(t('OrderImages.saveFailed'), { text: typeof e?.code === 'string' ? e.code : (e?.message || '') })
    } finally {
        saving.value = false
    }
}

async function requestClose() {
    if (saving.value) return
    if (shapes.value.length) {
        const result = await alerts.question(t('OrderImages.editorDiscardConfirm'), t('OrderImages.editorDiscard'), t('OrderImages.editorDiscard'), t('OrderImages.cancel'))
        if (!result.isConfirmed) return
    }
    emit('update:modelValue', false)
}
</script>

<style scoped>
.order-editor {
    display: flex;
    flex-direction: column;
    height: 100%;
    outline: none;
}

.order-editor__bar {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap-sm) var(--oserp-gap-lg);
    border-bottom: 1px solid var(--oserp-border-soft);
    background: var(--oserp-surface);
}

.order-editor__tool-label {
    margin-left: var(--oserp-gap-xs);
}

.order-editor__colors {
    display: flex;
    gap: var(--oserp-gap-sm);
}

.order-editor__color {
    --order-editor-swatch: 30px; /* Farbfeld, groß genug für den Finger */
    width: var(--order-editor-swatch);
    height: var(--order-editor-swatch);
    border-radius: 50%;
    border: 2px solid var(--oserp-border);
    cursor: pointer;
    padding: 0;
}

.order-editor__color--active {
    outline: 3px solid var(--oserp-primary);
    outline-offset: 2px;
}

.order-editor__stage {
    flex: 1;
    min-height: 0;
    display: flex;
    align-items: center;
    justify-content: center;
    padding: var(--oserp-gap);
    background: var(--oserp-surface-soft);
}

.order-editor__canvas {
    max-width: 100%;
    max-height: 100%;
    cursor: crosshair;
    /* Finger zeichnet, statt die Seite zu schieben */
    touch-action: none;
    border-radius: var(--oserp-radius-sm);
}

.order-editor__hint {
    margin: 0;
    color: var(--oserp-text-muted);
    font-size: 0.875rem;
    text-align: center;
}

.order-editor__hint--hidden {
    visibility: hidden;
}

.order-editor__hint--bottom {
    padding: var(--oserp-gap-sm) var(--oserp-gap-lg);
}

@media (max-width: 720px) {
    .order-editor__tool-label { display: none; }
}
</style>
