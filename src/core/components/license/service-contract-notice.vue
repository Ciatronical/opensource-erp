<!-- src/core/components/license/service-contract-notice.vue -->
<!--
    Balken „Für diese Funktion ist ein Servicevertrag nötig" — steht oben in
    einer Funktion, die zum Servicevertrag gehört (Werkstattplaner,
    Kundenportal), solange kein gültiger Lizenzschlüssel eingetragen und der
    Testzeitraum vorbei ist. Die Funktion läuft weiter. Im Testzeitraum, mit
    gültigem Schlüssel und in der Schonfrist nach Vertragsende zeigt der
    Baustein nichts.

    Stand: serviceLicense.store.js (geprüft auf dem Server).
-->
<template>
    <v-alert
        v-if="license.featureState(feature) === 'unlicensed'"
        type="warning"
        variant="tonal"
        density="compact"
        icon="mdi-handshake-outline"
        class="scn"
    >
        <div class="scn__row">
            <span class="scn__text">{{ t('ServiceLicense.requiredOne') }}</span>
            <v-btn
                v-if="license.shopUrl"
                :href="license.shopUrl"
                target="_blank"
                rel="noopener"
                size="small"
                variant="flat"
                color="warning"
                append-icon="mdi-open-in-new"
            >
                {{ t('ServiceLicense.buy') }}
            </v-btn>
            <router-link :to="{ name: 'client-defaults', query: { tab: 'features' } }" class="scn__link">
                {{ t('ServiceLicense.enterKey') }}
            </router-link>
        </div>
    </v-alert>
</template>

<script setup>
import { onMounted } from 'vue'
import { useI18n } from 'vue-i18n'
import { serviceLicenseStore } from '@/core/stores/serviceLicense.store.js'

defineProps({
    feature: { type: String, required: true },   // 'werkstattplaner' | 'portal'
})

const { t } = useI18n()
const license = serviceLicenseStore()

// Der Hinweis ist Beiwerk: lässt sich der Stand nicht laden, bleibt die Funktion ohne Balken benutzbar
onMounted(() => { license.load().catch(() => {}) })
</script>

<style scoped>
.scn { margin-bottom: var(--oserp-gap); }
.scn__row {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-sm) var(--oserp-gap);
}
.scn__text { flex: 1 1 auto; font-weight: 600; }
.scn__link { white-space: nowrap; }
</style>
