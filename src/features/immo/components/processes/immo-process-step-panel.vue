<!-- src/features/immo/components/processes/immo-process-step-panel.vue -->
<!--
    Aktiver Schritt eines Vorgangs (rechts in der Ausführung). Der Inhalt richtet sich nach der Schrittart aus den Daten
    (process_step_kinds_immo): Eingabe, Entscheidung, Dokument anfordern, Schreiben erzeugen, Versand, Frist, Prüfung,
    Zahlung, Buchung, KI-Auslesung, Benachrichtigung, Warten auf Dritte, Unter-Vorgang, Freigabe.

    Aktionen: Erledigen, Überspringen (nur mit Begründung), Zurücksetzen, Wiederholen (neue Runde).
    Props: process, step (Instanz), def (Schrittdefinition), defs (alle Definitionen), steps (alle Instanzen),
           context, deadlines, forms
    Events: changed (Vorgang neu laden)
-->
<template>
    <div class="immo-pstep">
        <header class="immo-pstep__head">
            <v-icon :icon="STEP_ICONS[step.step_kind_code]" />
            <div class="immo-pstep__headtext">
                <h2 class="immo-pstep__title">{{ step.name }}</h2>
                <div class="immo-pstep__chips">
                    <v-chip size="x-small" variant="tonal">{{ catLabel('process_step_kinds_immo', step.step_kind_code, step.step_kind_code) }}</v-chip>
                    <v-chip size="x-small" variant="tonal" :color="STATUS_COLORS[step.status_code]">{{ catLabel('process_step_statuses_immo', step.status_code, step.status_code) }}</v-chip>
                    <v-chip v-if="!step.is_mandatory" size="x-small" variant="outlined">{{ t('immo.process.optional') }}</v-chip>
                    <v-chip v-if="step.due_on" size="x-small" variant="outlined" prepend-icon="mdi-calendar">{{ formatDate(step.due_on) }}</v-chip>
                    <v-chip v-if="def?.assignee_role_code" size="x-small" variant="outlined" prepend-icon="mdi-account-outline">{{ catLabel('role_types_immo', def.assignee_role_code, def.assignee_role_code) }}</v-chip>
                    <v-chip v-if="step.legal_ref" size="x-small" variant="outlined" prepend-icon="mdi-scale-balance">{{ step.legal_ref }}</v-chip>
                </div>
            </div>
        </header>
        <p v-if="def?.description" class="immo-pstep__desc">{{ def.description }}</p>

        <!-- Abgeschlossen: Ergebnis zeigen -->
        <template v-if="closed">
            <v-alert :type="step.status_code === 'done' ? 'success' : 'info'" variant="tonal" density="compact" class="mb-3">
                <template v-if="step.status_code === 'done'">{{ t('immo.process.step.done_on', { date: formatDate(step.done_on) }) }}</template>
                <template v-else-if="step.status_code === 'skipped'">{{ t('immo.process.step.skipped') }}: {{ step.skipped_reason }}</template>
                <template v-else>{{ t('immo.process.step.not_applicable') }}</template>
            </v-alert>
            <dl v-if="summary.length" class="immo-pstep__summary">
                <template v-for="row in summary" :key="row.key"><dt>{{ row.label }}</dt><dd>{{ row.value }}</dd></template>
            </dl>
            <div v-if="can_reset || can_repeat" class="immo-pstep__actions">
                <v-btn v-if="can_reset" variant="tonal" size="small" prepend-icon="mdi-undo" @click="open_reason('reset')">{{ t('immo.process.action.reset') }}</v-btn>
                <v-btn v-if="can_repeat" variant="tonal" size="small" prepend-icon="mdi-repeat" @click="open_reason('repeat')">{{ t('immo.process.action.repeat') }}</v-btn>
            </div>
        </template>

        <!-- Offen: Eingabe je Schrittart -->
        <template v-else>
            <v-alert v-if="!ready" type="info" variant="tonal" density="compact" class="mb-3">
                {{ t('immo.process.step.waiting_for', { names: waiting_names }) }}
            </v-alert>

            <!-- Entscheidung -->
            <section v-if="kind === 'decision'" class="immo-pstep__block">
                <p class="immo-pstep__label">{{ t('immo.process.step.choose') }}</p>
                <div class="immo-pstep__choices">
                    <button v-for="o in decision_options" :key="o.value" type="button" class="immo-pstep__choice" :class="{ 'immo-pstep__choice--on': decision === o.value }" :aria-pressed="decision === o.value" @click="decision = o.value">
                        <span class="immo-pstep__choice-name">{{ o.label }}</span>
                        <span v-if="o.target" class="immo-pstep__choice-target">{{ o.target }}</span>
                    </button>
                </div>
            </section>

            <!-- Eingabe -->
            <section v-if="kind === 'input'" class="immo-pstep__block">
                <template v-if="form">
                    <p class="immo-pstep__label">{{ form.name }}</p>
                    <p v-if="form.description" class="immo-pstep__hint">{{ form.description }}</p>
                    <div v-if="form.entity_type_code && form_table" class="immo-pstep__row">
                        <v-btn variant="tonal" prepend-icon="mdi-plus" :disabled="!can_write" @click="record_dialog = true">{{ t('immo.process.step.create_record', { name: typeLabel(form.entity_type_code) }) }}</v-btn>
                        <v-chip v-if="created_record" size="small" color="success" variant="tonal" prepend-icon="mdi-check">{{ t('immo.process.step.record_saved', { label: created_record.label }) }}</v-chip>
                    </div>
                </template>
                <p v-else-if="def?.form_code" class="immo-pstep__hint">{{ t('immo.process.step.form_missing', { code: def.form_code }) }}</p>
            </section>

            <!-- Dokument anfordern / hochladen -->
            <section v-if="kind === 'document_in'" class="immo-pstep__block">
                <p v-if="def?.document_type_code" class="immo-pstep__hint">{{ t('immo.process.step.document_type', { name: catLabel('document_types_immo', def.document_type_code, def.document_type_code) }) }}</p>
                <div class="immo-pstep__row">
                    <v-btn variant="tonal" prepend-icon="mdi-file-upload-outline" @click="upload_dialog = true">{{ t('immo.process.step.upload') }}</v-btn>
                    <v-chip v-if="document_id" size="small" color="success" variant="tonal" prepend-icon="mdi-check">{{ t('immo.process.step.uploaded', { id: document_id }) }}</v-chip>
                </div>
            </section>

            <!-- Schreiben / Dokument erzeugen -->
            <section v-if="kind === 'document_out'" class="immo-pstep__block">
                <v-alert type="info" variant="tonal" density="compact">
                    {{ t('immo.process.step.letter_placeholder', { name: def?.letter_type_code ? catLabel('letter_types_immo', def.letter_type_code, def.letter_type_code) : '' }) }}
                </v-alert>
            </section>

            <!-- Frist -->
            <section v-if="kind === 'deadline'" class="immo-pstep__block">
                <dl class="immo-pstep__summary">
                    <template v-if="deadline_due"><dt>{{ t('immo.process.step.deadline_due') }}</dt><dd><strong>{{ formatDate(deadline_due) }}</strong></dd></template>
                    <template v-else><dt>{{ t('immo.process.step.deadline_due') }}</dt><dd>{{ deadline_pending }}</dd></template>
                    <template v-if="legal_basis"><dt>{{ t('immo.compliance.legal_ref') }}</dt><dd>{{ legal_basis }}</dd></template>
                    <template v-if="def?.deadline_offset_days"><dt>{{ t('immo.process.step.deadline_offset') }}</dt><dd>{{ t('immo.process.step.days', { n: def.deadline_offset_days }) }}</dd></template>
                    <template v-if="def?.deadline_type_code"><dt>{{ t('immo.process.step.deadline_type') }}</dt><dd>{{ catLabel('deadline_types_immo', def.deadline_type_code, def.deadline_type_code) }}</dd></template>
                </dl>
            </section>

            <!-- Prüfung -->
            <section v-if="kind === 'check'" class="immo-pstep__block">
                <template v-if="def?.rule_code">
                    <p class="immo-pstep__hint">{{ t('immo.process.step.check_rule', { code: def.rule_code }) }}</p>
                    <immo-compliance-panel :entity_type="process.entity_type" :entity_id="process.entity_id" :rule_code="def.rule_code" @status="comp_status = $event" />
                </template>
                <p v-else class="immo-pstep__hint">{{ t('immo.process.step.check_manual', { name: def?.target_function || '' }) }}</p>
            </section>

            <!-- Warten auf Dritte -->
            <section v-if="kind === 'wait_external'" class="immo-pstep__block">
                <p class="immo-pstep__hint">{{ def?.wait_event_code ? t('immo.process.step.wait_event', { event: def.wait_event_code }) : t('immo.process.step.wait_generic') }}</p>
                <p v-if="step.wait_until" class="immo-pstep__hint">{{ t('immo.process.step.wait_until', { date: formatDate(step.wait_until) }) }}</p>
                <v-btn v-if="def?.wait_event_code" variant="tonal" prepend-icon="mdi-bell-ring-outline" :loading="busy" :disabled="!can_write" @click="signal">{{ t('immo.process.step.signal') }}</v-btn>
            </section>

            <!-- Zahlung / Buchung -->
            <section v-if="kind === 'payment' || kind === 'posting'" class="immo-pstep__block">
                <v-alert type="info" variant="tonal" density="compact" class="mb-3">{{ t('immo.process.step.payment_hint') }}</v-alert>
                <v-row dense>
                    <v-col cols="12" sm="4"><immo-field v-model="vals.result_amount" :column="col('amount', 'money')" entity="processes_immo" /></v-col>
                    <v-col cols="12" sm="4"><immo-field v-model="vals.result_on" :column="col('on', 'date')" entity="processes_immo" /></v-col>
                    <v-col cols="12" sm="4"><immo-field v-model="vals.result_reference" :column="col('reference', 'text')" entity="processes_immo" /></v-col>
                </v-row>
            </section>

            <!-- KI-Auslesung -->
            <section v-if="kind === 'ai_extract'" class="immo-pstep__block">
                <v-alert type="info" variant="tonal" density="compact">{{ t('immo.process.step.ai_placeholder') }}</v-alert>
            </section>

            <!-- Versand -->
            <section v-if="kind === 'dispatch'" class="immo-pstep__block">
                <v-alert type="info" variant="tonal" density="compact" class="mb-3">{{ t('immo.process.step.dispatch_hint') }}</v-alert>
                <v-row dense>
                    <v-col cols="12" sm="6"><immo-field v-model="vals.result_sent_on" :column="col('sent_on', 'date')" entity="processes_immo" /></v-col>
                </v-row>
            </section>

            <!-- Unter-Vorgang -->
            <section v-if="kind === 'sub_process'" class="immo-pstep__block">
                <p class="immo-pstep__hint">{{ t('immo.process.step.sub_template', { name: sub_template_name }) }}</p>
                <div class="immo-pstep__row">
                    <v-btn v-if="step.sub_process_id" variant="tonal" prepend-icon="mdi-open-in-new" :to="{ name: 'immo-process', params: { id: String(step.sub_process_id) } }">{{ t('immo.process.sub.open') }}</v-btn>
                    <v-btn v-else-if="!def?.auto_start_sub" variant="tonal" prepend-icon="mdi-sitemap-outline" :loading="busy" :disabled="!ready || !can_write" @click="start_sub">{{ t('immo.process.sub.start') }}</v-btn>
                    <span v-else class="immo-pstep__hint">{{ t('immo.process.sub.auto') }}</span>
                </div>
                <v-alert v-if="sub_unavailable" type="warning" variant="tonal" density="compact" class="mt-3">{{ t('immo.process.sub.unavailable') }}</v-alert>
            </section>

            <!-- Freigabe / Benachrichtigung -->
            <section v-if="kind === 'review'" class="immo-pstep__block">
                <v-alert type="info" variant="tonal" density="compact">{{ t('immo.process.step.review_hint') }}</v-alert>
            </section>

            <!-- Felder, die spätere Schritte brauchen -->
            <section v-if="provided.length" class="immo-pstep__block">
                <p class="immo-pstep__label">{{ t('immo.process.step.provides') }}</p>
                <v-row dense>
                    <v-col v-for="f in provided" :key="f.part + f.key" cols="12" sm="6">
                        <immo-field v-model="vals[f.part + '_' + f.key]" :column="col(f.key, f.kind, f.required)" entity="processes_immo" :error="field_errors[f.part + '_' + f.key]" />
                    </v-col>
                </v-row>
            </section>

            <v-textarea v-model="note" :label="t('immo.process.step.note')" rows="2" auto-grow class="immo-pstep__note" />

            <div class="immo-pstep__actions">
                <v-btn color="primary" variant="flat" prepend-icon="mdi-check" :loading="busy" :disabled="!can_complete || !can_write" @click="complete">{{ complete_label }}</v-btn>
                <v-btn variant="tonal" prepend-icon="mdi-debug-step-over" :disabled="!can_write" @click="open_reason('skip')">{{ t('immo.process.action.skip') }}</v-btn>
            </div>
            <p v-if="complete_block" class="immo-pstep__hint immo-pstep__hint--block">{{ complete_block }}</p>
        </template>

        <!-- Begründung für Überspringen / Zurücksetzen / Wiederholen -->
        <v-dialog v-model="reason_dialog" max-width="480">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t(`immo.process.action.${reason_kind}_title`) }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="reason_dialog = false" /></v-card-title>
                <v-card-text>
                    <p class="immo-pstep__hint">{{ t(`immo.process.action.${reason_kind}_text`) }}</p>
                    <v-textarea v-model="reason" :label="t('immo.process.reason')" rows="3" auto-grow autofocus :error-messages="reason_error" />
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="reason_dialog = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="busy" @click="submit_reason">{{ t(`immo.process.action.${reason_kind}`) }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <immo-upload-dialog v-model="upload_dialog" :link="{ entity_type: process.entity_type, entity_id: process.entity_id }" @uploaded="on_uploaded" />
        <immo-entity-dialog v-if="form_table" v-model="record_dialog" :entity="form_table" @saved="on_record_saved" />
    </div>
