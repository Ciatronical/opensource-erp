<!-- src/features/immo/components/money/money-reduction-dialog.vue -->
<!--
    Mietminderung erfassen und auf die Sollstellungen anwenden.
    Rechtsgrundlage: § 536 BGB (Minderung kraft Gesetzes bei Mangel), § 536c BGB (Mängelanzeige), bei Wohnraum § 536 Abs. 4 BGB
    (abweichende Vereinbarung zum Nachteil des Mieters unwirksam). Ohne Mängelanzeige warnt das Programm, speichert aber.
    Props: modelValue, contract_id
-->
<template>
    <v-dialog :model-value="modelValue" max-width="620" scrollable :fullscreen="display.smAndDown.value" @update:model-value="$emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="d-flex align-center">{{ t('immo.money.reduction.title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="$emit('update:modelValue', false)" /></v-card-title>
            <v-card-text>
                <template v-if="!saved">
                    <v-select v-model="form.reduction_kind_code" :items="kind_items" :label="t('immo.money.reduction.kind')" />
                    <v-text-field v-if="form.reduction_kind_code === 'percent'" v-model="form.percent" type="number" step="0.1" min="0" max="100" suffix="%" :label="t('immo.money.reduction.percent')" />
                    <v-text-field v-else v-model="form.fixed_amount" type="number" step="0.01" min="0" :label="t('immo.money.reduction.fixed')" />
                    <v-select v-model="form.base_code" :items="base_items" :label="t('immo.money.reduction.base')" />
                    <v-row density="compact">
                        <v-col cols="6"><v-text-field v-model="form.valid_from" type="date" :label="t('immo.money.reduction.from')" /></v-col>
                        <v-col cols="6"><v-text-field v-model="form.valid_to" type="date" :label="t('immo.money.reduction.to')" :hint="t('immo.money.reduction.to_hint')" persistent-hint /></v-col>
                    </v-row>
                    <v-text-field v-model="form.defect_notified_on" type="date" :label="t('immo.money.reduction.notified')" :hint="t('immo.money.reduction.notified_hint')" persistent-hint class="mt-2" />
                    <v-alert v-if="!form.defect_notified_on" type="warning" variant="tonal" density="compact" class="mt-2">{{ t('immo.money.reduction.no_notice') }}</v-alert>
                    <v-textarea v-model="form.reason_text" rows="2" auto-grow :label="t('immo.money.reduction.reason')" class="mt-2" />
                </template>
                <template v-else>
                    <v-alert type="success" variant="tonal" class="mb-3">{{ t('immo.money.reduction.saved') }}</v-alert>
                    <v-alert v-for="(w, i) in warnings" :key="i" type="warning" variant="tonal" density="compact" class="mb-2">{{ w.text || w }}</v-alert>
                    <p>{{ t('immo.money.reduction.apply_text') }}</p>
                </template>
                <p class="immo-money-rd__law">{{ t('immo.money.reduction.law') }}</p>
            </v-card-text>
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" @click="$emit('update:modelValue', false)">{{ saved ? t('immo.close') : t('immo.cancel') }}</v-btn>
                <v-btn v-if="!saved" color="primary" variant="flat" :loading="busy" :disabled="!valid" @click="save">{{ t('immo.save') }}</v-btn>
                <v-btn v-else color="primary" variant="flat" prepend-icon="mdi-check" :loading="busy" @click="apply">{{ t('immo.money.reduction.apply') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { computed, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { useDisplay } from 'vuetify'
import { catItems } from '../../composables/useImmoCatalog.js'
import { parseAmount, todayIso, useMoneyRun } from '../../composables/useMoney.js'

const props = defineProps({ modelValue: Boolean, contract_id: { type: Number, default: null } })
const emit = defineEmits(['update:modelValue', 'done'])
const { t } = useI18n()
const display = useDisplay()
const { busy, run } = useMoneyRun()
const saved = ref(false)
const reduction_id = ref(null)
const warnings = ref([])
const form = reactive({ reduction_kind_code: 'percent', percent: '', fixed_amount: '', base_code: 'gross_rent', valid_from: '', valid_to: '', defect_notified_on: '', reason_text: '' })
const kind_items = computed(() => catItems('reduction_kinds_immo'))
const base_items = computed(() => catItems('reduction_bases_immo'))
const valid = computed(() => form.valid_from && (form.reduction_kind_code === 'percent' ? parseAmount(form.percent) > 0 : parseAmount(form.fixed_amount) > 0))

watch(() => props.modelValue, (open) => {
    if (!open) return
    saved.value = false
    warnings.value = []
    Object.assign(form, { reduction_kind_code: 'percent', percent: '', fixed_amount: '', base_code: 'gross_rent', valid_from: todayIso(), valid_to: '', defect_notified_on: '', reason_text: '' })
})
async function save() {
    const p = { contract_id: props.contract_id, reduction_kind_code: form.reduction_kind_code, base_code: form.base_code, valid_from: form.valid_from, valid_to: form.valid_to || undefined, defect_notified_on: form.defect_notified_on || undefined, reason_text: form.reason_text || undefined }
    if (form.reduction_kind_code === 'percent') p.percent = parseAmount(form.percent)
    else p.fixed_amount = parseAmount(form.fixed_amount)
    const res = await run('immo_api_rent_reduction_save', p)
    if (res) { reduction_id.value = res.rent_reduction_id; warnings.value = res.warnings || []; saved.value = true; emit('done') }
}
async function apply() {
    const res = await run('immo_api_rent_reduction_apply', { rent_reduction_id: reduction_id.value }, t('immo.money.reduction.applied'))
    if (res) { emit('done'); emit('update:modelValue', false) }
}
</script>

<style scoped>
.immo-money-rd__law { margin: var(--oserp-gap) 0 0; font-size: 0.8125rem; color: var(--oserp-text-muted); }
</style>
