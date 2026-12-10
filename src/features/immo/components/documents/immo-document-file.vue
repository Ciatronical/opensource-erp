<!-- src/features/immo/components/documents/immo-document-file.vue -->
<!--
    Objektakte: alle Dokumente eines Dings (Haus, Einheit, Vertrag, Darlehen …) nach Kategorien,
    dazu die Vollständigkeits-Anzeige ("Energieausweis fehlt"), die Aufbewahrungsfrist je Dokument
    und für Abrechnungen das Belegpaket (Belege je Kostenposten, Lücken).
    Auch Dokumente zugehöriger Dinge (Einheiten eines Hauses …) lassen sich einblenden.

    Props: entity_type, entity_id, embedded
    Events: changed
-->
<template>
    <div class="immo-dfile">
        <div class="immo-dfile__bar">
            <v-switch v-model="with_related" :label="t('immo.documents.file.with_related')" hide-details color="primary" density="compact" />
            <v-spacer />
            <v-btn variant="tonal" size="small" prepend-icon="mdi-plus" :disabled="!store.can('document.write')" @click="upload_open = true">{{ t('immo.documents.file.add') }}</v-btn>
        </div>

        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <template v-else>
            <section v-if="checklist.length" class="immo-dfile__check">
                <h3 class="immo-dfile__h">
                    {{ t('immo.documents.file.completeness') }}
                    <v-chip v-if="missing_required" size="x-small" color="warning" variant="flat">{{ t('immo.documents.file.missing_required', { n: missing_required }) }}</v-chip>
                    <v-chip v-else size="x-small" color="success" variant="tonal">{{ t('immo.documents.file.complete') }}</v-chip>
                </h3>
                <ul class="immo-dfile__check-list">
                    <li v-for="c in checklist" :key="c.document_type_code" class="immo-dfile__check-item" :class="`immo-dfile__check-item--${c.state}`">
                        <v-icon :icon="check_icon(c.state)" size="small" />
                        <span class="immo-dfile__check-name">{{ catLabel('document_types_immo', c.document_type_code, c.name) }}</span>
                        <span class="immo-dfile__check-state">{{ t(`immo.documents.file.state.${c.state}`) }}<template v-if="c.is_required && c.state !== 'ok'"> · {{ t('immo.documents.file.required') }}</template></span>
                        <router-link v-if="c.document_id" :to="{ name: 'immo-document', params: { id: String(c.document_id) } }">{{ t('immo.documents.file.open') }}</router-link>
                    </li>
                </ul>
            </section>
            <p v-else class="immo-dfile__none">{{ t('immo.documents.file.no_checklist') }}</p>

            <v-alert v-if="!documents.length" type="info" variant="tonal" density="compact" class="mt-3">{{ t('immo.documents.file.empty') }}</v-alert>
            <section v-for="g in groups" :key="g.category" class="immo-dfile__group">
                <h3 class="immo-dfile__h">{{ catLabel('document_categories_immo', g.category, g.name) }} <span class="immo-dfile__n">{{ g.items.length }}</span></h3>
                <ul class="immo-dfile__docs">
                    <li v-for="d in g.items" :key="d.id" class="immo-dfile__doc">
                        <router-link class="immo-dfile__title" :to="{ name: 'immo-document', params: { id: String(d.id) } }">{{ d.title || ('#' + d.id) }}</router-link>
                        <span class="immo-dfile__sub">
                            {{ catLabel('document_types_immo', d.document_type_code, d.document_type_code) }}
                            <template v-if="d.doc_date"> · {{ formatDate(d.doc_date) }}</template>
                            <template v-if="d.entity_type !== entity_type || Number(d.entity_id) !== Number(entity_id)"> · <immo-ref-link :entity_type="d.entity_type" :entity_id="d.entity_id" /></template>
                        </span>
                        <span class="immo-dfile__ret">
                            <v-icon v-if="retention[d.id]?.legal_hold" icon="mdi-lock-outline" size="x-small" />
                            <template v-if="retention[d.id]?.legal_hold">{{ t('immo.documents.file.legal_hold') }}</template>
                            <template v-else-if="retention[d.id]?.retention_until">{{ t('immo.documents.file.keep_until', { date: formatDate(retention[d.id].retention_until) }) }}</template>
                            <template v-else>{{ t('immo.documents.file.keep_open') }}</template>
                        </span>
                    </li>
                </ul>
            </section>

            <section v-if="entity_type === 'settlement'" class="immo-dfile__group">
                <h3 class="immo-dfile__h">{{ t('immo.documents.file.evidence') }}</h3>
                <v-btn size="small" variant="tonal" prepend-icon="mdi-package-variant-closed" :loading="evidence_loading" @click="load_evidence">{{ t('immo.documents.file.evidence_load') }}</v-btn>
                <template v-if="evidence">
                    <v-alert v-if="(evidence.missing || []).length" type="warning" variant="tonal" density="compact" class="mt-2">{{ t('immo.documents.file.evidence_missing', { n: evidence.missing.length }) }}</v-alert>
                    <v-alert v-else type="success" variant="tonal" density="compact" class="mt-2">{{ t('immo.documents.file.evidence_complete') }}</v-alert>
                    <ul class="immo-dfile__docs">
                        <li v-for="(e, i) in (evidence.items || evidence.receipts || [])" :key="i" class="immo-dfile__doc">
                            <span class="immo-dfile__title">{{ e.cost_item_label || e.label || e.title || ('#' + (e.cost_item_id ?? i)) }}</span>
                            <router-link v-if="e.document_id" :to="{ name: 'immo-document', params: { id: String(e.document_id) } }">{{ t('immo.documents.file.open') }}</router-link>
                        </li>
                    </ul>
                </template>
            </section>
        </template>

        <immo-upload-dialog v-model="upload_open" :link="{ entity_type, entity_id: Number(entity_id) }" @uploaded="onUploaded" />
    </div>
