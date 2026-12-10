<!-- src/features/immo/components/meters/immo-round-step.vue -->
<!--
    Ein Zähler im Ablese-Rundgang (für das Handy gebaut): große Eingabe je Register ODER Foto aufnehmen. Nach dem Foto erscheint
    (sobald die Auslesung läuft) der Vorschlag zum Bestätigen; ohne KI geht alles von Hand. Speichern führt zum nächsten Zähler.

    Props: step (Zähler des Rundgangs), round, position, total, points, proposals_of_point
    Events: saved, prev, next, reload
-->
<template>
    <section class="st">
        <header class="st__head">
            <p class="st__pos">{{ t('immo.meters.round.position', { n: position, total }) }}</p>
            <h2 class="st__name"><v-icon :icon="mediumIcon(step.medium_code)" /> {{ step.name }}</h2>
            <p class="st__sub">
                <span v-if="step.serial_no">{{ t('immo.meters.node.serial', { no: step.serial_no }) }}</span>
                <span v-if="location"> · {{ location }}</span>
                <span v-if="step.unit_name"> · {{ step.unit_name }}</span>
            </p>
            <p v-if="step.previous" class="st__prev">{{ t('immo.meters.round.previous', { value: formatNumber(step.previous.value, 4), unit: unit_symbol, date: formatDate(step.previous.date) }) }}</p>
            <p v-else class="st__prev">{{ t('immo.meters.read.no_previous') }}</p>
        </header>

        <v-alert v-if="step.current && !editing" type="success" variant="tonal" density="compact" class="st__done">
            {{ t('immo.meters.round.done_value', { value: formatNumber(step.current.value, 4), unit: unit_symbol }) }}
            <template #append><v-btn size="small" variant="text" @click="editing = true">{{ t('immo.meters.round.again') }}</v-btn></template>
        </v-alert>

        <div v-if="!step.current || editing" class="st__inputs">
            <v-text-field
                v-for="r in registers" :key="r.id || 0" v-model="values[r.id || 0]" inputmode="decimal" :label="registers.length > 1 ? (r.label || r.register_type_code) : t('immo.meters.round.new_value')"
                :suffix="unitSymbol(r.unit_code || step.unit_code)" class="st__big" density="comfortable" hide-details="auto" :error-messages="field_errors[r.id || 0]" :data-test="`round-value-${r.id || 0}`"
                @keyup.enter="save"
            />
            <p v-if="hint" class="st__hint" :class="{ 'st__hint--bad': is_falling }">{{ hint }}</p>
            <v-select v-model="mode" :items="mode_items" :label="t('immo.meters.read.mode')" density="comfortable" hide-details class="st__mode" />
        </div>

        <div class="st__photo">
            <input ref="file_input" type="file" accept="image/*" capture="environment" multiple class="st__file" data-test="round-photo-input" @change="onFiles" />
            <v-btn class="meters-labelled" variant="tonal" size="large" prepend-icon="mdi-camera-outline" block @click="file_input.click()">{{ t('immo.meters.round.take_photo') }}</v-btn>
            <p class="st__hint">{{ t('immo.meters.round.photo_hint') }}</p>
            <ul v-if="photos.length" class="st__photos">
                <li v-for="p in photos" :key="p.key" class="st__thumb">
                    <img :src="p.url" :alt="p.name" />
                    <span class="st__thumb-state">
                        <v-progress-circular v-if="p.state === 'uploading'" indeterminate size="14" width="2" />
                        <v-icon v-else-if="p.state === 'error'" icon="mdi-alert-circle-outline" color="error" size="small" />
                        <v-icon v-else icon="mdi-check-circle-outline" color="success" size="small" />
                        {{ photo_state_text(p) }}
                    </span>
                </li>
            </ul>
        </div>

        <v-alert v-if="saved_findings" :type="saved_findings.length ? 'warning' : 'success'" variant="tonal" density="compact" class="st__result">
            <template v-if="!saved_findings.length">{{ t('immo.meters.batch.saved_ok') }}</template>
            <ul v-else class="st__findings"><li v-for="f in saved_findings" :key="f.id">{{ f.message }}</li></ul>
        </v-alert>
        <v-alert v-if="error" type="error" variant="tonal" density="compact" class="st__result">{{ store.errorText(error) }}</v-alert>

        <div v-if="proposals_of_point.length" class="st__proposals">
            <h3 class="st__h3">{{ t('immo.meters.round.proposal_title') }}</h3>
            <immo-round-proposal v-for="p in proposals_of_point" :key="p.id" :proposal="p" :point="proposal_point" :points="points" :key_date="round.key_date" @changed="emit('saved')" />
        </div>

        <div class="st__bar">
            <v-btn variant="text" :disabled="position <= 1" icon="mdi-chevron-left" :aria-label="t('immo.meters.round.prev')" @click="emit('prev')" />
            <v-btn v-if="!step.current || editing" color="primary" variant="flat" size="large" class="meters-labelled st__save" :loading="saving" :disabled="!any_value" prepend-icon="mdi-content-save-outline" data-test="round-save" @click="save">{{ t('immo.meters.round.save_next') }}</v-btn>
            <v-btn v-else color="primary" variant="flat" size="large" class="st__save" append-icon="mdi-chevron-right" @click="emit('next')">{{ t('immo.meters.round.next') }}</v-btn>
            <v-btn variant="text" :disabled="position >= total" icon="mdi-chevron-right" :aria-label="t('immo.meters.round.skip')" @click="emit('next')" />
        </div>
    </section>
