<!-- src/features/ledwall/views/ledwall.view.vue -->
<!--
    LED-Anzeige (Erweiterung ledwall): Texte der Leuchtreklame pflegen und auf
    die Steuerkarte senden.

    Aufbau von oben nach unten: Seitenkopf mit „Auf Anzeige senden“, Karte zum
    Verbinden/Einrichten der Anzeige, Bildschirmfoto der laufenden Anzeige,
    Texte. Jeder Text ist eine Seite; die Vorschau darunter ist genau das Bild,
    das die Karte bekommt (backend/api/ledwall/text_image.class.php). Ein Text
    mit Laufschrift ist ein einzeiliges Band, das von rechts nach links
    durchläuft — die Vorschau lässt es im Tempo der Anzeige laufen.

    Jedes Bildschirmfoto hält eine Laufschrift auf der Anzeige kurz an. Läuft
    eine, holt die Seite das Bild deshalb nur selten (screenshotIntervalScroll).

    Änderungen an Texten speichert die Seite von selbst. Auf die Anzeige gehen
    sie erst mit „Auf Anzeige senden“ — bis dahin steht im Kopf „Änderungen
    noch nicht gesendet“.

    Die Zeilen der Texte (ledwall_texts) sind eine Arbeitskopie des Stores: der
    Store wird nach jedem Speichern vom Backend ersetzt, die Zeilen bleiben
    dieselben Objekte, damit das Tippen nicht überschrieben wird.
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
                <v-btn variant="tonal" size="small" @click="editDevice(ledwall_device)">
                    <v-icon start size="small">mdi-cog-outline</v-icon>{{ t('LedwallView.setup') }}
                </v-btn>
                <v-btn color="primary" :loading="sending" :disabled="!sendable" @click="send">
                    <v-icon start>mdi-send</v-icon>{{ t('LedwallView.send') }}
                </v-btn>
            </template>
        </page-header>

        <v-progress-linear v-if="!store.loaded" indeterminate />

        <!-- Mehrere Anzeigen: Auswahl -->
        <v-chip-group v-if="store.ledwall_devices.length > 1" v-model="ledwall_device_id" mandatory color="primary" class="ledwall__devices">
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
                    <v-btn v-if="ledwall_device" variant="text" @click="form = false">{{ t('LedwallView.device.cancel') }}</v-btn>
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
                <div class="ledwall__screen" :style="screen_style">
                    <img v-if="screenshot" :src="screenshot" :alt="t('LedwallView.live.alt')" />
                    <span v-else class="ledwall__screen-note">
                        {{ t(screen_state === 'offline' ? 'LedwallView.live.offlineText' : 'LedwallView.live.waiting') }}
                    </span>
                </div>
                <p v-if="scrolling" class="ledwall__note ledwall__note--block">{{ t('LedwallView.live.scrollNote', { n: screenshotIntervalScroll / 1000 }) }}</p>
            </section-card>

            <!-- Texte -->
            <section-card :title="t('LedwallView.texts.title')" icon="mdi-format-text" class="ledwall__block">
                <template #actions>
                    <v-btn size="small" variant="tonal" :loading="adding" @click="addText">
                        <v-icon start size="small">mdi-plus</v-icon>{{ t('LedwallView.texts.add') }}
                    </v-btn>
                </template>
                <p class="ledwall__hint">{{ t(ledwall_texts.length ? 'LedwallView.texts.hint' : 'LedwallView.texts.empty') }}</p>

                <div
                    v-for="(ledwall_text, index) in ledwall_texts"
                    :key="ledwall_text.id"
                    class="ledwall__text"
                    :class="{ 'ledwall__text--inactive': !ledwall_text.active }"
                >
                    <div class="ledwall__screen" :class="{ 'ledwall__screen--scroll': previews[ledwall_text.id]?.seconds }" :style="screen_style">
                        <img
                            v-if="previews[ledwall_text.id]?.image"
                            :src="previews[ledwall_text.id].image"
                            :class="{ 'ledwall__marquee': previews[ledwall_text.id].seconds }"
                            :style="previews[ledwall_text.id].seconds ? { animationDuration: previews[ledwall_text.id].seconds + 's' } : null"
                            :alt="t('LedwallView.texts.previewAlt', { n: index + 1 })"
                        />
                    </div>
                    <div class="ledwall__controls">
                        <v-textarea
                            :ref="element => setTextField(ledwall_text.id, element)"
                            v-model="ledwall_text.text"
                            :label="t('LedwallView.texts.text', { n: index + 1 })"
                            rows="1"
                            auto-grow
                            class="ledwall__input"
                            @update:model-value="changed(ledwall_text)"
                        />
                        <label class="ledwall__color" :title="t('LedwallView.texts.color')" :style="{ background: ledwall_text.color }">
                            <input v-model="ledwall_text.color" type="color" :aria-label="t('LedwallView.texts.color')" @input="changed(ledwall_text)" />
                        </label>
                        <v-btn
                            icon="mdi-format-bold"
                            size="small"
                            :variant="ledwall_text.bold ? 'tonal' : 'text'"
                            :color="ledwall_text.bold ? 'primary' : undefined"
                            :title="t('LedwallView.texts.bold')"
                            @click="ledwall_text.bold = !ledwall_text.bold; changed(ledwall_text)"
                        />
                        <v-btn
                            size="small"
                            :variant="ledwall_text.scroll ? 'tonal' : 'text'"
                            :color="ledwall_text.scroll ? 'primary' : undefined"
                            :title="t('LedwallView.texts.scrollHint')"
                            @click="ledwall_text.scroll = !ledwall_text.scroll; changed(ledwall_text)"
                        >
                            <v-icon start size="small">mdi-transfer-left</v-icon>{{ t('LedwallView.texts.scroll') }}
                        </v-btn>
                        <v-btn-toggle v-if="!ledwall_text.scroll" v-model="ledwall_text.align" mandatory density="compact" variant="outlined" divided color="primary" @update:model-value="changed(ledwall_text)">
                            <v-btn value="left" size="small" icon="mdi-format-align-left" :title="t('LedwallView.texts.alignLeft')" />
                            <v-btn value="center" size="small" icon="mdi-format-align-center" :title="t('LedwallView.texts.alignCenter')" />
                            <v-btn value="right" size="small" icon="mdi-format-align-right" :title="t('LedwallView.texts.alignRight')" />
                        </v-btn-toggle>
                        <v-text-field
                            v-model="ledwall_text.font_size"
                            type="number"
                            min="6"
                            :max="ledwall_device.height"
                            :label="t('LedwallView.texts.fontSize')"
                            :placeholder="t('LedwallView.texts.fontSizeAuto')"
                            persistent-placeholder
                            :title="t('LedwallView.texts.fontSizeHint')"
                            class="ledwall__number"
                            @update:model-value="changed(ledwall_text)"
                        />
                        <template v-if="ledwall_text.scroll">
                            <v-slider
                                v-model="ledwall_text.scroll_speed"
                                :min="scrollSpeedMin"
                                :max="scrollSpeedMax"
                                step="1"
                                show-ticks="always"
                                tick-size="2"
                                color="primary"
                                density="compact"
                                hide-details
                                prepend-icon="mdi-tortoise"
                                append-icon="mdi-rabbit"
                                class="ledwall__speed"
                                :title="t('LedwallView.texts.scrollSpeed')"
                                :aria-label="t('LedwallView.texts.scrollSpeed')"
                                @update:model-value="changed(ledwall_text)"
                            />
                            <span v-if="previews[ledwall_text.id]?.seconds" class="ledwall__note">
                                {{ t('LedwallView.texts.scrollSeconds', { n: Math.round(previews[ledwall_text.id].seconds) }) }}
                            </span>
                        </template>
                        <v-text-field
                            v-else
                            v-model="ledwall_text.hold_seconds"
                            type="number"
                            min="1"
                            :label="t('LedwallView.texts.holdSeconds')"
                            :suffix="t('LedwallView.texts.seconds')"
                            class="ledwall__number"
                            @update:model-value="changed(ledwall_text)"
                        />
                        <v-switch
                            v-model="ledwall_text.active"
                            :label="t('LedwallView.texts.active')"
                            color="primary"
                            density="compact"
                            hide-details
                            class="ledwall__switch"
                            @update:model-value="changed(ledwall_text)"
                        />
                        <div class="ledwall__row-actions">
                            <v-btn icon="mdi-arrow-up" size="small" variant="text" :disabled="index === 0" :title="t('LedwallView.texts.up')" @click="moveText(index, -1)" />
                            <v-btn icon="mdi-arrow-down" size="small" variant="text" :disabled="index === ledwall_texts.length - 1" :title="t('LedwallView.texts.down')" @click="moveText(index, 1)" />
                            <v-btn icon="mdi-delete-outline" size="small" variant="text" color="error" :title="t('LedwallView.texts.delete')" @click="deleteText(ledwall_text)" />
                        </div>
                    </div>
                </div>
            </section-card>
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
import { success, error as errorToast } from '@/core/utils/toasts'
import { formatDateTime } from '@/core/utils/dateFormatter'
import { ledwallStore } from '@/features/ledwall/stores/ledwall.store'

