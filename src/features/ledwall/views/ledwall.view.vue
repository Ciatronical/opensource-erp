<!-- src/features/ledwall/views/ledwall.view.vue -->
<!--
    LED-Anzeige (Erweiterung ledwall): Seiten der Leuchtreklame pflegen und auf
    die Steuerkarte senden.

    Aufbau von oben nach unten:
      Seitenkopf mit „Auf Anzeige senden“
      Karte zum Verbinden/Einrichten der Anzeige (nur bei Bedarf)
      Bildschirmfoto der laufenden Anzeige
      die Seiten in Abspielreihenfolge (ledwall.page.card.vue), jede mit Vorschau
      „Neue Seite“: Vorlagen als Kacheln
      Mediathek (ledwall.media.library.vue)
      Einstellungen der Anzeige (ledwall.device.card.vue)

    Eine Seite besteht aus Bereichen nebeneinander; jeder zeigt Text,
    Laufschrift, Bild, Animation, Video, Uhr, Countdown oder QR-Code.
    Änderungen speichern die Seiten-Karten von selbst. Auf die Anzeige gehen
    sie erst mit „Auf Anzeige senden“ — bis dahin steht im Kopf „Änderungen
    noch nicht gesendet“.

    Jedes Bildschirmfoto hält eine Laufschrift auf der Anzeige kurz an. Läuft
    eine, holt die Seite das Bild deshalb nur selten (screenshotIntervalMoving).
