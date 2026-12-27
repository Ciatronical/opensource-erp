<!-- src/features/immo/components/place/place-bins.vue -->
<!--
    Mülltonnen einer Wohnung oder (für alle) eines Hauses: farbige Tonnen mit Größe und Nummer; „Tonne hinzufügen“ öffnet einen kleinen Dialog.
    Props: bins [{ id, asset_type_code, type_name, litres, number, location }], unit_id oder building_id (wohin eine neue Tonne gehört)
    Events: changed
-->
<template>
    <div class="pb">
        <div class="pb__list">
            <button v-for="b in bins" :key="b.id" type="button" class="pb__bin" :disabled="!can_write" :data-immo-bin="b.id" @click="edit(b)">
                <v-icon icon="mdi-trash-can" size="34" :style="{ color: COLORS[b.asset_type_code] || '#607d8b' }" />
                <span class="pb__text">
                    <strong>{{ b.type_name }}</strong>
                    <span>{{ [b.litres ? t('immo.place.litres', { n: Number(b.litres) }) : '', b.number ? t('immo.place.bin_no', { no: b.number }) : ''].filter(Boolean).join(' · ') || '–' }}</span>
                </span>
            </button>
            <button v-if="can_write" type="button" class="pb__bin pb__bin--add" data-immo-bin="new" @click="add">
                <v-icon icon="mdi-plus" size="28" />
                <span class="pb__text"><strong>{{ t('immo.place.bin_add') }}</strong></span>
            </button>
        </div>
        <p v-if="!bins.length && !can_write" class="pb__none">{{ t('immo.place.no_bins') }}</p>

        <v-dialog v-model="open" max-width="460">
            <v-card>
                <v-card-title class="pb__dlg-title">
                    <v-icon icon="mdi-trash-can-outline" /> {{ form.id ? t('immo.place.bin_edit') : t('immo.place.bin_add') }}
                    <v-spacer />
                    <v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="open = false" />
                </v-card-title>
                <v-card-text>
                    <div class="pb__kinds">
                        <button v-for="k in kinds" :key="k.value" type="button" class="pb__kind" :class="{ 'pb__kind--on': form.asset_type_code === k.value }" @click="form.asset_type_code = k.value">
                            <v-icon icon="mdi-trash-can" size="30" :style="{ color: COLORS[k.value] || '#607d8b' }" />
                            {{ k.title }}
                        </button>
                    </div>
                    <v-btn-toggle v-model="form.litres" color="primary" divided mandatory="force" class="pb__sizes">
                        <v-btn v-for="s in SIZES" :key="s" :value="s">{{ s }} l</v-btn>
                    </v-btn-toggle>
                    <v-text-field v-model="form.number" :label="t('immo.place.bin_number')" hide-details class="mt-4" />
                    <v-alert v-if="error" type="error" variant="tonal" density="compact" class="mt-3">{{ store.errorText(error) }}</v-alert>
                </v-card-text>
                <v-card-actions>
                    <v-btn v-if="form.id" color="error" variant="text" prepend-icon="mdi-trash-can-outline" :loading="saving" @click="remove">{{ t('immo.place.bin_remove') }}</v-btn>
                    <v-spacer />
                    <v-btn color="primary" variant="flat" size="large" :loading="saving" :disabled="!form.asset_type_code" @click="save">{{ t('immo.save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, reactive, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { catItems, ensureCatalog } from '../../composables/useImmoCatalog.js'

const props = defineProps({ bins: { type: Array, default: () => [] }, unit_id: { type: Number, default: null }, building_id: { type: Number, default: null } })
const emit = defineEmits(['changed'])
const { t } = useI18n()
const store = immoStore()
const can_write = computed(() => store.can('masterdata.write'))
const COLORS = { bin_residual: '#37474f', bin_paper: '#1565c0', bin_bio: '#6d4c41', bin_recycling: '#f9a825', bin_glass: '#2e7d32' }
const SIZES = [60, 80, 120, 240, 1100]
const open = ref(false)
const saving = ref(false)
const error = ref(null)
const form = reactive({ id: null, asset_type_code: '', litres: 120, number: '' })
const kinds = computed(() => catItems('asset_types_immo').filter(k => String(k.value).startsWith('bin_')))

function add() { Object.assign(form, { id: null, asset_type_code: 'bin_residual', litres: 120, number: '' }); show() }
function edit(b) { Object.assign(form, { id: b.id, asset_type_code: b.asset_type_code, litres: Number(b.litres) || 120, number: b.number || '' }); show() }
function show() { error.value = null; ensureCatalog('asset_types_immo'); open.value = true }
async function run(fn, payload) {
    saving.value = true
    error.value = null
    try {
        await store.immoCall(fn, payload)
        open.value = false
        emit('changed')
    } catch (e) {
        error.value = e
    } finally {
        saving.value = false
    }
}
const save = () => run('immo_api_visual_bin_save', { id: form.id || undefined, unit_id: props.unit_id || undefined, building_id: props.building_id || undefined, asset_type_code: form.asset_type_code, litres: form.litres, number: form.number })
const remove = () => run('immo_api_visual_bin_remove', { id: form.id })
</script>

<style scoped>
.pb__list { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); }
.pb__bin { display: flex; align-items: center; gap: var(--oserp-gap-sm); min-height: 56px; padding: var(--oserp-gap-sm) var(--oserp-gap-lg) var(--oserp-gap-sm) var(--oserp-gap); border: 1px solid var(--oserp-border-soft); border-radius: 12px; background: var(--oserp-surface); color: inherit; font: inherit; text-align: left; cursor: pointer; }
.pb__bin:not(:disabled):hover, .pb__bin:focus-visible { border-color: var(--oserp-primary); outline: none; }
.pb__bin--add { border: 2px dashed var(--oserp-primary-soft); color: var(--oserp-primary); }
.pb__text { display: flex; flex-direction: column; }
.pb__none { margin: 0; }
.pb__dlg-title { display: flex; align-items: center; gap: var(--oserp-gap-sm); background: var(--oserp-primary); color: var(--oserp-on-primary, #fff); }
.pb__kinds { display: grid; grid-template-columns: repeat(auto-fill, minmax(120px, 1fr)); gap: var(--oserp-gap-sm); margin: var(--oserp-gap) 0 var(--oserp-gap-lg); }
.pb__kind { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-xs); padding: var(--oserp-gap); border: 2px solid var(--oserp-border-soft); border-radius: 12px; background: var(--oserp-surface); color: inherit; font: inherit; font-weight: 600; cursor: pointer; }
.pb__kind--on { border-color: var(--oserp-primary); background: var(--oserp-primary-soft); }
.pb__sizes { width: 100%; }
.pb__sizes :deep(.v-btn) { flex: 1 1 0; min-height: 44px; text-transform: none; }
</style>
