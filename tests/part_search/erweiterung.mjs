// tests/part_search/erweiterung.mjs
//
// Test der Browser-Erweiterung (backend/browser-extension) in echtem Firefox
// und echtem Chrome, ohne Fenster: Die Erweiterung wird so installiert, wie sie
// der Download ausliefert, zeichnet in den nachgebauten Portalen (portale.mjs)
// Anmeldung und Suche auf, und aus jeder Aufzeichnung muss run.php denselben
// Abruf lernen wie aus dem Mitschnitt des Servers. Danach sucht die Erweiterung
// selbst in den Portalen (Suche im eigenen Browser) und legt Teile in deren
// Warenkorb (Bestellen). Spricht nur mit 127.0.0.1.
//
// Aufruf: node tests/part_search/erweiterung.mjs [firefox|chrome] [Portal]
//         Portal „korb“: nur der Teil mit dem Warenkorb
//         Portal „etikett“: nur die Erkennung des Treffers (Etikett im Aufbau, Symbolknöpfe, Sets, Titel, Warenkorb-Verweis mit Query,
//         Abbruch während der Probeabfrage) im Inhaltsskript; beide Browser müssen dasselbe Ergebnis liefern
// Port: Umgebungsvariable PART_SEARCH_TEST_PORT (Vorgabe 18111); die Seite von OSERP liegt auf Port + 2

import http from 'node:http'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { spawnSync } from 'node:child_process'
import { createRequire } from 'node:module'
import { server as portals, USER, PASS, ETIKETT, etikettNumber } from './portale.mjs'

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '../..')
const puppeteer = createRequire(root + '/backend/portal-runner/')('puppeteer-core')
const PORT = Number(process.env.PART_SEARCH_TEST_PORT || 18111)
const BASE = `http://127.0.0.1:${PORT}`
const OSERP = `http://localhost:${PORT + 2}`
const NUMBER = '1K0615301AA'
const BINARIES = {
    firefox: ['/usr/bin/firefox', '/usr/bin/firefox-esr'],
    chrome: ['/usr/bin/google-chrome', '/usr/bin/google-chrome-stable', '/usr/bin/chromium', '/usr/bin/chromium-browser'],
}
const TEXTS = { hint: 'Bitte anmelden und suchen', done: 'Fertig', cancel: 'Abbrechen', sending: 'Wird übergeben …' }

let failed = 0
const check = (what, ok, detail = '') => {
    if (!ok) failed++
    console.log(ok ? `  ok    ${what}` : `  FEHLER ${what}${detail ? ' — ' + (typeof detail === 'string' ? detail : JSON.stringify(detail)) : ''}`)
}
const poll = { polling: 100, timeout: 20_000 }

/**
 * Abfrage der Seite, die mitten in einem Seitenwechsel scheitern kann („Execution context was destroyed“): sie wird höchstens
 * zweimal wiederholt, erst nach einer kurzen Pause. Jeder andere Fehler geht unverändert weiter. Nur für Abfragen, die sich ohne
 * Wirkung wiederholen lassen (warten, lesen) — nie für Eingaben.
 */
const navigating = async (fn, pause = 300) => {
    for (let retry = 0; ; retry++) {
        try { return await fn() } catch (error) {
            if (retry >= 2 || !/Execution context was destroyed/.test(String(error?.message || error))) throw error
            await new Promise(resolve => setTimeout(resolve, pause))
        }
    }
}

const login = async p => {
    await navigating(() => p.waitForSelector('[name=login]'))
    await p.type('[name=login]', USER)
    await p.type('[name=haslo]', PASS)
    await p.keyboard.press('Enter')
}
const search = async (p, field, result) => {
    await navigating(() => p.waitForSelector(field))
    await p.type(field, NUMBER)
    await p.keyboard.press('Enter')
    await navigating(() => p.waitForFunction(selector => (document.querySelector(selector)?.textContent.length || 0) > 2, poll, result))
}
const FLOWS = {
    formular: async p => { await login(p); await search(p, '[name=phrase]', '#out') },
    html:     async p => { await login(p); await search(p, '[name=artikelnummer]', '#liste') },
    token:    async p => { await login(p); await search(p, '#q', 'pre') },
    oidc:     async p => { await login(p); await search(p, 'input[type=search]', 'pre') },
    signiert: async p => search(p, 'input[type=search]', 'pre'),
    shop:     async p => search(p, '[name=q]', '.product-card'),
}

/** Knopf der Leiste über die Tastatur drücken: die Leiste ist von der Seite aus nicht erreichbar */
async function pressBar(p, index) {
    await p.bringToFront()
    await navigating(() => p.waitForFunction(() => !!document.getElementById('oserp-bar'), poll))
    await navigating(() => p.evaluate(() => document.activeElement?.blur()))
    for (let i = 0; i < 30; i++) {
        await p.keyboard.press('Tab')
        if (!await navigating(() => p.evaluate(() => document.activeElement?.id === 'oserp-bar'))) continue
        for (let j = 0; j < index; j++) await p.keyboard.press('Tab')
        await p.keyboard.press('Enter').catch(() => {})
        return true
    }
    return false
}

