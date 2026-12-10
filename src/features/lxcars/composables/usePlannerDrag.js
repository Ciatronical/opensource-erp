// src/features/lxcars/composables/usePlannerDrag.js
//
// Ziehen und Ablegen im Werkstattplaner — für Blöcke im Kalender und für
// Aufträge aus der offenen Planungsliste, mit Maus, Stift und Finger.
//
// Bewusst auf Pointer-Events gebaut und nicht auf HTML5-Drag-and-drop: das
// funktioniert auf Tablets nicht, kennt kein Raster und lässt keine eigene
// Vorschau am Ziel zu.
//
// Ablauf: Eine Quelle ruft beim pointerdown begin(event, payload). Erst nach
// ein paar Pixeln Bewegung gilt es als Ziehen (ein Klick bleibt ein Klick).
// Mit dem Finger beginnt der Zug erst nach kurzem Halten — ein Wischen bleibt
// Scrollen (die Quellen erlauben es mit touch-action: pan-y bzw. pan-x pan-y).
// Am Rand eines scrollbaren Bereichs (data-plan-scroll) läuft die Ansicht beim
// Ziehen von selbst weiter, damit auch Ziele außerhalb des Sichtbaren
// erreichbar sind.
// Ablageziele sind Elemente mit data-plan-drop und den Angaben
//   data-date      ISO-Datum
//   data-mechanic  Mechaniker (leer = offen, z. B. im Monat)
//   data-grid      „1" = Zeitraster: die Uhrzeit ergibt sich aus der Höhe,
//                  dazu data-grid-start (Minute der Oberkante) und data-ppm
//                  (Pixel je Minute)
// Der Zustand ist modulweit, damit Liste und Kalender denselben Zug sehen.

import { reactive } from 'vue'
import { snap } from '@/features/lxcars/utils/plannerTime.js'
import { plannerStore } from '@/features/lxcars/stores/planner.store.js'

const THRESHOLD = 6   // Pixel bis aus einem Klick ein Ziehen wird
const HOLD_MS = 250   // Finger: so lange halten, bis aus dem Tippen ein Ziehen wird
const EDGE = 48       // Pixel Randzone, in der die Ansicht beim Ziehen weiterläuft
const MAX_SPEED = 18  // Pixel je Bild am äußersten Rand

export const dragState = reactive({
    active: false,
    payload: null,     // { type: 'block' | 'order', … , minutes, label, sub }
    x: 0,
    y: 0,
    touch: false,      // mit dem Finger gezogen: die Vorschau steht über dem Finger statt daneben
    target: null,      // { date, mechanicId, minute } — minute null außerhalb des Zeitrasters
})

let pending = null     // { startX, startY, pointerId, payload, onDrop, grabMinutes, touch (wartet noch auf die Haltezeit), fromTouch, holdTimer }
let suppressClickUntil = 0

// ── Mitlaufen am Rand ──────────────────────────────────────────────────────
let scrollEl = null
let scrollVX = 0
let scrollVY = 0
let scrollFrame = 0

function edgeSpeed(depth) {
    return Math.ceil(Math.min(1, depth / EDGE) * MAX_SPEED)
}

function updateAutoScroll(x, y) {
    const el = document.elementFromPoint(x, y)?.closest?.('[data-plan-scroll]') || null
    scrollVX = 0
    scrollVY = 0
    scrollEl = el
    // Maßgeblich ist der sichtbare Teil: ragt der Bereich aus dem Fenster, gilt der Fensterrand
    const r = el ? el.getBoundingClientRect() : { top: 0, left: 0, bottom: window.innerHeight, right: window.innerWidth }
    // ein angehefteter Kopf (Mechaniker-Spalten) verdeckt den oberen Rand
    const top = Math.max(0, r.top + (el?.querySelector?.('[data-plan-sticky]')?.offsetHeight || 0))
    const bottom = Math.min(window.innerHeight, r.bottom)
    const left = Math.max(0, r.left)
    const right = Math.min(window.innerWidth, r.right)
    if (y < top + EDGE) scrollVY = -edgeSpeed(top + EDGE - y)
    else if (y > bottom - EDGE) scrollVY = edgeSpeed(y - (bottom - EDGE))
    if (el) {
        if (x < left + EDGE) scrollVX = -edgeSpeed(left + EDGE - x)
        else if (x > right - EDGE) scrollVX = edgeSpeed(x - (right - EDGE))
    }
    if ((scrollVX || scrollVY) && !scrollFrame) scrollFrame = requestAnimationFrame(stepAutoScroll)
}

