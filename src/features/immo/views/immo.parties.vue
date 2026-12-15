<!-- src/features/immo/views/immo.parties.vue -->
<!-- Personen (Mieter, Verpächter, Versorger …): Liste; „Neue Person“ fragt nur Vorname, Nachname, Telefon, E-Mail. -->
<template>
    <div>
        <page-header :title="t('immo.parties.title')" :subtitle="t('immo.parties.subtitle')">
            <template #actions>
                <v-btn v-if="can_write" color="primary" variant="flat" prepend-icon="mdi-account-plus-outline" @click="open = true">{{ t('immo.parties.new') }}</v-btn>
            </template>
        </page-header>
        <section-card plain><immo-entity-list :key="ver" entity="parties_immo" embedded no_create class="pa-3" /></section-card>
        <person-dialog v-model="open" @saved="created" />
    </div>
</template>

<script setup>
import { computed, ref } from 'vue'
import { useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../stores/immo.store.js'
import ImmoEntityList from '../components/immo-entity-list.vue'
import PersonDialog from '../components/place/person-dialog.vue'

const { t } = useI18n()
const router = useRouter()
const store = immoStore()
const open = ref(false)
const ver = ref(0)
const can_write = computed(() => store.can('masterdata.write'))
function created(res) {
    ver.value++
    if (res?.party_id) router.push({ name: 'immo-party', params: { id: String(res.party_id) } })
}
</script>