</template>

<script setup>
import { catItems, catLabel } from '../../composables/useImmoCatalog.js'
import { computed, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatValue, immoLabel } from '../../composables/useImmoFormat.js'
import { STATUS_COLORS, STEP_CLOSED, STEP_ICONS, providedFields } from '../../composables/useImmoProcess.js'
import { tableOfType, typeLabel } from '../../composables/useImmoRefs.js'
import ImmoField from '../immo-field.vue'
import ImmoUploadDialog from '../immo-upload-dialog.vue'
import ImmoEntityDialog from '../immo-entity-dialog.vue'
import ImmoCompliancePanel from '../compliance/immo-compliance-panel.vue'

const props = defineProps({
    process: { type: Object, required: true },
    step: { type: Object, required: true },
    def: { type: Object, default: null },
    defs: { type: Array, default: () => [] },
    steps: { type: Array, default: () => [] },
    context: { type: Object, default: () => ({}) },
    deadlines: { type: Array, default: () => [] },
    forms: { type: Object, default: () => ({}) },
    templates: { type: Array, default: () => [] },
})
const emit = defineEmits(['changed'])
const { t } = useI18n()
const store = immoStore()

const busy = ref(false)
const note = ref('')
const decision = ref('')
const vals = reactive({})
const field_errors = reactive({})
const comp_status = ref(null)
const document_id = ref(null)
const created_record = ref(null)
const upload_dialog = ref(false)
const record_dialog = ref(false)
const reason_dialog = ref(false)
const reason_kind = ref('skip')
const reason = ref('')
const reason_error = ref('')
const sub_unavailable = ref(false)

