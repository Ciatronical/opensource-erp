<!-- src/core/views/config/components/config-field.vue -->
<!--
    Ein Feld der Firmenkonfiguration als Einstellungszeile (setting-row).

    Die Felddefinition kommt aus den Feldlisten (tabs/*DefaultsConfig.js),
    geschrieben wird direkt in `values` — gespeichert wird von der Elternansicht.

    Werte werden nur für die Anzeige umgewandelt ('t' → an, "12" → Eintrag 12),
    nie beim Öffnen zurückgeschrieben: sonst speicherte schon das Ansehen einer Seite.
-->
<template>
    <!-- Hinweis ohne Eingabe -->
    <div v-if="field.type === 'info'" class="config-field__info" :data-field-name="field.name">
        <v-alert :type="field.color || 'info'" variant="tonal" density="compact" :icon="field.icon">
            {{ t(field.label, field.params ? field.params(context) : {}) }}
            <a v-if="field.url" :href="field.url" target="_blank" rel="noopener noreferrer">{{ field.url }}</a>
            <code v-if="field.code" class="config-field__code">{{ field.code }}</code>
        </v-alert>
    </div>

    <setting-row
        v-else
        :name="field.name"
        :label="label"
        :help="field.tooltip ? t(field.tooltip) : ''"
        :long-help="field.help && te(field.help) ? t(field.help) : ''"
        :icon="field.icon"
        :active="checked"
        :compact="field.type === 'checkbox'"
        :stacked="['textarea', 'path'].includes(field.type)"
    >
        <!-- Schalter -->
        <v-switch
            v-if="field.type === 'checkbox'"
            :model-value="checked"
            :disabled="disabled"
            :aria-label="label"
            @update:model-value="value => set(!!value)"
        />

        <!-- Auswahl mit festen Werten -->
        <v-select
            v-else-if="field.type === 'select'"
            :model-value="selected"
            :items="options"
            :disabled="disabled"
            :placeholder="t('ConfigView.notSet')"
            :aria-label="label"
            @update:model-value="set"
        >
            <template v-if="options.some(o => o.subtitle)" #item="{ props: itemProps, item }">
                <v-list-item v-bind="itemProps" :subtitle="item.subtitle" />
            </template>
        </v-select>

        <!-- Auswahl aus der Datenbank -->
        <div v-else-if="field.type === 'dynamic-select'" class="config-field__with-button">
            <v-select
                :model-value="selected"
                :items="options"
                :disabled="disabled"
                :clearable="clearable"
                :placeholder="t('ConfigView.notSet')"
                :no-data-text="t('ConfigView.noOptions')"
                :aria-label="label"
                @update:model-value="set"
            />
            <v-btn
                v-if="field.add"
                icon="mdi-plus"
                size="small"
                variant="text"
                :title="t(field.add.label)"
                :aria-label="t(field.add.label)"
                @click="emit('add', field)"
            />
        </div>

        <!-- Konto: Suche nach Nummer oder Bezeichnung -->
        <v-autocomplete
            v-else-if="field.type === 'account'"
            :model-value="selected"
            :items="options"
            :disabled="disabled"
            :placeholder="t('ConfigView.searchAccount')"
            :no-data-text="t('ConfigView.noOptions')"
            :aria-label="label"
            :clearable="clearable"
            auto-select-first
            @update:model-value="value => (value != null || clearable) && set(value ?? null)"
        />

        <v-textarea
            v-else-if="field.type === 'textarea'"
            :model-value="values[field.name]"
            :rows="field.rows || 4"
            :disabled="disabled"
            :aria-label="label"
            auto-grow
            @update:model-value="set"
        />

        <path-field
            v-else-if="field.type === 'path'"
            :model-value="values[field.name]"
            :disabled="disabled"
            :aria-label="label"
            @update:model-value="set"
        />

        <password-field
            v-else-if="field.type === 'password'"
            :model-value="values[field.name]"
            :placeholder="secretPlaceholder"
            :disabled="disabled"
            :aria-label="label"
            autocomplete="new-password"
            @update:model-value="set"
        />

        <v-text-field
            v-else
            :model-value="values[field.name]"
            :type="field.inputType || 'text'"
            :class="{ 'config-field__short': isShort }"
            :suffix="field.suffixKey ? t(field.suffixKey) : field.suffix"
            :placeholder="field.placeholderKey ? t(field.placeholderKey) : field.placeholder"
            :maxlength="field.maxlength"
            :disabled="disabled"
            :aria-label="label"
            autocomplete="off"
            @update:model-value="set"
        />
    </setting-row>
</template>

<script setup>
import { computed, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { oserpStore } from '@/core/stores/oserp.store.js'
import SettingRow from '@/core/components/layout/setting-row.vue'
import PasswordField from '@/core/components/password-field.vue'
import PathField from '@/core/components/path-field.vue'
import { getWeightUnits } from '../composables/useUnits.js'
import { isOn } from '../configSections.js'

const props = defineProps({
    /** Felddefinition */
    field: { type: Object, required: true },
    /** Die Werte der Tabelle, in der das Feld steht (defaults oder defaults_oserp) */
    values: { type: Object, required: true },
    /** Zusätzliche Auswahllisten nach Quelle, die nicht im Store stehen */
    sources: { type: Object, default: () => ({}) },
    /** Geheimnisse: Schlüssel → hinterlegt ja/nein; die Werte liefert das Backend nie aus */
    secrets: { type: Object, default: () => ({}) },
    /** Zusatzangaben der Ansicht für Hinweistexte */
    context: { type: Object, default: () => ({}) },
})

