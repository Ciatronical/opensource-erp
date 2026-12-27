<!-- src/core/components/filemanager/file-editor.vue -->
<!--
    Eingebaute Editoren des Dateimanagers: Text (DOCX, ODT), Tabelle (XLSX, ODS),
    Präsentation (PPTX, ODP) und Bild. Läuft ganz im Browser, ohne eigenen Dienst.

    Dieser Baustein ist der Rahmen: Er lädt die Datei über den Dateimanager
    (vfDownload), zeigt den passenden Editor (editor/*.vue) und speichert über
    backend/api/customer_vendor/editor.php — mit Version des bisherigen Stands und
    Warnung, wenn inzwischen jemand anderes gespeichert hat. Die Editoren ändern
    nur, was sie verstehen; alles andere in der Datei bleibt erhalten. Was sie
    nicht anzeigen oder bearbeiten können, steht in der Hinweisleiste.

    Ist Collabora eingerichtet (file-office.vue), bleibt es der Editor für den
    vollen Funktionsumfang: der Knopf „Voller Editor" wechselt dorthin.
-->
<template>
    <div class="file-editor">
        <template v-if="showNewButtons">
            <v-btn
                v-for="type in newTypes"
                :key="type.ext"
                size="small"
                variant="tonal"
                color="primary"
                :prepend-icon="type.icon"
                :loading="creating === type.ext"
                :disabled="!!creating"
                @click="createDocument(type)"
            >
                {{ t('FileEditor.newNames.' + type.kind) }}
            </v-btn>
        </template>

        <v-dialog v-model="open" fullscreen persistent :scrim="false" transition="dialog-bottom-transition">
            <div class="file-editor__window" @keydown.tab="keepHandledTab">
                <div class="file-editor__head">
                    <v-icon size="20">{{ kindIcon }}</v-icon>
                    <span class="file-editor__name">{{ file?.name }}</span>
                    <v-chip v-if="dirty" size="small" variant="tonal" color="warning">{{ t('FileEditor.unsaved') }}</v-chip>
                    <v-chip v-else-if="savedOnce" size="small" variant="tonal" color="success">{{ t('FileEditor.saved') }}</v-chip>
                    <v-spacer />

                    <v-btn
                        v-if="warnings.length"
                        size="small"
                        variant="text"
                        prepend-icon="mdi-alert-circle-outline"
                        @click="showWarnings = !showWarnings"
                    >
                        {{ t('FileEditor.hints', { count: warnings.length }) }}
                    </v-btn>

                    <v-menu v-model="versionsOpen" :close-on-content-click="false" location="bottom end">
                        <template #activator="{ props: menuProps }">
                            <v-btn v-bind="menuProps" size="small" variant="text" prepend-icon="mdi-history" :disabled="!file">
                                {{ t('FileEditor.versions') }}
                            </v-btn>
                        </template>
                        <v-card class="file-editor__versions">
                            <v-card-text v-if="versionsLoading" class="file-editor__versions-empty">
                                <v-progress-circular indeterminate size="20" />
                            </v-card-text>
                            <v-card-text v-else-if="!versions.length" class="file-editor__versions-empty">
                                {{ t('FileEditor.noVersions') }}
                            </v-card-text>
                            <v-list v-else density="compact">
                                <v-list-item v-for="version in versions" :key="version.id" :title="formatTime(version.time)" :subtitle="version.user + ' · ' + formatSize(version.size)">
                                    <template #append>
                                        <v-btn icon="mdi-download" size="small" variant="text" :href="versionUrl(version)" :title="t('FileEditor.versionDownload')" />
                                        <v-btn icon="mdi-restore" size="small" variant="text" :title="t('FileEditor.versionRestore')" @click="askRestore(version)" />
                                    </template>
                                </v-list-item>
                            </v-list>
                        </v-card>
                    </v-menu>

                    <v-btn
                        v-if="fullEditorAvailable"
                        size="small"
                        variant="text"
                        prepend-icon="mdi-open-in-app"
                        :title="t('FileEditor.fullEditorHint')"
                        @click="switchToFullEditor"
                    >
                        {{ t('FileEditor.fullEditor') }}
                    </v-btn>

                    <v-btn variant="tonal" prepend-icon="mdi-content-save" :loading="saving" :disabled="!dirty || failed" @click="save()">
                        {{ t('FileEditor.save') }}
                    </v-btn>
                    <v-btn color="primary" variant="flat" prepend-icon="mdi-check" :disabled="saving" @click="finish">
                        {{ t('FileEditor.done') }}
                    </v-btn>
                    <v-btn icon="mdi-close" size="small" variant="text" :title="t('FileEditor.close')" :disabled="saving" @click="requestClose" />
                </div>

                <div v-if="showWarnings && warnings.length" class="file-editor__warnings">
                    <v-icon size="18">mdi-alert-circle-outline</v-icon>
                    <ul>
                        <li v-for="warning in warnings" :key="warning.code + (warning.detail || '')">{{ warningText(warning) }}</li>
                    </ul>
                    <v-btn icon="mdi-close" size="x-small" variant="text" :title="t('FileEditor.close')" @click="showWarnings = false" />
                </div>

                <div class="file-editor__body">
                    <div v-if="loading" class="file-editor__state">
                        <v-progress-circular indeterminate />
                    </div>
                    <div v-else-if="failed" class="file-editor__state">
                        <v-icon size="40">mdi-file-alert-outline</v-icon>
                        <p>{{ failedText }}</p>
                        <v-btn v-if="fullEditorAvailable" color="primary" variant="tonal" @click="switchToFullEditor">{{ t('FileEditor.fullEditor') }}</v-btn>
                    </div>
                    <component
                        :is="editorComponent"
                        v-else-if="bytes"
                        :key="loadCount"
                        ref="child"
                        :bytes="bytes"
                        :name="file.name"
                        :ext="file.ext"
                        :read-only="false"
                        @dirty="dirty = $event"
                        @warnings="onWarnings"
                        @failed="onFailed"
                    />
                </div>
            </div>

            <!-- Rückfragen: ungespeichert schließen, Konflikt, Version wiederherstellen -->
            <v-dialog v-model="question.open" max-width="520" persistent>
                <v-card>
                    <v-card-title>{{ question.title }}</v-card-title>
                    <v-card-text>{{ question.text }}</v-card-text>
                    <v-card-actions>
                        <v-spacer />
                        <v-btn variant="text" @click="answer(null)">{{ t('FileEditor.cancel') }}</v-btn>
                        <v-btn v-if="question.alternative" variant="text" color="error" @click="answer('alternative')">{{ question.alternative }}</v-btn>
                        <v-btn variant="flat" color="primary" @click="answer('confirm')">{{ question.confirm }}</v-btn>
                    </v-card-actions>
                </v-card>
            </v-dialog>
        </v-dialog>
    </div>
</template>

<script>
import { computed, onBeforeUnmount, onMounted, reactive, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import { officeStore } from '@/core/stores/office.store.js'
import { EDITOR_KINDS, PREVIEW_FIRST_KINDS, editorKind, entryExtension } from './editor/editor-types.js'

const API_URL = '/api/customer_vendor/'

/** SHA-1 des geladenen Stands: daran erkennt der Server, ob inzwischen jemand anderes gespeichert hat */
async function sha1Hex(bytes) {
    if (!globalThis.crypto?.subtle) return ''
    const digest = await crypto.subtle.digest('SHA-1', bytes)
    return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, '0')).join('')
}

