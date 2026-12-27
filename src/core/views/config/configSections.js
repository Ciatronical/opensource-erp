// src/core/views/config/configSections.js
//
// Macht aus den flachen Feldlisten (tabs/*DefaultsConfig.js) Abschnitte: eine
// Überschrift (type "headline") beginnt einen Abschnitt, die Felder danach
// gehören dazu. Abschnitte werden über ihren Namen angesprochen — von den
// Seiten in configCatalog.js, der Suche und Links mit ?focus= oder ?panel=.

/**
 * Gilt ein gespeicherter Wert als eingeschaltet?
 *
 * Die Tabelle defaults liefert echte Wahrheitswerte, defaults_oserp Text in
 * mehreren Schreibweisen.
 *
 * @param {*} value
 * @returns {boolean}
 */
export function isOn(value) {
    return [true, 1, '1', 't', 'true', 'on'].includes(value)
}

/**
 * Zerlegt eine Feldliste in Abschnitte
 *
 * @param {Array} list  Feldliste
 * @param {string} table Tabelle der Felder: "defaults" oder "defaults_oserp"
 *                       (einzelne Felder können mit `table` abweichen)
 * @returns {Array} Abschnitte { name, label, help, icon, table, fields, … }
 */
export function buildSections(list, table) {
    const sections = []
    for (const entry of list) {
        if (entry.type === 'headline') {
            sections.push({ table, ...entry, fields: [] })
        } else {
            sections[sections.length - 1].fields.push({ table, ...entry })
        }
    }
    return sections
}

/**
 * Ist ein Feld oder Abschnitt gerade sichtbar?
 *
 * showIf(werte, oserpStore, context) entscheidet frei, hiddenWhen nennt ein
 * Feld und den Wert, bei dem der Eintrag verschwindet. Gespeicherte Werte
 * bleiben dabei erhalten.
 *
 * @param {Object} entry   Feld oder Abschnitt
 * @param {Object} values  Werte seiner Tabelle
 * @param {Object} store   oserpStore
 * @param {Object} context Zusatzangaben der Ansicht
 * @returns {boolean}
 */
export function isVisible(entry, values, store, context) {
    if (entry.hiddenWhen && isOn(values[entry.hiddenWhen.field]) === !!entry.hiddenWhen.value) return false
    return !entry.showIf || !!entry.showIf(values, store, context)
}
