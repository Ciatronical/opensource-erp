// src/features/immo/routes/meters.routes.js
// Bereich Zähler: Hauptseite (Zählerbaum, Ablesung, Rundgang, Fälligkeiten), Messstellen-Akte, Ablese-Rundgang.
// Pfade stehen als immo.routes.<schlüssel> in views/meters/locales/<sprache>.json.

export default ({ routePath, guarded }) => [
    {
        ...routePath('immo.routes.meters'),
        name: 'immo-meters',
        component: guarded(() => import('../views/meters/immo.meters.vue')),
    },
    {
        ...routePath('immo.routes.meter_point', '/:id(\\d+)'),
        name: 'immo-meter-point',
        component: guarded(() => import('../views/meters/immo.meter-point.vue')),
        meta: { immo_nav: 'immo-meters' },
    },
    {
        ...routePath('immo.routes.reading_round', '/:id(\\d+)'),
        name: 'immo-reading-round',
        component: guarded(() => import('../views/meters/immo.reading-round.vue')),
        meta: { immo_nav: 'immo-meters' },
    },
]

// Reiter im Modulkopf (nach Objekten und Vorgängen)
export const nav = [
    { name: 'immo-meters', title: 'immo.nav.meters', icon: 'mdi-counter', sort: 22, group: 'objects' },
]
