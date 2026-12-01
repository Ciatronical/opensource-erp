<!-- src/features/lxcars/components/order-images.camera.dialog.vue -->
<!--
    Kamera für Bilder am Auftrag (docs/features/lxcars.md → Bilder und Videos am Auftrag)

    Zeigt das Kamerabild direkt in der Anwendung (getUserMedia). Der Dialog
    bleibt nach dem Auslösen offen, so lassen sich mehrere Fotos hintereinander
    aufnehmen, ohne jedes Mal die Kamera-App des Geräts zu öffnen und das Foto
    dort zu bestätigen. Jedes Foto geht sofort per „shot“ an die Bilderkarte,
    die es im Hintergrund hochlädt.

    Der Umschalter Foto | Video wechselt in die Videoaufnahme (MediaRecorder):
    Der Auslöser wird zum Aufnahmeknopf, eine Uhr zeigt die Länge, Stopp
    beendet den Clip und gibt ihn wie ein Foto per „shot“ an die Karte. Auch
    hier bleibt die Kamera offen für den nächsten Clip. Das Mikrofon wird erst
    im Videomodus angefragt; verweigert der Benutzer es, läuft die Aufnahme
    ohne Ton.

    Lässt sich die Kamera nicht öffnen (Zugriff verweigert, kein Gerät), bietet
    der Dialog den bisherigen Weg über die Kamera-App an („fallback“).
-->
<template>
    <v-dialog :model-value="modelValue" fullscreen @update:model-value="emit('update:modelValue', $event)">
        <v-card class="order-camera">
            <div class="order-camera__stage">
                <video
                    v-show="!error"
                    ref="video"
                    class="order-camera__video"
                    autoplay
                    playsinline
                    muted
                    @loadedmetadata="ready = true"
                />
                <div v-if="flash" class="order-camera__flash" />
                <div v-if="recording" class="order-camera__timer">
                    <span class="order-camera__dot" />{{ timerText }}
                </div>
                <v-progress-circular v-if="!ready && !error" indeterminate color="primary" class="order-camera__center" />
                <div v-if="error" class="order-camera__center order-camera__error">
                    <v-icon size="48">mdi-camera-off</v-icon>
                    <p>{{ t('OrderImages.cameraError') }}</p>
                    <v-btn color="primary" prepend-icon="mdi-camera" @click="emit('fallback', mode)">
                        {{ t('OrderImages.cameraFallback') }}
                    </v-btn>
                </div>
            </div>
            <div class="order-camera__bar">
                <v-btn variant="tonal" size="large" @click="close">
                    {{ t('OrderImages.cameraDone') }}
                </v-btn>
                <div class="order-camera__middle">
                    <v-btn-toggle
                        v-if="canRecord"
                        :model-value="mode"
                        mandatory
                        density="comfortable"
                        variant="outlined"
                        divided
                        color="primary"
                        :disabled="recording"
                        @update:model-value="setMode"
                    >
                        <v-btn value="photo" prepend-icon="mdi-camera">{{ t('OrderImages.cameraModePhoto') }}</v-btn>
                        <v-btn value="video" prepend-icon="mdi-video">{{ t('OrderImages.cameraModeVideo') }}</v-btn>
                    </v-btn-toggle>
                    <span class="order-camera__count">
                        <template v-if="count">{{ t('OrderImages.cameraCount', { count }) }}</template>
                        <template v-else-if="mode === 'video' && !audio && ready">{{ t('OrderImages.cameraNoAudio') }}</template>
                    </span>
                </div>
                <v-btn
                    v-if="mode === 'photo'"
                    icon="mdi-camera"
                    size="x-large"
                    color="primary"
                    :disabled="!ready || !!error"
                    :aria-label="t('OrderImages.cameraShutter')"
                    :title="t('OrderImages.cameraShutter')"
                    @click="shoot"
                />
                <v-btn
                    v-else
                    :icon="recording ? 'mdi-stop' : 'mdi-record'"
                    size="x-large"
                    color="error"
                    :disabled="!ready || !!error"
                    :aria-label="recording ? t('OrderImages.cameraStop') : t('OrderImages.cameraRecord')"
                    :title="recording ? t('OrderImages.cameraStop') : t('OrderImages.cameraRecord')"
                    @click="recording ? stopRecording() : startRecording()"
                />
            </div>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { ref, shallowRef, computed, watch, onBeforeUnmount } from 'vue'
