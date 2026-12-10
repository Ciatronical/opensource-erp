// src/features/immo/routes/contracts.routes.js
// Bereich Verträge und Miete: Liste, Akte, Assistent „Neuer Vertrag“, Mieterhöhungen, Kautionen.
export default ({ routePath, guarded }) => [
    {
        ...routePath('immo.routes.contracts'),
        name: 'immo-contracts',
        component: guarded(() => import('../views/contracts/immo.contracts.vue')),
    },
    {
        ...routePath('immo.routes.contract', '/:id(\\d+)'),
        name: 'immo-contract',
        component: guarded(() => import('../views/contracts/immo.contract.vue')),
        meta: { immo_nav: 'immo-contracts' },
    },
    {
        ...routePath('immo.routes.contractNew'),
        name: 'immo-contract-new',
        component: guarded(() => import('../views/contracts/immo.contract-new.vue')),
        meta: { immo_nav: 'immo-contracts' },
    },
    {
        ...routePath('immo.routes.rentIncreases'),
        name: 'immo-rent-increases',
        component: guarded(() => import('../views/contracts/immo.rent-increases.vue')),
        meta: { immo_nav: 'immo-contracts' },
    },
    {
        ...routePath('immo.routes.rentIncreaseNew'),
        name: 'immo-rent-increase-new',
        component: guarded(() => import('../views/contracts/immo.rent-increase-new.vue')),
        meta: { immo_nav: 'immo-contracts' },
    },
    {
        ...routePath('immo.routes.rentIncrease', '/:id(\\d+)'),
        name: 'immo-rent-increase',
        component: guarded(() => import('../views/contracts/immo.rent-increase.vue')),
        meta: { immo_nav: 'immo-contracts' },
    },
    {
        ...routePath('immo.routes.deposits'),
        name: 'immo-deposits',
        component: guarded(() => import('../views/contracts/immo.deposits.vue')),
        meta: { immo_nav: 'immo-contracts' },
    },
]

export const nav = [
    { name: 'immo-contracts', title: 'immo.contracts.sub.contracts', icon: 'mdi-file-sign', sort: 31, group: 'tenants' },
    { name: 'immo-rent-increases', title: 'immo.contracts.sub.increases', icon: 'mdi-trending-up', sort: 33, group: 'tenants' },
    { name: 'immo-deposits', title: 'immo.contracts.sub.deposits', icon: 'mdi-safe-square-outline', sort: 34, group: 'tenants' },
]
