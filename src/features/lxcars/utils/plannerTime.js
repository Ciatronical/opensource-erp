// src/features/lxcars/utils/plannerTime.js
//
// Zeitrechnung des Werkstattplaners — reine Funktionen ohne Vue, damit sie
// überall gleich rechnen (Raster, Wochenübersicht, Monat, Auswertung, Dialoge).
//
// Einheiten: Tageszeiten sind Minuten seit Mitternacht (480 = 08:00),
// Intervalle [von, bis) halboffen. Wochentage laufen Mo = 0 … So = 6, wie in
// hr_work_hours und im Arbeitszeitmodell (employee_config_oserp.lxcars_work_schedule).

export const SNAP_MINUTES = 15
export const DEFAULT_PLAN_MINUTES = 60

// ── Uhrzeit, Dauer, Datum ──────────────────────────────────────────────────

/** „08:30" → 510; ungültig (auch Minuten über 59) → null */
export function toMin(text) {
    const m = String(text ?? '').trim().match(/^(\d{1,2}):(\d{2})/)
    if (!m || parseInt(m[2]) > 59) return null
    const v = parseInt(m[1]) * 60 + parseInt(m[2])
    return v >= 0 && v <= 1440 ? v : null
}

/** 510 → „08:30" */
export function fmtTime(min) {
    const v = Math.max(0, Math.min(1440, Math.round(min)))
    return String(Math.floor(v / 60)).padStart(2, '0') + ':' + String(v % 60).padStart(2, '0')
}

/** 150 → „2:30" (Stunden:Minuten, auch negativ: „−0:20") */
export function fmtDuration(min) {
    const v = Math.round(Number(min) || 0)
    const a = Math.abs(v)
    return (v < 0 ? '−' : '') + Math.floor(a / 60) + ':' + String(a % 60).padStart(2, '0')
}

/**
 * Eingabe einer Dauer in Minuten: „2:30" (h:mm), „2,5" oder „2.5" (Stunden),
 * „150m"/„150 min" (Minuten). Eine blanke ganze Zahl über 12 gilt als
 * Minuten — wer „90" tippt, meint anderthalb Stunden und keine 90.
 * Leer oder ungültig → null.
 */
export function parseDuration(input) {
    const text = String(input ?? '').trim().toLowerCase()
    if (!text) return null
    let m = text.match(/^(\d{1,3}):(\d{1,2})$/)
    if (m) return parseInt(m[1]) * 60 + parseInt(m[2])
    m = text.match(/^(\d+)\s*(m|min)\.?$/)
    if (m) return parseInt(m[1])
    m = text.match(/^(\d+)$/)
    if (m && parseInt(m[1]) > 12) return parseInt(m[1])
    m = text.match(/^(\d+(?:[.,]\d+)?)\s*(h|std\.?)?$/)
    if (m) return Math.round(parseFloat(m[1].replace(',', '.')) * 60)
    return null
}

/** Date → „2026-12-08" (lokal, ohne Zeitzonenverschiebung) */
export function isoDate(d) {
    return d.getFullYear() + '-' + String(d.getMonth() + 1).padStart(2, '0') + '-' + String(d.getDate()).padStart(2, '0')
}

/** „2026-12-08" → Date (lokal, Mitternacht) */
export function fromIso(iso) {
    const [y, m, d] = String(iso).slice(0, 10).split('-').map(Number)
    return new Date(y, (m || 1) - 1, d || 1)
}

export function addDays(iso, n) {
    const d = fromIso(iso)
    d.setDate(d.getDate() + n)
    return isoDate(d)
}

/** Mo = 0 … So = 6 */
export function weekdayIndex(iso) {
    return (fromIso(iso).getDay() + 6) % 7
}

/** Montag der Woche */
export function weekStart(iso) {
    return addDays(iso, -weekdayIndex(iso))
}

/** ISO-Kalenderwoche */
export function isoWeek(iso) {
    const d = fromIso(iso)
    d.setDate(d.getDate() + 3 - ((d.getDay() + 6) % 7))
    const first = new Date(d.getFullYear(), 0, 4)
    return 1 + Math.round(((d - first) / 86400000 - 3 + ((first.getDay() + 6) % 7)) / 7)
}

