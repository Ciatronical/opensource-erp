<!-- src/features/immo/views/immo.layout.vue -->
<!--
    Rahmen des Moduls Immoabrechnung: Reiternavigation, Eigentümerwahl, globale Suche,
    Gewinn-Anzeige (klein) und der Inhalt der Unteransichten. Lädt die Boot-Daten einmal.
-->
<template>
    <NavbarView />
    <div class="immo-layout immo-lbl">
        <header class="immo-layout__head">
            <!-- Schreibtisch: Hauptpunkte als Reiter; darunter die Unterpunkte der aktiven Gruppe, rechts Eigentümer, Suche, Gewinn -->
            <nav v-if="!compact" class="immo-layout__main" :aria-label="t('immo.nav.group.overview')">
                <v-tabs :model-value="active_group" show-arrows density="comfortable" class="immo-layout__tabs" @update:model-value="goGroup">
                    <v-tab v-for="g in groups" :key="g.key" :value="g.key" :prepend-icon="g.icon" :data-immo-group="g.key">
                        {{ t(`immo.nav.group.${g.key}`) }}
                        <v-badge v-if="g.badge" inline color="warning" :content="g.badge" />
                    </v-tab>
                </v-tabs>
            </nav>
            <div v-if="!compact" class="immo-layout__sub">
                <nav v-if="sub_items.length > 1" class="immo-layout__subnav" :aria-label="t(`immo.nav.group.${active_group}`)">
                    <v-tabs :model-value="active_item" show-arrows density="compact" class="immo-layout__subtabs" @update:model-value="router.push({ name: $event })">
                        <v-tab v-for="n in sub_items" :key="n.name" :value="n.name" :prepend-icon="n.icon" :data-immo-nav="n.name">{{ t(n.title) }}</v-tab>
                    </v-tabs>
                </nav>
                <div class="immo-layout__tools">
                    <v-autocomplete
                        :model-value="store.owner_id"
                        :items="owners"
                        item-title="label"
                        item-value="key"
                        :label="t('immo.owner.label')"
                        clearable
                        density="compact"
                        class="immo-layout__owner"
                        :loading="owners_loading"
                        @focus="loadOwners"
                        @update:model-value="store.setOwner($event)"
                    />
                    <immo-search class="immo-layout__search" />
                    <immo-profit-badge compact />
                </div>
            </div>

            <!-- Handy / Tablet: ein Menü-Knopf mit Text, darin die aufklappbaren Gruppen -->
            <div v-if="compact" class="immo-layout__bar">
                <v-menu v-model="menu_open" :close-on-content-click="false" location="bottom start" max-height="75vh">
                    <template #activator="{ props: p }">
                        <v-btn v-bind="p" variant="tonal" prepend-icon="mdi-menu" class="immo-layout__menu-btn" data-immo-menu>
                            <span class="immo-layout__menu-text">{{ menu_label }}</span>
                        </v-btn>
                    </template>
                    <v-list v-model:opened="opened_groups" density="comfortable" class="immo-layout__menu-list" open-strategy="single">
                        <template v-for="g in groups" :key="g.key">
                            <v-list-item v-if="g.items.length === 1" :prepend-icon="g.icon" :title="t(`immo.nav.group.${g.key}`)" :active="g.key === active_group" @click="goItem(g.items[0])" />
                            <v-list-group v-else :value="g.key">
                                <template #activator="{ props: gp }">
                                    <v-list-item v-bind="gp" :prepend-icon="g.icon" :title="t(`immo.nav.group.${g.key}`)" :active="g.key === active_group" />
                                </template>
                                <v-list-item v-for="n in g.items" :key="n.name" :prepend-icon="n.icon" :title="t(n.title)" :active="n.name === active_item" @click="goItem(n)" />
                            </v-list-group>
                        </template>
                    </v-list>
                </v-menu>
                                <immo-profit-badge compact />
            </div>
            <div v-if="compact" class="immo-layout__bar-owner">
                <immo-search class="immo-layout__bar-search2" />
                <v-autocomplete
                    :model-value="store.owner_id"
                    :items="owners"
                    item-title="label"
                    item-value="key"
                    :label="t('immo.owner.label')"
                    clearable
                    density="compact"
                    :loading="owners_loading"
                    @focus="loadOwners"
                    @update:model-value="store.setOwner($event)"
                />
            </div>
        </header>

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
import { computed, onMounted, ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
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

// Gliederung: wenige Hauptpunkte (Gruppen), darunter die Unterpunkte. Jede Fachbereichs-Datei ../routes/<bereich>.routes.js
// liefert  export const nav = [{ name, title, icon, sort, group }]  mit group = Schlüssel einer Gruppe.
const group_defs = [
    { key: 'overview', icon: 'mdi-view-dashboard-outline' },
    { key: 'objects', icon: 'mdi-home-city-outline' },
    { key: 'tenants', icon: 'mdi-account-key-outline' },
    { key: 'money', icon: 'mdi-cash-multiple' },
    { key: 'billing', icon: 'mdi-calculator-variant-outline' },
    { key: 'documents', icon: 'mdi-file-document-multiple-outline' },
    { key: 'acquisition', icon: 'mdi-home-search-outline' },
    { key: 'tasks', icon: 'mdi-checkbox-marked-circle-outline' },
    { key: 'admin', icon: 'mdi-cog-outline' },
]
const base_nav = [
    { name: 'immo', title: 'immo.nav.dashboard', icon: 'mdi-view-dashboard-outline', sort: 10, group: 'overview' },
    { name: 'immo-objects', title: 'immo.nav.objects', icon: 'mdi-home-city-outline', sort: 21, group: 'objects' },
    { name: 'immo-parties', title: 'immo.nav.parties', icon: 'mdi-account-multiple-outline', sort: 32, group: 'tenants' },
    { name: 'immo-processes', title: 'immo.nav.processes', icon: 'mdi-sitemap-outline', sort: 81, group: 'tasks' },
    { name: 'immo-clarifications', title: 'immo.nav.clarifications', icon: 'mdi-help-circle-outline', sort: 82, group: 'tasks' },
    { name: 'immo-reminders', title: 'immo.nav.reminders', icon: 'mdi-bell-outline', sort: 83, group: 'tasks' },
    { name: 'immo-compliance', title: 'immo.nav.compliance', icon: 'mdi-scale-balance', sort: 84, group: 'tasks' },
    { name: 'immo-entities-overview', title: 'immo.nav.all_data', icon: 'mdi-database-search-outline', sort: 91, group: 'admin' },
    { name: 'immo-settings', title: 'immo.nav.settings', icon: 'mdi-cog-outline', sort: 92, group: 'admin' },
]
const area_modules = import.meta.glob('../routes/*.routes.js', { eager: true })
const area_nav = Object.keys(area_modules).sort().flatMap(file => area_modules[file].nav || [])
const nav = [...base_nav, ...area_nav].sort((a, b) => (a.sort ?? 999) - (b.sort ?? 999))

// Zähler an der Gruppe "Aufgaben": was heute ansteht, was zu klären ist
const badge = (key) => {
    const c = store.counters || {}
    if (key === 'tasks') return (c.process_steps_today || 0) + (c.open_clarifications || 0) + (c.deadlines_overdue || 0)
    return 0
}
const groups = computed(() => group_defs
    .map(g => ({ ...g, items: nav.filter(n => n.group === g.key), badge: badge(g.key) }))
    .filter(g => g.items.length))

// aktiver Eintrag: meta.immo_nav hält den Eintrag bei Unterrouten (Akten) aktiv
// eigener Eintrag hat Vorrang (Unterpunkt), sonst hält meta.immo_nav den Eintrag bei Akten aktiv
const active_item = computed(() => (nav.some(n => n.name === route.name) ? route.name : (route.meta?.immo_nav || route.name)))
const active_group = computed(() => groups.value.find(g => g.items.some(n => n.name === active_item.value))?.key || null)
const sub_items = computed(() => groups.value.find(g => g.key === active_group.value)?.items || [])
function goGroup(key) {
    if (!key || key === active_group.value) return
    const first = groups.value.find(g => g.key === key)?.items[0]
    if (first) router.push({ name: first.name })
}
function goItem(n) {
    menu_open.value = false
    if (n.name !== route.name) router.push({ name: n.name })
}

// Handy und Tablet: Menü-Knopf statt Reiterzeile
const display = useDisplay()
const compact = computed(() => display.smAndDown.value)
const menu_open = ref(false)
const opened_groups = ref([])
watch(menu_open, open => { if (open) opened_groups.value = active_group.value ? [active_group.value] : [] })
const menu_label = computed(() => {
    const g = active_group.value ? t(`immo.nav.group.${active_group.value}`) : t('immo.nav.menu')
    const item = nav.find(n => n.name === active_item.value)
    return item && sub_items.value.length > 1 && t(item.title) !== g ? `${g} › ${t(item.title)}` : g
})

const owners = ref([])
const owners_loading = ref(false)
async function loadOwners() {
    if (owners.value.length || owners_loading.value) return
    owners_loading.value = true
    try {
        owners.value = (await store.immoCall('entityLookup', { entity: 'owners_immo', search: '', q: '', limit: 50 })).items || []
    } catch { /* Auswahl bleibt leer */ } finally {
        owners_loading.value = false
    }
}
async function boot(force) {
    try { await store.loadBoot(force) } catch { /* Fehler steht im Store */ }
}
onMounted(async () => {
    await boot(false)
    await loadOwners()
    // ein einziger Eigentümer (privater Vermieter): gleich wählen, damit Geld und Gewinn ohne Umweg Zahlen zeigen
    if (!store.owner_id && owners.value.length === 1) store.setOwner(owners.value[0].key)
})
</script>

<style scoped>
.immo-layout__head { display: flex; flex-direction: column; border-bottom: 1px solid var(--oserp-border); background: var(--oserp-surface); padding: 0 var(--oserp-page-pad); }
.immo-layout__main { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap); }
.immo-layout__tabs { flex: 1 1 auto; min-width: 0; }
.immo-layout__sub { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: var(--oserp-gap); border-top: 1px solid var(--oserp-border-soft); }
.immo-layout__subnav { flex: 1 1 auto; min-width: 0; }
.immo-layout__tools { display: flex; align-items: center; gap: var(--oserp-gap); flex-wrap: wrap; padding: var(--oserp-gap-xs) 0; margin-left: auto; }
.immo-layout__search { min-width: 200px; }
.immo-layout__owner { min-width: 180px; max-width: 240px; }
.immo-layout__bar { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-sm) 0; }
.immo-layout__menu-btn { flex: 1 1 0; min-width: 0; height: 44px; justify-content: flex-start; text-transform: none; }
.immo-layout__menu-text { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.immo-layout__bar-search { flex: 1 1 100%; order: 3; min-width: 0; }
.immo-layout__bar > :deep(.immo-pf), .immo-layout__bar > :deep(.immo-profit-badge) { flex: 0 0 auto; }
.immo-layout__bar-owner { display: flex; gap: var(--oserp-gap-sm); padding-bottom: var(--oserp-gap-sm); }
.immo-layout__bar-owner > * { flex: 1 1 0; min-width: 0; }
.immo-layout__menu-list { min-width: 260px; }
.immo-layout__body { padding: var(--oserp-page-pad); }
</style>

<style>
/* Einfache Textlinks (Vertrag, Haus, Konto …) wie in der übrigen Oberfläche: Akzentfarbe statt Browser-Blau, Unterstreichung erst beim Darüberfahren */
.immo-layout :where(a:not(.v-btn, .v-tab, .v-list-item, .v-chip, .v-breadcrumbs-item)) { color: var(--oserp-primary); text-decoration: none; }
.immo-layout :where(a:not(.v-btn, .v-tab, .v-list-item, .v-chip, .v-breadcrumbs-item)):hover { text-decoration: underline; }
</style>
