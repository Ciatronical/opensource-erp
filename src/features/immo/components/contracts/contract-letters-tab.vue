<!-- src/features/immo/components/contracts/contract-letters-tab.vue -->
<!-- Reiter „Schriftverkehr“: Schreiben zu diesem Vertrag (Bereich Schriftverkehr, spät gebunden). -->
<template>
    <section-card :title="t('immo.contracts.letters.title')" icon="mdi-email-outline">
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-else-if="missing" type="info" variant="tonal">{{ t('immo.contracts.letters.missing') }}</v-alert>
        <v-alert v-else-if="error" type="error" variant="tonal">{{ store.errorText(error) }}</v-alert>
        <template v-else>
            <p class="immo-lt__hint">{{ t('immo.contracts.letters.hint') }}</p>
            <div v-if="!rows.length" class="immo-lt__hint">{{ t('immo.contracts.letters.empty') }}</div>
            <ul v-else class="immo-lt__list">
                <li v-for="r in rows" :key="r.id" class="immo-lt__item">
                    <strong>{{ r.subject || r.title || r.letter_type_code || ('#' + r.id) }}</strong>
                    <span class="immo-lt__hint">{{ [catLabel('communication_statuses_immo', r.status_code, r.status_code), r.occurred_at ? formatDate(r.occurred_at.slice(0, 10)) : '', r.recipient_summary].filter(Boolean).join(' · ') }}</span>
                </li>
            </ul>
        </template>
    </section-card>
</template>

<script setup>
import { computed, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'

const props = defineProps({ contract_id: { type: Number, required: true } })
const { t } = useI18n()
const store = immoStore()
const data = ref(null)
const loading = ref(false)
const missing = ref(false)
const error = ref(null)
const rows = computed(() => data.value?.communications || [])
onMounted(async () => {
    loading.value = true
    try { data.value = await store.immoCall('immoCommunicationList', { entity_type: 'contract', entity_id: props.contract_id }) } catch (e) { if (e.isMissing) missing.value = true; else error.value = e } finally { loading.value = false }
})
</script>

<style scoped>
.immo-lt__hint { color: var(--oserp-text-muted); font-size: 0.875rem; }
.immo-lt__list { list-style: none; margin: var(--oserp-gap) 0 0; padding: 0; display: flex; flex-direction: column; gap: var(--oserp-gap-sm); }
.immo-lt__item { display: flex; flex-direction: column; padding: var(--oserp-gap-sm) var(--oserp-gap); border: 1px solid var(--oserp-border-soft); border-radius: var(--oserp-radius-sm); }
</style>
