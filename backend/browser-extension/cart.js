// backend/browser-extension/cart.js
//
// Bestellen: Teile im Portal des Lieferanten in den Warenkorb legen. Ablauf,
// gemeinsam für Chrome (background.js) und Firefox (firefox/background.js).
// Zuerst sieht die Erweiterung im Warenkorb nach, was schon drin liegt (nur
// lesen). Dann sucht sie für jede Zeile die Teilenummer wie bei der Suche im
// eigenen Browser (search.js), lässt pilot.js den Treffer finden, die Menge
// eintragen und „In den Warenkorb“ drücken, und wartet ab, ob das Portal das
// Teil annimmt. Zum Schluss öffnet sie den Warenkorb und sieht nach, was drin
// steht; der Tab bleibt offen und kommt nach vorn.
//
// Kasse, Bestellen und Sofortkauf drückt die Erweiterung nie: abgeschickt wird
// die Bestellung vom Benutzer selbst. Angemeldet ist ebenfalls er — die
// Erweiterung kennt weder Benutzername noch Passwort.
//
// „driver“ wie in search.js, mit zwei Zusätzen:
//   pilot(action, args, once)  once: genau ein Versuch, auch wenn die Antwort ausbleibt (für den Druck auf den Knopf)
//   stats().writes             [{host, path, status, to}] abgeschickte Änderungen (alles außer GET); path: Pfad und
//                              Query der Anfrage; status 0 = läuft noch, -1 = gescheitert; to: Ziel einer Weiterleitung

/**
 * Sieht die Schreibanfrage nach „Teil in den Warenkorb“ aus (und nicht nach Zählpixel, Sitzungsverlängerung, Preisberechnung,
 * Mengen-Neuberechnung, Gutschein, Leeren)? Pfad und Query werden in Wörter zerlegt (an allem, was kein Buchstabe ist, und an
 * Binnenmajuskeln: /Basket/AddToBasket → basket add to basket).
 * Zuerst die Ausschlüsse, sie gelten immer — auch wenn ein Wort wie „add“ vorkommt (/cart/add-coupon, /wishlist/add):
 *   Mess- und Zählanfragen (collect, analytics, track, event, matomo, pixel, beacon, gtm, /tr, log, stat) und Wörter für eine
 *   andere Operation (remove, update, coupon, wishlist, address, newsletter, note, gift, wrap, message, aktualizuj, wyczysc, leeren …), auch zusammengeschrieben
 *   (removeitem, updatecart, addcoupon, addtowishlist).
 * Hinzufügen ist dann: ein Hinzufügen-Verb („add“, „dodaj“, „hinzufügen“ …) zusammen mit einem Warenkorb- oder Positions-Wort im Pfad
 * oder in der Query (nicht /review/add, /user/add), oder ein zusammengeschriebenes Wort wie
 * addtocart/additem/dodajdokoszyka/tobasket — nicht „address“, „additional“, „addon“ —, oder ein Warenkorb-Wort zusammen mit einem
 * Wort für die Position (items, entries, line-item, position) ohne ein weiteres Wort für eine andere Operation. Ein nacktes
 * Warenkorb-Wort (/api/cart, /ajax/koszyk, /checkout/cart) ist kein Hinzufügen; Ausnahme /api/basket (so legt ein Katalogportal ein).
 */
