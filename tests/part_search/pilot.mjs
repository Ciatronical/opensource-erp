// tests/part_search/pilot.mjs
//
// Schneller Test von pilot.js (backend/browser-extension), Aktion „cart“: Der Pilot läuft in
// echtem Chrome, ohne Fenster, gegen kleine HTML-Schnipsel. Jeder Fall nennt, was der Pilot
// tun muss — genau einmal drücken (und welchen Knopf) oder gar nichts drücken (und was er meldet).
// Im Zweifel drückt er nichts; die Fälle prüfen beide Seiten jeder Regel:
//   1  Welcher Knopf legt in den Warenkorb (Wortlaut, Ziel, Seitenkopf, Mengenknöpfe, Symbolknopf)
//   2  Zu welchem Knopf gehört die Nummer (nächste Fundstelle, fremder Treffer, Empfehlungen)
//   3  Marke auf Wortgrenzen
//   4  Menge: Mengenfeld erkennen, zurücklesen, Rundung durch das Portal
//   5  Restpunkte der Gegenprüfung: Querverweise (OE-Nummern), Symbolknöpfe, Seitenzonen nur als Klassen-Wort,
//      Abbrechen/Schliessen/Merkliste, enger Mengen-Rückfall
//   6  cart_has: nur der Hauptbereich der Warenkorbseite zählt; Fingerabdruck (mark)
//   7  cart.js in einer vm mit Attrappen-Treiber: Wörter statt Teilstücke im Schreibpfad (oserpCartAdds),
//      Warenkorb als Zeuge (Szenarien S1, S2, S10, S12, S13)
//   8  Dritte Runde: Standardknöpfe der Shopsysteme werden gedrückt (E-4), Sperrwörter für Beschriftung, Symbolknöpfe und
//      Ziele (E-5), Querverweise nur mit Etikett unmittelbar davor (E-3, E-3b: auch Etikett im Aufbau der Seite), Menge nur als ganze Zahl ab 1 (E-10),
//      Suche abschicken drückt nur die Suche (E-1), cart_has milder und ohne Widget-Filter (E-6), Fingerabdruck mit
//      Mengenfeldern (E-8), cart_link nur zur sicheren Warenkorb-Seite (E-7), Schreibpfade (E-2), Ausnahme beim Druck,
//      Abbruch vor dem Schlussergebnis, doppelte Lesung des Warenkorbs, Schreibanfragen und Sitzung (E-9)
//   9  Fünfte Runde: Symbolknöpfe brauchen einen positiven Beleg (P2), btn-buy und der Gambio-Listenknopf action=buy_now (P3), die Aktion type
//      füllt und schickt nur eine Suche ab (P4), cart_link trägt nur harmlose Query-Schlüssel (P5), Sets und Zubehör (P6), Etikett: weitere Wörter,
//      label, title (P7), bloße Wörter Original/OE/OEM/Referenz (P8), Knöpfe einer Fahrzeugsuche (P9), Schreibpfade mit Warenkorb-Wort (P10),
//      Abbruch während jedes Wartens vor dem Druck (P1, Abschnitt 7)
//  10  Sechste Runde: Zubehör, Lieferumfang, Bündel und Set-Titel mit Aufzählung sind Querverweise (Etikett, dt/th/label, Klasse oder Kennung des Blocks),
//      Formulare mit einem Textfeld sind nur bei GET (oder ohne Methode) eine Suche und Rückruf, Gutschein, Sendungsverfolgung, Rechnung, PLZ, Kundennummer,
//      Händlersuche nie, Sofortkauf über versteckte Felder und data-Eigenschaften, Pfad-Parameter in cart_link, Gegenwörter in oserpCartAdds
// Dazu ein der Hart-Trefferzeile nachgebauter Schnipsel (erfundene Nummern und Preise). Kein Netz:
// der Server hört nur auf 127.0.0.1, alle Anfragen nach außen werden abgebrochen.
//
// Aufruf: node tests/part_search/pilot.mjs
// Port:   Umgebungsvariable PART_SEARCH_TEST_PORT (Vorgabe 18111) + 5

import fs from 'node:fs'
import http from 'node:http'
import path from 'node:path'
import vm from 'node:vm'
import { createRequire } from 'node:module'

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '../..')
const puppeteer = createRequire(root + '/backend/portal-runner/')('puppeteer-core')
// OSERP_EXT_DIR: Verzeichnis mit pilot.js und cart.js (die Mutationsprobe lässt den Test gegen veränderte Kopien laufen)
const extDir = process.env.OSERP_EXT_DIR || root + '/backend/browser-extension'
const pilot = fs.readFileSync(extDir + '/pilot.js', 'utf8')
const cart = fs.readFileSync(extDir + '/cart.js', 'utf8')
const binary = ['/usr/bin/google-chrome', '/usr/bin/google-chrome-stable', '/usr/bin/chromium', '/usr/bin/chromium-browser'].find(file => fs.existsSync(file))
if (!binary) { console.log('Chrome nicht installiert'); process.exit(1) }
const PORT = Number(process.env.PART_SEARCH_TEST_PORT || 18111) + 5
const BASE = `http://127.0.0.1:${PORT}`
// PILOT_ONLY=8: nur die Fälle der dritten Runde (Abschnitt 8 und 7); PILOT_ONLY=3b: nur die Fälle E-3b (Etikett im Aufbau der Seite); PILOT_ONLY=vm: nur cart.js in der vm (Abschnitt 7) — zum schnellen Wiederholen
const only8 = ['8', 'vm', '3b'].includes(process.env.PILOT_ONLY)

/** Merkt, welche Knöpfe gedrückt wurden (und verhindert, dass sie etwas tun) */
const C = `onclick="(window.__c=window.__c||[]).push((this.closest('[data-row]')||this).dataset.row||this.textContent.trim()||this.value||this.className);return false"`
const BTN = `<button ${C}>In den Warenkorb</button>`
const PIC = `<img alt="" style="display:block;width:80px;height:80px;background:#ccc">`

const W = { number: 'W712', qty: 1 }
/** Fälle: n Name, html, a Auftrag, press = Kennung des gedrückten Knopfes (data-row der Karte, sonst Text; sonst wird nichts gedrückt), status = Meldung, label = Teil der Knopfbeschreibung, qty, value (Wert im Mengenfeld danach) */
const cases = [
    // ── 1  Welcher Knopf ──
    { n: '1 drückt: „In den Warenkorb“', html: `<div class=card><b>W 712</b> ${BTN}</div><div class=card><b>W 811</b> ${BTN}</div>`, a: W, press: 'In den Warenkorb' },
    { n: '1 drückt: „Do koszyka“', html: `<div class=card><b>W 712</b><button ${C}>Do koszyka</button></div>`, a: W, press: 'Do koszyka' },
    { n: '1 drückt: „Dodaj do koszyka“', html: `<div class=card><b>W 712</b><button ${C}>Dodaj do koszyka</button></div>`, a: W, press: 'Dodaj do koszyka' },
    { n: '1 drückt: „Zum Warenkorb hinzufügen“', html: `<div class=card><b>W 712</b><button ${C}>Zum Warenkorb hinzufügen</button></div>`, a: W, press: 'Zum Warenkorb hinzufügen' },
    { n: '1 drückt: Formular /cart/add', html: `<form action="/cart/add" method=post><div class=card><b>W 712</b><input type=submit value="In den Warenkorb" ${C}></div></form>`, a: W, press: 'In den Warenkorb' },
    { n: '1 drückt: Formular /Basket/AddToBasket, Symbolknopf', html: `<form action="/Basket/AddToBasket" method=post><div class=card><b>W 712</b><button class="addtocart btn" ${C}><i class="fa fa-cart-plus"></i></button></div></form>`, a: W, press: 'addtocart btn' },
    { n: '1 drückt: Formular /Bufor/DodajDoBufora', html: `<form action="/Bufor/DodajDoBufora" method=post><div class=card><b>W 712</b><button ${C}>Dodaj do koszyka</button></div></form>`, a: W, press: 'Dodaj do koszyka' },
    { n: '1 drückt: Symbolknopf wie bei Hart (nur Klasse)', html: `<div class=card><b>W 712</b><button class="btn btn-primary product-card__addtocart btn-svg-icon gtm-add-to-cart" ${C}><svg width=16 height=16></svg></button></div>`, a: W, press: 'btn btn-primary product-card__addtocart btn-svg-icon gtm-add-to-cart' },
    { n: '1 drückt: Verweis mit Ziel /cart/add?id=5', html: `<div class=card><b>W 712</b><a href="/cart/add?id=5" ${C}>In den Warenkorb legen</a></div>`, a: W, press: 'In den Warenkorb legen' },
    { n: '1 drückt: Verweis mit # und Wortlaut', html: `<div class=card><b>W 712</b><a href="#" ${C}>In den Warenkorb</a></div>`, a: W, press: 'In den Warenkorb' },
    { n: '1 drückt: Klasse „cart-qty“, aber ausdrücklicher Wortlaut', html: `<div class=card><b>W 712</b><button class="cart-qty" ${C}>In den Warenkorb</button></div>`, a: W, press: 'In den Warenkorb' },
    { n: '1 nicht: „Przejdź do koszyka“ (Verweis in der Kopfzeile)', html: `<header><a href="/koszyk" ${C}>Przejdź do koszyka</a></header><div class=list><div class=card><b>W 712</b> <i>niedostępny</i></div></div>`, a: W },
    { n: '1 nicht: „Przejdź do koszyka“ (Knopf neben dem Teil)', html: `<div class=card><b>W 712</b><button ${C}>Przejdź do koszyka</button></div>`, a: W },
    { n: '1 nicht: „Zum Warenkorb“', html: `<div class=card><b>W 712</b><button ${C}>Zum Warenkorb</button></div>`, a: W },
    { n: '1 nicht: „Warenkorb anzeigen“', html: `<div class=card><b>W 712</b><button ${C}>Warenkorb anzeigen</button></div>`, a: W },
    { n: '1 nicht: „Warenkorb“ allein', html: `<div class=card><b>W 712</b><button ${C}>Warenkorb</button></div>`, a: W },
    { n: '1 nicht: Knopf im Seitenkopf (einziger Knopf der Seite)', html: `<header><button class="header-cart" ${C}><i class="icon-cart"></i> 0</button></header><div class=list><div class=card><b>W 712</b> <i>niedostępny</i></div></div>`, a: W },
    { n: '1 nicht: Knopf im Mini-Warenkorb', html: `<div class="mini-cart"><div class=card><b>W 712</b>${BTN}</div></div>`, a: W },
    { n: '1 nicht: Knopf im Fuß', html: `<footer><div class=card><b>W 712</b>${BTN}</div></footer>`, a: W },
    { n: '1 nicht: Knopf in der Seitenleiste', html: `<aside><div class=card><b>W 712</b>${BTN}</div></aside>`, a: W },
    { n: '1 nicht: Knopf in einer Navigation (die Nummer dort zählt auch nicht)', html: `<nav><div class=card><b>W 712</b>${BTN}</div></nav>`, a: W, status: 'not_found' },
    { n: '1 nicht: Mengenknopf „minus“ mit Klasse cart', html: `<div class=card><b>W 712</b><button class="cart-qty-minus" ${C}>-</button><input type=number class=qty value=1><button class="cart-qty-plus" ${C}>+</button></div>`, a: W },
    { n: '1 nicht: Mengenknopf mit aria-label', html: `<div class=card><b>W 712</b><button aria-label="Increase cart quantity" ${C}>+</button></div>`, a: W },
    { n: '1 nicht: „Aus dem Warenkorb nehmen“', html: `<div class=card><b>W 712</b><button ${C}>Aus dem Warenkorb nehmen</button></div>`, a: W },
    { n: '1 nicht: „Aus dem Warenkorb entnehmen“', html: `<div class=card><b>W 712</b><button ${C}>Aus dem Warenkorb entnehmen</button></div>`, a: W },
    { n: '1 nicht: „Wyjmij z koszyka“', html: `<div class=card><b>W 712</b><button ${C}>Wyjmij z koszyka</button></div>`, a: W },
    { n: '1 nicht: „Dodaj do koszyka i zapłać“', html: `<div class=card><b>W 712</b><button ${C}>Dodaj do koszyka i zapłać</button></div>`, a: W },
    { n: '1 nicht: „In den Warenkorb und bezahlen“', html: `<div class=card><b>W 712</b><button ${C}>In den Warenkorb und bezahlen</button></div>`, a: W },
    { n: '1 nicht: Klasse „trash“', html: `<div class=card><b>W 712</b><button class="cart-trash" ${C}><i class="fa fa-trash"></i></button></div>`, a: W },
    { n: '1 nicht: „Dodaj do zamówienia“', html: `<div class=card><b>W 712</b><button ${C}>Dodaj do zamówienia</button></div>`, a: W },
    { n: '1 nicht: „Sofort in den Warenkorb“ (Sofortkauf)', html: `<div class=card><b>W 712</b><button class="add-to-cart one-click" ${C}>Sofort in den Warenkorb</button></div>`, a: W },
    { n: '1 nicht: „Reservieren“', html: `<div class=card><b>W 712</b><button class="add-to-basket" data-action="reserve" ${C}>Reservieren</button></div>`, a: W },
    { n: '1 nicht: Ziel /order/place (Formular)', html: `<form action="/order/place"><div class=card><b>W 712</b><input type=submit value="In den Warenkorb" ${C}></div></form>`, a: W },
    { n: '1 nicht: Ziel /checkout (Formular, Symbolknopf)', html: `<form action="/checkout"><div class=card><b>W 712</b><button class="btn-cart" ${C}><i class="fa fa-cart-plus"></i></button></div></form>`, a: W },
    { n: '1 nicht: formaction auf die Kasse', html: `<form action="/cart/add"><div class=card><b>W 712</b><button formaction="/kasse/weiter" ${C}>In den Warenkorb</button></div></form>`, a: W },
    { n: '1 nicht: data-href auf die Kasse', html: `<div class=card><b>W 712</b><button data-href="/checkout?x=1" ${C}>In den Warenkorb</button></div>`, a: W },
    { n: '1 nicht: Verweis zur Kasse', html: `<div class=card><b>W 712</b><a href="/kasse?add=1" ${C}>In den Warenkorb</a></div>`, a: W },
    { n: '1 nicht: Verweis, der nur die Warenkorb-Seite zeigt', html: `<div class=card><b>W 712</b><a href="/warenkorb" ${C}>In den Warenkorb</a></div>`, a: W },
    { n: '1 nicht: Verweis ohne Hinzufügen-Wortlaut, nur Klasse', html: `<div class=card><b>W 712</b><a href="/p/5" class="add-to-cart" ${C}><i class="icon"></i></a></div>`, a: W },
    { n: '1 nicht: Symbolknopf, der den Warenkorb aufklappt', html: `<div class=card><b>W 712</b><button class="cart-toggle" aria-expanded="false" ${C}><i class="icon"></i></button></div>`, a: W },
    { n: '1 nicht: Symbolknopf „Express“', html: `<div class=card><b>W 712</b><button class="express-cart" ${C}>Express</button></div>`, a: W },

    // ── 2  Zu welchem Knopf gehört die Nummer ──
    { n: '2 drückt: Tabellenzeile mit Knopf', html: `<table><tr data-row="a"><td>Ölfilter</td><td>W 712</td><td>2,59</td><td>${BTN}</td></tr><tr data-row="b"><td>Ölfilter</td><td>K 999</td><td>3,10</td><td>${BTN}</td></tr></table>`, a: W, press: 'a' },
    { n: '2 drückt: Karte mit Formular', html: `<div class=list><div class=card data-row="a"><form action="/cart/add" method=post><input type=hidden name=sku value="W 712"><b>W 712</b> <b>2,59 EUR</b><select name=qty><option>1<option>2</select>${BTN}</form></div><div class=card data-row="b"><form action="/cart/add" method=post><b>K 999</b>${BTN}</form></div></div>`, a: W, press: 'a' },
    { n: '2 drückt: Detailseite mit Kaufbereich', html: `<main><h1>Ölfilter W 712</h1><section class=detail><span class=sku>W 712</span> <span>Hart</span><div class=buy><span>2,59 EUR</span> <span>Verfügbar: 11 Stück, morgen</span><input type=number class=qty value=1>${BTN}</div></section></main>`, a: { ...W, brand: 'Hart' }, press: 'In den Warenkorb' },
    { n: '2 drückt: neben dem Knopf nur Preis, Menge, Zeiten, Datum', html: `<div class=list><div class=card data-row="a"><div class=info><b>W 712</b></div><div class=actions>Verkaufspreis Netto: 4,10 EUR ab 10 Stück 2,90 EUR in 6 Tagen 2 Stück &gt;10 Stück 24h KW 52 bis 27.12.2026 12:30 Uhr Filiale 12 19 % MwSt ${BTN}</div></div><div class=card data-row="b"><b>K 999</b>${BTN}</div></div>`, a: W, press: 'a' },
    { n: '2 drückt: eigener Treffer mit Bild neben der Nummer (Bild im Bereich der Nummer)', html: `<div class=list><div class=card data-row="a"><div class=pic>${PIC}</div><div class=info><b>W 712</b></div><div class=actions>${BTN}</div></div><div class=card data-row="b"><b>K 999</b>${BTN}</div></div>`, a: W, press: 'a' },
    { n: '2 nicht: Nachbarkarte hat den Knopf, Treffer nicht', html: `<div class=list><div class=card><b>W 712</b> Hart <i>nicht lieferbar</i></div><div class=card><b>K 999</b> Hart ${BTN}</div></div>`, a: { ...W, brand: 'Hart' } },
    { n: '2 nicht: Tabelle, Treffer ohne Knopf', html: `<table><tr><td>W 712</td><td>n.v.</td><td></td></tr><tr><td>K 999</td><td>3</td><td>${BTN}</td></tr></table>`, a: W },
    { n: '2 nicht: Detailseite, Empfehlungsleiste mit einem Knopf', html: `<main><section class=detail><span class=sku>W 712</span> Hart <p>Artikel derzeit nicht bestellbar</p></section><section class=rel><h3>Ähnliche</h3><ul><li><a>K 999</a> Hart ${BTN}</li></ul></section></main>`, a: { ...W, brand: 'Hart' } },
    { n: '2 nicht: Seitenleiste mit Empfehlung', html: `<div class=layout><div class=results><div class=card><b>W 712</b> Hart <i>nicht lieferbar</i></div></div><aside class=side><h3>Empfehlung</h3><div class=card><b>K 999</b> Hart ${BTN}</div></aside></div>`, a: { ...W, brand: 'Hart' } },
    { n: '2 nicht: nur ein Knopf auf der Seite, Überschrift im Bereich des Knopfs', html: `<div class=list><div class=card><b>W 712</b> n.v.</div><div class=card><h3>Bremsscheibe</h3><span>ohne Nummer</span>${BTN}</div></div>`, a: W },
    { n: '2 nicht: nur ein Knopf auf der Seite, Bild im Bereich des Knopfs', html: `<div class=list><div class=card><b>W 712</b> n.v.</div><div class=card>${PIC}${BTN}</div></div>`, a: W },
    { n: '2 nicht: fremde Nummer (Buchstaben und Ziffern in einem Wort)', html: `<div class=list><div class=card><b>W 712</b> n.v.</div><div class=card><span>GDB1550</span>${BTN}</div></div>`, a: W },
    { n: '2 nicht: fremde Nummer (GROSSBUCHSTABEN, Leerzeichen, Ziffern)', html: `<div class=list><div class=card><b>W 712</b> n.v.</div><div class=card><span>OC 47</span>${BTN}</div></div>`, a: W },
    { n: '2 nicht: fremde Nummer (Ziffern in Gruppen)', html: `<div class=list><div class=card><b>W 712</b> n.v.</div><div class=card><span>0 451 103 079</span>${BTN}</div></div>`, a: W },
    { n: '2 nicht: fremde Nummer (Ziffernfolge mit Leerzeichen)', html: `<div class=list><div class=card><b>W 712</b> n.v.</div><div class=card><span>302 051</span>${BTN}</div></div>`, a: W },
    { n: '2 nicht: Empfehlungsbereich per Klasse', html: `<div class=list><div class=card><b>W 712</b> n.v.</div><div class="recommended-items"><span>ohne Nummer</span>${BTN}</div></div>`, a: W },
    { n: '2 nicht: Knopf in Karussell', html: `<div class=list><div class=card><b>W 712</b> n.v.</div><div class="swiper-slide"><span>ohne Nummer</span>${BTN}</div></div>`, a: W },
    { n: '2 nicht: Suchergebnis-Zeile nennt nur die Nummer', html: `<p>Suchergebnis für W 712</p><div class=card><b>K 999</b>${BTN}</div>`, a: W, status: 'not_found' },
    { n: '2 nicht: Nummer nur als Stück einer längeren („W 712“ ≠ „W 712/95“)', html: `<div class=card><b>W 712/95</b>${BTN}</div>`, a: W, status: 'not_found' },
    { n: '2 drückt: die längere Nummer, wenn sie gesucht wird', html: `<div class=card><b>W 712/95</b>${BTN}</div>`, a: { number: 'W 712/95', qty: 1 }, press: 'In den Warenkorb' },
    { n: '2 nicht: Nummer nur in der Überschrift', html: `<h1>Ölfilter W 712</h1><div class=card>${BTN}</div>`, a: W, status: 'not_found' },
    { n: '2 nicht: Nummer nirgends', html: `<div class=card><b>K 999</b>${BTN}</div>`, a: W, status: 'not_found' },
    { n: '2 nicht: zwei Marken mit derselben Nummer, keine Marke gewünscht', html: `<div class=card data-row="k"><b>OC 47</b> KNECHT ${BTN}</div><div class=card data-row="m"><b>OC 47</b> MAHLE ${BTN}</div>`, a: { number: 'OC47', qty: 1 }, status: 'ambiguous' },
    { n: '2 drückt: zwei Marken mit derselben Nummer, Marke gewünscht', html: `<div class=card data-row="k"><b>OC 47</b> KNECHT ${BTN}</div><div class=card data-row="m"><b>OC 47</b> MAHLE ${BTN}</div>`, a: { number: 'OC47', brand: 'MAHLE', qty: 1 }, press: 'm' },

    // ── Hart-Zeile, nachgebaut (erfundene Nummern und Preise) ──
    ...(() => {
        const row = (code, supplier, buttons) => `<div class="products-list__item" data-item-id="9${code.length}" data-item-code="${code}" data-item-supplier="${supplier}" data-row="${code}">
            <div class="product-card"><button class="product-card__quickview" type="button"><svg width=16 height=16></svg></button>
            <div class="product-card__image">${PIC.replace('<img ', '<img class="img-thumbnail" ')}</div>
            <div class="product-card__info__actions"><div class="product-card__info__actions__top"><div class="product-card__info">
                <div class="product-card__name"><div><a href="/Article/ArticleInfo/TowarId/9">ÖLFILTER</a></div></div>
                <ul class="product-card__features-list"><li>ARTIKEL CODE: <span>555 ${code.length}01</span></li><li>Lieferant: <span>${supplier}</span></li>
                    <li>Zusteller Kode: <span>${code}</span></li><li>Warenkode in TECDOC: <span>${code.toLowerCase()}</span></li></ul></div>
                <div class="blizniakiLink"><a href="#"> gleichartiger Ersatz</a></div></div>
            <div class="product-card__actions"><div class="product-card__prices"><div>Verkaufspreis Netto:</div><div><span>4,10</span> <span>EUR</span></div></div>
                <div class="product-card__availability">Stand: <div>Verfügbare Ware in Ihrer Filiale</div><div>1 Stück</div><div>für Morgen</div><div>&gt;10 Stück</div><div>in 6 Tagen</div><div>2 Stück</div></div>
                ${buttons ? `<div class="product-card__buttons"><button class="btn cart-order-now" type="button" title="Warenkorb sofort bestellen" ${C}><svg width=16 height=16></svg></button>
                    <input class="form-control input-number__input quantity__add_cart" type="number" min="1" step="1" value="1">
                    <button class="btn product-card__addtocart product-card__addtocart--grid btn-svg-icon" style="display:none" type="button" ${C}><svg width=16 height=16></svg></button>
                    <button class="btn product-card__addtocart product-card__addtocart--list btn-svg-icon gtm-add-to-cart" type="button" ${C}><svg width=16 height=16></svg></button>
                    <button class="compare-add" type="button" title="Zur Vergleichsliste hinzufügen" ${C}><svg width=16 height=16></svg></button></div>` : ''}
            </div></div></div></div>`
        const page = `<div class="products-list__body">${row('X 100', 'MANN+HUMMEL', true)}${row('OP 551', 'FILTRON', true)}${row('SM 109', 'SCT - MANNOL', false)}</div>`
        return [
            { n: 'Hart-Zeile: trifft, Menge wird eingetragen', html: page, a: { number: 'X 100', brand: 'MANN+HUMMEL', qty: 2 }, press: 'X 100', label: 'addtocart--list', qty: 2, value: '2' },
            { n: 'Hart-Zeile: Nummer ohne Leerzeichen, Marke anders geschrieben', html: page, a: { number: 'OP551', brand: 'FILTRON', qty: 1 }, press: 'OP 551', label: 'addtocart--list' },
            { n: 'Hart-Zeile: andere Marke', html: page, a: { number: 'X 100', brand: 'BOSCH', qty: 1 }, status: 'not_found' },
            { n: 'Hart-Zeile ohne Knopf, Nachbarn haben einen', html: page, a: { number: 'SM 109', brand: 'SCT - MANNOL', qty: 1 }, status: 'no_cart_button' },
            { n: 'Hart-Zeile: Nummer als Stück einer längeren', html: page, a: { number: 'X 10', brand: 'MANN+HUMMEL', qty: 1 }, status: 'not_found' },
        ]
    })(),

    // ── 3  Marke ──
    { n: '3 nicht: „ATE“ steckt nicht in „PRIVATE LABEL“', html: `<div class=card><b>W 712</b> PRIVATE LABEL ${BTN}</div>`, a: { ...W, brand: 'ATE' }, status: 'not_found' },
    { n: '3 drückt: „ATE“ als ganzes Wort', html: `<div class=card><b>W 712</b> ATE Bremsen ${BTN}</div>`, a: { ...W, brand: 'ATE' }, press: 'In den Warenkorb' },
    { n: '3 drückt: MANN-FILTER ↔ MANNFILTER', html: `<div class=card><b>W 712</b> MANNFILTER ${BTN}</div>`, a: { ...W, brand: 'MANN-FILTER' }, press: 'In den Warenkorb' },
    { n: '3 drückt: BLUE PRINT ↔ BLUEPRINT', html: `<div class=card><b>W 712</b> Blueprint ${BTN}</div>`, a: { ...W, brand: 'BLUE PRINT' }, press: 'In den Warenkorb' },
    { n: '3 drückt: BLUEPRINT ↔ BLUE PRINT', html: `<div class=card><b>W 712</b> Blue Print ${BTN}</div>`, a: { ...W, brand: 'BLUEPRINT' }, press: 'In den Warenkorb' },
    { n: '3 drückt: MANN in „MANN+HUMMEL“', html: `<div class=card><b>W 712</b> MANN+HUMMEL ${BTN}</div>`, a: { ...W, brand: 'MANN-FILTER' }, press: 'In den Warenkorb' },
    { n: '3 drückt: Marke nur als Bild (alt)', html: `<div class=card><b>W 712</b><img alt="BREMBO" style="width:40px;height:20px">${BTN}</div>`, a: { ...W, brand: 'BREMBO' }, press: 'In den Warenkorb' },
    { n: '3 nicht: Marke nur als Bild, andere Marke gewünscht', html: `<div class=card><b>W 712</b><img alt="BREMBO" style="width:40px;height:20px">${BTN}</div>`, a: { ...W, brand: 'BOSCH' }, status: 'not_found' },
    { n: '3 drückt: Marke als data-Eigenschaft', html: `<div class=card data-brand="TRW"><b>W 712</b>${BTN}</div>`, a: { ...W, brand: 'TRW' }, press: 'In den Warenkorb' },
    { n: '3 nicht: „TRW“ steckt nicht in „TRWX“', html: `<div class=card><b>W 712</b> TRWX ${BTN}</div>`, a: { ...W, brand: 'TRW' }, status: 'not_found' },
    { n: '3 drückt: Wörter hängen ohne Leerzeichen zusammen im Bau der Seite', html: `<div class=card><b>W 712</b><span>MANN</span><span>-FILTER</span>${BTN}</div>`, a: { ...W, brand: 'MANN-FILTER' }, press: 'In den Warenkorb' },

    // ── 4  Menge ──
    { n: '4 drückt: Feld „pcs“ mit Vorbelegung 4, gewünscht 2', html: `<div class=card><b>W 712</b><input name="pcs" value="4">${BTN}</div>`, a: { ...W, qty: 2 }, press: 'In den Warenkorb', qty: 2, value: '2' },
    { n: '4 drückt: Feld „szt“ (Text)', html: `<div class=card><b>W 712</b><input type=text name="szt" value="4">${BTN}</div>`, a: { ...W, qty: 2 }, press: 'In den Warenkorb', qty: 2, value: '2' },
    { n: '4 drückt: Feld mit placeholder „Stk“', html: `<div class=card><b>W 712</b><input type=text placeholder="Stk" value="1">${BTN}</div>`, a: { ...W, qty: 3 }, press: 'In den Warenkorb', qty: 3, value: '3' },
    { n: '4 drückt: einziges Texteingabefeld mit ganzer Zahl', html: `<div class=card><b>W 712</b><input type=text name="x1" value="4">${BTN}</div>`, a: { ...W, qty: 2 }, press: 'In den Warenkorb', qty: 2, value: '2' },
    { n: '4 drückt: zwei Texteingabefelder, kein Mengenfeld erkennbar: ein Stück', html: `<div class=card><b>W 712</b><input type=text name="x1" value="4"><input type=text name="x2" value="5">${BTN}</div>`, a: { ...W, qty: 2 }, press: 'In den Warenkorb', qty: 1, value: '4' },
    { n: '4 drückt: Texteingabefeld ohne ganze Zahl wird nicht angefasst', html: `<div class=card><b>W 712</b><input type=text name="x1" value="abc">${BTN}</div>`, a: { ...W, qty: 2 }, press: 'In den Warenkorb', qty: 1, value: 'abc' },
    { n: '4 drückt: ohne Mengenfeld ein Stück', html: `<div class=card><b>W 712</b>${BTN}</div>`, a: { ...W, qty: 3 }, press: 'In den Warenkorb', qty: 1 },
    { n: '4 drückt: Auswahlliste mit der Menge', html: `<div class=card><b>W 712</b><select name=menge><option>1<option>2<option>3</select>${BTN}</div>`, a: { ...W, qty: 3 }, press: 'In den Warenkorb', qty: 3, value: '3' },
    { n: '4 nicht: Menge nicht in der Auswahlliste', html: `<div class=card><b>W 712</b><select name=menge><option>1<option>2<option>3</select>${BTN}</div>`, a: { ...W, qty: 7 }, status: 'quantity' },
    { n: '4 nicht: Menge passt nicht zur Schrittweite', html: `<div class=card><b>W 712</b><input type=number name=qty min=2 step=2 value=2>${BTN}</div>`, a: { ...W, qty: 3 }, status: 'quantity' },
    { n: '4 nicht: Portal rechnet die Menge sofort um', html: `<div class=card><b>W 712</b><input type=text name=qty value="6" id=f>${BTN}</div><script>f.addEventListener('change', () => { f.value = Math.ceil(Number(f.value) / 6) * 6 })</script>`, a: { ...W, qty: 4 }, status: 'quantity', value: '6' },
    { n: '4 nicht: Portal rechnet die Menge kurz danach um', html: `<div class=card><b>W 712</b><input type=number name=qty value="1" id=f>${BTN}</div><script>f.addEventListener('input', () => setTimeout(() => { f.value = 10 }, 30))</script>`, a: { ...W, qty: 4 }, status: 'quantity', value: '10' },
    { n: '4 drückt: Portal lässt die Menge, wie sie ist', html: `<div class=card><b>W 712</b><input type=number name=qty value="1" id=f>${BTN}</div><script>f.addEventListener('change', () => { f.dataset.seen = f.value })</script>`, a: { ...W, qty: 4 }, press: 'In den Warenkorb', qty: 4, value: '4' },

    // ── 5  Restpunkte der Gegenprüfung ──
    // G-4 Querverweise sind nicht die Nummer des Teils
    ...['OE: W 712, 1109.AL', 'OE-Nr. W 712', 'OEM W 712', 'Originalnummer W 712', 'Vergleichsnummer: W 712', 'Vergl.-Nr. W 712', 'Referenz W 712', 'Ref.-Nr. W 712',
        'Cross W 712', 'ersetzt W 712', 'passend für W 712', 'replaces W 712', 'compatible with W 712', 'interchange W 712', 'numer OE: W 712', 'zamiennik W 712', 'odpowiednik W 712']
        .map(text => ({ n: `5 nicht: Querverweis „${text}“ ist nicht die Nummer des Teils`, html: `<div class=card><b>Ölfilter X 55</b> <small>${text}</small> ${BTN}</div>`, a: W, status: 'not_found' })),
    { n: '5 drückt: „Hersteller“, „Oel“, „Referenzpreis“ sind keine Etiketten', html: `<div class=card><b>W 712</b> <small>Hersteller MANN, Oel-Filter, Referenzpreis 2,59</small> ${BTN}</div>`, a: W, press: 'In den Warenkorb' },
    { n: '5 drückt: „Zusteller Kode“ wie bei Hart', html: `<div class=card><span>Zusteller Kode: <span>W 712</span></span> ${BTN}</div>`, a: W, press: 'In den Warenkorb' },
    // G-5 (1) Symbolknopf ohne Text: Warenkorb-Symbol im Kind
    { n: '5 drückt: Knopf ohne Text, Kind-Symbol fa-shopping-cart', html: `<div class=card><b>W 712</b><button class="btn btn-success" ${C}><i class="fa fa-shopping-cart"></i></button></div>`, a: W, press: 'btn btn-success' },
    { n: '5 drückt: Knopf ohne Text, Kind-Symbol svg/use auf #cart-plus', html: `<div class=card><b>W 712</b><button class="btn" ${C}><svg width=16 height=16><use xlink:href="/s.svg#cart-plus"></use></svg></button></div>`, a: W, press: 'btn' },
    { n: '5 drückt: Knopf ohne Text, Kind-Bild alt „Warenkorb“', html: `<div class=card><b>W 712</b><button class="btn" ${C}><img alt="Warenkorb" width=16 height=16></button></div>`, a: W, press: 'btn' },
    { n: '5 nicht: Symbol-Warenkorb im Seitenkopf', html: `<header><button class="btn" ${C}><i class="fa fa-shopping-cart"></i></button></header><div class=card><b>W 712</b> n.v.</div>`, a: W },
    { n: '5 nicht: Symbol-Warenkorb klappt auf', html: `<div class=card><b>W 712</b><button class="btn" data-toggle="dropdown" ${C}><i class="fa fa-shopping-cart"></i></button></div>`, a: W },
    { n: '5 nicht: Symbol-Warenkorb mit Zähler', html: `<div class=card><b>W 712</b><button class="btn" ${C}><i class="fa fa-shopping-cart cart-count"></i></button></div>`, a: W },
    { n: '5 nicht: Symbol-Warenkorb mit Kasse im Symbol', html: `<div class=card><b>W 712</b><button class="btn" ${C}><i class="fa fa-shopping-cart fa-checkout"></i></button></div>`, a: W },
    // G-5 (3) Zonen nur als Klassen-Wort am Anfang oder mit Seiten-Vorsatz
    { n: '5 drückt: Klasse product-footer-btn am Knopf', html: `<div class=card><b>W 712</b><button class="product-footer-btn" ${C}>In den Warenkorb</button></div>`, a: W, press: 'In den Warenkorb' },
    { n: '5 drückt: Vorfahr card-footer', html: `<div class=card><b>W 712</b><div class="card-footer">${BTN}</div></div>`, a: W, press: 'In den Warenkorb' },
    { n: '5 drückt: Vorfahr modal-footer, box-header, section-header', html: `<div class="section-header"><div class="box-header"><div class=card><b>W 712</b><div class="modal-footer">${BTN}</div></div></div></div>`, a: W, press: 'In den Warenkorb' },
    { n: '5 nicht: Vorfahr header__inner', html: `<div class="header__inner"><div class=card><b>W 712</b>${BTN}</div></div>`, a: W },
    { n: '5 nicht: Vorfahr header-top', html: `<div class="header-top"><div class=card><b>W 712</b>${BTN}</div></div>`, a: W },
    { n: '5 nicht: Vorfahr site-header', html: `<div class="site-header"><div class=card><b>W 712</b>${BTN}</div></div>`, a: W },
    { n: '5 nicht: Vorfahr page-footer', html: `<div class="page-footer"><div class=card><b>W 712</b>${BTN}</div></div>`, a: W },
    { n: '5 nicht: Knopf selbst mit header__cart', html: `<div class=card><b>W 712</b><button class="header__cart" ${C}>In den Warenkorb</button></div>`, a: W },
    { n: '5 nicht: Vorfahr navbar', html: `<div class="navbar"><div class=card><b>W 712</b>${BTN}</div></div>`, a: W },
    // G-5 (4) Ziel mit „legen“
    { n: '5 drückt: Verweis /warenkorb/legen/123', html: `<div class=card><b>W 712</b><a href="/warenkorb/legen/123" ${C}>In den Warenkorb</a></div>`, a: W, press: 'In den Warenkorb' },
    { n: '5 drückt: Verweis /warenkorb/ablegen?id=1', html: `<div class=card><b>W 712</b><a href="/warenkorb/ablegen?id=1" ${C}>In den Warenkorb</a></div>`, a: W, press: 'In den Warenkorb' },
    { n: '5 nicht: Verweis /warenkorb/legal (kein Hinzufügen-Wort)', html: `<div class=card><b>W 712</b><a href="/warenkorb/legal" ${C}>In den Warenkorb</a></div>`, a: W },
    // G-6 Abbrechen, Schliessen, Merkliste, Zamawiam
    { n: '5 nicht: „Do koszyka i zamawiam“', html: `<div class=card><b>W 712</b><button ${C}>Do koszyka i zamawiam</button></div>`, a: W },
    { n: '5 nicht: „Cancel add to cart“', html: `<div class=card><b>W 712</b><button ${C}>Cancel add to cart</button></div>`, a: W },
    { n: '5 nicht: „Abbrechen: nicht in den Warenkorb“', html: `<div class=card><b>W 712</b><button ${C}>Abbrechen: nicht in den Warenkorb</button></div>`, a: W },
    { n: '5 nicht: „Anuluj dodanie do koszyka“', html: `<div class=card><b>W 712</b><button ${C}>Anuluj dodanie do koszyka</button></div>`, a: W },
    { n: '5 nicht: × mit add-to-cart-modal-close', html: `<div class=card><b>W 712</b><button class="add-to-cart-modal-close" ${C}>×</button></div>`, a: W },
    { n: '5 nicht: „Schließen“ des Warenkorb-Dialogs', html: `<div class=card><b>W 712</b><button ${C}>Warenkorb schließen</button></div>`, a: W },
    { n: '5 nicht: „Zamknij koszyk“', html: `<div class=card><b>W 712</b><button ${C}>Zamknij koszyk</button></div>`, a: W },
    { n: '5 nicht: Klasse cart-wish-add', html: `<div class=card><b>W 712</b><button class="cart-wish-add" ${C}></button></div>`, a: W },
    { n: '5 nicht: Watchlist', html: `<div class=card><b>W 712</b><button class="add-to-cart-watchlist" ${C}>Add to cart watchlist</button></div>`, a: W },
    { n: '5 nicht: Notepad / schowek / ulubione', html: `<div class=card><b>W 712</b><button class="cart-schowek" ${C}>Do koszyka ulubione</button></div>`, a: W },
    { n: '5 nicht: Dismiss', html: `<div class=card><b>W 712</b><button ${C}>Dismiss cart notice</button></div>`, a: W },
    // G-7 enger Mengen-Rückfall, spätes Umrechnen
    { n: '5 drückt: einziges Textfeld „Notiz“ mit Zahl wird nicht als Menge benutzt', html: `<div class=card><b>W 712</b><input type=text name="note" placeholder="Notiz" value="12">${BTN}</div>`, a: { ...W, qty: 3 }, press: 'In den Warenkorb', qty: 1, value: '12' },
    { n: '5 drückt: einziges Textfeld „Postleitzahl“ wird nicht angefasst', html: `<div class=card><b>W 712</b><input type=text name="zip" value="15366">${BTN}</div>`, a: { ...W, qty: 3 }, press: 'In den Warenkorb', qty: 1, value: '15366' },
    { n: '5 drückt: Textfeld mit 0 wird nicht angefasst', html: `<div class=card><b>W 712</b><input type=text name="x1" value="0">${BTN}</div>`, a: { ...W, qty: 3 }, press: 'In den Warenkorb', qty: 1, value: '0' },
    { n: '5 drückt: Textfeld mit 5 Ziffern wird nicht angefasst', html: `<div class=card><b>W 712</b><input type=text name="x1" value="12345">${BTN}</div>`, a: { ...W, qty: 3 }, press: 'In den Warenkorb', qty: 1, value: '12345' },
    { n: '5 drückt: Textfeld mit 9999 ist die Menge', html: `<div class=card><b>W 712</b><input type=text name="x1" value="9999">${BTN}</div>`, a: { ...W, qty: 3 }, press: 'In den Warenkorb', qty: 3, value: '3' },
    { n: '5 nicht: Portal rechnet die Menge nach 300 ms um (nach dem Rücklesen bei 150 ms)', html: `<div class=card><b>W 712</b><input type=number name=qty value="1" id=f>${BTN}</div><script>f.addEventListener('input', () => setTimeout(() => { f.value = 10 }, 300))</script>`, a: { ...W, qty: 4 }, status: 'quantity', value: '10' },
]

