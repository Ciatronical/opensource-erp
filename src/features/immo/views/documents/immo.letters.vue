<!-- src/features/immo/views/documents/immo.letters.vue -->
<!--
    Schriftverkehr: alle Schreiben (Entwürfe, versendet, Eingang), Korrespondenzakte je Mieter, Vertrag, Einheit oder Haus,
    Posteingang erfassen und Vorlagenverwaltung. Tab über ?tab=all|file|templates; ?tab=file&entity_type=…&entity_id=…
-->
<template>
    <div class="immo-letters">
        <page-header :title="t('immo.documents.letter.title')" :subtitle="t('immo.documents.letter.subtitle')">
            <template #actions>
                <v-btn variant="text" size="small" icon="mdi-refresh" :aria-label="t('immo.refresh')" @click="reload" />
                <v-btn v-if="store.can('letter.write')" variant="tonal" size="small" prepend-icon="mdi-email-receive-outline" data-test="receive" @click="receive_open = true">{{ t('immo.documents.receive.title') }}</v-btn>
                <v-btn v-if="store.can('letter.write')" color="primary" variant="flat" size="small" prepend-icon="mdi-email-plus-outline" data-test="new-letter" :to="{ name: 'immo-letter-new' }">{{ t('immo.documents.letter.new') }}</v-btn>
            </template>
        </page-header>

        <v-tabs v-model="tab" density="comfortable" class="mb-3">
            <v-tab value="all" prepend-icon="mdi-email-multiple-outline">{{ t('immo.documents.letter.tab_all') }}</v-tab>
            <v-tab value="file" prepend-icon="mdi-folder-account-outline">{{ t('immo.documents.letter.tab_file') }}</v-tab>
            <v-tab value="templates" prepend-icon="mdi-file-document-edit-outline">{{ t('immo.documents.letter.tab_templates') }}</v-tab>
        </v-tabs>

        <section-card v-if="tab === 'all'" :title="t('immo.documents.letter.tab_all')" icon="mdi-email-multiple-outline">
            <div class="immo-letters__chips" role="group">
                <v-chip v-for="f in filters" :key="f" :variant="filter === f ? 'flat' : 'tonal'" :color="filter === f ? 'primary' : undefined" size="small" :aria-pressed="filter === f" @click="filter = f">{{ t(`immo.documents.letter.filter_${f}`) }}</v-chip>
            </div>
            <v-text-field v-model="search" :label="t('immo.documents.inbox.search')" prepend-inner-icon="mdi-magnify" clearable class="mb-2" @keyup.enter="reload" @click:clear="search = ''; reload()" />
            <v-progress-linear v-if="loading" indeterminate />
            <v-alert v-else-if="error" type="error" variant="tonal">
                {{ store.errorText(error) }}
                <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
            </v-alert>
            <div v-else-if="!rows.length" class="immo-letters__empty">
                <v-icon size="x-large">mdi-email-open-outline</v-icon>
                <p>{{ filter !== 'all' || search ? t('immo.list.empty_filtered') : t('immo.documents.letter.empty') }}</p>
                <p class="immo-letters__hint">{{ t('immo.documents.letter.empty_hint') }}</p>
            </div>
            <ul v-else class="immo-letters__list">
                <li v-for="r in rows" :key="r.key" class="immo-letters__row">
                    <v-icon :icon="r.values.direction_code === 'in' ? 'mdi-arrow-down-bold-box-outline' : 'mdi-arrow-up-bold-box-outline'" />
                    <div class="immo-letters__main">
                        <router-link :to="{ name: 'immo-letter', params: { id: String(r.key) } }" class="immo-letters__subject">{{ shown_subject(r) }}</router-link>
                        <span class="immo-letters__meta">{{ formatDateTime(r.values.occurred_at) }}<template v-if="r.values.recipient_summary"> · {{ r.values.recipient_summary }}</template><template v-if="r.values.batch_id"> · {{ t('immo.documents.letter.batch') }}</template></span>
                    </div>
                    <v-chip size="x-small" variant="tonal">{{ r.labels?.status_code || r.values.status_code }}</v-chip>
                    <v-chip v-if="r.values.ai_drafted" size="x-small" variant="text" prepend-icon="mdi-auto-fix">{{ t('immo.documents.letter.ai_draft') }}</v-chip>
                </li>
            </ul>
            <div v-if="total > per_page" class="immo-letters__pager"><v-pagination v-model="page" :length="Math.ceil(total / per_page)" :total-visible="5" density="comfortable" /></div>
        </section-card>

        <template v-else-if="tab === 'file'">
            <section-card :title="t('immo.documents.letter.file_pick')" icon="mdi-folder-search-outline" class="mb-4">
                <p class="immo-letters__hint">{{ t('immo.documents.letter.file_pick_hint') }}</p>
                <immo-link-picker v-model="file_pick" :only_types="file_types" />
            </section-card>
            <section-card v-if="file_target" :title="t('immo.documents.letter.file_title')" icon="mdi-folder-account-outline">
                <template #actions><immo-ref-link :entity_type="file_target.entity_type" :entity_id="file_target.entity_id" /></template>
                <immo-correspondence-file :entity_type="file_target.entity_type" :entity_id="file_target.entity_id" />
            </section-card>
        </template>

        <section-card v-else :title="t('immo.documents.letter.tab_templates')" icon="mdi-file-document-edit-outline">
            <p class="immo-letters__hint">{{ t('immo.documents.tpl.intro') }}</p>
            <immo-template-admin />
        </section-card>

        <immo-letter-receive-dialog v-model="receive_open" @saved="onReceived" />
    </div>
