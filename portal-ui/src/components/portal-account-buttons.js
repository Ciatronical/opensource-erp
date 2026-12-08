import { html, css, nothing } from 'lit';
import { PortalElement } from '../core/base.js';
import { getContext, refreshContext, hasKnownContext, logout, ApiError } from '../core/api.js';
import { on, emit, PORTAL_AUTH_CHANGED, SHOP_CART_CHANGED } from '../core/bus.js';
import { t } from '../core/i18n.js';
import { shopPath } from '../core/paths.js';
import { hasFeature } from '../core/features.js';

/**
 * <portal-account-buttons login-url="/login/" …></portal-account-buttons>
 *
 * Die Schaltflaechen im Seitenkopf: anmelden/abmelden, registrieren/Konto und
 * der Warenkorb mit Zaehler. Ersetzt partials/header/account-buttons.html
 * sowie getContext() und logout() aus js/shopwindow.js.
 *
 * DAMIT ENDET DIE DOPPELTE ANFRAGE
 * Bisher fragten zwei Stellen denselben Sitzungskontext ab: shopwindow.js im
 * window-load-Handler fuer die Knoepfe, und das Bundle fuer die Widgets.
 * Beide schrieben ausserdem in #cart-count — deshalb gab es
 * legacy/header-cart.js, das die Antwort des Themes hinterher korrigierte.
 * Jetzt liest dieses Element den gehaltenen Kontext aus core/api.js und
 * folgt danach nur noch den Ereignissen.
 *
 * BESCHRIFTUNGEN UND ZIELE kommen als Attribute aus Hugo (i18n des Themes,
 * z.B. "personal-data-link"), damit die Wortwahl des Shops erhalten bleibt.
 * Fehlt ein Attribut, greifen die Texte des Bundles.
 *
 * EIN EINSTIEG STATT ZWEI: register-url="" (leer) lässt „Registrieren“ weg.
 * Gedacht für Webseiten, deren Anmeldeseite ohnehin zur Freischaltung und
 * Registrierung führt — dann steht abgemeldet nur der Anmelde-Knopf da,
 * beschriftet über login-label (etwa „Kundenportal“).
 *
 * FEHLERFALL: Das alte getContext() blendete bei einer fehlgeschlagenen
 * Anfrage *alle* Knoepfe aus — nach einem Netzfehler stand der Kopf ohne
 * Anmeldung, ohne Registrierung und ohne Warenkorb da. Hier bleibt es beim
 * abgemeldeten Zustand, der fuer die meisten Besucher ohnehin gilt.
 */
export class PortalAccountButtons extends PortalElement {
  static properties = {
    loginUrl: { type: String, attribute: 'login-url' },
    logoutUrl: { type: String, attribute: 'logout-url' },
    registerUrl: { type: String, attribute: 'register-url' },
    accountUrl: { type: String, attribute: 'account-url' },
    cartUrl: { type: String, attribute: 'cart-url' },
    loginLabel: { type: String, attribute: 'login-label' },
    logoutLabel: { type: String, attribute: 'logout-label' },
    registerLabel: { type: String, attribute: 'register-label' },
    accountLabel: { type: String, attribute: 'account-label' },
    cartLabel: { type: String, attribute: 'cart-label' },
    /** Warenkorb-Knopf erzwingen; ohne Angabe nur, wenn die Webseite einen Shop hat (features.json) */
    showCart: { type: Boolean, attribute: 'show-cart' },
    /** Webseite in OpensourceERP abgeschaltet (WEBSITE_INACTIVE): dann gar keine Knöpfe */
    _inactive: { state: true },
    _account: { state: true },
    _count: { state: true },
    _busy: { state: true },
    _hint: { state: true },
  };

