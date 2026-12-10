<!-- src/features/immo/components/billing/billing-stepper.vue -->
<!-- Fortschritt des Ablaufs: jeder Schritt ist jederzeit anspringbar; Zustand (done, warn, todo, idle) kommt vom Arbeitsplatz -->
<template>
    <nav class="immo-bill-stepper" :aria-label="t('immo.bill.steps.label')">
        <ol>
            <li v-for="(s, i) in steps" :key="s.key">
                <button type="button" class="immo-bill-stepper__btn" :class="[`immo-bill-stepper__btn--${s.state}`, { 'immo-bill-stepper__btn--active': s.key === active }]" :data-bill-step="s.key" :aria-current="s.key === active ? 'step' : undefined" @click="emit('select', s.key)">
                    <span class="immo-bill-stepper__dot">
                        <v-icon v-if="s.state === 'done'" size="18">mdi-check</v-icon>
                        <v-icon v-else-if="s.state === 'warn'" size="18">mdi-exclamation-thick</v-icon>
                        <span v-else>{{ i + 1 }}</span>
                    </span>
                    <span class="immo-bill-stepper__text">{{ t(`immo.bill.steps.${s.key}`) }}</span>
                </button>
            </li>
        </ol>
    </nav>
</template>

<script setup>
import { useI18n } from 'vue-i18n'

defineProps({ steps: { type: Array, required: true }, active: { type: String, default: '' } })
const emit = defineEmits(['select'])
const { t } = useI18n()
</script>

<style scoped>
.immo-bill-stepper { overflow-x: auto; }
.immo-bill-stepper ol { display: flex; gap: var(--oserp-gap-sm); margin: 0; padding: 0 0 var(--oserp-gap-xs); list-style: none; min-width: max-content; }
.immo-bill-stepper__btn { display: flex; align-items: center; gap: var(--oserp-gap-sm); min-height: 44px; padding: 0 var(--oserp-gap) 0 var(--oserp-gap-sm); border: 1px solid var(--oserp-border); border-radius: 999px; background: var(--oserp-surface); color: inherit; font: inherit; cursor: pointer; }
.immo-bill-stepper__btn:hover { background: var(--oserp-primary-faint); }
.immo-bill-stepper__btn--active { border-color: var(--oserp-primary); background: var(--oserp-primary-soft); font-weight: 600; }
.immo-bill-stepper__dot { display: inline-flex; align-items: center; justify-content: center; width: 28px; height: 28px; border-radius: 50%; background: var(--oserp-surface-soft); font-size: 0.8125rem; font-weight: 600; }
.immo-bill-stepper__btn--done .immo-bill-stepper__dot { background: rgb(var(--v-theme-success)); color: var(--oserp-on-primary); }
.immo-bill-stepper__btn--warn .immo-bill-stepper__dot { background: rgb(var(--v-theme-warning)); color: var(--oserp-on-primary); }
.immo-bill-stepper__btn--active .immo-bill-stepper__dot { outline: 2px solid var(--oserp-primary); }
.immo-bill-stepper__text { white-space: nowrap; }
</style>