-->
<template>
    <NavbarView />
    <div class="ledwall">
        <page-header :title="t('LedwallView.title')" :subtitle="subtitle">
            <template v-if="ledwall_device">
                <v-chip v-if="ledwall_device.unsent_changes" size="small" color="warning" variant="tonal">
                    <v-icon start size="small">mdi-pencil-circle-outline</v-icon>{{ t('LedwallView.unsent') }}
                </v-chip>
                <v-chip v-else-if="ledwall_device.sent_at" size="small" color="success" variant="tonal" :title="t('LedwallView.sentAt', { time: formatDateTime(ledwall_device.sent_at, locale) })">
                    <v-icon start size="small">mdi-check-circle-outline</v-icon>{{ t('LedwallView.upToDate') }}
                </v-chip>
            </template>
            <template v-if="ledwall_device" #actions>
                <v-btn color="primary" :loading="sending" :disabled="!ledwall_pages.length" @click="send">
                    <v-icon start>mdi-send</v-icon>{{ t('LedwallView.send') }}
                </v-btn>
            </template>
        </page-header>

        <v-progress-linear v-if="!store.loaded" indeterminate />

        <!-- Mehrere Anzeigen: Auswahl -->
        <v-chip-group v-if="store.ledwall_devices.length > 1" v-model="ledwall_device_id" mandatory color="primary" class="ledwall__block">
            <v-chip v-for="device in store.ledwall_devices" :key="device.id" :value="device.id" variant="outlined">
                <v-icon start size="small">mdi-led-strip-variant</v-icon>{{ device.name }}
            </v-chip>
        </v-chip-group>

        <v-alert v-if="busy" type="warning" variant="tonal" closable class="ledwall__block" @click:close="busy = false">
            <div class="font-weight-medium">{{ t('LedwallView.busy.title') }}</div>
            <div>{{ t('LedwallView.busy.text') }}</div>
        </v-alert>

        <!-- Anzeige verbinden / einrichten -->
        <section-card
            v-if="store.loaded && (form || !ledwall_device)"
            :title="t(ledwall_device_form.id ? 'LedwallView.device.titleEdit' : 'LedwallView.device.titleNew')"
            icon="mdi-lan-connect"
            class="ledwall__block"
        >
            <p class="ledwall__hint">{{ t('LedwallView.device.intro') }}</p>
            <v-form ref="device_form" @submit.prevent="connectDevice">
                <v-row density="compact">
                    <v-col cols="12" sm="6">
                        <v-text-field
                            v-model="ledwall_device_form.name"
                            :label="t('LedwallView.device.name')"
                            :placeholder="t('LedwallView.device.namePlaceholder')"
                            :rules="[value => !!String(value || '').trim() || t('LedwallView.device.nameRequired')]"
                        />
                    </v-col>
                    <v-col cols="12" sm="6">
                        <v-text-field
                            v-model="ledwall_device_form.host"
                            :label="t('LedwallView.device.host')"
                            :placeholder="t('LedwallView.device.hostPlaceholder')"
                            :rules="[value => hostValid(value) || t('LedwallView.device.hostInvalid')]"
                        />
                    </v-col>
                </v-row>
                <div class="ledwall__form-actions">
                    <v-btn type="submit" color="primary" :loading="connecting">
                        <v-icon start>mdi-lan-connect</v-icon>{{ t('LedwallView.device.connect') }}
                    </v-btn>
                    <v-btn v-if="ledwall_device" variant="text" @click="form = false">{{ t('LedwallView.cancel') }}</v-btn>
                    <v-spacer />
                    <v-btn v-if="ledwall_device_form.id" variant="text" size="small" @click="editDevice(null)">
                        <v-icon start size="small">mdi-plus</v-icon>{{ t('LedwallView.device.another') }}
                    </v-btn>
                    <v-btn v-if="ledwall_device_form.id" variant="text" size="small" color="error" @click="removeDevice">
                        <v-icon start size="small">mdi-delete-outline</v-icon>{{ t('LedwallView.device.remove') }}
                    </v-btn>
                </div>
            </v-form>
        </section-card>

        <template v-if="ledwall_device">
            <!-- Was die Anzeige gerade zeigt -->
            <section-card :title="t('LedwallView.live.title')" icon="mdi-television-play" class="ledwall__block">
                <template v-if="screen_state === 'offline'" #actions>
                    <v-chip size="small" color="error" variant="tonal">
                        <v-icon start size="small">mdi-lan-disconnect</v-icon>{{ t('LedwallView.live.offline') }}
                    </v-chip>
                </template>
                <div class="ledwall__screen" :style="{ aspectRatio: ledwall_device.width + ' / ' + ledwall_device.height }">
                    <img v-if="screenshot" :src="screenshot" :alt="t('LedwallView.live.alt')" />
                    <span v-else class="ledwall__screen-note">
                        {{ t(screen_state === 'offline' ? 'LedwallView.live.offlineText' : 'LedwallView.live.waiting') }}
                    </span>
                </div>
                <p v-if="moving" class="ledwall__note">{{ t('LedwallView.live.movingNote', { n: screenshotIntervalMoving / 1000 }) }}</p>
            </section-card>

            <!-- Seiten -->
            <p class="ledwall__hint">{{ t(ledwall_pages.length ? 'LedwallView.pages.hint' : 'LedwallView.pages.empty') }}</p>
            <ledwall-page-card
                v-for="(ledwall_page, index) in ledwall_pages"
                :id="'ledwall-page-' + ledwall_page.id"
                :key="ledwall_page.id"
                :page="ledwall_page"
                :device="ledwall_device"
                :index="index"
                :count="ledwall_pages.length"
                :playing="playing_page_id === ledwall_page.id"
                class="ledwall__block"
                @move="step => movePage(index, step)"
                @sent="afterSend"
            />

            <!-- Neue Seite aus einer Vorlage -->
            <section-card :title="t('LedwallView.presets.title')" icon="mdi-plus-box-outline" class="ledwall__block">
                <p class="ledwall__hint">{{ t('LedwallView.presets.hint') }}</p>
                <div class="ledwall__presets">
                    <button v-for="preset in presets" :key="preset.key" type="button" class="ledwall__preset" :disabled="adding" @click="addPage(preset)">
                        <v-icon>{{ preset.icon }}</v-icon>
                        <span class="ledwall__preset-title">{{ t('LedwallView.presets.' + preset.key + '.title') }}</span>
                        <span class="ledwall__preset-text">{{ t('LedwallView.presets.' + preset.key + '.hint') }}</span>
                    </button>
                </div>
            </section-card>

            <!-- Mediathek -->
            <section-card :title="t('LedwallView.media.title')" icon="mdi-folder-image" class="ledwall__block">
                <ledwall-media-library />
            </section-card>

            <!-- Einstellungen der Anzeige -->
            <ledwall-device-card ref="device_card" :device="ledwall_device" class="ledwall__block" @edit="editDevice(ledwall_device)" @sent="afterSend" />
        </template>
    </div>
