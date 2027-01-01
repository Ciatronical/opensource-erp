<!-- src/features/ledwall/components/ledwall.media.library.vue -->
<!--
    Mediathek der LED-Anzeige: Bilder, GIF-Animationen und Videos hochladen und
    als Kacheln zeigen. Dateien lassen sich auch auf die Fläche ziehen.

    Zwei Verwendungen: als Karte auf der Seite (verwalten) und im Auswahldialog
    eines Bereichs (pick): dort wählt ein Klick auf die Kachel die Datei, eine
    frisch hochgeladene Datei wird sofort gewählt.
-->
<template>
    <div
        class="ledwall-media"
        :class="{ 'ledwall-media--drop': dragging }"
        @dragover.prevent="dragging = true"
        @dragleave.prevent="dragging = false"
        @drop.prevent="drop"
    >
        <div class="ledwall-media__bar">
            <v-btn color="primary" variant="tonal" size="small" :loading="uploading" @click="input.click()">
                <v-icon start size="small">mdi-upload</v-icon>{{ t('LedwallView.media.upload') }}
            </v-btn>
            <span class="ledwall-media__hint">{{ t('LedwallView.media.hint') }}</span>
            <input ref="input" type="file" accept="image/png,image/jpeg,image/gif,image/webp,image/bmp,video/*" multiple hidden @change="chosen" />
        </div>
        <v-progress-linear v-if="uploading" :model-value="progress * 100" color="primary" class="ledwall-media__progress" />

        <p v-if="!store.ledwall_files.length" class="ledwall-media__empty">{{ t('LedwallView.media.empty') }}</p>
        <div v-else class="ledwall-media__grid">
            <div
                v-for="ledwall_file in store.ledwall_files"
                :key="ledwall_file.id"
                class="ledwall-media__tile"
                :class="{ 'ledwall-media__tile--pick': pick, 'ledwall-media__tile--selected': pick && ledwall_file.id === selected }"
                @click="pick && emit('pick', ledwall_file)"
            >
                <div class="ledwall-media__thumb">
                    <img v-if="store.thumbnails[ledwall_file.id]" :src="store.thumbnails[ledwall_file.id]" :alt="ledwall_file.name" />
                    <v-icon v-else>{{ kindIcon(ledwall_file.kind) }}</v-icon>
                </div>
                <div class="ledwall-media__name" :title="ledwall_file.name">{{ ledwall_file.name }}</div>
                <div class="ledwall-media__meta">
                    <v-icon size="x-small">{{ kindIcon(ledwall_file.kind) }}</v-icon>
                    <span>{{ t('LedwallView.media.kind.' + ledwall_file.kind) }}</span>
                    <span>{{ ledwall_file.width }} × {{ ledwall_file.height }}</span>
                    <span v-if="ledwall_file.duration">{{ t('LedwallView.media.seconds', { n: Math.round(ledwall_file.duration) }) }}</span>
                    <v-spacer />
                    <v-btn
                        icon="mdi-delete-outline"
                        size="x-small"
                        variant="text"
                        color="error"
                        :title="t('LedwallView.media.delete')"
                        @click.stop="remove(ledwall_file)"
                    />
                </div>
            </div>
        </div>
    </div>
</template>