</template>

<script setup>
import { computed, onBeforeUnmount, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatNumber } from '../../composables/useImmoFormat.js'
import ImmoRoundProposal from './immo-round-proposal.vue'
import { LINK_POINT, mediumIcon, parseNumber, READ_MODES, readMode, unitSymbol, uploadMeterDocument } from './useMeters.js'

const props = defineProps({
    step: { type: Object, required: true }, round: { type: Object, required: true }, position: { type: Number, default: 1 }, total: { type: Number, default: 1 },
    points: { type: Array, default: () => [] }, proposals_of_point: { type: Array, default: () => [] },
})
const emit = defineEmits(['saved', 'prev', 'next', 'reload'])
const { t } = useI18n()
const store = immoStore()

const registers = ref([{ id: null, label: '', unit_code: props.step.unit_code }])
const values = reactive({})
const field_errors = reactive({})
const mode = ref('manual')
const saving = ref(false)
const error = ref(null)
const editing = ref(false)
const saved_findings = ref(null)
const photos = ref([])
const file_input = ref(null)
let poll_timer = null

const mode_items = computed(() => READ_MODES.filter(m => m.key !== 'interim').map(m => ({ value: m.key, title: t(`immo.meters.mode.${m.key}`) })))
const unit_symbol = computed(() => unitSymbol(props.step.unit_code))
const location = computed(() => props.step.location_text || '')
const any_value = computed(() => registers.value.some(r => parseNumber(values[r.id || 0]) !== null))
const first_value = computed(() => parseNumber(values[registers.value[0]?.id || 0]))
const is_falling = computed(() => first_value.value !== null && props.step.previous && registers.value.length === 1 && first_value.value < Number(props.step.previous.value))
const hint = computed(() => {
    if (first_value.value === null || !props.step.previous || registers.value.length !== 1) return ''
    return is_falling.value ? t('immo.meters.read.falling') : t('immo.meters.read.diff', { value: formatNumber(first_value.value - Number(props.step.previous.value), 4), unit: unit_symbol.value })
})
const proposal_point = computed(() => ({ id: props.step.meter_point_id, name: props.step.name, unit_code: props.step.unit_code }))

async function loadRegisters() {
    registers.value = [{ id: null, label: '', unit_code: props.step.unit_code }]
    try {
        const res = await store.immoCall('getMeterTree', { meter_point_id: props.step.meter_point_id, on: props.round.key_date })
        const regs = res.tree?.[0]?.device?.registers || []
        if (regs.length) registers.value = regs
    } catch { /* ein Eingabefeld für die Messstelle genügt */ }
}

function reset() {
    for (const k of Object.keys(values)) delete values[k]
    for (const k of Object.keys(field_errors)) delete field_errors[k]
    saved_findings.value = null; error.value = null; editing.value = false; mode.value = 'manual'
    stopPoll()
    for (const p of photos.value) URL.revokeObjectURL(p.url)
    photos.value = []
}

watch(() => props.step.meter_point_id, () => { reset(); loadRegisters() }, { immediate: true })

async function save() {
    saving.value = true; error.value = null; saved_findings.value = null
    for (const k of Object.keys(field_errors)) delete field_errors[k]
    const m = readMode(mode.value)
    const list = registers.value.filter(r => parseNumber(values[r.id || 0]) !== null)
    try {
        const res = await store.immoCall('saveReadingsBatch', { round_id: props.round.id, readings: list.map(r => ({
            ...(r.id ? { register_id: r.id } : { meter_point_id: props.step.meter_point_id }),
            reading_date: props.round.key_date, value: parseNumber(values[r.id || 0]), reading_kind_code: m.reading_kind_code, source_code: m.source_code,
        })) })
        const findings = []
        let failed = false
        for (const out of res.results || []) {
            const reg = list[out.index - 1]
            if (out.ok) findings.push(...(out.findings || []))
            else { failed = true; field_errors[reg?.id || 0] = out.code === 'IMMO_DUPLICATE' ? t('immo.meters.round.duplicate') : (out.detail || out.code) }
        }
        saved_findings.value = findings
        if (!failed) { editing.value = false; emit('saved'); if (!findings.length) emit('next') }
    } catch (e) {
        error.value = e
    } finally {
        saving.value = false
    }
}

