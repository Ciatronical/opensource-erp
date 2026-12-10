<!-- src/features/lxcars/views/planner/components/planner-load.vue -->
<!--
    Auslastungsanzeige des Werkstattplaners: Balken in Ampelfarbe, dazu
    Prozent und „geplant / verfügbar". Wird im Spaltenkopf, in der
    Wochenübersicht, im Monat und in der Auswertung verwendet.
-->
<template>
    <div class="planner-load" :class="['planner-load--' + load.level, { 'planner-load--compact': compact }]" :title="tooltip">
        <div class="planner-load__bar">
            <div class="planner-load__fill" :style="{ width: (load.pct ?? (load.over > 0 ? 100 : 0)) + '%' }" />
        </div>
        <div class="planner-load__text">
            <span class="planner-load__pct">{{ pctText }}<v-icon v-if="hint" size="x-small" color="error" class="planner-load__warn" :title="hint">mdi-alert-outline</v-icon></span>
            <span v-if="!compact" class="planner-load__hours">{{ hoursText }}</span>
        </div>
    </div>
</template>

<script setup>
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'
import { fmtDuration, overHint } from '@/features/lxcars/utils/plannerTime.js'

const props = defineProps({
    // Tagesbild oder Summe aus dem Store: planned, capacity, pct, level, outside, absent, double, over
    load: { type: Object, required: true },
    compact: { type: Boolean, default: false },
})

const { t } = useI18n()

const pctText = computed(() => {
    if (props.load.pct === null) return props.load.over > 0 ? t('PlannerView.load.noCapacity') : '–'
    return props.load.pct + ' %'
})
const hint = computed(() => overHint(props.load, t))
const hoursText = computed(() => fmtDuration(props.load.planned) + ' / ' + fmtDuration(props.load.capacity) + ' ' + t('PlannerView.unit.hours'))
const tooltip = computed(() => t('PlannerView.load.tooltip', { planned: fmtDuration(props.load.planned), capacity: fmtDuration(props.load.capacity) }))
</script>

<style scoped>
.planner-load {
    --load-color: var(--oserp-text-muted);
    display: flex;
    flex-direction: column;
    gap: 2px;
    min-width: 0;
}
.planner-load--free { --load-color: rgb(var(--v-theme-success)); }
.planner-load--good { --load-color: rgb(var(--v-theme-success)); }
.planner-load--full { --load-color: rgb(var(--v-theme-warning)); }
.planner-load--over { --load-color: rgb(var(--v-theme-error)); }

.planner-load__bar {
    height: 5px;
    border-radius: 3px;
    background: var(--oserp-border-soft);
    overflow: hidden;
}
.planner-load__fill {
    height: 100%;
    border-radius: 3px;
    background: var(--load-color);
    transition: width 0.2s ease;
}
.planner-load__text {
    display: flex;
    justify-content: space-between;
    gap: var(--oserp-gap-sm);
    font-size: 0.72rem;
    line-height: 1.2;
    color: var(--oserp-text-muted);
    white-space: nowrap;
}
.planner-load__pct {
    font-weight: 600;
    color: var(--load-color);
}
/* Warnzeichen der Mehrbelegung direkt an der Prozentzahl; die Stunden weichen bei Platzmangel */
.planner-load__warn { margin-left: 3px; vertical-align: -2px; }
.planner-load__hours { min-width: 0; overflow: hidden; text-overflow: ellipsis; }
.planner-load--none .planner-load__pct { color: var(--oserp-text-muted); }
.planner-load--compact .planner-load__text { justify-content: flex-end; }
</style>
