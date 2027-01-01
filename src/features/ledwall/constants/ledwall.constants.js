// src/features/ledwall/constants/ledwall.constants.js
//
// Feste Vorgaben der LED-Anzeige: was die Steuerkarte kann (Effekte) und die
// Auswahlmöglichkeiten der Oberfläche. Die Beschriftungen stehen in den
// Sprachdateien unter LedwallView.

/** Inhalt eines Bereichs (ledwall_areas.kind); „image“ nimmt Bild, Animation und Video aus der Mediathek */
export const kinds = [
    { value: 'text', icon: 'mdi-format-text' },
    { value: 'image', icon: 'mdi-image-outline' },
    { value: 'clock', icon: 'mdi-clock-outline' },
    { value: 'countdown', icon: 'mdi-timer-sand' },
    { value: 'qr', icon: 'mdi-qrcode' },
]

/** Bewegung eines Textes (ledwall_areas.motion) */
export const motions = [
    { value: 'none', icon: 'mdi-format-text' },
    { value: 'left', icon: 'mdi-transfer-left' },
    { value: 'right', icon: 'mdi-transfer-right' },
    { value: 'up', icon: 'mdi-transfer-up' },
]

/** Belebung eines stehenden Textes (ledwall_areas.animation) */
export const animations = ['none', 'blink', 'pulse', 'rainbow', 'typewriter', 'wave']

/** Effektnummern der Karte in der Reihenfolge der Auswahl; 20 gibt es nur beim Ausblenden */
export const effects_in = [0, 25, 17, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 18, 19]
export const effects_out = [...effects_in, 20]

/** Rahmen einer Seite (ledwall_pages.border) */
export const borders = ['none', 'static', 'rotate', 'twinkle']

/** Einpassen einer Datei (ledwall_areas.fit) */
export const fits = [
    { value: 'contain', icon: 'mdi-fit-to-screen-outline' },
    { value: 'cover', icon: 'mdi-arrow-expand-all' },
    { value: 'stretch', icon: 'mdi-stretch-to-page-outline' },
]

export const speed_min = 1
export const speed_max = 5
export const hold_seconds_max = 3600
export const border_width_max = 32

/**
 * Neuer Bereich mit den Vorgaben der Datenbank
 *
 * @param {Object} values - abweichende Angaben
 * @returns {Object} Bereich für saveLedwallPage
 */
export function newArea(values = {}) {
    return {
        id: null, width: null, kind: 'text', text: '', color: '#ffff00', color2: null, outline: null, shadow: false,
        background: null, bold: true, align: 'center', font: null, font_size: null, motion: 'none', speed: 3,
        animation: 'none', effect_in: 0, effect_out: 0, effect_speed: 3, hold_seconds: 5, ledwall_file_id: null,
        fit: 'contain', style: '', show_date: true, show_weekday: true, show_seconds: true, countdown_to: null,
        ...values,
    }
}

/**
 * Vorlagen für neue Seiten: je Vorlage die Bereiche und Angaben der Seite
 *
 * @param {Object} device - Anzeige (width, height)
 * @param {Function} t - Übersetzer
 * @returns {Array} key, icon, page (Angaben für saveLedwallPage)
 */
export function pagePresets(device, t) {
    const next_year = new Date().getFullYear() + 1
    const third = Math.round(device.width * 0.36)
    const text = key => t('LedwallView.presets.' + key + '.text')
    return [
        { key: 'text', icon: 'mdi-format-text', page: { ledwall_areas: [newArea({ text: text('text') })] } },
        { key: 'scroll', icon: 'mdi-transfer-left', page: { ledwall_areas: [newArea({ text: text('scroll'), motion: 'left' })] } },
        { key: 'image', icon: 'mdi-image-outline', page: { ledwall_areas: [newArea({ kind: 'image', effect_in: 17, effect_out: 17 })] } },
        {
            key: 'logoScroll', icon: 'mdi-page-layout-sidebar-left',
            page: { ledwall_areas: [newArea({ kind: 'image', width: third }), newArea({ text: text('logoScroll'), motion: 'left', color: '#ffffff' })] },
        },
        {
            key: 'attention', icon: 'mdi-star-shooting-outline',
            page: {
                border: 'rotate', border_color: '#ffff00', border_color2: '#ff0000',
                ledwall_areas: [newArea({ text: text('attention'), animation: 'pulse', color: '#ff0000', color2: '#ffff00' })],
            },
        },
        { key: 'rainbow', icon: 'mdi-looks', page: { ledwall_areas: [newArea({ text: text('rainbow'), animation: 'rainbow', hold_seconds: 6 })] } },
        {
            key: 'clock', icon: 'mdi-clock-outline',
            page: { ledwall_areas: [newArea({ kind: 'clock', color: '#ffffff', color2: '#00ff00', hold_seconds: 8 })] },
        },
        {
            key: 'clockText', icon: 'mdi-page-layout-sidebar-left',
            page: { ledwall_areas: [newArea({ kind: 'clock', width: third, color: '#ffffff', color2: '#00ff00', hold_seconds: 8 }), newArea({ text: text('clockText') })] },
        },
        {
            key: 'countdown', icon: 'mdi-timer-sand',
            page: { ledwall_areas: [newArea({ kind: 'countdown', text: text('countdown'), countdown_to: next_year + '-01-01T00:00', color: '#ffaa00', color2: '#ff0000', hold_seconds: 8 })] },
        },
        {
            key: 'qrText', icon: 'mdi-qrcode',
            page: { ledwall_areas: [newArea({ kind: 'qr', width: device.height, hold_seconds: 10 }), newArea({ text: text('qrText'), hold_seconds: 10 })] },
        },
        { key: 'roll', icon: 'mdi-transfer-up', page: { ledwall_areas: [newArea({ text: text('roll'), motion: 'up', speed: 2 })] } },
    ]
}