</template>

<script setup>
import { ref, reactive, computed, watch, nextTick, onMounted, onBeforeUnmount } from 'vue'
import { useI18n } from 'vue-i18n'
import Swal from 'sweetalert2'
import NavbarView from '@/core/components/navbar/navbar.view.vue'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import LedwallPageCard from '@/features/ledwall/components/ledwall.page.card.vue'
import LedwallMediaLibrary from '@/features/ledwall/components/ledwall.media.library.vue'
import LedwallDeviceCard from '@/features/ledwall/components/ledwall.device.card.vue'
import { success, error as errorToast } from '@/core/utils/toasts'
import { formatDateTime } from '@/core/utils/dateFormatter'
import { ledwallStore } from '@/features/ledwall/stores/ledwall.store'
import { pagePresets } from '@/features/ledwall/constants/ledwall.constants'

const { t, te, locale } = useI18n()
const store = ledwallStore()

// config
const screenshotInterval = 4000        // ms zwischen zwei Bildschirmfotos der Anzeige
const screenshotIntervalMoving = 20000 // dasselbe, wenn sich etwas bewegt: jedes Foto hält eine Laufschrift kurz an
const screenshotAfterSend = 1500       // ms, bis die Anzeige nach dem Senden das neue Programm zeigt

// ── Anzeige ──
const ledwall_device_id = ref(null)
const ledwall_device = computed(() => store.ledwall_devices.find(device => device.id === ledwall_device_id.value) || null)
const ledwall_pages = computed(() => ledwall_device.value?.ledwall_pages ?? [])
const subtitle = computed(() => ledwall_device.value
    ? `${ledwall_device.value.name} · ${ledwall_device.value.width} × ${ledwall_device.value.height}`
    : t('LedwallView.subtitle'))
const presets = computed(() => (ledwall_device.value ? pagePresets(ledwall_device.value, t) : []))

const form = ref(false)
const device_form = ref(null)
const device_card = ref(null)
const ledwall_device_form = reactive({ id: null, name: '', host: '' })
const connecting = ref(false)

/**
 * Prüft die Adresse der Anzeige: IPv4-Adresse oder Hostname, ohne Protokoll und Port
 *
 * @param {string} value - Eingabe
 * @returns {boolean}
 */
function hostValid(value) {
    const host = String(value || '').trim()
    const ipv4 = host.split('.')
    if (ipv4.length === 4 && ipv4.every(part => /^\d{1,3}$/.test(part) && Number(part) <= 255)) return true
    return host.length <= 253 && /[a-z]/i.test(host) && /^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*$/i.test(host)
}

/**
 * Öffnet die Karte zum Einrichten
 *
 * @param {Object|null} device - Anzeige zum Ändern, null = weitere Anzeige verbinden
 */
function editDevice(device) {
    Object.assign(ledwall_device_form, { id: device?.id ?? null, name: device?.name ?? '', host: device?.host ?? '' })
    form.value = true
    device_form.value?.resetValidation()
    window.scrollTo({ top: 0, behavior: 'smooth' })
}

/** Verbindet sich mit der Anzeige (Backend liest Modell und Grösse) und speichert sie */
async function connectDevice() {
    const { valid } = await device_form.value.validate()
    if (!valid) return
    connecting.value = true
    try {
        const known = new Set(store.ledwall_devices.map(device => device.id))
        await store.mutate('saveLedwallDevice', {
            id: ledwall_device_form.id,
            name: ledwall_device_form.name.trim(),
            host: ledwall_device_form.host.trim(),
        })
        const device = store.ledwall_devices.find(entry => entry.id === ledwall_device_form.id) || store.ledwall_devices.find(entry => !known.has(entry.id))
        if (device) {
            ledwall_device_id.value = device.id
            success(t('LedwallView.device.connected', { model: device.model, width: device.width, height: device.height }))
        }
        form.value = false
        loadScreenshot()
        device_card.value?.load()
    } catch (e) {
        fail(e)
    } finally {
        connecting.value = false
    }
}

