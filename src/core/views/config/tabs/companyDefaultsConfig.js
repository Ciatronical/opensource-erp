// src/core/views/config/tabs/companyDefaultsConfig.js
//
// Einstellungen aus der Tabelle `defaults` (eine Spalte je Einstellung) als
// Feldliste. Aufbau wie crmDefaultsConfig.js: eine Überschrift (type
// "headline") beginnt einen Abschnitt, die Felder danach gehören dazu.
// Welcher Abschnitt auf welcher Seite steht, legt configCatalog.js fest;
// gezeichnet wird alles von components/config-sections.vue.
//
// `name` ist immer der Spaltenname. Ausnahme: Felder mit table "defaults_oserp"
// stehen als Schlüssel in dieser Tabelle. `required` sperrt das Leeren: Pflicht-
// spalten der Datenbank und Nummernkreise.

import { isOn } from '../configSections.js'

const never_always_same_day = [
    { value: 0, titleKey: 'never' },
    { value: 1, titleKey: 'always' },
    { value: 2, titleKey: 'sameDay' },
]

const storage_types = [
    { value: 'None', titleKey: 'none' },
    { value: 'Filesystem', titleKey: 'filesystem' },
    { value: 'Webdav', titleKey: 'webdav' },
]

const companyDefaultsConfig = [
    // ── Firma ────────────────────────────────────────────────────────
    { name: 'company_address', type: 'headline', icon: 'mdi-map-marker-outline', label: 'companyNameAndAddress' },
    { name: 'company', type: 'input', size: 60, label: 'companyName' },
    { name: 'address_street1', type: 'input', size: 60, label: 'street1' },
    { name: 'address_street2', type: 'input', size: 60, label: 'street2' },
    { name: 'address_zipcode', type: 'input', size: 10, label: 'zipcode' },
    { name: 'address_city', type: 'input', size: 60, label: 'city' },
    { name: 'address_country', type: 'input', size: 60, label: 'country' },

    // Angaben für Impressum, E-Mail-Signatur und Druckvorlagen
    { name: 'company_imprint', type: 'headline', icon: 'mdi-card-account-details-outline', label: 'ConfigView.sections.imprint', help: 'companyImprintHint' },
    { name: 'company_ceo', table: 'defaults_oserp', type: 'input', size: 60, label: 'companyCeo' },
    { name: 'company_register', table: 'defaults_oserp', type: 'input', size: 60, label: 'companyRegister', tooltip: 'companyRegisterHint' },
    { name: 'company_phone', table: 'defaults_oserp', type: 'input', size: 60, label: 'companyPhone' },
    { name: 'company_homepage', table: 'defaults_oserp', type: 'input', size: 60, label: 'companyHomepage' },

    { name: 'company_logo', type: 'headline', icon: 'mdi-image-outline', label: 'companyLogo', help: 'ConfigView.sections.logoHelp' },
    { name: 'company_logo_upload', type: 'component', component: 'company-logo', label: 'companyLogo' },

    { name: 'company_ids', type: 'headline', icon: 'mdi-identifier', label: 'ConfigView.sections.ids' },
    { name: 'co_ustid', type: 'input', size: 30, label: 'vatId' },
    { name: 'sepa_creditor_id', type: 'input', size: 60, label: 'sepaCreditorId' },
    { name: 'businessnumber', type: 'input', size: 30, label: 'businessNumber' },
    { name: 'duns', type: 'input', size: 30, label: 'dunsNumber' },

    { name: 'company_presets', type: 'headline', icon: 'mdi-tune-variant', label: 'ConfigView.sections.presets', help: 'ConfigView.sections.presetsHelp' },
    { name: 'language_id', type: 'dynamic-select', source: 'languages', itemTitle: 'description', itemValue: 'id', label: 'defaultLanguageCustomersVendors', showIf: (d, store) => !!store.session?.company_config?.languages?.length },
    { name: 'currency_id', type: 'dynamic-select', source: 'currencies', itemTitle: 'name', itemValue: 'id', required: true, label: 'defaultCurrency' },
    { name: 'weightunit', type: 'dynamic-select', source: 'weight_units', required: true, label: 'weightUnit' },
    { name: 'show_weight', type: 'checkbox', label: 'showWeight', tooltip: 'ConfigView.fields.showWeightHelp' },
    { name: 'customer_hourly_rate', type: 'component', component: 'hourly-rate', label: 'defaultHourlyRate', tooltip: 'defaultHourlyRate_help' },

    { name: 'company_signature', type: 'headline', icon: 'mdi-signature-freehand', label: 'signature' },
    { name: 'signature', type: 'textarea', rows: 4, label: 'signature', tooltip: 'ConfigView.fields.signatureHelp' },

    // ── Drucker und Druckvorlagen ────────────────────────────────────
    { name: 'printers', type: 'headline', icon: 'mdi-printer-outline', label: 'printers', component: 'printers', keywords: ['drucker', 'printer', 'cups', 'warteschlange', 'queue', 'druckbefehl', 'etikett'] },
    { name: 'print_templates', type: 'headline', icon: 'mdi-file-document-edit-outline', label: 'printTemplates', component: 'print-templates', keywords: ['druckvorlage', 'vorlage', 'template', 'latex', 'briefpapier'] },
    { name: 'print_options', type: 'headline', icon: 'mdi-cog-outline', label: 'ConfigView.sections.printOptions' },
    { name: 'print_interpolate_variables_in_positions', type: 'checkbox', label: 'interpolateVariablesInPositions', tooltip: 'interpolateVariablesInPositionsHelp' },

    // ── Lager ────────────────────────────────────────────────────────
    { name: 'warehouse_default', type: 'headline', icon: 'mdi-warehouse', label: 'defaultWarehouse' },
    { name: 'warehouse_id', type: 'dynamic-select', source: 'warehouse', itemTitle: 'description', itemValue: 'id', label: 'defaultWarehouse' },
    { name: 'bin_id', type: 'dynamic-select', source: 'bin', itemTitle: 'description', itemValue: 'id', filterBy: 'warehouse_id', label: 'defaultBin' },
    { name: 'transfer_default', type: 'checkbox', label: 'transferDefault', tooltip: 'transferDefaultHelp' },
    { name: 'transfer_default_services', type: 'checkbox', label: 'transferDefaultServices', tooltip: 'transferDefaultServicesHelp' },
    { name: 'transfer_default_use_master_default_bin', type: 'checkbox', label: 'transferDefaultUseMasterDefaultBin' },

    { name: 'warehouse_no_check', type: 'headline', icon: 'mdi-package-variant', label: 'withoutStockCheck' },
    { name: 'transfer_default_ignore_onhand', type: 'checkbox', label: 'transferDefaultIgnoreOnhand' },
    { name: 'warehouse_id_ignore_onhand', type: 'dynamic-select', source: 'warehouse', itemTitle: 'description', itemValue: 'id', label: 'warehouseIgnoreOnhand' },
    { name: 'bin_id_ignore_onhand', type: 'dynamic-select', source: 'bin', itemTitle: 'description', itemValue: 'id', filterBy: 'warehouse_id', filterField: 'warehouse_id_ignore_onhand', label: 'binIgnoreOnhand' },

    { name: 'warehouse_transfer', type: 'headline', icon: 'mdi-truck-delivery-outline', label: 'transferAndProduction' },
    { name: 'is_transfer_out', type: 'checkbox', label: 'isTransferOut', tooltip: 'isTransferOutHelp' },
    { name: 'shipped_qty_require_stock_out', type: 'checkbox', label: 'shippedQtyRequireStockOut', tooltip: 'shippedQtyRequireStockOutHelp' },
    { name: 'sales_serial_eq_charge', type: 'checkbox', label: 'salesSerialEqCharge', tooltip: 'salesSerialEqChargeHelp' },
    { name: 'undo_transfer_interval', type: 'input', inputType: 'number', suffixKey: 'ConfigView.days', label: 'undoTransferInterval', tooltip: 'undoTransferIntervalHelp' },
    { name: 'sales_delivery_order_check_service', type: 'checkbox', label: 'salesDeliveryOrderCheckService' },
    { name: 'purchase_delivery_order_check_service', type: 'checkbox', label: 'purchaseDeliveryOrderCheckService' },
    { name: 'produce_assembly_same_warehouse', type: 'checkbox', label: 'produceAssemblySameWarehouse' },
    { name: 'produce_assembly_transfer_service', type: 'checkbox', label: 'produceAssemblyTransferService' },
    { name: 'show_bestbefore', type: 'checkbox', label: 'showBestbefore', tooltip: 'showBestbeforeHelp' },

    { name: 'stocktaking', type: 'headline', icon: 'mdi-clipboard-list-outline', label: 'stocktaking', keywords: ['inventur', 'zählung'] },
    { name: 'stocktaking_warehouse_id', type: 'dynamic-select', source: 'warehouse', itemTitle: 'description', itemValue: 'id', label: 'preselectedWarehouse', tooltip: 'preselectedWarehouseHelp' },
    { name: 'stocktaking_bin_id', type: 'dynamic-select', source: 'bin', itemTitle: 'description', itemValue: 'id', filterBy: 'warehouse_id', filterField: 'stocktaking_warehouse_id', label: 'preselectedBin', tooltip: 'preselectedBinHelp' },
    { name: 'stocktaking_cutoff_date', type: 'input', inputType: 'date', label: 'preselectedCutoffDate', tooltip: 'preselectedCutoffDateHelp' },
    { name: 'stocktaking_qty_threshold', type: 'input', inputType: 'number', label: 'qtyThreshold', tooltip: 'qtyThresholdHelp' },

    // ── Dateien ──────────────────────────────────────────────────────
    { name: 'file_storage', type: 'headline', icon: 'mdi-folder-cog-outline', label: 'fileManagement' },
    { name: 'doc_storage', type: 'checkbox', label: 'docStorage' },
    { name: 'doc_files', type: 'checkbox', label: 'ConfigView.fields.docFiles' },
    { name: 'doc_webdav', type: 'checkbox', label: 'ConfigView.fields.docWebdav' },
    { name: 'doc_storage_for_documents', type: 'select', items: storage_types, label: 'docStorageForDocuments' },
    { name: 'doc_storage_for_attachments', type: 'select', items: storage_types, label: 'docStorageForAttachments' },
    { name: 'doc_storage_for_images', type: 'select', items: storage_types, label: 'docStorageForImages' },
    { name: 'doc_storage_for_shopimages', type: 'select', items: storage_types, label: 'docStorageForShopimages' },
    { name: 'doc_delete_printfiles', type: 'checkbox', label: 'docDeletePrintfiles' },
    { name: 'doc_max_filesize', type: 'input', inputType: 'number', suffix: 'MB', label: 'docMaxFilesize' },

    { name: 'file_webdav', type: 'headline', icon: 'mdi-cloud-sync-outline', label: 'webdav' },
    { name: 'webdav', type: 'checkbox', label: 'ConfigView.fields.webdav' },
    { name: 'webdav_documents', type: 'checkbox', label: 'webdavDocuments' },
    { name: 'webdav_sync_extern', type: 'checkbox', label: 'webdavSyncExtern' },
    { name: 'webdav_sync_extern_url', type: 'input', size: 60, label: 'webdavSyncExternUrl', showIf: d => isOn(d.webdav_sync_extern) },
    { name: 'webdav_sync_extern_login', type: 'input', size: 60, label: 'webdavSyncExternLogin', showIf: d => isOn(d.webdav_sync_extern) },
    { name: 'webdav_sync_extern_pass', type: 'password', size: 60, label: 'webdavSyncExternPass', showIf: d => isOn(d.webdav_sync_extern) },

    // ── E-Mail-Versand ───────────────────────────────────────────────
    { name: 'mail_dispatch', type: 'headline', icon: 'mdi-email-fast-outline', label: 'ConfigView.sections.mailDispatch' },
    { name: 'global_bcc', type: 'input', inputType: 'email', size: 60, label: 'globalBcc', tooltip: 'globalBccHelp' },
    { name: 'bcc_to_login', type: 'checkbox', label: 'bccToLogin' },
    {
        name: 'email_journal', type: 'select', label: 'emailJournal',
        items: [
            { value: 0, titleKey: 'noJournal' },
            { value: 1, titleKey: 'journalWithoutAttachments' },
            { value: 2, titleKey: 'journalWithAttachments' },
        ],
    },
    { name: 'email_subject_transaction_description', type: 'checkbox', label: 'emailSubjectTransactionDescription' },
    { name: 'email_attachment_record_files_checked', type: 'checkbox', label: 'emailAttachmentRecordFilesChecked' },
    { name: 'email_attachment_vc_files_checked', type: 'checkbox', label: 'emailAttachmentVcFilesChecked' },
    { name: 'email_attachment_part_files_checked', type: 'checkbox', label: 'emailAttachmentPartFilesChecked' },

    { name: 'mail_senders', type: 'headline', icon: 'mdi-at', label: 'ConfigView.sections.mailSenders', help: 'ConfigView.sections.mailSendersHelp' },
    { name: 'email_sender_sales_quotation', type: 'input', inputType: 'email', size: 60, label: 'emailSenderSalesQuotation' },
    { name: 'email_sender_sales_order', type: 'input', inputType: 'email', size: 60, label: 'emailSenderSalesOrder' },
    { name: 'email_sender_sales_delivery_order', type: 'input', inputType: 'email', size: 60, label: 'emailSenderSalesDeliveryOrder' },
    { name: 'email_sender_invoice', type: 'input', inputType: 'email', size: 60, label: 'emailSenderInvoice' },
    { name: 'email_sender_dunning', type: 'input', inputType: 'email', size: 60, label: 'emailSenderDunning' },
    { name: 'email_sender_letter', type: 'input', inputType: 'email', size: 60, label: 'emailSenderLetter' },
    { name: 'email_sender_request_quotation', type: 'input', inputType: 'email', size: 60, label: 'emailSenderRequestQuotation' },
    { name: 'email_sender_purchase_order', type: 'input', inputType: 'email', size: 60, label: 'emailSenderPurchaseOrder' },
    { name: 'email_sender_purchase_delivery_order', type: 'input', inputType: 'email', size: 60, label: 'emailSenderPurchaseDeliveryOrder' },
    { name: 'email_sender_purchase_invoice', type: 'input', inputType: 'email', size: 60, label: 'emailSenderPurchaseInvoice' },

    // ── Nummernkreise ────────────────────────────────────────────────
    { name: 'numbers_sales', type: 'headline', icon: 'mdi-cart-arrow-right', label: 'ConfigView.sections.numbersSales', help: 'ConfigView.sections.numbersHelp' },
    { name: 'sqnumber', type: 'input', size: 20, required: true, label: 'salesQuotation' },
    { name: 'soinumber', type: 'input', size: 20, required: true, label: 'salesOrderIntake' },
    { name: 'sonumber', type: 'input', size: 20, required: true, label: 'salesOrder' },
    { name: 'sdonumber', type: 'input', size: 20, required: true, label: 'salesDeliveryOrder' },
    { name: 'invnumber', type: 'input', size: 20, required: true, label: 'invoice' },
    { name: 'cnnumber', type: 'input', size: 20, required: true, label: 'creditNote' },
    { name: 's_reclamation_record_number', type: 'input', size: 20, required: true, label: 'salesReclamation' },
    { name: 'rdonumber', type: 'input', size: 20, required: true, label: 'rmaDeliveryOrder' },

    { name: 'numbers_purchase', type: 'headline', icon: 'mdi-cart-arrow-down', label: 'ConfigView.sections.numbersPurchase', help: 'ConfigView.sections.numbersHelp' },
    { name: 'rfqnumber', type: 'input', size: 20, required: true, label: 'requestQuotation' },
    { name: 'pqinumber', type: 'input', size: 20, required: true, label: 'purchaseQuotationIntake' },
    { name: 'ponumber', type: 'input', size: 20, required: true, label: 'purchaseOrder' },
    { name: 'pocnumber', type: 'input', size: 20, required: true, label: 'purchaseOrderConfirmation' },
    { name: 'pdonumber', type: 'input', size: 20, required: true, label: 'purchaseDeliveryOrder' },
    { name: 'sudonumber', type: 'input', size: 20, required: true, label: 'supplierDeliveryOrder' },
    { name: 'p_reclamation_record_number', type: 'input', size: 20, required: true, label: 'purchaseReclamation' },

    { name: 'numbers_master', type: 'headline', icon: 'mdi-database-outline', label: 'ConfigView.sections.numbersMaster', help: 'ConfigView.sections.numbersMasterHelp' },
    { name: 'customernumber', type: 'input', size: 20, required: true, label: 'customer' },
    { name: 'vendornumber', type: 'input', size: 20, required: true, label: 'vendor' },
    { name: 'articlenumber', type: 'input', size: 20, required: true, label: 'article' },
    { name: 'servicenumber', type: 'input', size: 20, required: true, label: 'service' },
    { name: 'assemblynumber', type: 'input', size: 20, required: true, label: 'assembly' },
    { name: 'assortmentnumber', type: 'input', size: 20, required: true, label: 'assortment' },
    { name: 'letternumber', type: 'input', size: 20, required: true, label: 'letter' },

    // ── Belege ───────────────────────────────────────────────────────
    { name: 'orders_deleteable', type: 'headline', icon: 'mdi-delete-outline', label: 'ordersDeliveryOrdersDeletable', help: 'ConfigView.sections.deletableHelp' },
    { name: 'sales_order_show_delete', type: 'checkbox', label: 'salesOrders' },
    { name: 'purchase_order_show_delete', type: 'checkbox', label: 'purchaseOrders' },
    { name: 'sales_delivery_order_show_delete', type: 'checkbox', label: 'salesDeliveryOrders' },
    { name: 'purchase_delivery_order_show_delete', type: 'checkbox', label: 'purchaseDeliveryOrders' },

    { name: 'record_links', type: 'headline', icon: 'mdi-link-variant', label: 'recordLinks' },
    { name: 'always_record_links_from_order', type: 'checkbox', label: 'alwaysRecordLinksFromOrder', tooltip: 'alwaysRecordLinksFromOrderHelp' },
    { name: 'record_links_from_order_with_myself', type: 'checkbox', label: 'recordLinksFromOrderWithMyself', tooltip: 'recordLinksFromOrderWithMyselfHelp' },
    { name: 'record_links_from_order_with_quotations', type: 'checkbox', label: 'recordLinksFromOrderWithQuotations', tooltip: 'recordLinksFromOrderWithQuotationsHelp' },

    { name: 'record_dates', type: 'headline', icon: 'mdi-calendar-range', label: 'ConfigView.sections.recordDates' },
    { name: 'reqdate_on', type: 'checkbox', label: 'reqdateOn' },
    { name: 'reqdate_interval', type: 'input', inputType: 'number', suffixKey: 'ConfigView.days', label: 'reqdateInterval', showIf: d => isOn(d.reqdate_on) },
    { name: 'deliverydate_on', type: 'checkbox', label: 'deliverydateOn' },
    { name: 'delivery_date_interval', type: 'input', inputType: 'number', suffixKey: 'ConfigView.days', label: 'deliveryDateInterval', showIf: d => isOn(d.deliverydate_on) },

    // ── Buchhaltung ──────────────────────────────────────────────────
    { name: 'accounts_default', type: 'headline', icon: 'mdi-bank-outline', label: 'defaultAccounts', help: 'ConfigView.sections.accountsHelp' },
    { name: 'ar_chart_id', type: 'account', required: true, label: 'arAccount', keywords: ['forderungen', 'debitoren'] },
    { name: 'ap_chart_id', type: 'account', required: true, label: 'apAccount', keywords: ['verbindlichkeiten', 'kreditoren'] },
    { name: 'income_accno_id', type: 'account', label: 'incomeAccount' },
    { name: 'expense_accno_id', type: 'account', label: 'expenseAccount' },
    { name: 'inventory_accno_id', type: 'account', label: 'inventoryAccount' },
    { name: 'ar_paid_accno_id', type: 'account', label: 'arPaidAccount' },
    { name: 'advance_payment_clearing_chart_id', type: 'account', label: 'advancePaymentClearingAccount' },
    { name: 'workflow_po_ap_chart_id', type: 'account', label: 'workflowPoApAccount' },
    { name: 'transit_items_chart_id', type: 'account', label: 'transitItemsAccount' },

    { name: 'accounts_differences', type: 'headline', icon: 'mdi-scale-balance', label: 'ConfigView.sections.differences' },
    { name: 'fxgain_accno_id', type: 'account', label: 'fxGainAccount' },
    { name: 'fxloss_accno_id', type: 'account', label: 'fxLossAccount' },
    { name: 'rndgain_accno_id', type: 'account', label: 'rndGainAccount' },
    { name: 'rndloss_accno_id', type: 'account', label: 'rndLossAccount' },

    { name: 'accounts_year_end', type: 'headline', icon: 'mdi-calendar-end', label: 'yearEnd' },
    { name: 'carry_over_account_chart_id', type: 'account', label: 'carryOverAccount' },
    { name: 'profit_carried_forward_chart_id', type: 'account', label: 'profitCarriedForwardAccount' },
    { name: 'loss_carried_forward_chart_id', type: 'account', label: 'lossCarriedForwardAccount' },

    { name: 'posting_methods', type: 'headline', icon: 'mdi-calculator-variant-outline', label: 'ConfigView.sections.methods' },
    { name: 'accounting_method', type: 'select', label: 'accountingMethod', items: [{ value: 'accrual', titleKey: 'accrual' }, { value: 'cash', titleKey: 'cash' }] },
    { name: 'profit_determination', type: 'select', label: 'profitDetermination', items: [{ value: 'balance', titleKey: 'balance' }, { value: 'income', titleKey: 'income' }] },
    { name: 'inventory_system', type: 'select', label: 'inventorySystem', items: [{ value: 'perpetual', titleKey: 'perpetual' }, { value: 'periodic', titleKey: 'periodic' }] },
    {
        name: 'balance_startdate_method', type: 'select', label: 'balanceStartdateMethod',
        items: [
            { value: 'closed_to', titleKey: 'closedTo' },
            { value: 'start_of_year', titleKey: 'startOfYear' },
            { value: 'all_transactions', titleKey: 'allTransactions' },
            { value: 'last_ob_or_all_transactions', titleKey: 'lastObOrAllTransactions' },
            { value: 'last_ob_or_start_of_year', titleKey: 'lastObOrStartOfYear' },
        ],
    },
    { name: 'yearend_method', type: 'select', label: 'yearendMethod', items: [{ value: 'default', titleKey: 'default' }, { value: 'simple', titleKey: 'simple' }] },

    { name: 'posting_change', type: 'headline', icon: 'mdi-lock-open-variant-outline', label: 'changeabilityAfterPosting', help: 'ConfigView.sections.changeHelp' },
    { name: 'is_changeable', type: 'select', items: never_always_same_day, label: 'salesInvoices' },
    { name: 'ir_changeable', type: 'select', items: never_always_same_day, label: 'purchaseInvoices' },
    { name: 'ar_changeable', type: 'select', items: never_always_same_day, label: 'arTransactions' },
    { name: 'ap_changeable', type: 'select', items: never_always_same_day, label: 'apTransactions' },
    { name: 'gl_changeable', type: 'select', items: never_always_same_day, label: 'glTransactions' },
    { name: 'payments_changeable', type: 'select', items: never_always_same_day, label: 'payments' },
    { name: 'sales_purchase_record_numbers_changeable', type: 'checkbox', label: 'recordNumbersChangeable', tooltip: 'recordNumbersChangeableHelp' },

    { name: 'posting_paid', type: 'headline', icon: 'mdi-cash-check', label: 'showMarkAsPaid', help: 'ConfigView.sections.markPaidHelp' },
    { name: 'is_show_mark_as_paid', type: 'checkbox', label: 'salesInvoices' },
    { name: 'ir_show_mark_as_paid', type: 'checkbox', label: 'purchaseInvoices' },
    { name: 'ar_show_mark_as_paid', type: 'checkbox', label: 'arTransactions' },
    { name: 'ap_show_mark_as_paid', type: 'checkbox', label: 'apTransactions' },

    { name: 'posting_documents', type: 'headline', icon: 'mdi-paperclip', label: 'addDocumentFor', help: 'ConfigView.sections.addDocumentHelp' },
    { name: 'ir_add_doc', type: 'checkbox', label: 'purchaseInvoices' },
    { name: 'ar_add_doc', type: 'checkbox', label: 'arTransactions' },
    { name: 'ap_add_doc', type: 'checkbox', label: 'apTransactions' },
    { name: 'gl_add_doc', type: 'checkbox', label: 'glTransactions' },

    { name: 'datev_check', type: 'headline', icon: 'mdi-check-decagram-outline', label: 'ConfigView.sections.datevCheck', help: 'datevCheckInfo' },
    { name: 'datev_check_on_sales_invoice', type: 'checkbox', label: 'checkOnSalesInvoice', tooltip: 'checkOnSalesInvoiceHelp' },
    { name: 'datev_check_on_purchase_invoice', type: 'checkbox', label: 'checkOnPurchaseInvoice', tooltip: 'checkOnPurchaseInvoiceHelp' },
    { name: 'datev_check_on_ar_transaction', type: 'checkbox', label: 'checkOnArTransaction', tooltip: 'checkOnArTransactionHelp' },
    { name: 'datev_check_on_ap_transaction', type: 'checkbox', label: 'checkOnApTransaction', tooltip: 'checkOnApTransactionHelp' },
    { name: 'datev_check_on_gl_transaction', type: 'checkbox', label: 'checkOnGlTransaction', tooltip: 'checkOnGlTransactionHelp' },

    { name: 'datev_export', type: 'headline', icon: 'mdi-export', label: 'datevAndUstva' },
    { name: 'feature_datev', type: 'checkbox', label: 'featureDatev' },
    { name: 'feature_ustva', type: 'checkbox', label: 'featureUstva' },
    {
        name: 'datev_export_format', type: 'select', label: 'datevExportFormat', tooltip: 'datevExportFormatHelp',
        items: [
            { value: 'cp1252', titleKey: 'strictWithAbort' },
            { value: 'cp1252-translit', titleKey: 'strictWithReplacements' },
            { value: 'utf-8', titleKey: 'laxUtf8' },
        ],
    },

    { name: 'reports', type: 'headline', icon: 'mdi-chart-box-outline', label: 'reports', help: 'ConfigView.sections.reportsHelp' },
    { name: 'feature_balance', type: 'checkbox', label: 'featureBalance' },
    { name: 'feature_eurechnung', type: 'checkbox', label: 'featureEurechnung' },
    { name: 'feature_erfolgsrechnung', type: 'checkbox', label: 'featureErfolgsrechnung' },

    { name: 'bank_import', type: 'headline', icon: 'mdi-bank-transfer', label: 'ConfigView.sections.bankImport' },
    { name: 'no_bank_proposals', type: 'checkbox', label: 'noBankProposals', tooltip: 'noBankProposalsHelp' },
    { name: 'check_bt_duplicates_endtoend', type: 'checkbox', label: 'checkBtDuplicatesEndtoend' },
    { name: 'sepa_export_xml', type: 'checkbox', label: 'sepaExportXml', tooltip: 'sepaExportXmlHelp' },
    { name: 'fuzzy_skonto', type: 'checkbox', label: 'fuzzySkonto' },
    { name: 'fuzzy_skonto_percentage', type: 'input', inputType: 'number', suffix: '%', label: 'fuzzySkontoPercentage', showIf: d => isOn(d.fuzzy_skonto) },

    { name: 'bank_fints', type: 'headline', icon: 'mdi-lan-connect', label: 'fintsProductIdHeadline', keywords: ['fints', 'hbci', 'banking'] },
    { name: 'fints_info', type: 'info', label: 'fintsProductIdIntro', url: 'https://www.fints.org/de/hersteller/produktregistrierung' },
    { name: 'fints_product_id', table: 'defaults_oserp', type: 'input', size: 60, maxlength: 25, placeholderKey: 'fintsProductIdPlaceholder', label: 'fintsProductIdLabel', tooltip: 'fintsProductIdHelp' },
    { name: 'fints_debug', table: 'defaults_oserp', type: 'checkbox', label: 'fintsDebugLabel', tooltip: 'fintsDebugHelp' },
]

export default companyDefaultsConfig