const kind = computed(() => props.step.step_kind_code)
const closed = computed(() => STEP_CLOSED.includes(props.step.status_code))
const can_write = computed(() => store.can('process.work'))
const can_manage = computed(() => store.can('process.manage'))
const provided = computed(() => providedFields(props.defs, props.step.code))
const process_finished = computed(() => ['done', 'cancelled'].includes(props.process.status_code))

// Voraussetzungen
const deps = computed(() => props.def?.depends_on || [])
const state_of = code => props.steps.find(s => s.code === code)?.status_code
const missing_deps = computed(() => {
    return deps.value.filter(c => {
        const s = props.steps.find(x => x.code === c)
        return s && s.is_mandatory && !STEP_CLOSED.includes(state_of(c))
    })
})
const ready = computed(() => !missing_deps.value.length && !process_finished.value)
const waiting_names = computed(() => missing_deps.value.map(c => props.steps.find(s => s.code === c)?.name || c).join(', '))

// Entscheidung: Zweige aus next_rules und den Bedingungen der Folgeschritte
const decision_options = computed(() => {
    const out = new Map()
    const rules = props.def?.next_rules || {}
    for (const v of Object.keys(rules)) {
        const target = rules[v]
        let text = ''
        if (typeof target === 'string' && target.startsWith('@end:')) text = t('immo.process.step.target_end')
        else if (typeof target === 'string' && target.startsWith('@cancel:')) text = t('immo.process.step.target_cancel')
        else if (typeof target === 'string' && target.startsWith('@repeat:')) text = t('immo.process.step.target_repeat', { name: nameOf(target.slice(8)) })
        else if (target) text = t('immo.process.step.target_step', { name: nameOf(target) })
        out.set(v, { value: v, target: text })
    }
    const scan = c => {
        if (!c || typeof c !== 'object') return
        if (c.path === `${props.step.code}.decision`) (Array.isArray(c.value) ? c.value : [c.value]).forEach(v => { if (v !== undefined && !out.has(String(v))) out.set(String(v), { value: String(v), target: '' }) })
        Object.values(c).forEach(scan)
    }
    props.defs.forEach(d => scan(d.applies_when))
    return [...out.values()].map(o => ({ ...o, label: immoLabel(`immo.process.decision.${o.value}`, humanize(o.value)) }))
})
const nameOf = code => props.steps.find(s => s.code === code)?.name || code
const humanize = k => { const s = String(k).replace(/[_.]+/g, ' '); return s.charAt(0).toUpperCase() + s.slice(1) }

