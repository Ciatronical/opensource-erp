<!--
    Anfangsbestand der Kasse: Bargeld am Stichtag eintragen, ändern oder löschen.

    Gebucht wird Kasse an Saldenvortragskonto als Eröffnungsbuchung
    (setCashOpeningBalance). Das Kassenbuch rechnet ab diesem Tag und zeigt den
    Betrag als „Anfangsbestand" — er steht dort nicht als Zeile, deshalb ist
    dieser Dialog auch die Stelle, an der er wieder geändert wird.
-->
<template>
    <v-dialog :model-value="modelValue" max-width="480" persistent @update:model-value="v => emit('update:modelValue', v)">
        <v-card>
            <BankDialogHead icon="mdi-ray-start-arrow" :title="t('KasseView.opening.title')" @close="close" />

            <v-card-text class="opening-body">
                <div class="opening-intro">{{ t('KasseView.opening.intro') }}</div>

                <v-progress-linear v-if="loading" indeterminate />

                <template v-else>
                    <!-- Saldenvortrag aus einer Sammelbuchung (Jahresabschluss): hier nicht änderbar -->
                    <v-alert v-if="current && !current.editable" type="info" variant="tonal" density="compact">
                        {{ t('KasseView.opening.foreign', { amount: formatCurrency(current.amount), date: formatDate(current.transdate) }) }}
                    </v-alert>
                    <v-alert v-else-if="current" type="info" variant="tonal" density="compact">
                        {{ t('KasseView.opening.current', { amount: formatCurrency(current.amount), date: formatDate(current.transdate) }) }}
                    </v-alert>

                    <v-alert v-if="!charts.length" type="warning" variant="tonal" density="compact">
                        {{ t('KasseView.opening.noAccount') }}
                    </v-alert>

                    <v-text-field
                        v-model="form.transdate"
                        :label="t('KasseView.opening.date')"
                        type="date"
                        density="compact"
                        variant="outlined"
                        hide-details
                    />
                    <v-text-field
                        v-model="form.amount"
                        :label="t('KasseView.opening.amount')"
                        type="number"
                        step="0.01"
                        min="0.01"
                        density="compact"
                        variant="outlined"
                        hide-details
                        prepend-inner-icon="mdi-currency-eur"
                        autofocus
                        @keyup.enter="save"
                    />
                    <v-select
                        v-model="form.counter_chart_id"
                        :items="charts"
                        :item-title="c => `${c.accno} – ${c.description}`"
                        item-value="id"
                        :label="t('KasseView.opening.counterAccount')"
                        density="compact"
                        variant="outlined"
                        hide-details
                    />

                    <!-- Buchungen vor dem Stichtag fallen aus dem Bestand: vorher sagen -->
                    <v-alert v-if="hasEarlierBookings" type="warning" variant="tonal" density="compact">
                        {{ t('KasseView.opening.earlierBookings', { date: formatDate(form.transdate), first: formatDate(first_booking_date) }) }}
                    </v-alert>
                </template>
            </v-card-text>

            <v-card-actions>
                <v-btn v-if="replaceable" color="error" variant="text" :loading="deleting" :disabled="saving" @click="remove">
                    {{ t('KasseView.delete') }}
                </v-btn>
                <v-spacer />
                <v-btn :disabled="saving || deleting" @click="close">{{ t('KasseView.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" :loading="saving" :disabled="loading || deleting || !charts.length" @click="save">
                    {{ t('KasseView.save') }}
                </v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { ref, reactive, computed, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import axios from 'axios'
import Swal from 'sweetalert2'
import BankDialogHead from './bank-dialog-head.component.vue'
import * as alerts from '@/core/utils/alerts.js'

const props = defineProps({
    modelValue: { type: Boolean, default: false },
    registerId: { type: Number, default: null },
    // Jahr der Ansicht: Vorbelegung des Stichtags (01.01.), solange die Kasse noch leer ist
    year:       { type: Number, default: () => new Date().getFullYear() },
})
const emit = defineEmits(['update:modelValue', 'saved'])

const { t } = useI18n()
const API_URL = '/api/banking/'

const loading  = ref(false)
const saving   = ref(false)
const deleting = ref(false)
const current  = ref(null)           // letzter Saldenvortrag der Kasse
const charts   = ref([])             // Saldenvortragskonten, das passendste zuerst
const first_booking_date = ref(null) // erste Buchung der Kasse
const form = reactive({ transdate: '', amount: '', counter_chart_id: null })

// Nur ein einfacher Anfangsbestand (zwei Beine) wird ersetzt oder gelöscht
const replaceable = computed(() => !!current.value?.editable)

const hasEarlierBookings = computed(() =>
    !!form.transdate && !!first_booking_date.value && first_booking_date.value < form.transdate)

watch(() => props.modelValue, open => { if (open) load() })

async function load() {
    loading.value = true
    current.value = null
    try {
        const res = await axios.post(API_URL, { action: 'getCashOpeningBalance', cash_register_id: props.registerId })
        if (!res.data?.success) { alerts.error(errorText(res)); close(); return }
        const p = res.data.payload
        current.value            = p.current
        charts.value             = p.charts || []
        first_booking_date.value = p.first_booking_date

        if (replaceable.value) {
            // Vorhandenen Anfangsbestand zum Ändern vorlegen
            form.transdate        = p.current.transdate
            form.amount           = Number(p.current.amount).toFixed(2)
            form.counter_chart_id = charts.value.some(c => c.id === p.current.counter_chart_id)
                ? p.current.counter_chart_id : (charts.value[0]?.id ?? null)
        } else {
            // Neu: 01.01. des Jahres, in dem die Kasse beginnt (erste Buchung), sonst des Jahres der Ansicht.
            // Nach einem fremden Saldenvortrag bleibt der Stichtag leer — er muss später liegen als dieser.
            const year = p.first_booking_date ? p.first_booking_date.slice(0, 4) : String(props.year)
            form.transdate        = p.current ? '' : `${year}-01-01`
            form.amount           = ''
            form.counter_chart_id = charts.value[0]?.id ?? null
        }
    } finally {
        loading.value = false
    }
}

async function save() {
    const amount = Number(form.amount)
    if (!form.transdate)        { alerts.error(t('KasseView.opening.dateRequired')); return }
    if (!amount || amount <= 0) { alerts.error(t('KasseView.amountRequired')); return }

    saving.value = true
    try {
        const res = await axios.post(API_URL, {
            action:           'setCashOpeningBalance',
            cash_register_id: props.registerId,
            transdate:        form.transdate,
            amount,
            counter_chart_id: form.counter_chart_id || undefined,
            replace_gl_id:    replaceable.value ? current.value.gl_id : undefined,
        })
        if (res.data?.success) {
            alerts.success(t('KasseView.opening.saved'))
            emit('saved')
            close()
        } else {
            alerts.error(errorText(res))
        }
    } finally {
        saving.value = false
    }
}

async function remove() {
    const result = await Swal.fire({
        title: t('KasseView.opening.deleteConfirm'), icon: 'warning',
        showCancelButton: true, confirmButtonColor: '#d33',
        confirmButtonText: t('KasseView.delete'), cancelButtonText: t('KasseView.cancel'),
    })
    if (!result.isConfirmed) return

    deleting.value = true
    try {
        const res = await axios.post(API_URL, {
            action: 'deleteCashOpeningBalance', cash_register_id: props.registerId, gl_id: current.value.gl_id,
        })
        if (res.data?.success) {
            alerts.success(t('KasseView.opening.deleted'))
            emit('saved')
            close()
        } else {
            alerts.error(errorText(res))
        }
    } finally {
        deleting.value = false
    }
}

function close() { emit('update:modelValue', false) }

// Die lesbare Meldung steht im payload, text ist nur der Fehlercode
function errorText(res) {
    const payload = res?.data?.payload
    return typeof payload === 'string' && payload !== '' ? payload : (res?.data?.text || t('KasseView.saveError'))
}

function formatCurrency(v) { return new Intl.NumberFormat('de-DE', { style: 'currency', currency: 'EUR' }).format(Number(v) || 0) }
function formatDate(d)     { return d ? new Date(d).toLocaleDateString('de-DE') : '—' }
</script>

<style scoped>
.opening-body {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-lg);
    padding-top: var(--oserp-gap-lg);
}
.opening-intro {
    color: var(--oserp-text-muted);
}
</style>
