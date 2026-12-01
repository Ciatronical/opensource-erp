<!-- src/features/lxcars/components/order-images.send.dialog.vue -->
<!--
    Bilder und Videos eines Auftrags an den Kunden senden
    (docs/features/lxcars.md → Bilder und Videos am Auftrag)

    Ein Dialog für alle Wege: oben die Dateien zum An- und Abwählen, darunter
    der Weg (WhatsApp, Telegram, SMS, E-Mail), der Empfänger – vorbelegt aus
    dem Kunden des Auftrags – und der Begleittext. Nicht eingerichtete Wege
    sind ausgegraut. Dateien, die für den gewählten Weg zu groß sind, werden
    markiert, bevor gesendet wird; der Server prüft dasselbe noch einmal.

    Das Senden macht der Server (sendOrderMedia) – keine Datei wandert durch
    den Browser.
-->
<template>
    <v-dialog :model-value="modelValue" max-width="640" :fullscreen="display.smAndDown.value" scrollable @update:model-value="close">
        <v-card>
            <v-card-title class="d-flex align-center">
                <v-icon start>mdi-send</v-icon>
                {{ t('OrderImages.sendTitle') }}
                <v-spacer />
                <v-btn icon="mdi-close" size="small" variant="text" :disabled="sending" @click="close" />
            </v-card-title>
            <v-divider />

            <v-card-text class="order-send">
                <!-- Dateien -->
                <div class="order-send__head">
                    <span class="order-send__label">{{ t('OrderImages.sendSelected', { count: selectedIds.length, total: images.length }) }}</span>
                    <v-btn size="small" variant="text" @click="toggleAll">
                        {{ allSelected ? t('OrderImages.sendSelectNone') : t('OrderImages.sendSelectAll') }}
                    </v-btn>
                </div>
                <div class="order-send__grid">
                    <button
                        v-for="img in images"
                        :key="img.id"
                        type="button"
                        class="order-send__tile"
                        :class="{ 'order-send__tile--on': isSelected(img), 'order-send__tile--blocked': !!blockReason(img) }"
                        :title="blockReason(img) || img.caption || ''"
                        :aria-pressed="isSelected(img)"
                        @click="toggle(img)"
                    >
                        <img :src="carsStore.orderImageUrl(img, true)" alt="" loading="lazy" @error="$event.target.style.visibility = 'hidden'">
                        <v-icon v-if="img.media_type === 'video'" class="order-send__play" color="white">mdi-play-circle</v-icon>
                        <v-icon class="order-send__check" :color="isSelected(img) ? 'primary' : undefined">
                            {{ isSelected(img) ? 'mdi-check-circle' : 'mdi-checkbox-blank-circle-outline' }}
                        </v-icon>
                        <span v-if="blockReason(img)" class="order-send__blocked-note">
                            <v-icon size="x-small">mdi-alert</v-icon> {{ formatSize(img.filesize) }}
                        </span>
                    </button>
                </div>

                <!-- Weg -->
                <div class="order-send__label order-send__label--gap">{{ t('OrderImages.sendChannel') }}</div>
                <v-progress-linear v-if="loading" indeterminate height="2" />
                <div v-else class="order-send__channels">
                    <v-btn
                        v-for="c in CHANNELS"
                        :key="c.value"
                        :variant="channel === c.value ? 'flat' : 'outlined'"
                        :color="channel === c.value ? 'primary' : undefined"
                        :prepend-icon="c.icon"
                        :disabled="!channelReady(c.value) || sending"
                        :title="channelHint(c.value)"
                        @click="channel = c.value"
                    >
                        {{ t(c.label) }}
                    </v-btn>
                </div>
                <v-alert v-if="!loading && !anyChannel" type="info" variant="tonal" density="compact" class="order-send__note">
                    {{ t('OrderImages.sendNoChannel') }}
                </v-alert>

                <template v-if="channel">
                    <!-- Empfänger -->
                    <v-combobox
                        v-if="channel !== 'telegram'"
                        v-model="recipient"
                        :items="recipientItems"
                        item-title="title"
                        item-value="value"
                        :return-object="false"
                        :label="channel === 'email' ? t('OrderImages.sendEmailAddress') : t('OrderImages.sendPhone')"
                        :prepend-inner-icon="channel === 'email' ? 'mdi-email-outline' : 'mdi-phone-outline'"
                        :error-messages="recipientError"
                        :hint="options?.customer_name || ''"
                        persistent-hint
                        variant="outlined"
                        density="compact"
                        class="order-send__field"
                    />
                    <div v-else class="order-send__telegram">
                        <v-icon size="small" class="mr-1">mdi-account-check-outline</v-icon>
                        {{ t('OrderImages.sendTelegramTo', { name: options?.customer_name || '' }) }}
                    </div>

                    <v-text-field
                        v-if="channel === 'email'"
                        v-model="subject"
                        :label="t('OrderImages.sendSubject')"
                        variant="outlined"
                        density="compact"
                        hide-details
                        class="order-send__field"
                    />
                    <v-textarea
                        v-model="message"
                        :label="t('OrderImages.sendMessage')"
                        variant="outlined"
                        density="compact"
                        rows="2"
                        auto-grow
                        hide-details
                        class="order-send__field"
                    />

                    <!-- Was der Empfänger bekommt -->
                    <p class="order-send__note order-send__note--muted">
                        <v-icon size="small" class="mr-1">mdi-information-outline</v-icon>{{ channelNote }}
                    </p>
                    <v-alert v-if="blockedSelected.length" type="warning" variant="tonal" density="compact" class="order-send__note">
                        {{ t('OrderImages.sendTooLarge', { count: blockedSelected.length }) }}
                        <template #append>
                            <v-btn size="small" variant="text" @click="dropBlocked">{{ t('OrderImages.sendDropTooLarge') }}</v-btn>
                        </template>
                    </v-alert>
                    <v-alert v-if="processingSelected" type="info" variant="tonal" density="compact" class="order-send__note">
                        {{ t('OrderImages.sendProcessing') }}
                    </v-alert>
                </template>
            </v-card-text>

            <v-divider />
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" :disabled="sending" @click="close">{{ t('OrderImages.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" prepend-icon="mdi-send" :loading="sending" :disabled="!canSend" @click="send">
                    {{ t('OrderImages.sendNow', { count: selectedIds.length }) }}
                </v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { ref, computed, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { useDisplay } from 'vuetify'
import { lxcarsStore } from '@/features/lxcars/stores/lxcars.store.js'
import * as toast from '@/core/utils/toasts.js'

const props = defineProps({
    modelValue: { type: Boolean, default: false },
    oeId: { type: [Number, String], default: null },
    /** Alle Bilder und Videos des Auftrags */
    images: { type: Array, default: () => [] },
    /** Vorauswahl beim Öffnen (IDs); leer = alle, solange es wenige sind */
    preselect: { type: Array, default: () => [] },
})
const emit = defineEmits(['update:modelValue', 'sent'])

const { t } = useI18n()
const display = useDisplay()
const carsStore = lxcarsStore()

const CHANNELS = [
    { value: 'whatsapp', icon: 'mdi-whatsapp', label: 'OrderImages.channelWhatsapp' },
    { value: 'telegram', icon: 'mdi-send-circle-outline', label: 'OrderImages.channelTelegram' },
    { value: 'email', icon: 'mdi-email-outline', label: 'OrderImages.channelEmail' },
    { value: 'sms', icon: 'mdi-message-text-outline', label: 'OrderImages.channelSms' },
]
/** Bis zu so vielen Dateien ist beim Öffnen alles angewählt; darüber wählt der Benutzer selbst */
const PRESELECT_ALL_MAX = 6
/** Zuletzt benutzter Weg, damit er beim nächsten Mal vorgewählt ist */
const LAST_CHANNEL_KEY = 'oserp.orderImages.sendChannel'

const options = ref(null)
const loading = ref(false)
const sending = ref(false)
const selectedIds = ref([])
const channel = ref('')
const recipient = ref('')
const subject = ref('')
const message = ref('')

// ===== Auswahl =====

const allSelected = computed(() => props.images.length > 0 && selectedIds.value.length === props.images.length)

function isSelected(img) {
    return selectedIds.value.includes(img.id)
}

function toggle(img) {
    selectedIds.value = isSelected(img) ? selectedIds.value.filter(id => id !== img.id) : [...selectedIds.value, img.id]
}

function toggleAll() {
    selectedIds.value = allSelected.value ? [] : props.images.map(img => img.id)
}

function formatSize(bytes) {
    const mb = (Number(bytes) || 0) / 1048576
    return t('OrderImages.sizeMb', { size: mb >= 10 ? Math.round(mb) : mb.toFixed(1) })
}

// ===== Wege =====

function channelReady(value) {
    if (!options.value?.channels?.[value]) return false
    // Telegram geht nur an Kunden, die den Bot schon mit ihrem Konto verknüpft haben
    return value !== 'telegram' || !!options.value.telegram_chat_id
}

function channelHint(value) {
    if (channelReady(value)) return ''
    return options.value?.channels?.[value] ? t('OrderImages.sendTelegramNotLinked') : t('OrderImages.sendChannelOff')
}

const anyChannel = computed(() => CHANNELS.some(c => channelReady(c.value)))

/** Grenze des gewählten Wegs für diese Datei in Bytes; 0 = keine */
function limitFor(img) {
    return options.value?.limits?.[channel.value]?.[img.media_type] || 0
}

/** Warum die Datei auf dem gewählten Weg nicht geht ('' = geht) */
function blockReason(img) {
    const limit = limitFor(img)
    if (!limit || !(Number(img.filesize) > limit)) return ''
    return t('OrderImages.sendTileTooLarge', { size: formatSize(img.filesize), limit: formatSize(limit) })
}

const selectedImages = computed(() => props.images.filter(isSelected))
const blockedSelected = computed(() => selectedImages.value.filter(img => blockReason(img)))
const processingSelected = computed(() => selectedImages.value.some(img => img.processing))

function dropBlocked() {
    const blocked = new Set(blockedSelected.value.map(img => img.id))
    selectedIds.value = selectedIds.value.filter(id => !blocked.has(id))
}

const channelNote = computed(() => {
    const count = selectedIds.value.length
    if (channel.value === 'sms') return t('OrderImages.sendNoteSms', { count, days: options.value?.sms_link_days || '' })
    if (channel.value === 'email') return t('OrderImages.sendNoteEmail')
    return t('OrderImages.sendNoteChat')
})

// ===== Empfänger =====

const recipientItems = computed(() => {
    const list = channel.value === 'email' ? options.value?.emails : options.value?.phones
    return (list || []).map(item => ({ value: item.value, title: item.label ? item.value + ' · ' + item.label : item.value }))
})

const recipientValid = computed(() => {
    const value = (recipient.value || '').trim()
    if (channel.value === 'telegram') return true
    if (channel.value === 'email') return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value)
    return /^\+?[\d\s/()-]+$/.test(value) && value.replace(/\D/g, '').length >= 6
})

