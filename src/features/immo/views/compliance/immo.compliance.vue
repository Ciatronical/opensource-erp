<!-- src/features/immo/views/compliance/immo.compliance.vue -->
<!--
    Rechtsprüfung (A14): alle Befunde über alle Objekte – sperrende zuerst. Filter nach Schwere und Status; ein Klick öffnet
    die Rechtsprüfung des Bezugs (Befunde, Rechtsgrundlage, Folge, Abhilfe, Bestätigung mit Begründung, erneut prüfen).
-->
<template>
    <div>
        <page-header :title="t('immo.compliance.page_title')" :subtitle="t('immo.compliance.page_subtitle')">
            <template #actions>
                <v-btn variant="text" size="small" icon="mdi-refresh" :aria-label="t('immo.refresh')" :loading="loading" @click="load" />
                <v-btn variant="tonal" size="small" prepend-icon="mdi-format-list-checks" :to="{ name: 'immo-settings', query: { tab: 'rules' } }">{{ t('immo.compliance.rules_link') }}</v-btn>
            </template>
        </page-header>

        <div class="immo-compp__filters">
            <v-chip-group v-model="severities" multiple filter>
                <v-chip v-for="s in severity_items" :key="s.value" :value="s.value" variant="outlined" size="small" :color="s.value === 'blocking' ? 'error' : (s.value === 'warning' ? 'warning' : undefined)">{{ s.title }}</v-chip>
            </v-chip-group>
            <v-switch v-model="with_confirmed" :label="t('immo.compliance.with_confirmed')" color="primary" hide-details />
        </div>

        <v-progress-linear v-if="loading && !rows.length" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <div v-else-if="!rows.length" class="immo-compp__empty">
            <v-icon size="x-large">mdi-shield-check-outline</v-icon>
            <p>{{ t('immo.compliance.page_empty') }}</p>
            <p class="immo-compp__hint">{{ t('immo.compliance.page_empty_hint') }}</p>
        </div>
        <template v-else>
            <p class="immo-compp__hint">{{ t('immo.compliance.page_count', { n: total }) }}</p>
            <ul class="immo-compp__list">
                <li v-for="r in rows" :key="r.key">
                    <button type="button" class="immo-compp__row" :class="`immo-compp__row--${r.values.severity_code}`" :title="r.values.rule_code" @click="open_entity(r.values)">
                        <v-icon :icon="icon(r.values.severity_code)" :color="color(r.values.severity_code)" size="small" />
                        <span class="immo-compp__text">
                            <span class="immo-compp__msg">{{ r.values.message }}</span>
                            <span class="immo-compp__meta">
                                <immo-ref-link :entity_type="r.values.entity_type" :entity_id="r.values.entity_id" plain />
                                <template v-if="r.values.legal_ref"> · {{ r.values.legal_ref }}</template>
                                · {{ formatDate(r.values.detected_at) }}
                            </span>
                        </span>
                        <v-chip v-if="r.values.status_code === 'confirmed'" size="x-small" color="success" variant="flat">{{ t('immo.compliance.confirmed') }}</v-chip>
                        <v-chip v-else size="x-small" variant="tonal" :color="color(r.values.severity_code)">{{ catLabel('compliance_severities_immo', r.values.severity_code) }}</v-chip>
                    </button>
                </li>
            </ul>
            <div v-if="total > rows.length" class="immo-compp__more"><v-btn variant="tonal" size="small" :loading="loading" @click="more">{{ t('immo.compliance.load_more') }}</v-btn></div>
        </template>

        <immo-compliance-dialog v-if="target" v-model="dialog" :entity_type="target.entity_type" :entity_id="target.entity_id" :auto_run="false" @update:model-value="!$event && load()" />
    </div>
</template>

<script setup>
import { computed, onMounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate } from '../../composables/useImmoFormat.js'
import { catItems, catLabel } from '../../composables/useImmoCatalog.js'
import { loadEntityTypes } from '../../composables/useImmoRefs.js'
import ImmoRefLink from '../../components/immo-ref-link.vue'
import ImmoComplianceDialog from '../../components/compliance/immo-compliance-dialog.vue'

const { t } = useI18n()
const store = immoStore()

const rows = ref([])
const total = ref(0)
const loading = ref(false)
const error = ref(null)
const severities = ref(['blocking', 'warning', 'info'])
const with_confirmed = ref(false)
const dialog = ref(false)
const target = ref(null)
const PAGE = 100

const severity_items = computed(() => catItems('compliance_severities_immo'))
const icon = s => ({ blocking: 'mdi-close-octagon-outline', warning: 'mdi-alert-outline', info: 'mdi-information-outline' }[s] || 'mdi-information-outline')
const color = s => ({ blocking: 'error', warning: 'warning' }[s])

function payload(offset) {
    const status = with_confirmed.value ? ['open', 'confirmed'] : ['open']
    const filter = [{ column: 'status_code', op: 'in', value: status }]
    if (severities.value.length && severities.value.length < 3) filter.push({ column: 'severity_code', op: 'in', value: severities.value })
    return {
        entity: 'compliance_findings_immo', limit: PAGE, offset, filter,
        sort: [{ column: 'severity_code', dir: 'asc' }, { column: 'detected_at', dir: 'desc' }],
        columns: ['severity_code', 'status_code', 'rule_code', 'message', 'entity_type', 'entity_id', 'legal_ref', 'detected_at'],
    }
}

async function load() {
    loading.value = true
    error.value = null
    try {
        await loadEntityTypes().catch(() => {})
        const res = await store.immoCall('entityList', payload(0))
        rows.value = res.rows || []
        total.value = res.total || rows.value.length
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}
async function more() {
    loading.value = true
    try {
        const res = await store.immoCall('entityList', payload(rows.value.length))
        rows.value = [...rows.value, ...(res.rows || [])]
    } catch (e) { store.showError(e) } finally { loading.value = false }
}

function open_entity(v) {
    target.value = { entity_type: v.entity_type, entity_id: v.entity_id }
    dialog.value = true
}

watch([severities, with_confirmed], load)
onMounted(load)
</script>

<style scoped>
.immo-compp__filters { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-lg); margin-bottom: var(--oserp-gap-lg); }
.immo-compp__list { list-style: none; padding: 0; display: flex; flex-direction: column; gap: var(--oserp-gap-sm); max-width: var(--oserp-content-max); }
.immo-compp__row { display: flex; align-items: flex-start; gap: var(--oserp-gap); width: 100%; text-align: left; padding: var(--oserp-gap); background: var(--oserp-surface); border: 1px solid var(--oserp-border); border-left-width: 4px; border-radius: var(--oserp-radius-sm); cursor: pointer; color: inherit; }
.immo-compp__row--blocking { border-left-color: rgb(var(--v-theme-error)); }
.immo-compp__row--warning { border-left-color: rgb(var(--v-theme-warning)); }
.immo-compp__row:hover, .immo-compp__row:focus-visible { background: var(--oserp-primary-faint); outline: none; }
.immo-compp__text { display: flex; flex-direction: column; flex: 1; min-width: 0; }
.immo-compp__msg { overflow-wrap: anywhere; }
.immo-compp__meta { display: flex; flex-wrap: wrap; align-items: baseline; gap: var(--oserp-gap-sm); color: var(--oserp-text-muted); font-size: 0.85em; overflow-wrap: anywhere; }
.immo-compp__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-sm); color: var(--oserp-text-muted); padding: var(--oserp-gap-xl); text-align: center; }
.immo-compp__hint { color: var(--oserp-text-muted); margin-bottom: var(--oserp-gap); }
.immo-compp__more { margin-top: var(--oserp-gap); }
</style>