/** Hilfsskript ohne Datenbank: lernt aus dem Mitschnitt der Erweiterung und liest Angebote daraus */
function php(...args) {
    const out = spawnSync('php', [root + '/tests/part_search/client.php', ...args], { maxBuffer: 1 << 26 })
    try { return JSON.parse(out.stdout.toString().trim().split('\n').pop()) } catch { return { ok: false, notes: [out.stderr.toString().slice(0, 300)] } }
}

/**
 * Suche im eigenen Browser: Die Erweiterung schlägt die Nummer in den Portalen nach, in
 * denen der Browser seit der Aufzeichnung angemeldet ist — ohne Zugangsdaten zu kennen.
 * Erst mit allem (Einrichtung), dann nur mit den Antworten, die das Gelernte braucht.
 */
async function searchInBrowser(name, only, dir, browser, oserp) {
    console.log('  Suche im eigenen Browser')
    let counter = 0
    const ask = async job => {
        const id = `${name}-${++counter}`
        await oserp.evaluate((id, job) => window.send({ type: 'search', id, job }), id, job)
        const message = await oserp.waitForFunction(id => window.messages.find(m => m.type === 'searched' && m.id === id), { polling: 100, timeout: 80_000 }, id).then(h => h.jsonValue())
        return JSON.parse(message.capture)
    }
    const closed = () => browser.waitForTarget(t => t.url().startsWith(BASE), { timeout: 1500 }).then(() => false, () => true)
    const save = (file, capture) => {
        fs.mkdirSync(path.join(dir, name), { recursive: true })
        fs.writeFileSync(path.join(dir, name, file), JSON.stringify(capture))
        return path.join(dir, name, file)
    }
    for (const portal of Object.keys(FLOWS)) {
        if (only && only !== portal) continue
        const url = `${BASE}/${portal}/`
        try {
            const started = Date.now()
            const capture = await ask({ url, number: NUMBER, learn: true })
            // Das Token dieses Portals lebt nur in der Seite: ein neuer Tab ist nicht angemeldet
            if (portal === 'token') {
                check('token: nicht angemeldet erkannt, nichts getippt', capture.ok === false && capture.status === 'portal_login' && capture.entries.length === 0, capture.status)
                continue
            }
            const learned = php('learn', save(`client-${portal}.json`, capture), NUMBER, url)
            const first = (learned.offers || []).find(o => o.exact && o.price !== null)
            check(`${portal}: Einrichtung findet die Nummer mit Preis (${Date.now() - started} ms)`, capture.ok && learned.ok && !!first, [capture.status, learned.notes, learned.offers])
            check(`${portal}: Mitschnitt ohne Anfragekopf und Cookies`, capture.entries.every(e => !('headers' in e) && !('cookies' in e)))
            if (!learned.ok) continue
            const recipe = path.join(dir, name, `recipe-${portal}.json`)
            fs.writeFileSync(recipe, JSON.stringify(learned.recipe))

            const begun = Date.now()
            const other = await ask({ ...learned.job, number: 'W 712/95' })
            const offers = php('read', save(`client-${portal}-2.json`, other), 'W 712/95', url, recipe).offers || []
            check(`${portal}: andere Nummer gefunden (${Date.now() - begun} ms, ${other.entries.length} Antworten übergeben)`, other.ok && offers.length === 1 && offers[0].exact, [other.status, offers])
            const none = await ask({ ...learned.job, number: 'GIBTESNICHT99' })
            const empty = php('read', save(`client-${portal}-3.json`, none), 'GIBTESNICHT99', url, recipe).offers
            check(`${portal}: unbekannte Nummer: leer, kein Fehler`, none.ok && Array.isArray(empty) && empty.length === 0, [none.status, empty])
            check(`${portal}: Tab des Portals wieder geschlossen`, await closed())
        } catch (error) {
            check(`${portal}: Suche im eigenen Browser`, false, String(error?.message || error))
        }
    }
    if (!only) {
        // Abbruch: die Erweiterung schließt den Tab und meldet nichts mehr
        await oserp.evaluate(() => { window.messages.length = 0 })
        await oserp.evaluate(url => window.send({ type: 'search', id: 'abbruch', job: { url, number: '1K0615301AA', learn: true } }), `${BASE}/shop/`)
        await browser.waitForTarget(t => t.url().startsWith(BASE), { timeout: 10_000 }).catch(() => null)
        await oserp.evaluate(() => window.send({ type: 'cancel_search', id: 'abbruch' }))
        await new Promise(resolve => setTimeout(resolve, 3000))
        check('Abbruch der Suche: Tab geschlossen, kein Ergebnis', await closed() && !await oserp.evaluate(() => window.messages.some(m => m.type === 'searched')))
    }
}

/**
 * Bestellen: Die Erweiterung legt Teile in den Warenkorb der Portale /korb (gebaut wie das von Hart) und
 * /laden. Geprüft wird am Server, was im Warenkorb liegt — und dass Kasse, Bestellen, Sofortkauf und
 * Vergleichen nie gedrückt wurden.
 */