function scrollStep(el, dx, dy) {
    if (!el) return false
    const before = el.scrollTop + el.scrollLeft
    el.scrollBy(dx, dy)
    return el.scrollTop + el.scrollLeft !== before
}

function stepAutoScroll() {
    scrollFrame = 0
    if (!dragState.active || (!scrollVX && !scrollVY)) return
    // erst der Bereich unter dem Zeiger, am Anschlag (oder ohne eigenen Bereich) die Seite
    if (!scrollStep(scrollEl, scrollVX, scrollVY) && !scrollStep(document.scrollingElement, 0, scrollVY)) return
    // unter dem Zeiger liegt jetzt eine andere Uhrzeit
    dragState.target = resolveTarget(dragState.x, dragState.y)
    scrollFrame = requestAnimationFrame(stepAutoScroll)
}

function stopAutoScroll() {
    if (scrollFrame) cancelAnimationFrame(scrollFrame)
    scrollFrame = 0
    scrollEl = null
    scrollVX = 0
    scrollVY = 0
}

function resolveTarget(x, y) {
    const el = document.elementFromPoint(x, y)
    const zone = el?.closest?.('[data-plan-drop]')
    if (!zone) return null
    const mechanicId = zone.dataset.mechanic ? Number(zone.dataset.mechanic) : null
    let minute = null
    if (zone.dataset.grid === '1') {
        const rect = zone.getBoundingClientRect()
        const ppm = Number(zone.dataset.ppm) || 1
        const gridStart = Number(zone.dataset.gridStart) || 0
        const gridEnd = Number(zone.dataset.gridEnd) || 1440
        const raw = gridStart + (y - rect.top) / ppm - (pending?.grabMinutes || 0)
        minute = Math.max(gridStart, Math.min(gridEnd - 15, snap(raw)))
    }
    return { date: zone.dataset.date, mechanicId, minute }
}

function activate(x, y) {
    dragState.active = true
    dragState.payload = pending.payload
    dragState.touch = !!pending.fromTouch
    dragState.x = x
    dragState.y = y
    dragState.target = resolveTarget(x, y)
    document.body.classList.add('planner-dragging')
}

/** Ein zweiter Finger oder die aufliegende Hand gehört nicht zu diesem Zug */
function otherPointer(e) {
    return !!pending && e?.pointerId !== undefined && pending.pointerId !== undefined && e.pointerId !== pending.pointerId
}

function onMove(e) {
    if (!pending || otherPointer(e)) return
    if (!dragState.active) {
        const moved = Math.hypot(e.clientX - pending.startX, e.clientY - pending.startY) >= THRESHOLD
        if (pending.touch) {
            // Finger bewegt sich vor Ablauf der Haltezeit: das ist Wischen, kein Ziehen
            if (moved) finish(false)
            return
        }
        if (!moved) return
        activate(e.clientX, e.clientY)
    }
    e.preventDefault()
    dragState.x = e.clientX
    dragState.y = e.clientY
    dragState.target = resolveTarget(e.clientX, e.clientY)
    updateAutoScroll(e.clientX, e.clientY)
}

// Solange gezogen wird, darf der Browser die Fingerbewegung nicht als Scrollen deuten.
// Der Listener muss schon VOR der Berührung hängen: Safari auf dem iPad beachtet einen
// erst während der laufenden Berührung registrierten touchmove-Listener nicht
// zuverlässig — die Ansicht würde scrollen und der Zug mit pointercancel abbrechen.
// Darum hängt ihn die Planer-Ansicht für ihre Lebensdauer ein (installPlannerTouchGuard).
function onTouchMove(e) {
    if (dragState.active && e.cancelable) e.preventDefault()
}
let touchGuards = 0
/** Beim Öffnen des Planers aufrufen */
export function installPlannerTouchGuard() {
    if (touchGuards++ === 0) window.addEventListener('touchmove', onTouchMove, { passive: false })
}
/** Beim Schließen des Planers aufrufen */
export function removePlannerTouchGuard() {
    if (touchGuards > 0 && --touchGuards === 0) window.removeEventListener('touchmove', onTouchMove)
}
// Langes Halten öffnet auf Touch-Geräten sonst das Kontextmenü — auch noch, nachdem der Zug begonnen hat
function onContextMenu(e) {
    if (pending?.fromTouch) e.preventDefault()
}

