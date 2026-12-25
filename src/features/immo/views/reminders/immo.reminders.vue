<!-- src/features/immo/views/reminders/immo.reminders.vue -->
<!--
    Fristen und Erinnerungen (Fristen-Ampel): überfällig, fällig, kommend, zurückgestellt – aus allen Quellen
    (Fristen, Empfehlungen, Klärungspunkte, Versandnachweise, Aufbewahrung …). Erledigen, Zurückstellen, Ausblenden,
    neue Frist anlegen. Quellen, die noch nicht angebunden sind, werden ausgewiesen.
-->
<template>
    <div>
        <page-header :title="t('immo.reminder.title')" :subtitle="t('immo.reminder.subtitle')">
            <template #actions>
                <v-btn variant="text" size="small" icon="mdi-refresh" :aria-label="t('immo.refresh')" :loading="loading" @click="load" />
                <v-btn color="primary" variant="flat" prepend-icon="mdi-plus" @click="create_open = true">{{ t('immo.reminder.create') }}</v-btn>
            </template>
        </page-header>

        <div class="immo-rem__lights">
            <button v-for="l in lights" :key="l.state" type="button" class="immo-rem__light" :class="{ 'immo-rem__light--on': state === l.state }" :aria-pressed="state === l.state" @click="state = state === l.state ? null : l.state">
                <v-icon icon="mdi-circle" :color="l.color" size="small" />
                <span class="immo-rem__light-n">{{ counts[l.state] || 0 }}</span>
                <span>{{ t(`immo.reminder.state.${l.state}`) }}</span>
            </button>
        </div>

        <v-progress-linear v-if="loading && !data" indeterminate />
        <v-alert v-else-if="missing" type="info" variant="tonal">{{ t('immo.dashboard.not_available') }}</v-alert>
        <v-alert v-else-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <template v-else>
            <div v-if="!shown.length" class="immo-rem__empty">
                <v-icon size="x-large">mdi-bell-check-outline</v-icon>
                <p>{{ t('immo.reminder.empty') }}</p>
                <p class="immo-rem__hint">{{ t('immo.reminder.empty_hint') }}</p>
            </div>
            <ul v-else class="immo-rem__list">
                <li v-for="r in shown" :key="r.reminder_key" class="immo-rem__item" :class="`immo-rem__item--${r.state}`">
                    <v-icon icon="mdi-circle" :color="state_color(r.state)" size="small" class="immo-rem__dot" />
                    <div class="immo-rem__main">
                        <span class="immo-rem__name">{{ reminder_title(r) }}</span>
                        <span class="immo-rem__meta">
                            <template v-if="r.due_on">{{ formatDate(r.due_on) }} · {{ distance(r.due_on) }}</template>
                            <template v-else-if="r.date_unknown || r.state === 'unknown'">{{ r.due_text || t('immo.reminder.date_unknown') }}</template>
                            <template v-if="r.params?.legal_basis"> · {{ r.params.legal_basis }}</template>
                            <template v-if="r.priority && r.priority !== 'normal'"> · {{ catLabel('priority_levels_immo', r.priority) }}</template>
                            <template v-if="r.snoozed_until"> · {{ t('immo.clarification.snoozed_until', { date: formatDate(r.snoozed_until) }) }}</template>
                        </span>
                        <immo-ref-link v-if="target_of(r)" :entity_type="target_of(r).type" :entity_id="target_of(r).id" :label="r.place || ''" class="immo-rem__ref" />
                    </div>
                    <div class="immo-rem__actions">
                        <v-btn v-if="r.source === 'deadlines_table'" size="small" variant="tonal" prepend-icon="mdi-check" @click="done(r)">{{ t('immo.reminder.done') }}</v-btn>
                        <v-btn size="small" variant="text" icon="mdi-sleep" :aria-label="t('immo.clarification.snooze')" @click="snooze_target = r; snooze_open = true" />
                        <v-btn size="small" variant="text" icon="mdi-eye-off-outline" :aria-label="t('immo.reminder.hide')" @click="hide(r)" />
                    </div>
                </li>
            </ul>
            <details v-if="skipped.length" class="immo-rem__skipped">
                <summary>{{ t('immo.reminder.skipped', { n: skipped.length }) }}</summary>
                <p class="immo-rem__hint">{{ t('immo.reminder.skipped_hint') }}</p>
                <ul><li v-for="s in skipped" :key="s.source"><code>{{ s.source }}</code></li></ul>
            </details>
        </template>

        <v-dialog v-model="snooze_open" max-width="400">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.clarification.snooze') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="snooze_open = false" /></v-card-title>
                <v-card-text>
                    <v-text-field v-model="until" type="date" :min="tomorrow" :label="t('immo.clarification.until')" autofocus />
                    <div class="immo-rem__quick"><v-btn v-for="d in [1, 7, 30]" :key="d" size="x-small" variant="tonal" @click="until = plus(d)">{{ t('immo.clarification.in_days', { n: d }) }}</v-btn></div>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="snooze_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :disabled="!until" @click="snooze">{{ t('immo.clarification.snooze') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <v-dialog v-model="create_open" max-width="560" :fullscreen="display.smAndDown.value">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.reminder.create') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="create_open = false" /></v-card-title>
                <v-card-text>
                    <v-select v-model="form.deadline_type_code" :items="type_items" :label="t('immo.reminder.type')" :error-messages="errors.deadline_type_code" />
                    <v-text-field v-model="form.title" :label="t('immo.reminder.name')" :error-messages="errors.title" />
                    <v-text-field v-model="form.due_on" type="date" :label="t('immo.clarification.due')" :error-messages="errors.due_on" />
                    <v-select v-model="form.entity_type" :items="entity_items" :label="t('immo.clarification.subject_type')" :error-messages="errors.entity_type" />
                    <immo-field v-if="subject_column" v-model="form.entity_id" :column="subject_column" entity="deadlines_immo" :error="errors.entity_id" />
                    <v-alert v-if="create_error" type="error" variant="tonal" density="compact">{{ store.errorText(create_error) }}</v-alert>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="create_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="creating" @click="create">{{ t('immo.save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, onMounted, reactive, ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import i18n from '@/i18n/index.js'
