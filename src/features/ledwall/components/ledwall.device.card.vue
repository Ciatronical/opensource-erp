<!-- src/features/ledwall/components/ledwall.device.card.vue -->
<!--
    Geräte-Karte der LED-Anzeige: Zustand der Steuerkarte (Modell, Firmware,
    Speicher, Uhr) und ihre Einstellungen — Ein/Aus, Helligkeit (fest oder nach
    Uhrzeit), tägliche Einschaltzeiten, Uhr stellen, Testbilder.

    Diese Einstellungen liegen in der Karte selbst, nicht in OSERP: die Karte
    wird beim Öffnen gelesen und jede Änderung sofort hineingeschrieben.
    Nach dem Ausschalten ist die Karte einige Sekunden nicht erreichbar; so
    lange wartet die Karte hier mit dem nächsten Lesen (offDelay).
-->
<template>
    <section-card :title="t('LedwallView.card.title')" icon="mdi-tune-variant">
        <template #actions>
            <v-chip v-if="offline" size="small" color="error" variant="tonal">
                <v-icon start size="small">mdi-lan-disconnect</v-icon>{{ t('LedwallView.live.offline') }}
            </v-chip>
            <v-btn icon="mdi-refresh" size="small" variant="text" :loading="loading" :title="t('LedwallView.card.refresh')" @click="load" />
            <v-btn size="small" variant="tonal" @click="emit('edit')">
                <v-icon start size="small">mdi-cog-outline</v-icon>{{ t('LedwallView.setup') }}
            </v-btn>
        </template>

        <v-progress-linear v-if="loading && !status" indeterminate />
        <p v-if="offline && !status" class="ledwall-card__hint">{{ t('LedwallView.live.offlineText') }}</p>

        <template v-if="status">
            <!-- Zustand -->
            <div class="ledwall-card__facts">
                <div><span>{{ t('LedwallView.card.model') }}</span>{{ status.model }} · {{ status.width }} × {{ status.height }}</div>
                <div><span>{{ t('LedwallView.card.firmware') }}</span>{{ status.firmware }}</div>
                <div><span>{{ t('LedwallView.card.storage') }}</span>{{ t('LedwallView.card.storageFree', { free: gigabytes(status.free_bytes), total: gigabytes(status.total_bytes) }) }}</div>
                <div>
                    <span>{{ t('LedwallView.card.clock') }}</span>{{ card_time }}
                    <v-chip v-if="clock_wrong" size="x-small" color="warning" variant="tonal" class="ledwall-card__chip">{{ t('LedwallView.card.clockWrong') }}</v-chip>
                </div>
            </div>
            <v-alert v-if="clock_wrong" type="warning" variant="tonal" density="compact" class="ledwall-card__block">{{ t('LedwallView.card.clockWrongText') }}</v-alert>

            <div class="ledwall-card__row ledwall-card__block">
                <v-btn size="small" variant="tonal" :color="status.screen_on ? undefined : 'primary'" :loading="switching" @click="setScreen(!status.screen_on)">
                    <v-icon start size="small">{{ status.screen_on ? 'mdi-power' : 'mdi-power-on' }}</v-icon>{{ t(status.screen_on ? 'LedwallView.card.switchOff' : 'LedwallView.card.switchOn') }}
                </v-btn>
                <v-btn size="small" variant="tonal" :loading="clocking" @click="setClock">
                    <v-icon start size="small">mdi-clock-check-outline</v-icon>{{ t('LedwallView.card.setClock') }}
                </v-btn>
                <v-btn size="small" variant="tonal" :loading="patterning" :title="t('LedwallView.card.testPatternHint')" @click="testPattern">
                    <v-icon start size="small">mdi-checkerboard</v-icon>{{ t('LedwallView.card.testPattern') }}
                </v-btn>
            </div>

            <!-- Helligkeit -->
            <h4 class="ledwall-card__heading">{{ t('LedwallView.brightness.title') }}</h4>
            <div class="ledwall-card__row">
                <v-btn-toggle v-model="brightness.mode" mandatory density="compact" variant="outlined" divided color="primary">
                    <v-btn value="fixed" size="small">{{ t('LedwallView.brightness.fixed') }}</v-btn>
                    <v-btn value="schedule" size="small">{{ t('LedwallView.brightness.schedule') }}</v-btn>
                </v-btn-toggle>
                <v-slider
                    v-if="brightness.mode === 'fixed'"
                    v-model="brightness.percent"
                    min="1"
                    max="100"
                    step="1"
                    thumb-label
                    color="primary"
                    density="compact"
                    hide-details
                    prepend-icon="mdi-brightness-5"
                    append-icon="mdi-brightness-7"
                    class="ledwall-card__slider"
                    :aria-label="t('LedwallView.brightness.title')"
                />
                <span v-if="brightness.mode === 'fixed'" class="ledwall-card__value">{{ brightness.percent }} %</span>
            </div>
            <template v-if="brightness.mode === 'schedule'">
                <p class="ledwall-card__hint">{{ t('LedwallView.brightness.scheduleHint') }}</p>
                <div v-for="(item, item_index) in brightness.items" :key="item_index" class="ledwall-card__row">
                    <v-text-field v-model="item.start" type="time" :label="t('LedwallView.brightness.from')" class="ledwall-card__time" />
                    <v-slider v-model="item.percent" min="1" max="100" step="1" thumb-label color="primary" density="compact" hide-details class="ledwall-card__slider" :aria-label="t('LedwallView.brightness.title')" />
                    <span class="ledwall-card__value">{{ item.percent }} %</span>
                    <v-btn icon="mdi-delete-outline" size="small" variant="text" color="error" :title="t('LedwallView.card.removeRow')" @click="brightness.items.splice(item_index, 1)" />
                </div>
                <v-btn size="small" variant="text" @click="brightness.items.push({ start: '20:00', percent: 40 })">
                    <v-icon start size="small">mdi-plus</v-icon>{{ t('LedwallView.brightness.add') }}
                </v-btn>
            </template>
            <div class="ledwall-card__row">
                <v-btn size="small" color="primary" variant="tonal" :loading="saving === 'brightness'" :disabled="brightness.mode === 'schedule' && !brightness.items.length" @click="saveBrightness">
                    <v-icon start size="small">mdi-check</v-icon>{{ t('LedwallView.brightness.save') }}
                </v-btn>
                <span class="ledwall-card__hint">{{ t('LedwallView.brightness.current', { n: status.brightness.current }) }}</span>
            </div>

            <!-- Einschaltzeiten -->
            <h4 class="ledwall-card__heading">{{ t('LedwallView.switch.title') }}</h4>
            <v-switch v-model="switch_times.enabled" :label="t('LedwallView.switch.enabled')" />
            <template v-if="switch_times.enabled">
                <p class="ledwall-card__hint">{{ t('LedwallView.switch.hint') }}</p>
                <div v-for="(item, item_index) in switch_times.items" :key="item_index" class="ledwall-card__row">
                    <v-text-field v-model="item.start" type="time" :label="t('LedwallView.switch.on')" class="ledwall-card__time" />
                    <v-text-field v-model="item.end" type="time" :label="t('LedwallView.switch.off')" class="ledwall-card__time" />
                    <v-btn icon="mdi-delete-outline" size="small" variant="text" color="error" :title="t('LedwallView.card.removeRow')" @click="switch_times.items.splice(item_index, 1)" />
                </div>
                <v-btn size="small" variant="text" @click="switch_times.items.push({ start: '06:00', end: '22:00' })">
                    <v-icon start size="small">mdi-plus</v-icon>{{ t('LedwallView.switch.add') }}
                </v-btn>
            </template>
            <div class="ledwall-card__row">
                <v-btn size="small" color="primary" variant="tonal" :loading="saving === 'switch'" :disabled="switch_times.enabled && !switch_times.items.length" @click="saveSwitchTimes">
                    <v-icon start size="small">mdi-check</v-icon>{{ t('LedwallView.switch.save') }}
                </v-btn>
            </div>
        </template>
    </section-card>
