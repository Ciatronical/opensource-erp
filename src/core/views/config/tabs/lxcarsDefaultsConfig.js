// src/core/views/config/tabs/lxcarsDefaultsConfig.js
//
// Einstellungen der Erweiterung LxCars (Schlüssel in defaults_oserp). Aufbau
// wie crmDefaultsConfig.js.

import { isOn } from '../configSections.js'

const lxcarsDefaultsConfig = [
    { name: "lxcars_orders", type: "headline", icon: "mdi-clipboard-text-outline", label: "crm_fields.lxcarsOrders", keywords: ["auftrag", "status"] },
    { name: "lxcars_order_statuses", type: "input", size: 60, label: "crm_fields.lxcarsOrderStatuses", tooltip: "crm_fields.lxcarsOrderStatuses_help" },
    { name: "lxcars_kfz_ort_options", type: "input", size: 60, label: "crm_fields.lxcarsKfzOrtOptions", tooltip: "crm_fields.lxcarsKfzOrtOptions_help" },
    { name: "lxcars_order_hide_status", type: "input", size: 30, label: "crm_fields.lxcarsOrderHideStatus", tooltip: "crm_fields.lxcarsOrderHideStatus_help" },
    { name: "lxcars_order_future_days", type: "input", inputType: "number", size: 5, label: "crm_fields.lxcarsOrderFutureDays", tooltip: "crm_fields.lxcarsOrderFutureDays_help" },
    // Rechnung aus Auftrag auch ohne km-Stand, Mechaniker und Ist-Zeit der Anweisungen zulassen
    { name: "lxcars_invoice_incomplete_order", type: "checkbox", label: "crm_fields.lxcarsInvoiceIncompleteOrder", tooltip: "crm_fields.lxcarsInvoiceIncompleteOrder_help" },
    { name: "instructionprefix", type: "input", size: 10, label: "crm_fields.instructionPrefix", tooltip: "crm_fields.instructionPrefix_help" },
    { name: "instructionnumber", type: "input", required: true, inputType: "number", size: 10, label: "crm_fields.instructionNumber", tooltip: "crm_fields.instructionNumber_help" },
    { name: "lxcars_auto_folders", type: "input", size: 60, label: "crm_fields.lxcarsAutoFolders", tooltip: "crm_fields.lxcarsAutoFolders_help" },

    { name: "lxcars_termin", type: "headline", icon: "mdi-calendar-clock-outline", label: "crm_fields.lxcarsTermin" },
    { name: "lxcars_default_abgabezeit", type: "input", inputType: "time", size: 10, label: "crm_fields.lxcarsDefaultAbgabezeit", tooltip: "crm_fields.lxcarsDefaultAbgabezeit_help" },
    { name: "lxcars_default_fertigstellungszeit", type: "input", inputType: "time", size: 10, label: "crm_fields.lxcarsDefaultFertigstellungszeit", tooltip: "crm_fields.lxcarsDefaultFertigstellungszeit_help" },
    { name: "lxcars_time_range", type: "input", size: 15, label: "crm_fields.lxcarsTimeRange", tooltip: "crm_fields.lxcarsTimeRange_help" },

    { name: "lxcars_label_printers", type: "headline", icon: "mdi-label-outline", label: "crm_fields.lxcarsLabelPrinters", keywords: ["etikett", "drucker"] },
    { name: "lxcars_yellow_label_printer", type: "dynamic-select", source: "printers", itemTitle: "printer_description", itemValue: "id", label: "crm_fields.lxcarsYellowLabelPrinter", tooltip: "crm_fields.lxcarsYellowLabelPrinter_help" },
    { name: "lxcars_tyre_label_printer", type: "dynamic-select", source: "printers", itemTitle: "printer_description", itemValue: "id", label: "crm_fields.lxcarsTyreLabelPrinter", tooltip: "crm_fields.lxcarsTyreLabelPrinter_help" },

    { name: "lxcars_zeiterfassung", type: "headline", icon: "mdi-timer-outline", label: "crm_fields.lxcarsZeiterfassung", keywords: ["arbeitszeit", "pause"] },
    { name: "lxcars_arbeitsbeginn", type: "input", inputType: "time", size: 10, label: "crm_fields.lxcarsArbeitsbeginn", tooltip: "crm_fields.lxcarsArbeitsbeginn_help" },
    { name: "lxcars_arbeitsende", type: "input", inputType: "time", size: 10, label: "crm_fields.lxcarsArbeitsende", tooltip: "crm_fields.lxcarsArbeitsende_help" },
    { name: "lxcars_pausen", type: "input", size: 60, label: "crm_fields.lxcarsPausen", tooltip: "crm_fields.lxcarsPausen_help" },
    { name: "lxcars_werkstattleitung_group", type: "dynamic-select", source: "auth_groups", itemTitle: "name", itemValue: "id", label: "crm_fields.lxcarsWerkstattleitungGroup", tooltip: "crm_fields.lxcarsWerkstattleitungGroup_help" },
    { name: "lxcars_planner_group", type: "dynamic-select", source: "auth_groups", itemTitle: "name", itemValue: "id", label: "crm_fields.lxcarsPlannerGroup", tooltip: "crm_fields.lxcarsPlannerGroup_help" },

    { name: "lxcars_mechanic_mode", type: "headline", icon: "mdi-account-wrench-outline", label: "crm_fields.lxcarsMechanicMode" },
    { name: "lxcars_mechanic_mode", type: "checkbox", label: "crm_fields.lxcarsMechanicModeEnabled", tooltip: "crm_fields.lxcarsMechanicModeEnabled_help" },
    { name: "lxcars_employee_group", type: "dynamic-select", source: "auth_groups", itemTitle: "name", itemValue: "id", label: "crm_fields.lxcarsEmployeeGroup", tooltip: "crm_fields.lxcarsEmployeeGroup_help" },

    { name: "lxcars_hu", type: "headline", icon: "mdi-calendar-check-outline", label: "crm_fields.lxcarsHu", keywords: ["hauptuntersuchung", "tüv", "hu", "erinnerung"] },
    { name: "lxcars_hu_vorlauf_monate", type: "input", inputType: "number", size: 5, label: "crm_fields.lxcarsHuVorlaufMonate", tooltip: "crm_fields.lxcarsHuVorlaufMonate_help" },
    { name: "lxcars_hu_trigger_descriptions", type: "input", size: 60, label: "crm_fields.lxcarsHuTriggerDescriptions", tooltip: "crm_fields.lxcarsHuTriggerDescriptions_help" },
    { name: "lxcars_hu_whatsapp_enabled", type: "checkbox", label: "crm_fields.lxcarsHuWhatsappEnabled", tooltip: "crm_fields.lxcarsHuWhatsappEnabled_help" },
    { name: "lxcars_hu_brief_text", type: "textarea", rows: 12, label: "crm_fields.lxcarsHuBriefText", tooltip: "crm_fields.lxcarsHuBriefText_help" },

    { name: "lxcars", type: "headline", icon: "mdi-card-search-outline", label: "crm_fields.lxcarsScanner", keywords: ["fahrzeugschein", "scanner", "zulassung"] },
    // Eigener Fahrzeugscheinscanner (backend/fahrzeugschein-scanner): ersetzt die externe API,
    // Bilder bleiben auf dem Server. Dienst: oserp-fahrzeugschein-scanner, Port 3003.
    { name: "lxcars_local_scanner", type: "checkbox", label: "crm_fields.lxcarsLocalScanner", tooltip: "crm_fields.lxcarsLocalScanner_help" },
    { name: "lxcars_local_scanner_url", type: "input", size: 40, label: "crm_fields.lxcarsLocalScannerUrl", tooltip: "crm_fields.lxcarsLocalScannerUrl_help", showIf: d => isOn(d.lxcars_local_scanner) },
    { name: "lxcarsapi", type: "input", size: 60, label: "crm_fields.lxcarsApi", tooltip: "crm_fields.lxcarsApi_help" },
    // WhatsApp: eingehende Dateien mit diesen Wörtern im Namen bekommen keinen Scanner-Button (Rechnung, Angebot …)
    { name: "lxcars_scan_exclude_keywords", type: "input", size: 60, label: "crm_fields.lxcarsScanExcludeKeywords", tooltip: "crm_fields.lxcarsScanExcludeKeywords_help" },

    { name: "lxcars_scan_inbox", type: "headline", bare: true, icon: "mdi-folder-download-outline", label: "crm_fields.lxcarsScanInbox", keywords: ["scanner", "eingangsverzeichnis"] },
    // Der Dienst oserp-fahrzeugschein-eingang stellt neue Dateien in die Scanliste. Die Komponente
    // trägt das Pfadfeld (lxcars_scan_inbox_dir) und den Status aus dem Herzschlag des Dienstes.
    { name: "lxcars_scan_inbox_status", type: "component", component: "scan-inbox-status" },

    { name: "lxcars_wartung", type: "headline", icon: "mdi-car-wrench", label: "crm_fields.lxcarsWartung" },
    { name: "lxcars_wartung_enabled", type: "checkbox", label: "crm_fields.lxcarsWartungEnabled", tooltip: "crm_fields.lxcarsWartungEnabled_help" },

    { name: "aag_online", type: "headline", icon: "mdi-cart-outline", label: "crm_fields.aagOnline", keywords: ["teilekatalog", "dvse"] },
    { name: "aag_online_user", type: "input", size: 60, label: "crm_fields.aagOnlineUser", tooltip: "crm_fields.aagOnlineUser_help" },
    { name: "aag_online_passwd", type: "password", size: 60, label: "crm_fields.aagOnlinePassword", tooltip: "crm_fields.aagOnlinePassword_help" },
    { name: "aag_online_passwd2", type: "password", size: 60, label: "crm_fields.aagOnlinePassword2", tooltip: "crm_fields.aagOnlinePassword2_help" },

    { name: "hgs_data", type: "headline", icon: "mdi-database-search-outline", label: "crm_fields.hgsData", keywords: ["reparaturdaten", "gutmann"] },
    { name: "hgs_data_user", type: "input", size: 60, label: "crm_fields.hgsDataUser", tooltip: "crm_fields.hgsDataUser_help" },
    { name: "hgs_data_passwd", type: "password", size: 60, label: "crm_fields.hgsDataPassword", tooltip: "crm_fields.hgsDataPassword_help" },

    { name: "lxcars_email", type: "headline", icon: "mdi-email-outline", label: "crm_fields.lxcarsEmail" },
    { name: "lxcars_email_subject", type: "input", size: 60, label: "crm_fields.lxcarsEmailSubject", tooltip: "crm_fields.lxcarsEmailSubject_help" },
    { name: "lxcars_email_body", type: "textarea", rows: 10, label: "crm_fields.lxcarsEmailBody", tooltip: "crm_fields.lxcarsEmailBody_help" },
    { name: "lxcars_email_attach_full", type: "checkbox", label: "crm_fields.lxcarsEmailAttachFull", tooltip: "crm_fields.lxcarsEmailAttachFull_help" },

    { name: "lxcars_ai", type: "headline", icon: "mdi-robot-outline", label: "crm_fields.lxcarsAi", keywords: ["ki", "prompt", "chat"] },
    // Schlüssel und Modelle stehen auf der Seite „KI und Spracheingabe" (aiDefaultsConfig.js)
    { name: "lxcars_chat_system_prompt", type: "textarea", rows: 6, label: "crm_fields.lxcarsChatSystemPrompt", tooltip: "crm_fields.lxcarsChatSystemPrompt_help" },
    { name: "lxcars_sell_system_prompt", type: "textarea", rows: 4, label: "crm_fields.lxcarsSellSystemPrompt", tooltip: "crm_fields.lxcarsSellSystemPrompt_help" },
];

export default lxcarsDefaultsConfig;