/** Zeitstempel der Datenbank („2026-12-08T08:00:00" oder mit Leerzeichen) → { date, min } */
export function splitTs(ts) {
    const text = String(ts ?? '')
    return { date: text.slice(0, 10), min: toMin(text.slice(11, 16)) ?? 0 }
}

/** Datum + Minute → „2026-12-08 08:00" (Minute ≥ 1440 läuft in den Folgetag) */
export function joinTs(date, min) {
    const days = Math.floor(min / 1440)
    return (days ? addDays(date, days) : date) + ' ' + fmtTime(min - days * 1440)
}

// ── Intervalle ─────────────────────────────────────────────────────────────

/**
 * Prüft einen Pausentext („10:00-10:30, 13:00-13:30") und trennt Erkanntes von Fehlern.
 * Leerer Text = keine Pause (gültig). Keine automatische Korrektur.
 *
 * @returns {{ breaks: number[][], errors: {text: string, reason: string}[] }}
 *   breaks: lesbare Pausen [von, bis] in Minuten, nach Beginn sortiert (auch bei Fehlern in anderen Teilen)
 *   errors: nicht erkannte Teile; reason = 'format' (nicht lesbar), 'time' (ungültige Uhrzeit),
 *           'order' (Ende nicht nach Beginn), 'overlap' (überschneidet eine frühere Pause; bleibt in breaks)
 */
export function checkBreaks(text) {
    const breaks = []
    const errors = []
    const raw = String(text ?? '')
    for (const part of raw.split(',')) {
        const t = part.trim()
        if (!t) continue
        const m = t.match(/^(\d{1,2}:\d{2})\s*[-–]\s*(\d{1,2}:\d{2})$/)
        if (!m) { errors.push({ text: t, reason: 'format' }); continue }
        const a = toMin(m[1])
        const b = toMin(m[2])
        if (a === null || b === null) { errors.push({ text: t, reason: 'time' }); continue }
        if (b <= a) { errors.push({ text: t, reason: 'order' }); continue }
        breaks.push({ text: t, a, b })
    }
    breaks.sort((x, y) => x.a - y.a)
    // Überschneidung: gemeldet, die Pause bleibt aber in breaks (parseBreaks verwarf sie auch nie)
    let reach = -1
    for (const br of breaks) {
        if (br.a < reach) errors.push({ text: br.text, reason: 'overlap' })
        reach = Math.max(reach, br.b)
    }
    return { breaks: breaks.map(x => [x.a, x.b]), errors }
}

/** „10:00-10:30, 13:00-13:30" → [[600, 630], [780, 810]] (sortiert, gültige; nicht Erkanntes wird ausgelassen) */
export function parseBreaks(text) {
    return checkBreaks(text).breaks
}

/** Länge der Überlappung zweier Intervalle */
export function overlap(a0, a1, b0, b1) {
    return Math.max(0, Math.min(a1, b1) - Math.max(a0, b0))
}

/** Überlappung eines Intervalls mit einer Liste von Intervallen (die sich nicht überschneiden) */
function overlapSum(a0, a1, list) {
    let sum = 0
    for (const [b0, b1] of list) sum += overlap(a0, a1, b0, b1)
    return sum
}

/** Vereinigt überlappende Intervalle */
export function mergeIntervals(list) {
    const sorted = list.filter(i => i[1] > i[0]).map(i => [i[0], i[1]]).sort((a, b) => a[0] - b[0])
    const out = []
    for (const cur of sorted) {
        const last = out[out.length - 1]
        if (last && cur[0] <= last[1]) last[1] = Math.max(last[1], cur[1])
        else out.push(cur)
    }
    return out
}

// ── Arbeitszeit ────────────────────────────────────────────────────────────

/**
 * Firmenstandard aus der LxCars-Konfiguration (Arbeitsbeginn, -ende, Pausen):
 * Montag bis Freitag, Samstag und Sonntag frei.
 */
