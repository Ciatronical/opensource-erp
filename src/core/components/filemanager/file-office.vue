<!-- src/core/components/filemanager/file-office.vue -->
<!--
    Office-Dokumente im Dateimanager bearbeiten (Collabora Online, wie in OpenCloud).

    Zeigt die Knöpfe „Neues Textdokument / Neue Tabelle / Neue Präsentation" und
    enthält das Editor-Fenster. Ein Klick legt das Dokument an und öffnet es
    sofort. Vorhandene Dateien öffnet der Dateimanager über open(path)
    (Doppelklick bzw. Kontextmenü „Bearbeiten").

    Ohne erreichbaren Editor rendert der Baustein nichts. Ein bereits geöffnetes
    Editor-Fenster bleibt aber stehen, auch wenn der Editor danach einmal nicht
    antwortet — sonst gingen ungespeicherte Eingaben verloren.
-->
<template>
    <div v-if="office.enabled || editorOpen" class="file-office">
        <!-- Mit „Eingebaute Editoren zuerst" legt file-editor.vue die neuen Dokumente an -->
        <template v-if="office.enabled && !office.builtin_first">
            <v-btn
                v-for="type in office.new_types"
                :key="type.ext"
                size="small"
                variant="tonal"
                color="primary"
                :prepend-icon="appIcon(type.app)"
                :loading="creating === type.ext"
                :disabled="!!creating"
                @click="createDocument(type)"
            >
                {{ newLabel(type) }}
            </v-btn>
        </template>

        <v-dialog v-model="editorOpen" fullscreen persistent :scrim="false" transition="dialog-bottom-transition">
            <div class="file-office__editor">
                <div class="file-office__head">
                    <v-icon size="20">mdi-file-document-edit-outline</v-icon>
                    <span class="file-office__name">{{ session?.name }}</span>
                    <v-chip v-if="session && !session.can_write" size="small" variant="tonal">
                        {{ t('FileOffice.readOnly') }}
                    </v-chip>
                    <v-spacer />
                    <v-btn
                        color="primary"
                        variant="flat"
                        prepend-icon="mdi-check"
                        :loading="closing"
                        @click="closeEditor"
                    >
                        {{ t('FileOffice.done') }}
                    </v-btn>
                </div>

                <!-- Der Zugriffsschlüssel geht per POST in den Rahmen, nicht in die Adresse -->
                <form
                    v-if="session"
                    ref="form"
                    :action="session.url"
                    :target="frameName"
                    method="post"
                    enctype="multipart/form-data"
                    class="file-office__form"
                >
                    <input type="hidden" name="access_token" :value="session.access_token">
                    <input type="hidden" name="access_token_ttl" :value="session.access_token_ttl">
                </form>
                <iframe
                    v-if="session"
                    ref="frame"
                    :name="frameName"
                    class="file-office__frame"
                    :title="session.name"
                    allow="clipboard-read *; clipboard-write *; fullscreen *"
                />
            </div>
        </v-dialog>
    </div>
</template>

<script>
import { nextTick, onBeforeUnmount, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import { officeStore } from '@/core/stores/office.store.js'

/** Symbol je Anwendung des Editors; unbekannte Anwendungen bekommen ein neutrales */
const APP_ICONS = {
    writer: 'mdi-file-document-outline',
    calc: 'mdi-table',
    impress: 'mdi-presentation',
    draw: 'mdi-drawing',
}

/** So lange wird beim Schließen auf die Speicherbestätigung des Editors gewartet */
const SAVE_WAIT_MS = 5000
/** … und so lange, wenn der Editor gar keine Änderung gemeldet hat */
const SAVE_WAIT_UNMODIFIED_MS = 1500

let frameCounter = 0

export default {
    name: 'FileOffice',
    props: {
        /** Wessen Dateien: { cv_id, src } oder { c_id } */
        target: { type: Object, required: true },
        /** Liefert den aktuell geöffneten Pfad des Dateimanagers */
        getPath: { type: Function, required: true },
    },
    emits: ['changed'],
    setup(props, { emit, expose }) {
        const { t, te, locale } = useI18n()
        const office = officeStore()

        const editorOpen = ref(false)
        const session = ref(null)
        const creating = ref('')
        const closing = ref(false)
        const form = ref(null)
        const frame = ref(null)
        const frameName = 'oserp-office-frame-' + (++frameCounter)

        // Der Editor nimmt Nachrichten erst an, nachdem er sich bereit gemeldet hat
        let frameReady = false
        // Der Editor meldet, ob ungespeicherte Änderungen vorliegen
        let modified = false
        let saveWaiter = null

        const appIcon = (app) => APP_ICONS[app] || 'mdi-file-outline'

        /** „Neues Textdokument", „Neue Tabelle" … je Anwendung; sonst „Neu: ODG" */
        const newLabel = (type) => {
            const key = 'FileOffice.newNames.' + type.app
            return te(key) ? t(key) : t('FileOffice.newType', { type: type.ext.toUpperCase() })
        }

        // ───────────────────────── Nachrichten des Editors ────────────────────

        const postToEditor = (MessageId, Values = {}) => {
            const win = frame.value?.contentWindow
            if (!win || !session.value) return
            try {
                win.postMessage(JSON.stringify({ MessageId, SendTime: Date.now(), Values }), session.value.editor_origin)
            } catch {
                // Editor nicht erreichbar (z.B. ungültige Adresse): der Aufrufer läuft in seine Wartezeit
            }
        }

        const onMessage = (event) => {
            if (!session.value || event.origin !== session.value.editor_origin) return
            if (event.source !== frame.value?.contentWindow) return
            let message
            try {
                message = typeof event.data === 'string' ? JSON.parse(event.data) : event.data
            } catch {
                return
            }
            if (!message?.MessageId) return

            if (message.MessageId === 'App_LoadingStatus' && message.Values?.Status === 'Frame_Ready') {
                frameReady = true
                postToEditor('Host_PostmessageReady')
            } else if (message.MessageId === 'Doc_ModifiedStatus') {
                modified = !!message.Values?.Modified
            } else if (message.MessageId === 'Action_Save_Resp') {
                // „Nichts zu speichern" meldet der Editor je nach Lage als Misserfolg — es ist keiner
                saveWaiter?.(message.Values?.success !== false || message.Values?.result === 'unmodified')
            }
        }

        // ───────────────────────────── Öffnen/Schließen ───────────────────────

        const showEditor = async (newSession) => {
            frameReady = false
            modified = false
            session.value = newSession
            editorOpen.value = true
            // Formular und Rahmen müssen im Dokument stehen, bevor abgeschickt wird
            await nextTick()
            await nextTick()
            form.value?.submit()
        }

        /** Vorhandene Datei zum Bearbeiten öffnen (Pfad des Dateimanagers) */
        const open = async (path) => {
            try {
                await showEditor(await office.open(props.target, path, locale.value))
            } catch (err) {
                toast.error(err?.message || t('FileOffice.openFailed'))
            }
        }

        /** Neues Dokument im geöffneten Ordner anlegen und sofort öffnen */
        const createDocument = async (type) => {
            if (creating.value) return
            const path = props.getPath()
            if (path == null) {
                // Dateimanager (noch) nicht bereit: nicht raten, in welchen Ordner
                toast.error(t('FileOffice.createFailed'))
                return
            }
            creating.value = type.ext
            try {
                // Dateiname = Beschriftung des Knopfs („Neues Textdokument.docx")
                const newSession = await office.create(props.target, path, newLabel(type), type.ext, locale.value)
                emit('changed')
                await showEditor(newSession)
            } catch (err) {
                toast.error(err?.message || t('FileOffice.createFailed'))
            } finally {
                creating.value = ''
            }
        }

        /**
         * Editor schließen: erst speichern lassen und kurz auf die Bestätigung
         * warten. Gefragt wird immer, nicht nur bei gemeldeten Änderungen — eine
         * Zelle, in der noch der Cursor steht, zählt für den Editor erst als
         * Änderung, wenn das Speichern die Eingabe abschließt.
         *
         * Antwort „fehlgeschlagen": Fenster bleibt offen. Keine Antwort (Editor
         * hängt): trotzdem schließen — der Editor speichert geänderte Dokumente
         * beim Verlassen selbst —, bei gemeldeten Änderungen aber mit Hinweis.
         */
        const closeEditor = async () => {
            if (closing.value) return
            closing.value = true
            let saved = true
            if (frameReady && session.value?.can_write) {
                const wasModified = modified
                saved = await new Promise((resolve) => {
                    const timer = setTimeout(() => resolve(null), wasModified ? SAVE_WAIT_MS : SAVE_WAIT_UNMODIFIED_MS)
                    saveWaiter = (success) => {
                        clearTimeout(timer)
                        resolve(success)
                    }
                    postToEditor('Action_Save', { DontTerminateEdit: false, DontSaveIfUnmodified: true, Notify: true })
                })
                saveWaiter = null
                if (saved === null && (wasModified || modified)) toast.warning(t('FileOffice.saveUnconfirmed'))
            }
            closing.value = false
            if (saved === false) {
                // Fenster offen lassen: der Editor zeigt, was beim Speichern schiefging
                toast.error(t('FileOffice.saveFailed'))
                return
            }
            editorOpen.value = false
            session.value = null
            emit('changed')
        }

        onMounted(() => {
            office.load()
            window.addEventListener('message', onMessage)
        })

        onBeforeUnmount(() => {
            window.removeEventListener('message', onMessage)
        })

        expose({ open })

        return {
            t, office, editorOpen, session, creating, closing, form, frame, frameName,
            appIcon, newLabel, createDocument, closeEditor,
        }
    },
}
</script>

<style>
.file-office {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-sm);
}

.file-office__editor {
    display: flex;
    flex-direction: column;
    width: 100%;
    height: 100%;
    background: var(--oserp-surface);
}

.file-office__head {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap-xs) var(--oserp-gap);
    border-bottom: 1px solid var(--oserp-border);
    background: var(--oserp-section-head-bg);
}

.file-office__name {
    font-weight: var(--oserp-section-title-weight);
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
}

.file-office__form {
    display: none;
}

.file-office__frame {
    flex: 1;
    width: 100%;
    border: 0;
}
</style>
