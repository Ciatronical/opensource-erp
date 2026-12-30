<!-- src/core/components/scheduled/send-time.field.vue -->
<!--
    Feld „Sendezeit" neben einem Senden-Knopf (Später senden). Leer = sofort
    senden; steht ein Zeitpunkt drin, plant der Aufrufer die Nachricht statt
    sie zu senden — sein Knopf heißt dann „Später senden". Ein Klick öffnet die
    Zeitwahl (Schnellwahl oder Datum und Uhrzeit), das Kreuz leert das Feld.

    v-model: ISO-Zeit oder ''. Die Vorbelegung setzt der Aufrufer beim Öffnen
    seines Dialogs mit nightDefaultSendAt() — in der Nachtruhe der Firma deren Ende.
-->
<template>
    <send-later-button :label="t('Scheduled.chooseTime')" :location="location" :disabled="disabled" @schedule="emit('update:modelValue', $event)">
        <template #activator="{ props: menu }">
            <div class="send-time" :class="{ 'send-time--set': !!modelValue, 'send-time--compact': compact, 'send-time--disabled': disabled }">
                <button type="button" v-bind="menu" class="send-time__main" :disabled="disabled" :title="t('Scheduled.sendTimeHint')">
                    <v-icon size="22">{{ modelValue ? 'mdi-clock-check-outline' : 'mdi-clock-outline' }}</v-icon>
                    <span v-if="!compact" class="send-time__label">{{ t('Scheduled.sendTime') }}</span>
                    <span v-if="modelValue || !compact" class="send-time__value">{{ modelValue ? formatWhen(modelValue) : t('Scheduled.immediately') }}</span>
                </button>
                <button v-if="modelValue" type="button" class="send-time__clear" :disabled="disabled" :title="t('Scheduled.clearTime')" @click="emit('update:modelValue', '')">
                    <v-icon size="18">mdi-close</v-icon>
                </button>
            </div>
        </template>
    </send-later-button>
</template>

<script setup>
import { useI18n } from 'vue-i18n'
import { formatWhen } from '@/core/composables/useScheduled.js'
import SendLaterButton from '@/core/components/scheduled/send-later.button.vue'

const { t } = useI18n()

defineProps({
    /** Gewählter Sendezeitpunkt (ISO 8601), leer = sofort */
    modelValue: { type: String, default: '' },
    /** Schmal für die Chat-Eingabezeile: ohne Beschriftung, leer nur das Uhrsymbol */
    compact: { type: Boolean, default: false },
    location: { type: String, default: 'top end' },
    disabled: { type: Boolean, default: false },
})

const emit = defineEmits(['update:modelValue'])
</script>

<style scoped>
.send-time {
    display: inline-flex;
    align-items: stretch;
    min-height: 44px;
    border: 1px solid color-mix(in srgb, var(--oserp-primary) 45%, transparent);
    border-radius: var(--oserp-radius);
    background: var(--oserp-surface);
    color: var(--oserp-primary);
    overflow: hidden;
}

/* Zeitpunkt gewählt: deutlich hervorgehoben, damit niemand übersieht, dass nicht sofort gesendet wird */
.send-time--set {
    border-color: var(--oserp-primary);
    background: var(--oserp-primary-soft);
}

.send-time--disabled {
    opacity: 0.5;
}

.send-time__main,
.send-time__clear {
    display: inline-flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
    border: 0;
    background: transparent;
    color: inherit;
    font: inherit;
    cursor: pointer;
}

.send-time__main {
    padding: 0 var(--oserp-gap);
}

.send-time--compact .send-time__main {
    padding: 0 var(--oserp-gap-sm);
}

.send-time__clear {
    padding: 0 var(--oserp-gap-sm);
    border-left: 1px solid color-mix(in srgb, var(--oserp-primary) 30%, transparent);
}

.send-time__main:hover:not(:disabled),
.send-time__clear:hover:not(:disabled),
.send-time__main:focus-visible,
.send-time__clear:focus-visible {
    background: color-mix(in srgb, var(--oserp-primary) 14%, transparent);
    outline: none;
}

.send-time__label {
    font-weight: 500;
}

.send-time__value {
    font-weight: 700;
    white-space: nowrap;
}
</style>
