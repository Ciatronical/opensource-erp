<!-- src/features/immo/components/wizard/wizard-meter-tree.vue -->
<!-- Baum-Vorschau der Zähler aus den gewählten Mustern je Medium: Hauptzähler, Unterzähler je Einheit, Rest. -->
<template>
    <ul class="wz-tree" role="tree">
        <li v-for="m in nodes" :key="m.key" role="treeitem" aria-expanded="true">
            <div class="wz-tree__node wz-tree__node--medium"><v-icon :icon="m.icon" size="small" /> <strong>{{ m.title }}</strong></div>
            <ul role="group">
                <li v-if="m.main" class="wz-tree__node"><v-icon icon="mdi-counter" size="small" /> {{ m.main }}</li>
                <li v-for="s in m.subs" :key="s" class="wz-tree__node wz-tree__node--sub"><v-icon icon="mdi-subdirectory-arrow-right" size="small" /> {{ s }}</li>
                <li v-if="m.rest" class="wz-tree__node wz-tree__node--rest"><v-icon icon="mdi-scale-balance" size="small" /> {{ m.rest }}</li>
            </ul>
        </li>
        <li v-if="!nodes.length" class="wz-tree__empty">{{ t('immo.wizard.meters.tree_empty') }}</li>
    </ul>
</template>

<script setup>
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'

const props = defineProps({ media: { type: Array, required: true }, units: { type: Array, required: true } })
const { t } = useI18n()
const store = immoStore()
const medium_title = (code) => store.catalogOptions('media_immo').find(o => o.value === code)?.label || code

const nodes = computed(() => props.media.map((m, i) => {
    const code = m.medium_code || m.medium
    const pattern = m.template || 'none'
    const has_main = ['main_with_rest', 'main_only'].includes(pattern)
    const has_subs = ['main_with_rest', 'unit_meters_only'].includes(pattern)
    const bearer = m.residual_bearer || 'owner'
    const sub_label = m.submeters?.[0]?.label || medium_title(code)
    return {
        key: `${code}-${i}`, icon: 'mdi-water-outline', title: medium_title(code),
        main: has_main ? (m.main_meter?.label || t('immo.wizard.meters.main')) : '',
        subs: has_subs ? props.units.map(u => `${sub_label} · ${u.name}`) : [],
        rest: pattern === 'main_with_rest' ? t('immo.wizard.meters.rest_to', { who: bearer === 'owner' ? t('immo.wizard.meters.owner') : (props.units.find(u => String(u.unit_no ?? u.name) === String(bearer))?.name || bearer) }) : '',
    }
}))
</script>

<style scoped>
.wz-tree, .wz-tree ul { list-style: none; margin: 0; padding-left: var(--oserp-gap-lg); }
.wz-tree { padding-left: 0; }
.wz-tree__node { padding: var(--oserp-gap-xs) 0; }
.wz-tree__node--rest { color: var(--oserp-text-muted); }
.wz-tree__empty { color: var(--oserp-text-muted); }
</style>