const recipientError = computed(() => {
    if (!(recipient.value || '').trim() || recipientValid.value) return ''
    return channel.value === 'email' ? t('OrderImages.sendInvalidEmail') : t('OrderImages.sendInvalidPhone')
})

// Beim Wechsel des Wegs den passenden ersten Empfänger vorschlagen
watch(channel, (value) => {
    if (!value) return
    recipient.value = recipientItems.value[0]?.value || ''
    try { localStorage.setItem(LAST_CHANNEL_KEY, value) } catch { /* privater Modus */ }
})

const canSend = computed(() =>
    !!channel.value && selectedIds.value.length > 0 && recipientValid.value
    && !blockedSelected.value.length && !sending.value
)

// ===== Öffnen, Senden =====

watch(() => props.modelValue, async (open) => {
    if (!open) return
    const ids = props.images.map(img => img.id)
    selectedIds.value = props.preselect.length
        ? props.preselect.filter(id => ids.includes(id))
        : (ids.length <= PRESELECT_ALL_MAX ? ids : [])
    channel.value = ''
    recipient.value = ''
    options.value = null
    loading.value = true
    try {
        options.value = await carsStore.getOrderMediaSendOptions(Number(props.oeId))
        const vehicle = options.value.plate || options.value.ordnumber || ''
        subject.value = t('OrderImages.sendDefaultSubject', { vehicle })
        message.value = t('OrderImages.sendDefaultMessage', { vehicle })
        let last = ''
        try { last = localStorage.getItem(LAST_CHANNEL_KEY) || '' } catch { /* privater Modus */ }
        channel.value = channelReady(last) ? last : (CHANNELS.find(c => channelReady(c.value))?.value || '')
    } catch (e) {
        toast.error(t('OrderImages.sendFailed'), { text: typeof e?.code === 'string' ? e.code : '' })
    } finally {
        loading.value = false
    }
})

