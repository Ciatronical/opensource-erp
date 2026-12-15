<!-- src/core/components/filemanager/editor/pdf-page-view.vue -->
<!--
    Eine Seite im PDF-Editor: gerenderte Seite (pdf.js) mit den Markierungen als
    SVG darüber. Alles liegt in der Ausgangsansicht der Seite (siehe
    src/core/lib/pdf/geometry.js); die zusätzliche Drehung des Benutzers dreht
    den ganzen Block per CSS. Gerendert wird nur, solange die Seite (fast) im
    Sichtfeld ist — darüber hinaus wird die Zeichenfläche wieder freigegeben.

    Zeigerereignisse kommen als `pointer` mit dem Punkt in der Ausgangsansicht
    (Punkte). Text wird in einem Feld an der Klickstelle eingegeben.
-->
<template>
    <div
        ref="root"
        class="pdf-page"
        :style="{ width: slotSize.width + 'px', height: slotSize.height + 'px' }"
    >
        <div class="pdf-page__sheet" :style="sheetStyle">
            <canvas ref="canvas" class="pdf-page__canvas" :style="{ width: sheetSize.width + 'px', height: sheetSize.height + 'px' }" />
            <svg
                class="pdf-page__marks"
                :class="{ 'pdf-page__marks--active': active }"
                :viewBox="`0 0 ${base.width} ${base.height}`"
                :width="sheetSize.width"
                :height="sheetSize.height"
                @pointerdown="onPointer('down', $event)"
                @pointermove="onPointer('move', $event)"
                @pointerup="onPointer('up', $event)"
                @pointercancel="onPointer('cancel', $event)"
            >
                <template v-for="mark in allMarks" :key="mark.id ?? 'draft'">
                    <template v-if="mark.type === 'text'">
                        <text
                            v-for="(line, i) in textLines(mark)"
                            :key="i"
                            class="pdf-page__text"
                            :x="line.x"
                            :y="line.y"
                            :font-size="mark.size"
                            :fill="mark.color"
                            :transform="mark.rot ? `rotate(${mark.rot} ${line.x} ${line.y})` : undefined"
                        >{{ line.text }}</text>
                    </template>
                    <rect
                        v-else-if="mark.type === 'cover'"
                        :x="rect(mark).x"
                        :y="rect(mark).y"
                        :width="rect(mark).width"
                        :height="rect(mark).height"
                        :fill="mark.color"
                    />
                    <template v-else-if="mark.shape === 'arrow'">
                        <line
                            v-if="arrow(mark).shaft"
                            :x1="arrow(mark).shaft[0].x"
                            :y1="arrow(mark).shaft[0].y"
                            :x2="arrow(mark).shaft[1].x"
                            :y2="arrow(mark).shaft[1].y"
                            :stroke="mark.color"
                            :stroke-width="mark.width"
                            stroke-linecap="round"
                        />
                        <polygon :points="arrow(mark).head.map((p) => p.x + ',' + p.y).join(' ')" :fill="mark.color" />
                    </template>
                    <ellipse
                        v-else-if="mark.shape === 'ellipse'"
                        :cx="(mark.a.x + mark.b.x) / 2"
                        :cy="(mark.a.y + mark.b.y) / 2"
                        :rx="Math.abs(mark.b.x - mark.a.x) / 2"
                        :ry="Math.abs(mark.b.y - mark.a.y) / 2"
                        fill="none"
                        :stroke="mark.color"
                        :stroke-width="mark.width"
                    />
                    <rect
                        v-else-if="mark.shape === 'rect'"
                        :x="rect(mark).x"
                        :y="rect(mark).y"
                        :width="rect(mark).width"
                        :height="rect(mark).height"
                        fill="none"
                        :stroke="mark.color"
                        :stroke-width="mark.width"
                        stroke-linejoin="round"
                    />
                    <polyline
                        v-else-if="mark.shape === 'pen' && (mark.points || []).length > 1"
                        :points="mark.points.map((p) => p.x + ',' + p.y).join(' ')"
                        fill="none"
                        :stroke="mark.color"
                        :stroke-width="mark.width"
                        stroke-linecap="round"
                        stroke-linejoin="round"
                    />
                    <line
                        v-else-if="mark.shape === 'pen' && (mark.points || []).length === 1"
                        :x1="mark.points[0].x"
                        :y1="mark.points[0].y"
                        :x2="mark.points[0].x"
                        :y2="mark.points[0].y"
                        :stroke="mark.color"
                        :stroke-width="mark.width"
                        stroke-linecap="round"
                    />
                </template>
            </svg>
        </div>

        <!-- Texteingabe an der Klickstelle: steht aufrecht in der Anzeige, auch auf gedrehten Seiten -->
        <textarea
            v-if="editor"
            ref="textInput"
            :value="editor.text"
            class="pdf-page__input"
            :style="inputStyle"
            :placeholder="placeholder"
            rows="1"
            @input="$emit('text-input', $event.target.value)"
            @keydown.enter.exact.prevent="$emit('text-commit')"
            @keydown.esc.prevent="$emit('text-cancel')"
            @blur="$emit('text-commit')"
        />
    </div>
