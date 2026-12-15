<!-- src/features/immo/components/billing/billing-create-dialog.vue -->
<!--
    Abrechnung anlegen: Haus (Abrechnungskreis) und Jahr wählen, der Zeitraum wird von der Datenbank vorgeschlagen (suggestSettlementPeriod)
    und kann angepasst werden. Props: modelValue, preset { building_id?, billing_group_id?, year? }. Event: created(settlement_id)
-->
<template>
    <v-dialog :model-value="modelValue" :fullscreen="display.smAndDown.value" max-width="600" scrollable @update:model-value="emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="d-flex align-center">{{ t('immo.bill.create.title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="emit('update:modelValue', false)" /></v-card-title>
            <v-card-text>
                <p class="immo-bill-dlg__hint">{{ t('immo.bill.create.hint') }}</p>
                <v-progress-linear v-if="groups_loading" indeterminate />
                <v-alert v-else-if="!groups.length" type="info" variant="tonal">{{ t('immo.bill.create.no_house') }}</v-alert>
                <template v-else>
                    <v-select v-model="group_id" :items="groups" item-title="label" item-value="key" :label="t('immo.bill.create.house')" />
                    <v-select v-model="year" :items="years" :label="t('immo.bill.create.year')" />
                    <v-progress-linear v-if="period_loading" indeterminate class="mb-2" />
                    <v-alert v-if="period && period.reason" type="info" variant="tonal" density="compact" class="mb-3">{{ reasonText }}</v-alert>
                    <v-row density="compact">
                        <v-col cols="12" sm="6"><v-text-field v-model="from" type="date" :label="t('immo.bill.create.from')" :error-messages="field_errors.period_from" /></v-col>
                        <v-col cols="12" sm="6"><v-text-field v-model="to" type="date" :label="t('immo.bill.create.to')" :error-messages="field_errors.period_to" /></v-col>
                    </v-row>
                    <v-alert v-if="period && !period.period_ended" type="warning" variant="tonal" density="compact">{{ t('immo.bill.create.not_ended') }}</v-alert>
                </template>
                <v-alert v-if="error_text" type="error" variant="tonal" density="compact" class="mt-3">
                    {{ error_text }}
                    <template v-if="existing_id"> <router-link :to="{ name: 'immo-settlement', params: { id: String(existing_id) } }" @click="emit('update:modelValue', false)">{{ t('immo.bill.create.open_existing') }}</router-link></template>
                </v-alert>
            </v-card-text>
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" class="immo-bill-touch" @click="emit('update:modelValue', false)">{{ t('immo.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" class="immo-bill-touch" :loading="busy" :disabled="!group_id || !from || !to || !store.can('settlement.calculate')" @click="create">{{ t('immo.bill.create.go') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { immoLabel } from '../../composables/useImmoFormat.js'
import { yearChoices } from './billing.lib.js'

const props = defineProps({ modelValue: Boolean, preset: { type: Object, default: () => ({}) } })
const emit = defineEmits(['update:modelValue', 'created'])
const { t } = useI18n()
const display = useDisplay()
const store = immoStore()

const groups = ref([])
const groups_loading = ref(false)
const group_id = ref(null)
const years = yearChoices(6)
const year = ref(new Date().getFullYear() - 1)
const period = ref(null)
const period_loading = ref(false)
const from = ref('')
const to = ref('')
const busy = ref(false)
const error_text = ref('')
const existing_id = ref(null)
const field_errors = ref({})

const reasonText = computed(() => immoLabel(`immo.bill.period.reason.${period.value?.reason}`, t('immo.bill.period.reason.year')))

async function open() {
    error_text.value = ''; existing_id.value = null; field_errors.value = {}; period.value = null
    year.value = props.preset?.year || new Date().getFullYear() - 1
    groups_loading.value = true
    try {
        const filter = store.owner_id ? [{ column: 'owner_id', op: 'eq', value: store.owner_id }] : []
        groups.value = (await store.immoCall('entityList', { entity: 'billing_groups_immo', filter, limit: 200, columns: ['name', 'owner_id'] })).rows || []
        let g = props.preset?.billing_group_id || null
        if (!g && props.preset?.building_id) {
            const m = await store.immoCall('entityList', { entity: 'billing_group_members_immo', filter: [{ column: 'building_id', op: 'eq', value: props.preset.building_id }], limit: 5, columns: ['billing_group_id'] })
            g = m.rows?.[0]?.values?.billing_group_id || null
        }
        group_id.value = g && groups.value.some(x => x.key === g) ? g : (groups.value.length === 1 ? groups.value[0].key : null)
    } catch (e) {
        error_text.value = store.errorText(e)
    } finally {
        groups_loading.value = false
    }
}

async function suggest() {
    if (!group_id.value || !year.value) return
    period_loading.value = true
    try {
        const res = await store.immoCall('suggestSettlementPeriod', { billing_group_id: group_id.value, year: year.value })
        period.value = res.period
        from.value = res.period.period_from
        to.value = res.period.period_to
    } catch (e) {
        error_text.value = store.errorText(e)
    } finally {
        period_loading.value = false
    }
}

async function create() {
    busy.value = true; error_text.value = ''; existing_id.value = null; field_errors.value = {}
    try {
        const res = await store.immoCall('createSettlement', { billing_group_id: group_id.value, period_from: from.value, period_to: to.value, settlement_kind_code: period.value?.settlement_kind_code || 'operating_costs' })
        emit('update:modelValue', false)
        emit('created', res.settlement_id ?? res.settlement?.id)
    } catch (e) {
        error_text.value = store.errorText(e)
        field_errors.value = store.fieldErrors(e)
        existing_id.value = e.params?.settlement_id || null
    } finally {
        busy.value = false
    }
}

watch(() => props.modelValue, (v) => { if (v) open() })
watch([group_id, year], suggest)
</script>

<style scoped>
.immo-bill-dlg__hint { margin: 0 0 var(--oserp-gap); color: var(--oserp-text-muted); }
.immo-bill-touch { min-height: 44px; }
</style>