function close() {
    if (!sending.value) emit('update:modelValue', false)
}

async function send() {
    if (!canSend.value) return
    sending.value = true
    try {
        const result = await carsStore.sendOrderMedia({
            oe_id: Number(props.oeId),
            ids: selectedIds.value,
            channel: channel.value,
            to: channel.value === 'telegram' ? '' : recipient.value.trim(),
            subject: subject.value.trim(),
            message: message.value.trim(),
        })
        if (result.failed?.length) {
            toast.warning(t('OrderImages.sendPartial', { sent: result.sent, failed: result.failed.length }), { text: result.failed[0].error || '' })
        } else {
            toast.success(t('OrderImages.sendSuccess', { count: result.sent }))
        }
        emit('sent', result)
        emit('update:modelValue', false)
    } catch (e) {
        toast.error(t('OrderImages.sendFailed'), { text: typeof e?.code === 'string' ? e.code : '' })
    } finally {
        sending.value = false
    }
}
</script>

<style scoped>
.order-send {
    padding-top: var(--oserp-gap);
}

.order-send__head {
    display: flex;
    align-items: center;
    justify-content: space-between;
}

.order-send__label {
    font-size: 0.8125rem;
    font-weight: 600;
    color: var(--oserp-text-muted);
}

.order-send__label--gap {
    margin: var(--oserp-gap-lg) 0 var(--oserp-gap-sm);
}

