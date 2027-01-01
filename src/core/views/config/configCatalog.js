// src/core/views/config/configCatalog.js
//
// Aufbau der Firmenkonfiguration: welche Seiten es gibt, in welcher Gruppe
// der Seitenleiste sie stehen und welche Abschnitte sie zeigen.
//
// Eine Seite besteht aus Abschnitten (Namen der Überschriften in den
// Feldlisten unter tabs/), einer eigenen Komponente oder beidem. Ein Feld an
// eine andere Stelle zu verschieben heißt: es in der Feldliste umsetzen oder
// seinen Abschnitt hier einer anderen Seite zuordnen — Suche, Übersicht und
// Links von außen folgen von selbst.
//
// Titel und Beschreibung: ConfigView.pages.<value>.title / .desc,
// Gruppen: ConfigView.groups.<key> in den Sprachdateien.

import { defineAsyncComponent } from 'vue'
import { buildSections } from './configSections.js'
import companyDefaultsConfig from './tabs/companyDefaultsConfig.js'
import featuresConfig from './tabs/featuresConfig.js'
import crmDefaultsConfig, { ebayOhneShop } from './tabs/crmDefaultsConfig.js'
import lxcarsDefaultsConfig from './tabs/lxcarsDefaultsConfig.js'
import shopDefaultsConfig from './tabs/shopDefaultsConfig.js'
import aiDefaultsConfig from './tabs/aiDefaultsConfig.js'
import anprDefaultsConfig from './tabs/anprDefaultsConfig.js'
import masterLists from './tabs/masterListsConfig.js'

const lxcarsSections = buildSections(lxcarsDefaultsConfig, 'defaults_oserp')
const shopSections = buildSections(shopDefaultsConfig, 'defaults_oserp')
const aiSections = buildSections(aiDefaultsConfig, 'defaults_oserp')

/** Alle Abschnitte nach Namen */
const sections = Object.fromEntries([
    ...buildSections(companyDefaultsConfig, 'defaults'),
    ...buildSections(featuresConfig, 'defaults_oserp'),
    ...buildSections(crmDefaultsConfig, 'defaults_oserp'),
    ...aiSections, ...lxcarsSections, ...shopSections,
].map(section => [section.name, section]))

const names = list => list.map(section => section.name)

/**
 * Gruppen der Seitenleiste mit ihren Seiten
 *
 * sections:  Namen der Abschnitte in der Reihenfolge der Anzeige
 * component: eigene Ansicht, steht vor den Abschnitten
 * props:     was sie bekommt: defaults, crmDefaults, openPanel
 * panels:    anspringbare Bereiche einer eigenen Ansicht (data-panel dort)
 * searchSections: Felder einer eigenen Ansicht, nur für die Suche
 * wide:      volle Breite (Tabellen)
 * showIf:    Seite nur, wenn die Bedingung zutrifft
 */
