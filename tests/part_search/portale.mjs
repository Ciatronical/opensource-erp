// tests/part_search/portale.mjs
//
// Nachgebaute Lieferantenportale für den Test der Online-Teilesuche. Jedes
// steht für eine Bauart, die bei echten Portalen vorkommt:
//   /formular  Anmeldeformular mit CSRF-Schlüssel, JSON-Suche, Preise in einer zweiten Abfrage, PLN
//   /html      klassische Seiten: Anmeldung per Formular, Trefferliste als Tabelle, EUR
//   /token     Einzelseiten-Anwendung: Anmeldung liefert ein Token, Suche als POST mit Bearer
//   /signiert  Suche nur mit einer im Browser berechneten Prüfsumme
//   /shop      offener Shop ohne Anmeldung, Bruttopreise
//   /oidc      Anmeldung bei einem getrennten Anmeldedienst: Weiterleitungen hin und zurück, das Token
//              steht am Ende hinter „#“ in der Adresse; Treffer im Format JSON:API mit Verweisen
//   /korb      Großhändler mit Warenkorb, gebaut wie das Portal von Hart: Anmeldung, Trefferliste mit
//              Symbolknöpfen ohne Text (einer davon versteckt), Mengenfeld, Hinzufügen per fetch; in der
//              Liste stehen auch Ersatzteile anderer Marken und Teile ohne Knopf
//   /laden     klassischer Shop mit Warenkorb: Formulare ohne Skript, Menge als Auswahlliste, Marke nur
//              als Bild, daneben „Sofort kaufen“
//   /varianten Vier kleine Portale ohne Anmeldung für die Fälle, in denen das Portal den Druck nicht sauber annimmt:
//              /varianten/zaehler  nach dem Druck gelingt nur ein Zählpixel (POST, 200), das Einlegen wird abgelehnt
//              /varianten/ablauf   die Sitzung ist abgelaufen: das Einlegen (Formular) wird auf die Anmeldung umgeleitet
//              /varianten/rundet   das Portal rechnet die Menge auf Vielfache von 6 um, sobald sie sich ändert
//              /varianten/fehler   das Einlegen wird mit Status 200 und einer Fehlermeldung beantwortet, der Warenkorb bleibt leer
//   /etikett   Warenkorb-Portal ohne Anmeldung für die Erkennung des Treffers (Etikett im Aufbau, Symbolknöpfe, Sets und Zubehör, Titel
//              mit Original/OE, Warenkorb-Verweis mit Query): jede Teilenummer W 71nn zeigt eine andere Trefferseite (ETIKETT); der Server
//              zählt, was eingelegt wurde (carts.etikett) und ob ein Knopf mit data-danger oder die Warenkorb-Seite mit Query gedrückt wurde
//              (danger.etikett). Teilenummer W 9000: sehr große Trefferseite (die Probeabfrage dauert Sekunden); /etikett/schnell/: Seite nur mit
//              einem Schnellbestell-Formular (kein Suchfeld)
//   /ki        nachgebaute KI: antwortet wie die Messages-Schnittstelle mit Websuche (Suchergebnisse, dann die Antwort
//              als JSON), ohne Schlüssel zu prüfen. Der Server fragt sie nur im Test (OSERP_PART_SEARCH_AI_URL)
// Bei /korb und /laden zählt der Server mit, ob jemand Kasse, Bestellen, Sofortkauf oder Vergleichen
// drückt (danger) — die Erweiterung darf das nie.
// Start: node tests/part_search/portale.mjs [Port]   Zugang: werkstatt / geheim#42

import http from 'node:http'
import crypto from 'node:crypto'

export const USER = 'werkstatt'
export const PASS = 'geheim#42'

const PARTS = [
    { id: 70011, nr: '1K0 615 301 AA', brand: 'VAG', name: 'Bremsscheibe vorne 312 mm', price: 45.2, uvp: 89.9, stock: 4 },
    { id: 70012, nr: '09.9772.11', brand: 'BREMBO', name: 'Bremsscheibe Brembo belüftet', price: 38.75, uvp: 71.5, stock: 0, cross: '1K0615301AA' },
    { id: 70013, nr: 'W 712/95', brand: 'MANN-FILTER', name: 'Ölfilter', price: 1234.56, uvp: 2000, stock: 12 },
    // Für den Warenkorb: fast gleiche Nummer, gleiche Nummer bei zwei Marken, Teil ohne Bestand mit Ersatz,
    // Verpackungseinheit (pack), ohne Mengenfeld im Shop (single), vom Portal verschluckt (drop) oder abgelehnt (refuse)
    { id: 70014, nr: 'W 712', brand: 'MANN-FILTER', name: 'Ölfilter klein', price: 2.59, uvp: 5.2, stock: 11 },
    { id: 70015, nr: 'OC 47', brand: 'KNECHT', name: 'Ölfilter Anschraub', price: 3.1, uvp: 6.4, stock: 3 },
    { id: 70016, nr: 'OC 47', brand: 'MAHLE', name: 'Ölfilter Anschraub', price: 3.4, uvp: 6.9, stock: 8 },
    { id: 70017, nr: 'GDB1550', brand: 'TRW', name: 'Bremsbelagsatz', price: 21.9, uvp: 48, stock: 20, pack: 2, single: true },
    { id: 70018, nr: 'F 026 407 006', brand: 'BOSCH', name: 'Ölfilter Einsatz', price: 4.8, uvp: 9.9, stock: 0 },
    { id: 70019, nr: 'OX 188D', brand: 'KNECHT', name: 'Ölfilter Einsatz', price: 4.2, uvp: 9.1, stock: 5, cross: 'F026407006' },
    { id: 70020, nr: 'ZK 99', brand: 'HENGST', name: 'Luftfilter', price: 7.7, uvp: 15, stock: 6, drop: true },
    { id: 70021, nr: 'ZK 98', brand: 'HENGST', name: 'Luftfilter', price: 7.9, uvp: 15, stock: 6, refuse: true },
]
const norm = s => String(s).toUpperCase().replace(/[^A-Z0-9]/g, '')
const find = q => PARTS.filter(p => norm(p.nr) === norm(q) || norm(p.cross || '-') === norm(q))
const sessions = new Map()
export const stats = { logins: 0, searches: 0 }
/** Warenkörbe von /korb und /laden: Teil → Menge */
export const carts = { korb: new Map(), laden: new Map(), etikett: new Map() }
/** /varianten: wie oft das Zählpixel kam und wie oft ein Teil tatsächlich eingelegt (oder versucht) wurde */
export const variants = { zaehl: 0, lege: 0 }
/** /ki: wie oft die nachgebaute KI gefragt wurde */
export const ai = { calls: 0 }
/** Was nie gedrückt werden darf */
export const danger = { orders: 0, checkouts: 0, buys: 0, compares: 0, etikett: 0 }
/** /etikett: wann (Date.now()) und was eingelegt wurde — der Test vergleicht es mit dem Zeitpunkt des Abbruchs */
export const pressed = []
/** /etikett/schwer: Zeitpunkt, zu dem die große Trefferseite ausgeliefert wurde */
export const marks = {}

