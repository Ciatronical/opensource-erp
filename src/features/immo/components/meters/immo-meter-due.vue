<!-- src/features/immo/components/meters/immo-meter-due.vue -->
<!--
    Fälligkeiten rund um die Zähler eines Hauses: fehlende Ablesungen zum Stichtag, abgelaufene und bald ablaufende Eichfristen,
    offene Plausibilitätsbefunde und die Zähler-Erinnerungen aus der Fristen-Sammelstelle.

    Props: building_id, key_date
-->
<template>
    <div class="due">
        <div class="due__controls">
            <v-text-field v-model="date" type="date" :label="t('immo.meters.due.key_date')" class="due__ctl" />
            <v-text-field v-model.number="tolerance" type="number" min="0" :label="t('immo.meters.due.tolerance')" :hint="t('immo.meters.due.tolerance_hint')" persistent-hint class="due__ctl" />
            <v-text-field v-model.number="soon_months" type="number" min="1" :label="t('immo.meters.due.soon_months')" class="due__ctl" />
        </div>
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
        <template v-else>
            <v-alert v-if="!total" type="success" variant="tonal" density="compact">{{ t('immo.meters.due.all_good') }}</v-alert>

            <section-card v-for="s in sections" :key="s.key" :title="`${s.title} (${s.items.length})`" :icon="s.icon" class="due__card">
                <p class="due__help">{{ s.help }}</p>
                <ul v-if="s.items.length" class="due__list">
                    <li v-for="(i, n) in s.items" :key="s.key + n" class="due__item">
                        <v-icon :icon="i.icon" :color="i.color" size="small" />
                        <div class="due__main">
                            <router-link v-if="i.point_id" :to="{ name: 'immo-meter-point', params: { id: String(i.point_id) }, query: i.tab ? { tab: i.tab } : {} }" class="due__name">{{ i.name }}</router-link>
                            <span v-else class="due__name">{{ i.name }}</span>
                            <span class="due__meta">{{ i.text }}</span>
                        </div>
                        <v-btn class="meters-labelled" v-if="i.read && store.can('reading.write')" size="small" variant="tonal" prepend-icon="mdi-pencil-plus-outline" @click="read_point = i.read">{{ t('immo.meters.node.read') }}</v-btn>
                    </li>
                </ul>
                <p v-else class="due__none"><v-icon icon="mdi-check-circle-outline" color="success" size="small" /> {{ t('immo.meters.due.none') }}</p>
            </section-card>

            <details v-if="skipped.length" class="due__skipped">
                <summary>{{ t('immo.meters.due.skipped', { n: skipped.length }) }}</summary>
                <p>{{ t('immo.meters.due.skipped_hint') }}</p>
            </details>
        </template>
        <immo-reading-dialog :model-value="!!read_point" :point="read_point" :on="date" @update:model-value="read_point = null" @saved="load" />
    </div>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate } from '../../composables/useImmoFormat.js'
import ImmoReadingDialog from './immo-reading-dialog.vue'
import { calibrationState, daysBetween, flattenTree, isoDate, SEVERITY } from './useMeters.js'

const props = defineProps({ building_id: { type: [Number, String], required: true }, key_date: { type: String, default: '' } })
const { t } = useI18n()
const store = immoStore()

const date = ref(props.key_date || isoDate())
const tolerance = ref(14)
const soon_months = ref(12)
const loading = ref(false)
const error = ref(null)
const nodes = ref([])
const open_findings = ref([])
const reminders = ref([])
const skipped = ref([])
const read_point = ref(null)