</template>

<script>
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { arrowParts, baseToDisplay, displaySize, displayToBase, normRect, textLayout } from '@/core/lib/pdf/geometry.js'

export default {
    name: 'PdfPageView',
    props: {
        /** Renderer aus lib/pdf/render.js */
        renderer: { type: Object, default: null },
        /** Nummer der Originalseite (0-basiert) */
        orig: { type: Number, required: true },
        /** Größe der Ausgangsansicht in Punkten */
        base: { type: Object, required: true },
        /** zusätzliche Drehung (0/90/180/270, im Uhrzeigersinn) */
        extra: { type: Number, default: 0 },
        /** Bildschirmpixel je Punkt */
        zoom: { type: Number, required: true },
        marks: { type: Array, default: () => [] },
        /** Markierung, die gerade gezogen wird */
        draft: { type: Object, default: null },
        /** Zeichenwerkzeug aktiv: Zeigerereignisse werden gemeldet */
        active: { type: Boolean, default: false },
        /** Offene Texteingabe auf dieser Seite: { x, y, size, color, rot, text } (Ausgangsansicht) */
        editor: { type: Object, default: null },
        placeholder: { type: String, default: '' },
    },
    emits: ['pointer', 'text-input', 'text-commit', 'text-cancel', 'render-error'],
    setup(props, { emit }) {
        const root = ref(null)
        const canvas = ref(null)
        const textInput = ref(null)
        const visible = ref(false)

        const slotSize = computed(() => {
            const d = displaySize(props.base, props.extra)
            return { width: d.width * props.zoom, height: d.height * props.zoom }
        })
        const sheetSize = computed(() => ({ width: props.base.width * props.zoom, height: props.base.height * props.zoom }))
        /** Block in Ausgangsgröße, mittig im Platz der Anzeige und um den Mittelpunkt gedreht */
        const sheetStyle = computed(() => ({
            width: sheetSize.value.width + 'px',
            height: sheetSize.value.height + 'px',
            left: (slotSize.value.width - sheetSize.value.width) / 2 + 'px',
            top: (slotSize.value.height - sheetSize.value.height) / 2 + 'px',
            transform: props.extra ? `rotate(${props.extra}deg)` : 'none',
        }))

        const allMarks = computed(() => (props.draft ? [...props.marks, props.draft] : props.marks))
        const textLines = (mark) => textLayout(mark).lines
        const rect = (mark) => normRect(mark.a, mark.b)
        const arrow = (mark) => arrowParts(mark.a, mark.b, mark.width)

        // ───────────── Zeiger ─────────────

        function onPointer(phase, e) {
            if (!props.active) return
            if (phase === 'down') {
                if (e.button !== undefined && e.button > 0) return
                e.preventDefault()
                e.currentTarget.setPointerCapture?.(e.pointerId)
            }
            const rect0 = root.value.getBoundingClientRect()
            const display = { x: (e.clientX - rect0.left) / props.zoom, y: (e.clientY - rect0.top) / props.zoom }
            emit('pointer', { phase, point: displayToBase(display, props.extra, props.base), orig: props.orig })
        }

        // ───────────── Texteingabe ─────────────

        const inputStyle = computed(() => {
            if (!props.editor) return {}
            const p = baseToDisplay(props.editor, props.extra, props.base)
            return {
                left: p.x * props.zoom + 'px',
                top: p.y * props.zoom + 'px',
                fontSize: props.editor.size * props.zoom + 'px',
                lineHeight: '1.2',
                color: props.editor.color,
            }
        })
        // Beim Öffnen des Felds sofort tippbereit
        watch(() => !!props.editor, async (open) => {
            if (open) {
                await nextTick()
                textInput.value?.focus()
            }
        }, { immediate: true })

        // ───────────── Rendern ─────────────

        let observer = null
        let job = null
        let timer = 0
        let renderedKey = ''

        function release() {
            if (job) job.cancel()
            job = null
            renderedKey = ''
            const c = canvas.value
            if (c) { c.width = 1; c.height = 1 }
        }

        function render() {
            if (!props.renderer || !visible.value || !canvas.value) return
            const key = props.orig + '@' + props.zoom
            if (key === renderedKey) return
            if (job) job.cancel()
            renderedKey = key
            const mine = props.renderer.render(props.orig, canvas.value, props.zoom)
            job = mine
            mine.promise.catch((e) => {
                if (job === mine) emit('render-error', e)
            })
        }

        // Beim Zoomen nicht bei jedem Schritt neu rendern
        function scheduleRender() {
            clearTimeout(timer)
            timer = setTimeout(render, 120)
        }

        watch(visible, (v) => (v ? render() : release()))
        watch(() => [props.zoom, props.renderer, props.orig], scheduleRender)

        onMounted(() => {
            observer = new IntersectionObserver((entries) => {
                visible.value = entries.some((e) => e.isIntersecting)
            }, { rootMargin: '600px 0px' })
            observer.observe(root.value)
        })
        onBeforeUnmount(() => {
            clearTimeout(timer)
            if (observer) observer.disconnect()
            if (job) job.cancel()
        })

        return { root, canvas, textInput, slotSize, sheetSize, sheetStyle, allMarks, textLines, rect, arrow, onPointer, inputStyle }
    },
}
</script>

<style>
.pdf-page {
    position: relative;
    flex: none;
    margin: 0 auto;
    background: var(--oserp-paper);
    border: 1px solid var(--oserp-border);
    box-shadow: 0 1px 3px var(--oserp-border);
    overflow: hidden;
    user-select: none;
}

.pdf-page__sheet {
    position: absolute;
    transform-origin: center center;
}

.pdf-page__canvas,
.pdf-page__marks {
    position: absolute;
    inset: 0;
    display: block;
}

.pdf-page__marks {
    pointer-events: none;
}

.pdf-page__marks--active {
    pointer-events: auto;
    cursor: crosshair;
    touch-action: none;
}

.pdf-page__text {
    font-family: Helvetica, Arial, sans-serif;
    white-space: pre;
    pointer-events: none;
}

.pdf-page__input {
    position: absolute;
    z-index: 2;
    min-width: 10rem;
    min-height: 1.4em;
    padding: 0 var(--oserp-gap-xs);
    border: 1px dashed var(--oserp-primary);
    border-radius: var(--oserp-radius-sm);
    background: var(--oserp-paper);
    font-family: Helvetica, Arial, sans-serif;
    field-sizing: content;
    resize: none;
    overflow: hidden;
    outline: none;
}
</style>
