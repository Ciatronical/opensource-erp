<!-- src/features/immo/components/finance/prospect-create-dialog.vue -->
<!-- Kaufkandidat anlegen: nur die wenigen Angaben, die man beim Inserat schon kennt; alles Weitere in der Akte -->
<template>
    <v-dialog :model-value="modelValue" max-width="620" :fullscreen="display.xs.value" @update:model-value="emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="d-flex align-center">{{ t('immo.finance.acq.create') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="emit('update:modelValue', false)" /></v-card-title>
            <v-card-text class="u4-stack">
                <p class="u4-muted u4-small">{{ t('immo.finance.acq.create_hint') }}</p>
                <v-text-field v-model="form.title" :label="t('immo.finance.acq.f_title')" :error-messages="errors.title" autofocus />
                <div class="u4-fields">
                    <v-text-field v-model="form.street" :label="t('immo.finance.acq.f_street')" />
                    <v-text-field v-model="form.zipcode" :label="t('immo.finance.acq.f_zipcode')" />
                    <v-text-field v-model="form.city" :label="t('immo.finance.acq.f_city')" />
                </div>
                <div class="u4-fields">
                    <v-text-field v-model="form.asking_price" type="number" min="0" step="1000" :label="t('immo.finance.acq.f_price')" suffix="€" :error-messages="errors.asking_price" />
                    <v-text-field v-model="form.living_area_m2" type="number" min="0" :label="t('immo.finance.acq.f_area')" suffix="m²" />
                    <v-text-field v-model="form.units_count" type="number" min="0" :label="t('immo.finance.acq.f_units')" />
                    <v-text-field v-model="form.rent_net_cold_yearly" type="number" min="0" step="100" :label="t('immo.finance.acq.f_rent')" suffix="€" />
                </div>
                <immo-field v-if="!store.owner_id" v-model="form.owner_id" :column="owner_column" entity="prospects_immo" :error="errors.owner_id" :label_text="t('immo.finance.acq.f_owner')" />
                <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
            </v-card-text>
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" @click="emit('update:modelValue', false)">{{ t('immo.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" :loading="saving" :disabled="!form.title" @click="save">{{ t('immo.save') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { reactive, ref, watch, computed } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import ImmoField from '../immo-field.vue'
import { compact, num } from './finance-util.js'
import './finance.css'

const props = defineProps({ modelValue: Boolean })
const emit = defineEmits(['update:modelValue', 'saved'])
const { t } = useI18n()
const display = useDisplay()
const store = immoStore()

const owner_column = computed(() => ({ name: 'owner_id', kind: 'reference', required: false, ref: { type: 'table', entity: 'owners_immo' }, label: t('immo.finance.acq.f_owner') }))
const blank = () => ({ title: '', street: '', zipcode: '', city: '', asking_price: '', living_area_m2: '', units_count: '', rent_net_cold_yearly: '', owner_id: store.owner_id || null })
const form = reactive(blank())
const errors = reactive({})
const error = ref(null)
const saving = ref(false)

watch(() => props.modelValue, open => { if (open) { Object.assign(form, blank()); error.value = null; Object.keys(errors).forEach(k => delete errors[k]) } })

async function save() {
    saving.value = true
    error.value = null
    Object.keys(errors).forEach(k => delete errors[k])
    try {
        const prospect = compact({
            ...form,
            asking_price: num(form.asking_price), living_area_m2: num(form.living_area_m2), units_count: num(form.units_count), rent_net_cold_yearly: num(form.rent_net_cold_yearly),
            status_code: 'idea', first_seen_on: new Date().toISOString().slice(0, 10),
        })
        const res = await store.immoCall('saveImmoProspect', { prospect })
        emit('saved', res.prospect)
        emit('update:modelValue', false)
    } catch (e) {
        error.value = e
        Object.assign(errors, store.fieldErrors(e))
    } finally {
        saving.value = false
    }
}
</script>