export function companySchedule(defaults) {
    const start = toMin(defaults?.lxcars_arbeitsbeginn) ?? 480
    const end = toMin(defaults?.lxcars_arbeitsende) ?? 1020
    // Pausen vereinigt: überlappend eingetragene Pausen dürfen nicht doppelt abgezogen werden
    return { start, end: end > start ? end : start + 540, breaks: mergeIntervals(parseBreaks(defaults?.lxcars_pausen)) }
}

function netOf(start, end, breaks) {
    return Math.max(0, end - start - overlapSum(start, end, breaks))
}

/**
 * Arbeitszeit eines Mechanikers an einem Tag.
 *
 * Reihenfolge: Feiertag → frei. Eigenes Modell für den Wochentag (Beginn, Ende,
 * Pausen oder „frei"). Sonst die Sollstunden aus hr_work_hours (0 = frei,
 * Stunden = Firmenbeginn plus so viele Nettostunden). Sonst Firmenstandard.
 *
 * @param {string} date ISO-Datum
 * @param {object} ctx  { company, schedule (Modell des Mechanikers), hours (7 Sollstunden), holiday }
 * @returns {{ off: boolean, start: number, end: number, breaks: number[][], net: number, own: boolean, holiday: string|null }}
 */
export function daySchedule(date, ctx) {
    const { company, schedule, hours, holiday } = ctx
    const wd = weekdayIndex(date)
    const offDay = { off: true, start: company.start, end: company.end, breaks: [], net: 0, own: false, holiday: holiday || null }
    if (holiday) return offDay

    const own = schedule?.days?.[wd]
    if (own) {
        if (own.off) return { ...offDay, own: true }
        const start = toMin(own.start)
        const end = toMin(own.end)
        if (start !== null && end !== null && end > start) {
            const breaks = mergeIntervals(parseBreaks(own.breaks)).filter(b => b[0] < end && b[1] > start)
            return { off: false, start, end, breaks, net: netOf(start, end, breaks), own: true, holiday: null }
        }
    }

    const h = hours?.[wd]
    if (h !== null && h !== undefined && h !== '') {
        const want = Math.round(Number(h) * 60)
        if (!(want > 0)) return { ...offDay, own: true }
        const end = Math.min(1440, blockEnd(company.start, want, company.breaks))
        const breaks = company.breaks.filter(b => b[0] < end && b[1] > company.start)
        return { off: false, start: company.start, end, breaks, net: netOf(company.start, end, breaks), own: true, holiday: null }
    }

    if (wd >= 5) return offDay
    return {
        off: false, start: company.start, end: company.end, breaks: company.breaks,
        net: netOf(company.start, company.end, company.breaks), own: false, holiday: null,
    }
}

/**
 * Ende eines Blocks: Beginn + Planzeit, Pausen werden übersprungen
 * (4 Stunden ab 10:00 mit Pause 12:00–12:30 enden um 14:30).
 */
export function blockEnd(startMin, planMinutes, breaks) {
    let end = startMin + Math.max(0, planMinutes)
    for (const [b0, b1] of breaks) {
        if (b1 <= startMin) continue          // Pause liegt davor
        if (b0 >= end) break                  // Pause liegt dahinter
        end += b1 - Math.max(b0, startMin)    // (Rest der) Pause anhängen
    }
    return end
}

/** Planzeit eines Blocks: Länge ohne die enthaltenen Pausen */
export function planMinutes(startMin, endMin, breaks) {
    return Math.max(0, endMin - startMin - overlapSum(startMin, endMin, breaks))
}

// ── Abwesenheiten und Kapazität ────────────────────────────────────────────

/**
 * Abwesenheiten eines Mechanikers an einem Tag als Minuten-Intervalle.
 * Halber Urlaubstag: die zweite Hälfte der Arbeitszeit gilt als frei.
 */