const configGroups = [
    {
        key: 'company', icon: 'mdi-domain',
        pages: [
            { value: 'company', icon: 'mdi-domain', sections: ['company_address', 'company_logo', 'company_imprint', 'company_ids', 'company_presets', 'company_signature'], keywords: ['firma', 'stammdaten', 'adresse', 'ust-idnr', 'steuernummer', 'währung', 'sprache', 'stundensatz'] },
            { value: 'printing', icon: 'mdi-printer-outline', sections: ['printers', 'print_templates', 'print_options'], keywords: ['drucken', 'print'] },
            { value: 'employees', icon: 'mdi-account-tie-outline', wide: true, component: defineAsyncComponent(() => import('./tabs/employees.tab.vue')), keywords: ['mitarbeiter', 'personal', 'verkäufer', 'benutzer', 'ungültig', 'staff'] },
            { value: 'warehouse', icon: 'mdi-warehouse', sections: ['warehouse_default', 'warehouse_no_check', 'warehouse_transfer', 'stocktaking'], keywords: ['lager', 'bestand', 'stock', 'lagerplatz'] },
        ],
    },
    {
        key: 'usage', icon: 'mdi-palette-outline',
        pages: [
            { value: 'appearance', icon: 'mdi-palette-outline', sections: ['appearance', 'startup-view', 'easymode', 'infobar', 'misc', 'debug'], keywords: ['oberfläche', 'bedienung', 'ansicht'] },
            { value: 'calendar', icon: 'mdi-calendar-clock-outline', sections: ['calendar', 'wall_display'], keywords: ['termin', 'wandanzeige'] },
            { value: 'files', icon: 'mdi-folder-open-outline', sections: ['filemanager', 'file_storage', 'file_webdav'], keywords: ['dateien', 'dms', 'dokumente', 'ablage'] },
        ],
    },
    {
        key: 'communication', icon: 'mdi-message-text-outline',
        pages: [
            { value: 'email', icon: 'mdi-email-outline', sections: ['email_credentials', 'email_imap', 'email_smtp', 'email_accounts', 'email_client', 'mail_dispatch', 'mail_senders'], keywords: ['e-mail', 'mail', 'postfach', 'mailserver', 'rechnungseingang'] },
            { value: 'whatsapp', icon: 'mdi-whatsapp', sections: ['whatsapp', 'whatsapp_business_api', 'whatsapp_templates', 'whatsapp_template_assignments', 'whatsapp_reminders'], keywords: ['messenger', 'chat', 'meta'] },
            { value: 'messages', icon: 'mdi-message-processing-outline', sections: ['sms', 'telegram'], keywords: ['messenger', 'nachrichten'] },
            { value: 'send_times', icon: 'mdi-send-clock-outline', sections: ['send_times'], keywords: ['später senden', 'nachtruhe', 'nachts', 'sendezeit', 'zeitversetzt'] },
            { value: 'phone', icon: 'mdi-phone-outline', sections: ['phone_forwarding', 'phone_holidays', 'phone_sip', 'phoneintegration'], keywords: ['telefon', 'anruf', 'weiterleitung', 'asterisk', 'sip', 'ansage', 'feiertag'] },
            { value: 'mailings', icon: 'mdi-bullhorn-outline', sections: ['mailings', 'brevo'], keywords: ['rundschreiben', 'newsletter', 'serienbrief'] },
        ],
    },
    {
        key: 'documents', icon: 'mdi-file-document-outline',
        pages: [
            { value: 'documents', icon: 'mdi-file-document-outline', sections: ['document_dispatch', 'order_confirmation', 'record_dates', 'parts_search', 'record_links', 'orders_deleteable'], keywords: ['beleg', 'auftrag', 'rechnung', 'angebot', 'lieferschein'] },
            { value: 'ranges_of_numbers', icon: 'mdi-numeric', sections: ['numbers_sales', 'numbers_purchase', 'numbers_master'], keywords: ['nummer', 'nummernkreis', 'rechnungsnummer', 'kundennummer', 'artikelnummer'] },
            { value: 'einvoice', icon: 'mdi-file-document-check-outline', component: defineAsyncComponent(() => import('./tabs/einvoice.tab.vue')), props: ['defaults'], searchSections: [{ name: 'einvoice_mode', label: 'einvoice.headline', fields: [{ name: 'create_zugferd_invoices', label: 'einvoice.mode_label' }] }], keywords: ['erechnung', 'e-rechnung', 'zugferd', 'xrechnung', 'factur-x', 'xml', 'leitweg'] },
            { value: 'payment', icon: 'mdi-credit-card-outline', sections: ['payment', 'sumup'], keywords: ['zahlung', 'kartenzahlung', 'terminal', 'kasse'] },
            { value: 'shipping', icon: 'mdi-truck-fast-outline', sections: ['dhl', 'dhl_shipper', 'eletter'], keywords: ['versand', 'paket', 'brief', 'post'] },
        ],
    },
    {
        key: 'accounting', icon: 'mdi-calculator-variant-outline',
        pages: [
            { value: 'default_accounts', icon: 'mdi-bank-outline', sections: ['accounts_default', 'accounts_differences', 'accounts_year_end'], keywords: ['konto', 'konten', 'sachkonto', 'fibu', 'erlöskonto', 'aufwandskonto', 'jahresabschluss'] },
            { value: 'posting_configuration', icon: 'mdi-file-document-edit-outline', sections: ['posting_methods', 'posting_change', 'posting_paid', 'posting_documents'], keywords: ['buchung', 'buchen', 'änderbar', 'bezahlt'] },
            { value: 'datev', icon: 'mdi-export', sections: ['datev_export', 'datev_check', 'reports'], keywords: ['datev', 'steuerberater', 'ustva', 'bilanz', 'bwa'] },
            { value: 'bank', icon: 'mdi-bank-transfer', sections: ['bank_import', 'bank_fints'], keywords: ['sepa', 'überweisung', 'fints', 'ebics', 'hbci', 'banking', 'skonto'] },
            { value: 'receipts', icon: 'mdi-file-search-outline', sections: ['belegsuche', 'accounting'], keywords: ['eingangsrechnung', 'beleg', 'scan', 'portal'] },
        ],
    },
    {
        key: 'modules', icon: 'mdi-puzzle-outline',
        pages: [
            { value: 'features', icon: 'mdi-puzzle-outline', sections: ['ebay', 'service_contract', 'extensions', 'features_sales', 'features_workshop', 'features_camera', 'features_tools'], keywords: ['feature', 'funktion', 'modul', 'erweiterung', 'lizenz', 'servicevertrag'] },
            { value: 'ai_health', icon: 'mdi-robot-happy-outline', sections: [...names(aiSections), 'weroni'], keywords: ['ki', 'künstliche intelligenz', 'ai', 'spracheingabe', 'api-key', 'datenschutz', 'anthropic'] },
            { value: 'portal', icon: 'mdi-web', wide: true, component: defineAsyncComponent(() => import('./tabs/portal/portal.tab.vue')), keywords: ['kundenportal', 'webseite', 'hugocms', 'kundenkonto', 'login'] },
            { value: 'lxcars', icon: 'mdi-car', sections: names(lxcarsSections), showIf: store => store.isLxCars(), keywords: ['fahrzeug', 'auto', 'werkstatt', 'kfz', 'reifen'] },
            { value: 'shop', icon: 'mdi-storefront-outline', sections: names(shopSections), showIf: store => store.isExtensionEnabled('shop'), keywords: ['webshop', 'onlineshop', 'warenkorb', 'bestellung', 'paypal'] },
            { value: 'anpr', icon: 'mdi-car-search', wide: true, component: defineAsyncComponent(() => import('./tabs/anpr-defaults.tab.vue')), props: ['crmDefaults'], searchSections: buildSections(anprDefaultsConfig, 'defaults_oserp'), showIf: store => store.isAnprEnabled(), keywords: ['kennzeichen', 'kamera', 'nummernschild'] },
        ],
    },
    {
        key: 'lists', icon: 'mdi-format-list-bulleted-type',
        pages: [
            {
                value: 'add', icon: 'mdi-percent-outline', component: defineAsyncComponent(() => import('./tabs/add.tab.vue')),
                keywords: ['grunddaten', 'steuer', 'mwst', 'konto'],
                panels: [
                    { name: 'buchungsgruppen', titleKey: 'add_fields.buchungsgruppen.title', keywords: ['buchungsgruppe', 'booking group'] },
                    { name: 'taxzones', titleKey: 'add_fields.taxzones.title', keywords: ['steuerzone', 'taxzone'] },
                    { name: 'taxes', titleKey: 'add_fields.taxes.title', keywords: ['steuersatz', 'mwst', 'ust', 'tax'] },
                    { name: 'bank_accounts', titleKey: 'add_fields.bank_accounts.title', keywords: ['bankkonto', 'iban', 'bankzugang', 'fints', 'ebics'] },
                ],
            },
            {
                value: 'master_lists', icon: 'mdi-format-list-bulleted-type', component: defineAsyncComponent(() => import('./tabs/master-lists.tab.vue')), props: ['openPanel'],
                keywords: ['stammdaten', 'listen', 'master data'],
                panels: masterLists.map(list => ({ name: list.key, titleKey: `masterLists.${list.key}.title`, keywords: list.keywords })),
            },
        ],
    },
]