function oserpCartAdds(path) {
    const text = String(path || '')
    const words = text.replace(/(?<=\p{Ll})(?=\p{Lu})/gu, ' ').toLowerCase().split(/[^\p{L}]+/u).filter(Boolean)
    // Messen und Zählen: nie ein Hinzufügen, auch wenn add_to_cart in der Query steht
    if (/^\/tr(?:[/?]|$)/i.test(text)) return false
    if (words.some(word => /^(?:collect|analytic|track|event|matomo|pixel|beacon|gtm|logs?|logging|stats?|statistic|telemetry|metric)/.test(word))) return false
    // Wörter für eine andere Operation: gelten immer
    const counter = /^(?:review|comment|rating|bewertung|kommentar|opinia|komentarz|feedback|remove|delete|clear|empty|leer|loesch|lösch|wyczy|usun|usuń|entfern|reset|restore|update|updat|change|edit|aktualis|aktualiz|przelicz|zmien|zmień|recalc|calc|refresh|odswiez|coupon|voucher|gutschein|rabatt|kupon|promo|discount|shipping|versand|estimate|save|speicher|sync|merge|wishlist|wunsch|merkzettel|notepad|watchlist|favor|ulubion|schowek|compare|vergleich|newsletter|notify|benachrichtig|address|adresse|login|logout|cancel|payment|paypal|paid)|^(?:pay|del|notes?|notiz\w*|messages?|nachricht\w*|geschenk\w*|wrap\w*|gifts?(?:wrap\w*|messages?|notes?|options?)?|giftwrap\w*)$/
    const verb = /^(?:add|added|insert|append|put|dodaj|hinzu|hinzufuegen|hinzufügen|legen|einlegen|ablegen|wloz|włóż)$/
    const glued = /^(?:add|dodaj|hinzu|insert)(?:to|do|in|into|den|the)?(?:cart|basket|korb|warenkorb|koszyk|bufor|item|product|position|article|artikel|produkt|towar|part|line|entry|entries)|^(?:to|do)(?:cart|basket|warenkorb|koszyk)|^buy(?:product|item|article)/
    // Zusammengeschrieben: removeitem, updatecart, addcoupon, addtowishlist → das Verb vorn abziehen und noch einmal prüfen
    const stripped = word => word.replace(/^(?:add|dodaj|hinzu|insert|apply|set|do)(?:to|do|in|into|den|the)?/, '')
    if (words.some(word => counter.test(word) || counter.test(stripped(word)))) return false
    const cart = /^(?:(?:shopping)?(?:cart|basket)s?$|warenkorb|einkaufswagen|einkaufskorb|korb|koszyk|bufor)/
    const item = /^(?:items?|entry|entries|line|lines|position|positions|pos|posten|pozycj|product|products|produkt|produkte)/
    if (words.some(word => glued.test(word))) return true
    // Ein Hinzufügen-Verb allein ist keines (/review/add, /user/add): Pfad oder Query nennen zugleich einen Warenkorb oder eine Position
    const place = /position|posten|pozycj|artikel|article|^(?:items?|entry|entries|lines?|pos)$|cart|basket|warenkorb|einkaufs(?:wagen|korb)|korb|koszyk|bufor/
    if (words.some(word => verb.test(word)) && words.some(word => place.test(word))) return true
    // Nur der Warenkorb mit einem Positions-Wort, und keines der Wörter, die eine Abfrage oder Rechnung meinen
    const weak = /^(?:count|session|compute|price|prices|pricing|total|totals|status|info|summary|view|show|list|load|get|mini|check(?!out)|validate|token|create|init|anlegen|availability|stock)/
    if (words.some(word => cart.test(word)) && words.some(word => item.test(word)) && !words.some(word => weak.test(word))) return true
    return /^\/api\/basket\/?$/i.test(text.split('?')[0])
}
/** Ziel einer Weiterleitung, das nach Anmeldung aussieht: die Sitzung ist abgelaufen */
const OSERP_LOGIN_PATH = /login|logon|signin|sign-in|anmeld|logowan|auth/i

/**
 * @param {object} driver go(url), pilot(action, args, once), stats()
 * @param {{url: string, lines: {id: number|string, number: string, brand?: string, qty?: number}[]}} job
 * @param {() => boolean} cancelled
 * @param {(line: number|string, status: string) => void} progress je Zeile: 'working', danach ihr Ergebnis
 * @returns {Promise<{ok: boolean, status: string, touched: boolean, lines: {id: number|string, status: string, qty?: number}[]}>}
 *          status: 'ok' | 'portal_login' | 'search_field_missing' | 'browser_error' | 'cancelled'
 *          touched: im Warenkorb des Portals hat sich etwas getan (auch: ein Druck, dessen Ausgang unbekannt ist) — der Tab soll offen bleiben
 *          status cancelled: gilt immer, wenn der Abbruch vor dem Schlussergebnis kam (auch wenn alle Zeilen schon durch sind)
 *          lines[].status: 'added' | 'unconfirmed' (gedrückt, aber das Portal hat es nicht erkennbar angenommen)
 *                          | 'in_cart' (lag vor dem Lauf schon im Warenkorb: weder gesucht noch gedrückt)
 *                          | 'not_found' | 'no_cart_button' | 'ambiguous'
 *                          | 'quantity' (die Menge ist keine ganze Zahl ab 1 — sie wird nie gerundet — oder passt nicht ins Mengenfeld)
 *                          | 'skipped' (nicht mehr versucht); qty: gelegte Menge, wenn sie von der gewünschten abweicht
 */
