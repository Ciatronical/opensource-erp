// src/core/lib/office/sheet-axis.js
//
// Zeilen- oder Spaltenachse des Gitters: Standardgröße plus einzelne abweichende
// Größen (auch 0 = ausgeblendet). Liefert Positionen in Pixeln und die Umkehrung
// (welche Zeile liegt bei y?) in logarithmischer Zeit — Voraussetzung für das
// flüssige Rollen auch bei 50.000 Zeilen. Reines JS.

export class Axis {
    /**
     * @param {number} defaultSize Standardgröße in Pixeln
     * @param {Map<number, number>} [overrides] Index → abweichende Größe
     */
    constructor(defaultSize, overrides = new Map()) {
        this.defaultSize = defaultSize
        this.overrides = overrides
        const sorted = [...overrides].filter(([, size]) => size !== defaultSize).sort((a, b) => a[0] - b[0])
        this.idx = sorted.map((e) => e[0])
        // delta[i] = Summe der Abweichungen aller Einträge vor Eintrag i
        this.before = []
        let sum = 0
        for (const [, size] of sorted) {
            this.before.push(sum)
            sum += size - defaultSize
        }
        this.totalDelta = sum
        this.deltas = sorted.map((e) => e[1] - defaultSize)
    }

    size(i) {
        return this.overrides.get(i) ?? this.defaultSize
    }

    /** Anzahl der Einträge mit Index < i */
    _countBefore(i) {
        let lo = 0
        let hi = this.idx.length
        while (lo < hi) {
            const mid = (lo + hi) >> 1
            if (this.idx[mid] < i) lo = mid + 1
            else hi = mid
        }
        return lo
    }

    /** Anfang von Eintrag i in Pixeln */
    offset(i) {
        const n = this._countBefore(i)
        const delta = n === 0 ? 0 : this.before[n - 1] + this.deltas[n - 1]
        return i * this.defaultSize + delta
    }

    /** Welcher Eintrag liegt bei Pixelposition px? (begrenzt auf 0 … count-1) */
    indexAt(px, count) {
        if (px <= 0) return 0
        let lo = 0
        let hi = count - 1
        while (lo < hi) {
            const mid = (lo + hi + 1) >> 1
            if (this.offset(mid) <= px) lo = mid
            else hi = mid - 1
        }
        return lo
    }

    total(count) {
        return this.offset(count)
    }
}