  static styles = [
    PortalElement.baseStyles,
    css`
      /* Mindesthöhe wie in placeholder.css des Pakets: das Element ist vor
         und nach dem Rendern gleich hoch (die Knöpfe sind je nach Theme
         37–39 px), nichts darunter springt. Beide Stellen gehören zusammen
         geändert. */
      ul {
        list-style: none;
        display: flex;
        flex-wrap: wrap;
        align-items: center;
        gap: 0.5rem;
        min-height: var(--portal-account-buttons-height, 2.5rem);
        margin: 0;
        padding: 0;
      }
      li {
        position: relative;
      }
      a,
      button {
        display: inline-flex;
        align-items: center;
        gap: 0.4rem;
        white-space: nowrap;
      }
      /* Symbolfarbe: Vorgabe wie die Beschriftung, ein Theme kann sie
         ueber --shop-icon-color hervorheben; die Groesse ueber
         --shop-icon-size (z.B. passend zu Textlinks daneben). */
      svg {
        flex: none;
        width: var(--shop-icon-size, 20px);
        height: var(--shop-icon-size, 20px);
        color: var(--shop-icon-color, currentColor);
      }
      /* Das hugoshop-Theme setzt die Beschriftung kursiv (fst-italic);
         ein Theme kann das ueber --shop-label-style abschalten. */
      .label {
        font-style: var(--shop-label-style, italic);
      }
      /* Ersetzt das Bootstrap-Popover des alten Knopfes — der brauchte
         bootstrap.bundle.js, das ein fremdes Theme nicht geladen haben muss. */
      .hint {
        position: absolute;
        top: calc(100% + 0.35rem);
        right: 0;
        z-index: 20;
        padding: 0.5rem 0.75rem;
        border-radius: var(--shop-radius, 0.375rem);
        border: 1px solid var(--shop-border-color, #dee2e6);
        background: var(--shop-surface, #fff);
        color: var(--shop-danger, #dc3545);
        font-weight: 600;
        white-space: nowrap;
      }
    `,
  ];

  #unsubscribe = [];
  #hintTimer = null;

  constructor() {
    super();
    this.loginUrl = shopPath('login');
    this.logoutUrl = shopPath('logout');
    this.registerUrl = shopPath('register');
    this.accountUrl = shopPath('account');
    this.cartUrl = shopPath('cart');
    this.loginLabel = '';
    this.logoutLabel = '';
    this.registerLabel = '';
    this.accountLabel = '';
    this.cartLabel = '';
    // Bis der Kontext da ist, gilt der abgemeldete Zustand — so stand es auch
    // im alten Markup (login-button sichtbar, logout-button display:none).
    this._account = false;
    this._count = 0;
    this._busy = false;
    this._hint = false;
    this._inactive = false;
  }

