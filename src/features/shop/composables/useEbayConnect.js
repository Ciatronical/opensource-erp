// src/features/shop/composables/useEbayConnect.js
//
// „Mit eBay verbinden“ (dev/shop-ebay.md) — für das eBay-Board und die
// Kanalkarte derselbe Ablauf: Zustimmung bei eBay im Popup, Rücksprung über
// backend/webhook/ebay-oauth.php per postMessage, dann tauscht das Backend den
// Code gegen die Token (finishEbayConnect).

import { ref, onMounted, onBeforeUnmount } from 'vue'
import { useShop } from './useShop.js'

const ART = 'oserp-ebay-oauth'

/** Kanal aus dem Zustand der Anmeldung (shopEbayOauthState), 0 = nicht lesbar; geprüft wird er im Backend */
export function ebayKanalAusZustand(zustand) {
    try {
        const nutzlast = String(zustand || '').split('.')[0].replace(/-/g, '+').replace(/_/g, '/')
        return Number(JSON.parse(atob(nutzlast)).k) || 0
    } catch {
        return 0
    }
}

/**
 * Anmeldung, die ohne Popup im selben Fenster lief — der Rücksprung legt sie
 * in localStorage ab. Wird dabei entfernt.
 *
 * @returns {object|null} Nachricht mit code, state, error
 */
export function ebayAnmeldungAbholen() {
    try {
        const gemerkt = JSON.parse(localStorage.getItem(ART) || 'null')
        if (gemerkt?.type !== ART) return null
        localStorage.removeItem(ART)
        return gemerkt
    } catch {
        return null // kein localStorage: nichts abzuholen
    }
}

/**
 * @param {object} optionen
 * @param {function(): number} optionen.channelId      Kanal, der verbunden wird
 * @param {function(object, number)} optionen.onConnected  nach Erfolg: Antwort (account, import_since) und Kanal
 * @param {function(string)} optionen.onError          lesbare Fehlermeldung
 * @param {function()} optionen.onCancelled            bei eBay abgebrochen
 */
export function useEbayConnect({ channelId, onConnected, onError, onCancelled }) {
    const shop = useShop()
    const verbindet = ref(false)
    let erwarteterZustand = ''
    let popup = null
    let waechter = null

    function aufraeumen() {
        clearInterval(waechter)
        waechter = null
    }

    /**
     * Öffnet die Anmeldung bei eBay
     *
     * Das Fenster geht sofort beim Klick auf, sonst hielte es der Browser für
     * unerwünscht, sobald vorher gespeichert wird.
     *
     * @param {function(): Promise<boolean>} vorher  läuft vor der Anmeldung; false bricht ab
     */
    async function verbinden(vorher = null) {
        aufraeumen()
        verbindet.value = true
        popup = window.open('', ART, 'width=520,height=760')
        const bereit = vorher ? await vorher() : true
        const antwort = bereit ? await shop.fetchEbayConnectUrl(channelId()) : null
        if (!antwort?.url) {
            popup?.close()
            verbindet.value = false
            if (bereit) onError(shop.error.value)
            return
        }
        erwarteterZustand = new URL(antwort.url).searchParams.get('state') || ''
        if (!popup) {
            // Popup blockiert: im selben Fenster, der Rücksprung legt den Code in localStorage
            window.location.href = antwort.url
            return
        }
        popup.location.href = antwort.url
        // Fenster ohne Anmeldung geschlossen: der Knopf wird wieder frei. Eine
        // Antwort, die doch noch kommt, gilt weiterhin.
        waechter = setInterval(() => {
            if (!popup.closed) return
            aufraeumen()
            verbindet.value = false
        }, 1000)
    }

    async function abschliessen(nachricht) {
        aufraeumen()
        erwarteterZustand = ''
        if (nachricht.error || !nachricht.code) {
            verbindet.value = false
            onCancelled()
            return
        }
        verbindet.value = true
        const kanal = ebayKanalAusZustand(nachricht.state) || channelId()
        const ergebnis = await shop.finishEbayConnect(kanal, nachricht.code, nachricht.state)
        verbindet.value = false
        if (ergebnis) await onConnected(ergebnis, kanal)
        else onError(shop.error.value)
    }

    function empfangen(ereignis) {
        const nachricht = ereignis.data
        if (!nachricht || nachricht.type !== ART) return
        // Nur die Antwort auf den eigenen Aufruf — in der Ansicht „Verkaufskanäle“
        // hören mehrere Karten zu. Den Code prüft das Backend ohnehin.
        const meine = nachricht.state
            ? nachricht.state === erwarteterZustand
                || (!erwarteterZustand && ebayKanalAusZustand(nachricht.state) === channelId())
            : Boolean(erwarteterZustand)
        if (meine) abschliessen(nachricht)
    }

    onMounted(() => window.addEventListener('message', empfangen))
    onBeforeUnmount(() => {
        aufraeumen()
        window.removeEventListener('message', empfangen)
    })

    return { verbindet, verbinden, abschliessen }
}