</template>

<script setup>
import { onMounted, ref, watch, computed } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatDateTime } from '../../composables/useImmoFormat.js'
import { loadEntityTypes, tableOfType } from '../../composables/useImmoRefs.js'
import ImmoRefLink from '../../components/immo-ref-link.vue'
import ImmoLinkPicker from '../../components/documents/immo-link-picker.vue'
import ImmoCorrespondenceFile from '../../components/documents/immo-correspondence-file.vue'
import ImmoTemplateAdmin from '../../components/documents/immo-template-admin.vue'
import ImmoLetterReceiveDialog from '../../components/documents/immo-letter-receive-dialog.vue'
import { letterParagraphs } from '../../components/documents/documents.lib.js'

const route = useRoute()
const router = useRouter()
const { t } = useI18n()
const store = immoStore()

const filters = ['all', 'draft', 'out', 'in']
const file_types = ['contract', 'unit', 'building', 'party', 'owner']
const tab = ref(['all', 'file', 'templates'].includes(route.query.tab) ? route.query.tab : 'all')
const filter = ref('all')
const search = ref('')
const rows = ref([])
const total = ref(0)
const page = ref(1)
const per_page = 20
const loading = ref(false)
const error = ref(null)
const receive_open = ref(false)
const file_pick = ref([])
const file_target = computed(() => file_pick.value[file_pick.value.length - 1] || null)

function shown_subject(r) {
    const parts = letterParagraphs(r.values.subject || '')[0] || []
    return parts.map(p => p.text ?? '…').join('') || r.labels?.type_code || r.values.type_code
}

async function load() {
    loading.value = true
    error.value = null
    try {
        const f = []
        if (filter.value === 'draft') f.push({ column: 'status_code', op: 'eq', value: 'draft' })
        if (filter.value === 'out') { f.push({ column: 'direction_code', op: 'eq', value: 'out' }); f.push({ column: 'status_code', op: 'ne', value: 'draft' }) }
        if (filter.value === 'in') f.push({ column: 'direction_code', op: 'eq', value: 'in' })
        const payload = {
            entity: 'communications_immo', filter: f, limit: per_page, offset: (page.value - 1) * per_page, sort: [{ column: 'occurred_at', dir: 'desc' }],
            columns: ['subject', 'status_code', 'direction_code', 'type_code', 'occurred_at', 'recipient_summary', 'batch_id', 'ai_drafted'],
        }
        if (search.value) payload.search = search.value
        const res = await store.immoCall('entityList', payload)
        rows.value = res.rows || []
        total.value = res.total || 0
    } catch (e) { error.value = e; rows.value = [] } finally { loading.value = false }
}
function reload() { page.value = 1; if (tab.value === 'all') load() }
function onReceived(res) { if (res?.communication_id) router.push({ name: 'immo-letter', params: { id: String(res.communication_id) } }) }

async function applyQuery() {
    const q = route.query
    if (q.entity_type && q.entity_id) {
        await loadEntityTypes()
        const table = tableOfType(q.entity_type)
        let label = ''
        try { if (table) label = (await store.immoCall('entityLookup', { entity: table, ids: [Number(q.entity_id)], limit: 1 })).items?.[0]?.label || '' } catch { /* ohne Namen */ }
        file_pick.value = [{ entity_type: String(q.entity_type), entity_id: Number(q.entity_id), label }]
    }
}

watch(filter, reload)
watch(page, load)
// Adresse von außen geändert (z. B. Link aus einer Akte, während die Seite schon offen ist)
watch(() => [route.query.tab, route.query.entity_type, route.query.entity_id], ([qt]) => {
    if (['all', 'file', 'templates'].includes(qt) && qt !== tab.value) tab.value = qt
    applyQuery()
})
watch(tab, v => { router.replace({ query: { ...route.query, tab: v } }); if (v === 'all') load() })
onMounted(() => { load(); applyQuery() })
</script>

<style scoped>
.immo-letters__chips { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs); margin-bottom: var(--oserp-gap-sm); }
.immo-letters__list { list-style: none; margin: 0; padding: 0; }
.immo-letters__row { display: flex; align-items: center; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-sm) 0; border-bottom: 1px solid var(--oserp-border-soft); }
.immo-letters__main { display: flex; flex-direction: column; min-width: 0; flex: 1; }
.immo-letters__subject { color: var(--oserp-primary); text-decoration: none; font-weight: 600; overflow-wrap: anywhere; }
.immo-letters__meta, .immo-letters__hint { color: var(--oserp-text-muted); font-size: 0.85em; }
.immo-letters__empty { text-align: center; padding: var(--oserp-gap-xl); color: var(--oserp-text-muted); }
.immo-letters__pager { display: flex; justify-content: center; margin-top: var(--oserp-gap); }
</style>
