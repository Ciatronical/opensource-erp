<!-- src/core/components/filemanager/editor/text-editor.vue -->
<!--
    Eingebauter Texteditor für DOCX und ODT (Tiptap).

    Zeigt das Dokument auf einer Seite im Format der Datei (Größe und Ränder).
    Gespeichert wird durch Flicken: nur geänderte Absätze werden neu
    geschrieben, alles andere bleibt Byte für Byte erhalten
    (src/core/lib/office/text-docx.js, text-odt.js). Was der Editor nicht
    bearbeiten kann — Felder, Fußnoten, Bilder, Inhaltsverzeichnisse,
    Änderungsverfolgung — erscheint als Kästchen oder grauer Abschnitt und
    bleibt unverändert in der Datei.

    Vertrag mit dem Rahmen (file-editor.vue): Props bytes/name/ext/readOnly,
    Ereignisse dirty/warnings/failed, Methoden getBytes()/markSaved().
-->
<template>
    <div class="text-editor">
        <div v-if="editor" class="text-editor__bar">
            <v-btn icon="mdi-undo" size="small" variant="text" :disabled="readOnly || !can.undo" :title="t('FileEditor.undo')" @click="run((c) => c.undo())" />
            <v-btn icon="mdi-redo" size="small" variant="text" :disabled="readOnly || !can.redo" :title="t('FileEditor.redo')" @click="run((c) => c.redo())" />
            <v-divider vertical class="text-editor__sep" />

            <v-select
                class="text-editor__format"
                :model-value="state.level"
                :items="levelItems"
                :disabled="readOnly || !state.paragraph"
                density="compact"
                variant="outlined"
                hide-details
                @update:model-value="(level) => run((c) => c.setParagraphLevel(level))"
            />
            <v-divider vertical class="text-editor__sep" />

            <v-btn icon="mdi-format-bold" size="small" :variant="state.bold ? 'tonal' : 'text'" :disabled="readOnly" :title="t('FileEditor.text.bold')" @click="run((c) => c.toggleBold())" />
            <v-btn icon="mdi-format-italic" size="small" :variant="state.italic ? 'tonal' : 'text'" :disabled="readOnly" :title="t('FileEditor.text.italic')" @click="run((c) => c.toggleItalic())" />
            <v-btn icon="mdi-format-underline" size="small" :variant="state.underline ? 'tonal' : 'text'" :disabled="readOnly" :title="t('FileEditor.text.underline')" @click="run((c) => c.toggleUnderline())" />
            <v-btn icon="mdi-format-strikethrough" size="small" :variant="state.strike ? 'tonal' : 'text'" :disabled="readOnly" :title="t('FileEditor.text.strike')" @click="run((c) => c.toggleStrike())" />
            <v-divider vertical class="text-editor__sep" />

            <v-btn
                v-for="align in ALIGNMENTS"
                :key="align.value"
                :icon="align.icon"
                size="small"
                :variant="state.align === align.value ? 'tonal' : 'text'"
                :disabled="readOnly || !state.paragraph"
                :title="t('FileEditor.text.align.' + align.value)"
                @click="run((c) => c.setParagraphAlign(align.value))"
            />
            <v-divider vertical class="text-editor__sep" />

            <v-btn size="small" variant="text" prepend-icon="mdi-table-plus" :disabled="readOnly || state.inTable" @click="insertTable">
                {{ t('FileEditor.text.insertTable') }}
            </v-btn>
            <template v-if="state.inTable">
                <v-btn size="small" variant="text" prepend-icon="mdi-table-row-plus-after" :disabled="readOnly || state.tableFixed" @click="run((c) => c.addRowAfter())">
                    {{ t('FileEditor.text.addRow') }}
                </v-btn>
                <v-btn size="small" variant="text" prepend-icon="mdi-table-row-remove" :disabled="readOnly || state.tableFixed" @click="run((c) => c.deleteRow())">
                    {{ t('FileEditor.text.deleteRow') }}
                </v-btn>
                <v-btn size="small" variant="text" prepend-icon="mdi-table-column-plus-after" :disabled="readOnly || state.tableFixed || state.tableSpans" @click="run((c) => c.addColumnAfter())">
                    {{ t('FileEditor.text.addColumn') }}
                </v-btn>
                <v-btn size="small" variant="text" prepend-icon="mdi-table-column-remove" :disabled="readOnly || state.tableFixed || state.tableSpans || state.tableColumns < 2" @click="run((c) => c.deleteColumn())">
                    {{ t('FileEditor.text.deleteColumn') }}
                </v-btn>
                <span v-if="state.tableFixed" class="text-editor__hint">{{ t('FileEditor.text.tableFixed') }}</span>
            </template>
        </div>

        <div class="text-editor__scroll">
            <div v-if="loading" class="text-editor__loading">
                <v-progress-circular indeterminate />
            </div>
            <div v-else class="text-editor__page" :style="pageStyle">
                <EditorContent :editor="editor" />
            </div>
        </div>
    </div>
