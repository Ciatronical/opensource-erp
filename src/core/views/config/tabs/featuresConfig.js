// src/core/views/config/tabs/featuresConfig.js
//
// Zusatzfunktionen auf der Seite „Module und Funktionen" (Schlüssel feature_*
// in defaults_oserp). Aufbau wie crmDefaultsConfig.js. Die Erweiterungen mit
// eigenem Datenbankschema (LxCars, Shop …) liegen in extensions_oserp und
// brauchen beim Umschalten ein Schema-Update (components/config-extensions.vue).
//
// ANPR und NVR starten bzw. stoppen beim Umschalten Dienste: das fängt die
// Elternansicht (client-defaults.view.vue, onDataChange) mit einem Dialog ab.

import { isOn } from '../configSections.js'

const featuresConfig = [
    // Lizenzschlüssel für Werkstattplaner und Kundenportal; bringt seine Karte selbst mit
    { name: 'service_contract', type: 'headline', bare: true, label: 'ServiceLicense.title', component: 'service-contract', keywords: ['lizenz', 'lizenzschlüssel', 'servicevertrag'] },
    { name: 'extensions', type: 'headline', icon: 'mdi-puzzle-outline', label: 'extensions.title', help: 'extensions.intro', component: 'extensions', keywords: ['lxcars', 'shop', 'trading', 'immo', 'branche', 'modul'] },

    { name: 'features_sales', type: 'headline', icon: 'mdi-cart-outline', label: 'salesFeatures' },
    // Schaltet nur das Angebot ab; bestehende Abrechnungen laufen weiter —
    // darum der Hinweis mit Anzahl (context.recurringActive aus getDefaults)
    { name: 'feature_recurring', type: 'checkbox', icon: 'mdi-autorenew', label: 'featureRecurring', tooltip: 'featureRecurringDesc' },
    {
        name: 'feature_recurring_hint', type: 'info', label: 'featureRecurringActiveHint',
        params: context => ({ count: context.recurringActive }),
        showIf: (d, store, context) => !isOn(d.feature_recurring) && context.recurringActive > 0,
    },
    // § 13b UStG: Speichern legt die Steuerzone an bzw. blendet sie aus (SQL reverse_charge_set)
    { name: 'feature_reverse_charge', type: 'checkbox', icon: 'mdi-swap-horizontal-bold', label: 'featureReverseCharge', tooltip: 'featureReverseChargeDesc' },
    { name: 'reverse_charge_text', type: 'textarea', rows: 2, label: 'reverseChargeText', tooltip: 'reverseChargeTextHint', showIf: d => isOn(d.feature_reverse_charge) },

    { name: 'features_workshop', type: 'headline', icon: 'mdi-car-wrench', label: 'workshopFeatures', showIf: (d, store) => store.isLxCars() },
    { name: 'feature_werkstattplaner', type: 'checkbox', icon: 'mdi-calendar-clock', label: 'featureWorkshopPlanner', tooltip: 'featureWorkshopPlannerDesc' },
    { name: 'feature_part_search', type: 'checkbox', icon: 'mdi-magnify-scan', label: 'featurePartSearch', tooltip: 'featurePartSearchDesc' },
    // Braucht die Apache-Weiterleitung zum Gerät, darum Standard aus
    { name: 'feature_gutmann', type: 'checkbox', icon: 'mdi-car-cog', label: 'featureGutmann', tooltip: 'featureGutmannDesc' },
    { name: 'feature_gutmann_hint', type: 'info', label: 'featureGutmannHint', code: 'sudo ./install/gutmann-proxy.sh <adresse:port>', showIf: d => isOn(d.feature_gutmann) },

    { name: 'features_camera', type: 'headline', icon: 'mdi-cctv', label: 'cameraAndSurveillance' },
    { name: 'feature_anpr', type: 'checkbox', icon: 'mdi-car-search', label: 'ConfigView.fields.anpr', tooltip: 'featureAnprDesc' },
    { name: 'feature_nvr', type: 'checkbox', icon: 'mdi-cctv', label: 'ConfigView.fields.nvr', tooltip: 'featureNvrDesc' },
    // Lichtautomatik der Videoüberwachung. Die Vorgaben stehen genauso in den SQL-Funktionen
    // camera_light_minutes() und camera_alarm_time(), die der Kameradienst fragt.
    { name: 'camera_light_active', type: 'checkbox', icon: 'mdi-lightbulb-on-outline', label: 'cameraLightActive', tooltip: 'cameraLightActiveDesc', showIf: d => isOn(d.feature_nvr), keywords: ['licht', 'lichtautomatik', 'bewegungsmelder'] },
    { name: 'camera_light_minutes', type: 'input', inputType: 'number', size: 5, default: '15', label: 'cameraLightMinutes', tooltip: 'cameraLightMinutesDesc', showIf: d => isOn(d.feature_nvr) && isOn(d.camera_light_active), keywords: ['licht', 'leuchtdauer'] },
    { name: 'camera_alarm_from', type: 'input', inputType: 'time', size: 10, default: '21:00', label: 'cameraAlarmFrom', tooltip: 'cameraAlarmDesc', showIf: d => isOn(d.feature_nvr) && isOn(d.camera_light_active), keywords: ['alarm', 'alarmzeit', 'einbruch', 'diebstahl'] },
    { name: 'camera_alarm_to', type: 'input', inputType: 'time', size: 10, default: '05:00', label: 'cameraAlarmTo', tooltip: 'cameraAlarmDesc', showIf: d => isOn(d.feature_nvr) && isOn(d.camera_light_active), keywords: ['alarm', 'alarmzeit', 'einbruch', 'diebstahl'] },

    // Nur Systemadministratoren; jede Ausführung landet in sql_tool_log
    { name: 'features_tools', type: 'headline', icon: 'mdi-tools', label: 'toolsFeatures', showIf: (d, store) => store.isAdmin() },
    { name: 'developer_sql_tool_enabled', type: 'checkbox', icon: 'mdi-database-cog-outline', label: 'featureSqlTool', tooltip: 'featureSqlToolDesc' },
    { name: 'developer_sql_tool_hint', type: 'info', color: 'warning', label: 'featureSqlToolOnHint', showIf: d => isOn(d.developer_sql_tool_enabled) },
]

export default featuresConfig
