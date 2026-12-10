<!-- src/features/immo/components/processes/immo-process-steps.vue -->
<!--
    Schrittliste eines Vorgangs (links in der Ausführung): Status, Fälligkeit, übersprungen/erledigt,
    nicht anwendbare Zweige (gedämpft) und aufklappbare Unter-Vorgänge.

    Props: steps (aktuelle Runde), selected (Schrittcode), children (Unter-Vorgänge)
    Events: select(code)
-->
<template>
    <ol class="immo-psteps">
        <li v-for="s in steps" :key="s.id" :class="{ 'immo-psteps__item--dim': s.status_code === 'not_applicable' }">
            <button
                type="button"
                class="immo-psteps__btn"
                :class="{ 'immo-psteps__btn--active': s.code === selected }"
                :aria-current="s.code === selected ? 'step' : undefined"
                @click="emit('select', s.code)"
            >
                <v-icon :icon="STATUS_ICONS[s.status_code] || 'mdi-circle-outline'" :color="STATUS_COLORS[s.status_code]" size="small" class="immo-psteps__status" />
                <span class="immo-psteps__text">
                    <span class="immo-psteps__name">{{ s.name }}</span>
                    <span class="immo-psteps__meta">
                        <v-icon :icon="STEP_ICONS[s.step_kind_code]" size="x-small" />
                        {{ catLabel('process_step_kinds_immo', s.step_kind_code, s.step_kind_code) }}
                        <template v-if="!s.is_mandatory"> · {{ t('immo.process.optional') }}</template>
                        <template v-if="s.status_code === 'done' && s.decision_code"> · {{ decisionLabel(s.decision_code) }}</template>
                        <template v-if="s.status_code !== 'done' && s.due_on"> · {{ formatDate(s.due_on) }}</template>
                    </span>
                    <span v-if="s.status_code === 'skipped' || s.status_code === 'not_applicable'" class="immo-psteps__meta">
                        {{ catLabel('process_step_statuses_immo', s.status_code, s.status_code) }}<template v-if="s.skipped_reason">: {{ s.skipped_reason }}</template>
                    </span>
                </span>
                <v-btn
                    v-if="child_of(s)"
                    :icon="open[s.id] ? 'mdi-chevron-up' : 'mdi-chevron-down'"
                    size="x-small"
                    variant="text"
                    :aria-label="t('immo.process.sub.toggle')"
                    @click.stop="toggle(s)"
                />
            </button>
            <div v-if="child_of(s) && open[s.id]" class="immo-psteps__child">
                <router-link :to="{ name: 'immo-process', params: { id: String(child_of(s).process_id) } }" class="immo-psteps__child-link">
                    {{ child_of(s).name }} ({{ child_of(s).steps_done }} / {{ child_of(s).steps_mandatory }})
                </router-link>
                <v-progress-linear v-if="child_loading[s.id]" indeterminate />
                <ul v-else class="immo-psteps__child-steps">
                    <li v-for="c in child_steps[s.id] || []" :key="c.id">
                        <v-icon :icon="STATUS_ICONS[c.status_code] || 'mdi-circle-outline'" :color="STATUS_COLORS[c.status_code]" size="x-small" /> {{ c.name }}
                    </li>
                </ul>
            </div>
        </li>
    </ol>
</template>

<script setup>
import { catItems, catLabel } from '../../composables/useImmoCatalog.js'
import { reactive } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, immoLabel } from '../../composables/useImmoFormat.js'
import { STATUS_COLORS, STATUS_ICONS, STEP_ICONS } from '../../composables/useImmoProcess.js'

const props = defineProps({
    steps: { type: Array, default: () => [] },
    selected: { type: String, default: '' },
    children: { type: Array, default: () => [] },
})
const emit = defineEmits(['select'])
const { t } = useI18n()
const store = immoStore()

const open = reactive({})
const child_steps = reactive({})
const child_loading = reactive({})

const child_of = s => (s.sub_process_id ? props.children.find(c => c.process_id === s.sub_process_id) || null : null)

const decisionLabel = code => immoLabel(`immo.process.decision.${code}`, code)

async function toggle(s) {
    open[s.id] = !open[s.id]
    const child = child_of(s)
    if (open[s.id] && child && !child_steps[s.id]) {
        child_loading[s.id] = true
        try {
            const res = await store.immoCall('immo_process_get', { process_id: child.process_id })
            child_steps[s.id] = (res.steps || []).filter(c => c.is_current)
        } catch {
            child_steps[s.id] = []
        } finally {
            child_loading[s.id] = false
        }
    }
}
</script>

<style scoped>
.immo-psteps { list-style: none; padding: 0; display: flex; flex-direction: column; gap: var(--oserp-gap-xs); }
.immo-psteps__item--dim { opacity: 0.55; }
.immo-psteps__btn { display: flex; align-items: flex-start; gap: var(--oserp-gap); width: 100%; text-align: left; padding: var(--oserp-gap-sm) var(--oserp-gap); border: 1px solid transparent; border-radius: var(--oserp-radius-sm); cursor: pointer; background: transparent; color: inherit; }
.immo-psteps__btn:hover, .immo-psteps__btn:focus-visible { background: var(--oserp-primary-faint); outline: none; }
.immo-psteps__btn--active { background: var(--oserp-primary-soft); border-color: var(--oserp-primary); }
.immo-psteps__status { margin-top: 2px; }
.immo-psteps__text { display: flex; flex-direction: column; flex: 1; min-width: 0; }
.immo-psteps__name { font-weight: 500; overflow-wrap: anywhere; }
.immo-psteps__meta { color: var(--oserp-text-muted); font-size: 0.8em; overflow-wrap: anywhere; }
.immo-psteps__child { margin: var(--oserp-gap-xs) 0 var(--oserp-gap-sm) var(--oserp-gap-xl); padding-left: var(--oserp-gap); border-left: 2px solid var(--oserp-border); font-size: 0.9em; }
.immo-psteps__child-link { color: var(--oserp-primary); }
.immo-psteps__child-steps { list-style: none; padding: 0; margin-top: var(--oserp-gap-xs); }
</style>