import PageHeader from '@/core/components/layout/page-header.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate } from '../../composables/useImmoFormat.js'
import { catItems, catLabel } from '../../composables/useImmoCatalog.js'
import { loadEntityTypes, tableOfType, typeLabel } from '../../composables/useImmoRefs.js'
import ImmoRefLink from '../../components/immo-ref-link.vue'
import ImmoField from '../../components/immo-field.vue'

const { t } = useI18n()
const display = useDisplay()
const store = immoStore()

const data = ref(null)
const loading = ref(false)
const missing = ref(false)
const error = ref(null)
const state = ref(null)
const snooze_open = ref(false)
const snooze_target = ref(null)
const until = ref('')
const create_open = ref(false)
const creating = ref(false)
const create_error = ref(null)
const types_ready = ref(false)
const errors = reactive({})
const form = reactive({ deadline_type_code: 'follow_up', title: '', due_on: '', entity_type: 'building', entity_id: null })

const lights = [
    { state: 'overdue', color: 'error' }, { state: 'due', color: 'warning' }, { state: 'upcoming', color: 'success' }, { state: 'unknown', color: 'info' }, { state: 'snoozed', color: undefined },
]
const state_color = s => lights.find(l => l.state === s)?.color
const counts = computed(() => data.value?.counts || {})
const reminders = computed(() => data.value?.reminders || [])
const skipped = computed(() => data.value?.skipped || [])
const shown = computed(() => reminders.value.filter(r => !state.value || r.state === state.value))
const type_items = computed(() => catItems('deadline_types_immo'))
const entity_items = computed(() => (types_ready.value ? ['building', 'unit', 'contract', 'party', 'plot'].map(c => ({ value: c, title: typeLabel(c) })) : []))
const subject_column = computed(() => {
    const table = form.entity_type ? tableOfType(form.entity_type) : null
    return table ? { name: 'entity_id', label: typeLabel(form.entity_type), kind: 'reference', required: true, ref: { type: 'record', entity: table } } : null
})
watch(() => form.entity_type, () => { form.entity_id = null })

const iso = d => d.toISOString().slice(0, 10)
const plus = n => { const d = new Date(); d.setDate(d.getDate() + n); return iso(d) }
const tomorrow = computed(() => plus(1))

