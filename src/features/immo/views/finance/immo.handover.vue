<!-- src/features/immo/views/finance/immo.handover.vue -->
<!-- Übergabeprotokoll für das Handy: Wohnung und Art, Räume mit Zustand, Zählerstände, Schlüssel, Unterschrift auf dem Bildschirm (als Bilddokument) -->
<template>
    <div class="u4-stack u4-ho">
        <page-header :title="t('immo.finance.handover.title')" :subtitle="t('immo.finance.handover.subtitle')" />
        <div class="u4-stack">
            <span class="u4-small u4-muted">{{ t('immo.finance.handover.progress', { n: step, total: steps.length, name: t(`immo.finance.handover.step.${steps[step - 1]}`) }) }}</span>
            <v-progress-linear :model-value="step * 100 / steps.length" height="6" rounded color="primary" />
        </div>

        <section-card v-if="step === 1" :title="t('immo.finance.handover.step.unit')" icon="mdi-door">
            <div class="u4-stack">
                <v-autocomplete v-model="form.unit_id" :items="units" item-title="label" item-value="key" :label="t('immo.finance.handover.unit')" @update:model-value="load_unit" />
                <v-select v-model="form.kind_code" :items="catItems('handover_kinds_immo')" :label="t('immo.finance.handover.kind')" />
                <v-text-field v-model="form.handover_on" type="date" :label="t('immo.finance.handover.date')" />
                <v-text-field v-model="form.attendee" :label="t('immo.finance.handover.attendee')" />
            </div>
        </section-card>

        <section-card v-else-if="step === 2" :title="t('immo.finance.handover.step.rooms')" icon="mdi-floor-plan">
            <div class="u4-stack">
                <p v-if="!rooms.length" class="u4-note">{{ t('immo.finance.handover.no_rooms') }}</p>
                <div class="u4-row">
                    <v-text-field v-model="new_room" density="comfortable" hide-details :label="t('immo.finance.handover.new_room')" />
                    <v-btn class="u4-ho__small-btn" variant="tonal" :disabled="!new_room" @click="add_room">{{ t('immo.finance.handover.add_room') }}</v-btn>
                </div>
                <div v-for="r in rooms" :key="r.key" class="u4-card">
                    <span class="u4-card__title">{{ r.label }}</span>
                    <v-select v-model="cond[r.key].condition_code" :items="catItems('element_conditions_immo')" :label="t('immo.finance.handover.condition')" density="comfortable" hide-details />
                    <v-textarea v-model="cond[r.key].description" rows="1" auto-grow density="comfortable" hide-details :label="t('immo.finance.handover.remark')" />
                    <v-checkbox v-model="cond[r.key].claimed" :label="t('immo.finance.handover.claimed')" density="comfortable" hide-details color="primary" />
                    <handover-photos v-model="room_photos[r.key]" :label="r.label" :slot="`room-${r.key}`" />
                </div>
            </div>
        </section-card>

        <section-card v-else-if="step === 3" :title="t('immo.finance.handover.step.meters')" icon="mdi-gauge">
            <div class="u4-stack">
                <p v-if="!meters.length" class="u4-note">{{ t('immo.finance.handover.no_meters') }}</p>
                <div v-for="m in meters" :key="m.key" class="u4-card">
                    <span class="u4-card__title">{{ m.label }}</span>
                    <v-text-field v-model="reading[m.key].meter_no" density="comfortable" hide-details :label="t('immo.finance.handover.meter_no')" />
                    <v-text-field v-model="reading[m.key].value" type="number" inputmode="decimal" density="comfortable" hide-details :label="t('immo.finance.handover.reading')" />
                    <handover-photos v-model="meter_photos[m.key]" :label="m.label" :slot="`meter-${m.key}`" />
                </div>
            </div>
        </section-card>

        <section-card v-else-if="step === 4" :title="t('immo.finance.handover.step.keys')" icon="mdi-key-variant">
            <div class="u4-stack">
                <p v-if="!keys.length" class="u4-note">{{ t('immo.finance.handover.no_keys') }}</p>
                <v-checkbox v-for="k in keys" :key="k.key" v-model="key_state[k.key]" :label="`${key_title(k)} (${t(`immo.finance.handover.key_${form.kind_code === 'move_out' ? 'returned' : 'handed'}`)})`" density="comfortable" hide-details color="primary" />
            </div>
        </section-card>

        <section-card v-else :title="t('immo.finance.handover.step.sign')" icon="mdi-draw">
            <div class="u4-stack">
                <div class="u4-note" data-test="handover-summary">
                    <strong>{{ t('immo.finance.handover.summary_title') }}</strong>
                    <ul class="u4-ho__summary">
                        <li>{{ t('immo.finance.handover.summary_rooms', { n: rooms_done, total: rooms.length }) }}</li>
                        <li>{{ t('immo.finance.handover.summary_readings', { n: readings_done }) }}</li>
                        <li>{{ t('immo.finance.handover.summary_keys', { n: keys.length }) }}</li>
                        <li>{{ t('immo.finance.handover.summary_photos', { n: photo_count }) }}</li>
                    </ul>
                    <p v-if="rooms_done < rooms.length" class="u4-ho__warn">{{ t('immo.finance.handover.summary_rooms_skipped', { n: rooms.length - rooms_done }) }}</p>
                </div>
                <p class="u4-small u4-muted">{{ t('immo.finance.handover.sign_hint') }}</p>
                <div v-for="who in SIGNERS" :key="who" class="u4-stack">
                    <span class="u4-card__title">{{ t(`immo.finance.handover.sign_${who}`) }}</span>
                    <canvas :ref="el => (pads[who] = el)" class="u4-ho__pad" width="600" height="240" :aria-label="t(`immo.finance.handover.sign_${who}`)" :data-test="`handover-pad-${who}`" @pointerdown="pen_down(who, $event)" @pointermove="pen_move(who, $event)" @pointerup="pen_up" @pointerleave="pen_up" />
                    <div class="u4-row"><v-btn class="u4-ho__small-btn" variant="text" @click="clear_pad(who)">{{ t('immo.finance.handover.clear') }}</v-btn></div>
                </div>
                <v-checkbox v-model="form.create_defects" :label="t('immo.finance.handover.create_defects')" density="comfortable" hide-details color="primary" />
                <v-alert v-if="error" type="error" variant="tonal" density="comfortable">{{ store.errorText(error) }}</v-alert>
                <v-alert v-if="done" type="success" variant="tonal" density="comfortable">{{ t('immo.finance.handover.done', { id: done }) }}</v-alert>
            </div>
        </section-card>

        <div class="u4-row u4-ho__nav">
            <v-btn variant="text" size="large" :disabled="step === 1 || !!done" @click="step--">{{ t('immo.finance.handover.back') }}</v-btn>
            <v-spacer />
            <v-btn v-if="step < 5" color="primary" variant="flat" size="large" :disabled="step === 1 && !(form.unit_id && form.kind_code && form.handover_on)" @click="step++">{{ t('immo.finance.handover.next') }}</v-btn>
            <v-btn class="u4-labelled" v-else-if="!done" color="primary" variant="flat" size="large" prepend-icon="mdi-check" :loading="saving" :disabled="!signed.tenant || !signed.landlord || !store.can('operations.write')" @click="submit">{{ t('immo.finance.handover.finish') }}</v-btn>
            <v-btn v-else variant="flat" size="large" color="primary" :to="{ name: 'immo-operations' }">{{ t('immo.finance.handover.to_operations') }}</v-btn>
        </div>
    </div>
