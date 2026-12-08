import { html, css, nothing } from 'lit';
import { PortalElement } from '../core/base.js';
import { t } from '../core/i18n.js';
import { shopPath } from '../core/paths.js';
import './portal-activate.js';
import './portal-register.js';

/**
 * <portal-join></portal-join>
 * <portal-join redirect-url="/konto/" login-url="/login/" contact-url="/kontakt/"></portal-join>
 *
 * Freischalten und Registrieren auf einer Seite. Die meisten Besucher sind
 * schon Kunden: ihr Weg (nur die Handynummer) steht links und zuerst, das
 * lange Formular für neue Kunden rechts daneben, auf schmalen Bildschirmen
 * darunter. Mit ?token=… aus dem WhatsApp- oder Mail-Link bleibt nur die
 * Einrichtung des Zugangs stehen. #register in der Adresse (Verweis
 * „Jetzt registrieren“ der Anmeldeseite) rollt zum Formular für neue Kunden.
 */
export class PortalJoin extends PortalElement {
  static properties = {
    redirectUrl: { type: String, attribute: 'redirect-url' },
    loginUrl: { type: String, attribute: 'login-url' },
    contactUrl: { type: String, attribute: 'contact-url' },
    dataProtectionUrl: { type: String, attribute: 'data-protection-url' },
    _token: { state: true },
  };

  static styles = [
    PortalElement.baseStyles,
    css`
      :host {
        container-type: inline-size;
      }
      .join {
        display: grid;
        gap: 2.5rem;
        align-items: start;
      }
      @container (min-width: 54rem) {
        .join.two {
          grid-template-columns: minmax(0, 24rem) minmax(0, 1fr);
          gap: 3rem;
        }
        .existing {
          position: sticky;
          top: 6rem;
        }
      }
      .existing {
        padding: 1.5rem;
        border: 1px solid var(--shop-border-color, #dee2e6);
        border-radius: var(--shop-radius, 0.375rem);
        background: var(--shop-input-bg, #f8f9fa);
      }
      .lead {
        margin: 0 0 0.25rem;
        font-size: 0.9rem;
        opacity: 0.8;
      }
      h2 {
        margin-top: 0;
      }
    `,
  ];

  constructor() {
    super();
    this.redirectUrl = shopPath('account', '#focus');
    this.loginUrl = shopPath('login');
    this.contactUrl = '';
    this.dataProtectionUrl = '';
    this._token = '';
  }

  connectedCallback() {
    super.connectedCallback();
    this._token = (new URLSearchParams(window.location.search).get('token') || '').trim();
  }

  firstUpdated() {
    if (this._token || window.location.hash !== '#register') return;
    // Das Formular lädt seine Auswahllisten nach und wächst dabei noch
    const neu = this.$('register');
    if (neu) setTimeout(() => neu.scrollIntoView({ block: 'start' }), 300);
  }

  render() {
    return html`
      <div class="join ${this._token ? '' : 'two'}">
        <section class="existing" part="existing" aria-labelledby="existing-heading">
          <p class="lead">${t('login.activateText')}</p>
          <h2 id="existing-heading" class=${this.cls('heading')} part="heading">${t('login.activateLink')}</h2>
          <portal-activate token=${this._token} redirect-url=${this.redirectUrl} login-url=${this.loginUrl}
            contact-url=${this.contactUrl} compact></portal-activate>
        </section>
        ${this._token
          ? nothing
          : html`<section id="register" part="new" aria-labelledby="new-heading">
              <p class="lead">${t('login.registerText')}</p>
              <h2 id="new-heading" class=${this.cls('heading')} part="heading">${t('register.heading')}</h2>
              ${this.dataProtectionUrl
                ? html`<portal-register redirect-url=${this.redirectUrl} login-url=${this.loginUrl}
                    data-protection-url=${this.dataProtectionUrl}></portal-register>`
                : html`<portal-register redirect-url=${this.redirectUrl} login-url=${this.loginUrl}></portal-register>`}
            </section>`}
      </div>
    `;
  }
}

customElements.define('portal-join', PortalJoin);
