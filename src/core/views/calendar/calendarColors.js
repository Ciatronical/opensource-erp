// Wählbare Farben für Termine und Kategorien im Kalender.
// Bewusst ohne Weiß und sehr helle Töne: ein Termin in dieser Farbe hebt sich
// nicht vom weißen Kalenderhintergrund ab.
export const CALENDAR_COLORS = [
    '#1976D2', '#4CAF50', '#FF9800', '#E53935', '#9C27B0',
    '#00BCD4', '#FF7043', '#8BC34A', '#F44336', '#3F51B5',
    '#009688', '#FFC107', '#795548'
]

export const CALENDAR_DEFAULT_COLOR = '#1976D2'

// Weiß (in jeder Schreibweise) gilt als „keine wählbare Farbe"
export function isWhite(color) {
    return ['#fff', '#ffffff', 'white'].includes(String(color || '').trim().toLowerCase())
}
