<!-- src/features/immo/components/processes/immo-process-start.vue -->
<!--
    Vorgang starten: Katalog der Vorlagen (Daten der Vorgangsmaschine) nach Bereich gruppiert, mit Suche.
    Nach der Wahl einer Vorlage wird der Bezug (Objekt oder Vertrag) über die Suche gewählt.

    Props: preset { entity_type, entity_id } optional (Bezug vorbelegt, z. B. aus der Objektansicht)
    Events: started(process_id)
-->
<template>
    <div class="immo-pstart">
        <v-text-field v-model="search" :label="t('immo.process.start.search')" prepend-inner-icon="mdi-magnify" clearable class="immo-pstart__search" />
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <div v-else-if="!groups.length" class="immo-pstart__empty">
            <v-icon>mdi-sitemap-outline</v-icon>
            <p>{{ t('immo.process.start.none') }}</p>
        </div>
        <section v-for="g in groups" :key="g.code" class="immo-pstart__group">
            <h3 class="immo-pstart__area">{{ catLabel('process_areas_immo', g.code, g.name) }}</h3>
            <div class="immo-pstart__grid">
                <button v-for="tpl in g.items" :key="tpl.code" type="button" class="immo-pstart__tpl" @click="choose(tpl)">
                    <span class="immo-pstart__tpl-name">{{ tpl.name }}</span>
                    <span v-if="tpl.description" class="immo-pstart__tpl-desc">{{ tpl.description }}</span>
                    <span class="immo-pstart__tpl-meta">
                        <v-chip v-if="tpl.anchor_entity_type" size="x-small" variant="tonal">{{ typeLabel(tpl.anchor_entity_type) }}</v-chip>
                        <v-chip v-if="tpl.legal_basis" size="x-small" variant="tonal" prepend-icon="mdi-scale-balance">{{ tpl.legal_basis }}</v-chip>
                    </span>
                </button>
            </div>
        </section>

        <v-dialog v-model="dialog" max-width="560" :fullscreen="display.smAndDown.value">
            <v-card v-if="picked">
                <div class="immo-pstart__dhead">
                    <h2 class="immo-pstart__dtitle">{{ picked.name }}</h2>
                    <v-spacer />
                    <v-btn icon="mdi-close" variant="text" size="small" :aria-label="t('immo.close')" @click="dialog = false" />
                </div>
                <v-card-text>
                    <p v-if="picked.description" class="immo-pstart__ddesc">{{ picked.description }}</p>
                    <p v-if="picked.legal_basis" class="immo-pstart__ddesc"><v-icon size="small">mdi-scale-balance</v-icon> {{ picked.legal_basis }}</p>
                    <immo-field
                        v-if="target_column"
                        v-model="target_id"
                        :column="target_column"
                        entity="processes_immo"
                        :label_text="target_label"
                        :error="target_error"
                    />
                    <v-alert v-else type="warning" variant="tonal" density="compact">{{ t('immo.process.start.no_anchor') }}</v-alert>
                    <v-alert v-if="start_error" type="error" variant="tonal" density="compact" class="mt-3">{{ store.errorText(start_error) }}</v-alert>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="dialog = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="starting" :disabled="!target_id" @click="start">{{ t('immo.process.start.go') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { catItems, catLabel } from '../../composables/useImmoCatalog.js'
import { computed, onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { loadTemplates } from '../../composables/useImmoProcess.js'
import { loadEntityTypes, tableOfType, typeLabel } from '../../composables/useImmoRefs.js'
import ImmoField from '../immo-field.vue'

const props = defineProps({ preset: { type: Object, default: null } })
const emit = defineEmits(['started'])
const { t } = useI18n()
const router = useRouter()
const display = useDisplay()
const store = immoStore()

const templates = ref([])
const loading = ref(true)
const error = ref(null)
const search = ref('')
const dialog = ref(false)
const picked = ref(null)
const target_id = ref(null)
const target_label = ref('')
const target_error = ref('')
const starting = ref(false)
const start_error = ref(null)

async function load() {
    loading.value = true
    error.value = null
    try {
        await loadEntityTypes()
        templates.value = await loadTemplates()
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}
onMounted(load)

const groups = computed(() => {
    const q = (search.value || '').trim().toLowerCase()
    const by = new Map()
    for (const tpl of templates.value) {
        const hay = `${tpl.name} ${tpl.description || ''} ${tpl.legal_basis || ''} ${tpl.code}`.toLowerCase()
        if (q && !hay.includes(q)) continue
        const area = tpl.area_code || '-'
        if (!by.has(area)) by.set(area, { code: area, name: area, items: [] })
        by.get(area).items.push(tpl)
    }
    return [...by.values()]
})

const target_table = computed(() => picked.value ? tableOfType(picked.value.anchor_entity_type) : null)
const target_column = computed(() => target_table.value
    ? { name: 'entity_id', label: typeLabel(picked.value.anchor_entity_type), kind: 'reference', required: true, ref: { type: 'record', entity: target_table.value } }
    : null)

function choose(tpl) {
    picked.value = tpl
    target_id.value = null
    target_label.value = ''
    target_error.value = ''
    start_error.value = null
    const p = props.preset
    if (p && p.entity_type === tpl.anchor_entity_type && p.entity_id) target_id.value = Number(p.entity_id)
    dialog.value = true
}

async function start() {
    starting.value = true
    start_error.value = null
    try {
        const res = await store.immoCall('immo_process_start', {
            template_code: picked.value.code,
            entity_type: picked.value.anchor_entity_type,
            entity_id: target_id.value,
        })
        dialog.value = false
        emit('started', res.process_id)
        router.push({ name: 'immo-process', params: { id: String(res.process_id) } })
    } catch (e) {
        start_error.value = e
    } finally {
        starting.value = false
    }
}
</script>

<style scoped>
.immo-pstart__search { max-width: 480px; }
.immo-pstart__group { margin-bottom: var(--oserp-gap-lg); }
.immo-pstart__area { font-size: var(--oserp-section-title-size); font-weight: var(--oserp-section-title-weight); margin-bottom: var(--oserp-gap-sm); }
.immo-pstart__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(260px, 1fr)); gap: var(--oserp-gap); }
.immo-pstart__tpl { display: flex; flex-direction: column; gap: var(--oserp-gap-xs); text-align: left; padding: var(--oserp-gap); background: var(--oserp-surface); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); cursor: pointer; }
.immo-pstart__tpl:hover, .immo-pstart__tpl:focus-visible { border-color: var(--oserp-primary); background: var(--oserp-primary-faint); outline: none; }
.immo-pstart__tpl-name { font-weight: 600; }
.immo-pstart__tpl-desc { color: var(--oserp-text-muted); font-size: 0.875em; display: -webkit-box; -webkit-line-clamp: 3; line-clamp: 3; -webkit-box-orient: vertical; overflow: hidden; }
.immo-pstart__tpl-meta { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs); margin-top: auto; }
.immo-pstart__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-xs); color: var(--oserp-text-muted); padding: var(--oserp-gap-lg); }
.immo-pstart__dhead { display: flex; align-items: center; padding: var(--oserp-gap-lg) var(--oserp-gap-lg) 0; }
.immo-pstart__dtitle { font-size: var(--oserp-section-title-size); font-weight: var(--oserp-section-title-weight); }
.immo-pstart__ddesc { color: var(--oserp-text-muted); margin-bottom: var(--oserp-gap); }
</style>
