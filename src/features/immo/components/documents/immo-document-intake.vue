<!-- src/features/immo/components/documents/immo-document-intake.vue -->
<!--
    Beleg-Eingang: Dateien ziehen, auswählen oder mit der Kamera aufnehmen (mehrere auf einmal; PDF, Bild,
    E-Rechnung als XML). Je Datei Dokumentart wählen oder erkennen lassen, dazu die Bezüge (Haus, Einheit,
    Vertrag, Zähler, Darlehen …) – ein Dokument hängt an beliebig vielen Dingen. Optional gleich auslesen lassen.
    E-Rechnungen (XML) werden strukturiert gelesen, ohne KI.

    Props: links (Vorbelegung der Bezüge), owner_id (Eigentümer), embedded (ohne Karte)
    Events: done(Liste der Ergebnisse { document_id, duplicate, name, extraction_id? })
-->
<template>
    <div class="immo-intake">
        <div
            class="immo-intake__drop"
            :class="{ 'immo-intake__drop--over': over }"
            role="button"
            tabindex="0"
            :aria-label="t('immo.documents.intake.drop_aria')"
            @dragenter.prevent="over = true"
            @dragover.prevent="over = true"
            @dragleave.prevent="over = false"
            @drop.prevent="onDrop"
            @click="pick"
            @keydown.enter.prevent="pick"
            @keydown.space.prevent="pick"
        >
            <v-icon size="x-large">mdi-tray-arrow-down</v-icon>
            <p class="immo-intake__drop-title">{{ t('immo.documents.intake.drop_title') }}</p>
            <p class="immo-intake__drop-hint">{{ t('immo.documents.intake.drop_hint') }}</p>
            <div class="immo-intake__buttons" @click.stop>
                <v-btn variant="tonal" size="small" prepend-icon="mdi-file-multiple-outline" @click="pick">{{ t('immo.documents.intake.choose') }}</v-btn>
                <v-btn variant="tonal" size="small" prepend-icon="mdi-camera-outline" @click="shoot">{{ t('immo.documents.intake.camera') }}</v-btn>
            </div>
            <input ref="file_input" class="immo-intake__input" type="file" multiple accept="application/pdf,image/*,text/plain,text/xml,application/xml,.xml" data-test="intake-file" @change="onPick">
            <input ref="camera_input" class="immo-intake__input" type="file" accept="image/*" capture="environment" @change="onPick">
        </div>

        <template v-if="queue.length">
            <ul class="immo-intake__queue">
                <li v-for="q in queue" :key="q.uid" class="immo-intake__item" :class="`immo-intake__item--${q.state}`">
                    <div class="immo-intake__file">
                        <v-icon :icon="icon_of(q)" size="small" />
                        <span class="immo-intake__name">{{ q.file.name }}</span>
                        <span class="immo-intake__size">{{ fileSize(q.file.size) }}</span>
                    </div>
                    <v-autocomplete
                        v-if="q.state === 'wait'"
                        v-model="q.type_code"
                        :items="type_items"
                        item-title="title"
                        item-value="value"
                        :label="t('immo.documents.intake.type')"
                        :loading="types_loading"
                        class="immo-intake__type"
                    />
                    <div class="immo-intake__state">
                        <v-progress-circular v-if="q.state === 'busy'" indeterminate size="18" width="2" />
                        <template v-else-if="q.state === 'ok'">
                            <v-icon icon="mdi-check-circle-outline" color="success" size="small" />
                            <span>{{ q.duplicate ? t('immo.documents.intake.duplicate') : t('immo.documents.intake.stored') }}</span>
                            <span v-if="q.note" class="immo-intake__note">{{ q.note }}</span>
                            <router-link :to="{ name: 'immo-document', params: { id: String(q.document_id) } }">{{ t('immo.documents.intake.open') }}</router-link>
                        </template>
                        <template v-else-if="q.state === 'err'">
                            <v-icon icon="mdi-alert-circle-outline" color="error" size="small" />
                            <span>{{ q.error }}</span>
                        </template>
                    </div>
                    <v-btn v-if="q.state === 'wait'" icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.remove')" @click="drop_item(q)" />
                </li>
            </ul>

            <template v-if="waiting.length">
                <h3 class="immo-intake__h">{{ t('immo.documents.intake.links') }}</h3>
                <p class="immo-intake__hint">{{ t('immo.documents.intake.links_hint') }}</p>
                <immo-link-picker v-model="links_model" />
                <div class="immo-intake__ai">
                    <v-switch v-model="read_after" :disabled="!ai_ok" :label="t('immo.documents.intake.read_after')" hide-details color="primary" />
                    <v-switch v-if="read_after" v-model="confirm_extra" :label="t('immo.documents.intake.extra_confirm')" hide-details color="primary" data-test="intake-extra" />
                    <p v-if="!ai_ok" class="immo-intake__hint">{{ t('immo.documents.intake.ai_unavailable') }}</p>
                </div>
                <immo-ai-consent :owner_id="owner_id" compact @status="onAi" />
                <div class="immo-intake__actions">
                    <v-btn variant="text" @click="clear">{{ t('immo.documents.intake.clear') }}</v-btn>
                    <v-btn color="primary" variant="flat" prepend-icon="mdi-upload" :loading="busy" :disabled="!waiting.length" data-test="intake-start" @click="start">
                        {{ t('immo.documents.intake.start', { n: waiting.length }) }}
                    </v-btn>
                </div>
            </template>
        </template>
    </div>
