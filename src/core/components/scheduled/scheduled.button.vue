<!-- src/core/components/scheduled/scheduled.button.vue -->
<!--
    Knopf „Geplant" für E-Mail- und WhatsApp-Ansicht: zeigt, wie viele eigene
    Nachrichten noch auf ihren Zeitpunkt warten (rot, wenn eine gescheitert
    ist), und öffnet die Liste der geplanten Nachrichten.
-->
<template>
    <v-btn
        :color="failedCount ? 'error' : 'primary'"
        :variant="failedCount ? 'flat' : 'tonal'"
        :block="block"
        prepend-icon="mdi-send-clock-outline"
        @click="openScheduledList"
    >
        {{ t('Scheduled.button') }}
        <span v-if="pendingCount || failedCount" class="scheduled-button__count">{{ pendingCount + failedCount }}</span>
    </v-btn>
</template>

<script setup>
import { useI18n } from 'vue-i18n'
import { pendingCount, failedCount, openScheduledList } from '@/core/composables/useScheduled.js'

const { t } = useI18n()

defineProps({
    block: { type: Boolean, default: false },
})
</script>

<style scoped>
.scheduled-button__count {
    margin-left: var(--oserp-gap-sm);
    min-width: 22px;
    padding: 0 6px;
    border-radius: 11px;
    /* getönt in der Schriftfarbe des Knopfs: passt auf die helle wie auf die rote Fläche */
    background: color-mix(in srgb, currentColor 18%, transparent);
    font-size: 0.8rem;
    line-height: 22px;
}
</style>