async function oserpCart(driver, job, cancelled, progress) {
    const sleep = ms => new Promise(resolve => setTimeout(resolve, ms))
    const site = host => String(host || '').split('.').slice(-2).join('.')
    const lines = (job.lines || []).map(line => ({ id: line.id, status: 'skipped' }))
    let touched = false
    // Index der Zeile, bei der gerade gedrückt wird: eine Ausnahme dabei heisst „berührt, Ausgang unbekannt“, nicht „übersprungen“
    let pressing = -1
    const end = (ok, status) => ({ ok, status, touched, lines })
    let home = ''
    try { home = site(new URL(job.url).hostname) } catch { /* ohne Adresse scheitert schon die Suche */ }

    /** Wartet, bis die Seite nach driver.go() geladen ist und das Portal Ruhe gibt */
    const settle = async before => {
        for (const until = Date.now() + 10_000; Date.now() < until && !cancelled();) {
            await sleep(250)
            const now = driver.stats()
            if (now.requests > before.requests && now.open === 0 && Date.now() - now.last > 900 && (await driver.pilot('state'))?.loaded) break
        }
    }

    /**
     * Was im Warenkorb des Portals liegt: je Nummer des Auftrags, ob die Seite sie zeigt. Nur lesen (GET).
     * Von der aktuellen Seite aus: Verweis zum Warenkorb suchen, hingehen, nachsehen. null, wenn sich der Warenkorb
     * nicht lesen lässt (niemand angemeldet, kein Verweis, Weiterleitung auf eine Anmeldung); sonst {found, mark}:
     * found je Nummer, mark der Fingerabdruck des Hauptinhalts der Seite (siehe cart_has in pilot.js)
     */
    const readCart = async () => {
        let link = null
        for (const until = Date.now() + 2500; ;) {
            link = await driver.pilot('cart_link')
            if (link?.href || Date.now() > until || cancelled()) break
            await sleep(500)
        }
        if (!link?.href) return null
        const before = driver.stats()
        await driver.go(link.href)
        await settle(before)
        if (cancelled()) return null
        // Bis zu dreimal im Abstand von etwa 600 ms lesen; übernommen wird, sobald zwei Lesungen hintereinander denselben
        // Fingerabdruck haben (sonst die letzte): manche Warenkörbe zeigen erst ein Gerüst und füllen sich nach und nach
        let last = null
        for (let read = 0; read < 3; read++) {
            if (read) { await sleep(600); if (cancelled()) return null }
            const state = await driver.pilot('state')
            if (!state || state.password) return null
            const seen = await driver.pilot('cart_has', { numbers: (job.lines || []).map(line => line.number) })
            if (!Array.isArray(seen?.found)) return null
            // Weitergeleitet (auf die Anmeldung, die Startseite): das war nicht der Warenkorb
            try {
                const wanted = new URL(link.href).pathname.replace(/\/+$/, '').toLowerCase()
                if (new URL(seen.url).pathname.replace(/\/+$/, '').toLowerCase() !== wanted) return null
            } catch { return null }
            const now = { found: seen.found, mark: String(seen.mark || '') }
            if (last && last.mark === now.mark) return now
            last = now
        }
        return last
    }

    /** Legt das gesuchte Teil der geöffneten Trefferliste in den Warenkorb */
    const put = async (line, index) => {
        const qty = Number(line.qty)
        const wish = { number: line.number, brand: line.brand || '', qty }
        // Erst nur nachsehen — das darf sich wiederholen. Die Trefferliste baut sich bei manchen Portalen erst
        // nach und nach auf: ohne Fund länger warten als bei einer Liste, die schon steht
        let look = null
        let listed = 0
        for (const until = Date.now() + 5000; ;) {
            if (cancelled()) return null
            look = await driver.pilot('cart', { ...wish, probe: true })
            if (look?.status === 'probe' || Date.now() > until) break
            if (look?.status === 'ambiguous' || look?.status === 'no_cart_button') listed ||= Date.now()
            if (listed && Date.now() - listed > 1500) break
            await sleep(400)
        }
        // Kam der Abbruch während der Probeabfrage, wird nicht mehr gedrückt
        if (cancelled()) return null
        if (look?.status !== 'probe') return { status: ['no_cart_button', 'ambiguous'].includes(look?.status) ? look.status : 'not_found' }
        if (!look.fits) return { status: 'quantity' }
        // Dann genau einmal drücken. Bleibt die Antwort aus (die Seite wechselt gerade), wird nicht wiederholt:
        // ein zweiter Druck legte das Teil doppelt in den Warenkorb. Ob das Teil angenommen ist, entscheiden die Belege unten
        const before = driver.stats()
        pressing = index
        const answer = await driver.pilot('cart', wish, true) || { status: 'clicked', badge: look.badge, qty: look.qty_field ? qty : 1 }
        if (answer.status !== 'clicked') pressing = -1
        if (answer.status !== 'clicked') return { status: ['no_cart_button', 'ambiguous', 'quantity'].includes(answer.status) ? answer.status : 'not_found' }
        touched = true
        // Angenommen ist das Teil, wenn das Portal eine Änderung am Warenkorb bestätigt (Schreibanfrage mit Warenkorb-
        // Pfad, Erfolg; eine Weiterleitung nur, wenn sie nicht zur Anmeldung führt) oder der Warenkorb im Seitenkopf
        // anders aussieht. Jede andere erfolgreiche Schreibanfrage (Zählpixel, Sitzung, Preisberechnung) ist kein Beleg
        const pressed = Date.now()
        let taken = false
        let refused = false
        for (;;) {
            await sleep(200)
            const now = driver.stats()
            const sent = now.writes.slice(before.writes.length).filter(write => !home || site(write.host) === home)
            taken = sent.some(write => oserpCartAdds(write.path) && ((write.status >= 200 && write.status < 300)
                || (write.status >= 300 && write.status < 400 && !OSERP_LOGIN_PATH.test(write.to || ''))))
            refused = !taken && sent.length > 0 && sent.every(write => write.status >= 400 || write.status < 0)
            if (!taken && !refused) {
                const badge = await driver.pilot('cart_badge')
                taken = typeof badge === 'string' && badge !== '' && badge !== answer.badge
            }
            const waited = Date.now() - pressed
            const busy = now.open > 0 || Date.now() - now.last < 700 || sent.some(write => write.status === 0)
            // Fertig, sobald das Portal geantwortet hat und Ruhe ist; kommt nichts, nach ein paar Sekunden aufgeben
            if (((taken || refused) && !busy) || (!busy && waited > 4000) || waited > 9000 || cancelled()) break
        }
        pressing = -1
        // Zeigt die Seite jetzt eine Anmeldung, ist die Sitzung abgelaufen: nicht weitermachen
        if (!taken && !cancelled() && (await driver.pilot('state'))?.password) return { status: 'unconfirmed', login: true, ...(answer.qty !== qty ? { qty: answer.qty } : {}) }
        return { status: taken ? 'added' : 'unconfirmed', ...(answer.qty !== qty ? { qty: answer.qty } : {}) }
    }

    try {
        // Stand des Warenkorbs vor dem ersten Druck: was schon drin liegt, wird nicht noch einmal gelegt (mehrere
        // Läufe, Seite neu geladen, ein zweiter Benutzer). Nicht lesbar: unbekannt, es geht wie sonst weiter
        let was = null
        if ((job.lines || []).length) {
            const first = driver.stats()
            await driver.go(job.url)
            await settle(first)
            was = await readCart()
        }
        const wasFound = was?.found || null
        for (const [index, line] of (job.lines || []).entries()) {
            if (cancelled()) return end(false, 'cancelled')
            if (wasFound?.[index]) {
                lines[index] = { id: line.id, status: 'in_cart' }
                progress(line.id, 'in_cart')
                continue
            }
            // Nur ganze Mengen ab 1 gehen ins Portal: nie runden, nie raten
            if (!Number.isSafeInteger(Number(line.qty)) || Number(line.qty) < 1) {
                lines[index] = { id: line.id, status: 'quantity' }
                progress(line.id, 'quantity')
                continue
            }
            progress(line.id, 'working')
            const found = await oserpSearch(driver, { url: job.url, number: line.number }, cancelled)
            // Niemand angemeldet oder kein Suchfeld: das gilt für alle weiteren Zeilen
            if (!found.ok) return end(false, found.status)
            const { login, ...result } = await put(line, index) || { status: null }
            if (!result.status) return end(false, 'cancelled')
            lines[index] = { id: line.id, ...result }
            progress(line.id, result.status)
            if (login) return end(false, 'portal_login')
        }

        // Zum Schluss den Warenkorb zeigen und nachsehen, was drin steht
        if (touched && !cancelled()) {
            const now = await readCart()
            if (now) {
                const after = now.found
                // Nur wenn der Warenkorb Nummern zeigt, lässt sich aus einer fehlenden etwas schließen
                const shows = after.some(Boolean)
                // Der Warenkorb als Zeuge: war er vorher lesbar und sieht er nachher genauso aus, ist nichts dazugekommen
                // (das Portal hat eine Fehlermeldung mit Status 200 geschickt, die Schreibanfrage war etwas anderes)
                const same = !!was?.mark && was.mark === now.mark
                lines.forEach((line, index) => {
                    if (!['added', 'unconfirmed'].includes(line.status)) return
                    // Vorher nicht drin, jetzt drin: das ist der beste Beleg
                    if (wasFound && !wasFound[index] && after[index]) line.status = 'added'
                    else if (line.status === 'added' && !after[index] && (shows || same)) line.status = 'unconfirmed'
                })
            }
        }
        // Kam der Abbruch, bevor das Schlussergebnis fertig ist, lautet es cancelled — auch wenn alle Zeilen schon durch sind
        return cancelled() ? end(false, 'cancelled') : end(true, 'ok')
    } catch {
        // Tab geschlossen oder der Browser gibt die Seite nicht her: melden, was bis dahin geschehen ist.
        // Ein Druck, dessen Ausgang unbekannt ist, ist berührt (der Tab bleibt offen) und nicht bestätigt
        if (pressing >= 0 && lines[pressing]) { lines[pressing] = { id: lines[pressing].id, status: 'unconfirmed' }; touched = true }
        return end(false, cancelled() ? 'cancelled' : 'browser_error')
    }
}
