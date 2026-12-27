<!-- src/features/immo/components/place/place-unit.vue -->
<!--
    Eine Wohnung (Einheit) mit allem, was zu ihr gehört – in der Reihenfolge der Wirklichkeit:
    die Wohnung selbst, wer sie bewohnt, ihre Zähler, ihre Mülltonnen, ihre Schlüssel, frühere Bewohner.
    Eine Abfrage für die Wohnung (immo_api_visual_unit), eine für das Mietverhältnis (immo_api_visual_tenant).
    Props: unit_id   Events: changed (Belegung, Zähler oder Tonnen haben sich geändert), close
-->
<template>
    <div class="pu" data-immo-unit-panel>
        <v-progress-linear v-if="loading && !data" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <template v-if="data">
            <header class="pu__head">
                <div class="pu__head-text">
                    <h2 class="pu__title">{{ unit.part || unit.name }}</h2>
                    <p class="pu__short">{{ unit.short }}</p>
                    <p class="pu__facts">{{ facts }}</p>
                </div>
                <v-btn v-if="can_write" icon="mdi-pencil-outline" variant="text" :title="t('immo.edit')" :aria-label="t('immo.edit')" @click="edit_open = true" />
                <v-btn icon="mdi-close" variant="text" :title="t('immo.close')" :aria-label="t('immo.close')" @click="emit('close')" />
            </header>

            <!-- Wer wohnt hier? -->
            <place-card icon="mdi-account-key-outline" :title="is_home ? t('immo.place.who_lives') : t('immo.place.who_uses')">
                <template v-if="unit.contract_id">
                    <place-people :contract_id="unit.contract_id" :people="unit.tenants || []" :contacts="data.contacts || []" @changed="reload" />
                    <dl class="pu__kv">
                        <dt>{{ t('immo.place.since') }}</dt><dd>{{ formatDate(unit.since) }}<template v-if="unit.until"> – {{ formatDate(unit.until) }}</template></dd>
                        <dt>{{ t('immo.place.monthly') }}</dt>
                        <dd>
                            <strong>{{ formatMoney(tenant?.monthly_total ?? unit.rent_total) }}</strong>
                            <button v-if="tenant?.items?.length" type="button" class="pu__more" @click="show_items = !show_items">{{ show_items ? t('immo.place.less') : t('immo.place.details') }}</button>
                        </dd>
                        <template v-if="show_items">
                            <template v-for="(it, i) in tenant.items" :key="i"><dt class="pu__sub">{{ it.name }}</dt><dd class="pu__sub">{{ formatMoney(it.gross) }}</dd></template>
                        </template>
                        <dt>{{ t('immo.place.account') }}</dt>
                        <dd>
                            <span v-if="Number(unit.open_due) > 0.004" class="pu__due">{{ t('immo.place.open_due', { amount: formatMoney(unit.open_due) }) }}</span>
                            <span v-else class="pu__ok"><v-icon icon="mdi-check-circle" size="18" /> {{ t('immo.place.paid') }}</span>
                        </dd>
                    </dl>
                    <div class="pu__actions">
                        <v-btn color="primary" variant="flat" prepend-icon="mdi-book-account-outline" :to="{ name: 'immo-money-account', params: { id: String(unit.contract_id) } }">{{ t('immo.place.to_account') }}</v-btn>
                        <v-btn color="primary" variant="tonal" prepend-icon="mdi-file-sign" :to="{ name: 'immo-contract', params: { id: String(unit.contract_id) } }">{{ t('immo.place.to_contract') }}</v-btn>
                        <v-btn v-if="has_letters" color="primary" variant="tonal" prepend-icon="mdi-email-edit-outline" :to="{ name: 'immo-letter-new', query: { entity_type: 'contract', entity_id: String(unit.contract_id) } }">{{ t('immo.place.write') }}</v-btn>
                    </div>
                </template>
                <template v-else>
                    <p class="pu__vacant">
                        <v-icon icon="mdi-door-open" size="28" />
                        <span v-if="unit.status === 'vacant'">{{ unit.vacant_since ? t('immo.place.vacant_since', { date: formatDate(unit.vacant_since) }) : t('immo.place.vacant') }}</span>
                        <span v-else>{{ t('immo.place.not_let') }}</span>
                    </p>
                    <div v-if="can_contract" class="pu__actions">
                        <v-btn color="primary" variant="flat" size="large" prepend-icon="mdi-account-plus-outline" :to="{ name: 'immo-contract-new', query: { unit_id: String(unit.id) } }">{{ t('immo.place.let_now') }}</v-btn>
                    </div>
                </template>
            </place-card>

            <place-card icon="mdi-counter" :title="t('immo.place.meters')" :count="unit.meters?.length || 0">
                <place-meters :meters="unit.meters || []" @changed="reload" />
            </place-card>

            <place-card icon="mdi-trash-can-outline" :title="t('immo.place.bins')" :count="data.bins.length">
                <place-bins :bins="data.bins" :unit_id="unit.id" @changed="reload" />
            </place-card>

            <place-card icon="mdi-key-variant" :title="t('immo.place.keys')" :count="data.keys.length">
                <template v-if="can_write" #action>
                    <v-btn variant="text" color="primary" prepend-icon="mdi-plus" @click="key_open = true">{{ t('immo.place.key_add') }}</v-btn>
                </template>
                <p v-if="!data.keys.length" class="pu__none">{{ t('immo.place.no_keys') }}</p>
                <ul v-else class="pu__keys">
                    <li v-for="k in data.keys" :key="k.id"><v-icon icon="mdi-key-variant" size="20" /> <strong>{{ k.type_name }}</strong> <span v-if="k.key_no">{{ k.key_no }}</span> <span class="pu__key-state">{{ k.status_name }}</span></li>
                </ul>
            </place-card>

            <place-card v-if="data.former.length" icon="mdi-history" :title="t('immo.place.former')" :count="data.former.length">
                <ul class="pu__former">
                    <li v-for="f in data.former" :key="f.contract_id">
                        <router-link :to="{ name: 'immo-contract', params: { id: String(f.contract_id) } }">{{ f.names || f.contract_no }}</router-link>
                        <span>{{ formatDate(f.from) }} – {{ formatDate(f.until) }}</span>
                    </li>
                </ul>
            </place-card>

            <p class="pu__foot">
                <router-link :to="{ name: 'immo-record', params: { entity: 'units_immo', id: String(unit.id) } }">{{ t('immo.place.all_details') }}</router-link>
            </p>
        </template>

        <immo-entity-dialog v-model="edit_open" entity="units_immo" :id="unit_id" @saved="reload" />
        <immo-entity-dialog v-model="key_open" entity="keys_immo" :defaults="{ unit_id, valid_from: today }" :hide="['building_id', 'plot_id', 'unit_id']" @saved="reload" />
    </div>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatMoney, formatNumber } from '../../composables/useImmoFormat.js'