</template>

<script setup>
import { computed, onMounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import { immoStore, ImmoError } from '../../stores/immo.store.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import { fileSize, isImage, isPdf, isXml, parseEinvoiceXml, uploadDocument } from './documents.lib.js'
import ImmoLinkPicker from './immo-link-picker.vue'
import ImmoAiConsent from './immo-ai-consent.vue'

const props = defineProps({
    links: { type: Array, default: () => [] },
    owner_id: { type: [Number, String], default: null },
})
const emit = defineEmits(['done'])
const { t } = useI18n()
const store = immoStore()

const queue = ref([])
const over = ref(false)
const busy = ref(false)
const file_input = ref(null)
const camera_input = ref(null)
const links_model = ref([...props.links])
const read_after = ref(false)
const confirm_extra = ref(false)
const ai_ok = ref(false)
const types = ref([])
const types_loading = ref(false)
let seq = 0

watch(() => props.links, v => { links_model.value = [...v] })

const waiting = computed(() => queue.value.filter(q => q.state === 'wait'))
const type_items = computed(() => [
    { value: '__auto__', title: t('immo.documents.intake.auto_detect') },
    ...types.value,
])

async function loadTypes() {
    types_loading.value = true
    try {
        const res = await store.immoCall('entityList', { entity: 'document_types_immo', limit: 200, columns: ['code', 'name', 'active'] })
        types.value = (res.rows || []).filter(r => r.values.active !== false).map(r => ({ value: r.key, title: catLabel('document_types_immo', r.key, r.label) }))
    } catch { types.value = [] } finally { types_loading.value = false }
}
onMounted(loadTypes)

function onAi(s) {
    ai_ok.value = !!s.ok
    if (!s.ok) read_after.value = false
}

function add(files) {
    for (const f of files) {
        if (!f || !f.size) continue
        const einvoice = isXml(f.type, f.name)
        queue.value.push({
            uid: ++seq, file: f, state: 'wait', type_code: einvoice ? 'einvoice' : null,
            document_id: null, duplicate: false, error: '', note: '',
        })
    }
}
const pick = () => file_input.value?.click()
const shoot = () => camera_input.value?.click()
function onPick(e) { add([...(e.target.files || [])]); e.target.value = '' }
function onDrop(e) { over.value = false; add([...(e.dataTransfer?.files || [])]) }
const drop_item = (q) => { queue.value = queue.value.filter(x => x !== q) }
function clear() { queue.value = queue.value.filter(q => q.state !== 'wait') }
const icon_of = (q) => isPdf(q.file.type) ? 'mdi-file-pdf-box' : isImage(q.file.type) ? 'mdi-file-image-outline' : isXml(q.file.type, q.file.name) ? 'mdi-file-xml-box' : 'mdi-file-document-outline'

function link_context() {
    const ctx = {}
    for (const l of links_model.value) {
        if (l.entity_type === 'building') ctx.building_id = l.entity_id
        if (l.entity_type === 'supply_contract') ctx.supply_contract_id = l.entity_id
        if (l.entity_type === 'meter_point') ctx.meter_point_id = l.entity_id
    }
    return ctx
}

async function one(q) {
    q.state = 'busy'
    try {
        const auto = q.type_code === '__auto__'
        const payload = { links: links_model.value.map(l => ({ entity_type: l.entity_type, entity_id: l.entity_id })) }
        if (q.type_code && !auto) payload.document_type_code = q.type_code
        if (props.owner_id) payload.owner_id = Number(props.owner_id)
        const out = await uploadDocument(q.file, payload)
        q.document_id = out.document_id
        q.duplicate = !!out.duplicate
        q.state = 'ok'
        // der Upload nimmt nur die erste Verknüpfung als Hauptzuordnung; jede weitere wird einzeln gelegt
        if (!q.duplicate) {
            for (const l of links_model.value.slice(1)) {
                try { await store.immoCall('immoDocumentsLink', { document_id: q.document_id, entity_type: l.entity_type, entity_id: l.entity_id }) } catch (e) { q.note = store.errorText(e) }
            }
        }
        if (q.duplicate) return
        const owner = props.owner_id ? { owner_id: Number(props.owner_id) } : {}
        try {
            if (isXml(q.file.type, q.file.name) && q.type_code === 'einvoice') {
                const data = parseEinvoiceXml(await q.file.text())
                if (data) {
                    const res = await store.immoCall('immoEinvoicePropose', { document_id: q.document_id, data, context: link_context() })
                    q.extraction_id = res.extraction_id
                    q.note = t('immo.documents.intake.einvoice_read')
                } else q.note = t('immo.documents.intake.einvoice_unreadable')
            } else if (auto && ai_ok.value) {
                await store.immoCall('immoAiEnqueue', { kind: 'classify', document_ids: [q.document_id], ...owner, context: { ...owner } })
                q.note = t('immo.documents.intake.queued_classify')
            } else if (read_after.value && ai_ok.value) {
                const kind = q.type_code === 'meter_photo' ? 'meter_photo' : 'extract'
                await store.immoCall('immoAiEnqueue', { kind, document_ids: [q.document_id], ...owner, context: { ...owner, ...(confirm_extra.value ? { confirm_extra: true } : {}) } })
                q.note = t('immo.documents.intake.queued_extract')
            }
        } catch (e) {
            q.note = e?.code === 'IMMO_EXTRA_CONFIRMATION_REQUIRED' ? t('immo.documents.intake.extra_needed') : store.errorText(e)
        }
    } catch (e) {
        q.state = 'err'
        q.error = store.errorText(e instanceof ImmoError ? e : new ImmoError('IMMO_NETWORK'))
    }
}

async function start() {
    busy.value = true
    const todo = [...waiting.value]
    for (const q of todo) await one(q)
    busy.value = false
    const ok = queue.value.filter(q => q.state === 'ok')
    if (ok.length) toast.success(t('immo.documents.intake.done', { n: ok.length }))
    emit('done', queue.value.filter(q => q.state === 'ok').map(q => ({ document_id: q.document_id, duplicate: q.duplicate, name: q.file.name, extraction_id: q.extraction_id })))
}

defineExpose({ add })
</script>

<style scoped>
.immo-intake__drop {
    display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-xs); text-align: center;
    padding: var(--oserp-gap-xl); border: 2px dashed var(--oserp-border); border-radius: var(--oserp-radius);
    background: var(--oserp-surface-soft); cursor: pointer; transition: background 0.15s, border-color 0.15s;
}
.immo-intake__drop:hover, .immo-intake__drop:focus-visible, .immo-intake__drop--over { border-color: var(--oserp-primary); background: var(--oserp-primary-faint); outline: none; }
.immo-intake__drop-title { margin: 0; font-weight: 600; }
.immo-intake__drop-hint { margin: 0; color: var(--oserp-text-muted); font-size: 0.9em; }
.immo-intake__buttons { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); justify-content: center; margin-top: var(--oserp-gap-sm); }
.immo-intake__input { display: none; }
.immo-intake__queue { list-style: none; margin: var(--oserp-gap) 0; padding: 0; display: grid; gap: var(--oserp-gap-sm); }
.immo-intake__item { display: grid; grid-template-columns: minmax(0, 2fr) minmax(0, 2fr) auto; gap: var(--oserp-gap-sm); align-items: center; padding: var(--oserp-gap-sm); border: 1px solid var(--oserp-border-soft); border-radius: var(--oserp-radius-sm); }
.immo-intake__file { display: flex; align-items: center; gap: var(--oserp-gap-xs); min-width: 0; }
.immo-intake__name { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.immo-intake__size, .immo-intake__note, .immo-intake__hint { color: var(--oserp-text-muted); font-size: 0.85em; }
.immo-intake__state { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-xs); grid-column: span 2; }
.immo-intake__h { margin: var(--oserp-gap) 0 var(--oserp-gap-xs); font-size: 1em; }
.immo-intake__ai { margin-top: var(--oserp-gap-sm); }
.immo-intake__actions { display: flex; justify-content: flex-end; gap: var(--oserp-gap-sm); margin-top: var(--oserp-gap); }
@media (max-width: 700px) { .immo-intake__item { grid-template-columns: minmax(0, 1fr) auto; } .immo-intake__type, .immo-intake__state { grid-column: span 2; } }
</style>
