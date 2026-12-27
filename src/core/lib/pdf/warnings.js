// src/core/lib/pdf/warnings.js
//
// Warnhinweise, die sich aus der Bearbeitung ergeben (zusätzlich zu denen aus
// inspect.js, die schon beim Öffnen gelten):
//
//   cover_not_redaction  { count }  „Abdecken“ verdeckt nur — der Text darunter bleibt in der Datei
//   text_chars           { count }  Zeichen, die die Standardschrift nicht kann, wurden durch „?“ ersetzt

import { sanitizeText } from './text.js'

/**
 * @param {{ pages: Array<{ marks: object[] }> }} model Ergebnis von buildModel()
 * @returns {Array<{ code: string, count: number }>}
 */
export function editWarnings(model) {
    const out = []
    let covers = 0
    let replaced = 0
    for (const page of model.pages) {
        for (const m of page.marks) {
            if (m.type === 'cover') covers++
            else if (m.type === 'text') replaced += sanitizeText(m.text).replaced
        }
    }
    if (covers) out.push({ code: 'cover_not_redaction', count: covers })
    if (replaced) out.push({ code: 'text_chars', count: replaced })
    return out
}
