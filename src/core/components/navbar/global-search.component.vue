<!-- src/core/components/navbar/global-search.component.vue -->

<template>
    <v-autocomplete
        ref="searchRef"
        v-model="selected"
        v-model:search="searchQuery"
        :items="searchResults"
        :loading="loading"
        :placeholder="t('GlobalSearch.placeholder')"
        :hide-no-data="!searchQuery || searchQuery.length < 2 || loading"
        :menu-props="{ class: 'global-search-menu' }"
        variant="outlined"
        density="compact"
        hide-details
        autocomplete="off"
        item-value="_key"
        :item-title="formatItem"
        return-object
        no-filter
        clearable
        prepend-inner-icon="mdi-magnify"
        @update:search="onSearch"
        @update:model-value="onSelect"
        @focus="onFocus"
        @keydown.enter="onEnter"
    >
        <!-- Gruppen-Header. Die Items tragen type: 'subheader', damit Vuetify
             sie selbst als Zwischenüberschrift erkennt und die Pfeiltasten-
             Navigation sie überspringt. Als gewöhnliche Items im #item-Slot
             gerendert, hielt Vuetify sie für den ersten anwählbaren Eintrag,
             fand aber kein fokussierbares Element dazu — Pfeil nach unten lief
             ins Leere, nur Pfeil nach oben (letzter Treffer) funktionierte. -->
        <template #subheader="{ props: header }">
            <v-list-subheader class="text-caption font-weight-bold">
                {{ header.title }}
            </v-list-subheader>
        </template>

        <template #item="{ props: itemProps, item }">
            <!-- Verlauf löschen. Bekommt die Vuetify-Item-Props (aria-posinset,
                 tabindex), damit er per Pfeiltaste und Enter erreichbar ist;
                 nur der Klick bleibt lokal, sonst würde er als Auswahl gelten -->
            <v-list-item
                v-if="item._clearHistory"
                v-bind="withoutClick(itemProps)"
                :title="null"
                class="text-center"
                @click.stop="clearHistory"
            >
                <v-list-item-title class="text-caption text-grey">
                    {{ t('GlobalSearch.clearHistory') }}
                </v-list-item-title>
            </v-list-item>

            <!-- Ergebnis-Item -->
            <v-list-item
                v-else
                v-bind="itemProps"
                :title="null"
                :prepend-icon="typeConfig[item.type]?.icon"
            >
                <v-list-item-title class="text-body-2">
                    {{ item.title }}
                </v-list-item-title>
                <v-list-item-subtitle v-if="subtitleOf(item)" class="text-caption">
                    {{ subtitleOf(item) }}
                </v-list-item-subtitle>

                <template #prepend>
                    <v-icon :color="typeConfig[item.type]?.color" size="small" class="mr-3">
                        {{ typeConfig[item.type]?.icon }}
                    </v-icon>
                </template>
            </v-list-item>
        </template>

        <template #no-data>
            <v-list-item v-if="searchQuery && searchQuery.length >= 2 && !loading">
                <v-list-item-title class="text-body-2 text-grey">
                    {{ t('GlobalSearch.noResults') }}
                </v-list-item-title>
            </v-list-item>
        </template>
    </v-autocomplete>
</template>

<script>
import { defineComponent, ref, nextTick } from 'vue'
import { useI18n } from 'vue-i18n'
import { useRouter } from 'vue-router'
import { useViewHistory } from '@/core/composables/useViewHistory.js'
import { entityRoute } from '@/core/constants/routes.js'
import { formatDate } from '@/core/utils/dateFormatter.js'
import axios from 'axios'

