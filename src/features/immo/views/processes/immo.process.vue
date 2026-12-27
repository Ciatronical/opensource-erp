<!-- src/features/immo/views/processes/immo.process.vue -->
<!--
    Vorgangs-Ausführung: links die Schrittliste (Status, Fälligkeit, Zweige, Unter-Vorgänge), rechts der aktive Schritt
    je Schrittart, darunter Verlauf, Fristen, Klärungspunkte, Dokumente und Notizen. Aktionen: Erledigen, Überspringen
    (nur mit Begründung), Zurücksetzen, Wiederholen, Vorgang abbrechen, Rechtsprüfung.
-->
<template>
    <div class="immo-proc">
        <page-header :title="process?.name || t('immo.process.title')" :subtitle="subtitle" :back-to="{ name: 'immo-processes' }">
            <template v-if="process" #actions>
                <v-btn variant="text" size="small" icon="mdi-refresh" :aria-label="t('immo.refresh')" :loading="loading" @click="load" />
                <v-btn variant="tonal" size="small" prepend-icon="mdi-scale-balance" @click="compliance_open = true">{{ t('immo.compliance.title') }}</v-btn>
                <v-btn v-if="!finished && store.can('process.manage')" variant="tonal" size="small" color="error" prepend-icon="mdi-close-circle-outline" @click="cancel_open = true">{{ t('immo.process.cancel.button') }}</v-btn>
            </template>
        </page-header>

        <v-progress-linear v-if="loading && !process" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal">
            {{ error.isMissing || error.code === 'IMMO_NOT_FOUND' ? t('immo.process.not_found') : store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>

        <template v-else-if="process">
            <div class="immo-proc__summary">
                <immo-ref-link :entity_type="process.entity_type" :entity_id="process.entity_id" />
                <v-chip size="small" variant="tonal" :color="STATUS_COLORS[process.status_code]">{{ catLabel('process_statuses_immo', process.status_code, process.status_code) }}</v-chip>
                <v-chip v-if="progress?.is_overdue" size="small" color="error" variant="flat">{{ t('immo.process.overdue') }}</v-chip>
                <v-chip v-if="process.due_on" size="small" variant="outlined" prepend-icon="mdi-calendar">{{ formatDate(process.due_on) }}</v-chip>
                <span class="immo-proc__bar">
                    <v-progress-linear :model-value="progress?.percent_done || 0" height="8" rounded color="primary" />
                    <span class="immo-proc__bar-text">{{ progress?.steps_done }} / {{ progress?.steps_mandatory }}</span>
                </span>
            </div>
            <v-alert v-if="finished" :type="process.status_code === 'done' ? 'success' : 'warning'" variant="tonal" class="mb-4">
                {{ process.status_code === 'done' ? t('immo.process.finished_done', { date: formatDate(process.finished_on) }) : t('immo.process.finished_cancelled', { date: formatDate(process.finished_on) }) }}
                <template v-if="process.result_code"> · {{ catLabel('process_results_immo', process.result_code, process.result_code) }}</template>
                <template v-if="process.cancelled_reason"> – {{ process.cancelled_reason }}</template>
            </v-alert>

            <div class="immo-proc__grid">
                <section-card :title="t('immo.process.steps')" icon="mdi-format-list-checks" class="immo-proc__steps">
                    <immo-process-steps :steps="current_steps" :selected="selected_code" :children="children" @select="select" />
                </section-card>
                <section-card :title="t('immo.process.active_step')" icon="mdi-play-circle-outline" class="immo-proc__panel">
                    <immo-process-step-panel
                        v-if="selected_step"
                        :key="selected_step.id"
                        :process="process"
                        :step="selected_step"
                        :def="def_of(selected_step.code)"
                        :defs="defs"
                        :steps="current_steps"
                        :context="context"
                        :deadlines="deadlines"
                        :forms="forms"
                        :templates="templates"
                        @changed="load"
                    />
                    <p v-else class="immo-proc__none">{{ t('immo.process.no_step') }}</p>
                </section-card>
            </div>

            <section-card :title="t('immo.process.related')" icon="mdi-paperclip" class="immo-proc__related">
                <v-tabs v-model="tab" density="comfortable" show-arrows>
                    <v-tab value="history">{{ t('immo.process.tab.history') }}</v-tab>
                    <v-tab value="deadlines">{{ t('immo.process.tab.deadlines') }} <v-chip v-if="deadlines.length" size="x-small" class="ml-2">{{ deadlines.length }}</v-chip></v-tab>
                    <v-tab value="clarifications">{{ t('immo.process.tab.clarifications') }}</v-tab>
                    <v-tab value="documents">{{ t('immo.process.tab.documents') }}</v-tab>
                    <v-tab value="notes">{{ t('immo.process.tab.notes') }}</v-tab>
                </v-tabs>
                <div class="immo-proc__tabbody">
                    <ul v-if="tab === 'history'" class="immo-proc__history">
                        <li v-for="s in history" :key="s.id">
                            <v-icon :icon="STATUS_ICONS[s.status_code]" :color="STATUS_COLORS[s.status_code]" size="small" />
                            <span class="immo-proc__h-text">
                                <strong>{{ s.name }}</strong>
                                <span v-if="s.iteration > 1" class="immo-proc__h-meta"> · {{ t('immo.process.round', { n: s.iteration }) }}</span>
                                <span class="immo-proc__h-meta"> · {{ catLabel('process_step_statuses_immo', s.status_code, s.status_code) }}</span>
                                <span v-if="s.done_on" class="immo-proc__h-meta"> · {{ formatDate(s.done_on) }}</span>
                                <span v-if="s.decision_code" class="immo-proc__h-meta"> · {{ immoLabel(`immo.process.decision.${s.decision_code}`, s.decision_code) }}</span>
                                <span v-if="s.skipped_reason" class="immo-proc__h-meta"> · {{ s.skipped_reason }}</span>
                                <span v-if="!s.is_current" class="immo-proc__h-meta"> · {{ t('immo.process.superseded') }}</span>
                            </span>
                        </li>
                        <li v-if="!history.length" class="immo-proc__none">{{ t('immo.process.history_empty') }}</li>
                    </ul>
                    <template v-else-if="tab === 'deadlines'">
                        <p v-if="!deadlines.length" class="immo-proc__none">{{ t('immo.process.deadlines_empty') }}</p>
                        <ul v-else class="immo-proc__history">
                            <li v-for="d in deadlines" :key="d.id">
                                <v-icon icon="mdi-calendar-clock-outline" size="small" />
                                <span class="immo-proc__h-text">
                                    <strong>{{ d.title }}</strong>
                                    <span class="immo-proc__h-meta"> · {{ formatDate(d.due_on) }}</span>
                                    <span v-if="d.legal_basis" class="immo-proc__h-meta"> · {{ d.legal_basis }}</span>
                                    <span class="immo-proc__h-meta"> · {{ catLabel('deadline_statuses_immo', d.status_code, d.status_code) }}</span>
                                </span>
                            </li>
                        </ul>
                    </template>
                    <immo-attachment-tab v-else :kind="tab" entity_type="process" :entity_id="process.id" />
                </div>
            </section-card>
        </template>

        <immo-compliance-dialog v-if="process" v-model="compliance_open" :entity_type="process.entity_type" :entity_id="process.entity_id" :title="t('immo.compliance.title')" />

        <v-dialog v-model="cancel_open" max-width="480">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.process.cancel.title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="cancel_open = false" /></v-card-title>
                <v-card-text>
                    <p class="immo-proc__hint">{{ t('immo.process.cancel.text') }}</p>
                    <v-textarea v-model="cancel_reason" :label="t('immo.process.reason')" rows="3" auto-grow autofocus :error-messages="cancel_error" />
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="cancel_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="error" variant="flat" :loading="cancelling" @click="do_cancel">{{ t('immo.process.cancel.button') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { catItems, catLabel } from '../../composables/useImmoCatalog.js'
import { computed, onMounted, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, immoLabel } from '../../composables/useImmoFormat.js'
import { STATUS_COLORS, STATUS_ICONS, STEP_CLOSED, loadForms, loadTemplateSteps, loadTemplates } from '../../composables/useImmoProcess.js'
import { loadEntityTypes, typeLabel } from '../../composables/useImmoRefs.js'
import ImmoRefLink from '../../components/immo-ref-link.vue'
import ImmoAttachmentTab from '../../components/immo-attachment-tab.vue'
import ImmoProcessSteps from '../../components/processes/immo-process-steps.vue'
import ImmoProcessStepPanel from '../../components/processes/immo-process-step-panel.vue'
import ImmoComplianceDialog from '../../components/compliance/immo-compliance-dialog.vue'

const { t } = useI18n()
const route = useRoute()
const router = useRouter()
const store = immoStore()

const data = ref(null)
const defs = ref([])
const forms = ref({})
const templates = ref([])
const loading = ref(false)
const error = ref(null)
const tab = ref('history')
const compliance_open = ref(false)
const cancel_open = ref(false)
const cancel_reason = ref('')
const cancel_error = ref('')
const cancelling = ref(false)
const selected_code = ref('')

const process = computed(() => data.value?.process || null)
const progress = computed(() => data.value?.progress || null)
const context = computed(() => data.value?.context || {})
const deadlines = computed(() => data.value?.deadlines || [])
const children = computed(() => data.value?.children || [])
const all_steps = computed(() => data.value?.steps || [])
const current_steps = computed(() => all_steps.value.filter(s => s.is_current))
const history = computed(() => [...all_steps.value].sort((a, b) => (a.iteration - b.iteration) || (a.step_no - b.step_no)).filter(s => s.is_current ? STEP_CLOSED.includes(s.status_code) : true))
const finished = computed(() => ['done', 'cancelled'].includes(process.value?.status_code))
const subtitle = computed(() => (process.value ? `${typeLabel(process.value.entity_type)} · ${t('immo.process.started', { date: formatDate(process.value.started_on) })}` : ''))
const selected_step = computed(() => current_steps.value.find(s => s.code === selected_code.value) || null)
const def_of = code => defs.value.find(d => d.code === code) || null

function default_selection() {
    const q = route.query.step
    if (q && current_steps.value.some(s => s.code === q)) return String(q)
    const open = current_steps.value.find(s => ['open', 'in_progress', 'waiting', 'blocked', 'failed'].includes(s.status_code))
    return open?.code || current_steps.value[current_steps.value.length - 1]?.code || ''
}

function select(code) {
    selected_code.value = code
    router.replace({ query: { ...route.query, step: code } })
}

async function load() {
    loading.value = true
    error.value = null
    try {
        await loadEntityTypes().catch(() => {})
        const res = await store.immoCall('immo_process_get', { process_id: Number(route.params.id) })
        data.value = res
        const p = res.process
        const [d, f, tp] = await Promise.all([
            loadTemplateSteps(p.template_code, p.template_version).catch(() => []),
            loadForms(),
            loadTemplates().catch(() => []),
        ])
        defs.value = d
        forms.value = f
        templates.value = tp
        const keep = current_steps.value.some(s => s.code === selected_code.value)
        // nach einer Aktion zum nächsten offenen Schritt springen, wenn der gewählte erledigt ist
        const sel = current_steps.value.find(s => s.code === selected_code.value)
        if (!keep || (sel && STEP_CLOSED.includes(sel.status_code))) selected_code.value = default_selection()
    } catch (e) {
        error.value = e
        data.value = null
    } finally {
        loading.value = false
    }
}

async function do_cancel() {
    if (cancel_reason.value.trim().length < 3) { cancel_error.value = t('immo.compliance.reason_short', { n: 3 }); return }
    cancelling.value = true
    try {
        await store.immoCall('immo_process_cancel', { process_id: process.value.id, reason: cancel_reason.value.trim() }, { toast: true })
        cancel_open.value = false
        cancel_reason.value = ''
        await load()
    } catch { /* Einblendung */ } finally {
        cancelling.value = false
    }
}

onMounted(() => { selected_code.value = ''; load() })
watch(() => route.params.id, () => { selected_code.value = ''; load() })
</script>

<style scoped>
.immo-proc__summary { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap); margin-bottom: var(--oserp-gap-lg); }
.immo-proc__bar { display: flex; align-items: center; gap: var(--oserp-gap-sm); flex: 1 1 200px; max-width: 360px; }
.immo-proc__bar-text { color: var(--oserp-text-muted); font-size: 0.85em; white-space: nowrap; }
.immo-proc__grid { display: grid; grid-template-columns: minmax(260px, 1fr) minmax(0, 2fr); gap: var(--oserp-gap-lg); margin-bottom: var(--oserp-gap-lg); align-items: start; }
.immo-proc__tabbody { padding-top: var(--oserp-gap); }
.immo-proc__history { list-style: none; padding: 0; display: flex; flex-direction: column; gap: var(--oserp-gap-sm); }
.immo-proc__history li { display: flex; gap: var(--oserp-gap); align-items: flex-start; }
.immo-proc__h-text { overflow-wrap: anywhere; }
.immo-proc__h-meta { color: var(--oserp-text-muted); font-size: 0.9em; }
.immo-proc__none { color: var(--oserp-text-muted); }
.immo-proc__hint { color: var(--oserp-text-muted); margin-bottom: var(--oserp-gap); }
@media (max-width: 900px) {
    .immo-proc__grid { grid-template-columns: 1fr; }
}
</style>