const { t, te, locale } = useI18n()
const store = ledwallStore()

// config
const saveDelay = 700          // ms nach der letzten Eingabe bis zum Speichern
const previewDelay = 300       // ms nach der letzten Eingabe bis zur neuen Vorschau
const screenshotInterval = 4000 // ms zwischen zwei Bildschirmfotos der Anzeige
const screenshotIntervalScroll = 20000 // dasselbe bei Laufschrift: jedes Foto hält sie auf der Anzeige kurz an
const scrollSpeedMin = 1       // Tempo der Laufschrift: langsam …
const scrollSpeedMax = 5       // … bis schnell (ledwall_texts.scroll_speed)
const screenshotAfterSend = 1500 // ms, bis die Anzeige nach dem Senden das neue Programm zeigt
const holdSecondsMax = 3600

// ── Anzeige ──
const ledwall_device_id = ref(null)
const ledwall_device = computed(() => store.ledwall_devices.find(device => device.id === ledwall_device_id.value) || null)
const subtitle = computed(() => ledwall_device.value
    ? `${ledwall_device.value.name} · ${ledwall_device.value.width} × ${ledwall_device.value.height}`
    : t('LedwallView.subtitle'))
const screen_style = computed(() => ({ aspectRatio: `${ledwall_device.value?.width || 1} / ${ledwall_device.value?.height || 1}` }))

