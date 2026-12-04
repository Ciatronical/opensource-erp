<template>
    <div class="ccs">
        <!-- Bisherige Farbe außerhalb der Palette (z. B. aus k9o übernommen) bleibt sichtbar -->
        <div
            v-if="customColor"
            class="ccs-dot ccs-dot--active"
            :style="{ backgroundColor: customColor }"
            :title="customColor"
        >
            <v-icon size="13" :color="checkColor(customColor)">mdi-check</v-icon>
        </div>
        <div
            v-for="c in CALENDAR_COLORS"
            :key="c"
            class="ccs-dot"
            :class="{ 'ccs-dot--active': isActive(c) }"
            :style="{ backgroundColor: c }"
            :title="c"
            @click="pick(c)"
        >
            <v-icon v-if="isActive(c)" size="13" :color="checkColor(c)">mdi-check</v-icon>
        </div>
    </div>
</template>

<script setup>
import { computed } from 'vue'
import { CALENDAR_COLORS, isWhite } from '../calendarColors.js'

const props = defineProps({
    modelValue: { type: String, default: null }
})
const emit = defineEmits(['update:modelValue'])

const normalized = computed(() => String(props.modelValue || '').toUpperCase())

const customColor = computed(() =>
    props.modelValue && !isWhite(props.modelValue) && !CALENDAR_COLORS.includes(normalized.value)
        ? props.modelValue
        : null)

function isActive(c) {
    return normalized.value === c
}

function pick(c) {
    emit('update:modelValue', c)
}

// Haken dunkel auf hellen Farben (z. B. Gelb), sonst weiß
function checkColor(c) {
    const hex = String(c).replace('#', '')
    const full = hex.length === 3 ? hex.split('').map(x => x + x).join('') : hex
    if (!/^[0-9a-f]{6}$/i.test(full)) return 'white'
    const [r, g, b] = [0, 2, 4].map(i => parseInt(full.slice(i, i + 2), 16))
    return (0.299 * r + 0.587 * g + 0.114 * b) > 170 ? 'grey-darken-3' : 'white'
}
</script>

<style scoped>
.ccs {
    display: flex;
    flex-wrap: wrap;
    gap: var(--oserp-gap-sm);
}
.ccs-dot {
    width: 28px;
    height: 28px;
    border-radius: 50%;
    cursor: pointer;
    display: flex;
    align-items: center;
    justify-content: center;
    transition: transform 0.15s ease, box-shadow 0.15s ease;
    flex-shrink: 0;
}
.ccs-dot:hover {
    transform: scale(1.18);
    box-shadow: 0 2px 8px rgba(0, 0, 0, 0.25);
}
.ccs-dot--active {
    box-shadow: 0 0 0 2px rgb(var(--v-theme-surface)), 0 0 0 4px rgba(0, 0, 0, 0.3);
    transform: scale(1.1);
}
</style>
