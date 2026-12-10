<!-- src/features/immo/components/meters/immo-meter-devices.vue -->
<!--
    Geräte einer Messstelle (auch frühere) mit Registern, Eichfrist und Fernauslesung. Anlegen und Bearbeiten über die
    generischen Formulare, Zählerwechsel über die Strukturänderung.

    Props: point (Messstelle), building_id (für den Zählerwechsel)
    Events: changed
-->
<template>
    <div class="md">
        <div class="md__bar">
            <p class="md__help">{{ t('immo.meters.devices.help') }}</p>
            <v-spacer />
            <v-btn class="meters-labelled" v-if="store.can('meter.write') && point.point_kind_code !== 'virtual'" variant="tonal" size="small" prepend-icon="mdi-swap-horizontal" @click="swap_open = true">{{ t('immo.meters.node.swap') }}</v-btn>
            <v-btn class="meters-labelled" v-if="store.can('meter.write') && point.point_kind_code !== 'virtual'" variant="tonal" size="small" prepend-icon="mdi-plus" @click="device_edit = { id: '' }">{{ t('immo.meters.devices.add_device') }}</v-btn>
        </div>
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
        <div v-else-if="!devices.length" class="md__empty">
            <v-icon size="x-large">mdi-gauge</v-icon>
            <p>{{ point.point_kind_code === 'virtual' ? t('immo.meters.devices.virtual') : t('immo.meters.devices.empty') }}</p>
        </div>
        <ul v-else class="md__list">
            <li v-for="d in devices" :key="d.id" class="md__card" :class="{ 'md__card--old': d.valid_to }">
                <header class="md__head">
                    <strong>{{ d.serial_no || t('immo.meters.devices.no_serial') }}</strong>
                    <span class="md__sub">{{ [d.manufacturer, d.model].filter(Boolean).join(' ') }}</span>
                    <v-chip size="x-small" variant="tonal" :color="d.valid_to ? undefined : 'success'">{{ d.valid_to ? t('immo.meters.devices.until', { date: formatDate(d.valid_to) }) : t('immo.meters.devices.current') }}</v-chip>
                    <v-spacer />
                    <v-btn v-if="store.can('meter.write')" icon="mdi-pencil-outline" size="x-small" variant="text" :aria-label="t('immo.meters.node.edit')" @click="device_edit = { id: d.id }" />
                </header>
                <dl class="md__facts">
                    <dt>{{ t('immo.meters.devices.valid') }}</dt><dd>{{ formatDate(d.valid_from) }}<template v-if="d.valid_to"> – {{ formatDate(d.valid_to) }}</template></dd>
                    <dt>{{ t('immo.meters.devices.type') }}</dt><dd>{{ d.meter_type_code ? catLabel('meter_types_immo', d.meter_type_code, d.meter_type_code) : '–' }}</dd>
                    <dt>{{ t('immo.meters.devices.calibration') }}</dt>
                    <dd>
                        <template v-if="d.calibration_valid_until">{{ formatDate(d.calibration_valid_until) }}</template><template v-else>–</template>
                        <v-chip v-if="cal(d).state === 'expired'" size="x-small" color="error" variant="tonal" class="ml-1">{{ t('immo.meters.devices.cal_expired') }}</v-chip>
                        <v-chip v-else-if="cal(d).state === 'soon'" size="x-small" color="warning" variant="tonal" class="ml-1">{{ t('immo.meters.devices.cal_soon') }}</v-chip>
                    </dd>
                    <dt>{{ t('immo.meters.devices.remote') }}</dt><dd>{{ d.remote_readable ? t('immo.yes') : t('immo.no') }}</dd>
                </dl>
                <h4 class="md__sub-title">{{ t('immo.meters.devices.registers') }}</h4>
                <ul class="md__regs">
                    <li v-for="r in registers_of(d.id)" :key="r.id">
                        <span>{{ r.label || catLabel('register_types_immo', r.register_type_code, r.register_type_code) }}<span v-if="r.is_primary" class="md__sub"> · {{ t('immo.meters.devices.primary') }}</span></span>
                        <span class="md__sub">{{ unitSymbol(r.unit_code) }}<template v-if="r.obis_code"> · {{ r.obis_code }}</template></span>
                        <v-btn v-if="store.can('meter.write')" icon="mdi-pencil-outline" size="x-small" variant="text" :aria-label="t('immo.meters.node.edit')" @click="register_edit = { id: r.id, device_id: d.id }" />
                    </li>
                    <li v-if="!registers_of(d.id).length" class="md__sub">{{ t('immo.meters.devices.no_registers') }}</li>
                </ul>
                <v-btn class="meters-labelled" v-if="store.can('meter.write')" size="x-small" variant="text" prepend-icon="mdi-plus" @click="register_edit = { id: '', device_id: d.id }">{{ t('immo.meters.devices.add_register') }}</v-btn>
            </li>
        </ul>

        <immo-entity-dialog :model-value="!!device_edit" entity="meter_devices_immo" :id="device_edit?.id ? String(device_edit.id) : ''" :defaults="{ meter_point_id: Number(point.id), valid_from: today }" :hide="['meter_point_id']" @update:model-value="device_edit = null" @saved="load" />
        <immo-entity-dialog :model-value="!!register_edit" entity="meter_registers_immo" :id="register_edit?.id ? String(register_edit.id) : ''" :defaults="{ device_id: register_edit?.device_id, valid_from: today }" :hide="['device_id']" @update:model-value="register_edit = null" @saved="load" />
        <immo-structure-dialog v-model="swap_open" kind="swap" :point="{ id: point.id, name: point.name, unit_code: point.unit_code }" :building_id="building_id" :on="today" @saved="load" />
    </div>