const form = ref(false)
const device_form = ref(null)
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
}

/** Verbindet sich mit der Anzeige (Backend liest Modell und Grösse) und speichert sie */
async function connectDevice() {
    const { valid } = await device_form.value.validate()
    if (!valid) return
    connecting.value = true
    try {
        const known = new Set(store.ledwall_devices.map(device => device.id))
        const ledwall_devices = await mutate('saveLedwallDevice', {
            id: ledwall_device_form.id,
            name: ledwall_device_form.name.trim(),
            host: ledwall_device_form.host.trim(),
        })
        const device = ledwall_devices.find(entry => entry.id === ledwall_device_form.id) || ledwall_devices.find(entry => !known.has(entry.id))
        if (device) {
            ledwall_device_id.value = device.id
            success(t('LedwallView.device.connected', { model: device.model, width: device.width, height: device.height }))
        }
        form.value = false
        loadScreenshot()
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
        cancelButtonText: t('LedwallView.device.cancel'),
    })
    if (!answer.isConfirmed) return
    try {
        await flush()
        const ledwall_devices = await mutate('deleteLedwallDevice', { id: ledwall_device_form.id })
        ledwall_device_id.value = ledwall_devices[0]?.id ?? null
        form.value = false
        success(t('LedwallView.device.removed'))
    } catch (e) {
        fail(e)
    }
}

