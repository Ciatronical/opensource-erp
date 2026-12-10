<!-- src/features/immo/views/money/immo.money-account.vue -->
<!-- Mietkonto eines Vertrags (Route immo-money-account, :id = Vertrag). Der Inhalt steckt in money-account-statement. -->
<template>
    <div class="immo-lbl">
        <page-header :title="t('immo.money.account.title')" :subtitle="subtitle" :back-to="{ name: 'immo-money-accounts' }" :back-label="t('immo.money.account.back')">
            <template #actions>
                <v-btn size="small" variant="text" prepend-icon="mdi-file-sign" :to="{ name: 'immo-record', params: { entity: 'contracts_immo', id: String(contract_id) } }">{{ t('immo.money.account.open_contract') }}</v-btn>
            </template>
        </page-header>
        <money-tabs />
        <v-alert v-if="!store.can('payment.read')" type="warning" variant="tonal">{{ t('immo.money.no_right') }}</v-alert>
        <money-account-statement v-else :contract_id="contract_id" @loaded="d => (subtitle = [d.contract?.no, d.contract?.unit].filter(Boolean).join(' · '))" />
    </div>
</template>

<script setup>
import '../../components/immo-labels.css'
import { computed, ref } from 'vue'
import { useRoute } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import MoneyTabs from '../../components/money/money-tabs.vue'
import MoneyAccountStatement from '../../components/money/money-account-statement.vue'
import { immoStore } from '../../stores/immo.store.js'

const { t } = useI18n()
const route = useRoute()
const store = immoStore()
const contract_id = computed(() => Number(route.params.id))
const subtitle = ref('')
</script>
