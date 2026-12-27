// src/core/views/config/tabs/shopDefaultsConfig.js
//
// Felder des Einstellungen-Tabs der Shop-Erweiterung. Die Namen entsprechen
// den shop_*-Schlüsseln in defaults_oserp, angelegt von
// backend/upstall/shop/company_schema.sql.
//
// Hier stehen nur Einstellungen für den ganzen Mandanten. Was einer Instanz
// gehört — Shop-Schlüssel, Adressen und Verzeichnisse der Webseite,
// Vorlagensatz, HugoCMS, PayPal, Mails, eBay-Zugang —, steht seit
// dev/shop-mehrere-kanaele.md in der Karte des Verkaufskanals, in der eigenen
// Ansicht „Verkaufskanäle" (src/features/shop/views/shop.channels.vue).

// help: Langfassung in der Hilfsanzeige (help-panel.vue, Klick auf das
// Info-Symbol) — crm_fields.*_long; zusammengehörige Felder teilen sich einen Text.
const shopDefaultsConfig = [
    { name: "shop_access", type: "headline", icon: "mdi-cart-outline", label: "crm_fields.shopAccess" },

    { name: "shop_cart_lifetime_hours", type: "input", inputType: "number", size: 5, fieldstyle: "max-width: 15ch", label: "crm_fields.shopCartLifetimeHours", tooltip: "crm_fields.shopCartLifetimeHours_help", help: "crm_fields.shopCartLifetimeHours_long" },
    { name: "shop_context_lifetime_hours", type: "input", inputType: "number", size: 5, fieldstyle: "max-width: 15ch", label: "crm_fields.shopContextLifetimeHours", tooltip: "crm_fields.shopContextLifetimeHours_help", help: "crm_fields.shopContextLifetimeHours_long" },

    { name: "shop_invoicing", type: "headline", icon: "mdi-receipt-text-outline", label: "crm_fields.shopInvoicing" },

    { name: "shop_contact_login", type: "dynamic-select", source: "employees", itemTitle: "name", itemValue: "login", fieldstyle: "max-width: 60ch", label: "crm_fields.shopContactLogin", tooltip: "crm_fields.shopContactLogin_help", help: "crm_fields.shopContactLogin_long" },
    { name: "shop_target_account", type: "input", size: 40, fieldstyle: "max-width: 40ch", label: "crm_fields.shopTargetAccount", tooltip: "crm_fields.shopTargetAccount_help", help: "crm_fields.shopAccounts_long" },
    { name: "shop_incoming_account", type: "input", size: 40, fieldstyle: "max-width: 40ch", label: "crm_fields.shopIncomingAccount", tooltip: "crm_fields.shopIncomingAccount_help", help: "crm_fields.shopAccounts_long" },
    { name: "shop_standard_taxzone", type: "input", size: 30, fieldstyle: "max-width: 30ch", label: "crm_fields.shopStandardTaxzone", tooltip: "crm_fields.shopStandardTaxzone_help", help: "crm_fields.shopCustomerDefaults_long" },
    { name: "shop_standard_currency", type: "input", size: 10, fieldstyle: "max-width: 15ch", label: "crm_fields.shopStandardCurrency", tooltip: "crm_fields.shopStandardCurrency_help", help: "crm_fields.shopCustomerDefaults_long" },
    { name: "shop_tax_included", type: "checkbox", label: "crm_fields.shopTaxIncluded", tooltip: "crm_fields.shopTaxIncluded_help", help: "crm_fields.shopTaxIncluded_long" },
    { name: "shop_active_price_source", type: "input", size: 40, fieldstyle: "max-width: 40ch", label: "crm_fields.shopActivePriceSource", tooltip: "crm_fields.shopActivePriceSource_help", help: "crm_fields.shopActivePriceSource_long" },
    // Lagerplatz für Verkäufe (dev/shop-verkaufskanaele.md, O14): Rechnungen aus
    // HugoShop und eBay buchen die Waren von hier aus. Leer = keine Buchung.
    // Die Auswahl „Lager – Platz" lädt der Tab (quellen.shopStockBins).
    { name: "shop_stock_bin_id", type: "dynamic-select", source: "shopStockBins", itemTitle: "title", itemValue: "value", fieldstyle: "max-width: 60ch", label: "crm_fields.shopStockBinId", tooltip: "crm_fields.shopStockBinId_help", help: "crm_fields.shopStockBinId_long" },
    // Dropshipping (2026-11-13): „Nur Dropshipping" macht jeden Artikel zum
    // Dropshipping-Artikel (shop_part_dropshipping) — ein Lagerplatz ist dann
    // nicht nötig. Einzelne Artikel kennzeichnet die Shop-Karte des Artikels.
    // Die Angebotsmenge gilt für Marktplätze (shop_part_offer_quantity).
    { name: "shop_dropshipping_default", type: "checkbox", label: "crm_fields.shopDropshippingDefault", tooltip: "crm_fields.shopDropshippingDefault_help", help: "crm_fields.shopDropshipping_long" },
    // Standard-Lieferbedingung: gilt für Dropshipping-Artikel, wenn weder der
    // Artikel noch der Verkaufskanal eine vorgibt (shop_part_delivery). Die
    // Auswahl lädt der Tab (quellen.shopDeliveryTerms); add: Plus-Symbol am
    // Feld, der Tab öffnet den Dialog zum Anlegen einer Lieferbedingung.
    { name: "shop_dropshipping_delivery_term_id", type: "dynamic-select", source: "shopDeliveryTerms", itemTitle: "title", itemValue: "value", fieldstyle: "max-width: 60ch", add: { label: "ShopView.deliveryTerm.add" }, label: "crm_fields.shopDropshippingDeliveryTerm", tooltip: "crm_fields.shopDropshippingDeliveryTerm_help", help: "crm_fields.shopDropshipping_long" },
    { name: "shop_dropshipping_quantity", type: "input", inputType: "number", size: 5, fieldstyle: "max-width: 15ch", label: "crm_fields.shopDropshippingQuantity", tooltip: "crm_fields.shopDropshippingQuantity_help", help: "crm_fields.shopDropshipping_long" },

    // Verkaufskanäle (dev/shop-mehrere-kanaele.md): eigene Ansicht im
    // Shop-Menü (shop-channels); hier nur der Verweis dorthin.
    { name: "shop_sales_channels", type: "component", component: "sales-channels-link" },

    // Länder (dev/shop-versand.md, Schritt 3): Zuordnung der Freitexte aus den
    // Adressen zu ISO-Codes — Grundlage für Versandkosten und Lieferländer.
    // Eigene Tabellen, deshalb eine Komponente.
    { name: "shop_countries", type: "component", component: "countries" },

    { name: "shop_shipping", type: "headline", icon: "mdi-truck-outline", label: "crm_fields.shopShipping" },

    // Einen Versandartikel für alle gibt es nicht mehr: jede Versandart hat
    // ihren eigenen. Ohne Versandart läuft der Versand als „Standard" ohne
    // Kosten, und die Shop-Übersicht warnt.
    // Die Freigrenze steht je Kanal in der Ansicht „Verkaufskanäle"
    // (dev/shop-versand.md, Entscheidung 4)

    // Versandarten, Länderzonen und Preise (dev/shop-versand.md, Schritt 4):
    // eigene Ansicht im Shop-Menü (shop-shipping); hier nur der Verweis dorthin
    { name: "shop_shipping_methods", type: "component", component: "shipping-methods-link" },

    { name: "shop_payment", type: "headline", icon: "mdi-bank-outline", label: "crm_fields.shopPayment" },

    { name: "shop_payment_account_owner", type: "input", size: 40, fieldstyle: "max-width: 40ch", label: "crm_fields.shopPaymentAccountOwner", tooltip: "crm_fields.shopPaymentAccountOwner_help", help: "crm_fields.shopPaymentBankDetails_long" },
    { name: "shop_payment_bank", type: "input", size: 40, fieldstyle: "max-width: 40ch", label: "crm_fields.shopPaymentBank", tooltip: "crm_fields.shopPaymentBank_help", help: "crm_fields.shopPaymentBankDetails_long" },
    { name: "shop_payment_iban", type: "input", size: 34, fieldstyle: "max-width: 35ch", label: "crm_fields.shopPaymentIban", tooltip: "crm_fields.shopPaymentIban_help", help: "crm_fields.shopPaymentBankDetails_long" },
    { name: "shop_payment_bic", type: "input", size: 11, fieldstyle: "max-width: 20ch", label: "crm_fields.shopPaymentBic", tooltip: "crm_fields.shopPaymentBic_help", help: "crm_fields.shopPaymentBankDetails_long" },

    // Name, den PayPal dem Kunden als Empfänger zeigt (brand_name des
    // Auftrags). Leer: der Firmenname aus den Firmendaten. Nicht der
    // Kontoinhaber — bei einer Person als Inhaber stünde sonst deren Name
    { name: "shop_paypal", type: "headline", icon: "mdi-credit-card-outline", label: "crm_fields.shopPaypal" },

    { name: "shop_paypal_brand_name", type: "input", size: 40, fieldstyle: "max-width: 40ch", label: "crm_fields.shopPaypalBrandName", tooltip: "crm_fields.shopPaypalBrandName_help", help: "crm_fields.shopPaypalBrandName_long" },

    // Lieferstatus für den Kunden (dev/shop-bestellstatus.md): Anzeige auf der
    // Rechnungsseite im Shop und Mail bei Änderung — nur HugoShop, Vorgabe aus.
    // Bestell- und Lieferstatus selbst stehen in der Liste der Bestellungen.
    { name: "shop_orders", type: "headline", icon: "mdi-package-variant-closed", label: "crm_fields.shopOrders" },

    { name: "shop_delivery_status_show", type: "checkbox", label: "crm_fields.shopDeliveryStatusShow", tooltip: "crm_fields.shopDeliveryStatusShow_help", help: "crm_fields.shopDeliveryStatus_long" },
    { name: "shop_delivery_status_mail", type: "checkbox", label: "crm_fields.shopDeliveryStatusMail", tooltip: "crm_fields.shopDeliveryStatusMail_help", help: "crm_fields.shopDeliveryStatus_long" },

    { name: "shop_publish", type: "headline", icon: "mdi-upload-outline", label: "crm_fields.shopPublish" },

    // Nach wie vielen Tagen der Läufer erfolgreich erledigte Aufträge aus der
    // Warteschlange löscht. 0 schaltet das ab; fehlgeschlagene Aufträge
    // bleiben immer stehen. Webseiten-Verzeichnisse und Bau-Programm gibt es
    // nicht mehr — gebaut wird in HugoCMS (Einstellungen je HugoShop).
    { name: "shop_job_retention_days", type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 15ch", label: "crm_fields.shopJobRetentionDays", tooltip: "crm_fields.shopJobRetentionDays_help", help: "crm_fields.shopJobRetentionDays_long" },
    { name: "shop_thumbnail_size", type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 15ch", label: "crm_fields.shopThumbnailSize", tooltip: "crm_fields.shopThumbnailSize_help", help: "crm_fields.shopThumbnailSize_long" },
    // Bildformat, das der Dialog beim Hochladen von Produktbildern vorbelegt
    // (original = beibehalten). Welche Formate dieser Server schreiben kann,
    // lädt der Tab (quellen.shopImageFormats) — AVIF braucht GD mit AVIF oder ffmpeg.
    { name: "shop_image_format", type: "dynamic-select", source: "shopImageFormats", clearable: false, fieldstyle: "max-width: 40ch", label: "crm_fields.shopImageFormat", tooltip: "crm_fields.shopImageFormat_help", help: "crm_fields.shopImageFormat_long" },

    // Medien außerhalb (dev/shop-medienbibliothek.md): eigene Verzeichnisse
    // der Medienbibliothek, auch außerhalb des Backend-Verzeichnisses — etwa
    // die einer Webseite auf demselben Rechner. Leer = Vorgabe
    // backend/data/<db>/shop/media/<bereich>. Der Schalter
    // shop_media_dir_internal („Ablage in OpensourceERP“) blendet die drei
    // Pfade aus (hiddenWhen) und setzt sie außer Kraft; eingetragene Pfade
    // bleiben gespeichert.
    { name: "shop_media_dirs", type: "headline", icon: "mdi-folder-image", label: "crm_fields.shopMediaDirs" },
    { name: "shop_media_dir_internal", type: "checkbox", label: "crm_fields.shopMediaDirInternal", tooltip: "crm_fields.shopMediaDirInternal_help", help: "crm_fields.shopMediaDirInternal_long" },
    { name: "shop_media_dir_images", type: "path", hiddenWhen: { field: "shop_media_dir_internal", value: true }, size: 80, fieldstyle: "max-width: 80ch", label: "crm_fields.shopMediaDirImages", tooltip: "crm_fields.shopMediaDir_help", help: "crm_fields.shopMediaDir_long" },
    { name: "shop_media_dir_thumbnails", type: "path", hiddenWhen: { field: "shop_media_dir_internal", value: true }, size: 80, fieldstyle: "max-width: 80ch", label: "crm_fields.shopMediaDirThumbnails", tooltip: "crm_fields.shopMediaDir_help", help: "crm_fields.shopMediaDir_long" },
    { name: "shop_media_dir_downloads", type: "path", hiddenWhen: { field: "shop_media_dir_internal", value: true }, size: 80, fieldstyle: "max-width: 80ch", label: "crm_fields.shopMediaDirDownloads", tooltip: "crm_fields.shopMediaDir_help", help: "crm_fields.shopMediaDir_long" },
    // Vorgabe für neu angelegte HugoShops; je HugoShop in der Kanalkarte (media_transfer)
    { name: "shop_media_transfer_default", type: "checkbox", label: "crm_fields.shopMediaTransferDefault", tooltip: "crm_fields.shopMediaTransferDefault_help", help: "crm_fields.shopMediaTransferDefault_long" },

    // eBay: nur, was für alle eBay-Kanäle gilt — Zugang und Richtlinien stehen
    // je eBay-Kanal in seiner Karte (shop-channels). Die Adresse von
    // OpensourceERP braucht eBay für die Artikelbilder und für die
    // Rücksprungadresse der Anmeldung (backend/webhook/ebay-oauth.php).
    { name: "shop_ebay", type: "headline", icon: "mdi-store-outline", label: "crm_fields.shopEbay", keywords: ["ebay", "marktplatz", "runame"] },
    { name: "ebay_channels", type: "component", component: "ebay-channels-link" },
    { name: "ebay_public_host", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.ebayPublicHost", tooltip: "crm_fields.ebayPublicHost_help", help: "crm_fields.ebayPublicHost_long" },

    // Kleinanzeigen-Dienst (dev/shop-kleinanzeigen.md, Teil 2): Headless-Chrome
    // auf diesem Server, der die Anzeigen bei kleinanzeigen.de einstellt —
    // für alle Kleinanzeigen-Kanäle derselbe; Zugang des Kontos je Kanal
    { name: "kleinanzeigen_worker", type: "headline", icon: "mdi-tag-outline", label: "crm_fields.kleinanzeigenWorker" },

    { name: "kleinanzeigen_worker_enabled", type: "checkbox", label: "crm_fields.kleinanzeigenWorkerEnabled", tooltip: "crm_fields.kleinanzeigenWorkerEnabled_help", help: "crm_fields.kleinanzeigenWorker_long" },
    { name: "kleinanzeigen_worker_url", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.kleinanzeigenWorkerUrl", tooltip: "crm_fields.kleinanzeigenWorkerUrl_help", help: "crm_fields.kleinanzeigenWorker_long" },
    { name: "kleinanzeigen_worker_token", type: "password", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.kleinanzeigenWorkerToken", tooltip: "crm_fields.kleinanzeigenWorkerToken_help", help: "crm_fields.kleinanzeigenWorker_long" },
    // Das Bildformat der Anzeigen steht seit 2026-11-18 je Kanal in der
    // Kanalkarte (image_format, shopChannelSettingsConfig.js)

    { name: "shop_search", type: "headline", icon: "mdi-magnify", label: "crm_fields.shopSearch" },

    { name: "shop_search_weighting", type: "input", size: 10, fieldstyle: "max-width: 20ch", label: "crm_fields.shopSearchWeighting", tooltip: "crm_fields.shopSearchWeighting_help", help: "crm_fields.shopSearchWeighting_long" },
];

export default shopDefaultsConfig;