// ── Texte ──
const ledwall_texts = ref([])   // Arbeitskopie der Texte der gewählten Anzeige
const previews = reactive({})   // Text-ID → Vorschau { image (data-URL), bei Laufschrift seconds (Dauer eines Durchlaufs) }
const adding = ref(false)
const text_fields = new Map()   // Text-ID → Eingabefeld (für den Fokus nach „Text hinzufügen“)
const pending_saves = new Map() // Text-ID → { timer, ledwall_text }
const preview_timers = new Map()
const preview_requests = new Map()

// Läuft (nach dem Senden) eine Laufschrift? Dann das Bildschirmfoto nur selten holen
const scrolling = computed(() => ledwall_texts.value.some(ledwall_text => ledwall_text.active && ledwall_text.scroll && String(ledwall_text.text || '').trim()))
const sendable = computed(() => ledwall_texts.value.some(ledwall_text => ledwall_text.active && String(ledwall_text.text || '').trim()))

function setTextField(id, element) {
    if (element) text_fields.set(id, element)
    else text_fields.delete(id)
}

/**
 * Gleicht die Arbeitskopie mit dem Store ab: Reihenfolge, neue und gelöschte Texte.
 * Vorhandene Zeilen bleiben dieselben Objekte, laufende Eingaben gehen nicht verloren.
 */
function syncTexts() {
    const rows = new Map(ledwall_texts.value.map(ledwall_text => [ledwall_text.id, ledwall_text]))
    ledwall_texts.value = (ledwall_device.value?.ledwall_texts ?? []).map(ledwall_text => rows.get(ledwall_text.id) || { ...ledwall_text })
    for (const ledwall_text of ledwall_texts.value) {
        if (!(ledwall_text.id in previews)) loadPreview(ledwall_text)
    }
}

/**
 * Was vom Text gespeichert wird (Zahlen bereinigt)
 *
 * @param {Object} ledwall_text - Zeile der Arbeitskopie
 * @returns {Object} Parameter für saveLedwallText
 */
function textPayload(ledwall_text) {
    const font_size = parseInt(ledwall_text.font_size, 10)
    const hold_seconds = parseInt(ledwall_text.hold_seconds, 10)
    return {
        id: ledwall_text.id,
        text: ledwall_text.text ?? '',
        color: ledwall_text.color,
        bold: !!ledwall_text.bold,
        align: ledwall_text.align,
        font_size: font_size >= 6 ? Math.min(font_size, ledwall_device.value?.height || font_size) : null,
        hold_seconds: hold_seconds >= 1 ? Math.min(hold_seconds, holdSecondsMax) : 1,
        scroll: !!ledwall_text.scroll,
        scroll_speed: Math.min(scrollSpeedMax, Math.max(scrollSpeedMin, parseInt(ledwall_text.scroll_speed, 10) || scrollSpeedMin)),
        active: !!ledwall_text.active,
    }
}

/** Nach einer Eingabe: Vorschau erneuern und (verzögert) speichern */
function changed(ledwall_text) {
    clearTimeout(preview_timers.get(ledwall_text.id))
    preview_timers.set(ledwall_text.id, setTimeout(() => loadPreview(ledwall_text), previewDelay))
    clearTimeout(pending_saves.get(ledwall_text.id)?.timer)
    pending_saves.set(ledwall_text.id, {
        ledwall_text,
        timer: setTimeout(() => {
            pending_saves.delete(ledwall_text.id)
            mutate('saveLedwallText', textPayload(ledwall_text)).catch(fail)
        }, saveDelay),
    })
}

