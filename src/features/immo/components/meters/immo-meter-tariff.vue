<!-- src/features/immo/components/meters/immo-meter-tariff.vue -->
<!--
    Liefervertrag und Tarif der Messstelle. Der Tarifcheck (getTariffOverview / checkTariff) wird gerade gebaut und
    spät gebunden: ist er in der Datenbank noch nicht vorhanden, erklärt ein Hinweis, was hier erscheint. Die Verträge der
    Messstelle selbst kommen aus den Verknüpfungen (supply_contract_points_immo).

    Props: point_id, building_id
-->
<template>
    <div class="mt">
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
        <template v-else>
            <div v-if="!links.length" class="mt__empty">
                <v-icon size="x-large">mdi-file-sign</v-icon>
                <p>{{ t('immo.meters.tariff.empty') }}</p>
                <p class="mt__hint">{{ t('immo.meters.tariff.empty_hint') }}</p>
            </div>
            <ul v-else class="mt__list">
                <li v-for="l in links" :key="l.id" class="mt__card">
                    <header class="mt__head">
                        <strong>{{ l.label }}</strong>
                        <span class="mt__sub">{{ formatDate(l.valid_from) }}<template v-if="l.valid_to"> – {{ formatDate(l.valid_to) }}</template></span>
                        <v-spacer />
                        <v-chip v-if="info_of(l)" size="small" variant="tonal" :color="AMPEL[info_of(l).ampel] || undefined">{{ t(`immo.meters.tariff.ampel.${info_of(l).ampel}`) }}</v-chip>
                    </header>
                    <dl v-if="info_of(l)" class="mt__facts">
                        <dt>{{ t('immo.meters.tariff.tariff') }}</dt><dd>{{ [info_of(l).supplier_name, info_of(l).tariff_name].filter(Boolean).join(' · ') || '–' }}</dd>
                        <dt>{{ t('immo.meters.tariff.annual_cost') }}</dt><dd>{{ info_of(l).annual_cost !== null && info_of(l).annual_cost !== undefined ? formatMoney(info_of(l).annual_cost) : '–' }}</dd>
                        <dt>{{ t('immo.meters.tariff.saving') }}</dt><dd>{{ info_of(l).saving_year ? formatMoney(info_of(l).saving_year) : '–' }}</dd>
                        <dt>{{ t('immo.meters.tariff.notice') }}</dt><dd>{{ info_of(l).next_notice_on ? formatDate(info_of(l).next_notice_on) : '–' }}</dd>
                        <dt>{{ t('immo.meters.tariff.guarantee') }}</dt><dd>{{ info_of(l).price_guarantee_until ? formatDate(info_of(l).price_guarantee_until) : '–' }}</dd>
                    </dl>
                    <div class="mt__actions">
                        <v-btn class="meters-labelled" v-if="contract_route" size="small" variant="text" prepend-icon="mdi-open-in-new" :to="{ name: contract_route, params: { id: String(l.contract_id) } }">{{ t('immo.meters.tariff.open_contract') }}</v-btn>
                        <v-btn class="meters-labelled" size="small" variant="tonal" prepend-icon="mdi-scale-balance" :loading="checking === l.contract_id" :disabled="tariff_missing" @click="check(l)">{{ t('immo.meters.tariff.check') }}</v-btn>
                    </div>
                </li>
            </ul>
            <v-alert v-if="tariff_missing" type="info" variant="tonal" density="compact" class="mt-3">{{ t('immo.meters.tariff.coming') }}</v-alert>
            <v-alert v-if="check_error" type="error" variant="tonal" density="compact" class="mt-3">{{ store.errorText(check_error) }}</v-alert>
        </template>
    </div>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatMoney } from '../../composables/useImmoFormat.js'

const props = defineProps({ point_id: { type: [Number, String], required: true }, building_id: { type: [Number, String], default: null } })
const { t } = useI18n()
const router = useRouter()
const store = immoStore()
const AMPEL = { red: 'error', yellow: 'warning', green: 'success', grey: undefined }

const links = ref([])
const overview = ref({})
const loading = ref(false)
const error = ref(null)
const tariff_missing = ref(false)
const checking = ref(null)
const check_error = ref(null)
const contract_route = computed(() => (router.hasRoute('immo-supply-contract') ? 'immo-supply-contract' : (router.hasRoute('immo-contract') ? 'immo-contract' : '')))
const info_of = (l) => overview.value[l.contract_id] || null

async function load() {
    loading.value = true; error.value = null; tariff_missing.value = false
    try {
        const res = await store.immoCall('entityList', { entity: 'supply_contract_points_immo', limit: 50, filter: [{ column: 'meter_point_id', op: 'eq', value: Number(props.point_id) }] })
        links.value = (res.rows || []).map(r => ({ id: r.key, ...r.values, label: r.labels?.contract_id || t('immo.meters.tariff.contract', { id: r.values.contract_id }) }))
        if (links.value.length) {
            try {
                const ov = await store.immoCall('getTariffOverview', props.building_id ? { building_id: Number(props.building_id) } : {})
                overview.value = Object.fromEntries((ov.contracts || []).map(c => [c.contract_id, c]))
            } catch (e) {
                if (e.isMissing) tariff_missing.value = true
            }
        }
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}

async function check(l) {
    checking.value = l.contract_id; check_error.value = null
    try {
        await store.immoCall('checkTariff', { contract_id: l.contract_id })
        await load()
    } catch (e) {
        if (e.isMissing) tariff_missing.value = true
        else check_error.value = e
    } finally {
        checking.value = null
    }
}
watch(() => props.point_id, load, { immediate: true })
</script>

<style scoped>
.mt__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-xl); color: var(--oserp-text-muted); text-align: center; }
.mt__hint { max-width: 40rem; }
.mt__list { list-style: none; padding: 0; margin: 0; display: grid; gap: var(--oserp-gap); }
.mt__card { border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); padding: var(--oserp-gap); background: var(--oserp-surface); }
.mt__head { display: flex; align-items: center; gap: var(--oserp-gap); flex-wrap: wrap; }
.mt__sub { color: var(--oserp-text-muted); font-size: 0.85rem; }
.mt__facts { display: grid; grid-template-columns: auto 1fr; gap: var(--oserp-gap-xs) var(--oserp-gap); margin: var(--oserp-gap) 0; }
.mt__facts dt { color: var(--oserp-text-muted); }
.mt__facts dd { margin: 0; }
.mt__actions { display: flex; gap: var(--oserp-gap-sm); flex-wrap: wrap; justify-content: flex-end; }
</style>
