# Routen der Fachbereiche

Jeder Fachbereich der Immoabrechnung legt hier **eine** Datei `<bereich>.routes.js` ab.
Der Router (`src/core/router/index.js`) und der Rahmen (`views/immo.layout.vue`) sammeln
alle Dateien per `import.meta.glob` ein – niemand muss die gemeinsamen Dateien anfassen.

```js
// contracts.routes.js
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
        meta: { immo_nav: 'immo-contracts' },   // hält den Reiter aktiv
    },
]

// optional: Reiter im Modulkopf (Grundreiter haben sort 10, 20, 30 …)
export const nav = [
    { name: 'immo-contracts', title: 'immo.nav.contracts', icon: 'mdi-file-sign', sort: 25 },
]
```

- Pfade stehen als `immo.routes.<schlüssel>` in den Sprachdateien des Bereichs
  (`views/<bereich>/locales/<sprache>.json`, alle 21 Sprachen; nur ASCII, klein, Bindestriche,
  beginnend mit dem Modulpfad der Sprache, z. B. `/immobilien/vertraege`).
- Fehlt ein Routen-Schlüssel in allen Sprachen, startet der Router nicht – nach jeder Änderung
  `npm run check:routes` ausführen.
- Navigation im Code immer über Route-Namen, nie über Pfade.
