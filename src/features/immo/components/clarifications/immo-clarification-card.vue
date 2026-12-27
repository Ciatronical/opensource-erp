<!-- src/features/immo/components/clarifications/immo-clarification-card.vue -->
<!--
    Ein Klärungspunkt (A20): Frage, Erläuterung, Bezug, Dringlichkeit, getroffene Annahme; Beantworten je Antwortart,
    Zurückstellen, Verwerfen (mit Begründung). Hat die Antwort eine Folgeaktion, wird sie vor dem Übernehmen angezeigt
    („Mit dieser Antwort wird … gesetzt“) und muss bestätigt werden.

    Props: item (Zeile aus immoClarificationsList)
    Events: changed
-->
<template>
    <article class="immo-clar" :class="{ 'immo-clar--block': item.blocks_finalize }">
        <header class="immo-clar__head">
            <v-icon :icon="item.blocks_finalize ? 'mdi-lock-alert-outline' : 'mdi-help-circle-outline'" :color="item.blocks_finalize ? 'error' : undefined" />
            <h3 class="immo-clar__question">{{ question_text }}</h3>
        </header>
        <div class="immo-clar__chips">
            <v-chip size="x-small" variant="tonal">{{ catLabel('clarification_topics_immo', item.topic_code, item.topic_code) }}</v-chip>
            <v-chip size="x-small" variant="tonal" :color="priority_color">{{ catLabel('priority_levels_immo', item.priority_code, item.priority_code) }}</v-chip>
            <v-chip v-if="item.blocks_finalize" size="x-small" variant="flat" color="error">{{ t('immo.clarification.blocks') }}</v-chip>
            <v-chip v-if="item.status_code === 'snoozed'" size="x-small" variant="outlined" prepend-icon="mdi-sleep">{{ t('immo.clarification.snoozed_until', { date: formatDate(item.snoozed_until) }) }}</v-chip>
            <v-chip v-if="item.due_on" size="x-small" variant="outlined" prepend-icon="mdi-calendar">{{ formatDate(item.due_on) }}</v-chip>
            <immo-ref-link v-if="item.entity_type && item.entity_id" :entity_type="item.entity_type" :entity_id="item.entity_id" :label="item.entity_label || item.ref_label || item.label || ''" class="immo-clar__ref" />
        </div>
        <template v-if="item.explanation">
            <p class="immo-clar__expl" :class="{ 'immo-clar__expl--clamp': long_expl && !expl_open }">{{ item.explanation }}</p>
            <v-btn v-if="long_expl" variant="text" size="x-small" class="immo-clar__more" :append-icon="expl_open ? 'mdi-chevron-up' : 'mdi-chevron-down'" @click="expl_open = !expl_open">{{ t(expl_open ? 'immo.clarification.less' : 'immo.clarification.more') }}</v-btn>
        </template>
        <p v-if="item.assumption_text" class="immo-clar__assume"><v-icon size="small">mdi-lightbulb-on-outline</v-icon> {{ t('immo.clarification.assumption', { text: item.assumption_text }) }}</p>

        <div v-if="!open" class="immo-clar__actions">
            <v-btn color="primary" variant="flat" prepend-icon="mdi-pencil-outline" @click="start">{{ t('immo.clarification.answer') }}</v-btn>
            <v-btn variant="tonal" size="small" prepend-icon="mdi-sleep" @click="snooze_open = true">{{ t('immo.clarification.snooze') }}</v-btn>
            <v-btn variant="text" size="small" prepend-icon="mdi-close-circle-outline" @click="dismiss_open = true">{{ t('immo.clarification.dismiss') }}</v-btn>
        </div>

        <div v-else class="immo-clar__form">
            <template v-if="type === 'text'"><v-textarea v-model="answer" :label="t('immo.clarification.your_answer')" rows="2" auto-grow autofocus /></template>
            <template v-else-if="type === 'yes_no'">
                <div class="immo-clar__yn">
                    <v-btn :variant="answer === true ? 'flat' : 'tonal'" :color="answer === true ? 'primary' : undefined" @click="answer = true">{{ t('immo.yes') }}</v-btn>
                    <v-btn :variant="answer === false ? 'flat' : 'tonal'" :color="answer === false ? 'primary' : undefined" @click="answer = false">{{ t('immo.no') }}</v-btn>
                </div>
            </template>
            <template v-else-if="type === 'choice'">
                <v-radio-group v-model="answer"><v-radio v-for="c in choices" :key="c.value" :value="c.value" :label="c.label" /></v-radio-group>
            </template>
            <template v-else-if="type === 'multi_choice'">
                <v-checkbox v-for="c in choices" :key="c.value" v-model="answer" :value="c.value" :label="c.label" multiple density="compact" />
            </template>
            <template v-else-if="type === 'number' || type === 'amount'">
                <v-text-field v-model="answer" type="number" step="any" :label="t('immo.clarification.your_answer')" :suffix="type === 'amount' ? '€' : ''" autofocus />
            </template>
            <template v-else-if="type === 'date'">
                <v-text-field v-model="answer" type="date" :label="t('immo.clarification.your_answer')" autofocus />
            </template>
            <template v-else-if="type === 'record_ref' || type === 'party_ref'">
                <immo-field v-if="ref_column" v-model="answer" :column="ref_column" entity="clarifications_immo" />
                <v-text-field v-else v-model="answer" type="number" :label="t('immo.clarification.your_answer')" />
            </template>
            <template v-else-if="type === 'document_upload'">
                <div class="immo-clar__yn">
                    <v-btn variant="tonal" prepend-icon="mdi-file-upload-outline" @click="upload_open = true">{{ t('immo.process.step.upload') }}</v-btn>
                    <v-chip v-if="answer" size="small" color="success" variant="tonal" prepend-icon="mdi-check">{{ t('immo.process.step.uploaded', { id: answer }) }}</v-chip>
                </div>
            </template>
            <div v-if="item.suggested_answer !== null && item.suggested_answer !== undefined" class="immo-clar__sugg">
                {{ t('immo.clarification.suggested', { value: suggested_text }) }}
                <v-btn size="x-small" variant="text" @click="answer = normalize(item.suggested_answer)">{{ t('immo.clarification.take_over') }}</v-btn>
            </div>
            <v-alert v-if="answer_error" type="error" variant="tonal" density="compact" class="mt-2">{{ answer_error }}</v-alert>
            <div class="immo-clar__actions">
                <v-btn variant="text" size="small" @click="open = false">{{ t('immo.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" prepend-icon="mdi-check" :disabled="!has_answer" :loading="busy" @click="review">{{ t('immo.clarification.submit') }}</v-btn>
            </div>
        </div>

        <!-- Folgeaktion bestätigen -->
        <v-dialog v-model="confirm_open" max-width="520">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.clarification.follow_title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="confirm_open = false" /></v-card-title>
                <v-card-text>
                    <p><strong>{{ t('immo.clarification.your_answer') }}:</strong> {{ answer_text }}</p>
                    <v-alert type="info" variant="tonal" density="compact" class="mt-3">{{ follow_text }}</v-alert>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="confirm_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="busy" @click="submit">{{ t('immo.clarification.follow_confirm') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <v-dialog v-model="snooze_open" max-width="400">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.clarification.snooze') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="snooze_open = false" /></v-card-title>
                <v-card-text>
                    <v-text-field v-model="until" type="date" :min="tomorrow" :label="t('immo.clarification.until')" autofocus />
                    <div class="immo-clar__quick">
                        <v-btn v-for="d in [1, 7, 30]" :key="d" size="x-small" variant="tonal" @click="until = plus(d)">{{ t('immo.clarification.in_days', { n: d }) }}</v-btn>
                    </div>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="snooze_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :disabled="!until" :loading="busy" @click="snooze">{{ t('immo.clarification.snooze') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <v-dialog v-model="dismiss_open" max-width="460">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.clarification.dismiss') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="dismiss_open = false" /></v-card-title>
                <v-card-text>
                    <p class="immo-clar__expl">{{ t('immo.clarification.dismiss_text') }}</p>
                    <v-textarea v-model="reason" :label="t('immo.process.reason')" rows="3" auto-grow autofocus />
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="dismiss_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :disabled="!reason.trim()" :loading="busy" @click="dismiss">{{ t('immo.clarification.dismiss') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <immo-upload-dialog v-model="upload_open" :link="item.entity_type && item.entity_id ? { entity_type: item.entity_type, entity_id: item.entity_id } : null" @uploaded="answer = $event.document_id" />
    </article>
</template>

<script setup>
import { catItems, catLabel } from '../../composables/useImmoCatalog.js'
import { computed, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import i18n from '@/i18n/index.js'
import { immoStore } from '../../stores/immo.store.js'
import { entityLabel, fieldLabel, formatDate } from '../../composables/useImmoFormat.js'
import { tableOfType } from '../../composables/useImmoRefs.js'
import ImmoRefLink from '../immo-ref-link.vue'
import ImmoField from '../immo-field.vue'
import ImmoUploadDialog from '../immo-upload-dialog.vue'

const props = defineProps({ item: { type: Object, required: true } })
const emit = defineEmits(['changed'])
const { t } = useI18n()
const store = immoStore()

const expl_open = ref(false)
const long_expl = computed(() => (props.item.explanation || '').length > 220)
const open = ref(false)
const answer = ref(null)
const answer_error = ref('')
const busy = ref(false)
const confirm_open = ref(false)
const snooze_open = ref(false)
const dismiss_open = ref(false)
const upload_open = ref(false)
const until = ref('')
const reason = ref('')
const follow = ref(null)

const type = computed(() => props.item.answer_type_code || 'text')
const iso = d => d.toISOString().slice(0, 10)
const plus = n => { const d = new Date(); d.setDate(d.getDate() + n); return iso(d) }
const tomorrow = computed(() => plus(1))

const question_text = computed(() => {
    const k = props.item.question_key
    if (k && i18n.global.te(k)) return i18n.global.t(k, props.item.question_params || {})
    return props.item.question
})
const priority_color = computed(() => ({ urgent: 'error', high: 'warning' }[props.item.priority_code]))

const choices = computed(() => (props.item.choices || []).map(c => (typeof c === 'object' ? { value: c.value, label: c.label || String(c.value) } : { value: c, label: String(c) })))
const ref_column = computed(() => {
    const table = type.value === 'party_ref' ? 'parties_immo' : tableOfType(props.item.entity_type)
    return table ? { name: 'answer', label: t('immo.clarification.your_answer'), kind: 'reference', ref: { type: 'record', entity: table } } : null
})

const normalize = v => (type.value === 'multi_choice' ? (Array.isArray(v) ? v : [v]) : (v && typeof v === 'object' && 'value' in v ? v.value : v))
const has_answer = computed(() => (Array.isArray(answer.value) ? answer.value.length > 0 : answer.value !== null && answer.value !== undefined && answer.value !== ''))
const answer_text = computed(() => {
    const a = answer.value
    if (type.value === 'yes_no') return t(a ? 'immo.yes' : 'immo.no')
    if (type.value === 'date') return formatDate(a)
    if (type.value === 'choice') return choices.value.find(c => c.value === a)?.label || String(a)
    if (type.value === 'multi_choice') return (a || []).map(v => choices.value.find(c => c.value === v)?.label || v).join(', ')
    return String(a ?? '')
})
const suggested_text = computed(() => {
    const s = props.item.suggested_answer
    if (typeof s === 'boolean') return t(s ? 'immo.yes' : 'immo.no')
    return Array.isArray(s) ? s.join(', ') : String(s?.value ?? s)
})

function start() {
    open.value = true
    answer_error.value = ''
    answer.value = type.value === 'multi_choice' ? [] : null
}

// Folgeaktion (Zielspalte, Zieltabelle) beim Datensatz nachladen, damit der Benutzer vor dem Übernehmen sieht, was geschieht
async function review() {
    answer_error.value = ''
    busy.value = true
    try {
        const kind = props.item.follow_up_kind_code
        if (kind && kind !== 'none') {
            const rec = await store.immoCall('entityGet', { entity: 'clarifications_immo', id: props.item.id })
            follow.value = rec.values || {}
            confirm_open.value = true
        } else {
            await submit()
        }
    } catch (e) {
        answer_error.value = store.errorText(e)
    } finally {
        busy.value = false
    }
}

const follow_text = computed(() => {
    const f = follow.value || {}
    const kind = props.item.follow_up_kind_code
    if (kind === 'set_field') {
        return t('immo.clarification.follow.set_field', {
            field: f.follow_up_target_column ? fieldLabel(f.follow_up_target_table, f.follow_up_target_column, f.follow_up_target_column) : '',
            entity: f.follow_up_target_table ? entityLabel(f.follow_up_target_table, f.follow_up_target_table) : '',
            id: f.follow_up_target_id ?? '',
        })
    }
    if (kind === 'create_record') return t('immo.clarification.follow.create_record', { entity: f.follow_up_target_table ? entityLabel(f.follow_up_target_table, f.follow_up_target_table) : '' })
    if (kind === 'create_deadline') return t('immo.clarification.follow.create_deadline')
    if (kind === 'run_function') return t('immo.clarification.follow.run_function')
    return t('immo.clarification.follow.proposal', { name: catLabel('follow_up_kinds_immo', kind, kind) })
})

async function submit() {
    busy.value = true
    answer_error.value = ''
    try {
        let value = answer.value
        if (['number', 'amount'].includes(type.value) && value !== '') value = Number(value)
        await store.immoCall('immoClarificationsAnswer', { id: props.item.id, answer: { value } })
        confirm_open.value = false
        open.value = false
        store.refreshCounters().catch(() => {})
        emit('changed')
    } catch (e) {
        confirm_open.value = false
        answer_error.value = store.errorText(e)
    } finally {
        busy.value = false
    }
}

async function snooze() {
    busy.value = true
    try {
        await store.immoCall('immoClarificationsSnooze', { id: props.item.id, until: until.value }, { toast: true })
        snooze_open.value = false
        emit('changed')
    } catch { /* Einblendung */ } finally {
        busy.value = false
    }
}

async function dismiss() {
    busy.value = true
    try {
        await store.immoCall('immoClarificationsDismiss', { id: props.item.id, reason: reason.value.trim() }, { toast: true })
        dismiss_open.value = false
        emit('changed')
    } catch { /* Einblendung */ } finally {
        busy.value = false
    }
}

</script>

<style scoped>
.immo-clar { padding: var(--oserp-gap-lg); background: var(--oserp-surface); border: 1px solid var(--oserp-border); border-left-width: 4px; border-radius: var(--oserp-radius); }
.immo-clar--block { border-left-color: rgb(var(--v-theme-error)); }
.immo-clar__head { display: flex; gap: var(--oserp-gap); align-items: flex-start; }
.immo-clar__question { font-size: var(--oserp-section-title-size); font-weight: var(--oserp-section-title-weight); overflow-wrap: anywhere; }
.immo-clar__chips { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-xs); margin: var(--oserp-gap-sm) 0; }
.immo-clar__expl { color: var(--oserp-text-muted); margin-bottom: var(--oserp-gap-sm); overflow-wrap: anywhere; }
.immo-clar__expl--clamp { display: -webkit-box; -webkit-line-clamp: 3; -webkit-box-orient: vertical; overflow: hidden; margin-bottom: 0; }
.immo-clar__more { margin-bottom: var(--oserp-gap-sm); }
.immo-clar__assume { font-size: 0.9em; margin-bottom: var(--oserp-gap-sm); }
.immo-clar__actions { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); margin-top: var(--oserp-gap-sm); }
.immo-clar__yn { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap); }
.immo-clar__sugg { color: var(--oserp-text-muted); font-size: 0.9em; }
.immo-clar__quick { display: flex; gap: var(--oserp-gap-sm); }
.immo-clar__form { margin-top: var(--oserp-gap); }
</style>
