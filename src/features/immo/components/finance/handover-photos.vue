<!-- src/features/immo/components/finance/handover-photos.vue -->
<!--
    Fotos zu einem Raum oder Zähler im Übergabeprotokoll: Kamera des Handys (capture) oder vorhandenes Bild. Die Dateien bleiben bis zum
    Abschluss im Speicher und werden dann als Dokumente an das Protokoll gehängt (siehe immo.handover.vue).

    v-model: Liste von { key, file, url }
    Props: label (Beschriftung für Screenreader und Dokumenttitel)
-->
<template>
    <div class="u4-hp">
        <input ref="input" type="file" accept="image/*" capture="environment" multiple class="u4-hp__input" :data-test="`handover-photo-${slot}`" @change="on_files">
        <v-btn class="u4-labelled u4-hp__btn" variant="tonal" prepend-icon="mdi-camera-outline" :aria-label="`${t('immo.finance.handover.photo_add')}: ${label}`" @click="input.click()">{{ t('immo.finance.handover.photo_add') }}</v-btn>
        <ul v-if="modelValue.length" class="u4-hp__list">
            <li v-for="p in modelValue" :key="p.key" class="u4-hp__item">
                <img :src="p.url" :alt="label" class="u4-hp__img">
                <v-btn icon="mdi-close" size="x-small" variant="flat" class="u4-hp__remove" :aria-label="t('immo.finance.handover.photo_remove')" @click="remove(p)" />
            </li>
        </ul>
    </div>
</template>

<script setup>
import { onBeforeUnmount, ref } from 'vue'
import { useI18n } from 'vue-i18n'

const props = defineProps({ modelValue: { type: Array, default: () => [] }, label: { type: String, default: '' }, slot: { type: String, default: '' } })
const emit = defineEmits(['update:modelValue'])
const { t } = useI18n()
const input = ref(null)
let seq = 0

function on_files(ev) {
    const added = [...(ev.target.files || [])].filter(f => /^image\//.test(f.type)).map(file => ({ key: `${props.slot}-${Date.now()}-${seq++}`, file, url: URL.createObjectURL(file) }))
    ev.target.value = ''
    if (added.length) emit('update:modelValue', [...props.modelValue, ...added])
}
function remove(p) {
    URL.revokeObjectURL(p.url)
    emit('update:modelValue', props.modelValue.filter(x => x.key !== p.key))
}
onBeforeUnmount(() => props.modelValue.forEach(p => URL.revokeObjectURL(p.url)))
</script>

<style scoped>
.u4-hp { display: flex; flex-direction: column; gap: var(--oserp-gap-sm); }
.u4-hp__input { position: absolute; width: 1px; height: 1px; opacity: 0; pointer-events: none; }
.u4-hp__btn { min-height: 44px; align-self: flex-start; }
.u4-hp__list { list-style: none; margin: 0; padding: 0; display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); }
.u4-hp__item { position: relative; width: 5.5rem; height: 5.5rem; border-radius: var(--oserp-radius-sm); overflow: hidden; border: 1px solid var(--oserp-border); }
.u4-hp__img { width: 100%; height: 100%; object-fit: cover; display: block; }
.u4-hp__remove { position: absolute; top: var(--oserp-gap-xs); right: var(--oserp-gap-xs); min-width: 44px; min-height: 44px; width: 44px; height: 44px; opacity: 0.92; }
</style>
