// src/features/shop/composables/useShop.js
//
// Datenzugriff des Shop-Admin-Panels. Alle Aufrufe gehen an /api/shop/ und
// damit an den Mitarbeiter-Zugang der Erweiterung — der Kundenzugang unter
// /shop/ ist ein anderer Einstiegspunkt und von hier nicht erreichbar.

import { ref } from 'vue'
import { useI18n } from 'vue-i18n'
import axios from 'axios'

const API_URL = '/api/shop/'

/**
 * Code und lesbare Meldung aus einer Fehlerantwort des Backends
 *
 * Im Fehlerfall steht in `text` nur der Code (etwa API_DATABASE_ERROR), die
 * Einzelheiten in `payload` oder `debug`. Ist der Code übersetzt, steht die
 * Übersetzung vorn und die Einzelheit dahinter — Mitarbeiter brauchen sie, um
 * den Fehler weiterzugeben. Sonst bleibt nur die Einzelheit, im Notfall ein
 * allgemeiner Satz; der blanke Code nie.
 *
 * @param {object} antwort response.data einer Anfrage an /api/shop/
 * @param {object} i18n    { t, te } aus useI18n()
 * @param {string} ersatz  Übersetzungsschlüssel, wenn nichts Lesbares vorliegt
 * @returns {{code: string, text: string}}
 */
export function shopFehler(antwort, { t, te }, ersatz = 'ShopView.errors.API_ERROR') {
    // Keine JSON-Antwort: Netz weg oder der Server kam nicht bis zur Ausgabe
    if (!antwort || typeof antwort !== 'object') {
        return { code: 'NETWORK_ERROR', text: t('ShopView.errors.NETWORK_ERROR') }
    }
    // api.call.php hängt bei unerwarteten Fehlern die Meldung an den Code an
    const [code, ...rest] = String(antwort.text || 'API_ERROR').split(':')
    const detail = [antwort.debug, antwort.payload, rest.join(':')]
        .find(wert => typeof wert === 'string' && wert.trim() && wert !== code)
        ?.trim()
    const schluessel = `ShopView.errors.${code.trim()}`
    if (te(schluessel)) {
        return { code: code.trim(), text: detail ? `${t(schluessel)} (${detail})` : t(schluessel) }
    }
    return { code: code.trim(), text: detail || t(ersatz) }
}

