<!-- src/core/components/filemanager/file-drop-paste.vue -->
<!--
    Hülle um einen Dateimanager (VueFinder): Dateien aus dem Betriebssystem
    landen ohne Zwischenfenster im aktuellen Ordner.

    Vier Wege, alle ohne Zwischenfenster:
      1. Hineinziehen (auch ganze Ordner; auf einen Ordner gezogen → dort hinein)
      2. Strg+V
      3. Rechtsklick → „Einfügen"
      4. „Hochladen" in Werkzeug- und Menüleiste des Dateimanagers: öffnet gleich
         die Dateiauswahl des Betriebssystems statt des Upload-Fensters; die
         gewählten Dateien landen sofort im geöffneten Ordner.

    Außerdem zeigt der Dateimanager seine Pfade als „local://Ordner" (Speicher
    und Pfad). Der Speichername sagt dem Benutzer nichts — er wird aus den
    angezeigten Pfaden entfernt (Verschieben-Fenster, Pfadzeile, Suche), die
    Wurzel des Ordnerbaums heißt „Hauptordner" und die Speicherauswahl in der
    Statuszeile ist ausgeblendet.

    Zu 3.: Dateien, die im Explorer kopiert wurden, gibt der Browser nur über ein
    echtes Einfügen-Ereignis heraus — die Zwischenablage-Schnittstelle für eigene
    Menüpunkte (navigator.clipboard.read) liefert sie nicht. Darum zeigt der
    Rechtsklick auf die freie Fläche das browsereigene Menü: ein unsichtbares
    editierbares Feld wird unter den Mauszeiger gelegt, dessen „Einfügen" das
    Ereignis auslöst. Das gilt nur für die freie Fläche der Dateiliste — sie
    verliert dafür das eigene Menü des Dateimanagers (Neuer Ordner usw. stehen
    weiter in der Werkzeugleiste). Rechtsklick auf eine Datei, einen Ordner, den
    Ordnerbaum oder die Spaltenköpfe behält das Menü des Dateimanagers.
-->
<template>
    <div
        ref="root"
        class="fm-drop-paste"
        :class="{ 'fm-drop-paste--dragging': dragging }"
        @dragenter.capture="onDragEnter"
        @dragover.capture="onDragOver"
        @dragleave.capture="onDragLeave"
        @drop.capture="onDrop"
        @click.capture="onClickCapture"
        @mousedown.capture="onMouseDown"
        @contextmenu.capture="onContextMenu"
    >
        <slot />

        <div class="fm-drop-paste__foot">
            <!-- Aktionen neben der Ablageleiste, z.B. „Neues Dokument" (file-office.vue) -->
            <slot name="actions" />

            <div
                class="fm-drop-paste__bar"
                :class="{ 'fm-drop-paste__bar--busy': busy }"
                role="button"
                tabindex="0"
                data-fm-paste-area
                @click="pickFiles"
                @keydown.enter.prevent="pickFiles"
            >
                <v-progress-circular v-if="busy" indeterminate size="18" width="2" />
                <v-icon v-else size="20">mdi-tray-arrow-down</v-icon>
                <span v-if="busy">{{ t('FileDropPaste.uploading', { done, total }) }}</span>
                <span v-else>{{ t('FileDropPaste.hint') }}</span>
            </div>
        </div>

        <div v-if="dragging" class="fm-drop-paste__overlay">
            <div class="fm-drop-paste__pill">
                <v-icon size="20">mdi-tray-arrow-down</v-icon>
                <span v-if="dropFolderName">{{ t('FileDropPaste.dropInto', { name: dropFolderName }) }}</span>
                <span v-else>{{ t('FileDropPaste.dropHere') }}</span>
            </div>
        </div>

        <!-- Unsichtbares Einfügefeld für das browsereigene Kontextmenü -->
        <div
            ref="catcher"
            class="fm-drop-paste__catcher"
            contenteditable="true"
            inputmode="none"
            spellcheck="false"
            tabindex="-1"
            :aria-label="t('FileDropPaste.hint')"
            :style="catcherStyle"
            @beforeinput.prevent
            @input="clearCatcher"
            @keydown="onCatcherKeydown"
            @blur="hideCatcher"
            @drop.prevent
        />

        <input ref="picker" type="file" multiple hidden :accept="accept || null" @change="onPicked">
    </div>