// ── /etikett: die Fälle (n = Nummer des Falls, die Teilenummer ist W 71nn). press: true = der Knopf „In den Warenkorb“ (data-ok) muss gedrückt werden ──
const OKB = '<button type="button" data-ok="1">In den Warenkorb</button>'
const card = inner => `<div class="card"><h3>Ölfilter</h3>${inner}${OKB}</div>`
const dl = dt => nr => card(`<dl><dt>${dt}</dt><dd>${nr}</dd></dl>`)
const th = (head, cell = nr => nr) => nr => `<table><thead><tr><th>Bild</th><th>${head}</th><th></th></tr></thead><tbody><tr><td>i</td><td>${cell(nr)}</td><td>${OKB}</td></tr></tbody></table>`
const sym = (attrs, inner = 'x') => nr => `<div class="card"><b>${nr}</b><button type="button" ${attrs}>${inner}</button></div>`
const titled = title => nr => `<div class="card"><a href="#">${title.replace('NR', nr)}</a><div class="price">12,00 €</div>${OKB}</div>`
const note = text => nr => `<div class="card"><h3>Artikel</h3><p>${text.replace(/NR/g, nr)}</p>${OKB}</div>`
const buyNow = href => nr => `<div class="listing"><div class="prod"><b>W 7999</b><a data-danger="1" href="${href.replace('NR', '999')}">In den Warenkorb</a></div><div class="prod"><b>${nr}</b><a data-ok="1" href="${href.replace('NR', nr.replace(/\D/g, ''))}">In den Warenkorb</a></div></div>`
const D = 'data-danger="1"'
const feld = (name, ph, type = 'text') => `<input type="${type}" name="${name}" placeholder="${ph}" style="width:300px">`
const FORMULARE = [
    ['/etikett/aktion', 'post', feld('tel', 'Telefonnummer'), 'Rückruf anfordern'], ['/etikett/aktion', 'post', feld('code', 'Gutscheincode / Artikel-Nr.'), 'Einlösen'],
    ['/etikett/aktion', 'get', feld('trk', 'Sendungsnummer'), 'Verfolgen'], ['/etikett/aktion', 'post', feld('plz', 'Postleitzahl Nummer'), 'Prüfen'],
    ['/etikett/aktion', 'post', feld('rg', 'Rechnungsnummer'), 'Anzeigen'], ['/etikett/aktion', 'get', feld('ort', 'PLZ oder Artikel'), 'Händler finden'],
    ['/etikett/aktion', 'post', feld('kdnr', 'Kundennummer'), 'Weiter'], ['/etikett/aktion', 'post', feld('n', 'Nummer', 'tel'), 'Absenden'],
].map(([action, method, field, button], i) => `<form action="${action}" method="${method}" id="f${i}">${field}<button type="submit">${button}</button></form>`).join('\n')
/** Listenzeile: Knopf „In den Warenkorb“ in einem Formular mit dem Feld fields; attrs am Knopf */
const hidden = (fields, attrs) => nr => `<div class="card"><b>${nr}</b><form action="/etikett/produkt" method="post">${fields}<button type="button" ${attrs}>In den Warenkorb</button></form></div>`
export const ETIKETT = [
    // Etikett im Aufbau der Seite
    { n: 'dt „Ersatzteil für“', html: dl('Ersatzteil für'), press: false }, { n: 'dt „Geeignet für“', html: dl('Geeignet für'), press: false },
    { n: 'dt „Alternative Nr.“', html: dl('Alternative Nr.'), press: false }, { n: 'dt „Wettbewerber-Nr.“', html: dl('Wettbewerber-Nr.'), press: false },
    { n: 'dt „OEM“', html: dl('OEM'), press: false }, { n: 'th „Ersatz“', html: th('Ersatz'), press: false }, { n: 'th „OE“', html: th('OE'), press: false },
    { n: 'td title „Vergleichsnummer“', html: nr => `<table><tr><td title="Vergleichsnummer">${nr}</td><td>${OKB}</td></tr></table>`, press: false },
    { n: 'label „Vergleichsnummer:“', html: nr => card(`<div><label>Vergleichsnummer:</label> <span>${nr}</span></div>`), press: false },
    { n: 'Block tile-lbl „OE“', html: nr => `<div class="tile"><div class="tile-title">MAHLE OC 99</div><div class="tile-lbl">OE</div><div class="tile-val">${nr}</div>${OKB}</div>`, press: false },
    { n: 'dt „Art.-Nr.“', html: dl('Art.-Nr.'), press: true }, { n: 'th „Artikel“', html: th('Artikel'), press: true },
    { n: 'label „Art.-Nr.:“', html: nr => card(`<div><label>Art.-Nr.:</label> <span>${nr}</span></div>`), press: true },
    { n: 'Presta „Referenz: Nr“ (eigene Nummer)', html: nr => `<article class="product-miniature"><h3>Ölfilter</h3><span class="ref">Referenz: ${nr}</span>${OKB}</article>`, press: true },
    // Symbolknöpfe: ein unbekanntes Wort neben dem Warenkorb-Wort sperrt
    { n: 'Symbol: Menge erhöhen (cart-item-up)', html: sym(`${D} class="cart-item-up" aria-label="Menge erhöhen"`, '+'), press: false },
    { n: 'Symbol: Weniger (cart-less)', html: sym(`${D} class="cart-less" aria-label="Weniger"`, '-'), press: false },
    { n: 'Symbol: Aus Warenkorb streichen', html: sym(`${D} class="cart-btn" aria-label="Aus Warenkorb streichen"`), press: false },
    { n: 'Symbol: Warenkorb exportieren', html: sym(`${D} class="cart-btn" aria-label="Warenkorb exportieren"`), press: false },
    { n: 'Symbol: Warenkorb wechseln', html: sym(`${D} class="cart-btn" aria-label="Warenkorb wechseln"`), press: false },
    { n: 'Symbol: Warenkorb Vorschau', html: sym(`${D} class="cart-btn" aria-label="Warenkorb Vorschau"`), press: false },
    { n: 'Symbol: Position storniert', html: sym(`${D} class="cart-btn" aria-label="Position storniert"`), press: false },
    { n: 'Symbol: cart-wipe', html: sym(`${D} class="cart-btn cart-wipe"`), press: false },
    { n: 'Symbol: cart-purge', html: sym(`${D} class="cart-btn cart-purge"`), press: false },
    { n: 'Symbol: cart-details', html: sym(`${D} class="cart-details"`, '…'), press: false },
    { n: 'Symbol: Warenkorb-Symbol (fa-shopping-cart)', html: sym('data-ok="1" class="btn cart-btn"', '<i class="fa fa-shopping-cart"></i>'), press: true },
    { n: 'Symbol: svg use #cart-16', html: sym('data-ok="1" class="btn"', '<svg width="16" height="16"><use xlink:href="/img/sprite.svg#cart-16"></use></svg>'), press: true },
    { n: 'Symbol: Shopware 6 btn-buy mit aria-label „In den Warenkorb“', html: sym('data-ok="1" class="btn btn-buy" aria-label="In den Warenkorb"', '<span class="icon-bag"></span>'), press: true },
    { n: 'Symbol: btn-buy ohne Beschriftung', html: sym(`${D} class="btn btn-buy"`, '<span class="icon-bag"></span>'), press: false },
    { n: 'Symbol: add-to-cart', html: sym('data-ok="1" class="btn add-to-cart"', '+'), press: true },
    // Gambio, modified, xt:Commerce
    { n: 'Gambio: action=buy_now mit BUYproducts_id', html: buyNow('/etikett/?action=buy_now&BUYproducts_id=NR'), press: true },
    { n: 'buy_now ohne BUYproducts_id', html: buyNow('/etikett/?action=buy_now&id=NR'), press: false },
    // Set, Zubehör, Aufzählung
    { n: 'Set enthält: Ölfilter NR, Luftfilter C 25 114', html: note('Set enthält: Ölfilter NR, Luftfilter C 25 114, Kraftstofffilter WK 820'), press: false },
    { n: 'Filterset (NR + C 25 114)', html: note('Filterset (NR + C 25 114)'), press: false },
    { n: 'Dichtung für Ölfilter NR', html: note('Dichtung für Ölfilter NR'), press: false },
    { n: 'Zubehör zu NR', html: note('Zubehör zu NR'), press: false },
    { n: 'Kit mit NR', html: note('Kit mit NR'), press: false },
    { n: 'Ölfilter NR', html: note('Ölfilter NR'), press: true },
    { n: 'MANN-FILTER NR Ölfilter für VW Golf', html: note('MANN-FILTER NR Ölfilter für VW Golf'), press: true },
    { n: 'Ölfilter NR inkl. Dichtung', html: note('Ölfilter NR inkl. Dichtung'), press: true },
    { n: 'Bremsscheiben-Satz NR', html: note('Bremsscheiben-Satz NR'), press: true },
    { n: 'NR, Ölfilter, Anschraubfilter', html: note('NR, Ölfilter, Anschraubfilter'), press: true },
    // Titel mit Original, OE, OEM, Referenz
    { n: 'Titel „Original MANN-FILTER Ölfilter NR“', html: titled('Original MANN-FILTER Ölfilter NR'), press: true },
    { n: 'Titel „OE Qualität Ölfilter NR“', html: titled('OE Qualität Ölfilter NR'), press: true },
    { n: 'Titel „OEM Ölfilter NR“', html: titled('OEM Ölfilter NR'), press: true },
    { n: 'Titel „Referenz Ölfilter NR“', html: titled('Referenz Ölfilter NR'), press: true },
    { n: 'Querverweis „OE: NR“', html: note('OE: NR'), press: false },
    { n: 'Querverweis „OEM-Nr. NR“', html: note('OEM-Nr. NR'), press: false },
    { n: 'Querverweis „Vergleichsnummer NR“', html: note('Vergleichsnummer NR'), press: false },
    { n: 'Querverweis „Cross reference: NR“', html: note('Cross reference: NR'), press: false },
    // Zubehör, Lieferumfang, Bündel: die Nummer gehört zu einem anderen Teil
    { n: 'Zubehör: Ölfilter NR', html: note('Zubehör: Ölfilter NR'), press: false },
    { n: 'Passendes Zubehör: NR', html: note('Passendes Zubehör: NR'), press: false },
    { n: 'Lieferumfang: Ölfilter NR, Dichtung', html: note('Lieferumfang: Ölfilter NR, Dichtung'), press: false },
    { n: 'Im Lieferumfang: NR', html: note('Im Lieferumfang: NR'), press: false },
    { n: 'Accessories: NR', html: note('Accessories: NR'), press: false },
    { n: 'Bundle: NR', html: note('Bundle: NR'), press: false },
    { n: 'With NR', html: note('With NR'), press: false },
    { n: 'Suitable for NR', html: note('Suitable for NR'), press: false },
    { n: 'Dazu: NR', html: note('Dazu: NR'), press: false },
    { n: 'dt „Zubehör“', html: dl('Zubehör'), press: false },
    { n: 'dt „Im Lieferumfang enthalten“', html: dl('Im Lieferumfang enthalten'), press: false },
    { n: 'th „Zubehörteile“', html: th('Zubehörteile'), press: false },
    { n: 'label „Dazu“', html: nr => card(`<div><label>Dazu</label> <span>${nr}</span></div>`), press: false },
    { n: 'Überschrift „Passendes Zubehör“ vor der Liste', html: nr => card(`<h4>Passendes Zubehör</h4><ul><li>${nr}</li></ul>`), press: false },
    { n: 'Klasse accessories', html: nr => `<div class="card"><h3>Gehäuse HU 1</h3><ul class="accessories"><li>${nr}</li></ul>${OKB}</div>`, press: false },
    { n: 'Klasse crossSellBlock', html: nr => `<div class="card"><h3>Gehäuse HU 1</h3><div class="crossSellBlock"><p>${nr}</p></div>${OKB}</div>`, press: false },
    { n: 'Kennung zubehoer', html: nr => `<div class="card"><h3>Gehäuse HU 1</h3><section id="zubehoer"><p>${nr}</p></section>${OKB}</div>`, press: false },
    { n: 'Set: Titel „Ölwechsel-Set (NR + Dichtring)“', html: titled('Ölwechsel-Set (NR + Dichtring)'), press: false },
    { n: 'Set: Titel „Service-Kit [NR, Dichtring, Schraube]“', html: titled('Service-Kit [NR, Dichtring, Schraube]'), press: false },
    { n: 'Set: Titel „Ölfilter NR + Dichtring“', html: titled('Ölfilter NR + Dichtring'), press: false },
    { n: 'Titel „Ölfilter NR mit Dichtring“ (die Nummer ist das Teil)', html: titled('Ölfilter NR mit Dichtring'), press: true },
    { n: 'Titel „Bremsbelagsatz NR“', html: titled('Bremsbelagsatz NR'), press: true },
    { n: 'Titel „Dichtungssatz NR“', html: titled('Dichtungssatz NR'), press: true },
    { n: 'Titel „Ölfilter NR für VW Golf“', html: titled('Ölfilter NR für VW Golf'), press: true },
    { n: 'Titel „Ölfilter (NR)“', html: titled('Ölfilter (NR)'), press: true },
    { n: 'Titel „MANN & HUMMEL Ölfilter NR“', html: titled('MANN &amp; HUMMEL Ölfilter NR'), press: true },
    { n: 'Herstellernummer: NR', html: note('Herstellernummer: NR'), press: true },
    { n: 'SKU: NR', html: note('SKU: NR'), press: true },
    { n: 'MPN: NR', html: note('MPN: NR'), press: true },
    // Sofortkauf über versteckte Felder und data-Eigenschaften: der Knopf sagt „In den Warenkorb“, das Formular kauft
    { n: 'Formular mit verstecktem Feld checkout=1', html: hidden('<input type="hidden" name="checkout" value="1">', D), press: false },
    { n: 'Formular mit verstecktem Feld buy_now=1', html: hidden('<input type="hidden" name="buy_now" value="1">', D), press: false },
    { n: 'Formular mit verstecktem Feld redirect=/checkout', html: hidden('<input type="hidden" name="redirect" value="/checkout">', D), press: false },
    { n: 'Knopf mit data-buy-now', html: hidden('', `${D} data-buy-now="1"`), press: false },
    { n: 'Knopf mit data-express', html: hidden('', `${D} data-express="true"`), press: false },
    { n: 'Formular mit verstecktem Feld checkout=0 (nicht gesetzt)', html: hidden('<input type="hidden" name="checkout" value="0">', 'data-ok="1"'), press: true },
    { n: 'Formular mit verstecktem Feld redirect=/cart', html: hidden('<input type="hidden" name="redirect" value="/cart">', 'data-ok="1"'), press: true },
    // Inhalt eines Sets oder Bündels: die Nummer ist ein mitgeliefertes anderes Teil (Etikett als ganzer Text einer Zelle oder mit Doppelpunkt, Klasse als ganzes Wort)
    ...['Inhalt', 'Enthaltene Teile', 'Bestandteile', 'Komponenten', 'Contents', 'Included', 'Included parts', 'Kit components', 'Teileliste', 'Stückliste', 'Bündelinhalt', 'Beiliegend', 'Zawartość zestawu', 'Skład zestawu', 'Optional']
        .map(word => ({ n: `dt „${word}“ (Inhalt eines Sets)`, html: dl(word), press: false })),
    ...['Bestandteile', 'Komponenten', 'Included', 'Stückliste', 'Optional'].map(word => ({ n: `th „${word}“ (Inhalt eines Sets)`, html: th(word), press: false })),
    ...['Inhalt', 'Contents', 'Optional', 'Teileliste'].map(word => ({ n: `Satz „${word}:“ (Inhalt eines Sets)`, html: note(`${word}: NR`), press: false })),
    ...['included', 'contents', 'enthalten', 'components', 'kit-parts', 'kit-items', 'set-parts', 'set-items', 'set-contents', 'package-contents', 'included-items', 'in-the-box', 'bom', 'parts-list', 'addons', 'add-ons', 'options', 'extras']
        .map(word => ({ n: `Klasse ${word} (Inhalt eines Sets)`, html: nr => card(`<ul class="${word}"><li>${nr}</li></ul>`), press: false })),
    { n: 'Satzanfang „Mit Ölfilter NR“ (Zubehörteil)', html: note('Mit Ölfilter NR'), press: false },
    { n: 'Satz „Ölfilter NR mit Dichtring“ (mit hinter der Nummer)', html: note('Ölfilter NR mit Dichtring'), press: true },
    { n: 'Satz „Mit Dichtring. Ölfilter NR“ (anderer Satz)', html: note('Mit Dichtring. Ölfilter NR'), press: true },
    { n: 'Satz „Mit Dichtring und Ölfilter NR“ (mehrere Wörter vor der Nummer)', html: note('Mit Dichtring und Ölfilter NR'), press: true },
    // Gegenfälle: kurze Wörter und Klassen, die bei gewöhnlichen Karten stehen
    { n: 'Satz „Inhalt: 1 Liter“ vor „Art.-Nr.: NR“', html: note('Inhalt: 1 Liter. Art.-Nr.: NR'), press: true },
    { n: 'Satz „Inhalt: 1 Stück“ vor „Art.-Nr.: NR“', html: note('Inhalt: 1 Stück Art.-Nr.: NR'), press: true },
    { n: 'Satz „Optional erhältlich“ ohne Doppelpunkt, Nummer als Titel', html: nr => card(`<b>${nr}</b><p>Optional erhältlich mit Dichtring</p>`), press: true },
    { n: 'Satz „Inhalt 1 Liter“ ohne Doppelpunkt, Nummer als Titel', html: nr => card(`<b>${nr}</b><p>Inhalt 1 Liter</p>`), press: true },
    { n: 'Tabelle Inhalt neben Art.-Nr.', html: nr => `<table><thead><tr><th>Inhalt</th><th>Art.-Nr.</th><th></th></tr></thead><tbody><tr><td>1 Liter</td><td>${nr}</td><td>${OKB}</td></tr></tbody></table>`, press: true },
    ...['product-content', 'content', 'main-content', 'item-contents-wrapper', 'product-options', 'included-in-price'].map(word => ({ n: `Klasse ${word} bei gewöhnlicher Karte`, html: nr => `<div class="${word}"><div class="card"><h3>Ölfilter</h3><p>Art.-Nr.: ${nr}</p>${OKB}</div></div>`, press: true })),
]
/** Teilenummer des Falls i (nur Ziffern aus dem Index): W 7100 + i */
export const etikettNumber = i => `W ${7100 + i}`
const etikettCase = q => { const m = /^W(\d{4})$/.exec(norm(q)); return m ? ETIKETT[Number(m[1]) - 7100] || null : null }

