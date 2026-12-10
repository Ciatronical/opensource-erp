<!-- src/features/immo/components/finance/ops-rental.vue -->
<!-- Neuvermietung: Inserate, Bewerber, Besichtigungen; DSGVO-Löschung abgelaufener Bewerberdaten -->
<template>
    <div class="u4-stack">
        <immo-entity-list entity="listings_immo" embedded :title="t('immo.finance.rental.listings')" />
        <immo-entity-list entity="applicants_immo" embedded :title="t('immo.finance.rental.applicants')" />
        <immo-entity-list entity="viewings_immo" embedded :title="t('immo.finance.rental.viewings')" />
        <section-card :title="t('immo.finance.rental.gdpr')" icon="mdi-shield-account-outline">
            <p class="u4-note">{{ t('immo.finance.rental.gdpr_text') }}</p>
            <div class="u4-row">
                <v-btn class="u4-labelled" size="small" variant="tonal" prepend-icon="mdi-delete-sweep-outline" :disabled="!store.can('privacy.process')" @click="purge">{{ t('immo.finance.rental.purge') }}</v-btn>
                <span v-if="purged !== null" class="u4-small">{{ t('immo.finance.rental.purged', { n: purged }) }}</span>
            </div>
        </section-card>
    </div>
</template>

<script setup>
import { ref } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import ImmoEntityList from '../immo-entity-list.vue'
import './finance.css'

const { t } = useI18n()
const store = immoStore()
const purged = ref(null)
async function purge() {
    try { purged.value = (await store.immoCall('immoApplicantsPurge', {})).purged ?? 0 } catch (e) { store.showError(e) }
}
</script>
