<!-- src/features/immo/views/clarifications/immo.clarifications.vue -->
<!--
    „Zu klären“ (A20): offene Klärungspunkte, sperrende zuerst. Antworten, Zurückstellen, Verwerfen und manuelles Anlegen.
    Filter: Thema, nur sperrende, auch zurückgestellte; gewählter Eigentümer aus der Kopfzeile.
-->
<template>
    <div>
        <page-header :title="t('immo.clarification.title')" :subtitle="t('immo.clarification.subtitle')">
            <template #actions>
                <v-btn variant="text" size="small" icon="mdi-refresh" :aria-label="t('immo.refresh')" :loading="loading" @click="load" />
                <v-btn color="primary" variant="flat" prepend-icon="mdi-plus" @click="create_open = true">{{ t('immo.clarification.create') }}</v-btn>
            </template>
        </page-header>

        <div class="immo-clars__filters">
            <v-select v-model="topic" :items="topic_items" :label="t('immo.clarification.topic')" clearable class="immo-clars__sel" />
            <v-switch v-model="blocking_only" :label="t('immo.clarification.only_blocking')" color="primary" hide-details />
            <v-switch v-model="include_snoozed" :label="t('immo.clarification.with_snoozed')" color="primary" hide-details />
        </div>

        <v-progress-linear v-if="loading && !items.length" indeterminate />
        <v-alert v-else-if="missing" type="info" variant="tonal">{{ t('immo.dashboard.not_available') }}</v-alert>
        <v-alert v-else-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <div v-else-if="!items.length" class="immo-clars__empty">
            <v-icon size="x-large">mdi-check-circle-outline</v-icon>
            <p>{{ t('immo.clarification.empty') }}</p>
            <p class="immo-clars__empty-hint">{{ t('immo.clarification.empty_hint') }}</p>
        </div>
        <template v-else>
            <p class="immo-clars__count">{{ t('immo.clarification.count', { n: items.length, blocking }) }}</p>
            <div class="immo-clars__list">
                <immo-clarification-card v-for="c in items" :key="c.id" :item="c" @changed="load" />
            </div>
        </template>

        <v-dialog v-model="create_open" max-width="640" :fullscreen="display.smAndDown.value" scrollable>
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.clarification.create') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="create_open = false" /></v-card-title>
                <v-card-text>
                    <v-select v-model="form.topic_code" :items="topic_items" :label="t('immo.clarification.topic')" />
                    <v-textarea v-model="form.question" :label="t('immo.clarification.question')" rows="2" auto-grow :error-messages="errors.question" />
                    <v-textarea v-model="form.explanation" :label="t('immo.clarification.explanation')" rows="2" auto-grow />
                    <v-select v-model="form.answer_type_code" :items="answer_items" :label="t('immo.clarification.answer_type')" />
                    <v-combobox v-if="['choice', 'multi_choice'].includes(form.answer_type_code)" v-model="form.choices" multiple chips closable-chips :label="t('immo.clarification.choices')" :error-messages="errors.choices" />
                    <v-select v-model="form.priority_code" :items="priority_items" :label="t('immo.clarification.priority')" />
                    <v-text-field v-model="form.due_on" type="date" :label="t('immo.clarification.due')" />
                    <v-switch v-model="form.blocks_finalize" :label="t('immo.clarification.blocks')" color="primary" hide-details />
                    <v-select v-model="form.entity_type" :items="type_items" :label="t('immo.clarification.subject_type')" clearable />
                    <immo-field v-if="subject_column" v-model="form.entity_id" :column="subject_column" entity="clarifications_immo" />
                    <v-alert v-if="create_error" type="error" variant="tonal" density="compact" class="mt-2">{{ store.errorText(create_error) }}</v-alert>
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
import { catItems, catLabel } from '../../composables/useImmoCatalog.js'
import { computed, onMounted, reactive, ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import { immoStore } from '../../stores/immo.store.js'
import { loadEntityTypes, tableOfType, typeLabel } from '../../composables/useImmoRefs.js'
import ImmoClarificationCard from '../../components/clarifications/immo-clarification-card.vue'
import ImmoField from '../../components/immo-field.vue'

const { t } = useI18n()
const display = useDisplay()
const store = immoStore()

const items = ref([])
const blocking = ref(0)
const loading = ref(false)
const missing = ref(false)
const error = ref(null)
const topic = ref(null)
const blocking_only = ref(false)
const include_snoozed = ref(false)

const create_open = ref(false)
const creating = ref(false)
const create_error = ref(null)
const errors = reactive({})
const form = reactive({ topic_code: 'other', question: '', explanation: '', answer_type_code: 'text', choices: [], priority_code: 'normal', due_on: '', blocks_finalize: false, entity_type: null, entity_id: null })

const topic_items = computed(() => catItems('clarification_topics_immo'))
const answer_items = computed(() => catItems('answer_types_immo'))
const priority_items = computed(() => catItems('priority_levels_immo'))
const types_ready = ref(false)
const type_items = computed(() => (types_ready.value ? ['building', 'unit', 'contract', 'party', 'plot'].map(c => ({ value: c, title: typeLabel(c) })) : []))
const subject_column = computed(() => {
    const table = form.entity_type ? tableOfType(form.entity_type) : null
    return table ? { name: 'entity_id', label: typeLabel(form.entity_type), kind: 'reference', required: true, ref: { type: 'record', entity: table } } : null
})
watch(() => form.entity_type, () => { form.entity_id = null })

async function load() {
    loading.value = true
    error.value = null
    missing.value = false
    try {
        const filter = { include_snoozed: include_snoozed.value, blocking_only: blocking_only.value }
        if (topic.value) filter.topic_code = topic.value
        const payload = { filter }
        if (store.owner_id) payload.owner_id = store.owner_id
        const res = await store.immoCall('immoClarificationsList', payload)
        items.value = res.clarifications || []
        blocking.value = res.blocking || 0
        store.refreshCounters().catch(() => {})
    } catch (e) {
        if (e.isMissing) missing.value = true
        else error.value = e
        items.value = []
    } finally {
        loading.value = false
    }
}

async function create() {
    Object.keys(errors).forEach(k => delete errors[k])
    if (!form.question.trim()) { errors.question = t('immo.error.IMMO_REQUIRED'); return }
    if (['choice', 'multi_choice'].includes(form.answer_type_code) && !form.choices.length) { errors.choices = t('immo.error.IMMO_REQUIRED'); return }
    creating.value = true
    create_error.value = null
    try {
        const payload = { topic_code: form.topic_code, question: form.question.trim(), answer_type_code: form.answer_type_code, priority_code: form.priority_code, blocks_finalize: form.blocks_finalize }
        if (form.explanation.trim()) payload.explanation = form.explanation.trim()
        if (form.due_on) payload.due_on = form.due_on
        if (['choice', 'multi_choice'].includes(form.answer_type_code)) payload.choices = form.choices
        if (form.entity_type && form.entity_id) { payload.entity_type = form.entity_type; payload.entity_id = form.entity_id }
        await store.immoCall('immoClarificationsCreate', payload)
        create_open.value = false
        Object.assign(form, { question: '', explanation: '', choices: [], due_on: '', blocks_finalize: false, entity_type: null, entity_id: null })
        await load()
    } catch (e) {
        create_error.value = e
    } finally {
        creating.value = false
    }
}

watch([topic, blocking_only, include_snoozed, () => store.owner_id], load)
onMounted(async () => {
    load()
    try { await loadEntityTypes(); types_ready.value = true } catch { /* Bezug bleibt leer */ }
})
</script>

<style scoped>
.immo-clars__filters { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-lg); margin-bottom: var(--oserp-gap-lg); }
.immo-clars__sel { flex: 0 1 260px; }
.immo-clars__count { color: var(--oserp-text-muted); margin-bottom: var(--oserp-gap); }
.immo-clars__list { display: flex; flex-direction: column; gap: var(--oserp-gap); max-width: var(--oserp-content-max); }
.immo-clars__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-sm); color: var(--oserp-text-muted); padding: var(--oserp-gap-xl); text-align: center; }
.immo-clars__empty-hint { max-width: 480px; }
</style>