/** Entfernt die Anzeige aus OSERP (nach Rückfrage) */
async function removeDevice() {
    const answer = await Swal.fire({
        icon: 'warning',
        title: t('LedwallView.device.removeTitle', { name: ledwall_device_form.name }),
        text: t('LedwallView.device.removeText'),
        showCancelButton: true,
        confirmButtonText: t('LedwallView.device.remove'),
        cancelButtonText: t('LedwallView.cancel'),
    })
    if (!answer.isConfirmed) return
    try {
        await store.flush()
        await store.mutate('deleteLedwallDevice', { id: ledwall_device_form.id })
        ledwall_device_id.value = store.ledwall_devices[0]?.id ?? null
        form.value = false
        success(t('LedwallView.device.removed'))
    } catch (e) {
        fail(e)
    }
}

// ── Seiten ──
const adding = ref(false)

// Bewegt sich etwas auf einer aktiven Seite? Dann das Bildschirmfoto nur selten holen
const moving = computed(() => ledwall_pages.value.some(ledwall_page => ledwall_page.active
    && ledwall_page.ledwall_areas.some(ledwall_area => ledwall_area.kind === 'text' && ledwall_area.motion !== 'none' && String(ledwall_area.text || '').trim())))

/** Legt eine Seite aus einer Vorlage am Ende an und blättert zu ihr */
async function addPage(preset) {
    adding.value = true
    try {
        await store.flush()
        const result = await store.mutate('saveLedwallPage', {
            ledwall_device_id: ledwall_device_id.value,
            name: t('LedwallView.presets.' + preset.key + '.title'),
            active: true,
            ...preset.page,
        })
        await nextTick()
        document.getElementById('ledwall-page-' + result.ledwall_page_id)?.scrollIntoView({ behavior: 'smooth', block: 'center' })
    } catch (e) {
        fail(e)
    } finally {
        adding.value = false
    }
}

/**
 * Verschiebt eine Seite in der Abspielreihenfolge
 *
 * @param {number} index - Stelle der Seite
 * @param {number} step - -1 nach oben, 1 nach unten
 */
async function movePage(index, step) {
    const ids = ledwall_pages.value.map(ledwall_page => ledwall_page.id)
    const [id] = ids.splice(index, 1)
    ids.splice(index + step, 0, id)
    try {
        await store.flush()
        await store.mutate('saveLedwallPageOrder', { ids })
    } catch (e) {
        fail(e)
    }
}

// ── Senden ──
const sending = ref(false)
const busy = ref(false)

/** Überträgt die aktiven Seiten auf die Anzeige */
async function send() {
    sending.value = true
    try {
        await store.flush()
        await store.mutate('sendLedwall', {
            ledwall_device_id: ledwall_device_id.value,
            locale: locale.value,
            labels: Object.fromEntries(['day', 'hour', 'minute', 'second'].map(unit => [unit, t('LedwallView.countdownUnits.' + unit)])),
        })
        busy.value = false
        success(t('LedwallView.sent'))
        afterSend()
    } catch (e) {
        fail(e)
    } finally {
        sending.value = false
    }
}

/** Nach jeder Übertragung: Bild der Anzeige und Zustand der Karte neu holen */
function afterSend() {
    setTimeout(loadScreenshot, screenshotAfterSend)
    device_card.value?.load()
}

/**
 * Zeigt einen Fehler: bekannte Kennungen in der Sprache des Benutzers, sonst die Meldung des Backends
 *
 * @param {Error} e - Fehler aus dem Store (code, message)
 */
function fail(e) {
    if (e.code === 'LEDWALL_BUSY') busy.value = true
    errorToast(e.code && te('LedwallView.errors.' + e.code) ? t('LedwallView.errors.' + e.code) : e.message)
}