</template>

<script setup>
import { computed, nextTick, onMounted, reactive, ref, watch } from 'vue'
import { useRoute } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import * as toast from '@/core/utils/toasts.js'
import { immoStore } from '../../stores/immo.store.js'
import { uploadDocument } from '../../components/documents/documents.lib.js'
import HandoverPhotos from '../../components/finance/handover-photos.vue'
import { catItems } from '../../composables/useImmoCatalog.js'
import { compact, num, today } from '../../components/finance/finance-util.js'
import '../../components/finance/finance.css'

const { t } = useI18n()
const route = useRoute()
const store = immoStore()
const steps = ['unit', 'rooms', 'meters', 'keys', 'sign']
const step = ref(1)
const units = ref([])
const rooms = ref([])
const meters = ref([])
const keys = ref([])
const cond = reactive({})
const reading = reactive({})
const key_state = reactive({})
const room_photos = reactive({})
const meter_photos = reactive({})
const new_room = ref('')
const form = reactive({ unit_id: route.query.unit_id ? Number(route.query.unit_id) : null, kind_code: 'move_in', handover_on: today(), attendee: '', create_defects: true })
const SIGNERS = ['tenant', 'landlord']
const pads = reactive({ tenant: null, landlord: null })
const signed = reactive({ tenant: false, landlord: false })
const saving = ref(false)
const error = ref(null)
const done = ref(null)
let drawing = null