/** Holt die Vorschau eines Textes; überholte Antworten werden verworfen */
async function loadPreview(ledwall_text) {
    const device = ledwall_device.value
    if (!device) return
    const request = (preview_requests.get(ledwall_text.id) || 0) + 1
    preview_requests.set(ledwall_text.id, request)
    const { text, color, bold, align, font_size, scroll, scroll_speed } = textPayload(ledwall_text)
    try {
        const result = await store.call('getLedwallTextPreview', { text, color, bold, align, font_size, scroll, scroll_speed, width: device.width, height: device.height })
        if (preview_requests.get(ledwall_text.id) === request) previews[ledwall_text.id] = result
    } catch (e) {
        if (preview_requests.get(ledwall_text.id) === request) previews[ledwall_text.id] = { image: '' }
    }
}

/** Legt einen leeren Text am Ende an und setzt den Cursor hinein */
async function addText() {
    adding.value = true
    try {
        await flush()
        const known = new Set(ledwall_texts.value.map(ledwall_text => ledwall_text.id))
        await mutate('saveLedwallText', { ledwall_device_id: ledwall_device_id.value, text: '' })
        syncTexts()
        const added = ledwall_texts.value.find(ledwall_text => !known.has(ledwall_text.id))
        await nextTick()
        if (added) text_fields.get(added.id)?.focus()
    } catch (e) {
        fail(e)
    } finally {
        adding.value = false
    }
}

async function deleteText(ledwall_text) {
    clearTimeout(pending_saves.get(ledwall_text.id)?.timer)
    pending_saves.delete(ledwall_text.id)
    try {
        await mutate('deleteLedwallText', { id: ledwall_text.id })
        delete previews[ledwall_text.id]
        syncTexts()
    } catch (e) {
        fail(e)
    }
}

/**
 * Verschiebt einen Text in der Abspielreihenfolge
 *
 * @param {number} index - Stelle des Textes
 * @param {number} step - -1 nach oben, 1 nach unten
 */
function moveText(index, step) {
    const rows = [...ledwall_texts.value]
    const [row] = rows.splice(index, 1)
    rows.splice(index + step, 0, row)
    ledwall_texts.value = rows
    mutate('saveLedwallTextOrder', { ids: rows.map(ledwall_text => ledwall_text.id) }).catch(fail)
}

// ── Schreibzugriffe: streng nacheinander, damit ältere Stände keine neueren überholen ──
let queue = Promise.resolve()

/**
 * Reiht eine ändernde Aktion ein
 *
 * @param {string} action - API-Funktion, die den vollständigen Stand liefert
 * @param {Object} data - Parameter
 * @returns {Promise<Array>} ledwall_devices nach der Aktion
 */
function mutate(action, data) {
    const run = queue.then(() => store.apply(action, data))
    queue = run.catch(() => {})
    return run
}

/** Speichert alle noch wartenden Eingaben sofort und wartet, bis alles geschrieben ist */
async function flush() {
    for (const { timer, ledwall_text } of pending_saves.values()) {
        clearTimeout(timer)
        mutate('saveLedwallText', textPayload(ledwall_text)).catch(fail)
    }
    pending_saves.clear()
    await queue
}

// ── Senden ──
const sending = ref(false)
const busy = ref(false)