</template>

<script>
import { onBeforeUnmount, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'

const CATCHER_SIZE = 40
const CATCHER_HIDDEN = { left: '-9999px', top: '-9999px' }
/** Stellen, an denen der Dateimanager den bloßen Speichernamen als Wurzel des Ordnerbaums zeigt */
const STORAGE_LABELS = '.vuefinder__treestorageitem__info, .vuefinder__modal-tree__storage-text'

/** Pfad des Dateimanagers („local://Unterordner") und Unterpfad verbinden */
function joinPath(base, sub) {
    if (!sub) return base || ''
    const prefix = base || ''
    if (!prefix || prefix.endsWith('://') || prefix.endsWith('/')) return prefix + sub
    return prefix + '/' + sub
}

/** Alle Einträge eines Verzeichnisses lesen (readEntries liefert häppchenweise) */
function readAllEntries(reader) {
    return new Promise((resolve, reject) => {
        const all = []
        const next = () => reader.readEntries((batch) => {
            if (!batch.length) return resolve(all)
            all.push(...batch)
            next()
        }, reject)
        next()
    })
}

/** Datei oder Ordner (rekursiv) in eine flache Liste { file, dir } auflösen */
async function collectEntry(entry, dir, out) {
    if (entry.isFile) {
        const file = await new Promise((resolve, reject) => entry.file(resolve, reject))
        out.push({ file, dir })
    } else if (entry.isDirectory) {
        const sub = dir ? dir + '/' + entry.name : entry.name
        for (const child of await readAllEntries(entry.createReader())) {
            await collectEntry(child, sub, out)
        }
    }
}

export default {
    name: 'FileDropPaste',
    props: {
        /** Lädt eine Datei hoch: (file, zielPfad) → Promise */
        uploadFile: { type: Function, required: true },
        /** Liefert den aktuell geöffneten Pfad des Dateimanagers */
        getPath: { type: Function, required: true },
        /** Beschriftung von „Hochladen" im Dateimanager (aus dessen Sprachdatei) — daran wird der Knopf erkannt */
        uploadLabel: { type: String, default: '' },
        /** Erlaubte Dateitypen für die Dateiauswahl, z.B. ".pdf,.jpg" (leer = alle) */
        accept: { type: String, default: '' },
        /** Name des Speichers im Dateimanager; steht vor jedem Pfad („local://…") */
        storage: { type: String, default: 'local' },
    },
    emits: ['uploaded'],
    setup(props, { emit }) {
        const { t } = useI18n()

        const root = ref(null)
        const catcher = ref(null)
        const picker = ref(null)
        const dragging = ref(false)
        const dropFolderName = ref('')
        const busy = ref(false)
        const done = ref(0)
        const total = ref(0)
        const catcherStyle = ref({ ...CATCHER_HIDDEN })

        let dragDepth = 0
        let dropFolderEl = null
        let hideCatcherTimer = null
        let dragIdleTimer = null

        // ───────────────────────────── Hochladen ─────────────────────────────

        /** Warteschlange { file, path }: was während eines laufenden Uploads dazukommt, reiht sich ein */
        const queue = []

        /**
         * Lädt eine Liste { file, dir } nacheinander in den Zielpfad.
         * `dir` ist der Unterordner relativ zum Ziel (bei hineingezogenen Ordnern).
         * Läuft schon ein Upload, werden die Dateien angehängt statt abgewiesen.
         */
        const uploadAll = async (entries, basePath) => {
            if (!entries.length) return
            if (basePath == null) {
                // Dateimanager (noch) nicht bereit: nicht raten, wohin die Dateien sollen
                toast.error(t('FileDropPaste.failed', { count: entries.length }))
                return
            }
            for (const { file, dir } of entries) queue.push({ file, path: joinPath(basePath, dir) })
            total.value += entries.length
            if (busy.value) return

            busy.value = true
            let ok = 0
            let failed = 0
            let lastError = ''
            while (queue.length) {
                const { file, path } = queue.shift()
                try {
                    await props.uploadFile(file, path)
                    ok++
                } catch (err) {
                    failed++
                    lastError = err?.message || ''
                }
                done.value++
            }
            busy.value = false
            done.value = 0
            total.value = 0

            if (ok > 0) {
                toast.success(t('FileDropPaste.uploaded', { count: ok }, ok))
                emit('uploaded', ok)
            }
            if (failed > 0) {
                toast.error(t('FileDropPaste.failed', { count: failed }) + (lastError ? ' — ' + lastError : ''))
            }
        }

        /** Bildschirmfotos heißen in der Zwischenablage immer „image.png" → sprechender Name mit Zeitstempel */
        const nameClipboardFile = (file) => {
            if (!/^image\.[a-z0-9]+$/i.test(file.name)) return file
            const now = new Date()
            const pad = (n) => String(n).padStart(2, '0')
            const stamp = `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())} `
                + `${pad(now.getHours())}-${pad(now.getMinutes())}-${pad(now.getSeconds())}`
            const ext = file.name.split('.').pop().toLowerCase()
            return new File([file], `${t('FileDropPaste.screenshotName')} ${stamp}.${ext}`, { type: file.type })
        }

        // ──────────────────────────── Hineinziehen ───────────────────────────

        const hasFiles = (event) => Array.from(event.dataTransfer?.types || []).includes('Files')

        const setDropFolder = (el) => {
            if (el === dropFolderEl) return
            dropFolderEl?.classList.remove('fm-drop-paste__dir-target')
            dropFolderEl = el
            dropFolderEl?.classList.add('fm-drop-paste__dir-target')
            // data-key des Dateimanagers: "dir:local://Pfad/Ordner"
            const key = el?.getAttribute('data-key') || ''
            dropFolderName.value = key ? key.split('/').pop() : ''
        }

        const endDrag = () => {
            clearTimeout(dragIdleTimer)
            dragDepth = 0
            dragging.value = false
            setDropFolder(null)
        }

        const onDragEnter = (event) => {
            if (!hasFiles(event)) return
            event.preventDefault()
            event.stopPropagation()
            dragDepth++
            dragging.value = true
        }

        const onDragOver = (event) => {
            if (!hasFiles(event)) return
            event.preventDefault()
            event.stopPropagation()
            event.dataTransfer.dropEffect = 'copy'
            setDropFolder(event.target.closest?.('[data-key^="dir:"]') || null)
            // dragover kommt laufend, solange über der Hülle gezogen wird. Bleibt es
            // aus (Abbruch mit Esc, Liste unter dem Zeiger neu aufgebaut — dann fehlt
            // das dragleave), den Hinweis von selbst wieder wegnehmen.
            clearTimeout(dragIdleTimer)
            dragIdleTimer = setTimeout(endDrag, 1500)
        }

        const onDragLeave = (event) => {
            if (!hasFiles(event)) return
            event.stopPropagation()
            dragDepth = Math.max(0, dragDepth - 1)
            if (dragDepth === 0) endDrag()
        }

        const onDrop = async (event) => {
            if (!hasFiles(event)) return
            event.preventDefault()
            event.stopPropagation()

            // Ziel: Ordner unter dem Mauszeiger, sonst der geöffnete Ordner
            const key = dropFolderEl?.getAttribute('data-key') || ''
            const basePath = key ? key.slice(key.indexOf(':') + 1) : props.getPath()
            endDrag()

            // Einträge müssen synchron im Ereignis abgeholt werden — danach sind sie weg
            const items = Array.from(event.dataTransfer.items || []).filter(item => item.kind === 'file')
            const sources = items.map(item => ({
                entry: item.webkitGetAsEntry?.() || null,
                file: item.getAsFile(),
            }))

            const entries = []
            for (const { entry, file } of sources) {
                try {
                    if (entry) await collectEntry(entry, '', entries)
                    else if (file) entries.push({ file, dir: '' })
                } catch {
                    if (file) entries.push({ file, dir: '' })
                }
            }
            await uploadAll(entries, basePath)
        }

        // ─────────────────────────────── Einfügen ────────────────────────────

        /** Liegt ein fremder Dialog über diesem Dateimanager? Dann gehört Strg+V nicht uns. */
        const coveredByDialog = () => {
            const dialogs = Array.from(document.querySelectorAll('.v-overlay--active.v-dialog, .vuefinder__modal-layout'))
            if (!dialogs.length) return false
            return !dialogs.some(dialog => dialog.contains(root.value))
        }

        const onPaste = (event) => {
            const el = root.value
            if (!el || el.offsetParent === null) return // Tab nicht sichtbar

            const target = event.target
            const fromCatcher = target === catcher.value || catcher.value?.contains(target)
            if (!fromCatcher) {
                // In echten Eingabefeldern (Umbenennen, Suche …) normal einfügen lassen
                if (target?.closest?.('input, textarea, [contenteditable=""], [contenteditable="true"]')) return
                if (coveredByDialog()) return
            }

            const files = Array.from(event.clipboardData?.files || [])
            if (!files.length) {
                if (fromCatcher) {
                    event.preventDefault()
                    catcher.value?.blur()
                    toast.info(t('FileDropPaste.clipboardEmpty'))
                }
                return
            }

            event.preventDefault()
            if (fromCatcher) catcher.value?.blur()
            uploadAll(files.map(file => ({ file: nameClipboardFile(file), dir: '' })), props.getPath())
        }

        /**
         * Das Einfügefeld behält nach dem Menü den Fokus. Strg+V darf dort ankommen;
         * jede andere Taste (Esc, Entf, Pfeile …) gibt den Fokus wieder ab, statt
         * unsichtbar im Feld zu landen.
         */
        const onCatcherKeydown = (event) => {
            if (event.ctrlKey || event.metaKey) return
            event.preventDefault()
            catcher.value?.blur()
        }

        const clearCatcher = () => {
            if (catcher.value) catcher.value.textContent = ''
        }

        const hideCatcher = () => {
            catcherStyle.value = { ...CATCHER_HIDDEN }
        }

        /** Einfügefeld unter den Mauszeiger legen, damit das Browser-Menü „Einfügen" anbietet */
        const placeCatcher = (event) => {
            clearTimeout(hideCatcherTimer)
            // Relativ zur Hülle positionieren: `fixed` verrutscht in Dialogen mit Transform
            const box = root.value.getBoundingClientRect()
            catcherStyle.value = {
                left: (event.clientX - box.left - CATCHER_SIZE / 2) + 'px',
                top: (event.clientY - box.top - CATCHER_SIZE / 2) + 'px',
            }
        }

        /**
         * Freie Fläche der Dateiliste oder die Ablageleiste — nicht auf einer Datei
         * oder einem Ordner, nicht im Ordnerbaum und nicht auf den Spaltenköpfen
         * (dort bleibt das Menü des Dateimanagers).
         */
        const isPasteArea = (target) => {
            if (!target?.closest) return false
            if (target === catcher.value) return true
            if (target.closest('[data-fm-paste-area]')) return true
            if (target.closest('[data-key]')) return false
            return !!target.closest('.vuefinder__explorer__selector-area')
        }

        // Firefox legt das Ziel des Kontextmenüs schon beim Mausdruck fest
        const onMouseDown = (event) => {
            if (event.button !== 2 || event.pointerType === 'touch') return
            if (!isPasteArea(event.target)) return
            placeCatcher(event)
            // Folgt kein Kontextmenü, darf das Feld nicht unter dem Zeiger liegen bleiben
            hideCatcherTimer = setTimeout(hideCatcher, 400)
        }

        const onContextMenu = (event) => {
            if (event.pointerType === 'touch') return // Tablet: Menü des Dateimanagers behalten
            if (!isPasteArea(event.target)) {
                hideCatcher()
                return
            }
            // Nicht an den Dateimanager weiterreichen (der würde das Browser-Menü unterdrücken)
            event.stopPropagation()
            placeCatcher(event)
            catcher.value?.focus({ preventScroll: true })
            // Sobald das Menü offen ist, das Feld wieder aus dem Weg räumen — der Fokus bleibt
            hideCatcherTimer = setTimeout(hideCatcher, 150)
        }

        // ──────────────────────────── Dateiauswahl ───────────────────────────

        const pickFiles = () => {
            picker.value?.click()
        }

        /**
         * „Hochladen" des Dateimanagers (Werkzeugleiste und Menü „Datei") abfangen:
         * statt seines Upload-Fensters gleich die Dateiauswahl öffnen.
         */
        const onClickCapture = (event) => {
            if (!props.uploadLabel) return
            const el = event.target.closest?.('.vuefinder__toolbar__actions [title], .vuefinder__menubar__dropdown__item')
            if (!el || !root.value?.contains(el)) return
            const inMenu = el.classList.contains('vuefinder__menubar__dropdown__item')
            const label = inMenu
                ? el.querySelector('.vuefinder__menubar__dropdown__label')?.textContent?.trim()
                : el.getAttribute('title')
            if (label !== props.uploadLabel) return
            event.preventDefault()
            event.stopPropagation()
            // Das aufgeklappte Menü schließt der Dateimanager bei einem Klick außerhalb der Menüleiste
            if (inMenu) root.value.dispatchEvent(new MouseEvent('click', { bubbles: true }))
            pickFiles()
        }

        // ─────────────────────────── Pfade ohne „local://" ───────────────────

        const storagePrefix = props.storage + '://'

        /** Textknoten des Dateimanagers: „local://Ordner" → „Ordner", „local://" → „Hauptordner" */
        const prettifyText = (node) => {
            const data = node.data
            const parent = node.parentElement
            if (!data || !parent) return
            // Speichername als Wurzel des Ordnerbaums (links und im Fenster „Durchsuchen"): „Hauptordner"
            if (data.trim() === props.storage) {
                if (parent.closest(STORAGE_LABELS)) node.data = t('FileDropPaste.rootFolder')
                return
            }
            if (!data.startsWith(storagePrefix)) return
            if (!String(parent.getAttribute('class') || '').includes('vuefinder__')) return
            // Speichername vor dem Zielordner: per CSS ausgeblendet (der Pfad steht im Nachbarelement)
            if (parent.matches('[class$="__target-storage"]')) return
            node.data = data.slice(storagePrefix.length) || t('FileDropPaste.rootFolder')
        }

        const prettifyTree = (node) => {
            if (node.nodeType === Node.TEXT_NODE) return prettifyText(node)
            if (node.nodeType !== Node.ELEMENT_NODE) return
            if (!node.closest('[class*="vuefinder__"]') && !node.querySelector('[class*="vuefinder__"]')) return
            const walker = document.createTreeWalker(node, NodeFilter.SHOW_TEXT)
            while (walker.nextNode()) prettifyText(walker.currentNode)
        }

        // Die Fenster des Dateimanagers hängen direkt am <body>, darum dort beobachten
        const pathObserver = new MutationObserver((records) => {
            for (const record of records) {
                if (record.type === 'characterData') prettifyText(record.target)
                else record.addedNodes.forEach(prettifyTree)
            }
        })

        const onPicked = async (event) => {
            const files = Array.from(event.target.files || [])
            event.target.value = ''
            await uploadAll(files.map(file => ({ file, dir: '' })), props.getPath())
        }

        /**
         * Datei knapp neben den Dateimanager fallen gelassen: ohne das hier würde
         * der Browser sie öffnen und die Seite verlassen. Ereignisse innerhalb der
         * Hülle kommen hier nicht an (dort gestoppt).
         */
        const onWindowDrag = (event) => {
            if (!hasFiles(event) || !root.value || root.value.offsetParent === null) return
            // Andere Ablageflächen auf der Seite (Bilder, Belege …) haben das Ereignis schon angenommen
            if (event.defaultPrevented) return
            // Ein Dateifeld nimmt eine Datei nur an, wenn dragover NICHT abgefangen wird
            if (event.target?.closest?.('input[type="file"], [data-allow-file-drop]')) return
            event.preventDefault()
            if (event.dataTransfer) event.dataTransfer.dropEffect = 'none'
            if (event.type === 'drop') endDrag()
        }

        onMounted(() => {
            // Text für den leeren Zielpfad (Hauptordner) in den Fenstern des Dateimanagers, siehe CSS unten
            document.documentElement.style.setProperty('--fm-root-label', JSON.stringify(t('FileDropPaste.rootFolder')))
            pathObserver.observe(document.body, { childList: true, subtree: true, characterData: true })
            prettifyTree(root.value)
            document.addEventListener('paste', onPaste)
            window.addEventListener('dragend', endDrag)
            window.addEventListener('dragover', onWindowDrag)
            window.addEventListener('drop', onWindowDrag)
        })

        onBeforeUnmount(() => {
            pathObserver.disconnect()
            document.removeEventListener('paste', onPaste)
            window.removeEventListener('dragend', endDrag)
            window.removeEventListener('dragover', onWindowDrag)
            window.removeEventListener('drop', onWindowDrag)
            clearTimeout(hideCatcherTimer)
            clearTimeout(dragIdleTimer)
        })

        return {
            t, root, catcher, picker,
            dragging, dropFolderName, busy, done, total, catcherStyle,
            onDragEnter, onDragOver, onDragLeave, onDrop,
            onMouseDown, onContextMenu, clearCatcher, hideCatcher, onCatcherKeydown,
            pickFiles, onPicked, onClickCapture,
        }
    },
}
</script>

<style>
.fm-drop-paste {
    position: relative;
}

/* Zielordner in den Fenstern des Dateimanagers (Verschieben/Kopieren): ohne den
   Speichernamen „local://"; ist kein Unterordner gewählt, steht dort „Hauptordner" */
.vuefinder__move-modal__target-storage,
.vuefinder__upload-modal__target-storage {
    display: none;
}

/* Speicherauswahl „LOCAL" in der Statuszeile: es gibt nur einen Speicher, die Auswahl sagt dem Benutzer nichts */
.fm-drop-paste .vuefinder__status-bar__storage-container {
    display: none;
}

.vuefinder__move-modal__target-path:not(:has(span + span))::after,
.vuefinder__upload-modal__target-path:not(:has(span + span))::after {
    content: var(--fm-root-label, '');
}

.fm-drop-paste__foot {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-sm);
    margin-top: var(--oserp-gap-sm);
}

