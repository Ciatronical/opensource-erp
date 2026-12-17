<!-- src/core/views/config/tabs/shop-config-field.component.vue -->
<!--
    Ein Einstellungsfeld der Shop-Erweiterung.

    Herausgelöst aus shop-defaults.tab.vue, damit dieselbe Darstellung sowohl
    auf oberster Ebene als auch innerhalb einer Gruppe gilt — die PayPal-Felder
    stehen in zwei Gruppen, je eine für Test- und Echtbetrieb.
-->
<template>
    <!-- Checkbox -->
    <v-row v-if="field.type === 'checkbox'" :class="breit ? 'my-2' : 'mt-2 mb-4'" :data-field-name="field.name">
        <v-col cols="12" :md="breit ? 12 : 6">
            <v-checkbox
                v-model="werte[field.name]"
                :label="beschriftung"
                hide-details="auto"
                density="compact"
            >
                <template v-if="field.tooltip" #append>
                    <FeldHilfe :text="t(field.tooltip)" :langtext="langtext(field)" :titel="t(field.label)" />
                </template>
            </v-checkbox>
        </v-col>
    </v-row>

    <!-- Eingabefeld / Passwort -->
    <v-row v-else-if="field.type === 'input' || field.type === 'path' || field.type === 'password' || field.type === 'textarea'" :class="breit ? 'my-2' : 'mt-5 mb-4'" :data-field-name="field.name">
        <v-col cols="12" :md="breit ? 12 : 6">
            <component
                :is="feldKomponente(field)"
                v-model="werte[field.name]"
                v-bind="zusatz(field)"
                :label="beschriftung"
                :type="field.inputType || 'text'"
                :placeholder="field.type === 'password' ? t(hinterlegt ? 'crm_fields.shopSecretKeep' : 'crm_fields.shopSecretEmpty') : undefined"
                :persistent-placeholder="field.type === 'password'"
                :hint="sichtbar ? t('crm_fields.shopKeyGeneratedHint') : hinweis"
                :rules="regeln(field)"
                :persistent-hint="sichtbar || Boolean(hinweis)"
                :style="field.fieldstyle"
                hide-details="auto"
                density="compact"
                variant="outlined"
                autocomplete="new-password"
            >
                <template v-if="field.tooltip" #append-inner>
                    <FeldHilfe :text="t(field.tooltip)" :langtext="langtext(field)" :titel="t(field.label)" />
                </template>
                <!-- Rechts neben dem Feld: „Neuen Schlüssel erzeugen“ beim frei
                     wählbaren Schlüssel (die PayPal-Geheimnisse vergibt PayPal)
                     und, was die Ansicht über den Slot „append“ dazugibt -->
                <template v-if="field.generate || $slots.append" #append>
                    <v-btn
                        v-if="field.generate"
                        icon="mdi-key-variant"
                        variant="text"
                        size="small"
                        :title="t('crm_fields.shopKeyGenerate')"
                        @click="schluesselErzeugen"
                    />
                    <slot name="append" />
                </template>
            </component>
        </v-col>
    </v-row>

    <!-- Auswahl mit festen Werten -->
    <v-row v-else-if="field.type === 'select'" :class="breit ? 'my-2' : 'my-4'" :data-field-name="field.name">
        <v-col cols="12" :md="breit ? 12 : 6">
            <v-select
                v-model="werte[field.name]"
                :items="auswahlwerte(field.items)"
                :label="beschriftung"
                :style="field.fieldstyle"
                hide-details="auto"
                density="compact"
                variant="outlined"
            >
                <template v-if="field.tooltip" #append-inner>
                    <FeldHilfe :text="t(field.tooltip)" :langtext="langtext(field)" :titel="t(field.label)" />
                </template>
            </v-select>
        </v-col>
    </v-row>

    <!-- Auswahl aus company_config -->
    <v-row v-else-if="field.type === 'dynamic-select'" :class="breit ? 'my-2' : 'pt-4 my-4'" :data-field-name="field.name">
        <v-col cols="12" :md="breit ? 12 : 6">
            <v-select
                v-model="werte[field.name]"
                :items="auswahl(field.source)"
                :item-title="field.itemTitle || 'title'"
                :item-value="field.itemValue || 'value'"
                :label="beschriftung"
                :style="field.fieldstyle"
                hide-details="auto"
                density="compact"
                variant="outlined"
                :hint="hinweis"
                :persistent-hint="Boolean(hinweis)"
                :clearable="field.clearable !== false"
            >
                <template v-if="field.tooltip" #append-inner>
                    <FeldHilfe :text="t(field.tooltip)" :langtext="langtext(field)" :titel="t(field.label)" />
                </template>
                <!-- Eintrag direkt anlegen (field.add): den Dialog öffnet der Tab -->
                <template v-if="field.add" #append>
                    <v-btn
                        icon="mdi-plus"
                        size="small"
                        variant="text"
                        :title="t(field.add.label)"
                        :aria-label="t(field.add.label)"
                        @click="$emit('add', field)"
                    />
                </template>
            </v-select>
        </v-col>
    </v-row>

    <!-- Auswahl mit Suche aus einer langen Liste (etwa Kategoriebaum von Kleinanzeigen) -->
    <v-row v-else-if="field.type === 'dynamic-autocomplete'" :class="breit ? 'my-2' : 'pt-4 my-4'" :data-field-name="field.name">
        <v-col cols="12" :md="breit ? 12 : 8">
            <v-autocomplete
                v-model="werte[field.name]"
                :items="auswahl(field.source)"
                :item-title="field.itemTitle || 'title'"
                :item-value="field.itemValue || 'value'"
                :label="beschriftung"
                :style="field.fieldstyle"
                :no-data-text="field.emptyText ? t(field.emptyText) : undefined"
                hide-details="auto"
                density="compact"
                variant="outlined"
                :hint="hinweis"
                :persistent-hint="Boolean(hinweis)"
                clearable
                auto-select-first
            >
                <template v-if="field.tooltip" #append-inner>
                    <FeldHilfe :text="t(field.tooltip)" :langtext="langtext(field)" :titel="t(field.label)" />
                </template>
            </v-autocomplete>
        </v-col>
    </v-row>
