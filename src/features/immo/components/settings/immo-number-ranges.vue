<!-- src/features/immo/components/settings/immo-number-ranges.vue -->
<!-- Nummernkreise (Verträge, Belege …) mit Muster, Startwert und Zurücksetzen. -->
<template>
    <div>
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
        <v-table density="compact" class="immo-set__table">
            <thead><tr><th>{{ t('immo.settings.name') }}</th><th>{{ t('immo.settings.pattern') }}</th><th>{{ t('immo.settings.issued') }}</th><th>{{ t('immo.settings.last') }}</th><th /></tr></thead>
            <tbody>
                <tr v-for="r in items" :key="r.id">
                    <td>{{ r.name }}<div class="immo-set__muted">{{ r.entity_type }}</div></td>
                    <td><code>{{ r.pattern }}</code></td>
                    <td>{{ r.issued_count }}</td>
                    <td>{{ r.last_formatted || '–' }}</td>
                    <td class="text-end"><v-btn size="x-small" variant="text" icon="mdi-pencil-outline" :aria-label="t('immo.edit')" @click="edit(r)" /></td>
                </tr>
                <tr v-if="!loading && !items.length"><td colspan="5" class="immo-set__empty">{{ t('immo.settings.none') }}</td></tr>
            </tbody>
        </v-table>
        <v-dialog v-model="dlg" max-width="480">
            <v-card>
                <v-card-title class="d-flex align-center">{{ form.name }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="dlg = false" /></v-card-title>
                <v-card-text>
                    <v-text-field v-model="form.name" :label="t('immo.settings.name')" />
                    <v-text-field v-model="form.pattern" :label="t('immo.settings.pattern')" :hint="t('immo.settings.pattern_hint')" persistent-hint />
                    <v-text-field v-model.number="form.start_value" type="number" :label="t('immo.settings.start')" />
                    <v-text-field v-model.number="form.step" type="number" :label="t('immo.settings.step')" />
                    <v-select v-model="form.reset_mode_code" :items="resets" :label="t('immo.settings.reset')" />
                    <v-text-field v-model="form.valid_from" type="date" :label="t('immo.settings.valid_from')" />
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
import { catalogLabel } from '../../composables/useImmoFormat.js'

const { t } = useI18n()
const store = immoStore()
const { items, loading, error, load } = useImmoLoad('getNumberRanges', {}, 'ranges')
const dlg = ref(false)
const saving = ref(false)
const form = reactive({})
const resets = computed(() => {
    const opts = store.catalogOptions('number_reset_modes_immo')
    return (opts.length ? opts : [{ value: 'never' }, { value: 'yearly' }]).map(o => ({ value: o.value, title: catalogLabel('number_reset_modes_immo', o.value, o.label) }))
})
function edit(r) { Object.assign(form, { entity_type: r.entity_type, name: r.name, pattern: r.pattern, start_value: r.start_value, step: r.step, reset_mode_code: r.reset_mode_code, valid_from: r.valid_from, owner_id: r.owner_id }); dlg.value = true }
async function save() {
    saving.value = true
    try {
        await store.immoCall('saveNumberRange', { ...form })
        toast.success(t('immo.saved'))
        dlg.value = false
        load()
    } catch (e) { store.showError(e) } finally { saving.value = false }
}
onMounted(load)
</script>
