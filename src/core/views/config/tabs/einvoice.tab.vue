<!-- src/core/views/config/tabs/einvoice.tab.vue -->
<!-- E-Rechnung: Verfahren wählen, Voraussetzungen auf einen Blick -->
<template>
    <section-card :title="t('einvoice.headline')" icon="mdi-file-document-check-outline" plain>
        <setting-row name="create_zugferd_invoices" :label="t('einvoice.mode_label')" :help="t('einvoice.intro')">
            <template #badge>
                <v-chip v-if="isTest" color="warning" size="x-small" variant="tonal" prepend-icon="mdi-flask-outline">
                    {{ t('einvoice.test_badge') }}
                </v-chip>
            </template>
            <v-select
                :model-value="mode"
                :items="MODES.map(m => ({ value: m.value, title: t(`einvoice.option_${m.key}`) }))"
                :aria-label="t('einvoice.mode_label')"
                @update:model-value="value => { defaults.create_zugferd_invoices = value }"
            />
            <template #details>
                <div class="einvoice__mode">
                    <v-icon :color="selected.color">{{ selected.icon }}</v-icon>
                    <p>{{ t(`einvoice.help_${selected.key}`) }}</p>
                </div>
                <v-alert v-if="[3, 4].includes(mode)" type="info" variant="tonal" density="compact" icon="mdi-identifier" class="einvoice__hint">
                    {{ t('einvoice.leitweg_hint') }}
                </v-alert>
            </template>
        </setting-row>
    </section-card>

    <section-card :title="t('einvoice.requirements_title')" icon="mdi-clipboard-check-outline" plain>
        <setting-row icon="mdi-bank-transfer" :label="t('einvoice.bank_title')" :help="t('einvoice.bank_hint')" compact>
            <v-btn variant="tonal" size="small" :to="{ query: { tab: 'add', panel: 'bank_accounts' } }">{{ t('ConfigView.open') }}</v-btn>
        </setting-row>
        <setting-row
            :icon="hasVatId ? 'mdi-check-circle-outline' : 'mdi-alert-circle-outline'"
            :label="t('einvoice.vatid_title')"
            :help="hasVatId ? t('einvoice.vatid_ok') : t('einvoice.vatid_missing')"
            compact
        >
            <v-btn variant="tonal" size="small" :to="{ query: { tab: 'company', focus: 'co_ustid' } }">{{ t('ConfigView.open') }}</v-btn>
        </setting-row>
    </section-card>
</template>

<script setup>
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import SettingRow from '@/core/components/layout/setting-row.vue'

const { t } = useI18n()

const props = defineProps({
    defaults: { type: Object, required: true },
})

// Werte der Spalte defaults.create_zugferd_invoices
const MODES = [
    { value: 0, key: 'off', icon: 'mdi-cancel' },
    { value: 1, key: 'zugferd', icon: 'mdi-file-document-check', color: 'primary' },
    { value: 2, key: 'zugferd_test', icon: 'mdi-flask-outline', color: 'warning' },
    { value: 3, key: 'xrechnung', icon: 'mdi-file-xml-box', color: 'primary' },
    { value: 4, key: 'xrechnung_test', icon: 'mdi-flask-outline', color: 'warning' },
]

const mode = computed(() => Number(props.defaults.create_zugferd_invoices ?? 0))
const selected = computed(() => MODES.find(m => m.value === mode.value) || MODES[0])
const isTest = computed(() => [2, 4].includes(mode.value))
const hasVatId = computed(() => !!(props.defaults.co_ustid || '').trim())
</script>

<style scoped>
.einvoice__mode {
    display: flex;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap);
    font-size: 0.875rem;
    background: var(--oserp-surface-soft);
    border-radius: var(--oserp-radius-sm);
}

.einvoice__mode p {
    margin: 0;
    white-space: pre-line;
}

.einvoice__hint {
    margin-top: var(--oserp-gap);
}
</style>
