<!-- src/features/immo/views/immo.layout.vue -->
<!--
    Rahmen der Hausverwaltung. Eine einzige Kopfzeile mit vier Wegen (Häuser, Heute, Geld, Post) und „Mehr“ für alles Seltene;
    rechts Suche und Gewinn. Es gibt keine Eigentümerwahl: alle Häuser gehören zur Firma. Unter „Heute“, „Geld“ und „Post“
    erscheint eine schmale zweite Zeile mit deren wenigen Unterpunkten. Lädt die Boot-Daten einmal.
-->
<template>
    <NavbarView />
    <div class="immo-layout immo-lbl">
        <header class="immo-layout__head">
            <nav class="immo-layout__main" :aria-label="t('immo.shell.nav')">
                <button
                    v-for="g in main"
                    :key="g.key"
                    type="button"
                    class="immo-layout__way"
                    :class="{ 'immo-layout__way--on': g.key === active_group }"
                    :data-immo-group="g.key"
                    @click="go(g.items[0].name)"
                >
                    <v-icon :icon="g.icon" size="22" />
                    <span>{{ t(`immo.shell.${g.key}`) }}</span>
                    <v-badge v-if="g.badge" inline color="warning" :content="g.badge" />
                </button>
                <v-menu v-model="more_open" location="bottom start" max-height="80vh">
                    <template #activator="{ props: p }">
                        <button v-bind="p" type="button" class="immo-layout__way" :class="{ 'immo-layout__way--on': active_group === 'more' }" data-immo-group="more">
                            <v-icon icon="mdi-dots-horizontal-circle-outline" size="22" />
                            <span>{{ active_group === 'more' && more_title ? more_title : t('immo.shell.more') }}</span>
                        </button>
                    </template>
                    <v-list density="comfortable" class="immo-layout__more">
                        <template v-for="sec in more" :key="sec.key">
                            <v-list-subheader>{{ t(`immo.shell.more_${sec.key}`) }}</v-list-subheader>
                            <v-list-item v-for="n in sec.items" :key="n.name" :prepend-icon="n.icon" :title="t(n.title)" :active="n.name === active_item" :data-immo-nav="n.name" @click="go(n.name)" />
                        </template>
                    </v-list>
                </v-menu>
            </nav>
            <div class="immo-layout__tools">
                <immo-search class="immo-layout__search" />
                <immo-profit-badge compact />
            </div>
        </header>
        <nav v-if="sub_items.length > 1" class="immo-layout__sub" :aria-label="t(`immo.shell.${active_group}`)">
            <router-link v-for="n in sub_items" :key="n.name" :to="{ name: n.name }" class="immo-layout__subway" :class="{ 'immo-layout__subway--on': n.name === active_item }" :data-immo-nav="n.name">{{ t(n.title) }}</router-link>
        </nav>

        <v-progress-linear v-if="store.booting" indeterminate />
        <v-alert v-if="store.boot_error" type="error" variant="tonal" class="ma-4">
            {{ store.errorText(store.boot_error) }}
            <template #append><v-btn size="small" variant="text" @click="boot(true)">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <main v-else-if="store.boot" class="immo-layout__body">
            <router-view />
        </main>
    </div>
</template>

