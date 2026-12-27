<!-- src/features/immo/components/immo-entity-detail.vue -->
<!--
    Generische Detailansicht: Kopf, Felder, Unterlisten der Kind-Tabellen (eingebettete Listen
    mit Anlegen) und Reiter für Dokumente, Notizen, Fristen, Klärungspunkte, Verlauf, soweit
    der Entitätstyp sie erlaubt.

    Props:
      entity, id
      featured   feste Unterlisten als eigene Reiter vorn: [{ entity, column, title? }]
      back_to    Route-Objekt für den Rückweg
      extra_tabs weitere Reiter [{ key, title, icon }] – Inhalt im Slot "tab-<key>"
    Slots: header-extra (neben dem Titel), summary (über den Reitern), tab-<key>
    Events: loaded(record), deleted
-->
<template>
    <div class="immo-detail">
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal" class="mb-3">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <template v-if="record && meta">
            <page-header :title="record.label" :subtitle="entity_title" :back-to="back_to" :back-label="t('immo.back')">
                <slot name="header-extra" :record="record" />
                <template #actions>
                    <v-btn v-if="can_update" variant="tonal" size="small" prepend-icon="mdi-pencil-outline" @click="dialog = 'edit'">{{ t('immo.edit') }}</v-btn>
                    <v-btn v-if="can_update && meta.has_validity" variant="tonal" size="small" prepend-icon="mdi-calendar-arrow-right" @click="dialog = 'change'">{{ t('immo.change_from.button') }}</v-btn>
                    <v-btn v-if="can_check" variant="tonal" size="small" prepend-icon="mdi-scale-balance" @click="compliance_open = true">{{ t('immo.compliance.title') }}</v-btn>
                    <v-btn v-if="can_delete" variant="text" color="error" size="small" prepend-icon="mdi-delete-outline" @click="confirm = true">{{ t('immo.delete') }}</v-btn>
                </template>
            </page-header>
            <immo-compliance-dialog v-if="can_check" v-model="compliance_open" :entity_type="record_entity_type" :entity_id="Number(id)" />
            <slot name="summary" :record="record" />
            <v-tabs v-model="tab" show-arrows class="immo-detail__tabs">
                <v-tab v-for="f in featured" :key="f.entity" :value="'f:' + f.entity">{{ f.title || entityLabel(f.entity, store.entityInfo(f.entity)?.name) }}</v-tab>
                <v-tab value="fields">{{ t('immo.detail.fields') }}</v-tab>
                <v-tab v-if="other_children.length" value="children">{{ t('immo.detail.children') }}</v-tab>
                <v-tab v-for="x in extra_tabs" :key="x.key" :value="'x:' + x.key">{{ x.title }}</v-tab>
                <v-tab v-for="a in attachment_tabs" :key="a" :value="'a:' + a">{{ t(`immo.attachment.${a}`) }}</v-tab>
            </v-tabs>
            <v-window v-model="tab" :touch="false" class="immo-detail__window">
                <v-window-item v-for="f in featured" :key="f.entity" :value="'f:' + f.entity">
                    <immo-entity-list v-if="tab === 'f:' + f.entity" :entity="f.entity" :parent_column="f.column" :parent_id="id" embedded @changed="reloadCounts" />
                </v-window-item>
                <v-window-item value="fields">
                    <section-card :title="t('immo.detail.fields')" icon="mdi-text-box-outline">
                        <dl class="immo-detail__fields">
                            <template v-for="c in shown_columns" :key="c.name">
                                <dt>{{ fieldLabel(entity, c.name, c.label) }}</dt>
                                <dd>
                                    <router-link v-if="c.kind === 'reference' && c.ref?.type === 'record' && record.values[c.name] != null" :to="immoEntityRoute(c.ref.entity, record.values[c.name])">{{ display(c) }}</router-link>
                                    <template v-else>{{ display(c) }}</template>
                                </dd>
                            </template>
                        </dl>
                    </section-card>
                </v-window-item>
                <v-window-item v-if="other_children.length" value="children">
                    <div class="immo-detail__chips">
                        <v-chip
                            v-for="ch in other_children"
                            :key="ch.entity + ch.column"
                            :color="child === ch ? 'primary' : undefined"
                            :variant="child === ch ? 'flat' : 'tonal'"
                            size="small"
                            @click="child = ch"
                        >{{ entityLabel(ch.entity, ch.name) }} ({{ ch.count }})</v-chip>
                        <v-btn v-if="!show_all_children" variant="text" size="x-small" @click="show_all_children = true">{{ t('immo.detail.show_all_children') }}</v-btn>
                    </div>
                    <immo-entity-list v-if="child && tab === 'children'" :key="child.entity + child.column" :entity="child.entity" :parent_column="child.column" :parent_id="id" embedded @changed="reloadCounts" />
                    <div v-else class="immo-detail__hint">{{ t('immo.detail.pick_child') }}</div>
                </v-window-item>
                <v-window-item v-for="x in extra_tabs" :key="x.key" :value="'x:' + x.key">
                    <slot :name="'tab-' + x.key" :record="record" />
                </v-window-item>
                <v-window-item v-for="a in attachment_tabs" :key="a" :value="'a:' + a">
                    <immo-attachment-tab v-if="tab === 'a:' + a" :kind="a" :entity_type="record_entity_type" :entity_id="id" />
                </v-window-item>
            </v-window>
        </template>

        <immo-entity-dialog v-if="record" :model-value="dialog !== null" :entity="entity" :id="id" :mode="dialog === 'change' ? 'change' : 'auto'" @update:model-value="dialog = null" @saved="load" />
        <v-dialog v-model="confirm" max-width="420">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.delete_title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="confirm = false" /></v-card-title>
                <v-card-text>{{ t('immo.delete_text', { name: record?.label }) }}</v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="confirm = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="error" variant="flat" :loading="deleting" @click="doDelete">{{ t('immo.delete') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import * as toast from '@/core/utils/toasts.js'
