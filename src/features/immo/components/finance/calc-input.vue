<!-- src/features/immo/components/finance/calc-input.vue -->
<!-- Zahlenfeld des Rechners; mit Regler, wenn min/max angegeben sind. Emittiert Zahl oder null. -->
<template>
    <div class="u4-calc-input">
        <v-text-field
            :model-value="modelValue" type="number" inputmode="decimal" :min="min" :step="step" :label="label" :suffix="suffix" :hint="hint" :persistent-hint="!!hint"
            :error-messages="error" @update:model-value="emit('update:modelValue', num($event))"
        />
        <v-slider
            v-if="max !== null && max !== undefined" :model-value="modelValue ?? min ?? 0" :min="min ?? 0" :max="max" :step="step" hide-details density="compact" :aria-label="label"
            @update:model-value="emit('update:modelValue', $event)"
        />
    </div>
</template>

<script setup>
import { num } from './finance-util.js'

defineProps({
    modelValue: { type: [Number, String], default: null },
    label: { type: String, required: true },
    suffix: { type: String, default: '' },
    hint: { type: String, default: '' },
    error: { type: [String, Array], default: '' },
    min: { type: Number, default: 0 },
    max: { type: Number, default: null },
    step: { type: Number, default: 1 },
})
const emit = defineEmits(['update:modelValue'])
</script>
