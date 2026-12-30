<!-- src/core/components/scheduled/send-later.button.vue -->
<!--
    Später senden: Knopf neben „Senden", der einen Zeitpunkt wählen lässt —
    Schnellwahl (in einer Stunde, heute Abend, morgen früh, Montag früh) oder
    Datum und Uhrzeit von Hand. Meldet den gewählten Zeitpunkt als ISO-Zeit
    über @schedule; geplant wird vom Aufrufer (useScheduled.scheduleMessage).
-->
<template>
    <v-menu v-model="open" :close-on-content-click="false" :location="location" offset="8" :disabled="disabled">
        <template #activator="{ props: menu }">
            <!-- Eigener Auslöser, z. B. das Feld „Sendezeit" (send-time.field.vue) -->
            <slot v-if="$slots.activator" name="activator" :props="menu" />
            <v-btn
                v-else-if="iconOnly"
                v-bind="menu"
                icon="mdi-send-clock-outline"
                :color="color"
                :variant="variant"
                :size="size"
                :disabled="disabled"
                :loading="loading"
                :title="label || t('Scheduled.sendLater')"
            />
            <v-btn
                v-else
                v-bind="menu"
                prepend-icon="mdi-send-clock-outline"
                :color="color"
                :variant="variant"
                :size="size"
                :disabled="disabled"
                :loading="loading"
            >
                {{ label || t('Scheduled.sendLater') }}
            </v-btn>
        </template>

        <div class="send-later">
            <div class="send-later__head">
                <v-icon>mdi-send-clock-outline</v-icon>
                <span>{{ label || t('Scheduled.sendLater') }}</span>
                <v-spacer />
                <v-btn icon="mdi-close" size="x-small" variant="text" :title="t('Scheduled.close')" @click="open = false" />
            </div>

            <button v-for="q in quick" :key="q.key" type="button" class="send-later__quick" @click="choose(q.date)">
                <v-icon class="send-later__quick-icon">{{ q.icon }}</v-icon>
                <span class="send-later__quick-label">{{ q.label }}</span>
                <span class="send-later__quick-when">{{ q.when }}</span>
            </button>

            <div class="send-later__custom">
                <div class="send-later__custom-title">{{ t('Scheduled.customTime') }}</div>
                <div class="send-later__fields">
                    <v-text-field v-model="date" type="date" :min="today" :label="t('Scheduled.date')" variant="outlined" density="comfortable" hide-details />
                    <v-text-field v-model="time" type="time" :label="t('Scheduled.time')" variant="outlined" density="comfortable" hide-details />
                </div>
                <div v-if="customPast" class="send-later__error">{{ t('Scheduled.errors.SCHEDULED_TIME_PAST') }}</div>
                <v-btn color="primary" variant="flat" size="large" block prepend-icon="mdi-check" :disabled="!customDate || customPast" @click="choose(customDate)">
                    {{ customDate && !customPast ? t('Scheduled.planFor', { when: formatWhen(customDate) }) : t('Scheduled.plan') }}
                </v-btn>
            </div>
        </div>
    </v-menu>
</template>

