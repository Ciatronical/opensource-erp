// src/core/components/filemanager/editor/editor-types.js
//
// Welche Dateien die eingebauten Editoren des Dateimanagers bearbeiten und
// welcher Baustein dafür zuständig ist. Die Bausteine werden erst beim Öffnen
// geladen (eigene Pakete) — der Dateimanager selbst bleibt schlank.

import { defineAsyncComponent } from 'vue'

/** Art des Editors → Baustein, Symbol und Dateiendungen */
export const EDITOR_KINDS = {
    text: {
        icon: 'mdi-file-document-outline',
        extensions: ['docx', 'odt'],
        component: defineAsyncComponent(() => import('./text-editor.vue')),
    },
    sheet: {
        icon: 'mdi-table',
        extensions: ['xlsx', 'ods'],
        component: defineAsyncComponent(() => import('./sheet-editor.vue')),
    },
    slides: {
        icon: 'mdi-presentation',
        extensions: ['pptx', 'odp'],
        component: defineAsyncComponent(() => import('./slides-editor.vue')),
    },
    image: {
        icon: 'mdi-image-edit-outline',
        extensions: ['png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'],
        component: defineAsyncComponent(() => import('./image-editor.vue')),
    },
    pdf: {
        icon: 'mdi-file-pdf-box',
        extensions: ['pdf'],
        component: defineAsyncComponent(() => import('./pdf-editor.vue')),
    },
}

/** Diese Arten öffnet der Doppelklick weiter in der Vorschau; ihr Editor steht im Kontextmenü */
export const PREVIEW_FIRST_KINDS = ['image', 'pdf']

/** Art des Editors für eine Dateiendung (oder null) */
export function editorKind(extension) {
    const ext = String(extension || '').toLowerCase()
    for (const [kind, entry] of Object.entries(EDITOR_KINDS)) {
        if (entry.extensions.includes(ext)) return kind
    }
    return null
}

/** Dateiendung eines Eintrags des Dateimanagers (extension oder aus dem Namen) */
export function entryExtension(entry) {
    const ext = entry?.extension || String(entry?.basename || entry?.path || '').split('.').pop()
    return String(ext || '').toLowerCase()
}
