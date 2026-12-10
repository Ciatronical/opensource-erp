// src/features/immo/routes/documents.routes.js
// Bereich Dokumente, KI-Auslesung und Schriftverkehr: Eingang, Objektakte, Prüfung, Schreiben, Vorlagen.
export default ({ routePath, guarded }) => [
    {
        ...routePath('immo.routes.documents'),
        name: 'immo-documents',
        component: guarded(() => import('../views/documents/immo.documents.vue')),
    },
    {
        ...routePath('immo.routes.document', '/:id(\\d+)'),
        name: 'immo-document',
        component: guarded(() => import('../views/documents/immo.document.vue')),
        meta: { immo_nav: 'immo-documents' },
    },
    {
        ...routePath('immo.routes.letters'),
        name: 'immo-letters',
        component: guarded(() => import('../views/documents/immo.letters.vue')),
    },
    {
        ...routePath('immo.routes.letterNew'),
        name: 'immo-letter-new',
        component: guarded(() => import('../views/documents/immo.letter-new.vue')),
        meta: { immo_nav: 'immo-letters' },
    },
    {
        ...routePath('immo.routes.letter', '/:id(\\d+)'),
        name: 'immo-letter',
        component: guarded(() => import('../views/documents/immo.letter.vue')),
        meta: { immo_nav: 'immo-letters' },
    },
]

export const nav = [
    { name: 'immo-documents', title: 'immo.nav.documents', icon: 'mdi-file-document-multiple-outline', sort: 61, group: 'documents' },
    { name: 'immo-letters', title: 'immo.nav.letters', icon: 'mdi-email-multiple-outline', sort: 62, group: 'documents' },
]
