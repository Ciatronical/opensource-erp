<!-- src/core/components/filemanager/editor/slides-shape.vue -->
<!--
    Eine Form einer Folie (Text, Autoform, Bild, Tabelle, Gruppe oder Platzhalter
    für Unverstandenes). Reine Darstellung: Das Bearbeiten steuert slides-canvas.vue
    über Ereignisse, die aus dem Textbereich nach oben steigen.

    Maße sind Punkt und werden 1:1 als CSS-Pixel gesetzt; die Folie wird als
    Ganzes skaliert.
-->
<template>
    <div
        class="slides-shape"
        :class="[`slides-shape--${shape.kind}`, { 'slides-shape--empty': empty, 'slides-shape--readonly': readonly }]"
        :data-shape="top ? shape.id : null"
        :style="boxStyle"
    >
        <div
            v-if="shape.kind === 'text'"
            :key="'t' + nonce"
            class="slides-shape__text"
            :class="{ 'slides-shape__text--edit': editable }"
            :style="textStyle"
            :contenteditable="editable ? 'true' : 'false'"
            :spellcheck="editable"
            v-html="html"
        />

        <svg
            v-else-if="shape.kind === 'shape' && shape.geom === 'line'"
            class="slides-shape__line"
            :viewBox="`0 0 ${Math.max(shape.w, 0.01)} ${Math.max(shape.h, 0.01)}`"
            preserveAspectRatio="none"
        >
            <line
                x1="0" y1="0" :x2="shape.w" :y2="shape.h"
                :stroke="shape.stroke ? shape.stroke.color : 'currentColor'"
                :stroke-width="shape.stroke ? Math.max(0.5, shape.stroke.width) : 1"
                :stroke-dasharray="shape.stroke && shape.stroke.dash !== 'solid' ? '6 4' : null"
                vector-effect="non-scaling-stroke"
            />
        </svg>

        <div v-else-if="shape.kind === 'image' && shape.image" class="slides-shape__image">
            <img
                :src="urlFor(shape.image)"
                :style="imageStyle"
                alt=""
                draggable="false"
            >
        </div>

        <table v-else-if="shape.kind === 'table'" class="slides-shape__table">
            <tr v-for="(row, r) in shape.rows" :key="r" :style="{ height: rowHeight(r) }">
                <td v-for="(cell, c) in row" :key="c" :style="{ background: cell.fill || 'transparent', width: colWidth(c) }">{{ cell.text }}</td>
            </tr>
        </table>

        <template v-else-if="shape.kind === 'group'">
            <slides-shape
                v-for="(child, i) in shape.children"
                :key="i"
                :shape="child"
                :origin="{ x: shape.x, y: shape.y }"
                :slide-no="slideNo"
                :url-for="urlFor"
                :top="false"
                readonly
            />
        </template>

        <div v-else-if="shape.kind === 'placeholder'" class="slides-shape__placeholder">
            <v-icon size="28">{{ placeholderIcon }}</v-icon>
            <span>{{ t('FileEditor.slides.placeholder.' + (shape.label || 'object')) }}</span>
        </div>
    </div>
</template>

<script>
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'
import { shapeStyle, textBoxStyle, textHtml } from '@/core/lib/office/slides-render.js'

const ICONS = {
    chart: 'mdi-chart-bar',
    smartart: 'mdi-sitemap-outline',
    ole: 'mdi-file-document-outline',
    media: 'mdi-play-circle-outline',
    image: 'mdi-image-off-outline',
    shape: 'mdi-shape-outline',
    object: 'mdi-puzzle-outline',
}

export default {
    name: 'SlidesShape',
    props: {
        shape: { type: Object, required: true },
        /** abweichende Lage beim Ziehen */
        rect: { type: Object, default: null },
        origin: { type: Object, default: () => ({ x: 0, y: 0 }) },
        slideNo: { type: Number, default: 0 },
        urlFor: { type: Function, required: true },
        /** Der Textbereich darf bearbeitet werden */
        editable: { type: Boolean, default: false },
        readonly: { type: Boolean, default: false },
        /** Oberste Ebene der Folie (nur diese Formen sind auswählbar) */
        top: { type: Boolean, default: true },
        /** Zähler, der den Textbereich neu aufbaut (nach dem Übernehmen einer Eingabe) */
        nonce: { type: Number, default: 0 },
    },
    setup(props) {
        const { t } = useI18n()

        const boxStyle = computed(() => shapeStyle(props.shape, props.rect, props.origin))
        const textStyle = computed(() => textBoxStyle(props.shape))
        const html = computed(() => textHtml(props.shape))
        const empty = computed(() => props.shape.kind === 'text' && !props.shape.paragraphs.some((p) => p.text.length))
        const placeholderIcon = computed(() => ICONS[props.shape.label] || ICONS.object)

        const imageStyle = computed(() => {
            const c = props.shape.crop
            if (!c) return 'width:100%;height:100%'
            const kx = 1 - c.l - c.r || 1
            const ky = 1 - c.t - c.b || 1
            return `position:absolute;width:${100 / kx}%;height:${100 / ky}%;left:${-(c.l / kx) * 100}%;top:${-(c.t / ky) * 100}%`
        })

        const total = (list) => list.reduce((a, b) => a + b, 0) || 1
        const rowHeight = (r) => `${(props.shape.rowHeights[r] || 0)}px`
        const colWidth = (c) => `${((props.shape.cols[c] || 0) / total(props.shape.cols)) * 100}%`

        return { t, boxStyle, textStyle, html, empty, placeholderIcon, imageStyle, rowHeight, colWidth }
    },
}
</script>

<style>
.slides-shape {
    position: absolute;
    box-sizing: border-box;
    overflow: visible;
}

.slides-shape__text {
    display: flex;
    flex-direction: column;
    box-sizing: border-box;
    width: 100%;
    height: 100%;
    overflow: visible;
    outline: none;
    word-break: break-word;
    overflow-wrap: anywhere;
    color: var(--oserp-paper-ink);
    font-family: Calibri, Carlito, 'Liberation Sans', Arial, sans-serif;
}

.slides-shape__text--edit {
    cursor: text;
}

.slides-shape__text > div {
    flex: none;
    min-height: 1em;
}

.slides-shape__text > div[data-bullet]::before {
    content: attr(data-bullet);
    display: inline-block;
    min-width: var(--hang, 0);
    text-indent: 0;
    color: var(--bullet-color, inherit);
}

.slides-shape__line {
    position: absolute;
    inset: 0;
    width: 100%;
    height: 100%;
    overflow: visible;
}

.slides-shape__image {
    position: relative;
    width: 100%;
    height: 100%;
    overflow: hidden;
}

.slides-shape__image img {
    display: block;
    user-select: none;
    -webkit-user-drag: none;
}

.slides-shape__table {
    width: 100%;
    height: 100%;
    border-collapse: collapse;
    table-layout: fixed;
    font-size: 14px;
    color: var(--oserp-paper-ink);
}

.slides-shape__table td {
    padding: 2px 4px;
    border: 1px solid var(--oserp-border);
    overflow: hidden;
    vertical-align: middle;
}

.slides-shape__placeholder {
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: var(--oserp-gap-xs);
    width: 100%;
    height: 100%;
    box-sizing: border-box;
    border: 2px dashed var(--oserp-border);
    border-radius: var(--oserp-radius-sm);
    background: var(--oserp-surface-soft);
    color: var(--oserp-text-muted);
    font-size: 16px;
    text-align: center;
}

.slides-canvas--interactive .slides-shape--empty:not(.slides-shape--readonly) {
    outline: 1px dashed var(--oserp-border);
}
</style>