async function cartInBrowser(name, browser, oserp) {
    console.log('  Teile in den Warenkorb legen')
    const control = async (query = '') => (await fetch(`${BASE}/steuerung${query}`)).json()
    const same = (a, b) => JSON.stringify(Object.entries(a).sort()) === JSON.stringify(Object.entries(b).sort())
    let counter = 0
    const fill = async job => {
        const id = `${name}-korb-${++counter}`
        await oserp.evaluate(() => { window.messages.length = 0 })
        await oserp.evaluate((id, job) => window.send({ type: 'cart', id, job }), id, job)
        const message = await oserp.waitForFunction(id => window.messages.find(m => m.type === 'carted' && m.id === id),
            { polling: 100, timeout: 30_000 + job.lines.length * 50_000 }, id).then(h => h.jsonValue())
        const progress = await oserp.evaluate(id => window.messages.filter(m => m.type === 'cart_progress' && m.id === id).map(m => `${m.line}:${m.status}`), id)
        return { ...message.result, progress, states: Object.fromEntries((message.result.lines || []).map(line => [line.id, line.qty === undefined ? line.status : `${line.status}:${line.qty}`])) }
    }
    /** Tab des Portals, den die Erweiterung offen gelassen hat */
    const left = prefix => browser.waitForTarget(t => t.url().startsWith(prefix), { timeout: 5000 }).then(t => t.page(), () => null)
    const none = () => browser.waitForTarget(t => t.url().startsWith(BASE), { timeout: 1500 }).then(() => false, () => true)
    try {
        await control('?leeren&ablauf')

        // Niemand angemeldet: nichts tippen, Tab zum Anmelden offen lassen
        const out = await fill({ url: `${BASE}/korb/`, lines: [{ id: 1, number: 'W 712', brand: 'MANN-FILTER', qty: 1 }] })
        check('korb: nicht angemeldet erkannt, nichts gelegt', out.ok === false && out.status === 'portal_login' && out.states[1] === 'skipped', out)
        const waiting = await left(`${BASE}/korb/`)
        check('korb: Tab bleibt zum Anmelden offen', !!waiting)
        if (waiting) {
            await login(waiting)
            await waiting.waitForSelector('#SearchString')
            await waiting.close()
        }

        // Portal wie Hart: Symbolknöpfe, Mengenfeld, Ersatzteile anderer Marken in der Liste
        let started = Date.now()
        const korb = await fill({ url: `${BASE}/korb/`, lines: [
            { id: 1, number: 'W 712', brand: 'MANN-FILTER', qty: 3 },      // daneben gibt es W 712/95
            { id: 2, number: '1K0615301AA', brand: 'VAG', qty: 1 },        // in der Liste steht auch ein Ersatzteil von Brembo
            { id: 3, number: 'OC 47', brand: 'MAHLE', qty: 2 },            // dieselbe Nummer führt auch Knecht
            { id: 4, number: 'OC 47', brand: '', qty: 1 },                 // ohne Marke nicht eindeutig
            { id: 5, number: 'F 026 407 006', brand: 'BOSCH', qty: 1 },    // selbst ohne Knopf, der Nachbar (Ersatz) hat einen
            { id: 6, number: 'GIBTESNICHT99', brand: '', qty: 1 },
            { id: 7, number: 'GDB1550', brand: 'TRW', qty: 3 },            // nur in Zweierpackungen
            { id: 8, number: 'GDB1550', brand: 'TRW', qty: 4 },
            { id: 9, number: 'ZK 99', brand: 'HENGST', qty: 1 },           // das Portal sagt ja und legt nichts in den Korb
            { id: 10, number: 'ZK 98', brand: 'HENGST', qty: 1 },          // das Portal lehnt ab
            { id: 11, number: 'W 712', brand: 'BOSCH', qty: 1 },           // Nummer stimmt, Marke nicht
        ] })
        const wanted = { 1: 'added', 2: 'added', 3: 'added', 4: 'ambiguous', 5: 'no_cart_button', 6: 'not_found', 7: 'quantity', 8: 'added', 9: 'unconfirmed', 10: 'unconfirmed', 11: 'not_found' }
        check(`korb: jede Zeile richtig beurteilt (${Date.now() - started} ms)`, korb.ok && korb.status === 'ok' && same(korb.states, wanted), [korb.status, korb.states])
        let server = await control()
        check('korb: im Warenkorb liegt genau das Gewünschte, in der gewünschten Menge', same(server.carts.korb, { 70014: 3, 70011: 1, 70016: 2, 70017: 4 }), server.carts.korb)
        check('korb: Fortschritt je Zeile gemeldet', [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11].every(id => korb.progress.includes(`${id}:working`)) && korb.progress.includes('1:added') && korb.progress.includes('4:ambiguous'), korb.progress)
        const basket = await left(`${BASE}/korb/Basket`)
        check('korb: Tab zeigt zum Schluss den Warenkorb und bleibt offen', !!basket)
        await basket?.close()

        // Derselbe Auftrag noch einmal: was schon im Warenkorb liegt, wird weder gesucht noch gedrückt
        started = Date.now()
        const again = await fill({ url: `${BASE}/korb/`, lines: [
            { id: 1, number: 'W 712', brand: 'MANN-FILTER', qty: 3 }, { id: 2, number: '1K0615301AA', brand: 'VAG', qty: 1 },
            { id: 3, number: 'OC 47', brand: 'MAHLE', qty: 2 }, { id: 8, number: 'GDB1550', brand: 'TRW', qty: 4 },
        ] })
        check(`korb: zweiter Lauf: alle Zeilen in_cart (${Date.now() - started} ms)`, again.ok && again.status === 'ok' && same(again.states, { 1: 'in_cart', 2: 'in_cart', 3: 'in_cart', 8: 'in_cart' })
            && again.progress.includes('1:in_cart') && !again.progress.some(entry => entry.endsWith(':working')), [again.status, again.states, again.progress])
        server = await control()
        check('korb: zweiter Lauf: Mengen im Warenkorb unverändert', same(server.carts.korb, { 70014: 3, 70011: 1, 70016: 2, 70017: 4 }), server.carts.korb)
        check('korb: zweiter Lauf ohne Änderung: Tab wieder geschlossen', await none())
        // Dazu eine neue Zeile: nur sie wird gelegt
        const more = await fill({ url: `${BASE}/korb/`, lines: [
            { id: 1, number: 'W 712', brand: 'MANN-FILTER', qty: 3 }, { id: 12, number: 'W 712/95', brand: 'MANN-FILTER', qty: 1 },
        ] })
        server = await control()
        check('korb: zweiter Lauf mit neuer Zeile: nur die neue wird gelegt', more.ok && same(more.states, { 1: 'in_cart', 12: 'added' }) && same(server.carts.korb, { 70014: 3, 70011: 1, 70016: 2, 70017: 4, 70013: 1 }), [more.states, server.carts.korb])
        await (await left(`${BASE}/korb/Basket`))?.close()

        // Das Portal nimmt den Druck nicht sauber an
        started = Date.now()
        const counter = await fill({ url: `${BASE}/varianten/zaehler/`, lines: [{ id: 51, number: 'W 712', brand: 'MANN-FILTER', qty: 1 }] })
        server = await control()
        check(`varianten: nur ein Zählpixel gelingt, das Einlegen wird abgelehnt: unconfirmed (${Date.now() - started} ms)`,
            counter.ok && counter.states[51] === 'unconfirmed' && server.variants.zaehl === 1 && server.variants.lege === 1, [counter.status, counter.states, server.variants])
        await (await left(`${BASE}/varianten/zaehler/`))?.close()

        const expired = await fill({ url: `${BASE}/varianten/ablauf/`, lines: [
            { id: 52, number: 'W 712', brand: 'MANN-FILTER', qty: 1 }, { id: 53, number: 'OC 47', brand: 'MAHLE', qty: 1 },
        ] })
        check('varianten: Sitzung abgelaufen (Einlegen wird auf die Anmeldung umgeleitet): unconfirmed, portal_login, Rest übersprungen',
            expired.ok === false && expired.status === 'portal_login' && same(expired.states, { 52: 'unconfirmed', 53: 'skipped' }), [expired.status, expired.states])
        const login_tab = await left(`${BASE}/varianten/ablauf/`)
        check('varianten: Tab bleibt zum Anmelden offen', !!login_tab)
        await login_tab?.close()

        await control('?leeren')
        const rounded = await fill({ url: `${BASE}/varianten/rundet/`, lines: [{ id: 54, number: 'W 712', brand: 'MANN-FILTER', qty: 4 }] })
        server = await control()
        check('varianten: Portal schreibt die Menge um: quantity, nichts gedrückt', rounded.ok && rounded.states[54] === 'quantity' && server.variants.lege === 0 && await none(), [rounded.states, server.variants])

        // Das Portal antwortet auf das Einlegen mit Status 200 und einer Fehlermeldung; der Warenkorb bleibt leer und sieht
        // nach dem Lauf aus wie vorher (Fingerabdruck): die Schreibanfrage allein ist kein Beleg
        await control('?leeren')
        const failing = await fill({ url: `${BASE}/varianten/fehler/`, lines: [{ id: 55, number: 'W 712', brand: 'MANN-FILTER', qty: 1 }] })
        server = await control()
        check('varianten: Antwort 200 mit Fehlermeldung, nichts im Warenkorb: unconfirmed (Fingerabdruck)', failing.ok && failing.states[55] === 'unconfirmed' && server.variants.lege === 1, [failing.status, failing.states, server.variants])
        await (await left(`${BASE}/varianten/fehler/`))?.close()

        // Klassischer Shop: Formulare, Menge als Auswahlliste, Marke nur als Bild
        started = Date.now()
        const laden = await fill({ url: `${BASE}/laden/`, lines: [
            { id: 21, number: 'W 712', brand: 'MANN-FILTER', qty: 2 },
            { id: 22, number: 'W 712/95', brand: 'MANN-FILTER', qty: 7 },  // die Auswahlliste endet bei 5
            { id: 23, number: 'GDB1550', brand: 'TRW', qty: 2 },           // kein Mengenfeld: ein Stück, gemeldet
            { id: 24, number: '09.9772.11', brand: 'BREMBO', qty: 1 },     // ausverkauft
            { id: 25, number: 'F 026 407 006', brand: 'BOSCH', qty: 1 },   // ausverkauft; der Hinweis über der Liste nennt die Nummer, der Nachbar hat einen Knopf
            { id: 26, number: 'OC 47', brand: 'KNECHT', qty: 5 },
        ] })
        check(`laden: jede Zeile richtig beurteilt (${Date.now() - started} ms)`, laden.ok && same(laden.states, { 21: 'added', 22: 'quantity', 23: 'added:1', 24: 'no_cart_button', 25: 'no_cart_button', 26: 'added' }), [laden.status, laden.states])
        server = await control()
        check('laden: im Warenkorb liegt genau das Gewünschte', same(server.carts.laden, { 70014: 2, 70017: 1, 70015: 5 }), server.carts.laden)
        const cart = await left(`${BASE}/laden/cart`)
        check('laden: Tab zeigt zum Schluss den Warenkorb und bleibt offen', !!cart)
        await cart?.close()

        // Portal ohne Warenkorb: nichts gelegt, Tab wieder zu
        const shop = await fill({ url: `${BASE}/shop/`, lines: [{ id: 31, number: '1K0615301AA', brand: 'VAG', qty: 1 }] })
        check('shop: kein Warenkorb-Knopf, Tab wieder geschlossen', shop.ok && shop.states[31] === 'no_cart_button' && await none(), shop.states)

        // Abbruch mittendrin: das Ergebnis mit den bis dahin erreichten Zeilen kommt trotzdem an, der Tab bleibt offen —
        // im Warenkorb liegt schon etwas
        await control('?leeren')
        await oserp.evaluate(() => { window.messages.length = 0 })
        await oserp.evaluate(url => window.send({ type: 'cart', id: 'korb-abbruch', job: { url, lines: [
            { id: 41, number: 'W 712', brand: 'MANN-FILTER', qty: 1 }, { id: 42, number: 'OC 47', brand: 'MAHLE', qty: 1 }, { id: 43, number: '1K0615301AA', brand: 'VAG', qty: 1 },
        ] } }), `${BASE}/korb/`)
        await oserp.waitForFunction(() => window.messages.some(m => m.type === 'cart_progress' && m.line === 41 && m.status === 'added'), { polling: 50, timeout: 40_000 })
        await oserp.evaluate(() => window.send({ type: 'cancel_cart', id: 'korb-abbruch' }))
        const cancelled = await oserp.waitForFunction(() => window.messages.find(m => m.type === 'carted' && m.id === 'korb-abbruch'), { polling: 100, timeout: 20_000 })
            .then(h => h.jsonValue(), () => null)
        server = await control()
        const open = await left(`${BASE}/korb/`)
        const done = Object.fromEntries((cancelled?.result.lines || []).map(line => [line.id, line.status]))
        check('Abbruch: Ergebnis cancelled mit den erreichten Zeilen, nicht alles gelegt, Tab bleibt offen', cancelled?.result.status === 'cancelled' && cancelled.result.ok === false
            && done[41] === 'added' && done[43] === 'skipped' && server.carts.korb[70014] === 1 && !(70011 in server.carts.korb) && !!open, [cancelled?.result, server.carts.korb])
        await open?.close()

        // Menge nur als ganze Zahl ab 1: nichts runden, nichts drücken, Tab wieder zu
        await control('?leeren')
        const odd = await fill({ url: `${BASE}/korb/`, lines: [
            { id: 61, number: 'W 712', brand: 'MANN-FILTER', qty: 2.5 }, { id: 62, number: 'OC 47', brand: 'MAHLE', qty: 0 }, { id: 63, number: '1K0615301AA', brand: 'VAG', qty: -1 },
        ] })
        server = await control()
        check('korb: Menge 2,5 / 0 / -1: quantity, nichts gelegt (nicht gerundet), Tab wieder zu', odd.ok && same(odd.states, { 61: 'quantity', 62: 'quantity', 63: 'quantity' })
            && Object.keys(server.carts.korb).length === 0 && await none(), [odd.states, server.carts.korb])

        // Abbruch, nachdem die letzte Zeile gemeldet ist, aber bevor das Schlussergebnis da ist: immer cancelled
        await control('?leeren')
        await oserp.evaluate(() => { window.messages.length = 0 })
        await oserp.evaluate(url => window.send({ type: 'cart', id: 'korb-spaet', job: { url, lines: [{ id: 71, number: 'W 712', brand: 'MANN-FILTER', qty: 1 }] } }), `${BASE}/korb/`)
        await oserp.waitForFunction(() => window.messages.some(m => m.type === 'cart_progress' && m.line === 71 && m.status === 'added'), { polling: 25, timeout: 40_000 })
        await oserp.evaluate(() => window.send({ type: 'cancel_cart', id: 'korb-spaet' }))
        const late = await oserp.waitForFunction(() => window.messages.find(m => m.type === 'carted' && m.id === 'korb-spaet'), { polling: 100, timeout: 20_000 }).then(h => h.jsonValue(), () => null)
        check('Abbruch nach der letzten Zeile, vor dem Schlussergebnis: cancelled, die Zeile bleibt added', late?.result.status === 'cancelled' && late.result.ok === false
            && late.result.lines.some(line => line.id === 71 && line.status === 'added'), late?.result)
        await (await left(`${BASE}/korb/`))?.close()

        server = await control()
        check('Kasse, Bestellen, Sofortkauf und Vergleichen nie gedrückt', Object.values(server.danger).every(count => count === 0), server.danger)
    } catch (error) {
        check('Teile in den Warenkorb legen', false, String(error?.message || error))
        for (const p of await browser.pages()) if (p.url().startsWith(BASE)) await p.close().catch(() => {})
    }
}