function distance(due) {
    const days = Math.round((new Date(due + 'T00:00:00') - new Date(iso(new Date()) + 'T00:00:00')) / 86400000)
    if (days === 0) return t('immo.reminder.today')
    return days < 0 ? t('immo.reminder.days_ago', { n: -days }) : t('immo.reminder.in_days', { n: days })
}
function reminder_title(r) {
    if (r.text_key && i18n.global.te(r.text_key)) return i18n.global.t(r.text_key, r.params || {})
    return r.title || r.reminder_key
}
function target_of(r) {
    if (r.params?.on_entity_type && r.params?.on_entity_id) return { type: r.params.on_entity_type, id: r.params.on_entity_id }
    if (r.entity_type && r.entity_id) return { type: r.entity_type, id: r.entity_id }
    return null
}

async function load() {
    loading.value = true
    error.value = null
    missing.value = false
    try {
        await loadEntityTypes().then(() => { types_ready.value = true }).catch(() => {})
        data.value = await store.immoCall('immoRemindersList', {})
        store.refreshCounters().catch(() => {})
    } catch (e) {
        if (e.isMissing) missing.value = true
        else error.value = e
    } finally {
        loading.value = false
    }
}

async function done(r) {
    try { await store.immoCall('immoDeadlinesDone', { id: r.entity_id }, { toast: true }); await load() } catch { /* Einblendung */ }
}
async function snooze() {
    try {
        await store.immoCall('immoRemindersSnooze', { reminder_key: snooze_target.value.reminder_key, until: until.value }, { toast: true })
        snooze_open.value = false
        await load()
    } catch { /* Einblendung */ }
}
async function hide(r) {
    try { await store.immoCall('immoRemindersDismiss', { reminder_key: r.reminder_key }, { toast: true }); await load() } catch { /* Einblendung */ }
}

async function create() {
    Object.keys(errors).forEach(k => delete errors[k])
    for (const k of ['deadline_type_code', 'title', 'due_on', 'entity_type', 'entity_id']) if (!form[k]) errors[k] = t('immo.error.IMMO_REQUIRED')
    if (Object.keys(errors).length) return
    creating.value = true
    create_error.value = null
    try {
        await store.immoCall('immoDeadlinesSave', { deadline_type_code: form.deadline_type_code, title: form.title.trim(), due_on: form.due_on, entity_type: form.entity_type, entity_id: form.entity_id })
        create_open.value = false
        Object.assign(form, { title: '', due_on: '', entity_id: null })
        await load()
    } catch (e) {
        create_error.value = e
    } finally {
        creating.value = false
    }
}

onMounted(load)
</script>

<style scoped>
.immo-rem__lights { display: flex; flex-wrap: wrap; gap: var(--oserp-gap); margin-bottom: var(--oserp-gap-lg); }
.immo-rem__light { display: inline-flex; align-items: center; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-sm) var(--oserp-gap-lg); background: var(--oserp-surface); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); cursor: pointer; color: inherit; }
.immo-rem__light--on { border-color: var(--oserp-primary); background: var(--oserp-primary-soft); }
.immo-rem__light-n { font-weight: 700; font-size: 1.1em; }
.immo-rem__list { list-style: none; padding: 0; display: flex; flex-direction: column; gap: var(--oserp-gap-sm); max-width: var(--oserp-content-max); }
.immo-rem__item { display: flex; align-items: flex-start; gap: var(--oserp-gap); padding: var(--oserp-gap); background: var(--oserp-surface); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius-sm); }
.immo-rem__dot { margin-top: 4px; }
.immo-rem__main { display: flex; flex-direction: column; flex: 1; min-width: 0; }
.immo-rem__name { font-weight: 600; overflow-wrap: anywhere; }
.immo-rem__meta { color: var(--oserp-text-muted); font-size: 0.85em; overflow-wrap: anywhere; }
.immo-rem__actions { display: flex; align-items: center; flex-wrap: wrap; justify-content: flex-end; }
.immo-rem__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-sm); color: var(--oserp-text-muted); padding: var(--oserp-gap-xl); text-align: center; }
.immo-rem__hint { color: var(--oserp-text-muted); }
.immo-rem__skipped { margin-top: var(--oserp-gap-lg); color: var(--oserp-text-muted); }
.immo-rem__quick { display: flex; gap: var(--oserp-gap-sm); }
@media (max-width: 600px) {
    .immo-rem__item { flex-wrap: wrap; }
    .immo-rem__actions { width: 100%; justify-content: flex-start; }
}
</style>
