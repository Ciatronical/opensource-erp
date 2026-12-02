import { html, css, nothing } from 'lit';
import { repeat } from 'lit/directives/repeat.js';
import { PortalElement } from '../core/base.js';
import { apiRequest, login } from '../core/api.js';
import { on, emit, SHOP_CART_CHANGED, PORTAL_AUTH_CHANGED } from '../core/bus.js';
import { passwordInput, passwordFieldStyles } from '../core/password-field.js';
import { t } from '../core/i18n.js';
import { cityLine } from '../core/account-data.js';
import {
  checkoutAccount,
  shippingPayload,
  guestPayload,
  emptyShipping,
} from '../core/checkout-data.js';
import { gtmBeginCheckout } from '../core/gtm.js';
import { renderShippingOptions, renderShippingCountry, shippingOptionStyles, countryName } from '../core/shipping-options.js';
import './shop-cart.js';
import './portal-register.js';
import { shopPath, apiUrl, sitePath } from '../core/paths.js';
import { formatPrice } from '../core/money.js';

/**
 * <shop-checkout billing-page="/rechnung/" canceled-page="/bezahlung-abgebrochen/"></shop-checkout>
 *
 * Ersetzt shortcodes/checkout.html (359 Zeilen Markup) sowie
 * billingAndShipping() und invoicing() aus account.js.
 *
 * DIE ZWEI ZWEIGE
 *  - angemeldet: Rechnungsadresse nur zur Ansicht, dazu die Wahl der
 *    Lieferadresse (Standard, eine gespeicherte, oder eine neue).
 *  - Gast: <portal-register mode="guest"> uebernimmt das komplette Formular.
 *    Frueher stand dasselbe Markup ein zweites Mal in checkout.html, und
 *    invoicing() blendete darin die Passwortfelder per style.display aus.
 *
 * DAS KUNDENKONTO WAEHREND DER BESTELLUNG
 * Die alte Seite bot unter dem Gastformular zusaetzlich "Kundenkonto
 * anlegen": derselbe Datensatz, aber mit Passwort, danach Anmeldung und
 * Ruecksprung auf /kasse/. Das bleibt erhalten — der Schalter stellt
 * <portal-register> von "guest" auf "account" um, womit dessen eigener
 * Absende-Weg gilt (anlegen, anmelden, zurueck auf redirect-url). Solange er
 * an ist, verschwindet "Jetzt kaufen": erst das Konto, dann die Bestellung
 * als angemeldeter Kunde. Frueher standen beide Knoepfe gleichzeitig da.
 *
 * PAYPAL steht jetzt bei "Jetzt kaufen" und nicht mehr ueber der Seite
 * (checkout.html:5). Es ist die zweite Zahlungsart, also gehoert es dorthin,
 * wo ueber die Zahlung entschieden wird.
 *
 * PAYPAL EXPRESS (dev/shop-versand.md, 2026-11-19)
 * Der Knopf fuehrt ohne ausgefuelltes Gastformular direkt zu PayPal: Name und
 * Lieferadresse kommen von dort, das Backend legt den Gast auf dem Rueckweg
 * an. Hat der Kunde das Formular begonnen oder ist er angemeldet, geht seine
 * Adresse als Vorschlag mit; aendern kann er sie bei PayPal. Zwei Rueckwege
 * enden hier statt auf der Rechnungsseite:
 *   ?paypal=<Bestellung>  Zur E-Mail-Adresse des PayPal-Kontos gibt es ein
 *                         Kundenkonto und niemand ist angemeldet (2026-12-02):
 *                         die Kasse fragt nach dem Passwort ("Anmelden und
 *                         kaufen", die Rechnung steht dann im Konto) oder
 *                         laesst ohne Passwort als Gast kaufen. Oder:
 *   ?paypal=<Bestellung>  Die bei PayPal gewaehlte Adresse kostet anderen
 *                         Versand als freigegeben. Die Kasse zeigt Adresse und
 *                         neuen Betrag; "Jetzt kaufen" bestaetigt
 *                         (confirmPayment), erst dann wird eingezogen.
 *   ?payment=<Code>       Die Zahlung ist gescheitert; der Code steht als
 *                         Meldung ueber den Knoepfen.
 *
 * VERSANDWAHL (dev/shop-versand.md, 2026-10-30)
 * Unter der Lieferadresse stehen alle Versandarten des Shops mit Preis:
 * die guenstigste kostenpflichtige vorausgewaehlt (kostenlose wie Abholung
 * zuletzt, bei gleichem Preis die ranghoechste),
 * nicht passende ausgegraut mit Grund (zu schwer, zu gross, nicht fuer
 * dieses Land, ein Artikel laesst sie nicht zu). Nur freigeschaltete
 * Versandarten stehen zur Wahl; eine durch Artikel vorgegebene nennt die
 * Artikel. Die Wahl geht an chooseShipping und bleibt am Warenkorb; die
 * Antwort geht an <shop-cart>, der die Summen neu meldet. Gibt es nur eine
 * Versandart, steht sie als Text.
 *
 * WARUM DER WARENKORB EIN EIGENES ELEMENT BLEIBT
 * <shop-cart mode="checkout"> zeigt dieselbe Liste wie /warenkorb/, nur ohne
 * den Fuss. Es meldet den geladenen Warenkorb ueber shop:cart-changed —
 * daraus kommt hier der Zustand des Kaufen-Knopfes und begin_checkout.
 */