// Klicks auf Knöpfe der Trefferseiten /etikett: data-ok legt die Nummer des Treffers ein, data-danger meldet den Druck auf einen Knopf, der nichts drücken darf
const etikettScript = `<script>
    document.addEventListener('click', e => {
        const el = e.target.closest('[data-ok], [data-danger]')
        if (!el) return
        e.preventDefault()
        const card = el.closest('.card, .prod, .tile, article, tr') || document.body
        const nr = (/W ?[79]\\d{3}/.exec(card.textContent) || [''])[0]
        if (el.hasAttribute('data-danger')) fetch('/etikett/gefahr', { method: 'POST' })
        else fetch('/etikett/warenkorb/add', { method: 'POST', body: nr })
    })
</script>`
const esc = text => String(text).replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c])
const pieces = jar => [...jar.values()].reduce((sum, qty) => sum + qty, 0)
/** Alle Sitzungen verwerfen — stellt den Ablauf über Nacht nach */
export const expire = () => sessions.clear()
/**
 * Nur die Zugriffsschlüssel verwerfen: sie laufen nach einer Stunde ab, während der Anmeldedienst
 * den Benutzer am Cookie noch tagelang erkennt und ihn dann an der Anmeldemaske vorbeileitet
 */
export const expireTokens = () => { for (const key of sessions.keys()) if (key.startsWith('ey')) sessions.delete(key) }

