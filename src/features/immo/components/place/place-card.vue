<!-- src/features/immo/components/place/place-card.vue -->
<!--
    Eine „Sache“ am Haus oder an der Wohnung (Bewohner, Zähler, Mülltonnen, Schlüssel …): Symbol, Titel, Anzahl und rechts eine Aktion.
    Bewusst ohne grauen Kasten: Titel in der Akzentfarbe, Inhalt frei auf weißer Fläche.
    Props: icon, title, count (optional)   Slots: default, action
-->
<template>
    <section class="pc">
        <header class="pc__head">
            <v-icon :icon="icon" size="24" class="pc__icon" />
            <h3 class="pc__title">{{ title }}</h3>
            <span v-if="count !== null && count !== undefined" class="pc__count">{{ count }}</span>
            <v-spacer />
            <slot name="action" />
        </header>
        <div class="pc__body"><slot /></div>
    </section>
</template>

<script setup>
defineProps({ icon: { type: String, required: true }, title: { type: String, required: true }, count: { type: [Number, String], default: null } })
</script>

<style scoped>
.pc { background: var(--oserp-surface); border: 1px solid var(--oserp-border-soft); border-radius: 14px; padding: var(--oserp-gap-lg); }
.pc + .pc { margin-top: var(--oserp-gap-lg); }
.pc__head { display: flex; align-items: center; gap: var(--oserp-gap-sm); min-height: 40px; margin-bottom: var(--oserp-gap-sm); }
.pc__icon { color: var(--oserp-primary); }
.pc__title { margin: 0; font-size: 1.125rem; font-weight: 700; color: var(--oserp-primary-strong); }
.pc__count { min-width: 26px; padding: 0 8px; border-radius: 13px; background: var(--oserp-primary-soft); color: var(--oserp-primary-strong); font-weight: 700; text-align: center; line-height: 26px; }
</style>