export class ShopCheckout extends PortalElement {
  static properties = {
    billingPage: { type: String, attribute: 'billing-page' },
    canceledPage: { type: String, attribute: 'canceled-page' },
    invoiceUrl: { type: String, attribute: 'invoice-url' },
    loginUrl: { type: String, attribute: 'login-url' },
    dataProtectionUrl: { type: String, attribute: 'data-protection-url' },
    paypalImage: { type: String, attribute: 'paypal-image' },
    heading: { type: String },
    _state: { state: true },
    _error: { state: true },
    _account: { state: true },
    _mode: { state: true },
    _selectedId: { state: true },
    // Versandstand aus dem Warenkorb ({status, method, methodId, options}); null = noch unbekannt
    _shipping: { state: true },
    // Versandwahl laeuft gerade (chooseShipping)
    _shippingBusy: { state: true },
    // Gast: Lieferadresse aus dem Formular, fuer den Versand je Land
    _guestShipping: { state: true },
    _form: { state: true },
    _createAccount: { state: true },
    _busy: { state: true },
    _count: { state: true },
    _accountExists: { state: true },
    // PayPal Express: freigegebene Bestellung, die der Kunde bestaetigen muss
    // ({order, address, adresses, account, amount, approved, currency, equal});
    // null = keine. account = zur E-Mail-Adresse des PayPal-Kontos gibt es ein
    // Kundenkonto: Passwort eingeben oder als Gast kaufen.
    _express: { state: true },
    _expressPasswordVisible: { state: true },
  };

  static styles = [
    PortalElement.baseStyles,
    shippingOptionStyles,
    passwordFieldStyles,
    css`
      .layout {
        display: grid;
        grid-template-columns: minmax(0, 1fr) minmax(0, 1fr);
        gap: 2rem;
        align-items: start;
      }
      @media (max-width: 62rem) {
        .layout {
          grid-template-columns: minmax(0, 1fr);
        }
      }
      .panel {
        border: 1px solid var(--shop-border-color, #dee2e6);
        border-radius: var(--shop-radius, 0.375rem);
        padding: 1.5rem;
      }
      .section-title {
        margin: 0 0 1rem;
        padding-bottom: 0.5rem;
        border-bottom: 1px solid var(--shop-border-color, #dee2e6);
      }
      .block {
        margin-top: 2rem;
        padding-top: 1.5rem;
        border-top: 1px solid var(--shop-border-color, #dee2e6);
      }
      .block:first-of-type {
        margin-top: 0;
        padding-top: 0;
        border-top: 0;
      }
      .block-title {
        font-weight: 600;
        margin-bottom: 0.5rem;
      }
      .address p {
        margin: 0.25rem 0;
      }
      .choose {
        margin-top: 1.5rem;
        max-width: var(--shop-form-width, 32rem);
      }
      .account-switch {
        display: flex;
        gap: 0.5rem;
        align-items: center;
        margin-bottom: 1.5rem;
      }
      .account-switch label {
        margin: 0;
      }
      .buy {
        margin-top: 2rem;
      }
      .note {
        margin-top: 1rem;
      }
      .paypal img {
        display: block;
        max-width: 100%;
        height: auto;
      }
      .shop-message {
        margin-top: 1.5rem;
      }
    `,
  ];

  #unsubscribe = [];
  #checkoutReported = false;
  // Waehrung des Warenkorbs, fuer die Preise der Versandarten
  #currency = '';
  // Zuletzt an <shop-cart> gegebene Lieferadresse — nur bei inhaltlicher
  // Aenderung ein neues Objekt, sonst laede der Warenkorb bei jedem Rendern neu
  #cartAddresses = null;
  #cartAddressesKey = '';
  // Gast: zuletzt aus der Laenderwahl ins Adressformular geschriebenes Land
  #prefilledCountry = '';
  // Rueckweg von PayPal: Bestellung (?paypal=) und Fehlercode (?payment=)
  #expressOrder = '';
  #expressLoggingIn = false;
  #paymentFailed = '';

  constructor() {
    super();
    this.billingPage = shopPath('invoice');
    this.canceledPage = shopPath('paymentcanceled');
    this.invoiceUrl = shopPath('invoice');
    this.loginUrl = shopPath('login');
    this.dataProtectionUrl = shopPath('privacy');
    this.paypalImage = sitePath('images/paypal-de.png');
    this.heading = '';
    this._state = 'loading';
    this._error = '';
    this._account = null;
    this._mode = 'saved';
    this._selectedId = '';
    this._form = emptyShipping();
    this._createAccount = false;
    this._busy = false;
    this._accountExists = false;
    // null heisst "noch nicht bekannt" — der Kaufen-Knopf bleibt so lange
    // gesperrt. 0 heisst nachweislich leer.
    this._count = null;
    this._shipping = null;
    this._shippingBusy = false;
    this._guestShipping = null;
    this._express = null;
    this._expressPasswordVisible = false;
  }

