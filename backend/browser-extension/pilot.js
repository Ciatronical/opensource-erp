// backend/browser-extension/pilot.js
//
// Bedient das Lieferantenportal bei der Suche im eigenen Browser: findet das
// Suchfeld, trägt die Teilenummer ein und schickt die Suche ab. Gemeinsam für
// Firefox (läuft dort als Skript im Tab des Portals und hört auf search.js) und
// Chrome (background.js setzt die Funktion in die Seite).
//
// Der Pilot meldet sich nirgends an und klickt keine Hinweise weg: er arbeitet
// in der Sitzung, die der Benutzer im Portal offen hat. Zeigt das Portal eine
// Anmeldemaske oder eine Sicherheitsprüfung, meldet er das nur.
//
// Beim Bestellen legt er ein Teil in den Warenkorb (cart): Treffer zur Nummer
// und Marke finden, Menge eintragen, „In den Warenkorb“ drücken. Mehr nicht —
// Knöpfe für Kasse, Bestellen oder Sofortkauf fasst er nie an; abgeschickt wird
// die Bestellung vom Benutzer. Ist nicht eindeutig, welcher Treffer gemeint ist,
// drückt er nichts: Nummer und Knopf müssen im selben Treffer stehen (kein eigener
// Teil dazwischen: Überschrift, Bild, fremde Nummer, Empfehlungsbereich), die Marke
// passt auf Wortgrenzen, die Menge steht nach dem Eintragen so im Feld, wie gewünscht.
//
// Die Erkennung des Suchfelds entspricht findField in
// backend/portal-runner/part-search.mjs (Browser auf dem Server).

/**
 * @param {'state'|'type'|'submit'|'html'|'cart'|'cart_badge'|'cart_link'|'cart_has'} action
 * @param {{number?: string, brand?: string, qty?: number, probe?: boolean, numbers?: string[]}} args
 */
