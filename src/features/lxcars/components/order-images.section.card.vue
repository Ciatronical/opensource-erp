<!-- src/features/lxcars/components/order-images.section.card.vue -->
<!--
    Bilder und Videos am Auftrag (docs/features/lxcars.md → Bilder und Videos am Auftrag)

    Aufnehmen: „Foto aufnehmen“ öffnet die Kamera in der Anwendung
    (order-images.camera.dialog.vue) für mehrere Fotos hintereinander; ohne
    Kamerazugriff des Browsers (kein HTTPS, Zugriff verweigert) bleibt die
    Kamera-App des Geräts (capture="environment"). „Video aufnehmen“ öffnet
    dieselbe Kamera im Videomodus (Start/Stopp, mehrere Clips hintereinander);
    kann der Browser nicht filmen, bleibt auf Tablet und Handy die Kamera-App.
    „Dateien wählen“ öffnet die
    Galerie bzw. den Dateidialog; am Schreibtisch lassen sich Dateien auch auf
    die Karte ziehen.

    Hochladen: eine Warteschlange, nacheinander. Bilder werden im Browser
    verkleinert, Videos gehen in Stücken hoch (php-fpm nimmt je Anfrage oft
    nur 2 MB) und werden auf dem Server im Hintergrund verkleinert. Der Server
    legt alles unter dem Fahrzeug ab: fahrzeuge/{c_id}/auftraege/{Nummer}/.

    Betrachter: Unterschrift, Freigabe für das Kundenportal, Markieren
    (order-images.editor.dialog.vue), Senden (order-images.send.dialog.vue),
    Herunterladen, Löschen.