  connectedCallback() {
    super.connectedCallback();
    const query = new URLSearchParams(window.location.search);
    this.#expressOrder = query.get('paypal') || '';
    this.#paymentFailed = query.get('payment') || '';
    if (this.#paymentFailed) {
      // Die Meldung gilt einmal — nach einem Neuladen staende sie sonst wieder da
      query.delete('payment');
      const rest = query.toString();
      window.history.replaceState(null, '', `${window.location.pathname}${rest ? `?${rest}` : ''}${window.location.hash}`);
    }
    this.#unsubscribe.push(
      on(SHOP_CART_CHANGED, (event) => this.#cartChanged(event.detail)),
      // Nach dem Anlegen eines Kontos meldet <portal-register> die Anmeldung,
      // bevor es die Seite wechselt. Falls der Wechsel ausbleibt, steht hier
      // trotzdem der richtige Zweig.
      // Die Anmeldung der Express-Bestaetigung laedt selbst nach (#expressLogin)
      on(PORTAL_AUTH_CHANGED, () => {
        if (!this.#expressLoggingIn) this.#load();
      }),
    );
    this.#load();
  }

  disconnectedCallback() {
    super.disconnectedCallback();
    for (const off of this.#unsubscribe) off();
    this.#unsubscribe = [];
  }

  // ---------------------------------------------------------------- Daten

  #cartChanged(detail) {
    if (!detail || typeof detail.count !== 'number') return;
    this._count = detail.count;
    if (detail.cart) {
      this.#currency = detail.cart.currency;
      this._shipping = {
        status: detail.cart.totals.shippingStatus,
        method: detail.cart.totals.shippingMethod,
        methodId: detail.cart.totals.shippingMethodId,
        options: detail.cart.totals.shippingOptions,
        country: detail.cart.totals.shippingCountry,
        countries: detail.cart.totals.shippingCountries,
      };
      this.#prefillGuestCountry();
    }
    if (detail.cart && !this.#checkoutReported) {
      this.#checkoutReported = true;
      gtmBeginCheckout(detail.cart);
    }
  }

  async #load() {
    this._state = 'loading';
    this._error = '';
    try {
      // `lang` steuert die Anrede-Liste (shop.account.php:1201).
      const data = await apiRequest('billingAndShipping', {
        lang: document.documentElement.lang,
      });
      this._account = checkoutAccount(data);
      this._mode = 'saved';
      this._selectedId = this._account.defaultShipping ? this._account.defaultShipping.id : '';
      this._form = emptyShipping();
      this._state = 'ready';
    } catch (error) {
      this._error = t(error.code || 'PORTAL_API_ERROR');
      this._state = 'error';
      return;
    }
    if (this.#paymentFailed) {
      this.#showPaymentError(this.#paymentFailed);
      this.#paymentFailed = '';
    }
    await this.#loadExpress();
  }

  /**
   * Rueckweg von PayPal mit geaendertem Betrag (?paypal=<Bestellung>): Adresse
   * und Betraege holen. Scheitert das (Bestellung abgelaufen, fremde Sitzung),
   * bleibt die gewoehnliche Kasse mit der Meldung.
   */
  async #loadExpress() {
    if (!this.#expressOrder) return;
    try {
      const data = await apiRequest('expressPayment', { order: this.#expressOrder });
      this._express = { order: this.#expressOrder, ...data };
    } catch (error) {
      this.#expressOrder = '';
      this._express = null;
      this.#showPaymentError(error.code);
    }
  }

  /** Fehlercode einer Zahlung als Meldung; unbekannte PayPal-Codes allgemein. */
  #showPaymentError(code) {
    this._accountExists = code === 'ACCOUNT_EXISTS';
    if (this._accountExists) {
      this._error = t('checkout.expressAccountExists');
      return;
    }
    const text = t(code || 'PORTAL_API_ERROR');
    this._error = text === code ? t('checkout.paymentFailed') : text;
  }

  /**
   * Express: die Bestellung bestaetigen — Betrag anpassen, einziehen, Rechnung.
   * guest: der Kunde kauft als Gast, obwohl es zur E-Mail-Adresse seines
   * PayPal-Kontos ein Kundenkonto gibt.
   */
  async #confirmExpress(guest = false) {
    if (this._busy || !this._express) return;
    this._error = '';
    this._busy = true;
    try {
      await this.#sendConfirm(guest);
    } catch (error) {
      this._busy = false;
      this.#showPaymentError(error.code);
    }
  }

  async #sendConfirm(guest = false) {
    const payload = { order: this._express.order };
    if (guest) payload.guest = true;
    const data = await apiRequest('confirmPayment', payload);
    window.location.href = this.#invoiceHref(data);
  }

