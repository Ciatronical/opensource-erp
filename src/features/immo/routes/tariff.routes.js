// src/features/immo/routes/tariff.routes.js
// Bereich Tarifcheck: Übersicht aller Lieferverträge mit Ampel, Liefervertrag mit Ergebnis, Preisständen, Vergleich und Wechsel.
// Pfade stehen als immo.routes.<schlüssel> in views/tariff/locales/<sprache>.json.

export default ({ routePath, guarded }) => [
    {
        ...routePath('immo.routes.tariff'),
        name: 'immo-tariff',
        component: guarded(() => import('../views/tariff/immo.tariff.vue')),
    },
    {
        ...routePath('immo.routes.supply_contract', '/:id(\\d+)'),
        name: 'immo-supply-contract',
        component: guarded(() => import('../views/tariff/immo.supply-contract.vue')),
        meta: { immo_nav: 'immo-tariff' },
    },
]

// Reiter im Modulkopf: bei den Zählern (Gruppe Objekte)
export const nav = [
    { name: 'immo-tariff', title: 'immo.nav.tariff', icon: 'mdi-flash-alert-outline', sort: 23, group: 'objects' },
]