// Eingabe
const form = computed(() => (props.def?.form_code ? props.forms[props.def.form_code] || null : null))
const form_table = computed(() => (form.value?.entity_type_code ? tableOfType(form.value.entity_type_code) : null))

const col = (name, kind_name, required = false) => ({
    name, kind: { number: 'number', boolean: 'boolean', date: 'date', money: 'money', text: 'text' }[kind_name] || 'text',
    label: immoLabel(`immo.process.key.${name}`, humanize(name)), required,
})

// Frist
const own_deadline = computed(() => props.deadlines.find(d => props.step.due_on && d.due_on === props.step.due_on) || props.deadlines.find(d => d.deadline_type_code && d.deadline_type_code === props.def?.deadline_type_code))
const deadline_due = computed(() => props.step.due_on || own_deadline.value?.due_on || null)
const legal_basis = computed(() => own_deadline.value?.legal_basis || props.def?.legal_ref || '')
const deadline_pending = computed(() => {
    const anchor = props.def?.deadline_anchor
    if (!anchor) return t('immo.process.step.deadline_manual')
    if (anchor === 'process.started') return formatDate(props.process.started_on)
    const code = anchor.split('.')[0]
    return t('immo.process.step.deadline_after', { name: nameOf(code) })
})

const sub_template_name = computed(() => props.templates.find(x => x.code === props.def?.sub_template_code)?.name || props.def?.sub_template_code || '')