</template>

<script setup>
import { ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import ImmoEntityDialog from '../immo-entity-dialog.vue'
import ImmoStructureDialog from './immo-structure-dialog.vue'
import { calibrationState, isoDate, unitSymbol } from './useMeters.js'

const props = defineProps({ point: { type: Object, required: true }, building_id: { type: [Number, String], default: null } })
const emit = defineEmits(['changed'])
const { t } = useI18n()
const store = immoStore()

const today = isoDate()
const devices = ref([])
const registers = ref([])
const loading = ref(false)
const error = ref(null)
const device_edit = ref(null)
const register_edit = ref(null)
const swap_open = ref(false)

const cal = (d) => calibrationState(d)
const registers_of = (id) => registers.value.filter(r => r.device_id === id)

async function load() {
    loading.value = true; error.value = null
    try {
        const dev = await store.immoCall('entityList', { entity: 'meter_devices_immo', limit: 100, sort: [{ column: 'valid_from', dir: 'desc' }, { column: 'id', dir: 'desc' }],
            filter: [{ column: 'meter_point_id', op: 'eq', value: Number(props.point.id) }] })
        devices.value = (dev.rows || []).map(r => ({ id: r.key, ...r.values }))
        const ids = devices.value.map(d => d.id)
        const reg = ids.length ? await store.immoCall('entityList', { entity: 'meter_registers_immo', limit: 300, sort: [{ column: 'sort', dir: 'asc' }, { column: 'id', dir: 'asc' }],
            filter: [{ column: 'device_id', op: 'in', value: ids }] }) : { rows: [] }
        registers.value = (reg.rows || []).map(r => ({ id: r.key, ...r.values }))
        emit('changed', { devices: devices.value, registers: registers.value })
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}
watch(() => props.point.id, load, { immediate: true })
</script>

<style scoped>
.md__bar { display: flex; align-items: center; gap: var(--oserp-gap-sm); flex-wrap: wrap; margin-bottom: var(--oserp-gap); }
.md__help { color: var(--oserp-text-muted); max-width: 44rem; }
.md__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-xl); color: var(--oserp-text-muted); text-align: center; }
.md__list { list-style: none; padding: 0; margin: 0; display: grid; gap: var(--oserp-gap); grid-template-columns: repeat(auto-fill, minmax(min(100%, 22rem), 1fr)); }
.md__card { border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); padding: var(--oserp-gap); background: var(--oserp-surface); }
.md__card--old { background: var(--oserp-surface-soft); }
.md__head { display: flex; align-items: center; gap: var(--oserp-gap-sm); flex-wrap: wrap; }
.md__sub { color: var(--oserp-text-muted); font-size: 0.85rem; }
.md__facts { display: grid; grid-template-columns: auto 1fr; gap: var(--oserp-gap-xs) var(--oserp-gap); margin: var(--oserp-gap) 0; font-size: 0.9rem; }
.md__facts dt { color: var(--oserp-text-muted); }
.md__facts dd { margin: 0; }
.md__sub-title { font-size: 0.85rem; color: var(--oserp-text-muted); margin: var(--oserp-gap-sm) 0 var(--oserp-gap-xs); }
.md__regs { list-style: none; padding: 0; margin: 0; }
.md__regs li { display: flex; align-items: center; justify-content: space-between; gap: var(--oserp-gap-sm); padding: 2px 0; }
</style>
