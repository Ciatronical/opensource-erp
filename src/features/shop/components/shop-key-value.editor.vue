<!-- src/features/shop/components/shop-key-value.editor.vue -->
<!--
    Tabelle aus Bezeichnung und Wert für die JSON-Objekte der Shop-Angaben
    (technische Daten, Eigenschaften, Downloads).

    Arbeitet auf einer Liste von Paaren statt auf dem Objekt: so sind leere und
    gleichnamige Zeilen während der Eingabe möglich. Zum Objekt wird die Liste
    erst beim Speichern (part-shop.card.vue).

    fields: zu einzelnen Bezeichnungen Auswahlwerte und Vorschläge, etwa die
    Pflichtmerkmale bei eBay (ebay-page.dialog.vue).
-->
<template>
    <div>
        <div class="text-caption text-medium-emphasis mb-1">{{ title }}</div>
        <v-row v-for="(zeile, i) in modelValue" :key="i" density="compact" class="align-start">
            <v-col cols="5" class="py-1">
                <v-text-field
                    :model-value="zeile.key"
                    :label="keyLabel"
                    :readonly="readonly"
                    variant="outlined"
                    density="compact"
                    hide-details
                    autocomplete="off"
                    @update:model-value="aendern(i, 'key', $event)"
                />
            </v-col>
            <v-col cols="6" class="py-1">
                <component
                    :is="feldZu(zeile).free_text === false ? VAutocomplete : VCombobox"
                    v-if="feldZu(zeile)"
                    :model-value="zeile.value || null"
                    :items="feldZu(zeile).values"
                    :label="valueLabel"
                    :readonly="readonly"
                    :error="!String(zeile.value ?? '').trim()"
                    :menu-props="{ maxHeight: 320 }"
                    variant="outlined"
                    density="compact"
                    hide-details
                    autocomplete="off"
                    @update:model-value="aendern(i, 'value', $event ?? '')"
                />
                <v-text-field
                    v-else
                    :model-value="zeile.value"
                    :label="valueLabel"
                    :readonly="readonly"
                    variant="outlined"
                    density="compact"
                    hide-details
                    autocomplete="off"
                    @update:model-value="aendern(i, 'value', $event)"
                />
                <div v-if="!readonly && feldZu(zeile)?.suggestions?.length && !zeile.value" class="d-flex flex-wrap ga-1 mt-1">
                    <v-chip
                        v-for="vorschlag in feldZu(zeile).suggestions"
                        :key="vorschlag"
                        size="small"
                        variant="tonal"
                        color="primary"
                        prepend-icon="mdi-plus"
                        @click="aendern(i, 'value', vorschlag)"
                    >
                        {{ t('ShopView.partCard.suggestion', { wert: vorschlag }) }}
                    </v-chip>
                </div>
            </v-col>
            <v-col cols="1" class="py-1 text-center">
                <v-btn
                    v-if="!readonly"
                    icon="mdi-close"
                    size="small"
                    variant="text"
                    :title="t('ShopView.partCard.removeRow')"
                    @click="entfernen(i)"
                />
            </v-col>
        </v-row>
        <v-btn
            v-if="!readonly"
            variant="text"
            size="small"
            prepend-icon="mdi-plus"
            class="mt-1"
            @click="hinzufuegen"
        >
            {{ t('ShopView.partCard.addRow') }}
        </v-btn>
    </div>
</template>

<script setup>
import { useI18n } from 'vue-i18n'
import { VAutocomplete, VCombobox } from 'vuetify/components'

const { t } = useI18n()

const props = defineProps({
    /** Liste aus { key, value } */
    modelValue: { type: Array, required: true },
    title: { type: String, default: '' },
    keyLabel: { type: String, default: '' },
    valueLabel: { type: String, default: '' },
    readonly: { type: Boolean, default: false },
    /** Auswahl je Bezeichnung: [{ name, values, free_text, suggestions }] */
    fields: { type: Array, default: () => [] },
})

const emit = defineEmits(['update:modelValue'])

const feldZu = zeile => props.fields.find(f => f.name.toLowerCase() === String(zeile.key || '').trim().toLowerCase())

function hinzufuegen() {
    emit('update:modelValue', [...props.modelValue, { key: '', value: '' }])
}

/** Als neue Liste melden statt die Zeile zu ändern: die Liste kann berechnet sein (ebay-page.dialog.vue) */
function aendern(index, feld, wert) {
    emit('update:modelValue', props.modelValue.map((zeile, i) => (i === index ? { ...zeile, [feld]: wert } : zeile)))
}

function entfernen(index) {
    emit('update:modelValue', props.modelValue.filter((_, i) => i !== index))
}
</script>