  /**
   * Express mit Kundenkonto zur E-Mail-Adresse des PayPal-Kontos: anmelden und
   * kaufen. Nach der Anmeldung rechnet das Backend fuer das Konto neu. Bleibt
   * der Betrag der eben gezeigte, wird sofort gekauft; sonst zeigt die Kasse
   * den neuen Betrag (#renderExpress), und der Kunde bestaetigt ihn eigens.
   */
  async #expressLogin(event) {
    if (event) event.preventDefault();
    if (this._busy || !this._express || !this._express.account) return;
    const field = this.$('express-password');
    const password = field ? field.value : '';
    if (!password) {
      this._error = t('checkout.expressPasswordMissing');
      if (field) field.focus();
      return;
    }
    this._error = '';
    this._busy = true;
    const shown = this._express.amount;
    try {
      await login(this._express.address.email, password);
    } catch (error) {
      this._busy = false;
      this._error = t(error.code || 'PORTAL_API_ERROR');
      if (field) {
        field.value = '';
        field.focus();
      }
      return;
    }
    try {
      // Kopfzeile und Warenkorb erfahren von der Anmeldung; die Kasse laedt
      // hier selbst nach, statt ueber das Ereignis von vorn zu beginnen
      this.#expressLoggingIn = true;
      emit(PORTAL_AUTH_CHANGED, { account: true });
      this.#expressLoggingIn = false;
      const account = await apiRequest('billingAndShipping', { lang: document.documentElement.lang });
      this._account = checkoutAccount(account);
      const data = await apiRequest('expressPayment', { order: this._express.order });
      this._express = { order: this._express.order, ...data };
      if (Number(data.amount) === Number(shown)) {
        await this.#sendConfirm();
        return;
      }
      this._busy = false;
    } catch (error) {
      this.#expressLoggingIn = false;
      this._busy = false;
      this.#showPaymentError(error.code);
    }
  }

  // ------------------------------------------------------------ Aktionen

  /** Die Adresse, die gerade gilt — null heisst "wie die Rechnungsadresse". */
  #currentShipping() {
    if (this._mode === 'new') return this._form;
    if (!this._selectedId) return null;
    return (
      this._account.addresses.find((address) => address.id === this._selectedId) ||
      this._account.defaultShipping
    );
  }

  #prefill(id) {
    const address = this._account.addresses.find((a) => a.id === id);
    this._form = address ? { ...address } : emptyShipping();
  }

  #set(field, value) {
    this._form = { ...this._form, [field]: value };
  }

  /**
   * Lieferadresse fuer den Versand im Warenkorb — dieselbe Form wie bei
   * invoicing (adresses.shipping). Der Versandpreis haengt am Lieferland
   * (dev/shop-versand.md, Schritt 6).
   */
  #addressesForCart() {
    let shipping = null;
    if (!this._account) {
      shipping = null;
    } else if (this._express) {
      // die bei PayPal gewaehlte Adresse — das Backend hat sie schon angelegt
      shipping = this._express.adresses.shipping;
    } else if (!this._account.registered) {
      shipping = this._guestShipping;
    } else if (this._mode === 'new') {
      shipping = shippingPayload({ mode: 'new', address: this._form });
    } else {
      shipping = shippingPayload({ mode: 'saved', addressId: this._selectedId });
    }
    const key = JSON.stringify(shipping);
    if (key !== this.#cartAddressesKey) {
      this.#cartAddressesKey = key;
      this.#cartAddresses = shipping ? { shipping } : null;
    }
    return this.#cartAddresses;
  }

  /** Gast: Lieferadresse aus dem Formular lesen (abweichend oder Rechnungsadresse) */
  #guestInput() {
    const register = this.$('guest');
    if (!register || typeof register.values !== 'function') return;
    const adressen = guestPayload(register.values());
    const quelle = adressen.shipping || adressen.billing || {};
    this._guestShipping = {
      default: false,
      id: null,
      name: quelle.name || '',
      street: quelle.street || '',
      country: quelle.country || '',
    };
  }

  /**
   * Gast: das im Warenkorb gewaehlte Lieferland in das Adressformular
   * uebernehmen, solange dort noch kein Land steht (oder noch das zuletzt
   * vorbelegte) — die Lieferadresse nennt dann dasselbe Land wie die
   * Versandwahl. Was der Kunde selbst eingetippt hat, bleibt.
   */
  #prefillGuestCountry() {
    if (!this._account || this._account.registered) return;
    const code = this._shipping && this._shipping.country;
    if (!code || !(this._shipping.countries || []).length) return;
    const register = this.$('guest');
    if (!register || typeof register.prefillCountry !== 'function') return;
    const name = countryName(code);
    if (register.prefillCountry(name, this.#prefilledCountry)) {
      this.#prefilledCountry = name;
      this.#guestInput();
    }
  }

  /**
   * Lieferland in der Kasse waehlen (Gast ohne Adresse): die Wahl bleibt am
   * Warenkorb (chooseShippingCountry) und steht danach im Adressformular.
   */
  async #chooseCountry(code) {
    if (this._shippingBusy || !code) return;
    this._shippingBusy = true;
    this._error = '';
    try {
      // Das Land im Formular folgt der Wahl: ein zuvor vorbelegtes wird ersetzt
      const register = this.$('guest');
      if (register && typeof register.prefillCountry === 'function') {
        const name = countryName(code);
        if (register.prefillCountry(name, this.#prefilledCountry, true)) {
          this.#prefilledCountry = name;
          this.#guestInput();
        }
      }
      const addresses = this.#addressesForCart();
      const data = await apiRequest('chooseShippingCountry', {
        country: code,
        ...(addresses ? { adresses: addresses } : {}),
      });
      const cart = this.$('cart');
      if (cart && typeof cart.apply === 'function') cart.apply(data);
    } catch (error) {
      this._error = t(error.code || 'PORTAL_API_ERROR');
    } finally {
      this._shippingBusy = false;
    }
  }

  /**
   * Versandart waehlen: die Wahl bleibt am Warenkorb (chooseShipping), die
   * Antwort ist der neu gerechnete Warenkorb und geht an <shop-cart>. Mit der
   * Lieferadresse der Kasse wie bei checkout — der Preis haengt am Land.
   */
  async #chooseShipping(id) {
    if (this._shippingBusy) return;
    this._shippingBusy = true;
    this._error = '';
    try {
      const addresses = this.#addressesForCart();
      const data = await apiRequest('chooseShipping', {
        shipping_method: id,
        ...(addresses ? { adresses: addresses } : {}),
      });
      const cart = this.$('cart');
      if (cart && typeof cart.apply === 'function') cart.apply(data);
    } catch (error) {
      this._error = t(error.code || 'PORTAL_API_ERROR');
    } finally {
      this._shippingBusy = false;
    }
  }

  /** Bestellen nur mit passender Versandart (Status ok) */
  get #shippingBlocked() {
    return !!this._shipping && this._shipping.status !== 'ok' && this._shipping.status !== 'no_goods';
  }

  /**
   * PayPal Express. Ein Gast, der noch nichts eingetragen hat, geht ohne
   * Umweg zu PayPal — Name und Lieferadresse kommen von dort. Sonst geht die
   * gewaehlte Lieferadresse als Vorschlag mit: der Gast wird dafuer angelegt
   * wie beim Kaufen, eine neue Adresse vorher gespeichert (newDeliveryAddress).
   */
  async #payWithPaypal(event) {
    event.preventDefault();
    if (this._busy || this.#shippingBlocked) return;
    this._error = '';
    let shipto = this._selectedId || '0';

    // Gast: erst den Kundendatensatz aus dem Gastformular anlegen, wie beim
    // Kaufen — ohne Kunden in der Sitzung kann das Backend keine Zahlung
    // beginnen (CUSTOMER_NOT_FOUND). Eine abweichende Lieferadresse legt
    // registerAccount gleich mit an und meldet ihre Id.
    if (this._account && !this._account.registered) {
      const register = this.$('guest');
      if (register && typeof register.isBlank === 'function' && register.isBlank()) {
        this._busy = true;
        window.location.href = this.#paypalUrl('0');
        return;
      }
      if (!register || !register.validate()) return;
      this._busy = true;
      try {
        const created = await register.register();
        shipto = String((created && created.shipto_id) || '0');
      } catch (error) {
        this._busy = false;
        this._error = t(error.code || 'PORTAL_API_ERROR');
        return;
      }
    } else if (this._account && this._account.registered && this._mode === 'new') {
      const missing = this.#missing();
      if (missing) {
        this._error = t('register.required') + missing;
        return;
      }
      this._busy = true;
      try {
        const angelegt = await apiRequest('newDeliveryAddress', { ...this._form });
        shipto = String((angelegt && angelegt.shipto_id) || '0');
      } catch (error) {
        this._busy = false;
        this._error = t(error.code || 'PORTAL_API_ERROR');
        return;
      }
    }
    window.location.href = this.#paypalUrl(shipto);
  }

  /** Erstes fehlendes Pflichtfeld der neuen Lieferadresse, sonst ''. */
  #missing() {
    const form = this._form;
    if (!form.name.trim()) return t('register.name');
    if (!form.street.trim()) return t('register.street');
    if (!form.city.trim()) return t('register.city');
    if (!form.zipcode.trim()) return t('register.postcode');
    if (!form.country.trim()) return t('register.country');
    return '';
  }

  async #buy() {
    if (this._busy || this._count === 0 || this.#shippingBlocked) return;
    this._error = '';
    this._accountExists = false;

    const guest = !this._account.registered;
    const register = guest ? this.$('guest') : null;
    let addresses;

    if (guest) {
      if (!register || !register.validate()) return;
      addresses = guestPayload(register.values());
    } else if (this._mode === 'new') {
      const missing = this.#missing();
      if (missing) {
        this._error = t('register.required') + missing;
        return;
      }
      addresses = shippingPayload({ mode: 'new', address: this._form });
    } else {
      addresses = shippingPayload({ mode: 'saved', addressId: this._selectedId });
    }

    this._busy = true;
    try {
      // Reihenfolge wie bisher: erst der Kundendatensatz, dann die Rechnung.
      // Ohne ihn haette die Rechnung keine customer_id.
      if (guest) {
        const created = await register.register();
        // registerAccount legt eine abweichende Lieferadresse bereits an und
        // meldet deren Id zurueck. Ohne sie ginge invoicing() von "neu
        // anlegen" aus und schriebe eine zweite, gleichlautende Zeile.
        if (created && created.shipto_id) {
          addresses.shipping = { default: false, id: String(created.shipto_id) };
        }
      }
      // `lang` wird nicht mitgeschickt: invoicing() in shop.account.php liest
      // nur guest und adresses — und `guest` selbst wertet es nie aus.
      const data = await apiRequest('invoicing', { guest, adresses: addresses });
      window.location.href = this.#invoiceHref(data);
    } catch (error) {
      this._busy = false;
      // Der haeufigste Fall: ein Stammkunde bestellt als Gast mit der
      // E-Mail, unter der er schon ein Konto hat. registerAccount lehnt das
      // ab (shop.account.php:572). Die alte Seite zeigte dazu nur
      // "Das Kundenkonto existiert bereits." ohne Weg nach vorn.
      if (error.code === 'ACCOUNT_EXISTS') {
        this._accountExists = true;
        this._error = t('register.accountExistsHint');
      } else {
        this._error = t(error.code || 'PORTAL_API_ERROR');
      }
    }
  }

  /**
   * Ziel nach der Bestellung.
   *
   * mail=error statt eines alert()-Fensters: invoicing() meldet, ob die
   * Rechnungsmail hinausging (email_status). Das alte account.js zeigte dafuer
   * einen Systemdialog, den man wegklickt und danach nicht mehr sieht — die
   * Rechnungsseite weist stattdessen auf den Download hin.
   */
  #invoiceHref(data) {
    const params = new URLSearchParams({ link: (data && data.ar_link) || '' });
    if (!data || data.email_status !== 'success') params.set('mail', 'error');
    return `${this.invoiceUrl}?${params}#focus`;
  }

  /** @param {string} shipto gespeicherte Lieferadresse, '0' = Rechnungsadresse */
  #paypalUrl(shipto = '0') {
    const query = new URLSearchParams({
      action: 'beginPayment',
      bill: this.billingPage,
      canceled: this.canceledPage,
      // hierher zurueck, wenn die Zahlung scheitert oder der Betrag nach der
      // Wahl der Lieferadresse bei PayPal zu bestaetigen ist
      checkout: shopPath('checkout', '#focus'),
      shipto,
    });
    return `${apiUrl()}?${query}`;
  }

  // ------------------------------------------------------------- Ausgabe

  render() {
    if (this._state === 'loading') {
      return html`<p class=${this.cls('muted')} role="status">${t('checkout.loading')}</p>`;
    }
    if (this._state === 'error') {
      return html`
        <div class=${this.cls('alertError')} role="alert">${this._error}</div>
        <p class="actions">
          <button type="button" class=${this.cls('button')} @click=${() => this.#load()}>
            ${t('account.retry')}
          </button>
        </p>
      `;
    }

    return html`
      ${this.heading ? html`<h2 class=${this.cls('heading')}>${this.heading}</h2>` : nothing}
      <div class="layout">
        <section class="panel" part="addresses">
          <h2 class="section-title ${this.cls('heading')}">${t('checkout.addresses')}</h2>
          ${this._express
            ? this.#renderExpress()
            : this._account.registered
              ? this.#renderRegistered()
              : this.#renderGuest()}
        </section>
        <section part="cart">
          <h2 class="section-title ${this.cls('heading')}">${t('checkout.cart')}</h2>
          <shop-cart id="cart" mode="checkout" continue-url="/" .addresses=${this.#addressesForCart()}></shop-cart>
          ${this.#renderBuy()}
        </section>
      </div>
    `;
  }

  // ---- PayPal Express: geaenderten Betrag bestaetigen ----

  #renderExpress() {
    const address = this._express.address;
    const price = (value) => `${formatPrice(value)} ${this._express.currency}`;
    return html`
      <div class="block">
        <p class="block-title">${t('checkout.expressDelivery')}</p>
        <div class="address">
          <p>${address.name}</p>
          <p>${address.street}</p>
          <p>${cityLine(address)}</p>
        </div>
      </div>
      ${this._express.equal
        ? nothing
        : html`<div class="block">
            <p>
              ${t(this._express.account ? 'checkout.expressChangedAccount' : 'checkout.expressChanged')
                .replace('{approved}', price(this._express.approved))
                .replace('{amount}', price(this._express.amount))}
            </p>
          </div>`}
      ${this._express.account ? this.#renderExpressAccount() : nothing}
    `;
  }

  /**
   * Zur E-Mail-Adresse des PayPal-Kontos gibt es ein Kundenkonto: Passwort
   * eingeben (Rechnung ins Konto) — oder ohne Passwort als Gast kaufen. Die
   * beiden Knoepfe stehen bei „Jetzt kaufen“ (#renderBuy).
   */
  #renderExpressAccount() {
    return html`
      <form class="block" @submit=${(event) => this.#expressLogin(event)}>
        <p class="block-title">${t('checkout.expressAccountTitle')}</p>
        <p>${t('checkout.expressAccountHint').replace('{email}', this._express.address.email)}</p>
        <div class="field" part="field">
          <label class=${this.cls('label')} part="label" for="express-password">
            ${t('login.password')}
          </label>
          ${passwordInput({
            cls: this.cls('input'),
            id: 'express-password',
            autocomplete: 'current-password',
            visible: this._expressPasswordVisible,
            onToggle: () => (this._expressPasswordVisible = !this._expressPasswordVisible),
          })}
        </div>
        <p class="note ${this.cls('muted')}">${t('checkout.expressGuestHint')}</p>
      </form>
    `;
  }

  // ---- angemeldet ----

  #renderRegistered() {
    const billing = this._account.billing;
    return html`
      <div class="block">
        <p class="block-title">${t('checkout.billing')}</p>
        <div class="address">
          <p>${billing.name}</p>
          <p>${billing.street}</p>
          <p>${cityLine(billing)}</p>
        </div>
      </div>

      <div class="block">
        <p class="block-title">${t('checkout.delivery')}</p>
        ${this._mode === 'new' ? this.#renderNewAddress() : this.#renderPickAddress()}
      </div>
      ${this.#renderShipping()}
    `;
  }

  #renderPickAddress() {
    const address = this.#currentShipping();
    const defaultId = this._account.defaultShipping ? this._account.defaultShipping.id : '';
    // Die Standardadresse ist selbst eine shipto-Zeile und steckt damit auch
    // in der Liste. Sie einmal auszulassen verhindert, dass sie zweimal zur
    // Auswahl steht — im alten Formular tat sie das.
    const others = this._account.addresses.filter((a) => a.id !== defaultId);

    return html`
      <div class="address">
        ${address
          ? html`
              <p>${address.name}</p>
              <p>${address.street}</p>
              <p>${cityLine(address)}</p>
            `
          : html`<p>${t('checkout.deliveryIsBilling')}</p>`}
      </div>

      ${others.length
        ? html`
            <div class="choose field">
              <label class=${this.cls('label')} for="saved">${t('checkout.saved')}</label>
              <select
                class=${this.cls('select')}
                id="saved"
                @change=${(event) => (this._selectedId = event.target.value)}
              >
                <option value=${defaultId} .selected=${this._selectedId === defaultId}>
                  ${defaultId ? t('checkout.default') : t('checkout.deliveryIsBilling')}
                </option>
                ${repeat(
                  others,
                  (a) => a.id,
                  (a) => html`
                    <option value=${a.id} .selected=${this._selectedId === a.id}>${a.name}</option>
                  `,
                )}
              </select>
            </div>
          `
        : nothing}

      <div class="actions">
        <button
          type="button"
          class=${this.cls('buttonSecondary')}
          @click=${() => {
            this._form = emptyShipping();
            this._mode = 'new';
          }}
        >
          ${t('checkout.newAddress')}
        </button>
      </div>
    `;
  }

  #renderNewAddress() {
    return html`
      <p class="block-title">${t('checkout.newAddressTitle')}</p>

      ${this._account.addresses.length
        ? html`
            <div class="choose field">
              <label class=${this.cls('label')} for="prefill">${t('checkout.prefill')}</label>
              <select
                class=${this.cls('select')}
                id="prefill"
                @change=${(event) => this.#prefill(event.target.value)}
              >
                <option value=""></option>
                ${repeat(
                  this._account.addresses,
                  (a) => a.id,
                  (a) => html`<option value=${a.id}>${a.name}</option>`,
                )}
              </select>
            </div>
          `
        : nothing}

      <div class="fields choose">
        ${this.#input('new-name', t('register.name'), 'name', { required: true, autocomplete: 'shipping name' })}
        ${this.#input('new-street', t('register.street'), 'street', { required: true, autocomplete: 'shipping street-address' })}
        ${this.#input('new-city', t('register.city'), 'city', { required: true, autocomplete: 'shipping address-level2' })}
        ${this.#input('new-postcode', t('register.postcode'), 'zipcode', { required: true, autocomplete: 'shipping postal-code' })}
        ${this.#input('new-country', t('register.country'), 'country', { required: true, autocomplete: 'shipping country-name' })}
        ${this.#input('new-email', t('register.email'), 'email', { type: 'email', autocomplete: 'shipping email' })}
        ${this.#input('new-phone', t('register.phone'), 'phone', { type: 'tel', autocomplete: 'shipping tel' })}
      </div>

      <div class="actions">
        <button
          type="button"
          class=${this.cls('buttonSecondary')}
          @click=${() => {
            this._mode = 'saved';
            this._form = emptyShipping();
          }}
        >
          ${t('checkout.cancel')}
        </button>
      </div>
    `;
  }

  #input(id, label, field, options = {}) {
    return html`
      <div class="field" part="field">
        <label class=${this.cls('label')} part="label" for=${id}>
          ${label}${options.required ? '*' : ''}
        </label>
        <input
          class=${this.cls('input')}
          part="input"
          id=${id}
          name=${id}
          type=${options.type || 'text'}
          autocomplete=${options.autocomplete || 'off'}
          .value=${this._form[field]}
          @input=${(event) => this.#set(field, event.target.value)}
          ?required=${!!options.required}
        />
      </div>
    `;
  }

  // ---- Gast ----

  #renderGuest() {
    return html`
      <div class="account-switch">
        <input
          class=${this.cls('check')}
          type="checkbox"
          id="create-account"
          .checked=${this._createAccount}
          @change=${(event) => (this._createAccount = event.target.checked)}
        />
        <label class=${this.cls('label')} for="create-account">${t('checkout.createAccount')}</label>
      </div>

      <portal-register
        @input=${() => this.#guestInput()}
        @change=${() => this.#guestInput()}
        id="guest"
        mode=${this._createAccount ? 'account' : 'guest'}
        login-url=${this.loginUrl}
        data-protection-url=${this.dataProtectionUrl}
        redirect-url=${`${window.location.pathname}#focus`}
      ></portal-register>
      ${this.#renderShipping()}
    `;
  }

  // ---- Versandart ----

  #renderShipping() {
    const shipping = this._shipping;
    if (!shipping) return nothing;
    const options = shipping.options || [];
    // Lieferland waehlt hier nur der Gast: beim angemeldeten Kunden nennt es
    // die Lieferadresse darueber
    const countries = this._account && !this._account.registered ? shipping.countries || [] : [];
    if (!options.length && countries.length < 2) return nothing;
    const available = options.filter((o) => o.available).length;
    return html`
      <div class="block">
        ${renderShippingCountry({
          countries,
          value: shipping.country,
          cls: (role) => this.cls(role),
          busy: this._shippingBusy,
          onChoose: (code) => this.#chooseCountry(code),
          id: 'shipping-country-checkout',
        })}
        ${options.length ? html`<p class="block-title">${t('checkout.shipping')}</p>` : nothing}
        ${renderShippingOptions({
          options,
          currency: this.#currency,
          cls: (role) => this.cls(role),
          busy: this._shippingBusy,
          onChoose: (id) => this.#chooseShipping(id),
          group: 'shipping-checkout',
        })}
        ${options.length > 1 && available === 1
          ? html`<p class="note ${this.cls('muted')}">${t('checkout.shippingOnlyOne')}</p>`
          : nothing}
      </div>
    `;
  }

  // ---- Kaufen ----

  #renderBuy() {
    if (this._createAccount && !this._express) {
      return html`<p class="note ${this.cls('muted')}">${t('checkout.createAccountHint')}</p>`;
    }
    return html`
      <div class="buy">
        ${this._error
          ? html`
              <div class="shop-message ${this.cls('alertError')}" role="alert">
                ${this._error}
                ${this._accountExists
                  ? html`
                      <a class=${this.cls('link')} href=${this.loginUrl}>
                        ${t('register.loginLink')}
                      </a>
                    `
                  : nothing}
              </div>
            `
          : nothing}
        ${this._count === 0
          ? html`<p>${t('checkout.emptyCart')}</p>`
          : html`
              ${this.#shippingBlocked
                ? html`<div class="shop-message ${this.cls('alertError')}" role="alert">
                    ${t(`shipping.${this._shipping.status}`)}
                  </div>`
                : nothing}
              <div class="actions">
                ${this._express && this._express.account
                  ? html`
                      <button
                        type="button"
                        class=${this.cls('buttonPrimary')}
                        ?disabled=${this._busy || this._count === null || this.#shippingBlocked}
                        @click=${() => this.#expressLogin()}
                      >
                        ${this._busy ? t('checkout.buying') : t('checkout.expressLoginBuy')}
                      </button>
                      <button
                        type="button"
                        class=${this.cls('buttonSecondary')}
                        ?disabled=${this._busy || this._count === null || this.#shippingBlocked}
                        @click=${() => this.#confirmExpress(true)}
                      >
                        ${t('checkout.expressGuestBuy')}
                      </button>
                    `
                  : html`<button
                      type="button"
                      class=${this.cls('buttonPrimary')}
                      ?disabled=${this._busy || this._count === null || this.#shippingBlocked}
                      @click=${() => (this._express ? this.#confirmExpress() : this.#buy())}
                    >
                      ${this._busy ? t('checkout.buying') : t('checkout.buy')}
                    </button>`}
                ${this._express
                  ? html`<a class=${this.cls('buttonSecondary')} href=${shopPath('checkout', '#focus')}>
                      ${t('checkout.cancel')}
                    </a>`
                  : this.#shippingBlocked
                  ? nothing
                  : html`<a
                      class="paypal"
                      href=${this.#paypalUrl(this._selectedId || '0')}
                      aria-label=${t('cart.paypal')}
                      @click=${(event) => this.#payWithPaypal(event)}
                    >
                      <img src=${this.paypalImage} alt=${t('cart.paypal')} />
                    </a>`}
              </div>
              <p class="note ${this.cls('muted')}">
                ${t(this._express && this._express.account ? 'checkout.expressBuyNote' : 'checkout.buyNote')}
              </p>
            `}
      </div>
    `;
  }
}

customElements.define('shop-checkout', ShopCheckout);
