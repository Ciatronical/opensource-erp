<!-- src/core/components/filemanager/editor/slides-canvas.vue -->
<!--
    Eine Folie, passend skaliert. Als Vorschau (interactive = false) ohne
    Bedienung, in der Mitte mit Auswahlrahmen, Ziehen/Skalieren und direktem
    Tippen in Textfelder.

    Eingaben in einem Textfeld werden erst beim Verlassen (oder auf Anforderung
    des Rahmens) als Absatzliste an den Besitzer gemeldet ("commit"); bis dahin
    gehört der Textbereich dem Browser. Der Besitzer schreibt sie dann ins Modell.
-->
<template>
    <div
        ref="root"
        class="slides-canvas"
        :class="{ 'slides-canvas--interactive': interactive }"
        :style="{ width: `${slide ? width * scale : 0}px`, height: `${height * scale}px` }"
    >
        <div
            v-if="slide"
            class="slides-canvas__page"
            :style="pageStyle"
            @pointerdown="onPagePointerDown"
            @focusin="onFocusIn"
            @focusout="onFocusOut"
            @input="onInput"
            @keydown="onKeydown"
            @paste="onPaste"
            @drop.prevent
            @dragover.prevent
        >
            <img v-if="backgroundImage" class="slides-canvas__bg" :src="urlFor(backgroundImage)" alt="" draggable="false">
            <slides-shape
                v-for="(shape, i) in slide.back"
                :key="'b' + i"
                :shape="shape"
                :slide-no="slide.index + 1"
                :url-for="urlFor"
                :top="false"
                readonly
            />
            <slides-shape
                v-for="shape in slide.shapes"
                :key="shape.id"
                :shape="shape"
                :rect="rectFor(shape)"
                :slide-no="slide.index + 1"
                :url-for="urlFor"
                :editable="interactive && !readOnly && shape.kind === 'text' && shape.editable !== false"
                :readonly="!interactive || readOnly"
                :nonce="nonces[shape.id] || 0"
            />
        </div>

        <!-- Auswahlrahmen liegt außerhalb der skalierten Folie: Griffe behalten ihre Größe -->
        <div
            v-if="interactive && frame"
            class="slides-canvas__frame"
            :class="{ 'slides-canvas__frame--locked': !frame.canMove }"
            :style="frame.style"
        >
            <template v-if="frame.canMove && !readOnly">
                <div class="slides-canvas__edge slides-canvas__edge--n" @pointerdown.stop.prevent="startDrag($event, 'move')" />
                <div class="slides-canvas__edge slides-canvas__edge--s" @pointerdown.stop.prevent="startDrag($event, 'move')" />
                <div class="slides-canvas__edge slides-canvas__edge--w" @pointerdown.stop.prevent="startDrag($event, 'move')" />
                <div class="slides-canvas__edge slides-canvas__edge--e" @pointerdown.stop.prevent="startDrag($event, 'move')" />
                <template v-if="frame.canResize">
                    <div
                        v-for="h in HANDLES"
                        :key="h"
                        class="slides-canvas__handle"
                        :class="`slides-canvas__handle--${h}`"
                        @pointerdown.stop.prevent="startDrag($event, h)"
                    />
                </template>
            </template>
        </div>
    </div>
</template>

<script>
import { computed, nextTick, onBeforeUnmount, onMounted, ref } from 'vue'
import SlidesShape from './slides-shape.vue'
import {
    extractParagraphs, paragraphBlocks, paragraphLength, locateInParagraph, tokensOf, textOfTokens,
} from '@/core/lib/office/slides-render.js'

const HANDLES = ['nw', 'n', 'ne', 'e', 'se', 's', 'sw', 'w']
/** Kleinste Kantenlänge einer Form beim Skalieren (Punkt) */
const MIN_SIZE = 8