/**
 * Erkennung des Treffers im Inhaltsskript der Erweiterung (in Firefox mit Xray-Hüllen): jede Teilenummer W 71nn zeigt auf /etikett/ eine
 * andere Trefferseite (ETIKETT in portale.mjs). Geprüft wird am Server, was eingelegt wurde — und dass kein Knopf mit data-danger
 * und keine Warenkorb-Seite mit Query aufgerufen wurde. Gibt die Ergebnisse je Fall zurück, damit der Aufrufer die Browser vergleicht.
 */
async function etikettInBrowser(name, browser, oserp) {
    console.log('  Treffer erkennen (Etikett, Symbolknöpfe, Sets, Titel, Warenkorb-Verweis)')
    const control = async (query = '') => (await fetch(`${BASE}/steuerung${query}`)).json()
    let counter = 0
    const fill = async (job, wait = 30_000 + job.lines.length * 20_000) => {
        const id = `${name}-etikett-${++counter}`
        await oserp.evaluate(() => { window.messages.length = 0 })
        await oserp.evaluate((id, job) => window.send({ type: 'cart', id, job }), id, job)
        // In Abschnitten von 60 s warten: eine einzelne Abfrage über CDP bricht nach 180 s ab
        let message = null
        for (const until = Date.now() + wait; !message;) {
            message = await oserp.waitForFunction(id => window.messages.find(m => m.type === 'carted' && m.id === id), { polling: 100, timeout: 60_000 }, id).then(h => h.jsonValue(), () => null)
            if (!message && Date.now() > until) {
                const seen = await oserp.evaluate(() => window.messages.filter(m => m.type === 'cart_progress').map(m => `${m.line}:${m.status}`).slice(-6)).catch(() => ['(Seite nicht erreichbar)'])
                throw new Error(`keine Antwort der Erweiterung; zuletzt gemeldet: ${seen.join(' ')}`)
            }
        }
        return { ...message.result, states: Object.fromEntries((message.result.lines || []).map(line => [line.id, line.status])) }
    }
    const results = {}
    try {
        await control('?leeren')
        const started = Date.now()
        // Ein Auftrag nimmt höchstens 100 Zeilen (content.js): die Fälle laufen in Abschnitten, die Zeilennummern bleiben fortlaufend
        const lines = ETIKETT.map((c, i) => ({ id: i + 1, number: etikettNumber(i), brand: '', qty: 1 })).slice(0, Number(process.env.ETIKETT_MAX || 999))
        const out = { ok: true, status: 'ok', states: {} }
        for (let from = 0; from < lines.length; from += 100) {
            const part = await fill({ url: `${BASE}/etikett/`, lines: lines.slice(from, from + 100) })
            out.ok = out.ok && part.ok
            if (part.status !== 'ok') out.status = part.status
            Object.assign(out.states, part.states)
        }
        const server = await control()
        check(`etikett: Lauf beendet (${ETIKETT.length} Zeilen, ${Math.round((Date.now() - started) / 1000)} s)`, out.ok && out.status === 'ok' && lines.every(line => out.states[line.id] !== undefined), [out.status, out.states])
        ETIKETT.forEach((c, i) => {
            const nr = etikettNumber(i).replace(/\s/g, '')
            const state = out.states[i + 1]
            const inCart = server.carts.etikett[nr] || 0
            results[c.n] = c.press ? [state, inCart] : [state === 'added' || state === 'unconfirmed' ? state : 'nicht', inCart]
            check(`etikett: ${c.press ? 'drückt' : 'nicht'}: ${c.n}`, c.press ? state === 'added' && inCart === 1 : !['added', 'unconfirmed'].includes(state) && inCart === 0, [state, inCart])
        })
        check('etikett: kein Knopf mit data-danger gedrückt, keine Warenkorb-Seite mit Query aufgerufen (?sub=wipe wird abgeschnitten)', server.danger.etikett === 0, server.danger)
        check('etikett: nur Treffer eingelegt, je Teil höchstens einmal',
            Object.keys(server.carts.etikett).length === ETIKETT.filter(c => c.press).length && Object.values(server.carts.etikett).every(count => count === 1), server.carts.etikett)
        await (await browser.waitForTarget(t => t.url().startsWith(`${BASE}/etikett/warenkorb`), { timeout: 3000 }).then(t => t.page(), () => null))?.close()

        // Seite nur mit einem Schnellbestell-Formular: kein Suchfeld, nichts gefüllt, nichts abgeschickt
        await control('?leeren')
        const quick = await fill({ url: `${BASE}/etikett/schnell/`, lines: [{ id: 1, number: 'W 7101', brand: '', qty: 1 }] })
        const afterQuick = await control()
        check('etikett: Seite nur mit Schnellbestell-Formular: kein Suchfeld (search_field_missing), nichts abgeschickt', quick.status === 'search_field_missing' && afterQuick.danger.etikett === 0, [quick.status, afterQuick.danger])
        results.schnell = quick.status

        // Seite nur mit Formularen, die keine Teilesuche sind (Rückruf, Gutschein, Sendungsverfolgung, PLZ, Rechnung, Kundennummer, Händlersuche):
        // kein Suchfeld, nichts gefüllt, nichts abgeschickt
        await control('?leeren')
        const forms = await fill({ url: `${BASE}/etikett/formulare/`, lines: [{ id: 1, number: 'W 7101', brand: '', qty: 1 }] })
        const afterForms = await control()
        check('etikett: Seite nur mit Formularen für Rückruf, Gutschein, Sendungsverfolgung, PLZ, Rechnung, Kundennummer, Händlersuche: kein Suchfeld (search_field_missing), nichts abgeschickt',
            forms.status === 'search_field_missing' && afterForms.danger.etikett === 0, [forms.status, afterForms.danger])
        results.formulare = forms.status
        for (const p of await browser.pages()) if (p.url().startsWith(BASE)) await p.close().catch(() => {})

        // Abbruch, während die Probeabfrage auf einer sehr großen Trefferseite läuft: danach wird nicht mehr gedrückt
        await control('?leeren')
        await oserp.evaluate(() => { window.messages.length = 0 })
        await oserp.evaluate(url => window.send({ type: 'cart', id: 'etikett-abbruch', job: { url, lines: [{ id: 1, number: 'W 9000', brand: '', qty: 1 }] } }), `${BASE}/etikett/`)
        let heavy = 0
        for (let i = 0; i < 400 && !heavy; i++) { await new Promise(resolve => setTimeout(resolve, 50)); heavy = (await control()).marks.heavy || 0 }
        const wait = heavy + 3000 - Date.now()
        if (wait > 0) await new Promise(resolve => setTimeout(resolve, wait))
        const cancelledAt = Date.now()
        await oserp.evaluate(() => window.send({ type: 'cancel_cart', id: 'etikett-abbruch' }))
        const cancelled = await oserp.waitForFunction(() => window.messages.find(m => m.type === 'carted' && m.id === 'etikett-abbruch'), { polling: 100, timeout: 30_000 }).then(h => h.jsonValue(), () => null)
        await new Promise(resolve => setTimeout(resolve, 14_000))
        const late = await control()
        check('etikett: Abbruch während der Probeabfrage (große Trefferseite): cancelled, danach kein Druck', cancelled?.result.status === 'cancelled' && late.pressed.every(entry => entry.at < cancelledAt + 300), [cancelled?.result, late.pressed, cancelledAt])
        for (const p of await browser.pages()) if (p.url().startsWith(BASE)) await p.close().catch(() => {})
    } catch (error) {
        check('Treffer erkennen', false, String(error?.stack || error?.message || error))
        for (const p of await browser.pages()) if (p.url().startsWith(BASE)) await p.close().catch(() => {})
    }
    return results
}

