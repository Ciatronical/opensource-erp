<!-- src/features/immo/components/settings/immo-legal-params.vue -->
<!-- Rechtsparameter mit Quelle, Stand und Status; Überschreibung nur mit Begründung. -->
<template>
    <div>
        <div class="immo-set__bar">
            <v-text-field v-model="filter" :label="t('immo.list.search')" prepend-inner-icon="mdi-magnify" clearable class="immo-set__filter" />
            <v-select v-model="area" :items="areas" :label="t('immo.settings.area')" clearable class="immo-set__filter" />
        </div>
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
        <v-table density="compact" class="immo-set__table">
            <thead><tr>
                <th>{{ t('immo.settings.name') }}</th><th>{{ t('immo.settings.value') }}</th><th>{{ t('immo.settings.source') }}</th><th>{{ t('immo.settings.status') }}</th><th />
            </tr></thead>
            <tbody>
                <tr v-for="p in rows" :key="p.key + p.param_key">
                    <td>{{ p.name }}<div class="immo-set__muted">{{ p.key }}</div></td>
                    <td>{{ show(p) }}</td>
                    <td>{{ p.legal_ref }}<div v-if="p.valid_from" class="immo-set__muted">{{ t('immo.settings.valid_from') }} {{ formatDate(p.valid_from) }}</div></td>
                    <td>
                        <v-chip v-if="!p.found" size="x-small" color="warning" variant="tonal">{{ t('immo.settings.not_set') }}</v-chip>
                        <v-chip v-else-if="p.needs_review" size="x-small" color="warning" variant="tonal">{{ t('immo.settings.to_verify') }}</v-chip>
                        <v-chip v-else-if="p.from_default" size="x-small" variant="tonal">{{ t('immo.settings.default') }}</v-chip>
                        <v-chip v-else size="x-small" color="success" variant="tonal">{{ t('immo.settings.override') }}</v-chip>
                    </td>
                    <td class="text-end"><v-btn size="x-small" variant="text" icon="mdi-pencil-outline" :aria-label="t('immo.edit')" @click="edit(p)" /></td>
                </tr>
                <tr v-if="!loading && !rows.length"><td colspan="5" class="immo-set__empty">{{ t('immo.settings.none') }}</td></tr>
            </tbody>
        </v-table>
        <v-dialog v-model="dlg" max-width="480">
            <v-card>
                <v-card-title class="d-flex align-center">{{ current?.name }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="dlg = false" /></v-card-title>
                <v-card-text>
                    <v-text-field v-model="value" :label="t('immo.settings.value') + (current?.unit ? ' (' + current.unit + ')' : '')" :error-messages="errors.value" />
                    <v-text-field v-model="valid_from" type="date" :label="t('immo.settings.valid_from')" />
                    <v-textarea v-model="reason" rows="2" :label="t('immo.settings.reason') + ' *'" :error-messages="errors.reason" />
                </v-card-text>
                <v-card-actions><v-spacer /><v-btn variant="text" @click="dlg = false">{{ t('immo.cancel') }}</v-btn><v-btn color="primary" variant="flat" :loading="saving" @click="save">{{ t('immo.save') }}</v-btn></v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, onMounted, reactive, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import { immoStore } from '../../stores/immo.store.js'
import { useImmoLoad } from '../../composables/useImmoLoad.js'
import { formatDate, formatNumber } from '../../composables/useImmoFormat.js'

const { t } = useI18n()
const store = immoStore()
const { items, loading, error, load } = useImmoLoad('getLegalParams', {}, 'params')
const filter = ref('')
const area = ref(null)
const dlg = ref(false)
const current = ref(null)
const value = ref('')
const valid_from = ref(new Date().toISOString().slice(0, 10))
const reason = ref('')
const saving = ref(false)
const errors = reactive({})

const areas = computed(() => [...new Set(items.value.map(p => p.area_code).filter(Boolean))].sort())
const rows = computed(() => items.value.filter(p =>
    (!area.value || p.area_code === area.value) &&
    (!filter.value || (p.name + p.key).toLowerCase().includes(filter.value.toLowerCase()))))

function show(p) {
    if (!p.found) return '–'
    if (p.value_text !== null && p.value_text !== undefined) return p.value_text
    if (p.value_bool !== null && p.value_bool !== undefined) return t(p.value_bool ? 'immo.yes' : 'immo.no')
    return p.value_numeric !== null && p.value_numeric !== undefined ? formatNumber(p.value_numeric, 6) + (p.unit ? ' ' + p.unit : '') : '–'
}
function edit(p) {
    current.value = p
    value.value = p.found ? String(p.value_text ?? p.value_numeric ?? p.value_bool ?? '') : ''
    reason.value = ''
    for (const k of Object.keys(errors)) delete errors[k]
    dlg.value = true
}
async function save() {
    for (const k of Object.keys(errors)) delete errors[k]
    if (!reason.value.trim()) { errors.reason = t('immo.error.IMMO_REQUIRED'); return }
    if (value.value === '') { errors.value = t('immo.error.IMMO_REQUIRED'); return }
    const num = current.value.data_type_code && !['text', 'string', 'bool', 'boolean'].includes(current.value.data_type_code)
    saving.value = true
    try {
        await store.immoCall('saveLegalParamOverride', {
            key: current.value.key, param_key: current.value.param_key || '', value: num ? Number(value.value) : value.value,
            valid_from: valid_from.value, reason: reason.value,
        })
        toast.success(t('immo.saved'))
        dlg.value = false
        load()
    } catch (e) {
        Object.assign(errors, store.fieldErrors(e))
        store.showError(e)
    } finally { saving.value = false }
}
onMounted(load)
</script>
