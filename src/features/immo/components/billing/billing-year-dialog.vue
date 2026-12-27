<!-- src/features/immo/components/billing/billing-year-dialog.vue -->
<!--
    Jahr anlegen: Abrechnungen für alle Häuser des Eigentümers in einem Zug (createSettlementYear). Erst die Vorschau (dry_run) mit dem,
    was angelegt und was übersprungen wird, dann das Anlegen. Event: created(Liste der neuen Abrechnungen)
-->
<template>
    <v-dialog :model-value="modelValue" :fullscreen="display.smAndDown.value" max-width="640" scrollable @update:model-value="emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="d-flex align-center">{{ t('immo.bill.year.title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="emit('update:modelValue', false)" /></v-card-title>
            <v-card-text>
                <p class="immo-bill-dlg__hint">{{ t('immo.bill.year.hint') }}</p>
                <v-select v-model="year" :items="years" :label="t('immo.bill.create.year')" />
                <v-progress-linear v-if="loading" indeterminate class="mb-2" />
                <v-alert v-if="error_text" type="error" variant="tonal" density="compact">{{ error_text }}</v-alert>
                <template v-if="plan">
                    <h4 class="immo-bill-dlg__h">{{ t('immo.bill.year.will_create', { n: plan.created.length }) }}</h4>
                    <ul v-if="plan.created.length" class="immo-bill-dlg__list">
                        <li v-for="c in plan.created" :key="c.billing_group_id"><v-icon size="small" color="success">mdi-plus-circle-outline</v-icon> <strong>{{ c.name }}</strong> · {{ formatDate(c.period_from) }} – {{ formatDate(c.period_to) }}</li>
                    </ul>
                    <h4 v-if="plan.skipped.length" class="immo-bill-dlg__h">{{ t('immo.bill.year.skipped', { n: plan.skipped.length }) }}</h4>
                    <ul v-if="plan.skipped.length" class="immo-bill-dlg__list">
                        <li v-for="c in plan.skipped" :key="c.billing_group_id">
                            <v-icon size="small">mdi-minus-circle-outline</v-icon> <strong>{{ c.name }}</strong> · {{ c.reason === 'before_group_start' ? t('immo.bill.year.reason.before_group_start', { date: formatDate(c.group_start) }) : immoLabel(`immo.bill.year.reason.${c.reason}`, c.text || c.reason) }}
                            <router-link v-if="c.settlement_id && c.reason !== 'before_group_start'" :to="{ name: 'immo-settlement', params: { id: String(c.settlement_id) } }" @click="emit('update:modelValue', false)">{{ t('immo.bill.create.open_existing') }}</router-link>
                        </li>
                    </ul>
                </template>
            </v-card-text>
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" class="immo-bill-touch" @click="emit('update:modelValue', false)">{{ t('immo.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" class="immo-bill-touch" :loading="busy" :disabled="!plan || !plan.created.length || !store.can('settlement.calculate')" data-bill="year-go" @click="create">{{ t('immo.bill.year.go', { n: plan?.created.length || 0 }) }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, immoLabel } from '../../composables/useImmoFormat.js'
import { yearChoices } from './billing.lib.js'

const props = defineProps({ modelValue: Boolean, year_default: { type: Number, default: null } })
const emit = defineEmits(['update:modelValue', 'created'])
const { t } = useI18n()
const display = useDisplay()
const store = immoStore()

const years = yearChoices(6)
const year = ref(new Date().getFullYear() - 1)
const plan = ref(null)
const loading = ref(false)
const busy = ref(false)
const error_text = ref('')
let seq = 0

async function preview() {
    if (!store.owner_id || !year.value) return
    const my = ++seq   // nur die Antwort auf die zuletzt gewählte Jahreszahl zählt
    loading.value = true; error_text.value = ''; plan.value = null
    try {
        const res = await store.immoCall('createSettlementYear', { owner_id: store.owner_id, year: year.value, dry_run: true })
        if (my === seq) plan.value = res
    } catch (e) { if (my === seq) error_text.value = store.errorText(e) } finally { if (my === seq) loading.value = false }
}
async function create() {
    busy.value = true; error_text.value = ''
    try {
        const res = await store.immoCall('createSettlementYear', { owner_id: store.owner_id, year: year.value })
        emit('update:modelValue', false)
        emit('created', res.created || [])
    } catch (e) { error_text.value = store.errorText(e) } finally { busy.value = false }
}
watch(() => props.modelValue, (v) => { if (v) { year.value = props.year_default || new Date().getFullYear() - 1; preview() } })
watch(year, preview)
</script>

<style scoped>
.immo-bill-dlg__hint { margin: 0 0 var(--oserp-gap); color: var(--oserp-text-muted); }
.immo-bill-dlg__h { margin: var(--oserp-gap) 0 var(--oserp-gap-sm); font-size: 1rem; }
.immo-bill-dlg__list { margin: 0; padding: 0; list-style: none; display: flex; flex-direction: column; gap: var(--oserp-gap-sm); }
.immo-bill-touch { min-height: 44px; }
</style>