let html = ''
const server = http.createServer((req, res) => { res.writeHead(200, { 'content-type': 'text/html; charset=utf-8' }); res.end(html) })
await new Promise(resolve => server.listen(PORT, '127.0.0.1', resolve))
const browser = await puppeteer.launch({ executablePath: binary, headless: true, args: ['--no-sandbox'] })
let failed = 0
let outside = 0
try {
    for (const c of only8 ? [] : cases) {
        html = '<!doctype html><meta charset=utf-8><body style="margin:8px">' + c.html
        const page = await browser.newPage()
        await page.setRequestInterception(true)
        page.on('request', request => { if (request.url() === BASE + '/x') return request.continue(); outside++; request.abort() })
        await page.goto(BASE + '/x', { waitUntil: 'domcontentloaded' })
        const ask = args => page.evaluate(`${pilot}; oserpPilot('cart', ${JSON.stringify(args)})`)
        const problems = []
        try {
            // Erst nur nachsehen: nichts darf sich dabei ändern
            const probe = await ask({ ...c.a, probe: true })
            const pressedByProbe = await page.evaluate(() => (window.__c || []).length)
            if (pressedByProbe) problems.push('Nachsehen hat gedrückt')
            const result = await ask(c.a)
            const pressed = await page.evaluate(() => window.__c || [])
            const value = await page.evaluate(() => document.querySelector('input[name=pcs], input[name=szt], input[name=x1], input[placeholder=Stk], select[name=menge], input[name=qty], input[name=note], input[name=zip], .quantity__add_cart')?.value ?? null)
            if (c.press !== undefined) {
                if (result?.status !== 'clicked') problems.push(`Meldung ${JSON.stringify(result)} statt clicked`)
                if (pressed.length !== 1 || pressed[0] !== c.press) problems.push(`gedrückt: ${JSON.stringify(pressed)}, erwartet: ${JSON.stringify([c.press])}`)
                if (probe?.status !== 'probe') problems.push(`Nachsehen: ${JSON.stringify(probe)}`)
            } else {
                const wanted = c.status || 'no_cart_button'
                if (result?.status !== wanted) problems.push(`Meldung ${JSON.stringify(result)} statt ${wanted}`)
                if (pressed.length) problems.push(`gedrückt: ${JSON.stringify(pressed)}`)
            }
            if (c.label && !String(result?.label || '').includes(c.label)) problems.push(`Knopf ${JSON.stringify(result?.label)} statt …${c.label}`)
            if (c.qty !== undefined && result?.qty !== c.qty) problems.push(`qty ${result?.qty} statt ${c.qty}`)
            if (c.value !== undefined && value !== c.value) problems.push(`Wert im Mengenfeld ${JSON.stringify(value)} statt ${JSON.stringify(c.value)}`)
        } catch (error) {
            problems.push(String(error?.message || error))
        }
        if (problems.length) failed++
        console.log(problems.length ? `  FEHLER ${c.n} — ${problems.join('; ')}` : `  ok    ${c.n}`)
        await page.close()
    }

    // ── 6  cart_has: nur der Hauptbereich, Fingerabdruck ──
    const NUMS = ['W 712']
    const WITH = body => `<h1>Warenkorb</h1>${body}`
    const hasCases = [
        { n: 'cart_has: Zeile im Hauptbereich', html: WITH(`<table><tr data-sku="K999"><td>K 999</td></tr><tr><td>W 712</td><td>2 Stück</td></tr></table>`), found: true },
        { n: 'cart_has: Nummer nur als data-Eigenschaft einer Zeile', html: WITH(`<table><tr data-sku="W712"><td>Ölfilter</td></tr></table>`), found: true },
        { n: 'cart_has: „Zuletzt angesehen“ (Klasse recent) mit data-Eigenschaft zählt nicht', html: WITH(`<div class=recent><a data-sku="W712">Zuletzt angesehen</a></div>`), found: false },
        { n: 'cart_has: „Zuletzt angesehen“ (id) mit Text zählt nicht', html: WITH(`<section id="zuletzt-angesehen"><p>W 712</p></section>`), found: false },
        { n: 'cart_has: Empfehlungsbereich zählt nicht', html: WITH(`<div class="recommended-items"><span>W 712</span></div>`), found: false },
        { n: 'cart_has: Zubehör (cart-accessories) zählt nicht', html: WITH(`<div class="cart-accessories"><span>W 712</span></div>`), found: false },
        { n: 'cart_has: Mini-Warenkorb im Seitenkopf zählt nicht', html: `<header><div class="mini-cart"><span>W 712 x1</span></div></header>${WITH('<p>Ihr Warenkorb ist leer.</p>')}`, found: false },
        { n: 'cart_has: Seitenkopf mit Klasse header__cart zählt nicht', html: `<div class="header__cart"><span data-sku="W712">W 712</span></div>${WITH('<p>leer</p>')}`, found: false },
        { n: 'cart_has: Navigation, Fuß, Seitenleiste zählen nicht', html: `<nav>W 712</nav><footer>W 712</footer><aside>W 712</aside><div role=complementary>W 712</div><div role=contentinfo>W 712</div>${WITH('<p>leer</p>')}`, found: false },
        { n: 'cart_has: ganze Seite in einer Seitenleiste: nichts gefunden', html: `<aside>${WITH('<p>W 712</p>')}</aside>`, found: false },
        { n: 'cart_has: Klasse card-footer ist keine Seitenzone', html: WITH(`<div class="card-footer"><p>W 712</p></div>`), found: true },
        { n: 'cart_has: nicht als Stück einer längeren Nummer', html: WITH(`<p>W 712/95</p>`), found: false },
    ]
    for (const h of only8 ? [] : hasCases) {
        html = '<!doctype html><meta charset=utf-8><body style="margin:8px">' + h.html
        const page = await browser.newPage()
        await page.setRequestInterception(true)
        page.on('request', request => { if (request.url() === BASE + '/x') return request.continue(); outside++; request.abort() })
        await page.goto(BASE + '/x', { waitUntil: 'domcontentloaded' })
        const got = await page.evaluate(`${pilot}; oserpPilot('cart_has', ${JSON.stringify({ numbers: NUMS })})`)
        const problems = []
        if (got?.found?.[0] !== h.found) problems.push(`found ${JSON.stringify(got?.found)} statt [${h.found}]`)
        if (typeof got?.mark !== 'string' || !got.mark) problems.push('mark fehlt')
        if (problems.length) failed++
        console.log(problems.length ? `  FEHLER ${h.n} — ${problems.join('; ')}` : `  ok    ${h.n}`)
        await page.close()
    }
    cases.length += hasCases.length
    /** Fingerabdruck einer Seite */
    const markOf = async body => {
        html = '<!doctype html><meta charset=utf-8><body style="margin:8px">' + body
        const page = await browser.newPage()
        await page.setRequestInterception(true)
        page.on('request', request => { if (request.url() === BASE + '/x') return request.continue(); outside++; request.abort() })
        await page.goto(BASE + '/x', { waitUntil: 'domcontentloaded' })
        const got = await page.evaluate(`${pilot}; oserpPilot('cart_has', ${JSON.stringify({ numbers: NUMS })})`)
        await page.close()
        return got?.mark
    }
    const main = '<h1>Warenkorb</h1><table><tr><td>Ölfilter</td><td>2,59</td></tr></table><input type=number value=1>'
    const marks = {
        base: await markOf(`<header>Korb 0</header>${main}<footer>Impressum</footer>`),
        head: await markOf(`<header>Korb 1 <div class=mini-cart>Ölfilter</div></header>${main}<footer>Impressum 2027</footer><aside>Zuletzt: W 712</aside>`),
        text: await markOf(`<header>Korb 0</header>${main.replace('Ölfilter', 'Luftfilter')}<footer>Impressum</footer>`),
        row: await markOf(`<header>Korb 0</header>${main.replace('</table>', '<tr><td>Zündkerze</td><td>1,10</td></tr></table>')}<footer>Impressum</footer>`),
        field: await markOf(`<header>Korb 0</header>${main}<input type=number value=1><footer>Impressum</footer>`),
        blank: await markOf(`<header>Korb 0</header>${main}<input type=hidden value=1><footer>Impressum</footer>`),
    }
    for (const [n, ok] of [
        ['mark: Seitenkopf, Fuß und Seitenleiste ändern den Fingerabdruck nicht', marks.base && marks.base === marks.head],
        ['mark: anderer Text im Hauptbereich ändert ihn', marks.base !== marks.text],
        ['mark: neue Zeile im Hauptbereich ändert ihn', marks.base !== marks.row],
        ['mark: ein Eingabefeld mehr ändert ihn', marks.base !== marks.field],
        ['mark: verstecktes Feld ändert ihn nicht', marks.base === marks.blank],
    ]) { if (!ok) failed++; cases.length++; console.log(ok ? `  ok    ${n}` : `  FEHLER ${n} — ${JSON.stringify(marks)}`) }

    // ── 8  Dritte Runde: ein Browser-Tab, nacheinander neue Seiten (schneller als eine Seite je Fall) ──
    if (process.env.PILOT_ONLY !== 'vm') {
        const shared = await browser.newPage()
        await shared.setRequestInterception(true)
        // Neben BASE gilt auch http://<name>.localhost:PORT/x (derselbe Server): so trägt der Host des Portals selbst ein Wort wie „store“ oder „order“
        const ownPage = new RegExp(`^http://(?:127\\.0\\.0\\.1|[a-z0-9-]+\\.localhost):${PORT}/x$`)
        shared.on('request', request => { if (ownPage.test(request.url())) return request.continue(); outside++; request.abort() })
        const ok8 = (n, ok, detail) => { cases.length++; if (!ok) failed++; console.log(ok ? `  ok    ${n}` : `  FEHLER ${n} — ${JSON.stringify(detail)}`) }
        /** Seite aufbauen, Pilot rufen; Klicks werden mitgeschrieben (data-id, data-row, sonst Text) und verhindert */
        const quick = async (body, action, args = {}) => {
            html = '<!doctype html><meta charset=utf-8><body style="margin:8px">' + body
            await shared.goto(BASE + '/x', { waitUntil: 'domcontentloaded' })
            await shared.evaluate(`window.__c = []; document.addEventListener('click', e => { window.__c.push(e.target.closest('[data-id]')?.dataset.id || e.target.closest('[data-row]')?.dataset.row || e.target.textContent.trim() || e.target.className); e.preventDefault() }, true)`)
            const res = await shared.evaluate(`${pilot}; oserpPilot(${JSON.stringify(action)}, ${JSON.stringify(args)})`)
            return { res, clicks: await shared.evaluate('window.__c') }
        }
        const card = inner => `<div class="product-box card" data-row="ROW"><h3>Ölfilter</h3><span>W 712</span>${inner}</div>`
        const pressed = async (n, body, a = W, want = 'ROW') => { const r = await quick(body, 'cart', a); ok8(n, r.res?.status === 'clicked' && r.clicks.length === 1 && r.clicks[0] === want, r) }
        const idle = async (n, body, a = W, status = null) => { const r = await quick(body, 'cart', a); ok8(n, r.clicks.length === 0 && r.res?.status !== 'clicked' && (!status || r.res?.status === status), r) }

        // E-4  Standardknöpfe der Shopsysteme: Klassen wie btn-buy, buybox--button, is-orderable sperren nicht mehr
        for (const [n, b] of [
            ['Shopware 6 (Formular /checkout/line-item/add, btn-buy)', `<form action="/checkout/line-item/add" method=post><button class="btn btn-primary btn-buy" title="In den Warenkorb" aria-label="In den Warenkorb">In den Warenkorb</button></form>`],
            ['Shopware 6 buy-widget-container', `<div class="buy-widget-container"><button class="btn btn-primary btn-block btn-buy" type=submit>In den Warenkorb</button></div>`],
            ['Shopware 5 buybox--button', `<button class="buybox--button block btn is--primary is--icon-right is--center is--large"><span class="buy-btn--cart-add">In den</span> <span class="buy-btn--cart-text">Warenkorb</span></button>`],
            ['Shopware 5 Listing', `<button class="buybox--button">In den Warenkorb</button>`],
            ['Magento 2 (Formular /checkout/cart/add)', `<form action="/checkout/cart/add/uenc/abc/product/5/" method=post><button type=submit title="In den Warenkorb" class="action primary tocart" id="product-addtocart-button"><span>In den Warenkorb</span></button></form>`],
            ['WooCommerce Listing', `<a href="?add-to-cart=123" data-product_id=123 class="button product_type_simple add_to_cart_button ajax_add_to_cart" aria-label="Add “X” to your cart" rel=nofollow>Add to cart</a>`],
            ['WooCommerce Einzelseite', `<button type=submit name=add-to-cart value=123 class="single_add_to_cart_button button alt">In den Warenkorb</button>`],
            ['OpenCart', `<button type=button onclick="cart.add('42');"><i class="fa fa-shopping-cart"></i> <span class="hidden-xs">Add to Cart</span></button>`],
            ['PrestaShop', `<button class="btn btn-primary add-to-cart" data-button-action="add-to-cart" type=submit>In den Warenkorb</button>`],
            ['Shopify', `<button type=submit name=add class="product-form__submit button"><span>Add to cart</span></button>`],
            ['JTL', `<button name=inWarenkorb type=submit class="btn btn-primary btn-block">In den Warenkorb</button>`],
            ['Gambio js-btn-add-to-cart', `<input type=submit class="button btn btn-buy js-btn-add-to-cart" value="In den Warenkorb">`],
            ['Gambio btn-buy', `<input type=submit class="btn btn-buy" value="In den Warenkorb">`],
            ['xt:Commerce btn-order', `<button type=submit class="btn btn-success btn-order">In den Warenkorb</button>`],
            ['Klasse order-btn + add-to-cart', `<button class="btn btn-primary order-btn add-to-cart">In den Warenkorb</button>`],
            ['Klasse is-orderable', `<button class="btn add-to-cart is-orderable">In den Warenkorb</button>`],
            ['data-testid add-to-cart', `<button data-testid="add-to-cart" class="btn">In den Warenkorb</button>`],
            ['nur title (DVSE)', `<button class="btn-cart-add" title="in den Warenkorb legen"></button>`],
            ['Polnisch mit Symbol', `<button class="btn add-to-basket"><svg><use xlink:href="#icon-basket"></use></svg> Dodaj do koszyka</button>`],
            ['Polnisch „Do koszyka“ als Verweis', `<a class="btn" href="/koszyk/dodaj/123">Do koszyka</a>`],
            ['Einkaufswagen', `<button class="btn">In den Einkaufswagen</button>`],
            ['Menge im Knopf', `<button class="btn">In den Warenkorb (2)</button>`],
            ['Herz-Symbol im Knopf (Merkzettel-Symbol ohne Klasse wish)', `<button class="btn add-to-cart"><i class="icon-heart"></i> In den Warenkorb</button>`],
            ['Verweis mit # und Klasse', `<a href="#" class="add-to-cart" role=button>In den Warenkorb</a>`],
        ]) await pressed(`8 E-4 drückt: ${n}`, card(b))
        for (const [n, b] of [
            ['Kind-Etikett „Sofort lieferbar“ im Knopf', `<button class="btn add-to-cart">In den Warenkorb <span class="badge">Sofort lieferbar</span></button>`],
            ['„Express-Versand“ im Knopf', `<button class="btn add-to-cart">In den Warenkorb (Express-Versand)</button>`],
            ['Klasse checkout-Knopf mit Text „In den Warenkorb“', `<button class="btn checkout-button">In den Warenkorb</button>`],
            ['Klasse paypal-express', `<button class="btn paypal-button">In den Warenkorb</button>`],
            ['Klasse wishlist-Knopf mit Text „In den Warenkorb“', `<button class="btn wishlist-add">In den Warenkorb</button>`],
            ['Klasse compare', `<button class="btn compare-link">In den Warenkorb</button>`],
            ['Klasse sofortkauf', `<button class="btn sofortkauf">In den Warenkorb</button>`],
            ['Klasse buy-now', `<button class="btn buy-now">In den Warenkorb</button>`],
            ['ID instant-order', `<button id="instant-order" class="btn">In den Warenkorb</button>`],
        ]) await idle(`8 E-4 nicht: ${n}`, card(b))

        // E-5 (a)  Beschrifteter Knopf: der Wortlaut entscheidet, nicht die Klasse add-to-cart
        const DANGER = ['Wyczyść koszyk', 'Empty cart', 'Request quote', 'Abholen', 'Click & Collect', 'Rückruf', 'Newsletter', 'Anmelden', 'Abmelden', 'Login', 'Logout', 'Sign in',
            'Register', 'Registrieren', 'Weiter', 'Continue', 'Absenden', 'Senden', 'Submit', 'Bestätigen', 'Confirm', 'Purchase', 'Jetzt erwerben', 'Erwerben', 'Benachrichtigen',
            'Notify me', 'Zapytaj o cenę', 'Auftrag erteilen', 'Finanzierung', 'Teilen', 'Drucken', 'Download', 'Speichern', 'Beobachten', 'Notizzettel', 'Warenkorb leeren',
            'Update cart', 'Warenkorb aktualisieren', 'Gutschein einlösen', 'Rabattcode', 'Kupon', 'Zurücksetzen', 'Bearbeiten', 'Anfrage senden', 'Zaloguj', 'Wyloguj']
        for (const text of DANGER) {
            await idle(`8 E-5 nicht: „${text}“ mit Klasse add-to-cart`, card(`<button class="btn add-to-cart">${text}</button>`))
            await idle(`8 E-5 nicht: „In den Warenkorb – ${text}“`, card(`<button class="btn">In den Warenkorb – ${text}</button>`))
        }
        // Die Klasse add-to-cart allein genügt bei beschrifteten Knöpfen nicht: der Wortlaut muss selbst hinzufügen oder den Warenkorb nennen
    for (const text of ['In den Mülleimer', 'In den Schrank', 'In die Liste']) await idle(`8 E-5 nicht: „${text}“ mit Klasse add-to-cart (kein Warenkorb-Wort)`, card(`<button class="btn add-to-cart">${text}</button>`))
    for (const text of ['Warenkorb', 'Mein Warenkorb (3)', 'Basket']) await idle(`8 E-5 nicht: „${text}“ mit Klasse add-to-cart (nennt nur den Warenkorb)`, card(`<button class="btn add-to-cart">${text}</button>`))
    // Kaufen und Bestellen mit Warenkorb-Wort (jede Sperrwort-Familie einzeln, damit ein fehlendes Wort auffällt)
        for (const text of ['In den Warenkorb legen und kaufen', 'Kaufen (Warenkorb)', 'In den Warenkorb und bestellen', 'Bestellen: Warenkorb', 'Add to cart and buy', 'Dodaj do koszyka i kup',
            'Warenkorb zur Kasse', 'Add to cart and checkout', 'In den Warenkorb, Express', 'In den Warenkorb – Sofort'])
            await idle(`8 E-5 nicht: „${text}“ (Kaufen/Bestellen/Kasse)`, card(`<button class="btn add-to-cart">${text}</button>`))
        // Beschriftung ohne Warenkorb- oder Hinzufügen-Wort: die Klasse add-to-cart allein genügt nicht
        for (const text of ['Weiter', 'Senden', 'Anmelden', 'Teilen', 'Express'])
            await idle(`8 E-5 nicht: „${text}“ ohne Warenkorb-Wort (Klasse add-to-cart genügt nicht)`, card(`<button class="add-to-cart">${text}</button>`))

        // E-5 (b)  Symbolknöpfe ohne Text: Sperrwörter in den Klassen des Knopfes und seiner Kinder
        const SYMBOLS = ['empty', 'clear', 'leer', 'loesch', 'delete', 'remove', 'trash', 'minus', 'dash', 'times', 'close', 'x', 'update', 'refresh', 'reload', 'sync', 'recalc', 'save', 'login', 'logout',
            'newsletter', 'request', 'inquiry', 'anfrage', 'callback', 'pickup', 'submit', 'send', 'confirm', 'next', 'continue', 'purchase', 'finish', 'like', 'share', 'print', 'edit', 'settings',
            'apply', 'coupon', 'check', 'view', 'show', 'open', 'count', 'badge', 'total', 'info', 'reserve', 'cancel', 'zamow', 'usun', 'merken', 'favorite']
        for (const word of SYMBOLS) {
            await idle(`8 E-5 nicht: Symbolknopf class="cart-${word}"`, card(`<button class="btn cart-${word}"><i class="fa"></i></button>`))
            await idle(`8 E-5 nicht: Symbolknopf mit Kind-Symbol fa-cart-${word}`, card(`<button class="btn"><i class="fa fa-cart-${word}"></i></button>`))
        }
        await idle('8 E-5 nicht: warenkorb-loeschen', card(`<button class="warenkorb-loeschen"></button>`))
        await idle('8 E-5 nicht: svg use #cart-x', card(`<button><svg><use href="#cart-x"></use></svg></button>`))
        await pressed('8 E-5 drückt: Symbolknopf wie bei Hart (nur Warenkorb-Symbol, kein Plus)', card(`<button class="btn btn-primary product-card__addtocart btn-svg-icon gtm-add-to-cart"><svg></svg></button>`))
        await pressed('8 E-5 drückt: Symbolknopf fa-cart-plus', card(`<button class="btn"><i class="fa fa-cart-plus"></i></button>`))
        await pressed('8 E-5 drückt: Symbolknopf fa-cart-arrow-down', card(`<button class="btn"><i class="bi bi-cart-arrow-down"></i></button>`))
        // Plus-/Minus-Knöpfe mit „cart“ im Namen legen nichts hinein
        await idle('8 E-9 nicht: Plus-Knopf „cart-qty-plus“ (Symbol)', card(`<button class="cart-qty-plus"><i class="fa fa-cart"></i></button>`))
        await idle('8 E-9 nicht: Stepper „cart-stepper“ (Symbol)', card(`<button class="cart-stepper"><i class="fa fa-cart"></i></button>`))

        // E-5 (c)  Ziele von Formularen und Verweisen
        for (const goal of ['/onepage', '/newsletter/subscribe', '/login', '/account/logout', '/register', '/customer/signin', '/customer/signout', '/my-account'])
            await idle(`8 E-5 nicht: Formular ${goal} mit „In den Warenkorb“`, card(`<form action="${goal}" method=post><button type=submit>In den Warenkorb</button></form>`))
        await idle('8 E-5 nicht: Verweis /newsletter/subscribe mit „In den Warenkorb legen“', card(`<a href="/newsletter/subscribe">In den Warenkorb legen</a>`))
        await idle('8 E-5 nicht: formaction /login', card(`<form action="/cart/add"><button formaction="/login">In den Warenkorb</button></form>`))
        // Mischfälle: neben dem richtigen Knopf steht ein falscher — gedrückt wird nur der richtige
        for (const bad of ['<button class="compare">Vergleichen</button>', '<button>Anfrage senden</button>', '<button class="wish"><i class="fa fa-heart"></i></button>', '<button>Zur Kasse</button>', '<button class="add-to-cart">Newsletter</button>'])
            await pressed(`8 E-5 drückt nur den richtigen: neben ${bad.replace(/<[^>]+>/g, ' ').trim() || bad.slice(0, 30)}`,
                `<div class="product-box card"><b>W 712</b><div><button data-id=GOOD>In den Warenkorb</button>${bad.replace('<button', '<button data-id=BAD')}</div></div>`, W, 'GOOD')

        // E-3  Querverweise nur mit Etikett unmittelbar davor
        const GOOD = `<button data-id=GOOD>In den Warenkorb</button>`
        const own = [
            ['Art.-Nr.: W 712 | OE-Nr.: 0451103079', `<div class=card><div class=nr>Art.-Nr.: W 712 | OE-Nr.: 0451103079</div>${GOOD}</div>`],
            ['Art.-Nr. und OE in getrennten Spans', `<div class=card><span>Art.-Nr. W 712</span><span>OE: 0451103079</span>${GOOD}</div>`],
            ['„Ref. 1234 Ölfilter“ neben der Nummer', `<div class=card><b>W 712</b> <small>Ref. 1234 Ölfilter</small>${GOOD}</div>`],
            ['„compatible with Golf IV“ neben der Nummer', `<div class=card><b>W 712</b> <small>compatible with Golf IV</small>${GOOD}</div>`],
            ['Vergleichen-Kästchen', `<div class=card><label><input type=checkbox> Vergleichen</label><b>W 712</b>${GOOD}</div>`],
            ['Verweis „Alternativen“', `<div class=card><b>W 712</b> <a href="#">Alternativen</a>${GOOD}</div>`],
            ['„Ersatzfilter“ im Namen', `<div class=card><b>W 712</b> Ersatzfilter ${GOOD}</div>`],
            ['Herstellernummer ist ein Eigen-Etikett', `<div class=card><b>OC 99</b> <small>Herstellernummer: W 712</small>${GOOD}</div>`],
            ['Hersteller-Nr., Teilenummer, MPN, SKU, Bestellnummer', `<div class=card><div>Hersteller-Nr.: W 712</div>${GOOD}</div>`],
            ['MPN: W 712 hinter „OE: …“ im selben Block', `<div class=card><div>OE: 0451103079 MPN: W 712</div>${GOOD}</div>`],
            ['SKU: W 712 hinter Querverweis', `<div class=card><div>Cross: A 1, B 2 | SKU: W 712</div>${GOOD}</div>`],
            ['Trennstrich zwischen Etikett und Nummer', `<div class=card><div>Ref. 1234 | W 712</div>${GOOD}</div>`],
            ['anderer Block: „OE: …“ im Block davor', `<div class=card><div>OE: 0451103079</div><div>W 712</div>${GOOD}</div>`],
            ['Zeilenumbruch nach dem Etikett', `<div class=card><div>OE: 0451103079<br>W 712</div>${GOOD}</div>`],
            ['Etikett weiter als 300 Zeichen davor', `<div class=card><div><span>OE-Nr.: ${'Filter '.repeat(60)}</span> <span>W 712</span></div>${GOOD}</div>`],
        ]
        for (const [n, body] of own) await pressed(`8 E-3 drückt: ${n}`, body, W, 'GOOD')
        const foreign = ['Original: W 712', 'Nachfolger von W 712', 'Statt W 712', 'Kreuzreferenz: W 712', 'siehe W 712', 'vorher: W 712', 'Vergleichsnummern: A 1, B 2, W 712',
            'OE: W 712, 1109.AL', 'OE-Nr. W 712', 'OEM W 712', 'Originalnummer W 712', 'Vergleichsnummer: W 712', 'Vergl.-Nr. W 712', 'Referenz W 712', 'Ref.-Nr. W 712', 'Cross W 712',
            'ersetzt W 712', 'ersetzt durch W 712', 'Ersatz für W 712', 'Vorgänger: W 712', 'anstelle von W 712', 'siehe auch W 712', 'früher: W 712', 'ehemals W 712', 'alte Nummer: W 712',
            'passend für W 712', 'passend zu W 712', 'kompatibel mit W 712', 'replaces W 712', 'replaced by W 712', 'replacement for W 712', 'supersedes W 712', 'see also W 712', 'formerly W 712',
            'previous W 712', 'compatible with W 712', 'equivalent to W 712', 'Alternative zu W 712', 'interchange W 712', 'zamiennik W 712', 'odpowiednik W 712', 'zastępuje W 712',
            'zamiast W 712', 'nr OE: W 712', 'numer oryginalny W 712', 'numery porównawcze: A 1, W 712', 'pasuje do W 712', 'Querverweis: Ölfilter; Luftfilter; W 712',
            'Suchergebnis für W 712', 'Treffer für W 712', 'Search results for W 712']
        for (const text of foreign) await idle(`8 E-3 nicht: fremde Karte „${text.slice(0, 50)}“`, `<div class=card><b>OC 99</b> <small>${text}</small>${GOOD}</div>`, W, 'not_found')
        // Aufzählung hinter dem Etikett, knapp unter 300 Zeichen: gehört noch dazu (die Nummer steht in einem eigenen Element)
        await idle('8 E-3 nicht: Aufzählung hinter „OE:“, 140 Zeichen weit', `<div class=card><b>OC 99</b> <small><span>OE: ${'Filter '.repeat(20)}</span> <span>W 712</span></small>${GOOD}</div>`, W, 'not_found')

        // E-3b  Das Etikett steht nicht im selben Block wie die Nummer: Aufbau der Seite (Definitionsliste, Tabelle, Blöcke nebeneinander, Aufzählung)
        const ITEM = inner => `<div class=card><h3>MAHLE Ölfilter OC 99</h3>${inner}${GOOD}</div>`
        const MAIN = inner => `<div class=card><h3>MANN-FILTER Ölfilter</h3>${inner}${GOOD}</div>`
        const crossAufbau = [
            // die Fälle der eigenen Probe des Auftraggebers (quer.mjs)
            ['Definitionsliste: Vergleichsnummer', ITEM(`<dl><dt>Vergleichsnummer</dt><dd>W 712</dd></dl>`)],
            ['Zeilenkopf th: OE-Nummer', ITEM(`<table><tr><th>OE-Nummer</th><td>W 712</td></tr></table>`)],
            ['zwei div-Blöcke Etikett/Wert', ITEM(`<div class="row"><div class="label">Vergleichsnr.</div><div class="value">W 712</div></div>`)],
            ['zwei div-Blöcke mit display:flex', ITEM(`<div style="display:flex"><div>Ersetzt</div><div>W 712</div></div>`)],
            ['Spaltenkopf Vergleichsnr.', `<table><thead><tr><th>Artikelnr.</th><th>Vergleichsnr.</th><th></th></tr></thead><tbody><tr><td>OC 99</td><td>W 712</td><td>${GOOD}</td></tr></tbody></table>`],
            ['Zelle mit data-label OE-Nummer', `<table><tbody><tr><td data-label="Artikelnr.">OC 99</td><td data-label="OE-Nummer">W 712</td><td>${GOOD}</td></tr></tbody></table>`],
            ['Listenpunkt strong als Etikett', ITEM(`<ul><li><strong>Vergleichsnummern</strong></li><li>W 712</li></ul>`)],
            ['Überschrift h4 vor Aufzählung', ITEM(`<h4>Vergleichsnummern</h4><ul><li>W 712</li><li>OP 551</li></ul>`)],
            // Shopsysteme
            ['Shopware 6 Eigenschaftstabelle', ITEM(`<table class="product-detail-properties-table table table-sm"><tbody><tr class="properties-row"><th class="properties-label">OE-Nummer:</th><td class="properties-value">W 712</td></tr></tbody></table>`)],
            ['Shopware 6, zweite Zeile', ITEM(`<table class="product-detail-properties-table"><tbody><tr><th class="properties-label">Hersteller:</th><td class="properties-value">MAHLE</td></tr><tr><th class="properties-label">Vergleichsnummer:</th><td class="properties-value">OP 551, W 712</td></tr></tbody></table>`)],
            ['WooCommerce Attributtabelle', ITEM(`<table class="woocommerce-product-attributes shop_attributes"><tbody><tr class="woocommerce-product-attributes-item"><th class="woocommerce-product-attributes-item__label">Vergleichsnummer</th><td class="woocommerce-product-attributes-item__value"><p>W 712</p></td></tr></tbody></table>`)],
            ['WooCommerce, Wert in Absatz hinter OE-Referenz', ITEM(`<table class="woocommerce-product-attributes"><tr><th class="woocommerce-product-attributes-item__label">OE-Referenz</th><td class="woocommerce-product-attributes-item__value"><p>W 712</p></td></tr></table>`)],
            ['JTL Merkmale (dl), zweiter Eintrag', ITEM(`<dl class="attr-characteristic"><dt>Herstellernummer</dt><dd>OC 99</dd><dt>Vergleichsnummern</dt><dd>W 712, OP 551</dd></dl>`)],
            ['JTL: mehrere dd unter einem dt', ITEM(`<dl><dt>OE-Nummern</dt><dd>0451 103 079</dd><dd>OP 551</dd><dd>W 712</dd></dl>`)],
            ['Gambio: Etikett und Wert als div', ITEM(`<div class="gm-property"><div class="gm-name">Vergleichsnummer:</div><div class="gm-value">W 712</div></div>`)],
            ['OXID: strong, Zeilenumbruch, Wert', ITEM(`<div class="list-group-item"><strong>OE-Nr.</strong><br>W 712</div>`)],
            ['OXID: Schlüsselzelle td', ITEM(`<table class="table"><tr><td class="key">Vergleichsnummer</td><td>W 712</td></tr></table>`)],
            ['Kachel: Etikett OE in eigenem Block', `<div class=tile><div class=tile-title>MAHLE OC 99</div><div class=tile-lbl>OE</div><div class=tile-val>W 712</div>${GOOD}</div>`],
            ['Listenansicht: Spaltenkopf OE-Nr. (vierte Spalte)', `<table><thead><tr><th>Hersteller</th><th>Artikelnr.</th><th>OE-Nr.</th><th>Preis</th><th></th></tr></thead><tbody><tr><td>MAHLE</td><td>OC 99</td><td>W 712</td><td>5,90 EUR</td><td>${GOOD}</td></tr></tbody></table>`],
            ['Spaltenkopf mit colspan 2', `<table><thead><tr><th>Artikelnr.</th><th colspan=2>Vergleichsnummern</th><th></th></tr></thead><tbody><tr><td>OC 99</td><td>OP 551</td><td>W 712</td><td>${GOOD}</td></tr></tbody></table>`],
            ['Zelle mit colspan davor, Spalte danach', `<table><thead><tr><th>Hersteller</th><th>Artikelnr.</th><th>OE</th><th></th></tr></thead><tbody><tr><td colspan=2>MAHLE OC 99</td><td>W 712</td><td>${GOOD}</td></tr></tbody></table>`],
            ['Spaltenkopf in erster Zeile ohne thead', `<table><tr><th>Artikelnr.</th><th>Vergleichsnummer</th><th></th></tr><tr><td>OC 99</td><td>W 712</td><td>${GOOD}</td></tr></table>`],
            ['Tabellenkopf in zwei Zeilen (obere Zeile gruppiert)', `<table><thead><tr><th colspan=2>Vergleichsnummern</th><th></th></tr><tr><th>Nr. 1</th><th>Nr. 2</th><th></th></tr></thead><tbody><tr><td>OP 551</td><td>W 712</td><td>${GOOD}</td></tr></tbody></table>`],
            ['ARIA-Tabelle (role=grid, columnheader)', `<div role=grid><div role=row><div role=columnheader>Vergleichsnr.</div><div role=columnheader>Art.-Nr.</div><div role=columnheader></div></div><div role=row><div role=gridcell>W 712</div><div role=gridcell>OC 99</div><div role=gridcell>${GOOD}</div></div></div>`],
            ['Zelle mit data-title', `<table><tr><td data-title="Vergleichsnummer">W 712</td><td>${GOOD}</td></tr></table>`],
            ['Zelle mit data-th', `<table><tr><td data-th="OE-Nr.">W 712</td><td>${GOOD}</td></tr></table>`],
            ['Zelle mit data-column', `<table><tr><td data-column="Vergleichsnummer">W 712</td><td>${GOOD}</td></tr></table>`],
            ['Zelle mit data-name', `<table><tr><td data-name="OE-Nummer">W 712</td><td>${GOOD}</td></tr></table>`],
            ['Zelle mit aria-label', `<table><tr><td aria-label="OE-Nummer">W 712</td><td>${GOOD}</td></tr></table>`],
            ['Zelle mit data-label, Wert in Absatz in der Zelle', `<table><tr><td data-label="Vergleichsnr."><p>W 712</p></td><td>${GOOD}</td></tr></table>`],
            ['Akkordeon: Knopf „Vergleichsnummern“ mit Feld darunter', ITEM(`<button class=accordion type=button>Vergleichsnummern</button><div class=panel><p>W 712</p></div>`)],
            ['Akkordeon: details/summary', ITEM(`<details open><summary>Vergleichsnummern</summary><div><p>W 712</p></div></details>`)],
            ['Etikett in Großbuchstaben', ITEM(`<dl><dt>VERGLEICHSNUMMER</dt><dd>W 712</dd></dl>`)],
            ['Etikett mit Doppelpunkt in eigenem Block', ITEM(`<div>OE-Nr.:</div><div>W 712</div>`)],
            ['Etikett mit Doppelpunkt und Leerzeichen', ITEM(`<div>Vergleichsnummer :</div><div>W 712</div>`)],
            ['englisch: Cross reference', ITEM(`<dl><dt>Cross reference</dt><dd>W 712</dd></dl>`)],
            ['englisch: OEM numbers', ITEM(`<dl><dt>OEM numbers</dt><dd>W 712</dd></dl>`)],
            ['englisch: Interchange', ITEM(`<div>Interchange</div><div>W 712</div>`)],
            ['englisch: Replaces', ITEM(`<div>Replaces</div><div>W 712</div>`)],
            ['polnisch: Zamienniki', ITEM(`<dl><dt>Zamienniki</dt><dd>W 712</dd></dl>`)],
            ['polnisch: Numer OE', ITEM(`<dl><dt>Numer OE</dt><dd>W 712</dd></dl>`)],
            ['polnisch: Odpowiedniki', ITEM(`<table><tr><th>Odpowiedniki</th><td>W 712</td></tr></table>`)],
            ['polnisch: Numery porównawcze', ITEM(`<div>Numery porównawcze:</div><div>W 712</div>`)],
            ['Aufzählung mit li, Etikett als erster Punkt, Wert an dritter Stelle', ITEM(`<ul><li>Vergleichsnummern</li><li>OP 551</li><li>0451 103 079</li><li>W 712</li></ul>`)],
            ['Aufzählung mit div, Etikett als erstes div', ITEM(`<div><div class=lbl>Vergleichsnummern</div><div class=v>OP 551</div><div class=v>W 712</div></div>`)],
            ['Überschrift vor Aufzählung, Nummer an zweiter Stelle', ITEM(`<h4>OE-Nummern</h4><ul><li>0451 103 079</li><li>W 712</li></ul>`)],
            ['Absatz „Passend für:“ vor der Nummer', ITEM(`<p>Passend für:</p><p>W 712</p>`)],
            ['Etikett „Weitere Vergleichsnummern“', ITEM(`<dl><dt>Weitere Vergleichsnummern</dt><dd>W 712</dd></dl>`)],
            ['Etikett mit Klammer „Vergleichsnummern (OE)“', ITEM(`<dl><dt>Vergleichsnummern (OE)</dt><dd>W 712</dd></dl>`)],
            ['Etikett beider Arten „Art.-Nr. / OE-Nr.“ im Spaltenkopf: im Zweifel nicht', `<table><thead><tr><th>Art.-Nr. / OE-Nr.</th><th></th></tr></thead><tbody><tr><td>W 712</td><td>${GOOD}</td></tr></tbody></table>`],
            ['Etikett in der Zelle schlägt den Spaltenkopf (Kopf Artikelnr., Zelle „Vergleichsnr.“)', `<table><thead><tr><th>Artikelnr.</th><th></th></tr></thead><tbody><tr><td><div>Vergleichsnr.</div><div>W 712</div></td><td>${GOOD}</td></tr></tbody></table>`],
            ['mehrere lange dd unter einem dt', ITEM(`<dl><dt>OE-Nummern</dt><dd>0451 103 079 Bosch Ölfilter Kennzeichen lang</dd><dd>W 712 Mann-Filter Ölfilter Kennzeichen</dd></dl>`)],
            ['Etikett erst im selben Block, dann dieselbe Nummer erneut: zwei Vorkommen in einem Text, beide Querverweis', ITEM(`<p>Vergleichsnummer W 712, OE-Nummer W 712</p>`)],
            ['Zeilenkopf als td mit ganzem Text Etikett, mehrere Zellen', ITEM(`<table><tr><td>Vergleichsnr.</td><td>OP 551</td><td>W 712</td></tr></table>`)],
        ]
        for (const [n, body] of crossAufbau) await idle(`8 E-3b nicht: ${n}`, body, W, 'not_found')

        const ownAufbau = [
            ['dt/dd Artikelnummer', MAIN(`<dl><dt>Artikelnummer</dt><dd>W 712</dd></dl>`)],
            ['th/td Hersteller-Nr.', MAIN(`<table><tr><th>Hersteller-Nr.</th><td>W 712</td></tr></table>`)],
            ['zwei div: SKU', MAIN(`<div class=row><div>SKU</div><div>W 712</div></div>`)],
            ['Spaltenkopf Artikelnr.', `<table><thead><tr><th>Hersteller</th><th>Artikelnr.</th><th></th></tr></thead><tbody><tr><td>MANN</td><td>W 712</td><td>${GOOD}</td></tr></tbody></table>`],
            ['Spaltenkopf MPN', `<table><thead><tr><th>MPN</th><th>OE-Nr.</th><th></th></tr></thead><tbody><tr><td>W 712</td><td>0451 103 079</td><td>${GOOD}</td></tr></tbody></table>`],
            ['Zelle mit data-label Artikelnr.', `<table><tr><td data-label="Artikelnr.">W 712</td><td data-label="OE-Nummer">0451 103 079</td><td>${GOOD}</td></tr></table>`],
            ['Zelle mit data-label SKU', `<table><tr><td data-label="SKU">W 712</td><td>${GOOD}</td></tr></table>`],
            ['Zelle mit data-label Hersteller-Nr.', `<table><tr><td data-label="Hersteller-Nr.">W 712</td><td>${GOOD}</td></tr></table>`],
            ['Listenpunkte: Etikett Artikelnummer', MAIN(`<ul><li><strong>Artikelnummer</strong></li><li>W 712</li></ul>`)],
            ['Überschrift Artikelnummer vor Aufzählung', MAIN(`<h4>Artikelnummer</h4><ul><li>W 712</li></ul>`)],
            ['Nummer ohne jedes Etikett (zwei Blöcke)', MAIN(`<div>MANN-FILTER</div><div>W 712</div>`)],
            ['Nummer ohne Etikett in Tabelle ohne Kopf', `<table><tr><td>MANN-FILTER</td><td>W 712</td><td>${GOOD}</td></tr></table>`],
            ['Tabellenkopf ohne Etikettwort (Nr., Bezeichnung)', `<table><thead><tr><th>Nr.</th><th>Bezeichnung</th><th></th></tr></thead><tbody><tr><td>W 712</td><td>Ölfilter</td><td>${GOOD}</td></tr></tbody></table>`],
            ['Nummer im Titel und zusätzlich als Vergleichsnummer (Definitionsliste)', `<div class=card><h3>MANN-FILTER W 712</h3><dl><dt>Vergleichsnummer</dt><dd>W 712</dd></dl>${GOOD}</div>`],
            ['Nummer im Titel und zusätzlich als OE-Nummer (Tabelle)', `<div class=card><h3>MANN-FILTER W 712</h3><table><tr><th>OE-Nummer</th><td>W 712</td></tr></table>${GOOD}</div>`],
            ['OE-Liste ohne die gesuchte Nummer, Teil trägt sie als Artikelnummer', MAIN(`<dl><dt>Artikelnummer</dt><dd>W 712</dd><dt>OE-Nummern</dt><dd>0451 103 079</dd><dd>OP 551</dd></dl>`)],
            ['Eigen-Etikett nach Querverweis-Etikett (nächstes dt gilt)', MAIN(`<dl><dt>OE-Nummer</dt><dd>0451 103 079</dd><dt>Artikelnummer</dt><dd>W 712</dd></dl>`)],
            ['englisch: Part number', MAIN(`<dl><dt>Part number</dt><dd>W 712</dd></dl>`)],
            ['englisch: Manufacturer part number', MAIN(`<dl><dt>Manufacturer part number</dt><dd>W 712</dd></dl>`)],
            ['englisch: MPN', MAIN(`<div>MPN:</div><div>W 712</div>`)],
            ['polnisch: Numer katalogowy', MAIN(`<dl><dt>Numer katalogowy</dt><dd>W 712</dd></dl>`)],
            ['Großbuchstaben: ARTIKELNUMMER', MAIN(`<dl><dt>ARTIKELNUMMER</dt><dd>W 712</dd></dl>`)],
            ['Hersteller-Artikelnummer', MAIN(`<dl><dt>Hersteller-Artikelnummer</dt><dd>W 712</dd></dl>`)],
            ['WooCommerce Attributtabelle: Artikelnummer', MAIN(`<table class="woocommerce-product-attributes"><tr><th class="woocommerce-product-attributes-item__label">Artikelnummer</th><td class="woocommerce-product-attributes-item__value"><p>W 712</p></td></tr></table>`)],
            ['Shopware 6 Eigenschaftstabelle: Herstellernummer', MAIN(`<table class="product-detail-properties-table"><tr><th class="properties-label">Herstellernummer:</th><td class="properties-value">W 712</td></tr></table>`)],
            ['Spaltenkopf Art.-Nr. mit colspan davor', `<table><thead><tr><th>A</th><th>B</th><th>Art.-Nr.</th><th></th></tr></thead><tbody><tr><td colspan=2>MANN</td><td>W 712</td><td>${GOOD}</td></tr></tbody></table>`],
            ['Spaltenkopf OE, Nummer steht in der Artikelnr.-Spalte', `<table><thead><tr><th>OE</th><th>Artikelnr.</th><th></th></tr></thead><tbody><tr><td>0451 103 079</td><td>W 712</td><td>${GOOD}</td></tr></tbody></table>`],
            ['„Previous“ davor ist kein Etikett', MAIN(`<div>Previous</div><div>W 712</div>`)],
            ['Überschrift „Suchergebnisse“ vor der Trefferkarte', `<h2>Suchergebnisse</h2><div class=card><h3>MANN-FILTER W 712</h3>${GOOD}</div>`],
            ['Überschrift „Treffer“ vor der Trefferkarte', `<h2>Treffer</h2><div class=card><h3>MANN-FILTER W 712</h3>${GOOD}</div>`],
            ['Etikett in der Zelle schlägt den Spaltenkopf (Kopf Vergleichsnr., Zelle „Artikelnr.“)', `<table><thead><tr><th>Vergleichsnr.</th><th></th></tr></thead><tbody><tr><td><div>Artikelnr.</div><div>W 712</div></td><td>${GOOD}</td></tr></tbody></table>`],
            ['Aufzählung von Werten ohne Etikett', MAIN(`<ul><li>MANN</li><li>Ölfilter</li><li>W 712</li></ul>`)],
            ['Aufzählung: Wert hinter Eigen-Etikett-Block', MAIN(`<div>Art.-Nr.: 123</div><div>W 712</div>`)],
            ['Etikett der Vorkarte (Akkordeon ohne Inhalt) gehört nicht zu dieser Karte', `<div class=card><h3>X OC 1</h3><button data-id=BAD>In den Warenkorb</button><h4>Vergleichsnummern</h4></div><div class=card><h3>MANN-FILTER W 712</h3>${GOOD}</div>`],
        ]
        for (const [n, body] of ownAufbau) await pressed(`8 E-3b drückt: ${n}`, body, W, 'GOOD')
        // Eine Trefferzeile zählt, sobald sie mindestens ein eigenes Vorkommen hat
        await pressed('8 E-3b drückt: zwei Vorkommen, erstes Querverweis, zweites Titel', `<div class=card><dl><dt>Vergleichsnummer</dt><dd>W 712</dd></dl><h3>MANN-FILTER W 712</h3>${GOOD}</div>`, W, 'GOOD')
        await pressed('8 E-3b drückt: ein Text, erstes Vorkommen ohne Etikett, zweites mit Etikett', `<div class=card><p>MANN-FILTER W 712 – Vergleichsnummer W 712</p>${GOOD}</div>`, W, 'GOOD')
        await idle('8 E-3b nicht: zwei Vorkommen, beide Querverweis', ITEM(`<dl><dt>Vergleichsnummer</dt><dd>W 712</dd><dt>OE-Nummer</dt><dd>W 712</dd></dl>`), W, 'not_found')
        // Zwei Trefferkarten: nur die mit eigener Nummer wird gedrückt
        await pressed('8 E-3b drückt: von zwei Karten nur die mit eigener Nummer', `<div class=card><h3>MAHLE OC 99</h3><dl><dt>Vergleichsnummer</dt><dd>W 712</dd></dl><button data-id=BAD>In den Warenkorb</button></div><div class=card><h3>MANN-FILTER W 712</h3>${GOOD}</div>`, W, 'GOOD')
        // Laufzeit: 2000 Trefferzeilen, in jeder die Nummer als Vergleichsnummer in einer Definitionsliste und in einer Tabelle
        {
            const rows = Array.from({ length: 2000 }, (_, i) => `<tr><td>MAHLE OC ${i}</td><td><dl><dt>Vergleichsnummer</dt><dd>W 712</dd></dl></td><td data-label="OE-Nummer">W 712</td><td><button>In den Warenkorb</button></td></tr>`).join('')
            html = '<!doctype html><meta charset=utf-8><body style="margin:8px"><table><tbody>' + rows + '</tbody></table>'
            await shared.goto(BASE + '/x', { waitUntil: 'domcontentloaded' })
            const t0 = Date.now()
            const res = await shared.evaluate(`${pilot}; oserpPilot('cart', ${JSON.stringify({ ...W, probe: true })})`)
            const ms = Date.now() - t0
            ok8(`8 E-3b Laufzeit: 2000 Zeilen mit Querverweisen in ${ms} ms (unter 2000)`, res?.status === 'not_found' && ms < 2000, { res, ms })
        }
        if (process.env.PILOT_ONLY === '3b') {
            console.log(`\n${cases.length} Fälle, ${failed ? failed + ' gescheitert' : 'alle in Ordnung'}`)
            await browser.close()
            process.exit(failed ? 1 : 0)
        }

        // E-10 (c)  Menge nur als ganze Zahl ab 1: nichts runden, nichts drücken
        for (const qty of [0, -1, 2.5, 0.5, 'abc', null, 1e21])
            for (const [n, b] of [['ohne Mengenfeld', GOOD], ['mit Mengenfeld', `<input type=number name=qty value=1>${GOOD}`]])
                await idle(`8 E-10 nicht: Menge ${JSON.stringify(qty)} (${n})`, `<div class=card><b>W 712</b>${b}</div>`, { number: 'W712', qty }, 'quantity')
        await pressed('8 E-10 drückt: ganze Menge 3 mit Feld', `<div class=card><b>W 712</b><input type=number name=qty value=1>${GOOD}</div>`, { number: 'W712', qty: 3 }, 'GOOD')

        // E-1  Aktion submit: nur der Knopf der Suche
        const field = `<input type=search name=q placeholder="Artikelnummer" style="width:300px">`
        const submits = [
            ['„Zur Kasse“ im Großelternelement, ohne Formular', `<div class=top><div class=s>${field}</div><button data-id=KASSE>Zur Kasse</button></div>`, []],
            ['„Warenkorb leeren“ als erster Knopf im Formular', `<form>${field}<button type=button data-id=LEEREN>Warenkorb leeren</button></form>`, []],
            ['„Anmelden“ als einziger Knopf', `<form>${field}<button type=button data-id=LOGIN>Anmelden</button></form>`, []],
            ['„Anmelden“ als Absendeknopf im Anmeldeformular mit Passwortfeld', `<form action="/anmeldung">${field}<input type=password name=pw><button type=submit data-id=LOGIN>Weiter</button></form>`, []],
            ['unbeschrifteter Absendeknopf im Anmeldeformular mit Passwortfeld', `<form role=search>${field}<input type=password name=pw><button type=submit data-id=LOGIN style="width:30px;height:24px"></button></form>`, []],
            ['Knopf in einem Warenkorb-Bereich', `<div class="mini-cart"><form>${field}<button type=submit data-id=SUCHE>Suchen</button></form></div>`, []],
            ['Knopf „Newsletter“ mit Such-Klasse', `<form>${field}<button type=submit class="search-newsletter" data-id=NL>Newsletter abonnieren</button></form>`, []],
            ['zwei Textfelder, unbeschrifteter Absendeknopf, kein Such-Zeichen am Formular', `<form action="/x">${field}<input type=text name=ort><button type=submit data-id=OK style="width:30px;height:24px"></button></form>`, []],
            ['„Warenkorb leeren“ als Absendeknopf eines Formulars mit einem Textfeld', `<form>${field}<button type=submit data-id=LEEREN>Warenkorb leeren</button></form>`, []],
        ['„Zur Kasse“ als Absendeknopf eines Formulars mit einem Textfeld', `<form>${field}<button type=submit data-id=KASSE>Zur Kasse</button></form>`, []],
        ['„Anmelden“ als Absendeknopf eines Formulars mit einem Textfeld', `<form>${field}<button type=submit data-id=LOGIN>Anmelden</button></form>`, []],
        ['„Suchverlauf löschen“ trägt ein Such-Zeichen, löscht aber', `<form>${field}<button type=button data-id=DEL>Suchverlauf löschen</button></form>`, []],
        ['„Suche abonnieren (Newsletter)“ trägt ein Such-Zeichen, ist aber ein Newsletter', `<form>${field}<button type=button data-id=NL>Suche als Newsletter abonnieren</button></form>`, []],
        ['Knopf zur Kasse, dahinter „Suchen“: nur Suchen', `<form>${field}<button type=button data-id=KASSE>Zur Kasse</button><button type=submit data-id=SUCHE>Suchen</button></form>`, ['SUCHE']],
            ['„Warenkorb leeren“, dahinter „Suchen“: nur Suchen', `<form>${field}<button type=button data-id=LEEREN>Warenkorb leeren</button><button type=submit data-id=SUCHE>Suchen</button></form>`, ['SUCHE']],
            ['Lupe-Knopf neben dem Feld ohne Formular', `<div class=top><div class=s>${field}</div><button data-id=LUPE aria-label="Lupe" style="width:30px;height:24px"><i class="fa fa-search"></i></button></div>`, ['LUPE']],
            ['Symbolknopf mit Klasse search-btn im Formular', `<form>${field}<button type=button class="search-btn" data-id=SUCHE style="width:30px;height:24px"></button></form>`, ['SUCHE']],
            ['Suchformular (role=search) mit unbeschriftetem Absendeknopf', `<form role=search>${field}<button type=submit data-id=SUBMIT style="width:30px;height:24px"></button></form>`, ['SUBMIT']],
            ['Suchformular (action /suche) mit unbeschriftetem Absendeknopf', `<form action="/suche">${field}<input type=text name=ort><button type=submit data-id=SUBMIT style="width:30px;height:24px"></button></form>`, ['SUBMIT']],
            ['genau ein Textfeld, unbeschrifteter Absendeknopf', `<form action="/x">${field}<button type=submit data-id=SUBMIT style="width:30px;height:24px"></button></form>`, ['SUBMIT']],
        ]
        for (const [n, body, want] of submits) { const r = await quick(body, 'submit'); ok8(`8 E-1 submit: ${n}`, JSON.stringify(r.clicks) === JSON.stringify(want) && r.res === !!want.length, r) }

        // E-7  cart_link: nur ein Verweis, der sicher die Warenkorb-Seite ist (ein GET darf nichts leeren)
        const links = async (n, body, want) => { const r = await quick(`<header>${body}</header>`, 'cart_link'); ok8(`8 E-7 cart_link: ${n}`, r.res?.href === (want ? BASE + want : ''), r.res) }
        for (const [n, body, want] of [
            ['/checkout/cart (Shopware, Magento)', '<a href="/checkout/cart/">Warenkorb</a>', '/checkout/cart/'],
            ['…/Basket (Hart)', '<a href="/korb/Basket"><i class="lnr lnr-cart"></i> 0 Korb</a>', '/korb/Basket'],
            ['leeren-Verweis vor dem Warenkorb-Verweis', '<a href="/cart/?empty-cart=yes">Warenkorb leeren</a><a href="/cart/">Warenkorb</a>', '/cart/'],
            ['/warenkorb/loeschen vor /warenkorb', '<a href="/warenkorb/loeschen">Warenkorb löschen</a><a href="/warenkorb">Warenkorb</a>', '/warenkorb'],
            ['/koszyk/wyczysc vor /koszyk', '<a href="/koszyk/wyczysc">Wyczyść koszyk</a><a href="/koszyk">Koszyk</a>', '/koszyk'],
            ['/cart/empty vor /cart', '<a href="/cart/empty">Empty cart</a><a href="/cart">Cart</a>', '/cart'],
            ['/cart/reset vor /cart', '<a href="/cart/reset">Reset</a><a href="/cart">Cart</a>', '/cart'],
            ['/cart/checkout vor /cart', '<a href="/cart/checkout">Checkout</a><a href="/cart">Cart</a>', '/cart'],
            ['/Basket/Clear vor /Basket', '<a href="/Basket/Clear">Leeren</a><a href="/Basket">Korb</a>', '/Basket'],
            ['/cart/show', '<a href="/cart/show">Warenkorb</a>', '/cart/show'],
            ['/cart/index.php', '<a href="/cart/index.php">Warenkorb</a>', '/cart/index.php'],
            ['/warenkorb.html', '<a href="/warenkorb.html">Warenkorb</a>', '/warenkorb.html'],
            ['/cart/?lang=de', '<a href="/cart/?lang=de">Warenkorb</a>', '/cart/?lang=de'],
            ['/einkaufswagen/anzeigen', '<a href="/einkaufswagen/anzeigen">Einkaufswagen</a>', '/einkaufswagen/anzeigen'],
            ['nur ein leeren-Verweis: keiner', '<a href="/cart/?empty-cart=yes">Warenkorb leeren</a>', ''],
            ['nur /warenkorb/loeschen: keiner', '<a href="/warenkorb/loeschen">Warenkorb</a>', ''],
            ['nur /koszyk/wyczysc: keiner', '<a href="/koszyk/wyczysc">Koszyk</a>', ''],
            ['nur /cart/empty: keiner', '<a href="/cart/empty">Cart</a>', ''],
            ['nur /cart/reset: keiner', '<a href="/cart/reset">Cart</a>', ''],
            ['/cart?action=logout: keiner', '<a href="/cart?action=logout">x</a>', ''],
            ['Query-Schlüssel action=view: keiner', '<a href="/cart?action=view">Warenkorb</a>', ''],
            ['Query-Schlüssel do, cmd, task: keiner', '<a href="/cart?do=show">Warenkorb</a><a href="/cart?cmd=x">Warenkorb</a><a href="/cart?task=view">Warenkorb</a>', ''],
            ['/warenkorb/bestellen: keiner', '<a href="/warenkorb/bestellen">x</a>', ''],
            ['/cart/add?id=5: keiner', '<a href="/cart/add?id=5">Cart</a>', ''],
            ['/cart/remove/5: keiner', '<a href="/cart/remove/5">Cart</a>', ''],
            ['/cart?remove=5 (Wert im Query-Schlüssel): keiner', '<a href="/cart?remove=5">Cart</a>', ''],
            ['/cart?x=delete (Wert): keiner', '<a href="/cart?x=delete">Cart</a>', ''],
            ['/cart/confirm, /cart/finish, /cart/place, /cart/submit, /cart/pay: keiner', '<a href="/cart/confirm">c</a><a href="/cart/finish">c</a><a href="/cart/place">c</a><a href="/cart/submit">c</a><a href="/cart/pay">c</a>', ''],
            ['/cart/order: keiner', '<a href="/cart/order">c</a>', ''],
            ['/Warenkorb/Abmelden: keiner', '<a href="/Warenkorb/Abmelden">c</a>', ''],
            ['Pfad endet nicht auf Warenkorb (/cart/items): keiner', '<a href="/cart/items">Warenkorb</a>', ''],
            ['Text „Warenkorb leeren“ auf /cart: keiner', '<a href="/cart">Warenkorb leeren</a>', ''],
            ['Text „Zur Kasse“ auf /cart: keiner', '<a href="/cart">Zur Kasse</a>', ''],
            ['fremder Host: keiner', '<a href="http://shop.example.invalid/cart">Warenkorb</a>', ''],
            ['Klasse cart, Pfad /p/5 (kein Warenkorb-Pfad): keiner', '<a class="cart-link" href="/p/5">Warenkorb</a>', ''],
        ]) await links(n, body, want)

        // E-6  cart_has: Widget-Bausteine sind lesbar, Empfehlungsbereiche nicht; mildere Regel neben der Nummer
        const has = async (n, body, numbers, want) => { const r = await quick(`<h1>Warenkorb</h1>${body}`, 'cart_has', { numbers }); ok8(`8 E-6 cart_has: ${n}`, JSON.stringify(r.res?.found) === JSON.stringify(want), r.res?.found) }
        await has('elementor-widget-container ist lesbar', `<div class="elementor-widget-container"><table><tr><td>W 712</td><td>2</td></tr></table></div>`, ['W 712'], [true])
        await has('carouselCart ist lesbar', `<div id="carouselCart" class="carousel slide"><table><tr><td>W 712</td></tr></table></div>`, ['W 712'], [true])
        await has('swiper-slide, slider, widget, passend, alternativ, ersatz allein schliessen nichts aus', `<div class="swiper-slide slider widget passend alternativ ersatz"><p>W 712</p></div>`, ['W 712'], [true])
        await has('cart-accessories bleibt ausgeschlossen', `<div class="cart-accessories"><p>W 712</p></div>`, ['W 712'], [false])
        await has('related-products, cross-sell, upsell, recently-viewed, similar bleiben ausgeschlossen', ['related-products', 'cross-sell', 'upsell-box', 'recently-viewed', 'similar-items', 'zubehoer-liste', 'recommendedItems']
            .map(c => `<div class="${c}"><p>W 712</p></div>`).join(''), ['W 712'], [false])
        for (const [text, number, want, n] of [
            ['2 x MANN-FILTER W 712 12,99 €', 'W 712', true, 'Menge und Preis daneben'], ['Pos. 1 W 712', 'W 712', true, 'Position davor'], ['Menge: 2 x W 712', 'W 712', true, 'Menge davor'],
            ['W 712 2 Stk', 'W 712', true, 'Menge dahinter'], ['W 712 1', 'W 712', true, 'Ziffer dahinter'], ['Art.-Nr. 100999 In den Warenkorb', '100999', true, 'Nummer vor einem Knopf-Text'],
            ['W 712/95', 'W 712', false, 'Schrägstrich mit weiteren Zeichen'], ['W 712-95', 'W 712', false, 'Bindestrich mit weiteren Zeichen'], ['W 7120', 'W 712', false, 'angehängte Ziffer'],
            ['HW 712', 'W 712', false, 'angehängter Buchstabe davor'], ['1K0 615 301 AA', '1K0615301', false, 'abgesetztes Kürzel ist Fortsetzung'], ['1K0 615 301 AA', '1K0615301AA', true, 'ganze Nummer mit Kürzel'],
            ['1K0 615 301', '1K0615301', true, 'ohne Kürzel'], ['W 712 AB', 'W 712', false, 'Kürzel aus zwei Grossbuchstaben'],
        ]) await has(`${text} (${n})`, `<p>${text}</p>`, [number], [want])

        // E-8  Der Fingerabdruck trägt die Werte der sichtbaren Mengenfelder
        const markOf8 = async body => (await quick(`<h1>Warenkorb</h1>${body}`, 'cart_has', { numbers: ['W 712'] })).res?.mark
        const qty1 = await markOf8('<table><tr><td>W 712</td><td><input type=number value=1></td></tr></table>')
        const qty2 = await markOf8('<table><tr><td>W 712</td><td><input type=number value=2></td></tr></table>')
        const qty1b = await markOf8('<table><tr><td>W 712</td><td><input type=number value=1></td></tr></table>')
        ok8('8 E-8 mark: Menge 1 → 2 ändert den Fingerabdruck, gleiche Seite nicht', !!qty1 && qty1 !== qty2 && qty1 === qty1b, [qty1, qty2, qty1b])

        // ══ 9  Fünfte Runde ══
        // P2  Symbolknopf: braucht einen positiven Beleg (Warenkorb-Wort allein neben einem Sperrwort genügt nicht)
        const SYM = (attrs, inner = 'x') => `<div class=card><b>W 712</b><button data-id=SYM ${attrs}>${inner}</button></div>`
        for (const [n, attrs, inner] of [
            ['aria-label „Warenkorb Menge verkleinern“', 'class="cart-btn" aria-label="Warenkorb Menge verkleinern"', 'v'],
            ['Klasse cart-item-up, aria-label „Menge erhöhen“', 'class="cart-item-up" aria-label="Menge erhöhen"', '+'],
            ['Klasse cart-less, aria-label „Weniger“', 'class="cart-less" aria-label="Weniger"', '-'],
            ['Klasse cart-item-down, aria-label „Menge verringern“', 'class="cart-item-down" aria-label="Menge verringern"', '−'],
            ['Klasse cart-more, title „Mehr“', 'class="cart-more" title="Mehr"', '+'],
            ['aria-label „Aus Warenkorb streichen“', 'class="cart-btn" aria-label="Aus Warenkorb streichen"'],
            ['aria-label „Warenkorb exportieren“', 'class="cart-btn" aria-label="Warenkorb exportieren"'],
            ['aria-label „Warenkorb wechseln“', 'class="cart-btn" aria-label="Warenkorb wechseln"'],
            ['aria-label „Warenkorb Vorschau“', 'class="cart-btn" aria-label="Warenkorb Vorschau"'],
            ['aria-label „Warenkorb als PDF“', 'class="cart-btn" aria-label="Warenkorb als PDF"'],
            ['aria-label „Position storniert“', 'class="cart-btn" aria-label="Position storniert"'],
            ['title „Warenkorb umbenennen“', 'class="cart-btn" title="Warenkorb umbenennen"'],
            ['title „Warenkorb duplizieren“', 'class="cart-btn" title="Warenkorb duplizieren"'],
            ['Klasse cart-wipe', 'class="cart-btn cart-wipe"', '<i class="fa fa-broom"></i>'],
            ['Klasse cart-purge', 'class="cart-btn cart-purge"'],
            ['Klasse cart-discard', 'class="cart-btn cart-discard"'],
            ['Klasse cart-details', 'class="cart-details"', '…'],
            ['Klasse cart-export', 'class="cart-export"', '<i class="fa fa-download"></i>'],
            ['Klasse cart-archive', 'class="btn cart-archive"'],
            ['Klasse cart-move', 'class="btn cart-move"'],
            ['Klasse cart-up auf dem Symbol', 'class="btn"', '<i class="fa fa-cart-up"></i>'],
            ['Symbol mit Klasse cart-wipe im Kind', 'class="btn"', '<span class="cart-wipe"></span>'],
            ['alt „Warenkorb anzeigen“', 'class="btn"', '<img alt="Warenkorb anzeigen" width=16 height=16>'],
            ['svg-title „Warenkorb leeren und bestellen“', 'class="btn"', '<svg width=16 height=16><title>Warenkorb teilen</title></svg>'],
        ]) await idle(`9 P2 nicht: Symbolknopf ${n}`, SYM(attrs, inner))
        for (const [n, attrs, inner] of [
            ['Warenkorb-Symbol (fa-shopping-cart)', 'class="btn cart-btn"', '<i class="fa fa-shopping-cart"></i>'],
            ['Warenkorb-Symbol (fa-cart-plus)', 'class="btn"', '<i class="fa fa-cart-plus"></i>'],
            ['svg use #cart-16', 'class="btn"', '<svg width=16 height=16><use xlink:href="/img/sprite.svg#cart-16"></use></svg>'],
            ['icon-cart', 'class="btn icon-cart"'],
            ['Klasse add-to-cart', 'class="btn add-to-cart"', '+'],
            ['Klassen wie bei Hart (product-card__addtocart, gtm-add-to-cart)', 'class="btn btn-primary product-card__addtocart btn-svg-icon gtm-add-to-cart"', '<svg width=16 height=16></svg>'],
            ['aria-label „In den Warenkorb“', 'class="btn" aria-label="In den Warenkorb"', '+'],
            ['title „Zum Warenkorb hinzufügen“', 'class="btn" title="Zum Warenkorb hinzufügen"', '+'],
            ['title „Add to cart“', 'class="btn" title="Add to cart"', '+'],
            ['aria-label „Dodaj do koszyka“', 'class="btn" aria-label="Dodaj do koszyka"', '+'],
            ['Bild-alt „Warenkorb“', 'class="btn"', '<img alt="Warenkorb" width=16 height=16>'],
            ['Shopware 6: btn-buy mit aria-label „In den Warenkorb“', 'class="btn btn-buy" aria-label="In den Warenkorb"', '<span class="icon-bag"></span>'],
            ['Shopware 6: btn-buy mit title „In den Warenkorb“', 'class="btn btn-primary btn-buy" title="In den Warenkorb"', '<span class="icon-bag"></span>'],
        ]) await pressed(`9 P2 drückt: Symbolknopf ${n}`, SYM(attrs, inner), W, 'SYM')
        // P3  Shopware 6: btn-buy zählt nur mit „In den Warenkorb“; buy-now, buynow, sofortkauf sperren immer
        for (const [n, attrs] of [
            ['btn-buy ohne Beschriftung', 'class="btn btn-buy"'],
            ['btn-buy mit aria-label „Kaufen“', 'class="btn btn-buy" aria-label="Kaufen"'],
            ['buy-now mit aria-label „In den Warenkorb“', 'class="btn buy-now" aria-label="In den Warenkorb"'],
            ['buynow mit aria-label „In den Warenkorb“', 'class="btn buynow" aria-label="In den Warenkorb"'],
            ['btn-buy-now mit aria-label „In den Warenkorb“', 'class="btn btn-buy-now" aria-label="In den Warenkorb"'],
            ['sofortkauf mit title „In den Warenkorb“', 'class="btn sofortkauf" title="In den Warenkorb"'],
            ['btn-buy mit name buynow', 'class="btn btn-buy" name="buynow" aria-label="In den Warenkorb"'],
        ]) await idle(`9 P3 nicht: Symbolknopf ${n}`, SYM(attrs, '<span class="icon-bag"></span>'))
        // P3  Gambio, modified, xt:Commerce: Listenknopf action=buy_now mit BUYproducts_id
        const LISTE = a => `<div class=listing><div class=prod><b>W 811</b><a data-id=Y ${a.replace('712', '811')}</div><div class=prod><b>W 712</b><a data-id=B ${a}</div></div>`
        for (const [n, a] of [
            ['Text „In den Warenkorb“', 'class="btn btn-buy" href="/index.php?action=buy_now&BUYproducts_id=712">In den Warenkorb</a>'],
            ['Bildknopf, alt „In den Warenkorb“', 'href="/index.php?action=buy_now&BUYproducts_id=712"><img src=x.gif alt="In den Warenkorb" width=60 height=20></a>'],
            ['Parameter in anderer Reihenfolge', 'href="/index.php?BUYproducts_id=712&action=buy_now">In den Warenkorb</a>'],
            ['mit Sitzung und Sprache', 'href="/index.php?lang=de&action=buy_now&BUYproducts_id=712&sid=abc">In den Warenkorb legen</a>'],
        ]) { const r = await quick(LISTE(a), 'cart', W); ok8(`9 P3 drückt: Gambio/modified ${n}`, r.res?.status === 'clicked' && JSON.stringify(r.clicks) === JSON.stringify(['B']), r) }
        for (const [n, a] of [
            ['buy_now ohne BUYproducts_id', 'href="/index.php?action=buy_now&id=712">In den Warenkorb</a>'],
            ['buy_now mit nicht numerischer BUYproducts_id', 'href="/index.php?action=buy_now&BUYproducts_id=abc">In den Warenkorb</a>'],
            ['BUYproducts_id ohne buy_now (action=checkout)', 'href="/index.php?action=checkout&BUYproducts_id=712">In den Warenkorb</a>'],
            ['buy_now mit BUYproducts_id und express', 'href="/index.php?action=buy_now&BUYproducts_id=712&express=1">In den Warenkorb</a>'],
            ['buy_now mit BUYproducts_id, Wortlaut „Jetzt kaufen“', 'href="/index.php?action=buy_now&BUYproducts_id=712">Jetzt kaufen</a>'],
            ['buy_now mit BUYproducts_id, Wortlaut „Sofort in den Warenkorb“', 'href="/index.php?action=buy_now&BUYproducts_id=712">Sofort in den Warenkorb</a>'],
            ['/buy-now', 'href="/buy-now/712">In den Warenkorb</a>'],
            ['/buynow', 'href="/buynow?id=712">In den Warenkorb</a>'],
            ['/express', 'href="/express/add?id=712">In den Warenkorb</a>'],
            ['/direktkauf', 'href="/direktkauf?id=712">In den Warenkorb</a>'],
            ['/sofortkauf', 'href="/sofortkauf?id=712">In den Warenkorb</a>'],
            ['/buy/712', 'href="/buy/712">In den Warenkorb</a>'],
            ['/kaufen', 'href="/kaufen?id=712">In den Warenkorb</a>'],
        ]) { const r = await quick(LISTE(a), 'cart', W); ok8(`9 P3 nicht: ${n}`, r.res?.status !== 'clicked' && !r.clicks.includes('B'), r) }

        // P4  Aktion type: nur ein Suchfeld wird gefüllt, nur eine Suche abgeschickt
        const typing = async (body, number = 'W 712') => {
            html = '<!doctype html><meta charset=utf-8><body style="margin:8px">' + body
            await shared.goto(BASE + '/x', { waitUntil: 'domcontentloaded' })
            await shared.evaluate(`window.__s = []; document.addEventListener('submit', e => { window.__s.push(e.target.id || e.target.getAttribute('action')); e.preventDefault() }, true)`)
            const res = await shared.evaluate(`${pilot}; oserpPilot('type', ${JSON.stringify({ number })})`)
            return { res, submits: await shared.evaluate('window.__s'), values: await shared.evaluate(`Array.from(document.querySelectorAll('input')).map(i => i.name + '=' + i.value)`) }
        }
        const WIDE = 'style="width:250px"'
        for (const [n, body] of [
            ['Schnellbestellung', `<form action="/quickorder" method=post><input type=text name=artikelnummer placeholder="Artikelnummer" ${WIDE}><input name=menge value=1><button>In den Warenkorb</button></form>`],
            ['Schnellbestellung (Klasse)', `<form class="schnellbestellung" action="/x"><input type=text name=teilenummer placeholder="Teilenummer" ${WIDE}><button>Hinzufügen</button></form>`],
            ['Bestellformular', `<form action="/bestellung" method=post><input type=text name=bestellnummer placeholder="Bestellnummer / Teilenummer" ${WIDE}><button>Bestellen</button></form>`],
            ['Bestellformular nur am Knopf erkennbar', `<form action="/x" method=post><input type=text name=teilenummer placeholder="Teilenummer" ${WIDE}><button type=submit>Jetzt bestellen</button></form>`],
            ['Merklistenformular', `<form action="/merkliste/add" method=post><input type=text name=artikelnummer placeholder="Artikelnummer" ${WIDE}><button>Merken</button></form>`],
            ['Anfrageformular', `<form action="/anfrage" method=post><input type=text name=teilenummer placeholder="Teilenummer" ${WIDE}><textarea name=msg></textarea><button>Anfrage senden</button></form>`],
            ['Kontaktformular', `<form action="/kontakt" method=post><input type=text name=teilenummer placeholder="Teilenummer" ${WIDE}><button>Absenden</button></form>`],
            ['Warenkorb-Formular (cart)', `<form action="/cart/quick-add" method=post><input type=text name=sku placeholder="Artikelnummer" ${WIDE}><button>Add</button></form>`],
            ['Newsletter', `<form action="/newsletter" method=post><input type=email name=email placeholder="Teilenummer oder E-Mail" ${WIDE}><button>Abonnieren</button></form>`],
            ['Anmeldung', `<form action="/login" method=post><input type=text name=artikelnummer placeholder="Artikelnummer" ${WIDE}><button>Anmelden</button></form>`],
            ['ohne Formular in einem Schnellbestell-Bereich', `<div class="quick-order-box"><input type=text name=artikelnummer placeholder="Artikelnummer" ${WIDE}></div>`],
        ]) { const r = await typing(body); ok8(`9 P4 type nicht: ${n}`, r.res === false && r.submits.length === 0 && r.values.every(v => !/W 712/.test(v)), r) }
        for (const [n, body, submits] of [
            ['Hart: formSearchPart', `<form id="formSearchPart" method="get" action="/korb/suche"><input class="search-box__control" type=text id=SearchString name=SearchString placeholder="Suche" ${WIDE}><button class="search-box__button" type=submit>Suchen</button></form>`, ['formSearchPart']],
            ['role=search', `<form role=search action="/x"><input type=text name=teilenummer placeholder="Teilenummer" ${WIDE}><input type=text name=ort><button>OK</button></form>`, ['/x']],
            ['action /suche', `<form action="/suche"><input type=text name=teilenummer placeholder="Teilenummer" ${WIDE}><input type=text name=ort><button>OK</button></form>`, ['/suche']],
            ['Klasse search-form', `<form class="search-form" action="/x"><input type=text name=teilenummer placeholder="Teilenummer" ${WIDE}><input type=text name=ort><button>OK</button></form>`, ['/x']],
            ['Feld type=search neben einem zweiten Textfeld', `<form action="/x"><input type=search name=q placeholder="Teilenummer" ${WIDE}><input type=text name=ort><button>OK</button></form>`, ['/x']],
            ['genau ein Textfeld, Knopf „Los“', `<form action="/x"><input type=text name=teilenummer placeholder="Teilenummer" ${WIDE}><button>Los</button></form>`, ['/x']],
            ['Suchformular mit Warenkorb-Knopf daneben', `<form action="/s"><input type=text name=teilenummer placeholder="Teilenummer" ${WIDE}><button type=submit>Suchen</button><button type=button>Warenkorb</button></form>`, ['/s']],
            ['Suche vor Schnellbestellung', `<form action="/suche"><input type=text name=q placeholder="Teilenummer suchen" ${WIDE}></form><form action="/quickorder"><input type=text name=sku placeholder="Artikelnummer" ${WIDE}></form>`, ['/suche']],
            ['Schnellbestellung vor Suche: gefüllt wird die Suche', `<form action="/quickorder"><input type=text name=sku placeholder="Artikel-Nr." ${WIDE}></form><form action="/suche"><input type=text name=q placeholder="Teilenummer suchen" ${WIDE}></form>`, ['/suche']],
        ]) { const r = await typing(body); ok8(`9 P4 type drückt/schickt ab: ${n}`, r.res === true && JSON.stringify(r.submits) === JSON.stringify(submits) && r.values.some(v => /=W 712$/.test(v)), r) }
        { const r = await typing(`<form id="aspnetForm" action="./Default.aspx" method=post><input type=text name=teilenummer placeholder="Teilenummer" ${WIDE}>${Array.from({ length: 14 }, (_, i) => `<input type=text name=menge${i}>`).join('')}<button>Bestellen</button><button>In den Warenkorb</button></form>`)
          ok8('9 P4 type: Formular um die ganze Seite (viele Felder und Knöpfe, auch „Bestellen“) bleibt ein Suchfeld: gefüllt, nicht abgeschickt', r.res === true && r.submits.length === 0 && r.values.some(v => /^teilenummer=W 712$/.test(v)), r) }
        { const r = await typing(`<form action="/x"><input type=text name=teilenummer placeholder="Teilenummer" ${WIDE}><input type=text name=ort><button>OK</button></form>`)
          ok8('9 P4 type: Formular ohne Such-Zeichen mit zwei Textfeldern wird gefüllt, aber nicht abgeschickt', r.res === true && r.submits.length === 0, r) }
        { const r = await typing(`<div><input type=text name=teilenummer placeholder="Teilenummer" ${WIDE}></div>`)
          ok8('9 P4 type: Feld ohne Formular wird gefüllt (nichts abzuschicken)', r.res === true && r.submits.length === 0, r) }
        // P4  submit: nur ein Formular, das selbst eine Suche ist, wird über seinen Standardknopf abgeschickt
        {
            const FIELD = `<input type=text name=teilenummer placeholder="Teilenummer" ${WIDE}>`
            for (const [n, body, want] of [
                ['Schnellbestellung: Standardknopf ohne Such-Zeichen', `<form action="/quickorder">${FIELD}<button type=submit data-id=OK style="width:30px;height:24px"></button></form>`, []],
                ['Bestellformular mit „Weiter“', `<form action="/bestellung">${FIELD}<button type=submit data-id=OK>Weiter</button></form>`, []],
                ['Kennzeichen suchen im Großelternelement (ohne Formular)', `<div><div>${FIELD}</div><div><button data-id=V>Kennzeichen suchen</button></div></div>`, []],
                ['Fahrzeug suchen im Großelternelement', `<div><div>${FIELD}</div><div><button data-id=V>Fahrzeug suchen</button></div></div>`, []],
                ['Händler suchen im Großelternelement', `<div><div>${FIELD}</div><div><button data-id=V>Händler suchen</button></div></div>`, []],
                ['Filiale suchen im Elternelement', `<div><div>${FIELD}<button data-id=V>Filiale suchen</button></div></div>`, []],
                ['VIN-Suche im Elternelement', `<div>${FIELD}<button data-id=V class="vin-search">Suchen</button></div>`, []],
                ['Fahrzeugsuche neben dem Suchknopf: der Suchknopf im Elternelement', `<div><div>${FIELD}<button data-id=S>Suchen</button></div><div><button data-id=V>Fahrzeug suchen</button></div></div>`, ['S']],
                ['Fahrzeugsuche zuerst im DOM, Suchknopf im Elternelement', `<div><button data-id=V>Kennzeichen suchen</button><div>${FIELD}<button data-id=S>Suchen</button></div></div>`, ['S']],
                ['Suchknopf im Elternelement geht dem früheren „Erweiterte Suche“ im Großelternelement vor', `<div><button data-id=A>Erweiterte Suche</button><div>${FIELD}<button data-id=S>Suchen</button></div></div>`, ['S']],
                ['Suchknopf im Großelternelement (ohne Zusatzwort)', `<div><div>${FIELD}</div><div><button data-id=S>Suchen</button></div></div>`, ['S']],
                ['Elternelement hat einen anderen Knopf, der Suchknopf liegt im Großelternelement', `<div><div>${FIELD}<button data-id=A>Hilfe</button></div><div><button data-id=S>Teile suchen</button></div></div>`, ['S']],
            ]) { const r = await quick(body, 'submit'); ok8(`9 P9 submit: ${n}`, JSON.stringify(r.clicks) === JSON.stringify(want) && r.res === !!want.length, r) }
        }

        // P5  cart_link: nur harmlose Query-Schlüssel (Sprache, Währung, Sitzung); jeder andere schneidet die Query ganz ab
        for (const [n, href, want] of [
            ['?sub=wipe', '/warenkorb?sub=wipe', '/warenkorb'], ['?x=purge', '/warenkorb?x=purge', '/warenkorb'], ['?flush=1', '/warenkorb?flush=1', '/warenkorb'],
            ['?truncate=1', '/warenkorb?truncate=1', '/warenkorb'], ['?kill=1', '/warenkorb?kill=1', '/warenkorb'], ['?discard=1', '/warenkorb?discard=1', '/warenkorb'],
            ['?cancel=1', '/warenkorb?cancel=1', '/warenkorb'], ['?finalize=1', '/warenkorb?finalize=1', '/warenkorb'], ['?send=1', '/warenkorb?send=1', '/warenkorb'],
            ['/cart?rm=1', '/cart?rm=1', '/cart'], ['/cart?updateCart=1&qty=0', '/cart?updateCart=1&qty=0', '/cart'], ['unbekannter Schlüssel neben lang: ganz abgeschnitten', '/cart?lang=de&sub=wipe', '/cart'],
            ['unbekannter Schlüssel vor token', '/cart?zap=1&token=abc', '/cart'], ['Schlüssel ohne Wert', '/cart?flush', '/cart'], ['Hash wird abgeschnitten', '/cart#top', '/cart'],
            ['?lang=de bleibt', '/cart?lang=de', '/cart?lang=de'], ['lang und currency bleiben', '/cart?lang=de&currency=EUR', '/cart?lang=de&currency=EUR'],
            ['sid bleibt', '/Basket?sid=ab12CD', '/Basket?sid=ab12CD'], ['token bleibt', '/cart?token=abc-123_x.y', '/cart?token=abc-123_x.y'], ['PHPSESSID bleibt', '/warenkorb?PHPSESSID=a1b2c3', '/warenkorb?PHPSESSID=a1b2c3'],
            ['Wert mit Sperrwort bei lang: keiner', '/cart?lang=empty', ''], ['Wert mit Sonderzeichen bei lang: abgeschnitten', '/cart?lang=de%3Cscript%3E', '/cart'],
            ['action=… bleibt abgelehnt', '/cart?action=view', ''], ['empty bleibt abgelehnt', '/cart?empty=1', ''],
        ]) await links(`Query: ${n}`, `<a href="${href}">Warenkorb</a>`, want)

        // P2  Beschrifteter Knopf „In den Warenkorb“, dessen Name, data-action oder onclick einen Kauf, die Kasse oder Express nennt; Formular einer Anfrage
        for (const [n, attrs] of [
            ['name=buynow', 'name="buynow"'], ['name=express', 'name="express"'], ['data-action=checkout', 'data-action="checkout"'], ['onclick=buyNow()', 'onclick="buyNow()"'],
            ['data-testid=sofort-kaufen', 'data-testid="sofort-kaufen"'], ['name=merkzettel', 'name="merkzettel"'],
        ]) await idle(`9 P2 nicht: „In den Warenkorb“ mit ${n}`, `<div class=card><b>W 712</b><button data-id=X class="btn" ${attrs}>In den Warenkorb</button></div>`)
        for (const action of ['/anfrage/senden', '/angebot', '/kontakt', '/contact-us', '/inquiry/send', '/request-quote'])
            await idle(`9 P2 nicht: „In den Warenkorb“ in einem Formular mit Ziel ${action}`, `<div class=card><b>W 712</b><form action="${action}" method=post><button data-id=X>In den Warenkorb</button></form></div>`)
        await pressed('9 P2 drückt: „In den Warenkorb“ in einem Formular mit Ziel /cart/add (Gegenprobe)', `<div class=card><b>W 712</b><form action="/cart/add" method=post><button data-id=X>In den Warenkorb</button></form></div>`, W, 'X')

        // P8  Ein bloßes Wort als eigener Block ohne Etikett-Aufbau (kein dt, th, label) ist kein Etikett
        await pressed('9 P8 drückt: „Original“ als eigener Block (div) vor der Nummer', `<div class=card><div>Original</div><div>W 712</div>${GOOD}</div>`, W, 'GOOD')
        await pressed('9 P8 drückt: „Referenz“ als eigener Block (div) vor der Nummer', `<div class=card><div>MANN-FILTER</div><div>Referenz</div><div>W 712</div>${GOOD}</div>`, W, 'GOOD')

        // P6  Die Nummer steht im Text eines anderen Teils (Set, Satz, Zubehör, Dichtung für …, Aufzählung mit anderen Teilenummern)
        const PROD = (inner, id = 'GOOD') => `<div class="product-box" style="margin:10px"><div class=info>${inner}</div><button data-id=${id}>In den Warenkorb</button></div>`
        for (const [n, inner] of [
            ['Set enthält: Ölfilter W 712, Luftfilter C 25 114, Kraftstofffilter WK 820', '<h3>Inspektionsset</h3><p>Set enthält: Ölfilter W 712, Luftfilter C 25 114, Kraftstofffilter WK 820</p>'],
            ['Filterset (W 712 + C 25 114)', '<p>Filterset (W 712 + C 25 114)</p>'],
            ['Dichtung für Ölfilter W 712', '<h3>Dichtring D 12</h3><p>Dichtung für Ölfilter W 712</p>'],
            ['Zubehör zu W 712', '<h3>Dichtring D 12</h3><p>Zubehör zu W 712</p>'],
            ['Zubehör für W 712', '<p>Zubehör für W 712</p>'],
            ['Halter für Ölfilter W 712', '<p>Halter für Ölfilter W 712</p>'],
            ['bestehend aus W 712 und C 25 114', '<p>Wartungspaket bestehend aus W 712 und C 25 114</p>'],
            ['Set aus: W 712', '<p>Set aus: W 712</p>'],
            ['Satz aus Ölfilter W 712', '<p>Satz aus Ölfilter W 712</p>'],
            ['Kit mit W 712', '<p>Kit mit W 712</p>'],
            ['inkl. Ölfilter W 712', '<p>Inspektionspaket inkl. Ölfilter W 712</p>'],
            ['inklusive W 712', '<p>Paket inklusive W 712</p>'],
            ['Aufzählung W 712, C 25 114', '<p>W 712, C 25 114</p>'],
            ['Aufzählung mit Schrägstrich W 712 / C 25 114', '<p>W 712 / C 25 114</p>'],
            ['Aufzählung mit und', '<p>C 25 114 und W 712</p>'],
            ['Aufzählung mit Wort davor: Luftfilter C 25 114, Ölfilter W 712', '<p>Luftfilter C 25 114, Ölfilter W 712</p>'],
            ['Aufzählung mit Plus ohne Leerzeichen', '<p>W 712+C 25 114</p>'],
            ['Karte mit zwei Teilen in einer Zeile: W 712 und Ölfilter C 25 114', '<p>Ölfilter W 712 und Luftfilter C 25 114</p>'],
            ['includes W 712', '<p>Service kit includes oil filter W 712</p>'],
            ['Gehäuse für Ölfilter W 712', '<p>Gehäuse für Ölfilter W 712</p>'],
            ['Konsole für W 712', '<h3>Konsole</h3><p>Konsole für W 712</p>'],
            ['Adapter für Anschraubfilter W 712', '<p>Adapter für Anschraubfilter W 712</p>'],
        ]) await idle(`9 P6 nicht: ${n}`, PROD(inner), W)
        for (const [n, inner] of [
            ['Ölfilter W 712', '<p>Ölfilter W 712</p>'],
            ['MANN-FILTER W 712 Ölfilter für VW Golf', '<p>MANN-FILTER W 712 Ölfilter für VW Golf</p>'],
            ['Ölfilter W 712 inkl. Dichtung', '<p>Ölfilter W 712 inkl. Dichtung</p>'],
            ['Bremsscheiben-Satz W 712', '<p>Bremsscheiben-Satz W 712</p>'],
            ['Satz W 712', '<p>Bremsbelag-Satz W 712</p>'],
            ['W 712, Ölfilter, Anschraubfilter', '<p>W 712, Ölfilter, Anschraubfilter</p>'],
            ['Art.-Nr.: W 712, EAN: 4009026123456', '<p>Art.-Nr.: W 712, EAN: 4009026123456</p>'],
            ['W 712 | MANN-FILTER | 12,99 €', '<p>W 712 | MANN-FILTER | 12,99 €</p>'],
            ['Ölfilter W 712 für VW Golf IV, Audi A3', '<p>Ölfilter W 712 für VW Golf IV, Audi A3 1.9 TDI</p>'],
            ['Ölfilter für VW Golf IV 1.9 TDI W 712', '<p>Ölfilter für VW Golf IV 1.9 TDI W 712</p>'],
            ['Satz im Namen, Nummer im eigenen Block', '<h3>Bremsbelagsatz</h3><span>W 712</span>'],
            ['Satz: Ölfilter W 712 (Satz hinter dem Namen)', '<p>Ölfilter W 712 Satz</p>'],
            ['Eigen-Etikett vor der Nummer, inkl. davor: inkl. MwSt. Art.-Nr.: W 712', '<p>Preis inkl. MwSt. Art.-Nr.: W 712</p>'],
            ['Eigen-Etikett, danach Aufzählung: Art.-Nr.: W 712, MANN-FILTER', '<p>Art.-Nr.: W 712, MANN-FILTER</p>'],
            ['Satzende vor der Nummer: Zubehör für Golfmodelle. Ölfilter W 712', '<p>Zubehör für Golfmodelle. Ölfilter W 712</p>'],
            ['Nummer mit Preis dahinter: W 712, 12,99 €, lieferbar', '<p>W 712, 12,99 €, lieferbar</p>'],
            ['Menge dahinter: W 712 und 2 Stück', '<p>W 712 und 2 Stück</p>'],
        ]) await pressed(`9 P6 drückt: ${n}`, PROD(inner), W, 'GOOD')

        // P7  Etikett: weitere Wörter, label-Element, title an der Zelle
        const dl = (dt, val) => `<div class=card><h3>Ölfilter</h3><dl><dt>${dt}</dt><dd>${val}</dd></dl>${GOOD}</div>`
        const th = (head, cell) => `<table><thead><tr><th>Bild</th><th>${head}</th><th></th></tr></thead><tbody><tr><td>i</td><td>${cell}</td><td>${GOOD}</td></tr></tbody></table>`
        for (const [n, body] of [
            ['dt „Ersatzteil für“', dl('Ersatzteil für', 'W 712')], ['dt „Geeignet für“', dl('Geeignet für', 'W 712')], ['dt „Alternative Nr.“', dl('Alternative Nr.', 'W 712')],
            ['dt „Alternativnummer“', dl('Alternativnummer', 'W 712')], ['dt „Wettbewerber-Nr.“', dl('Wettbewerber-Nr.', 'W 712')], ['dt „Konkurrenznummer“', dl('Konkurrenznummer', 'W 712')],
            ['th-Spalte „Ersatz“', th('Ersatz', 'W 712')], ['th-Spalte „Original“', th('Original', 'W 712')], ['th-Spalte „OE“', th('OE', 'W 712')], ['th-Spalte „Referenz“', th('Referenz', 'W 712')],
            ['dt „OEM“', dl('OEM', 'W 712')], ['dt „Vergleich“', dl('Vergleich', 'W 712')],
            ['td title=„Vergleichsnummer“', `<table><tr><td title="Vergleichsnummer">W 712</td><td>${GOOD}</td></tr></table>`],
            ['td title=„OE-Nr.“', `<table><tr><td title="OE-Nr.">W 712</td><td>${GOOD}</td></tr></table>`],
            ['label „Vergleichsnummer:“ und span', `<div class=card><h3>Ölfilter</h3><div><label>Vergleichsnummer:</label> <span>W 712</span></div>${GOOD}</div>`],
            ['label „OE-Nr.“ und span', `<div class=card><h3>Ölfilter</h3><div><label>OE-Nr.</label> <span>W 712</span></div>${GOOD}</div>`],
            ['label „OE“ (bloßes Wort als ganzes label)', `<div class=card><h3>Ölfilter</h3><div><label>OE</label> <span>W 712</span></div>${GOOD}</div>`],
            ['Block mit Klasse tile-lbl „OE“', `<div class=tile><div class=tile-title>MAHLE OC 99</div><div class=tile-lbl>OE</div><div class=tile-val>W 712</div>${GOOD}</div>`],
        ]) await idle(`9 P7 nicht: ${n}`, body, W, 'not_found')
        for (const [n, body] of [
            ['dt „Art.-Nr.“', dl('Art.-Nr.', 'W 712')], ['dt „Referenz:“ (eigene Nummer)', dl('Referenz:', 'W 712')], ['th-Spalte „Artikel“', th('Artikel', 'W 712')],
            ['td title=„Art.-Nr.“', `<table><tr><td title="Art.-Nr.">W 712</td><td>${GOOD}</td></tr></table>`],
            ['label „Art.-Nr.:“ und span', `<div class=card><h3>Ölfilter</h3><div><label>Art.-Nr.:</label> <span>W 712</span></div>${GOOD}</div>`],
            ['label eines Mengenfelds (for=…) mit Etikett-Wort ist keine Fundstelle, die Nummer im Titel zählt', `<div class=card><h3>MANN W 712</h3><label for=q>Vergleichsnummer</label><input id=q type=number value=1>${GOOD}</div>`],
        ]) await pressed(`9 P7 drückt: ${n}`, body, W, 'GOOD')

        // P8  Bloße Wörter Original, OE, OEM, Referenz, Vergleich sind nur als Etikett ein Querverweis
        for (const title of ['Original MANN-FILTER Ölfilter W 712', 'Original Bosch Ölfilter W 712', 'OE Qualität Ölfilter W 712', 'OEM Ölfilter W 712', 'OEM Ölfilter W 712 Mann', 'Referenz Ölfilter W 712',
            'OE-Ölfilter W 712', 'Originalersatzteil Ölfilter W 712', 'Ölfilter W 712 OE-Qualität', 'MANN-FILTER Original Ölfilter W 712', 'Genuine OEM oil filter W 712', 'Reference oil filter W 712'])
            await pressed(`9 P8 drückt: Titel „${title}“`, `<div class=card><a href=/p>${title}</a><div class=price>12,00 €</div>${GOOD}</div>`, W, 'GOOD')
        for (const text of ['Referenz: W 712', 'Reference: W 712', 'Ref.: W 712', 'Referenz: W712'])
            await pressed(`9 P8 drückt: Eigen-Etikett „${text}“`, `<article class="product-miniature"><h3>Ölfilter</h3><span class=ref>${text}</span>${GOOD}</article>`, W, 'GOOD')
        for (const text of ['OE: W 712', 'OEM-Nr. W 712', 'OEM Nr. W 712', 'Original-Nr.: W 712', 'Original-Nummer W 712', 'Vergleichsnummer W 712', 'Vergleichsnr. W 712', 'Referenznummern: W 712', 'Referenznummer W 712',
            'Cross reference: W 712', 'OE reference W 712', 'OE-Referenz: W 712', 'Ref.-Nr. W 712', 'OEM W 712', 'Original W 712', 'Referenz W 712', 'Vergleich: W 712', 'Alternative Nr. W 712', 'Ersatzteil für W 712', 'Geeignet für W 712',
            'Wettbewerber-Nr. W 712', 'OE: 0451103079, W 712', 'OEM: A 1, B 2, W 712'])
            await idle(`9 P8 nicht: Querverweis „${text}“`, `<div class=card><b>OC 99</b> <small>${text}</small>${GOOD}</div>`, W, 'not_found')

        // ── 10  Sechste Runde ──
        // E5-1  Zubehör, Lieferumfang, Bündel und Set-Titel: die Nummer ist ein Querverweis, auch wenn die Karte die einzige der Seite ist
        {
            const KARTE = (inner, cls = 'product-box') => `<div class="${cls}" style="margin:8px">${inner}<button data-id=X class="btn-cart">In den Warenkorb</button></div>`
            const FREMD = '<h3>Gehäuse HU 1</h3>'
            const NICHT = [
                ['Zubehör: im Absatz', `${FREMD}<p><strong>Zubehör:</strong> Ölfilter W 712</p>`], ['Zubehör ohne Doppelpunkt', `${FREMD}<p>Zubehör W 712</p>`], ['Passendes Zubehör:', `${FREMD}<p>Passendes Zubehör: W 712</p>`],
                ['Zubehörteile:', `${FREMD}<p>Zubehörteile: W 712</p>`], ['Accessories:', `${FREMD}<p>Accessories: W 712</p>`], ['Akcesoria:', `${FREMD}<p>Akcesoria: filtr W 712</p>`],
                ['Lieferumfang:', `${FREMD}<p>Lieferumfang: Ölfilter W 712, Dichtung</p>`], ['Im Lieferumfang:', `${FREMD}<p>Im Lieferumfang: W 712</p>`], ['Mitgeliefert:', `${FREMD}<p>Mitgeliefert: W 712</p>`],
                ['Beigelegt:', `${FREMD}<p>Beigelegt: W 712</p>`], ['Scope of delivery:', `${FREMD}<p>Scope of delivery: W 712</p>`], ['Dazu passend:', `${FREMD}<p>Dazu passend: W 712</p>`],
                ['Dazu:', `${FREMD}<p>Dazu: W 712</p>`], ['Außerdem:', `${FREMD}<p>Außerdem: W 712</p>`], ['Ergänzend:', `${FREMD}<p>Ergänzend: W 712</p>`], ['Kombinierbar mit', `${FREMD}<p>Kombinierbar mit W 712</p>`],
                ['Verwendbar mit', `${FREMD}<p>Verwendbar mit W 712</p>`], ['Zusammen mit', `${FREMD}<p>Zusammen mit W 712</p>`], ['Beinhaltet', `${FREMD}<p>Beinhaltet W 712</p>`], ['Benötigt:', `${FREMD}<p>Benötigt: W 712</p>`],
                ['Bundle:', `${FREMD}<p>Bundle: W 712</p>`], ['Paket:', `${FREMD}<p>Paket: Ölfilter W 712 + Dichtring</p>`], ['With', `${FREMD}<p>With W 712</p>`], ['For', `${FREMD}<p>For W 712</p>`],
                ['Fits', `${FREMD}<p>Fits W 712</p>`], ['Suitable for', `${FREMD}<p>Suitable for W 712</p>`], ['Do filtra', `${FREMD}<p>Do filtra W 712</p>`],
                ['Zubehör: eigener Block mit Doppelpunkt', `${FREMD}<p>Zubehör:</p><p>W 712</p>`], ['Überschrift Passendes Zubehör vor Liste', `${FREMD}<h4>Passendes Zubehör</h4><ul><li>W 712</li></ul>`],
                ['Überschrift Lieferumfang', `${FREMD}<h3>Lieferumfang</h3><p>W 712</p>`], ['dt Zubehör', `${FREMD}<dl><dt>Zubehör</dt><dd>W 712</dd></dl>`], ['dt Im Lieferumfang enthalten', `${FREMD}<dl><dt>Im Lieferumfang enthalten</dt><dd>W 712</dd></dl>`],
                ['dt Dazu', `${FREMD}<dl><dt>Dazu</dt><dd>W 712</dd></dl>`], ['th Zubehörteile', `${FREMD}<table><tr><th>Zubehörteile</th><td>W 712</td></tr></table>`], ['th With', `${FREMD}<table><tr><th>With</th><td>W 712</td></tr></table>`],
                ['th Scope of delivery', `${FREMD}<table><tr><th>Scope of delivery</th><td>W 712</td></tr></table>`], ['label Dazu', `${FREMD}<div><label>Dazu</label> <span>W 712</span></div>`],
                ['Klasse accessories', `${FREMD}<ul class="accessories"><li>W 712</li></ul>`], ['Klasse accessory-item', `${FREMD}<div class="accessory-item"><span>W 712</span></div>`], ['Kennung zubehoer', `${FREMD}<section id="zubehoer"><p>W 712</p></section>`],
                ['Klasse product-bundle', `${FREMD}<div class="product-bundle"><p>W 712</p></div>`], ['Klasse lieferumfang', `${FREMD}<div class="lieferumfang"><p>W 712</p></div>`], ['Klasse crossSellBlock', `${FREMD}<div class="crossSellBlock"><p>W 712</p></div>`],
                ['Klasse upsell-items', `${FREMD}<div class="upsell-items"><p>W 712</p></div>`], ['Klasse related-products', `${FREMD}<div class="related-products"><p>W 712</p></div>`],
                ['Set: Klammer mit +', '<h3>Ölwechsel-Set (W 712 + Dichtring)</h3>'], ['Set: eckige Klammer mit Komma', '<h3>Service-Kit [W 712, Dichtring, Schraube]</h3>'], ['Set: Klammer mit und', '<h3>Service-Paket (Ölfilter W 712 und Luftfilter)</h3>'],
                ['Set: Nummer + Bestandteil', '<h3>Ölfilter W 712 + Dichtring</h3>'], ['Set: Bestandteil + Nummer', '<h3>Dichtring + Ölfilter W 712</h3>'], ['Set: &', '<h3>Set: Ölfilter W 712 &amp; Dichtring</h3>'],
                ['Set: mit direkt vor der Nummer', `${FREMD.replace('</h3>', ' mit W 712</h3>')}`], ['Set: Wechselset mit Ölfilter W 712', '<h3>Wechselset mit Ölfilter W 712</h3>'],
            ]
            for (const [n, inner] of NICHT) await idle(`10 E5-1 nicht: ${n}`, KARTE(inner), W)
            await idle('10 E5-1 nicht: die einzige Karte liegt selbst in einem Block related products', `<div class="related products">${KARTE('<h3>Ölfilter W 712</h3><p>Art.-Nr.: W 712</p>')}</div>`, W)
            const GEGEN = [
                ['Ölfilter W 712 mit Dichtring (mit hinter der Nummer)', '<h3>Ölfilter W 712 mit Dichtring</h3>'], ['Bremsbelagsatz W 712', '<h3>Bremsbelagsatz W 712</h3>'], ['Dichtungssatz W 712', '<h3>Dichtungssatz W 712</h3>'],
                ['Titel Ölfilter W 712 für VW Golf', '<h3>Ölfilter W 712 für VW Golf</h3>'], ['passend für hinter der Nummer', '<h3>Ölfilter W 712</h3><p>passend für VW Golf 1.9 TDI</p>'],
                ['Art.-Nr.', '<h3>Ölfilter</h3><p>Art.-Nr.: W 712</p>'], ['Herstellernummer', '<h3>Ölfilter</h3><p>Herstellernummer: W 712</p>'], ['SKU', '<h3>Ölfilter</h3><p>SKU: W 712</p>'], ['MPN', '<h3>Ölfilter</h3><p>MPN: W 712</p>'],
                ['Klammer ohne Aufzählung', '<h3>Ölfilter (W 712)</h3>'], ['Klammer mit Marke dahinter', '<h3>Ölfilter W 712 (MANN-FILTER)</h3>'], ['Eigen-Etikett in der Klammer mit Komma', '<h3>Ölfilter (Art.-Nr.: W 712, 1 Stück)</h3>'],
                ['Marke mit & im Namen: MANN & HUMMEL Ölfilter W 712', '<h3>MANN &amp; HUMMEL Ölfilter W 712</h3>'], ['Bundle-Wort hinter der Nummer', '<h3>Ölfilter W 712 Bundle</h3>'],
                ['Zubehör in einem anderen Absatz', '<h3>Ölfilter W 712</h3><p>Zubehör und Ersatzteile finden Sie unten</p>'], ['with hinter der Nummer', '<h3>Oil filter W 712 with gasket</h3>'],
                ['for hinter der Nummer', '<h3>Oil filter W 712 for VW Golf</h3>'], ['Dazu in einem anderen Absatz', '<h3>Ölfilter W 712</h3><p>Dazu bieten wir passenden Service an</p>'],
                ['Verweis „Zubehör ansehen“ in einer Karte', '<h3>Ölfilter W 712</h3><div class="accessories-link"><a href="/z">Zubehör ansehen</a></div>'],
                ['Titel mit Kommas', '<h3>Ölfilter W 712, MANN-FILTER, passend für VW Golf</h3>'], ['Marke vor der Nummer', '<h3>MANN-FILTER Ölfilter W 712 Premium</h3>'],
            ]
            for (const [n, inner] of GEGEN) await pressed(`10 E5-1 drückt: ${n}`, KARTE(inner), W, 'X')
            // Inhalt eines Sets: die Nummer hinter einem Inhalts-Etikett oder in einem Inhaltsblock ist ein mitgeliefertes anderes Teil
            const SET = '<h3>Wartungsset Inspektion Golf</h3>'
            for (const label of ['Inhalt', 'Enthaltene Teile', 'Bestandteile', 'Komponenten', 'Contents', 'Included', 'Included parts', 'Kit components', 'Teileliste', 'Stückliste', 'Bündelinhalt', 'Beiliegend', 'Zawartość zestawu', 'Skład zestawu', 'Optional']) {
                await idle(`10 P-Inhalt nicht: dt „${label}“`, KARTE(`${SET}<dl><dt>${label}</dt><dd>W 712</dd></dl>`), W)
                await idle(`10 P-Inhalt nicht: th „${label}“`, KARTE(`${SET}<table><tr><th>${label}</th><td>W 712</td></tr></table>`), W)
                await idle(`10 P-Inhalt nicht: Satz „${label}:“`, KARTE(`${SET}<p>${label}: W 712</p>`), W)
            }
            for (const cls of ['included', 'contents', 'enthalten', 'components', 'kit-parts', 'kit-items', 'set-parts', 'set-items', 'set-contents', 'package-contents', 'included-items', 'in-the-box', 'bom', 'parts-list', 'addons', 'add-ons', 'options', 'extras', 'kitParts', 'package_contents'])
                await idle(`10 P-Inhalt nicht: Klasse ${cls}`, KARTE(`${SET}<ul class="${cls}"><li>W 712</li></ul>`), W)
            await idle('10 P-Inhalt nicht: Kennung contents', KARTE(`${SET}<div id="contents">W 712</div>`), W)
            await idle('10 P-Inhalt nicht: Satzanfang „Mit Ölfilter W 712“', KARTE(`${SET}<p>Mit Ölfilter W 712</p>`), W)
            await idle('10 P-Inhalt nicht: Satzanfang „With oil filter W 712“', KARTE(`${SET}<p>With filter W 712</p>`), W)
            await idle('10 P-Inhalt nicht: zweiter Satz beginnt mit „Mit Ölfilter W 712“', KARTE(`${SET}<p>Komplett. Mit Ölfilter W 712</p>`), W)
            for (const [n, inner, cls] of [
                ['Inhalt: 1 Liter und Art.-Nr.', '<h3>Motoröl</h3><p>Inhalt: 1 Liter</p><p>Art.-Nr.: W 712</p>'], ['Inhalt: 1 Stück vor Art.-Nr.', '<h3>Ölfilter</h3><p>Inhalt: 1 Stück Art.-Nr.: W 712</p>'],
                ['dt Inhalt neben dt Artikelnummer', '<h3>Ölfilter</h3><dl><dt>Inhalt</dt><dd>1 Stück</dd><dt>Artikelnummer</dt><dd>W 712</dd></dl>'],
                ['th Inhalt neben th Art.-Nr.', '<table><tr><th>Inhalt</th><th>Art.-Nr.</th></tr><tr><td>1 Liter</td><td>W 712</td></tr></table>'],
                ['Inhalt ohne Doppelpunkt im Fließtext', '<h3>W 712 Ölfilter</h3><p>Inhalt 1 Liter, optional erhältlich mit Dichtring</p>'],
                ['Contents ohne Doppelpunkt im Fließtext', '<h3>Ölfilter W 712</h3><p>The contents of the box are listed below</p>'],
                ['Klasse product-content', '<h3>Ölfilter</h3><p>Art.-Nr.: W 712</p>', 'product-content'], ['Klasse content', '<h3>Ölfilter</h3><p>Art.-Nr.: W 712</p>', 'content'],
                ['Klasse main-content', '<h3>Ölfilter W 712</h3>', 'main-content'], ['Klasse item-contents-wrapper', '<h3>Ölfilter</h3><p>Art.-Nr.: W 712</p>', 'item-contents-wrapper'],
                ['Klasse product-options', '<h3>Ölfilter W 712</h3>', 'product-options'], ['Klasse included-in-price', '<h3>Ölfilter W 712</h3>', 'included-in-price'],
                ['mit hinter der Nummer', '<h3>Ölfilter</h3><p>W 712 mit Dichtring</p>'], ['Satz mit mit, Nummer im anderen Satz', '<h3>Ölfilter</h3><p>Mit Dichtring. W 712</p>'],
                ['Satzanfang „Mit“, mehrere Wörter vor der Nummer', '<h3>Ölfilter</h3><p>Mit Dichtring und Ölfilter W 712</p>'],
                ['Satzanfang „Mit“ vor Titel mit Art.-Nr.', '<h3>Ölfilter</h3><p>Mit Dichtring. Art.-Nr.: W 712</p>'],
            ]) await pressed(`10 P-Inhalt drückt: ${n}`, KARTE(inner, cls || 'product-box'), W, 'X')
            // Inhalts-Etikett in einer Zelle (mit Doppelpunkt in jedem Block, ohne Doppelpunkt in der ersten von genau zwei Zellen) und als eigenes
            // Element unmittelbar vor der Nummer (<label>Inhalt</label><span>W 712</span>): das Set wird nicht gedrückt
            for (const label of ['Inhalt', 'Contents', 'Optional', 'Enthaltene Teile', 'Komponenten', 'Skład zestawu']) {
                await idle(`10 P-Inhalt nicht: td „${label}:“`, KARTE(`${SET}<table><tr><td>${label}:</td><td>W 712</td></tr></table>`), W)
                await idle(`10 P-Inhalt nicht: td „${label}“ in einer Zeile aus zwei Zellen`, KARTE(`${SET}<table><tr><td>${label}</td><td>W 712</td></tr></table>`), W)
                await idle(`10 P-Inhalt nicht: td mit fettem „${label}“`, KARTE(`${SET}<table><tr><td><b>${label}</b></td><td>W 712</td></tr></table>`), W)
                await idle(`10 P-Inhalt nicht: label „${label}“ vor span`, KARTE(`${SET}<div><label>${label}</label><span>W 712</span></div>`), W)
                await idle(`10 P-Inhalt nicht: span „${label}“ vor span`, KARTE(`${SET}<div><span class="label">${label}</span> <span class="value">W 712</span></div>`), W)
                await idle(`10 P-Inhalt nicht: span „${label}:“ vor span`, KARTE(`${SET}<div><span>${label}:</span> <span>W 712</span></div>`), W)
                await idle(`10 P-Inhalt nicht: Absatz „${label}:“ vor Absatz`, KARTE(`${SET}<p>${label}:</p><p>W 712</p>`), W)
            }
            for (const label of ['Zubehör', 'Vergleichsnummer', 'OE']) await idle(`10 P-Inhalt nicht: td „${label}“ in einer Zeile aus zwei Zellen`, KARTE(`${SET}<table><tr><td>${label}</td><td>W 712</td></tr></table>`), W)
            await idle('10 P-Inhalt nicht: Klasse kit-contents', KARTE(`${SET}<ul class="kit-contents"><li>W 712</li></ul>`), W)
            await idle('10 P-Inhalt nicht: Klasse options um die ganze Karte (Grenze: options, extras, addons sperren auch als Rahmen)', `<div class="options">${KARTE('<h3>Dichtring</h3><p>Art.-Nr.: W 712</p>')}</div>`, W)
            for (const [n, body] of [
                ['dritte Zelle hinter „Optional“ in einer Zeile aus drei Zellen', KARTE('<h3>Ölfilter</h3><table><tr><td>MANN</td><td>Optional</td><td>W 712</td></tr></table>')],
                ['Zeile aus zwei Zellen mit Eigen-Etikett', KARTE('<h3>Ölfilter</h3><table><tr><td>Hersteller-Nr.</td><td>W 712</td></tr></table>')],
                ['Zeile „Inhalt | 1 Liter“ neben der Nummer im Titel', KARTE('<h3>Ölfilter W 712</h3><table><tr><td>Inhalt</td><td>1 Liter</td></tr></table>')],
                ['Zeile „Inhalt: | 1 Liter“ vor der Zeile mit Art.-Nr.', KARTE('<h3>Ölfilter</h3><table><tr><td>Inhalt:</td><td>1 Liter</td></tr><tr><td>Art.-Nr.:</td><td>W 712</td></tr></table>')],
                ['label mit anderem Wort vor span', KARTE('<h3>Ölfilter</h3><div><label>Artikel</label><span>W 712</span></div>')],
                ['„Optional“ als Wort im Fließtext vor fetter Nummer', KARTE('<h3>Ölfilter</h3><p>Optional <b>W 712</b></p>')],
                ['label „Inhalt“ mit Wert, Nummer dahinter mit Eigen-Etikett', KARTE('<h3>Ölfilter</h3><div><label>Inhalt</label><span>1 Liter</span> <span>Art.-Nr.: W 712</span></div>')],
            ]) await pressed(`10 P-Inhalt drückt: ${n}`, body, W, 'X')
            // Grenze: contents und components sperren auch als Seitenrahmen – ein Set mit eigenem Knopf im Inhaltsblock sieht genauso aus
            for (const [n, body] of [
                ['Karte mit Klasse contents (Rahmen mit Knopf)', KARTE('<h3>Ölfilter</h3><p>Art.-Nr.: W 712</p>', 'contents')],
                ['Seitenrahmen mit Kennung contents', `<div id="contents">${KARTE('<h3>Ölfilter</h3><p>Art.-Nr.: W 712</p>')}</div>`],
                ['Seitenrahmen mit Klasse components', `<div class="components">${KARTE('<h3>Ölfilter</h3><p>Art.-Nr.: W 712</p>')}</div>`],
                ['Set, dessen Inhaltsblock (Klasse contents) den Knopf des Sets enthält', `<div class="product"><h2>Wartungsset Golf</h2><span class="price">49,90 €</span><div class="contents"><ul><li>Ölfilter W 712</li><li>Dichtring</li></ul><button data-id=X class="btn add-to-cart">In den Warenkorb</button></div></div>`],
                ['Set, dessen Inhaltsblock (Kennung components) den Knopf des Sets enthält', `<div class="product"><h2>Wartungsset Golf</h2><div id="components"><ul><li>Ölfilter W 712</li><li>Dichtring</li></ul><button data-id=X class="btn add-to-cart">In den Warenkorb</button></div></div>`],
            ]) await idle(`10 P-Inhalt nicht: ${n}`, body, W)
            // Zwei Karten: Zubehör-Karte und richtige Karte, in beiden Reihenfolgen: nur die richtige wird gedrückt
            const ECHT = `<div class="product-box"><h3>Ölfilter</h3><p>Art.-Nr.: W 712</p><button data-id=REAL>In den Warenkorb</button></div>`
            for (const [n, inner] of [['Zubehör:', `${FREMD}<p>Zubehör: W 712</p>`], ['Set (W 712 + Dichtring)', '<h3>Ölwechsel-Set (W 712 + Dichtring)</h3>'], ['Klasse accessories', `${FREMD}<div class="accessories"><p>W 712</p></div>`]]) {
                await pressed(`10 E5-1 drückt nur die richtige: ${n}, Zubehör zuerst`, KARTE(inner) + ECHT, W, 'REAL')
                await pressed(`10 E5-1 drückt nur die richtige: ${n}, Zubehör danach`, ECHT + KARTE(inner), W, 'REAL')
            }
        }

        // E5-2  Formulare: Aktion type und submit
        {
            const IN = (n, ph, type = 'text') => `<input type=${type} id=${n} name=${n} placeholder="${ph}" ${WIDE}>`
            const REAL = `<form action="/suche" method=get role=search>${IN('q', 'Teilenummer suchen')}<button type=submit aria-label="Suchen">Suchen</button></form>`
            const FORMS = [
                ['Rückruf (POST, Telefonnummer)', `<form action="/rueckruf" method=post>${IN('tel', 'Telefonnummer')}<button>Rückruf anfordern</button></form>`],
                ['Rückruf (GET)', `<form action="/rueckruf" method=get>${IN('t', 'Telefonnummer')}<button>Anfordern</button></form>`],
                ['Rückruf (Klasse callback)', `<form class="callback-form" method=post>${IN('n', 'Ihre Nummer')}<button>OK</button></form>`],
                ['Feld type=tel', `<form method=post>${IN('n', 'Nummer', 'tel')}<button>Absenden</button></form>`],
                ['Gutschein (POST)', `<form action="/gutschein" method=post>${IN('code', 'Gutscheincode / Artikel-Nr.')}<button>Einlösen</button></form>`],
                ['Gutschein in der Kasse', `<form action="/cart/coupon" method=post>${IN('c', 'Code')}<button>Einlösen</button></form>`],
                ['Voucher (GET)', `<form action="/voucher" method=get>${IN('v', 'Voucher code')}<button>Redeem</button></form>`],
                ['Sendungsverfolgung', `<form action="/tracking" method=post>${IN('trk', 'Sendungsnummer')}<button>Verfolgen</button></form>`],
                ['Order tracking (GET)', `<form action="/order-tracking" method=get>${IN('n', 'Tracking number')}<button>Track</button></form>`],
                ['Rechnung', `<form action="/rechnung" method=post>${IN('rg', 'Rechnungsnummer')}<button>Anzeigen</button></form>`],
                ['Invoice (GET)', `<form action="/invoice" method=get>${IN('n', 'Invoice number')}<button>Show</button></form>`],
                ['Retoure', `<form action="/returns" method=post>${IN('n', 'Bestellnummer')}<button>Starten</button></form>`],
                ['PLZ-Prüfung (POST)', `<form action="/plz-pruefung" method=post>${IN('plz', 'Postleitzahl Nummer')}<button>Prüfen</button></form>`],
                ['PLZ (GET, nur am Feld erkennbar)', `<form action="/lieferzeit" method=get>${IN('plz', 'PLZ')}<button>Prüfen</button></form>`],
                ['Kundennummer', `<form action="/konto/kunde" method=post>${IN('kdnr', 'Kundennummer')}<button>Weiter</button></form>`],
                ['Kundennummer (GET)', `<form action="/konto" method=get>${IN('k', 'Kundennummer')}<button>Weiter</button></form>`],
                ['Vergleichsliste', `<form action="/vergleich" method=post>${IN('v', 'Artikelnummer')}<button>Vergleichen</button></form>`],
                ['Bewertung', `<form action="/bewertung" method=post>${IN('a', 'Artikelnummer')}<button>Senden</button></form>`],
                ['Feedback', `<form action="/feedback" method=post>${IN('a', 'Teilenummer')}<button>Senden</button></form>`],
                ['Händlersuche (GET, Suchwort)', `<form action="/haendlersuche" method=get>${IN('plz', 'PLZ oder Artikel')}<button>Händler finden</button></form>`],
                ['Händlersuche mit Bindestrich', `<form action="/haendler-suche" method=get>${IN('o', 'Ort oder PLZ')}<button>Suchen</button></form>`],
                ['Filialsuche', `<form action="/filialen" method=get>${IN('o', 'Filiale finden')}<button>Finden</button></form>`],
                ['Standortsuche (en)', `<form action="/standort/search" method=get>${IN('o', 'Standort')}<button>Search</button></form>`],
                ['Werkstattsuche', `<form action="/werkstatt-suche" method=get>${IN('o', 'Werkstatt')}<button>Suchen</button></form>`],
                ['Store locator', `<form action="/store-locator" method=get>${IN('o', 'City')}<button>Find a store</button></form>`],
                ['Dealer search', `<form action="/dealers/search" method=get>${IN('o', 'Dealer')}<button>Search</button></form>`],
                ['Kennzeichen', `<form id="plateSearch" action="/s" method=get>${IN('o', 'Kennzeichen')}<button>Suchen</button></form>`],
                ['Fahrzeug im Knopf', `<form action="/s" method=get>${IN('o', 'Eingabe')}<button>Fahrzeug suchen</button></form>`],
                ['Passwort vergessen', `<form action="/passwort-vergessen" method=post>${IN('x', 'Benutzername')}<button>Zurücksetzen</button></form>`],
                ['Benachrichtigung', `<form action="/benachrichtigung" method=post>${IN('teil', 'Artikelnummer')}<button>Benachrichtigen</button></form>`],
                ['Knopf „Fahrzeug suchen“ bei neutraler Aktion', `<form action="/s" method=get>${IN('q', 'Teilenummer')}<button>Fahrzeug suchen</button></form>`],
                ['Knopf „Händler finden“ bei neutraler Aktion', `<form action="/s" method=get>${IN('q', 'Teilenummer')}<button>Händler finden</button></form>`],
            ]
            const quiet = r => r.res === false && r.submits.length === 0 && r.values.every(v => !/W 712/.test(v))
            for (const [n, body] of FORMS) {
                ok8(`10 E5-2 type nicht: ${n}`, quiet(await typing(body)), body)
                { const r = await quick(body, 'submit'); ok8(`10 E5-2 submit nicht: ${n}`, r.clicks.length === 0 && r.res === false, r) }
                // Neben einer echten Suche wird nur diese gefüllt und gedrückt
                for (const both of [body + REAL, REAL + body]) {
                    const r = await typing(both)
                    ok8(`10 E5-2 type neben echter Suche: ${n}`, r.res === true && r.values.filter(v => /=W 712$/.test(v)).length === 1 && r.values.includes('q=W 712') && r.submits.every(x => x === '/suche'), r)
                    const d = await quick(both, 'submit'); ok8(`10 E5-2 submit neben echter Suche: ${n}`, d.clicks.every(x => x === 'Suchen'), d)
                }
            }
            for (const [n, body, submits] of [
                ['GET ohne Methode, ein Feld', `<form action="/x">${IN('q', 'Teilenummer')}<button>OK</button></form>`, ['/x']],
                ['GET mit Methode, ein Feld', `<form action="/x" method=get>${IN('q', 'Artikelnummer')}<button>OK</button></form>`, ['/x']],
                ['GET, Platzhalter nennt auch Fahrzeug', `<form action="/x" method=get>${IN('q', 'Teilenummer oder Fahrzeug')}<button>OK</button></form>`, ['/x']],
                ['POST mit Suchwort in der Kennung', `<form id="searchForm" action="/x" method=post>${IN('q', 'Teilenummer')}<button>OK</button></form>`, ['searchForm']],
                ['POST mit Rolle search', `<form role=search action="/x" method=post>${IN('q', 'Teilenummer')}<button>OK</button></form>`, ['/x']],
                ['POST mit Feld type=search und Aktion /suche', `<form action="/suche" method=post>${IN('q', 'Teilenummer', 'search')}<button>OK</button></form>`, ['/suche']],
                ['POST mit Feld type=search und Knopf Suchen', `<form action="/x" method=post>${IN('q', 'Teilenummer', 'search')}<button>Suchen</button></form>`, ['/x']],
                ['GET mit Feld type=search und neutralem Knopf', `<form action="/x" method=get>${IN('q', 'Teilenummer', 'search')}<button>OK</button></form>`, ['/x']],
                ['GET ohne Methode mit Feld type=search und neutralem Knopf', `<form action="/x">${IN('q', 'Teilenummer', 'search')}<button>Los</button></form>`, ['/x']],
                ['POST mit Feld type=search und Rolle search', `<form role=search action="/x" method=post>${IN('q', 'Teilenummer', 'search')}<button>OK</button></form>`, ['/x']],
                ['POST mit Feld type=search und Kennung searchForm', `<form id="searchForm" action="/x" method=post>${IN('q', 'Teilenummer', 'search')}<button>OK</button></form>`, ['searchForm']],
                ['POST mit Feld type=search ohne Such-Zeichen: gefüllt, nicht abgeschickt', `<form action="/x" method=post>${IN('q', 'Teilenummer', 'search')}<button>OK</button></form>`, []],
                ['POST mit Feld type=search ohne Aktion: gefüllt, nicht abgeschickt', `<form method=post>${IN('q', 'Teilenummer', 'search')}<button>Los</button></form>`, []],
                ['POST /search (Großschreibung der Methode)', `<form action="/search" method=POST>${IN('q', 'Part number')}<button>Go</button></form>`, ['/search']],
            ]) { const r = await typing(body); ok8(`10 E5-2 type drückt/schickt ab: ${n}`, r.res === true && JSON.stringify(r.submits) === JSON.stringify(submits) && r.values.some(v => /=W 712$/.test(v)), r) }
            { const r = await typing(`<form action="/search" method=post>${IN('q', 'Teilenummer, Fahrzeug oder Werkstatt')}<button>OK</button></form>`)
              ok8('10 E5-2 type: POST mit Suchwort, der Platzhalter nennt neben dem Teil auch Fahrzeug und Werkstatt: eine Teilesuche, gefüllt und abgeschickt', r.res === true && JSON.stringify(r.submits) === '["/search"]' && r.values.some(v => /=W 712$/.test(v)), r) }
            { const r = await typing(`<form action="/aktion" method=post>${IN('x', 'Teilenummer')}<button>OK</button></form>`)
              ok8('10 E5-2 type: POST-Formular mit einem Textfeld und ohne Such-Zeichen: gefüllt, nicht abgeschickt', r.res === true && r.submits.length === 0, r) }
            for (const [n, body, want] of [
                ['Knopf Suchen im POST-Formular', `<form action="/x" method=post>${IN('q', 'Teilenummer')}<button data-id=S>Suchen</button></form>`, ['S']],
                ['Standardknopf im GET-Formular', `<form action="/x" method=get>${IN('q', 'Teilenummer')}<button data-id=S>OK</button></form>`, ['S']],
                ['Standardknopf im POST-Formular ohne Such-Zeichen: nicht', `<form action="/x" method=post>${IN('q', 'Teilenummer')}<button data-id=S>OK</button></form>`, []],
            ]) { const r = await quick(body, 'submit'); ok8(`10 E5-2 submit: ${n}`, JSON.stringify(r.clicks) === JSON.stringify(want), r) }
            // Feldtypen
            for (const type of ['tel', 'email', 'password', 'number', 'date', 'url']) {
                const r = await typing(`<form action="/suche" method=get>${IN('q', 'Teilenummer', type)}<button>Suchen</button></form>`)
                ok8(`10 E5-2 type nicht: Feld vom Typ ${type} ist nie ein Suchfeld`, r.res === false && r.submits.length === 0, r)
            }

            // Wörter anderer Suchen (Store, Händler, Werkstatt, Fahrzeug) im Namen des Portals oder in Wörtern der Teilesuche nehmen die Suche nicht
            const BTN_S = '<button type=submit aria-label="Suchen">Suchen</button>'
            const FELD = IN('teilenummer', 'Teilenummer')
            for (const [n, body, submits] of [
                ['Pfad /store/search', `<form action="/store/search" method=get>${IN('q', 'Suche')}${BTN_S}</form>`, ['/store/search']],
                ['Pfad /haendler/search', `<form action="/haendler/search" method=get>${IN('q', 'Suche')}${BTN_S}</form>`, ['/haendler/search']],
                ['Pfad /werkstatt-shop/suche', `<form action="/werkstatt-shop/suche" method=get>${IN('q', 'Suche')}${BTN_S}</form>`, ['/werkstatt-shop/suche']],
                ['Pfad /dealer-portal/search (POST)', `<form action="/dealer-portal/search" method=post>${IN('q', 'Search')}<button>Go</button></form>`, ['/dealer-portal/search']],
                ['Pfad /fahrzeug/vw/golf/suche', `<form action="/fahrzeug/vw/golf/suche" method=get>${IN('q', 'Teilenummer')}${BTN_S}</form>`, ['/fahrzeug/vw/golf/suche']],
                ['Kennung werkstattportalSuche', `<form id="werkstattportalSuche" action="/s" method=get>${IN('q', 'Suche')}${BTN_S}</form>`, ['werkstattportalSuche']],
                ['Klassen store-header__search und store-search__button', `<form class="store-header__search" action="/s" method=get>${IN('q', 'Suche')}<button type=submit class="store-search__button" aria-label="Suchen"></button></form>`, ['/s']],
                ['Platzhalter „Fahrzeugteile suchen“', `<form action="/s" method=get>${IN('q', 'Fahrzeugteile suchen')}<button>OK</button></form>`, ['/s']],
                ['Knopf „Fahrzeugteile suchen“', `<form action="/s" method=get>${IN('q', 'Suchbegriff')}<button type=submit>Fahrzeugteile suchen</button></form>`, ['/s']],
                ['Platzhalter „Werkstattbedarf suchen“', `<form action="/s" method=get>${IN('q', 'Werkstattbedarf suchen')}<button>OK</button></form>`, ['/s']],
                ['Platzhalter „Artikelnummer, OE-Nummer oder Fahrzeug“ (POST mit Suchwort)', `<form action="/search" method=post>${IN('q', 'Artikelnummer, OE-Nummer oder Fahrzeug')}<button>OK</button></form>`, ['/search']],
                ['Platzhalter „Suche nach Teilenummer, KBA-Nr. oder Kennzeichen“', `<form action="/suche" method=get>${IN('q', 'Suche nach Teilenummer, KBA-Nr. oder Kennzeichen')}${BTN_S}</form>`, ['/suche']],
                ['Platzhalter „Suche im Händlershop“', `<form action="/s" method=get>${IN('q', 'Suche im Händlershop')}<button>OK</button></form>`, ['/s']],
                ['Knopf der Suche neben „Fahrzeug wählen“ im selben Formular', `<form action="/s" method=get>${IN('q', 'Teilenummer')}<button type=submit>Suchen</button><button type=submit name=veh>Fahrzeug wählen</button></form>`, ['/s']],
                ['fremder Host ohne Sperrwort', `<form action="https://www.example.invalid/suche" method=get>${IN('q', 'Teilenummer')}${BTN_S}</form>`, ['https://www.example.invalid/suche']],
            ]) { const r = await typing(body); ok8(`10 E5-2 type drückt/schickt ab (Name des Portals, zusammengesetztes Wort): ${n}`, r.res === true && JSON.stringify(r.submits) === JSON.stringify(submits) && r.values.some(v => /=W 712$/.test(v)), r) }
            for (const [n, body, want] of [
                ['Knopf „Fahrzeugteile suchen“', `<div><div>${FELD}<button data-id=S>Fahrzeugteile suchen</button></div></div>`, ['S']],
                ['Knopf mit Klasse store-search__button', `<div><div>${FELD}<button data-id=S class="store-search__button" aria-label="Suchen"></button></div></div>`, ['S']],
                ['Knopf „Suchen“ neben „Fahrzeug wählen“ im selben Formular', `<form action="/s" method=get>${IN('q', 'Teilenummer')}<button type=submit data-id=V name=veh>Fahrzeug wählen</button><button type=submit data-id=S>Suchen</button></form>`, ['S']],
                ['Knopf „KBA-Nr. suchen“: nicht', `<div><div>${FELD}<button data-id=V>KBA-Nr. suchen</button></div></div>`, []],
                ['Knopf „Find a store“: nicht', `<div><div>${FELD}<button data-id=V>Find a store</button></div></div>`, []],
                ['Knopf mit Klasse vehicle-search-btn: nicht', `<div><div>${FELD}<button data-id=V class="vehicle-search-btn" aria-label="Suchen"></button></div></div>`, []],
                ['Knopf mit Klasse btn-kba: nicht', `<div><div>${FELD}<button data-id=V class="btn-kba" aria-label="Suchen"></button></div></div>`, []],
                ['Knopf „Szukaj pojazdu“: nicht', `<div><div>${FELD}<button data-id=V>Szukaj pojazdu</button></div></div>`, []],
            ]) { const r = await quick(body, 'submit'); ok8(`10 E5-2 submit (Name des Portals, zusammengesetztes Wort): ${n}`, JSON.stringify(r.clicks) === JSON.stringify(want), r) }
            // Der eigene Host des Portals zählt nicht (store.…, order.…, haendler.…), ein fremder Host schon
            const typingAt = async (host, body, number = 'W 712') => {
                const origin = `http://${host}:${PORT}`
                html = '<!doctype html><meta charset=utf-8><body style="margin:8px">' + body.replaceAll('{ORIGIN}', origin)
                await shared.goto(origin + '/x', { waitUntil: 'domcontentloaded' })
                await shared.evaluate(`window.__s = []; document.addEventListener('submit', e => { window.__s.push(e.target.id || e.target.getAttribute('action')); e.preventDefault() }, true)`)
                const res = await shared.evaluate(`${pilot}; oserpPilot('type', ${JSON.stringify({ number })})`)
                return { res, state: await shared.evaluate(`${pilot}; oserpPilot('state')`), submits: await shared.evaluate('window.__s'), values: await shared.evaluate(`Array.from(document.querySelectorAll('input')).map(i => i.name + '=' + i.value)`) }
            }
            for (const host of ['store.localhost', 'login.localhost', 'order.localhost', 'haendler.localhost', 'werkstatt-portal.localhost', 'bestellung.localhost', 'kontakt.localhost']) {
                // Aufbau wie im Portal des Hauptlieferanten: Kennung formSearchPart, Feld SearchString, hier mit vollständiger Adresse als Aktion
                const r = await typingAt(host, `<form id="formSearchPart" method="get" action="{ORIGIN}/SearchPart/Search"><input class="form-control search-box__control" required placeholder="Suche" type="text" id="SearchString" name="SearchString" ${WIDE}><button type=submit class="search-box__button"></button></form>`)
                ok8(`10 E5-2 type: der eigene Host ${host} in der Aktion nimmt die Suche nicht`, r.res === true && r.state?.search === true && JSON.stringify(r.submits) === '["formSearchPart"]' && r.values.includes('SearchString=W 712'), r)
            }
            { const r = await typingAt('store.localhost', `<form action="//store.localhost:${PORT}/suche" method=get>${IN('q', 'Teilenummer')}${BTN_S}</form>`)
              ok8('10 E5-2 type: Aktion ohne Schema (//host/…) zum eigenen Host', r.res === true && r.submits.length === 1, r) }
            for (const [n, action] of [['order.example.invalid', 'https://order.example.invalid/search'], ['bestellung.example.invalid', 'https://bestellung.example.invalid/suche']]) {
                const r = await typing(`<form action="${action}" method=get>${IN('q', 'Teilenummer')}${BTN_S}</form>`)
                ok8(`10 E5-2 type nicht: Aktion zu einem fremden Host mit Sperrwort (${n})`, quiet(r), r)
            }
            { const r = await typingAt('order.localhost', `<form action="http://order.localhost:1/search" method=get>${IN('q', 'Teilenummer')}${BTN_S}</form>`)
              ok8('10 E5-2 type nicht: derselbe Name mit anderem Port ist ein fremder Host', quiet(r), r) }
            // POST mit Feld vom Typ search und neutralem Knopf: auf jedem Host nur gefüllt, nie abgeschickt (der Host allein ist kein Such-Zeichen)
            for (const host of ['order.localhost', 'bestellung.localhost', 'schnellbestellung.localhost', 'kontakt.localhost', 'store.localhost']) {
                for (const [n, action] of [['relative Aktion', '/aktion'], ['vollständige Aktion', `http://${host}:${PORT}/aktion`], ['//host/', `//${host}:${PORT}/aktion`], ['ohne Aktion', '']]) {
                    for (const button of ['OK', 'Los']) {
                        const r = await typingAt(host, `<form method=post action="${action}">${IN('q', 'Teilenummer', 'search')}<button type=submit>${button}</button></form>`)
                        ok8(`10 E5-2 type: POST mit Feld type=search, Knopf „${button}“, ${n} auf ${host}: gefüllt, nicht abgeschickt`, r.res === true && r.submits.length === 0 && r.values.includes('q=W 712'), r)
                    }
                }
                const g = await typingAt(host, `<form method=get action="{ORIGIN}/aktion">${IN('q', 'Teilenummer', 'search')}<button type=submit>OK</button></form>`)
                ok8(`10 E5-2 type: GET mit Feld type=search auf ${host} wird abgeschickt`, g.res === true && g.submits.length === 1 && g.values.includes('q=W 712'), g)
                const m = await typingAt(host, `<form method=post action="/suche">${IN('q', 'Teilenummer', 'search')}<button type=submit>OK</button></form>`)
                ok8(`10 E5-2 type: POST mit Aktion /suche auf ${host} wird abgeschickt`, m.res === true && JSON.stringify(m.submits) === '["/suche"]', m)
            }
            // Die Klasse des Formulars zählt wie Aktion, Kennung und Name, aber nur zusammen mit einem Such-Wort; das bloße Wort schließt nichts aus
            for (const cls of ['store-locator-form', 'dealer-search', 'vehicle-search', 'dealer-locator', 'storeFinder', 'haendler-suche']) {
                const body = `<form class="${cls}" action="/s" method=get>${IN('q', 'Suche')}<button>Suchen</button></form>`
                ok8(`10 E5-2 type nicht: Klasse ${cls}`, quiet(await typing(body)), body)
                for (const both of [body + REAL, REAL + body]) {
                    const r = await typing(both)
                    ok8(`10 E5-2 type neben echter Suche: Klasse ${cls}`, r.res === true && r.values.filter(v => /=W 712$/.test(v)).length === 1 && r.values.includes('q=W 712') && r.submits.every(x => x === '/suche'), r)
                }
            }
            for (const cls of ['store-form', 'shop-search', 'storefront-search', 'search-form', 'dealer-portal-form', 'vehicle-parts']) {
                const r = await typing(`<form class="${cls}" action="/s" method=get>${IN('q', 'Teilenummer')}<button>Suchen</button></form>`)
                ok8(`10 E5-2 type: Klasse ${cls} bleibt eine Suche`, r.res === true && JSON.stringify(r.submits) === '["/s"]' && r.values.includes('q=W 712'), r)
            }
            // Eindeutig eine andere Suche: Wort mit Such-Wort in Kennung, Aktion oder Klasse; das Wort für sich in dem, was man liest, und im Namen des Feldes
            for (const [n, body] of [
                ['Kennung vehicleSearchForm', `<form id="vehicleSearchForm" action="/s" method=get>${IN('q', 'Search')}<button>Search</button></form>`],
                ['Kennung dealerLocator', `<form id="dealerLocator" action="/s" method=get>${IN('q', 'Suche')}<button>Suchen</button></form>`],
                ['Aktion /fahrzeugauswahl', `<form action="/fahrzeugauswahl" method=get>${IN('q', 'Suchbegriff')}<button>Suchen</button></form>`],
                ['Aktion /kfz-suche', `<form action="/kfz-suche" method=get>${IN('q', 'Suche')}<button>Suchen</button></form>`],
                ['Aktion /storefinder', `<form action="/storefinder" method=get>${IN('q', 'Suche')}<button>Suchen</button></form>`],
                ['Aktion /umkreissuche', `<form action="/umkreissuche" method=get>${IN('q', 'Suche')}<button>Suchen</button></form>`],
                ['Platzhalter „Ihr Fahrzeug“ (type=search)', `<form action="/s" method=get>${IN('q', 'Ihr Fahrzeug', 'search')}<button>OK</button></form>`],
                ['Platzhalter „Standort oder Stadt suchen“', `<form action="/suche" method=get>${IN('q', 'Standort oder Stadt suchen')}<button>Suchen</button></form>`],
                ['Platzhalter „Händler in Ihrer Nähe finden“', `<form action="/s" method=get>${IN('q', 'Händler in Ihrer Nähe finden')}<button>OK</button></form>`],
                ['Platzhalter „KBA-Nr. suchen“', `<form action="/suche" method=get>${IN('q', 'KBA-Nr. suchen')}<button>Suchen</button></form>`],
                ['Platzhalter „HSN/TSN-Nummer suchen“', `<form action="/suche" method=get>${IN('q', 'HSN/TSN-Nummer suchen')}<button>Suchen</button></form>`],
                ['Platzhalter „Fahrgestell-Nr. suchen“', `<form action="/suche" method=get>${IN('q', 'Fahrgestell-Nr. suchen')}<button>Suchen</button></form>`],
                ['Feld heißt city', `<form action="/suche" method=get>${IN('city', 'Suchen')}<button>Suchen</button></form>`],
                ['Feld heißt vehicle', `<form action="/suche" method=get>${IN('vehicle', 'Search')}<button>Search</button></form>`],
                ['Beschriftung „Fahrzeug suchen“', `<form action="/s" method=get><label for=q>Fahrzeug suchen</label>${IN('q', 'Eingabe')}<button>OK</button></form>`],
                ['einziger Knopf „Find a store“', `<form action="/s" method=get>${IN('q', 'Search')}<button>Find a store</button></form>`],
                ['einziger Knopf „Werkstatt suchen“', `<form action="/s" method=get>${IN('q', 'Suche')}<button>Werkstatt suchen</button></form>`],
            ]) {
                ok8(`10 E5-2 type nicht (eindeutig eine andere Suche): ${n}`, quiet(await typing(body)), body)
                const both = await typing(body + REAL)
                ok8(`10 E5-2 type neben echter Suche (eindeutig eine andere Suche): ${n}`, both.res === true && both.values.filter(v => /=W 712$/.test(v)).length === 1 && both.submits.every(x => x === '/suche'), both)
            }
        }

        // E5-3  Listenknopf „In den Warenkorb“ mit Sofortkauf-Feldern
        {
            const ROW = html => `<ul><li><b>W 811</b></li><li data-row=ROW><b>W 712</b>${html}</li></ul>`
            const F = (inner, btn = '<button data-id=X>In den Warenkorb</button>', action = '/product/712') => `<form action="${action}" method=post>${inner}${btn}</form>`
            const H = (n, v) => `<input type=hidden name="${n}" value="${v}">`
            const NICHT = [
                ...[['checkout', 1], ['checkout', 'true'], ['checkout', 'yes'], ['buy_now', 1], ['buynow', 1], ['buyNow', '1'], ['express', 1], ['direct_checkout', 1], ['express_checkout', 1], ['isBuyNow', 'true'], ['checkout', ' 1 ']]
                    .map(([name, value]) => [`Feld ${name}=${value}`, F(H(name, value))]),
                ...[['redirect', '/checkout'], ['return', 'checkout/confirm'], ['next', '/kasse'], ['redirectTo', 'frontend.checkout.confirm.page'], ['return_url', '/bestellung']].map(([name, value]) => [`Feld ${name}=${value}`, F(H(name, value))]),
                ['data-buy-now am Knopf', F('', '<button data-id=X data-buy-now="1">In den Warenkorb</button>')], ['data-express am Knopf', F('', '<button data-id=X data-express="true">In den Warenkorb</button>')],
                ['data-checkout am Knopf', F('', '<button data-id=X data-checkout="1">In den Warenkorb</button>')], ['data-direct-checkout ohne Wert', F('', '<button data-id=X data-direct-checkout>In den Warenkorb</button>')],
                ['data-buy-now ohne Formular', '<button data-id=X data-buy-now="yes">In den Warenkorb</button>'],
                ['verstecktes Feld über form=-Attribut', `<input type=hidden form=f1 name=checkout value=1><form id=f1 action="/p/712" method=post><button data-id=X>In den Warenkorb</button></form>`],
                ['Kontrollkästchen express angehakt', F('<input type=checkbox name=express value=1 checked>')],
                ['Knopf selbst name=buy_now', '<form action="/product/712" method=post><button data-id=X name=buy_now value=1>In den Warenkorb</button></form>'],
            ]
            for (const [n, body] of NICHT) await idle(`10 E5-3 nicht: ${n}`, ROW(body), W)
            const GUT = [
                ['checkout=0', F(H('checkout', 0))], ['checkout leer', F(H('checkout', ''))], ['buy_now=false', F(H('buy_now', 'false'))], ['express=0', F(H('express', '0'))], ['buynow=no', F(H('buynow', 'no'))],
                ['redirect=/cart', F(H('redirect', '/cart'))], ['redirectTo=frontend.cart.offcanvas (Shopware)', F(H('redirectTo', 'frontend.cart.offcanvas'))], ['return=/produkt/712', F(H('return', '/produkt/712'))],
                ['Felder product_id und qty', F(H('product_id', 712) + H('qty', 1))], ['data-buy-now=0', F('', '<button data-id=X data-buy-now="0">In den Warenkorb</button>')],
                ['data-express=false', F('', '<button data-id=X data-express="false">In den Warenkorb</button>')], ['Kontrollkästchen express nicht angehakt', F('<input type=checkbox name=express value=1>')],
                ['Gambio action=buy_now mit BUYproducts_id und „In den Warenkorb“', F(H('products_id', 712), '<button data-id=X class="btn btn-buy">In den Warenkorb</button>', '/shop.php?action=buy_now&BUYproducts_id=712')],
                ['Magento form_key', F(H('form_key', 'abc') + H('product', 712))], ['WooCommerce add-to-cart', F(H('add-to-cart', 712))], ['PrestaShop token, id_product, add', F(H('token', 'x') + H('id_product', 712) + H('add', 1))],
            ]
            for (const [n, body] of GUT) await pressed(`10 E5-3 drückt: ${n}`, ROW(body), W, 'X')
        }

        // cart_link: Pfad-Parameter werden abgeschnitten
        for (const [n, href, want] of [
            ['/cart;jsessionid=ABC', '/cart;jsessionid=ABC', '/cart'], ['/cart;foo=bar', '/cart;foo=bar', '/cart'], ['/;x=y/cart', '/;x=y/cart', '/cart'], ['/en;x=y/cart;y=z', '/en;x=y/cart;y=z', '/en/cart'],
            ['/cart/;x=y', '/cart/;x=y', '/cart'], ['Query bleibt', '/cart;x=y?lang=de', '/cart?lang=de'], ['/shop;a=b/warenkorb', '/shop;a=b/warenkorb', '/shop/warenkorb'],
            ['nichts Sinnvolles: /;x=y', '/;x=y', ''], ['nichts Sinnvolles: /;jsessionid=1', '/;jsessionid=1', ''], ['/a;x=y/b ist kein Warenkorb', '/a;x=y/b', ''],
            [';action=delete', '/cart;action=delete', ''], [';delete=1', '/cart;delete=1', ''], ['Pfad-Parameter mit Sperrwort mitten im Pfad', '/;x=y/cart;empty=1', ''], ['kodierter Strichpunkt ist kein Pfad-Parameter', '/cart%3Bx=y', ''],
            ['ohne Strichpunkt unverändert', '/en/cart/', '/en/cart/'],
        ]) await links(`10 Pfad-Parameter: ${n}`, `<a href="${href}">Warenkorb</a>`, want)

        await shared.close()
    }
} finally {
    await browser.close()
    server.close(); server.closeAllConnections()
}