-->
<template>
    <section-card icon="mdi-image-multiple-outline">
        <template #title>
            {{ t('OrderImages.title') }}
            <v-chip v-if="images.length" size="x-small" variant="tonal" color="primary" class="ml-2">
                {{ images.length }}
            </v-chip>
        </template>
        <template #actions>
            <v-btn size="small" variant="tonal" color="primary" prepend-icon="mdi-camera" @click="openCamera('photo')">
                {{ t('OrderImages.takePhoto') }}
            </v-btn>
            <v-btn v-if="canRecordVideo || hasCameraApp" size="small" variant="tonal" color="primary" prepend-icon="mdi-video" @click="openCamera('video')">
                {{ t('OrderImages.takeVideo') }}
            </v-btn>
            <v-btn size="small" variant="tonal" prepend-icon="mdi-paperclip" @click="fileInput?.click()">
                {{ t('OrderImages.chooseFiles') }}
            </v-btn>
            <v-btn v-if="images.length" size="small" variant="tonal" prepend-icon="mdi-send" @click="openSend()">
                {{ t('OrderImages.send') }}
            </v-btn>
        </template>

        <input ref="cameraInput" type="file" accept="image/*" capture="environment" hidden @change="onFilesPicked">
        <input ref="videoInput" type="file" accept="video/*" capture="environment" hidden @change="onFilesPicked">
        <input ref="fileInput" type="file" accept="image/*,video/*" multiple hidden @change="onFilesPicked">

        <div
            class="order-images__drop"
            :class="{ 'order-images__drop--over': dragOver }"
            @dragenter.prevent="onDragEnter"
            @dragover.prevent
            @dragleave="onDragLeave"
            @drop.prevent="onDrop"
        >
            <div v-if="loading && !images.length" class="text-center py-4">
                <v-progress-circular indeterminate size="24" />
            </div>
            <template v-else>
                <p v-if="!images.length && !uploads.length" class="order-images__empty">
                    {{ t('OrderImages.empty') }}
                </p>
                <div v-if="images.length || uploads.length" class="order-images__grid">
                    <div
                        v-for="(img, idx) in images"
                        :key="img.id"
                        class="order-images__tile"
                        :title="img.caption || ''"
                        @click="openViewer(idx)"
                    >
                        <div class="order-images__thumb">
                            <img
                                v-if="!brokenThumbs.has(thumbKey(img))"
                                :src="carsStore.orderImageUrl(img, true)"
                                alt=""
                                loading="lazy"
                                @error="brokenThumbs.add(thumbKey(img))"
                            >
                            <v-icon v-else size="40" class="order-images__placeholder">
                                {{ img.media_type === 'video' ? 'mdi-video-outline' : 'mdi-image-off-outline' }}
                            </v-icon>
                            <v-icon v-if="img.media_type === 'video'" size="44" color="white" class="order-images__play">mdi-play-circle</v-icon>
                            <div class="order-images__badges">
                                <v-icon v-if="img.processing" size="small" class="order-images__badge order-images__spin" :title="t('OrderImages.processing')">mdi-cog-outline</v-icon>
                                <v-icon v-if="img.edited_at" size="small" color="primary" class="order-images__badge" :title="t('OrderImages.edited')">mdi-draw</v-icon>
                                <v-icon v-if="img.portal_visible && portalEnabled" size="small" color="primary" class="order-images__badge" :title="t('OrderImages.portalVisible')">mdi-account-eye</v-icon>
                            </div>
                        </div>
                        <div class="order-images__caption">{{ img.caption || ' ' }}</div>
                    </div>
                    <div v-for="up in uploads" :key="up.key" class="order-images__tile order-images__tile--pending">
                        <v-progress-circular
                            :indeterminate="up.percent === null"
                            :model-value="up.percent || 0"
                            size="36"
                            color="primary"
                        >
                            <span v-if="up.percent !== null" class="order-images__percent">{{ up.percent }}</span>
                        </v-progress-circular>
                        <div class="order-images__caption">{{ up.name }}</div>
                    </div>
                </div>
            </template>
            <div v-if="dragOver" class="order-images__drop-hint">
                <v-icon size="32">mdi-tray-arrow-down</v-icon>
                {{ t('OrderImages.dropHere') }}
            </div>
        </div>
    </section-card>

    <!-- Kamera für mehrere Fotos und Videos hintereinander -->
    <order-images-camera-dialog v-model="camera.show" :initial-mode="camera.mode" @shot="onCameraShot" @fallback="useDeviceCamera" />

    <!-- Markieren -->
    <order-images-editor-dialog v-model="editor.show" :image="editor.image" @saved="onEdited" />

    <!-- Senden -->
    <order-images-send-dialog v-model="sendDialog.show" :oe-id="oeId" :images="images" :preselect="sendDialog.preselect" />

    <!-- Betrachter mit Unterschrift, Freigabe und Aktionen -->
    <v-dialog v-model="viewer.show" max-width="1100" :fullscreen="display.smAndDown.value">
        <v-card v-if="current" tabindex="0" @keydown.left="step(-1)" @keydown.right="step(1)">
            <v-toolbar density="compact" color="transparent">
                <v-toolbar-title class="text-body-2">
                    {{ viewer.index + 1 }} / {{ images.length }} · {{ uploadedInfo(current) }}
                </v-toolbar-title>
                <v-btn v-if="current.media_type === 'image'" variant="text" prepend-icon="mdi-draw" @click="openEditor(current)">
                    {{ t('OrderImages.edit') }}
                </v-btn>
                <v-btn variant="text" prepend-icon="mdi-send" @click="openSend([current.id])">
                    {{ t('OrderImages.send') }}
                </v-btn>
                <v-menu>
                    <template #activator="{ props: menuProps }">
                        <v-btn icon="mdi-dots-vertical" variant="text" :title="t('OrderImages.more')" v-bind="menuProps" />
                    </template>
                    <v-list density="compact">
                        <v-list-item prepend-icon="mdi-download" :href="carsStore.orderImageUrl(current, false, true)" :title="t('OrderImages.download')" />
                        <v-list-item v-if="current.edited_at" prepend-icon="mdi-restore" :title="t('OrderImages.restoreOriginal')" @click="restoreOriginal(current)" />
                        <v-list-item prepend-icon="mdi-delete-outline" base-color="error" :title="t('OrderImages.delete')" @click="confirmDelete(current)" />
                    </v-list>
                </v-menu>
                <v-btn icon="mdi-close" variant="text" @click="viewer.show = false" />
            </v-toolbar>
            <div class="order-images__stage">
                <v-btn
                    v-if="images.length > 1"
                    icon="mdi-chevron-left"
                    variant="text"
                    class="order-images__nav order-images__nav--left"
                    @click="step(-1)"
                />
                <video
                    v-if="current.media_type === 'video'"
                    :key="current.id + current.filename"
                    :src="carsStore.orderImageUrl(current)"
                    :poster="carsStore.orderImageUrl(current, true)"
                    class="order-images__video"
                    controls
                    playsinline
                    preload="metadata"
                />
                <v-img v-else :src="carsStore.orderImageUrl(current)" max-height="70vh" class="order-images__full" />
                <v-btn
                    v-if="images.length > 1"
                    icon="mdi-chevron-right"
                    variant="text"
                    class="order-images__nav order-images__nav--right"
                    @click="step(1)"
                />
            </div>
            <v-card-text>
                <p v-if="current.processing" class="order-images__processing">
                    <v-icon size="small" class="order-images__spin mr-1">mdi-cog-outline</v-icon>{{ t('OrderImages.processingHint') }}
                </p>
                <v-row density="compact">
                    <v-col cols="12" :sm="portalEnabled ? 8 : 12">
                        <v-text-field
                            v-model="captionDraft"
                            :label="t('OrderImages.caption')"
                            :hint="portalEnabled ? t('OrderImages.captionHint') : ''"
                            :persistent-hint="portalEnabled"
                            variant="outlined"
                            density="compact"
                            autocomplete="off"
                            @blur="saveCaption"
                            @keydown.enter.prevent="saveCaption"
                        />
                    </v-col>
                    <v-col v-if="portalEnabled && current.media_type === 'image'" cols="12" sm="4">
                        <v-switch
                            :model-value="!!current.portal_visible"
                            :label="t('OrderImages.portalVisible')"
                            color="primary"
                            density="compact"
                            hide-details
                            @update:model-value="setPortalVisible"
                        />
                    </v-col>
                </v-row>
            </v-card-text>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { ref, reactive, computed, watch, onMounted } from 'vue'
