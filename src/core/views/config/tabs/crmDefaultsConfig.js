// opensource-erp/frontend/src/views/config/tabs/crmDefaultsConfig.js

/**
 * eBay eingeschaltet, aber ohne Shop-Erweiterung: dann arbeitet der Kanal nicht (V14, V18)
 *
 * @param {Object} werte Firmenkonfiguration (defaults_oserp)
 * @param {Object} oserp oserpStore
 * @returns {boolean}
 */
export const ebayOhneShop = (werte, oserp) =>
    ['1', 't', 'true', 'on', true].includes(werte?.ebay_enabled) && !oserp.isExtensionEnabled('shop');

const crmDefaultsConfig = [
    { name: "debug", type: "headline", label: "crm_fields.debug" },

    { name: "debug", type: "checkbox", label: "crm_fields.debug", tooltip: "Debugausgaben in der Konsole und auf dem Bildschirm" },

    { name: "startup-view", type: "headline", label: "crm_fields.start-view" },

    {
        name: "startup-view",
        type: "select",
        items: [
            { value: "customer-vendor", title: "CRM-Ansicht" },
            { value: "main-menu", title: "Hauptmenü" },
        ],
        label: "crm_fields.select-view",
        tooltip: "crm_fields.select-view_help",
        fieldstyle: "max-width: 60ch"
    },

    // Farbschema der Oberfläche: Firmenstandard für alle Benutzer ohne eigene
    // Auswahl (Paletten: src/core/theme/palettes.js, Benutzer: theme_palette
    // in employee_config_oserp).
    { name: "appearance", type: "headline", label: "crm_fields.appearance" },
    { name: "theme_palette", type: "component", component: "theme-palette" },

    // Einfacher Modus: welche Felder und Reiter die Kunden-/Lieferantenmaske im
    // einfachen Modus zeigt (Katalog: src/core/views/customer-vendor/cvFieldCatalog.js).
    // Der Benutzer schaltet in der Maske selbst um; hier steht nur der Firmenstandard.
    { name: "easymode", type: "headline", label: "crm_fields.easymode" },
    { name: "cv_easymode", type: "component", component: "cv-easymode" },

    // Erweiterungen (LxCars und weitere Module) werden nicht mehr hier gepflegt,
    // sondern im Tab "Features" > Abschnitt "Erweiterungen". Sie liegen in der
    // Tabelle extensions_oserp, nicht in defaults_oserp.

    // KI-Schlüssel (OpenAI, Anthropic) liegen jetzt im Tab "KI und Gesundheit"
    // (ai-health.tab.vue) — dort ist alles rund um KI gebündelt.

    { name: "brevo", type: "headline", label: "crm_fields.brevo" },

    { name: "brevo_api_endpoint", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.brevoApiEndpoint", tooltip: "crm_fields.brevoApiEndpoint_help" },
    { name: "brevo_api_key", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.brevoApiKey", tooltip: "crm_fields.brevoApiKey_help" },
    { name: "brevo_api_test_enabled", type: "checkbox", label: "crm_fields.brevoApiTestEnabled", tooltip: "crm_fields.brevoApiTestEnabled_help" },
    { name: "brevo_api_test_recipient", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.brevoApiTestRecipient", tooltip: "crm_fields.brevoApiTestRecipient_help" },

    { name: "misc", type: "headline", label: "crm_fields.misc" },

    { name: "list_limit", type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 60ch", label: "crm_fields.listLimit", tooltip: "crm_fields.listLimit_help" },

    { name: "phoneintegration", type: "headline", label: "crm_fields.phoneIntegration" },

    { name: "external_contexts", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.externalContexts", tooltip: "crm_fields.externalContexts_help" },
    { name: "internal_phones", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.internalPhones", tooltip: "crm_fields.internalPhones_help" },
    { name: "crmti_mobile_number", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.mobileNumber", tooltip: "crm_fields.mobileNumber_help" },
    { name: "ip_asterisk", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.asteriskIp", tooltip: "crm_fields.asteriskIp_help" },
    { name: "asterisk_passwd", type: "password", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.asteriskPassword", tooltip: "crm_fields.asteriskPassword_help" },

    { name: "whatsapp", type: "headline", label: "crm_fields.whatsapp" },

    { name: "whatsapp_country_code", type: "input", size: 10, fieldstyle: "max-width: 20ch", label: "crm_fields.whatsappCountryCode", tooltip: "crm_fields.whatsappCountryCode_help" },
    { name: "whatsapp_default_message", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.whatsappDefaultMessage", tooltip: "crm_fields.whatsappDefaultMessage_help" },

    { name: "whatsapp_business_api", type: "headline", label: "crm_fields.whatsappBusinessApi" },

    { name: "whatsapp_profile_picture", type: "component", component: "whatsapp-profile-picture" },

    { name: "whatsapp_access_token", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.whatsappAccessToken", tooltip: "crm_fields.whatsappAccessToken_help" },
    { name: "whatsapp_phone_number_id", type: "input", size: 30, fieldstyle: "max-width: 40ch", label: "crm_fields.whatsappPhoneNumberId", tooltip: "crm_fields.whatsappPhoneNumberId_help" },
    { name: "whatsapp_business_account_id", type: "input", size: 30, fieldstyle: "max-width: 40ch", label: "crm_fields.whatsappBusinessAccountId", tooltip: "crm_fields.whatsappBusinessAccountId_help" },
    { name: "whatsapp_verify_token", type: "input", size: 30, fieldstyle: "max-width: 40ch", label: "crm_fields.whatsappVerifyToken", tooltip: "crm_fields.whatsappVerifyToken_help" },

    { name: "whatsapp_templates", type: "headline", label: "crm_fields.whatsappTemplates" },
    { name: "whatsapp_templates_manage", type: "component", component: "whatsapp-templates" },

    { name: "whatsapp_template_assignments", type: "headline", label: "crm_fields.whatsappTplAssignments" },
    { name: "whatsapp_tpl_chat", type: "dynamic-select", source: "whatsapp_templates", itemTitle: "display_name", itemValue: "id", fieldstyle: "max-width: 60ch", label: "crm_fields.whatsappTplChat", tooltip: "crm_fields.whatsappTplChat_help" },
    { name: "whatsapp_tpl_chat_document", type: "dynamic-select", source: "whatsapp_templates", itemTitle: "display_name", itemValue: "id", fieldstyle: "max-width: 60ch", label: "crm_fields.whatsappTplChatDocument", tooltip: "crm_fields.whatsappTplChatDocument_help" },
    { name: "whatsapp_tpl_chat_image", type: "dynamic-select", source: "whatsapp_templates", itemTitle: "display_name", itemValue: "id", fieldstyle: "max-width: 60ch", label: "crm_fields.whatsappTplChatImage", tooltip: "crm_fields.whatsappTplChatImage_help" },
    { name: "whatsapp_tpl_faktura", type: "dynamic-select", source: "whatsapp_templates", itemTitle: "display_name", itemValue: "id", fieldstyle: "max-width: 60ch", label: "crm_fields.whatsappTplFaktura", tooltip: "crm_fields.whatsappTplFaktura_help" },
    { name: "whatsapp_tpl_hu", type: "dynamic-select", source: "whatsapp_templates", itemTitle: "display_name", itemValue: "id", fieldstyle: "max-width: 60ch", label: "crm_fields.whatsappTplHu", tooltip: "crm_fields.whatsappTplHu_help" },
    { name: "whatsapp_tpl_reminder", type: "dynamic-select", source: "whatsapp_templates", itemTitle: "display_name", itemValue: "id", fieldstyle: "max-width: 60ch", label: "crm_fields.whatsappTplReminder", tooltip: "crm_fields.whatsappTplReminder_help" },
    { name: "whatsapp_tpl_appointment_confirm", type: "dynamic-select", source: "whatsapp_templates", itemTitle: "display_name", itemValue: "id", fieldstyle: "max-width: 60ch", label: "crm_fields.whatsappTplAppointmentConfirm", tooltip: "crm_fields.whatsappTplAppointmentConfirm_help" },
    { name: "whatsapp_tpl_address", type: "dynamic-select", source: "whatsapp_templates", itemTitle: "display_name", itemValue: "id", fieldstyle: "max-width: 60ch", label: "crm_fields.whatsappTplAddress", tooltip: "crm_fields.whatsappTplAddress_help" },

    { name: "whatsapp_reminders", type: "headline", label: "crm_fields.whatsappReminders" },
    { name: "whatsapp_reminder_enabled", type: "checkbox", label: "crm_fields.whatsappReminderEnabled", tooltip: "crm_fields.whatsappReminderEnabled_help" },
    { name: "whatsapp_reminder_hours", type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 20ch", label: "crm_fields.whatsappReminderHours", tooltip: "crm_fields.whatsappReminderHours_help" },

    { name: "mailings", type: "headline", label: "crm_fields.mailings" },
    { name: "whatsapp_template_cost", type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 20ch", label: "crm_fields.whatsappTemplateCost", tooltip: "crm_fields.whatsappTemplateCost_help" },
    { name: "mailing_letter_cost", type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 20ch", label: "crm_fields.mailingLetterCost", tooltip: "crm_fields.mailingLetterCost_help" },

    // SMS über seven.io: Kontakt → SMS, Reiter SMS, Belege als Link, Rundschreiben und
    // die automatische Ausweiche, wenn eine WhatsApp nicht zugestellt werden kann.
    { name: "sms", type: "headline", label: "crm_fields.sms" },
    { name: "sms_api_key", type: "password", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.smsApiKey", tooltip: "crm_fields.smsApiKey_help" },
    { name: "sms_sender", type: "input", size: 16, fieldstyle: "max-width: 24ch", label: "crm_fields.smsSender", tooltip: "crm_fields.smsSender_help" },
    { name: "sms_reply_hint", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.smsReplyHint", tooltip: "crm_fields.smsReplyHint_help" },
    { name: "sms_cost", type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 20ch", label: "crm_fields.smsCost", tooltip: "crm_fields.smsCost_help" },
    { name: "sms_whatsapp_fallback", type: "checkbox", label: "crm_fields.smsWhatsappFallback", tooltip: "crm_fields.smsWhatsappFallback_help" },
    { name: "sms_link_days", type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 20ch", label: "crm_fields.smsLinkDays", tooltip: "crm_fields.smsLinkDays_help" },
    { name: "sms_signing_key", type: "password", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.smsSigningKey", tooltip: "crm_fields.smsSigningKey_help" },
    { name: "sms_setup", type: "component", component: "sms-setup" },

    { name: "telegram", type: "headline", label: "crm_fields.telegram" },

    { name: "telegram_enabled", type: "checkbox", label: "crm_fields.telegramEnabled", tooltip: "crm_fields.telegramEnabled_help" },
    { name: "telegram_bot_token", type: "password", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.telegramBotToken", tooltip: "crm_fields.telegramBotToken_help" },
    { name: "telegram_bot_username", type: "input", size: 30, fieldstyle: "max-width: 40ch", label: "crm_fields.telegramBotUsername", tooltip: "crm_fields.telegramBotUsername_help" },
    { name: "telegram_webhook_secret", type: "input", size: 30, fieldstyle: "max-width: 40ch", label: "crm_fields.telegramWebhookSecret", tooltip: "crm_fields.telegramWebhookSecret_help" },

    { name: "payment", type: "headline", label: "crm_fields.payment" },

    { name: "ec_terminal_ip_address", type: "input", size: 20, fieldstyle: "max-width: 60ch", label: "crm_fields.ecTerminalIp", tooltip: "crm_fields.ecTerminalIp_help" },
    { name: "ec_terminal_port", type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 60ch", label: "crm_fields.ecTerminalPort", tooltip: "crm_fields.ecTerminalPort_help" },
    { name: "ec_terminal_passwd", type: "password", size: 20, fieldstyle: "max-width: 60ch", label: "crm_fields.ecTerminalPassword", tooltip: "crm_fields.ecTerminalPassword_help" },

    { name: "sumup", type: "headline", label: "crm_fields.sumup" },

    { name: "sumup_enabled", type: "checkbox", label: "crm_fields.sumupEnabled", tooltip: "crm_fields.sumupEnabled_help" },
    { name: "sumup_api_key", type: "password", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.sumupApiKey", tooltip: "crm_fields.sumupApiKey_help" },
    { name: "sumup_merchant_code", type: "input", size: 30, fieldstyle: "max-width: 40ch", label: "crm_fields.sumupMerchantCode", tooltip: "crm_fields.sumupMerchantCode_help" },
    { name: "sumup_auto_send", type: "checkbox", label: "crm_fields.sumupAutoSend", tooltip: "crm_fields.sumupAutoSend_help" },
    { name: "sumup_print_copies", type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 20ch", label: "crm_fields.sumupPrintCopies", tooltip: "crm_fields.sumupPrintCopies_help" },
    { name: "sumup_reader_pairing", type: "component", component: "sumup-reader-pairing" },

    { name: "belegsuche", type: "headline", label: "crm_fields.belegsuche" },

    { name: "belegsuche_enabled", type: "checkbox", label: "crm_fields.belegsucheEnabled", tooltip: "crm_fields.belegsucheEnabled_help" },
    { name: "belegsuche_time", type: "input", inputType: "time", size: 10, fieldstyle: "max-width: 20ch", label: "crm_fields.belegsucheTime", tooltip: "crm_fields.belegsucheTime_help" },
    { name: "belegsuche_quellen", type: "component", component: "beleg-quellen" },

    // Briefversand (Hybridbrief): Briefe und Belege elektronisch beim Briefdienstleister
    // einliefern. PIN AG nimmt PDFs per SFTP/FTPS in einem vorkonfigurierten Ordner an,
    // LetterXpress über seine REST-API. Felder erscheinen je nach gewähltem Anbieter.
    { name: "eletter", type: "headline", label: "crm_fields.eletter" },

    {
        name: "eletter_provider",
        type: "select",
        items: [
            { value: "", titleKey: "crm_fields.eletterProviderNone" },
            { value: "pinag", titleKey: "crm_fields.eletterProviderPinag" },
            { value: "letterxpress", titleKey: "crm_fields.eletterProviderLetterxpress" }
        ],
        label: "crm_fields.eletterProvider",
        tooltip: "crm_fields.eletterProvider_help",
        fieldstyle: "max-width: 60ch"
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
        fieldstyle: "max-width: 60ch",
        showIf: d => d.eletter_provider === "pinag"
    },
    { name: "eletter_hostname", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.eletterHostname", tooltip: "crm_fields.eletterHostname_help", showIf: d => d.eletter_provider === "pinag" },
    { name: "eletter_port", type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 20ch", label: "crm_fields.eletterPort", tooltip: "crm_fields.eletterPort_help", showIf: d => d.eletter_provider === "pinag" },
    { name: "eletter_username", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.eletterUsername", tooltip: "crm_fields.eletterUsername_help", showIf: d => d.eletter_provider === "pinag" },
    { name: "eletter_passwd", type: "password", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.eletterPassword", tooltip: "crm_fields.eletterPassword_help", showIf: d => d.eletter_provider === "pinag" },
    { name: "eletter_folder", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.eletterFolder", tooltip: "crm_fields.eletterFolder_help", showIf: d => d.eletter_provider === "pinag" },
    { name: "eletter_folder_registered", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.eletterFolderRegistered", tooltip: "crm_fields.eletterFolderRegistered_help", showIf: d => d.eletter_provider === "pinag" },

    { name: "eletter_lxp_username", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.eletterLxpUsername", tooltip: "crm_fields.eletterLxpUsername_help", showIf: d => d.eletter_provider === "letterxpress" },
    { name: "eletter_lxp_apikey", type: "password", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.eletterLxpApikey", tooltip: "crm_fields.eletterLxpApikey_help", showIf: d => d.eletter_provider === "letterxpress" },
    {
        name: "eletter_lxp_mode",
        type: "select",
        items: [
            { value: "test", titleKey: "crm_fields.eletterLxpModeTest" },
            { value: "live", titleKey: "crm_fields.eletterLxpModeLive" }
        ],
        label: "crm_fields.eletterLxpMode",
        tooltip: "crm_fields.eletterLxpMode_help",
        fieldstyle: "max-width: 60ch",
        showIf: d => d.eletter_provider === "letterxpress"
    },

    { name: "eletter_color", type: "checkbox", label: "crm_fields.eletterColor", tooltip: "crm_fields.eletterColor_help", showIf: d => !!d.eletter_provider },
    { name: "eletter_duplex", type: "checkbox", label: "crm_fields.eletterDuplex", tooltip: "crm_fields.eletterDuplex_help", showIf: d => !!d.eletter_provider },
    { name: "eletter_status", type: "component", component: "eletter-status", showIf: d => !!d.eletter_provider },

    { name: "document_dispatch", type: "headline", label: "crm_fields.documentDispatch" },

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
        tooltip: "crm_fields.printAutoSend_help",
        fieldstyle: "max-width: 60ch"
    },

    // Auftragsbestätigung: Anrufe, WhatsApp und E-Mails von Kunden mit offenem
    // Auftragseingang prüft die KI auf eine Zusage/Absage (Dienst
    // oserp-auftragsbestaetigung, backend/cli/auftragsbestaetigung.php)
    { name: "order_confirmation", type: "headline", label: "crm_fields.orderConfirmation" },

    {
        name: "order_confirm_ai",
        type: "select",
        items: [
            { value: "off", titleKey: "crm_fields.orderConfirmAiOff" },
            { value: "suggest", titleKey: "crm_fields.orderConfirmAiSuggest" },
            { value: "auto", titleKey: "crm_fields.orderConfirmAiAuto" }
        ],
        label: "crm_fields.orderConfirmAi",
        tooltip: "crm_fields.orderConfirmAi_help",
        fieldstyle: "max-width: 60ch"
    },
    { name: "order_confirm_ai_days", type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 60ch", label: "crm_fields.orderConfirmAiDays", tooltip: "crm_fields.orderConfirmAiDays_help", showIf: d => d.order_confirm_ai === "suggest" || d.order_confirm_ai === "auto" },

    // Artikelsuche in den Belegpositionen (parts.php findParts): Rangstufen sind
    // fest (beginnt mit > Artikelnummer > Wortanfang > enthält), darin zählt die
    // Verwendungshäufigkeit aus parts_usage_oserp. Standards: src/core/utils/partsSearch.js
    { name: "parts_search", type: "headline", label: "crm_fields.partsSearch" },

    { name: "parts_search_limit", type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 60ch", label: "crm_fields.partsSearchLimit", tooltip: "crm_fields.partsSearchLimit_help" },
    { name: "parts_search_usage_weight", type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 60ch", label: "crm_fields.partsSearchUsageWeight", tooltip: "crm_fields.partsSearchUsageWeight_help" },
    { name: "parts_search_recent_weight", type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 60ch", label: "crm_fields.partsSearchRecentWeight", tooltip: "crm_fields.partsSearchRecentWeight_help" },
    { name: "parts_search_recent_months", type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 60ch", label: "crm_fields.partsSearchRecentMonths", tooltip: "crm_fields.partsSearchRecentMonths_help" },
    { name: "parts_search_preview", type: "component", component: "parts-search" },

    { name: "email_client", type: "headline", label: "crm_fields.emailClient" },

    {
        name: "email_link_mode",
        type: "select",
        items: [
            { value: "mailto", titleKey: "crm_fields.emailLinkModeMailto" },
            { value: "internal", titleKey: "crm_fields.emailLinkModeInternal" }
        ],
        label: "crm_fields.emailLinkMode",
        tooltip: "crm_fields.emailLinkMode_help",
        fieldstyle: "max-width: 60ch"
    },

    { name: "email_credentials", type: "headline", label: "crm_fields.emailCredentials" },

    { name: "email_address", type: "input", inputType: "email", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.emailAddress", tooltip: "crm_fields.emailAddress_help" },
    { name: "email_username", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.emailUsername", tooltip: "crm_fields.emailUsername_help" },
    { name: "email_password", type: "password", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.emailPassword", tooltip: "crm_fields.emailPassword_help" },
    { name: "email_autoconfig", type: "component", component: "email-autoconfig" },

    { name: "email_imap", type: "headline", label: "crm_fields.emailImap" },

    { name: "email_imap_host", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.emailImapHost", tooltip: "crm_fields.emailImapHost_help" },
    { name: "email_imap_port", type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 20ch", label: "crm_fields.emailImapPort", tooltip: "crm_fields.emailImapPort_help" },
    {
        name: "email_imap_encryption",
        type: "select",
        items: [
            { value: "ssl", title: "SSL/TLS (Port 993)" },
            { value: "starttls", title: "STARTTLS (Port 143)" },
            { value: "none", title: "Keine" }
        ],
        label: "crm_fields.emailImapEncryption",
        tooltip: "crm_fields.emailImapEncryption_help",
        fieldstyle: "max-width: 20ch"
    },

    { name: "email_smtp", type: "headline", label: "crm_fields.emailSmtp" },

    { name: "email_smtp_host", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.emailSmtpHost", tooltip: "crm_fields.emailSmtpHost_help" },
    { name: "email_smtp_port", type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 20ch", label: "crm_fields.emailSmtpPort", tooltip: "crm_fields.emailSmtpPort_help" },
    {
        name: "email_smtp_encryption",
        type: "select",
        items: [
            { value: "ssl", title: "SSL/TLS (Port 465)" },
            { value: "starttls", title: "STARTTLS (Port 587)" },
            { value: "none", title: "Keine" }
        ],
        label: "crm_fields.emailSmtpEncryption",
        tooltip: "crm_fields.emailSmtpEncryption_help",
        fieldstyle: "max-width: 20ch"
    },
    { name: "email_max_message_size_mb", type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 20ch", label: "crm_fields.emailMaxMessageSize", tooltip: "crm_fields.emailMaxMessageSize_help" },
    { name: "email_maxsize_detect", type: "component", component: "email-maxsize" },

    { name: "filemanager", type: "headline", label: "crm_fields.filemanager" },

    {
        name: "fm_default_view",
        type: "select",
        items: [
            { value: "list", title: "Liste" },
            { value: "grid", title: "Raster" },
        ],
        label: "crm_fields.fmDefaultView",
        tooltip: "crm_fields.fmDefaultView_help",
        fieldstyle: "max-width: 60ch"
    },
    { name: "fm_max_upload_size", type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 30ch", label: "crm_fields.fmMaxUploadSize", tooltip: "crm_fields.fmMaxUploadSize_help" },
    { name: "fm_allowed_extensions", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.fmAllowedExtensions", tooltip: "crm_fields.fmAllowedExtensions_help" },
    // Office-Dokumente im Dateimanager bearbeiten (Collabora Online, backend/api/lib/office.php).
    // Alle Felder dürfen leer bleiben: dann gilt Collabora am selben Rechner hinter demselben Apache.
    { name: "office_server_url", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.officeServerUrl", tooltip: "crm_fields.officeServerUrl_help" },
    { name: "office_public_url", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.officePublicUrl", tooltip: "crm_fields.officePublicUrl_help" },
    { name: "office_wopi_url", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.officeWopiUrl", tooltip: "crm_fields.officeWopiUrl_help" },
    // Neue Dokumente als ODT/ODS/ODP statt DOCX/XLSX/PPTX (gilt, solange die Liste darunter leer ist).
    // Standardmäßig an — derselbe Standardwert steht in officeContext() (backend/api/customer_vendor/office.php).
    { name: "office_free_formats", type: "checkbox", default: true, label: "crm_fields.officeFreeFormats", tooltip: "crm_fields.officeFreeFormats_help" },
    { name: "office_new_extensions", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.officeNewExtensions", tooltip: "crm_fields.officeNewExtensions_help" },
    // Eingebaute Editoren (Text, Tabelle, Präsentation, Bild; backend/api/customer_vendor/editor.php)
    { name: "editor_builtin_first", type: "checkbox", label: "crm_fields.editorBuiltinFirst", tooltip: "crm_fields.editorBuiltinFirst_help" },
    { name: "editor_versions_keep", type: "input", inputType: "number", size: 10, fieldstyle: "max-width: 30ch", label: "crm_fields.editorVersionsKeep", tooltip: "crm_fields.editorVersionsKeep_help" },
    { name: "dir_group", type: "input", size: 20, fieldstyle: "max-width: 60ch", label: "crm_fields.dirGroup", tooltip: "crm_fields.dirGroup_help" },
    { name: "dir_mode", type: "input", size: 20, fieldstyle: "max-width: 60ch", label: "crm_fields.dirMode", tooltip: "crm_fields.dirMode_help" },

    { name: "infobar", type: "headline", label: "crm_fields.infoBar" },

    { name: "infobar_max_calls", type: "input", inputType: "number", size: 5, fieldstyle: "max-width: 15ch", label: "crm_fields.infoBarMaxCalls", tooltip: "crm_fields.infoBarMaxCalls_help" },
    { name: "infobar_max_emails", type: "input", inputType: "number", size: 5, fieldstyle: "max-width: 15ch", label: "crm_fields.infoBarMaxEmails", tooltip: "crm_fields.infoBarMaxEmails_help" },
    { name: "infobar_max_whatsapps", type: "input", inputType: "number", size: 5, fieldstyle: "max-width: 15ch", label: "crm_fields.infoBarMaxWhatsapps", tooltip: "crm_fields.infoBarMaxWhatsapps_help" },

    { name: "calendar", type: "headline", label: "crm_fields.calendar" },

    { name: "calendar_day_start",   type: "input", inputType: "time", size: 10, fieldstyle: "max-width: 15ch", label: "crm_fields.calendarDayStart",   tooltip: "crm_fields.calendarDayStart_help" },
    { name: "calendar_day_end",     type: "input", inputType: "time", size: 10, fieldstyle: "max-width: 15ch", label: "crm_fields.calendarDayEnd",     tooltip: "crm_fields.calendarDayEnd_help" },
    { name: "calendar_break_start", type: "input", inputType: "time", size: 10, fieldstyle: "max-width: 15ch", label: "crm_fields.calendarBreakStart", tooltip: "crm_fields.calendarBreakStart_help" },
    { name: "calendar_break_end",   type: "input", inputType: "time", size: 10, fieldstyle: "max-width: 15ch", label: "crm_fields.calendarBreakEnd",   tooltip: "crm_fields.calendarBreakEnd_help" },

    { name: "wall_display", type: "headline", label: "crm_fields.wallDisplay" },

    { name: "wall_display_enabled", type: "checkbox", label: "crm_fields.wallDisplayEnabled", tooltip: "crm_fields.wallDisplayEnabled_help" },
    {
        name: "wall_display_size",
        type: "select",
        items: [
            { value: "auto",    title: "Automatisch (an Auflösung anpassen)" },
            { value: "compact", title: "Kompakt (TV / Querformat)" },
            { value: "normal",  title: "Normal" },
            { value: "qm50c",   title: "QM50C (Samsung, 50″ 4K)" },
            { value: "large",   title: "Groß (Hochformat / Wandtablet)" }
        ],
        fieldstyle: "max-width: 40ch",
        label: "crm_fields.wallDisplaySize",
        tooltip: "crm_fields.wallDisplaySize_help"
    },

    {
        name: "wall_display_controllers",
        type: "input",
        size: 60,
        fieldstyle: "max-width: 60ch",
        label: "crm_fields.wallDisplayControllers",
        tooltip: "crm_fields.wallDisplayControllers_help"
    },

    { name: "dhl", type: "headline", label: "crm_fields.dhl" },

    { name: "dhl_enabled", type: "checkbox", label: "crm_fields.dhlEnabled", tooltip: "crm_fields.dhlEnabled_help" },
    { name: "dhl_sandbox", type: "checkbox", label: "crm_fields.dhlSandbox", tooltip: "crm_fields.dhlSandbox_help" },
    { name: "dhl_api_key", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.dhlApiKey", tooltip: "crm_fields.dhlApiKey_help" },
    { name: "dhl_user", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.dhlUser", tooltip: "crm_fields.dhlUser_help" },
    { name: "dhl_password", type: "password", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.dhlPassword", tooltip: "crm_fields.dhlPassword_help" },
    { name: "dhl_billing_number", type: "input", size: 20, fieldstyle: "max-width: 30ch", label: "crm_fields.dhlBillingNumber", tooltip: "crm_fields.dhlBillingNumber_help" },
    {
        name: "dhl_default_product",
        type: "select",
        items: [
            { value: "V01PAK", title: "DHL Paket" },
            { value: "V53WPAK", title: "DHL Paket International" },
            { value: "V62WP", title: "DHL Warenpost" },
            { value: "V66WPI", title: "DHL Warenpost International" }
        ],
        label: "crm_fields.dhlDefaultProduct",
        tooltip: "crm_fields.dhlDefaultProduct_help",
        fieldstyle: "max-width: 40ch"
    },
    {
        name: "dhl_label_format",
        type: "select",
        items: [
            { value: "910-300-600", title: "103 x 199 mm (Labeldrucker)" },
            { value: "910-300-700", title: "A4" },
            { value: "910-300-700-oZ", title: "A4 (ohne Rand)" },
            { value: "910-300-410", title: "103 x 150 mm" },
            { value: "100x70mm", title: "100 x 70 mm (Warenpost)" }
        ],
        label: "crm_fields.dhlLabelFormat",
        tooltip: "crm_fields.dhlLabelFormat_help",
        fieldstyle: "max-width: 40ch"
    },

    { name: "dhl_shipper", type: "headline", label: "crm_fields.dhlShipper" },

    { name: "dhl_shipper_name", type: "input", size: 60, fieldstyle: "max-width: 60ch", label: "crm_fields.dhlShipperName", tooltip: "crm_fields.dhlShipperName_help" },
    { name: "dhl_shipper_street", type: "input", size: 40, fieldstyle: "max-width: 40ch", label: "crm_fields.dhlShipperStreet", tooltip: "crm_fields.dhlShipperStreet_help" },
    { name: "dhl_shipper_house", type: "input", size: 10, fieldstyle: "max-width: 15ch", label: "crm_fields.dhlShipperHouse", tooltip: "crm_fields.dhlShipperHouse_help" },
    { name: "dhl_shipper_zip", type: "input", size: 10, fieldstyle: "max-width: 15ch", label: "crm_fields.dhlShipperZip", tooltip: "crm_fields.dhlShipperZip_help" },
    { name: "dhl_shipper_city", type: "input", size: 30, fieldstyle: "max-width: 40ch", label: "crm_fields.dhlShipperCity", tooltip: "crm_fields.dhlShipperCity_help" },
    { name: "dhl_shipper_country", type: "input", size: 5, fieldstyle: "max-width: 10ch", label: "crm_fields.dhlShipperCountry", tooltip: "crm_fields.dhlShipperCountry_help" },

    { name: "weroni", type: "headline", label: "crm_fields.weroniHeadline" },
    { name: "weroni_enabled", type: "checkbox", label: "crm_fields.weroniEnabled", tooltip: "crm_fields.weroniEnabled_help" },
    { name: "weroni_mode", type: "select", items: [{ value: "assistant", title: "Assistent" }, { value: "autonomous", title: "Autonom" }], fieldstyle: "max-width: 30ch", label: "crm_fields.weroniMode", tooltip: "crm_fields.weroniMode_help" },
    { name: "weroni_system_prompt", type: "textarea", rows: 6, fieldstyle: "max-width: 80ch", label: "crm_fields.weroniSystemPrompt", tooltip: "crm_fields.weroniSystemPrompt_help" },
    { name: "weroni_phone_number", type: "input", size: 20, fieldstyle: "max-width: 30ch", label: "crm_fields.weroniPhoneNumber", tooltip: "crm_fields.weroniPhoneNumber_help" },

    { name: "accounting", type: "headline", label: "crm_fields.accountingHeadline" },
    // Das Modell der Belegerkennung steht zusammen mit denen der uebrigen
    // KI-Assistenten im Tab "KI und Gesundheit" (ai-health.tab.vue).
    { name: "accounting_default_tax_rate", type: "select", items: [{ value: "19", title: "19% (Standard)" }, { value: "7", title: "7% (Ermaessigt)" }, { value: "0", title: "0% (Steuerfrei)" }], fieldstyle: "max-width: 20ch", label: "crm_fields.accountingDefaultTaxRate", tooltip: "crm_fields.accountingDefaultTaxRate_help" },
    { name: "accounting_default_debit_account", type: "input", size: 10, fieldstyle: "max-width: 15ch", label: "crm_fields.accountingDefaultDebitAccount", tooltip: "crm_fields.accountingDefaultDebitAccount_help" },
    { name: "accounting_default_credit_account", type: "input", size: 10, fieldstyle: "max-width: 15ch", label: "crm_fields.accountingDefaultCreditAccount", tooltip: "crm_fields.accountingDefaultCreditAccount_help" },
    { name: "accounting_auto_create_vendor", type: "checkbox", label: "crm_fields.accountingAutoCreateVendor", tooltip: "crm_fields.accountingAutoCreateVendor_help" },

    // eBay ist ein Verkaufskanal der Shop-Erweiterung (dev/shop-verkaufskanaele.md,
    // V15); hier steht nur noch die Warnung, wenn eBay eingeschaltet ist, die
    // Shop-Erweiterung aber nicht (V18).
    { name: "ebay", type: "headline", label: "crm_fields.ebayHeadline", showIf: ebayOhneShop },
    { name: "ebay_needs_shop", type: "component", component: "ebay-needs-shop", showIf: ebayOhneShop },
];

export default crmDefaultsConfig;
