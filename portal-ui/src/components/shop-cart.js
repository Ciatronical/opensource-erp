import { html, css, nothing } from 'lit';
import { repeat } from 'lit/directives/repeat.js';
import { PortalElement } from '../core/base.js';
import { apiRequest } from '../core/api.js';
import { emit, SHOP_CART_CHANGED } from '../core/bus.js';
import { toNumber, formatPrice } from '../core/money.js';
import { normalizeCart, cartTotals } from '../core/cart-data.js';
import { t } from '../core/i18n.js';
import { sameOriginHref } from '../core/links.js';
import { shopPath, apiUrl, sitePath } from '../core/paths.js';
import { renderShippingOptions, renderShippingCountry, shippingOptionStyles, countryName } from '../core/shipping-options.js';

/**
 * <shop-cart billing-page="/rechnung/" canceled-page="/bezahlung-abgebrochen/"></shop-cart>
 * <shop-cart ... invoicing-canceled="true"></shop-cart>
 *
 * Ersetzt shortcodes/cart.html + viewCart()/renderCart()/changeQuantity()/
 * deleteCartPos()/viewProduct() aus cart.js.
 *
 * mode="checkout" ist die Warenkorbspalte der Kassenseite: dieselbe Liste,
 * dieselben Mengenknoepfe, aber ohne den Fuss mit "Zur Kasse" und PayPal —
 * dort steht der Kaufen-Knopf von <shop-checkout>. Der "Jetzt kaufen"-Zweig
 * von renderCart() und der invoicing()-Aufruf sind bewusst NICHT hier
 * gelandet: das alte cart.js fuehrte Warenkorb und Kasse in einer Funktion
 * und importierte dafuer account.js.
 *
 * Der Positionszaehler im Header wird nicht mehr direkt beschrieben
 * (frueher document.getElementById('cart-count')), sondern ueber
 * shop:cart-changed gemeldet.
 */
export class ShopCart extends PortalElement {
  static properties = {
    billingPage: { type: String, attribute: 'billing-page' },
    canceledPage: { type: String, attribute: 'canceled-page' },
    // Bewusst String und nicht Boolean: der Shortcode uebergibt "true"/"false"
    // als Text. Mit type Boolean waere invoicing-canceled="false" wahr, weil
    // Lit dabei nur auf das Vorhandensein des Attributs sieht.
    invoicingCanceled: { type: String, attribute: 'invoicing-canceled' },
    // "cart" (Default) oder "checkout" — siehe Klassenkommentar.
    mode: { type: String },
    checkoutUrl: { type: String, attribute: 'checkout-url' },
    continueUrl: { type: String, attribute: 'continue-url' },
    paypalImage: { type: String, attribute: 'paypal-image' },
    heading: { type: String },
    // Lieferadresse der Kasse ({shipping: …} wie bei invoicing) — der Versand
    // haengt am Lieferland. Nur im Modus checkout; <shop-checkout> setzt sie.
    addresses: { attribute: false },
    _cart: { state: true },
    _loading: { state: true },
    _error: { state: true },
    _message: { state: true },
    _busy: { state: true },
    // Versandwahl laeuft gerade (chooseShipping)
    _shippingBusy: { state: true },
  };