export function useShop() {
    const i18n = useI18n()
    const loading = ref(false)
    const error = ref(null)
    const errorCode = ref(null)
    /** Nutzdaten einer Fehlerantwort (Kleinanzeigen-Dienst: Bildschirmfoto, Adresse) */
    const errorPayload = ref(null)

    function fehlerSetzen(antwort) {
        const { code, text } = shopFehler(antwort, i18n)
        errorCode.value = code
        error.value = text
        errorPayload.value = antwort?.payload ?? null
    }

    /**
     * Ruft eine Aktion des Shop-Backends auf
     *
     * Fehler landen in error und werden nicht geworfen: die Ansichten zeigen
     * sie an, statt mit einer leeren Seite abzubrechen. error ist schon der
     * lesbare Satz, errorCode der Code des Backends für Abfragen.
     */
    async function call(action, params = {}) {
        loading.value = true
        error.value = null
        errorCode.value = null
        errorPayload.value = null
        try {
            const response = await axios.post(API_URL, { action, ...params })
            if (response.data?.success === false) {
                fehlerSetzen(response.data)
                return null
            }
            return response.data?.payload ?? null
        } catch (e) {
            fehlerSetzen(e?.response?.data)
            return null
        } finally {
            loading.value = false
        }
    }

    // ── Kleinanzeigen (dev/shop-kleinanzeigen.md) ──
    /** Board des Kanals: Kennzahlen, Vorschläge, Entwürfe, Online, Verkauft, Anfragen */
    const fetchKleinanzeigenBoard = (channel_id) => call('getKleinanzeigenBoard', channel_id ? { channel_id } : {})
    const fetchKleinanzeigenAd = (parts_id, channel_id) => call('getKleinanzeigenAd', { parts_id, channel_id })
    const saveKleinanzeigenAd = (daten) => call('saveKleinanzeigenAd', daten)
    const addKleinanzeigenParts = (parts_ids, channel_id) => call('addKleinanzeigenParts', { parts_ids, channel_id })
    const setKleinanzeigenAdState = (parts_id, channel_id, state, url = '') =>
        call('setKleinanzeigenAdState', { parts_id, channel_id, state, url })
    const sellKleinanzeigenAd = (daten) => call('sellKleinanzeigenAd', daten)
    const setKleinanzeigenLeadStatus = (lead_id, daten) => call('setKleinanzeigenLeadStatus', { lead_id, ...daten })
    const importKleinanzeigenLeads = (channel_id) => call('importKleinanzeigenLeads', { channel_id })
    const generateKleinanzeigenText = (parts_id, channel_id, hint, ai_model) =>
        call('generateKleinanzeigenText', { parts_id, channel_id, hint, ai_model })
    const suggestKleinanzeigenReply = (lead_id, ai_model) => call('suggestKleinanzeigenReply', { lead_id, ai_model })
    const fetchKleinanzeigenImagesZip = (parts_id, channel_id) => call('getKleinanzeigenImagesZip', { parts_id, channel_id })
    const fetchKleinanzeigenFeedUrl = (channel_id) => call('getKleinanzeigenFeedUrl', { channel_id })
    // Kleinanzeigen-Dienst (Headless-Browser, dev/shop-kleinanzeigen.md Teil 2)
    const fetchKleinanzeigenWorkerStatus = (channel_id, check = false) => call('getKleinanzeigenWorkerStatus', { channel_id, check })
    const saveKleinanzeigenSession = (channel_id, cookies) => call('saveKleinanzeigenSession', { channel_id, cookies })
    /** Kategoriebaum von Kleinanzeigen: Blätter als Pfade für die Auswahl */
    const fetchKleinanzeigenCategories = () => call('getKleinanzeigenCategories')
    const syncKleinanzeigenCategories = (channel_id) => call('syncKleinanzeigenCategories', { channel_id })
    const publishKleinanzeigenAd = (parts_id, channel_id) => call('publishKleinanzeigenAd', { parts_id, channel_id })
    const deleteKleinanzeigenAd = (parts_id, channel_id) => call('deleteKleinanzeigenAd', { parts_id, channel_id })
    const extendKleinanzeigenAd = (parts_id, channel_id) => call('extendKleinanzeigenAd', { parts_id, channel_id })
    const syncKleinanzeigenAds = (channel_id) => call('syncKleinanzeigenAds', { channel_id })
    const replyKleinanzeigenLead = (lead_id, text) => call('replyKleinanzeigenLead', { lead_id, text })

    // ── eBay (dev/shop-ebay.md) ──
    /** Board: Kanal, Kennzahlen, Prüfung der Käufer, Verkäufe, Artikel im Kanal, Vorschläge */
    const fetchEbayBoard = (channel_id) => call('getEbayBoard', channel_id ? { channel_id } : {})
    const fetchEbayListings = (channel_id) => call('getEbayListings', { channel_id })
    /** what: orders, listings oder all */
    const syncEbay = (channel_id, what = 'all') => call('syncEbay', { channel_id, what })
    const fetchEbayConnectUrl = (channel_id) => call('getEbayConnectUrl', { channel_id })
    const finishEbayConnect = (channel_id, code, state) => call('finishEbayConnect', { channel_id, code, state })
    /** customer_id 0 = neuer Kunde aus den Käuferdaten */
    const decideEbayOrder = (order_id, customer_id, update_address = false) =>
        call('decideEbayOrder', { order_id, customer_id, update_address })
    const acceptEbayOrderSuggestions = (channel_id, order_ids = []) => call('acceptEbayOrderSuggestions', { channel_id, order_ids })
    const setEbayOrderState = (order_id, state) => call('setEbayOrderState', { order_id, state })
    const shipEbayOrder = (order_id, tracking_number, carrier) => call('shipEbayOrder', { order_id, tracking_number, carrier })
    const linkEbayListing = (listing_id, parts_id) => call('linkEbayListing', { listing_id, parts_id })
    const unlinkEbayListing = (listing_id, dismiss = false) => call('unlinkEbayListing', { listing_id, dismiss })
    const acceptEbayListingSuggestions = (channel_id, listing_ids = []) => call('acceptEbayListingSuggestions', { channel_id, listing_ids })
    const createEbayListingParts = (channel_id, listing_ids, take_stock) => call('createEbayListingParts', { channel_id, listing_ids, take_stock })
    const addEbayParts = (channel_id, parts_ids) => call('addEbayParts', { channel_id, parts_ids })
    // Produktseiten
    const fetchEbayPage = (parts_id, channel_id) => call('getEbayPage', { parts_id, channel_id })
    const fetchEbayRequiredAspects = (parts_id, channel_id) => call('getEbayRequiredAspects', { parts_id, channel_id })
    const previewEbayPage = (parts_id, channel_id, page) => call('previewEbayPage', { parts_id, channel_id, page })
    const saveEbayPage = (parts_id, channel_id, page, publish = false) => call('saveEbayPage', { parts_id, channel_id, page, publish })
    const generateEbayPage = (parts_id, channel_id, daten) => call('generateEbayPage', { parts_id, channel_id, ...daten })
    const searchEbayCategories = (channel_id, q) => call('searchEbayCategories', { channel_id, q })
    const searchEbayParts = (q) => call('searchEbayParts', { q })
    const searchEbayCustomers = (q) => call('searchEbayCustomers', { q })

    /** Einrichtungsstand: was fehlt, was schränkt ein */
    const fetchStatus = () => call('getShopStatus')

    /** Bestellungen des Shops */
    const fetchOrders = (params = {}) => call('getShopOrders', params)

    /**
     * Bestell- oder Lieferstatus von Hand setzen (dev/shop-bestellstatus.md)
     *
     * @param {number} ar_id Rechnung der Bestellung
     * @param {string} kind 'order' oder 'delivery'
     * @param {string} status neuer Status, '' = automatisch
     */
    const setOrderStatus = (ar_id, kind, status) => call('setShopOrderStatus', { ar_id, kind, status })

    /** Bestell- und Lieferstatus einer Rechnung, null wenn sie keine Shop-Bestellung ist */
    const fetchOrderStatus = (ar_id) => call('getShopOrderStatus', { ar_id })

    /** Rechnungen mit schwebender PayPal-Zahlung */
    const fetchPendingPayments = () => call('getPendingPayments')

    /** Fragt die schwebenden Zahlungen bei PayPal nach */
    const reconcilePayments = () => call('reconcileShopPayments')

    /** Verkaufte Artikel: wie oft, welche Menge, aktueller Preis ({ channel_id, days }) */
    const fetchSoldParts = (params = {}) => call('getShopSoldParts', params)

    /** Eingegangene Widerrufe */
    const fetchWithdrawals = (params = {}) => call('getShopWithdrawals', params)

    /** Merkt einen Widerruf als bearbeitet vor */
    const setWithdrawalProcessed = (id, processed) =>
        call('setShopWithdrawalProcessed', { id, processed })

    /** Shop-Angaben eines Artikels; listed = steht im Shop */
    const fetchPartShopData = (parts_id) => call('getPartShopData', { parts_id })

    /** Speichert die Shop-Angaben — und nimmt den Artikel damit in den Shop */
    const savePartShopData = (daten) => call('savePartShopData', daten)

    /** Nimmt den Artikel aus dem Shop */
    const deletePartShopData = (parts_id) => call('deletePartShopData', { parts_id })

    /** Bild für einen Marktplatz-Kanal hochladen (inhalt als data:-Adresse) — es kommt in die Medienbibliothek */
    const uploadChannelImage = (parts_id, channel, filename, data) =>
        call('uploadShopChannelImage', { parts_id, channel, filename, data })

    /** Bilder der Medienbibliothek (Dateinamen) einem Marktplatz-Kanal zuordnen */
    const assignChannelImages = (parts_id, channel, names) =>
        call('assignShopChannelImages', { parts_id, channel, names })

    /**
     * Bild aus einem Marktplatz-Kanal entfernen
     *
     * keep: Bilder, die die offene Artikelkarte noch führt — sie bleiben in
     * der Medienbibliothek, auch wenn sie sonst niemand mehr verwendet.
     */
    const deleteChannelImage = (image_id, keep = []) => call('deleteShopChannelImage', { image_id, keep })

    /** Reihenfolge der Bilder eines Marktplatz-Kanals setzen; das erste ist das Hauptbild */
    const sortChannelImages = (parts_id, channel, ids) => call('sortShopChannelImages', { parts_id, channel, ids })

    /** Bilder aus einem anderen Kanal übernehmen */
    const copyChannelImages = (parts_id, from, to) => call('copyShopChannelImages', { parts_id, from, to })

    /** Nimmt einen Artikel in die Veröffentlichung auf */
    const publishPart = (parts_id) => call('publishShopPart', { parts_id })

    /**
     * Veröffentlicht einen Artikel sofort in allen Verkaufskanälen,
     * mit channel_id nur in diesem
     *
     * Je Kanal, in dem er angeboten wird, ein Auftrag; der Läufer startet
     * gleich dafür. Antwort: channels (queued, skipped, message je Kanal),
     * job_ids, started, running, start_error.
     */
    const publishPartAll = (parts_id, channel_id = 0) => call('publishShopPartAll', { parts_id, channel_id })

    /** Nimmt alle Artikel des Shops in die Veröffentlichung auf */
    const publishAll = (channel_ids = []) => call('publishShopAll', { channel_ids })

    /**
     * Veröffentlichungs-Aufträge, seitenweise
     *
     * filter: page (ab 1), per_page, state ('open', 'done', 'failed', leer =
     * alle) und function (Auftragsart, leer = alle). Liefert jobs, total,
     * page, per_page und counts (open, done, failed, ok) — die Zähler gelten
     * über alle Seiten.
     */
    const fetchPublishJobs = (filter = {}) => call('getShopPublishJobs', filter)

    /**
     * Startet den Läufer im Hintergrund und kehrt sofort zurück
     *
     * Leere Liste heißt: alle offenen. Den Fortschritt liefert danach
     * fetchPublishStatus(). Läuft schon ein anderer Lauf, kommt
     * `started: false` zurück — er nimmt die Aufträge ohnehin mit.
     */
    const runPublishJobs = (ids = []) => call('runShopPublishJobs', { ids })

    /**
     * Installiert die Shop-Benutzerschnittstelle in der Webseite
     *
     * Paket abgleichen und die Webseite bauen — was sonst der Läufer im Cron
     * tut. Kehrt sofort zurück wie runPublishJobs(); `job_id` ist der
     * Auftrag, der dafür läuft.
     */
    const installPortalUi = (channel_ids = [], start = true) => call('installPortalUi', { channel_ids, start })

    /**
     * Stand der Veröffentlichung
     *
     * running, starting, aborted, die Meldungen des laufenden oder letzten
     * Laufs und seine Bilanz — gleich, ob ihn der Cron oder das Panel
     * gestartet hat.
     */
    const fetchPublishStatus = () => call('getShopPublishStatus')

    /**
     * Ausgabe des Laufs, in dem ein Auftrag erledigt wurde
     *
     * id, itime, finished und output (Zeilen, getrennt durch Zeilenumbruch).
     */
    const fetchPublishRunOutput = (id) => call('getShopPublishRunOutput', { id })

    /**
     * Löscht die erfolgreich erledigten Aufträge
     *
     * Fehlgeschlagene und offene bleiben stehen. Der Läufer räumt außerdem
     * regelmäßig nach der eingestellten Aufbewahrungsfrist.
     */
    const cleanupPublishJobs = () => call('cleanupShopPublishJobs')

    /**
     * Löscht ausgewählte erledigte Aufträge
     *
     * Für gelesene Fehlermeldungen. Offene bleiben stehen, auch wenn sie in
     * der Auswahl sind. Mit failed = true löscht das Backend alle
     * fehlgeschlagenen, über alle Seiten der Liste.
     */
    const deletePublishJobs = (ids = [], failed = false) => call('deleteShopPublishJobs', { ids, failed })

    /** Öffnet fehlgeschlagene Aufträge wieder; run = sofort ausführen, sonst für den Cron */
    const retryPublishJobs = (ids = [], run = true) => call('retryShopPublishJobs', { ids, run })

    return {
        loading,
        error,
        errorCode,
        errorPayload,
        publishPart,
        publishPartAll,
        publishAll,
        fetchPublishJobs,
        runPublishJobs,
        installPortalUi,
        fetchPublishStatus,
        fetchPublishRunOutput,
        cleanupPublishJobs,
        deletePublishJobs,
        retryPublishJobs,
        fetchPartShopData,
        savePartShopData,
        deletePartShopData,
        uploadChannelImage,
        assignChannelImages,
        deleteChannelImage,
        sortChannelImages,
        copyChannelImages,
        fetchStatus,
        fetchOrders,
        fetchKleinanzeigenBoard,
        fetchKleinanzeigenAd,
        saveKleinanzeigenAd,
        addKleinanzeigenParts,
        setKleinanzeigenAdState,
        sellKleinanzeigenAd,
        setKleinanzeigenLeadStatus,
        importKleinanzeigenLeads,
        generateKleinanzeigenText,
        suggestKleinanzeigenReply,
        fetchKleinanzeigenImagesZip,
        fetchKleinanzeigenFeedUrl,
        fetchKleinanzeigenWorkerStatus,
        saveKleinanzeigenSession,
        fetchKleinanzeigenCategories,
        syncKleinanzeigenCategories,
        publishKleinanzeigenAd,
        deleteKleinanzeigenAd,
        extendKleinanzeigenAd,
        syncKleinanzeigenAds,
        replyKleinanzeigenLead,
        fetchEbayBoard,
        fetchEbayListings,
        syncEbay,
        fetchEbayConnectUrl,
        finishEbayConnect,
        decideEbayOrder,
        acceptEbayOrderSuggestions,
        setEbayOrderState,
        shipEbayOrder,
        linkEbayListing,
        unlinkEbayListing,
        acceptEbayListingSuggestions,
        createEbayListingParts,
        addEbayParts,
        searchEbayCategories,
        fetchEbayPage,
        fetchEbayRequiredAspects,
        previewEbayPage,
        saveEbayPage,
        generateEbayPage,
        searchEbayParts,
        searchEbayCustomers,
        setOrderStatus,
        fetchOrderStatus,
        fetchPendingPayments,
        reconcilePayments,
        fetchSoldParts,
        fetchWithdrawals,
        setWithdrawalProcessed,
    }
}
