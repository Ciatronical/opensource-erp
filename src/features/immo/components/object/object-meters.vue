<!-- src/features/immo/components/object/object-meters.vue -->
<!--
    Zähler einer Einheit oder eines Grundstücks mit letzter Ablesung (Reiter „Zähler“ der Objektakte).
    Für Häuser gibt es den Zählerbaum (immo-building-meters). Ein Aufruf: getMeterTree mit der letzten Ablesung je Messstelle. Die Datenbank liefert die Ablesung, hier wird nur angezeigt.
    Props: scope { type: unit|plot, id }
-->
<template>
    <div class="om tf" data-test="object-meters">
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal" density="compact">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <p v-else-if="loaded && !rows.length" class="om__muted" data-test="object-meters-empty">{{ t('immo.objtab.meters_empty') }}</p>
        <ul v-else-if="rows.length" class="om__list">
            <li v-for="r in rows" :key="r.id" class="om__row" data-test="object-meter-row">
                <router-link :to="immoEntityRoute('meter_points_immo', r.id)" class="om__name">{{ r.name }}</router-link>
                <span class="om__muted">{{ catLabel('media_immo', r.medium_code, '') }}</span>
                <span class="om__reading">
                    <template v-if="r.last">{{ formatNumber(r.last.value, 3) }} {{ unitSymbol(r.last.unit) }} · {{ formatDate(r.last.date) }}</template>
                    <template v-else>{{ t('immo.objtab.no_reading') }}</template>
                </span>
            </li>
        </ul>
        <div class="om__bar">
            <v-btn class="tf-labelled" variant="tonal" size="small" prepend-icon="mdi-counter" :to="{ name: 'immo-meters' }">{{ t('immo.objtab.open_meters') }}</v-btn>
        </div>
    </div>
</template>

<script setup>
import '../tariff/tariff.css'
import { computed, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatNumber, immoEntityRoute } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import { unitSymbol } from '../meters/useMeters.js'

const props = defineProps({ scope: { type: Object, required: true } })
const { t } = useI18n()
const store = immoStore()
const loading = ref(false)
const loaded = ref(false)
const error = ref(null)

const nodes = ref([])
const rows = computed(() => nodes.value.map(n => ({ id: n.point?.id, name: n.point?.name, medium_code: n.point?.medium_code, last: n.last_reading || null })))

async function load() {
    loading.value = true; error.value = null
    try {
        const res = await store.immoCall('getMeterTree', { [`${props.scope.type}_id`]: Number(props.scope.id) })
        nodes.value = res?.tree || []
        loaded.value = true
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}
watch(() => [props.scope.type, props.scope.id], load, { immediate: true })
</script>

<style scoped>
.om__list { list-style: none; margin: 0; padding: 0; }
.om__row { display: grid; grid-template-columns: minmax(0, 2fr) minmax(0, 1fr) minmax(0, 2fr); gap: var(--oserp-gap-sm); padding: var(--oserp-gap-sm) 0; border-bottom: 1px solid var(--oserp-border); align-items: baseline; }
.om__name { font-weight: 600; color: rgb(var(--v-theme-primary)); text-decoration: none; overflow-wrap: anywhere; }
.om__muted { color: var(--oserp-text-muted); }
.om__bar { margin-top: var(--oserp-gap); }
@media (max-width: 600px) { .om__row { grid-template-columns: 1fr; gap: 0; } .tf-labelled :deep(.v-btn__content) { display: inline !important; } }
</style>
