// src/core/composables/useScanHandover.js
//
// Kontaktdaten zu einem Fahrzeugschein-Scan weiterreichen: Wer einen Anhang aus dem
// E-Mail-Programm oder aus WhatsApp scannen lässt, kennt Absender-Adresse bzw.
// Telefonnummer schon. Die Seite „Fahrzeug aus Scan anlegen" übernimmt sie in die
// Halterdaten, damit niemand die Nachricht noch einmal aufschlagen muss.
//
// Gemerkt wird je Scan in der Sitzung des Browsers (sessionStorage) — nicht in der
// Adresszeile, dort hätten Adresse und Nummer nichts verloren.

const KEY = 'oserp-scan-contact'
const MAX_ENTRIES = 20

function read() {
    try {
        const list = JSON.parse(sessionStorage.getItem(KEY) || '[]')
        return Array.isArray(list) ? list : []
    } catch {
        return []
    }
}

/**
 * Kontaktdaten zu einem Scan merken
 * @param {string} scan_id
 * @param {{source: 'email'|'whatsapp', email?: string, phone?: string, name?: string}} contact
 */
export function rememberScanContact(scan_id, contact) {
    if (!scan_id || !(contact?.email || contact?.phone)) return
    const list = read().filter(entry => entry.scan_id !== scan_id)
    list.push({ scan_id, ...contact })
    try {
        sessionStorage.setItem(KEY, JSON.stringify(list.slice(-MAX_ENTRIES)))
    } catch {
        // Ohne Speicher fehlt nur die Übernahme, der Scan selbst ist da
    }
}

/** Kontaktdaten zu einem Scan, null = keine gemerkt */
export function scanContact(scan_id) {
    return read().find(entry => entry.scan_id === String(scan_id)) || null
}

/** WhatsApp-Nummer (Ziffern mit Landesvorwahl) in der üblichen Schreibweise +49… */
export function internationalPhone(number) {
    const text = String(number || '').trim()
    return /^[1-9]\d{6,}$/.test(text) ? '+' + text : text
}

/** Dieselbe Rufnummer? Verglichen werden die letzten acht Ziffern — Vorwahl-Schreibweisen (0…, +49…, 0049…) spielen so keine Rolle */
export function samePhone(a, b) {
    const tail = value => String(value || '').replace(/\D/g, '').slice(-8)
    return tail(a).length >= 6 && tail(a) === tail(b)
}
