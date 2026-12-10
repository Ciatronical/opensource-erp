<!-- src/features/immo/components/immo-search.vue -->
<!--
    Globale Suche im Modulkopf (search): Personen, Eigentümer, Grundstücke, Häuser, Einheiten,
    Verträge, Zähler, Dokumente, Vorgänge, Fristen. Strg+K / "/" setzt den Fokus hierher.
-->
<template>
    <v-menu v-model="open" :close-on-content-click="true" location="bottom start" :open-on-click="false" max-width="520">
        <template #activator="{ props: p }">
            <v-text-field
                ref="input"
                v-bind="p"
                v-model="text"
                :label="t('immo.search.label')"
                prepend-inner-icon="mdi-magnify"
                clearable
                density="compact"
                class="immo-search"
                @update:model-value="onInput"
                @keydown.enter="firstHit"
                @keydown.esc="open = false"
            />
        </template>
        <v-card min-width="320">
            <v-progress-linear v-if="loading" indeterminate />
            <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
            <div v-else-if="!loading && searched && !groups.length" class="immo-search__empty">{{ t('immo.search.none') }}</div>
            <v-list v-for="g in groups" :key="g.type" density="compact">
                <v-list-subheader>{{ g.name }}</v-list-subheader>
                <v-list-item v-for="it in g.items" :key="it.key" :title="it.label" @click="go(it)" />
            </v-list>
        </v-card>
    </v-menu>
</template>

<script setup>
import { computed, onBeforeUnmount, onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../stores/immo.store.js'
import { immoLabel, searchHitRoute } from '../composables/useImmoFormat.js'

const { t } = useI18n()
const router = useRouter()
const store = immoStore()

const text = ref('')
const open = ref(false)
const loading = ref(false)
const error = ref(null)
const searched = ref(false)
const hits = ref([])
const input = ref(null)
let timer = null

const groups = computed(() => {
    const out = {}
    for (const h of hits.value) {
        out[h.type] ??= { type: h.type, name: immoLabel(`immo.search.type.${h.type}`, h.type_name), items: [] }
        out[h.type].items.push(h)
    }
    return Object.values(out)
})

function onInput(v) {
    clearTimeout(timer)
    if (!v || v.trim().length < 2) { open.value = false; hits.value = []; searched.value = false; return }
    timer = setTimeout(run, 250)
}
async function run() {
    loading.value = true
    error.value = null
    open.value = true
    try {
        const res = await store.immoCall('search', { text: text.value.trim(), limit: 5 })
        hits.value = res.items || []
        searched.value = true
    } catch (e) {
        error.value = e
        hits.value = []
    } finally {
        loading.value = false
    }
}
function go(hit) {
    router.push(searchHitRoute(hit))
    open.value = false
    text.value = ''
}
function firstHit() { if (hits.value.length) go(hits.value[0]) }

function onKey(e) {
    if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') { e.preventDefault(); input.value?.focus() }
}
onMounted(() => window.addEventListener('keydown', onKey))
onBeforeUnmount(() => { window.removeEventListener('keydown', onKey); clearTimeout(timer) })
</script>

<style scoped>
.immo-search { min-width: 200px; max-width: 360px; }
.immo-search__empty { padding: var(--oserp-gap-lg); color: var(--oserp-text-muted); }
</style>