<script setup>
import { ref, computed, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { formatWhen } from '@/core/composables/useScheduled.js'

const { t } = useI18n()

defineProps({
    /** Nur das Symbol zeigen (Chat-Eingabezeile) */
    iconOnly: { type: Boolean, default: false },
    /** Eigene Beschriftung, z. B. „Zeit ändern" */
    label: { type: String, default: '' },
    color: { type: String, default: 'primary' },
    variant: { type: String, default: 'tonal' },
    size: { type: String, default: 'default' },
    location: { type: String, default: 'top end' },
    disabled: { type: Boolean, default: false },
    loading: { type: Boolean, default: false },
})

const emit = defineEmits(['schedule'])

const open = ref(false)
const now = ref(new Date())
const date = ref('')
const time = ref('08:00')

const pad = n => String(n).padStart(2, '0')
const isoDay = d => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`
/** Tag in n Tagen um hour:00 Uhr */
const dayAt = (days, hour) => {
    const d = new Date(now.value)
    d.setDate(d.getDate() + days)
    d.setHours(hour, 0, 0, 0)
    return d
}

const today = computed(() => isoDay(now.value))

/** Schnellwahl — nur was vom jetzigen Zeitpunkt aus Sinn ergibt */
const quick = computed(() => {
    const list = []
    // in einer Stunde, auf volle fünf Minuten
    const inHour = new Date(now.value.getTime() + 60 * 60000)
    inHour.setMinutes(Math.ceil(inHour.getMinutes() / 5) * 5, 0, 0)
    list.push({ key: 'hour', icon: 'mdi-timer-outline', label: t('Scheduled.quick.inOneHour'), date: inHour })
    if (now.value.getHours() < 17) {
        list.push({ key: 'evening', icon: 'mdi-weather-sunset', label: t('Scheduled.quick.thisEvening'), date: dayAt(0, 18) })
    }
    list.push({ key: 'tomorrow', icon: 'mdi-weather-sunny', label: t('Scheduled.quick.tomorrowMorning'), date: dayAt(1, 8) })
    // nächster Montag, wenn das nicht ohnehin morgen ist
    const toMonday = (8 - now.value.getDay()) % 7 || 7
    if (toMonday > 1) {
        list.push({ key: 'monday', icon: 'mdi-calendar-start', label: t('Scheduled.quick.mondayMorning'), date: dayAt(toMonday, 8) })
    }
    return list.map(q => ({ ...q, when: formatWhen(q.date) }))
})

const customDate = computed(() => {
    if (!date.value || !time.value) return null
    const d = new Date(`${date.value}T${time.value}`)
    return Number.isNaN(d.getTime()) ? null : d
})
const customPast = computed(() => !!customDate.value && customDate.value.getTime() <= now.value.getTime())

watch(open, (isOpen) => {
    if (!isOpen) return
    now.value = new Date()
    date.value = isoDay(dayAt(1, 8))
    time.value = '08:00'
})

function choose(when) {
    if (!when) return
    open.value = false
    emit('schedule', when.toISOString())
}
</script>

<style scoped>
.send-later {
    width: 340px;
    max-width: calc(100vw - 2 * var(--oserp-gap-lg));
    background: var(--oserp-surface);
    border-radius: var(--oserp-radius);
    overflow: hidden;
    box-shadow: 0 8px 28px rgba(0, 0, 0, 0.22);
}

/* Kopf in der Akzentfarbe wie die Sendedialoge */
.send-later__head {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap-sm) var(--oserp-gap-sm) var(--oserp-gap-sm) var(--oserp-gap-lg);
    background: linear-gradient(135deg, var(--oserp-primary), var(--oserp-primary-strong));
    color: var(--oserp-on-primary);
    font-weight: 600;
}

.send-later__quick {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap);
    width: 100%;
    min-height: 48px;
    padding: var(--oserp-gap-sm) var(--oserp-gap-lg);
    border: 0;
    border-bottom: 1px solid var(--oserp-border-soft);
    background: transparent;
    color: inherit;
    font: inherit;
    text-align: left;
    cursor: pointer;
}

.send-later__quick:hover,
.send-later__quick:focus-visible {
    background: var(--oserp-primary-soft);
    outline: none;
}

.send-later__quick-icon {
    color: var(--oserp-primary);
}

.send-later__quick-label {
    flex: 1;
    font-weight: 500;
}

.send-later__quick-when {
    color: var(--oserp-primary);
    font-weight: 600;
    white-space: nowrap;
}

.send-later__custom {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap-lg);
    background: var(--oserp-primary-faint);
}

.send-later__custom-title {
    color: var(--oserp-primary);
    font-weight: 600;
}

.send-later__fields {
    display: grid;
    grid-template-columns: 1.4fr 1fr;
    gap: var(--oserp-gap-sm);
}

.send-later__error {
    color: rgb(var(--v-theme-error));
    font-size: 0.875rem;
}
</style>
