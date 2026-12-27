<!-- src/features/immo/views/documents/immo.documents.vue -->
<!--
    Dokumente: Eingangskorb (Ablegen per Ziehen, Auswählen oder Kamera, Status-Fließband, Filter),
    Objektakte (Dokumente je Haus, Einheit, Vertrag … mit Vollständigkeits-Anzeige) und KI und Datenschutz.
    Tab über ?tab=inbox|file|ai
-->
<template>
    <div class="immo-docs">
        <page-header :title="t('immo.documents.title')" :subtitle="t('immo.documents.subtitle')">
            <template #actions>
                <v-btn variant="text" size="small" icon="mdi-refresh" :aria-label="t('immo.refresh')" @click="reload" />
                <v-btn v-if="store.can('document.write')" color="primary" variant="flat" prepend-icon="mdi-tray-arrow-down" data-test="open-intake" @click="intake_open = !intake_open; tab = 'inbox'">{{ t('immo.documents.add') }}</v-btn>
            </template>
        </page-header>

        <v-tabs v-model="tab" density="comfortable" class="mb-3">
            <v-tab value="inbox" prepend-icon="mdi-inbox-full-outline">{{ t('immo.documents.tab.inbox') }}</v-tab>
            <v-tab value="file" prepend-icon="mdi-folder-open-outline">{{ t('immo.documents.tab.file') }}</v-tab>
            <v-tab value="ai" prepend-icon="mdi-shield-lock-outline">{{ t('immo.documents.tab.ai') }}</v-tab>
        </v-tabs>

        <template v-if="tab === 'inbox'">
            <section-card v-if="intake_open && store.can('document.write')" :title="t('immo.documents.intake.title')" icon="mdi-tray-arrow-down" class="mb-4">
                <immo-document-intake :owner_id="store.owner_id" @done="onDone" />
            </section-card>

            <section-card :title="t('immo.documents.inbox.title')" icon="mdi-inbox-full-outline">
                <div class="immo-docs__filters">
                    <v-text-field v-model="search" :label="t('immo.documents.inbox.search')" prepend-inner-icon="mdi-magnify" clearable class="immo-docs__search" @keyup.enter="reload_list" @click:clear="search = ''; reload_list()" />
                    <v-autocomplete v-model="type_code" :items="type_items" item-title="title" item-value="value" :label="t('immo.upload.type')" clearable class="immo-docs__type" />
                </div>
                <div class="immo-docs__chips" role="group" :aria-label="t('immo.documents.inbox.stage')">
                    <v-chip v-for="s in stages" :key="s.key" :variant="stage === s.key ? 'flat' : 'tonal'" :color="stage === s.key ? 'primary' : undefined" size="small" :aria-pressed="stage === s.key" @click="stage = stage === s.key ? null : s.key">
                        {{ t(`immo.documents.flow.${s.key}`) }}
                    </v-chip>
                </div>

                <v-progress-linear v-if="loading" indeterminate />
                <v-alert v-else-if="error" type="error" variant="tonal">
                    {{ store.errorText(error) }}
                    <template #append><v-btn size="small" variant="text" @click="reload_list">{{ t('immo.retry') }}</v-btn></template>
                </v-alert>
                <div v-else-if="!rows.length" class="immo-docs__empty">
                    <v-icon size="x-large">mdi-file-document-plus-outline</v-icon>
                    <p>{{ stage || type_code || search ? t('immo.list.empty_filtered') : t('immo.documents.inbox.empty') }}</p>
                    <p class="immo-docs__hint">{{ t('immo.documents.inbox.empty_hint') }}</p>
                </div>
                <ul v-else class="immo-docs__list">
                    <li v-for="r in rows" :key="r.key" class="immo-docs__row">
                        <router-link class="immo-docs__link" :to="{ name: 'immo-document', params: { id: String(r.key) } }">
                            <v-icon :icon="icon_of(r.values.mime_type)" />
                            <span class="immo-docs__main">
                                <span class="immo-docs__name">{{ r.values.title || r.values.original_name || ('#' + r.key) }}</span>
                                <span class="immo-docs__meta">
                                    {{ catLabel('document_types_immo', r.values.document_type_code, r.labels?.document_type_code || r.values.document_type_code) }}
                                    · {{ formatDateTime(r.values.created_at) }}
                                </span>
                                <span v-if="r.values.main_entity_type" class="immo-docs__place">
                                    <v-icon icon="mdi-home-outline" size="16" /> {{ r.labels?.main_entity_id || r.labels?.main_entity_type || r.values.main_entity_type }}
                                </span>
                            </span>
                        </router-link>
                        <immo-document-flow compact :document_status="r.values.status_code" />
                    </li>
                </ul>
                <div v-if="total > per_page" class="immo-docs__pager">
                    <v-pagination v-model="page" :length="Math.ceil(total / per_page)" :total-visible="5" density="comfortable" />
                </div>
            </section-card>
        </template>

        <template v-else-if="tab === 'file'">
            <section-card :title="t('immo.documents.file.pick_title')" icon="mdi-folder-search-outline" class="mb-4">
                <p class="immo-docs__hint">{{ t('immo.documents.file.pick_hint') }}</p>
                <immo-link-picker v-model="file_pick" />
            </section-card>
            <section-card v-if="file_target" :title="t('immo.documents.file.title')" icon="mdi-folder-open-outline">
                <template #actions><immo-ref-link :entity_type="file_target.entity_type" :entity_id="file_target.entity_id" /></template>
                <immo-document-file :entity_type="file_target.entity_type" :entity_id="file_target.entity_id" />
            </section-card>
        </template>

        <template v-else>
            <section-card :title="t('immo.documents.ai.title')" icon="mdi-shield-lock-outline">
                <p class="immo-docs__hint">{{ t('immo.documents.ai.intro') }}</p>
                <immo-ai-consent :owner_id="store.owner_id" />
            </section-card>
        </template>
    </div>