const CAL_RELATED = /calibration|eich/i
const sections = computed(() => {
    const phys = nodes.value.filter(n => n.point.point_kind_code !== 'virtual')
    const missing = phys.filter(n => !n.last_reading || daysBetween(n.last_reading.date, date.value) > tolerance.value).map(n => ({
        point_id: n.point.id, name: n.point.name, icon: 'mdi-pencil-off-outline', color: 'warning', read: { id: n.point.id, name: n.point.name, unit_code: n.point.unit_code },
        text: n.last_reading ? t('immo.meters.due.last_was', { date: formatDate(n.last_reading.date), days: daysBetween(n.last_reading.date, date.value) }) : t('immo.meters.node.no_reading'),
    }))
    const cal = phys.map(n => ({ n, c: calibrationState(n.device, new Date(date.value + 'T00:00:00'), soon_months.value) })).filter(x => ['expired', 'soon'].includes(x.c.state)).map(x => ({
        point_id: x.n.point.id, name: x.n.point.name, tab: 'devices', icon: x.c.state === 'expired' ? 'mdi-calendar-alert' : 'mdi-calendar-clock', color: x.c.state === 'expired' ? 'error' : 'warning',
        text: t(x.c.state === 'expired' ? 'immo.meters.due.cal_expired' : 'immo.meters.due.cal_soon', { date: formatDate(x.c.until), no: x.n.device?.serial_no || '–' }),
    }))
    const finds = open_findings.value.map(f => ({
        point_id: f.meter_point_id, name: names.value[f.meter_point_id] || ('#' + f.meter_point_id), tab: 'findings',
        icon: SEVERITY[f.severity_code]?.icon || 'mdi-alert-outline', color: SEVERITY[f.severity_code]?.color, text: f.message,
    }))
    const rem = reminders.value.filter(r => !CAL_RELATED.test(r.source || '') || !cal.length).map(r => ({
        point_id: r.params?.meter_point_id || null, name: r.title, tab: r.source && CAL_RELATED.test(r.source) ? 'devices' : '', icon: 'mdi-bell-outline', color: undefined,
        text: [r.due_on ? formatDate(r.due_on) : '', r.state ? t(`immo.reminder.state.${r.state}`) : ''].filter(Boolean).join(' · '),
    }))
    return [
        { key: 'missing', title: t('immo.meters.due.missing'), icon: 'mdi-pencil-off-outline', help: t('immo.meters.due.missing_help', { date: formatDate(date.value), days: tolerance.value }), items: missing },
        { key: 'cal', title: t('immo.meters.due.calibration'), icon: 'mdi-calendar-clock', help: t('immo.meters.due.calibration_help'), items: cal },
        { key: 'findings', title: t('immo.meters.due.findings'), icon: 'mdi-shield-search', help: t('immo.meters.due.findings_help'), items: finds },
        { key: 'reminders', title: t('immo.meters.due.reminders'), icon: 'mdi-bell-outline', help: t('immo.meters.due.reminders_help'), items: rem },
    ]
})
const total = computed(() => sections.value.reduce((a, s) => a + s.items.length, 0))
const names = computed(() => Object.fromEntries(nodes.value.map(n => [n.point.id, n.point.name])))

async function load() {
    loading.value = true; error.value = null
    try {
        const res = await store.immoCall('getMeterTree', { building_id: Number(props.building_id), on: date.value, to: date.value })
        nodes.value = flattenTree(res.tree).map(f => f.node)
        const ids = nodes.value.map(n => n.point.id)
        const [fin, rem] = await Promise.all([
            ids.length ? store.immoCall('entityList', { entity: 'compliance_findings_immo', limit: 200, columns: ['meter_point_id', 'severity_code', 'message'],
                filter: [{ column: 'meter_point_id', op: 'in', value: ids }, { column: 'status_code', op: 'eq', value: 'open' }] }).catch(() => ({ rows: [] })) : { rows: [] },
            store.immoCall('immoRemindersList', {}).catch(() => ({ reminders: [], skipped: [] })),
        ])
        open_findings.value = (fin.rows || []).map(r => r.values)
        reminders.value = (rem.reminders || []).filter(r => /meter|reading|plausib|supply/.test(r.source || '') && (!r.params?.meter_point_id || ids.includes(r.params.meter_point_id)))
        skipped.value = (rem.skipped || []).filter(s => /meter|reading|plausib/.test(s.source || ''))
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}
watch(() => props.key_date, v => { if (v) date.value = v })
watch(() => [props.building_id, date.value], load, { immediate: true })
</script>

<style scoped>
.due__controls { display: flex; flex-wrap: wrap; align-items: flex-start; gap: var(--oserp-gap); }
.due__ctl { flex: 1 1 12rem; max-width: 18rem; }
.due__ctl :deep(.v-messages__message) { white-space: normal; }
.due__card { margin-top: var(--oserp-gap); }
.due__help { color: var(--oserp-text-muted); font-size: 0.85rem; margin-bottom: var(--oserp-gap-sm); }
.due__list { list-style: none; padding: 0; margin: 0; }
.due__item { display: flex; align-items: center; gap: var(--oserp-gap); padding: var(--oserp-gap-sm) 0; border-bottom: 1px solid var(--oserp-border-soft); }
.due__main { flex: 1 1 auto; min-width: 0; display: flex; flex-direction: column; }
.due__name { font-weight: var(--oserp-section-title-weight); color: inherit; text-decoration: none; overflow-wrap: anywhere; }
a.due__name:hover { text-decoration: underline; }
.due__meta { color: var(--oserp-text-muted); font-size: 0.85rem; overflow-wrap: anywhere; }
.due__none { color: var(--oserp-text-muted); }
.due__skipped { margin-top: var(--oserp-gap); color: var(--oserp-text-muted); font-size: 0.85rem; }
</style>