export function absenceIntervals(absences, mechanicId, date, sched) {
    const dayStart = fromIso(date).getTime()
    const out = []
    for (const a of absences) {
        if (Number(a.mechanic_id) !== Number(mechanicId)) continue
        const s = splitTs(a.dtstart)
        const e = splitTs(a.dtend)
        const from = Math.round((fromIso(s.date).getTime() - dayStart) / 60000) + s.min
        const to = Math.round((fromIso(e.date).getTime() - dayStart) / 60000) + e.min
        let a0 = Math.max(0, from)
        const a1 = Math.min(1440, to)
        if (a1 <= a0) continue
        if (a.half_day && sched && !sched.off) a0 = Math.max(a0, Math.round((sched.start + sched.end) / 2))
        out.push({ from: a0, to: a1, absence: a })
    }
    return out
}

/** Verfügbare Arbeitsminuten: Nettoarbeitszeit abzüglich Abwesenheit */
export function capacityMinutes(sched, absIntervals) {
    if (sched.off) return 0
    const work = workIntervals(sched)
    const away = mergeIntervals(absIntervals.map(a => [a.from, a.to]))
    let cap = 0
    for (const [w0, w1] of work) cap += (w1 - w0) - overlapSum(w0, w1, away)
    return Math.max(0, cap)
}

/** Arbeitsintervalle eines Tages (Arbeitszeit ohne Pausen) */
export function workIntervals(sched) {
    if (sched.off) return []
    const out = []
    let cursor = sched.start
    for (const [b0, b1] of sched.breaks) {
        if (b0 > cursor) out.push([cursor, Math.min(b0, sched.end)])
        cursor = Math.max(cursor, b1)
    }
    if (cursor < sched.end) out.push([cursor, sched.end])
    return out.filter(i => i[1] > i[0])
}

/**
 * Auslastung in Prozent, höchstens 100. Ohne Kapazität gibt es keinen Prozentwert (null);
 * Mehrbelegung steht dann in over, nicht in einem Hilfswert.
 */
export function utilization(planned, capacity) {
    if (capacity > 0) return Math.min(100, Math.round((planned / capacity) * 100))
    return null
}

/**
 * Ampel zur Auslastung: frei, gut gefüllt, voll, über (Mehrbelegung).
 * Sobald over > 0 (Zeit außerhalb der Arbeitszeit, in Abwesenheit oder doppelt belegt) ist die Stufe „over".
 */
export function utilizationLevel(pct, over = 0) {
    if (over > 0) return 'over'
    if (pct === null) return 'none'
    if (pct >= 85) return 'full'
    if (pct >= 50) return 'good'
    return 'free'
}

/**
 * Belegung eines Tages — die einzige Stelle, an der die Auslastungsregel steht.
 *
 * Betrachtet wird die Vereinigung der Intervalle aller Blöcke, die nicht stale
 * sind. Pausen der Arbeitszeit zählen nie (an freien Tagen gibt es keine).
 * Jede übrige Minute der Vereinigung fällt in genau eine Klasse:
 *   planned  innerhalb der Arbeitszeit und nicht in einer Abwesenheit (Zähler der Auslastung, ≤ Kapazität)
 *   absent   innerhalb der Arbeitszeit, aber in einer Abwesenheit
 *   outside  außerhalb von Arbeitsbeginn bis Arbeitsende (am freien Tag alles)
 * double = Summe der Blocklängen ohne Pausen minus Länge der Vereinigung ohne Pausen
 * (mehrfach belegte Zeit). over = outside + absent + double.
 *
 * Es gilt immer: Summe der it.planned aller nicht-stale Blöcke = planned + over.
 *
 * @param {object} sched Arbeitszeit des Tages (daySchedule)
 * @param {Array<{from:number,to:number}>} away Abwesenheiten (absenceIntervals)
 * @param {Array<{from:number,to:number,stale?:boolean}>} items Blöcke des Tages
 * @returns {{planned:number,absent:number,outside:number,double:number,over:number}}
 */
