// src/features/immo/routes/billing.routes.js
// Bereich Abrechnung: Übersicht "Abrechnungen" und der Arbeitsplatz einer Abrechnung (immo-settlement, mit ID).

export default ({ routePath, guarded }) => [
    {
        ...routePath('immo.routes.billing'),
        name: 'immo-billing',
        component: guarded(() => import('../views/billing/immo.billing.vue')),
    },
    {
        ...routePath('immo.routes.billing_settlement', '/:id(\\d+)'),
        name: 'immo-settlement',
        component: guarded(() => import('../views/billing/immo.settlement.vue')),
        meta: { immo_nav: 'immo-billing' },
    },
]

export const nav = [
    { name: 'immo-billing', title: 'immo.nav.billing', icon: 'mdi-calculator-variant-outline', sort: 51, group: 'billing' },
]
