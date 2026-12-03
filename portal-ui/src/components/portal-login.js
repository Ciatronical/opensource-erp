import { html, css, nothing } from 'lit';
import { PortalElement } from '../core/base.js';
import { apiRequest, login } from '../core/api.js';
import { emit, PORTAL_AUTH_CHANGED } from '../core/bus.js';
import { t } from '../core/i18n.js';
import { passwordInput, passwordFieldStyles } from '../core/password-field.js';
import { shopPath } from '../core/paths.js';

/**
 * <portal-login redirect-url="/" register-url="/registrieren/"></portal-login>
 *
 * Ersetzt shortcodes/login.html + static/js/shopwindow/login.js.
 *
 * Gegenueber dem Vorgaenger:
 *  - Markup und Verhalten liegen zusammen in der Komponente; kein
 *    document.getElementById() auf fremdes Markup mehr.
 *  - echtes <form> mit autocomplete-Tokens (vorher gab es weder das eine
 *    noch das andere) — Voraussetzung dafuer, dass Browser-Autofill und
 *    Passwortmanager die Felder ueberhaupt erkennen.
 *  - Absenden mit Enter kommt vom Formular selbst, nicht von einem
 *    keypress-Handler auf dem Passwortfeld.
 *  - Keine Framework-Klassen im Template: this.cls() loest die Rollen ueber
 *    das aktive Preset auf (siehe core/presets.js).
 */
export class PortalLogin extends PortalElement {
  static properties = {
    redirectUrl: { type: String, attribute: 'redirect-url' },
    registerUrl: { type: String, attribute: 'register-url' },
    // Seite mit <portal-activate>: Bestandskunden richten sich dort ihren
    // Zugang ein (dev/shop-konto-freischaltung.md). Leer = kein Verweis.
    activateUrl: { type: String, attribute: 'activate-url' },
    heading: { type: String },
    _busy: { state: true },
    _error: { state: true },
    _passwortSichtbar: { state: true },
  };

  static styles = [
    PortalElement.baseStyles,
    passwordFieldStyles,
    css`
      .shop-message {
        margin-top: 1rem;
        max-width: var(--shop-form-width, 32rem);
      }
      .shop-message:empty {
        display: none;
      }
      .register-link {
        margin-top: 1.5rem;
      }
      .register-link + .register-link {
        margin-top: 0.5rem;
      }
      .register-link a {
        font-weight: 600;
        white-space: nowrap;
      }
    `,
  ];

  constructor() {
    super();
    this.redirectUrl = shopPath('home');
    // Leer = kein Link: nicht jede Webseite hat eine Registrierungsseite
    this.registerUrl = '';
    this.activateUrl = '';
    this.heading = '';
    this._busy = false;
    this._error = '';
    this._passwortSichtbar = false;
  }

  render() {
    return html`
      ${this.heading
        ? html`<h2 class=${this.cls('heading')} part="heading">${this.heading}</h2>`
        : nothing}

      <form id="form" class=${this.cls('form')} part="form" toolname="portal_login"
        tooldescription=${t('webmcp.login')} @submit=${this.#onSubmit} novalidate>
        <div class="fields">
          <div class="field" part="field">
            <label class=${this.cls('label')} part="label" for="email">${t('login.email')}</label>
            <input
              class=${this.cls('input')}
              part="input"
              id="email"
              name="email"
              type="email"
              autocomplete="username"
              inputmode="email"
              required
            />
          </div>
          <div class="field" part="field">
            <label class=${this.cls('label')} part="label" for="password">
              ${t('login.password')}
            </label>
            ${passwordInput({
              cls: this.cls('input'),
              id: 'password',
              autocomplete: 'current-password',
              required: true,
              visible: this._passwortSichtbar,
              onToggle: () => {
                this._passwortSichtbar = !this._passwortSichtbar;
              },
            })}
          </div>
        </div>

        <div class="actions">
          <button
            class=${this.cls('buttonSecondary')}
            part="submit"
            type="submit"
            ?disabled=${this._busy}
          >
            ${this._busy ? t('login.pending') : t('login.submit')}
          </button>
        </div>

        <div class="shop-message" role="alert" aria-live="polite">
          ${this._error
            ? html`<div class=${this.cls('alertError')} part="error">${this._error}</div>`
            : nothing}
        </div>
      </form>

      ${this.registerUrl
        ? html`<div class="register-link">
            <span class=${this.cls('muted')}>${t('login.registerText')}</span>
            <a href=${this.registerUrl} part="register-link">${t('login.registerLink')}</a>
          </div>`
        : nothing}
      ${this.activateUrl
        ? html`<div class="register-link">
            <span class=${this.cls('muted')}>${t('login.activateText')}</span>
            <a href=${this.activateUrl} part="activate-link">${t('login.activateLink')}</a>
          </div>`
        : nothing}
    `;
  }

  firstUpdated() {
    // Fokus nur auf ausdrueckliche Ansage. Ein Widget, das beim Laden
    // ungefragt den Fokus zieht, scrollt die Seite zu sich hin, sobald es
    // unterhalb des sichtbaren Bereichs liegt.
    if (!this.hasAttribute('autofocus')) return;
    const email = this.$('email');
    if (email) email.focus();
  }

  /**
   * Rueckweg aus der Adresse (?redirect=…): dorthin leiten die Kontoseiten
   * einen nicht angemeldeten Besucher. Nur ein Pfad auf dieser Webseite
   * zaehlt — kein fremder Host, kein //-Anfang, sonst koennte ein Link
   * von aussen nach der Anmeldung woandershin schicken.
   */
  #returnUrl() {
    if (typeof window === 'undefined') return '';
    const ziel = new URLSearchParams(window.location.search).get('redirect') || '';
    return /^\/(?!\/)/.test(ziel) ? ziel : '';
  }

  async #onSubmit(event) {
    event.preventDefault();
    if (this._busy) return;

    const email = this.$('email').value.trim();
    const password = this.$('password').value;

    if (!email || !password) {
      this._error = t('login.missing');
      return;
    }

    this._busy = true;
    this._error = '';
    try {
      await login(email, password);
      emit(PORTAL_AUTH_CHANGED, { account: true });
      window.location.href = this.#returnUrl() || this.redirectUrl || '/';
    } catch (error) {
      this._error = t(error.code);
      this._busy = false;
      this.$('password').value = '';
      this.$('password').focus();
    }
  }
}

customElements.define('portal-login', PortalLogin);