import { useI18n } from 'vue-i18n'

const props = defineProps({
    modelValue: { type: Boolean, default: false },
    /** Modus beim Öffnen: photo | video */
    initialMode: { type: String, default: 'photo' },
})
const emit = defineEmits(['update:modelValue', 'shot', 'fallback'])

const { t } = useI18n()

/** Qualität des Einzelbilds; die Bilderkarte verkleinert und komprimiert danach noch einmal */
const FRAME_QUALITY = 0.95
/** Dauer des Aufblitzens nach dem Auslösen (ms) */
const FLASH_MS = 120

const video = ref(null)
const stream = shallowRef(null)
const ready = ref(false)
const error = ref(false)
const flash = ref(false)
const count = ref(0)
const mode = ref('photo')
/** Läuft der Videomodus mit Ton? (false, wenn das Mikrofon verweigert wurde) */
const audio = ref(false)

// Zustand der Videoaufnahme – steht hier oben, weil stop() ihn schon beim Aufbau braucht
const recording = ref(false)
const seconds = ref(0)
let recorder = null
let chunks = []
let timer = null

/**
 * Aufnahmeformat: MP4 (H.264), wo der Browser es schreibt (Safari, neuere
 * Chrome) – sonst WebM. Der Server rechnet beides in MP4 um.
 */
const RECORD_TYPES = ['video/mp4;codecs=avc1,mp4a.40.2', 'video/mp4', 'video/webm;codecs=vp9,opus', 'video/webm;codecs=vp8,opus', 'video/webm']
const recordType = typeof MediaRecorder !== 'undefined'
    ? (RECORD_TYPES.find(type => MediaRecorder.isTypeSupported(type)) || '')
    : ''
/** Kann dieser Browser in der Anwendung filmen? Die Karte fragt dasselbe (canRecordVideo). */
const canRecord = !!recordType

const VIDEO_CONSTRAINTS = {
    facingMode: { ideal: 'environment' },
    width: { ideal: 1920 },
    height: { ideal: 1080 },
}

/** Kamera öffnen; im Videomodus mit Mikrofon, ohne Mikrofon notfalls stumm */
async function openStream() {
    if (mode.value === 'video') {
        try {
            const media = await navigator.mediaDevices.getUserMedia({ audio: true, video: VIDEO_CONSTRAINTS })
            audio.value = true
            return media
        } catch { /* Mikrofon verweigert oder nicht vorhanden → ohne Ton */ }
    }
    audio.value = false
    return navigator.mediaDevices.getUserMedia({ audio: false, video: VIDEO_CONSTRAINTS })
}

async function start() {
    ready.value = false
    error.value = false
    try {
        const media = await openStream()
        // Während der Rückfrage des Browsers wieder geschlossen
        if (!props.modelValue) {
            media.getTracks().forEach(track => track.stop())
            return
        }
        stream.value = media
    } catch (e) {
        console.error('Error opening camera:', e)
        error.value = true
    }
}

function stop() {
    // Eine laufende Aufnahme geht nicht verloren: beenden, der Clip wird noch übergeben
    stopRecording()
    stream.value?.getTracks().forEach(track => track.stop())
    stream.value = null
    ready.value = false
}

// Das <video> entsteht erst mit dem Dialoginhalt: verbinden, sobald beides da ist
watch([video, stream], ([el, media]) => {
    if (el && el.srcObject !== media) el.srcObject = media
})

watch(() => props.modelValue, (open) => {
    if (!open) {
        stop()
        return
    }
    count.value = 0
    mode.value = props.initialMode === 'video' && canRecord ? 'video' : 'photo'
    start()
}, { immediate: true })

function close() {
    emit('update:modelValue', false)
}

/** Moduswechsel: die Kamera neu öffnen, weil nur der Videomodus das Mikrofon braucht */
function setMode(value) {
    if (recording.value || value === mode.value) return
    stream.value?.getTracks().forEach(track => track.stop())
    stream.value = null
    mode.value = value
    start()
}

// ===== Video =====

