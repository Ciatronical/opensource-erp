<!-- src/features/part-search/views/part-search-basket.view.vue -->
<!-- Seite „Bestellkorb“ der Online-Teilesuche -->
<template>
    <div class="ps-basket-view">
        <page-header :title="t('PartSearch.basket.title')" />
        <part-search-basket />
    </div>
</template>

<script setup>
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import PartSearchBasket from '../components/part-search-basket.vue'

const { t } = useI18n()
</script>

<style scoped>
.ps-basket-view {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-lg);
    padding: var(--oserp-page-pad);
}
</style>