</template>

<script setup>
import { computed, h, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { VIcon, VTextField, VTextarea, VTooltip } from 'vuetify/components'
import PasswordField from '@/core/components/password-field.vue'
import PathField from '@/core/components/path-field.vue'
import { oserpStore } from '@/core/stores/oserp.store.js'
import { useHelpPanel } from '@/core/composables/useHelpPanel.js'

const { t, te } = useI18n()
const store = oserpStore()

defineEmits(['add'])

const props = defineProps({
    /** Felddefinition aus shopDefaultsConfig.js */
    field: { type: Object, required: true },
    /**
     * Das Feld nimmt die ganze Zeile ein statt der halben — für die
     * Einrichtungsdialoge, in denen jedes Feld allein unter seiner Erklärung
     * steht. Dazu derselbe Abstand für jede Feldart: die Karten der
     * Firmenkonfiguration setzen je Art eigene Abstände, nebeneinander im
     * Raster stünden Eingabe-, Auswahl- und Ankreuzfelder dann versetzt
     */
    breit: { type: Boolean, default: false },
    /** Die Werte: Einstellungen des Mandanten (defaults_oserp) oder eines Kanals */
    werte: { type: Object, required: true },
    /**
     * Zusätzliche Auswahllisten des Tabs, nach Quelle.
     *
     * Für Listen, die nicht in der Firmenkonfiguration stehen — die
     * Vorlagensätze etwa liegen im Dateisystem und holt der Tab beim Shop.
     */
    quellen: { type: Object, default: () => ({}) },
    /**
     * Geheimnisse: Schlüssel -> hinterlegt ja/nein.
     *
     * Ihre Werte liefert das Backend nie aus. Ohne diese Angabe stünde an jedem
     * Passwortfeld "hinterlegt", auch wenn nichts gespeichert ist.
     */
    gesetzt: { type: Object, default: () => ({}) },
})

/** Beschriftung, bei Feldern, die leer bleiben dürfen (field.optional), mit Zusatz */
const beschriftung = computed(() => props.field.optional
    ? t('crm_fields.fieldOptional', { label: t(props.field.label) })
    : t(props.field.label))
/** Satz unter dem Feld (field.hint), etwa wann es leer bleiben darf */
const hinweis = computed(() => props.field.hint ? t(props.field.hint) : undefined)

/** Ist zu diesem Feld ein Wert gespeichert? */
const hinterlegt = computed(() => true === props.gesetzt[props.field.name])

/**
 * Zeigt den Wert eines Passwortfeldes im Klartext
 *
 * Nur nach dem Erzeugen: Der gespeicherte Wert wird ohnehin nie ausgeliefert,
 * und den frisch erzeugten Schlüssel muss man ablesen können — er gehört auch
 * in den Reverse-Proxy, wenn einer die Stelle des mitgelieferten übernimmt.
 */
const sichtbar = ref(false)

/**
 * Welche Komponente ein Feld bekommt
 *
 * Geheimnisse mit Auge, alles Übrige als Textfeld.
 *
 * @param {object} field Felddefinition aus shopDefaultsConfig.js
 * @returns {object} Vue-Komponente
 */
function feldKomponente(field) {
    // Eigene Komponente der Ansicht (field.komponente, Eigenschaften in
    // field.attrs), etwa die Suche nach der eBay-Kategorie
    if (field.komponente) return field.komponente
    if ('password' === field.type) return PasswordField
    if ('textarea' === field.type) return VTextarea
    // Pfad auf dem Server: Textfeld mit Verzeichnisauswahl (nur Systemadministratoren
    // können blättern, das Feld bleibt für alle frei beschreibbar)
    if ('path' === field.type) return PathField
    return VTextField
}

/**
 * Zusätzliche Eigenschaften je nach Feldart
 *
 * @param {object} field Felddefinition
 * @returns {object}
 */
function zusatz(field) {
    if (field.komponente) return field.attrs || {}
    if ('password' === field.type) {
        return { visible: sichtbar.value, 'onUpdate:visible': (wert) => (sichtbar.value = wert) }
    }
    if ('textarea' === field.type) {
        return { rows: field.rows || 3, 'auto-grow': true }
    }
    return {}
}

/**
 * Erzeugt einen neuen Shop-Schlüssel
 *
 * 32 Byte aus dem Zufallsgenerator des Browsers, hexadezimal: 64 Zeichen aus
 * 0-9a-f, die in nginx-Konfigurationen und auf der Kommandozeile keinen Ärger
 * machen. Gespeichert wird er wie jede andere Änderung; der Läufer trägt ihn
 * beim nächsten Lauf in oserp-portal/config.json ein.
 */
function schluesselErzeugen() {
    const bytes = crypto.getRandomValues(new Uint8Array(32))
    props.werte[props.field.name] = Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('')
    sichtbar.value = true
}

/**
 * Prüfregeln aus der Felddefinition
 *
 * relativePath: ohne führenden Schrägstrich — der Pfad gilt unterhalb der
 * Webseite. Dass er dort nicht herausführt, prüft der Server.
 */
function regeln(field) {
    // Relative Verzeichnisse gelten unterhalb der Webseite; ein führender
    // Schrägstrich wäre ein absoluter Pfad und wird abgewiesen.
    if ('relativePath' === field.validate) {
        return [(wert) => !wert || !String(wert).startsWith('/') || t('crm_fields.shopPathNotRelative')]
    }
    return []
}

/**
 * Feste Auswahlwerte für die Anzeige
 *
 * Ist die Beschriftung ein Übersetzungsschlüssel, wird sie übersetzt; sonst
 * bleibt sie stehen — etwa die PayPal-Werte, die als Fachbegriff gelten.
 */
function auswahlwerte(items) {
    return (items || []).map(item => ({ ...item, title: te(item.title) ? t(item.title) : item.title }))
}

/** Auswahlwerte: erst die des Tabs, sonst die der Firmenkonfiguration */
function auswahl(source) {
    return props.quellen?.[source] || store.session?.[source] || store.session?.company_config?.[source] || []
}

/**
 * Langfassung der Hilfe eines Felds (field.help), leer wenn keine da ist
 *
 * Die Kurzfassung (field.tooltip) erscheint beim Zeigen, die Langfassung in
 * der Hilfsanzeige am rechten Rand (help-panel.vue) nach einem Klick.
 */
function langtext(field) {
    return field.help && te(field.help) ? t(field.help) : ''
}

const { zeigen: hilfeZeigen } = useHelpPanel()

/**
 * Das Info-Symbol mit dem Hilfetext
 *
 * Als kleine Funktionskomponente statt viermal derselbe Block — das Muster
 * wiederholt sich für jeden Feldtyp. Mit Langfassung wird der Zeiger zum
 * Fragezeichen, und ein Klick öffnet die Hilfsanzeige oder tauscht ihren
 * Inhalt aus; die Kurzfassung bleibt der Tooltip.
 */
const FeldHilfe = (props) => h(VTooltip, { location: 'top' }, {
    activator: ({ props: aktivator }) =>
        h(VIcon, {
            ...aktivator,
            size: 'small',
            color: 'grey',
            style: props.langtext ? { cursor: 'help' } : undefined,
            role: props.langtext ? 'button' : undefined,
            onClick: props.langtext ? () => hilfeZeigen(props.titel, props.langtext) : undefined,
        }, () => 'mdi-information-outline'),
    default: () => props.text,
})
FeldHilfe.props = { text: String, langtext: String, titel: String }
</script>