</template>

<script setup>
import { ref, reactive, computed, watch, onMounted, onBeforeUnmount } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { success, error as errorToast } from '@/core/utils/toasts'
import { formatDateTime } from '@/core/utils/dateFormatter'
import { ledwallStore } from '@/features/ledwall/stores/ledwall.store'

const props = defineProps({
    // Anzeige (id)
    device: { type: Object, required: true },
})
const emit = defineEmits(['edit', 'status', 'sent'])
const { t, te, locale } = useI18n()
const store = ledwallStore()

// config
const offDelay = 20000       // ms, die die Karte nach dem Ausschalten nicht erreichbar ist
const clockTolerance = 90    // Sekunden, die die Uhr der Karte abweichen darf

const status = ref(null)
const loading = ref(false)
const offline = ref(false)
const brightness = reactive({ mode: 'fixed', percent: 100, items: [] })
const switch_times = reactive({ enabled: false, items: [] })
let reload_timer = null

const clock_wrong = computed(() => status.value?.clock_seconds_off !== null && Math.abs(status.value?.clock_seconds_off ?? 0) > clockTolerance)
const card_time = computed(() => (status.value?.time?.local ? formatDateTime(status.value.time.local.replace(' ', 'T'), locale.value) : '–'))
const gigabytes = bytes => new Intl.NumberFormat(locale.value, { maximumFractionDigits: 1 }).format(bytes / 1024 ** 3)
const short = time => String(time || '').slice(0, 5)

