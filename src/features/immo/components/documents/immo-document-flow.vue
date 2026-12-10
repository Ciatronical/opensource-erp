<!-- src/features/immo/components/documents/immo-document-flow.vue -->
<!--
    Status-Fließband eines Dokuments: hochgeladen → in Auslesung → Vorschlag liegt vor → geprüft und übernommen.
    Props: document_status, extraction_status, compact (nur Punkte)
-->
<template>
    <ol class="immo-flow" :class="{ 'immo-flow--compact': compact }" :aria-label="t('immo.documents.flow.label')">
        <li v-for="(step, i) in steps" :key="step" :title="t(`immo.documents.flow.${step}`)" class="immo-flow__step" :class="{ 'immo-flow__step--done': i < state.index || (i === state.index && state.index === 3), 'immo-flow__step--now': i === state.index && state.index < 3, 'immo-flow__step--error': state.error && i === state.index }">
            <v-icon :icon="icon_of(i)" size="small" />
            <span class="immo-flow__text">{{ t(`immo.documents.flow.${step}`) }}</span>
        </li>
        <li v-if="state.archived" class="immo-flow__note">{{ t('immo.documents.flow.archived') }}</li>
    </ol>
</template>

<script setup>
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'
import { FLOW_STEPS, flowState } from './documents.lib.js'

const props = defineProps({ document_status: { type: String, default: 'uploaded' }, extraction_status: { type: String, default: '' }, compact: { type: Boolean, default: false } })
const { t } = useI18n()
const steps = FLOW_STEPS
const state = computed(() => flowState(props.document_status, props.extraction_status))

function icon_of(i) {
    if (state.value.error && i === state.value.index) return 'mdi-alert-circle-outline'
    if (i < state.value.index || (i === state.value.index && state.value.index === 3)) return 'mdi-check-circle'
    if (i === state.value.index) return 'mdi-progress-clock'
    return 'mdi-circle-outline'
}
</script>

<style scoped>
.immo-flow { list-style: none; display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-xs) var(--oserp-gap); margin: 0; padding: 0; color: var(--oserp-text-muted); font-size: 0.85em; }
.immo-flow__step { display: inline-flex; align-items: center; gap: var(--oserp-gap-xs); }
.immo-flow__step--done { color: var(--oserp-primary-strong); }
.immo-flow__step--now { color: var(--oserp-primary); font-weight: 600; }
.immo-flow__step--error { color: rgb(var(--v-theme-error)); }
.immo-flow--compact .immo-flow__text { display: none; }
.immo-flow--compact .immo-flow__step--now .immo-flow__text { display: inline; }
.immo-flow__note { font-style: italic; }
</style>
