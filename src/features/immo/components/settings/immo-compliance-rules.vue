<!-- src/features/immo/components/settings/immo-compliance-rules.vue -->
<!-- Prüfregeln: an/aus nur mit Begründung; Systemregeln bleiben nachvollziehbar. -->
<template>
    <div>
        <div class="immo-set__bar">
            <v-text-field v-model="filter" :label="t('immo.list.search')" prepend-inner-icon="mdi-magnify" clearable class="immo-set__filter" />
            <v-select v-model="area" :items="areas" :label="t('immo.settings.area')" clearable class="immo-set__filter" />
        </div>
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
        <v-table density="compact" class="immo-set__table">
            <thead><tr><th>{{ t('immo.settings.rule') }}</th><th>{{ t('immo.settings.source') }}</th><th>{{ t('immo.settings.status') }}</th><th>{{ t('immo.settings.active') }}</th></tr></thead>
            <tbody>
                <tr v-for="r in rows" :key="r.id">
                    <td>{{ r.name }}<div class="immo-set__muted">{{ r.code }}</div></td>
                    <td>{{ r.legal_ref }}</td>
                    <td>
                        <v-chip v-if="r.status_code === 'to_verify'" size="x-small" color="warning" variant="tonal">{{ t('immo.settings.to_verify') }}</v-chip>
                        <v-chip v-if="!r.has_function" size="x-small" variant="tonal">{{ t('immo.settings.no_function') }}</v-chip>
                        <v-chip v-if="r.open_findings" size="x-small" color="error" variant="tonal">{{ t('immo.dashboard.findings', { n: r.open_findings }) }}</v-chip>
                    </td>
                    <td><v-switch :model-value="r.active" density="compact" hide-details color="primary" :aria-label="t('immo.settings.active')" @update:model-value="ask(r, $event)" /></td>
                </tr>
                <tr v-if="!loading && !rows.length"><td colspan="4" class="immo-set__empty">{{ t('immo.settings.none') }}</td></tr>
            </tbody>
        </v-table>
        <v-dialog v-model="dlg" max-width="460">
            <v-card>
                <v-card-title class="d-flex align-center">{{ target?.name }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="dlg = false" /></v-card-title>
                <v-card-text>
                    <p class="mb-3">{{ t(want_active ? 'immo.settings.rule_on' : 'immo.settings.rule_off') }}</p>
                    <v-textarea v-model="reason" rows="2" :label="t('immo.settings.reason') + ' *'" :error-messages="reason_error" />
                </v-card-text>
                <v-card-actions><v-spacer /><v-btn variant="text" @click="dlg = false">{{ t('immo.cancel') }}</v-btn><v-btn color="primary" variant="flat" :loading="saving" @click="confirmChange">{{ t('immo.save') }}</v-btn></v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import { immoStore } from '../../stores/immo.store.js'
import { useImmoLoad } from '../../composables/useImmoLoad.js'

const { t } = useI18n()
const store = immoStore()
const { items, loading, error, load } = useImmoLoad('getComplianceRules', {}, 'rules')
const filter = ref('')
const area = ref(null)
const dlg = ref(false)
const target = ref(null)
const want_active = ref(true)
const reason = ref('')
const reason_error = ref('')
const saving = ref(false)

const areas = computed(() => [...new Set(items.value.map(r => r.area_code).filter(Boolean))].sort())
const rows = computed(() => items.value.filter(r =>
    (!area.value || r.area_code === area.value) &&
    (!filter.value || (r.name + r.code).toLowerCase().includes(filter.value.toLowerCase()))))

function ask(rule, active) { target.value = rule; want_active.value = !!active; reason.value = ''; reason_error.value = ''; dlg.value = true }
async function confirmChange() {
    if (!reason.value.trim()) { reason_error.value = t('immo.error.IMMO_REQUIRED'); return }
    saving.value = true
    try {
        await store.immoCall('setComplianceRuleDisabled', { rule_id: target.value.id, disabled: !want_active.value, reason: reason.value })
        toast.success(t('immo.saved'))
        dlg.value = false
        load()
    } catch (e) { store.showError(e) } finally { saving.value = false }
}
onMounted(load)
</script>