/** Liest Zustand und Einstellungen aus der Karte */
async function load() {
    clearTimeout(reload_timer)
    loading.value = true
    try {
        const result = await store.call('getLedwallStatus', { ledwall_device_id: props.device.id })
        status.value = result
        offline.value = false
        // Die Karte kennt auch „nach Sensor“; ohne Sensor verhält sie sich wie ein fester Wert
        brightness.mode = result.brightness.mode === 'schedule' ? 'schedule' : 'fixed'
        brightness.percent = result.brightness.percent
        brightness.items = result.brightness.items.map(item => ({ start: short(item.start), percent: item.percent }))
        switch_times.enabled = result.switch.enabled
        switch_times.items = result.switch.items.map(item => ({ start: short(item.start), end: short(item.end) }))
        emit('status', result)
    } catch (e) {
        offline.value = true
    } finally {
        loading.value = false
    }
}

const saving = ref('')

/**
 * Schreibt eine Einstellung in die Karte und liest sie danach neu
 *
 * @param {string} name - Kennung für den Wartezustand des Knopfes
 * @param {string} action - API-Funktion
 * @param {Object} data - Parameter
 * @param {string} done - Sprachschlüssel der Erfolgsmeldung
 */
async function write(name, action, data, done) {
    saving.value = name
    try {
        await store.call(action, { ledwall_device_id: props.device.id, ...data })
        success(t(done))
        await load()
    } catch (e) {
        fail(e)
    } finally {
        saving.value = ''
    }
}

const saveBrightness = () => write('brightness', 'saveLedwallBrightness', { mode: brightness.mode, percent: brightness.percent, items: brightness.items }, 'LedwallView.brightness.saved')
const saveSwitchTimes = () => write('switch', 'saveLedwallSwitchTimes', { enabled: switch_times.enabled, items: switch_times.items }, 'LedwallView.switch.saved')

const switching = ref(false)

/** Schaltet die Anzeige jetzt ein oder aus */
async function setScreen(on) {
    switching.value = true
    try {
        await store.call('setLedwallScreen', { ledwall_device_id: props.device.id, on })
        status.value.screen_on = on
        success(t(on ? 'LedwallView.card.switchedOn' : 'LedwallView.card.switchedOff'))
        clearTimeout(reload_timer)
        reload_timer = setTimeout(load, on ? 0 : offDelay)
    } catch (e) {
        fail(e)
    } finally {
        switching.value = false
    }
}

const clocking = ref(false)

async function setClock() {
    clocking.value = true
    try {
        await store.call('setLedwallClock', { ledwall_device_id: props.device.id })
        success(t('LedwallView.card.clockSet'))
        await load()
    } catch (e) {
        fail(e)
    } finally {
        clocking.value = false
    }
}

const patterning = ref(false)

/** Sendet die Testbilder; sie ersetzen das Programm, bis wieder gesendet wird */
async function testPattern() {
    patterning.value = true
    try {
        await store.flush()
        await store.mutate('sendLedwallTestPattern', { ledwall_device_id: props.device.id })
        success(t('LedwallView.card.testPatternSent'))
        emit('sent')
    } catch (e) {
        fail(e)
    } finally {
        patterning.value = false
    }
}

const fail = e => errorToast(e.code && te('LedwallView.errors.' + e.code) ? t('LedwallView.errors.' + e.code) : e.message)

watch(() => props.device.id, () => {
    status.value = null
    load()
})

onMounted(load)
onBeforeUnmount(() => clearTimeout(reload_timer))

defineExpose({ load })
</script>

<style scoped>
.ledwall-card__facts {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(16em, 1fr));
    gap: var(--oserp-gap-sm) var(--oserp-gap);
}

.ledwall-card__facts span {
    display: block;
    color: var(--oserp-text-muted);
    font-size: 0.85em;
}

.ledwall-card__chip {
    margin-left: var(--oserp-gap-xs);
}

.ledwall-card__block {
    margin-top: var(--oserp-gap);
}

.ledwall-card__row {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-sm);
    margin-top: var(--oserp-gap-sm);
}

.ledwall-card__heading {
    margin: var(--oserp-gap-lg) 0 0;
    font-size: var(--oserp-section-title-size);
    font-weight: var(--oserp-section-title-weight);
}

.ledwall-card__hint {
    color: var(--oserp-text-muted);
    margin: var(--oserp-gap-xs) 0 0;
}

.ledwall-card__time {
    flex: 0 0 9em;
}

.ledwall-card__slider {
    flex: 0 1 22em;
    min-width: 12em;
}

.ledwall-card__value {
    flex: 0 0 3.5em;
}
</style>
