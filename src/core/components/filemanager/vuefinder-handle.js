// src/core/components/filemanager/vuefinder-handle.js
import { effectScope } from 'vue'
import { useVueFinder } from 'vuefinder'

/**
 * Zugriff auf eine eingehängte VueFinder-Instanz von außerhalb ihres Komponentenbaums.
 *
 * `useVueFinder(id)` abonniert intern einen Store und räumt das Abo nur in einem
 * Vue-Scope wieder ab. Aus einem Event-Handler aufgerufen bliebe bei jedem Aufruf
 * ein Abo hängen — darum hier ein eigener, sofort wieder gestoppter Scope.
 *
 * Die Instanz wird bewusst nicht gemerkt: in Dialogen wird der Dateimanager bei
 * jedem Öffnen neu eingehängt, eine gemerkte Instanz wäre dann die alte.
 *
 * @param {string} id   id-Prop der VueFinder-Komponente
 * @param {Function} fn erhält die Instanz (getPath, refresh, …)
 * @returns Rückgabewert von fn, oder undefined wenn die Instanz (noch) nicht existiert
 */
export function withVueFinder(id, fn) {
    const scope = effectScope(true)
    try {
        return scope.run(() => fn(useVueFinder(id)))
    } catch {
        return undefined
    } finally {
        scope.stop()
    }
}

/**
 * Aktuell geöffneter Pfad, z.B. "local://Rechnungen".
 *
 * @returns {string|null} null, wenn der Dateimanager (noch) nicht eingehängt ist —
 *                        der Aufrufer darf dann nicht stillschweigend den Hauptordner nehmen
 */
export function vueFinderPath(id) {
    const path = withVueFinder(id, vf => vf.getPath())
    return path === undefined ? null : (path || '')
}

/** Aktuellen Ordner neu vom Server laden (Fehler meldet der Dateimanager selbst) */
export async function vueFinderRefresh(id) {
    try {
        await withVueFinder(id, vf => vf.refresh())
    } catch {
        // Dateimanager inzwischen geschlossen oder Server nicht erreichbar
    }
}