</template>

<script>
import { computed, onBeforeUnmount, onMounted, reactive, ref, shallowRef } from 'vue'
import { useI18n } from 'vue-i18n'
import { Editor, EditorContent } from '@tiptap/vue-3'
import { createTextExtensions } from '@/core/lib/office/text-schema.js'
import { loadDocx } from '@/core/lib/office/text-docx.js'
import { loadOdt } from '@/core/lib/office/text-odt.js'

const ALIGNMENTS = [
    { value: 'left', icon: 'mdi-format-align-left' },
    { value: 'center', icon: 'mdi-format-align-center' },
    { value: 'right', icon: 'mdi-format-align-right' },
    { value: 'justify', icon: 'mdi-format-align-justify' },
]

let documentCounter = 0

export default {
    name: 'TextEditor',
    components: { EditorContent },
    props: {
        /** Inhalt der Datei */
        bytes: { type: Uint8Array, required: true },
        name: { type: String, default: '' },
        /** Dateiendung, klein, ohne Punkt */
        ext: { type: String, required: true },
        readOnly: { type: Boolean, default: false },
    },
    emits: ['dirty', 'warnings', 'failed'],
    setup(props, { emit, expose }) {
        const { t, te } = useI18n()

        const loading = ref(true)
        const editor = shallowRef(null)
        const page = ref(null)
        const headingLevels = ref([])
        const can = reactive({ undo: false, redo: false })
        const state = reactive({
            bold: false, italic: false, underline: false, strike: false,
            align: 'left', level: 0, paragraph: false, inTable: false, tableFixed: false, tableSpans: false, tableColumns: 0,
        })

        // Gelesenes Dokument (text-docx.js / text-odt.js); bleibt außerhalb der Reaktivität
        let textDocument = null
        let dirty = false
        const imageUrls = new Map()

        const pageStyle = computed(() => {
            const format = page.value
            if (!format) return {}
            return {
                width: format.width + 'mm',
                minHeight: format.height + 'mm',
                padding: `${format.marginTop}mm ${format.marginRight}mm ${format.marginBottom}mm ${format.marginLeft}mm`,
            }
        })

        const levelItems = computed(() => [
            { value: 0, title: t('FileEditor.text.paragraph') },
            ...headingLevels.value.map((level) => ({ value: level, title: t('FileEditor.text.heading', { level }) })),
        ])

        const setDirty = (value) => {
            if (dirty === value) return
            dirty = value
            emit('dirty', value)
        }

        /** Befehl ausführen und den Cursor im Text lassen */
        const run = (build) => {
            if (!editor.value) return
            build(editor.value.chain().focus()).run()
        }

        const insertTable = () => run((c) => c.insertTable({ rows: 3, cols: 3, withHeaderRow: false }))

        /** Zustand der Werkzeugleiste aus der Auswahl ablesen */
        const refreshState = () => {
            const instance = editor.value
            if (!instance) return
            can.undo = instance.can().undo()
            can.redo = instance.can().redo()
            state.bold = instance.isActive('bold')
            state.italic = instance.isActive('italic')
            state.underline = instance.isActive('underline')
            state.strike = instance.isActive('strike')
            const { $from } = instance.state.selection
            const paragraph = $from.parent.type.name === 'paragraph' ? $from.parent : null
            state.paragraph = !!paragraph
            state.align = paragraph?.attrs.align || 'left'
            state.level = paragraph?.attrs.level || 0
            let table = null
            for (let depth = $from.depth; depth > 0; depth--) {
                if ($from.node(depth).type.name === 'table') {
                    table = $from.node(depth)
                    break
                }
            }
            state.inTable = !!table
            state.tableFixed = !!table?.attrs.fixed
            // Spalten lassen sich nur ändern, wenn keine Zelle über mehrere Spalten oder Zeilen reicht
            let spans = false
            table?.descendants((node) => {
                if (node.type.name === 'tableCell' && (node.attrs.colspan > 1 || node.attrs.rowspan > 1)) spans = true
                return node.type.name !== 'tableCell'
            })
            state.tableSpans = spans
            state.tableColumns = table?.firstChild?.childCount || 0
        }

        /** Beschriftung, wenn die Datei für ein erhaltenes Stück keinen Text hergibt */
        const atomLabel = (kind, label) => {
            if (kind === 'anchor') return ''
            if (label && (kind === 'field' || kind === 'note' || kind === 'control')) return label
            const key = 'FileEditor.text.atom.' + kind
            return te(key) ? t(key) : (label || t('FileEditor.text.atom.object'))
        }

        const lockedLabel = (kind) => {
            const key = 'FileEditor.text.locked.' + kind
            return te(key) ? t(key) : t('FileEditor.text.locked.object')
        }

        onMounted(() => {
            try {
                textDocument = props.ext === 'odt' ? loadOdt(props.bytes) : loadDocx(props.bytes)
            } catch (err) {
                emit('failed', err)
                return
            }
            page.value = textDocument.page
            headingLevels.value = textDocument.headingLevels
            for (const [aid, image] of textDocument.images) {
                imageUrls.set(aid, URL.createObjectURL(new Blob([image.bytes], { type: image.mime })))
            }
            try {
                editor.value = new Editor({
                    extensions: createTextExtensions({
                        token: 'd' + (++documentCounter),
                        lockedLabel,
                        atomLabel,
                        imageUrl: (aid) => imageUrls.get(aid) || null,
                    }),
                    content: textDocument.content,
                    editable: !props.readOnly,
                    onUpdate: () => {
                        setDirty(true)
                        refreshState()
                    },
                    onSelectionUpdate: refreshState,
                })
            } catch (err) {
                emit('failed', err)
                return
            }
            loading.value = false
            refreshState()
            emit('warnings', textDocument.warnings)
        })

        onBeforeUnmount(() => {
            editor.value?.destroy()
            for (const url of imageUrls.values()) URL.revokeObjectURL(url)
        })

        expose({
            /** Stand des Editors im Originalformat */
            async getBytes() {
                return { bytes: textDocument.save(editor.value.getJSON()) }
            },
            markSaved() {
                setDirty(false)
            },
        })

        return { t, loading, editor, pageStyle, levelItems, can, state, ALIGNMENTS, run, insertTable }
    },
}
</script>

