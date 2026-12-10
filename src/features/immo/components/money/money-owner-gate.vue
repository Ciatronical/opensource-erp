<!-- src/features/immo/components/money/money-owner-gate.vue -->
<!--
    Zeigt den Inhalt nur, wenn ein Eigentümer gewählt ist; sonst eine Auswahl ("Für wen wollen Sie arbeiten?").
    Hat der Benutzer genau einen Eigentümer, wird er sofort gewählt.
-->
<template>
    <slot v-if="owner_id" />
    <section-card v-else :title="t('immo.money.gate.title')" icon="mdi-account-circle-outline">
        <p class="immo-money-gate__text">{{ t('immo.money.gate.text') }}</p>
        <v-progress-linear v-if="owners_loading" indeterminate />
        <v-alert v-else-if="!owners.length" type="info" variant="tonal">{{ t('immo.money.gate.none') }}</v-alert>
        <div v-else class="immo-money-gate__list">
            <v-btn v-for="o in owners" :key="o.key" variant="tonal" prepend-icon="mdi-account-outline" @click="choose(o.key)">{{ o.label }}</v-btn>
        </div>
    </section-card>
</template>

<script setup>
import { onMounted, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { useMoneyOwner } from '../../composables/useMoney.js'

const { t } = useI18n()
const { owner_id, owners, owners_loading, loadOwners, choose } = useMoneyOwner()
onMounted(() => { if (!owner_id.value) loadOwners() })
watch(owners, (list) => { if (!owner_id.value && list.length === 1) choose(list[0].key) })
</script>

<style scoped>
.immo-money-gate__text { margin: 0 0 var(--oserp-gap); color: var(--oserp-text-muted); }
.immo-money-gate__list { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); }
</style>
