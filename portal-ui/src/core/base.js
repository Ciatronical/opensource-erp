import { LitElement, css } from 'lit';
import { themeReady, adoptLayers, classesFor, preset } from './theme.js';
import { defaultStyles } from './defaults.js';
import { i18nReady } from './i18n.js';

// Ladevorgang sofort beim Import anstossen, nicht erst beim ersten Widget:
// Theme-Stylesheet und die Texte der Seitensprache (beides parallel).
const themeStyles = themeReady();
const bereit = Promise.all([themeStyles, i18nReady()]).then(([theme]) => theme);

// Die Default-Schicht als einmalig erzeugtes, geteiltes Stylesheet.
const defaultsLayer = defaultStyles.styleSheet
  ? { sheet: defaultStyles.styleSheet, text: '' }
  : { sheet: null, text: defaultStyles.cssText };

/**
 * Basisklasse aller Shop-Widgets.
 *
 * Regeln, die hier durchgesetzt werden:
 *  - Shadow-DOM (Lit-Default, offen) — IDs sind damit lokal zur Komponente.
 *  - :host bekommt display:block. Ohne das kollabiert die Komponente im
 *    umgebenden Layout, weil Custom Elements per Default display:inline sind.
 *  - box-sizing wird im ShadowRoot neu gesetzt; die globale Regel eines
 *    CSS-Frameworks gilt drinnen nicht.
 *  - Aeussere Layout-Klassen gehoeren an den Host (Light DOM), NICHT hier
 *    hinein. Die Shadow-Grenze darf nie zwischen Grid-Container und Grid-Kind
 *    liegen.
 */
export class PortalElement extends LitElement {
  static baseStyles = css`
    :host {
      display: block;
    }
    :host([hidden]) {
      display: none;
    }
    *,
    *::before,
    *::after {
      box-sizing: border-box;
    }

    /* Ersetzt das verschachtelte row/col-Muster der alten Shortcodes:
       gestapelte Felder mit Abstand, auf eine maximale Breite begrenzt.
       Bewusst frameworkfrei — CSS Grid braucht kein Framework. */
    .fields {
      display: grid;
      gap: var(--shop-field-gap, 1.5rem);
      max-width: var(--shop-form-width, 32rem);
    }
    .actions {
      display: flex;
      flex-wrap: wrap;
      gap: 0.75rem;
      align-items: center;
      margin-top: var(--shop-field-gap, 1.5rem);
    }
  `;

  #themed = false;

  /**
   * Bis zum ersten Rendern zeigt ein Slot das Light DOM — der Platz, den das
   * Element ohne JavaScript einnimmt (bei <shop-product-images> die Links
   * mit den Bildern). Ohne ihn wäre der ShadowRoot leer und das Element
   * null Pixel hoch, sobald es definiert ist, aber noch auf Theme und Texte
   * wartet: alles darunter spränge zweimal (Layoutverschiebung). Lit hängt
   * seinen Marker hinter vorhandene Kinder; update() nimmt den Slot vor dem
   * ersten Rendern heraus.
   */
  createRenderRoot() {
    const root = super.createRenderRoot();
    const slot = document.createElement('slot');
    slot.dataset.portalPlatzhalter = '';
    root.append(slot);
    return root;
  }

  async connectedCallback() {
    super.connectedCallback();
    if (this.#themed) return;
    // Reihenfolge ist die Kaskade: defaults < Theme < Komponenten-CSS.
    adoptLayers(this.renderRoot, [defaultsLayer, await bereit]);
    this.#themed = true;
    this.requestUpdate();
  }

  // Erst rendern, wenn das Theme-Stylesheet im ShadowRoot liegt und die Texte
  // da sind — sonst blitzt ungestyltes Markup mit rohen Schlüsseln auf, und
  // this.cls() lieferte noch die Klassen des Default-Presets.
  shouldUpdate(changed) {
    return this.#themed && super.shouldUpdate(changed);
  }

  /**
   * Erstes Rendern: Slot raus, danach trägt das Element das Attribut
   * portal-ready. Daran hängt placeholder.css im Paket — seine Regeln
   * (:not([portal-ready])) gelten, bis das Widget wirklich gerendert hat,
   * nicht nur bis es definiert ist. Beides geschieht im selben Durchlauf
   * vor dem nächsten Zeichnen, nichts flackert.
   */
  update(changed) {
    const erstes = !this.hasUpdated;
    if (erstes) {
      const slot = this.renderRoot.querySelector('slot[data-portal-platzhalter]');
      if (slot) slot.remove();
    }
    super.update(changed);
    if (erstes) this.toggleAttribute('portal-ready', true);
    this.#describeToolFields();
  }

  /**
   * WebMCP: Formulare mit toolname sind Werkzeuge für KI-Agenten im Browser.
   * Die Beschreibung je Feld (toolparamdescription) kommt hier aus der
   * Beschriftung — label[for], sonst die Legende des Fieldsets —, damit sie
   * in keinem Template doppelt steht. Kein toolautosubmit: ein Agent belegt
   * nur vor, absenden muss der Besucher selbst.
   */
  #describeToolFields() {
    this.renderRoot.querySelectorAll('form[toolname]').forEach((form) => {
      form.querySelectorAll('input[name], select[name], textarea[name]').forEach((feld) => {
        if (feld.hasAttribute('toolparamdescription')) return;
        const quelle =
          (feld.id && form.querySelector('label[for="' + feld.id + '"]')) ||
          (feld.closest('fieldset') && feld.closest('fieldset').querySelector('legend'));
        const text = quelle ? quelle.textContent.replace(/\s+/g, ' ').replace(/[*:\s]+$/, '').trim() : '';
        if (text) feld.setAttribute('toolparamdescription', text);
      });
    });
  }

  /**
   * Klassen für eine Rolle, z.B. this.cls('input').
   * Liefert immer die framework-unabhängige shop-*-Klasse plus die Klassen
   * des aktiven Presets. Templates schreiben NIE Framework-Klassen direkt.
   */
  cls(role) {
    return classesFor(role);
  }

  /** Name des aktiven Presets, z.B. für bedingtes Markup. */
  get themeName() {
    return preset().name;
  }

  /** Ersetzt document.getElementById() — sucht im eigenen ShadowRoot. */
  $(id) {
    return this.renderRoot ? this.renderRoot.getElementById(id) : null;
  }
}