  static styles = [
    PortalElement.baseStyles,
    shippingOptionStyles,
    css`
      .count {
        font-size: 1.25rem;
        margin: 0 0 1.5rem;
      }
      ul.positions {
        list-style: none;
        margin: 0;
        padding: 0;
      }
      .position {
        display: grid;
        grid-template-columns: minmax(0, 12rem) minmax(0, 1fr);
        gap: 1.5rem;
        align-items: start;
        padding: 1.25rem;
        margin-bottom: 0.75rem;
        border: 1px solid var(--shop-border-color, #dee2e6);
        border-radius: var(--shop-radius, 0.375rem);
        cursor: pointer;
      }
      /* Einspaltig, sobald zwei Spalten nicht mehr sinnvoll sind. Container
         Queries waeren richtiger, sind aber an ein contain-Setup gebunden,
         das der Host von aussen kaputtmachen kann. */
      @media (max-width: 40rem) {
        .position {
          grid-template-columns: minmax(0, 1fr);
        }
      }
      /* Nicht mehr angeboten (V23): Kauf erst nach dem Entfernen */
      .not-offered {
        display: inline-block;
        margin: 0.25rem 0;
        font-size: 0.85em;
      }
      .thumb {
        display: block;
        width: 100%;
        height: auto;
      }
      .thumb-empty {
        aspect-ratio: 4 / 3;
        background: var(--shop-input-bg, #f8f9fa);
        border-radius: var(--shop-radius, 0.375rem);
      }
      .title {
        font-size: 1.1rem;
        font-weight: 600;
        margin: 0 0 1rem;
      }
      /* Die Adresse der Produktseite kommt fertig aus getCart (products_link
         des HugoShops) — ein echter Link. */
      .title a {
        color: inherit;
        text-decoration: underline;
        text-underline-offset: 0.2em;
      }
      .line {
        display: flex;
        flex-wrap: wrap;
        gap: 0.5rem 1rem;
        align-items: center;
        margin-bottom: 0.75rem;
      }
      .line:last-child {
        margin-bottom: 0;
      }
      .line-label {
        font-weight: 600;
      }
      .stepper {
        display: flex;
        align-items: stretch;
      }
      .stepper input {
        width: 5rem;
        text-align: center;
      }
      .stepper button {
        width: 2.5rem;
        cursor: pointer;
      }
      .unit-price {
        font-weight: 300;
      }
      .totals {
        margin-top: 2rem;
        padding-top: 1.5rem;
        border-top: 1px solid var(--shop-border-color, #dee2e6);
      }
      .totals p {
        margin: 0 0 0.5rem;
      }
      .grand {
        font-size: 1.25rem;
        font-weight: 600;
      }
      .suffix {
        font-size: 0.875rem;
        font-weight: 400;
        margin-left: 0.5rem;
      }
      .shipping-choice {
        margin: 0.75rem 0;
      }
      .note {
        font-weight: 300;
        margin: 1rem 0;
      }
      .free-shipping-hint {
        font-weight: 600;
      }
      .paypal img {
        display: block;
        height: 2.5rem;
        width: auto;
      }
      .position[aria-busy='true'] {
        opacity: 0.6;
      }
    `,
  ];

  #timers = new Map();

  constructor() {
    super();
    this.billingPage = shopPath('invoice');
    this.canceledPage = shopPath('paymentcanceled');
    this.invoicingCanceled = 'false';
    this.mode = 'cart';
    this.checkoutUrl = shopPath('checkout', '#focus');
    this.continueUrl = shopPath('categories');
    this.paypalImage = sitePath('images/paypal-de.png');
    this.heading = '';
    this._cart = null;
    this._loading = true;
    this._error = '';
    this._message = '';
    this._busy = new Set();
    this.addresses = null;
  }

  connectedCallback() {
    super.connectedCallback();
    this.#load();
  }

  /** Neue Lieferadresse in der Kasse: Versand neu rechnen (verzoegert, beim Tippen) */
  updated(changed) {
    if (changed.has('addresses') && changed.get('addresses') !== undefined && this.#isCheckout) {
      clearTimeout(this.#timers.get('adresse'));
      this.#timers.set('adresse', setTimeout(() => this.#load(), 400));
    }
  }

  disconnectedCallback() {
    super.disconnectedCallback();
    for (const timer of this.#timers.values()) clearTimeout(timer);
    this.#timers.clear();
  }

  // ---------------------------------------------------------------- Daten

  async #load() {
    this._loading = true;
    this._error = '';
    try {
      // `lang` wird nicht mehr mitgeschickt: getCart() in shop.cart.php liest
      // ausschliesslich invoicingCanceled. Die Aktion `checkout` ist
      // getCart(true) ohne Parameter (shop.payment.php:4).
      const data = this.#isCheckout
        ? await apiRequest('checkout', this.addresses ? { adresses: this.addresses } : {})
        : await apiRequest('getCart', { invoicingCanceled: this.invoicingCanceled === 'true' });
      this._cart = normalizeCart(data);
      this.#announce();
    } catch (error) {
      this._error = t(error.code || 'PORTAL_API_ERROR');
    } finally {
      this._loading = false;
    }
  }

  get #isCheckout() {
    return this.mode === 'checkout';
  }

