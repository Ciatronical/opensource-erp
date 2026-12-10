<!-- src/features/immo/components/finance/ops-energy.vue -->
<!-- Energieausweis: Pflichtstatus, Ausweise, UNVERBINDLICHE Schätzung, Pflichtangaben im Inserat -->
<template>
    <div class="u4-stack">
        <v-alert v-if="!building_id" type="info" variant="tonal" density="compact">{{ t('immo.finance.ops.pick_building') }}</v-alert>
        <template v-else>
            <v-alert v-if="status" :type="status.has_certificate ? 'success' : 'warning'" variant="tonal" density="compact">
                {{ t(status.has_certificate ? 'immo.finance.energy.have' : 'immo.finance.energy.missing', { kind: status.kind_required }) }}
                <template v-if="status.kind_required_uncertain"> {{ t('immo.finance.energy.uncertain') }}</template>
            </v-alert>
            <v-alert v-for="w in status?.warnings || []" :key="w.code" type="warning" variant="tonal" density="compact">{{ w.text }}</v-alert>
            <immo-entity-list entity="energy_certificates_immo" parent_column="building_id" :parent_id="building_id" embedded :defaults="{ building_id: Number(building_id) }" :title="t('immo.finance.energy.certificates')" @changed="load" />
            <section-card :title="t('immo.finance.energy.estimate')" icon="mdi-lightning-bolt-outline">
                <p class="u4-note u4-note--warn">{{ t('immo.finance.energy.estimate_hint') }}</p>
                <div class="u4-row"><v-btn size="small" variant="tonal" :loading="estimating" @click="estimate">{{ t('immo.finance.energy.run') }}</v-btn></div>
                <v-alert v-if="est_error" type="info" variant="tonal" density="compact">{{ t('immo.finance.energy.estimate_failed') }}</v-alert>
                <pre v-if="est" class="u4-pre">{{ JSON.stringify(est, null, 2) }}</pre>
            </section-card>
        </template>
    </div>
</template>

<script setup>
import { onMounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import ImmoEntityList from '../immo-entity-list.vue'
import './finance.css'

const props = defineProps({ building_id: { type: [Number, String], default: null } })
const { t } = useI18n()
const store = immoStore()
const status = ref(null)
const est = ref(null)
const est_error = ref(false)
const estimating = ref(false)

async function load() {
    status.value = null
    if (!props.building_id) return
    try { status.value = await store.immoCall('immoEnergyCertificateStatus', { building_id: Number(props.building_id) }) } catch (e) { store.showError(e) }
}
async function estimate() {
    estimating.value = true
    est_error.value = false
    est.value = null
    try { est.value = await store.immoCall('immoEnergyEstimate', { building_id: Number(props.building_id) }) } catch { est_error.value = true } finally { estimating.value = false }
}
watch(() => props.building_id, load)
onMounted(load)
</script>
