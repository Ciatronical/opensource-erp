<!-- src/features/immo/components/finance/finance-kpi.vue -->
<!-- Kennzahl-Kachel: Bezeichnung, Wert, Hinweis; tone = good | warn | bad | '' -->
<template>
    <div class="u4-kpi" :class="tone ? `u4-kpi--${tone}` : ''">
        <span class="u4-kpi__label">{{ label }}</span>
        <span class="u4-kpi__value"><slot>{{ value === null || value === undefined || value === '' ? '–' : value }}</slot></span>
        <span v-if="hint" class="u4-kpi__hint">{{ hint }}</span>
    </div>
</template>

<script setup>
import './finance.css'

defineProps({
    label: { type: String, required: true },
    value: { type: [String, Number], default: null },
    hint: { type: String, default: '' },
    tone: { type: String, default: '' },
})
</script>
