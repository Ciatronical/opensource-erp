// src/features/immo/components/tariff/useTariff.js
// Darstellungshilfen des Tarifchecks. Gerechnet und entschieden wird in der Datenbank (Ampel, Urteil, Ersparnis, Fristen);
// hier stehen nur Farben, Symbole und die Zuordnung von Kennungen der Datenbank zu Textschlüsseln.

import { formatMoney, formatNumber } from '../../composables/useImmoFormat.js'

export const AMPEL = {
    red: { color: 'error', icon: 'mdi-alert-octagon-outline', rank: 3 },
    yellow: { color: 'warning', icon: 'mdi-alert-outline', rank: 2 },
    green: { color: 'success', icon: 'mdi-check-circle-outline', rank: 0 },
    grey: { color: undefined, icon: 'mdi-help-circle-outline', rank: 1 },
}
export const ampelOf = (a) => AMPEL[a] || AMPEL.grey

export const MEDIUM_ICON = {
    electricity: 'mdi-flash-outline', gas: 'mdi-fire', lpg: 'mdi-gas-cylinder', oil: 'mdi-barrel', pellets: 'mdi-pine-tree', wood_chips: 'mdi-tree-outline',
    district_heat: 'mdi-radiator', heat: 'mdi-radiator', water_cold: 'mdi-water-outline', water_hot: 'mdi-water-thermometer-outline', sewage: 'mdi-pipe',
}
export const mediumIcon = (m) => MEDIUM_ICON[m] || 'mdi-file-sign'

// Hinweise der Datenbank, die „Angaben fehlen“ bedeuten (eine gemeinsame Marke in der Übersicht)
export const MISSING_FLAGS = ['no_price_stand', 'consumption_missing', 'reference_missing']
// Hinweise, die einen eigenen Marker in der Übersicht bekommen
export const SHOWN_FLAGS = ['basic_supply', 'ersatz_supply', 'expensive', 'notice_soon', 'price_guarantee_expired', 'prepayment_mismatch']

/** Marker einer Übersichtszeile aus den Kennungen der Datenbank: [{ key, color }] */
export function rowMarks(flags = []) {
    const out = []
    for (const f of SHOWN_FLAGS) if (flags.includes(f)) out.push({ key: f, color: f === 'expensive' || f === 'ersatz_supply' ? 'error' : 'warning' })
    if (flags.some(f => MISSING_FLAGS.includes(f))) out.push({ key: 'missing', color: undefined })
    return out
}

/** Preisstand als Text: „48,9 ct je kWh“, „14,50 € je Monat“; Einheit und Zeitraum kommen als Funktionen (Symbol bzw. fertige Wendung) */
export function priceText(p, unitSymbol = (c) => c, intervalPhrase = (c) => c, perWord = 'je') {
    if (p?.amount === null || p?.amount === undefined) return ''
    const ct = p.currency === 'ct'
    // Preis je Einheit unter 1 € wird in Cent gezeigt (0,489 € → 48,9 ct), damit keine Stelle verloren geht
    const small = !ct && !p.per_interval_code && p.unit_code && Math.abs(Number(p.amount)) < 1
    const amount = ct ? `${formatNumber(p.amount, 4)} ct` : small ? `${formatNumber(Number(p.amount) * 100, 4)} ct` : formatMoney(p.amount)
    if (p.per_interval_code) return `${amount} ${intervalPhrase(p.per_interval_code)}`
    return p.unit_code ? `${amount} ${perWord} ${unitSymbol(p.unit_code)}` : amount
}