async function onFiles(ev) {
    const files = [...(ev.target.files || [])]
    ev.target.value = ''
    for (const f of files) {
        const ph = reactive({ key: `${Date.now()}:${Math.random()}`, name: f.name, url: URL.createObjectURL(f), state: 'uploading', ai: 'idle', document_id: null, message: '' })
        photos.value.push(ph)
        try {
            const out = await uploadMeterDocument(f, {
                document_type_code: 'meter_photo', title: `${props.step.name} ${formatDate(props.round.key_date)}`, doc_date: props.round.key_date,
                links: [{ entity_type: LINK_POINT, entity_id: props.step.meter_point_id }],
            })
            ph.document_id = out.document_id; ph.state = 'done'
            await enqueue(ph)
        } catch (e) {
            ph.state = 'error'; ph.message = store.errorText(e)
        }
    }
    startPoll()
}

/** Auslesung anstoßen; klappt das nicht (KI aus, keine Einwilligung …), geht der Rundgang von Hand weiter */
async function enqueue(ph) {
    try {
        await store.immoCall('immoAiEnqueue', { kind: 'meter_photo', document_ids: [ph.document_id],
            context: { entity_type: LINK_POINT, entity_id: props.step.meter_point_id, params: { meter_point_id: props.step.meter_point_id, building_id: props.round.building_id, round_id: props.round.id } } })
        ph.ai = 'waiting'
    } catch (e) {
        ph.ai = 'unavailable'; ph.message = e.isMissing ? '' : store.errorText(e)
    }
}

function photo_state_text(p) {
    if (p.state === 'uploading') return t('immo.meters.round.uploading')
    if (p.state === 'error') return p.message || t('immo.meters.round.upload_failed')
    if (proposal_for(p)) return t('immo.meters.round.proposal_ready')
    if (p.ai === 'waiting') return t('immo.meters.round.reading_photo')
    if (p.ai === 'unavailable') return t('immo.meters.round.uploaded_manual')
    return t('immo.meters.round.uploaded')
}
const proposal_for = (p) => props.proposals_of_point.find(x => x.document_id === p.document_id)

function startPoll() {
    stopPoll()
    let n = 0
    poll_timer = setInterval(() => {
        n++
        if (n > 30 || !photos.value.some(p => p.ai === 'waiting' && !proposal_for(p))) { stopPoll(); return }
        emit('reload')
    }, 4000)
}
function stopPoll() { if (poll_timer) { clearInterval(poll_timer); poll_timer = null } }
onBeforeUnmount(() => { stopPoll(); for (const p of photos.value) URL.revokeObjectURL(p.url) })
</script>

<style scoped>
.st { display: flex; flex-direction: column; gap: var(--oserp-gap-lg); padding-bottom: 5.5rem; }
.st__pos { color: var(--oserp-text-muted); font-size: 0.85rem; }
.st__name { font-size: var(--oserp-title-size); font-weight: var(--oserp-title-weight); display: flex; align-items: center; gap: var(--oserp-gap-sm); overflow-wrap: anywhere; }
.st__sub { color: var(--oserp-text-muted); }
.st__prev { font-weight: var(--oserp-section-title-weight); margin-top: var(--oserp-gap-sm); }
.st__inputs { display: flex; flex-direction: column; gap: var(--oserp-gap); }
.st__big :deep(input) { font-size: 1.75rem; font-weight: var(--oserp-section-title-weight); min-height: 3.5rem; }
.st__big :deep(.v-field__suffix) { font-size: 1.1rem; }
.st__hint { color: var(--oserp-text-muted); font-size: 0.9rem; }
.st__hint--bad { color: rgb(var(--v-theme-error)); font-weight: var(--oserp-section-title-weight); }
.st__file { display: none; }
.st__photos { list-style: none; padding: 0; margin: var(--oserp-gap) 0 0; display: flex; flex-direction: column; gap: var(--oserp-gap-sm); }
.st__thumb { display: flex; align-items: center; gap: var(--oserp-gap); }
.st__thumb img { width: 4.5rem; height: 4.5rem; object-fit: cover; border-radius: var(--oserp-radius-sm); border: 1px solid var(--oserp-border); }
.st__thumb-state { display: flex; align-items: center; gap: var(--oserp-gap-xs); font-size: 0.9rem; }
.st__findings { list-style: none; padding: 0; margin: 0; display: flex; flex-direction: column; gap: var(--oserp-gap-xs); }
.st__h3 { font-size: var(--oserp-section-title-size); font-weight: var(--oserp-section-title-weight); margin-bottom: var(--oserp-gap-sm); }
.st__proposals { display: flex; flex-direction: column; gap: var(--oserp-gap); }
.st__bar { position: fixed; left: 0; right: 0; bottom: 0; z-index: 5; display: flex; align-items: center; gap: var(--oserp-gap-sm); padding: var(--oserp-gap) var(--oserp-page-pad); background: var(--oserp-surface); border-top: 1px solid var(--oserp-border); }
.st__save { flex: 1 1 auto; min-height: 3.25rem; }
@media (min-width: 900px) {
    .st { max-width: 40rem; margin: 0 auto; }
    .st__bar { position: sticky; margin: 0 calc(-1 * var(--oserp-page-pad)); }
}
</style>