.order-send__grid {
    --order-send-tile: 84px; /* Kachelbreite, dafür gibt es kein Token */
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(var(--order-send-tile), 1fr));
    gap: var(--oserp-gap-sm);
    max-height: 200px;
    overflow-y: auto;
    padding: 2px;
}

.order-send__tile {
    position: relative;
    aspect-ratio: 1;
    padding: 0;
    border: 2px solid var(--oserp-border-soft);
    border-radius: var(--oserp-radius-sm);
    overflow: hidden;
    background: var(--oserp-surface-soft);
    cursor: pointer;
    opacity: 0.55;
}

.order-send__tile--on {
    border-color: var(--oserp-primary);
    opacity: 1;
}

.order-send__tile--blocked.order-send__tile--on {
    border-color: rgb(var(--v-theme-warning));
}

.order-send__tile img {
    width: 100%;
    height: 100%;
    object-fit: cover;
    display: block;
}

.order-send__check {
    position: absolute;
    top: 2px;
    right: 2px;
    background: var(--oserp-surface);
    border-radius: 50%;
}

.order-send__play {
    position: absolute;
    left: 50%;
    top: 50%;
    transform: translate(-50%, -50%);
    filter: drop-shadow(0 0 3px rgba(0, 0, 0, 0.7));
}

.order-send__blocked-note {
    position: absolute;
    left: 0;
    right: 0;
    bottom: 0;
    font-size: 0.6875rem;
    padding: 1px var(--oserp-gap-xs);
    background: rgb(var(--v-theme-warning));
    color: rgb(var(--v-theme-on-warning));
}

.order-send__channels {
    display: flex;
    flex-wrap: wrap;
    gap: var(--oserp-gap-sm);
}

.order-send__field {
    margin-top: var(--oserp-gap);
}

.order-send__telegram {
    margin-top: var(--oserp-gap);
    font-size: 0.875rem;
}

.order-send__note {
    margin: var(--oserp-gap) 0 0;
}

.order-send__note--muted {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}
</style>