</template>

<script setup>
import { computed, onMounted, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatDateTime } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import ImmoRefLink from '../../components/immo-ref-link.vue'
import ImmoDocumentIntake from '../../components/documents/immo-document-intake.vue'
import ImmoDocumentFlow from '../../components/documents/immo-document-flow.vue'
import ImmoDocumentFile from '../../components/documents/immo-document-file.vue'
import ImmoLinkPicker from '../../components/documents/immo-link-picker.vue'
import ImmoAiConsent from '../../components/documents/immo-ai-consent.vue'
import { isImage, isPdf, isXml } from '../../components/documents/documents.lib.js'

const route = useRoute()
const router = useRouter()
const { t } = useI18n()
const store = immoStore()

// Stufen des Fließbands -> Dokumentzustände (document_statuses_immo)
const stages = [
    { key: 'uploaded', states: ['uploaded', 'classifying', 'classified'] },
    { key: 'extracting', states: ['extracting'] },
    { key: 'proposal', states: ['extracted'] },
    { key: 'done', states: ['confirmed', 'archived'] },
]
const tab = ref(['inbox', 'file', 'ai'].includes(route.query.tab) ? route.query.tab : 'inbox')
const intake_open = ref(route.query.new === '1')
const search = ref('')
const type_code = ref(null)
const stage = ref(null)
const rows = ref([])
const total = ref(0)
const page = ref(1)
const per_page = 20
const loading = ref(false)
const error = ref(null)
const type_items = ref([])
const file_pick = ref([])
const file_target = computed(() => file_pick.value[file_pick.value.length - 1] || null)

const icon_of = (mime) => isPdf(mime) ? 'mdi-file-pdf-box' : isImage(mime) ? 'mdi-file-image-outline' : isXml(mime) ? 'mdi-file-xml-box' : 'mdi-file-document-outline'

async function load_list() {
    loading.value = true
    error.value = null
    try {
        const filter = []
        if (type_code.value) filter.push({ column: 'document_type_code', op: 'eq', value: type_code.value })
        if (stage.value) filter.push({ column: 'status_code', op: 'in', value: stages.find(s => s.key === stage.value).states })
        const payload = {
            entity: 'documents_immo', filter, limit: per_page, offset: (page.value - 1) * per_page, sort: [{ column: 'created_at', dir: 'desc' }],
            columns: ['title', 'original_name', 'document_type_code', 'status_code', 'created_at', 'mime_type', 'main_entity_type', 'main_entity_id'],
        }
        if (search.value) payload.search = search.value
        const res = await store.immoCall('entityList', payload)
        rows.value = res.rows || []
        total.value = res.total || 0
    } catch (e) { error.value = e; rows.value = [] } finally { loading.value = false }
}
function reload_list() { page.value = 1; load_list() }
function reload() { if (tab.value === 'inbox') load_list() }
function onDone() { reload_list() }

async function loadTypes() {
    try {
        const res = await store.immoCall('entityList', { entity: 'document_types_immo', limit: 200, columns: ['code', 'name', 'active'] })
        type_items.value = (res.rows || []).filter(r => r.values.active !== false).map(r => ({ value: r.key, title: catLabel('document_types_immo', r.key, r.label) }))
    } catch { type_items.value = [] }
}

watch([type_code, stage], reload_list)
watch(page, load_list)
watch(() => route.query.tab, qt => { if (['inbox', 'file', 'ai'].includes(qt) && qt !== tab.value) tab.value = qt })
watch(tab, v => { router.replace({ query: { ...route.query, tab: v } }); if (v === 'inbox') load_list() })
onMounted(() => { loadTypes(); load_list() })
</script>

<style scoped>
.immo-docs__filters { display: grid; grid-template-columns: 2fr 1fr; gap: var(--oserp-gap-sm); }
.immo-docs__chips { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs); margin: var(--oserp-gap-sm) 0; }
.immo-docs__list { list-style: none; margin: 0; padding: 0; }
.immo-docs__row { display: flex; flex-wrap: wrap; justify-content: space-between; align-items: center; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-sm) 0; border-bottom: 1px solid var(--oserp-border-soft); }
.immo-docs__link { display: flex; align-items: center; gap: var(--oserp-gap-sm); color: inherit; text-decoration: none; min-width: 0; flex: 1 1 18rem; }
.immo-docs__link:hover .immo-docs__name { text-decoration: underline; color: var(--oserp-primary); }
.immo-docs__main { display: flex; flex-direction: column; min-width: 0; }
.immo-docs__name { font-weight: 600; overflow-wrap: anywhere; }
.immo-docs__place { display: flex; align-items: center; gap: var(--oserp-gap-xs); color: var(--oserp-primary-strong); font-weight: 600; font-size: 0.95em; overflow-wrap: anywhere; }
.immo-docs__meta, .immo-docs__hint { color: var(--oserp-text-muted); font-size: 0.85em; }
.immo-docs__empty { text-align: center; padding: var(--oserp-gap-xl); color: var(--oserp-text-muted); }
.immo-docs__pager { display: flex; justify-content: center; margin-top: var(--oserp-gap); }
@media (max-width: 700px) { .immo-docs__filters { grid-template-columns: minmax(0, 1fr); } }
</style>
