// src/core/views/hr/tabs/personnel/letter.fill.js
//
// Eingabefelder einer Vorlage in den Text eines Personalschreibens einsetzen.
//
// Der Server füllt die Bausteine mit Stammdaten (Name, Eintritt, Vergütung …)
// und lässt die Bausteine der Eingabefelder stehen:
//     <span data-placeholder="end_date">Beendigung zum</span>
// Diese setzt die Oberfläche ein — sofort bei jeder Eingabe, ohne Umweg über
// den Server. Schreiben-Dialog und Einstellungsassistent nutzen dieselben
// Funktionen.
//
// Feld (aus hr_document_templates.fields):
//   key, label, type (text | textarea | date | time | number | money | select | checkbox)
//   required   Pflichtangabe — ohne Eingabe bleibt [Bezeichnung] stehen
//   default    Vorgabe (vom Server bereits aufgelöst)
//   options    Auswahl: [{ label, text }] — text wird eingesetzt (HTML)
//   text       Ankreuzfeld: Text, der erscheint, wenn es angekreuzt ist (HTML)
//   if         Feld gilt nur, wenn dieses Ankreuzfeld gesetzt ist
//   before / after   Text um die Eingabe, entfällt mit ihr
//   sets       Stammdaten-Spalte, in die die Eingabe beim Ablegen übernommen wird

// Personalschreiben sind deutsche Dokumente: Datum und Zahlen immer in
// deutscher Schreibweise, unabhängig von der Sprache der Oberfläche
const DOCUMENT_LOCALE = 'de-DE'

function escapeHtml(text) {
    return String(text).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
}

function escapeRegExp(text) {
    return text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
}

function isEmpty(value) {
    return value === null || value === undefined || String(value).trim() === ''
}

/**
 * Anfangswerte der Felder: die Vorgaben der Vorlage.
 */
export function initialValues(fields) {
    const values = {}
    for (const field of fields || []) {
        const preset = field.default
        if (field.type === 'checkbox') values[field.key] = !!preset && preset !== '0' && preset !== 'false'
        else values[field.key] = isEmpty(preset) ? '' : preset
    }
    return values
}

/**
 * Gilt das Feld gerade? Felder mit „if" hängen an einem Ankreuzfeld.
 */
export function isActive(field, values) {
    return !field.if || !!values[field.if]
}

/**
 * Eingabe als Text für das Schreiben (HTML). Leer = nichts einzusetzen.
 */
export function formatValue(field, value) {
    if (field.type === 'checkbox') return value ? (field.text || '') : ''
    if (isEmpty(value)) return ''
    if (field.type === 'select') {
        const option = (field.options || []).find(o => o.label === value)
        if (!option) return escapeHtml(value)
        return option.text === undefined ? escapeHtml(option.label) : option.text
    }
    let text
    if (field.type === 'date') {
        const date = new Date(String(value).slice(0, 10) + 'T00:00:00')
        if (isNaN(date)) return ''
        text = date.toLocaleDateString(DOCUMENT_LOCALE, { day: '2-digit', month: '2-digit', year: 'numeric' })
    } else if (field.type === 'money') {
        const amount = Number(String(value).replace(',', '.'))
        if (isNaN(amount)) return ''
        text = amount.toLocaleString(DOCUMENT_LOCALE, { minimumFractionDigits: 2, maximumFractionDigits: 2 })
    } else if (field.type === 'number') {
        const number = Number(String(value).replace(',', '.'))
        if (isNaN(number)) return ''
        text = number.toLocaleString(DOCUMENT_LOCALE, { maximumFractionDigits: 2, useGrouping: false })
    } else {
        text = String(value).trim()
    }
    let html = escapeHtml(text)
    if (field.type === 'textarea') html = html.replace(/\r?\n/g, '<br>')
    return escapeHtml(field.before || '') + html + escapeHtml(field.after || '')
}

/**
 * Pflichtfelder, die noch leer sind (nur Felder, die gerade gelten).
 */
export function missingFields(fields, values) {
    return (fields || []).filter(field => field.required && field.type !== 'checkbox'
        && isActive(field, values) && isEmpty(values[field.key]))
}

/**
 * Setzt die Eingaben in den Text ein.
 *
 * mark = true (Bildschirmvorschau): Eingesetztes und Offenes wird
 * hervorgehoben. mark = false (Druck, Ablage): offene Pflichtangaben stehen
 * als [Bezeichnung] im Text.
 *
 * @returns {string} HTML
 */
export function fillLetter(body, fields, values, mark = false) {
    let html = String(body || '')
    // Zwei Durchgänge: der Text eines Ankreuzfelds oder einer Auswahl kann
    // selbst wieder Bausteine anderer Felder enthalten
    for (let pass = 0; pass < 2; pass++) {
        for (const field of fields || []) {
            const span = new RegExp('<span[^>]*data-placeholder="' + escapeRegExp(field.key) + '"[^>]*>.*?</span>', 'gs')
            if (!span.test(html)) continue
            let replacement = isActive(field, values) ? formatValue(field, values[field.key]) : ''
            const block = field.type === 'checkbox' || field.type === 'select'
            if (replacement === '' && field.required && !block && isActive(field, values)) {
                replacement = mark
                    ? '<mark class="hr-fill hr-fill--open">' + escapeHtml(field.label) + '</mark>'
                    : '[' + escapeHtml(field.label) + ']'
            } else if (replacement !== '' && mark && !block) {
                replacement = '<span class="hr-fill">' + replacement + '</span>'
            }
            html = html.replace(span, () => replacement)
        }
    }
    // Absätze, deren einziger Inhalt eine leer gebliebene Angabe war
    html = html.replace(/<p>(?:\s|&nbsp;|<br\s*\/?>)*<\/p>/g, '')
    if (mark) {
        // Lücken aus den Stammdaten ([Geburtsdatum]) ebenfalls hervorheben
        html = html.replace(/\[([^\][<>]{2,60})\](?![^<]*>)/g, '<mark class="hr-fill hr-fill--open">$1</mark>')
    }
    return html
}

/**
 * Zahl der noch offenen Stellen in eckigen Klammern im fertigen Text.
 */
export function openBrackets(html) {
    return (String(html || '').replace(/<[^>]*>/g, ' ').match(/\[[^\][]{2,60}\]/g) || []).length
}

/**
 * Stammdaten, die das Schreiben mitschreibt: Felder mit „sets" und Eingabe.
 */
export function appliedData(fields, values) {
    const data = {}
    for (const field of fields || []) {
        if (field.sets && isActive(field, values) && !isEmpty(values[field.key])) data[field.sets] = values[field.key]
    }
    return data
}
