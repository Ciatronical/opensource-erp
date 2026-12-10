<!-- src/features/immo/components/processes/immo-process-list.vue -->
<!--
    Liste der Vorgänge mit Filtern (meine, überfällig, Status, Objektart) und Fortschrittsbalken.

    Props: entity_type, entity_id (festes Objekt, z. B. aus der Objektansicht), embedded
    Events: open(process)
-->
<template>
    <div class="immo-plist">
        <div class="immo-plist__filters">
            <v-chip-group v-model="quick" multiple filter>
                <v-chip value="mine" variant="outlined" size="small">{{ t('immo.process.filter.mine') }}</v-chip>
                <v-chip value="overdue" variant="outlined" size="small">{{ t('immo.process.filter.overdue') }}</v-chip>
                <v-chip value="finished" variant="outlined" size="small">{{ t('immo.process.filter.finished') }}</v-chip>
            </v-chip-group>
            <v-select v-model="status" :items="status_items" :label="t('immo.process.filter.status')" clearable class="immo-plist__sel" />
            <v-select v-if="!entity_type" v-model="type" :items="type_items" :label="t('immo.process.filter.object')" clearable class="immo-plist__sel" />
            <v-text-field v-model="search" :label="t('immo.process.filter.search')" prepend-inner-icon="mdi-magnify" clearable class="immo-plist__sel" />
            <v-btn variant="text" icon="mdi-refresh" size="small" :aria-label="t('immo.refresh')" :loading="loading" @click="load" />
        </div>

        <v-progress-linear v-if="loading && !rows.length" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <div v-else-if="!shown.length" class="immo-plist__empty">
            <v-icon>mdi-sitemap-outline</v-icon>
            <p>{{ rows.length ? t('immo.process.list.none_filtered') : t('immo.process.list.empty') }}</p>
            <v-btn v-if="!rows.length" variant="tonal" size="small" :to="{ name: 'immo-processes', query: { tab: 'start' } }">{{ t('immo.process.list.start_first') }}</v-btn>
        </div>
        <ul v-else class="immo-plist__rows">
            <li v-for="p in shown" :key="p.process_id">
                <router-link :to="{ name: 'immo-process', params: { id: String(p.process_id) } }" class="immo-plist__row" @click="emit('open', p)">
                    <span class="immo-plist__main">
                        <span class="immo-plist__name">{{ p.name }}</span>
                        <immo-ref-link :entity_type="p.entity_type" :entity_id="p.entity_id" plain class="immo-plist__ref" />
                    </span>
                    <span class="immo-plist__progress">
                        <v-progress-linear :model-value="p.percent_done || 0" height="8" rounded :color="p.status_code === 'done' ? 'success' : 'primary'" />
                        <span class="immo-plist__steps">{{ p.steps_done }} / {{ p.steps_mandatory }}</span>
                    </span>
                    <span class="immo-plist__state">
                        <v-chip size="x-small" variant="tonal" :color="STATUS_COLORS[p.status_code]">{{ catLabel('process_statuses_immo', p.status_code) }}</v-chip>
                        <v-chip v-if="p.is_overdue" size="x-small" variant="flat" color="error">{{ t('immo.process.overdue') }}</v-chip>
                        <span v-if="p.due_on" class="immo-plist__due">{{ formatDate(p.due_on) }}</span>
                    </span>
                </router-link>
            </li>
        </ul>
    </div>
</template>

<script setup>
import { catItems, catLabel } from '../../composables/useImmoCatalog.js'
import { computed, onMounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate } from '../../composables/useImmoFormat.js'
import { STATUS_COLORS } from '../../composables/useImmoProcess.js'
import { loadEntityTypes, typeLabel } from '../../composables/useImmoRefs.js'
import ImmoRefLink from '../immo-ref-link.vue'

const props = defineProps({
    entity_type: { type: String, default: '' },
    entity_id: { type: [Number, String], default: null },
})
const emit = defineEmits(['open'])
const { t } = useI18n()
const store = immoStore()

const rows = ref([])
const loading = ref(false)
const error = ref(null)
const quick = ref([])
const status = ref(null)
const type = ref(null)
const search = ref('')

async function load() {
    loading.value = true
    error.value = null
    try {
        await loadEntityTypes().catch(() => {})
        const payload = { limit: 500 }
        if (props.entity_type && props.entity_id) { payload.entity_type = props.entity_type; payload.entity_id = Number(props.entity_id) }
        rows.value = (await store.immoCall('immo_process_list', payload)).processes || []
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}
onMounted(load)
watch(() => [props.entity_type, props.entity_id], load)

const status_items = computed(() => catItems('process_statuses_immo'))
const type_items = computed(() => [...new Set(rows.value.map(r => r.entity_type))].map(c => ({ value: c, title: typeLabel(c) })))

const shown = computed(() => {
    const q = (search.value || '').trim().toLowerCase()
    const finished = quick.value.includes('finished')
    return rows.value.filter(p => {
        if (!finished && !status.value && ['done', 'cancelled'].includes(p.status_code)) return false
        if (quick.value.includes('mine') && p.assigned_employee_id !== store.boot?.employee_id) return false
        if (quick.value.includes('overdue') && !p.is_overdue) return false
        if (status.value && p.status_code !== status.value) return false
        if (type.value && p.entity_type !== type.value) return false
        if (q && !String(p.name || '').toLowerCase().includes(q)) return false
        return true
    })
})

defineExpose({ reload: load })
</script>

<style scoped>
.immo-plist__filters { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap); margin-bottom: var(--oserp-gap); }
.immo-plist__sel { flex: 0 1 200px; min-width: 150px; }
.immo-plist__rows { list-style: none; padding: 0; display: flex; flex-direction: column; gap: var(--oserp-gap-sm); }
.immo-plist__row { display: grid; grid-template-columns: minmax(0, 2fr) minmax(120px, 1fr) auto; align-items: center; gap: var(--oserp-gap-lg); padding: var(--oserp-gap); background: var(--oserp-surface); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); color: inherit; text-decoration: none; }
.immo-plist__row:hover, .immo-plist__row:focus-visible { border-color: var(--oserp-primary); outline: none; }
.immo-plist__main { display: flex; flex-direction: column; min-width: 0; }
.immo-plist__name { font-weight: 600; overflow-wrap: anywhere; }
.immo-plist__ref { color: var(--oserp-text-muted); }
.immo-plist__progress { display: flex; align-items: center; gap: var(--oserp-gap-sm); }
.immo-plist__steps { color: var(--oserp-text-muted); font-size: 0.8em; white-space: nowrap; }
.immo-plist__state { display: flex; align-items: center; gap: var(--oserp-gap-xs); flex-wrap: wrap; justify-content: flex-end; }
.immo-plist__due { color: var(--oserp-text-muted); font-size: 0.85em; }
.immo-plist__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-sm); color: var(--oserp-text-muted); padding: var(--oserp-gap-xl); text-align: center; }
@media (max-width: 700px) {
    .immo-plist__row { grid-template-columns: 1fr; gap: var(--oserp-gap-sm); }
    .immo-plist__state { justify-content: flex-start; }
}
</style>