export default {
    name: 'SlidesCanvas',
    components: { SlidesShape },
    props: {
        slide: { type: Object, default: null },
        width: { type: Number, required: true },
        height: { type: Number, required: true },
        scale: { type: Number, default: 1 },
        urlFor: { type: Function, required: true },
        interactive: { type: Boolean, default: false },
        readOnly: { type: Boolean, default: false },
        /** Nummer der ausgewählten Form, -1 = keine */
        selected: { type: Number, default: -1 },
    },
    emits: ['select', 'commit', 'move', 'selection', 'format', 'dirty-text'],
    setup(props, { emit, expose }) {
        const root = ref(null)
        const nonces = ref({})
        const drag = ref(null)
        let activeId = -1
        let editDirty = false

        const backgroundImage = computed(() => props.slide?.background?.image || null)

        const pageStyle = computed(() => {
            const bg = props.slide?.background
            const parts = [
                `width:${props.width}px`, `height:${props.height}px`, `transform:scale(${props.scale})`,
                `background-color:${bg?.color || 'var(--oserp-paper)'}`,
            ]
            return parts.join(';')
        })

        const selectedShape = computed(() => props.slide?.shapes[props.selected] || null)

        const rectFor = (shape) => (drag.value && drag.value.id === shape.id ? drag.value.rect : null)

        const frame = computed(() => {
            const shape = selectedShape.value
            if (!shape) return null
            const r = rectFor(shape) || shape
            const s = props.scale
            const style = [
                `left:${r.x * s}px`, `top:${r.y * s}px`, `width:${r.w * s}px`, `height:${r.h * s}px`,
                shape.rot ? `transform:rotate(${shape.rot}deg)` : '',
            ].filter(Boolean).join(';')
            const canMove = shape.movable !== false && !shape.readonly
            return { style, canMove, canResize: canMove && !shape.rot }
        })

        // ── Auswahl und Text bearbeiten ──────────────────────────────────

        const shapeIdOf = (node) => {
            const el = node?.nodeType === 1 ? node : node?.parentElement
            const holder = el?.closest?.('[data-shape]')
            return holder ? Number(holder.getAttribute('data-shape')) : -1
        }

        const editorOf = (id) => root.value?.querySelector(`[data-shape="${id}"] > .slides-shape__text[contenteditable="true"]`) || null

        function onFocusIn(event) {
            const id = shapeIdOf(event.target)
            if (id < 0) return
            if (event.target.getAttribute?.('contenteditable') === 'true') activeId = id
            if (id !== props.selected) emit('select', id)
        }

        function onFocusOut(event) {
            const id = shapeIdOf(event.target)
            if (id >= 0 && id === activeId && event.target.getAttribute?.('contenteditable') === 'true') {
                // Wechsel innerhalb desselben Textfelds ist kein Verlassen
                if (event.relatedTarget && event.target.contains(event.relatedTarget)) return
                commitEdit()
                activeId = -1
            }
        }

        function onInput() {
            editDirty = true
            emit('dirty-text')
        }

        /** Eingabe des aktiven Textfelds an den Besitzer melden; true, wenn etwas gemeldet wurde */
        function commitEdit() {
            if (!editDirty || activeId < 0) return false
            const el = editorOf(activeId)
            const id = activeId
            editDirty = false
            if (!el) return false
            emit('commit', { id, items: extractParagraphs(el) })
            nonces.value = { ...nonces.value, [id]: (nonces.value[id] || 0) + 1 }
            return true
        }

        function onPaste(event) {
            const el = event.target?.closest?.('.slides-shape__text[contenteditable="true"]')
            if (!el) return
            // Nur reiner Text: fremde Formate kämen sonst als HTML ins Textfeld
            event.preventDefault()
            const text = event.clipboardData?.getData('text/plain') || ''
            if (text) document.execCommand('insertText', false, text.replace(/\r\n?/g, '\n'))
        }

        function onKeydown(event) {
            const mod = event.ctrlKey || event.metaKey
            if (mod && !event.altKey && ['b', 'i', 'u'].includes(event.key.toLowerCase())) {
                event.preventDefault()
                event.stopPropagation()
                emit('format', { b: 'bold', i: 'italic', u: 'underline' }[event.key.toLowerCase()])
            } else if (event.key === 'Escape') {
                event.target?.blur?.()
            }
        }

        function onPagePointerDown(event) {
            if (!props.interactive) return
            const id = shapeIdOf(event.target)
            const inText = !!event.target.closest?.('.slides-shape__text[contenteditable="true"]')
            if (id < 0) {
                document.activeElement?.blur?.()
                emit('select', -1)
                return
            }
            if (inText) return // der Browser setzt die Schreibmarke, onFocusIn wählt die Form aus
            document.activeElement?.blur?.()
            emit('select', id)
            const shape = props.slide.shapes[id]
            if (shape && shape.movable !== false && !shape.readonly && !props.readOnly) {
                event.preventDefault()
                startDrag(event, 'move', shape)
            }
        }

        // ── Ziehen und Skalieren ─────────────────────────────────────────

        function startDrag(event, mode, shapeArg = null) {
            const shape = shapeArg || selectedShape.value
            if (!shape || props.readOnly) return
            const start = { x: event.clientX, y: event.clientY }
            const base = { x: shape.x, y: shape.y, w: shape.w, h: shape.h }
            const keepRatio = shape.kind === 'image' && mode.length === 2
            const ratio = base.w / Math.max(base.h, 0.01)
            let moved = false
            const onMove = (e) => {
                const dx = (e.clientX - start.x) / props.scale
                const dy = (e.clientY - start.y) / props.scale
                if (!moved && Math.hypot(dx, dy) * props.scale < 3) return
                moved = true
                let { x, y, w, h } = base
                if (mode === 'move') {
                    x += dx
                    y += dy
                } else {
                    if (mode.includes('e')) w = Math.max(MIN_SIZE, base.w + dx)
                    if (mode.includes('s')) h = Math.max(MIN_SIZE, base.h + dy)
                    if (mode.includes('w')) { w = Math.max(MIN_SIZE, base.w - dx); x = base.x + base.w - w }
                    if (mode.includes('n')) { h = Math.max(MIN_SIZE, base.h - dy); y = base.y + base.h - h }
                    if (keepRatio) {
                        h = w / ratio
                        if (mode.includes('n')) y = base.y + base.h - h
                    }
                }
                drag.value = { id: shape.id, rect: { x, y, w, h } }
            }
            const onUp = () => {
                window.removeEventListener('pointermove', onMove)
                window.removeEventListener('pointerup', onUp)
                window.removeEventListener('pointercancel', onUp)
                const result = drag.value
                drag.value = null
                if (moved && result) emit('move', { id: result.id, rect: result.rect })
            }
            window.addEventListener('pointermove', onMove)
            window.addEventListener('pointerup', onUp)
            window.addEventListener('pointercancel', onUp)
        }

        // ── Auswahl im Text ──────────────────────────────────────────────

        /** Absatz und Versatz zu einer Stelle der DOM-Auswahl */
        function positionOf(el, blocks, container, offset) {
            let index = blocks.findIndex((b) => (b.el && b.el.contains(container)) || b.nodes.some((n) => n === container || n.contains?.(container)))
            let local = null
            if (index >= 0 && blocks[index].el) {
                const r = document.createRange()
                r.selectNodeContents(blocks[index].el)
                r.setEnd(container, offset)
                local = textOfTokens(tokensOf(Array.from(r.cloneContents().childNodes))).length
            } else if (container === el) {
                // Stelle zwischen den Absätzen: vor dem Absatz mit dieser Nummer
                index = Math.min(offset, blocks.length - 1)
                local = offset >= blocks.length ? paragraphLength(blocks[index]) : 0
            }
            return index < 0 || local === null ? null : { para: index, offset: local }
        }

        /** Auswahl im aktiven Textfeld: { id, collapsed, ranges: [{para,start,end}], from, to } oder null */
        function selectionInfo() {
            const sel = window.getSelection()
            if (!sel || !sel.rangeCount || activeId < 0) return null
            const el = editorOf(activeId)
            if (!el || !el.contains(sel.anchorNode)) return null
            const range = sel.getRangeAt(0)
            const blocks = paragraphBlocks(el)
            if (!blocks.length) return null
            const from = positionOf(el, blocks, range.startContainer, range.startOffset)
            const to = positionOf(el, blocks, range.endContainer, range.endOffset)
            if (!from || !to) return null
            const ranges = []
            for (let p = from.para; p <= to.para; p++) {
                ranges.push({
                    para: p,
                    start: p === from.para ? from.offset : 0,
                    end: p === to.para ? to.offset : paragraphLength(blocks[p]),
                })
            }
            return { id: activeId, collapsed: range.collapsed, ranges, from, to }
        }

        async function restoreSelection(id, from, to) {
            await nextTick()
            const el = editorOf(id)
            if (!el || !from) return
            const blocks = paragraphBlocks(el)
            const a = blocks[from.para] && locateInParagraph(blocks[from.para], from.offset)
            const b = blocks[(to || from).para] && locateInParagraph(blocks[(to || from).para], (to || from).offset)
            if (!a || !b) return
            el.focus()
            const range = document.createRange()
            range.setStart(a.node, a.offset)
            range.setEnd(b.node, b.offset)
            const sel = window.getSelection()
            sel.removeAllRanges()
            sel.addRange(range)
        }

        async function focusShape(id) {
            await nextTick()
            const el = editorOf(id)
            if (!el) return
            el.focus()
            const range = document.createRange()
            range.selectNodeContents(el)
            range.collapse(false)
            const sel = window.getSelection()
            sel.removeAllRanges()
            sel.addRange(range)
        }

        function onSelectionChange() {
            if (!props.interactive || activeId < 0) return
            const info = selectionInfo()
            if (info) emit('selection', info)
        }

        onMounted(() => {
            if (props.interactive) {
                document.addEventListener('selectionchange', onSelectionChange)
                // Enter soll Absätze als div anlegen (so liest extractParagraphs sie zurück)
                try { document.execCommand('defaultParagraphSeparator', false, 'div') } catch { /* nicht überall vorhanden */ }
            }
        })
        onBeforeUnmount(() => document.removeEventListener('selectionchange', onSelectionChange))

        expose({
            commitEdit, selectionInfo, restoreSelection, focusShape,
            isEditDirty: () => editDirty,
            isEditing: () => activeId >= 0,
            blur: () => { document.activeElement?.blur?.() },
        })

        return {
            root, nonces, HANDLES, backgroundImage, pageStyle, rectFor, frame,
            onFocusIn, onFocusOut, onInput, onKeydown, onPaste, onPagePointerDown, startDrag,
        }
    },
}
</script>

