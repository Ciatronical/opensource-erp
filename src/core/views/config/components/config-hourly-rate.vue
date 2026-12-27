<!-- src/core/views/config/components/config-hourly-rate.vue -->
<!--
    Standard-Stundensatz mit Bezugseinheit. Der Knopf überträgt den Satz als
    Verkaufspreis auf alle gültigen Dienstleistungen mit dieser Einheit.
-->
<template>
    <setting-row name="customer_hourly_rate" :label="t('defaultHourlyRate')" :help="t('defaultHourlyRate_help')">
        <div class="config-rate">
            <v-text-field
                v-model="defaults.customer_hourly_rate"
                type="number"
                min="0"
                step="0.01"
                :suffix="currencyName"
                :aria-label="t('defaultHourlyRate')"
                class="config-rate__amount"
            />
            <span class="config-rate__per">{{ t('ConfigView.per') }}</span>
            <v-select
                :model-value="hourlyRateUnit"
                :items="serviceUnits"
                :aria-label="t('hourlyRateUnit')"
                class="config-rate__unit"
                @update:model-value="saveUnit"
            />
        </div>
        <template #details>
            <v-btn
                color="primary"
                variant="tonal"
                size="small"
                prepend-icon="mdi-cash-sync"
                :loading="applying"
                :disabled="!(Number(defaults.customer_hourly_rate) > 0) || !hourlyRateUnit"
                @click="applyToServices"
            >
                {{ t('applyHourlyRateToServices', { unit: hourlyRateUnit }) }}
            </v-btn>
        </template>
    </setting-row>
</template>

<script setup>
import { ref } from 'vue'
import { useI18n } from 'vue-i18n'
import axios from 'axios'
import SettingRow from '@/core/components/layout/setting-row.vue'
import { oserpStore } from '@/core/stores/oserp.store.js'
import { useHourlyRate } from '@/core/composables/useHourlyRate.js'
import * as toasts from '@/core/utils/toasts.js'
import * as alerts from '@/core/utils/alerts.js'

const props = defineProps({
    defaults: { type: Object, required: true },
    crmDefaults: { type: Object, required: true },
})

const { t, locale } = useI18n()
const store = oserpStore()
const { serviceUnits, hourlyRateUnit, currencyName } = useHourlyRate()
const applying = ref(false)

/** Betrag in der Sprache des Benutzers, z. B. 75,00 */
const formatRate = rate => Number(rate).toLocaleString(locale.value, { minimumFractionDigits: 2, maximumFractionDigits: 2 })

/** Die Anzeige liest die Einheit aus dem Store, gespeichert wird sie mit der Firmenkonfiguration */
function saveUnit(unit) {
    if (!unit) return
    const config = store.session.company_config
    config.defaults_oserp = { ...config.defaults_oserp, hourly_rate_unit: unit }
    props.crmDefaults.hourly_rate_unit = unit
}

async function applyToServices() {
    const rate = Number(props.defaults.customer_hourly_rate)
    const unit = hourlyRateUnit.value
    if (!(rate > 0) || !unit) return

    const answer = await alerts.question(
        t('applyHourlyRateConfirm', { rate: formatRate(rate), currency: currencyName.value, unit }),
        t('applyHourlyRateToServices', { unit }),
        t('applyHourlyRateYes'),
        t('cancel')
    )
    if (!answer.isConfirmed) return

    applying.value = true
    try {
        const { data } = await axios.post('/api/oserp_config/', { action: 'applyHourlyRateToServices', rate, unit })
        if (!data.success) throw new Error(data.text || 'applyHourlyRateToServices failed')
        if (store.session.company_config?.defaults) {
            store.session.company_config.defaults.customer_hourly_rate = data.payload.rate
        }
        toasts.success(t('applyHourlyRateDone', { count: data.payload.updated, rate: formatRate(rate), currency: currencyName.value }))
    } catch (e) {
        console.error('Stundensatz anwenden fehlgeschlagen:', e)
        toasts.error(t('applyHourlyRateFailed'))
    } finally {
        applying.value = false
    }
}
</script>

<style scoped>
.config-rate {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
}

.config-rate__amount,
.config-rate__unit {
    flex: 1 1 0;
    min-width: 0;
}

.config-rate__per {
    color: var(--oserp-text-muted);
}
</style>