import { useI18n } from 'vue-i18n'
import { useDisplay } from 'vuetify'
import SectionCard from '@/core/components/layout/section-card.vue'
import OrderImagesCameraDialog from '@/features/lxcars/components/order-images.camera.dialog.vue'
import OrderImagesEditorDialog from '@/features/lxcars/components/order-images.editor.dialog.vue'
import OrderImagesSendDialog from '@/features/lxcars/components/order-images.send.dialog.vue'
import { lxcarsStore } from '@/features/lxcars/stores/lxcars.store.js'
import { oserpStore } from '@/core/stores/oserp.store.js'
import { resizeImageForUpload } from '@/features/lxcars/utils/imageResize.js'
import { formatDateTime } from '@/core/utils/dateFormatter.js'
import * as toast from '@/core/utils/toasts.js'
import * as alerts from '@/core/utils/alerts.js'

const props = defineProps({
    /** Auftrag; null bei noch nicht gespeichertem Beleg */
    oeId: { type: [Number, String], default: null },
    /** Speichert den Beleg bei Bedarf und liefert die Auftrags-ID */
    ensureOeId: { type: Function, default: null },
})

const { t, locale } = useI18n()
const display = useDisplay()
const carsStore = lxcarsStore()
const oserp = oserpStore()

const cameraInput = ref(null)
const videoInput = ref(null)
const fileInput = ref(null)
const images = ref([])
const loading = ref(false)
/** Vorschaubilder, die nicht geladen werden konnten (Video ohne Standbild) → Symbol */
const brokenThumbs = reactive(new Set())

/** Freigabe nur anbieten, wenn der Mandant ein Kundenportal betreibt */
const portalEnabled = computed(() => oserp.hasPortalWebsite())

/**
 * Hat das Gerät eine Kamera-App, die capture="environment" öffnet? Am
 * Schreibtisch öffnete der Knopf nur denselben Dateidialog wie „Dateien wählen“.
 */
const hasCameraApp = typeof window !== 'undefined' && window.matchMedia?.('(pointer: coarse)').matches

/** Kann der Browser in der Anwendung filmen? (Kamerazugriff nur über HTTPS, dazu MediaRecorder) */
const canRecordVideo = typeof window !== 'undefined' && !!navigator.mediaDevices?.getUserMedia
    && typeof MediaRecorder !== 'undefined'
    && ['video/mp4', 'video/webm'].some(type => MediaRecorder.isTypeSupported(type))