function oserpPilot(action, args = {}) {
    const visible = el => {
        const r = el.getBoundingClientRect()
        const s = getComputedStyle(el)
        return r.width > 4 && r.height > 4 && s.visibility !== 'hidden' && s.display !== 'none' && !el.disabled && !el.readOnly
    }
    const label = el => [el.name, el.id, el.placeholder, el.getAttribute('aria-label'), el.title, el.className, el.autocomplete,
        el.labels?.[0]?.textContent].join(' ').toLowerCase()
    const inputs = () => [...document.querySelectorAll('input, textarea')].filter(visible)
    const passwordField = () => inputs().find(el => el.type === 'password') || null
    // Suchfeld: Wortlaut zählt, Filter und Fahrzeugfelder stören
    const score = el => {
        const text = label(el)
        let points = 0
        if (el.type === 'search') points += 4
        if (/search|such|szukaj|wyszuk|find|query|phrase|fraz/.test(text)) points += 5
        if (/teil|artikel|article|part|numer|nummer|index|indeks|kod|code|oe\b/.test(text)) points += 4
        if (/vin|fahrgestell|rejestr|kennzeichen|plate|hsn|tsn|kba|menge|qty|ilo|filter|newsletter|mail|datum|date/.test(text)) points -= 6
        if (el.getBoundingClientRect().width > 200) points += 1
        return points
    }
    // Formulare, in denen eine Teilenummer etwas anderes auslöst als eine Suche: bestellen, schnell bestellen, merken, anfragen, anmelden,
    // Rückruf, Gutschein, Sendungsverfolgung, Rechnung, Retoure, PLZ, Kundennummer, Vergleich, Bewertung …
    const OTHER_FORM = /r[üu]e?ckruf|callback|call-?back|gutschein|coupon|voucher|aktionscode|sendungsverfolgung|sendungs-?nummer|paketverfolgung|(?<![a-z-])tracking(?![a-z])|rechnung|invoice|retoure|r[üu]e?cksendung|reklamation|(?<![a-z-])returns?(?![a-z])|(?<![a-z])(?:plz|zip|postal)(?![a-z])|postleitzahl|kundennummer|kundennr|customer-?(?:number|no)(?![a-z])|vergleich|(?<![a-z])compare|bewertung|feedback|(?<![a-z])review|benachrichtig|(?<![a-z])notify|melder|bestell|(?<![a-z])order|schnell[-_]?(?:bestell|kauf|eingabe|erfass|order)|quick[-_]?(?:order|buy|add|cart|bestell|shop|entry)|express|warenkorb|einkaufs|basket|cart|koszyk|merk|wunsch|wish|anfrage|anfragen|angebot|(?<![a-z])request|inquir|(?<![a-z])quote|kontakt|contact|anmeld|login|signin|sign-in|register|registr|newsletter|subscribe|passwor|checkout|kasse|(?<![a-z])upload|(?<![a-z])import|(?<![a-z])bulk|senden|absenden|abschick|zam[oó]w|zapytani|logowan/i
    const SEARCH_WORD = /search|such|szuk|wyszuk|find|lupe|loupe|magnif|query/i
    // Andere Suchen (Händler, Filiale, Standort, Werkstatt, Fahrzeug, Kennzeichen …) sind keine Teilesuche. Dieselben Wörter stehen aber im Namen
    // des Portals selbst (store.example.com, „werkstatt-portal“, /haendler/search) und in Wörtern der Teilesuche („Fahrzeugteile suchen“): das bloße
    // Wort in Aktion, Kennung, Name oder Klasse schließt deshalb nichts aus. Eine andere Suche ist
    //  (a) überall das Wort zusammen mit einem Such-Wort (haendlersuche, dealer-locator, vehicleSearch, „Fahrzeug suchen“, „Find a store“), dazu Umkreis und Locator;
    //  (b) in dem, was ein Mensch liest (Beschriftung, Platzhalter, Knopftext), und im Namen des Feldes das Wort für sich — nicht als Teil eines längeren
    //      Wortes und nur, solange daneben kein Wort für ein Teil steht („Standort“, „Ihr Fahrzeug“, „KBA-Nr.“; nicht „Teilenummer oder Fahrzeug“)
    const PLACE_SEEK = /(?<![a-zäöüß])(?:h[äa]e?ndler|filial(?:e|en)?|standorte?|werkstatt|werkst[äa]e?tten|fahrzeug|kfz|niederlassungs?|autohaus|dealers?|branch(?:es)?|vehicles?|workshops?|garages?|plates?|kennzeichen|kba|hsn|tsn|vin|fin|fahrgestell(?:nummer|nr)?)[-_ ]?(?:such|find|locat|lookup|search|auswahl|w[äa]e?hl|wahl|select)|(?<![a-z])stores?[-_ ]?(?:finder|locat)|(?<![a-z])find[-_ ]?(?:(?:a|an|the|your|my)[-_ ])?(?:stores?|dealers?|branch(?:es)?|vehicles?|workshops?|garages?|locations?)(?![a-z])|(?<![a-z])locator|umkreis/i
    const PLACE = /(?<![a-zäöüß])(?:h[äa]e?ndler[ns]?|filialen?|standort(?:e|en|es|s)?|werkstatt|werkst[äa]e?tten|fahrzeug(?:e|en|es|s)?|kennzeichen|niederlassung(?:en)?|autohaus|autoh[äa]e?user|dealers?|branch(?:es)?|vehicles?|workshops?|garages?|(?:license|number)[-_ ]?plates?|ort|stadt|city|kba|hsn|tsn|vin|fin|fahrgestell(?:nummer|nr)?)(?![a-zäöüß])/i
    const PART_WORD = /teil|artikel|article|(?<![a-z])parts?(?![a-z])|produkt|product|zubeh[öo]r|(?<![a-z])oe(?![a-z])|oem|(?<![a-z])ean(?![a-z])|(?<![a-z])sku(?![a-z])|suchbegriff|stichwort|keyword|begriff|bezeichnung|katalog|catalog|(?<![a-zäöüß])(?<!(?:kba|hsn|tsn|vin|fin|gestell|zeichen)[-/. ]{0,3})(?:nummer|number|numer|nr)(?![a-zäöüß])|cz[ęe][śs]ci|indeks|towar/i
    /** Nennt der Text eine andere Suche? read: was ein Mensch liest (und der Name eines Feldes); names: Aktion, Kennung, Name, Klasse */
    const otherSearch = (read, names = '') => PLACE_SEEK.test(read + ' ' + names) || (PLACE.test(read) && !PART_WORD.test(read))
    /**
     * Aktion eines Formulars ohne Schema und Host, wenn sie auf das Portal selbst zeigt: dessen Name (order.example.com, store.…) steht in jeder
     * Aktion und sagt nichts darüber, was dieses Formular tut. Eine Aktion zu einem fremden Host bleibt ganz.
     */
    const actionOf = form => {
        const action = String(form.getAttribute('action') || '')
        if (!/^(?:[a-z][a-z0-9+.-]*:)?\/\//i.test(action)) return action
        try {
            const url = new URL(action, location.href)
            return url.host === location.host ? url.pathname + url.search + url.hash : action
        } catch { return action }
    }
    // Felder, die nie eine Teilenummer aufnehmen: Telefon, E-Mail, PLZ, Kundennummer, Sendungs-, Rechnungsnummer, Gutscheincode
    const NOT_SEARCH_FIELD = /telefon|phone|(?<![a-z])tel(?![a-z])|e-?mail|(?<![a-z])(?:plz|zip)(?![a-z])|postleitzahl|postal|kundennummer|kundennr|(?<![a-z])kdnr|customer[-_ ]?(?:no|number|nr|id)(?![a-z])|sendungs?[-_ ]?(?:nummer|nr)|sendungsverfolgung|paketnummer|tracking[-_ ]?(?:no|number|nummer|code|id)|rechnungs?[-_ ]?(?:nummer|nr)|invoice[-_ ]?(?:no|number|nr)|gutschein|coupon|voucher|aktionscode|promo[-_ ]?code/i
    const buttonsOf = form => Array.from(form.querySelectorAll('button, input[type=submit], input[type=button], input[type=image], [role=button]'))
    const sayings = el => [el.textContent, el.value, el.title, el.getAttribute('aria-label'), el.getAttribute('alt'), el.name, el.id, el.getAttribute('class')].join(' ')
    /** Was ein Mensch an einem Knopf oder Feld liest (Text, Beschriftung, Platzhalter) … */
    const readOn = el => [el.matches('input, textarea') ? '' : el.textContent, el.matches('input[type=submit], input[type=button], input[type=image]') ? el.value : '', el.title,
        el.getAttribute('aria-label'), el.getAttribute('alt'), el.getAttribute('placeholder'), el.labels?.[0]?.textContent].join(' ')
    /** … und wie es heißt (Name, Kennung, Klasse) */
    const namesOf = el => [el.getAttribute('name'), el.id, el.getAttribute('class')].join(' ')
    /** Sieht das Formular nach etwas anderem als einer Suche aus (Aktion, Kennung, Klasse, Name, Rolle, Knöpfe darin)? */
    const otherForm = form => {
        if (!form) return false
        if (OTHER_FORM.test([actionOf(form), form.id, form.getAttribute('class'), form.getAttribute('name'), form.getAttribute('role')].join(' '))) return true
        if (otherSearch('', [actionOf(form), form.id, form.getAttribute('name'), form.getAttribute('class')].join(' '))) return true
        // Ein Formular, das die ganze Seite umspannt (ASP.NET), sagt mit seinen vielen Knöpfen nichts über das Suchfeld: die Knöpfe zählen nur bei kleinen Formularen
        if (form.querySelectorAll('input, textarea, select, button').length > 12) return false
        // Knöpfe, die abschicken: sagt einer „Suche“, ist es eine Suche (auch mit Warenkorb-Knopf daneben); sonst entscheidet, was die anderen sagen
        const sending = buttonsOf(form).filter(button => button.matches('input') ? true : !['button', 'reset'].includes((button.getAttribute('type') || 'submit').toLowerCase()))
        const others = sending.filter(button => otherSearch(readOn(button), namesOf(button)))
        if (sending.some(button => !others.includes(button) && SEARCH_WORD.test(sayings(button)))) return false
        return others.length > 0 || sending.some(button => OTHER_FORM.test(sayings(button)))
    }
    // Ohne Formular: Klasse und Kennung der drei nächsten Elternelemente
    const otherAround = el => {
        if (el.form) return otherForm(el.form)
        let text = ''
        for (let up = el.parentElement, n = 0; up && n < 3 && up !== document.body; up = up.parentElement, n++) text += ' ' + (up.getAttribute('class') || '') + ' ' + up.id
        return OTHER_FORM.test(text)
    }
    const searchField = () => inputs()
        .filter(el => ['text', 'search', ''].includes((el.getAttribute('type') || '').toLowerCase()))
        .filter(el => !NOT_SEARCH_FIELD.test(label(el)) && !otherSearch([readOn(el), el.getAttribute('name'), el.id].join(' '), el.getAttribute('class') || '') && !otherAround(el))
        .map(el => [score(el), el]).filter(x => x[0] > 2).sort((a, b) => b[0] - a[0])[0]?.[1] || null
    /**
     * Ein Formular, das selbst eine Suche ist: Rolle search, Such-Wort in Aktion, Kennung, Klasse oder Name, Feld vom Typ search oder genau ein
     * Textfeld — das nur bei einem Formular mit GET (oder ohne Methode): ein POST-Formular mit einem Textfeld ist ebenso oft Rückruf, Gutschein
     * oder Sendungsverfolgung. Formulare, Knöpfe und Felder einer anderen Suche (Händler, Fahrzeug …) sind vorher ausgeschieden (otherForm, searchField).
     */
    const searchForm = (form, field, byType = false) => {
        if (!form || otherForm(form)) return false
        if (form.getAttribute('role') === 'search' || !!form.closest('[role=search]')) return true
        if (SEARCH_WORD.test([actionOf(form), form.id, form.getAttribute('name'), form.getAttribute('class')].join(' '))) return true
        // Bei POST braucht ein Feld vom Typ search ein Such-Zeichen am Formular: einen Knopf, der „Suche“ sagt
        if (byType && (field.getAttribute('type') || '').toLowerCase() === 'search' && buttonsOf(form).some(button => (button.matches('input') || !['button', 'reset'].includes((button.getAttribute('type') || 'submit').toLowerCase()))
            && SEARCH_WORD.test(sayings(button)) && !otherSearch(readOn(button), namesOf(button)))) return true
        // Die Feldart zählt nur bei GET: ein POST-Formular mit Feld vom Typ search ist ebenso oft Bestellung oder Anfrage und braucht ein Such-Zeichen am Formular
        const get = (form.getAttribute('method') || 'get').toLowerCase() === 'get'
        if (byType && get && (field.getAttribute('type') || '').toLowerCase() === 'search') return true
        return get
            && Array.from(form.querySelectorAll('input, textarea')).filter(el => visible(el) && ['text', 'search', 'email', 'tel', 'url', 'number', ''].includes((el.getAttribute('type') || '').toLowerCase())).length === 1
    }

    if (action === 'state') {
        return {
            search: !!searchField(), password: !!passwordField(), url: location.href, loaded: document.readyState !== 'loading',
            // Zwischenseite eines vorgeschalteten Schutzes: die besteht der Benutzer selbst, nicht die Erweiterung
            check: !!document.querySelector('#challenge-form, #challenge-running, #cf-challenge-running, .cf-turnstile, iframe[src*="challenges.cloudflare.com"], iframe[src*="captcha"]'),
        }
    }

    if (action === 'type') {
        const field = searchField()
        if (!field) return false
        // Den Wert so setzen, wie es das Tippen täte: Portale, die ihre Felder selbst verwalten, merken es sonst nicht
        const set = text => {
            const proto = field instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype
            try { Object.getOwnPropertyDescriptor(proto, 'value').set.call(field, text) } catch { field.value = text }
        }
        field.focus()
        set('')
        field.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'deleteContentBackward' }))
        set(String(args.number || ''))
        field.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertText', data: String(args.number || '') }))
        field.dispatchEvent(new Event('change', { bubbles: true }))
        const key = type => field.dispatchEvent(new KeyboardEvent(type, { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true }))
        // Die Eingabetaste schickt ein Formular von selbst ab, solange das Portal sie nicht abfängt
        const free = key('keydown') & key('keypress')
        key('keyup')
        if (free && field.form && field.isConnected && searchForm(field.form, field, true)) {
            if (field.form.requestSubmit) field.form.requestSubmit()
            else field.form.submit()
        }
        return true
    }

    if (action === 'html') return { html: document.documentElement.outerHTML.slice(0, 4_000_000), url: location.href }

    // ── Warenkorb ──
    const norm = text => String(text || '').toUpperCase().replace(/[^A-Z0-9]/g, '')
    const squeeze = text => String(text || '').replace(/\s+/g, ' ').trim()
    // Woran ein Warenkorb zu erkennen ist …
    const CART = /warenkorb|einkaufswagen|einkaufskorb|korb(?![a-zäöü])|basket|koszyk|cart/i
    const CART_ALL = new RegExp(CART.source, 'gi')
    // … und was der Pilot nie drückt: Kasse, Bestellen, Bezahlen, Sofortkauf (auch „sofort in den Warenkorb“), Reservieren, Merkzettel, Vergleich, Herausnehmen, Löschen
    // und alles, was nur abbricht oder schließt (Dialog „Abbrechen“, ×) (Deutsch, Englisch, Polnisch — die Portale der Lieferanten)
    const NEVER = /checkout|kasse|kasa\b|kasy\b|bestell|(?<!b)order|buy|kauf|\bkup|zakup|zam[oó]w|zamaw|pay|bezahl|(?<![a-z])zahl(?:ung|en)|zap[łl]a[ćc]|zaplac|(?<![a-z])p[łl]a[ćc](?![a-z])|p[łl]atn|platn|wish|watch-?list|notepad|schowek|ulubion|wunsch|merk|favo|compare|vergleich|remove|delete|trash|entfern|(?<![a-z])(?:ent)?nehm|heraus|wyjmij|wyj[ąa][ćc]|l[öo]sch|usu[nń]|clear(?!fix)|leeren|sofort|one-?click|1-?click|express|instant|natychmiast|reserv|rezerw|cancel|abbrech|anuluj|(?<![a-z])close|schlie(?:ß|ss)|zamknij|dismiss/i
    // Weitere Wörter, die ein beschrifteter Knopf nicht tragen darf (Leeren, Aktualisieren, Anmelden, Anfragen, Weiter …): am Wortanfang,
    // damit „Ersatzteilen“ nicht an „teilen“ hängen bleibt. Gilt für Beschriftung, aria-label, title und value — nicht für Klassen
    const NEVER_MORE = /(?<![a-zäöüß])(?:empty|wyczy|leer|clear|loesch|usu|reset|zurücksetz|update|aktualis|refresh|recalc|save|speicher|coupon|gutschein|rabatt|kupon|share|teilen(?![a-zäöüß])|print|druck|edit|bearbeit|login|anmeld|logout|abmeld|zaloguj|wyloguj|register|registrier|request|anfrage|quote|newsletter|submit|senden|sende(?![a-z])|sign[-\s]?(?:in|out|up)|absend|confirm|bestätig|purchase|erwerb|continue|weiter|finish|abschlie|pickup|abhol|collect|callback|rückruf|notify|benachrichtig|zapytaj|finanz|download|beobacht|notiz|auftrag)/i
    // Klassen und IDs sperren nur diese engen Wörter: Shopware (btn-buy, buybox--button, is-orderable) und Gambio (btn-buy) legen mit solchen Klassen ordentlich in den Warenkorb
    const NEVER_CLASS = /checkout|buy[-_]?now|express-checkout|sofortkauf|direktkauf|(?<![a-z])instant|paypal|klarna|wish|merkzettel|compare|vergleich/i
    // Symbolknöpfe ohne Text: Sperrwörter in den Klassen des Knopfes und seiner Kinder (Symbole) — Warenkorb mit Minus, Haken, Kreuz …
    const NEVER_SYMBOL = /(?<![a-z])(?:empty|clear|leer|loesch|lösch|delete|remove|trash|minus|dash|times|close|cart-x|update|refresh|reload|sync|recalc|save|login|logout|newsletter|request|inquiry|anfrage|callback|pickup|submit|send|confirm|next|continue|purchase|finish|like|share|print|edit|settings|apply|coupon|check|view|show|open|count|badge|total|info|order(?!able)|buy|kauf|kasse|bestell|express|instant|sofort|pay|wish|compare|vergleich|watch)/i
    // Ziele, die nicht in den Warenkorb führen, auch wenn der Knopf so heisst
    const NEVER_TARGET = /onepage|newsletter|subscribe|login|logout|signin|signout|register|account|anfrage|angebot|kontakt|(?<![a-z])contact|inquir|(?<![a-z])quote|(?<![a-z])request/i
    // Name, data-action, data-testid und onclick eines Knopfes: ein „In den Warenkorb“, das so heißt, ist keiner
    const NEVER_ATTR = /checkout|buy[-_]?now|express|sofort|instant|direct[-_]?buy|direktkauf|one[-_]?click|paypal|klarna|wish|merkzettel|merkliste|compare|vergleich|order-?now|place-?order/i
    // Versteckte Felder und data-Eigenschaften, die aus dem Knopf einen Sofortkauf machen (Wert 0, false, bei Feldern auch leer: nicht gesetzt; ein data-Attribut ohne Wert gilt als gesetzt)
    const BUY_FIELD = /checkout|buy[-_]?now|express|direct[-_]?(?:buy|checkout)|one[-_]?click|instant|sofort/i
    const BUY_GOAL = /checkout|kasse|(?<![a-z])kasa(?![a-z])|bestell|(?<![a-z])order|pay|zahl|buy|kauf|express/i
    const REDIRECT_FIELD = /^(?:redirect|return|next|continue|success|back|goto)/i
    const unset = value => /^(?:|0|false|no|off|null|nein|none)$/i.test(String(value || '').trim())
    /** Trägt der Knopf (data-buy-now, data-express, data-checkout) oder sein Formular (verstecktes Feld checkout, buy_now, express, redirect=…checkout) einen Sofortkauf? */
    const formBuys = new Map()
    const buysNow = el => {
        for (const attr of Array.from(el.attributes)) if (attr.name.startsWith('data-') && BUY_FIELD.test(attr.name) && !unset(attr.value || 'ja')) return true
        const form = el.form
        if (!form) return false
        // Je Formular einmal gelesen: ein Formular um die ganze Seite hat tausende Felder und viele Knöpfe
        if (!formBuys.has(form)) {
            formBuys.set(form, Array.from(form.elements).some(field => {
                if (!field.name || !['INPUT', 'SELECT', 'TEXTAREA'].includes(field.tagName)) return false
                const type = (field.getAttribute('type') || '').toLowerCase()
                if (['submit', 'button', 'image', 'reset'].includes(type) || ((type === 'checkbox' || type === 'radio') && !field.checked)) return false
                return (BUY_FIELD.test(field.name) && !unset(field.value)) || (REDIRECT_FIELD.test(field.name) && BUY_GOAL.test(field.value))
            }))
        }
        return formBuys.get(form)
    }
    const ADDS = /\badd|add[-_ ]?to|hinzu|in den|legen|dodaj|do koszyka/i
    /** Ziel ohne die Signatur action=buy_now zusammen mit BUYproducts_id=<Zahl> (beides als eigene Parameter) */
    const withoutBuyNow = goal => {
        const [path, query = ''] = goal.split('?')
        const parts = query.split('&')
        if (!parts.includes('action=buy_now') || !parts.some(part => /^BUYproducts_id=\d+$/i.test(part))) return goal
        return path + '?' + parts.filter(part => part !== 'action=buy_now' && !/^BUYproducts_id=\d+$/i.test(part)).join('&')
    }
    // Wörter, die ein Symbolknopf in seiner Beschriftung (aria-label, title, alt) neben Warenkorb-Wörtern und „Hinzufügen“ sagen darf
    const SPEECH_FILL = new Set(['in', 'den', 'dem', 'ins', 'zum', 'zur', 'zu', 'im', 'ein', 'einen', 'eine', 'to', 'the', 'your', 'my', 'mein', 'meinen', 'into', 'do', 'a', 'an', 'it', 'this', 'diesen', 'dieses',
        'artikel', 'produkt', 'product', 'teil', 'part', 'item', 'ware', 'article', 'jetzt', 'now', 'cart', 'basket', 'bag', 'shopping', 'wagen', 'korb', 'icon', 'button', 'btn'])
    const SPEECH_ADD = /^(?:add|adds|adding|hinzu\p{L}*|einlege\p{L}*|leg|lege|legen|dodaj\p{L}*)$/u
    // Bausteine von Klassennamen, die neben einem Warenkorb-Wort nichts anderes bedeuten als „das Symbol“ oder „der Knopf“
    const NEUTRAL = new Set(['btn', 'button', 'buttons', 'icon', 'icons', 'ico', 'fa', 'fas', 'far', 'fab', 'fal', 'fad', 'fw', 'mdi', 'glyphicon', 'glyph', 'svg', 'lnr', 'lni', 'ti', 'bi', 'bx', 'bxs', 'ion', 'ic', 'ri', 'ph', 'uil', 'fi',
        'feather', 'material', 'symbols', 'outlined', 'filled', 'solid', 'regular', 'line', 'light', 'thin', 'bold', 'shopping', 'shop', 'product', 'products', 'article', 'item', 'tile', 'card', 'list', 'listing', 'action', 'actions',
        'primary', 'secondary', 'default', 'success', 'info', 'add', 'adds', 'to', 'in', 'into', 'sm', 'lg', 'xs', 'md', 'xl', 'small', 'large', 'big', 'round', 'rounded', 'outline', 'link', 'plus', 'square', 'circle', 'flat', 'block',
        'bag', 'wagen', 'icon-only', 'only', 'with', 'v', 'gtm', 'js', 'ajax', 'track', 'tracking', 'the', 'a'])
    // Verweise und Knöpfe, die den Warenkorb nur zeigen — am sichtbaren Wortlaut erkannt, nicht an Klassen
    const OPENS = /öffnen|open|anzeigen|show|view|ansehen|\bzum\b|\bzur\b|go[-_ ]?to|przejd|poka[zż]|zobacz|wy[sś]wietl/i
    // Hinzufügen-Kennzeichen in class, id, name, data-action (für Symbolknöpfe ohne Text)
    const MARK = /add[-_ ]?to[-_ ]?(?:cart|basket|bag|korb)|addtocart|add[-_ ]?(?:cart|basket)|(?:cart|basket)[-_ ]?add|to[-_ ]?(?:cart|basket)|tocart|do[-_ ]?koszyka|dodaj|in[-_ ]?den[-_ ]?warenkorb|warenkorb[-_ ]?(?:hinzu|add)|hinzufuegen|put[-_ ]?in[-_ ]?(?:cart|basket)/i
    // Mengenknöpfe (plus, minus) legen nichts in den Warenkorb
    const QTY = /minus|plus|increase|decrease|stepper|spinner|\bqty\b|quantity|incr\b|decr\b|[-_]sub\b/i
    // Seitenkopf, Navigation, Fuß, Seitenleiste, Mini-Warenkorb: dort stehen Knöpfe, die den Warenkorb öffnen
    // Nur ein Klassen-Wort, das mit dem Zonennamen beginnt oder ihn mit einem Seiten-Vorsatz trägt (header, header__cart,
    // site-header, page-footer, navbar): product-footer-btn, card-footer, modal-footer, box-header sind keine Seitenzonen
    const ZONE_TOKEN = /^(?:(?:site|page|main|global|top|app|shop|web)[-_]?)?(?:header|footer|navbar|navigation|topbar|top-bar|masthead|nav(?![a-z]))|mini-?cart|offcanvas|off-canvas|drawer/i
    const zoneClass = el => ((el.getAttribute('class') || '') + ' ' + el.id).split(/\s+/).some(token => ZONE_TOKEN.test(token))
    const ADD_PATH = /add|dodaj|insert|hinzu|einfueg|put|into|(?<![a-z])(?:ab|ein)?leg(?:en|e)?(?![a-z])/i
    const describe = el => squeeze([el.textContent, el.value, el.title, el.getAttribute('aria-label'), el.getAttribute('class'), el.id, el.getAttribute('name'),
        el.getAttribute('data-action'), el.getAttribute('data-testid'),
        ...[...el.querySelectorAll('i, svg, use, img, span')].slice(0, 8).map(c => [c.getAttribute('class'), c.getAttribute('alt'), c.getAttribute('title'), c.getAttribute('href'), c.getAttribute('xlink:href')].join(' ')),
    ].join(' ')).slice(0, 400)
    /** Wohin der Knopf führt: Pfad und Query von href, formaction, data-href, data-url und der action seines Formulars */
    const goals = el => [el.getAttribute('href'), el.getAttribute('formaction'), el.getAttribute('data-href'), el.getAttribute('data-url'), el.form?.getAttribute('action')]
        .map(goal => String(goal || '').trim()).filter(goal => goal && !/^(#|javascript:|mailto:|tel:)/i.test(goal))
        .map(goal => { try { const url = new URL(goal, location.href); return decodeURIComponent(url.pathname + url.search) } catch { return goal } })
    const inZone = el => {
        if (zoneClass(el)) return true
        for (let up = el.parentElement; up && up !== document.documentElement; up = up.parentElement) {
            if (/^(HEADER|NAV|FOOTER|ASIDE)$/.test(up.tagName) || /^(navigation|banner|contentinfo|complementary)$/i.test(up.getAttribute('role') || '')) return true
            if (zoneClass(up)) return true
        }
        return false
    }
    const shown = el => {
        const r = el.getBoundingClientRect()
        const s = getComputedStyle(el)
        return r.width > 4 && r.height > 4 && s.visibility !== 'hidden' && s.display !== 'none'
    }
    /** Buchstaben im sichtbaren Text: ab zwei ist der Knopf beschriftet und der Wortlaut entscheidet, sonst ist es ein Symbolknopf */
    const lettersIn = text => (String(text || '').match(/\p{L}/gu) || []).length
    // Ein beschrifteter Knopf muss selbst sagen, dass er hinzufügt oder den Warenkorb meint
    const SAYS_ADD = /warenkorb|einkaufswagen|korb|basket|cart|koszyk|(?<![a-z])bag|hinzuf|einlegen|(?<![a-z])legen|(?<![a-z])add|dodaj/i
    /** Alles, was ein Knopf sagt: Text, value, title, aria-label, Bildtexte der Kinder */
    const saidBy = el => squeeze([el.textContent, el.value, el.title, el.getAttribute('aria-label'),
        ...[...el.querySelectorAll('img, svg, i, span')].slice(0, 8).map(c => [c.getAttribute('alt'), c.getAttribute('title')].join(' '))].join(' '))
    /** Ziele des Knopfes ohne die gewöhnlichen Warenkorb-Pfade (/checkout/cart/add bei Magento, /checkout/line-item/add bei Shopware) */
    const targetsOf = el => goals(el).map(goal => goal.replace(/checkout\/(?:cart|line-item|ajaxaddarticlecart|addarticle)/gi, ' ').replace(CART_ALL, ' '))
    /**
     * Knopf, der ein Teil in den Warenkorb legt — und nichts anderes tut. Im Zweifel nein: ein Teil ohne Knopf
     * meldet der Pilot als „kein Warenkorb-Knopf“, ein falscher Druck wäre schlimmer.
     * Trägt der Knopf Text, entscheidet der Wortlaut (Text, aria-label, title, value) — nicht die Klasse. Ein
     * Symbolknopf (Hart: nur ein Warenkorb-Symbol) braucht kein Plus, aber keines der Sperrwörter in Klassen und Symbolen.
     */
    const addsToCart = el => {
        if (el.disabled || el.getAttribute('aria-disabled') === 'true' || squeeze(el.textContent).length > 60) return false
        const said = saidBy(el)
        const own = [el.getAttribute('class'), el.id, el.getAttribute('aria-label'), el.title, el.getAttribute('name')].join(' ')
        const symbol = [...el.querySelectorAll('i, svg, use, img, span')].slice(0, 8)
            .map(c => [c.getAttribute('class'), c.getAttribute('href'), c.getAttribute('xlink:href'), c.getAttribute('alt'), c.getAttribute('title')].join(' ')).join(' ')
        const targets = goals(el)
        const aim = targetsOf(el)
        if (!CART.test(said + ' ' + own + ' ' + symbol + ' ' + el.getAttribute('data-action') + ' ' + el.getAttribute('data-testid') + ' ' + targets.join(' '))) return false
        const spoken = said.replace(CART_ALL, ' ')
        if (NEVER.test(spoken) || NEVER_MORE.test(spoken)) return false
        // Auch das Ziel zählt: ein Knopf „In den Warenkorb“ in einem Formular, das bestellt, ist ein Bestellknopf.
        // Einzige Ausnahme: der Listenknopf von Gambio, modified und xt:Commerce (action=buy_now mit BUYproducts_id=<Zahl>) legt ein, wenn der Wortlaut es sagt
        const listButton = CART.test(said) && ADDS.test(said)
        if (aim.some(goal => NEVER.test(listButton ? withoutBuyNow(goal) : goal) || NEVER_TARGET.test(goal))) return false
        if (NEVER_CLASS.test([el.getAttribute('class'), el.id].join(' '))) return false
        if (NEVER_ATTR.test([el.getAttribute('name'), el.getAttribute('data-action'), el.getAttribute('data-testid'), el.getAttribute('onclick')].join(' '))) return false
        if (buysNow(el)) return false
        if (inZone(el)) return false
        const adds = ADDS.test(said)
        if (QTY.test(own) && !adds) return false
        // Erst „zeigt nur“, dann „legt hinein“. „Zum Warenkorb hinzufügen“ ist trotz „zum“ ein Hinzufügen
        if (OPENS.test(said.replace(/\b(?:zum|zur)\s+\S+\s+(?:hinzu|leg)\w*/gi, ' '))) return false
        // Beschrifteter Knopf: der Wortlaut muss hinzufügen oder den Warenkorb nennen (die Klasse add-to-cart allein genügt nicht)
        if (lettersIn(el.tagName === 'INPUT' ? el.value : el.textContent) >= 2) {
            if (!SAYS_ADD.test(said)) return false
            // Verweise mit echtem Ziel zählen nur mit ausdrücklichem Hinzufügen-Wortlaut — und nicht, wenn das Ziel bloß die Warenkorb-Seite ist
            if (el.tagName === 'A' && targets.length) return adds && !targets.every(goal => CART.test(goal) && !ADD_PATH.test(goal))
            return adds
        }
        // Symbolknopf: braucht einen positiven Beleg, ein Sperrwort allein genügt nicht (unbekanntes Wort = nicht drücken)
        const speech = squeeze([el.value, el.title, el.getAttribute('aria-label'), el.getAttribute('alt'),
            ...Array.from(el.querySelectorAll('i, svg, img, span, title')).slice(0, 12).map(c => [c.getAttribute('alt'), c.getAttribute('title'), c.tagName === 'title' ? c.textContent : ''].join(' '))].join(' '))
        const speaksAdd = ADDS.test(speech)
        // Die Klasse btn-buy (Shopware 6) ist dort der gewöhnliche Einlege-Knopf: sie zählt nicht als „Kaufen“, wenn die Beschriftung „in den Warenkorb“ sagt
        const marks = (own + ' ' + symbol + ' ' + (el.getAttribute('data-action') || ''))
            .replace(speaksAdd && CART.test(speech) ? /(?<![a-z])(?:btn|button)[-_]*buy(?![a-z]|[-_ ]*(?:now|sofort|instant|direct|express))|(?<![a-z])buy[-_]*(?:btn|button)(?![a-z])/gi : /(?!)/, ' ')
        if (NEVER_SYMBOL.test(marks) || NEVER.test(marks.replace(CART_ALL, ' ').replace(/orderable/gi, ' '))) return false
        // (a) Was der Knopf sagt, muss ein Hinzufügen sein: nach Abzug von Warenkorb-Wörtern, Hinzufügen-Wörtern und Füllwörtern bleibt nichts übrig
        const spokenWords = (speech.toLowerCase().replace(CART_ALL, ' ').match(/[\p{L}]+/gu) || [])
        if (spokenWords.some(word => !SPEECH_FILL.has(word) && !SPEECH_ADD.test(word))) return false
        // (b) Jedes Klassen-, id- und name-Wort mit einem Warenkorb-Wort besteht sonst nur aus neutralen Bausteinen (cart-wipe, cart-item-up, cart-details sperren)
        const tokens = [own, el.getAttribute('data-action'), el.getAttribute('data-testid'),
            ...Array.from(el.querySelectorAll('i, svg, use, img, span')).slice(0, 8).map(c => [c.getAttribute('class'), c.getAttribute('id'), String(c.getAttribute('href') || c.getAttribute('xlink:href') || '').replace(/^[^#]*#/, '')].join(' '))]
            .join(' ').split(/\s+/).filter(token => CART.test(token) && !/^[a-z]+:|^\//i.test(token))
        let known = CART.test(speech)
        for (const token of tokens) {
            if (MARK.test(token)) { known = true; continue }
            const rest = token.replace(/(?<=\p{Ll})(?=\p{Lu})/gu, ' ').toLowerCase().replace(/cart[-_]arrow[-_]down/g, ' cart ').replace(CART_ALL, ' ').split(/[^\p{L}\p{N}]+/u).filter(Boolean)
            if (rest.some(word => !NEUTRAL.has(word) && !/^\d+$/.test(word))) return false
            known = true
        }
        if (el.tagName === 'A' && targets.length) return adds && !targets.every(goal => CART.test(goal) && !ADD_PATH.test(goal))
        if (adds) return true
        if (MARK.test(own + ' ' + (el.getAttribute('data-action') || ''))) return true
        // Reiner Symbolknopf (kein sichtbarer Text, kein Verweis) mit Warenkorb-Wort — am Knopf oder an seinem Symbol
        // (<i class="fa-shopping-cart">, <svg><use href="#cart">) —, der nichts aufklappt und keinen Zähler zeigt
        return known && el.tagName !== 'A' && !/toggle|dropdown|popup|modal|open|show|view|link|count|badge|total|summary/i.test(own + ' ' + symbol)
            && !['aria-expanded', 'aria-haspopup', 'data-toggle', 'data-bs-toggle'].some(name => el.hasAttribute(name))
    }
    /**
     * Portale, deren Suchfeld nicht auf die Eingabetaste hört: den Knopf der Suche drücken — und sonst nichts. Kandidaten sind
     * die sichtbaren Knöpfe im Formular des Suchfelds, ohne Formular im Eltern- und Großelternelement. Ausgeschieden sind
     * Knöpfe, die nach Kasse, Warenkorb, Anmelden, Newsletter oder Löschen aussehen oder in einem Warenkorb-Bereich liegen.
     * Gedrückt wird (a) ein Knopf mit Such-Zeichen (Text, Beschriftung, Name, Klasse, Symbol) oder (b) der Absendeknopf eines
     * Formulars, das selbst als Suchformular zu erkennen ist. Sonst nichts: die Suche endet dann ohne Treffer, das ist die sichere Richtung.
     */
    if (action === 'submit') {
        const field = searchField()
        if (!field) return false
        const SEARCHY = /search|such|szuk|wyszuk|find|lupe|loupe|magnif|query/i
        const SEPARATE = /warenkorb|einkaufswagen|korb|basket|koszyk|cart|hinzuf|einlegen|dodaj|(?<![a-z])add|anmeld|abmeld|registr|login|logout|signin|signout|sign-in|zaloguj|wyloguj|newsletter|l[öo]sch|loesch|leeren|zur[üu]cksetz|usu[nń]|wyczy|clear|reset|empty|delete|remove|entfern/i
        // Knöpfe einer anderen Suche (Fahrzeug, Kennzeichen, Filiale …) sind nicht der Knopf der Teilesuche: Regel wie bei den Formularen (otherSearch),
        // dazu immer die Kennungen eines Fahrzeugs (KBA, HSN, TSN, VIN, FIN, Fahrgestell, Kennzeichen; polnisch rejestr, pojazd, warsztat)
        const OTHER_SEARCH_ID = /(?<![a-z])(?:kba|hsn|tsn|vin|fin)(?![a-z])|fahrgestell|kennzeichen|(?<![a-z])plates?(?![a-z])|rejestr|(?<![a-ząćęłńóśźż])pojazd|warsztat/i
        const form = field.form
        const inCartZone = el => { for (let up = el; up && up !== document.body && up !== document.documentElement; up = up.parentElement) if (CART.test((up.getAttribute('class') || '') + ' ' + up.id)) return true; return false }
        const wanted = scope => Array.from(scope.querySelectorAll('button, input[type=submit], input[type=image], input[type=button], [role=button]')).filter(visible).filter(el => {
            const said = saidBy(el)
            if (NEVER.test(said) || NEVER_MORE.test(said) || SEPARATE.test(said) || SEPARATE.test(el.name + ' ' + el.id)) return false
            if (otherSearch(said, namesOf(el)) || OTHER_SEARCH_ID.test(said + ' ' + namesOf(el))) return false
            if (goals(el).some(goal => NEVER.test(goal) || NEVER_TARGET.test(goal) || SEPARATE.test(goal))) return false
            if (NEVER_CLASS.test([el.getAttribute('class'), el.id].join(' ')) || SEPARATE.test(el.getAttribute('class') || '')) return false
            return !inCartZone(el)
        })
        const sign = el => SEARCHY.test([saidBy(el), el.name, el.id, el.getAttribute('class'),
            ...Array.from(el.querySelectorAll('i, svg, use, img')).slice(0, 8).map(c => [c.getAttribute('class'), c.getAttribute('href'), c.getAttribute('xlink:href'), c.getAttribute('alt')].join(' '))].join(' '))
        // Mit Formular: dessen Knöpfe. Ohne: erst das Elternelement des Feldes, dann dessen Elternelement
        let candidates = []
        let button = null
        for (const scope of form ? [form] : [field.parentElement, field.parentElement?.parentElement].filter(Boolean)) {
            candidates = wanted(scope)
            button = candidates.find(sign) || null
            if (button) break
        }
        if (!button && form && !form.querySelector('input[type=password]')) {
            // Der Standard-Absendeknopf: der erste Knopf im Formular, der abschickt — nur bei einem Formular, das selbst eine Suche ist
            const standard = Array.from(form.querySelectorAll('button, input[type=submit], input[type=image]')).find(el => el.matches('input') || !['button', 'reset'].includes((el.getAttribute('type') || 'submit').toLowerCase()))
            if (searchForm(form, field) && standard && candidates.includes(standard)) button = standard
        }
        button?.click()
        return !!button
    }

    const cartButtons = () => {
        const list = [...document.body.querySelectorAll('button, input[type=submit], input[type=button], input[type=image], [role=button], a')].filter(addsToCart)
        // Eine anklickbare Karte um den eigentlichen Knopf zählt nicht
        return list.filter(el => !list.some(other => other !== el && el.contains(other)))
    }
    /**
     * Link zum Warenkorb der Seite — nur einer, der sicher die Warenkorb-Seite zeigt: die Erweiterung ruft ihn per GET auf,
     * und ein Aufruf wie ?empty-cart=yes oder /cart/delete würde den Warenkorb des Benutzers leeren.
     * Gleiche Seite; das letzte Pfadstück (ohne Schrägstrich, index.*, Endung) ist ein Warenkorb-Wort oder show/view/anzeigen
     * direkt dahinter; weder Pfad noch Query nennen Hinzufügen, Entfernen, Leeren, Abmelden, Bestellen …; Query-Schlüssel wie
     * action, do, cmd, task schliessen aus; der Text des Verweises trägt kein Sperrwort.
     */
    // Query von Hand zerlegt: URLSearchParams-Iteratoren sind in Firefox im Skript der Erweiterung nicht durchlaufbar
    const queryOf = a => {
        const unescape = text => { try { return decodeURIComponent(text.replace(/\+/g, ' ')) } catch { return text } }
        return a.search.replace(/^\?/, '').split('&').filter(Boolean).map(part => [unescape(part.split('=')[0]), unescape(part.split('=').slice(1).join('='))])
    }
    // Nur diese Schlüssel (Sprache, Währung, Sitzung) darf die gelieferte Adresse tragen: jeder andere könnte etwas auslösen
    const HARMLESS_KEY = /^(?:lang|language|locale|currency|currency_?id|cur|hl|sid|sessid|session|session_?id|phpsessid|jsessionid|token|_token)$/i
    /** Die Adresse, die die Erweiterung aufruft: Ursprung und Pfad; die Query nur, wenn sie ausschließlich harmlose Schlüssel mit schlichten Werten trägt */
    /** Der Pfad ohne Pfad-Parameter: jeder Abschnitt nur bis zum ersten Strichpunkt (/cart;jsessionid=x → /cart, /;x=y/cart → /cart) */
    const cleanPath = a => {
        if (!a.pathname.includes(';')) return a.pathname
        const pieces = a.pathname.split('/').filter(Boolean).map(piece => piece.split(';')[0]).filter(Boolean)
        return pieces.length ? '/' + pieces.join('/') + (a.pathname.endsWith('/') ? '/' : '') : ''
    }
    const cartHref = a => {
        if (!a) return ''
        const keys = queryOf(a)
        const plain = keys.length > 0 && keys.every(([key, value]) => HARMLESS_KEY.test(key) && /^[\w.\-~@:+ ]{0,200}$/.test(value))
        const path = cleanPath(a)
        return path ? a.origin + path + (plain ? a.search : '') : ''
    }
    const cartTarget = a => {
        const site = host => host.split('.').slice(-2).join('.')
        if (!/^https?:$/.test(a.protocol) || site(a.hostname) !== site(location.hostname)) return false
        const wordsOf = text => String(text || '').replace(/(?<=\p{Ll})(?=\p{Lu})/gu, ' ').toLowerCase().split(/[^\p{L}\p{N}]+/u).filter(Boolean)
        const BAD = /^(?:add|remove|delete|clear|empty|leer|loesch|lösch|wyczy|usun|usuń|reset|logout|abmeld|wylog|confirm|finish|place|submit|pay|order|bestell|zamow)|^del$/
        let pieces
        let cleaned
        try { pieces = decodeURIComponent(a.pathname).split('/').filter(Boolean); cleaned = decodeURIComponent(cleanPath(a)).split('/').filter(Boolean) } catch { return false }
        const keys = queryOf(a)
        if (keys.some(([key]) => /^(?:action|do|cmd|task)$/i.test(key))) return false
        if ([...pieces, ...keys.flat()].some(text => wordsOf(text).some(word => BAD.test(word)))) return false
        const tail = cleaned.map(piece => piece.replace(/\.[a-z0-9]{2,5}$/i, '').toLowerCase()).filter(piece => piece !== 'index')
        const cartWord = /^(?:cart|basket|warenkorb|koszyk|einkaufswagen|korb|shoppingcart|shopping[-_]cart)$/
        const last = tail[tail.length - 1] || ''
        if (!(cartWord.test(last) || (/^(?:show|view|anzeigen)$/.test(last) && cartWord.test(tail[tail.length - 2] || '')))) return false
        return !NEVER.test([a.textContent, a.title, a.getAttribute('aria-label')].join(' ').replace(CART_ALL, ' '))
    }
    const cartAnchor = () => {
        const list = [...document.querySelectorAll('a[href]')].filter(cartTarget)
        return list.find(shown) || list[0] || null
    }
    const badge = () => squeeze(cartAnchor()?.textContent).slice(0, 60)
    /**
     * Wo nennt der Text die Nummer? Trennzeichen sind beliebig, aber die Nummer darf kein Stück einer
     * längeren sein: „W 712“ steckt nicht in „W 712/95“ und „712“ nicht in „W 712“. Streng (Trefferliste): auch ein Nachbar,
     * der selbst wie ein Stück Teilenummer aussieht (Ziffern, ein bis zwei Buchstaben), macht die Fundstelle ungültig.
     * Mild (Warenkorb, loose): neben der Nummer stehen Mengen, Preise und Positionen („2 x W 712 12,99 €“, „Pos. 1 W 712“);
     * als Fortsetzung gilt nur ein abgesetztes Kürzel aus ein bis zwei Grossbuchstaben („1K0 615 301 AA“ ist nicht „1K0 615 301“).
     * Gibt die Anfangsstellen der gültigen Fundstellen zurück.
     */
    const patterns = new Map()
    const occurrences = (text, wanted, loose = false) => {
        if (!patterns.has(wanted)) patterns.set(wanted, new RegExp('(?<![A-Za-z0-9])(?<![A-Za-z0-9][./-])' + [...wanted].join('[\\s./-]*') + '(?![./-]?[A-Za-z0-9])', 'gi'))
        const pattern = patterns.get(wanted)
        // Nachbarn, die selbst nach einem Stück Teilenummer aussehen: Ziffern oder ein, zwei Buchstaben („w 712“)
        const code = word => /\d/.test(word) || (/^[A-Za-z]{1,2}$/.test(word) && !/^(nr|no|id|oe|pn)$/i.test(word))
        const found = []
        for (const match of text.matchAll(pattern)) {
            if (loose) {
                const after = text.slice(match.index + match[0].length).split(/\s+/).filter(Boolean)[0] || ''
                if (!/^[A-ZÄÖÜ]{1,2}$/.test(after)) found.push(match.index)
                continue
            }
            const before = text.slice(0, match.index).split(/\s+/).filter(Boolean).pop() || ''
            const after = text.slice(match.index + match[0].length).split(/\s+/).filter(Boolean)[0] || ''
            if (!code(before) && !code(after)) found.push(match.index)
        }
        return found
    }

    // (ohne „widget“: buy-widget-container ist der Kaufbereich von Shopware 6, elementor-widget-container der Baustein jeder WordPress-Seite)
    const RECOMMENDED = /recommend|related|similar|cross-?sell|up-?sell|accessor|carousel|slider|swiper|zubeh|empfehl|ähnlich|aehnlich|passend|alternativ|ersatz|zamiennik|podobn|polecan|akcesor|sidebar/i
    const seen = el => el.getClientRects().length > 0 && getComputedStyle(el).visibility !== 'hidden'

    if (action === 'cart_badge') return badge()
    if (action === 'cart_link') return { href: cartHref(cartAnchor()) }

    // Was im Warenkorb steht: je Nummer, ob die Seite sie zeigt — und ein Fingerabdruck des Hauptinhalts (mark),
    // damit sich vor und nach dem Lauf vergleichen lässt, ob sich im Warenkorb überhaupt etwas getan hat
    if (action === 'cart_has') {
        // Nur der Hauptbereich zählt: nicht Seitenkopf (samt Mini-Warenkorb), Navigation, Fuß, Seitenleiste, und nicht
        // Empfehlungen, Zubehör, „Zuletzt angesehen“ — dort stehen Nummern, die nicht im Warenkorb liegen
        // Nur Klassen- und ID-Bestandteile, die so BEGINNEN: elementor-widget-container, carouselCart, swiper-slide schliessen im
        // Warenkorb nichts aus (die Seite legt jeden Baustein in ein Widget), cart-accessories und recommended-items schon
        const SIDE = /(?<![a-zäöüß])(?:recommend|related|cross-?sell|up-?sell|recent|zuletzt|similar|aehnlich|ähnlich|zubeh|accessor|ostatnio|polecan|akcesor|podobn|empfehl|viewed)/i
        const off = new Map()
        const aside = el => {
            if (el === document.body || el === document.documentElement || !el) return false
            if (!off.has(el)) {
                off.set(el, /^(HEADER|NAV|FOOTER|ASIDE)$/.test(el.tagName) || /^(navigation|banner|contentinfo|complementary)$/i.test(el.getAttribute('role') || '')
                    || zoneClass(el) || SIDE.test((el.getAttribute('class') || '') + ' ' + el.id) || aside(el.parentElement))
            }
            return off.get(el)
        }
        // Sichtbarer Text des Hauptbereichs, in Zeilen wie bei innerText: Blöcke, Tabellenzellen und <br> trennen
        const block = el => { while (el && el !== document.body && /^(inline|contents)/.test(getComputedStyle(el).display)) el = el.parentElement; return el || document.body }
        const lines = []
        const visibleBlock = new Map()
        let current = null
        const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT)
        for (let node = walker.nextNode(); node; node = walker.nextNode()) {
            if (node.nodeType === 1) { if (node.tagName === 'BR') current = null; continue }
            if (!node.nodeValue.trim()) continue
            const el = node.parentElement
            if (!el || el.closest('script, style, noscript, template') || aside(el)) continue
            const unit = block(el)
            if (!visibleBlock.has(unit)) visibleBlock.set(unit, seen(unit))
            if (!visibleBlock.get(unit)) continue
            if (current?.unit !== unit) lines.push(current = { unit, text: '' })
            current.text += node.nodeValue
        }
        const texts = lines.map(line => squeeze(line.text)).filter(Boolean)
        const tags = new Set()
        for (const el of document.body.querySelectorAll('*')) {
            if (!el.attributes.length || aside(el)) continue
            for (const attr of el.attributes) if (attr.name.startsWith('data-') && attr.value.length <= 60) tags.add(norm(attr.value))
        }
        // Prüfsumme (FNV-1a) aus Text, Zahl der sichtbaren Eingabefelder
        // und den Werten der sichtbaren Felder: eine Mengenänderung 1 → 2 ändert den Fingerabdruck
        const fields = [...document.body.querySelectorAll('input, select, textarea')].filter(el => el.type !== 'hidden' && !aside(el) && seen(el))
        const whole = texts.join(' ') + '\u0001' + fields.length + '\u0001' + fields.map(el => (el.type === 'checkbox' || el.type === 'radio' ? el.checked : el.value)).join('\u0002')
        let hash = 0x811c9dc5
        for (let i = 0; i < whole.length; i++) hash = Math.imul(hash ^ whole.charCodeAt(i), 0x01000193) >>> 0
        return {
            url: location.href,
            mark: hash.toString(36) + '.' + whole.length,
            found: (args.numbers || []).map(number => {
                const wanted = norm(number)
                return wanted.length >= 3 && (tags.has(wanted) || texts.filter(line => line.length <= 300).some(line => occurrences(line, wanted, true).length > 0))
            }),
        }
    }

    if (action === 'cart') {
        const wanted = norm(args.number)
        if (wanted.length < 3) return { status: 'not_found' }
        // Nur ganze Mengen ab 1 gehen ins Portal; alles andere (0, negativ, 2,5, keine Zahl) wird nicht gerundet und nicht gedrückt
        // (Ohne Angabe: ein Stück — so fragt die lesende Probe; cart.js schickt die Menge immer mit)
        const asked = args.qty === undefined ? 1 : Number(args.qty)
        if (!Number.isSafeInteger(asked) || asked < 1) return { status: 'quantity' }
        const all = cartButtons()
        const live = all.filter(shown)
        const buttons = live.length ? live : all
        // Knöpfe nebeneinander gehören zu einem Teil (Kachel- und Listenansicht); der erste steht für alle
        const heads = buttons.filter((button, i) => buttons.findIndex(other => other.parentElement === button.parentElement) === i)
        /** Bereich eines Knopfs: so weit nach oben, wie kein Warenkorb-Knopf eines anderen Teils dazukommt */
        const units = new Map(heads.map(head => {
            const foreign = buttons.filter(button => button.parentElement !== head.parentElement)
            let top = head.parentElement
            while (top !== document.body && top.parentElement && !foreign.some(button => top.parentElement.contains(button))) top = top.parentElement
            return [head, top]
        }))

        // ── Wo steht die Nummer? ──
        const ASIDE = 'script, style, noscript, template, option, select, textarea, nav, h1, [role=navigation], [role=search], [class*=breadcrumb i], [class*=autocomplete i], [class*=suggest i]'
        // Querverweise („OE: W 712“, „ersetzt W 712“, „passend für W 712“) und Such-Echos („Suchergebnis für W 712“) nennen die Nummer,
        // sind aber nicht das Teil. Ein Vorkommen ist ein Querverweis, wenn unmittelbar davor ein solches Etikett steht: im selben Block,
        // und bis zur Fundstelle kein anderes Etikett (auch kein Eigen-Etikett wie „Art.-Nr.“) und kein Trennstrich; eine Aufzählung
        // hinter dem Etikett („Vergleichsnummern: A 1, B 2, W 712“) gehört ganz dazu, höchstens etwa 300 Zeichen weit.
        // Als ganze Wörter, damit „Hersteller“, „Oel“, „Referenzpreis“, „Ersatzfilter“, „Vergleichen“ nicht treffen
        const W = '(?<![\\p{L}\\p{N}])'
        const E = '(?![\\p{L}\\p{N}])'
        // Bloße Wörter wie Original, OE, OEM, Referenz, Vergleich stehen mitten in Titeln („Original MANN-FILTER Ölfilter W 712“):
        // sie sind nur ein Etikett mit Nr/Nummer-Endung, mit Doppelpunkt unmittelbar vor der Nummer (BARE) oder als ganzer Text einer Etikett-Zelle (WHOLE)
        const CROSS = new RegExp(W + '(?:oem?[-\\s]?(?:nr|nummern?|no|numbers?)\\.?|original[-\\s]?(?:nr|nummern?|numbers?)\\.?|vergleichs?[-\\s]?(?:nr|nummern?)\\.?|vergl\\.(?:[-\\s]?nr\\.?)?'
            + '|referenz(?:en)?[-\\s]?(?:nr|nummern?)\\.?|refs?\\.?[-\\s]?nr\\.?|references|kreuz-?referenz(?:en)?|cross(?:[-\\s]?ref(?:erence)?s?)?|(?:oe|oem)[-\\s]referenz(?:en)?|(?:oe|oem)\\s+references?|querverweis(?:e)?|ersetzt(?:\\s+durch)?|ersatz\\s+f[üu]r|ersatzteile?\\s+f[üu]r|geeignet\\s+f[üu]r'
            + '|nachfolger(?:\\s+(?:von|f[üu]r))?|vorg[äa]nger|statt|anstelle(?:\\s+von)?|siehe(?:\\s+auch)?|vorher|fr[üu]her|ehemals|alte\\s+(?:nummer|nr\\.?)|passend(?:e[nrms]?)?\\s+(?:zu|f[üu]r|fuer)'
            + '|alternativ(?:e|en)?[-\\s]?(?:nr|nummern?)\\.?|(?:wettbewerber|konkurrenz)[-\\s]?(?:nr|nummern?)?\\.?'
            + '|kompatibel\\s+(?:mit|zu)|alternative[n]?\\s+(?:zu|f[üu]r)|[äa]quivalent|interchange|replaces|replaced\\s+by|replacement\\s+for|supersedes|superseded\\s+by|see\\s+also|formerly|previous|compatible\\s+with|equivalent(?:\\s+to)?'
            + '|zamiennik(?:i|[óo]w)?|odpowiednik(?:i|[óo]w)?|zast[ęe]puje|zast[ąa]piony\\s+przez|zamiast|nr\\s+oe|numer\\s+oryginalny|numery?\\s+por[óo]wnawcz\\w*|numer\\s+oe|pasuje\\s+do'
            // Lieferumfang, Zubehör-Zusammenhang: die Nummer gehört zu einem anderen Teil
            + '|(?:im\\s+|der\\s+)?lieferumfang|mitgeliefert\\w*|beigelegt\\w*|scope\\s+of\\s+delivery|in\\s+the\\s+box|package\\s+contents?|dazu\\s+passend\\w*|kombinierbar\\s+mit|verwendbar\\s+mit|zusammen\\s+mit|beinhaltet|ben[öo]tigt(?:\\s+f[üu]r)?'
            + '|geh[öo]rt\\s+zu|passt\\s+zu|do\\s+filtra|w\\s+zestawie)' + E, 'giu')
        // Wörter, die ein Zubehör- oder Bündel-Zusammenhang einleiten, aber auch in Titeln stehen („Ölwechsel-Bundle“): mit Doppelpunkt ein Etikett,
        // sonst nur, solange bis zur Nummer keine Wörter dazwischen stehen (wie BARE). Dazu die kurzen Wörter („With W 712“, „Fits W 712“, „Dazu: W 712“)
        const ACC = new RegExp(W + '(?:(?:passende[sn]?|weiteres|optionales|empfohlenes|zus[äa]tzliches|related|optional|recommended|matching|compatible|original)\\s+)?'
            + '(?:zubeh[öo]r(?:teile?|artikel|produkte|tipps?)?|accessor(?:y|ies)|akcesoria|dodatki|bundles?|paket(?:e|inhalt|angebot)?|with|for|fits?|suitable\\s+for|dazu|au(?:ß|ss)erdem|erg[äa]nzend\\w*|zus[äa]tzlich)'
            + '(?:\\.|\\s*[:：])?' + E, 'giu')
        // Bloßes Wort: mit Doppelpunkt ein Etikett wie jedes andere („OE: 0451103079, W 712“); ohne nur, wenn bis zur Nummer keine Wörter dazwischen stehen
        // („OEM W 712“, nicht „OEM Ölfilter W 712“, „Original MANN-FILTER Ölfilter W 712“) — geprüft in markBefore
        const BARE = new RegExp(W + '(?:oem?|original|vergleichs?|vergleiche|alternativen?|ersatz|referenz|reference|ref)(?:\\.|\\s*[:：])?' + E, 'giu')
        // Etikett für sich allein als ganzer Text einer Zelle (dt, th, label): ohne Doppelpunkt ein Querverweis; mit Doppelpunkt sind Referenz, Reference, Ref. die eigene Nummer
        const WHOLE = /^(?:oem?|original|vergleichs?|vergleiche|alternativen?|alternativ|alternative|ersatz|replacement|referenz(?:en)?|references?|refs?\.?|cross|querverweis(?:e)?)$/i
        const ECHO = new RegExp(W + '(?:such\\w*|search\\w*|ergebnis\\w*|results?|treffer|eingabe|anfrage|query|keyword|begriff|szuka\\w*|wyszuk\\w*|wynik\\w*|znalezion\\w*|found|gefunden|fraz\\w*|zapytan\\w*)(?:\\s+(?:f[üu]r|zu|nach|for|of|dla))?' + E, 'giu')
        // Eigen-Etiketten: was dahinter steht, ist die Nummer des Teils selbst
        const OWN = new RegExp(W + '(?:art(?:ikel)?[-.\\s]*(?:nr|nummer|no|code)\\.?|herstellernummer|hersteller[-\\s]?nr\\.?|teile[-\\s]?(?:nr|nummer)\\.?|mpn|sku|bestell[-\\s]?(?:nr|nummer)\\.?|best\\.[-\\s]?nr\\.?|part\\s*(?:no|number|nr)\\.?|item\\s*(?:no|code)\\.?|zusteller\\s*kode|numer\\s+(?:katalogowy|artyku[łl]u|producenta)|nr\\s+kat\\.?|produkt[-\\s]?(?:nr|nummer)\\.?|manufacturer(?:\\s+part)?\\s*(?:no|number|nr)\\.?)' + E, 'giu')
        const OWN_COLON = new RegExp('(?<![\\p{L}\\p{N}])(?<!(?:cross|oe|oem|original|vergleich\\w*)[-\\s])(?:referenz|reference|refs?\\.?)\\s*[:：]', 'giu')
        // Etiketten für den Inhalt eines Sets oder Bündels: die Nummer dahinter ist ein anderes Teil, das mitgeliefert wird. Kurze Allerweltswörter
        // (Inhalt, Contents, Optional) sind nur als ganzer Text einer Etikett-Zelle oder Überschrift (CONTENT_WHOLE) oder mit Doppelpunkt unmittelbar dahinter
        // (CONTENT_COLON) ein Etikett, nicht als Wort im Fließtext („Inhalt 1 Liter“, „optional erhältlich“)
        const CONTENT_WORDS = '(?:inhalt|enthaltene\\s+teile|bestandteile|komponenten|contents|included(?:\\s+parts)?|kit\\s+components|teileliste|st[üu]ckliste|b[üu]ndelinhalt|beiliegend|zawarto[śs][ćc](?:\\s+zestawu)?|sk[łl]ad(?:\\s+zestawu)?|optional)'
        const CONTENT_COLON = new RegExp(W + CONTENT_WORDS + '\\s*[:：]', 'giu')
        const CONTENT_WHOLE = new RegExp('^' + CONTENT_WORDS + '$', 'iu')
        // „Mit Ölfilter W 712“ am Anfang eines Satzes: die Nummer ist das danach genannte Zubehörteil. Gilt nur, wenn sie unmittelbar auf dieses eine Wort folgt
        const WITH_START = /(?:^|[.!?]\s+)(?:mit|with)\s+\p{L}[\p{L}-]{3,}(?=\s)/giu
        /** Alle Etiketten eines Textes: { start, end, cross } nach Ende geordnet; bei gleichem Ende steht das Eigen-Etikett zuletzt */
        const marksOf = (text, bars = true, spaced = false) => {
            const marks = []
            for (const [pattern, cross, echo, bare, acc] of [[CROSS, true, false, false], [ECHO, true, true, false], [OWN, false, false, false], [OWN_COLON, false, false, false], [BARE, true, false, true], [ACC, true, false, true, true], [CONTENT_COLON, true, false, false]]) {
                for (const m of text.matchAll(pattern)) {
                    // Als Etikett für sich allein (Aufbau) taugt ein Such-Echo nur mit Wörtchen dahinter („Suchergebnis für“)
                    if (spaced && echo && !/\s/.test(m[0])) continue
                    marks.push({ start: m.index, end: m.index + m[0].length, cross, bare: bare && !/[:：]/.test(m[0]), acc: !!acc && /zubeh|accessor|akcesoria|dodatki|bundle|paket/i.test(m[0]) })
                }
            }
            for (const m of text.matchAll(WITH_START)) marks.push({ start: m.index, end: m.index + m[0].length, cross: true, adjacent: true })
            if (bars) for (let bar = text.indexOf('|'); bar >= 0; bar = text.indexOf('|', bar + 1)) marks.push({ start: bar, end: bar + 1, cross: false })
            return marks.sort((x, y) => x.end - y.end || (x.cross ? -1 : 1))
        }
        /** Das letzte Etikett vor Stelle at des Blocktextes (null: keines) */
        const markBefore = (text, at) => {
            // Ein bloßes Wort ohne Doppelpunkt gilt nur, solange dazwischen keine Wörter stehen („OEM W 712“, nicht „OEM Ölfilter W 712“)
            const last = marksOf(text).filter(mark => mark.end <= at && !(mark.bare && /\p{L}{4,}/u.test(text.slice(mark.end, at))) && !(mark.adjacent && text.slice(mark.end, at).trim() !== '')).pop()
            return last ? { cross: last.cross && at - last.end <= 300 } : null
        }
        // ── Etikett aus dem Aufbau, wenn im Block selbst keines vor der Nummer steht ──
        // Wörter, die ein Etikett nur ergänzen („Hersteller-Artikelnummer“, „Weitere Vergleichsnummern“)
        const FILL = new RegExp(W + '(?:enthalten|included|inbegriffen|nr|nummern?|numbers?|no|numer[y]?|kod|code|hersteller|manufacturer|produkt|product|original|oe|oem|weitere|alle|zu|der|die|des|the|other|more|list|liste|von|and|und|oraz)' + E, 'giu')
        // Einzelne Wörter, die als Überschrift oder Knopf alles Mögliche heißen können (Blättern, Verlauf) und darum kein Etikett sind
        const NOT_LABEL = new Set(['previous', 'vorher', 'früher', 'frueher', 'statt', 'zamiast', 'siehe', 'ehemals', 'formerly', 'anstelle', 'vorgänger', 'see also', 'siehe auch'])
        /** Ist der GANZE Text ein Etikett (kurz, Doppelpunkt am Ende erlaubt)? 'cross' (Querverweis), 'own' (Eigen-Etikett) oder null */
        const wholeLabel = (raw, bareWord = false, heading = false) => {
            const colon = /[:：]\s*$/.test(squeeze(raw))
            const text = squeeze(raw).replace(/\s*[:：]\s*$/, '')
            if (!text || text.length > 40 || NOT_LABEL.has(text.toLowerCase())) return null
            // „Inhalt“ als ganzer Text: Etikett in dt, th, label, Etikett-Zelle oder Überschrift, mit Doppelpunkt („Inhalt:“) in jedem Block
            if ((bareWord || heading || colon) && CONTENT_WHOLE.test(text)) return 'cross'
            if (bareWord && WHOLE.test(text)) return colon && /^(?:referenz|reference|refs?\.?)$/i.test(text) ? 'own' : 'cross'
            // Ein bloßes Wort (OE, Original …) ist nur als ganzer Text einer Zelle, eines dt, th oder label oder neben einem anderen Etikett („Vergleichsnummern (OE)“) eines
            const all = marksOf(text, false, true)
            const marks = bareWord || (colon || heading) && all.some(mark => mark.acc) || all.some(mark => !mark.bare) ? all : []
            if (!marks.length) return null
            let rest = text
            for (const mark of [...marks].sort((x, y) => y.start - x.start)) rest = rest.slice(0, mark.start) + ' ' + rest.slice(mark.end)
            if (/[\p{L}\p{N}]/u.test(rest.replace(FILL, ' '))) return null
            // Trägt das Etikett beide Arten („Art.-Nr. / OE-Nr.“), ist im Zweifel der Querverweis gemeint: nicht drücken
            return marks.some(mark => mark.cross) ? 'cross' : 'own'
        }
        const spots = new Set()
        // Zeilen, die ihre Nummer als Eigenschaft tragen (data-item-code="W 712"), und versteckte Formularfelder
        for (const el of document.body.querySelectorAll('*')) {
            if (el.tagName === 'INPUT') {
                if (el.type === 'hidden' && el.value.length <= 60 && norm(el.value) === wanted && el.parentElement && !/search|query|phrase|term|keyword|such|szuk|fraz/i.test(el.name + ' ' + el.id)
                    && !el.form?.querySelector('input[type=search]')) spots.add(el.parentElement)
                continue
            }
            for (const attr of el.attributes) {
                if (!attr.name.startsWith('data-') || attr.value.length > 60 || norm(attr.value) !== wanted || /search|query|phrase|term|keyword|such|szuk|fraz/i.test(attr.name)) continue
                // Ein Knopf, der die Nummer trägt, zählt nur als Warenkorb-Knopf — nicht „Vergleichen“ oder „Merken“
                if (seen(el) && (!el.matches('button, a, [role=button]') || buttons.includes(el))) spots.add(el)
                break
            }
        }
        // Die Nummer als sichtbarer Text: je Block (Absatz, Zelle, Listenpunkt, Zeile) der Text zusammen, damit das Etikett vor der
        // Fundstelle zu sehen ist, auch wenn es in einem anderen Element steht. Nur eigene Vorkommen zählen
        const blockOf = el => { while (el && el !== document.body && /^(inline|contents)/.test(getComputedStyle(el).display)) el = el.parentElement; return el || document.body }
        const blocks = []
        let open = null
        const reader = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT)
        for (let node = reader.nextNode(); node; node = reader.nextNode()) {
            if (node.nodeType === 1) { if (node.tagName === 'BR') open = null; continue }
            const el = node.parentElement
            if (!node.nodeValue.trim() || !el || el.closest('script, style, noscript, template') || !seen(el) || el.closest(ASIDE) || el.closest('form')?.querySelector('input[type=search]')) continue
            // Ein label gehört zu einem Formularfeld (for=… oder ein Feld darin) und ist dann keine Fundstelle; ein bloßes „Vergleichsnummer:“ schon
            const owner = el.closest('label')
            if (owner && (owner.hasAttribute('for') || owner.querySelector('input, select, textarea, button'))) continue
            const unit = blockOf(el)
            if (open?.unit !== unit) blocks.push(open = { unit, text: '', parts: [] })
            open.parts.push({ el, at: open.text.length, text: node.nodeValue })
            open.text += node.nodeValue + ' '
        }
        /** Gehört das Etikett zu einem anderen Teil (liegt im Bereich eines anderen Knopfs, die Nummer aber nicht)? */
        const tops = new Map(heads.map(head => [units.get(head), head]))
        const foreignLabel = (labelEl, valueEl) => {
            for (let up = labelEl; up; up = up.parentElement) {
                if (tops.has(up)) return !up.contains(valueEl)
            }
            return false
        }
        const TABLE = 'table, [role=table], [role=grid], [role=treegrid]'
        const CELL = 'td, th, [role=cell], [role=gridcell]'
        const cellsOf = row => Array.from(row.children).filter(c => /^(TD|TH)$/.test(c.tagName) || /^(cell|gridcell|columnheader|rowheader)$/.test(c.getAttribute('role') || ''))
        const span = c => Math.max(1, parseInt(c.getAttribute('colspan'), 10) || 1)
        // Etikett einer Kopf- oder Nachbarzelle, je Element nur einmal gelesen (innerText legt die Seite aus)
        const known = new Map()
        const labelIn = el => { if (!known.has(el)) known.set(el, wholeLabel(el.innerText || el.textContent, true)); return known.get(el) }
        // Ein Block, der sich selbst als Etikett ausgibt (tile-lbl, product-label, attr-key)
        const LABEL_CLASS = /(?:^|[-_\s])(?:label|lbl|key|term|attr|attribute|prop|property|caption|heading|head)(?:$|[-_\s])/i
        const LABEL_ATTRS = ['data-label', 'data-title', 'data-th', 'data-column', 'data-name', 'aria-label', 'title']
        /** Regel a: Etikett einer Tabellenzelle: Eigenschaften der Zelle, Kopfzelle der Spalte (colspan gezählt), Zeilenkopf */
        const cellLabel = (cell, unit, index) => {
            const row = cell.parentElement
            if (!row) return null
            // a1 Eigenschaften der Zelle (und des Blocks darin)
            for (const holder of [unit, cell]) {
                for (const name of LABEL_ATTRS) {
                    if (holder === unit && unit !== cell && name === 'aria-label') continue
                    const value = holder.getAttribute(name)
                    const kind = value && wholeLabel(value, true)
                    if (kind) return { kind, el: holder }
                }
            }
            // Die Zelle davor oder dahinter im selben Block der Zelle trägt das Etikett (nur innerhalb der Zelle)
            const inside = walkBack(index, cell)
            if (inside) return inside
            const table = cell.closest(TABLE)
            const cells = cellsOf(row)
            const at = cells.indexOf(cell)
            if (table && at >= 0) {
                // a2 Kopfzelle derselben Spalte
                let rows = []
                if (table.tagName === 'TABLE') {
                    rows = table.tHead ? Array.from(table.tHead.rows) : []
                    const first = table.rows[0]
                    if (!rows.length && first && first !== row && cellsOf(first).length && cellsOf(first).every(c => c.tagName === 'TH')) rows = [first]
                } else {
                    rows = Array.from(table.querySelectorAll('[role=row]')).filter(r => r !== row && !r.contains(row) && r.querySelector('[role=columnheader]'))
                }
                let col = 0
                for (const c of cells.slice(0, at)) col += span(c)
                for (const head of rows.slice(-3).reverse()) {
                    let from = 0
                    for (const c of cellsOf(head)) {
                        if (col >= from && col < from + span(c)) {
                            const kind = labelIn(c)
                            if (kind) return { kind, el: c }
                            break
                        }
                        from += span(c)
                    }
                }
                // a3 Zeilenkopf: das nächste th davor in der Zeile (eine Zelle davor, deren ganzer Text ein Etikett ist, findet walkBack)
                const th = cells.slice(0, at).reverse().find(c => c.tagName === 'TH' || /^(rowheader|columnheader)$/.test(c.getAttribute('role') || ''))
                const kindTh = th && labelIn(th)
                if (kindTh) return { kind: kindTh, el: th }
            }
            return null
        }
        /**
         * Regeln c und d: der Textblock unmittelbar davor, wenn sein ganzer Text ein Etikett ist; steht davor ein gleichartiger
         * Geschwister-Block mit nur einem kurzen Wert (li neben li, dd neben dd, div neben div), geht es weiter zurück
         * (höchstens 30 Schritte) bis zu einem Etikett — auch bis zur Überschrift vor einer Liste. limit: nicht über diesen Bereich hinaus
         */
        const walkBack = (index, limit) => {
            const block = blocks[index]
            for (let j = index - 1; j >= 0 && j >= index - 30; j--) {
                const prev = blocks[j]
                if (limit && !limit.contains(prev.unit)) return null
                // Etikett-Zelle: die erste von genau zwei Zellen einer Zeile (Etikett | Wert), deren ganzer Text der Block ist; die Fundstelle steht
                // in der zweiten. Sie zählt wie dt, th und label: auch ein bloßes Wort („Zubehör“, „Inhalt“, „OE“) ist dort ein Etikett
                const cell = prev.unit.closest(CELL)
                const pair = cell?.parentElement ? cellsOf(cell.parentElement) : []
                const labelCell = pair.length === 2 && pair[0] === cell && pair[1].contains(block.unit) && squeeze(cell.textContent) === squeeze(prev.text)
                const kind = wholeLabel(prev.text, labelCell || /^(?:LABEL|DT|TH|LEGEND|CAPTION|SUMMARY)$/.test(prev.unit.tagName) || LABEL_CLASS.test(prev.unit.getAttribute('class') || ''), /^H[2-6]$/.test(prev.unit.tagName))
                if (kind) return { kind, el: prev.unit }
                const sibling = prev.unit.parentElement === block.unit.parentElement && prev.unit.tagName === block.unit.tagName && squeeze(prev.text).length <= 40
                if (!sibling) return null
                // ein Geschwister mit eigenem Etikett im Text („OE: 0451103079“) ist kein bloßer Wert: die Aufzählung endet hier
                if (marksOf(prev.text).length) return null
            }
            return null
        }
        /** Regel b: das dt vor einem dd, auch über mehrere dd hinweg */
        const termLabel = dd => {
            for (let up = dd.previousElementSibling; up; up = up.previousElementSibling) {
                if (up.tagName === 'DT') { const kind = labelIn(up); return kind ? { kind, el: up } : null }
            }
            return null
        }
        /** Das geltende Etikett aus dem Aufbau für die Fundstelle part im Block index: 'cross' (Querverweis), 'own' oder null */
        const structuralKind = (index, part) => {
            const unit = blocks[index].unit
            const cell = part.el.closest(CELL)
            const dd = part.el.closest('dd')
            const found = (cell && cellLabel(cell, unit, index)) || (dd && termLabel(dd)) || walkBack(index, null)
            if (!found) return null
            return found.kind === 'cross' && foreignLabel(found.el, part.el) ? null : found.kind
        }
        /**
         * Steht im Text eine fremde Teilenummer? Erst fallen Preise, Prozente, Mengen, Zeiten und Daten weg;
         * als Teilenummer gilt dann Buchstaben und Ziffern in einem Wort (GDB1550, 1K0615301AA), GROSSBUCHSTABEN
         * mit Ziffern (K 999, OC 47, W 712/95) und Ziffernfolgen ab fünf Ziffern (0 451 103 079, 302 051)
         */
        const foreignNumber = (raw, wanted) => {
            const unit = 'St[üu]cke?|Stk|St|szt|pcs|pieces|x|Tage?n?|Werktage?n?|dni|dzie[nń]|days?|h|Std|Stunden?|min|Minuten|kg|g|mm|cm|m|ml|l'
            const text = ' ' + raw.replace(/\s+/g, ' ') + ' '
            const cleaned = text
                .replace(new RegExp([...wanted].join('[\\s./-]*'), 'gi'), ' ')
                .replace(/\d{4}-\d{2}-\d{2}|\d{1,2}\.\d{1,2}\.(?:\d{2,4})?|\d{1,2}:\d{2}(?::\d{2})?|\bKW\s*\d{1,2}/gi, ' ')
                .replace(/(?<![A-Za-z0-9.,])\d[\d.,]*\s*(?:€|EUR|PLN|USD|CHF|GBP|z[łl]|\$|£)(?![A-Za-z])|(?:€|EUR|PLN|USD|CHF|GBP|\$|£)\s*\d[\d.,]*/gi, ' ')
                .replace(/(?<![A-Za-z0-9.,])\d+(?:[.,]\d{3})*[.,]\d{2}(?![\d.,A-Za-z])/g, ' ')
                .replace(/(?<![A-Za-z0-9])\d+(?:[.,]\d+)?\s*%/g, ' ')
                .replace(new RegExp('[<>≥≤]?\\s*(?<![A-Za-z0-9.,])\\d+(?:[.,]\\d+)?\\s*(?:' + unit + ')(?![A-Za-z0-9äöüÄÖÜß])', 'gi'), ' ')
            if (/(?<![A-Za-z0-9])(?=[A-Za-z0-9]*[A-Za-z])(?=(?:[A-Za-z0-9]*\d){2})[A-Za-z0-9]{4,}(?![A-Za-z0-9])/.test(cleaned)) return true
            if (/(?<![A-Za-zÄÖÜ0-9])[A-ZÄÖÜ]{1,6}[\s./-]\d{2}/.test(cleaned)) return true
            return [...cleaned.matchAll(/(?<![A-Za-z0-9])\d+(?:[\s.\-/]\d+)*/g)].some(match => match[0].replace(/\D/g, '').length >= 5)
        }
        // ── Die Nummer steht im Text eines anderen Teils: Set, Satz, Zubehör, Dichtung für …, oder in einer Aufzählung mit anderen Teilenummern ──
        const MEMBER = new RegExp(W + '(?:enth[äa]lt|enthalten|bestehend\\s+aus|besteht\\s+aus|inkl\\.?|inklusive|einschlie(?:ß|ss)lich|(?:set|satz|kit)\\s+(?:aus|mit|von|of|with)|zubeh[öo]r\\s+(?:zu|f[üu]r|fuer)'
            + '|(?:dichtung|dichtungen|dichtring|dichtringe|halter|satz|set)\\s+f[üu]r|passend\\s+zu|includes?|including|contains|consists\\s+of|accessor(?:y|ies)\\s+(?:for|to)|(?:gasket|seal)\\s+for|zawiera|w\\s+zestawie|komplet\\s+z)' + E, 'giu')
        // „für“ gefolgt von höchstens zwei Wörtern und der Nummer („Dichtung für Ölfilter W 712“); steht die Nummer vor dem „für“ („W 712 Ölfilter für VW Golf“), gilt das nicht
        const FOR_NEAR = /(?<![\p{L}\p{N}])f[üu]r(?:\s+[\p{L}-]{1,25}){0,2}\s*$/iu
        // „mit“ unmittelbar vor der Nummer („Set mit W 712“), oder mit einem Wort dazwischen, wenn davor ein Set-Wort steht („Wechselset mit Ölfilter W 712“);
        // steht „mit“ hinter der Nummer („W 712 mit Dichtring“), ist die Nummer das Teil
        const WITH_NEAR = /(?<![\p{L}\p{N}])mit\s*$/iu
        const WITH_SET = /(?:set|satz|kit|paket|bundle|service|inspektion|komplett|wechsel)[\p{L}-]*\s+mit(?:\s+[\p{L}-]{1,25})\s*$/iu
        /** Steht die Fundstelle (von from bis to) in einer Klammer, in der außer ihr weitere Bestandteile aufgezählt sind (+, &, Komma, /, und)? */
        const inBracketList = (text, from, to) => {
            const open = Math.max(text.lastIndexOf('(', from), text.lastIndexOf('[', from))
            if (open < 0 || /[)\]]/.test(text.slice(open, from))) return false
            const close = [text.indexOf(')', to), text.indexOf(']', to)].filter(i => i >= 0).sort((x, y) => x - y)[0]
            if (close === undefined || /[(\[]/.test(text.slice(to, close))) return false
            const content = text.slice(open + 1, close).replace(text.slice(from, to), ' ')
            return /[+&,;]|\s\/\s|\s(?:und|and|sowie|oraz)\s/i.test(content) && /[\p{L}\p{N}]{2}/u.test(content)
        }
        const LISTING = /,\s|;|\s\+\s|\+(?=\s*[A-Za-z0-9])|\s&\s|\s\/\s|\s(?:und|and|sowie|oraz)\s/gi
        /**
         * Ist die Fundstelle (Stelle at im Blocktext) nur ein Bestandteil oder Zubehör eines anderen Teils? Das ist sie, wenn davor im
         * selben Satz ein Wort wie „enthält“, „inkl.“, „Set aus“, „Zubehör zu“, „Dichtung für“ steht (und dazwischen kein Eigen-Etikett),
         * oder wenn eine Aufzählung mit einer anderen Teilenummer unmittelbar anschließt („W 712, Luftfilter C 25 114“, „W 712 + C 25 114“).
         */
        const member = (text, at) => {
            const before = text.slice(0, at)
            let start = 0
            for (const end of before.matchAll(/(?<=\p{L}{5}|[\p{N})])[.!?]\s/gu)) start = end.index + 1
            const sentence = before.slice(start)
            const own = marksOf(before, false).filter(mark => !mark.cross).pop()
            const ownHere = own && own.start >= start ? own : null
            // Unmittelbar nach einem Eigen-Etikett („Art.-Nr.: W 712 …“) ist es die eigene Nummer
            if (ownHere && own.end >= before.length - 3) return false
            for (const found of sentence.matchAll(MEMBER)) {
                if (sentence.length - (found.index + found[0].length) <= 80 && !(ownHere && ownHere.start >= start + found.index)) return true
            }
            if (!ownHere && (FOR_NEAR.test(sentence) || WITH_NEAR.test(sentence) || WITH_SET.test(sentence))) return true
            const re = new RegExp(patterns.get(wanted).source, 'gi')
            re.lastIndex = at
            const found = re.exec(text)
            const foundEnd = at + (found ? found[0].length : 0)
            // Set-Titel mit Aufzählung: die Nummer steht in einer Klammer neben weiteren Bestandteilen („Ölwechsel-Set (W 712 + Dichtring)“)
            // oder unmittelbar neben einem + oder & („W 712 + Dichtring“, „Dichtring & W 712“)
            if (!ownHere && (inBracketList(text, at, foundEnd) || /^\s*(?:(?:\+|&)\s*\S|(?:und|and|sowie|oraz)\s+\p{L})/iu.test(text.slice(foundEnd)) || /\S\s*(?:\+|&|\s(?:und|and|sowie|oraz))\s*$/i.test(before) || /\+\s*(?:[\p{L}-]{1,25}\s+){0,2}$/u.test(before))) return true
            const left = before.split(LISTING)
            const right = text.slice(foundEnd).split(LISTING)
            // Die Nachbarpunkte der Aufzählung: kurz, mit einer fremden Teilenummer und höchstens drei Wörtern dazu („Luftfilter C 25 114“)
            const reference = item => !!item && item.length <= 60 && foreignNumber(item, wanted) && item.split(/\s+/).filter(word => /^\p{L}+$/u.test(word)).length <= 3
            return (left.length > 1 && reference(left[left.length - 2])) || (right.length > 1 && reference(right[1]))
        }
        /**
         * Steht unmittelbar vor der Fundstelle im selben Block ein eigenes Element, dessen ganzer Text ein Inhalts-Etikett ist
         * (<label>Inhalt</label><span>W 712</span>, <span class="key">Contents</span> <span>W 712</span>)? Das bloße Wort im Fließtext zählt nicht
         */
        const contentTag = (block, part, index) => {
            if (part.text.slice(0, index).trim()) return false
            for (let j = block.parts.indexOf(part) - 1; j >= 0; j--) {
                const prev = block.parts[j]
                if (!prev.text.trim()) continue
                if (prev.el === part.el || prev.el.contains(part.el)) return false
                return CONTENT_WHOLE.test(squeeze(prev.el.textContent).replace(/\s*[:：]\s*$/, ''))
            }
            return false
        }
        for (let at = 0; at < blocks.length; at++) {
            const block = blocks[at]
            for (const part of block.parts) {
                if (part.text.length > 120 || part.text.length < 3) continue
                // Ein Etikett im Block vor der Nummer gilt; fehlt es, das aus dem Aufbau; fehlt auch das, ist es die eigene Nummer
                if (occurrences(part.text, wanted).some(index => {
                    if (contentTag(block, part, index)) return false
                    const mark = markBefore(block.text, part.at + index)
                    return (mark ? !mark.cross : structuralKind(at, part) !== 'cross') && !member(block.text, part.at + index)
                })) spots.add(part.el)
            }
        }

        // Liegt die Fundstelle in einem Block, der sich nach Klasse oder Kennung als Zubehör, Lieferumfang, Bündel oder Empfehlung ausgibt, ist sie ein
        // Querverweis — auch wenn die Karte die einzige der Seite ist (Wörter am Anfang eines Klassenteils: accessories, product-accessory, relatedItems)
        const REFERENCE_BLOCK = /(?:^|[\s_-])(?:accessor\w*|zubeh\w*|bundle\w*|lieferumfang|scope-of-delivery|related\w*|cross[\s-]?sell\w*|up[\s-]?sell\w*)/i
        // Klassen und Kennungen, die als ganzes Wort einen Inhaltsblock nennen (nicht „content“, „main-content“, „product-contents-wrapper“)
        const CONTENT_BLOCK = /^(?:contents|included|enthalten|components|kit-(?:parts|items|contents)|set-(?:parts|items|contents)|package-contents|included-items|in-the-box|bom|parts-list|add-?ons|options|extras)$/
        // „contents“ und „components“ heißen auch Seitenrahmen (<div id="contents"> um die ganze Trefferliste). Auch dann wird nichts gedrückt:
        // ein Set mit eigenem Knopf sieht im Aufbau genauso aus, und dort wäre die Nummer nur ein Bestandteil
        const inReference = el => {
            for (let up = el; up && up !== document.body && up !== document.documentElement; up = up.parentElement) {
                const raw = (up.getAttribute('class') || '') + ' ' + up.id
                if (REFERENCE_BLOCK.test(raw.replace(/(?<=\p{Ll})(?=\p{Lu})/gu, ' '))) return true
                if (raw.replace(/(?<=\p{Ll})(?=\p{Lu})/gu, '-').toLowerCase().split(/\s+/).some(token => CONTENT_BLOCK.test(token.replace(/_/g, '-')))) return true
            }
            return false
        }
        for (const spot of [...spots]) if (inReference(spot)) spots.delete(spot)

        // ── Zu welchem Knopf gehört sie? ──
        const depth = el => { let n = 0; for (; el.parentElement; el = el.parentElement) n++; return n }
        const common = (one, two) => { let up = one; while (up && !up.contains(two)) up = up.parentElement; return up }
        /** Sichtbarer Text ohne Knöpfe, Eingabefelder, Auswahllisten, label, script/style und nicht gerenderte Elemente */
        const freeText = el => {
            const parts = []
            const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT)
            for (let node = walker.nextNode(); node; node = walker.nextNode()) {
                const up = node.parentElement
                const skip = up?.closest('button, [role=button], select, textarea, label, script, style, noscript, template, option, datalist')
                if (!up || (skip && el.contains(skip)) || !seen(up)) continue
                parts.push(node.nodeValue)
            }
            return parts.join(' ')
        }
        /**
         * Gehört die Fundstelle (Bereich area) wirklich zum Knopf? B ist das Kind von area auf dem Weg zum Knopf —
         * es nennt die gesuchte Nummer nicht und ist darum ein eigener Teil, wenn es eine Überschrift, ein größeres
         * Bild, eine fremde Teilenummer oder einen Empfehlungsbereich enthält. Liegt der Knopf direkt in area, gibt es kein B.
         */
        const alien = (head, area) => {
            if (head === area || head.parentElement === area) return false
            let side = head
            while (side.parentElement !== area) side = side.parentElement
            if (side.querySelector('h1, h2, h3, h4, h5, h6, [role=heading]')) return true
            if ([...side.querySelectorAll('img, picture')].some(image => {
                if (image.closest('button, [role=button]')) return false
                const r = image.getBoundingClientRect()
                return r.width >= 48 && r.height >= 48
            })) return true
            for (let up = head; ; up = up.parentElement) {
                if (up.tagName === 'ASIDE' || RECOMMENDED.test((up.getAttribute('class') || '') + ' ' + up.id)) return true
                if (up === side) break
            }
            return foreignNumber(freeText(side), wanted)
        }
        // Für jeden Knopf zählt die nächste Fundstelle: die mit dem tiefsten gemeinsamen Vorfahren. Gehört sie
        // einem anderen Teil (ein Treffer ohne Knopf neben dem Nachbarn mit Knopf, Empfehlung, Zubehör), zählt sie nicht
        const matches = new Map()
        let stray = [...spots].filter(spot => !heads.some(head => units.get(head).contains(spot))).length
        for (const head of heads) {
            let area = null
            for (const spot of spots) {
                if (!units.get(head).contains(spot)) continue
                const joint = common(spot, head)
                if (!area || depth(joint) > depth(area)) area = joint
            }
            if (!area) continue
            if (alien(head, area)) stray++
            else matches.set(head, area)
        }
        if (!matches.size) return { status: stray ? 'no_cart_button' : 'not_found' }

        /** Wörter eines Textes: Folgen aus Buchstaben und Ziffern, klein geschrieben */
        const words = text => String(text || '').toLowerCase().match(/[\p{L}\p{N}]+/gu) || []
        /** Alles, was ein Treffer an Wörtern trägt: Text, Bildtext (alt, title) und data-Eigenschaften */
        const names = el => {
            const parts = []
            const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT)
            for (let node = walker.nextNode(); node; node = walker.nextNode()) if (!node.parentElement?.closest('script, style, noscript, template')) parts.push(node.nodeValue)
            for (const c of [el, ...el.querySelectorAll('*')].slice(0, 400)) {
                for (const a of c.attributes) if (a.name.startsWith('data-') || a.name === 'alt' || a.name === 'title') parts.push(a.value)
            }
            return parts.join(' ')
        }
        /**
         * Steht die Marke im Treffer? Auf Wortgrenzen: die Wortfolge der Marke zusammenhängend, oder
         * zusammengeschrieben (MANN-FILTER ↔ MANNFILTER, BLUE PRINT ↔ BLUEPRINT), oder ihr erstes Wort mit
         * mindestens drei Zeichen als ganzes Wort (MANN in „MANN+HUMMEL“). „ATE“ steckt nicht in „PRIVATE“.
         */
        const brandIn = (text, wantedBrand) => {
            const b = words(wantedBrand)
            if (!b.length) return true
            const t = words(text)
            const joined = b.join('')
            for (let i = 0; i < t.length; i++) {
                if (b.every((word, k) => t[i + k] === word)) return true
                for (let j = i, glued = ''; j < t.length && glued.length < joined.length; j++) {
                    glued += t[j]
                    if (glued === joined) return true
                }
            }
            const first = b.find(word => word.length >= 3)
            return !!first && t.includes(first)
        }
        // Eine andere Marke mit derselben Nummer ist ein anderes Teil. Im Zweifel nichts drücken
        const fitting = [...matches.keys()].filter(head => !args.brand || brandIn(names(matches.get(head)), args.brand))
        if (fitting.length !== 1) return { status: fitting.length ? 'ambiguous' : 'not_found', rows: matches.size }

        const head = fitting[0]
        const area = matches.get(head)
        const group = buttons.filter(button => button.parentElement === head.parentElement)
        const button = group.find(shown) || head
        // Mengenfeld: das nächste am Knopf, höchstens im Treffer
        const scope = area === head ? head.parentElement : area
        const amount = el => !el.disabled && !el.readOnly && el.type !== 'hidden' && el.type !== 'checkbox' && el.type !== 'radio'
            && (el.type === 'number' || /qty|quant|menge|anzahl|ilo[sś][cć]|amount|count|st(ü|ue)ck|pcs|pieces|szt|stk/i.test([el.name, el.id, el.getAttribute('class'), el.getAttribute('aria-label'), el.placeholder, el.title].join(' ')))
        let field = null
        for (let up = head.parentElement; up && !field; up = up === scope ? null : up.parentElement) {
            const fields = [...up.querySelectorAll('input, select')].filter(amount)
            field = fields.find(shown) || fields[0] || null
        }
        // Rückfall: das einzige sichtbare Texteingabefeld im Treffer, wenn eine ganze Zahl von 1 bis 9999 darin steht
        // und das Feld nicht nach etwas anderem aussieht (Notiz, Kommission, Gutschein, Suche, Postleitzahl …)
        if (!field) {
            const OTHER = /note|notiz|bemerk|komment|comment|kommission|referenz|reference|coupon|gutschein|voucher|rabatt|search|such|plz|zip|mail|(?<![a-z])tel(?![a-z])|telefon|phone|fax/i
            const texts = [...scope.querySelectorAll('input')].filter(el => ['text', 'tel', ''].includes((el.getAttribute('type') || '').toLowerCase()) && !el.disabled && !el.readOnly && shown(el))
            const only = texts.length === 1 ? texts[0] : null
            if (only && /^\d{1,4}$/.test(only.value.trim()) && Number(only.value) >= 1
                && !OTHER.test([only.name, only.id, only.placeholder, only.getAttribute('aria-label'), only.title].join(' '))) field = only
        }
        const qty = asked
        const bound = name => (field && !(field instanceof HTMLSelectElement) && field.getAttribute(name) !== null && field.getAttribute(name) !== '' && !isNaN(Number(field.getAttribute(name)))
            ? Number(field.getAttribute(name)) : null)
        const [min, max, step] = [bound('min'), bound('max'), bound('step')]
        const option = field instanceof HTMLSelectElement ? [...field.options].find(o => Number(o.value) === qty && o.value !== '') : null
        // Die Menge muss ins Feld passen (Verpackungseinheit, Höchstmenge): nie eine andere Menge bestellen als gewünscht
        const fits = field instanceof HTMLSelectElement ? !!option
            : !field || ((min === null || qty >= min) && (max === null || qty <= max) && (step === null || step <= 0 || Math.abs(((qty - (min ?? 0)) / step) % 1) < 1e-9))
        const label = describe(button).slice(0, 80)
        if (args.probe) return { status: 'probe', label, qty_field: !!field, fits, rows: matches.size, buttons: heads.length, stray, badge: badge() }
        if (!fits) return { status: 'quantity', min, max, step }

        const before = badge()
        let set = qty === 1
        // Was das Portal aus der Menge gemacht hat (es rundet auf die Verpackungseinheit, setzt Höchstmengen)
        const current = () => Number(String(field.value).trim().replace(',', '.'))
        if (option) {
            field.value = option.value
            field.dispatchEvent(new Event('change', { bubbles: true }))
            set = true
        } else if (field) {
            // Wie getippt, damit das Portal die Menge mitbekommt
            try { Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(field, String(qty)) } catch { field.value = String(qty) }
            field.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertText', data: String(qty) }))
            field.dispatchEvent(new Event('change', { bubbles: true }))
            set = true
        }
        if (field && current() !== qty) return { status: 'quantity', min, max, step, got: field.value }
        const press = () => {
            button.click()
            // qty: was im Warenkorb landet — ohne Mengenfeld ein Stück
            return { status: 'clicked', label, qty: set ? qty : 1, badge: before }
        }
        if (!field) return press()
        // Manche Portale rechnen die Menge erst einen Augenblick später um: nach etwa 150 ms und nach etwa 450 ms noch
        // einmal nachlesen, dann erst drücken
        const wrong = () => ({ status: 'quantity', min, max, step, got: field.value })
        return new Promise(resolve => setTimeout(() => {
            if (current() !== qty) return resolve(wrong())
            setTimeout(() => resolve(current() !== qty ? wrong() : !button.isConnected ? { status: 'ambiguous' } : press()), 300)
        }, 150))
    }
    return null
}

// Firefox: als Skript im Tab des Portals, gerufen von firefox/background.js
if (typeof browser !== 'undefined' && typeof document !== 'undefined' && browser.runtime?.onMessage && !globalThis.oserpPilotListening) {
    globalThis.oserpPilotListening = true
    browser.runtime.onMessage.addListener(message => (message?.pilot ? Promise.resolve(oserpPilot(message.pilot, message.args || {})) : undefined))
}
