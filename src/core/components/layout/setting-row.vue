<!-- src/core/components/layout/setting-row.vue -->
<!--
    Eine Einstellung: links Bezeichnung und Erklärung, rechts das Bedienelement.

    Die Erklärung steht sichtbar unter der Bezeichnung statt in einem Tooltip.
    Lange Texte sind auf zwei Zeilen gekürzt und klappen über „Mehr" auf.

    name:    landet als data-field-name an der Zeile — Sprungziel der Suche
    stacked: Bedienelement unter dem Text in voller Breite (Textfelder, Pfade)
    compact: schmales Bedienelement (Schalter) — bleibt auch auf schmalen
             Geräten rechts neben dem Text
    icon:    Symbol links, für Module und Funktionen
    longHelp: Langfassung der Hilfe, öffnet die Hilfsanzeige (help-panel.vue)
    Slot details: Zusatz unter der Zeile (Hinweise, abhängige Felder)
-->
<template>
    <div class="oserp-setting" :data-field-name="name || undefined">
        <div
            class="oserp-setting__main"
            :class="{
                'oserp-setting__main--stacked': stacked,
                'oserp-setting__main--compact': compact,
            }"
        >
            <v-icon v-if="icon" class="oserp-setting__icon" :class="{ 'oserp-setting__icon--on': active }">{{ icon }}</v-icon>
            <div class="oserp-setting__text">
                <div class="oserp-setting__label">
                    <span>{{ label }}</span>
                    <slot name="badge" />
                    <v-icon
                        v-if="longHelp"
                        size="small"
                        class="oserp-setting__more-help"
                        role="button"
                        :aria-label="label"
                        @click="showHelp(label, longHelp)"
                    >mdi-help-circle-outline</v-icon>
                </div>
                <div v-if="help" class="oserp-setting__help">
                    <span class="oserp-setting__help-text" :class="{ 'oserp-setting__help-text--clamped': isLong && !open }">{{ help }}</span>
                    <button v-if="isLong" type="button" class="oserp-setting__toggle" @click="open = !open">
                        {{ open ? t('settingRow.less') : t('settingRow.more') }}
                    </button>
                </div>
            </div>
            <div class="oserp-setting__control">
                <v-defaults-provider :defaults="controlDefaults">
                    <slot />
                </v-defaults-provider>
            </div>
        </div>
        <div v-if="$slots.details" class="oserp-setting__details">
            <slot name="details" />
        </div>
    </div>
</template>

<script setup>
import { computed, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { useHelpPanel } from '@/core/composables/useHelpPanel.js'

const props = defineProps({
    label: { type: String, default: '' },
    help: { type: String, default: '' },
    longHelp: { type: String, default: '' },
    name: { type: String, default: '' },
    icon: { type: String, default: '' },
    active: { type: Boolean, default: false },
    stacked: { type: Boolean, default: false },
    compact: { type: Boolean, default: false },
})

const { t } = useI18n()
const { zeigen: showHelp } = useHelpPanel()

const open = ref(false)
// Ab hier passt der Text nicht mehr in zwei Zeilen; mehrzeilige Anleitungen immer kürzen
const isLong = computed(() => props.help.length > 190 || props.help.includes('\n'))

const field = { variant: 'outlined', density: 'compact', hideDetails: 'auto', bgColor: 'surface' }
const controlDefaults = {
    VTextField: field,
    VSelect: field,
    VAutocomplete: field,
    VTextarea: field,
    VSwitch: { density: 'compact', hideDetails: true, color: 'primary', inset: true },
}
</script>

<style scoped>
.oserp-setting {
    padding: var(--oserp-gap) var(--oserp-gap-lg);
    border-radius: var(--oserp-radius-sm);
    transition: background-color 0.4s ease;
}

/* Sprungziel der Suche: kurz hervorgehoben (Klasse setzt die Ansicht) */
.oserp-setting.is-focused {
    background: var(--oserp-primary-soft);
}

.oserp-setting__main {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: var(--oserp-gap-sm) var(--oserp-gap-xl);
}

.oserp-setting__main--compact {
    flex-wrap: nowrap;
}

.oserp-setting__icon {
    flex: 0 0 auto;
    margin-right: calc(var(--oserp-gap-sm) * -1);
    color: var(--oserp-text-muted);
}

.oserp-setting__icon--on {
    color: var(--oserp-primary);
}

.oserp-setting__text {
    flex: 1 1 280px;
    min-width: 0;
}

.oserp-setting__main--compact .oserp-setting__text {
    flex-basis: 0;
}

.oserp-setting__label {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: var(--oserp-gap-sm);
    font-size: 0.9375rem;
    font-weight: 500;
    line-height: 1.4;
}

.oserp-setting__more-help {
    color: var(--oserp-text-muted);
    cursor: help;
}

.oserp-setting__help {
    margin-top: 2px;
    max-width: 70ch;
    font-size: 0.8125rem;
    line-height: 1.45;
    color: var(--oserp-text-muted);
}

.oserp-setting__help-text {
    white-space: pre-line;
    overflow-wrap: anywhere;
}

.oserp-setting__help-text--clamped {
    white-space: normal;
    display: -webkit-box;
    -webkit-box-orient: vertical;
    -webkit-line-clamp: 2;
    line-clamp: 2;
    overflow: hidden;
}

.oserp-setting__toggle {
    padding: 0;
    border: 0;
    background: none;
    font: inherit;
    font-weight: 600;
    color: var(--oserp-primary);
    cursor: pointer;
}

.oserp-setting__control {
    flex: 0 1 340px;
    min-width: min(100%, 220px);
}

.oserp-setting__main--compact .oserp-setting__control {
    flex: 0 0 auto;
    min-width: 0;
}

.oserp-setting__main--stacked .oserp-setting__text,
.oserp-setting__main--stacked .oserp-setting__control {
    flex: 1 1 100%;
}

.oserp-setting__details {
    margin-top: var(--oserp-gap);
}
</style>
