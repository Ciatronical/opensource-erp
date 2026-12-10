// src/features/lxcars/stores/planner.store.js
//
// Werkstattplaner: Daten des sichtbaren Zeitraums und alles, was sich daraus
// ableitet (Arbeitszeit, Abwesenheit, Kapazität und Auslastung je Mechaniker
// und Tag). Die Ansichten (Tag, Woche, Monat, Auswertung) lesen nur von hier.
//
// Mechaniker, Mitarbeiter und die Firmen-Arbeitszeit kommen aus dem
// oserpStore — sie werden nicht noch einmal abgerufen.

import { defineStore } from 'pinia'
import { ref, computed } from 'vue'
import axios from 'axios'
import { ApiError } from '@/core/utils/error.js'
import { oserpStore } from '@/core/stores/oserp.store.js'
import {
    companySchedule, daySchedule, absenceIntervals, capacityMinutes, blockOnDay, planMinutes,
    layoutLanes, utilization, utilizationLevel, dayLoad, addDays, mergeIntervals, splitTs,
    firstFreeSlot, isoDate, SNAP_MINUTES,
} from '@/features/lxcars/utils/plannerTime.js'
import { groupMechanicIds as mechanicGroupIds, baseMechanicIds, assignMechanicColors } from '@/features/lxcars/utils/plannerMechanics.js'

async function call(action, payload = {}) {
    const response = await axios.post('/api/lxcars/', { action, ...payload })
    if (!response.data.success) {
        if (response.data.text === 'NO_PERMISSION') {
            // Recht inzwischen entzogen oder Oberfläche veraltet: Ansicht auf „nur lesen" stellen
            const store = plannerStore()
            store.can_plan = false
            store.permission_denied++
        }
        const detail = typeof response.data.payload === 'string' ? response.data.payload : response.data.text
        throw new ApiError('ApiError', response.data.text, detail || action)
    }
    return response.data
}

