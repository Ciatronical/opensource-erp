<!-- src/features/immo/components/meters/immo-meter-documents.vue -->
<!--
    Belege am Zähler (A18): alle verknüpften Dokumente der Messstelle und ihrer Geräte und Ablesungen (Versorgerrechnung,
    Wartung, Eichschein, Foto) mit Vorschau und Download direkt hier; „Beleg hochladen“ verknüpft automatisch.

    Props: point_id, devices [{ id, serial_no }]
-->
<template>
    <div class="mdoc">
        <div class="mdoc__bar">
            <v-chip-group v-model="filter" mandatory selected-class="mdoc__chip--on" class="mdoc__chips">
                <v-chip v-for="f in filters" :key="f.key" :value="f.key" size="small" variant="outlined" filter>{{ f.title }} ({{ f.count }})</v-chip>
            </v-chip-group>
            <v-spacer />
            <v-btn class="meters-labelled" v-if="store.can('document.write')" color="primary" variant="flat" size="small" prepend-icon="mdi-upload" @click="upload_open = true">{{ t('immo.meters.docs.upload') }}</v-btn>
        </div>
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-else-if="missing" type="info" variant="tonal" density="compact">{{ t('immo.attachment.missing', { name: t('immo.attachment.documents') }) }}</v-alert>
        <v-alert v-else-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
        <div v-else-if="!shown.length" class="mdoc__empty">
            <v-icon size="x-large">mdi-file-document-outline</v-icon>
            <p>{{ t('immo.meters.docs.empty') }}</p>
            <p class="mdoc__hint">{{ t('immo.meters.docs.empty_hint') }}</p>
        </div>
        <ul v-else class="mdoc__list">
            <li v-for="d in shown" :key="d.id" class="mdoc__item">
                <v-icon :icon="icon_of(d)" />
                <div class="mdoc__main">
                    <button type="button" class="mdoc__title" @click="preview = d">{{ d.title || ('#' + d.id) }}</button>
                    <span class="mdoc__meta">
                        {{ catLabel('document_types_immo', d.document_type_code, d.document_type_code) }}
                        <template v-if="d.doc_date || d.created_at"> · {{ formatDate(d.doc_date || d.created_at) }}</template>
                        <template v-if="rel_text(d)"> · {{ rel_text(d) }}</template>
                    </span>
                </div>
                <v-btn icon="mdi-eye-outline" size="small" variant="text" :aria-label="t('immo.meters.docs.preview')" @click="preview = d" />
                <v-btn icon="mdi-download" size="small" variant="text" :aria-label="t('immo.attachment.download')" @click="saveDocument(d)" />
            </li>
        </ul>
        <immo-meter-upload-dialog v-model="upload_open" :point_id="point_id" :devices="devices" :document_type_code="upload_type" @uploaded="load" />
        <immo-doc-preview-dialog :model-value="!!preview" :doc="preview" @update:model-value="preview = null" />
    </div>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import ImmoMeterUploadDialog from './immo-meter-upload-dialog.vue'
import ImmoDocPreviewDialog from './immo-doc-preview-dialog.vue'
import { LINK_POINT, previewKind, saveDocument } from './useMeters.js'

const props = defineProps({ point_id: { type: [Number, String], required: true }, devices: { type: Array, default: () => [] } })
const emit = defineEmits(['changed'])
const { t, te } = useI18n()
const store = immoStore()

const items = ref([])
const loading = ref(false)
const error = ref(null)
const missing = ref(false)
const filter = ref('all')
const upload_open = ref(false)
const preview = ref(null)

const GROUPS = {
    invoice: ['utility_invoice', 'einvoice', 'craftsman_invoice', 'price_adjustment_notice', 'utility_contract'],
    calibration: ['calibration_certificate', 'maintenance_contract'],
    photo: ['meter_photo', 'photo'],
}
const group_of = (d) => Object.keys(GROUPS).find(g => GROUPS[g].includes(d.document_type_code)) || 'other'
const filters = computed(() => ['all', 'invoice', 'calibration', 'photo', 'other'].map(key => ({
    key, title: t(`immo.meters.docs.filter.${key}`), count: key === 'all' ? items.value.length : items.value.filter(d => group_of(d) === key).length,
})).filter(f => f.key === 'all' || f.count))
const shown = computed(() => items.value.filter(d => filter.value === 'all' || group_of(d) === filter.value))
const upload_type = computed(() => (filter.value === 'calibration' ? 'calibration_certificate' : filter.value === 'photo' ? 'meter_photo' : 'utility_invoice'))
const rel_text = (d) => (d.entity_type !== LINK_POINT && te(`immo.meters.docs.rel.${d.entity_type}`) ? t(`immo.meters.docs.rel.${d.entity_type}`) : '')
const icon_of = (d) => (previewKind(d.mime_type) === 'image' ? 'mdi-file-image-outline' : /pdf/.test(d.mime_type || '') ? 'mdi-file-pdf-box' : 'mdi-file-document-outline')

async function load() {
    loading.value = true; error.value = null; missing.value = false
    try {
        const res = await store.immoCall('immoDocumentsList', { entity_type: LINK_POINT, entity_id: Number(props.point_id), filter: { with_related: true, order: 'desc' } })
        items.value = res.documents || []
        emit('changed', items.value.length)
    } catch (e) {
        if (e.isMissing) missing.value = true
        else error.value = e
        items.value = []
    } finally {
        loading.value = false
    }
}
watch(() => props.point_id, load, { immediate: true })
defineExpose({ reload: load })
</script>

<style scoped>
.mdoc__bar { display: flex; align-items: center; gap: var(--oserp-gap); flex-wrap: wrap; margin-bottom: var(--oserp-gap); }
.mdoc__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-xl); color: var(--oserp-text-muted); text-align: center; }
.mdoc__list { list-style: none; padding: 0; margin: 0; }
.mdoc__item { display: flex; align-items: center; gap: var(--oserp-gap); padding: var(--oserp-gap-sm) 0; border-bottom: 1px solid var(--oserp-border-soft); }
.mdoc__main { flex: 1 1 auto; min-width: 0; display: flex; flex-direction: column; }
.mdoc__title { background: none; border: 0; padding: 0; text-align: left; font: inherit; font-weight: var(--oserp-section-title-weight); color: inherit; cursor: pointer; overflow-wrap: anywhere; }
.mdoc__title:hover, .mdoc__title:focus-visible { text-decoration: underline; }
.mdoc__meta { color: var(--oserp-text-muted); font-size: 0.85rem; }
</style>
