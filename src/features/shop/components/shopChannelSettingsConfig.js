// src/features/shop/components/shopChannelSettingsConfig.js
//
// Einstellungen einer Instanz in der Kanalkarte (dev/shop-mehrere-kanaele.md,
// Schritt 5). Je Art die Felder, die bis dahin im Reiter „Shop" unter ihren
// alten Schlüsseln (shop_*, ebay_*) standen. Die Namen sind die Schlüssel in
// sales_channel_shop.settings bzw. — bei type "password" —
// sales_channel_secret_shop, wie shop_channel_setting_keys() im Schema sie
// nennt. Das Backend nimmt nur diese an.
//
// Darstellung über shop-config-field.component.vue wie im Reiter „Shop";
// Beschriftungen und Hilfetexte sind dieselben (crm_fields.*).
//
// optional: das Feld darf leer bleiben (eine Vorgabe greift oder die Funktion
// entfällt) und trägt „(optional)“. hint: Satz unter dem Feld, wenn das an
// einer Bedingung hängt. Auswahlfelder mit fester Vorgabe bleiben ohne Zusatz.

// Zugang, Adresse der Webseite, HugoCMS und Vorlagensatz gehören seit dem
// Kundenportal der Webseite (Firmenkonfiguration → Kundenportal, dev/kundenportal.md); der
// Kanal wählt in der Karte nur noch seine Webseite. Die Gruppe HugoCMS bleibt
// ohne Felder: „Verbindung prüfen“ liest die Freigaben, an denen sich die
// Adressmuster unten ausrichten.
const hugoshop = [
    {
        name: "hugocms",
        type: "group",
        icon: "mdi-web-sync",
        label: "crm_fields.shopHugoCms",
        tooltip: "ShopView.channelConfig.hugocmsViaWebsite",
        action: "hugocmsTest",
        fields: [],
    },

    { name: "adressen", type: "headline", label: "crm_fields.shopLinks" },

    // help: Langfassung in der Hilfsanzeige (help-panel.vue, Klick auf das
    // Info-Symbol) wie im Kundenportal — crm_fields.*_long. Die drei
    // Medienmuster teilen sich einen Text.

    { name: "products_link", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.shopProductsLink", tooltip: "crm_fields.shopProductsLink_help", help: "crm_fields.shopProductsLink_long" },
    { name: "category_link", optional: true, type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.shopCategoryLink", tooltip: "crm_fields.shopCategoryLink_help", help: "crm_fields.shopCategoryLink_long" },
    // Schlüssel im Front Matter, aus dem Hugo die Kategorieseiten bildet; mit
    // category_link liegt der Shop einer Webseite mit eigener Themen-Taxonomie
    // unter /shop/kategorien/ (shopChannelCategoryPaths)
    { name: "category_taxonomy", optional: true, type: "input", size: 30, fieldstyle: "max-width: 50ch", label: "crm_fields.shopCategoryTaxonomy", tooltip: "crm_fields.shopCategoryTaxonomy_help", help: "crm_fields.shopCategoryTaxonomy_long" },
    // Bezeichnung der Übersicht in den Brotkrumen der Produktseiten
    // (Vorgabe Kategorien), etwa „Sortiment“
    { name: "category_title", optional: true, type: "input", size: 30, fieldstyle: "max-width: 60ch", label: "crm_fields.shopCategoryTitle", tooltip: "crm_fields.shopCategoryTitle_help", help: "crm_fields.shopCategoryTitle_long" },
    { name: "thumbnails_link", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.shopThumbnailsLink", tooltip: "crm_fields.shopThumbnailsLink_help", help: "crm_fields.shopMediaLinks_long" },
    { name: "images_link", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.shopImagesLink", tooltip: "crm_fields.shopImagesLink_help", help: "crm_fields.shopMediaLinks_long" },
    { name: "downloads_link", optional: true, type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.shopDownloadsLink", tooltip: "crm_fields.shopDownloadsLink_help", help: "crm_fields.shopMediaLinks_long" },

    { name: "veroeffentlichung", type: "headline", label: "crm_fields.shopPublish" },

    // Veröffentlicht wird immer über HugoCMS (2026-10-07): OSERP schreibt in
    // die Bereitstellung, überträgt an HugoCMS und lässt dort bauen. Wohin
    // die Produktseiten gehören, legt HugoCMS fest (Freigaben,
    // dev/shop-hugocms-verzeichnisse.md) — die Gruppe HugoCMS ganz oben zeigt sie an.
    // Seiten bei Preisänderungen automatisch neu schreiben (V22) und was beim
    // Abschalten des HugoShops mit den Seiten geschieht (V16)
    { name: "auto_publish", type: "checkbox", label: "crm_fields.shopAutoPublish", tooltip: "crm_fields.shopAutoPublish_help", help: "crm_fields.shopAutoPublish_long" },
    // Medien der Bibliothek mit dem Lauf an HugoCMS übertragen. Aus für
    // Webseiten, deren Medien im selben Dateisystem liegen wie die Bibliothek
    // (Firmenkonfiguration → Shop: Verzeichnisse der Medienbibliothek) und
    // die der Webserver direkt ausliefert
    { name: "media_transfer", type: "checkbox", label: "crm_fields.shopMediaTransfer", tooltip: "crm_fields.shopMediaTransfer_help", help: "crm_fields.shopMediaTransfer_long" },
    {
        name: "channel_off_pages", type: "select", fieldstyle: "max-width: 60ch",
        items: [
            { title: "crm_fields.shopChannelOffPagesDraft", value: "draft" },
            { title: "crm_fields.shopChannelOffPagesRemove", value: "remove" },
        ],
        label: "crm_fields.shopChannelOffPages", tooltip: "crm_fields.shopChannelOffPages_help", help: "crm_fields.shopChannelOffPages_long"
    },

    { name: "mail", type: "headline", label: "crm_fields.shopMail" },

    { name: "invoice_mail_subject", optional: true, type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.shopInvoiceMailSubject", tooltip: "crm_fields.shopInvoiceMailSubject_help", help: "crm_fields.shopInvoiceMailSubject_long" },
    { name: "order_mail_to", optional: true, hint: "crm_fields.fieldHintNoMail", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.shopOrderMailTo", tooltip: "crm_fields.shopOrderMailTo_help", help: "crm_fields.shopOrderMailTo_long" },
    { name: "withdrawal_mail_to", optional: true, hint: "crm_fields.fieldHintNoMail", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.shopWithdrawalMailTo", tooltip: "crm_fields.shopWithdrawalMailTo_help", help: "crm_fields.shopWithdrawalMailTo_long" },

    { name: "paypal", type: "headline", label: "crm_fields.shopPaypal" },

    // Der Schalter entscheidet, welches Paar gilt; die Karte des aktiven ist
    // hervorgehoben (M2: PayPal je HugoShop)
    { name: "paypal_sandbox", type: "checkbox", label: "crm_fields.shopPaypalSandbox", tooltip: "crm_fields.shopPaypalSandbox_help", help: "crm_fields.shopPaypalSandbox_long" },
    {
        name: "paypal_payment_method_preference", type: "select", fieldstyle: "max-width: 45ch",
        items: [
            { title: "IMMEDIATE_PAYMENT_REQUIRED", value: "IMMEDIATE_PAYMENT_REQUIRED" },
            { title: "UNRESTRICTED", value: "UNRESTRICTED" },
        ],
        label: "crm_fields.shopPaypalPaymentMethodPreference", tooltip: "crm_fields.shopPaypalPaymentMethodPreference_help", help: "crm_fields.shopPaypalPaymentMethodPreference_long"
    },
    {
        type: "group",
        name: "paypal_sandbox_group",
        icon: "mdi-test-tube",
        label: "crm_fields.shopPaypalSandboxGroup",
        tooltip: "crm_fields.shopPaypalSandboxGroup_help",
        activeWhen: { field: "paypal_sandbox", value: true },
        fields: [
            { name: "paypal_sandbox_client_id", optional: true, hint: "crm_fields.fieldHintPaypal", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.shopPaypalSandboxClientId", tooltip: "crm_fields.shopPaypalSandboxClientId_help", help: "crm_fields.shopPaypalCredentials_long" },
            { name: "paypal_sandbox_secret", optional: true, type: "password", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.shopPaypalSandboxSecret", tooltip: "crm_fields.shopPaypalSandboxSecret_help", help: "crm_fields.shopPaypalCredentials_long" },
            // Erzwingt Fehlerantworten von PayPal — wirkt nur in der Testumgebung
            { name: "paypal_mock_response", optional: true, type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.shopPaypalMockResponse", tooltip: "crm_fields.shopPaypalMockResponse_help", help: "crm_fields.shopPaypalMockResponse_long" },
        ],
    },
    {
        type: "group",
        name: "paypal_live_group",
        icon: "mdi-cash-multiple",
        label: "crm_fields.shopPaypalLiveGroup",
        tooltip: "crm_fields.shopPaypalLiveGroup_help",
        activeWhen: { field: "paypal_sandbox", value: false },
        fields: [
            { name: "paypal_live_client_id", optional: true, hint: "crm_fields.fieldHintPaypal", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.shopPaypalLiveClientId", tooltip: "crm_fields.shopPaypalLiveClientId_help", help: "crm_fields.shopPaypalCredentials_long" },
            { name: "paypal_live_secret", optional: true, type: "password", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.shopPaypalLiveSecret", tooltip: "crm_fields.shopPaypalLiveSecret_help", help: "crm_fields.shopPaypalCredentials_long" },
        ],
    },
]

// eBay: je Kanal ein eBay-Konto (M4). Die Adresse für die Bilder
// (ebay_public_host) gilt für den ganzen Mandanten und bleibt im Reiter „Shop".
// action ebayPanel: Verbindungstest, Bestellabruf und Stand dieses Kanals.
const ebay = [
    {
        name: "ebay_zugang",
        type: "group",
        icon: "mdi-shopping",
        label: "crm_fields.shopEbay",
        tooltip: "crm_fields.shopEbay_help",
        action: "ebayPanel",
        fields: [
            {
                name: "environment", type: "select", fieldstyle: "max-width: 30ch",
                items: [
                    { title: "crm_fields.ebayEnvironmentProduction", value: "production" },
                    { title: "crm_fields.ebayEnvironmentSandbox", value: "sandbox" },
                ],
                label: "crm_fields.ebayEnvironment", tooltip: "crm_fields.ebayEnvironment_help", help: "crm_fields.ebayEnvironment_long"
            },
            { name: "marketplace_id", optional: true, type: "input", size: 20, fieldstyle: "max-width: 35ch", label: "crm_fields.ebayMarketplaceId", tooltip: "crm_fields.ebayMarketplaceId_help", help: "crm_fields.ebayMarketplaceId_long" },
            { name: "client_id", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.ebayClientId", tooltip: "crm_fields.ebayClientId_help", help: "crm_fields.ebayCredentials_long" },
            { name: "client_secret", type: "password", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.ebayClientSecret", tooltip: "crm_fields.ebayClientSecret_help", help: "crm_fields.ebayCredentials_long" },
            // „Mit eBay verbinden“ (dev/shop-ebay.md): eBay-Name der Rücksprungadresse;
            // das Refresh-Token holt dann die Anmeldung selbst. before: über dem Feld
            // steht die Rücksprungadresse, für die eBay den RuName vergibt
            { name: "ru_name", type: "input", before: "ebayAcceptUrl", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.ebayRuName", tooltip: "crm_fields.ebayRuName_help", help: "crm_fields.ebayRuName_long" },
            { name: "refresh_token", type: "password", after: "ebayConnect", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.ebayRefreshToken", tooltip: "crm_fields.ebayRefreshToken_help", help: "crm_fields.ebayRefreshToken_long" },
            { name: "default_category_id", optional: true, hint: "crm_fields.fieldHintCategory", type: "input", ebayCategory: true, size: 20, fieldstyle: "max-width: 30ch", label: "crm_fields.ebayCategoryId", tooltip: "crm_fields.ebayCategoryId_help", help: "crm_fields.ebayListingDefaults_long" },
            {
                name: "default_condition", type: "select", fieldstyle: "max-width: 40ch",
                items: [
                    { title: "ShopView.ebayCondition.NEW", value: "NEW" },
                    { title: "ShopView.ebayCondition.USED_EXCELLENT", value: "USED_EXCELLENT" },
                    { title: "ShopView.ebayCondition.USED_GOOD", value: "USED_GOOD" },
                    { title: "ShopView.ebayCondition.USED_ACCEPTABLE", value: "USED_ACCEPTABLE" },
                    { title: "ShopView.ebayCondition.FOR_PARTS_OR_NOT_WORKING", value: "FOR_PARTS_OR_NOT_WORKING" },
                ],
                label: "crm_fields.ebayCondition", tooltip: "crm_fields.ebayCondition_help", help: "crm_fields.ebayListingDefaults_long"
            },
            // ebayList: Auswahlliste aus dem eBay-Konto (getEbaySellerSetup); ohne
            // Verbindung oder ohne Einträge bleibt das Feld frei beschreibbar.
            // after: darunter stehen die abweichenden Richtlinien je Versandart
            { name: "payment_policy_id", hint: "crm_fields.fieldHintNewListings", type: "input", before: "ebaySellerSetup", ebayList: "payment_policies", size: 30, fieldstyle: "max-width: 40ch", label: "crm_fields.ebayPaymentPolicy", tooltip: "crm_fields.ebayPaymentPolicy_help", help: "crm_fields.ebayPolicies_long" },
            { name: "return_policy_id", hint: "crm_fields.fieldHintNewListings", type: "input", ebayList: "return_policies", size: 30, fieldstyle: "max-width: 40ch", label: "crm_fields.ebayReturnPolicy", tooltip: "crm_fields.ebayReturnPolicy_help", help: "crm_fields.ebayPolicies_long" },
            { name: "fulfillment_policy_id", optional: true, hint: "crm_fields.fieldHintFulfillment", type: "input", after: "ebayShippingPolicies", ebayList: "fulfillment_policies", size: 30, fieldstyle: "max-width: 40ch", label: "crm_fields.ebayFulfillmentPolicy", tooltip: "crm_fields.ebayFulfillmentPolicy_help", help: "crm_fields.ebayPolicies_long" },
            { name: "merchant_location_key", hint: "crm_fields.fieldHintNewListings", type: "input", before: "ebayLocation", ebayList: "locations", size: 30, fieldstyle: "max-width: 40ch", label: "crm_fields.ebayLocationKey", tooltip: "crm_fields.ebayLocationKey_help", help: "crm_fields.ebayLocationKey_long" },
            // Bestellimport
            { name: "default_parts_id", optional: true, type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 40ch", label: "crm_fields.ebayDefaultPartsId", tooltip: "crm_fields.ebayDefaultPartsId_help", help: "crm_fields.ebayDefaultPartsId_long" },
            { name: "employee_login", optional: true, type: "dynamic-select", source: "channelEmployees", fieldstyle: "max-width: 60ch", label: "crm_fields.ebayEmployeeLogin", tooltip: "crm_fields.ebayEmployeeLogin_help" },
        ],
    },
    // Bildformat des Kanals (dev/shop-medienbibliothek.md, Schritt 3): leer =
    // jedes Bild, wie es in der Medienbibliothek liegt. Die Auswahl lädt die
    // Kanalverwaltung (quellen.ebayImageFormats) — was eBay annimmt und der
    // Server schreiben kann, kommt vom Server.
    { name: "image_format", type: "dynamic-select", source: "ebayImageFormats", clearable: false, fieldstyle: "max-width: 40ch", label: "crm_fields.channelImageFormat", tooltip: "crm_fields.channelImageFormat_help" },
    // Verkäufe mit Prüfung und übernommene Angebote (dev/shop-ebay.md)
    {
        name: "ebay_verkauf",
        type: "group",
        icon: "mdi-account-check-outline",
        label: "crm_fields.ebaySales",
        tooltip: "crm_fields.ebaySales_help",
        fields: [
            { name: "auto_invoice", type: "checkbox", label: "crm_fields.ebayAutoInvoice", tooltip: "crm_fields.ebayAutoInvoice_help", help: "crm_fields.ebayAutoInvoice_long" },
            { name: "import_since", optional: true, type: "input", inputType: "datetime-local", size: 20, fieldstyle: "max-width: 35ch", label: "crm_fields.ebayImportSince", tooltip: "crm_fields.ebayImportSince_help", help: "crm_fields.ebayImportSince_long" },
            {
                name: "legacy_sync", type: "select", fieldstyle: "max-width: 50ch",
                items: [
                    { title: "crm_fields.ebayLegacySyncOff", value: "off" },
                    { title: "crm_fields.ebayLegacySyncStock", value: "stock" },
                    { title: "crm_fields.ebayLegacySyncStockPrice", value: "stock_price" },
                ],
                label: "crm_fields.ebayLegacySync", tooltip: "crm_fields.ebayLegacySync_help", help: "crm_fields.ebayLegacySync_long"
            },
            { name: "default_buchungsgruppen_id", optional: true, type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 55ch", label: "crm_fields.ebayDefaultBuchungsgruppe", tooltip: "crm_fields.ebayDefaultBuchungsgruppe_help" },
        ],
    },
    // Produktseiten: Gestaltung und die Texte im Fuß jeder Seite
    {
        name: "ebay_seiten",
        type: "group",
        icon: "mdi-palette-outline",
        label: "crm_fields.ebayPages",
        tooltip: "crm_fields.ebayPages_help",
        fields: [
            {
                name: "page_template", type: "select", fieldstyle: "max-width: 30ch",
                items: [
                    { title: "ShopView.ebay.page.templates.klar", value: "klar" },
                    { title: "ShopView.ebay.page.templates.modern", value: "modern" },
                    { title: "ShopView.ebay.page.templates.kompakt", value: "kompakt" },
                ],
                label: "crm_fields.ebayPageTemplate", tooltip: "crm_fields.ebayPageTemplate_help", help: "crm_fields.ebayPages_long"
            },
            { name: "page_color", type: "input", inputType: "color", size: 10, fieldstyle: "max-width: 15ch", label: "crm_fields.ebayPageColor", tooltip: "crm_fields.ebayPageColor_help", help: "crm_fields.ebayPages_long" },
            { name: "page_shipping", optional: true, type: "textarea", rows: 3, fieldstyle: "max-width: 70ch", label: "crm_fields.ebayPageShipping", tooltip: "crm_fields.ebayPageShipping_help", help: "crm_fields.ebayPages_long" },
            { name: "page_returns", optional: true, type: "textarea", rows: 3, fieldstyle: "max-width: 70ch", label: "crm_fields.ebayPageReturns", tooltip: "crm_fields.ebayPageReturns_help", help: "crm_fields.ebayPages_long" },
            { name: "page_about", optional: true, type: "textarea", rows: 3, fieldstyle: "max-width: 70ch", label: "crm_fields.ebayPageAbout", tooltip: "crm_fields.ebayPageAbout_help", help: "crm_fields.ebayPages_long" },
        ],
    },
]

// Kleinanzeigen (dev/shop-kleinanzeigen.md): keine Schnittstelle — Konto nur
// zur Information und für die Anfragen aus dem Postfach, Standort und Vorgaben
// für die Anzeigen, Verkaufsabschluss, Feed für Sync-Werkzeuge.
// action kleinanzeigenPanel: Weg zum Board, Anfragen holen, Feed-Adressen.
const kleinanzeigen = [
    {
        name: "kleinanzeigen_konto",
        type: "group",
        icon: "mdi-bullhorn-outline",
        label: "crm_fields.kleinanzeigenAccount",
        tooltip: "crm_fields.kleinanzeigenAccount_help",
        action: "kleinanzeigenPanel",
        fields: [
            { name: "account_email", optional: true, type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.kleinanzeigenAccountEmail", tooltip: "crm_fields.kleinanzeigenAccountEmail_help" },
            { name: "location_zip", type: "input", size: 10, fieldstyle: "max-width: 15ch", label: "crm_fields.kleinanzeigenLocationZip", tooltip: "crm_fields.kleinanzeigenLocationZip_help" },
            { name: "location_city", optional: true, type: "input", size: 40, fieldstyle: "max-width: 40ch", label: "crm_fields.kleinanzeigenLocationCity", tooltip: "crm_fields.kleinanzeigenLocationCity_help" },
            { name: "lead_mail_folder", optional: true, type: "input", size: 30, fieldstyle: "max-width: 50ch", label: "crm_fields.kleinanzeigenLeadMailFolder", tooltip: "crm_fields.kleinanzeigenLeadMailFolder_help" },
            // Konto des Kleinanzeigen-Dienstes (Headless-Browser): die Anmeldung
            // macht der Benutzer im eigenen Browser und übergibt die Anmelde-IDs
            // in der Kanalkarte (shop-kleinanzeigen-status.vue); kein Passwort
            { name: "login_email", optional: true, type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.kleinanzeigenLoginEmail", tooltip: "crm_fields.kleinanzeigenLoginEmail_help" },
            { name: "contact_name", optional: true, type: "input", size: 40, fieldstyle: "max-width: 40ch", label: "crm_fields.kleinanzeigenContactName", tooltip: "crm_fields.kleinanzeigenContactName_help" },
        ],
    },

    { name: "vorgaben", type: "headline", label: "crm_fields.kleinanzeigenDefaults" },

    // Bildformat der Anzeigen: Kleinanzeigen nimmt nur JPEG und PNG. Leer =
    // Format der Datei beibehalten; was Kleinanzeigen nicht nimmt, geht als
    // JPEG hinaus (quellen.kleinanzeigenImageFormats, vom Server)
    { name: "image_format", type: "dynamic-select", source: "kleinanzeigenImageFormats", clearable: false, fieldstyle: "max-width: 40ch", label: "crm_fields.channelImageFormat", tooltip: "crm_fields.channelImageFormat_help" },

    {
        name: "price_type", type: "select", fieldstyle: "max-width: 30ch",
        items: [
            { title: "ShopView.kleinanzeigen.priceType.fixed", value: "fixed" },
            { title: "ShopView.kleinanzeigen.priceType.negotiable", value: "negotiable" },
            { title: "ShopView.kleinanzeigen.priceType.giveaway", value: "giveaway" },
        ],
        label: "crm_fields.kleinanzeigenPriceType", tooltip: "crm_fields.kleinanzeigenPriceType_help"
    },
    {
        name: "shipping", type: "select", fieldstyle: "max-width: 30ch",
        items: [
            { title: "ShopView.kleinanzeigen.shipping.both", value: "both" },
            { title: "ShopView.kleinanzeigen.shipping.shipping", value: "shipping" },
            { title: "ShopView.kleinanzeigen.shipping.pickup", value: "pickup" },
        ],
        label: "crm_fields.kleinanzeigenShipping", tooltip: "crm_fields.kleinanzeigenShipping_help"
    },
    // „Direkt kaufen“: Pflichtfrage im Anzeigenformular — der Dienst beantwortet sie mit dieser Vorgabe
    {
        name: "buy_now", type: "select", fieldstyle: "max-width: 30ch",
        items: [
            { title: "crm_fields.kleinanzeigenBuyNowNo", value: "0" },
            { title: "crm_fields.kleinanzeigenBuyNowYes", value: "1" },
        ],
        label: "crm_fields.kleinanzeigenBuyNow", tooltip: "crm_fields.kleinanzeigenBuyNow_help"
    },
    {
        name: "default_condition", type: "select", fieldstyle: "max-width: 30ch",
        items: [
            { title: "ShopView.kleinanzeigen.condition.new", value: "new" },
            { title: "ShopView.kleinanzeigen.condition.like_new", value: "like_new" },
            { title: "ShopView.kleinanzeigen.condition.very_good", value: "very_good" },
            { title: "ShopView.kleinanzeigen.condition.good", value: "good" },
            { title: "ShopView.kleinanzeigen.condition.ok", value: "ok" },
            { title: "ShopView.kleinanzeigen.condition.defective", value: "defective" },
        ],
        label: "crm_fields.kleinanzeigenCondition", tooltip: "crm_fields.kleinanzeigenCondition_help"
    },
    // Kategoriebaum von Kleinanzeigen (quellen.kleinanzeigenCategories, nur Blätter) — geladen über die Kanalkarte
    { name: "default_category", optional: true, type: "dynamic-autocomplete", source: "kleinanzeigenCategories", itemTitle: "path", itemValue: "path", emptyText: "crm_fields.kleinanzeigenCategoryEmpty", fieldstyle: "max-width: 70ch", label: "crm_fields.kleinanzeigenCategory", tooltip: "crm_fields.kleinanzeigenCategory_help" },
    {
        name: "text_style", type: "select", fieldstyle: "max-width: 30ch",
        items: [
            { title: "crm_fields.kleinanzeigenTextStyleFactual", value: "sachlich" },
            { title: "crm_fields.kleinanzeigenTextStylePromo", value: "werblich" },
        ],
        label: "crm_fields.kleinanzeigenTextStyle", tooltip: "crm_fields.kleinanzeigenTextStyle_help"
    },
    { name: "text_footer", optional: true, type: "textarea", rows: 4, fieldstyle: "max-width: 70ch", label: "crm_fields.kleinanzeigenTextFooter", tooltip: "crm_fields.kleinanzeigenTextFooter_help" },
    { name: "refresh_days", optional: true, type: "input", inputType: "number", size: 5, fieldstyle: "max-width: 45ch", label: "crm_fields.kleinanzeigenRefreshDays", tooltip: "crm_fields.kleinanzeigenRefreshDays_help" },

    { name: "verkauf", type: "headline", label: "crm_fields.kleinanzeigenSales" },

    { name: "default_customer_id", optional: true, type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 60ch", label: "crm_fields.kleinanzeigenDefaultCustomerId", tooltip: "crm_fields.kleinanzeigenDefaultCustomerId_help" },
    { name: "employee_login", optional: true, type: "dynamic-select", source: "channelEmployees", fieldstyle: "max-width: 60ch", label: "crm_fields.ebayEmployeeLogin", tooltip: "crm_fields.kleinanzeigenEmployeeLogin_help" },

    { name: "feed", type: "headline", label: "crm_fields.kleinanzeigenFeed" },

    // Erzeugt wird ein neuer Schlüssel im Browser; er steht in der Feed-Adresse
    { name: "feed_key", optional: true, type: "password", size: 60, fieldstyle: "max-width: 60ch", generate: true, label: "crm_fields.kleinanzeigenFeedKey", tooltip: "crm_fields.kleinanzeigenFeedKey_help" },
]

const shopChannelSettingsConfig = { hugoshop, ebay, kleinanzeigen }

/** Alle Felder einer Art, Gruppen aufgelöst — für Laden und Speichern */
export function channelSettingFields(typ) {
    return (shopChannelSettingsConfig[typ] || [])
        .flatMap(feld => (feld.type === 'group' ? (feld.fields || []) : [feld]))
        .filter(feld => feld.type !== 'headline')
}

export default shopChannelSettingsConfig