  connectedCallback() {
    super.connectedCallback();
    this.#unsubscribe.push(
      on(PORTAL_AUTH_CHANGED, (event) => {
        const detail = event.detail || {};
        if (typeof detail.account === 'boolean') this._account = detail.account;
        else this.#read(refreshContext());
      }),
      on(SHOP_CART_CHANGED, (event) => {
        const detail = event.detail || {};
        if (typeof detail.count === 'number') this._count = detail.count;
      }),
    );
    // Nur fragen, wenn es etwas zu erfahren gibt (siehe hasKnownContext in
    // core/api.js). Der anonyme Erstbesucher sieht sofort den abgemeldeten
    // Zustand, ohne dass eine Anfrage an /portal-api/ den Seitenaufbau
    // verlaengert. Loest ein Widget auf der Seite den Kontext selbst aus,
    // kommen Anmeldung und Zaehler ueber die Ereignisse oben trotzdem an.
    if (hasKnownContext()) this.#read(getContext());
  }

  disconnectedCallback() {
    super.disconnectedCallback();
    for (const off of this.#unsubscribe) off();
    this.#unsubscribe = [];
    clearTimeout(this.#hintTimer);
  }

  async #read(pending) {
    try {
      const context = await pending;
      if (!context) return;
      this._inactive = false;
      this._account = !!context.account;
      this._count = Number(context.cart_pos_count) || 0;
    } catch (error) {
      // Abgeschaltete Webseite: Anmelden und Konto führten nur zu einer
      // Fehlermeldung — die Knöpfe verschwinden, bis sie wieder eingeschaltet
      // ist. Jeder andere Fehler: es bleibt beim abgemeldeten Zustand.
      if (error instanceof ApiError && 'WEBSITE_INACTIVE' === error.code) {
        this._inactive = true;
      }
    }
  }

  async #logout() {
    if (this._busy) return;
    this._busy = true;
    try {
      await logout();
      emit(PORTAL_AUTH_CHANGED, { account: false });
      window.location.href = this.logoutUrl;
    } catch (error) {
      // Das alte logout() zeigte hier ein alert(). Der Knopf bleibt bedienbar,
      // die Meldung steht dort, wo geklickt wurde.
      this._busy = false;
      this.#showHint(t(error.code || 'PORTAL_API_ERROR'));
    }
  }

  #showHint(message) {
    clearTimeout(this.#hintTimer);
    this._hint = message;
    this.#hintTimer = setTimeout(() => {
      this._hint = false;
    }, 2500);
  }

  render() {
    if (this._inactive) return nothing;
    return html`
      <ul part="buttons">
        <li>${this._account ? this.#logoutButton() : this.#link(this.loginUrl, this.loginLabel || t('header.login'), this.#unlockIcon(), 'buttonSecondary')}</li>
        ${this._account
          ? html`<li>${this.#link(this.accountUrl, this.accountLabel || t('header.account'), this.#personIcon(), 'buttonSecondary')}</li>`
          : this.registerUrl
          ? html`<li>${this.#link(this.registerUrl, this.registerLabel || t('header.register'), this.#personIcon(), 'buttonSecondary')}</li>`
          : nothing}
        ${this.showCart || hasFeature('shop') ? html`<li>${this.#cartButton()}</li>` : nothing}
      </ul>
    `;
  }

  #link(href, label, icon, role) {
    return html`
      <a class=${this.cls(role)} part="button" href=${href}>
        ${icon}<span class="label">${label}</span>
      </a>
    `;
  }

  #logoutButton() {
    return html`
      <button
        type="button"
        class=${this.cls('buttonSecondary')}
        part="button"
        ?disabled=${this._busy}
        @click=${() => this.#logout()}
      >
        ${this.#lockIcon()}<span class="label">${this.logoutLabel || t('header.logout')}</span>
      </button>
      ${this._hint ? html`<span class="hint" role="alert">${this._hint}</span>` : nothing}
    `;
  }

  /**
   * Voll: ein Link zum Warenkorb mit Anzahl. Leer: ein Knopf, der genau das
   * sagt. Dieselben zwei Zustaende wie bisher (#cart-button /
   * #empty-cart-button), nur nicht mehr ueber style.display geschaltet.
   */
  #cartButton() {
    const label = this.cartLabel || t('header.cart');
    if (this._count > 0) {
      return html`
        <a class=${this.cls('buttonPrimary')} part="button cart-filled" href=${this.cartUrl}>
          ${this.#cartCheckIcon()}<span class="label">${label} (${this._count})</span>
        </a>
      `;
    }
    return html`
      <button
        type="button"
        class=${this.cls('buttonSecondary')}
        part="button"
        @click=${() => this.#showHint(t('header.cartEmpty'))}
      >
        ${this.#cartIcon()}<span class="label">${label} (0)</span>
      </button>
      ${this._hint ? html`<span class="hint" role="alert">${this._hint}</span>` : nothing}
    `;
  }

  // ---- Symbole, unveraendert aus account-buttons.html uebernommen ----
  //
  // Jedes Symbol ist EIN vollstaendiges Template. Vorher stand hier ein
  // gemeinsames #svg(paths) und die Pfade kamen als eigenes html`…` hinein —
  // Lit legt ein so eingesetztes Fragment aber als HTML an, nicht im
  // SVG-Namensraum. Die <path>-Elemente landeten damit als unbekannte
  // HTML-Knoten im <svg>: der Rahmen war da, zu sehen war nichts.
  // (Das Lupensymbol in <shop-search> steht aus demselben Grund am Stueck.)

  #unlockIcon() {
    return html`
      <svg xmlns="http://www.w3.org/2000/svg" width="20" height="20" fill="currentColor" viewBox="0 0 16 16" aria-hidden="true">
        <path d="M11 1a2 2 0 0 0-2 2v4a2 2 0 0 1 2 2v5a2 2 0 0 1-2 2H3a2 2 0 0 1-2-2V9a2 2 0 0 1 2-2h5V3a3 3 0 0 1 6 0v4a.5.5 0 0 1-1 0V3a2 2 0 0 0-2-2M3 8a1 1 0 0 0-1 1v5a1 1 0 0 0 1 1h6a1 1 0 0 0 1-1V9a1 1 0 0 0-1-1z"/>
      </svg>
    `;
  }

  #lockIcon() {
    return html`
      <svg xmlns="http://www.w3.org/2000/svg" width="20" height="20" fill="currentColor" viewBox="0 0 16 16" aria-hidden="true">
        <path d="M8 1a2 2 0 0 1 2 2v4H6V3a2 2 0 0 1 2-2m3 6V3a3 3 0 0 0-6 0v4a2 2 0 0 0-2 2v5a2 2 0 0 0 2 2h6a2 2 0 0 0 2-2V9a2 2 0 0 0-2-2M5 8h6a1 1 0 0 1 1 1v5a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V9a1 1 0 0 1 1-1"/>
      </svg>
    `;
  }

  #personIcon() {
    return html`
      <svg xmlns="http://www.w3.org/2000/svg" width="20" height="20" fill="currentColor" viewBox="0 0 16 16" aria-hidden="true">
        <path d="M8 8a3 3 0 1 0 0-6 3 3 0 0 0 0 6m2-3a2 2 0 1 1-4 0 2 2 0 0 1 4 0m4 8c0 1-1 1-1 1H3s-1 0-1-1 1-4 6-4 6 3 6 4m-1-.004c-.001-.246-.154-.986-.832-1.664C11.516 10.68 10.289 10 8 10s-3.516.68-4.168 1.332c-.678.678-.83 1.418-.832 1.664z"/>
      </svg>
    `;
  }

  #cartCheckIcon() {
    return html`
      <svg xmlns="http://www.w3.org/2000/svg" width="20" height="20" fill="currentColor" viewBox="0 0 16 16" aria-hidden="true">
        <path d="M11.354 6.354a.5.5 0 0 0-.708-.708L8 8.293 6.854 7.146a.5.5 0 1 0-.708.708l1.5 1.5a.5.5 0 0 0 .708 0z"/>
        <path d="M.5 1a.5.5 0 0 0 0 1h1.11l.401 1.607 1.498 7.985A.5.5 0 0 0 4 12h1a2 2 0 1 0 0 4 2 2 0 0 0 0-4h7a2 2 0 1 0 0 4 2 2 0 0 0 0-4h1a.5.5 0 0 0 .491-.408l1.5-8A.5.5 0 0 0 14.5 3H2.89l-.405-1.621A.5.5 0 0 0 2 1zm3.915 10L3.102 4h10.796l-1.313 7zM6 14a1 1 0 1 1-2 0 1 1 0 0 1 2 0m7 0a1 1 0 1 1-2 0 1 1 0 0 1 2 0"/>
      </svg>
    `;
  }

  #cartIcon() {
    return html`
      <svg xmlns="http://www.w3.org/2000/svg" width="20" height="20" fill="currentColor" viewBox="0 0 16 16" aria-hidden="true">
        <path d="M0 1.5A.5.5 0 0 1 .5 1H2a.5.5 0 0 1 .485.379L2.89 3H14.5a.5.5 0 0 1 .491.592l-1.5 8A.5.5 0 0 1 13 12H4a.5.5 0 0 1-.491-.408L2.01 3.607 1.61 2H.5a.5.5 0 0 1-.5-.5M3.102 4l1.313 7h8.17l1.313-7zM5 12a2 2 0 1 0 0 4 2 2 0 0 0 0-4m7 0a2 2 0 1 0 0 4 2 2 0 0 0 0-4m-7 1a1 1 0 1 1 0 2 1 1 0 0 1 0-2m7 0a1 1 0 1 1 0 2 1 1 0 0 1 0-2"/>
      </svg>
    `;
  }
}

customElements.define('portal-account-buttons', PortalAccountButtons);
