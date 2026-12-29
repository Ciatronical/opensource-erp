<!-- Leerzustand eines Banking-Reiters: Symbol, Erklärung und der nächste Schritt als Knopf -->
<template>
    <div class="bank-empty">
        <div class="bank-empty__icon">
            <v-icon size="40">{{ icon }}</v-icon>
        </div>
        <div class="bank-empty__title">{{ title }}</div>
        <div v-if="text" class="bank-empty__text">{{ text }}</div>
        <div v-if="$slots.default" class="mt-5"><slot /></div>
    </div>
</template>

<script setup>
defineProps({
    icon:  { type: String, default: 'mdi-tray' },
    title: { type: String, default: '' },
    text:  { type: String, default: '' },
})
</script>

<style scoped>
.bank-empty {
    display: flex;
    flex-direction: column;
    align-items: center;
    text-align: center;
    padding: 48px 16px;
}
.bank-empty__icon {
    width: 84px;
    height: 84px;
    border-radius: 50%;
    display: flex;
    align-items: center;
    justify-content: center;
    background: rgba(var(--v-theme-primary), 0.1);
    color: rgb(var(--v-theme-primary));
    margin-bottom: 16px;
}
.bank-empty__title {
    font-size: 1.2rem;
    font-weight: 600;
    color: rgb(var(--v-theme-on-surface));
}
.bank-empty__text {
    max-width: 520px;
    margin-top: 6px;
    font-size: 1rem;
    color: rgb(var(--v-theme-on-surface));
}
</style>