export default defineComponent({
    name: 'GlobalSearchComponent',

    setup() {
        const { t, locale } = useI18n()
        const router = useRouter()
        const { saveToHistory, clearHistory: clearHistoryData, getHistoryItems } = useViewHistory()

        const searchRef = ref(null)
        const selected = ref(null)
        const searchQuery = ref('')
        const searchResults = ref([])
        const loading = ref(false)
        let searchTimeout = null
        let abortController = null

        const typeConfig = {
            customer: { icon: 'mdi-account', color: 'primary' },
            vendor: { icon: 'mdi-truck', color: 'orange' },
            invoice: { icon: 'mdi-file-document', color: 'success' },
            order: { icon: 'mdi-clipboard-text', color: 'info' },
            quotation: { icon: 'mdi-file-edit', color: 'purple' },
            article: { icon: 'mdi-package-variant', color: 'brown' },
            vehicle: { icon: 'mdi-car', color: 'teal' },
            wiki: { icon: 'mdi-book-open-page-variant', color: 'deep-purple' }
        }

        const typeLabels = {
            customer: 'GlobalSearch.customers',
            vendor: 'GlobalSearch.vendors',
            invoice: 'GlobalSearch.invoices',
            order: 'GlobalSearch.orders',
            quotation: 'GlobalSearch.quotations',
            article: 'GlobalSearch.articles',
            vehicle: 'GlobalSearch.vehicles',
            wiki: 'GlobalSearch.wiki'
        }

        function clearHistory() {
            clearHistoryData()
            searchResults.value = []
            selected.value = null
        }

        function showHistory() {
            searchResults.value = getHistoryItems(t)
        }

        // === Suche ===

        function onFocus() {
            if (!searchQuery.value || searchQuery.value.length < 2) {
                showHistory()
            }
        }

        function onSearch(val) {
            if (searchTimeout) clearTimeout(searchTimeout)
            if (!val || val.length < 2) {
                showHistory()
                loading.value = false
                return
            }

            loading.value = true
            searchTimeout = setTimeout(async () => {
                // Vorherigen Request abbrechen damit kein alter Response das Dropdown neu rendert
                if (abortController) abortController.abort()
                abortController = new AbortController()

                try {
                    const response = await axios.post('/api/search/', {
                        action: 'globalSearch',
                        query: val
                    }, { signal: abortController.signal })

                    abortController = null
                    if (response.data.success) {
                        searchResults.value = buildGroupedResults(response.data.payload || [])
                    } else {
                        searchResults.value = []
                    }
                } catch (e) {
                    if (axios.isCancel(e) || e.name === 'CanceledError') return
                    console.error('Global search error:', e)
                    searchResults.value = []
                } finally {
                    loading.value = false
                }
            }, 300)
        }

        function buildGroupedResults(items) {
            const grouped = []
            let lastType = null

            for (const item of items) {
                if (item.type !== lastType) {
                    grouped.push({
                        type: 'subheader',
                        title: t(typeLabels[item.type] || item.type),
                        _key: '_header_' + item.type,
                        id: '_header_' + item.type
                    })
                    lastType = item.type
                }
                grouped.push({ ...item, _key: item.type + '_' + item.id })
            }

            return grouped
        }

        function formatItem(item) {
            if (!item || typeof item === 'string') return item
            return item.title || ''
        }

        /**
         * Untertitel eines Treffers: Zusatzinfo plus Belegdatum in der
         * Sprache des Benutzers. Das Datum kommt roh (ISO) vom Backend bzw.
         * aus dem Verlauf und wird erst hier formatiert.
         *
         * @param {Object} item - Suchtreffer oder Verlaufseintrag
         * @return {string} Anzeigetext
         */
        function subtitleOf(item) {
            return [item.subtitle, item.date ? formatDate(item.date, locale.value) : '']
                .filter(Boolean)
                .join(' · ')
        }

        /**
         * Vuetify-Item-Props ohne den Klick-Handler
         *
         * Der Klick-Handler würde das Item als Auswahl an v-autocomplete melden.
         *
         * @param {Object} itemProps - Props aus dem #item-Slot
         * @return {Object} dieselben Props ohne onClick
         */
        function withoutClick(itemProps) {
            const { onClick, ...rest } = itemProps
            return rest
        }

        function onEnter() {
            const selectable = searchResults.value.filter(i => i.type !== 'subheader' && !i._clearHistory)
            if (selectable.length === 1) {
                onSelect(selectable[0])
            }
        }

        function onSelect(item) {
            if (!item || item.type === 'subheader' || item._clearHistory) {
                selected.value = null
                return
            }

            saveToHistory(item)

            // Verlaufseintraege bringen ein Route-Objekt mit (ggf. mit Query),
            // frische Suchtreffer werden aus type/id abgeleitet.
            const target = (item.route && typeof item.route === 'object')
                ? item.route
                : entityRoute(item.type, item.id)
            if (target) {
                router.push(target)
            }

            // Laufenden Request und Timer abbrechen
            if (abortController) { abortController.abort(); abortController = null }
            if (searchTimeout) clearTimeout(searchTimeout)
            searchResults.value = []
            selected.value = null
            nextTick(() => {
                searchQuery.value = ''
                // Blur damit das Dropdown nicht erneut aufgeht
                searchRef.value?.blur()
            })
        }

        return {
            t,
            searchRef,
            selected,
            searchQuery,
            searchResults,
            loading,
            typeConfig,
            onSearch,
            onSelect,
            onFocus,
            onEnter,
            formatItem,
            subtitleOf,
            withoutClick,
            clearHistory
        }
    }
})
</script>

<style scoped>
:deep(.v-field) {
    background: rgb(var(--v-theme-surface));
    border-radius: 8px;
}

:deep(.v-field--focused) {
    box-shadow: 0 1px 4px rgba(0, 0, 0, 0.12);
}
</style>

<!-- Das Menü hängt am <body>, deshalb ohne scoped. Nur über die eigene Klasse:
     Auf .v-autocomplete__content allein wirkten die Regeln auf jede
     Auswahlliste mit Suchfeld — lange Listen liefen aus dem Fenster und
     ließen sich nicht scrollen. -->
<style>
.global-search-menu .v-autocomplete__content {
    max-height: none !important;
}

.global-search-menu .v-autocomplete__content .v-list {
    max-height: none !important;
    overflow: visible !important;
}
</style>