// ── Bildschirmfoto der laufenden Anzeige ──
const screenshot = ref('')
const screen_state = ref('waiting') // waiting | online | offline
const playing_page_id = ref(null)   // Seite, die gerade auf der Anzeige läuft
let screenshot_running = false
let screenshot_timer = null
let unmounted = false

/** Holt das Bildschirmfoto in festem Abstand; bei Bewegung seltener */
function scheduleScreenshot() {
    if (unmounted) return
    screenshot_timer = setTimeout(async () => {
        await loadScreenshot()
        scheduleScreenshot()
    }, moving.value ? screenshotIntervalMoving : screenshotInterval)
}

async function loadScreenshot() {
    const id = ledwall_device_id.value
    if (!id || screenshot_running || sending.value || connecting.value || document.hidden) return
    screenshot_running = true
    try {
        const result = await store.call('getLedwallScreenshot', { ledwall_device_id: id })
        if (id !== ledwall_device_id.value) return
        screenshot.value = result.image
        playing_page_id.value = result.ledwall_page_id
        screen_state.value = 'online'
    } catch (e) {
        if (id !== ledwall_device_id.value) return
        screenshot.value = ''
        playing_page_id.value = null
        screen_state.value = 'offline'
    } finally {
        screenshot_running = false
    }
}

// Wechsel der Anzeige: Bildschirmfoto neu
watch(ledwall_device_id, () => {
    screenshot.value = ''
    playing_page_id.value = null
    screen_state.value = 'waiting'
    loadScreenshot()
})

onMounted(async () => {
    try {
        await store.load()
        ledwall_device_id.value = store.ledwall_devices[0]?.id ?? null
    } catch (e) {
        fail(e)
    }
    scheduleScreenshot()
})

onBeforeUnmount(() => {
    unmounted = true
    clearTimeout(screenshot_timer)
})
</script>

<style scoped>
.ledwall {
    padding: 0 var(--oserp-page-pad) var(--oserp-gap-xl);
}

.ledwall__block {
    margin-bottom: var(--oserp-gap);
}

.ledwall__hint {
    color: var(--oserp-text-muted);
    margin-bottom: var(--oserp-gap);
}

.ledwall__note {
    color: var(--oserp-text-muted);
    margin: var(--oserp-gap-sm) 0 0;
}

.ledwall__form-actions {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-sm);
    margin-top: var(--oserp-gap);
}

/* Die Fläche der Anzeige: schwarz wie die ausgeschalteten Leuchtpunkte, im Seitenverhältnis der Anzeige */
.ledwall__screen {
    display: flex;
    align-items: center;
    justify-content: center;
    width: 100%;
    background: #000;
    border-radius: var(--oserp-radius-sm);
    overflow: hidden;
}

.ledwall__screen img {
    display: block;
    width: 100%;
    height: 100%;
}

.ledwall__screen-note {
    color: #bbb;
    padding: var(--oserp-gap-sm);
    text-align: center;
}

/* Vorlagen als Kacheln */
.ledwall__presets {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(14em, 1fr));
    gap: var(--oserp-gap-sm);
}

.ledwall__preset {
    display: flex;
    flex-direction: column;
    align-items: flex-start;
    gap: var(--oserp-gap-xs);
    padding: var(--oserp-gap-sm) var(--oserp-gap);
    border: 1px solid var(--oserp-border-soft);
    border-radius: var(--oserp-radius-sm);
    background: var(--oserp-surface);
    color: inherit;
    text-align: left;
    cursor: pointer;
}

.ledwall__preset:hover:not(:disabled),
.ledwall__preset:focus-visible {
    border-color: var(--oserp-primary);
    background: var(--oserp-primary-faint);
}

.ledwall__preset:disabled {
    opacity: 0.5;
    cursor: default;
}

.ledwall__preset-title {
    font-weight: var(--oserp-section-title-weight);
}

.ledwall__preset-text {
    color: var(--oserp-text-muted);
    font-size: 0.9em;
}
</style>
