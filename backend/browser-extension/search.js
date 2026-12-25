// backend/browser-extension/search.js
//
// Suche im eigenen Browser: Ablauf, gemeinsam für Chrome (background.js) und
// Firefox (firefox/background.js). Für Portale, die Abfragen vom Server
// abweisen. Die Erweiterung öffnet das Portal in einem Tab im Hintergrund,
// lässt pilot.js die Teilenummer ins Suchfeld eintragen und liest mit, was das
// Portal antwortet. Angemeldet ist der Benutzer selbst — die Erweiterung kennt
// weder Benutzername noch Passwort.
//
// Wie der Tab geöffnet, bedient und mitgelesen wird, bringt jeder Browser als
// „driver“ mit:
//   go(url)              Adresse im Tab öffnen
//   pilot(action, args)  pilot.js im Tab aufrufen; null, solange die Seite lädt (jeder Aufruf läuft höchstens einmal
//                        in der Seite — außer in Firefox nach einem Seitenwechsel, siehe cart.js)
//   stats()              {requests, open, last, check, hits: Map(Adresse → fertige Antworten)}

/** Adresse ohne Parameter; Kennungen im Pfad zählen nicht mit (wie partSearchUrlKey in source.php) */
function oserpUrlKey(address) {
    try {
        const url = new URL(address)
        return url.hostname + url.pathname.replace(/\/(?=[^/]*\d)[^/]+/g, '/*')
    } catch { return '' }
}

/**
 * @param {object} driver siehe oben
 * @param {{url: string, number: string, expect?: string[], page?: boolean, learn?: boolean}} job
 *        expect: Adressen der Antworten mit den Treffern; learn: alles mitschneiden (Einrichtung)
 * @param {() => boolean} cancelled
 * @returns {Promise<{ok: boolean, status?: string, html?: string, url?: string}>}
 */
async function oserpSearch(driver, job, cancelled) {
    const sleep = ms => new Promise(resolve => setTimeout(resolve, ms))
    const deadline = Date.now() + (job.learn ? 60_000 : 35_000)
    const expect = job.learn ? [] : (job.expect || []).filter(Boolean)
    const stop = { ok: false, status: 'cancelled' }

    await driver.go(job.url)

    // Warten, bis das Suchfeld da ist — oder feststeht, dass das Portal erst eine Anmeldung will
    let state = null
    let asksSince = 0
    for (const end = Date.now() + 15_000; ;) {
        if (cancelled()) return stop
        state = await driver.pilot('state')
        if (state?.search) break
        // Anmeldemaske oder Sicherheitsprüfung: kurz abwarten, manche Portale leiten gleich weiter
        if (state?.password || state?.check) asksSince ||= Date.now()
        else asksSince = 0
        if ((asksSince && Date.now() - asksSince > (state.check ? 12_000 : 1500)) || Date.now() > end) break
        await sleep(300)
    }
    if (!state?.search) {
        return { ok: false, status: state?.password || state?.check || driver.stats().check ? 'portal_login' : 'search_field_missing' }
    }
    // Einzelseiten-Anwendungen zeigen das Feld, bevor sie fertig sind
    await sleep(400)
    if (cancelled()) return stop

    const before = driver.stats()
    if (!await driver.pilot('type', { number: job.number })) return { ok: false, status: 'search_field_missing' }
    const typed = Date.now()
    let pressed = false
    for (;;) {
        if (cancelled()) return stop
        const now = driver.stats()
        const moved = now.requests > before.requests
        if (!moved && !pressed && Date.now() - typed > 2500) {
            pressed = true
            await driver.pilot('submit')
        }
        if (expect.length) {
            if (expect.every(key => (now.hits.get(key) || 0) > (before.hits.get(key) || 0))) break
        } else if (moved && now.open === 0 && Date.now() - now.last > 1200) {
            break
        }
        // Nichts ist passiert, oder das Portal fragt ohne Ende weiter
        if ((!moved && Date.now() - typed > 6000) || Date.now() - typed > (expect.length ? 15_000 : 12_000) || Date.now() > deadline) break
        await sleep(150)
    }
    // Antwort zu Ende lesen und die Seite die Treffer zeichnen lassen
    await sleep(job.learn ? 1200 : 600)
    const page = job.learn || job.page ? await driver.pilot('html') : null
    return { ok: true, html: page?.html || '', url: page?.url || state.url }
}

/**
 * Was an OSERP geht: beim Suchen nur die Antworten mit den Treffern, beim
 * Einrichten alle. Anfragekopf und Cookies bleiben im Browser — damit auch die
 * Sitzung des Benutzers im Portal.
 */
function oserpSearchEntries(entries, job) {
    const expect = new Set(job.learn ? [] : job.expect || [])
    return entries
        .filter(e => !/^(image|font|audio|video)\/|css|javascript/.test(e.mime || ''))
        .filter(e => job.learn || (expect.has(oserpUrlKey(e.url)) && e.status >= 200 && e.status < 300))
        .map(e => ({ url: e.url, method: e.method, postData: job.learn ? e.postData ?? null : null, status: e.status, mime: e.mime, body: e.body }))
}