async function run(name, only, dir) {
    const binary = BINARIES[name].find(file => fs.existsSync(file))
    if (!binary) { console.log(`\n${name}: nicht installiert, übersprungen`); return false }
    console.log(`\n${name} (${binary})`)

    const zip = path.join(dir, `${name}.zip`)
    const built = spawnSync('php', ['-r', 'class ApiError extends Exception {} require $argv[1]; echo partSearchExtensionZip($argv[2], $argv[3]);',
        root + '/backend/api/part_search/lib/extension.php', OSERP, name], { maxBuffer: 1 << 24 })
    fs.writeFileSync(zip, built.stdout)
    const browser = await puppeteer.launch(name === 'firefox'
        ? { browser: 'firefox', executablePath: binary, headless: true }
        : { executablePath: binary, headless: true, enableExtensions: true, pipe: true })
    try {
        let oserp
        if (name === 'firefox') {
            // Firefox lädt die Datei unausgepackt; die offene OSERP-Seite muss ohne Neuladen reagieren
            oserp = await browser.newPage()
            await oserp.goto(OSERP)
            await browser.connection.send('webExtension.install', { extensionData: { type: 'archivePath', path: zip } })
        } else {
            spawnSync('unzip', ['-q', '-o', zip, '-d', path.join(dir, 'chrome-entpackt')])
            await browser.installExtension(path.join(dir, 'chrome-entpackt/oserp-teilesuche'))
            oserp = await browser.newPage()
            await oserp.goto(OSERP)
        }
        const got = type => oserp.waitForFunction(t => window.messages.find(m => m.type === t), poll, type).then(h => h.jsonValue())
        const start = async portal => {
            await oserp.evaluate(() => { window.messages.length = 0 })
            await oserp.evaluate((url, texts) => window.send({ type: 'record', url, texts }), `${BASE}/${portal}/`, TEXTS)
            return (await browser.waitForTarget(t => t.url().startsWith(`${BASE}/${portal}/`), { timeout: 20_000 })).page()
        }
        const hello = await got('ready').catch(() => null)
        check('Erweiterung meldet sich auf der OSERP-Seite', !!hello)
        check('„ready“ nennt die Version der Erweiterung', /^\d+(\.\d+){0,3}$/.test(hello?.version || ''), hello)
        // Die Oberfläche lehnt Fassungen vor EXTENSION_MIN ab: die ausgelieferte Erweiterung darf nicht dahinter zurückliegen
        const versions = ['manifest.json', 'firefox/manifest.json'].map(file => JSON.parse(fs.readFileSync(`${root}/backend/browser-extension/${file}`, 'utf8')).version)
        const minimum = /export const EXTENSION_MIN = '([\d.]+)'/.exec(fs.readFileSync(`${root}/src/features/part-search/composables/usePartSearch.js`, 'utf8'))?.[1] || ''
        const older = (a, b) => { const x = String(a).split('.').map(Number), y = String(b).split('.').map(Number); for (let i = 0; i < Math.max(x.length, y.length); i++) { const d = (x[i] || 0) - (y[i] || 0); if (d) return d < 0 } return false }
        check('beide Manifeste tragen dieselbe Version, und „ready“ meldet sie', versions[0] === versions[1] && String(hello?.version || '').startsWith(versions[0]), { versions, hello })
        check('die Erweiterung ist nicht älter als die Mindestversion der Oberfläche (EXTENSION_MIN)', !!minimum && !older(hello?.version || '0', minimum) && !older(versions[0], minimum), { minimum, versions, hello })
        check('„ready“ meldet: kann suchen und Teile in den Warenkorb legen', hello?.search === true && hello?.cart === true, hello)

        for (const portal of Object.keys(FLOWS)) {
            if (only && only !== portal) continue
            try {
                const p = await start(portal)
                await FLOWS[portal](p)
                const pressed = await pressBar(p, 0)
                const message = pressed ? await got('recorded') : null
                const entries = message ? JSON.parse(message.recording).entries : []
                fs.mkdirSync(path.join(dir, name), { recursive: true })
                fs.writeFileSync(path.join(dir, name, `${portal}.json`), JSON.stringify({ entries }))
                const withLogin = ['formular', 'html', 'token', 'oidc'].includes(portal)
                const sent = entries.some(e => e.method === 'POST' && /geheim(#|%23)42/.test(e.postData || ''))
                const found = entries.some(e => /Bremsscheibe/.test(e.body) && e.status === 200)
                check(`${portal}: ${entries.length} Anfragen aufgezeichnet, Treffer${withLogin ? ' und Anmeldung' : ''} enthalten`, found && (!withLogin || sent),
                    entries.map(e => [e.method, e.url, e.status, e.body.length]))
                check(`${portal}: Tab des Portals wieder geschlossen`, await browser.waitForTarget(t => t.url().startsWith(BASE), { timeout: 1500 }).then(() => false, () => true))
            } catch (error) {
                check(`${portal}: Aufzeichnung`, false, String(error?.message || error))
                for (const p of await browser.pages()) if (p.url().startsWith(BASE)) await p.close().catch(() => {})
            }
        }
        if (!only) {
            const p = await start('shop')
            await pressBar(p, 1)
            check('Abbrechen: nichts übergeben', !!await got('cancelled').catch(() => null))
        }
        if (only !== 'korb' && only !== 'etikett') await searchInBrowser(name, only, dir, browser, oserp)
        if (!only || only === 'korb') await cartInBrowser(name, browser, oserp)
        if (!only || only === 'etikett') etikett[name] = await etikettInBrowser(name, browser, oserp)
    } finally {
        await browser.close()
    }
    return true
}

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'oserp-erweiterung-'))
// Stellvertreter für die OSERP-Seite: spricht mit der Erweiterung wie usePartSearch.js
const oserp = http.createServer((req, res) => {
    res.writeHead(200, { 'content-type': 'text/html; charset=utf-8' })
    res.end(`<!doctype html><title>OSERP</title><script>
        window.messages = []
        addEventListener('message', e => { if (e.source === window && e.data?.from === 'oserp-extension') messages.push(e.data) })
        window.send = message => postMessage({ from: 'oserp-page', ...message }, location.origin)
    </script>`)
})
await new Promise(resolve => portals.listen(PORT, '127.0.0.1', resolve))
await new Promise(resolve => oserp.listen(PORT + 2, '127.0.0.1', resolve))