function finish(drop) {
    window.removeEventListener('pointermove', onMove)
    window.removeEventListener('pointerup', onUp)
    window.removeEventListener('pointercancel', onCancel)
    window.removeEventListener('keydown', onKey)
    window.removeEventListener('contextmenu', onContextMenu)
    document.body.classList.remove('planner-dragging')
    stopAutoScroll()
    if (pending?.holdTimer) clearTimeout(pending.holdTimer)
    const job = pending
    const wasActive = dragState.active
    const target = dragState.target
    pending = null
    dragState.active = false
    dragState.payload = null
    dragState.target = null
    if (wasActive) suppressClickUntil = Date.now() + 250
    if (drop && wasActive && target && job?.onDrop) job.onDrop(job.payload, target)
}

// Das Ziel gilt dort, wo losgelassen wird — auf Touch-Geräten kommt das
// pointerup auch ohne vorheriges pointermove an dieser Stelle
function onUp(e) {
    if (otherPointer(e)) return
    if (dragState.active && e && Number.isFinite(e.clientX)) dragState.target = resolveTarget(e.clientX, e.clientY)
    finish(true)
}
function onCancel(e) {
    if (otherPointer(e)) return
    finish(false)
}
// Abbruch mit Escape: die Maustaste ist noch gedrückt. Der Klick, den der Browser
// beim Loslassen auslöst, darf nichts öffnen — bis dahin bleiben Klicks gesperrt.
function onKey(e) {
    if (e.key !== 'Escape') return
    const wasActive = dragState.active
    finish(false)
    if (!wasActive) return
    suppressClickUntil = Date.now() + 60000
    const release = () => {
        window.removeEventListener('pointerup', release, true)
        window.removeEventListener('pointercancel', release, true)
        suppressClickUntil = Date.now() + 250
    }
    window.addEventListener('pointerup', release, true)
    window.addEventListener('pointercancel', release, true)
}

/**
 * Zug beginnen (im pointerdown der Quelle aufrufen).
 *
 * @param {PointerEvent} event
 * @param {object} payload  was gezogen wird; minutes bestimmt die Höhe der Vorschau
 * @param {(payload, target) => void} onDrop
 * @param {number} grabMinutes  Abstand zwischen Blockanfang und Griffpunkt in Minuten
 */
export function beginPlannerDrag(event, payload, onDrop, grabMinutes = 0) {
    // ohne Planungsrecht (Server entscheidet, siehe planner.store) wird nie gezogen
    if (!plannerStore().can_plan) return
    if (event.button !== undefined && event.button !== 0) return
    // Läuft schon ein Zug, gehört ein weiterer Finger (auch auf einem anderen Block) nicht dazu
    if (dragState.active) return
    if (pending) finish(false)
    const touch = event.pointerType === 'touch'
    const job = { startX: event.clientX, startY: event.clientY, pointerId: event.pointerId, payload, onDrop, grabMinutes, touch, fromTouch: touch, holdTimer: null }
    pending = job
    if (touch) {
        job.holdTimer = setTimeout(() => {
            if (pending !== job || dragState.active) return
            job.touch = false   // ab jetzt wie die Maus: jede Bewegung zieht
            activate(job.startX, job.startY)
        }, HOLD_MS)
    }
    window.addEventListener('pointermove', onMove, { passive: false })
    window.addEventListener('pointerup', onUp)
    window.addEventListener('pointercancel', onCancel)
    window.addEventListener('keydown', onKey)
    window.addEventListener('contextmenu', onContextMenu)
}

/** Direkt nach einem Zug kommt noch ein click — der soll keinen Dialog öffnen */
export function wasJustDragged() {
    return Date.now() < suppressClickUntil
}