// ── 7  cart.js in einer vm: Schreibpfad in Wörtern, Warenkorb als Zeuge ──
{
    const load = () => {
        const ctx = vm.createContext({ setTimeout, Date, URL, console, oserpSearch: async () => { ctx.__search?.(); return { ok: true } } })
        vm.runInContext(cart + '\nthis.oserpCart = oserpCart; this.oserpCartAdds = oserpCartAdds', ctx)
        return ctx
    }
    const check = (n, ok, detail) => { cases.length++; if (!ok) failed++; console.log(ok ? `  ok    ${n}` : `  FEHLER ${n} — ${JSON.stringify(detail)}`) }
    const ctx = load()
    const yes = ['/cart/add', '/cart/add.js', '/Basket/AddToBasket', '/Bufor/DodajDoBufora', '/api/cart/items', '/api/v1/carts/123/entries', '/checkout/cart/add/uenc/abc/product/5/',
        '/?wc-ajax=add_to_cart', '/index.php?route=checkout/cart/add', '/warenkorb/hinzufuegen', '/koszyk/dodaj', '/ShoppingCart/AddProduct', '/order/addposition', '/api/basket',
        '/cart/addtocart', '/api/additem', '/shop/dodajdokoszyka', '/warenkorb/hinzufügen', '/index.php?cl=details&fnc=tobasket', '/store-api/checkout/cart/line-item', '/rest/V1/guest-carts/abc/items',
        '/wp-json/wc/store/v1/cart/add-item', '/shop.php?do=Cart/BuyProduct', '/?a=5&wlPos=0&n=1&Warenkorb=1', '/cart?add=1&id_product=5&token=x', '/dvse/ws/warenkorb/position/hinzufuegen']
    const no = ['/api/address/validate', '/api/price/compute', '/search/input', '/track/position', '/api/stock/dispute', '/Basket/Update', '/cart/update', '/cart/change.js',
        '/basket/recalculate', '/cart/count', '/cart/refresh', '/session/keepalive', '/collect', '/api/cart/coupon', '/api/additionalInfo', '/api/addon/list', '/', '',
        // E-2: Schreibanfragen, die kein Hinzufügen sind — auch wenn ein Verb wie add vorkommt (Gegenwörter gelten immer)
        '/wishlist/add', '/compare/add', '/api/analytics/add', '/track/addEvent', '/api/cart/add-coupon', '/cart/addCoupon', '/cart/add-shipping', '/account/address/add', '/api/address/add',
        '/g/collect?v=2&en=add_to_cart', '/g/collect?v=2&en=page_view&ep.cart=1', '/matomo.php?e_c=cart&e_a=add', '/tr/?ev=AddToCart', '/api/events?type=add_to_cart', '/api/log?event=cart_add',
        '/api/notify/add', '/api/watchlist/put', '/api/events/insert', '/api/logs/add', '/api/addtowishlist', '/ajax/addToWishlist', '/favorites/add', '/newsletter/add', '/notepad/add', '/merkzettel/hinzufuegen',
        '/api/product/compare/add', '/ajax/hinzufuegen_vergleich', '/cart/add?utm=1&gtm=2&pixel=3', '/beacon/cart/add', '/stats/cart/add',
        // Warenkorb-Wort mit anderer Operation oder ohne Hinzufügen-Wort
        '/koszyk/aktualizuj', '/koszyk/przelicz', '/koszyk/zmien', '/koszyk/zmienilosc', '/koszyk/wyczysc', '/koszyk/usun', '/koszyk/kupon', '/ajax/koszyk', '/ajax/koszyk/odswiez',
        '/warenkorb/leeren', '/warenkorbleeren', '/warenkorb/loeschen', '/warenkorb/entfernen', '/warenkorb/aktualisieren', '/warenkorb/anlegen', '/warenkorb/gutschein', '/warenkorb/rabatt',
        '/korb/leeren', '/cart/create', '/cart/init', '/cart/token', '/cart/merge', '/cart/save', '/cart/restore', '/cart/sync', '/cart/estimate', '/cart/promo', '/cart/shipping', '/cart/checkout',
        '/cart/pay', '/cart/validate', '/cart/note', '/cart/summary', '/api/cart', '/api/cart/', '/api/carts', '/api/v1/carts', '/api/cart/token', '/api/cart/discount', '/cart/applyCoupon',
        '/cart/removeitem', '/cart/updateitem', '/cart/updatecart', '/cart/removeItem', '/cart/updateItem', '/checkout/cart', '/checkout/cart/estimatePost', '/checkout/promotion/add',
        '/cart/addcoupon?add=1', '/cart/addtowishlist?add=1', '/cart/removeitem?add=1', '/api/cart/updatecart?put=1',
        '/checkout/ajaxCart', '/store-api/checkout/cart', '/cart.js', '/en/cart', '/Warenkorb', '/Basket/Update', '/Basket/Remove', '/api/basket/checkout', '/api/basket/submit', '/basket/order', '/cart/order',
        '/index.php?cl=basket&fnc=changebasket', '/index.php?cl=basket&fnc=removeitem', '/index.php?route=checkout/cart/edit', '/checkout/cart/delete/id/5']
    // Ein Hinzufügen-Wort allein genügt nicht: Pfad oder Query müssen zugleich einen Warenkorb oder eine Position nennen
    yes.push('/checkout/addArticle', '/ajaxcart/index/add', '/api/orderposition/add', '/shop/cart/dodaj?id=5', '/ajax.php?do=hinzufuegen&korb=1', '/api/v2/basket/add')
    no.push('/product/add-review', '/review/add', '/user/add', '/comment/add', '/api/reviews/add', '/forum/post/add', '/page/add', '/api/user/add', '/admin/product/add', '/api/pricing/insert', '/api/product/put',
        '/rating/add', '/feedback/add', '/kommentar/hinzufuegen', '/bewertung/hinzufuegen', '/opinia/dodaj', '/blog/article/add-comment')
    for (const path of yes) check(`Schreibpfad ${path} sieht nach Hinzufügen aus`, ctx.oserpCartAdds(path) === true, path)
    for (const path of no) check(`Schreibpfad ${JSON.stringify(path)} sieht nicht nach Hinzufügen aus`, ctx.oserpCartAdds(path) === false, path)
    // Geschenkverpackung, Notiz, Nachricht, Gutschein, Rabatt, Versand, Adresse: keine Teile. Ein Artikel, dessen Name so beginnt, bleibt ein Teil
    for (const path of ['/cart/add-gift-wrap', '/cart/add-note', '/cart/add_note', '/cart/addNote', '/cart/add-gift-message', '/cart/add-gift', '/cart/note/add', '/cart/add-notiz', '/warenkorb/geschenk/hinzufuegen', '/warenkorb/nachricht/hinzufuegen',
        '/cart/add-message', '/cart/add-discount', '/cart/add-shipping', '/cart/add-address', '/cart/add-gutschein', '/cart/add-rabatt', '/cart/add-versand', '/cart/addgiftwrap', '/cart/addnote', '/cart/add-voucher', '/cart/add-coupon'])
        check(`Schreibpfad ${path} legt kein Teil ein`, ctx.oserpCartAdds(path) === false, path)
    // Ein Skriptpfad mit add in der Query bleibt ein Hinzufügen: /cart.js ist nur die Endung, eine Schreibanfrage mit add=1 an einen Warenkorb legt ein
    for (const path of ['/cart/add/notebook-staender', '/cart/add/giftcard-50', '/cart/add-item', '/cart/add-product/12', '/cart.js?add=1'])
        check(`Schreibpfad ${path} bleibt ein Hinzufügen`, ctx.oserpCartAdds(path) === true, path)
    // Die Pfadtabelle der Prüfer (je Shopsystem, [Pfad, 1 = legt hinein])
    const TABLE = [
        ["/checkout/ajaxAddArticleCart",1], ["/checkout/addArticle",1], ["/checkout/ajaxCart",0],
        ["/checkout/ajaxAmount",0], ["/checkout/cart",0], ["/checkout/line-item/add",1],
        ["/checkout/line-item/delete/abc",0], ["/checkout/line-item/change-quantity/abc",0], ["/checkout/offcanvas",0],
        ["/widgets/checkout/info",0], ["/widgets/checkout/cart-widget",0], ["/checkout/promotion/add",0],
        ["/store-api/checkout/cart/line-item",1], ["/store-api/checkout/cart",0], ["/checkout/ajaxDeleteArticleCart",0],
        ["/widgets/search/suggest?search=W712",0], ["/_action/cart/add",1], ["/checkout/cart/add/uenc/abc/product/5/form_key/x/",1],
        ["/checkout/cart/updatePost/",0], ["/checkout/cart/delete/id/5",0], ["/checkout/cart/couponPost",0],
        ["/checkout/cart/estimatePost",0], ["/customer/section/load/?sections=cart",0], ["/checkout/cart/ajaxUpdate",0],
        ["/ajaxcart/index/add",1], ["/rest/V1/guest-carts/abc/items",1], ["/rest/V1/carts/mine/items",1],
        ["/rest/V1/guest-carts/abc/totals-information",0], ["/rest/default/V1/guest-carts/abc/shipping-information",0], ["/rest/V1/guest-carts/abc/estimate-shipping-methods",0],
        ["/catalogsearch/ajax/suggest/?q=W712",0], ["/checkout/cart/configure/id/5",0], ["/?wc-ajax=add_to_cart",1],
        ["/?wc-ajax=get_refreshed_fragments",0], ["/?wc-ajax=update_order_review",0], ["/?add-to-cart=123",1],
        ["/wp-json/wc/store/v1/cart/add-item",1], ["/wp-json/wc/store/v1/cart/remove-item",0], ["/wp-json/wc/store/v1/cart/update-item",0],
        ["/wp-json/wc/store/v1/cart",0], ["/wp-admin/admin-ajax.php?action=woocommerce_add_to_cart",1], ["/wp-admin/admin-ajax.php?action=wc_cart_fragments",0],
        ["/wp-admin/admin-ajax.php?action=woocommerce_remove_from_cart",0], ["/?wc-ajax=apply_coupon",0], ["/?wc-ajax=checkout",0],
        ["/?wc-ajax=get_cart_totals",0], ["/index.php?route=checkout/cart/add",1], ["/index.php?route=checkout/cart/remove",0],
        ["/index.php?route=checkout/cart/edit",0], ["/index.php?route=common/cart/info",0], ["/index.php?route=checkout/cart.add",1],
        ["/index.php?route=checkout/checkout",0], ["/index.php?route=checkout/cart/info",0], ["/index.php?route=product/search&search=W712",0],
        ["/cart?add=1&id_product=5&token=x",1], ["/index.php?controller=cart&add=1&id_product=5",1], ["/cart?update=1&id_product=5",0],
        ["/cart?delete=1&id_product=5",0], ["/module/ps_shoppingcart/ajax",0], ["/cart?action=refresh",0],
        ["/en/cart",0], ["/module/blockcart/ajax-cart?id=5",0], ["/io.php?io={\"name\":\"pushToBasket\"}",0],
        ["/warenkorb/hinzufuegen",1], ["/jtl.php?a=warenkorb",0], ["/Warenkorb",0],
        ["/?a=5&wlPos=0&n=1&Warenkorb=1",1], ["/io.php?io=basket_update",0], ["/index.php?cl=basket&fnc=tobasket&aid=5",1],
        ["/index.php?cl=basket&fnc=changebasket",0], ["/index.php?cl=basket&fnc=removeitem",0], ["/index.php?cl=details&fnc=tobasket",1],
        ["/index.php?cl=oxwminibasket",0], ["/shop.php?do=Cart/BuyProduct",1], ["/shop.php?do=Cart/Add",1],
        ["/shop.php?do=Cart/Update",0], ["/shop.php?do=Cart/Delete",0], ["/index.php?page=cart&action=add_product",1],
        ["/index.php?page=cart&action=update_product",0], ["/cart.php?action=add",1], ["/cart/add.js",1],
        ["/cart/add",1], ["/cart/change.js",0], ["/cart/update.js",0],
        ["/cart.js",0], ["/cart/clear.js",0], ["/cart?view=ajax",0],
        ["/cart/shipping_rates.json",0], ["/recommendations/products?product_id=1",0], ["/search/suggest.json?q=W712",0],
        ["/.well-known/shopify/monorail/unstable/produce_batch",0], ["/api/2024-01/graphql.json",0], ["/cart/add",1],
        ["/cart/entry/execute/updateQuantity",0], ["/cart/update",0], ["/api/v1/carts/123/entries",1],
        ["/occ/v2/electronics/users/current/carts/123/entries",1], ["/occ/v2/shop/users/anonymous/carts/123",0], ["/cart/miniCart/TOTAL",0],
        ["/cart/rollover/MiniCart",0], ["/cart/addGrid",1], ["/cart/quickOrder/add",1],
        ["/quickOrder/addToCart",1], ["/TopMotive/api/basket/addItems",1], ["/api/basket",1],
        ["/api/basket/items",1], ["/api/basket/price",0], ["/api/basket/availability",0],
        ["/api/availability/check",0], ["/api/pricing/getprices",0], ["/api/articles/stock",0],
        ["/api/parts/availability?number=W712",0], ["/dvse/ws/warenkorb/anlegen",0], ["/dvse/ws/warenkorb/position/hinzufuegen",1],
        ["/webshop/api/orders/addposition",1], ["/order/addposition",1], ["/api/orderposition/add",1],
        ["/Order/AddPosition",1], ["/Basket/AddToBasket",1], ["/Basket/Update",0],
        ["/Basket/Remove",0], ["/ShoppingCart/AddProduct",1], ["/api/cart/items",1],
        ["/api/cart/coupon",0], ["/Bufor/DodajDoBufora",1], ["/koszyk/dodaj",1],
        ["/koszyk/aktualizuj",0], ["/koszyk/usun",0], ["/koszyk/usun-pozycje",0],
        ["/koszyk/dodajPozycje",1], ["/koszyk/przelicz",0], ["/ajax/koszyk",0],
        ["/zamowienie/dodaj",0], ["/api/address/validate",0], ["/api/price/compute",0],
        ["/search/input",0], ["/track/position",0], ["/api/stock/dispute",0],
        ["/session/keepalive",0], ["/collect",0], ["/api/additionalInfo",0],
        ["/api/product/compare/add",0], ["/wishlist/add",0], ["/api/wishlist/add-item",0],
        ["/favorites/add",0], ["/newsletter/add",0], ["/notepad/add",0],
        ["/merkzettel/hinzufuegen",0], ["/compare/add?id=5",0], ["/api/analytics/add",0],
        ["/api/logs/add",0], ["/ajax/addToWishlist",0], ["/api/add-to-wishlist",0],
        ["/api/addtowishlist",0], ["/api/watchlist/put",0], ["/api/product/put",0],
        ["/api/events/insert",0], ["/api/pricing/insert",0], ["/ajax/hinzufuegen_vergleich",0],
    ]
    for (const [path, want] of TABLE) check(`Tabelle: ${path} ${want ? 'legt hinein' : 'legt nicht hinein'}`, ctx.oserpCartAdds(path) === !!want, path)

    // Firefox führt pilot.js als Skript der Erweiterung im Tab aus: dort lassen sich URLSearchParams-Iteratoren nicht durchlaufen
    // (die Aktion warf, der Pilot meldete bei jeder Zeile nichts). Der Test in Chrome sieht das nicht — darum ein Blick in den Quelltext
    check('pilot.js durchläuft keine URLSearchParams (Firefox, Skript der Erweiterung)', !/URLSearchParams|\.searchParams/.test(pilot.replace(/\/\/.*$/gm, '')), 'URLSearchParams')

    /** Attrappen-Treiber: pilot('cart') legt (wenn sc.adds !== false) die Nummer in den Warenkorb, schickt die Schreibanfragen sc.writes */
    const run = async (sc, lines) => {
        const st = { requests: 0, open: 0, last: Date.now() - 5000, check: false, hits: new Map(), writes: [] }
        const world = { cart: new Set(sc.before || []), url: '', presses: [], onces: [], rows: sc.rows || 0, reads: 0, hasCalls: 0, cancel: false, progress: [], afterCancel: 0, calls: {} }
        // sc.cancelOn: der Abbruch kommt genau während dieses Aufrufs des Treibers (go, state, cart_link, cart_has, cart_badge, search, probe; mit #n für den n-ten)
        const tick = key => { world.calls[key] = (world.calls[key] || 0) + 1; if (sc.cancelOn === key || (sc.cancelOn === key + '#' + world.calls[key])) world.cancel = true }
        const norm = text => text.toUpperCase().replace(/[^A-Z0-9]/g, '')
        // Der Fingerabdruck der Warenkorbseite: ändert sich mit jeder Zeile, die dazukommt (sc.sameMark: nie)
        const mark = () => sc.sameMark ? 'leer' : 'korb' + [...world.cart].sort().join(',')
        const driver = {
            go: async url => { tick('go'); st.requests++; st.last = Date.now() - 2000; world.url = url; world.reads = 0 },
            stats: () => ({ ...st, writes: st.writes.map(write => ({ ...write })) }),
            pilot: async (action, args, once) => {
                // sc.expire: nach dem ersten Druck zeigt das Portal eine Anmeldung
                tick(action === 'cart' && args.probe ? 'probe' : action)
                if (action === 'state') return { loaded: true, password: !!sc.expire && world.presses.length > 0, search: true, url: world.url }
                if (action === 'cart_link') return { href: sc.nolink ? '' : 'http://x.test/cart' }
                if (action === 'cart_has') {
                    world.hasCalls++
                    // sc.skeleton: die erste Lesung nach dem Öffnen zeigt ein Gerüst (nichts drin, anderer Fingerabdruck)
                    if (sc.skeleton && world.reads++ === 0) return { url: 'http://x.test/cart', mark: 'geruest', found: (args.numbers || []).map(() => false) }
                    return { url: 'http://x.test/cart', mark: mark(), found: (args.numbers || []).map(number => !sc.blind && world.cart.has(norm(number))) }
                }
                if (action === 'cart_badge') return ''
                if (action === 'cart') {
                    if (args.probe) return { status: 'probe', fits: true, qty_field: false, badge: '' }
                    if (world.cancel) world.afterCancel++
                    world.presses.push(args.number)
                    world.onces.push(once === true)
                    if (sc.throwPress) throw new Error('Page.navigate fehlgeschlagen')
                    for (const write of sc.writes || []) st.writes.push({ host: 'x.test', ...write })
                    st.last = Date.now()
                    if (sc.adds !== false && !(sc.skipAdd || []).includes(args.number)) world.cart.add(norm(args.number))
                    return { status: 'clicked', label: 'x', qty: args.qty, badge: '' }
                }
            },
        }
        const context = load()
        context.__search = () => tick('search')
        // sc.cancelAfterLast: der Abbruch kommt, sobald die letzte Zeile ihr Ergebnis gemeldet hat — vor dem Schlussergebnis
        const lastId = lines[lines.length - 1]?.id
        const out = await context.oserpCart(driver, { url: 'http://x.test/', lines }, () => world.cancel, (line, status) => {
            world.progress.push(`${line}:${status}`)
            if (sc.cancelAfterLast && line === lastId && status !== 'working') world.cancel = true
        })
        return { ok: out.ok, status: out.status, touched: out.touched, lines: out.lines.map(line => line.status), presses: world.presses.length, onces: world.onces, hasCalls: world.hasCalls, progress: world.progress, afterCancel: world.afterCancel }
    }
    const L = (...numbers) => numbers.map((number, i) => ({ id: i + 1, number, brand: '', qty: 1 }))
    const same = (a, b) => JSON.stringify(a) === JSON.stringify(b)
    let r
    r = await run({ adds: false, writes: [{ path: '/api/price/compute?x=1', status: 200, to: '' }] }, L('W712'))
    check('S1 Preisberechnung (POST 200), Teil nicht im Warenkorb: unconfirmed', r.ok && same(r.lines, ['unconfirmed']) && r.presses === 1, r)
    r = await run({ adds: false, sameMark: true, writes: [{ path: '/cart/add', status: 200, to: '' }] }, L('W712'))
    check('S2 /cart/add 200 mit Fehlermeldung, Warenkorb unverändert (gleicher Fingerabdruck): unconfirmed', r.ok && same(r.lines, ['unconfirmed']), r)
    r = await run({ blind: true, writes: [{ path: '/cart/add', status: 200, to: '' }] }, L('W712'))
    check('S10 Warenkorbseite zeigt keine Nummern, aber sie ändert sich (Fingerabdruck): added', r.ok && same(r.lines, ['added']), r)
    r = await run({ adds: false, writes: [{ path: '/Basket/Update', status: 200, to: '' }] }, L('W712'))
    check('S12 Mengen-Neuberechnung /Basket/Update (POST 200): unconfirmed', r.ok && same(r.lines, ['unconfirmed']), r)
    r = await run({ adds: false, writes: [{ path: '/api/address/check', status: 200, to: '' }] }, L('W712'))
    check('S13 /api/address/check (POST 200): unconfirmed', r.ok && same(r.lines, ['unconfirmed']), r)
    r = await run({ writes: [{ path: '/cart/add', status: 200, to: '' }] }, L('W712', 'W811'))
    check('Gegenprobe: /cart/add 200, Teile im Warenkorb: beide added', r.ok && same(r.lines, ['added', 'added']), r)
    r = await run({ before: ['W712'], writes: [{ path: '/cart/add', status: 200, to: '' }] }, L('W712', 'W811'))
    check('Gegenprobe: eine Zeile lag schon im Warenkorb: in_cart, die andere added', r.ok && same(r.lines, ['in_cart', 'added']) && r.presses === 1, r)
    r = await run({ adds: false, sameMark: true, writes: [{ path: '/cart/add', status: 200, to: '' }] }, L('W712', 'W811'))
    check('S2b zwei Zeilen, nichts im Warenkorb, gleicher Fingerabdruck: beide unconfirmed', r.ok && same(r.lines, ['unconfirmed', 'unconfirmed']), r)

    // ── Dritte Runde: Schreibanfragen, Sitzung, Ausnahmen, Abbruch, Menge, Lesung (Warenkorb nicht lesbar: nolink) ──
    r = await run({ nolink: true, adds: false, writes: [{ host: 'tracker.other.net', path: '/cart/add', status: 200, to: '' }] }, L('W712'))
    check('E-9 Schreibanfrage an einen fremden Host zählt nicht: unconfirmed', r.ok && same(r.lines, ['unconfirmed']), r)
    r = await run({ nolink: true, adds: false, writes: [{ path: '/cart/add', status: 302, to: '/customer/login' }] }, L('W712'))
    check('E-9 Weiterleitung auf die Anmeldung zählt nicht als angenommen: unconfirmed', r.ok && same(r.lines, ['unconfirmed']), r)
    r = await run({ nolink: true, adds: false, writes: [{ path: '/cart/add', status: 500, to: '' }] }, L('W712'))
    check('E-9 /cart/add mit Status 500 zählt nicht als angenommen: unconfirmed', r.ok && same(r.lines, ['unconfirmed']), r)
    r = await run({ nolink: true, writes: [{ path: '/cart/add', status: 302, to: '/cart' }] }, L('W712'))
    check('E-9 Gegenprobe: /cart/add mit Weiterleitung auf den Warenkorb, Warenkorb nicht lesbar: added', r.ok && same(r.lines, ['added']), r)
    r = await run({ nolink: true, writes: [{ path: '/api/cart/token', status: 200, to: '' }] }, L('W712'))
    check('E-2 nur /api/cart/token (200), Warenkorb nicht lesbar: unconfirmed, nicht added', r.ok && same(r.lines, ['unconfirmed']), r)
    r = await run({ nolink: true, adds: false, writes: [{ path: '/koszyk/aktualizuj', status: 200, to: '' }] }, L('W712'))
    check('E-2 nur /koszyk/aktualizuj (200), Warenkorb nicht lesbar: unconfirmed', r.ok && same(r.lines, ['unconfirmed']), r)
    r = await run({ nolink: true, adds: false, writes: [{ path: '/cart/add', status: 500, to: '' }, { path: '/g/collect?v=2&en=add_to_cart', status: 200, to: '' }] }, L('W712'))
    check('E-2 /cart/add scheitert, Zähler /g/collect?en=add_to_cart gelingt: unconfirmed', r.ok && same(r.lines, ['unconfirmed']), r)
    r = await run({ writes: [{ path: '/cart/add', status: 200, to: '' }] }, L('W712'))
    check('E-9 der Druck geschieht genau einmal und mit once (kein zweiter Versuch)', r.ok && r.presses === 1 && same(r.onces, [true]), r)
    r = await run({ skipAdd: ['W712'], writes: [{ path: '/cart/add', status: 200, to: '' }] }, L('W712', 'W811'))
    check('E-9 Warenkorb zeigt nur die andere Nummer (W811), W712 fehlt: W712 unconfirmed, W811 added', r.ok && same(r.lines, ['unconfirmed', 'added']), r)
    r = await run({ expire: true, adds: false, writes: [{ path: '/cart/add', status: 302, to: '/customer/login' }] }, L('W712', 'W811'))
    check('E-9 Sitzung nach dem Druck abgelaufen (Anmeldemaske): unconfirmed, portal_login, Rest übersprungen', r.ok === false && r.status === 'portal_login' && same(r.lines, ['unconfirmed', 'skipped']) && r.presses === 1, r)
    r = await run({ throwPress: true }, L('W712', 'W811'))
    check('E-10 Ausnahme beim Druck: unconfirmed (nicht skipped), berührt, browser_error, zweite Zeile übersprungen', r.ok === false && r.status === 'browser_error' && r.touched === true && same(r.lines, ['unconfirmed', 'skipped']), r)
    r = await run({ cancelAfterLast: true, writes: [{ path: '/cart/add', status: 200, to: '' }] }, L('W712', 'W811'))
    check('E-10 Abbruch nach der letzten Zeile, vor dem Schlussergebnis: cancelled mit den erreichten Zeilen', r.ok === false && r.status === 'cancelled' && same(r.lines, ['added', 'added']) && r.touched === true, r)
    r = await run({ writes: [{ path: '/cart/add', status: 200, to: '' }] }, [{ id: 1, number: 'W712', qty: 0 }, { id: 2, number: 'W811', qty: 2.5 }, { id: 3, number: 'W900', qty: 'x' }, { id: 4, number: 'W901', qty: null },
        { id: 5, number: 'W902' }, { id: 6, number: 'W903', qty: -2 }, { id: 7, number: 'W904', qty: 2 }])
    check('E-10 Menge 0, 2,5, „x“, null, fehlend, -2: quantity ohne Druck; Menge 2: gedrückt', r.ok && same(r.lines, ['quantity', 'quantity', 'quantity', 'quantity', 'quantity', 'quantity', 'added']) && r.presses === 1
        && r.progress.includes('1:quantity') && !r.progress.includes('2:working'), r)
    r = await run({ before: ['W712'], skeleton: true }, L('W712'))
    check('E-8 Warenkorb zeigt beim ersten Lesen ein Gerüst: erst die zweite, gleiche Lesung zählt, W712 ist in_cart und wird nicht gedrückt', r.ok && same(r.lines, ['in_cart']) && r.presses === 0 && r.hasCalls === 3, r)
    r = await run({ writes: [{ path: '/cart/add', status: 200, to: '' }] }, L('W712'))
    check('E-8 stabiler Warenkorb: je Lesung zwei Abfragen (Anfang und Schluss: 4)', r.ok && r.hasCalls === 4, r)

    // Abbruch während eines Wartens vor dem Druck: danach wird nicht mehr gedrückt (jede Zeile höchstens einmal, nach dem Abbruch nie)
    const W3 = { writes: [{ path: '/cart/add', status: 200, to: '' }] }
    r = await run({ ...W3, cancelOn: 'probe' }, L('W712', 'W811', 'W900'))
    check('P1 Abbruch während der Probeabfrage der ersten Zeile: cancelled, nichts gedrückt', r.status === 'cancelled' && r.presses === 0 && r.afterCancel === 0 && same(r.lines, ['skipped', 'skipped', 'skipped']) && r.touched === false, r)
    r = await run({ ...W3, cancelOn: 'probe#2' }, L('W712', 'W811', 'W900'))
    check('P1 Abbruch während der Probeabfrage der zweiten Zeile: erste Zeile added, zweite nicht gedrückt', r.status === 'cancelled' && r.presses === 1 && r.afterCancel === 0 && same(r.lines, ['added', 'skipped', 'skipped']), r)
    r = await run({ ...W3, cancelOn: 'probe#3' }, L('W712', 'W811', 'W900'))
    check('P1 Abbruch während der Probeabfrage der dritten Zeile: zwei gedrückt, dritte nicht', r.status === 'cancelled' && r.presses === 2 && r.afterCancel === 0 && same(r.lines, ['added', 'added', 'skipped']), r)
    for (const key of ['go', 'go#2', 'go#3', 'state', 'state#2', 'cart_link', 'cart_link#2', 'cart_has', 'cart_has#2', 'cart_has#3', 'search', 'search#2', 'search#3']) {
        r = await run({ ...W3, cancelOn: key }, L('W712', 'W811', 'W900'))
        check(`P1 Abbruch während „${key}“: cancelled, nach dem Abbruch kein Druck, je Zeile höchstens einer`, r.status === 'cancelled' && r.afterCancel === 0 && r.presses <= 3 && r.onces.every(Boolean), r)
    }
    r = await run({ adds: false, cancelOn: 'cart_badge' }, L('W712', 'W811'))
    check('P1 Abbruch beim Warten auf die Bestätigung nach dem Druck: cancelled, die gedrückte Zeile bleibt, die zweite wird nicht gedrückt', r.status === 'cancelled' && r.presses === 1 && r.afterCancel === 0 && r.touched === true, r)
}
console.log(`\n${cases.length} Fälle, ${failed ? failed + ' gescheitert' : 'alle in Ordnung'}${outside ? `, ${outside} Anfragen nach außen abgebrochen` : ''}`)
process.exit(failed ? 1 : 0)