<script setup>
import { computed, onMounted, ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../stores/immo.store.js'
import NavbarView from '@/core/components/navbar/navbar.view.vue'
import '../components/immo-labels.css'
import ImmoSearch from '../components/immo-search.vue'
import ImmoProfitBadge from '../components/immo-profit-badge.vue'

const { t } = useI18n()
const route = useRoute()
const router = useRouter()
const store = immoStore()
const more_open = ref(false)

// Vier Wege für den Alltag. Alles, was am Haus hängt (Wohnungen, Bewohner, Zähler, Mülltonnen, Abrechnung), erreicht man über das Haus.
const WAYS = [
    { key: 'houses', icon: 'mdi-home-city-outline', items: [
        { name: 'immo', title: 'immo.shell.houses' },
    ] },
    { key: 'today', icon: 'mdi-checkbox-marked-circle-outline', items: [
        { name: 'immo-today', title: 'immo.shell.today_all' },
        { name: 'immo-clarifications', title: 'immo.nav.clarifications' },
        { name: 'immo-reminders', title: 'immo.nav.reminders' },
    ] },
    { key: 'money', icon: 'mdi-cash-multiple', items: [
        { name: 'immo-money-bank', title: 'immo.money.tab.bank' },
        { name: 'immo-money-accounts', title: 'immo.money.tab.accounts' },
        { name: 'immo-money-dunning', title: 'immo.money.tab.dunning' },
        { name: 'immo-money', title: 'immo.money.tab.profit' },
    ] },
    { key: 'post', icon: 'mdi-email-outline', items: [
        { name: 'immo-documents', title: 'immo.nav.documents' },
        { name: 'immo-letters', title: 'immo.nav.letters' },
    ] },
]
// Seltenes steht gesammelt unter „Mehr“
const MORE = [
    { key: 'lists', items: [
        { name: 'immo-contracts', title: 'immo.shell.all_contracts', icon: 'mdi-file-sign' },
        { name: 'immo-parties', title: 'immo.nav.parties', icon: 'mdi-account-multiple-outline' },
        { name: 'immo-billing', title: 'immo.shell.all_billing', icon: 'mdi-calculator-variant-outline' },
        { name: 'immo-meters', title: 'immo.shell.all_meters', icon: 'mdi-counter' },
        { name: 'immo-rent-increases', title: 'immo.contracts.sub.increases', icon: 'mdi-trending-up' },
        { name: 'immo-deposits', title: 'immo.contracts.sub.deposits', icon: 'mdi-safe-square-outline' },
    ] },
    { key: 'money', items: [
        { name: 'immo-money-charges', title: 'immo.money.tab.charges', icon: 'mdi-calendar-month-outline' },
        { name: 'immo-money-outlook', title: 'immo.money.tab.outlook', icon: 'mdi-chart-timeline-variant' },
        { name: 'immo-money-close', title: 'immo.money.tab.close', icon: 'mdi-lock-clock' },
        { name: 'immo-finance', title: 'immo.nav.finance', icon: 'mdi-bank-outline' },
        { name: 'immo-acquisition', title: 'immo.nav.acquisition', icon: 'mdi-home-search-outline' },
    ] },
    { key: 'office', items: [
        { name: 'immo-operations', title: 'immo.nav.operations', icon: 'mdi-wrench-clock-outline' },
        { name: 'immo-processes', title: 'immo.nav.processes', icon: 'mdi-sitemap-outline' },
        { name: 'immo-compliance', title: 'immo.nav.compliance', icon: 'mdi-scale-balance' },
        { name: 'immo-entities-overview', title: 'immo.nav.all_data', icon: 'mdi-database-search-outline' },
        { name: 'immo-settings', title: 'immo.nav.settings', icon: 'mdi-cog-outline' },
    ] },
]
const known = new Set(router.getRoutes().map(r => r.name))
const badge = (key) => {
    const c = store.counters || {}
    return key === 'today' ? (c.process_steps_today || 0) + (c.open_clarifications || 0) + (c.deadlines_overdue || 0) : 0
}
const main = computed(() => WAYS.map(g => ({ ...g, items: g.items.filter(n => known.has(n.name)), badge: badge(g.key) })).filter(g => g.items.length))
const more = computed(() => MORE.map(s => ({ ...s, items: s.items.filter(n => known.has(n.name)) })).filter(s => s.items.length))
const all_items = computed(() => [...main.value.flatMap(g => g.items), ...more.value.flatMap(s => s.items)])

// aktiver Eintrag: die Route selbst, sonst der Eintrag aus meta.immo_nav (Akten halten ihren Weg aktiv; Ketten werden verfolgt)
const active_item = computed(() => {
    let name = route.name
    for (let i = 0; i < 4 && name && !all_items.value.some(n => n.name === name); i++) {
        name = (name === route.name ? route.meta?.immo_nav : router.getRoutes().find(r => r.name === name)?.meta?.immo_nav) || null
    }
    return name || 'immo'
})
const active_group = computed(() => main.value.find(g => g.items.some(n => n.name === active_item.value))?.key || 'more')
const sub_items = computed(() => main.value.find(g => g.key === active_group.value)?.items || [])
const more_title = computed(() => { const n = more.value.flatMap(s => s.items).find(x => x.name === active_item.value); return n ? t(n.title) : '' })
function go(name) { if (name !== route.name) router.push({ name }) }

async function boot(force) {
    try { await store.loadBoot(force) } catch { /* Fehler steht im Store */ }
}
onMounted(() => boot(false))
</script>

<style scoped>
.immo-layout__head { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-sm) var(--oserp-gap-lg); padding: var(--oserp-gap-sm) var(--oserp-page-pad); background: var(--oserp-surface); border-bottom: 1px solid var(--oserp-border-soft); }
.immo-layout__main { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs); flex: 1 1 auto; min-width: 0; }
.immo-layout__way { display: inline-flex; align-items: center; gap: var(--oserp-gap-sm); min-height: 44px; padding: 0 var(--oserp-gap-lg); border: 0; border-radius: 22px; background: transparent; color: inherit; font: inherit; font-weight: 600; font-size: 1rem; cursor: pointer; transition: background 0.15s; }
.immo-layout__way:hover, .immo-layout__way:focus-visible { background: var(--oserp-primary-faint); outline: none; }
.immo-layout__way--on { background: var(--oserp-primary); color: var(--oserp-on-primary, #fff); }
.immo-layout__way--on:hover, .immo-layout__way--on:focus-visible { background: var(--oserp-primary-strong); }
.immo-layout__tools { display: flex; align-items: center; gap: var(--oserp-gap); flex: 0 1 auto; min-width: 0; }
.immo-layout__tools :deep(.immo-search) { width: 260px; max-width: 100%; }
.immo-layout__more { min-width: 280px; }
.immo-layout__sub { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs) var(--oserp-gap); padding: var(--oserp-gap-sm) var(--oserp-page-pad) 0; }
.immo-layout__subway { padding: var(--oserp-gap-xs) var(--oserp-gap); border-bottom: 3px solid transparent; font-weight: 600; color: inherit !important; text-decoration: none !important; }
.immo-layout__subway:hover { border-bottom-color: var(--oserp-border); }
.immo-layout__subway--on { border-bottom-color: var(--oserp-primary); color: var(--oserp-primary) !important; }
.immo-layout__body { padding: var(--oserp-page-pad); }
@media (max-width: 720px) {
    .immo-layout__way { padding: 0 var(--oserp-gap); font-size: 0.9375rem; }
    .immo-layout__tools { flex: 1 1 100%; }
    .immo-layout__tools :deep(.immo-search) { flex: 1 1 auto; width: auto; }
}
</style>

<style>
/* Einfache Textlinks (Vertrag, Haus, Konto …) wie in der übrigen Oberfläche: Akzentfarbe statt Browser-Blau, Unterstreichung erst beim Darüberfahren */
.immo-layout :where(a:not(.v-btn, .v-tab, .v-list-item, .v-chip, .v-breadcrumbs-item)) { color: var(--oserp-primary); text-decoration: none; }
.immo-layout :where(a:not(.v-btn, .v-tab, .v-list-item, .v-chip, .v-breadcrumbs-item)):hover { text-decoration: underline; }
</style>
