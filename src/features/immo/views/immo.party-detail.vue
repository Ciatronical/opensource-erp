<!-- src/features/immo/views/immo.party-detail.vue -->
<!-- Person: oben das, was man wissen will (wo sie wohnt, Kontakt, Name ändern), darunter Anschriften, Kontakte, Rollen. -->
<template>
    <immo-entity-detail
        :key="route.params.id + ':' + ver"
        entity="parties_immo"
        :id="String(route.params.id)"
        :featured="featured"
        :back_to="{ name: 'immo-parties' }"
        @deleted="router.push({ name: 'immo-parties' })"
    >
        <template #summary="{ record }">
            <div class="immo-party__card">
                <div class="immo-party__homes">
                    <template v-if="current.length">
                        <span class="immo-party__lbl">{{ t('immo.place.person.lives_in') }}</span>
                        <v-btn v-for="h in current" :key="h.contract_id + ':' + h.unit_id" color="primary" variant="tonal" prepend-icon="mdi-home-outline" :to="{ name: 'immo-unit', params: { id: String(h.unit_id) } }">{{ h.short }}</v-btn>
                    </template>
                    <span v-else-if="person" class="immo-party__hint">{{ t('immo.place.person.no_home') }}</span>
                    <template v-if="former.length">
                        <span class="immo-party__lbl">{{ t('immo.place.person.lived_in') }}</span>
                        <span v-for="h in former" :key="'f' + h.contract_id + ':' + h.unit_id">{{ h.short }} ({{ t('immo.place.until', { date: formatDate(h.until) }) }})</span>
                    </template>
                </div>
                <div class="immo-party__contact">
                    <a v-if="person?.phone" :href="'tel:' + String(person.phone).replace(/[^+\d]/g, '')"><v-icon icon="mdi-phone-outline" size="20" /> {{ person.phone }}</a>
                    <a v-if="person?.email" :href="'mailto:' + person.email"><v-icon icon="mdi-email-outline" size="20" /> {{ person.email }}</a>
                    <v-btn v-if="can_write" color="primary" variant="flat" prepend-icon="mdi-account-edit-outline" @click="open = true">{{ t('immo.place.person.edit') }}</v-btn>
                </div>
            </div>
            <immo-xlinks kind="party" :entity_id="route.params.id" />
            <div class="immo-party__links">
                <v-chip v-if="record.values.customer_id" size="small" variant="tonal" prepend-icon="mdi-account-outline" :to="{ name: 'customer-edit', params: { id: record.values.customer_id } }">{{ t('immo.parties.customer', { id: record.values.customer_id }) }}</v-chip>
                <v-chip v-if="record.values.vendor_id" size="small" variant="tonal" prepend-icon="mdi-truck-outline" :to="{ name: 'vendor-edit', params: { id: record.values.vendor_id } }">{{ t('immo.parties.vendor', { id: record.values.vendor_id }) }}</v-chip>
                <v-chip v-if="record.values.anonymized_on" size="small" color="warning" variant="tonal">{{ t('immo.parties.anonymized') }}</v-chip>
            </div>
        </template>
    </immo-entity-detail>
    <person-dialog v-model="open" :party_id="Number(route.params.id)" @saved="reload" />
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../stores/immo.store.js'
import { formatDate } from '../composables/useImmoFormat.js'
import ImmoEntityDetail from '../components/immo-entity-detail.vue'
import ImmoXlinks from '../components/nav/immo-xlinks.vue'
import PersonDialog from '../components/place/person-dialog.vue'

const route = useRoute()
const router = useRouter()
const { t } = useI18n()
const store = immoStore()
const open = ref(false)
const ver = ref(0)
const person = ref(null)
const can_write = computed(() => store.can('masterdata.write'))
const today = new Date().toISOString().slice(0, 10)
const current = computed(() => (person.value?.homes || []).filter(h => !h.until || h.until >= today))
const former = computed(() => (person.value?.homes || []).filter(h => h.until && h.until < today).slice(0, 4))
const featured = computed(() => [
    { entity: 'party_addresses_immo', column: 'party_id', title: t('immo.parties.addresses') },
    { entity: 'party_contacts_immo', column: 'party_id', title: t('immo.parties.contacts') },
    { entity: 'party_names_immo', column: 'party_id', title: t('immo.parties.names') },
    { entity: 'party_roles_immo', column: 'party_id', title: t('immo.parties.roles') },
])
async function loadPerson() {
    person.value = null
    try { person.value = (await store.immoCall('immo_api_visual_person', { party_id: Number(route.params.id) })).person } catch { /* Kopfkarte bleibt leer */ }
}
function reload() { ver.value++; loadPerson() }
watch(() => route.params.id, loadPerson, { immediate: true })
</script>

<style scoped>
.immo-party__card { display: flex; flex-wrap: wrap; justify-content: space-between; gap: var(--oserp-gap-lg); margin-bottom: var(--oserp-gap-lg); padding: var(--oserp-gap-lg); border-radius: 14px; background: var(--oserp-primary-soft); }
.immo-party__homes, .immo-party__contact { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-sm) var(--oserp-gap); }
.immo-party__lbl { font-weight: 700; color: var(--oserp-primary-strong); }
.immo-party__contact a { display: inline-flex; align-items: center; gap: 4px; min-height: 40px; font-weight: 600; }
.immo-party__card :deep(.v-btn) { min-height: 40px; text-transform: none; }
.immo-party__links { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-xs); margin-bottom: var(--oserp-gap); }
.immo-party__hint { font-size: 0.9375rem; }
</style>