function thumbKey(img) {
    return img.id + '|' + img.filename + '|' + (img.edited_at || '')
}

/** Fehlertext des Servers (steht im code des ApiError), sonst die Meldung */
function errorText(e) {
    return typeof e?.code === 'string' && e.code ? e.code : (e?.message || '')
}

// ===== Laden =====

async function loadImages() {
    const oeId = Number(props.oeId) || 0
    if (!oeId) {
        images.value = []
        return
    }
    loading.value = true
    try {
        images.value = await carsStore.loadOrderImages(oeId)
    } catch (e) {
        console.error('Error loading order images:', e)
    } finally {
        loading.value = false
    }
}

onMounted(loadImages)
watch(() => props.oeId, loadImages)

// ===== Hochladen =====

/** Obergrenzen des Servers (uploadOrderImage: 20 MB, uploadOrderVideoChunk: 1 GB) */
const MAX_IMAGE_BYTES = 20 * 1024 * 1024
const MAX_VIDEO_BYTES = 1024 * 1024 * 1024

// accept lässt sich im Dateidialog umgehen: Typ hier prüfen. HEIC vom iPhone
// und manches Video melden sich je nach Browser ohne MIME-Typ.
function isImageFile(file) {
    if (file.type) return file.type.startsWith('image/')
    return /\.(jpe?g|png|webp|gif|heic|heif)$/i.test(file.name || '')
}

function isVideoFile(file) {
    if (file.type) return file.type.startsWith('video/')
    return /\.(mp4|mov|m4v|webm|3gp|mkv)$/i.test(file.name || '')
}

/**
 * Auftrags-ID; speichert einen neuen Beleg bei Bedarf zuerst
 *
 * @return {Promise<number>} 0, wenn der Auftrag nicht gespeichert werden konnte (Hinweis ist dann gezeigt)
 */
async function resolveOeId() {
    let oeId = Number(props.oeId) || 0
    if (!oeId && props.ensureOeId) {
        try {
            oeId = Number(await props.ensureOeId()) || 0
        } catch { oeId = 0 }
    }
    if (!oeId) toast.warning(t('OrderImages.saveFirst'))
    return oeId
}

async function addFiles(files) {
    if (!files.length) return
    const oeId = await resolveOeId()
    if (oeId) enqueueUploads(oeId, files)
}

function onFilesPicked(event) {
    const files = Array.from(event.target.files || [])
    event.target.value = ''
    addFiles(files)
}

// Warteschlange: Die Kamera liefert Fotos, während frühere noch hochladen.
// Nacheinander statt gleichzeitig, damit die Reihenfolge der Aufnahme bleibt.
// Jede Datei hat eine eigene Kachel mit Fortschritt (percent: null = unbestimmt).
const uploads = ref([])
let uploadKey = 0
let uploadRunning = false

function enqueueUploads(oeId, files) {
    for (const file of files) {
        uploads.value.push({ key: ++uploadKey, oeId, file, name: file.name || '', percent: null })
    }
    if (!uploadRunning) runUploadQueue()
}

async function runUploadQueue() {
    uploadRunning = true
    while (uploads.value.length) {
        await uploadOne(uploads.value[0])
        uploads.value.shift()
    }
    uploadRunning = false
}

/** Zeile übernehmen; kam sie schon über die Live-Aktualisierung, nur auffrischen */
function upsertImage(row) {
    const known = images.value.find(i => i.id === row.id)
    if (known) Object.assign(known, row)
    else images.value.push(row)
}

async function uploadOne(up) {
    const { oeId, file } = up
    try {
        if (isVideoFile(file)) {
            if (file.size > MAX_VIDEO_BYTES) {
                toast.warning(t('OrderImages.videoTooLarge', { name: file.name }))
                return
            }
            up.percent = 0
            upsertImage(await carsStore.uploadOrderVideo(oeId, file, percent => { up.percent = percent }))
            return
        }
        if (!isImageFile(file)) {
            toast.warning(t('OrderImages.notSupported', { name: file.name }))
            return
        }
        const { blob, filename } = await resizeImageForUpload(file)
        // Nur beim Rückfall auf das Original (Browser konnte es nicht verkleinern)
        if (blob.size > MAX_IMAGE_BYTES) {
            toast.warning(t('OrderImages.tooLarge', { name: file.name }))
            return
        }
        upsertImage(await carsStore.uploadOrderImage(oeId, blob, filename))
    } catch (e) {
        toast.error(t('OrderImages.uploadFailed', { name: file.name }), { text: errorText(e) })
    }
}