<style>
.text-editor {
    display: flex;
    flex-direction: column;
    height: 100%;
    min-height: 0;
}

.text-editor__bar {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-xs);
    padding: var(--oserp-gap-xs) var(--oserp-gap);
    border-bottom: 1px solid var(--oserp-border);
    background: var(--oserp-surface);
}

.text-editor__sep {
    margin: 0 var(--oserp-gap-xs);
    align-self: stretch;
}

.text-editor__format {
    flex: 0 0 auto;
    width: 22ch;
}

.text-editor__hint {
    color: var(--oserp-text-muted);
    font-size: 0.85rem;
}

.text-editor__scroll {
    flex: 1;
    min-height: 0;
    overflow: auto;
    padding: var(--oserp-gap-xl) var(--oserp-gap-lg);
    background: var(--oserp-surface-soft);
}

.text-editor__loading {
    display: flex;
    justify-content: center;
    padding: var(--oserp-gap-xl);
}

/* Die Seite: Papier in Größe und Rändern der Datei — bleibt auch im Dunkelmodus weiß */
.text-editor__page {
    box-sizing: border-box;
    margin: 0 auto;
    background: var(--oserp-paper);
    color: var(--oserp-paper-ink);
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius-sm);
    font-family: 'Liberation Sans', Arial, Helvetica, sans-serif;
    font-size: 11pt;
    line-height: 1.25;
}

.text-editor__page .ProseMirror {
    outline: none;
    min-height: 40mm;
    white-space: pre-wrap;
    overflow-wrap: anywhere;
    tab-size: 12.5mm;
}

.text-editor__page .oserp-doc-p {
    margin: 0;
    min-height: 1.25em;
}

