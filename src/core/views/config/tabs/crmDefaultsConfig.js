// src/core/views/config/tabs/crmDefaultsConfig.js
//
// Allgemeine Einstellungen aus defaults_oserp. Eine Überschrift (type
// "headline") beginnt einen Abschnitt; auf welcher Seite der Firmenkonfiguration
// er steht, legt configCatalog.js fest. Gezeichnet werden die Felder von
// components/config-field.vue.

import { isOn } from '../configSections.js'

/**
 * eBay eingeschaltet, aber ohne Shop-Erweiterung: dann arbeitet der Kanal nicht (V14, V18)
 *
 * @param {Object} werte Firmenkonfiguration (defaults_oserp)
 * @param {Object} oserp oserpStore
 * @returns {boolean}
 */
export const ebayOhneShop = (werte, oserp) =>
    isOn(werte?.ebay_enabled) && !oserp.isExtensionEnabled('shop');

const crmDefaultsConfig = [
    { name: "debug", type: "headline", icon: "mdi-bug-outline", label: "crm_fields.debug" },

    { name: "debug", type: "checkbox", label: "crm_fields.debug", tooltip: "crm_fields.debug_help" },

    { name: "startup-view", type: "headline", icon: "mdi-home-outline", label: "crm_fields.start-view" },

    {
        name: "startup-view",
        type: "select",
        items: [
            { value: "customer-vendor", titleKey: "crm_fields.startViewCrm" },
            { value: "main-menu", titleKey: "crm_fields.startViewMenu" },
        ],
        label: "crm_fields.select-view"
    },

    // Farbschema der Oberfläche: Firmenstandard für alle Benutzer ohne eigene
    // Auswahl (Paletten: src/core/theme/palettes.js, Benutzer: theme_palette
    // in employee_config_oserp).
    { name: "appearance", type: "headline", icon: "mdi-palette-outline", keywords: ["farbe", "farben", "farbschema", "theme", "design", "aussehen", "dunkel", "firmenfarbe"], label: "crm_fields.appearance" },
    { name: "theme_palette", type: "component", component: "theme-palette" },

    // Einfacher Modus: welche Felder und Reiter die Kunden-/Lieferantenmaske im
    // einfachen Modus zeigt (Katalog: src/core/views/customer-vendor/cvFieldCatalog.js).
    // Der Benutzer schaltet in der Maske selbst um; hier steht nur der Firmenstandard.
    { name: "easymode", type: "headline", bare: true, keywords: ["einfacher modus", "vereinfacht", "kundenmaske", "kunde anlegen", "reiter"], label: "crm_fields.easymode" },
    { name: "cv_easymode", type: "component", component: "cv-easymode" },

    // Erweiterungen (LxCars und weitere Module) werden nicht mehr hier gepflegt,
    // sondern unter "Module und Funktionen" > "Erweiterungen". Sie liegen in der
    // Tabelle extensions_oserp, nicht in defaults_oserp.

    // KI-Schlüssel und Modelle stehen in aiDefaultsConfig.js.

    { name: "brevo", type: "headline", icon: "mdi-email-newsletter", keywords: ["newsletter", "marketing"], label: "crm_fields.brevo" },

    { name: "brevo_api_endpoint", type: "input", size: 60, label: "crm_fields.brevoApiEndpoint", tooltip: "crm_fields.brevoApiEndpoint_help" },
    { name: "brevo_api_key", type: "password", size: 60, label: "crm_fields.brevoApiKey", tooltip: "crm_fields.brevoApiKey_help" },
    { name: "brevo_api_test_enabled", type: "checkbox", label: "crm_fields.brevoApiTestEnabled", tooltip: "crm_fields.brevoApiTestEnabled_help" },
    { name: "brevo_api_test_recipient", type: "input", size: 60, label: "crm_fields.brevoApiTestRecipient", tooltip: "crm_fields.brevoApiTestRecipient_help", showIf: d => isOn(d.brevo_api_test_enabled) },

    { name: "misc", type: "headline", icon: "mdi-dots-horizontal-circle-outline", label: "crm_fields.misc" },

    { name: "list_limit", type: "input", inputType: "number", size: 10, label: "crm_fields.listLimit", tooltip: "crm_fields.listLimit_help" },

    { name: "phone_forwarding", type: "headline", icon: "mdi-phone-forward-outline", label: "ConfigView.phoneForwarding.title", help: "ConfigView.phoneForwarding.intro", component: "phone-forwarding", keywords: ["weiterleitung", "rufumleitung", "umleitung", "handy", "mobil", "feierabend", "wochenende", "urlaub", "betriebsferien", "forwarding", "asterisk", "leitung", "klingeldauer", "ansage", "ansagetext", "anrufbeantworter"] },

    { name: "phone_holidays", type: "headline", icon: "mdi-calendar-star", label: "ConfigView.phoneHolidays.title", help: "ConfigView.phoneHolidays.intro", keywords: ["feiertag", "feiertage", "bundesland", "heiligabend", "silvester", "weihnachten", "ostern", "brückentag", "holiday"] },

    { name: "holiday_region", type: "dynamic-select", source: "holidayRegions", clearable: false, default: "", label: "ConfigView.phoneHolidays.region", tooltip: "ConfigView.phoneHolidays.regionHelp" },
    { name: "phone_holidays_list", type: "component", component: "phone-holidays" },

    { name: "phone_sip", type: "headline", icon: "mdi-phone-voip", label: "ConfigView.phoneSip.title", help: "ConfigView.phoneSip.intro", component: "phone-sip", keywords: ["sip", "leitung", "amt", "nebenstelle", "telefon", "fritzbox", "registrierung", "zugang", "passwort", "asterisk"] },

    { name: "phoneintegration", type: "headline", icon: "mdi-phone-outline", keywords: ["telefon", "anruf", "asterisk", "tapi"], label: "crm_fields.phoneIntegration" },

    { name: "external_contexts", type: "input", size: 60, label: "crm_fields.externalContexts", tooltip: "crm_fields.externalContexts_help" },
    { name: "internal_phones", type: "input", size: 60, label: "crm_fields.internalPhones", tooltip: "crm_fields.internalPhones_help" },
    { name: "crmti_mobile_number", type: "input", size: 60, label: "crm_fields.mobileNumber", tooltip: "crm_fields.mobileNumber_help" },
    { name: "ip_asterisk", type: "input", size: 60, label: "crm_fields.asteriskIp", tooltip: "crm_fields.asteriskIp_help" },
    { name: "asterisk_passwd", type: "password", size: 60, label: "crm_fields.asteriskPassword", tooltip: "crm_fields.asteriskPassword_help" },

    { name: "whatsapp", type: "headline", icon: "mdi-whatsapp", keywords: ["messenger"], label: "crm_fields.whatsapp" },

    { name: "whatsapp_country_code", type: "input", size: 10, label: "crm_fields.whatsappCountryCode", tooltip: "crm_fields.whatsappCountryCode_help" },
    { name: "whatsapp_default_message", type: "input", size: 60, label: "crm_fields.whatsappDefaultMessage", tooltip: "crm_fields.whatsappDefaultMessage_help" },

    { name: "whatsapp_business_api", type: "headline", icon: "mdi-key-outline", label: "crm_fields.whatsappBusinessApi" },

    { name: "whatsapp_profile_picture", type: "component", component: "whatsapp-profile-picture" },

    { name: "whatsapp_access_token", type: "password", size: 60, label: "crm_fields.whatsappAccessToken", tooltip: "crm_fields.whatsappAccessToken_help" },
    { name: "whatsapp_phone_number_id", type: "input", size: 30, label: "crm_fields.whatsappPhoneNumberId", tooltip: "crm_fields.whatsappPhoneNumberId_help" },
    { name: "whatsapp_business_account_id", type: "input", size: 30, label: "crm_fields.whatsappBusinessAccountId", tooltip: "crm_fields.whatsappBusinessAccountId_help" },
    { name: "whatsapp_verify_token", type: "password", size: 30, label: "crm_fields.whatsappVerifyToken", tooltip: "crm_fields.whatsappVerifyToken_help" },

    { name: "whatsapp_templates", type: "headline", icon: "mdi-message-text-outline", label: "crm_fields.whatsappTemplates" },
    { name: "whatsapp_templates_manage", type: "component", component: "whatsapp-templates" },

    { name: "whatsapp_template_assignments", type: "headline", icon: "mdi-format-list-checks", label: "crm_fields.whatsappTplAssignments" },
    { name: "whatsapp_tpl_chat", type: "dynamic-select", source: "whatsapp_templates", itemTitle: "display_name", itemValue: "id", label: "crm_fields.whatsappTplChat", tooltip: "crm_fields.whatsappTplChat_help" },
    { name: "whatsapp_tpl_chat_document", type: "dynamic-select", source: "whatsapp_templates", itemTitle: "display_name", itemValue: "id", label: "crm_fields.whatsappTplChatDocument", tooltip: "crm_fields.whatsappTplChatDocument_help" },
    { name: "whatsapp_tpl_chat_image", type: "dynamic-select", source: "whatsapp_templates", itemTitle: "display_name", itemValue: "id", label: "crm_fields.whatsappTplChatImage", tooltip: "crm_fields.whatsappTplChatImage_help" },
    { name: "whatsapp_tpl_faktura", type: "dynamic-select", source: "whatsapp_templates", itemTitle: "display_name", itemValue: "id", label: "crm_fields.whatsappTplFaktura", tooltip: "crm_fields.whatsappTplFaktura_help" },
    { name: "whatsapp_tpl_hu", type: "dynamic-select", source: "whatsapp_templates", itemTitle: "display_name", itemValue: "id", label: "crm_fields.whatsappTplHu", tooltip: "crm_fields.whatsappTplHu_help" },
    { name: "whatsapp_tpl_reminder", type: "dynamic-select", source: "whatsapp_templates", itemTitle: "display_name", itemValue: "id", label: "crm_fields.whatsappTplReminder", tooltip: "crm_fields.whatsappTplReminder_help" },
    { name: "whatsapp_tpl_appointment_confirm", type: "dynamic-select", source: "whatsapp_templates", itemTitle: "display_name", itemValue: "id", label: "crm_fields.whatsappTplAppointmentConfirm", tooltip: "crm_fields.whatsappTplAppointmentConfirm_help" },
    { name: "whatsapp_tpl_address", type: "dynamic-select", source: "whatsapp_templates", itemTitle: "display_name", itemValue: "id", label: "crm_fields.whatsappTplAddress", tooltip: "crm_fields.whatsappTplAddress_help" },

    { name: "whatsapp_reminders", type: "headline", icon: "mdi-bell-ring-outline", label: "crm_fields.whatsappReminders" },
    { name: "whatsapp_reminder_enabled", type: "checkbox", label: "crm_fields.whatsappReminderEnabled", tooltip: "crm_fields.whatsappReminderEnabled_help" },
    { name: "whatsapp_reminder_hours", type: "input", inputType: "number", size: 10, label: "crm_fields.whatsappReminderHours", tooltip: "crm_fields.whatsappReminderHours_help", showIf: d => isOn(d.whatsapp_reminder_enabled) },

    { name: "mailings", type: "headline", icon: "mdi-bullhorn-outline", label: "crm_fields.mailings" },
    { name: "whatsapp_template_cost", type: "input", inputType: "number", size: 10, label: "crm_fields.whatsappTemplateCost", tooltip: "crm_fields.whatsappTemplateCost_help" },
    { name: "mailing_letter_cost", type: "input", inputType: "number", size: 10, label: "crm_fields.mailingLetterCost", tooltip: "crm_fields.mailingLetterCost_help" },

    // SMS über seven.io: Kontakt → SMS, Reiter SMS, Belege als Link, Rundschreiben und
    // die automatische Ausweiche, wenn eine WhatsApp nicht zugestellt werden kann.
    { name: "sms", type: "headline", icon: "mdi-message-processing-outline", label: "crm_fields.sms" },
    { name: "sms_api_key", type: "password", size: 60, label: "crm_fields.smsApiKey", tooltip: "crm_fields.smsApiKey_help" },
    { name: "sms_sender", type: "input", size: 16, label: "crm_fields.smsSender", tooltip: "crm_fields.smsSender_help" },
    { name: "sms_reply_hint", type: "input", size: 60, label: "crm_fields.smsReplyHint", tooltip: "crm_fields.smsReplyHint_help" },
    { name: "sms_cost", type: "input", inputType: "number", size: 10, label: "crm_fields.smsCost", tooltip: "crm_fields.smsCost_help" },
    { name: "sms_whatsapp_fallback", type: "checkbox", label: "crm_fields.smsWhatsappFallback", tooltip: "crm_fields.smsWhatsappFallback_help" },
    { name: "sms_link_days", type: "input", inputType: "number", size: 10, label: "crm_fields.smsLinkDays", tooltip: "crm_fields.smsLinkDays_help" },
    { name: "sms_signing_key", type: "password", size: 60, label: "crm_fields.smsSigningKey", tooltip: "crm_fields.smsSigningKey_help" },
    { name: "sms_setup", type: "component", component: "sms-setup" },

    { name: "telegram", type: "headline", icon: "mdi-send-circle-outline", keywords: ["bot", "messenger"], label: "crm_fields.telegram" },

    { name: "telegram_enabled", type: "checkbox", label: "crm_fields.telegramEnabled", tooltip: "crm_fields.telegramEnabled_help" },
    { name: "telegram_bot_token", type: "password", size: 60, label: "crm_fields.telegramBotToken", tooltip: "crm_fields.telegramBotToken_help" },
    { name: "telegram_bot_username", type: "input", size: 30, label: "crm_fields.telegramBotUsername", tooltip: "crm_fields.telegramBotUsername_help" },
    { name: "telegram_webhook_secret", type: "password", size: 30, label: "crm_fields.telegramWebhookSecret", tooltip: "crm_fields.telegramWebhookSecret_help" },

    // Später senden: In der Nachtruhe ist das Feld „Sendezeit" der Sendedialoge
    // mit ihrem Ende vorbelegt (src/core/composables/useScheduled.js). Leere
    // Zeiten bedeuten 20:00 und 08:00.
    { name: "send_times", type: "headline", icon: "mdi-send-clock-outline", keywords: ["später senden", "nachtruhe", "nacht", "nachts", "sendezeit", "zeitversetzt", "geplant", "morgens"], label: "crm_fields.sendTimes", help: "crm_fields.sendTimes_help" },
    { name: "send_night_hold", type: "checkbox", default: "true", label: "crm_fields.sendNightHold", tooltip: "crm_fields.sendNightHold_help" },
    { name: "send_night_from", type: "input", inputType: "time", size: 10, label: "crm_fields.sendNightFrom", tooltip: "crm_fields.sendNightFrom_help", showIf: d => d.send_night_hold == null || d.send_night_hold === '' || isOn(d.send_night_hold) },
    { name: "send_night_until", type: "input", inputType: "time", size: 10, label: "crm_fields.sendNightUntil", tooltip: "crm_fields.sendNightUntil_help", showIf: d => d.send_night_hold == null || d.send_night_hold === '' || isOn(d.send_night_hold) },

    { name: "payment", type: "headline", icon: "mdi-credit-card-outline", keywords: ["zahlung", "bezahlen", "ec", "kartenleser"], label: "crm_fields.payment" },

    { name: "ec_terminal_ip_address", type: "input", size: 20, label: "crm_fields.ecTerminalIp", tooltip: "crm_fields.ecTerminalIp_help" },
    { name: "ec_terminal_port", type: "input", inputType: "number", size: 10, label: "crm_fields.ecTerminalPort", tooltip: "crm_fields.ecTerminalPort_help" },
    { name: "ec_terminal_passwd", type: "password", size: 20, label: "crm_fields.ecTerminalPassword", tooltip: "crm_fields.ecTerminalPassword_help" },

    { name: "sumup", type: "headline", icon: "mdi-credit-card-wireless-outline", keywords: ["kartenleser", "kartenzahlung", "ec"], label: "crm_fields.sumup" },

    { name: "sumup_enabled", type: "checkbox", label: "crm_fields.sumupEnabled", tooltip: "crm_fields.sumupEnabled_help" },
    { name: "sumup_api_key", type: "password", size: 60, label: "crm_fields.sumupApiKey", tooltip: "crm_fields.sumupApiKey_help", showIf: d => isOn(d.sumup_enabled) },
    { name: "sumup_merchant_code", type: "input", size: 30, label: "crm_fields.sumupMerchantCode", tooltip: "crm_fields.sumupMerchantCode_help", showIf: d => isOn(d.sumup_enabled) },
    { name: "sumup_auto_send", type: "checkbox", label: "crm_fields.sumupAutoSend", tooltip: "crm_fields.sumupAutoSend_help", showIf: d => isOn(d.sumup_enabled) },
    { name: "sumup_print_copies", type: "input", inputType: "number", size: 10, label: "crm_fields.sumupPrintCopies", tooltip: "crm_fields.sumupPrintCopies_help", showIf: d => isOn(d.sumup_enabled) },
    { name: "sumup_reader_pairing", type: "component", component: "sumup-reader-pairing", showIf: d => isOn(d.sumup_enabled) },

    { name: "belegsuche", type: "headline", icon: "mdi-file-search-outline", label: "crm_fields.belegsuche" },

    { name: "belegsuche_enabled", type: "checkbox", label: "crm_fields.belegsucheEnabled", tooltip: "crm_fields.belegsucheEnabled_help" },
    { name: "belegsuche_time", type: "input", inputType: "time", size: 10, label: "crm_fields.belegsucheTime", tooltip: "crm_fields.belegsucheTime_help", showIf: d => isOn(d.belegsuche_enabled) },
    { name: "belegsuche_quellen", type: "component", component: "beleg-quellen" },

    // Briefversand (Hybridbrief): Briefe und Belege elektronisch beim Briefdienstleister
    // einliefern. PIN AG nimmt PDFs per SFTP/FTPS in einem vorkonfigurierten Ordner an,
    // LetterXpress über seine REST-API. Felder erscheinen je nach gewähltem Anbieter.
    { name: "eletter", type: "headline", icon: "mdi-mailbox-up-outline", keywords: ["brief", "post", "hybridbrief", "pin ag", "letterxpress", "sftp", "einschreiben"], label: "crm_fields.eletter" },

    {
        name: "eletter_provider",
        type: "select",
        items: [
            { value: "", titleKey: "crm_fields.eletterProviderNone" },
            { value: "pinag", titleKey: "crm_fields.eletterProviderPinag" },
            { value: "letterxpress", titleKey: "crm_fields.eletterProviderLetterxpress" }
        ],
        label: "crm_fields.eletterProvider",
        tooltip: "crm_fields.eletterProvider_help"
    },
    {
        name: "eletter_protocol",
        type: "select",
        items: [
            { value: "sftp", titleKey: "crm_fields.eletterProtocolSftp" },
            { value: "ftps", titleKey: "crm_fields.eletterProtocolFtps" }
        ],
        label: "crm_fields.eletterProtocol",
        tooltip: "crm_fields.eletterProtocol_help",
        showIf: d => d.eletter_provider === "pinag"
    },
    { name: "eletter_hostname", type: "input", size: 60, label: "crm_fields.eletterHostname", tooltip: "crm_fields.eletterHostname_help", showIf: d => d.eletter_provider === "pinag" },
    { name: "eletter_port", type: "input", inputType: "number", size: 10, label: "crm_fields.eletterPort", tooltip: "crm_fields.eletterPort_help", showIf: d => d.eletter_provider === "pinag" },
    { name: "eletter_username", type: "input", size: 60, label: "crm_fields.eletterUsername", tooltip: "crm_fields.eletterUsername_help", showIf: d => d.eletter_provider === "pinag" },
    { name: "eletter_passwd", type: "password", size: 60, label: "crm_fields.eletterPassword", tooltip: "crm_fields.eletterPassword_help", showIf: d => d.eletter_provider === "pinag" },
    { name: "eletter_folder", type: "input", size: 60, label: "crm_fields.eletterFolder", tooltip: "crm_fields.eletterFolder_help", showIf: d => d.eletter_provider === "pinag" },
    { name: "eletter_folder_registered", type: "input", size: 60, label: "crm_fields.eletterFolderRegistered", tooltip: "crm_fields.eletterFolderRegistered_help", showIf: d => d.eletter_provider === "pinag" },

    { name: "eletter_lxp_username", type: "input", size: 60, label: "crm_fields.eletterLxpUsername", tooltip: "crm_fields.eletterLxpUsername_help", showIf: d => d.eletter_provider === "letterxpress" },
    { name: "eletter_lxp_apikey", type: "password", size: 60, label: "crm_fields.eletterLxpApikey", tooltip: "crm_fields.eletterLxpApikey_help", showIf: d => d.eletter_provider === "letterxpress" },
    {
        name: "eletter_lxp_mode",
        type: "select",
        items: [
            { value: "test", titleKey: "crm_fields.eletterLxpModeTest" },
            { value: "live", titleKey: "crm_fields.eletterLxpModeLive" }
        ],
        label: "crm_fields.eletterLxpMode",
        tooltip: "crm_fields.eletterLxpMode_help",
        showIf: d => d.eletter_provider === "letterxpress"
    },

    { name: "eletter_color", type: "checkbox", label: "crm_fields.eletterColor", tooltip: "crm_fields.eletterColor_help", showIf: d => !!d.eletter_provider },
    { name: "eletter_duplex", type: "checkbox", label: "crm_fields.eletterDuplex", tooltip: "crm_fields.eletterDuplex_help", showIf: d => !!d.eletter_provider },
    { name: "eletter_status", type: "component", component: "eletter-status", showIf: d => !!d.eletter_provider },

    { name: "document_dispatch", type: "headline", icon: "mdi-send-check-outline", keywords: ["versand", "automatisch", "beleg", "belegversand"], label: "crm_fields.documentDispatch" },

    {
        name: "print_auto_send",
        type: "select",
        items: [
            { value: "off", titleKey: "crm_fields.printAutoSendOff" },
            { value: "email", titleKey: "crm_fields.printAutoSendEmail" },
            { value: "whatsapp", titleKey: "crm_fields.printAutoSendWhatsapp" },
            { value: "both", titleKey: "crm_fields.printAutoSendBoth" }
        ],
        label: "crm_fields.printAutoSend",
        tooltip: "crm_fields.printAutoSend_help"
    },

    // Auftragsbestätigung: Anrufe, WhatsApp und E-Mails von Kunden mit offenem
    // Auftragseingang prüft die KI auf eine Zusage/Absage (Dienst
    // oserp-auftragsbestaetigung, backend/cli/auftragsbestaetigung.php)
    { name: "order_confirmation", type: "headline", icon: "mdi-check-circle-outline", keywords: ["auftragsbestätigung", "zusage", "auftragseingang", "ki"], label: "crm_fields.orderConfirmation" },

    {
        name: "order_confirm_ai",
        type: "select",
        items: [
            { value: "off", titleKey: "crm_fields.orderConfirmAiOff" },
            { value: "suggest", titleKey: "crm_fields.orderConfirmAiSuggest" },
            { value: "auto", titleKey: "crm_fields.orderConfirmAiAuto" }
        ],
        label: "crm_fields.orderConfirmAi",
        tooltip: "crm_fields.orderConfirmAi_help"
    },
    { name: "order_confirm_ai_days", type: "input", inputType: "number", size: 10, label: "crm_fields.orderConfirmAiDays", tooltip: "crm_fields.orderConfirmAiDays_help", showIf: d => d.order_confirm_ai === "suggest" || d.order_confirm_ai === "auto" },

    // Artikelsuche in den Belegpositionen (parts.php findParts): Rangstufen sind
    // fest (beginnt mit > Artikelnummer > Wortanfang > enthält), darin zählt die
    // Verwendungshäufigkeit aus parts_usage_oserp. Standards: src/core/utils/partsSearch.js
    { name: "parts_search", type: "headline", icon: "mdi-magnify", label: "crm_fields.partsSearch" },

    { name: "parts_search_limit", type: "input", inputType: "number", size: 10, label: "crm_fields.partsSearchLimit", tooltip: "crm_fields.partsSearchLimit_help" },
    { name: "parts_search_usage_weight", type: "input", inputType: "number", size: 10, label: "crm_fields.partsSearchUsageWeight", tooltip: "crm_fields.partsSearchUsageWeight_help" },
    { name: "parts_search_recent_weight", type: "input", inputType: "number", size: 10, label: "crm_fields.partsSearchRecentWeight", tooltip: "crm_fields.partsSearchRecentWeight_help" },
    { name: "parts_search_recent_months", type: "input", inputType: "number", size: 10, label: "crm_fields.partsSearchRecentMonths", tooltip: "crm_fields.partsSearchRecentMonths_help" },
    { name: "parts_search_preview", type: "component", component: "parts-search" },

    { name: "email_client", type: "headline", icon: "mdi-email-open-outline", keywords: ["e-mail", "mail", "mailto", "e-mail-links"], label: "crm_fields.emailClient" },

    {
        name: "email_link_mode",
        type: "select",
        items: [
            { value: "mailto", titleKey: "crm_fields.emailLinkModeMailto" },
            { value: "internal", titleKey: "crm_fields.emailLinkModeInternal" }
        ],
        label: "crm_fields.emailLinkMode",
        tooltip: "crm_fields.emailLinkMode_help"
    },

    { name: "email_credentials", type: "headline", icon: "mdi-account-key-outline", label: "crm_fields.emailCredentials" },

    { name: "email_address", type: "input", inputType: "email", size: 60, label: "crm_fields.emailAddress", tooltip: "crm_fields.emailAddress_help" },
    // Name des Hauptpostfachs im E-Mail-Programm (leer = die Adresse)
    { name: "email_account_name", type: "input", size: 60, keywords: ["postfachname", "bezeichnung", "hauptpostfach", "zentrale"], label: "crm_fields.emailAccountName", tooltip: "crm_fields.emailAccountName_help" },
    { name: "email_username", type: "input", size: 60, label: "crm_fields.emailUsername", tooltip: "crm_fields.emailUsername_help" },
    { name: "email_password", type: "password", size: 60, label: "crm_fields.emailPassword", tooltip: "crm_fields.emailPassword_help" },
    { name: "email_autoconfig", type: "component", component: "email-autoconfig" },

    { name: "email_imap", type: "headline", icon: "mdi-inbox-arrow-down-outline", keywords: ["posteingangsserver", "mailserver"], label: "crm_fields.emailImap" },

    { name: "email_imap_host", type: "input", size: 60, label: "crm_fields.emailImapHost", tooltip: "crm_fields.emailImapHost_help" },
    { name: "email_imap_port", type: "input", inputType: "number", size: 10, label: "crm_fields.emailImapPort", tooltip: "crm_fields.emailImapPort_help" },
    {
        name: "email_imap_encryption",
        type: "select",
        items: [
            { value: "ssl", title: "SSL/TLS (Port 993)" },
            { value: "starttls", title: "STARTTLS (Port 143)" },
            { value: "none", titleKey: "crm_fields.encryptionNone" }
        ],
        label: "crm_fields.emailImapEncryption",
        tooltip: "crm_fields.emailImapEncryption_help"
    },

    { name: "email_smtp", type: "headline", icon: "mdi-inbox-arrow-up-outline", keywords: ["postausgangsserver", "mailserver"], label: "crm_fields.emailSmtp" },

    { name: "email_smtp_host", type: "input", size: 60, label: "crm_fields.emailSmtpHost", tooltip: "crm_fields.emailSmtpHost_help" },
    { name: "email_smtp_port", type: "input", inputType: "number", size: 10, label: "crm_fields.emailSmtpPort", tooltip: "crm_fields.emailSmtpPort_help" },
    {
        name: "email_smtp_encryption",
        type: "select",
        items: [
            { value: "ssl", title: "SSL/TLS (Port 465)" },
            { value: "starttls", title: "STARTTLS (Port 587)" },
            { value: "none", titleKey: "crm_fields.encryptionNone" }
        ],
        label: "crm_fields.emailSmtpEncryption",
        tooltip: "crm_fields.emailSmtpEncryption_help"
    },
    { name: "email_max_message_size_mb", type: "input", inputType: "number", size: 10, label: "crm_fields.emailMaxMessageSize", tooltip: "crm_fields.emailMaxMessageSize_help" },
    { name: "email_maxsize_detect", type: "component", component: "email-maxsize" },

    // Weitere Postfächer der Firma (Rechnungseingang) — gespeichert als Belegquellen, siehe email-accounts.config.vue
    { name: "email_accounts", type: "headline", icon: "mdi-email-multiple-outline", label: "ConfigView.emailAccounts.title", help: "ConfigView.emailAccounts.intro", component: "email-accounts", keywords: ["postfach", "weitere", "zusätzliche", "rechnungseingang", "eingangsrechnung", "e-rechnung", "erechnung", "xrechnung", "zugferd", "invoice", "mailbox", "sammelpostfach", "gemeinsames postfach", "info", "absender", "e-mail-programm", "shared mailbox"] },

    { name: "filemanager", type: "headline", icon: "mdi-folder-open-outline", keywords: ["datei", "dokumente", "upload", "office", "collabora"], label: "crm_fields.filemanager" },

    {
        name: "fm_default_view",
        type: "select",
        items: [
            { value: "list", titleKey: "crm_fields.fmViewList" },
            { value: "grid", titleKey: "crm_fields.fmViewGrid" },
        ],
        label: "crm_fields.fmDefaultView",
        tooltip: "crm_fields.fmDefaultView_help"
    },
    { name: "fm_max_upload_size", type: "input", inputType: "number", size: 10, label: "crm_fields.fmMaxUploadSize", tooltip: "crm_fields.fmMaxUploadSize_help" },
    { name: "fm_allowed_extensions", type: "input", size: 60, label: "crm_fields.fmAllowedExtensions", tooltip: "crm_fields.fmAllowedExtensions_help" },
    // Office-Dokumente im Dateimanager bearbeiten (Collabora Online, backend/api/lib/office.php).
    // Alle Felder dürfen leer bleiben: dann gilt Collabora am selben Rechner hinter demselben Apache.
    { name: "office_server_url", type: "input", size: 60, label: "crm_fields.officeServerUrl", tooltip: "crm_fields.officeServerUrl_help" },
    { name: "office_public_url", type: "input", size: 60, label: "crm_fields.officePublicUrl", tooltip: "crm_fields.officePublicUrl_help" },
    { name: "office_wopi_url", type: "input", size: 60, label: "crm_fields.officeWopiUrl", tooltip: "crm_fields.officeWopiUrl_help" },
    // Neue Dokumente als ODT/ODS/ODP statt DOCX/XLSX/PPTX (gilt, solange die Liste darunter leer ist).
    // Standardmäßig an — derselbe Standardwert steht in officeContext() (backend/api/customer_vendor/office.php).
    { name: "office_free_formats", type: "checkbox", default: true, label: "crm_fields.officeFreeFormats", tooltip: "crm_fields.officeFreeFormats_help" },
    { name: "office_new_extensions", type: "input", size: 60, label: "crm_fields.officeNewExtensions", tooltip: "crm_fields.officeNewExtensions_help" },
    // Eingebaute Editoren (Text, Tabelle, Präsentation, Bild; backend/api/customer_vendor/editor.php)
    { name: "editor_builtin_first", type: "checkbox", label: "crm_fields.editorBuiltinFirst", tooltip: "crm_fields.editorBuiltinFirst_help" },
    { name: "editor_versions_keep", type: "input", inputType: "number", size: 10, label: "crm_fields.editorVersionsKeep", tooltip: "crm_fields.editorVersionsKeep_help" },
    { name: "dir_group", type: "input", size: 20, label: "crm_fields.dirGroup", tooltip: "crm_fields.dirGroup_help" },
    { name: "dir_mode", type: "input", size: 20, label: "crm_fields.dirMode", tooltip: "crm_fields.dirMode_help" },

    { name: "infobar", type: "headline", icon: "mdi-page-layout-header", keywords: ["infoleiste", "chips"], label: "crm_fields.infoBar" },

    { name: "infobar_max_calls", type: "input", inputType: "number", size: 5, label: "crm_fields.infoBarMaxCalls", tooltip: "crm_fields.infoBarMaxCalls_help" },
    { name: "infobar_max_emails", type: "input", inputType: "number", size: 5, label: "crm_fields.infoBarMaxEmails", tooltip: "crm_fields.infoBarMaxEmails_help" },
    { name: "infobar_max_whatsapps", type: "input", inputType: "number", size: 5, label: "crm_fields.infoBarMaxWhatsapps", tooltip: "crm_fields.infoBarMaxWhatsapps_help" },

    { name: "calendar", type: "headline", icon: "mdi-calendar-clock-outline", keywords: ["kalender", "termin"], label: "crm_fields.calendar" },

    { name: "calendar_day_start",   type: "input", inputType: "time", size: 10, label: "crm_fields.calendarDayStart",   tooltip: "crm_fields.calendarDayStart_help" },
    { name: "calendar_day_end",     type: "input", inputType: "time", size: 10, label: "crm_fields.calendarDayEnd",     tooltip: "crm_fields.calendarDayEnd_help" },
    { name: "calendar_break_start", type: "input", inputType: "time", size: 10, label: "crm_fields.calendarBreakStart", tooltip: "crm_fields.calendarBreakStart_help" },
    { name: "calendar_break_end",   type: "input", inputType: "time", size: 10, label: "crm_fields.calendarBreakEnd",   tooltip: "crm_fields.calendarBreakEnd_help" },

    { name: "wall_display", type: "headline", icon: "mdi-monitor-dashboard", keywords: ["anzeige", "monitor", "wandanzeige"], label: "crm_fields.wallDisplay" },

    { name: "wall_display_enabled", type: "checkbox", label: "crm_fields.wallDisplayEnabled", tooltip: "crm_fields.wallDisplayEnabled_help" },
    {
        name: "wall_display_size",
        showIf: d => isOn(d.wall_display_enabled),
        type: "select",
        items: [
            { value: "auto",    titleKey: "crm_fields.wallSizeAuto" },
            { value: "compact", titleKey: "crm_fields.wallSizeCompact" },
            { value: "normal",  titleKey: "crm_fields.wallSizeNormal" },
            { value: "qm50c",   title: "QM50C (Samsung, 50″ 4K)" },
            { value: "large",   titleKey: "crm_fields.wallSizeLarge" }
        ],
        label: "crm_fields.wallDisplaySize",
        tooltip: "crm_fields.wallDisplaySize_help"
    },

    {
        name: "wall_display_controllers",
        showIf: d => isOn(d.wall_display_enabled),
        type: "input",
        size: 60,
        label: "crm_fields.wallDisplayControllers",
        tooltip: "crm_fields.wallDisplayControllers_help"
    },

    { name: "dhl", type: "headline", icon: "mdi-truck-fast-outline", keywords: ["versand", "paket", "label"], label: "crm_fields.dhl" },

    { name: "dhl_enabled", type: "checkbox", label: "crm_fields.dhlEnabled", tooltip: "crm_fields.dhlEnabled_help" },
    { name: "dhl_sandbox", type: "checkbox", label: "crm_fields.dhlSandbox", tooltip: "crm_fields.dhlSandbox_help", showIf: d => isOn(d.dhl_enabled) },
    { name: "dhl_api_key", type: "password", size: 60, label: "crm_fields.dhlApiKey", tooltip: "crm_fields.dhlApiKey_help", showIf: d => isOn(d.dhl_enabled) },
    { name: "dhl_user", type: "input", size: 60, label: "crm_fields.dhlUser", tooltip: "crm_fields.dhlUser_help", showIf: d => isOn(d.dhl_enabled) },
    { name: "dhl_password", type: "password", size: 60, label: "crm_fields.dhlPassword", tooltip: "crm_fields.dhlPassword_help", showIf: d => isOn(d.dhl_enabled) },
    { name: "dhl_billing_number", type: "input", size: 20, label: "crm_fields.dhlBillingNumber", tooltip: "crm_fields.dhlBillingNumber_help", showIf: d => isOn(d.dhl_enabled) },
    {
        name: "dhl_default_product",
        showIf: d => isOn(d.dhl_enabled),
        type: "select",
        items: [
            { value: "V01PAK", title: "DHL Paket" },
            { value: "V53WPAK", title: "DHL Paket International" },
            { value: "V62WP", title: "DHL Warenpost" },
            { value: "V66WPI", title: "DHL Warenpost International" }
        ],
        label: "crm_fields.dhlDefaultProduct",
        tooltip: "crm_fields.dhlDefaultProduct_help"
    },
    {
        name: "dhl_label_format",
        showIf: d => isOn(d.dhl_enabled),
        type: "select",
        items: [
            { value: "910-300-600", titleKey: "crm_fields.dhlLabelPrinter" },
            { value: "910-300-700", title: "A4" },
            { value: "910-300-700-oZ", titleKey: "crm_fields.dhlLabelA4Borderless" },
            { value: "910-300-410", title: "103 x 150 mm" },
            { value: "100x70mm", title: "100 x 70 mm (Warenpost)" }
        ],
        label: "crm_fields.dhlLabelFormat",
        tooltip: "crm_fields.dhlLabelFormat_help"
    },

    { name: "dhl_shipper", type: "headline", icon: "mdi-card-account-mail-outline", label: "crm_fields.dhlShipper", showIf: d => isOn(d.dhl_enabled) },

    { name: "dhl_shipper_name", type: "input", size: 60, label: "crm_fields.dhlShipperName", tooltip: "crm_fields.dhlShipperName_help" },
    { name: "dhl_shipper_street", type: "input", size: 40, label: "crm_fields.dhlShipperStreet", tooltip: "crm_fields.dhlShipperStreet_help" },
    { name: "dhl_shipper_house", type: "input", size: 10, label: "crm_fields.dhlShipperHouse", tooltip: "crm_fields.dhlShipperHouse_help" },
    { name: "dhl_shipper_zip", type: "input", size: 10, label: "crm_fields.dhlShipperZip", tooltip: "crm_fields.dhlShipperZip_help" },
    { name: "dhl_shipper_city", type: "input", size: 30, label: "crm_fields.dhlShipperCity", tooltip: "crm_fields.dhlShipperCity_help" },
    { name: "dhl_shipper_country", type: "input", size: 5, label: "crm_fields.dhlShipperCountry", tooltip: "crm_fields.dhlShipperCountry_help" },

    { name: "weroni", type: "headline", icon: "mdi-account-voice", label: "crm_fields.weroniHeadline" },
    { name: "weroni_enabled", type: "checkbox", label: "crm_fields.weroniEnabled", tooltip: "crm_fields.weroniEnabled_help" },
    { name: "weroni_mode", type: "select", items: [{ value: "assistant", titleKey: "crm_fields.weroniModeAssistant" }, { value: "autonomous", titleKey: "crm_fields.weroniModeAutonomous" }], label: "crm_fields.weroniMode", tooltip: "crm_fields.weroniMode_help", showIf: d => isOn(d.weroni_enabled) },
    { name: "weroni_system_prompt", type: "textarea", rows: 6, label: "crm_fields.weroniSystemPrompt", tooltip: "crm_fields.weroniSystemPrompt_help", showIf: d => isOn(d.weroni_enabled) },
    { name: "weroni_phone_number", type: "input", size: 20, label: "crm_fields.weroniPhoneNumber", tooltip: "crm_fields.weroniPhoneNumber_help", showIf: d => isOn(d.weroni_enabled) },

    { name: "accounting", type: "headline", icon: "mdi-receipt-text-outline", keywords: ["buchhaltung", "belegerfassung", "fibu"], label: "crm_fields.accountingHeadline" },
    // Das Modell der Belegerkennung steht bei den übrigen KI-Assistenten (aiDefaultsConfig.js).
    { name: "accounting_default_tax_rate", type: "select", items: [{ value: "19", titleKey: "crm_fields.taxRate19" }, { value: "7", titleKey: "crm_fields.taxRate7" }, { value: "0", titleKey: "crm_fields.taxRate0" }], label: "crm_fields.accountingDefaultTaxRate", tooltip: "crm_fields.accountingDefaultTaxRate_help" },
    { name: "accounting_default_debit_account", type: "input", size: 10, label: "crm_fields.accountingDefaultDebitAccount", tooltip: "crm_fields.accountingDefaultDebitAccount_help" },
    { name: "accounting_default_credit_account", type: "input", size: 10, label: "crm_fields.accountingDefaultCreditAccount", tooltip: "crm_fields.accountingDefaultCreditAccount_help" },
    { name: "accounting_auto_create_vendor", type: "checkbox", label: "crm_fields.accountingAutoCreateVendor", tooltip: "crm_fields.accountingAutoCreateVendor_help" },

    // eBay ist ein Verkaufskanal der Shop-Erweiterung (dev/shop-verkaufskanaele.md,
    // V15); hier steht nur noch die Warnung, wenn eBay eingeschaltet ist, die
    // Shop-Erweiterung aber nicht (V18).
    { name: "ebay", type: "headline", icon: "mdi-alert-outline", label: "crm_fields.ebayHeadline", showIf: ebayOhneShop },
    { name: "ebay_needs_shop", type: "info", color: "warning", label: "crm_fields.ebayNeedsShop" },
];

export default crmDefaultsConfig;
