<!-- src/core/views/config/tabs/overview.tab.vue -->
<!-- Startseite der Firmenkonfiguration: je Gruppe eine Karte mit allen Seiten -->
<template>
    <div class="config-overview">
        <section-card v-for="group in groups" :key="group.key" :title="group.title" :icon="group.icon" plain>
            <button
                v-for="page in group.pages"
                :key="page.value"
                type="button"
                class="config-overview__page"
                @click="emit('select', page.value)"
            >
                <span class="config-overview__text">
                    <span class="config-overview__title">{{ page.title }}</span>
                    <span class="config-overview__desc">{{ page.desc }}</span>
                </span>
                <v-icon size="small" class="config-overview__arrow">mdi-chevron-right</v-icon>
            </button>
        </section-card>
    </div>
</template>

<script setup>
import SectionCard from '@/core/components/layout/section-card.vue'

defineProps({
    /** Gruppen mit übersetzten Seiten: { key, title, icon, pages: [{ value, title, desc }] } */
    groups: { type: Array, required: true },
})

const emit = defineEmits(['select'])
</script>

<style scoped>
/* Spalten statt Raster: die Gruppen sind verschieden lang und sollen keine Lücken lassen */
.config-overview {
    columns: 2 380px;
    column-gap: var(--oserp-gap-lg);
}

.config-overview > * {
    margin-bottom: var(--oserp-gap-lg);
    break-inside: avoid;
}

.config-overview__page {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap);
    width: 100%;
    padding: var(--oserp-gap) var(--oserp-gap-lg);
    font: inherit;
    text-align: start;
    color: inherit;
    background: none;
    border: 0;
    cursor: pointer;
}

.config-overview__page + .config-overview__page {
    border-top: 1px solid var(--oserp-border-soft);
}

.config-overview__page:hover,
.config-overview__page:focus-visible {
    background: var(--oserp-primary-faint);
}

.config-overview__text {
    display: flex;
    flex: 1 1 auto;
    flex-direction: column;
    min-width: 0;
}

.config-overview__title {
    font-weight: 500;
}

.config-overview__desc {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.config-overview__arrow {
    color: var(--oserp-text-muted);
}
</style>
