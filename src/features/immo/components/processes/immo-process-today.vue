<!-- src/features/immo/components/processes/immo-process-today.vue -->
<!--
    „Heute zu tun“: bereite offene Schritte des Benutzers (überfällige zuerst).
    Props: limit (Anzahl, 0 = alle), compact
-->
<template>
    <div>
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <div v-else-if="!items.length" class="immo-ptoday__empty">
            <v-icon>mdi-check-circle-outline</v-icon>
            <p>{{ t('immo.process.today.empty') }}</p>
            <v-btn v-if="!compact" variant="tonal" size="small" :to="{ name: 'immo-processes', query: { tab: 'start' } }">{{ t('immo.process.list.start_first') }}</v-btn>
        </div>
        <template v-else>
            <v-chip v-if="overdue" color="error" size="small" variant="tonal" class="mb-2">{{ t('immo.dashboard.overdue', { n: overdue }) }}</v-chip>
            <ul class="immo-ptoday__list">
                <li v-for="s in shown" :key="s.step_instance_id">
                    <router-link :to="{ name: 'immo-process', params: { id: String(s.process_id) }, query: { step: s.step_code } }" class="immo-ptoday__row">
                        <v-icon :icon="STEP_ICONS[s.step_kind_code]" size="small" />
                        <span class="immo-ptoday__text">
                            <span class="immo-ptoday__step">{{ s.step_name }}</span>
                            <span class="immo-ptoday__proc">{{ s.process_name }}</span>
                        </span>
                        <v-chip v-if="s.overdue_days > 0" size="x-small" color="error" variant="flat">{{ t('immo.process.days_overdue', { n: s.overdue_days }) }}</v-chip>
                        <span v-else-if="s.due_on" class="immo-ptoday__due">{{ formatDate(s.due_on) }}</span>
                    </router-link>
                </li>
            </ul>
            <v-btn v-if="limit && items.length > limit" variant="text" size="small" :to="{ name: 'immo-processes', query: { tab: 'today' } }">{{ t('immo.process.today.all', { n: items.length }) }}</v-btn>
        </template>
    </div>
</template>

<script setup>
import { computed, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate } from '../../composables/useImmoFormat.js'
import { STEP_ICONS } from '../../composables/useImmoProcess.js'

const props = defineProps({ limit: { type: Number, default: 0 }, compact: Boolean })
const { t } = useI18n()
const store = immoStore()
const items = ref([])
const overdue = ref(0)
const loading = ref(true)
const error = ref(null)

const shown = computed(() => props.limit ? items.value.slice(0, props.limit) : items.value)

async function load() {
    loading.value = true
    error.value = null
    try {
        const res = await store.immoCall('immo_process_today', { limit: 200 })
        items.value = res.items || []
        overdue.value = res.overdue || 0
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}
onMounted(load)
defineExpose({ reload: load })
</script>

<style scoped>
.immo-ptoday__list { list-style: none; padding: 0; }
.immo-ptoday__row { display: flex; align-items: center; gap: var(--oserp-gap); padding: var(--oserp-gap-sm) var(--oserp-gap-xs); color: inherit; text-decoration: none; border-bottom: 1px solid var(--oserp-border-soft); }
.immo-ptoday__row:hover, .immo-ptoday__row:focus-visible { background: var(--oserp-primary-faint); outline: none; }
.immo-ptoday__text { display: flex; flex-direction: column; flex: 1; min-width: 0; }
.immo-ptoday__step { font-weight: 500; overflow-wrap: anywhere; }
.immo-ptoday__proc { color: var(--oserp-text-muted); font-size: 0.85em; overflow-wrap: anywhere; }
.immo-ptoday__due { color: var(--oserp-text-muted); font-size: 0.85em; white-space: nowrap; }
.immo-ptoday__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-xs); color: var(--oserp-text-muted); text-align: center; padding: var(--oserp-gap-lg); }
</style>