import PlaceCard from './place-card.vue'
import PlaceMeters from './place-meters.vue'
import PlaceBins from './place-bins.vue'
import PlacePeople from './place-people.vue'
import ImmoEntityDialog from '../immo-entity-dialog.vue'

const props = defineProps({ unit_id: { type: Number, required: true } })
const emit = defineEmits(['changed', 'close'])
const { t } = useI18n()
const router = useRouter()
const store = immoStore()

const data = ref(null)
const tenant = ref(null)
const loading = ref(false)
const error = ref(null)
const show_items = ref(false)
const edit_open = ref(false)
const key_open = ref(false)
const today = new Date().toISOString().slice(0, 10)
const unit = computed(() => data.value?.unit || {})
const can_write = computed(() => store.can('masterdata.write'))
const can_contract = computed(() => store.can('contract.write') && router.hasRoute('immo-contract-new'))
const has_letters = computed(() => router.hasRoute('immo-letter-new'))
const is_home = computed(() => ['apartment', 'bungalow', 'guest_room'].includes(unit.value.unit_type_code))
const facts = computed(() => [
    unit.value.unit_type_name,
    unit.value.area ? `${formatNumber(unit.value.area, 2)} m²` : '',
    data.value?.unit?.rooms ? t('immo.place.rooms', { n: Number(data.value.unit.rooms) }) : '',
    unit.value.persons ? t('immo.place.persons', { n: Number(unit.value.persons) }, Number(unit.value.persons)) : '',
].filter(Boolean).join(' · '))


async function load() {
    loading.value = true
    error.value = null
    try {
        const res = await store.immoCall('immo_api_visual_unit', { unit_id: props.unit_id })
        data.value = res
        tenant.value = null
        if (res.unit?.contract_id && store.can('contract.read')) {
            try { tenant.value = await store.immoCall('immo_api_visual_tenant', { contract_id: res.unit.contract_id }) } catch { /* Einzelheiten der Miete bleiben weg */ }
        }
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}
async function reload() { await load(); emit('changed') }
watch(() => props.unit_id, () => { data.value = null; show_items.value = false; load() }, { immediate: true })
</script>

<style scoped>
.pu__head { display: flex; align-items: flex-start; gap: var(--oserp-gap-xs); margin-bottom: var(--oserp-gap-lg); padding: var(--oserp-gap-lg); border-radius: 14px; background: var(--oserp-primary); color: var(--oserp-on-primary, #fff); }
.pu__head-text { flex: 1 1 auto; min-width: 0; }
.pu__title { margin: 0; font-size: 1.75rem; font-weight: 800; line-height: 1.2; }
.pu__short { margin: 2px 0 0; font-weight: 600; overflow-wrap: anywhere; }
.pu__facts { margin: var(--oserp-gap-xs) 0 0; }
.pu__head :deep(.v-btn) { color: inherit; }
.pu__kv { display: grid; grid-template-columns: auto 1fr; gap: var(--oserp-gap-xs) var(--oserp-gap-lg); margin: var(--oserp-gap) 0; }
.pu__kv dt { color: var(--oserp-primary-strong); font-weight: 600; }
.pu__kv dd { margin: 0; }
.pu__sub { font-size: 0.9375rem; padding-left: var(--oserp-gap); }
.pu__more { margin-left: var(--oserp-gap-sm); border: 0; background: none; color: var(--oserp-primary); font: inherit; cursor: pointer; text-decoration: underline; }
.pu__due { color: rgb(var(--v-theme-error)); font-weight: 700; }
.pu__ok { color: rgb(var(--v-theme-success)); font-weight: 600; }
.pu__actions { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); }
.pu__actions :deep(.v-btn) { min-height: 44px; text-transform: none; }
.pu__vacant { display: flex; align-items: center; gap: var(--oserp-gap-sm); margin: 0 0 var(--oserp-gap); font-size: 1.125rem; font-weight: 600; color: rgb(var(--v-theme-warning)); }
.pu__none { margin: 0; }
.pu__keys, .pu__former { list-style: none; margin: 0; padding: 0; }
.pu__keys li, .pu__former li { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-xs) 0; }
.pu__former li { justify-content: space-between; }
.pu__key-state { margin-left: auto; }
.pu__foot { margin: var(--oserp-gap-lg) 0 0; text-align: center; }
</style>
