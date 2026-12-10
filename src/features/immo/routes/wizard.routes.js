// src/features/immo/routes/wizard.routes.js
// Assistent "Haus anlegen": geführte Eingabe mit Entwurf (speichern und später fortsetzen) und Vorschau vor dem Anlegen.

export default ({ routePath, guarded }) => [
    {
        ...routePath('immo.routes.wizard'),
        name: 'immo-wizard',
        component: guarded(() => import('../views/wizard/immo.wizard.vue')),
        meta: { immo_nav: 'immo-objects' },
    },
]
