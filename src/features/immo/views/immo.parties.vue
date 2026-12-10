<!-- src/features/immo/views/immo.parties.vue -->
<!-- Personen (Mieter, Verpächter, Versorger …): Liste mit Rollen- und Namensverweisen. -->
<template>
    <div>
        <page-header :title="t('immo.parties.title')" :subtitle="t('immo.parties.subtitle')" />
        <section-card plain><immo-entity-list entity="parties_immo" embedded class="pa-3" /></section-card>
    </div>
</template>

<script setup>
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import ImmoEntityList from '../components/immo-entity-list.vue'

const { t } = useI18n()
</script>