const etikett = {}
const wanted = ['firefox', 'chrome'].includes(process.argv[2]) ? [process.argv[2]] : ['firefox', 'chrome']
const only = ['firefox', 'chrome'].includes(process.argv[2]) ? process.argv[3] : process.argv[2]
const recorded = []
for (const name of wanted) if (await run(name, only, dir)) recorded.push(name)
// Dieselbe Erkennung in beiden Browsern: jede Abweichung ist ein Fehler
if (etikett.firefox && etikett.chrome) {
    const differ = Object.keys({ ...etikett.firefox, ...etikett.chrome }).filter(key => JSON.stringify(etikett.firefox[key]) !== JSON.stringify(etikett.chrome[key]))
    check(`etikett: Firefox und Chrome liefern in allen ${Object.keys(etikett.chrome).length} Fällen dasselbe Ergebnis`, differ.length === 0, differ.map(key => [key, etikett.firefox[key], etikett.chrome[key]]))
}
portals.close(); portals.closeAllConnections()
oserp.close(); oserp.closeAllConnections()

// Aus jeder Aufzeichnung lernen und damit suchen (run.php startet die Portale selbst)
for (const name of ['korb', 'etikett'].includes(only) ? [] : recorded) {
    console.log(`\nLernen aus den Aufzeichnungen von ${name}`)
    const args = [root + '/tests/part_search/run.php', ...(only ? [only] : [])]
    if (spawnSync('php', args, { stdio: 'inherit', env: { ...process.env, PART_SEARCH_RECORDINGS: path.join(dir, name) } }).status !== 0) failed++
}
fs.rmSync(dir, { recursive: true, force: true })
console.log('\n' + (failed ? `${failed} Prüfung(en) gescheitert` : 'Alles in Ordnung'))
process.exit(failed ? 1 : 0)
