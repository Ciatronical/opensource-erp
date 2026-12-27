// src/core/lib/image/history.js
//
// Verlauf der Bearbeitung: eine Liste von Operationen auf dem Original, dazu
// ein Zeiger. Rückgängig/Wiederherstellen verschiebt nur den Zeiger. Eine neue
// Operation nach Rückgängig verwirft den Wiederherstellen-Zweig. „Ungespeichert“
// heißt: die gültigen Operationen weichen vom zuletzt gespeicherten Stand ab —
// wer alles zurücknimmt, ist wieder beim unveränderten Bild.

/**
 * @returns {{
 *   push(op: object): object,
 *   undo(): boolean, redo(): boolean,
 *   canUndo(): boolean, canRedo(): boolean,
 *   ops(): object[], count(): number, total(): number,
 *   key(count?: number): string,
 *   isDirty(): boolean, markSaved(): void
 * }}
 */
export function createHistory() {
    let list = []
    let pointer = 0
    let nextId = 1
    let saved = ''

    function key(count = pointer) {
        let s = ''
        for (let i = 0; i < count; i++) s += list[i].id + ','
        return s
    }

    return {
        /** Operation anhängen (verwirft den Wiederherstellen-Zweig); liefert die gespeicherte Operation mit `id` */
        push(op) {
            const stored = { ...op, id: nextId++ }
            list = list.slice(0, pointer)
            list.push(stored)
            pointer = list.length
            return stored
        },
        undo() {
            if (pointer === 0) return false
            pointer--
            return true
        },
        redo() {
            if (pointer >= list.length) return false
            pointer++
            return true
        },
        canUndo: () => pointer > 0,
        canRedo: () => pointer < list.length,
        /** Gültige Operationen (bis zum Zeiger) */
        ops: () => list.slice(0, pointer),
        count: () => pointer,
        /** Alle Operationen inklusive Wiederherstellen-Zweig */
        total: () => list.length,
        /** Kennung der ersten `count` gültigen Operationen (Schlüssel für Zwischenspeicher) */
        key,
        isDirty: () => key() !== saved,
        markSaved() {
            saved = key()
        },
    }
}