<style>
.slides-canvas {
    position: relative;
    flex: none;
    overflow: hidden;
}

.slides-canvas__page {
    position: absolute;
    left: 0;
    top: 0;
    overflow: hidden;
    transform-origin: 0 0;
    user-select: none;
}

.slides-canvas--interactive .slides-canvas__page {
    overflow: visible;
    user-select: auto;
}

.slides-canvas__bg {
    position: absolute;
    inset: 0;
    width: 100%;
    height: 100%;
    object-fit: cover;
}

.slides-canvas__frame {
    position: absolute;
    box-sizing: border-box;
    border: 1.5px solid var(--oserp-primary);
    pointer-events: none;
}

.slides-canvas__edge {
    position: absolute;
    pointer-events: auto;
    cursor: move;
}

.slides-canvas__edge--n,
.slides-canvas__edge--s {
    left: 0;
    right: 0;
    height: 8px;
}

.slides-canvas__edge--n { top: -5px; }
.slides-canvas__edge--s { bottom: -5px; }

.slides-canvas__edge--w,
.slides-canvas__edge--e {
    top: 0;
    bottom: 0;
    width: 8px;
}

.slides-canvas__edge--w { left: -5px; }
.slides-canvas__edge--e { right: -5px; }

.slides-canvas__handle {
    position: absolute;
    width: 10px;
    height: 10px;
    box-sizing: border-box;
    margin: -5px 0 0 -5px;
    border: 1.5px solid var(--oserp-primary);
    border-radius: 2px;
    background: var(--oserp-surface);
    pointer-events: auto;
}

.slides-canvas__handle--nw { left: 0; top: 0; cursor: nwse-resize; }
.slides-canvas__handle--n { left: 50%; top: 0; cursor: ns-resize; }
.slides-canvas__handle--ne { left: 100%; top: 0; cursor: nesw-resize; }
.slides-canvas__handle--e { left: 100%; top: 50%; cursor: ew-resize; }
.slides-canvas__handle--se { left: 100%; top: 100%; cursor: nwse-resize; }
.slides-canvas__handle--s { left: 50%; top: 100%; cursor: ns-resize; }
.slides-canvas__handle--sw { left: 0; top: 100%; cursor: nesw-resize; }
.slides-canvas__handle--w { left: 0; top: 50%; cursor: ew-resize; }
</style>