// ===== Ziehen und Ablegen (Schreibtisch) =====

const dragOver = ref(false)
let dragDepth = 0

function hasFiles(event) {
    return Array.from(event.dataTransfer?.types || []).includes('Files')
}

function onDragEnter(event) {
    if (!hasFiles(event)) return
    dragDepth++
    dragOver.value = true
}

function onDragLeave() {
    dragDepth = Math.max(0, dragDepth - 1)
    if (!dragDepth) dragOver.value = false
}

function onDrop(event) {
    dragDepth = 0
    dragOver.value = false
    addFiles(Array.from(event.dataTransfer?.files || []))
}

// ===== Kamera =====

const camera = reactive({ show: false, oeId: 0, mode: 'photo' })

/**
 * Kamera-App des Geräts; muss unmittelbar aus einem Klick heraus aufgerufen werden
 *
 * @param {string} mode photo | video
 */
function useDeviceCamera(mode = 'photo') {
    camera.show = false
    ;(mode === 'video' ? videoInput : cameraInput).value?.click()
}

/**
 * Kamera in der Anwendung öffnen
 *
 * @param {string} mode photo | video
 */
async function openCamera(mode) {
    // Kamerazugriff gibt es nur über HTTPS (oder localhost) – sonst die Kamera-App
    if (!navigator.mediaDevices?.getUserMedia || (mode === 'video' && !canRecordVideo)) {
        useDeviceCamera(mode)
        return
    }
    // Vorab speichern, damit das Auslösen später nicht auf den Beleg wartet
    const oeId = await resolveOeId()
    if (!oeId) return
    camera.oeId = oeId
    camera.mode = mode
    camera.show = true
}

function onCameraShot(file) {
    enqueueUploads(camera.oeId, [file])
}

// ===== Betrachter =====

const viewer = reactive({ show: false, index: 0 })
const captionDraft = ref('')

const current = computed(() => viewer.show ? images.value[viewer.index] || null : null)

watch(() => current.value?.id, () => { captionDraft.value = current.value?.caption || '' })

function openViewer(index) {
    viewer.index = index
    viewer.show = true
}

function step(delta) {
    if (images.value.length < 2) return
    saveCaption()
    viewer.index = (viewer.index + delta + images.value.length) % images.value.length
}

function uploadedInfo(img) {
    const date = formatDateTime(img.created_at, locale.value)
    return img.employee_name
        ? t('OrderImages.uploadedBy', { name: img.employee_name, date })
        : t('OrderImages.uploadedAt', { date })
}

async function saveCaption() {
    const img = current.value
    if (!img) return
    const caption = captionDraft.value.trim()
    if (caption === (img.caption || '')) return
    try {
        const row = await carsStore.updateOrderImage(img.id, { caption })
        Object.assign(img, row)
    } catch (e) {
        toast.error(t('OrderImages.saveFailed'), { text: errorText(e) })
    }
}

async function setPortalVisible(value) {
    const img = current.value
    if (!img) return
    try {
        const row = await carsStore.updateOrderImage(img.id, { portal_visible: !!value })
        Object.assign(img, row)
    } catch (e) {
        toast.error(t('OrderImages.saveFailed'), { text: errorText(e) })
    }
}

async function confirmDelete(img) {
    const result = await alerts.question(t('OrderImages.deleteConfirm'), t('OrderImages.delete'), t('OrderImages.delete'), t('OrderImages.cancel'))
    if (!result.isConfirmed) return
    try {
        await carsStore.deleteOrderImage(img.id)
        images.value = images.value.filter(i => i.id !== img.id)
        if (!images.value.length) {
            viewer.show = false
        } else if (viewer.index >= images.value.length) {
            viewer.index = images.value.length - 1
        }
    } catch (e) {
        toast.error(t('OrderImages.deleteFailed'), { text: errorText(e) })
    }
}