export const plannerStore = defineStore('lxcarsPlannerStore', () => {
    const oserp = oserpStore()

    const loading = ref(false)
    const loaded = ref(false)
    const range = ref({ from: null, to: null })
    const blocks = ref([])
    const orders = ref([])
    const absences = ref([])
    // Ist-Zeit von Mechanikern ohne Block am Auftrag (etwa nach einem Mechanikerwechsel): { oe_id, mechanic_id, actual_minutes }
    const unplanned = ref([])
    const schedules = ref({})          // employee_id -> { days: [7] }
    const workHours = ref({})          // employee_id -> [7 Sollstunden]
    const colors = ref({})             // employee_id -> '#RRGGBB' (nur hinterlegte Farben)
    const categories = ref([])         // Kalenderkategorien { id, label, color }
    const absenceCategoryIds = ref([])
    const plannerCategoryId = ref(null)
    const holidays = ref({})           // ISO-Datum -> Name
    // Darf der Benutzer planen? Entscheidet allein der Server (getWorkshopPlan → permissions.plan);
    // bis zur ersten Antwort true — geschrieben wird ohnehin nur, wenn der Server es erlaubt
    const can_plan = ref(true)
    // zählt, wie oft der Server ein Schreiben mit NO_PERMISSION abgelehnt hat (die Ansicht meldet es und lädt neu)
    const permission_denied = ref(0)
    const holidayLoads = new Map()     // Jahr -> Promise des Ladevorgangs
    let loadToken = 0

    // ── aus dem oserpStore ────────────────────────────────────────────────
    const defaults = computed(() => oserp.session?.company_config?.defaults_oserp || {})
    const employees = computed(() => oserp.session?.company_config?.employees || [])
    const company = computed(() => companySchedule(defaults.value))

    /** Mitglieder der Mechaniker-Gruppe (Firmenkonfiguration → LxCars → Mechaniker-Modus) */
    const groupMechanicIds = computed(() => mechanicGroupIds(oserp.session))
    const mechanicGroupConfigured = computed(() => groupMechanicIds.value !== null)
    /** Gruppe ist eingestellt, aber nicht (mehr) vorhanden — der Planer zeigt dann alle Mitarbeiter */
    const mechanicGroupMissing = computed(() => !!parseInt(defaults.value.lxcars_employee_group) && groupMechanicIds.value === null)

    function employeeName(id) {
        const e = employees.value.find(x => Number(x.id) === Number(id))
        return e ? (e.name || e.login || '#' + id) : '#' + id
    }

    /**
     * Mechaniker = Mitglieder der Mechaniker-Gruppe; ohne Gruppe alle
     * Mitarbeiter mit Anmeldung. Wer im Zeitraum einen Block hat, erscheint
     * immer — sonst verschwände geplante Arbeit mit dem Austritt aus der Gruppe.
     */
    const mechanics = computed(() => {
        const base = baseMechanicIds(oserp.session)
        const ids = new Set(base)
        for (const b of blocks.value) ids.add(Number(b.mechanic_id))
        const assigned = assignMechanicColors(base, colors.value, [...ids])
        return [...ids]
            .map(id => ({ id, name: employeeName(id), color: assigned[id].color, ownColor: assigned[id].own }))
            .sort((a, b) => a.name.localeCompare(b.name))
    })
    const mechanicColors = computed(() => Object.fromEntries(mechanics.value.map(m => [m.id, m.color])))

    /** Farbe eines Mechanikers (hinterlegt oder aus der Palette) */
    function colorOf(mechanicId) {
        return mechanicColors.value[Number(mechanicId)] || null
    }

    // ── Arbeitszeit, Abwesenheit, Auslastung ──────────────────────────────
    function scheduleOf(mechanicId, date) {
        return daySchedule(date, {
            company: company.value,
            schedule: schedules.value[mechanicId],
            hours: workHours.value[mechanicId],
            holiday: holidays.value[date],
        })
    }

    /**
     * Tagesbild eines Mechanikers: Arbeitszeit, Abwesenheiten, Blöcke mit Lage
     * und Konflikten, Kapazität und Auslastung.
     */
    function buildDay(mechanicId, date, data = null) {
        // data: anderer Zeitraum als der angezeigte (Suche nach freiem Platz)
        const src = data || { blocks: blocks.value, absences: absences.value }
        const sched = scheduleOf(mechanicId, date)
        const away = absenceIntervals(src.absences, mechanicId, date, sched)
        const awayMerged = mergeIntervals(away.map(a => [a.from, a.to]))
        const now = Date.now()
        const items = []
        for (const b of src.blocks) {
            if (Number(b.mechanic_id) !== Number(mechanicId)) continue
            const part = blockOnDay(b, date)
            if (!part) continue
            // Auftrag schon abgeschlossen, Block liegt aber noch in der Zukunft:
            // der Platz ist wieder frei — sichtbar, aber ohne Belegung und Konflikt
            const stale = !!b.closed && new Date(String(b.dtstart).replace(' ', 'T')).getTime() > now
            items.push({ block: b, from: part.from, to: part.to, stale, isEnd: splitTs(b.dtend).date === date })
        }
        layoutLanes(items)
        for (const it of items) {
            it.clash = !it.stale && items.some(o => o !== it && !o.stale && o.from < it.to && o.to > it.from)
            it.planned = it.stale ? 0 : planMinutes(it.from, it.to, sched.off ? [] : sched.breaks)
            it.absent = !it.stale && awayMerged.some(a => a[0] < it.to && a[1] > it.from)
            it.outside = !it.stale && (sched.off || it.from < sched.start || it.to > sched.end)
        }
        // Auslastung nach der Regel in dayLoad (nicht die Summe der it.planned)
        const load = dayLoad(sched, away, items)
        const capacity = capacityMinutes(sched, away)
        const pct = utilization(load.planned, capacity)
        return { mechanicId, date, sched, away, items, ...load, capacity, pct, level: utilizationLevel(pct, load.over) }
    }

    const dates = computed(() => {
        const out = []
        if (!range.value.from || !range.value.to) return out
        for (let d = range.value.from; d <= range.value.to; d = addDays(d, 1)) out.push(d)
        return out
    })

    /** Alle Tagesbilder des Zeitraums: Schlüssel „Mechaniker|Datum" */
    const days = computed(() => {
        const map = new Map()
        for (const m of mechanics.value) {
            for (const d of dates.value) map.set(m.id + '|' + d, buildDay(m.id, d))
        }
        return map
    })

    function day(mechanicId, date) {
        return days.value.get(mechanicId + '|' + date) || buildDay(mechanicId, date)
    }

    /** Auslastung über mehrere Mechaniker und Tage */
    function totals(mechanicIds, dateList) {
        const sum = { planned: 0, capacity: 0, outside: 0, absent: 0, double: 0, over: 0 }
        let count = 0
        let clashes = 0
        for (const id of mechanicIds) {
            for (const d of dateList) {
                const info = day(id, d)
                for (const key in sum) sum[key] += info[key]
                count += info.items.filter(i => !i.stale).length
                clashes += info.items.filter(i => i.clash || i.absent).length
            }
        }
        // Prozent einmal am Ende aus den Summen, nie gemittelt
        const pct = utilization(sum.planned, sum.capacity)
        return { ...sum, pct, level: utilizationLevel(pct, sum.over), count, clashes }
    }

    /** Auftrag um die noch einzuplanende Zeit (rest) ergänzen; partial = hat schon einen Block */
    function withRest(o) {
        const planned = Number(o.planned_minutes) || 0
        const scheduled = Number(o.scheduled_minutes) || 0
        const partial = Number(o.block_count) > 0
        return { ...o, rest: partial ? Math.max(0, planned - scheduled) : planned, partial }
    }

    /** Alle geladenen offenen Aufträge — auch die schon ganz eingeplanten (für einen weiteren Block) */
    const allOrders = computed(() => orders.value.map(withRest))

    /**
     * Offene Planungsliste: offene Aufträge ohne Block, dazu teilweise
     * eingeplante (Vorgabezeit der Anweisungen größer als die eingeplante Zeit).
     */
    const openOrders = computed(() => allOrders.value.filter(o => !o.partial || o.rest > 0))

    const absenceCategories = computed(() =>
        categories.value.filter(c => absenceCategoryIds.value.includes(Number(c.id))))

    function categoryOf(id) {
        return categories.value.find(c => Number(c.id) === Number(id)) || null
    }

    // ── Laden ─────────────────────────────────────────────────────────────
    function loadHolidayYear(year) {
        // je Jahr ein Ladevorgang; wer gleichzeitig dasselbe Jahr braucht, wartet auf denselben
        if (!holidayLoads.has(year)) {
            holidayLoads.set(year, axios.post('/api/calendar/', { action: 'getPublicHolidays', year })
                .then((r) => {
                    const add = {}
                    for (const h of (r.data?.payload?.holidays || [])) add[h.date] = h.name
                    holidays.value = { ...holidays.value, ...add }
                })
                .catch(() => { holidayLoads.delete(year) }))   // beim nächsten Laden erneut versuchen
        }
        return holidayLoads.get(year)
    }
    async function loadHolidays(from, to) {
        const years = new Set([Number(from.slice(0, 4)), Number(to.slice(0, 4))])
        await Promise.all([...years].map(loadHolidayYear))
    }

    // Auftrag, aus dem heraus der Planer geöffnet wurde: steht immer in der offenen Liste
    const focusOrder = ref(null)
    function setFocusOrder(id) { focusOrder.value = Number(id) || null }

    /** @returns {Promise<string|null>} Datum des ersten Blocks des Auftrags aus setFocusOrder */
    async function load(from, to) {
        const token = ++loadToken
        range.value = { from, to }
        loading.value = true
        try {
            const [res] = await Promise.all([
                call('getWorkshopPlan', { date_from: from, date_to: to, oe_id: focusOrder.value || 0 }),
                loadHolidays(from, to),
            ])
            if (token !== loadToken) return null   // inzwischen wurde ein anderer Zeitraum angefordert
            const r = res.payload?.result || {}
            // fehlt permissions (unbekannt), bleibt der bisherige Stand; der Server prüft jedes Schreiben selbst
            if (typeof r.permissions?.plan === 'boolean') can_plan.value = r.permissions.plan
            blocks.value = r.blocks || []
            orders.value = r.orders || []
            absences.value = r.absences || []
            unplanned.value = r.unplanned || []
            const parsed = {}
            for (const [id, text] of Object.entries(r.schedules || {})) {
                try { parsed[id] = typeof text === 'string' ? JSON.parse(text) : text } catch (e) { /* unlesbares Modell = Firmenstandard */ }
            }
            schedules.value = parsed
            workHours.value = r.work_hours || {}
            colors.value = r.colors && !Array.isArray(r.colors) ? r.colors : {}   // leer kommt als [] an
            categories.value = r.categories || []
            absenceCategoryIds.value = (r.absence_categories || []).map(Number)
            plannerCategoryId.value = r.planner_category || null
            loaded.value = true
            return r.focus_date || null
        } finally {
            if (token === loadToken) loading.value = false
        }
    }

    /**
     * Nächster freier Platz für eine Planzeit: der früheste Tag ab `from`, an
     * dem der Block bei einem der Mechaniker ganz in die Arbeitszeit passt —
     * ohne Überschneidung mit Blöcken und Abwesenheiten. Eine Planzeit über
     * einen Arbeitstag hinaus sucht einen ganz freien Tag. Gesucht wird in
     * Abschnitten von vier Wochen, höchstens zwölf Wochen weit.
     *
     * @returns {Promise<{date, mechanicId, minute}|null>}
     */
    async function findFreeSlot({ mechanicIds, from, minutes, excludeBlockId = null }) {
        const now = new Date()
        const today = isoDate(now)
        const start = from && from > today ? from : today
        const nowMinute = Math.ceil((now.getHours() * 60 + now.getMinutes()) / SNAP_MINUTES) * SNAP_MINUTES
        for (let w = 0; w < 3; w++) {
            const a = addDays(start, w * 28)
            const b = addDays(a, 27)
            const [res] = await Promise.all([
                call('getWorkshopPlan', { date_from: a, date_to: b, oe_id: 0 }),
                loadHolidays(a, b),
            ])
            const r = res.payload?.result || {}
            const data = {
                blocks: (r.blocks || []).filter(x => Number(x.id) !== Number(excludeBlockId)),
                absences: r.absences || [],
            }
            for (let d = a; d <= b; d = addDays(d, 1)) {
                let best = null
                for (const id of mechanicIds) {
                    const info = buildDay(id, d, data)
                    if (info.sched.off || info.sched.net <= 0) continue
                    const busy = [...info.items.filter(i => !i.stale).map(i => [i.from, i.to]), ...info.away.map(x => [x.from, x.to])]
                    if (d === today) busy.push([0, nowMinute])   // heute nicht in der Vergangenheit
                    const minute = firstFreeSlot(info.sched, busy, Math.min(minutes, info.sched.net))
                    if (minute !== null && (!best || minute < best.minute)) best = { date: d, mechanicId: Number(id), minute }
                }
                if (best) return best
            }
        }
        return null
    }

    function reload() {
        if (!range.value.from) return Promise.resolve()
        return load(range.value.from, range.value.to)
    }

    // ── Schreiben ─────────────────────────────────────────────────────────
    /**
     * Block anlegen oder ändern. Antwort: { saved, conflicts } — saved ist
     * null, wenn der Server wegen einer Überschneidung nichts gespeichert hat.
     */
    async function saveBlock(payload) {
        const res = await call('saveWorkshopPlanBlock', payload)
        const result = res.payload?.result || {}
        if (result.planner_category) plannerCategoryId.value = result.planner_category
        return result
    }

    /**
     * Auftrag vormerken: Mechaniker und Planzeit ohne Termin (stehen an den
     * Arbeitsanweisungen, der Auftrag bleibt in der offenen Planung).
     */
    async function saveReservation(payload) {
        const res = await call('saveWorkshopPlanReservation', payload)
        return res.payload?.result || {}
    }

    /** Offene Aufträge suchen, die nicht in der offenen Planung stehen (für den Dialog) */
    async function searchOrders(q) {
        const res = await call('searchWorkshopPlanOrders', { q })
        return (res.payload?.orders || []).map(withRest)
    }

    /** version: Stand des Blocks, den die Ansicht kennt — ist er inzwischen neuer, lehnt der Server ab (BLOCK_CHANGED) */
    async function removeBlock(id, version = null) {
        await call('deleteWorkshopPlanBlock', { id, expected_version: version || '' })
        blocks.value = blocks.value.filter(b => b.id !== id)
    }

    /** @returns {Promise<{history: Array, available: boolean}>} available = false: die Firmen-DB führt kein Änderungsprotokoll */
    async function loadHistory(oeId) {
        const res = await call('getWorkshopPlanHistory', { oe_id: oeId })
        return { history: res.payload?.history || [], available: res.payload?.available !== false }
    }

    /**
     * Änderungsprotokoll eines Mechanikers: kind 'absence' (Abwesenheiten, mit id nur eine) oder 'schedule' (Arbeitszeiten).
     * @returns {Promise<{history: Array, available: boolean}>}
     */
    async function loadChanges(kind, mechanicId, id = 0) {
        const res = await call('getWorkshopPlanChanges', { kind, mechanic_id: mechanicId || 0, id: id || 0 })
        return { history: res.payload?.history || [], available: res.payload?.available !== false }
    }

    async function saveAbsence(payload) {
        const res = await call('saveWorkshopAbsence', payload)
        const list = String(res.payload?.result?.absence_categories || '')
        if (list) setLocalAbsenceCategories(list.split(',').map(Number).filter(Boolean))
        return res.payload?.result
    }

    async function removeAbsence(id) {
        await call('deleteWorkshopAbsence', { id })
        absences.value = absences.value.filter(a => a.id !== id)
    }

    async function saveSchedule(mechanicId, schedule, hours, color) {
        const data = { mechanic_id: mechanicId, schedule, hours }
        // undefined = Farbe nicht anfassen, '' = wieder automatisch
        if (color !== undefined) data.color = color || ''
        const res = await call('saveMechanicSchedule', data)
        if (color !== undefined) {
            const nextColors = { ...colors.value }
            if (res.payload?.color) nextColors[mechanicId] = res.payload.color
            else delete nextColors[mechanicId]
            colors.value = nextColors
        }
        const next = { ...schedules.value }
        if (res.payload?.schedule) next[mechanicId] = res.payload.schedule
        else delete next[mechanicId]
        schedules.value = next
        workHours.value = { ...workHours.value, [mechanicId]: hours }
    }

    function setLocalAbsenceCategories(ids) {
        absenceCategoryIds.value = ids
        if (oserp.session?.company_config?.defaults_oserp) {
            oserp.session.company_config.defaults_oserp.lxcars_planner_absence_categories = ids.join(',')
        }
    }

    /**
     * Welche Kalenderkategorien als Abwesenheit zählen — ein Wert in
     * defaults_oserp, gespeichert über das vorhandene saveDefaults.
     */
    async function setAbsenceCategories(ids) {
        const value = ids.join(',')
        const r = await axios.post('/api/oserp_config/', { action: 'saveDefaults', crmData: { lxcars_planner_absence_categories: value } })
        if (!r.data.success) throw new ApiError('ApiError', r.data.text, 'saveDefaults')
        setLocalAbsenceCategories(ids)
    }

    return {
        can_plan, permission_denied, loading, loaded, range, blocks, orders, absences, unplanned, schedules, workHours, categories, holidays,
        absenceCategoryIds, absenceCategories, plannerCategoryId,
        company, employees, mechanics, mechanicGroupConfigured, mechanicGroupMissing, allOrders, openOrders, dates,
        employeeName, colorOf, scheduleOf, day, totals, categoryOf,
        load, reload, findFreeSlot, setFocusOrder, saveBlock, saveReservation, searchOrders, removeBlock, loadHistory, loadChanges,
        saveAbsence, removeAbsence, saveSchedule, setAbsenceCategories,
    }
})