/* Überschriften ohne eigene Schriftangabe in der Datei */
.text-editor__page .oserp-doc-h { font-weight: 600; }
.text-editor__page .oserp-doc-h1 { font-size: 16pt; }
.text-editor__page .oserp-doc-h2 { font-size: 14pt; }
.text-editor__page .oserp-doc-h3 { font-size: 12pt; }

/* Aufzählungszeichen und Nummern (rechnet text-schema.js) */
.text-editor__page .oserp-doc-li::before {
    content: attr(data-marker);
    display: inline-block;
    min-width: 1.6em;
    padding-right: 0.4em;
    text-indent: 0;
}

.text-editor__page .oserp-doc-link {
    color: rgb(var(--v-theme-primary));
    text-decoration: underline;
}

/* Erhaltene Stücke: Feld, Fußnote, Objekt … */
.text-editor__page .oserp-doc-atom {
    display: inline-block;
    padding: 0 var(--oserp-gap-xs);
    border: 1px dashed color-mix(in srgb, var(--oserp-paper-ink) 30%, transparent);
    border-radius: var(--oserp-radius-sm);
    background: color-mix(in srgb, var(--oserp-paper-ink) 6%, transparent);
    color: color-mix(in srgb, var(--oserp-paper-ink) 65%, transparent);
    font-size: 0.85em;
    line-height: 1.3;
    white-space: nowrap;
    vertical-align: baseline;
    user-select: none;
}

.text-editor__page .oserp-doc-atom--field {
    color: inherit;
    font-size: inherit;
}

.text-editor__page .oserp-doc-atom--note {
    vertical-align: super;
    font-size: 0.7em;
}

.text-editor__page .oserp-doc-atom--anchor {
    padding: 0;
    border: 0;
    width: 0;
    overflow: hidden;
}

.text-editor__page .oserp-doc-atom--shown {
    padding: 0;
    border: 0;
    background: none;
}

.text-editor__page .oserp-doc-atom img {
    display: block;
    max-width: 100%;
    height: auto;
}

.text-editor__page .oserp-doc-atom.ProseMirror-selectednode,
.text-editor__page .oserp-doc-locked.ProseMirror-selectednode {
    outline: 2px solid rgb(var(--v-theme-primary));
}

/* Geschützter Abschnitt */
.text-editor__page .oserp-doc-locked {
    margin: var(--oserp-gap-xs) 0;
    padding: var(--oserp-gap-sm);
    border: 1px dashed color-mix(in srgb, var(--oserp-paper-ink) 30%, transparent);
    border-radius: var(--oserp-radius-sm);
    background: color-mix(in srgb, var(--oserp-paper-ink) 6%, transparent);
    color: color-mix(in srgb, var(--oserp-paper-ink) 65%, transparent);
    white-space: normal;
    user-select: none;
}

.text-editor__page .oserp-doc-locked__label {
    display: block;
    font-size: 0.75rem;
    font-weight: 600;
}

/* Textrahmen: sein Inhalt lässt sich bearbeiten, der Rahmen selbst bleibt wie er ist */
.text-editor__page .oserp-doc-box {
    margin: var(--oserp-gap-sm) 0;
    padding: var(--oserp-gap-sm);
    border: 1px dashed color-mix(in srgb, var(--oserp-paper-ink) 30%, transparent);
    border-radius: var(--oserp-radius-sm);
}

.text-editor__page .oserp-doc-box > :first-child {
    margin-top: 0;
}

.text-editor__page .oserp-doc-box > :last-child {
    margin-bottom: 0;
}

/* Der Platzhalter des Rahmens im Absatz: nur als kleine Marke, der Inhalt steht direkt darunter */
.text-editor__page .oserp-doc-atom--textbox {
    font-size: 0.7em;
}

.text-editor__page .oserp-doc-table {
    width: 100%;
    margin: var(--oserp-gap-xs) 0;
    border-collapse: collapse;
    table-layout: fixed;
}

.text-editor__page .oserp-doc-table td {
    padding: 1mm 1.5mm;
    border: 1px solid color-mix(in srgb, var(--oserp-paper-ink) 35%, transparent);
    vertical-align: top;
}

.text-editor__page .oserp-doc-table .selectedCell {
    background: color-mix(in srgb, rgb(var(--v-theme-primary)) 12%, transparent);
}
</style>