// Zusammenfassung abgeschlossener Schritte
const summary = computed(() => {
    const c = props.context?.[props.step.code]
    const rows = []
    if (!c) return rows
    if (c.decision) rows.push({ key: 'decision', label: t('immo.process.step.decision'), value: immoLabel(`immo.process.decision.${c.decision}`, humanize(c.decision)) })
    for (const part of ['input', 'result']) {
        for (const [k, v] of Object.entries(c[part] || {})) {
            if (v === null || v === '') continue
            const label = k === 'note' ? t('immo.process.step.note') : immoLabel(`immo.process.key.${k}`, humanize(k))
            const kindName = typeof v === 'boolean' ? 'boolean' : (/^\d{4}-\d{2}-\d{2}$/.test(String(v)) ? 'date' : 'text')
            rows.push({ key: part + k, label, value: formatValue({ kind: kindName, name: k }, v) })
        }
    }
    return rows
})

// Erledigen
const complete_label = computed(() => ({
    decision: t('immo.process.action.decide'), review: t('immo.process.action.approve'), check: t('immo.process.action.confirm_check'),
}[kind.value] || t('immo.process.action.complete')))
const complete_block = computed(() => {
    if (!ready.value) return t('immo.process.step.not_ready')
    if (kind.value === 'decision' && !decision.value) return t('immo.process.step.choose_first')
    if (kind.value === 'check' && comp_status.value?.blocking) return t('immo.process.step.blocked_by_compliance')
    const missing = provided.value.find(f => f.required && !present(vals[f.part + '_' + f.key]))
    if (missing) return t('immo.process.step.field_required', { name: humanize(missing.key) })
    return ''
})
const can_complete = computed(() => !complete_block.value && !busy.value)
const present = v => v !== null && v !== undefined && v !== ''

