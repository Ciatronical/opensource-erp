<!-- src/core/views/config/components/config-link.vue -->
<!-- Verweis auf eine andere Ansicht, in der diese Einstellungen inzwischen stehen -->
<template>
    <div class="config-link">
        <span class="config-link__text">{{ t(text) }}</span>
        <v-btn variant="tonal" size="small" :prepend-icon="icon" :to="to">{{ t(button) }}</v-btn>
    </div>
</template>

<script setup>
import { useI18n } from 'vue-i18n'

defineProps({
    text: { type: String, required: true },
    button: { type: String, required: true },
    icon: { type: String, default: 'mdi-arrow-right' },
    to: { type: Object, required: true },
})

const { t } = useI18n()
</script>

<style scoped>
.config-link {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: var(--oserp-gap);
}

.config-link__text {
    flex: 1 1 280px;
    font-size: 0.875rem;
    color: var(--oserp-text-muted);
}
</style>
