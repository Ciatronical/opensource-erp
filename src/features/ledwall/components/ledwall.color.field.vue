<!-- src/features/ledwall/components/ledwall.color.field.vue -->
<!--
    Farbfeld der LED-Anzeige: runde Fläche in der gewählten Farbe mit
    Beschriftung daneben. Der Farbwähler des Browsers liegt unsichtbar darüber.
    Mit „clearable“ darf die Farbe fehlen (null) — die Fläche zeigt dann ein
    Plus, ein Kreuz nimmt die Farbe wieder weg.
-->
<template>
    <span class="ledwall-color">
        <label class="ledwall-color__swatch" :class="{ 'ledwall-color__swatch--empty': !modelValue }" :style="modelValue ? { background: modelValue } : null" :title="label">
            <v-icon v-if="!modelValue" size="small">mdi-plus</v-icon>
            <input type="color" :value="modelValue || fallback" :aria-label="label" @input="emit('update:modelValue', $event.target.value)" />
        </label>
        <span class="ledwall-color__label">{{ label }}</span>
        <v-btn
            v-if="clearable && modelValue"
            icon="mdi-close"
            size="x-small"
            variant="text"
            :title="t('LedwallView.color.remove', { name: label })"
            @click="emit('update:modelValue', null)"
        />
    </span>
</template>

<script setup>
import { useI18n } from 'vue-i18n'

defineProps({
    modelValue: { type: String, default: null },
    label: { type: String, required: true },
    // Farbe darf fehlen
    clearable: { type: Boolean, default: false },
    // Startfarbe des Farbwählers, solange keine gewählt ist
    fallback: { type: String, default: '#ffffff' },
})
const emit = defineEmits(['update:modelValue'])
const { t } = useI18n()
</script>

<style scoped>
.ledwall-color {
    display: inline-flex;
    align-items: center;
    gap: var(--oserp-gap-xs);
    white-space: nowrap;
}

.ledwall-color__swatch {
    position: relative;
    display: inline-flex;
    align-items: center;
    justify-content: center;
    width: 2em;
    height: 2em;
    border-radius: 50%;
    border: 1px solid var(--oserp-border);
    cursor: pointer;
    overflow: hidden;
}

.ledwall-color__swatch--empty {
    border-style: dashed;
    color: var(--oserp-text-muted);
}

.ledwall-color__swatch input {
    position: absolute;
    inset: 0;
    width: 100%;
    height: 100%;
    opacity: 0;
    cursor: pointer;
}

.ledwall-color__label {
    color: var(--oserp-text-muted);
}
</style>