// Der Hinweis „eBay ohne Shop-Erweiterung" zählt nur, wenn er zutrifft
sections.ebay.showIf = ebayOhneShop

for (const page of configGroups.flatMap(group => group.pages)) {
    page.sections = (page.sections || []).map((name) => {
        if (!sections[name]) throw new Error(`configCatalog: unbekannter Abschnitt „${name}"`)
        return sections[name]
    })
}

const allPages = configGroups.flatMap(group => group.pages)

/**
 * Felder, die sich nicht leeren lassen: Name → Feld
 *
 * Pflichtfelder (required) und alle Zugangsdaten (type "password") — ein
 * versehentlich geleertes Passwort soll keine Anbindung lahmlegen.
 */
export const keptFields = new Map(
    allPages.flatMap(page => [...page.sections, ...(page.searchSections || [])])
        .flatMap(section => section.fields)
        .filter(field => field.required || field.type === 'password')
        .map(field => [field.name, field])
)

/** Frühere Reiter, deren Einstellungen jetzt auf anderen Seiten stehen (Lesezeichen) */
const FORMER_TABS = {
    crm: 'appearance',
    record_links: 'documents',
    orders_deleteable: 'documents',
    stocktaking: 'warehouse',
    datev_check_configuration: 'datev',
}

/**
 * Findet Seite, Abschnitt und Feld zu einem Link von außen
 *
 * Feld- und Abschnittsname entscheiden, der Reiter zählt nur, wenn sie nichts
 * Bekanntes nennen — so bleiben Links gültig, wenn Felder die Seite wechseln.
 *
 * @param {Object} query ?tab=, ?focus= (Feld oder Abschnitt), ?panel= (Abschnitt)
 * @returns {{ page: string, section: string, field: string }}
 */
export function resolveTarget({ tab = '', focus = '', panel = '' }) {
    const wanted = focus || panel
    if (wanted) {
        for (const page of allPages) {
            for (const section of [...page.sections, ...(page.searchSections || [])]) {
                if (section.fields.some(field => field.name === wanted)) return { page: page.value, section: section.name, field: wanted }
            }
        }
        for (const page of allPages) {
            if (page.sections.some(s => s.name === wanted) || page.panels?.some(p => p.name === wanted)) {
                return { page: page.value, section: wanted, field: '' }
            }
        }
    }
    const value = FORMER_TABS[tab] || tab
    return { page: allPages.some(p => p.value === value) ? value : 'overview', section: '', field: wanted }
}

export default configGroups