const can_reset = computed(() => ['done', 'skipped'].includes(props.step.status_code) && !process_finished.value && can_manage.value)
const can_repeat = computed(() => props.step.status_code === 'done' && !process_finished.value && can_manage.value)

function build_payload() {
    const input = {}
    const result = {}
    if (note.value.trim()) input.note = note.value.trim()
    for (const f of provided.value) {
        const v = vals[f.part + '_' + f.key]
        if (present(v)) (f.part === 'input' ? input : result)[f.key] = v
    }
    for (const [k, v] of Object.entries(vals)) {
        if (k.startsWith('result_') && present(v) && !(k.slice(7) in result)) result[k.slice(7)] = v
    }
    if (document_id.value) result.document_id = document_id.value
    if (created_record.value) result[`${form.value.entity_type_code}_id`] = created_record.value.key
    const payload = { process_id: props.process.id ?? props.process.process_id, step_code: props.step.code }
    if (Object.keys(input).length) payload.input = input
    if (Object.keys(result).length) payload.result = result
    if (kind.value === 'decision') payload.decision = decision.value
    return payload
}

async function complete() {
    busy.value = true
    try {
        await store.immoCall('immo_process_complete_step', build_payload(), { toast: true })
        emit('changed')
        store.refreshCounters().catch(() => {})
    } catch { /* Einblendung zeigt den Fehler */ } finally {
        busy.value = false
    }
}

function open_reason(k) {
    reason_kind.value = k
    reason.value = ''
    reason_error.value = ''
    reason_dialog.value = true
}

async function submit_reason() {
    const min = k => (k === 'skip' ? 10 : 3)
    if (reason.value.trim().length < min(reason_kind.value)) {
        reason_error.value = t('immo.compliance.reason_short', { n: min(reason_kind.value) })
        return
    }
    busy.value = true
    const fn = { skip: 'immo_process_skip_step', reset: 'immo_process_reset_step', repeat: 'immo_process_repeat_step' }[reason_kind.value]
    try {
        await store.immoCall(fn, { process_id: props.process.id ?? props.process.process_id, step_code: props.step.code, reason: reason.value.trim() }, { toast: true })
        reason_dialog.value = false
        emit('changed')
    } catch { /* Einblendung */ } finally {
        busy.value = false
    }
}