export default {
    name: 'FileEditor',
    props: {
        /** Wessen Dateien: { cv_id, src } oder { c_id } */
        target: { type: Object, required: true },
        /** Liefert den aktuell geöffneten Pfad des Dateimanagers */
        getPath: { type: Function, required: true },
    },
    emits: ['changed', 'open-office'],
    setup(props, { emit, expose }) {
        const { t, te, locale } = useI18n()
        const office = officeStore()

        const open = ref(false)
        const loading = ref(false)
        const saving = ref(false)
        const dirty = ref(false)
        const savedOnce = ref(false)
        const failed = ref(false)
        const failedText = ref('')
        const creating = ref('')
        /** { path, name, ext, kind } der geöffneten Datei */
        const file = ref(null)
        const bytes = ref(null)
        const loadCount = ref(0)
        const child = ref(null)
        const warnings = ref([])
        const showWarnings = ref(false)
        const versions = ref([])
        const versionsLoading = ref(false)
        const versionsOpenState = ref(false)
        const question = reactive({ open: false, title: '', text: '', confirm: '', alternative: '', resolve: null })

        let baseHash = ''

        const editorComponent = computed(() => (file.value ? EDITOR_KINDS[file.value.kind].component : null))
        const kindIcon = computed(() => (file.value ? EDITOR_KINDS[file.value.kind].icon : 'mdi-file-outline'))

        /** Collabora kann diese Datei ebenfalls bearbeiten */
        const fullEditorAvailable = computed(() => !!file.value && office.handles({
            type: 'file', extension: file.value.ext, mime_type: '',
        }))

        /** „Neues Dokument": hier, solange nicht Collabora dafür zuständig ist */
        const showNewButtons = computed(() => !office.enabled || office.builtin_first)
        const newTypes = computed(() => (office.info.new_extensions || [])
            .map((ext) => ({ ext, kind: editorKind(ext) }))
            .filter((type) => type.kind && !PREVIEW_FIRST_KINDS.includes(type.kind))
            .map((type) => ({ ...type, icon: EDITOR_KINDS[type.kind].icon })))

        // ─────────────────────────────── Helfer ───────────────────────────────

        const post = async (action, body = {}) => {
            const response = await fetch(API_URL, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ action, ...props.target, ...body }),
            })
            if (!response.ok) throw new Error('HTTP ' + response.status)
            return response.json()
        }

        const getUrl = (action, params) => API_URL + '?' + new URLSearchParams({ action, ...props.target, ...params }).toString()

        /** Meldung zu einer Fehlerantwort: übersetzter Code, sonst der Text des Servers */
        const errorText = (result, fallbackKey) => {
            const key = 'FileEditor.errors.' + result?.text
            if (result?.text && te(key)) return t(key)
            return typeof result?.payload === 'string' && result.payload ? result.payload : t(fallbackKey)
        }

        const ask = (title, text, confirm, alternative = '') => new Promise((resolve) => {
            Object.assign(question, { open: true, title, text, confirm, alternative, resolve })
        })
        const answer = (value) => {
            question.open = false
            question.resolve?.(value)
            question.resolve = null
        }

        const formatTime = (iso) => {
            const date = new Date(iso)
            return Number.isNaN(date.getTime()) ? iso : date.toLocaleString(locale.value)
        }
        const formatSize = (size) => (size >= 1048576
            ? (size / 1048576).toLocaleString(locale.value, { maximumFractionDigits: 1 }) + ' MB'
            : Math.max(1, Math.round(size / 1024)).toLocaleString(locale.value) + ' kB')

        const warningText = (warning) => {
            // Warnungen sind je Editor getrennt abgelegt: FileEditor.warn.<art>.<code>
            const key = 'FileEditor.warn.' + (file.value?.kind || '') + '.' + warning.code
            return te(key) ? t(key, { count: warning.count ?? '', detail: warning.detail ?? '' }, warning.count ?? 1) : warning.code
        }

        // ─────────────────────────── Laden / Öffnen ───────────────────────────

        const load = async () => {
            loading.value = true
            failed.value = false
            dirty.value = false
            warnings.value = []
            bytes.value = null
            try {
                const response = await fetch(getUrl('vfDownload', { path: file.value.path }))
                if (!response.ok) throw new Error('HTTP ' + response.status)
                const data = new Uint8Array(await response.arrayBuffer())
                baseHash = await sha1Hex(data)
                bytes.value = data
                loadCount.value++
            } catch {
                failed.value = true
                failedText.value = t('FileEditor.openFailed')
            } finally {
                loading.value = false
            }
        }

        /** Kann ein eingebauter Editor diesen Eintrag des Dateimanagers bearbeiten? */
        const handles = (entry) => entry?.type === 'file' && !!editorKind(entryExtension(entry))

        /** Datei im eingebauten Editor öffnen (Pfad des Dateimanagers) */
        const openFile = async (path) => {
            const name = String(path).split('/').pop()
            const ext = entryExtension({ path })
            const kind = editorKind(ext)
            if (!kind) {
                toast.error(t('FileEditor.openFailed'))
                return
            }
            file.value = { path, name, ext, kind }
            savedOnce.value = false
            showWarnings.value = false
            open.value = true
            await load()
        }

        /** Neues Dokument im geöffneten Ordner anlegen und sofort öffnen */
        const createDocument = async (type) => {
            if (creating.value) return
            const path = props.getPath()
            if (path == null) {
                toast.error(t('FileEditor.createFailed'))
                return
            }
            creating.value = type.ext
            try {
                const result = await post('editorCreate', { path, name: t('FileEditor.newNames.' + type.kind), ext: type.ext })
                if (!result.success) {
                    toast.error(errorText(result, 'FileEditor.createFailed'))
                    return
                }
                emit('changed')
                await openFile(result.payload.path)
            } catch {
                toast.error(t('FileEditor.createFailed'))
            } finally {
                creating.value = ''
            }
        }

        const onWarnings = (list) => {
            const first = !warnings.value.length
            warnings.value = Array.isArray(list) ? list : []
            // Beim Öffnen einmal zeigen, was der Editor nicht bearbeiten kann
            if (first && warnings.value.length) showWarnings.value = true
        }

        const onFailed = (err) => {
            failed.value = true
            // Erst die gemeinsamen Fehlertexte, dann die des jeweiligen Editors
            const kind = file.value?.kind || ''
            const key = err?.code
                ? ['FileEditor.errors.' + err.code, 'FileEditor.' + kind + '.error.' + err.code, 'FileEditor.' + kind + '.errors.' + err.code].find(k => te(k))
                : null
            failedText.value = key ? t(key) : t('FileEditor.notEditable')
        }

        // ──────────────────────────────── Speichern ───────────────────────────

        /** Ein Speicherversuch: 'ok', 'conflict' (inzwischen von jemand anderem geändert) oder 'failed' */
        const attemptSave = async (force) => {
            const output = await child.value.getBytes()
            const copyExt = output.ext && output.ext !== file.value.ext ? output.ext : ''
            const form = new FormData()
            form.append('action', 'editorSave')
            for (const [key, value] of Object.entries(props.target)) form.append(key, value)
            form.append('path', file.value.path)
            form.append('base_hash', baseHash)
            if (force) form.append('force', '1')
            if (copyExt) form.append('as_ext', copyExt)
            form.append('file', new Blob([output.bytes]), file.value.name)

            const response = await fetch(API_URL, { method: 'POST', body: form })
            if (!response.ok) throw new Error('HTTP ' + response.status)
            const result = await response.json()
            if (!result.success) {
                if (result.text === 'EDITOR_CONFLICT') return 'conflict'
                toast.error(errorText(result, 'FileEditor.saveFailed'))
                return 'failed'
            }

            child.value.markSaved()
            dirty.value = false
            savedOnce.value = true
            if (result.payload.copy) {
                // Format gewechselt (z.B. BMP → PNG): das Original bleibt, die Kopie liegt daneben
                toast.success(t('FileEditor.savedAsCopy', { name: result.payload.name }))
            } else {
                baseHash = result.payload.hash
            }
            emit('changed')
            return 'ok'
        }

        /**
         * Speichern. Liefert true, wenn der Stand auf dem Server liegt. Hat
         * inzwischen jemand anderes gespeichert, wird gefragt — dessen Stand
         * bleibt beim Überschreiben als Version erhalten.
         */
        const save = async () => {
            if (saving.value || !child.value) return false
            saving.value = true
            try {
                let outcome = await attemptSave(false)
                if (outcome === 'conflict') {
                    const choice = await ask(t('FileEditor.conflictTitle'), t('FileEditor.conflictText'), t('FileEditor.conflictOverwrite'))
                    outcome = choice === 'confirm' ? await attemptSave(true) : 'failed'
                    if (outcome === 'conflict') outcome = 'failed'
                }
                return outcome === 'ok'
            } catch (err) {
                toast.error(err?.code && te('FileEditor.errors.' + err.code) ? t('FileEditor.errors.' + err.code) : t('FileEditor.saveFailed'))
                return false
            } finally {
                saving.value = false
            }
        }

        /**
         * Tab-Taste, die ein Editor schon verarbeitet hat (nächste Tabellenzelle), nicht an die
         * Fokusführung des Dialogs weiterreichen: die setzte den Fokus sonst auf einen Knopf der
         * Kopfzeile, und die nächste Eingabe ginge ins Leere.
         */
        const keepHandledTab = (event) => {
            if (event.defaultPrevented) event.stopPropagation()
        }

        const closeWindow = () => {
            open.value = false
            file.value = null
            bytes.value = null
            dirty.value = false
            warnings.value = []
        }

        /** „Fertig": speichern, falls nötig, und schließen */
        const finish = async () => {
            if (dirty.value && !(await save())) return
            closeWindow()
        }

        /** Schließen ohne zu speichern — bei ungespeicherten Änderungen erst fragen */
        const requestClose = async () => {
            if (dirty.value) {
                const choice = await ask(t('FileEditor.unsavedTitle'), t('FileEditor.unsavedText'), t('FileEditor.save'), t('FileEditor.discard'))
                if (choice === null) return
                if (choice === 'confirm' && !(await save())) return
            }
            closeWindow()
        }

        /** In Collabora weiterarbeiten: vorher speichern, damit dort der aktuelle Stand ankommt */
        const switchToFullEditor = async () => {
            if (dirty.value && !(await save())) return
            const path = file.value.path
            closeWindow()
            emit('open-office', path)
        }

        // ──────────────────────────────── Versionen ───────────────────────────

        const loadVersions = async () => {
            versionsLoading.value = true
            try {
                const result = await post('editorVersions', { path: file.value.path })
                versions.value = result.success ? result.payload.versions : []
            } catch {
                versions.value = []
            } finally {
                versionsLoading.value = false
            }
        }

        const versionsOpen = computed({
            get: () => versionsOpenState.value,
            set: (value) => {
                versionsOpenState.value = value
                if (value && file.value) loadVersions()
            },
        })

        const versionUrl = (version) => getUrl('editorVersionDownload', { path: file.value.path, version: version.id })

        const askRestore = async (version) => {
            versionsOpen.value = false
            const choice = await ask(
                t('FileEditor.restoreTitle'),
                t(dirty.value ? 'FileEditor.restoreTextDirty' : 'FileEditor.restoreText', { time: formatTime(version.time) }),
                t('FileEditor.versionRestore'),
            )
            if (choice !== 'confirm') return
            try {
                const result = await post('editorVersionRestore', { path: file.value.path, version: version.id })
                if (!result.success) {
                    toast.error(errorText(result, 'FileEditor.restoreFailed'))
                    return
                }
                toast.success(t('FileEditor.restored'))
                emit('changed')
                await load()
            } catch {
                toast.error(t('FileEditor.restoreFailed'))
            }
        }

        // Ungespeicherte Änderungen: Browser fragt vor dem Verlassen der Seite nach
        const onBeforeUnload = (event) => {
            if (open.value && dirty.value) {
                event.preventDefault()
                event.returnValue = ''
            }
        }

        onMounted(() => {
            office.load()
            window.addEventListener('beforeunload', onBeforeUnload)
        })
        onBeforeUnmount(() => window.removeEventListener('beforeunload', onBeforeUnload))

        expose({ open: openFile, handles })

        return {
            t, open, loading, saving, dirty, savedOnce, failed, failedText, creating, file, bytes, loadCount, child, keepHandledTab,
            warnings, showWarnings, versions, versionsLoading, versionsOpen, question,
            editorComponent, kindIcon, fullEditorAvailable, showNewButtons, newTypes,
            answer, formatTime, formatSize, warningText, createDocument, onWarnings, onFailed,
            save, finish, requestClose, switchToFullEditor, versionUrl, askRestore,
        }
    },
}
</script>