const emit = defineEmits(['add'])

const { t, te } = useI18n()
const store = oserpStore()

const label = computed(() => props.field.label ? t(props.field.label) : '')
const disabled = computed(() => !!props.field.disabledIf?.(props.values))
const isShort = computed(() => ['number', 'time', 'date'].includes(props.field.inputType) || (props.field.size || 60) <= 20)

const clearable = computed(() => props.field.clearable ?? !props.field.required)

const isEmpty = value => value === undefined || value === null || value === ''

/** Nie gespeicherte Schalter zeigen den Standardwert des Felds */
const checked = computed(() => {
    if (props.field.type !== 'checkbox') return false
    const value = props.values[props.field.name]
    return isOn(isEmpty(value) ? props.field.default : value)
})

const secretPlaceholder = computed(() => {
    if (!(props.field.name in props.secrets)) return undefined
    return t(props.secrets[props.field.name] ? 'crm_fields.shopSecretKeep' : 'crm_fields.shopSecretEmpty')
})

/** Rohe Einträge einer Quelle: Ansicht, dann Sitzung, dann Firmenkonfiguration */
function sourceItems(source) {
    const config = store.session?.company_config || {}
    if (source === 'weight_units') return getWeightUnits(config.units || []).map(u => ({ title: u.name, value: u.name }))
    return props.sources[source] || store.session?.[source] || config[source] || []
}

const options = computed(() => {
    const { type, items, source, itemTitle = 'title', itemValue = 'value', filterBy, filterField } = props.field
    if (type === 'select') {
        return items.map(i => ({
            value: i.value,
            title: i.titleKey ? t(i.titleKey) : i.title,
            subtitle: i.hintKey ? t(i.hintKey) : undefined,
        }))
    }
    if (type === 'account') {
        return (store.session?.company_config?.chart || [])
            .filter(c => c.charttype !== 'H')
            .map(c => ({ value: c.id, title: `${c.accno} – ${c.description}` }))
    }
    if (type !== 'dynamic-select') return []

    let list = sourceItems(source)
    // Abhängige Auswahl: nur die Plätze des gewählten Lagers
    if (filterBy) {
        const parent = props.values[filterField || filterBy]
        list = isEmpty(parent) ? [] : list.filter(i => String(i[filterBy]) === String(parent))
    }
    return list.map(i => ({ value: i[itemValue], title: i[itemTitle], props: i.props }))
})

/**
 * Gewählter Eintrag
 *
 * defaults_oserp speichert Text, die Listen enthalten Zahlen — verglichen
 * wird darum als Text. Ein Wert ohne passenden Eintrag (etwa ein gelöschter
 * Drucker) bleibt sichtbar, solange die Liste geladen ist.
 */
const selected = computed(() => {
    const stored = props.values[props.field.name]
    const value = isEmpty(stored) ? (props.field.default ?? '') : stored
    const match = options.value.find(o => String(o.value) === String(value))
    if (match) return match.value
    return isEmpty(value) || !options.value.length ? null : value
})

function set(value) {
    props.values[props.field.name] = value
}

// Anderes oder gar kein Lager: ein Platz des bisherigen passt nicht mehr
if (props.field.filterBy) {
    watch(() => props.values[props.field.filterField || props.field.filterBy], () => {
        const current = props.values[props.field.name]
        if (!isEmpty(current) && !options.value.some(o => String(o.value) === String(current))) set(null)
    })
}
</script>

<style scoped>
.config-field__info {
    padding: var(--oserp-gap-sm) var(--oserp-gap-lg);
}

.config-field__code {
    display: block;
    margin-top: var(--oserp-gap-xs);
    overflow-wrap: anywhere;
}

.config-field__with-button {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-xs);
}

/* Zahlen, Uhrzeiten und kurze Kürzel: schmales Feld am rechten Rand */
.config-field__short {
    max-width: 180px;
    margin-inline-start: auto;
}

@media (max-width: 600px) {
    .config-field__short {
        margin-inline-start: 0;
    }
}
</style>