async function signal() {
    busy.value = true
    try {
        const res = await store.immoCall('immo_process_signal', { event: props.def.wait_event_code, entity_type: props.process.entity_type, entity_id: props.process.entity_id }, { toast: true })
        if (!res.woken) store.showError({ code: 'IMMO_NOTHING_WOKEN', message: t('immo.process.step.nothing_woken'), params: {} })
        emit('changed')
    } catch { /* Einblendung */ } finally {
        busy.value = false
    }
}

async function start_sub() {
    busy.value = true
    sub_unavailable.value = false
    try {
        await store.immoCall('immo_process_start_sub', { process_id: props.process.id ?? props.process.process_id, step_code: props.step.code })
        emit('changed')
    } catch (e) {
        if (e.isMissing) sub_unavailable.value = true
        else store.showError(e)
    } finally {
        busy.value = false
    }
}

function on_uploaded(out) {
    if (out?.document_id) document_id.value = out.document_id
}
function on_record_saved(res) {
    created_record.value = { key: res.key, label: res.label || ('#' + res.key) }
}

// Beim Wechsel des Schritts Eingaben zurücksetzen
watch(() => props.step.id, () => {
    note.value = ''
    decision.value = ''
    Object.keys(vals).forEach(k => delete vals[k])
    document_id.value = null
    created_record.value = null
    comp_status.value = null
    sub_unavailable.value = false
    if (kind.value === 'dispatch') vals.result_sent_on = new Date().toISOString().slice(0, 10)
}, { immediate: true })
</script>

<style scoped>
.immo-pstep__head { display: flex; gap: var(--oserp-gap); align-items: flex-start; margin-bottom: var(--oserp-gap); }
.immo-pstep__headtext { min-width: 0; }
.immo-pstep__title { font-size: var(--oserp-section-title-size); font-weight: var(--oserp-section-title-weight); overflow-wrap: anywhere; }
.immo-pstep__chips { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs); margin-top: var(--oserp-gap-xs); }
.immo-pstep__desc { color: var(--oserp-text-muted); margin-bottom: var(--oserp-gap); }
.immo-pstep__block { margin-bottom: var(--oserp-gap); }
.immo-pstep__label { font-weight: 600; margin-bottom: var(--oserp-gap-xs); }
.immo-pstep__hint { color: var(--oserp-text-muted); font-size: 0.9em; margin-bottom: var(--oserp-gap-sm); }
.immo-pstep__hint--block { color: rgb(var(--v-theme-error)); margin-top: var(--oserp-gap-sm); }
.immo-pstep__row { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap); }
.immo-pstep__choices { display: grid; grid-template-columns: repeat(auto-fill, minmax(200px, 1fr)); gap: var(--oserp-gap); }
.immo-pstep__choice { display: flex; flex-direction: column; gap: var(--oserp-gap-xs); text-align: left; padding: var(--oserp-gap); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); background: var(--oserp-surface); cursor: pointer; color: inherit; }
.immo-pstep__choice:hover, .immo-pstep__choice:focus-visible { border-color: var(--oserp-primary); outline: none; }
.immo-pstep__choice--on { border-color: var(--oserp-primary); background: var(--oserp-primary-soft); }
.immo-pstep__choice-name { font-weight: 600; }
.immo-pstep__choice-target { color: var(--oserp-text-muted); font-size: 0.85em; }
.immo-pstep__summary { display: grid; grid-template-columns: max-content 1fr; gap: var(--oserp-gap-xs) var(--oserp-gap); margin-bottom: var(--oserp-gap); }
.immo-pstep__summary dt { color: var(--oserp-text-muted); }
.immo-pstep__summary dd { margin: 0; overflow-wrap: anywhere; }
.immo-pstep__actions { display: flex; flex-wrap: wrap; gap: var(--oserp-gap); }
.immo-pstep__note { margin-top: var(--oserp-gap); }
</style>