export function dayLoad(sched, away, items) {
    const breaks = sched.off ? [] : sched.breaks
    const live = items.filter(it => !it.stale)
    const blockSum = live.reduce((s, it) => s + planMinutes(it.from, it.to, breaks), 0)
    const union = mergeIntervals(live.map(it => [it.from, it.to]))
    const work = workIntervals(sched)
    const awayMerged = mergeIntervals(away.map(a => [a.from, a.to]))
    let unionNet = 0
    let inWork = 0
    let absent = 0
    for (const [u0, u1] of union) {
        unionNet += planMinutes(u0, u1, breaks)
        for (const [w0, w1] of work) {
            const a0 = Math.max(u0, w0)
            const a1 = Math.min(u1, w1)
            if (a1 <= a0) continue
            inWork += a1 - a0
            absent += overlapSum(a0, a1, awayMerged)
        }
    }
    const outside = unionNet - inWork
    const double = blockSum - unionNet
    return { planned: inWork - absent, absent, outside, double, over: outside + absent + double }
}

/**
 * Warnhinweis zur Mehrbelegung („0:30 h außerhalb der Arbeitszeit · 1:00 h doppelt belegt …");
 * nennt nur Anteile über 0, leer ohne Mehrbelegung.
 *
 * @param {object} load { outside, double, absent } (Tagesbild oder Summe)
 * @param {Function} t   vue-i18n
 */
export function overHint(load, t) {
    const parts = []
    for (const key of ['outside', 'double', 'absent']) {
        if ((load?.[key] || 0) > 0) parts.push(t('PlannerView.load.' + key, { time: fmtDuration(load[key]) }))
    }
    return parts.join(' · ')
}

// ── Blöcke eines Tages ─────────────────────────────────────────────────────

/** Ausschnitt eines Blocks an einem Tag: { from, to } in Minuten oder null */
export function blockOnDay(block, date) {
    const s = splitTs(block.dtstart)
    const e = splitTs(block.dtend)
    if (s.date > date || e.date < date) return null
    const from = s.date === date ? s.min : 0
    const to = e.date === date ? e.min : 1440
    return to > from ? { from, to } : null
}

/**
 * Verteilt überlappende Blöcke einer Spalte auf Bahnen nebeneinander und
 * markiert die Überschneidungen.
 *
 * @param {Array<{from:number,to:number}>} items sortierbar nach from
 * @returns dieselben Objekte mit lane, lanes und clash
 */
export function layoutLanes(items) {
    const sorted = [...items].sort((a, b) => a.from - b.from || a.to - b.to)
    let group = []
    let groupEnd = -1
    const flush = () => {
        const lanes = Math.max(1, ...group.map(g => g.lane + 1))
        for (const g of group) g.lanes = lanes
        group = []
    }
    for (const it of sorted) {
        if (group.length && it.from >= groupEnd) flush()
        const used = new Set(group.filter(g => g.to > it.from).map(g => g.lane))
        let lane = 0
        while (used.has(lane)) lane++
        it.lane = lane
        it.clash = group.some(g => g.to > it.from)
        if (it.clash) for (const g of group) if (g.to > it.from) g.clash = true
        group.push(it)
        groupEnd = Math.max(groupEnd, it.to)
    }
    if (group.length) flush()
    return sorted
}

/**
 * Erster freier Platz für einen Block an einem Tag: ab Arbeitsbeginn im
 * Viertelstundenraster, innerhalb der Arbeitszeit und ohne Überschneidung mit
 * Blöcken und Abwesenheiten. Passt der Block nirgends ganz hinein: null.
 */
export function firstFreeSlot(sched, busy, minutes) {
    const taken = mergeIntervals(busy)
    for (let s = sched.start; s < sched.end; s += SNAP_MINUTES) {
        if (sched.breaks.some(b => s >= b[0] && s < b[1])) continue
        const e = blockEnd(s, minutes, sched.breaks)
        if (e > sched.end) break
        if (!taken.some(t => t[0] < e && t[1] > s)) return s
    }
    return null
}

/** Tage zwischen zwei ISO-Daten (b − a) */
export function dayDiff(a, b) {
    return Math.round((fromIso(b).getTime() - fromIso(a).getTime()) / 86400000)
}

/** Auf das Raster runden */
export function snap(min, step = SNAP_MINUTES) {
    return Math.round(min / step) * step
}
