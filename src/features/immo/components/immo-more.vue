<!-- src/features/immo/components/immo-more.vue -->
<!--
    Seltene Angaben eines Dialogs einklappen: ein großer Schalter „Weitere Angaben“, darunter der Inhalt.
    Props: modelValue (offen), label (Text des Schalters, sonst „Weitere Angaben“), hint (kurzer Zusatz, was sich dahinter verbirgt)
-->
<template>
    <div class="immo-more">
        <button type="button" class="immo-more__btn" :aria-expanded="modelValue" data-immo-more @click="emit('update:modelValue', !modelValue)">
            <v-icon :icon="modelValue ? 'mdi-chevron-up' : 'mdi-chevron-down'" />
            <span>{{ modelValue ? t('immo.less_fields') : (label || t('immo.more_fields')) }}</span>
            <small v-if="hint && !modelValue">{{ hint }}</small>
        </button>
        <v-expand-transition>
            <div v-show="modelValue" class="immo-more__body"><slot /></div>
        </v-expand-transition>
    </div>
</template>

<script setup>
import { useI18n } from 'vue-i18n'

defineProps({ modelValue: Boolean, label: { type: String, default: '' }, hint: { type: String, default: '' } })
const emit = defineEmits(['update:modelValue'])
const { t } = useI18n()
</script>

<style scoped>
.immo-more { margin-top: var(--oserp-gap); }
.immo-more__btn { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-xs) var(--oserp-gap-sm); width: 100%; min-height: 48px; padding: var(--oserp-gap-xs) var(--oserp-gap); border: 1px solid var(--oserp-primary); border-radius: var(--oserp-radius); background: var(--oserp-primary-soft); color: var(--oserp-primary-strong); font-weight: 600; font-size: 1rem; text-align: left; cursor: pointer; }
.immo-more__btn small { font-weight: 400; font-size: 0.9rem; }
.immo-more__body { padding-top: var(--oserp-gap); }
</style>
