<!-- src/features/immo/components/meters/immo-building-meters.vue -->
<!--
    Reiter „Zähler“ in der Haus-Detailseite: Zählerbaum des Hauses mit schnellen Wegen zu Ablesung, Rundgang und Fälligkeiten.

    Props: building_id
-->
<template>
    <div class="bm">
        <div class="bm__bar">
            <v-btn class="meters-labelled" variant="tonal" size="small" prepend-icon="mdi-table-edit" :to="link('readings')">{{ t('immo.meters.tab.readings') }}</v-btn>
            <v-btn class="meters-labelled" variant="tonal" size="small" prepend-icon="mdi-walk" :to="link('round')">{{ t('immo.meters.tab.round') }}</v-btn>
            <v-btn class="meters-labelled" variant="tonal" size="small" prepend-icon="mdi-calendar-alert" :to="link('due')">{{ t('immo.meters.tab.due') }}</v-btn>
            <v-btn class="meters-labelled" variant="text" size="small" prepend-icon="mdi-open-in-new" :to="link('tree')">{{ t('immo.meters.open_all_buildings') }}</v-btn>
            <v-spacer />
            <v-text-field v-model="year" type="number" density="compact" hide-details :label="t('immo.meters.year')" class="bm__year" />
        </div>
        <immo-meter-tree :building_id="building_id" :period_from="`${year}-01-01`" :period_to="`${year}-12-31`" />
    </div>
</template>

<script setup>
import { ref } from 'vue'
import { useI18n } from 'vue-i18n'
import ImmoMeterTree from './immo-meter-tree.vue'

const props = defineProps({ building_id: { type: [Number, String], required: true } })
const { t } = useI18n()
const year = ref(new Date().getFullYear() - 1)
const link = (tab) => ({ name: 'immo-meters', query: { building: String(props.building_id), tab } })
</script>

<style scoped>
.bm__bar { display: flex; align-items: center; gap: var(--oserp-gap-sm); flex-wrap: wrap; margin-bottom: var(--oserp-gap); }
.bm__year { max-width: 8rem; flex: 0 0 8rem; }
</style>
