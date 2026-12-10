// src/features/lxcars/utils/plannerMechanics.js
//
// Wer im Werkstattplaner als Mechaniker gilt und welche Farbe er trägt.
// Eigene Datei, weil auch der normale Kalender die Planungsblöcke in der
// Farbe ihres Mechanikers zeigt und dafür nicht den ganzen Planer laden soll.

/**
 * Palette für die Mechaniker-Farben: gut unterscheidbar, auf hellem und
 * dunklem Grund lesbar. Reines Rot fehlt mit Absicht — das bleibt Konflikten
 * vorbehalten.
 */
export const MECHANIC_COLORS = [
    '#1E88E5', '#FB8C00', '#00897B', '#8E24AA', '#7CB342', '#D81B60',
    '#6D4C41', '#3949AB', '#00ACC1', '#C0A000', '#2E7D32', '#546E7A',
]

/**
 * Mitglieder der Mechaniker-Gruppe (Firmenkonfiguration → LxCars →
 * Mechaniker-Modus). null = keine Gruppe eingestellt oder nicht (mehr)
 * vorhanden.
 *
 * @param {object} session oserpStore().session
 * @returns {number[]|null}
 */
export function groupMechanicIds(session) {
    const groupId = parseInt(session?.company_config?.defaults_oserp?.lxcars_employee_group)
    if (!groupId) return null
    const group = (session?.auth_groups || []).find(g => parseInt(g.id) === groupId)
    if (!group) return null
    const logins = new Set((group.logins || []).map(l => String(l).trim().toLowerCase()))
    return (session?.company_config?.employees || [])
        .filter(e => logins.has(String(e.login || '').trim().toLowerCase()))
        .map(e => Number(e.id))
}

/** Die Mechaniker ohne Blick auf vorhandene Blöcke: Gruppe, sonst alle Mitarbeiter mit Anmeldung */
export function baseMechanicIds(session) {
    return groupMechanicIds(session)
        ?? (session?.company_config?.employees || []).filter(e => e.login).map(e => Number(e.id))
}

/**
 * Farbe je Mechaniker: die hinterlegte, sonst eine aus der Palette. Die
 * Palette wird der Reihe nach an die Mechaniker vergeben (nach
 * Mitarbeiter-ID) — unabhängig von Sortierung, Filter und Zeitraum, damit
 * Planer und Kalender dieselbe Farbe zeigen. Wer nur noch über einen alten
 * Block auftaucht (extraIds), kommt danach an die Reihe.
 *
 * @param {number[]} baseIds   die Mechaniker (baseMechanicIds)
 * @param {object}   stored    Mitarbeiter-ID -> '#RRGGBB'
 * @param {number[]} extraIds  weitere Mitarbeiter mit Blöcken
 * @returns {object} Mitarbeiter-ID -> { color, own }
 */
/** Palette, danach weitere Töne im goldenen Winkel — auch der 13. Mechaniker bekommt eine eigene Farbe */
export function paletteColor(rank) {
    if (rank < MECHANIC_COLORS.length) return MECHANIC_COLORS[rank]
    const hue = ((rank - MECHANIC_COLORS.length) * 137.508 + 20) % 360
    const s = 0.62
    const l = 0.42
    const a = s * Math.min(l, 1 - l)
    const part = (n) => {
        const k = (n + hue / 30) % 12
        return Math.round(255 * (l - a * Math.max(-1, Math.min(k - 3, 9 - k, 1)))).toString(16).padStart(2, '0')
    }
    return ('#' + part(0) + part(8) + part(4)).toUpperCase()
}

export function assignMechanicColors(baseIds, stored = {}, extraIds = []) {
    const out = {}
    const base = [...new Set(baseIds.map(Number))].sort((a, b) => a - b)
    const extra = [...new Set(extraIds.map(Number))].filter(id => !base.includes(id)).sort((a, b) => a - b)
    ;[...base, ...extra].forEach((id, rank) => {
        const own = String(stored[id] || '').toUpperCase()
        out[id] = /^#[0-9A-F]{6}$/.test(own)
            ? { color: own, own: true }
            : { color: paletteColor(rank), own: false }
    })
    return out
}
