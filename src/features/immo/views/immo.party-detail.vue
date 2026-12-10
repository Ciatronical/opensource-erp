<!-- src/features/immo/views/immo.party-detail.vue -->
<!-- Person mit Namenshistorie, Anschriften, Kontakten, Rollen und Verknüpfung zu Kunde/Lieferant. -->
<template>
    <immo-entity-detail
        :key="route.params.id"
        entity="parties_immo"
        :id="String(route.params.id)"
        :featured="featured"
        :back_to="{ name: 'immo-parties' }"
        @deleted="router.push({ name: 'immo-parties' })"
    >
        <template #summary="{ record }">
            <immo-xlinks kind="party" :entity_id="route.params.id" />
            <div class="immo-party__links">
                <v-chip v-if="record.values.customer_id" size="small" variant="tonal" prepend-icon="mdi-account-outline" :to="{ name: 'customer-edit', params: { id: record.values.customer_id } }">{{ t('immo.parties.customer', { id: record.values.customer_id }) }}</v-chip>
                <v-chip v-if="record.values.vendor_id" size="small" variant="tonal" prepend-icon="mdi-truck-outline" :to="{ name: 'vendor-edit', params: { id: record.values.vendor_id } }">{{ t('immo.parties.vendor', { id: record.values.vendor_id }) }}</v-chip>
                <v-chip v-if="record.values.anonymized_on" size="small" color="warning" variant="tonal">{{ t('immo.parties.anonymized') }}</v-chip>
                <span v-if="!record.values.customer_id && !record.values.vendor_id" class="immo-party__hint">{{ t('immo.parties.no_link') }}</span>
            </div>
        </template>
    </immo-entity-detail>
</template>

<script setup>
import { computed } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import ImmoEntityDetail from '../components/immo-entity-detail.vue'
import ImmoXlinks from '../components/nav/immo-xlinks.vue'

const route = useRoute()
const router = useRouter()
const { t } = useI18n()
const featured = computed(() => [
    { entity: 'party_names_immo', column: 'party_id', title: t('immo.parties.names') },
    { entity: 'party_addresses_immo', column: 'party_id', title: t('immo.parties.addresses') },
    { entity: 'party_contacts_immo', column: 'party_id', title: t('immo.parties.contacts') },
    { entity: 'party_roles_immo', column: 'party_id', title: t('immo.parties.roles') },
])
</script>

<style scoped>
.immo-party__links { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-xs); margin-bottom: var(--oserp-gap); }
.immo-party__hint { color: var(--oserp-text-muted); font-size: 0.875rem; }
</style>