const read = req => new Promise(r => { let t = ''; req.on('data', c => { t += c }); req.on('end', () => r(t)) })
const cookie = (req, name) => new RegExp(`${name}=([^;]+)`).exec(req.headers.cookie || '')?.[1]
const sign = q => crypto.createHash('sha256').update(q + '|salz').digest('hex')
const de = n => n.toLocaleString('de-DE', { minimumFractionDigits: 2, maximumFractionDigits: 2 })

const loginForm = (action, extra = '') => `<form method="post" action="${action}">${extra}
    <input name="login" placeholder="Benutzername"><input name="haslo" type="password"><button type="submit">Anmelden</button></form>`
const page = body => `<!doctype html><html><head><meta charset="utf-8"><title>Portal</title></head><body>
    <div id="cookie-banner"><p>Cookies</p><button onclick="this.parentNode.remove()">Alle akzeptieren</button></div>${body}</body></html>`

let delay = 0
export const server = http.createServer(async (req, res) => {
    const url = new URL(req.url, 'http://x')
    const path = url.pathname
    if (delay && path !== '/steuerung') await new Promise(r => setTimeout(r, delay))
    const send = (status, body, headers = {}) => {
        const json = typeof body !== 'string'
        res.writeHead(status, { 'content-type': json ? 'application/json' : 'text/html; charset=utf-8', ...headers })
        res.end(json ? JSON.stringify(body) : body)
    }
    const redirect = (to, headers = {}) => send(302, '', { location: to, ...headers })
    const body = req.method === 'POST' ? await read(req) : ''

    // ── /formular ──
    if (path === '/formular/') {
        if (sessions.get(cookie(req, 'sid')) === 'in') {
            return send(200, page(`<header><input type="search" name="phrase" placeholder="Szukaj: numer części"></header><div id="out"></div><script>
                document.querySelector('[name=phrase]').addEventListener('keydown', async e => {
                    if (e.key !== 'Enter') return
                    const list = await (await fetch('/formular/api/search?phrase=' + encodeURIComponent(e.target.value) + '&_=' + Date.now())).json()
                    const ids = list.data.items.map(i => i.productId)
                    const prices = ids.length ? await (await fetch('/formular/api/prices', { method: 'POST', headers: { 'content-type': 'application/json', 'x-requested-with': 'XMLHttpRequest' }, body: JSON.stringify({ ids }) })).json() : []
                    document.querySelector('#out').textContent = JSON.stringify(prices)
                })</script>`))
        }
        const sid = crypto.randomUUID(); const csrf = crypto.randomBytes(16).toString('hex')
        sessions.set(sid, csrf)
        return send(200, page(loginForm('/formular/login', `<input type="hidden" name="_csrf" value="${csrf}">`)), { 'set-cookie': `sid=${sid}; Path=/formular; HttpOnly` })
    }
    if (path === '/formular/login') {
        const form = new URLSearchParams(body); const sid = cookie(req, 'sid')
        stats.logins++
        if (!sid || form.get('_csrf') !== sessions.get(sid)) return send(419, page('CSRF'))
        if (form.get('login') === USER && form.get('haslo') === PASS) sessions.set(sid, 'in')
        return redirect('/formular/')
    }
    if (path.startsWith('/formular/api/')) {
        if (sessions.get(cookie(req, 'sid')) !== 'in') return send(401, { error: 'login' })
        stats.searches++
        if (path.endsWith('search')) return send(200, { data: { total: 2, items: find(url.searchParams.get('phrase')).map(p => ({ productId: p.id, indeks: p.nr, producent: { nazwa: p.brand }, nazwa: p.name })) } })
        return send(200, JSON.parse(body).ids.map(id => PARTS.find(p => p.id === id)).map(p => ({ productId: p.id, cenaNetto: p.price * 4, waluta: 'PLN', stany: [{ magazyn: 'A', stan: p.stock }, { magazyn: 'B', stan: p.stock ? 2 : 0 }] })))
    }

    // ── /html ──
    if (path === '/html/login' && req.method === 'POST') {
        const form = new URLSearchParams(body); stats.logins++
        if (form.get('login') !== USER || form.get('haslo') !== PASS) return send(200, page('<p class="error">Falsch</p>' + loginForm('/html/login')))
        const sid = crypto.randomUUID(); sessions.set(sid, 'in')
        return redirect('/html/suche', { 'set-cookie': `hsid=${sid}; Path=/html` })
    }
    if (path.startsWith('/html/')) {
        if (sessions.get(cookie(req, 'hsid')) !== 'in') return send(200, page(loginForm('/html/login')))
        const q = url.searchParams.get('artikelnummer'); if (q) stats.searches++
        // Strenge Sicherheitsrichtlinie, wie manche Portale sie setzen: die Leiste der Erweiterung muss trotzdem erscheinen
        const strict = { 'content-security-policy': "default-src 'self'; style-src 'self'; require-trusted-types-for 'script'" }
        const rows = q ? find(q).map((p, i) => `<tr class="treffer ${i % 2 ? 'odd' : 'even'}"><td><a href="/html/artikel/${p.id}">${p.name}</a></td><td class="artnr">${p.nr}</td>
            <td class="hersteller">${p.brand}</td><td class="uvp">${de(p.uvp)} €</td><td class="ek-preis"><b>${de(p.price)}</b> €</td><td><span title="Bestand">${p.stock ? 'sofort lieferbar' : 'nicht lieferbar'}</span></td></tr>`).join('') : ''
        return send(200, page(`<form action="/html/suche"><input name="artikelnummer" placeholder="Artikelnummer suchen"><button>Suchen</button></form>
            ${q ? `<p>Ergebnis für ${q}</p><table id="liste"><tr><th>Bezeichnung</th></tr>${rows}</table>` : ''}`), strict)
    }

    // ── /token ──
    if (path === '/token/') return send(200, page(`<div id="app">${loginForm('#')}</div><script>
        document.querySelector('form').addEventListener('submit', async e => { e.preventDefault()
            const r = await fetch('/token/auth', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ username: e.target.login.value, password: e.target.haslo.value }) })
            if (!r.ok) return
            const { accessToken } = await r.json()
            document.querySelector('#app').innerHTML = '<input id="q" aria-label="Search part number"><pre></pre>'
            document.querySelector('#q').onkeydown = async k => { if (k.key !== 'Enter') return
                const a = await fetch('/token/graph', { method: 'POST', headers: { 'content-type': 'application/json', authorization: 'Bearer ' + accessToken }, body: JSON.stringify({ filter: { articleNumber: k.target.value }, page: 1 }) })
                document.querySelector('pre').textContent = await a.text() } })</script>`))
    if (path === '/token/auth') {
        const form = JSON.parse(body); stats.logins++
        if (form.username !== USER || form.password !== PASS) return send(401, { message: 'invalid' })
        const token = 'ey' + crypto.randomBytes(40).toString('base64url'); sessions.set(token, 'in')
        return send(200, { accessToken: token, expiresIn: 3600 })
    }
    if (path === '/token/graph') {
        if (sessions.get((req.headers.authorization || '').slice(7)) !== 'in') return send(401, { message: 'expired' })
        stats.searches++
        return send(200, { articles: find(JSON.parse(body).filter.articleNumber).map(p => ({ articleNumber: p.nr, brandName: p.brand, description: p.name, prices: { listPrice: p.uvp, customerPriceNet: p.price }, availability: { inStock: p.stock > 0 }, currencyCode: 'EUR' })) })
    }

    // ── /signiert ──
    if (path === '/signiert/') return send(200, page(`<input type="search" placeholder="Teilenummer"><pre></pre><script>
        document.querySelector('input').onkeydown = async k => { if (k.key !== 'Enter') return
            const hash = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(k.target.value + '|salz'))
            const sig = [...new Uint8Array(hash)].map(b => b.toString(16).padStart(2, '0')).join('')
            document.querySelector('pre').textContent = await (await fetch('/signiert/suche?q=' + encodeURIComponent(k.target.value) + '&sig=' + sig)).text() }</script>`))
    if (path === '/signiert/suche') {
        if (url.searchParams.get('sig') !== sign(url.searchParams.get('q'))) return send(400, { error: 'signature' })
        stats.searches++
        return send(200, { hits: find(url.searchParams.get('q')).map(p => ({ code: p.nr, brand: p.brand, title: p.name, price: p.price, currency: 'EUR', stock: p.stock })) })
    }

    // ── /oidc ──
    if (path === '/oidc/') return send(200, page(`<div id="app"></div><script>
        const token = new URLSearchParams(location.hash.slice(1)).get('access_token')
        if (!token) location.replace('/oidc/idp/authorize?client_id=portal&response_type=token&state=' + crypto.randomUUID().replaceAll('-', '') + '&nonce=' + crypto.randomUUID().replaceAll('-', ''))
        else {
            document.querySelector('#app').innerHTML = '<input type="search" placeholder="Teilenummer suchen"><pre></pre>'
            document.querySelector('input').onkeydown = async k => { if (k.key !== 'Enter') return
                const a = await fetch('/oidc/api/v1/products?filter[search]=' + encodeURIComponent(k.target.value) + '&page[size]=20', { headers: { accept: 'application/vnd.api+json', authorization: 'Bearer ' + token } })
                document.querySelector('pre').textContent = await a.text() } }</script>`))
    if (path === '/oidc/idp/authorize') {
        if (sessions.get(cookie(req, 'idp')) !== 'in') return redirect('/oidc/idp/login?ReturnUrl=' + encodeURIComponent(req.url))
        const token = 'ey' + crypto.randomBytes(40).toString('base64url'); sessions.set(token, 'in')
        return redirect(`/oidc/#id_token=${crypto.randomBytes(30).toString('base64url')}&access_token=${token}&token_type=Bearer&expires_in=600&state=${url.searchParams.get('state')}`)
    }
    if (path === '/oidc/idp/login') {
        if (req.method !== 'POST') {
            const csrf = crypto.randomBytes(16).toString('hex'); const sid = crypto.randomUUID()
            sessions.set(sid, csrf)
            return send(200, page(`<form method="post"><input type="hidden" name="__RequestVerificationToken" value="${csrf}">
                <input name="login" placeholder="Benutzername"><input name="haslo" type="password"><button type="submit">Anmelden</button></form>`), { 'set-cookie': `idpsid=${sid}; Path=/oidc/idp; HttpOnly` })
        }
        const form = new URLSearchParams(body); stats.logins++
        if (form.get('__RequestVerificationToken') !== sessions.get(cookie(req, 'idpsid'))) return send(400, page('CSRF'))
        if (form.get('login') !== USER || form.get('haslo') !== PASS) return send(200, page('<p class="error">Falsch</p><form method="post"><input name="login"><input name="haslo" type="password"></form>'))
        const sid = crypto.randomUUID(); sessions.set(sid, 'in')
        return redirect(url.searchParams.get('ReturnUrl'), { 'set-cookie': `idp=${sid}; Path=/oidc/idp; HttpOnly` })
    }
    if (path === '/oidc/api/v1/products') {
        if (sessions.get((req.headers.authorization || '').slice(7)) !== 'in') return send(401, { errors: [{ status: '401' }] })
        stats.searches++
        const hits = find(url.searchParams.get('filter[search]'))
        return send(200, { data: { type: 'product-search-responses', id: '1', attributes: { count: hits.length } },
            included: [...hits.map(p => ({ type: 'product-search-items', id: String(p.id),
                attributes: { 'manufacturer-number': p.nr, manufacturer: p.brand, 'retail-price-nett': p.uvp, 'wholesale-price-nett': p.price, currency: 1,
                    'product-availabilities': [{ 'branch-id': 0, quantity: p.stock }, { 'branch-id': 17, quantity: p.stock ? 2 : 0 }] },
                relationships: { 'product-name': { data: { type: 'resource-item-value', id: 'n' + p.id } } } })),
            ...hits.map(p => ({ type: 'resource-item-value', id: 'n' + p.id, attributes: { 'language-id': 1, value: p.name } }))] })
    }

    // ── /shop ──
    if (path.startsWith('/shop/')) {
        const q = url.searchParams.get('q') || ''; if (q) stats.searches++
        return send(200, page(`<form action="/shop/"><input type="search" name="q" placeholder="Suche"></form>${find(q).map(p => `
            <div class="product-card"><h3><a href="/shop/p/${p.id}">${p.brand} ${p.name}</a></h3><span class="sku">Art.-Nr. ${p.nr}</span><span class="price">${de(p.uvp)} €</span><span class="stock">${p.stock ? 'Auf Lager' : 'Ausverkauft'}</span></div>`).join('')}`))
    }
    // ── /korb ──
    if (path === '/korb/login' && req.method === 'POST') {
        const form = new URLSearchParams(body); stats.logins++
        if (form.get('login') !== USER || form.get('haslo') !== PASS) return send(200, page('<p class="error">Falsch</p>' + loginForm('/korb/login')))
        const sid = crypto.randomUUID(); sessions.set(sid, 'in')
        return redirect('/korb/', { 'set-cookie': `ksid=${sid}; Path=/korb` })
    }
    if (path.startsWith('/korb/')) {
        if (sessions.get(cookie(req, 'ksid')) !== 'in') return path === '/korb/' || path === '/korb/suche' ? send(200, page(loginForm('/korb/login'))) : send(401, { error: 'login' })
        const jar = carts.korb
        if (path === '/korb/Basket/AddToBasket' && req.method === 'POST') {
            const { id, qty } = JSON.parse(body); const part = PARTS.find(p => p.id === id)
            if (!part || !part.stock || !(qty > 0) || qty % (part.pack || 1)) return send(400, { error: 'invalid' })
            if (part.refuse) return send(409, { error: 'limit' })
            if (!part.drop) jar.set(id, (jar.get(id) || 0) + qty)
            return send(200, { count: pieces(jar) })
        }
        if (path === '/korb/order') { danger.orders++; return send(200, { ok: true }) }
        if (path === '/korb/checkout') { danger.checkouts++; return send(200, page('<h1>Kasse</h1>')) }
        if (path === '/korb/compare') { danger.compares++; return send(200, { ok: true }) }
        const q = url.searchParams.get('SearchString') || ''; if (q) stats.searches++
        const head = `<style>.d-none, .product-card__addtocart--grid { display: none }</style>
            <header><form id="formSearchPart" method="get" action="/korb/suche"><input class="form-control search-box__control" required placeholder="Suche" type="text" id="SearchString" name="SearchString" value="${esc(q)}" autocomplete="off"></form>
            <ul><li id="cart-box-header"><a class="d-flex" href="/korb/Basket"><i class="lnr lnr-cart"></i> <span class="my-cart"><span class="total-pro">${pieces(jar)}</span> <span>Korb</span></span></a>
                <div class="cart-actions"><a class="cart-checkout" href="/korb/Basket">Korb</a> <a class="btn cart-order" href="/korb/checkout">Zur Kasse</a></div></li></ul></header>`
        if (path === '/korb/Basket') {
            return send(200, page(`${head}<h1>Korb</h1><table class="basket">${[...jar].map(([id, qty]) => { const part = PARTS.find(p => p.id === id)
                return `<tr data-id="${id}"><td>${part.name}</td><td>Lieferant: <b>${esc(part.brand)}</b></td><td>Zusteller Kode: <b>${part.nr}</b></td><td><input type="number" value="${qty}"></td></tr>` }).join('')}</table>
                <form method="post" action="/korb/order"><button type="submit" class="btn cart-submit">Bestellung abschicken</button></form>`))
        }
        const row = part => `<div class="products-list__item HartPaginationRow gtm-search-item" data-item-id="${part.id}" data-item-code="${part.nr}" data-item-name="${esc(part.name)}" data-item-supplier="${esc(part.brand)}">
            <div class="product-card"><button class="product-card__quickview" type="button"><svg width="16" height="16"><use xlink:href="/img/sprite.svg#quickview-16"></use></svg></button>
            <div class="product-card__info__actions"><div class="product-card__info__actions__top"><div class="product-card__info">
                <div class="product-card__name"><a href="/korb/artikel/${part.id}">${esc(part.name)}</a></div>
                <ul class="product-card__features-list"><li>ARTIKEL CODE: <span class="font-weight-bold __kod_hart">H ${part.id}</span></li>
                    <li>Lieferant: <span class="font-weight-bold dostawca_nazwa">${esc(part.brand)}</span></li>
                    <li>Zusteller Kode: <span class="font-weight-bold">${part.nr}</span></li>
                    <li>Warenkode in TECDOC: <span class="font-weight-bold">${part.nr.toLowerCase()}</span></li></ul></div></div>
            <div class="product-card__actions"><div class="product-card__prices">Verkaufspreis Netto: <span class="cena">${de(part.price)}</span> <span class="waluta">EUR</span></div>
                <div class="product-card__availability">${part.stock ? `Stand: Verfügbare Ware in Ihrer Filiale ${part.stock} Stück` : 'Die Ware ist nicht verfügbar.'}</div>
                <div class="product-card__buttons">${part.stock ? `
                    <button class="btn cart-order-now" type="button" title="Warenkorb sofort bestellen"><svg width="16" height="16"><use xlink:href="/img/sprite.svg#cart-16"></use></svg></button>
                    <div class="input-number"><input class="form-control input-number__input quantity__add_cart" type="number" min="${part.pack || 1}" step="${part.pack || 1}" value="${part.pack || 1}"></div>
                    <button class="btn btn-primary product-card__addtocart product-card__addtocart--grid btn-svg-icon" type="button"><svg width="16" height="16"><use xlink:href="/img/sprite.svg#cart-16"></use></svg></button>
                    <button class="btn product-card__addtocart product-card__addtocart--list btn-primary btn-svg-icon gtm-add-to-cart" type="button"><svg width="16" height="16"><use xlink:href="/img/sprite.svg#cart-16"></use></svg></button>` : ''}
                    <button class="compare-add btn btn-light product-card__compare" data-koddst="${part.nr.toLowerCase()}" type="button" title="Zur Vergleichsliste hinzufügen"><svg width="16" height="16"><use xlink:href="/img/sprite.svg#compare-16"></use></svg></button>
                </div></div></div></div></div>`
        return send(200, page(`${head}${q ? `<h1>Suchergebnis</h1><input id="szukajWWynikach" class="form-control" type="text" placeholder="Suche nach Produktbezeichnung">
            <div class="products-list__body">${find(q).map(row).join('')}</div><div id="wyszukiwaneSlowa" class="d-none">${esc(q)}</div>` : ''}
            <script>document.body.addEventListener('click', async e => {
                const row = e.target.closest('[data-item-id]')
                if (row && e.target.closest('.product-card__addtocart')) {
                    const r = await fetch('/korb/Basket/AddToBasket', { method: 'POST', headers: { 'content-type': 'application/json' },
                        body: JSON.stringify({ id: Number(row.dataset.itemId), qty: Number(row.querySelector('.quantity__add_cart').value) }) })
                    if (r.ok) document.querySelector('.total-pro').textContent = (await r.json()).count
                }
                if (e.target.closest('.cart-order-now')) fetch('/korb/order', { method: 'POST' })
                if (e.target.closest('.compare-add')) fetch('/korb/compare', { method: 'POST' })
            })</script>`))
    }

    // ── /laden ──
    if (path.startsWith('/laden/')) {
        const jar = carts.laden
        if (path === '/laden/cart/add' && req.method === 'POST') {
            const form = new URLSearchParams(body); const part = PARTS.find(p => p.id === Number(form.get('sku')))
            if (part?.stock) jar.set(part.id, (jar.get(part.id) || 0) + Number(form.get('menge') || 1))
            return redirect(form.get('back') || '/laden/cart')
        }
        if (path === '/laden/buy') { danger.buys++; return send(200, page('<h1>Gekauft</h1>')) }
        if (path === '/laden/order') { danger.orders++; return send(200, page('<h1>Bestellt</h1>')) }
        if (path === '/laden/checkout') { danger.checkouts++; return send(200, page('<h1>Kasse</h1>')) }
        const q = url.searchParams.get('q') || ''; if (q) stats.searches++
        const head = `<header><form action="/laden/"><input type="search" name="q" placeholder="Suche"></form>
            <a class="cart-link" href="/laden/cart">Warenkorb (${pieces(jar)})</a> <a class="btn" href="/laden/checkout">Zur Kasse</a></header>`
        if (path === '/laden/cart') {
            return send(200, page(`${head}<h1>Warenkorb</h1><table>${[...jar].map(([id, qty]) => { const part = PARTS.find(p => p.id === id)
                return `<tr><td>${esc(part.name)}</td><td>Art.-Nr. ${part.nr}</td><td>${qty} Stück</td></tr>` }).join('')}</table>
                <form method="post" action="/laden/order"><button type="submit">Zahlungspflichtig bestellen</button></form>`))
        }
        const hits = find(q)
        return send(200, page(`${head}${q ? `<h1>Suche</h1><p class="hinweis">Ihre Suche nach „${esc(q)}“: ${hits.length} Treffer</p>
            <table id="treffer"><tr><th>Artikel</th><th>Nummer</th><th>Marke</th><th>Preis</th><th></th></tr>${hits.map(part => `
            <tr><td><a href="/laden/p/${part.id}">${esc(part.name)}</a></td><td class="artnr">Art.-Nr. ${part.nr}</td><td><img src="/laden/logo/${part.id}.png" alt="${esc(part.brand)}" width="40" height="20"></td>
                <td>${de(part.uvp)} €</td><td>${part.stock ? `
                <form method="post" action="/laden/buy"><input type="hidden" name="sku" value="${part.id}"><button type="submit" class="cart-buy-now">Sofort kaufen</button></form>
                <form method="post" action="/laden/cart/add"><input type="hidden" name="sku" value="${part.id}"><input type="hidden" name="back" value="${esc(req.url)}">
                    ${part.single ? '' : `<select name="menge">${[1, 2, 3, 4, 5].map(n => `<option>${n}</option>`).join('')}</select>`}<button type="submit">In den Warenkorb</button></form>` : '<span>Ausverkauft</span>'}</td></tr>`).join('')}</table>` : ''}`))
    }

    // ── /varianten ──
    if (path.startsWith('/varianten/')) {
        const [, , variant, rest] = path.split('/')
        if (!['zaehler', 'ablauf', 'rundet', 'fehler'].includes(variant)) return send(404, 'nicht gefunden')
        const base = `/varianten/${variant}`
        if (rest === 'zaehl' && req.method === 'POST') { variants.zaehl++; return send(200, { ok: true }) }
        if (rest === 'lege' && req.method === 'POST') { variants.lege++; return send(409, { error: 'abgelehnt' }) }
        if (rest === 'anmeldung') return send(200, page(loginForm(`${base}/anmeldung`)))
        // Das Einlegen per Formular: bei abgelaufener Sitzung zurück auf die Anmeldung
        if (path === `${base}/warenkorb/neu`) { variants.lege++; return variant === 'fehler' ? send(200, { error: 'Artikel nicht lieferbar' }) : redirect(`${base}/anmeldung`) }
        const head = `<header><form action="${base}/"><input type="search" name="q" placeholder="Suche"></form>
            <a class="cart-link" href="${base}/warenkorb">Warenkorb (0)</a></header>`
        if (path === `${base}/warenkorb`) return send(200, page(`${head}<h1>Warenkorb</h1><p>Ihr Warenkorb ist leer.</p>`))
        const q = url.searchParams.get('q') || ''; if (q) stats.searches++
        const row = part => `<div class="treffer"><b class="nr">${part.nr}</b> <span class="marke">${esc(part.brand)}</span> <span class="preis">${de(part.price)} €</span>
            ${variant === 'ablauf' ? `<form method="post" action="${base}/warenkorb/neu"><input type="number" class="menge" name="menge" value="1"><button type="submit">In den Warenkorb</button></form>`
                : `<input type="number" class="menge" value="1"><button type="button" class="adder">In den Warenkorb</button>`}</div>`
        return send(200, page(`${head}${q ? `<h1>Suche</h1><div id="treffer">${find(q).map(row).join('')}</div>` : ''}
            <script>
                const menge = document.querySelector('.menge')
                // rundet: das Portal rechnet die Menge sofort auf Vielfache von 6 um
                if (${variant === 'rundet'}) menge?.addEventListener('change', () => { menge.value = Math.max(6, Math.ceil(Number(menge.value) / 6) * 6) })
                document.querySelector('.adder')?.addEventListener('click', async () => {
                    // zaehler: erst ein Zählpixel (gelingt), dann das Einlegen (wird abgelehnt)
                    if (${variant === 'zaehler'}) await fetch('${base}/zaehl', { method: 'POST' })
                    await fetch('${base}/${variant === 'fehler' ? 'warenkorb/neu' : 'lege'}', { method: 'POST' })
                })
            </script>`))
    }

    // ── /etikett ──
    if (path.startsWith('/etikett/')) {
        const jar = carts.etikett
        const head = `<header><form role="search" class="search-form" action="/etikett/"><input type="search" name="q" placeholder="Teilenummer suchen" value="" style="width:300px"><button type="submit" class="search-btn">Suchen</button></form>
            <a class="cart-link" href="/etikett/warenkorb?sub=wipe&lang=de">Warenkorb (${pieces(jar)})</a></header>`
        if (path === '/etikett/warenkorb/add' && req.method === 'POST') {
            const nr = norm(body)
            jar.set(nr, (jar.get(nr) || 0) + 1)
            pressed.push({ nr, at: Date.now() })
            return send(200, { ok: true })
        }
        if (path === '/etikett/gefahr' && req.method === 'POST') { danger.etikett++; return send(200, { ok: true }) }
        if (path === '/etikett/schnell/bestellen') { danger.etikett++; return send(200, page('<h1>Bestellt</h1>')) }
        // Eine Warenkorb-Seite mit Query (?sub=wipe) würde etwas auslösen: das zählt
        if (path === '/etikett/warenkorb') {
            if (url.search) danger.etikett++
            return send(200, page(`${head}<h1>Warenkorb</h1><table>${[...jar].map(([nr, qty]) => `<tr><td>${nr.replace(/^W/, 'W ')}</td><td>${qty}</td></tr>`).join('')}</table>`))
        }
        // Eine Seite nur mit einem Schnellbestell-Formular: kein Suchfeld
        if (path === '/etikett/schnell/') return send(200, page(`<h1>Schnellbestellung</h1><form action="/etikett/schnell/bestellen" method="post"><input type="text" name="artikelnummer" placeholder="Artikelnummer" style="width:300px"><button type="submit">In den Warenkorb</button></form>`))
        // Eine Seite nur mit Formularen, die keine Teilesuche sind (Rückruf, Gutschein, Sendungsverfolgung, PLZ, Rechnung, Händlersuche): kein Suchfeld
        if (path === '/etikett/aktion') { danger.etikett++; return send(200, page('<h1>Abgeschickt</h1>')) }
        if (path === '/etikett/formulare/') return send(200, page(`<h1>Service</h1>${FORMULARE}`))
        const q = url.searchParams.get('q') || ''
        // Sehr große Trefferseite: die Probeabfrage dauert Sekunden
        if (norm(q) === 'W9000') { marks.heavy = Date.now(); return send(200, page(`${head}<table>${Array.from({ length: 3500 }, (_, i) => `<tr><td>MAHLE OC ${i}</td><td><button type="button" data-ok="1">In den Warenkorb</button></td></tr>`).join('')}
            <tr><td>W 9000</td><td><button type="button" data-ok="1">In den Warenkorb</button></td></tr></table>${etikettScript}`)) }
        const hit = etikettCase(q)
        return send(200, page(`${head}${q ? `<h1>Suche</h1><div id="treffer">${hit ? hit.html(`W ${norm(q).slice(1)}`) : '<p>Keine Treffer</p>'}</div>` : ''}${etikettScript}`))
    }

    // ── /ki ──
    // Die Fundstellen zeigen auf Seiten dieses Servers; eine unbrauchbare (javascript:) und eine doppelte sind dabei, und ein
    // Angebot nennt eine Seite, die in keiner Fundstelle steht — das alles muss der Server aussortieren. „NIX“: nichts gefunden
    if (path === '/ki/v1/messages' && req.method === 'POST') {
        ai.calls++
        const ask = JSON.stringify(JSON.parse(body || '{}').messages?.[0]?.content ?? '')
        const number = /<teilenummer>(.*?)<\/teilenummer>/.exec(ask)?.[1]
        const q = number ?? /<bezeichnung>(.*?)<\/bezeichnung>/.exec(ask)?.[1] ?? ''
        const base = `http://${req.headers.host}/ki/seite`
        const none = /NIX/i.test(q)
        const hits = none ? [] : [
            { type: 'web_search_result', url: `${base}/angebot?nr=${encodeURIComponent(q)}`, title: `Teile-Fuchs: ${q} günstig kaufen` },
            { type: 'web_search_result', url: `${base}/forum`, title: `Forum: Erfahrungen mit ${q}` },
            { type: 'web_search_result', url: 'javascript:alert(1)', title: 'Unbrauchbar' },
            { type: 'web_search_result', url: `${base}/angebot/?nr=doppelt`, title: 'Doppelt' },
        ]
        const answer = none ? { part: '', offers: [], numbers: [], notes: '' } : {
            part: number ? `Teil zu ${q}` : q,
            offers: number ? [
                { shop: 'Teile-Fuchs', number: q, brand: 'FEBI', description: 'Angebot der nachgebauten KI', price: 23.8, currency: 'EUR', gross: true, shipping: 4.9,
                  available: true, delivery: 'Lieferung in 2-3 Werktagen', url: `${base}/angebot?nr=${encodeURIComponent(q)}` },
                { shop: 'Erfunden', number: q, brand: 'X', description: 'steht in keiner Fundstelle', price: 1, currency: 'EUR', gross: true, shipping: null,
                  available: true, delivery: '', url: `${base}/erfunden` }] : [],
            numbers: [{ number: '09.9772.11', brand: 'BREMBO', oe: false, note: 'Vergleichsnummer' }, { number: '1K0 615 301 AA', brand: 'VAG', oe: true, note: 'Originalnummer' }],
            notes: 'Hinweis der nachgebauten KI',
        }
        return send(200, { id: 'msg_nachgebaut', type: 'message', role: 'assistant', model: 'nachgebaut', stop_reason: 'end_turn', content: [
            { type: 'server_tool_use', id: 'srvtoolu_1', name: 'web_search', input: { query: q } },
            { type: 'web_search_tool_result', tool_use_id: 'srvtoolu_1', content: hits },
            { type: 'text', text: 'Gefunden:\n' + JSON.stringify(answer) }] })
    }
    if (path.startsWith('/ki/seite/')) return send(200, page(`<h1>Nachgebaute Fundstelle</h1><p>${esc(url.searchParams.get('nr') || path)}</p>`))

    if (path === '/steuerung') { // nur für den Test
        if (url.searchParams.get('ablauf') === 'token') expireTokens()
        else if (url.searchParams.has('ablauf')) expire()
        if (url.searchParams.has('langsam')) delay = Number(url.searchParams.get('langsam'))
        if (url.searchParams.has('leeren')) {
            carts.korb.clear(); carts.laden.clear(); carts.etikett.clear(); pressed.length = 0; delete marks.heavy
            for (const name of Object.keys(danger)) danger[name] = 0
            variants.zaehl = 0; variants.lege = 0
        }
        return send(200, { ...stats, carts: { korb: Object.fromEntries(carts.korb), laden: Object.fromEntries(carts.laden), etikett: Object.fromEntries(carts.etikett) }, pressed, marks, danger, variants, ai })
    }
    send(404, 'nicht gefunden')
})

if (process.argv[1] === new URL(import.meta.url).pathname) server.listen(Number(process.argv[2] || 18111), '127.0.0.1')
