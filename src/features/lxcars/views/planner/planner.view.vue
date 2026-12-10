<!-- src/features/lxcars/views/planner/planner.view.vue -->
<!--
    Werkstattplaner (LxCars, Schalter feature_werkstattplaner).

    Aufbau wie eine Personalplanung: links die offene Planungsliste, rechts der
    Kalender. Tag = eine Spalte je Mechaniker mit senkrechter Zeit; Woche =
    Übersicht aller Mechaniker (oder das Zeitraster eines Mechanikers); Monat =
    Auslastung je Tag für die Vorausplanung. Der Reiter „Auswertung" zeigt
    Auslastung und Soll-Ist für den sichtbaren Zeitraum.

    Jede Änderung geht über planBlock(): dort sitzen die Konfliktprüfung und
    die Rückfrage, ob eine Überschneidung zugelassen werden soll. Alle offenen
    Planer aktualisieren sich über SSE (calendar_change, faktura_change).
    Gegen gleichzeitiges Ändern schickt jede Änderung den Stand (version) des
    Blocks mit, den diese Ansicht kennt; ist der Block inzwischen neuer, lehnt
    der Server ab und der Plan wird neu geladen.

    Datenhaltung ohne eigene Tabellen: siehe backend/api/lxcars/planner.php.
-->
<template>
    <NavbarView />
    <div class="planner" :class="{ 'planner--readonly': !planner.can_plan }">
        <page-header :title="t('PlannerView.title')" :subtitle="t('PlannerView.subtitle')">
            <v-progress-circular v-if="planner.loading" indeterminate size="18" width="2" color="primary" />
            <v-chip v-if="planner.loaded && !planner.can_plan" size="small" variant="tonal" prepend-icon="mdi-eye-outline" :title="t('PlannerView.readonly.hint')">
                {{ t('PlannerView.readonly.label') }}
            </v-chip>
            <template v-if="planner.loaded && planner.can_plan" #actions>
                <v-btn variant="tonal" size="small" prepend-icon="mdi-account-off-outline" @click="openAbsence(null)">
                    {{ t('PlannerView.absence.add') }}
                </v-btn>
                <v-btn variant="tonal" size="small" prepend-icon="mdi-account-clock-outline" @click="openSchedule(null)">
                    {{ t('PlannerView.schedule.button') }}
                </v-btn>
                <v-btn color="primary" variant="flat" size="small" prepend-icon="mdi-plus" @click="openNewBlock({})">
                    {{ t('PlannerView.block.schedule') }}
                </v-btn>
            </template>
        </page-header>

        <service-contract-notice feature="werkstattplaner" />

        <v-alert v-if="planner.loaded && !planner.mechanicGroupConfigured" type="info" variant="tonal" density="compact" class="mb-3">
            {{ planner.mechanicGroupMissing ? t('PlannerView.groupMissing') : t('PlannerView.noGroup') }}
            <router-link :to="{ name: 'client-defaults' }" class="ml-1">{{ t('PlannerView.noGroupLink') }}</router-link>
        </v-alert>

        <!-- ── Steuerleiste ──────────────────────────────────────────────── -->
        <div class="planner__bar">
            <v-btn-toggle v-model="tab" mandatory density="compact" color="primary" variant="outlined" divided>
                <v-btn value="plan" size="small" prepend-icon="mdi-calendar-month-outline">{{ t('PlannerView.tab.plan') }}</v-btn>
                <v-btn value="report" size="small" prepend-icon="mdi-chart-box-outline">{{ t('PlannerView.tab.report') }}</v-btn>
            </v-btn-toggle>

            <v-btn-toggle v-model="viewMode" mandatory density="compact" color="primary" variant="outlined" divided>
                <v-btn value="day" size="small">{{ t('PlannerView.view.day') }}</v-btn>
                <v-btn value="week" size="small">{{ t('PlannerView.view.week') }}</v-btn>
                <v-btn value="month" size="small">{{ t('PlannerView.view.month') }}</v-btn>
            </v-btn-toggle>

            <div class="planner__nav">
                <v-btn icon="mdi-chevron-left" size="small" variant="text" :aria-label="t('PlannerView.nav.prev')" @click="shift(-1)" />
                <v-btn size="small" variant="text" @click="refDate = today">{{ t('PlannerView.nav.today') }}</v-btn>
                <v-btn icon="mdi-chevron-right" size="small" variant="text" :aria-label="t('PlannerView.nav.next')" @click="shift(1)" />
                <label class="planner__date">
                    <span class="planner__date-label">{{ rangeLabel }}</span>
                    <input v-model="refDate" type="date" class="planner__date-input" :aria-label="t('PlannerView.nav.pickDate')" />
                </label>
            </div>

            <v-select
                v-model="selectedMechanicIds"
                :items="planner.mechanics"
                item-title="name"
                item-value="id"
                :placeholder="t('PlannerView.allMechanics')"
                :aria-label="t('PlannerView.mechanic')"
                prepend-inner-icon="mdi-account-wrench-outline"
                multiple
                clearable
                variant="outlined"
                density="compact"
                hide-details
                class="planner__mechanics"
            >
                <template #selection="{ item, index }">
                    <span v-if="index === 0" class="text-truncate">
                        <span class="planner__dot" :style="{ background: (item.raw ?? item).color }" />{{ item.title ?? item.raw?.name ?? item.name }}
                    </span>
                    <span v-else-if="index === 1" class="planner__more">+{{ selectedMechanicIds.length - 1 }}</span>
                </template>
                <template #item="{ item, props: itemProps }">
                    <v-list-item v-bind="itemProps">
                        <template #prepend="{ isSelected }">
                            <v-checkbox-btn :model-value="isSelected" density="compact" tabindex="-1" />
                            <span class="planner__dot" :style="{ background: (item.raw ?? item).color }" />
                        </template>
                    </v-list-item>
                </template>
            </v-select>
            <v-btn
                v-if="isAdmin"
                icon="mdi-account-cog-outline"
                size="small"
                variant="text"
                :to="{ name: 'admin' }"
                :title="t('PlannerView.manageMechanics') + ' – ' + t('PlannerView.manageHint')"
                :aria-label="t('PlannerView.manageMechanics')"
            />

            <v-spacer />

            <div class="planner__total" :title="t('PlannerView.totalHint')">
                <div class="planner__total-label">{{ t('PlannerView.total') }}</div>
                <planner-load :load="total" />
            </div>
            <v-chip v-if="total.clashes" color="error" variant="tonal" size="small" prepend-icon="mdi-alert">
                {{ t('PlannerView.conflict.count', { n: total.clashes }) }}
            </v-chip>
            <v-btn
                v-if="tab === 'plan'"
                :icon="showOpenList ? 'mdi-dock-left' : 'mdi-clipboard-list-outline'"
                size="small"
                variant="text"
                :title="t('PlannerView.open.toggle')"
                :aria-label="t('PlannerView.open.toggle')"
                @click="showOpenList = !showOpenList"
            />
        </div>

        <!-- ── Planung ───────────────────────────────────────────────────── -->
        <div v-if="tab === 'plan'" class="planner__layout" :class="{ 'planner__layout--list': showOpenList }">
            <planner-open-list
                v-if="showOpenList"
                :orders="planner.openOrders"
                :status-colors="statusColors"
                :highlight-order="highlightOrder"
                :on-drop="planner.can_plan ? handleDrop : null"
                @plan="order => openNewBlock({ oe_id: order.oe_id, mechanicId: order.mechanic_id })"
            />

            <div class="planner__main">
                <div v-if="planner.loaded && !visibleMechanics.length" class="planner__empty">
                    <div>{{ t('PlannerView.noMechanics') }}</div>
                    <div>{{ t('PlannerView.manageHint') }}</div>
                    <router-link v-if="isAdmin" :to="{ name: 'admin' }">{{ t('PlannerView.manageMechanics') }}</router-link>
                </div>
                <planner-time-grid
                    v-else-if="useTimeGrid"
                    :columns="gridColumns"
                    :grid-start="gridRange.start"
                    :grid-end="gridRange.end"
                    :status-colors="statusColors"
                    :highlight-order="highlightOrder"
                    :on-drop="planner.can_plan ? handleDrop : null"
                    @block-click="openBlock"
                    @slot-click="slot => openNewBlock(slot)"
                    @block-resize="onResize"
                    @absence-click="onAbsenceClick"
                    @column-click="onColumnClick"
                />
                <planner-week-board
                    v-else-if="viewMode === 'week'"
                    :mechanics="visibleMechanics"
                    :dates="visibleDates"
                    :status-colors="statusColors"
                    :highlight-order="highlightOrder"
                    :on-drop="planner.can_plan ? handleDrop : null"
                    @block-click="openBlock"
                    @cell-click="onCellClick"
                    @day-click="openDay"
                    @mechanic-click="id => selectedMechanicIds = [id]"
                    @absence-click="onAbsenceClick"
                />
                <planner-month-grid
                    v-else
                    :mechanics="visibleMechanics"
                    :dates="planner.dates"
                    :month="(refDate || today).slice(0, 7)"
                    :highlight-order="highlightOrder"
                    :on-drop="planner.can_plan ? handleDrop : null"
                    @block-click="openBlock"
                    @day-click="openDay"
                    @week-click="openWeek"
                />
            </div>
        </div>

        <!-- ── Auswertung ────────────────────────────────────────────────── -->
        <planner-report v-else :mechanics="visibleMechanics" :dates="visibleDates" @block-click="openBlock" />

        <!-- ── Dialoge ───────────────────────────────────────────────────── -->
        <planner-block-dialog
            v-model="blockDialog.open"
            :block="blockDialog.block"
            :preset="blockDialog.preset"
            :status-colors="statusColors"
            :saving="saving"
            :check="localIssues"
            @save="onDialogSave"
            @reserve="onDialogReserve"
            @delete="unschedule"
            @open-order="openOrder"
        />
        <planner-absence-dialog
            v-model="absenceDialog.open"
            :absence="absenceDialog.absence"
            :preset="absenceDialog.preset"
            @saved="planner.reload()"
        />
        <planner-schedule-dialog v-model="scheduleDialog.open" :mechanic="scheduleDialog.mechanic" />

        <!-- Rückfrage: Überschneidung zulassen, Block ausplanen -->
        <v-dialog v-model="confirm.open" max-width="520" persistent @keydown.esc="answer(false)">
            <v-card rounded="lg">
                <v-card-title class="d-flex align-center pa-4 pb-2">
                    <v-icon :color="confirm.color" class="mr-2">{{ confirm.icon }}</v-icon>
                    <span class="text-subtitle-1 font-weight-bold">{{ confirm.title }}</span>
                </v-card-title>
                <v-card-text class="pt-2">
                    <div v-if="confirm.text" class="mb-2">{{ confirm.text }}</div>
                    <ul class="planner__confirm-list">
                        <li v-for="(line, i) in confirm.lines" :key="i">{{ line }}</li>
                    </ul>
                </v-card-text>
                <v-card-actions class="px-4 pb-4">
                    <v-spacer />
                    <v-btn variant="text" @click="answer(false)">{{ t('PlannerView.cancel') }}</v-btn>
                    <v-btn :color="confirm.color" variant="flat" @click="answer(true)">{{ confirm.confirmText }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <!-- Anhänger am Mauszeiger während des Ziehens (in der Ansicht, damit die Theme-Farben gelten);
             mit dem Finger steht er darüber, sonst verdeckt ihn die Hand -->
        <div v-if="dragState.active && dragState.payload" class="planner-ghost" :style="{ left: dragState.x + 14 + 'px', top: (dragState.touch ? dragState.y - 76 : dragState.y + 14) + 'px' }">
            <div>
                <strong>{{ dragState.payload.label }}</strong>
                <span v-if="dragState.payload.sub"> · {{ dragState.payload.sub }}</span>
                · {{ fmtDuration(dragState.payload.minutes) }} {{ t('PlannerView.unit.hours') }}
            </div>
            <div class="planner-ghost__target">{{ ghostTarget }}</div>
        </div>
    </div>
</template>

<script setup>
import { ref, reactive, computed, watch, onMounted, onUnmounted, onActivated } from 'vue'
import { useI18n } from 'vue-i18n'
import { useRoute, useRouter } from 'vue-router'
import NavbarView from '@/core/components/navbar/navbar.view.vue'
import PageHeader from '@/core/components/layout/page-header.vue'
import ServiceContractNotice from '@/core/components/license/service-contract-notice.vue'
import PlannerLoad from './components/planner-load.vue'
import PlannerOpenList from './components/planner-open-list.vue'
import PlannerTimeGrid from './components/planner-time-grid.vue'
import PlannerWeekBoard from './components/planner-week-board.vue'
import PlannerMonthGrid from './components/planner-month-grid.vue'
import PlannerReport from './components/planner-report.vue'
import PlannerBlockDialog from './components/planner-block-dialog.vue'
import PlannerAbsenceDialog from './components/planner-absence-dialog.vue'
import PlannerScheduleDialog from './components/planner-schedule-dialog.vue'
import { plannerStore } from '@/features/lxcars/stores/planner.store.js'
import { oserpStore } from '@/core/stores/oserp.store.js'
import { onServerEvent, sseConnected } from '@/core/composables/sseClient.js'
import { dragState, installPlannerTouchGuard, removePlannerTouchGuard } from '@/features/lxcars/composables/usePlannerDrag.js'
import { getColorMap } from '@/core/utils/configColors.js'
import * as toasts from '@/core/utils/toasts.js'
import {
    isoDate, fromIso, addDays, weekStart, isoWeek, splitTs, joinTs, fmtTime, fmtDuration, toMin,
    blockEnd, planMinutes, firstFreeSlot, dayDiff, DEFAULT_PLAN_MINUTES, SNAP_MINUTES,
} from '@/features/lxcars/utils/plannerTime.js'

const { t, locale } = useI18n()
const route = useRoute()
const router = useRouter()
const planner = plannerStore()
const oserp = oserpStore()

const STORAGE = 'oserp.planner'
function stored(key, fallback) {
    try {
        const v = JSON.parse(localStorage.getItem(STORAGE + '.' + key))
        return v ?? fallback
    } catch (e) {
        return fallback
    }
}
function store(key, value) {
    try { localStorage.setItem(STORAGE + '.' + key, JSON.stringify(value)) } catch (e) { /* kein Speicher */ }
}

const today = isoDate(new Date())
const tab = ref('plan')
const viewMode = ref(['day', 'week', 'month'].includes(stored('view', 'day')) ? stored('view', 'day') : 'day')
const refDate = ref(/^\d{4}-\d{2}-\d{2}$/.test(String(route.query.date || '')) ? String(route.query.date) : today)
const selectedMechanicIds = ref(Array.isArray(stored('mechanics', [])) ? stored('mechanics', []) : [])
const showOpenList = ref(stored('openList', true) !== false)
// das Datumsfeld lässt sich leeren — dann gilt wieder heute
watch(refDate, (v) => { if (!/^\d{4}-\d{2}-\d{2}$/.test(String(v || ''))) refDate.value = today })
const highlightOrder = ref(Number(route.query.order) || null)
const saving = ref(false)

watch(viewMode, v => store('view', v))
watch(selectedMechanicIds, v => store('mechanics', v || []))
watch(showOpenList, v => store('openList', v))

const statusColors = computed(() => getColorMap(oserp.getClientDefaultValue('lxcars_order_statuses', '')))
// Mechaniker sind Benutzer der Mechaniker-Gruppe; anlegen und zuordnen darf nur der Administrator
const isAdmin = computed(() => oserp.isAdmin())

// ── Zeitraum ───────────────────────────────────────────────────────────────
const range = computed(() => {
    const d = refDate.value || today
    if (viewMode.value === 'day') return { from: d, to: d }
    if (viewMode.value === 'week') {
        const monday = weekStart(d)
        return { from: monday, to: addDays(monday, 6) }
    }
    const first = d.slice(0, 8) + '01'
    const date = fromIso(first)
    const last = isoDate(new Date(date.getFullYear(), date.getMonth() + 1, 0))
    return { from: weekStart(first), to: addDays(weekStart(last), 6) }
})

const rangeLabel = computed(() => {
    const d = fromIso(refDate.value || today)
    if (viewMode.value === 'day') {
        return d.toLocaleDateString(locale.value, { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' })
    }
    if (viewMode.value === 'week') {
        const a = fromIso(range.value.from)
        const b = fromIso(range.value.to)
        return t('PlannerView.weekShort') + ' ' + isoWeek(range.value.from) + ' · '
            + a.toLocaleDateString(locale.value, { day: '2-digit', month: '2-digit' }) + ' – '
            + b.toLocaleDateString(locale.value, { day: '2-digit', month: '2-digit', year: 'numeric' })
    }
    return d.toLocaleDateString(locale.value, { month: 'long', year: 'numeric' })
})

function shift(dir) {
    const d = fromIso(refDate.value || today)
    if (viewMode.value === 'day') d.setDate(d.getDate() + dir)
    else if (viewMode.value === 'week') d.setDate(d.getDate() + dir * 7)
    else d.setMonth(d.getMonth() + dir, 1)
    refDate.value = isoDate(d)
}

// ── Mechaniker und Tage, die zu sehen sind ─────────────────────────────────
const visibleMechanics = computed(() => {
    const sel = new Set((selectedMechanicIds.value || []).map(Number))
    const list = sel.size ? planner.mechanics.filter(m => sel.has(m.id)) : planner.mechanics
    return list.length ? list : planner.mechanics
})
const visibleMechanicIds = computed(() => visibleMechanics.value.map(m => m.id))

/** Woche: Montag bis Freitag, Samstag/Sonntag nur wenn jemand arbeitet oder etwas geplant ist */
const visibleDates = computed(() => {
    if (viewMode.value !== 'week') return planner.dates
    return planner.dates.filter((date, i) => {
        if (i < 5) return true
        return visibleMechanicIds.value.some(id => {
            const info = planner.day(id, date)
            return !info.sched.off || info.items.length > 0
        })
    })
})

const total = computed(() => planner.totals(visibleMechanicIds.value, visibleDates.value))

// ── Zeitraster ─────────────────────────────────────────────────────────────
const singleMechanicWeek = computed(() => viewMode.value === 'week' && visibleMechanics.value.length === 1)
const useTimeGrid = computed(() => viewMode.value === 'day' || singleMechanicWeek.value)

const gridColumns = computed(() => {
    if (viewMode.value === 'day') {
        return visibleMechanics.value.map(m => ({
            key: m.id + '|' + refDate.value,
            date: refDate.value,
            mechanicId: m.id,
            title: m.name,
            subtitle: '',
            hint: t('PlannerView.openMechanicWeek'),
            isToday: refDate.value === today,
        }))
    }
    const m = visibleMechanics.value[0]
    return visibleDates.value.map(date => {
        const d = fromIso(date)
        return {
            key: m.id + '|' + date,
            date,
            mechanicId: m.id,
            title: d.toLocaleDateString(locale.value, { weekday: 'long' }),
            subtitle: d.toLocaleDateString(locale.value, { day: '2-digit', month: '2-digit' }) + ' · ' + m.name,
            hint: t('PlannerView.openDay'),
            isToday: date === today,
        }
    })
})

/** Sichtbare Stunden: Firmenzeitbereich, erweitert um abweichende Arbeitszeiten und Blöcke */
const gridRange = computed(() => {
    const cfg = String(oserp.getClientDefaultValue('lxcars_time_range', '') || '').split('-')
    let start = toMin(cfg[0]) ?? planner.company.start
    let end = toMin(cfg[1]) ?? planner.company.end
    start = Math.min(start, planner.company.start)
    end = Math.max(end, planner.company.end)
    for (const col of gridColumns.value) {
        const info = planner.day(col.mechanicId, col.date)
        if (!info.sched.off) {
            start = Math.min(start, info.sched.start)
            end = Math.max(end, info.sched.end)
        }
        for (const it of info.items) {
            start = Math.min(start, it.from)
            end = Math.max(end, it.to)
        }
    }
    return { start: Math.max(0, Math.floor(start / 60) * 60), end: Math.min(1440, Math.ceil(end / 60) * 60) }
})

// ── Laden und Echtzeit ─────────────────────────────────────────────────────
let focusPending = !!highlightOrder.value && !route.query.date
async function load() {
    try {
        planner.setFocusOrder(highlightOrder.value)
        const focusDate = await planner.load(range.value.from, range.value.to)
        // Aufruf aus einem Auftrag: liegt sein erster Block außerhalb, dorthin springen
        if (focusPending) {
            focusPending = false
            if (focusDate && (focusDate < range.value.from || focusDate > range.value.to)) refDate.value = focusDate
        }
    } catch (e) {
        toasts.error(t('PlannerView.error.load'), { text: e?.message || '' })
    }
}
watch(range, (now, before) => {
    if (!before || now.from !== before.from || now.to !== before.to) load()
})

let reloadTimer = null
function scheduleReload() {
    clearTimeout(reloadTimer)
    reloadTimer = setTimeout(() => {
        // während eines Zugs oder beim Speichern nicht unter den Fingern neu aufbauen
        if (dragState.active || saving.value) { scheduleReload(); return }
        planner.reload().catch(() => { /* nächstes Ereignis lädt erneut */ })
    }, 700)
}

let unsubscribe = null
let active = false
onMounted(() => {
    active = true
    installPlannerTouchGuard()
    load()
    unsubscribe = onServerEvent('message', (event) => {
        if (!active) return
        let data
        try { data = JSON.parse(event.data) } catch (e) { return }
        if (!data || data.action === undefined) return
        // calendar_change (Blöcke, Abwesenheiten) und faktura_change (Aufträge, Anweisungen, Ist-Zeiten)
        if (data.uid !== undefined || data.table !== undefined) scheduleReload()
    })
})
onActivated(() => {
    if (active && planner.loaded) planner.reload().catch(() => {})
})
// Nach einem Verbindungsabbruch (Standby, WLAN weg) fehlen die Ereignisse aus
// der Zwischenzeit — beim Wiederverbinden den Stand neu holen
watch(sseConnected, (connected, before) => {
    if (connected && before === false && active && planner.loaded) scheduleReload()
})
onUnmounted(() => {
    active = false
    removePlannerTouchGuard()
    clearTimeout(reloadTimer)
    if (unsubscribe) unsubscribe()
})

// Aufruf aus einem Auftrag (?order=…): dessen ersten Block zeigen
watch(() => route.query.order, (id) => {
    highlightOrder.value = Number(id) || null
    focusPending = !!highlightOrder.value
    load()
})
watch(() => [planner.loaded, highlightOrder.value], () => {
    if (!planner.loaded || !highlightOrder.value) return
    if (planner.openOrders.some(o => o.oe_id === highlightOrder.value)) showOpenList.value = true
})

// Der Server hat ein Schreiben wegen fehlender Berechtigung abgelehnt (Recht entzogen, Ansicht veraltet):
// Meldung zeigen und den aktuellen Stand (mit can_plan) neu laden
watch(() => planner.permission_denied, () => {
    // Dialoge, die nur mit Recht erreichbar sind, bleiben nicht ohne Schaltflächen stehen
    absenceDialog.open = false
    scheduleDialog.open = false
    toasts.error(t('PlannerView.error.noPermission'))
    planner.reload().catch(() => { /* nächstes Ereignis lädt erneut */ })
})

// ── Rückfrage ──────────────────────────────────────────────────────────────
const confirm = reactive({ open: false, title: '', text: '', lines: [], confirmText: '', color: 'warning', icon: 'mdi-alert', resolve: null })
function ask(options) {
    return new Promise((resolve) => {
        Object.assign(confirm, { text: '', lines: [], color: 'warning', icon: 'mdi-alert' }, options, { open: true, resolve })
    })
}
function answer(value) {
    confirm.open = false
    const resolve = confirm.resolve
    confirm.resolve = null
    if (resolve) resolve(value)
}

// ── Konflikte ──────────────────────────────────────────────────────────────
function absenceLabel(absence) {
    if (absence.source === 'vacation') return t('PlannerView.absence.vacation')
    return planner.categoryOf(absence.category_id)?.label || absence.title || t('PlannerView.absence.title')
}

/**
 * Was spricht gegen diesen Platz? Aus den geladenen Daten, sofort und ohne
 * Server: Überschneidung, Abwesenheit, freier Tag und Zeiten außerhalb der
 * Arbeitszeit — alles verlangt eine Rückfrage.
 */
function localIssues({ id, mechanicId, date, startMinute, endMinute }) {
    const info = planner.day(mechanicId, date)
    const name = planner.employeeName(mechanicId)
    const out = []
    for (const it of info.items) {
        if (it.block.id === id || it.stale) continue
        if (it.from < endMinute && it.to > startMinute) {
            out.push({ text: t('PlannerView.conflict.withBlock', { name, number: it.block.ordnumber, from: fmtTime(it.from), to: fmtTime(it.to) }) })
        }
    }
    for (const a of info.away) {
        if (a.from < endMinute && a.to > startMinute) {
            out.push({ text: a.absence.half_day && a.absence.source === 'vacation'
                ? t('PlannerView.conflict.withHalfDay', { name })
                : t('PlannerView.conflict.withAbsence', { name, label: absenceLabel(a.absence) }) })
        }
    }
    if (info.sched.off) {
        out.push({ text: info.sched.holiday
            ? t('PlannerView.conflict.holiday', { holiday: info.sched.holiday })
            : t('PlannerView.conflict.dayOffFor', { name }) })
    } else if (startMinute < info.sched.start || endMinute > info.sched.end) {
        out.push({ text: t('PlannerView.conflict.outsideHours', { name, start: fmtTime(info.sched.start), end: fmtTime(info.sched.end) }) })
        if (endMinute > 1440) out.push({ text: t('PlannerView.conflict.nextDay', { time: fmtTime(endMinute - 1440) }) })
    }
    return out
}

/** Konflikt vom Server (jemand anderes hat inzwischen geplant) als Satz */
function serverIssue(c, mechanicId) {
    const name = planner.employeeName(mechanicId)
    if (c.kind === 'block') {
        return t('PlannerView.conflict.withBlock', { name, number: c.ordnumber || c.title || '', from: fmtTime(splitTs(c.dtstart).min), to: fmtTime(splitTs(c.dtend).min) })
    }
    return t('PlannerView.conflict.withAbsence', { name, label: c.kind === 'vacation' ? t('PlannerView.absence.vacation') : (c.title || t('PlannerView.absence.title')) })
}

// ── Einplanen, Verschieben, Dauer ändern ───────────────────────────────────
/**
 * Der eine Weg, auf dem ein Block entsteht oder sich ändert.
 * @returns {Promise<boolean>} gespeichert?
 */
async function planBlock({ id = null, oe_id = null, mechanicId, date, startMinute, minutes, endMinute = null, version = null }) {
    if (!planner.can_plan) return false
    const sched = planner.scheduleOf(mechanicId, date)
    const end = endMinute ?? blockEnd(startMinute, minutes, sched.off ? [] : sched.breaks)
    const issues = localIssues({ id, mechanicId, date, startMinute, endMinute: end })
    const hard = issues.filter(i => !i.soft)
    let force = false
    if (hard.length) {
        const ok = await ask({
            title: t('PlannerView.conflict.title'),
            text: t('PlannerView.conflict.question'),
            lines: hard.map(i => i.text),
            confirmText: t('PlannerView.conflict.allow'),
        })
        if (!ok) return false
        force = true
    }
    const payload = {
        id, oe_id,
        mechanic_id: mechanicId,
        dtstart: joinTs(date, startMinute),
        dtend: joinTs(date, end),
        minutes,
        force,
        category_label: t('PlannerView.categoryLabel'),
        expected_version: version || '',
    }
    saving.value = true
    try {
        let result = await planner.saveBlock(payload)
        let accepted = force   // hat der Benutzer eine Überschneidung bewusst zugelassen?
        if (!result.saved) {
            const ok = await ask({
                title: t('PlannerView.conflict.title'),
                text: t('PlannerView.conflict.question'),
                lines: (result.conflicts || []).map(c => serverIssue(c, mechanicId)),
                confirmText: t('PlannerView.conflict.allow'),
            })
            if (!ok) { await planner.reload(); return false }
            result = await planner.saveBlock({ ...payload, force: true })
            if (!result.saved) throw new Error(t('PlannerView.error.save'))
            accepted = true
        }
        await planner.reload()
        if (!accepted) warnIfDouble(result.saved)
        return true
    } catch (e) {
        if (e?.code === 'BLOCK_CHANGED') {
            // jemand anderes hat den Block inzwischen geändert oder ausgeplant: Stand neu holen
            toasts.warning(t('PlannerView.error.blockChanged'))
            blockDialog.open = false
            await planner.reload().catch(() => {})
        } else if (e?.code !== 'NO_PERMISSION') {   // NO_PERMISSION meldet der Watcher oben
            toasts.error(t('PlannerView.error.save'), { text: e?.message || '' })
        }
        return false
    } finally {
        saving.value = false
    }
}

/**
 * Zwei Planer haben gleichzeitig in dieselbe Lücke geplant: Der Server sah beim
 * Speichern noch keinen Konflikt, im frisch geladenen Plan liegt der Block aber
 * doppelt. Das meldet die Ansicht sofort — niemand hat diese Überschneidung zugelassen.
 */
function warnIfDouble(saved) {
    if (!saved?.id) return
    const info = planner.day(Number(saved.mechanic_id), splitTs(saved.dtstart).date)
    const mine = info.items.find(it => it.block.id === saved.id)
    if (!mine || !mine.clash) return
    const numbers = info.items
        .filter(o => o !== mine && !o.stale && o.from < mine.to && o.to > mine.from)
        .map(o => o.block.ordnumber)
    toasts.warning(t('PlannerView.conflict.nowDouble', { name: planner.employeeName(saved.mechanic_id), numbers: [...new Set(numbers)].join(', ') }))
}

/** Ablegen: Block verschieben oder Auftrag aus der offenen Liste einplanen */
async function handleDrop(payload, target) {
    if (!planner.can_plan || !target?.date) return
    if (payload.type === 'block') {
        const b = payload.block
        const s = splitTs(b.dtstart)
        const mechanicId = target.mechanicId ?? Number(b.mechanic_id)
        const startMinute = target.minute ?? s.min
        if (target.date === s.date && mechanicId === Number(b.mechanic_id) && startMinute === s.min) return
        const ok = await planBlock({ id: b.id, oe_id: b.oe_id, mechanicId, date: target.date, startMinute, minutes: Number(b.minutes), version: b.version })
        // Mechanikerwechsel bei einem begonnenen Auftrag: die erfasste Zeit wandert nicht mit (der Dialog sagt es vor dem Speichern)
        if (ok && mechanicId !== Number(b.mechanic_id) && Number(b.actual_minutes) > 0) {
            toasts.info(t('PlannerView.block.actualStays', { name: planner.employeeName(b.mechanic_id), time: fmtDuration(b.actual_minutes) }))
        }
        return
    }

    const o = payload.order
    const mechanicId = target.mechanicId ?? (o.mechanic_id ? Number(o.mechanic_id) : null)
    if (!mechanicId) {
        // Monat ohne vorbelegten Mechaniker: im Dialog wählen lassen
        openNewBlock({ oe_id: o.oe_id, date: target.date, minute: target.minute })
        return
    }
    const info = planner.day(mechanicId, target.date)
    const sched = info.sched
    const hasTarget = o.rest > 0   // Vorgabezeit aus den Arbeitsanweisungen
    let minutes = hasTarget ? o.rest : DEFAULT_PLAN_MINUTES
    let startMinute = target.minute
    if (startMinute === null || startMinute === undefined) {
        // Woche und Monat haben keine Uhrzeit: der erste Platz, in den der Block passt
        // (ein langer Auftrag höchstens mit einem Arbeitstag, der Rest bleibt offen)
        const busy = [...info.items.filter(i => !i.stale).map(i => [i.from, i.to]), ...info.away.map(a => [a.from, a.to])]
        startMinute = sched.off ? sched.start : firstFreeSlot(sched, busy, Math.min(minutes, Math.max(SNAP_MINUTES, sched.net)))
        if (startMinute === null) {
            // an diesem Tag ist kein Platz mehr frei: Uhrzeit von Hand wählen
            toasts.info(t('PlannerView.open.noSlot', { name: planner.employeeName(mechanicId) }))
            openNewBlock({ oe_id: o.oe_id, mechanicId, date: target.date, minute: sched.start })
            return
        }
    }
    // Was nicht mehr in den Arbeitstag passt, bleibt als Rest in der offenen Planung.
    // Ohne Vorgabezeit gibt es keinen Rest: der Block wird nur passend gekürzt.
    let rest = 0
    if (!sched.off && startMinute < sched.end) {
        const fits = planMinutes(startMinute, sched.end, sched.breaks)
        if (fits >= SNAP_MINUTES && minutes > fits) {
            if (hasTarget) rest = minutes - fits
            minutes = fits
        }
    }
    const ok = await planBlock({ oe_id: o.oe_id, mechanicId, date: target.date, startMinute, minutes })
    if (ok && rest > 0) {
        toasts.info(t('PlannerView.open.restLeft', { planned: fmtDuration(minutes), rest: fmtDuration(rest) }))
    }
}

/**
 * Dauer ändern an der Unterkante. Der Beginn bleibt der echte Blockanfang —
 * auch bei einem Block, der am Vortag begonnen hat (date ist der Tag der Kante).
 */
async function onResize({ block, date, endMinute }) {
    if (!planner.can_plan) return
    const s = splitTs(block.dtstart)
    const e = splitTs(block.dtend)
    const end = dayDiff(s.date, date) * 1440 + endMinute
    const before = dayDiff(s.date, e.date) * 1440 + e.min
    const sched = planner.scheduleOf(block.mechanic_id, s.date)
    const minutes = date === s.date
        ? Math.max(5, planMinutes(s.min, end, sched.off ? [] : sched.breaks))
        : Math.max(5, Number(block.minutes) + (end - before))
    await planBlock({ id: block.id, oe_id: block.oe_id, mechanicId: Number(block.mechanic_id), date: s.date, startMinute: s.min, minutes, endMinute: end, version: block.version })
}

async function unschedule(block) {
    if (!planner.can_plan) return
    const s = splitTs(block.dtstart)
    const ok = await ask({
        title: t('PlannerView.block.unscheduleTitle'),
        text: t('PlannerView.block.unscheduleText'),
        lines: [`${block.ordnumber} · ${block.customer_name || ''} · ${fromIso(s.date).toLocaleDateString(locale.value)} ${fmtTime(s.min)}`],
        confirmText: t('PlannerView.block.unschedule'),
        color: 'error',
        icon: 'mdi-calendar-remove',
    })
    if (!ok) return
    try {
        await planner.removeBlock(block.id, block.version)
        blockDialog.open = false
        await planner.reload()
    } catch (e) {
        if (e?.code === 'BLOCK_CHANGED' || e?.code === 'NOT_FOUND') {
            // inzwischen von jemand anderem geändert oder schon ausgeplant: nichts löschen, Stand neu holen
            toasts.warning(t('PlannerView.error.blockChanged'))
            blockDialog.open = false
            await planner.reload().catch(() => {})
        } else if (e?.code !== 'NO_PERMISSION') {
            toasts.error(t('PlannerView.error.save'), { text: e?.message || '' })
        }
    }
}

// ── Dialoge ────────────────────────────────────────────────────────────────
const blockDialog = reactive({ open: false, block: null, preset: null })
const absenceDialog = reactive({ open: false, absence: null, preset: null })
const scheduleDialog = reactive({ open: false, mechanic: null })

function openBlock(block) {
    blockDialog.block = block
    blockDialog.preset = null
    blockDialog.open = true
}

function openNewBlock({ oe_id = null, mechanicId = null, date = null, minute = null }) {
    if (!planner.can_plan) return
    const day = date || refDate.value
    const mech = mechanicId || (visibleMechanics.value.length === 1 ? visibleMechanics.value[0].id : null)
    let start = minute
    if (start === null && mech) {
        const info = planner.day(mech, day)
        start = firstFreeSlot(info.sched, [...info.items.filter(i => !i.stale).map(i => [i.from, i.to]), ...info.away.map(a => [a.from, a.to])], 60)
            ?? info.sched.start
    }
    blockDialog.block = null
    blockDialog.preset = { oe_id, mechanicId: mech, date: day, minute: start }
    blockDialog.open = true
}

async function onDialogSave(form) {
    if (!planner.can_plan) return
    const ok = await planBlock(form)
    if (ok) {
        blockDialog.open = false
        // dorthin springen, wo der Block jetzt steht
        if (form.date < range.value.from || form.date > range.value.to) refDate.value = form.date
    }
}

/** Vormerken: Mechaniker und Planzeit stehen fest, der Tag noch nicht */
async function onDialogReserve(form) {
    if (!planner.can_plan) return
    saving.value = true
    try {
        await planner.saveReservation({
            oe_id: form.oe_id,
            mechanic_id: form.mechanicId || 0,
            minutes: form.minutes || 0,
            description: form.description || '',
        })
        blockDialog.open = false
        showOpenList.value = true
        await planner.reload()
        toasts.success(t('PlannerView.block.reserved'))
    } catch (e) {
        if (e?.code !== 'NO_PERMISSION') toasts.error(t('PlannerView.error.save'), { text: e?.message || '' })
    } finally {
        saving.value = false
    }
}

function openAbsence(absence, preset = null) {
    if (!planner.can_plan) return
    absenceDialog.absence = absence
    absenceDialog.preset = preset || { mechanicId: visibleMechanics.value.length === 1 ? visibleMechanics.value[0].id : null, date: refDate.value }
    absenceDialog.open = true
}

function onAbsenceClick(absence) {
    if (!planner.can_plan) return
    if (absence.source === 'vacation' || !absence.id) {
        toasts.info(t('PlannerView.absence.vacationHint'))
        return
    }
    if (absence.recurring) {
        // ein Vorkommen eines Serientermins: die Serie gehört in den Kalender
        toasts.info(t('PlannerView.absence.recurringHint'))
        return
    }
    openAbsence(absence)
}

function openSchedule(mechanicId) {
    if (!planner.can_plan) return
    scheduleDialog.mechanic = mechanicId || (visibleMechanics.value.length === 1 ? visibleMechanics.value[0].id : null)
    scheduleDialog.open = true
}

function openOrder(oeId) {
    blockDialog.open = false
    router.push({ name: 'faktura-order-view', params: { id: oeId } })
}

// ── Sprünge zwischen den Ansichten ─────────────────────────────────────────
function openDay(date) {
    refDate.value = date
    viewMode.value = 'day'
}
function openWeek(date) {
    refDate.value = date
    viewMode.value = 'week'
}
function onColumnClick(col) {
    if (viewMode.value === 'day') {
        // Spaltenkopf eines Mechanikers: seine Woche
        selectedMechanicIds.value = [col.mechanicId]
        viewMode.value = 'week'
    } else {
        openDay(col.date)
    }
}
function onCellClick({ mechanicId, date }) {
    openNewBlock({ mechanicId, date })
}

// ── Anhänger beim Ziehen ───────────────────────────────────────────────────
const ghostTarget = computed(() => {
    const tg = dragState.target
    if (!tg) return t('PlannerView.drag.noTarget')
    const parts = [fromIso(tg.date).toLocaleDateString(locale.value, { weekday: 'short', day: '2-digit', month: '2-digit' })]
    if (tg.minute !== null) parts.push(fmtTime(tg.minute))
    if (tg.mechanicId) parts.push(planner.employeeName(tg.mechanicId))
    return '→ ' + parts.join(' · ')
})
</script>

<style scoped>
.planner {
    padding: var(--oserp-page-pad);
}
.planner__bar {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: var(--oserp-gap);
    margin-bottom: var(--oserp-gap);
}
.planner__nav {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-xs);
}
.planner__date {
    position: relative;
    display: inline-flex;
    align-items: center;
    padding: var(--oserp-gap-xs) var(--oserp-gap-sm);
    border-radius: var(--oserp-radius-sm);
    cursor: pointer;
}
@media (hover: hover) { .planner__date:hover { background: var(--oserp-primary-faint); } }
.planner__date-label { font-weight: 600; white-space: nowrap; }
/* Das Datumsfeld liegt unsichtbar über der Beschriftung: ein Klick öffnet den Kalender des Browsers */
.planner__date-input {
    position: absolute;
    inset: 0;
    width: 100%;
    opacity: 0;
    cursor: pointer;
}
.planner__date-input::-webkit-calendar-picker-indicator {
    position: absolute;
    inset: 0;
    width: 100%;
    height: 100%;
    cursor: pointer;
}
.planner__dot {
    display: inline-block;
    width: 10px;
    height: 10px;
    margin-right: 6px;
    border-radius: 50%;
    flex: 0 0 auto;
}
.planner__mechanics {
    flex: 0 1 260px;
    min-width: 200px;
}
.planner__more { margin-left: var(--oserp-gap-xs); color: var(--oserp-text-muted); font-size: 0.8rem; }
.planner__total { min-width: 190px; }
.planner__total-label { font-size: 0.72rem; color: var(--oserp-text-muted); }
.planner__layout {
    display: grid;
    grid-template-columns: minmax(0, 1fr);
    gap: var(--oserp-gap);
    align-items: start;
}
.planner__layout--list { grid-template-columns: 280px minmax(0, 1fr); }
.planner__main { min-width: 0; }
.planner__empty {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-xs);
    padding: var(--oserp-gap-xl);
    text-align: center;
    color: var(--oserp-text-muted);
    border: 1px dashed var(--oserp-border);
    border-radius: var(--oserp-radius);
}
.planner__confirm-list { padding-left: var(--oserp-gap-xl); }
@media (max-width: 960px) {
    .planner__layout--list { grid-template-columns: minmax(0, 1fr); }
}
</style>

<style>
/* Nur Ansicht: nichts wirkt ziehbar oder anklickbar zum Anlegen */
.planner--readonly .ptg__col[data-plan-drop],
.planner--readonly .pwb__cell[data-plan-drop] { cursor: default; }
.planner--readonly .ptg__block[class],
.planner--readonly .pwb__chip[class],
.planner--readonly .pmg__chip[class] { cursor: pointer; }
.planner--readonly .pol__item[class] { cursor: default; }
/* Während des Ziehens: nichts markieren, überall der Greif-Zeiger */
body.planner-dragging,
body.planner-dragging * {
    user-select: none !important;
    cursor: grabbing !important;
}
.planner-ghost {
    position: fixed;
    z-index: 3000;
    max-width: 320px;
    padding: var(--oserp-gap-xs) var(--oserp-gap-sm);
    border-radius: var(--oserp-radius-sm);
    background: var(--oserp-primary);
    color: var(--oserp-on-primary);
    font-size: 0.8rem;
    line-height: 1.35;
    box-shadow: 0 4px 14px rgba(0, 0, 0, 0.3);
    pointer-events: none;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
}
.planner-ghost__target { opacity: 0.85; font-variant-numeric: tabular-nums; }
</style>