</template>

<script setup>
import { computed, onMounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import { loadEntityTypes } from '../../composables/useImmoRefs.js'
import ImmoRefLink from '../immo-ref-link.vue'
import ImmoUploadDialog from '../immo-upload-dialog.vue'

const props = defineProps({ entity_type: { type: String, required: true }, entity_id: { type: [Number, String], required: true } })
const emit = defineEmits(['changed'])
const { t } = useI18n()
const store = immoStore()

const documents = ref([])
const checklist = ref([])
const missing_required = ref(0)
const type_info = ref({})
const retention = ref({})
const loading = ref(false)
const error = ref(null)
const with_related = ref(false)
const upload_open = ref(false)
const evidence = ref(null)
const evidence_loading = ref(false)

const groups = computed(() => {
    const by = new Map()
    for (const d of documents.value) {
        const cat = type_info.value[d.document_type_code]?.category_code || 'misc'
        if (!by.has(cat)) by.set(cat, { category: cat, name: type_info.value[d.document_type_code]?.category_name || cat, items: [] })
        by.get(cat).items.push(d)
    }
    return [...by.values()]
})

const check_icon = (s) => ({ ok: 'mdi-check-circle', missing: 'mdi-alert-circle', expired: 'mdi-clock-alert-outline', optional: 'mdi-circle-outline' })[s] || 'mdi-circle-outline'

async function load() {
    loading.value = true
    error.value = null
    try {
        await loadEntityTypes()
        const id = Number(props.entity_id)
        const [docs, check, types] = await store.immoBatch([
            { fn: 'immoDocumentsList', payload: { entity_type: props.entity_type, entity_id: id, filter: { with_related: with_related.value } } },
            { fn: 'immoDocumentsChecklist', payload: { entity_type: props.entity_type, entity_id: id } },
            { fn: 'entityList', payload: { entity: 'document_types_immo', limit: 200, columns: ['code', 'name', 'category_code'] } },
        ])
        documents.value = docs.documents || []
        checklist.value = check.items || []
        missing_required.value = check.missing_required || 0
        const map = {}
        for (const r of types.rows || []) map[r.values.code] = { ...r.values, category_name: r.labels?.category_code }
        type_info.value = map
        retention.value = {}
        if (documents.value.length) {
            const res = await store.immoCall('entityList', { entity: 'documents_immo', limit: 500, columns: ['retention_until', 'legal_hold'], filter: [{ column: 'id', op: 'in', value: documents.value.map(d => d.id) }] })
            for (const r of res.rows || []) retention.value[r.key] = r.values
        }
    } catch (e) {
        if (e.isMissing) { documents.value = []; checklist.value = [] } else error.value = e
    } finally { loading.value = false }
}

async function load_evidence() {
    evidence_loading.value = true
    try {
        const res = await store.immoCall('immoSettlementEvidence', { settlement_id: Number(props.entity_id) })
        evidence.value = res.evidence || res
    } catch (e) { store.showError(e) } finally { evidence_loading.value = false }
}

function onUploaded() { load(); emit('changed') }

onMounted(load)
watch(() => [props.entity_type, props.entity_id, with_related.value], load)
defineExpose({ reload: load })
</script>

<style scoped>
.immo-dfile__bar { display: flex; align-items: center; gap: var(--oserp-gap-sm); }
.immo-dfile__h { display: flex; align-items: center; gap: var(--oserp-gap-xs); font-size: var(--oserp-section-title-size); font-weight: var(--oserp-section-title-weight); margin: var(--oserp-gap) 0 var(--oserp-gap-xs); }
.immo-dfile__n { color: var(--oserp-text-muted); font-weight: 400; }
.immo-dfile__check-list, .immo-dfile__docs { list-style: none; margin: 0; padding: 0; display: grid; gap: var(--oserp-gap-xs); }
.immo-dfile__check-item { display: grid; grid-template-columns: auto minmax(0, 1fr) auto auto; gap: var(--oserp-gap-sm); align-items: center; padding: var(--oserp-gap-xs) var(--oserp-gap-sm); border-radius: var(--oserp-radius-sm); }
.immo-dfile__check-item--missing { background: var(--oserp-surface-soft); font-weight: 600; }
.immo-dfile__check-item--missing .v-icon, .immo-dfile__check-item--expired .v-icon { color: rgb(var(--v-theme-warning)); }
.immo-dfile__check-item--ok .v-icon { color: rgb(var(--v-theme-success)); }
.immo-dfile__check-state, .immo-dfile__sub, .immo-dfile__ret, .immo-dfile__none { color: var(--oserp-text-muted); font-size: 0.85em; }
.immo-dfile__doc { display: grid; grid-template-columns: minmax(0, 2fr) minmax(0, 2fr) minmax(0, 1fr); gap: var(--oserp-gap-sm); padding: var(--oserp-gap-xs) var(--oserp-gap-sm); border-bottom: 1px solid var(--oserp-border-soft); align-items: baseline; }
.immo-dfile__title { color: var(--oserp-primary); text-decoration: none; overflow-wrap: anywhere; }
@media (max-width: 700px) { .immo-dfile__doc, .immo-dfile__check-item { grid-template-columns: minmax(0, 1fr); } }
</style>