import { immoStore } from '../stores/immo.store.js'
import { entityLabel, fieldLabel, formatValue, immoEntityRoute } from '../composables/useImmoFormat.js'
import ImmoEntityList from './immo-entity-list.vue'
import ImmoEntityDialog from './immo-entity-dialog.vue'
import ImmoComplianceDialog from './compliance/immo-compliance-dialog.vue'
import ImmoAttachmentTab from './immo-attachment-tab.vue'

const props = defineProps({
    entity: { type: String, required: true },
    id: { type: [String, Number], required: true },
    featured: { type: Array, default: () => [] },
    back_to: { type: Object, default: null },
    extra_tabs: { type: Array, default: () => [] },
})
const emit = defineEmits(['loaded', 'deleted'])
const { t } = useI18n()
const store = immoStore()

const record = ref(null)
const meta = ref(null)
const loading = ref(false)
const error = ref(null)
const tab = ref(props.featured.length ? 'f:' + props.featured[0].entity : 'fields')
const dialog = ref(null)
const confirm = ref(false)
const deleting = ref(false)
const child = ref(null)
const show_all_children = ref(false)

const entity_title = computed(() => entityLabel(props.entity, store.entityInfo(props.entity)?.name || meta.value?.name))
const can_update = computed(() => record.value?.access?.update !== false && !meta.value?.readonly && !record.value?.access?.system_row)
const can_delete = computed(() => record.value?.access?.delete !== false && !meta.value?.readonly && !record.value?.access?.system_row)
const shown_columns = computed(() => (meta.value?.columns || []).filter(c => !c.hidden && c.kind !== 'json' && !/_by$/.test(c.name) && record.value && c.name in record.value.values && record.value.values[c.name] !== null && record.value.values[c.name] !== ''))
const compliance_open = ref(false)
const can_check = computed(() => ['owner', 'plot', 'building', 'unit', 'contract'].includes(record_entity_type.value) && store.can('compliance.view'))
const record_entity_type = computed(() => meta.value?.entity_type || '')
const other_children = computed(() => {
    const feat = new Set(props.featured.map(f => f.entity))
    return (record.value?.children || []).filter(c => !feat.has(c.entity) && (show_all_children.value || c.count > 0))
})
const attachment_tabs = computed(() => {
    const a = meta.value?.attachments
    if (!a || Array.isArray(a) || !record_entity_type.value) return []
    return [['documents', 'documents'], ['notes', 'notes'], ['deadlines', 'deadlines'], ['clarifications', 'clarifications'], ['history', 'compliance']]
        .filter(([, flag]) => flag === 'compliance' ? true : a[flag])
        .map(([k]) => k)
})

const display = c => formatValue(c, record.value.values[c.name], record.value.labels || {}, props.entity)

async function load() {
    loading.value = true
    error.value = null
    try {
        const m = await store.metaEntity(props.entity)
        meta.value = m.meta
        const rec = await store.immoCall('entityGet', { entity: props.entity, id: props.id })
        rec.labels = Array.isArray(rec.labels) ? {} : (rec.labels || {})
        record.value = rec
        if (!child.value) child.value = other_children.value[0] || null
        emit('loaded', rec)
    } catch (e) {
        error.value = e
        record.value = null
    } finally {
        loading.value = false
    }
}

/** Zähler der Unterlisten neu holen, ohne die Seite neu aufzubauen */
async function reloadCounts() {
    try {
        const rec = await store.immoCall('entityGet', { entity: props.entity, id: props.id })
        if (record.value) record.value.children = rec.children
    } catch { /* Zähler sind nur Zugabe */ }
}

async function doDelete() {
    deleting.value = true
    try {
        await store.immoCall('entityDelete', { entity: props.entity, id: props.id }, { toast: true })
        toast.success(t('immo.deleted'))
        confirm.value = false
        emit('deleted')
    } catch { /* Meldung kam als Einblendung */ } finally {
        deleting.value = false
    }
}

watch(() => [props.entity, props.id], () => { record.value = null; child.value = null; load() }, { immediate: true })
</script>

<style scoped>
.immo-detail__window { margin-top: var(--oserp-gap); }
.immo-detail__fields { display: grid; grid-template-columns: minmax(120px, 220px) 1fr; gap: var(--oserp-gap-xs) var(--oserp-gap-lg); margin: 0; }
.immo-detail__fields dt { color: var(--oserp-text-muted); }
.immo-detail__fields dd { margin: 0; overflow-wrap: anywhere; }
.immo-detail__chips { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs); margin-bottom: var(--oserp-gap); align-items: center; }
.immo-detail__hint { color: var(--oserp-text-muted); padding: var(--oserp-gap-lg); }
@media (max-width: 600px) { .immo-detail__fields { grid-template-columns: 1fr; } }
</style>
