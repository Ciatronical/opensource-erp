// src/core/views/user-config/userConfig.js

const userConfig = [
    { name: "darstellung", type: "headline", icon: "mdi-palette-outline", label: "user_fields.appearance" },

    // Farbschema (Firmenstandard oder eigene Palette) und Hell/Dunkel/System:
    // eigener Baustein, speichert theme_palette und theme_mode selbst
    { name: "theme", type: "theme" },

    {
        name: "locale",
        type: "select",
        items: [
            { value: "de", title: "Deutsch" },
            { value: "en", title: "English" },
            { value: "pl", title: "Polski" },
            { value: "uk", title: "Українська" },
            { value: "ru", title: "Русский" },
            { value: "fr", title: "Français" },
            { value: "nl", title: "Nederlands" },
            { value: "da", title: "Dansk" },
            { value: "nb", title: "Norsk" },
            { value: "sv", title: "Svenska" },
            { value: "et", title: "Eesti" },
            { value: "lv", title: "Latviešu" },
            { value: "lt", title: "Lietuvių" },
            { value: "es", title: "Español" },
            { value: "it", title: "Italiano" },
            { value: "pt", title: "Português" },
            { value: "cs", title: "Čeština" },
            { value: "ro", title: "Română" },
            { value: "tr", title: "Türkçe" },
            { value: "fi", title: "Suomi" },
            { value: "zh", title: "中文" },
        ],
        label: "user_fields.locale",
        tooltip: "user_fields.locale_help",
        fieldstyle: "max-width: 30ch"
    },

    { name: "allgemein", type: "headline", icon: "mdi-tune-variant", label: "user_fields.general" },

    {
        name: "startup-view",
        type: "select",
        items: [
            { value: "customer-vendor", title: "CRM-Ansicht" },
            { value: "main-menu", title: "Hauptmenü" },
            { value: "wall-display", title: "Wandanzeige" },
            { value: "anschlagtafel", title: "Tafel" },
            { value: "mechanic", title: "Mechaniker-Modus" },
            // extension: nur anbieten, wenn die Erweiterung aktiv ist (getFieldItems)
            { value: "shop-overview", title: "Shop-Übersicht", extension: "shop" },
        ],
        label: "user_fields.startupView",
        tooltip: "user_fields.startupView_help",
        fieldstyle: "max-width: 40ch"
    },

    { name: "faktura", type: "headline", icon: "mdi-file-document-outline", label: "user_fields.faktura" },

    {
        name: "faktura_compact_view",
        type: "checkbox",
        label: "user_fields.fakturaCompactView",
        tooltip: "user_fields.fakturaCompactView_help"
    },

    { name: "buchhaltung", type: "headline", icon: "mdi-calculator-variant-outline", label: "user_fields.accounting" },

    {
        name: "accounting_easymode",
        type: "checkbox",
        default: true,
        label: "user_fields.accountingEasymode",
        tooltip: "user_fields.accountingEasymode_help"
    },

    { name: "postfach", type: "headline", icon: "mdi-account-circle-outline", label: "user_fields.ownMailbox" },

    // Eigenes Postfach für das E-Mail-Programm: eigener Baustein, speichert selbst
    { name: "own_mailbox", type: "own-mailbox" },

    { name: "email", type: "headline", icon: "mdi-email-outline", label: "user_fields.emailSignature" },

    // Signatur mit Impressum: eigener Baustein, speichert selbst
    { name: "email_signature", type: "email-signature" },

    { name: "briefe", type: "headline", icon: "mdi-email-newsletter", label: "user_fields.letters" },

    // Eigene Unterschrift (Bild): eigene Tabelle, nicht employee_config_oserp
    { name: "signature", type: "signature" },

    { name: "drucker", type: "headline", icon: "mdi-printer-outline", label: "user_fields.printer" },

    {
        name: "default_printer_id",
        type: "select",
        storeItems: "printers",
        itemValue: "id",
        itemTitle: "printer_description",
        clearable: true,
        label: "user_fields.defaultPrinter",
        tooltip: "user_fields.defaultPrinter_help",
        fieldstyle: "max-width: 40ch"
    },
];

export default userConfig;