  /**
   * Antwort einer Warenkorb-Aktion uebernehmen, die ein anderes Element
   * ausgeloest hat — <shop-checkout> nach chooseShipping. Erspart die zweite
   * Abfrage; der Warenkorb bleibt der eine Ort, der den Stand haelt und
   * meldet.
   */
  apply(data) {
    this._cart = normalizeCart(data);
    this._error = '';
    this.#announce();
  }

  /**
   * Lieferland im Warenkorb waehlen (dev/shop-versand.md, „Lieferland vor der
   * Versandart“): die Wahl bleibt am Warenkorb, der Versand rechnet damit,
   * und die Liste zeigt nur noch die Versandarten in dieses Land.
   */
  async #chooseCountry(code) {
    if (this._shippingBusy || !code) return;
    this._shippingBusy = true;
    try {
      this.apply(await apiRequest('chooseShippingCountry', { country: code }));
    } catch (error) {
      this._error = t(error.code || 'PORTAL_API_ERROR');
    } finally {
      this._shippingBusy = false;
    }
  }

  /**
   * Postleitzahl des Lieferorts nennen (dev/shop-versand.md,
   * „Postleitzahlgebiete“): sie bleibt mit dem Lieferland am Warenkorb, und
   * Versandarten, die nur in bestimmte Gebiete liefern, rechnen damit.
   */
  async #chooseZipcode(zipcode) {
    const country = this._cart.totals.shippingCountry;
    if (this._shippingBusy || !country) return;
    this._shippingBusy = true;
    try {
      this.apply(await apiRequest('chooseShippingCountry', { country, zipcode }));
    } catch (error) {
      this._error = t(error.code || 'PORTAL_API_ERROR');
    } finally {
      this._shippingBusy = false;
    }
  }

  /**
   * Versandart im Warenkorb waehlen (dev/shop-versand.md, „Versandwahl in
   * der Kasse“): dieselbe Liste wie in der Kasse, die Wahl bleibt am
   * Warenkorb und gilt dort weiter. Gerechnet wird mit dem oben gewaehlten
   * Lieferland, sonst mit der Standard-Lieferadresse des Kontos bzw. dem Land
   * der Firmenadresse.
   */
  async #chooseShipping(id) {
    if (this._shippingBusy) return;
    this._shippingBusy = true;
    try {
      this.apply(await apiRequest('chooseShipping', { shipping_method: id }));
    } catch (error) {
      this._error = t(error.code || 'PORTAL_API_ERROR');
    } finally {
      this._shippingBusy = false;
    }
  }

  /**
   * `cart` liegt dem Ereignis bei, damit <shop-checkout> den Kaufen-Knopf
   * schalten und begin_checkout melden kann, ohne den Warenkorb ein zweites
   * Mal abzufragen. Der Zaehler im Seitenkopf liest weiterhin nur `count`.
   */
  #announce() {
    const count = this._cart ? this._cart.positions.length : 0;
    emit(SHOP_CART_CHANGED, { count, cart: this._cart });
  }

  #setBusy(id, busy) {
    const next = new Set(this._busy);
    if (busy) next.add(id);
    else next.delete(id);
    this._busy = next;
  }

  // ------------------------------------------------------------ Aktionen

  /**
   * Menge lokal setzen (sofortige Rueckmeldung), Server verzoegert.
   * Gibt den tatsaechlich uebernommenen Wert zurueck — der Aufrufer schreibt
   * ihn ins Eingabefeld zurueck. Ohne das bliebe eine abgelehnte Eingabe
   * sichtbar stehen: bei Menge 100 und getippter 200 aendert sich der Zustand
   * nicht, Lit rendert also nicht neu, und im Feld staende weiter 200.
   */
  #setQuantity(pos, quantity) {
    // Nicht unter die Mindestabnahme — das Backend hebt sonst selbst an
    const minimum = Math.max(1, Math.ceil(pos.minQuantity || 1));
    const value = Math.max(minimum, Math.min(100, Math.round(Number(quantity) || minimum)));
    if (value === pos.quantity) return value;
    this._cart = {
      ...this._cart,
      positions: this._cart.positions.map((p) =>
        p.id === pos.id ? { ...p, quantity: value } : p,
      ),
    };
    this.#commitQuantity(pos.id, value);
    return value;
  }

  /** Schnelles Klicken auf +/- soll nicht jeden Zwischenschritt senden. */
  #commitQuantity(id, quantity) {
    clearTimeout(this.#timers.get(id));
    this.#timers.set(
      id,
      setTimeout(() => {
        this.#timers.delete(id);
        this.#sendQuantity(id, quantity);
      }, 350),
    );
  }

  async #sendQuantity(id, quantity) {
    this.#setBusy(id, true);
    try {
      const data = await apiRequest('changeQuantity', { pos: id, quantity });
      this._cart = {
        ...this._cart,
        positions: this._cart.positions.map((p) =>
          p.id === id
            ? { ...p, unitPrice: toNumber(data.unitPrice), totalPrice: toNumber(data.totalPrice) }
            : p,
        ),
        totals: cartTotals(data),
      };
      this._message = '';
    } catch (error) {
      // Der lokale Wert stimmt jetzt womoeglich nicht mehr mit dem Server
      // ueberein — neu laden statt eine Luege stehen zu lassen.
      this._message = t(error.code || 'PORTAL_API_ERROR');
      await this.#load();
    } finally {
      this.#setBusy(id, false);
    }
  }

  async #remove(pos) {
    clearTimeout(this.#timers.get(pos.id));
    this.#timers.delete(pos.id);
    this.#setBusy(pos.id, true);
    try {
      const data = await apiRequest('deleteCartPos', { pos: pos.id });
      this._cart = {
        ...this._cart,
        positions: this._cart.positions.filter((p) => p.id !== pos.id),
        totals: cartTotals(data),
      };
      this._message = '';
      this.#announce();
    } catch (error) {
      this._message = t(error.code || 'PORTAL_API_ERROR');
    } finally {
      this.#setBusy(pos.id, false);
    }
  }

  #openProduct(pos) {
    // Ohne Muster im HugoShop gibt es keine Adresse — dann bleibt die Seite stehen
    if (pos.productUrl) window.location.href = sameOriginHref(pos.productUrl);
  }

  #cardClick(pos, event) {
    // Klick auf die ganze Karte oeffnet das Produkt — ausser er galt einem
    // Bedienelement. Das alte cart.js hing dafuer an jedem Control ein
    // eigenes stopPropagation().
    const interactive = event
      .composedPath()
      .some((node) => node.tagName && /^(INPUT|BUTTON|A|SELECT|LABEL)$/.test(node.tagName));
    if (interactive) return;
    this.#openProduct(pos);
  }

  // ------------------------------------------------------------- Ausgabe

  render() {
    if (this._loading) {
      return html`<p class=${this.cls('muted')} role="status">${t('cart.loading')}</p>`;
    }
    if (this._error) {
      return html`<div class=${this.cls('alertError')} role="alert">${this._error}</div>`;
    }
    const positions = this._cart ? this._cart.positions : [];
    if (!positions.length) return this.#renderEmpty();

    return html`
      ${this.heading ? html`<h2 class=${this.cls('heading')}>${this.heading}</h2>` : nothing}
      ${this._message
        ? html`<div class=${this.cls('alertError')} role="alert">${this._message}</div>`
        : nothing}
      <p class="count ${this.cls('muted')}">${t('cart.positions')}: ${positions.length}</p>
      <ul class="positions">
        ${repeat(
          positions,
          (pos) => pos.id,
          (pos) => this.#renderPosition(pos),
        )}
      </ul>
      ${this.#renderTotals()} ${this.#renderActions()}
    `;
  }

  /**
   * Leerer Warenkorb. Das alte renderCart() sprang hier per
   * window.location.href = '/' auf die Startseite — auch dann, wenn man
   * gerade die letzte Position geloescht hatte.
   */
  #renderEmpty() {
    return html`
      <p>${t('cart.empty')}</p>
      <p><a class=${this.cls('link')} href=${this.continueUrl}>${t('cart.continue')}</a></p>
    `;
  }

  #renderPosition(pos) {
    const busy = this._busy.has(pos.id);
    const currency = this._cart.currency;
    return html`
      <li
        class="position"
        aria-busy=${busy ? 'true' : 'false'}
        @click=${(event) => this.#cardClick(pos, event)}
      >
        <div>
          ${pos.thumbnailUrl
            ? html`<img class="thumb" src=${sameOriginHref(pos.thumbnailUrl)} alt="" loading="lazy">`
            : html`<div class="thumb thumb-empty"></div>`}
        </div>
        <div>
          <h3 class="title">
            ${pos.productUrl ? html`<a href=${sameOriginHref(pos.productUrl)}>${pos.label}</a>` : pos.label}
          </h3>
          ${pos.offered === false
            ? html`<div class="not-offered ${this.cls('alertError')}" role="status">${t('cart.notOffered')}</div>`
            : ''}
          ${pos.deliveryTerm
            ? html`<div class="line ${this.cls('muted')}">${pos.deliveryTerm}</div>`
            : ''}
          ${pos.minQuantity
            ? html`<div class="line ${this.cls('muted')}">${t('cart.minQuantity')} ${pos.minQuantity}</div>`
            : ''}

          <div class="line">
            <span class="line-label">${t('cart.quantity')}:</span>
            <span class="stepper">
              <button
                type="button"
                class=${this.cls('button')}
                aria-label=${t('cart.decrease')}
                ?disabled=${busy}
                @click=${() => this.#step(pos, -1)}
              >−</button>
              <input
                type="number"
                min=${String(Math.max(1, Math.ceil(pos.minQuantity || 1)))}
                max="100"
                step="1"
                class=${this.cls('input')}
                aria-label=${t('cart.quantity')}
                .value=${String(pos.quantity)}
                ?disabled=${busy}
                @change=${(event) => {
                  event.target.value = String(this.#setQuantity(pos, event.target.value));
                }}
              >
              <button
                type="button"
                class=${this.cls('button')}
                aria-label=${t('cart.increase')}
                ?disabled=${busy}
                @click=${() => this.#step(pos, 1)}
              >+</button>
            </span>
            <button
              type="button"
              class=${this.cls('buttonSecondary')}
              ?disabled=${busy}
              @click=${() => this.#remove(pos)}
            >${t('cart.delete')}</button>
          </div>

          <div class="line">
            <span class="line-label">${t('cart.price')}:</span>
            <span>${formatPrice(pos.totalPrice)} ${currency}*</span>
            <span class="unit-price ${this.cls('muted')}"
              >(${formatPrice(pos.unitPrice)} ${currency}* / ${t('cart.perUnit')})</span
            >
          </div>
        </div>
      </li>
    `;
  }

  /**
   * "-" bei Menge 1 loescht die Position. Das alte cart.js loeschte und rief
   * danach zusaetzlich changeQuantity() auf derselben, bereits geloeschten
   * Position auf (cart.js:170).
   */
  #step(pos, delta) {
    // An der Mindestabnahme (sonst bei 1) loescht "-" die Position
    if (delta < 0 && pos.quantity <= Math.max(1, Math.ceil(pos.minQuantity || 1))) {
      this.#remove(pos);
      return;
    }
    this.#setQuantity(pos, pos.quantity + delta);
  }

  #renderTotals() {
    const { shipping, netto, total, shippingStatus, shippingMethod, shippingFree, freeShippingMissing } = this._cart.totals;
    const currency = this._cart.currency;
    return html`
      <div class="totals">
        ${!this.#isCheckout && (this._cart.totals.shippingOptions.length || this._cart.totals.shippingCountries.length > 1)
          ? html`
              <div class="shipping-choice">
                ${renderShippingCountry({
                  countries: this._cart.totals.shippingCountries,
                  value: this._cart.totals.shippingCountry,
                  cls: (role) => this.cls(role),
                  busy: this._shippingBusy,
                  onChoose: (code) => this.#chooseCountry(code),
                  id: 'shipping-country-cart',
                  zipcodeAsked: this._cart.totals.shippingZipcodeAsked,
                  zipcode: this._cart.totals.shippingZipcode,
                  onZipcode: (zipcode) => this.#chooseZipcode(zipcode),
                })}
                ${this._cart.totals.shippingOptions.length ? html`<p class="line-label">${t('checkout.shipping')}</p>` : nothing}
                ${renderShippingOptions({
                  options: this._cart.totals.shippingOptions,
                  currency,
                  cls: (role) => this.cls(role),
                  busy: this._shippingBusy,
                  onChoose: (id) => this.#chooseShipping(id),
                  group: 'shipping-cart',
                })}
                ${this._cart.totals.shippingCountries.length
                  ? html`<p class="note ${this.cls('muted')}">${t('cart.shippingCountryNote')}</p>`
                  : this._cart.totals.shippingCountry
                    ? html`<p class="note ${this.cls('muted')}">
                        ${t('cart.shippingCountryHint').replace('{country}', countryName(this._cart.totals.shippingCountry))}
                      </p>`
                    : nothing}
        ${shippingStatus !== 'ok' && shippingStatus !== 'no_goods'
          ? html`<div class="shop-message ${this.cls('alertError')}" role="alert">
              ${t(`shipping.${shippingStatus}`)}
            </div>`
          : html`<p class="line-label">
              ${shippingMethod ? html`${t('cart.shippingMethod')} ${shippingMethod} — ` : nothing}${shippingFree
                ? t('cart.shippingFree')
                : html`${t('cart.shipping')}: ${formatPrice(shipping)} ${currency}*`}
            </p>`}
              </div>
            `
          : nothing}
        ${freeShippingMissing > 0
          ? html`<p class="free-shipping-hint">
              ${t('cart.freeShippingMissing').replace('{amount}', `${formatPrice(freeShippingMissing)} ${currency}`)}
            </p>`
          : nothing}
        <p class="note ${this.cls('muted')}">${t('cart.netNote')}</p>
        <p>
          ${t('cart.netTotal')}: ${formatPrice(netto)} ${currency}
          <span class="suffix">${t('cart.netSuffix')}</span>
        </p>
        <p class="grand">
          ${t('cart.total')}: ${formatPrice(total)} ${currency}
          <span class="suffix">${t('cart.totalSuffix')}</span>
        </p>
      </div>
    `;
  }

  #renderActions() {
    if (this.#isCheckout) return nothing;
    // Ohne passende Versandart kein PayPal von hier — in der Kasse laesst sich
    // die Lieferadresse noch aendern, deshalb bleibt der Weg dorthin offen.
    // Ein Kunde in der Sitzung ist nicht noetig (PayPal Express): Name und
    // Lieferadresse kommen von PayPal, ein Besucher ohne Konto wird auf dem
    // Rueckweg als Gast angelegt.
    const versandOk = this._cart.totals.shippingStatus === 'ok';
    return html`
      <div class="actions">
        <a class=${this.cls('buttonPrimary')} href=${this.checkoutUrl}>${t('cart.checkout')}</a>
        ${versandOk
          ? html`<a class="paypal" href=${this.#paypalUrl()} aria-label=${t('cart.paypal')}>
              <img src=${this.paypalImage} alt=${t('cart.paypal')}>
            </a>`
          : nothing}
      </div>
    `;
  }

  /**
   * GET-Einstieg des Backends; die Rueckkehr-Seiten kommen vom Shortcode.
   * checkout: wohin das Backend schickt, wenn die Zahlung scheitert oder der
   * Betrag nach der Wahl der Lieferadresse bei PayPal zu bestaetigen ist.
   */
  #paypalUrl() {
    const query = new URLSearchParams({
      action: 'beginPayment',
      bill: this.billingPage,
      canceled: this.canceledPage,
      checkout: this.checkoutUrl,
    });
    return `${apiUrl()}?${query}`;
  }
}

customElements.define('shop-cart', ShopCart);
