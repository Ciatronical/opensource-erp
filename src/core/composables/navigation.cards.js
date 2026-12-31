// src/core/composables/navigation.cards.js
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'
import { oserpStore } from '@/core/stores/oserp.store.js'

/**
 * Composable für die Navigation-Menü-Struktur
 * Generiert Menüs basierend auf Features und Berechtigungen
 */
export function useNavigationCards() {
    const oserp = oserpStore()
    const { t } = useI18n()

    const cards = computed(() => {
        const result = []

        // Feature-basiertes Menü: lxcars
        if (oserp.isLxCars()) {
            const lxcarsItems = [
                { title: t('CarView.orderSearch'), to: { name: 'order-search' } },
                { title: t('CarView.newCarFromScan'), to: { name: 'car-new-from-scan' } },
                '-',
                { title: t('CarView.newCar'), to: { name: 'fahrzeug-neu' } },
                { title: t('CarView.manageCars'), to: { name: 'search', query: { tab: 'vehicle' } } }
            ]
            const mechMode = oserp.getClientDefaultValue('lxcars_mechanic_mode', '0')
            if (mechMode === '1' || mechMode === 'true' || mechMode === true) {
                lxcarsItems.push('-')
                lxcarsItems.push({ title: t('MechanicView.title'), to: { name: 'mechanic' } })
            }
            // Werkstattplaner: Aufträge je Mechaniker und Uhrzeit einplanen (Schalter feature_werkstattplaner)
            if (oserp.isWorkshopPlannerEnabled()) {
                lxcarsItems.push('-')
                lxcarsItems.push({ title: t('PlannerView.title'), to: { name: 'lxcars-planner' } })
            }
            // Bestellkorb der Online-Teilesuche: gesammelte Teile je Lieferant bestellen
            if (oserp.isPartSearchEnabled() && oserp.checkPermission(['sales_order_edit', 'purchase_order_edit'])) {
                lxcarsItems.push('-')
                lxcarsItems.push({ title: t('PartSearch.basket.menu'), to: { name: 'part-search-basket' } })
            }
            // Hella Gutmann mega macs als Seite (docs/features/gutmann.md)
            if (oserp.isGutmannEnabled()) {
                lxcarsItems.push('-')
                lxcarsItems.push({ title: t('GutmannView.title'), to: { name: 'gutmann' } })
            }
            result.push({ title: t('CarView.title'), icon: 'mdi-car', items: lxcarsItems })
        }

        // Shop-Erweiterung
        if (oserp.isExtensionEnabled('shop')) {
            const shopItems = [
                { title: t('ShopView.menu.overview'), to: { name: 'shop-overview' } },
                { title: t('ShopView.orders.title'), to: { name: 'shop-orders' } },
                { title: t('ShopView.sales.title'), to: { name: 'shop-sales' } },
                { title: t('ShopView.withdrawals.title'), to: { name: 'shop-withdrawals' } }
            ]
            // Artikel im Shop: die Artikelliste des Kerns, vorgefiltert auf „Nur
            // im Shop angebotene“ — dasselbe Ziel wie in der Shop-Übersicht
            shopItems.push({ title: t('ShopView.parts.title'), to: { name: 'article-list', query: { shop: 'offered' } } })
            // Sortiment: lesen mit den Rechten der Artikelpflege, ändern nur
            // mit edit_shop_config (backend/api/shop/assortment.php)
            if (oserp.checkPermission('shop_part_edit') || oserp.checkPermission('edit_shop_config')) {
                shopItems.push({ title: t('ShopView.assortment.title'), to: { name: 'shop-assortment' } })
            }
            // Lieferanten: Abkürzung in die Suche des Kerns, auf Lieferanten gestellt —
            // von dort geht es zum Artikelabgleich des Lieferanten
            shopItems.push({ title: t('ShopView.menu.vendors'), to: { name: 'search', query: { type: 'vendor' } } })
            // Kleinanzeigen-Board (dev/shop-kleinanzeigen.md): lesen wie die
            // Bestellungen, Anzeigen und Verkäufe mit den Rechten der Artikelpflege
            shopItems.push({ title: t('ShopView.kleinanzeigen.title'), to: { name: 'shop-kleinanzeigen' } })
            // eBay-Board (dev/shop-ebay.md): Prüfung der Käufer, Verkäufe, Angebote
            shopItems.push({ title: t('ShopView.ebay.title'), to: { name: 'shop-ebay' } })
            // Verkaufskanäle einrichten: nur mit dem Recht, das die Kanal-API verlangt
            if (oserp.checkPermission('edit_shop_config')) {
                shopItems.push('-')
                shopItems.push({ title: t('ShopView.channelConfig.title'), to: { name: 'shop-channels' } })
                shopItems.push({ title: t('ShopView.shippingConfig.title'), to: { name: 'shop-shipping' } })
            }
            result.push({
                title: t('ShopView.menu.title'),
                icon: 'mdi-storefront',
                items: shopItems
            })
        }

        // KI-Trading steht im Benutzermenü der Kopfzeile (navbar.view.vue) —
        // jeder Mitarbeiter hat sein eigenes Handelssystem

        // Immoabrechnung: eigenes Menü nur mit aktiver Erweiterung
        if (oserp.isImmo()) {
            result.push({
                title: t('immo.menu.title'),
                icon: 'mdi-home-city-outline',
                items: [
                    { title: t('immo.nav.group.overview'), to: { name: 'immo' } },
                    { title: t('immo.nav.group.objects'), to: { name: 'immo-objects' } },
                    { title: t('immo.nav.group.tenants'), to: { name: 'immo-contracts' } },
                    { title: t('immo.nav.group.money'), to: { name: 'immo-money-bank' } },
                    { title: t('immo.nav.group.billing'), to: { name: 'immo-billing' } },
                    { title: t('immo.nav.group.documents'), to: { name: 'immo-documents' } },
                    { title: t('immo.nav.group.acquisition'), to: { name: 'immo-acquisition' } },
                    { title: t('immo.nav.group.tasks'), to: { name: 'immo-processes' } },
                    '-',
                    { title: t('immo.nav.group.admin'), to: { name: 'immo-settings' } }
                ]
            })
        }

        // Stammdaten-Menü
        result.push(
            {
                title: t('MasterDataMenu.title'),
                icon: 'mdi-database',
                items: [
                    { title: t('MasterDataMenu.editCustomer'), to: { name: 'current-customer-edit' } },
                    { title: t('MasterDataMenu.newCustomer'), to: { name: 'customer-new' } },
                    { title: t('MasterDataMenu.manageCustomers'), to: { name: 'customer-vendor' } },
                    { title: t('MasterDataMenu.search'), to: { name: 'search' } },
                    { title: t('MasterDataMenu.newArticle'), to: { name: 'article-new' } },
                    { title: t('MasterDataMenu.manageArticles'), to: { name: 'article-list' } },
                    '-',
                    { title: t('MasterDataMenu.newVendor'), to: { name: 'vendor-new' } },
                    '-',
                    { title: t('FollowUpView.title'), to: { name: 'follow-up' } },
                    { title: t('CalendarView.title'), to: { name: 'calendar' } }
                ]
            }
        )

        // Kontakt-Menü
        const contactItems = [
            // Mitarbeiter-Chat: keine eigene Seite, sondern das Chatfenster rechts
            { title: t('Chat.title'), action: 'chat' },
            '-',
            { title: t('ContactMenu.callHistory'), to: { name: 'call-history' } },
            '-',
            { title: t('ContactMenu.emails'), to: { name: 'emails' } },
            { title: t('ContactMenu.whatsapp'), to: { name: 'whatsapp' } },
            { title: t('ContactMenu.sms'), to: { name: 'sms' } },
            { title: t('ContactMenu.telegram'), to: { name: 'telegram' } },
            // Später senden: keine eigene Seite, sondern die Liste der geplanten Nachrichten
            { title: t('ContactMenu.scheduled'), action: 'scheduled' },
        ]
        // Briefe: kivitendo-Rechte für Verkaufs- bzw. Einkaufsbriefe
        if (oserp.checkPermission('sales_letter_edit') || oserp.checkPermission('purchase_letter_edit')) {
            contactItems.push({ title: t('ContactMenu.letters'), to: { name: 'letters' } })
            // Rundschreiben an viele Kunden/Lieferanten — dieselben Rechte wie Briefe
            contactItems.push({ title: t('ContactMenu.mailings'), to: { name: 'mailings' } })
        }
        contactItems.push('-', { title: t('Tafel.title'), to: { name: 'tafel' } })
        if (oserp.isLxCars()) {
            contactItems.push('-')
            contactItems.push({ title: t('CarView.huSerienbrief'), to: { name: 'hu-serienbrief' } })
        }
        result.push(
            {
                title: t('ContactMenu.title'),
                icon: 'mdi-message-text',
                items: contactItems
            }
        )

        // Verkauf-Menü
        result.push(
            {
                title: t('SalesMenu.title'),
                icon: 'mdi-cash-register',
                items: [
                    { title: t('SalesMenu.newQuotation'), to: { name: 'quotation-new' } },
                    '-',
                    { title: t('SalesMenu.newOrder'), to: { name: 'order-new' } },
                    '-',
                    { title: t('SalesMenu.newInvoice'), to: { name: 'invoice-new' } },
                    '-',
                    // Beleglisten
                    { title: t('SalesMenu.manageQuotations'), to: { name: 'quotation-list' } },
                    { title: t('SalesMenu.manageOrders'), to: { name: 'order-list' } },
                    { title: t('SalesMenu.manageInvoices'), to: { name: 'invoice-list' } },
                    { title: t('SalesMenu.manageDeliveryOrders'), to: { name: 'delivery-order-list' } },
                    { title: t('SalesMenu.manageCreditNotes'), to: { name: 'credit-note-list' } },
                    // Abgeschaltet (Firmenkonfiguration → Features): kein Menüpunkt,
                    // die Übersicht bleibt über die Karte am Auftrag erreichbar
                    ...(oserp.isRecurringEnabled()
                        ? ['-', { title: t('SalesMenu.recurringInvoices'), to: { name: 'recurring-invoices' } }]
                        : [])
                ]
            }
        )

        // Lager-Menü
        const warehouseItems = [
            { title: t('WarehouseView.tabs.stock'), to: { name: 'warehouse' } },
            '-',
            { title: t('WarehouseView.scanner.title'), to: { name: 'warehouse-scanner' } }
        ]
        // Spezialwerkzeug ordnet Werkzeuge Fahrzeugen zu — nur mit LxCars sinnvoll
        if (oserp.isLxCars()) {
            warehouseItems.push('-')
            warehouseItems.push({ title: t('SpecialToolsView.title'), to: { name: 'special-tools' } })
        }
        result.push(
            {
                title: t('WarehouseView.title'),
                icon: 'mdi-warehouse',
                items: warehouseItems
            }
        )

        // Buchhaltung (direkter Link, kein Untermenü)
        // Ein Menüpunkt genügt: das Cockpit zeigt die anstehende Arbeit als
        // Kacheln, alles Seltene findet die Befehlspalette (Strg+K).
        result.push(
            {
                title: t('AccountingView.menu.title'),
                icon: 'mdi-calculator-variant',
                to: { name: 'accounting-overview' }
            }
        )

        // Wiki (direkter Link, kein Untermenü)
        result.push(
            {
                title: t('WikiMenu.title'),
                icon: 'mdi-book-open-variant',
                to: { name: 'wiki-list' }
            }
        )

        // LED-Anzeige (direkter Link, nur mit aktiver Erweiterung)
        if (oserp.isExtensionEnabled('ledwall')) {
            result.push(
                {
                    title: t('LedwallView.menu'),
                    icon: 'mdi-led-strip-variant',
                    to: { name: 'ledwall' }
                }
            )
        }

        // Personal-Menü
        const hrItems = [
            { title: t('HrMenu.hub'), to: { name: 'hr' } },
            '-',
            { title: t('HrMenu.vacation'), to: { name: 'hr-vacation' } }
        ]
        // Lohnabrechnung: nur mit dem Recht Personalverwaltung
        if (oserp.canManageHr()) {
            hrItems.splice(2, 0, { title: t('HrMenu.payroll'), to: { name: 'hr-payroll' } })
        }
        // Leistung der Mechaniker: nur mit LxCars und passendem Recht
        if (oserp.canSeeMechanicPerformance()) {
            hrItems.push({ title: t('HrMenu.performance'), to: { name: 'hr-performance' } })
        }
        result.push(
            {
                title: t('HrMenu.title'),
                icon: 'mdi-account-group',
                items: hrItems
            }
        )

        return result
    })

    return {
        cards
    }
}