/** Überträgt die aktiven Texte auf die Anzeige */
async function send() {
    sending.value = true
    try {
        await flush()
        await mutate('sendLedwall', { ledwall_device_id: ledwall_device_id.value })
        busy.value = false
        success(t('LedwallView.sent'))
        setTimeout(loadScreenshot, screenshotAfterSend)
    } catch (e) {
        fail(e)
    } finally {
        sending.value = false
    }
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
let screenshot_running = false
let screenshot_timer = null
let unmounted = false

/** Holt das Bildschirmfoto in festem Abstand; bei Laufschrift seltener */
function scheduleScreenshot() {
    if (unmounted) return
    screenshot_timer = setTimeout(async () => {
        await loadScreenshot()
        scheduleScreenshot()
    }, scrolling.value ? screenshotIntervalScroll : screenshotInterval)
}

async function loadScreenshot() {
    const id = ledwall_device_id.value
    if (!id || screenshot_running || sending.value || connecting.value || document.hidden) return
    screenshot_running = true
    try {
        const result = await store.call('getLedwallScreenshot', { ledwall_device_id: id })
        if (id !== ledwall_device_id.value) return
        screenshot.value = result.image
        screen_state.value = 'online'
    } catch (e) {
        if (id !== ledwall_device_id.value) return
        screenshot.value = ''
        screen_state.value = 'offline'
    } finally {
        screenshot_running = false
    }
}

// Wechsel der Anzeige: Arbeitskopie, Vorschauen und Bildschirmfoto neu
watch(ledwall_device_id, () => {
    ledwall_texts.value = []
    for (const id of Object.keys(previews)) delete previews[id]
    screenshot.value = ''
    screen_state.value = 'waiting'
    syncTexts()
    loadScreenshot()
})

onMounted(async () => {
    try {
        const ledwall_devices = await store.load()
        ledwall_device_id.value = ledwall_devices[0]?.id ?? null
    } catch (e) {
        fail(e)
    }
    scheduleScreenshot()
})

onBeforeUnmount(() => {
    unmounted = true
    clearTimeout(screenshot_timer)
    preview_timers.forEach(timer => clearTimeout(timer))
    // Wartende Eingaben noch speichern
    flush()
})
</script>

<style scoped>
.ledwall {
    padding: 0 var(--oserp-page-pad) var(--oserp-gap-xl);
}

.ledwall__block,
.ledwall__devices {
    margin-bottom: var(--oserp-gap);
}

.ledwall__hint {
    color: var(--oserp-text-muted);
    margin-bottom: var(--oserp-gap);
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

/* Laufschrift in der Vorschau: das Band läuft von rechts herein und links ganz hinaus, wie auf der Anzeige */
.ledwall__screen--scroll {
    position: relative;
}

.ledwall__screen img.ledwall__marquee {
    position: absolute;
    top: 0;
    left: 100%;
    width: auto;
    max-width: none;
    animation: ledwall-marquee linear infinite;
}

@keyframes ledwall-marquee {
    from {
        left: 100%;
        transform: translateX(0);
    }
    to {
        left: 0;
        transform: translateX(-100%);
    }
}

.ledwall__note {
    color: var(--oserp-text-muted);
    white-space: nowrap;
}

.ledwall__note--block {
    margin-top: var(--oserp-gap-sm);
    white-space: normal;
}

.ledwall__speed {
    flex: 0 1 16em;
    min-width: 12em;
}

.ledwall__text {
    padding: var(--oserp-gap) 0;
    border-top: 1px solid var(--oserp-border-soft);
}

.ledwall__text--inactive .ledwall__screen {
    opacity: 0.35;
}

.ledwall__controls {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-sm);
    margin-top: var(--oserp-gap-sm);
}

.ledwall__input {
    flex: 1 1 22em;
}

.ledwall__number {
    flex: 0 0 8.5em;
}

.ledwall__switch {
    flex: 0 0 auto;
}

.ledwall__row-actions {
    display: flex;
    margin-left: auto;
}

/* Farbfeld: runde Fläche in der Schriftfarbe, der eigentliche Farbwähler liegt unsichtbar darüber */
.ledwall__color {
    position: relative;
    flex: 0 0 auto;
    width: 2.25em;
    height: 2.25em;
    border-radius: 50%;
    border: 1px solid var(--oserp-border);
    cursor: pointer;
    overflow: hidden;
}

.ledwall__color input {
    position: absolute;
    inset: 0;
    width: 100%;
    height: 100%;
    opacity: 0;
    cursor: pointer;
}
</style>
