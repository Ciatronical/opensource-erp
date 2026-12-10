// src/features/immo/routes/money.routes.js
// Bereich Geld: Gewinn-Cockpit, Bank-Eingang, Sollstellung, Mietkonten, Mahnwesen, Vorschau, Eigentümer, Abschluss.
// Alle Routen sind flach; meta.immo_nav hält den Modulreiter „Geld“ aktiv.
export default ({ routePath, guarded }) => [
    {
        ...routePath('immo.routes.money'),
        name: 'immo-money',
        component: guarded(() => import('../views/money/immo.money-profit.vue')),
    },
    {
        ...routePath('immo.routes.money_bank'),
        name: 'immo-money-bank',
        component: guarded(() => import('../views/money/immo.money-bank.vue')),
        meta: { immo_nav: 'immo-money' },
    },
    {
        ...routePath('immo.routes.money_charges'),
        name: 'immo-money-charges',
        component: guarded(() => import('../views/money/immo.money-charges.vue')),
        meta: { immo_nav: 'immo-money' },
    },
    {
        ...routePath('immo.routes.money_accounts'),
        name: 'immo-money-accounts',
        component: guarded(() => import('../views/money/immo.money-accounts.vue')),
        meta: { immo_nav: 'immo-money' },
    },
    {
        ...routePath('immo.routes.money_account', '/:id(\\d+)'),
        name: 'immo-money-account',
        component: guarded(() => import('../views/money/immo.money-account.vue')),
        meta: { immo_nav: 'immo-money-accounts' },
    },
    {
        ...routePath('immo.routes.money_dunning'),
        name: 'immo-money-dunning',
        component: guarded(() => import('../views/money/immo.money-dunning.vue')),
        meta: { immo_nav: 'immo-money' },
    },
    {
        ...routePath('immo.routes.money_outlook'),
        name: 'immo-money-outlook',
        component: guarded(() => import('../views/money/immo.money-outlook.vue')),
        meta: { immo_nav: 'immo-money' },
    },
    {
        ...routePath('immo.routes.money_owner'),
        name: 'immo-money-owner',
        component: guarded(() => import('../views/money/immo.money-owner.vue')),
        meta: { immo_nav: 'immo-money' },
    },
    {
        ...routePath('immo.routes.money_close'),
        name: 'immo-money-close',
        component: guarded(() => import('../views/money/immo.money-close.vue')),
        meta: { immo_nav: 'immo-money' },
    },
]

export const nav = [
    { name: 'immo-money-bank', title: 'immo.money.tab.bank', icon: 'mdi-bank-transfer-in', sort: 41, group: 'money' },
    { name: 'immo-money-accounts', title: 'immo.money.tab.accounts', icon: 'mdi-book-account-outline', sort: 42, group: 'money' },
    { name: 'immo-money-dunning', title: 'immo.money.tab.dunning', icon: 'mdi-email-alert-outline', sort: 43, group: 'money' },
    { name: 'immo-money', title: 'immo.money.tab.profit', icon: 'mdi-chart-waterfall', sort: 44, group: 'money' },
    { name: 'immo-money-charges', title: 'immo.money.tab.charges', icon: 'mdi-calendar-month-outline', sort: 45, group: 'money' },
    { name: 'immo-money-outlook', title: 'immo.money.tab.outlook', icon: 'mdi-chart-timeline-variant', sort: 46, group: 'money' },
    { name: 'immo-money-owner', title: 'immo.money.tab.owner', icon: 'mdi-account-cash-outline', sort: 47, group: 'money' },
    { name: 'immo-money-close', title: 'immo.money.tab.close', icon: 'mdi-lock-clock', sort: 48, group: 'money' },
]