<script setup>
import { ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import Swal from 'sweetalert2'
import { error as errorToast, success } from '@/core/utils/toasts'
import { ledwallStore } from '@/features/ledwall/stores/ledwall.store'

const props = defineProps({
    // Auswahlmodus: Klick auf eine Kachel wählt die Datei
    pick: { type: Boolean, default: false },
    // ID der gewählten Datei (Auswahlmodus)
    selected: { type: Number, default: null },
})
const emit = defineEmits(['pick'])
const { t, te } = useI18n()
const store = ledwallStore()

const input = ref(null)
const dragging = ref(false)
const uploading = ref(false)
const progress = ref(0)

const kindIcon = kind => ({ image: 'mdi-image-outline', animation: 'mdi-animation-play-outline', video: 'mdi-video-outline' }[kind] || 'mdi-file-outline')

// Vorschaubilder holen, sobald Dateien dazukommen
watch(() => store.ledwall_files.map(ledwall_file => ledwall_file.id), ids => ids.forEach(id => store.thumbnail(id)), { immediate: true })

function chosen(event) {
    uploadFiles([...event.target.files])
    event.target.value = ''
}

function drop(event) {
    dragging.value = false
    uploadFiles([...(event.dataTransfer?.files || [])])
}

/**
 * Lädt Dateien nacheinander hoch; im Auswahlmodus wird die letzte sofort gewählt
 *
 * @param {File[]} files - gewählte oder hereingezogene Dateien
 */
async function uploadFiles(files) {
    if (!files.length || uploading.value) return
    uploading.value = true
    let ledwall_file_id = null
    try {
        for (const [index, file] of files.entries()) {
            progress.value = index / files.length
            ledwall_file_id = await store.upload(file, part => { progress.value = (index + part) / files.length })
        }
        success(t('LedwallView.media.uploaded', files.length))
        const ledwall_file = store.ledwall_files.find(entry => entry.id === ledwall_file_id)
        if (props.pick && ledwall_file) emit('pick', ledwall_file)
    } catch (e) {
        errorToast(e.code && te('LedwallView.errors.' + e.code) ? t('LedwallView.errors.' + e.code) : e.message)
    } finally {
        uploading.value = false
    }
}

/** Löscht eine Datei; wird sie auf einer Seite gezeigt, erst nach Rückfrage */
async function remove(ledwall_file) {
    if (ledwall_file.used) {
        const answer = await Swal.fire({
            icon: 'warning',
            title: t('LedwallView.media.deleteTitle', { name: ledwall_file.name }),
            text: t('LedwallView.media.deleteUsed'),
            showCancelButton: true,
            confirmButtonText: t('LedwallView.media.delete'),
            cancelButtonText: t('LedwallView.cancel'),
        })
        if (!answer.isConfirmed) return
    }
    try {
        await store.flush()
        await store.mutate('deleteLedwallFile', { id: ledwall_file.id })
        delete store.thumbnails[ledwall_file.id]
    } catch (e) {
        errorToast(e.message)
    }
}
</script>

<style scoped>
.ledwall-media {
    border: 1px dashed transparent;
    border-radius: var(--oserp-radius-sm);
}

.ledwall-media--drop {
    border-color: var(--oserp-primary);
    background: var(--oserp-primary-faint);
}

.ledwall-media__bar {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-sm);
}

.ledwall-media__hint,
.ledwall-media__empty,
.ledwall-media__meta {
    color: var(--oserp-text-muted);
}

.ledwall-media__progress,
.ledwall-media__empty,
.ledwall-media__grid {
    margin-top: var(--oserp-gap);
}

.ledwall-media__grid {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(15em, 1fr));
    gap: var(--oserp-gap);
}

.ledwall-media__tile {
    border: 1px solid var(--oserp-border-soft);
    border-radius: var(--oserp-radius-sm);
    overflow: hidden;
    background: var(--oserp-surface);
}

.ledwall-media__tile--pick {
    cursor: pointer;
}

.ledwall-media__tile--pick:hover,
.ledwall-media__tile--selected {
    border-color: var(--oserp-primary);
    box-shadow: 0 0 0 1px var(--oserp-primary);
}

/* Schwarz wie die ausgeschalteten Leuchtpunkte */
.ledwall-media__thumb {
    display: flex;
    align-items: center;
    justify-content: center;
    aspect-ratio: 10 / 3;
    background: #000;
    color: #bbb;
}

.ledwall-media__thumb img {
    display: block;
    width: 100%;
    height: 100%;
    object-fit: contain;
}

.ledwall-media__name {
    padding: var(--oserp-gap-xs) var(--oserp-gap-sm) 0;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
}

.ledwall-media__meta {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-xs);
    padding: 0 var(--oserp-gap-xs) var(--oserp-gap-xs) var(--oserp-gap-sm);
    font-size: 0.85em;
}
</style>