<style>
.file-editor {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-sm);
}

.file-editor__window {
    display: flex;
    flex-direction: column;
    width: 100%;
    height: 100%;
    background: var(--oserp-surface);
}

.file-editor__head {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap-xs) var(--oserp-gap);
    border-bottom: 1px solid var(--oserp-border);
    background: var(--oserp-section-head-bg);
}

.file-editor__name {
    font-weight: var(--oserp-section-title-weight);
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
}

.file-editor__warnings {
    display: flex;
    align-items: flex-start;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap-sm) var(--oserp-gap);
    border-bottom: 1px solid var(--oserp-border);
    background: var(--oserp-surface-soft);
    font-size: 0.9rem;
}

.file-editor__warnings ul {
    flex: 1;
    margin: 0;
    padding-left: var(--oserp-gap-lg);
}

.file-editor__body {
    flex: 1;
    min-height: 0;
    display: flex;
    flex-direction: column;
}

.file-editor__body > * {
    flex: 1;
    min-height: 0;
}

.file-editor__state {
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: var(--oserp-gap);
    color: var(--oserp-text-muted);
    text-align: center;
    padding: var(--oserp-gap-xl);
}

.file-editor__versions {
    min-width: 340px;
    max-height: 60vh;
    overflow: auto;
}

.file-editor__versions-empty {
    color: var(--oserp-text-muted);
    text-align: center;
}
</style>