.fm-drop-paste__bar {
    flex: 1 1 320px;
    display: flex;
    align-items: center;
    justify-content: center;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap-sm) var(--oserp-gap);
    border: 1px dashed var(--oserp-border);
    border-radius: var(--oserp-radius-sm);
    background: var(--oserp-primary-faint);
    color: var(--oserp-text-muted);
    font-size: 0.875rem;
    text-align: center;
    cursor: pointer;
    user-select: none;
}

.fm-drop-paste__bar:hover,
.fm-drop-paste__bar:focus-visible {
    background: var(--oserp-primary-soft);
    border-color: var(--oserp-primary);
    outline: none;
}

.fm-drop-paste__bar--busy {
    cursor: progress;
}

/* Rahmen und Hinweis beim Hineinziehen — lässt Mausereignisse durch,
   damit der Ordner unter dem Zeiger erkannt wird */
.fm-drop-paste__overlay {
    position: absolute;
    inset: 0;
    display: flex;
    align-items: flex-end;
    justify-content: center;
    padding: var(--oserp-gap-xl);
    border: 2px dashed var(--oserp-primary);
    border-radius: var(--oserp-radius);
    background: color-mix(in srgb, var(--oserp-primary) 8%, transparent);
    pointer-events: none;
    z-index: 5;
}

.fm-drop-paste__pill {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap-sm) var(--oserp-gap-lg);
    border-radius: var(--oserp-radius);
    background: var(--oserp-primary);
    color: var(--oserp-on-primary);
    font-weight: 600;
}

/* Ordner, in den beim Loslassen hochgeladen wird */
.fm-drop-paste__dir-target {
    outline: 2px solid var(--oserp-primary);
    outline-offset: -2px;
    background: var(--oserp-primary-soft) !important;
}

.fm-drop-paste__catcher {
    position: absolute;
    width: 40px;
    height: 40px;
    overflow: hidden;
    opacity: 0;
    color: transparent;
    caret-color: transparent;
    outline: none;
    z-index: 6;
}
</style>