async function load_unit() {
    rooms.value = []; meters.value = []; keys.value = []
    if (!form.unit_id) return
    try {
        const [r, m, k] = await store.immoBatch([
            { fn: 'entityList', payload: { entity: 'rooms_immo', filters: [{ column: 'unit_id', op: 'eq', value: form.unit_id }], limit: 100 } },
            { fn: 'entityList', payload: { entity: 'meter_points_immo', filters: [{ column: 'unit_id', op: 'eq', value: form.unit_id }], limit: 100 } },
            { fn: 'entityList', payload: { entity: 'keys_immo', filters: [{ column: 'unit_id', op: 'eq', value: form.unit_id }], columns: ['key_no', 'key_type_code'], limit: 100 } },
        ])
        rooms.value = r.rows; meters.value = m.rows; keys.value = k.rows
        rooms.value.forEach(x => { cond[x.key] ||= { condition_code: null, description: '', claimed: false }; room_photos[x.key] ||= [] })
        meters.value.forEach(x => { reading[x.key] ||= { meter_no: '', value: '' }; meter_photos[x.key] ||= [] })
        keys.value.forEach(x => { key_state[x.key] ??= true })
    } catch (e) { store.showError(e) }
}
async function add_room() {
    if (rooms.value.some(r => (r.label || '').trim().toLowerCase() === new_room.value.trim().toLowerCase())) { toast.warning(t('immo.finance.handover.room_exists')); return }
    try {
        await store.immoCall('entitySave', { entity: 'rooms_immo', values: { unit_id: form.unit_id, name: new_room.value, room_type_code: 'other', valid_from: today() } })
        new_room.value = ''
        await load_unit()
    } catch (e) { store.showError(e) }
}

function key_title(k) { return k.values?.key_no ? `${k.values.key_no} · ${k.labels?.key_type_code || ''}` : k.label }
function token(name) { return getComputedStyle(document.documentElement).getPropertyValue(name).trim() }
function pos(who, ev) { const c = pads[who].getBoundingClientRect(); return { x: (ev.clientX - c.left) * (pads[who].width / c.width), y: (ev.clientY - c.top) * (pads[who].height / c.height) } }
function pen_down(who, ev) { drawing = who; const c = pads[who].getContext('2d'); const p = pos(who, ev); c.lineWidth = 3; c.lineCap = 'round'; c.strokeStyle = token('--oserp-paper-ink') || 'currentColor'; c.beginPath(); c.moveTo(p.x, p.y); pads[who].setPointerCapture?.(ev.pointerId) }
function pen_move(who, ev) { if (drawing !== who) return; const c = pads[who].getContext('2d'); const p = pos(who, ev); c.lineTo(p.x, p.y); c.stroke(); signed[who] = true }
function pen_up() { drawing = null }
function paint_background(who) { const c = pads[who].getContext('2d'); c.fillStyle = token('--oserp-paper') || 'Canvas'; c.fillRect(0, 0, pads[who].width, pads[who].height) }
function clear_pad(who) { const c = pads[who].getContext('2d'); c.clearRect(0, 0, pads[who].width, pads[who].height); paint_background(who); signed[who] = false }
/** Beide Unterschriften mit Beschriftung zu einem Bild zusammensetzen (ein Bilddokument am Protokoll) */
function signature_blob() {
    const w = pads.tenant.width, h = pads.tenant.height, head = 36
    const out = document.createElement('canvas'); out.width = w; out.height = (h + head) * SIGNERS.length
    const c = out.getContext('2d')
    c.fillStyle = token('--oserp-paper') || 'Canvas'; c.fillRect(0, 0, out.width, out.height)
    c.fillStyle = token('--oserp-paper-ink') || 'CanvasText'; c.font = '20px sans-serif'; c.textBaseline = 'middle'
    SIGNERS.forEach((who, i) => { c.fillText(t(`immo.finance.handover.sign_${who}`), 8, i * (h + head) + head / 2); c.drawImage(pads[who], 0, i * (h + head) + head) })
    return new Promise(ok => out.toBlob(ok, 'image/png'))
}
const rooms_done = computed(() => rooms.value.filter(r => cond[r.key]?.condition_code).length)
const readings_done = computed(() => meters.value.filter(m => reading[m.key]?.value !== '' && reading[m.key]?.value != null).length)
const photo_count = computed(() => [...Object.values(room_photos), ...Object.values(meter_photos)].reduce((n, l) => n + l.length, 0))
watch(step, async v => { if (v === 5) { await nextTick(); SIGNERS.forEach(paint_background) } })