// ===== Markieren =====

const editor = reactive({ show: false, image: null })

function openEditor(img) {
    saveCaption()
    editor.image = img
    editor.show = true
}

function onEdited(row) {
    upsertImage(row)
    toast.success(t('OrderImages.editorSaved'))
}

async function restoreOriginal(img) {
    const result = await alerts.question(t('OrderImages.restoreConfirm'), t('OrderImages.restoreOriginal'), t('OrderImages.restoreOriginal'), t('OrderImages.cancel'))
    if (!result.isConfirmed) return
    try {
        upsertImage(await carsStore.restoreOrderImage(img.id))
    } catch (e) {
        toast.error(t('OrderImages.saveFailed'), { text: errorText(e) })
    }
}

// ===== Senden =====

const sendDialog = reactive({ show: false, preselect: [] })

function openSend(preselect = []) {
    saveCaption()
    sendDialog.preselect = preselect
    sendDialog.show = true
}

defineExpose({ loadImages })
</script>

<style scoped>
.order-images__empty {
    margin: 0;
    color: var(--oserp-text-muted);
    font-size: 0.875rem;
}

.order-images__grid {
    --order-images-tile: 140px; /* Kachelbreite, dafür gibt es kein Token */
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(var(--order-images-tile), 1fr));
    gap: var(--oserp-gap-sm);
}

.order-images__tile {
    cursor: zoom-in;
    border: 1px solid var(--oserp-border-soft);
    border-radius: var(--oserp-radius-sm);
    overflow: hidden;
    background: var(--oserp-surface-soft);
}

.order-images__tile--pending {
    cursor: default;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    min-height: var(--order-images-tile);
    gap: var(--oserp-gap-xs);
}

.order-images__thumb {
    position: relative;
    aspect-ratio: 1;
    display: flex;
    align-items: center;
    justify-content: center;
}

.order-images__thumb img {
    width: 100%;
    height: 100%;
    object-fit: cover;
    display: block;
}

.order-images__placeholder {
    color: var(--oserp-text-muted);
}

.order-images__play {
    position: absolute;
    left: 50%;
    top: 50%;
    transform: translate(-50%, -50%);
    filter: drop-shadow(0 0 4px rgba(0, 0, 0, 0.7));
    pointer-events: none;
}

.order-images__badges {
    position: absolute;
    top: var(--oserp-gap-xs);
    right: var(--oserp-gap-xs);
    display: flex;
    gap: var(--oserp-gap-xs);
}

.order-images__badge {
    background: var(--oserp-surface);
    border-radius: 50%;
    padding: var(--oserp-gap-xs);
    box-sizing: content-box;
}

.order-images__spin {
    animation: order-images-spin 2s linear infinite;
}

@keyframes order-images-spin {
    to { transform: rotate(360deg); }
}

.order-images__percent {
    font-size: 0.6875rem;
}

.order-images__drop {
    position: relative;
    border-radius: var(--oserp-radius-sm);
}

.order-images__drop--over {
    outline: 2px dashed var(--oserp-primary);
    outline-offset: var(--oserp-gap-xs);
}

.order-images__drop-hint {
    position: absolute;
    inset: 0;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: var(--oserp-gap-xs);
    background: color-mix(in srgb, var(--oserp-primary-soft) 92%, transparent);
    color: var(--oserp-primary-strong);
    font-weight: 600;
    border-radius: var(--oserp-radius-sm);
    pointer-events: none;
    min-height: 72px;
}

.order-images__video {
    display: block;
    width: 100%;
    max-height: 70vh;
    background: #000;
}

.order-images__processing {
    margin: 0 0 var(--oserp-gap);
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.order-images__caption {
    font-size: 0.75rem;
    color: var(--oserp-text-muted);
    padding: var(--oserp-gap-xs) var(--oserp-gap-sm);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
}

.order-images__stage {
    position: relative;
    background: var(--oserp-surface-soft);
}

.order-images__full {
    max-height: 70vh;
}

.order-images__nav {
    position: absolute;
    top: 50%;
    transform: translateY(-50%);
    z-index: 1;
}

.order-images__nav--left { left: var(--oserp-gap-sm); }
.order-images__nav--right { right: var(--oserp-gap-sm); }
</style>
