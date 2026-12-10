// src/features/immo/routes/finance.routes.js
// Ankauf ("Haus kaufen"), Finanzen (Darlehen, Steuer, Empfehlungen) und Betrieb (Pflichten, Technik, Versicherung, Mängel, Neuvermietung, Übergabe)

export default ({ routePath, guarded }) => [
    {
        ...routePath('immo.routes.acquisition'),
        name: 'immo-acquisition',
        component: guarded(() => import('../views/finance/immo.acquisition.vue')),
    },
    {
        ...routePath('immo.routes.prospect', '/:id(\\d+)'),
        name: 'immo-prospect',
        component: guarded(() => import('../views/finance/immo.prospect.vue')),
        meta: { immo_nav: 'immo-acquisition' },
    },
    {
        ...routePath('immo.routes.finance'),
        name: 'immo-finance',
        component: guarded(() => import('../views/finance/immo.finance.vue')),
    },
    {
        ...routePath('immo.routes.loan', '/:id(\\d+)'),
        name: 'immo-loan',
        component: guarded(() => import('../views/finance/immo.loan.vue')),
        meta: { immo_nav: 'immo-finance' },
    },
    {
        ...routePath('immo.routes.operations'),
        name: 'immo-operations',
        component: guarded(() => import('../views/finance/immo.operations.vue')),
    },
    {
        ...routePath('immo.routes.handover'),
        name: 'immo-handover',
        component: guarded(() => import('../views/finance/immo.handover.vue')),
        meta: { immo_nav: 'immo-operations' },
    },
]

// Reiter im Modulkopf (Grundreiter haben sort 10, 20, 30 …)
export const nav = [
    { name: 'immo-acquisition', title: 'immo.nav.acquisition', icon: 'mdi-home-search-outline', sort: 71, group: 'acquisition' },
    { name: 'immo-finance', title: 'immo.nav.finance', icon: 'mdi-bank-outline', sort: 72, group: 'acquisition' },
    { name: 'immo-operations', title: 'immo.nav.operations', icon: 'mdi-wrench-clock', sort: 23, group: 'objects' },
]