async function submit() {
    saving.value = true
    error.value = null
    try {
        const items = rooms.value.filter(r => cond[r.key].condition_code).map(r => compact({ room_id: r.key, element_code: 'floor', condition_code: cond[r.key].condition_code, description: cond[r.key].description, claimed_from_tenant: cond[r.key].claimed || null }))
        const readings = meters.value.filter(m => reading[m.key].value !== '').map(m => ({ meter_point_id: m.key, meter_no: reading[m.key].meter_no || String(m.key), reading_value: num(reading[m.key].value), reading_on: form.handover_on }))
        const key_rows = keys.value.map(k => ({ key_id: k.key, returned: form.kind_code === 'move_out' ? !!key_state[k.key] : false }))
        const res = await store.immoCall('immoHandoverCreate', compact({
            unit_id: form.unit_id, kind_code: form.kind_code, handover_on: form.handover_on,
            attendees: form.attendee ? [{ name: form.attendee }] : null, items, readings, keys: key_rows, options: { complete: true, create_defects: form.create_defects },
        }))
        const handover_id = res.handover_id ?? res.handover?.id ?? res.id
        const blob = await signature_blob()
        const up = await uploadDocument(new File([blob], `unterschriften-${handover_id}.png`, { type: 'image/png' }), { document_type_code: 'handover_protocol', title: t('immo.finance.handover.signature_title'), links: [{ entity_type: 'handover', entity_id: handover_id }] })
        await store.immoCall('entitySave', { entity: 'handovers_immo', id: handover_id, values: { protocol_document_id: up.document_id } })
        // Fotos der Räume und Zähler als Belege am Protokoll
        const photos = [...rooms.value.map(r => [r.label, room_photos[r.key]]), ...meters.value.map(m => [m.label, meter_photos[m.key]])].flatMap(([label, list]) => (list || []).map(p => [label, p]))
        for (const [label, p] of photos) await uploadDocument(p.file, { document_type_code: 'photo', title: t('immo.finance.handover.photo_title', { name: label }), links: [{ entity_type: 'handover', entity_id: handover_id }] })
        done.value = handover_id
        toast.success(t('immo.finance.handover.saved'))
    } catch (e) { error.value = e } finally { saving.value = false }
}

onMounted(async () => {
    try { units.value = (await store.immoCall('entityList', { entity: 'units_immo', limit: 300 })).rows || [] } catch (e) { store.showError(e) }
    if (form.unit_id) load_unit()
})
</script>

<style scoped>
.u4-ho { max-width: 40rem; margin-inline: auto; width: 100%; }
.u4-ho__pad { width: 100%; height: auto; touch-action: none; border: 1px dashed var(--oserp-border); border-radius: var(--oserp-radius); background: var(--oserp-paper); }
.u4-ho__small-btn { min-height: 44px; min-width: 44px; }
.u4-ho__summary { margin: var(--oserp-gap-xs) 0 0; padding-left: var(--oserp-gap-lg); }
.u4-ho__warn { margin: var(--oserp-gap-xs) 0 0; color: rgb(var(--v-theme-warning)); font-weight: var(--oserp-section-title-weight); }
.u4-ho__nav { position: sticky; bottom: 0; padding: var(--oserp-gap); background: var(--oserp-surface); }
.u4-ho__stepper :deep(.v-stepper-item__title) { font-size: 0.7rem; }
</style>
