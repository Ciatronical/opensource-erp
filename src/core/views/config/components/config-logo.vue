<!-- src/core/views/config/components/config-logo.vue -->
<!-- Firmenlogo für Briefköpfe und Oberfläche: anzeigen, Ausschnitt wählen, entfernen -->
<template>
    <div class="config-logo">
        <img v-if="companyLogo" :src="companyLogo" :alt="t('companyLogo')" class="config-logo__image">
        <div v-else class="config-logo__image config-logo__image--empty">
            <v-icon size="32">mdi-image-outline</v-icon>
        </div>
        <div class="config-logo__buttons">
            <v-btn color="primary" variant="tonal" prepend-icon="mdi-image-plus" @click="dialogOpen = true">
                {{ t('selectImage') }}
            </v-btn>
            <v-btn v-if="companyLogo" variant="text" color="error" prepend-icon="mdi-delete-outline" @click="storeLogo('')">
                {{ t('deleteLogo') }}
            </v-btn>
        </div>

        <v-dialog v-model="dialogOpen" max-width="500" @after-leave="preview = false">
            <v-card :title="t('companyLogo')">
                <v-card-text>
                    <div v-if="preview" class="config-logo__crop">
                        <canvas
                            ref="canvas"
                            :width="WIDTH"
                            :height="HEIGHT"
                            class="config-logo__canvas"
                            @pointerdown="dragStart"
                            @pointermove="dragMove"
                            @pointerup="dragging = false"
                            @pointercancel="dragging = false"
                        />
                        <v-slider
                            v-model="scale"
                            :min="scaleMin"
                            :max="Math.max(3, scaleMin * 3)"
                            :step="0.01"
                            prepend-icon="mdi-magnify-minus"
                            append-icon="mdi-magnify-plus"
                            hide-details
                            class="config-logo__slider"
                            @update:model-value="draw"
                        />
                    </div>
                    <p v-else class="config-logo__hint">{{ t('logoHint') }}</p>
                    <v-file-input
                        accept="image/png, image/jpeg, image/webp"
                        :label="t('selectImage')"
                        variant="outlined"
                        density="compact"
                        hide-details
                        prepend-icon=""
                        prepend-inner-icon="mdi-camera"
                        @update:model-value="onFile"
                    />
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn @click="dialogOpen = false">{{ t('cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :disabled="!preview" @click="save">{{ t('saveLogo') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, nextTick, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import axios from 'axios'
import { oserpStore } from '@/core/stores/oserp.store.js'
import * as toasts from '@/core/utils/toasts.js'

const props = defineProps({
    /** defaults_oserp der Firmenkonfiguration */
    crmDefaults: { type: Object, required: true },
})

const { t } = useI18n()
const store = oserpStore()

// Größe des gespeicherten Logos in Pixeln
const WIDTH = 450
const HEIGHT = 90

const companyLogo = computed(() => store.getClientDefaultValue('company_logo', null))
const dialogOpen = ref(false)
const preview = ref(false)
const canvas = ref(null)
const scale = ref(1)
const scaleMin = ref(1)
const dragging = ref(false)
let image = null
let offset = { x: 0, y: 0 }

function onFile(files) {
    const file = Array.isArray(files) ? files[0] : files
    if (!file) { preview.value = false; return }
    const reader = new FileReader()
    reader.onload = (e) => {
        image = new Image()
        image.onload = () => {
            // Kleinster Maßstab, bei dem das Bild die Fläche ganz ausfüllt
            scaleMin.value = Math.ceil(Math.max(WIDTH / image.width, HEIGHT / image.height) * 100) / 100
            scale.value = scaleMin.value
            offset = { x: (WIDTH - image.width * scale.value) / 2, y: (HEIGHT - image.height * scale.value) / 2 }
            preview.value = true
            nextTick(draw)
        }
        image.src = e.target.result
    }
    reader.readAsDataURL(file)
}

function draw() {
    const context = canvas.value?.getContext('2d')
    if (!context || !image) return
    const width = image.width * scale.value
    const height = image.height * scale.value
    offset.x = Math.min(0, Math.max(WIDTH - width, offset.x))
    offset.y = Math.min(0, Math.max(HEIGHT - height, offset.y))
    context.clearRect(0, 0, WIDTH, HEIGHT)
    context.drawImage(image, offset.x, offset.y, width, height)
}

function dragStart(e) {
    dragging.value = true
    e.target.setPointerCapture(e.pointerId)
}

function dragMove(e) {
    if (!dragging.value) return
    // Die Vorschau kann auf schmalen Geräten verkleinert sein
    const ratio = WIDTH / e.target.getBoundingClientRect().width
    offset.x += e.movementX * ratio
    offset.y += e.movementY * ratio
    draw()
}

async function save() {
    await storeLogo(canvas.value.toDataURL('image/png'))
    dialogOpen.value = false
}

/** Speichert das Logo sofort; '' entfernt es */
async function storeLogo(value) {
    try {
        const { data } = await axios.post('/api/oserp_config/', { action: 'saveClientDefault', key: 'company_logo', value })
        if (!data.success) throw new Error(data.text)
        const config = store.session.company_config
        config.defaults_oserp = { ...config.defaults_oserp, company_logo: value }
        // Auch im Formular nachziehen, sonst schreibt das nächste Speichern das alte Logo zurück
        props.crmDefaults.company_logo = value
    } catch (e) {
        console.error('Firmenlogo speichern fehlgeschlagen:', e)
        toasts.error(t('saveError'))
    }
}
</script>

<style scoped>
.config-logo {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: var(--oserp-gap-lg);
}

.config-logo__image {
    height: 90px;
    width: 450px;
    max-width: 100%;
    min-width: 0;
    object-fit: contain;
    background: var(--oserp-paper);
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius);
}

.config-logo__image--empty {
    display: flex;
    align-items: center;
    justify-content: center;
    color: var(--oserp-text-muted);
    background: var(--oserp-surface-soft);
}

.config-logo__buttons {
    display: flex;
    flex-wrap: wrap;
    gap: var(--oserp-gap-sm);
}

.config-logo__crop {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: var(--oserp-gap);
    margin-bottom: var(--oserp-gap);
}

.config-logo__canvas {
    max-width: 100%;
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius);
    cursor: move;
    touch-action: none;
}

.config-logo__slider {
    width: 100%;
    max-width: 320px;
}

.config-logo__hint {
    margin: 0;
    padding: var(--oserp-gap-xl) 0;
    text-align: center;
    color: var(--oserp-text-muted);
}
</style>