const timerText = computed(() =>
    String(Math.floor(seconds.value / 60)).padStart(2, '0') + ':' + String(seconds.value % 60).padStart(2, '0')
)

function startRecording() {
    if (!stream.value || recording.value) return
    chunks = []
    try {
        // 2,5 Mbit/s: genug für Full HD aus der Werkstatt, und der Upload bleibt kurz
        recorder = new MediaRecorder(stream.value, { mimeType: recordType, videoBitsPerSecond: 2500000 })
    } catch (e) {
        console.error('Error starting recorder:', e)
        error.value = true
        return
    }
    const type = recordType.split(';')[0]
    recorder.ondataavailable = (ev) => { if (ev.data?.size) chunks.push(ev.data) }
    recorder.onstop = () => {
        const blob = new Blob(chunks, { type })
        chunks = []
        if (!blob.size) return
        count.value++
        emit('shot', new File([blob], 'video.' + (type === 'video/mp4' ? 'mp4' : 'webm'), { type }))
    }
    // In Stücken sammeln: bei einem Absturz des Recorders ist nicht alles weg
    recorder.start(1000)
    recording.value = true
    seconds.value = 0
    timer = setInterval(() => { seconds.value++ }, 1000)
}

function stopRecording() {
    if (!recording.value) return
    clearInterval(timer)
    recording.value = false
    if (recorder && recorder.state !== 'inactive') recorder.stop()
    recorder = null
}

onBeforeUnmount(stop)

async function shoot() {
    const el = video.value
    if (!el || !el.videoWidth) return

    const canvas = document.createElement('canvas')
    canvas.width = el.videoWidth
    canvas.height = el.videoHeight
    canvas.getContext('2d').drawImage(el, 0, 0)

    flash.value = true
    setTimeout(() => { flash.value = false }, FLASH_MS)

    const blob = await new Promise(resolve => canvas.toBlob(resolve, 'image/jpeg', FRAME_QUALITY))
    if (!blob) return
    count.value++
    emit('shot', new File([blob], 'foto.jpg', { type: 'image/jpeg' }))
}
</script>

<style scoped>
.order-camera {
    --order-camera-stage: #000; /* Hintergrund hinter dem Kamerabild, dafür gibt es kein Token */
    --order-camera-flash: #fff;
    display: flex;
    flex-direction: column;
    height: 100%;
}

.order-camera__stage {
    position: relative;
    flex: 1 1 auto;
    min-height: 0;
    background: var(--order-camera-stage);
}

.order-camera__video {
    width: 100%;
    height: 100%;
    object-fit: contain;
    display: block;
}

.order-camera__flash {
    position: absolute;
    inset: 0;
    background: var(--order-camera-flash);
    opacity: 0.7;
    pointer-events: none;
}

.order-camera__timer {
    position: absolute;
    top: var(--oserp-gap-lg);
    left: 50%;
    transform: translateX(-50%);
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap-xs) var(--oserp-gap);
    border-radius: var(--oserp-radius);
    background: rgba(0, 0, 0, 0.6);
    color: #fff;
    font-variant-numeric: tabular-nums;
}

.order-camera__dot {
    width: 10px;
    height: 10px;
    border-radius: 50%;
    background: rgb(var(--v-theme-error));
    animation: order-camera-blink 1s steps(2, start) infinite;
}

@keyframes order-camera-blink {
    to { visibility: hidden; }
}

.order-camera__middle {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: var(--oserp-gap-xs);
}

.order-camera__center {
    position: absolute;
    top: 50%;
    left: 50%;
    transform: translate(-50%, -50%);
}

.order-camera__error {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: var(--oserp-gap);
    width: min(90%, 420px);
    padding: var(--oserp-gap-lg);
    border-radius: var(--oserp-radius);
    background: var(--oserp-surface);
    text-align: center;
}

.order-camera__error p {
    margin: 0;
}

/* Auslöser rechts außen: am Tablet mit dem Daumen der rechten Hand erreichbar */
.order-camera__bar {
    display: grid;
    grid-template-columns: auto 1fr auto;
    align-items: center;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap) var(--oserp-gap-lg);
    background: var(--oserp-surface);
}

.order-camera__count {
    color: var(--oserp-text-muted);
    font-size: 0.875rem;
    text-align: center;
}
</style>
