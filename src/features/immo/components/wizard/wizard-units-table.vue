<!-- src/features/immo/components/wizard/wizard-units-table.vue -->
<!--
    Schnellerfassung der Einheiten als Tabelle: Zeilen erzeugen ("5 Wohnungen"), danach Bezeichnung, Art, Etage, Lage, Fläche,
    Personen und Belegung je Zeile ändern. Auf dem Handy wird jede Zeile zu einer kleinen Karte.
-->
<template>
    <div class="wz-units">
        <div class="wz-units__gen">
            <v-text-field v-model.number="gen_count" type="number" min="1" max="200" :label="t('immo.wizard.units.gen_count')" class="wz-units__gen-n" />
            <v-select v-model="gen_type" :items="unit_types" :label="t('immo.wizard.units.type')" class="wz-units__gen-type" />
            <v-btn variant="tonal" color="primary" size="large" prepend-icon="mdi-playlist-plus" @click="generate">{{ t('immo.wizard.units.generate') }}</v-btn>
        </div>
        <p v-if="units.length" class="wz-units__tip"><v-icon icon="mdi-lightbulb-on-outline" size="20" /> {{ t('immo.wizard.units.place_tip') }}</p>
        <p v-if="!units.length" class="wz-units__empty">{{ t('immo.wizard.units.empty') }}</p>
        <div v-for="(u, i) in units" :key="i" class="wz-units__row" :data-wizard-unit="i">
            <v-text-field v-model="u.name" :label="t('immo.wizard.units.name')" :error-messages="errors[i]" />
            <v-select v-model="u.unit_type_code" :items="unit_types" :label="t('immo.wizard.units.type')" />
            <v-combobox v-model="u.floor_label" :items="floors" :label="t('immo.wizard.units.floor')" :data-wizard-floor="i" />
            <v-combobox v-model="u.position_label" :items="positions" :label="t('immo.wizard.units.position')" :data-wizard-position="i" />
            <v-text-field :model-value="u.metrics?.living_area" type="number" min="0" step="0.01" :label="t('immo.wizard.units.area')" suffix="m²" @update:model-value="setArea(u, $event)" />
            <v-text-field :model-value="u.metrics?.persons" type="number" min="0" :label="t('immo.wizard.units.persons')" @update:model-value="setMetric(u, 'persons', $event)" />
            <v-select v-model="u.occupancy_status_code" :items="occupancy" :label="t('immo.wizard.units.occupancy')" clearable />
            <v-btn icon="mdi-delete-outline" variant="text" :aria-label="t('immo.wizard.units.remove')" @click="units.splice(i, 1)" />
        </div>
        <v-btn v-if="units.length" variant="text" prepend-icon="mdi-plus" @click="addRow">{{ t('immo.wizard.units.add') }}</v-btn>
    </div>
</template>

<script setup>
import { ref } from 'vue'
import { useI18n } from 'vue-i18n'

const props = defineProps({ units: { type: Array, required: true }, unit_types: { type: Array, default: () => [] }, occupancy: { type: Array, default: () => [] }, errors: { type: Object, default: () => ({}) } })
const { t } = useI18n()
// Auswahlwerte für Etage und Lage: aus ihnen bildet die Datenbank den Kurznamen (EG-links); freie Eingabe bleibt möglich
const floors = t('immo.wizard.units.floors').split(';').map(x => x.trim())
const positions = t('immo.wizard.units.positions').split(';').map(x => x.trim())
const gen_count = ref(4)
const gen_type = ref(props.unit_types.find(x => x.value === 'apartment')?.value || props.unit_types[0]?.value || null)

function newRow(n, type) {
    const label = props.unit_types.find(x => x.value === type)?.title || ''
    return { name: `${label} ${n}`.trim(), unit_no: String(n), unit_type_code: type, floor_label: null, position_label: null, metrics: {}, occupancy_status_code: null }
}
function generate() {
    const start = props.units.length
    for (let i = 1; i <= Math.min(Math.max(Number(gen_count.value) || 0, 0), 200); i++) props.units.push(newRow(start + i, gen_type.value))
}
const addRow = () => props.units.push(newRow(props.units.length + 1, gen_type.value))
function setMetric(u, key, v) {
    u.metrics = { ...(u.metrics || {}) }
    if (v === '' || v === null) delete u.metrics[key]; else u.metrics[key] = Number(v)
}
// Wohn- und Heizfläche zunächst gleich; die Heizfläche lässt sich später in der Einheit anpassen
function setArea(u, v) { setMetric(u, 'living_area', v); setMetric(u, 'heated_area', v) }
</script>

<style scoped>
.wz-units__gen { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap); margin-bottom: var(--oserp-gap); }
.wz-units__gen-n { max-width: 140px; }
.wz-units__gen-type { max-width: 260px; }
.wz-units__empty { color: var(--oserp-text-muted); }
.wz-units__tip { display: flex; align-items: flex-start; gap: var(--oserp-gap-xs); margin: 0 0 var(--oserp-gap); padding: var(--oserp-gap-sm) var(--oserp-gap); border-radius: var(--oserp-radius); background: var(--oserp-primary-soft); color: var(--oserp-primary-strong); }
.wz-units__row { display: grid; grid-template-columns: 1.1fr 1fr 0.9fr 1.1fr 0.8fr 0.8fr 1fr auto; gap: var(--oserp-gap-sm); align-items: start; border-bottom: 1px solid var(--oserp-border-soft); padding-top: var(--oserp-gap-sm); }
@media (max-width: 959px) {
    .wz-units__row { grid-template-columns: 1fr 1fr; background: var(--oserp-surface-soft); border-radius: var(--oserp-radius); padding: var(--oserp-gap-sm); margin-bottom: var(--oserp-gap-sm); border-bottom: 0; }
}
</style>
