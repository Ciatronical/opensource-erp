<!-- src/features/immo/components/settings/immo-settings-list.vue -->
<!-- Einstellungen des Moduls nach Gruppen; Änderung mit Begründung bei rechtlich relevanten Werten. -->
<template>
    <div>
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
        <section-card v-for="g in groups" :key="g.code" :title="immoLabel('immo.settings.group.' + g.code, g.code)" class="mb-4">
            <v-list density="compact" lines="two">
                <v-list-item v-for="s in g.items" :key="s.code" :title="untech(s.name)" :subtitle="untech(s.description)">
                    <template #append>
                        <span class="me-2">{{ shown(s) }}</span>
                        <v-chip v-if="s.is_legal_relevant" size="x-small" variant="tonal" class="me-2">{{ t('immo.settings.legal') }}</v-chip>
                        <v-btn size="x-small" variant="text" icon="mdi-pencil-outline" :aria-label="t('immo.edit')" @click="edit(s)" />
                    </template>
                </v-list-item>
            </v-list>
        </section-card>
        <v-dialog v-model="dlg" max-width="460">
            <v-card>
                <v-card-title class="d-flex align-center">{{ current?.name }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="dlg = false" /></v-card-title>
                <v-card-text>
                    <v-switch v-if="current?.data_type_code === 'boolean'" v-model="bool" :label="current.name" color="primary" />
                    <v-select v-else-if="current?.allowed_values?.length" v-model="value" :items="allowedItems(current)" :label="t('immo.settings.value')" />
                    <v-text-field v-else v-model="value" :label="t('immo.settings.value')" :type="['integer', 'number'].includes(current?.data_type_code) ? 'number' : 'text'" />
                    <v-textarea v-model="reason" rows="2" :label="t('immo.settings.reason') + (current?.is_legal_relevant ? ' *' : '')" :error-messages="reason_error" />
                </v-card-text>
                <v-card-actions><v-spacer /><v-btn variant="text" @click="dlg = false">{{ t('immo.cancel') }}</v-btn><v-btn color="primary" variant="flat" :loading="saving" @click="save">{{ t('immo.save') }}</v-btn></v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import * as toast from '@/core/utils/toasts.js'
import { immoStore } from '../../stores/immo.store.js'
import { useImmoLoad } from '../../composables/useImmoLoad.js'
import { immoLabel, untech, formatPercent } from '../../composables/useImmoFormat.js'

const { t } = useI18n()
const store = immoStore()
const { items, loading, error, load } = useImmoLoad('getImmoSettings', {}, 'settings')
const dlg = ref(false)
const current = ref(null)
const value = ref('')
const bool = ref(false)
const reason = ref('')
const reason_error = ref('')
const saving = ref(false)

const groups = computed(() => {
    const m = {}
    for (const s of items.value) (m[s.group_code || 'general'] ??= { code: s.group_code || 'general', items: [] }).items.push(s)
    return Object.values(m)
})
function shown(s) {
    if (s.value === null || s.value === undefined || s.value === '') return '–'
    if (s.value_label) return s.value_label   // Bezeichnung vom Server unverändert
    if (s.allowed_value_labels?.[s.value]) return s.allowed_value_labels[s.value]
    if (s.data_type_code === 'boolean') return t(String(s.value) === 'true' ? 'immo.yes' : 'immo.no')
    if (s.data_type_code === 'percent') return formatPercent(s.value)
    return s.value
}
/** Auswahlliste: Code mit Bezeichnung der Datenbank (allowed_value_labels), sonst der rohe Code */
const allowedItems = (s) => (s.allowed_values || []).map(v => ({ value: v, title: s.allowed_value_labels?.[v] || String(v) }))
function edit(s) { current.value = s; value.value = s.value ?? ''; bool.value = s.value === 'true'; reason.value = ''; reason_error.value = ''; dlg.value = true }
async function save() {
    if (current.value.is_legal_relevant && !reason.value.trim()) { reason_error.value = t('immo.error.IMMO_REQUIRED'); return }
    saving.value = true
    try {
        const v = current.value.data_type_code === 'boolean' ? String(bool.value) : String(value.value)
        await store.immoCall('saveImmoSetting', { code: current.value.code, value: v, reason: reason.value || undefined })
        toast.success(t('immo.saved'))
        dlg.value = false
        load()
        store.loadBoot(true)
    } catch (e) { store.showError(e) } finally { saving.value = false }
}
onMounted(load)
</script>
