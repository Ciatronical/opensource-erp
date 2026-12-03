<!-- document-search-form.component.vue -->
<template>
    <!-- Zeitraum: Monat blättern oder Datum von Hand — beides steht in einer Zeile -->
    <div class="doc-filter__period">
        <slot name="period" />
        <div class="doc-filter__dates">
            <v-text-field
                v-model="criteria.transdate_from"
                :label="t('SearchView.document_fields.transdate_from')"
                type="date"
                variant="outlined"
                density="compact"
                hide-details
                clearable
            />
            <v-text-field
                v-model="criteria.transdate_to"
                :label="t('SearchView.document_fields.transdate_to')"
                type="date"
                variant="outlined"
                density="compact"
                hide-details
                clearable
            />
        </div>
    </div>
    <v-row dense class="doc-filter__row">
        <v-col cols="12" sm="6" md="2">
            <v-text-field
                v-model="criteria.document_number"
                :label="t('SearchView.document_fields.document_number')"
                variant="outlined"
                density="compact"
                hide-details
                clearable
            />
        </v-col>
        <v-col cols="12" sm="6" md="4">
            <v-text-field
                v-model="criteria.cv_name"
                :label="cvNameLabel"
                prepend-inner-icon="mdi-magnify"
                :autofocus="mdAndUp"
                variant="outlined"
                density="compact"
                hide-details
                clearable
            />
        </v-col>
        <v-col cols="12" sm="4" md="2">
            <v-select
                v-model="criteria.status"
                :label="t('SearchView.document_fields.status')"
                :items="statusOptions"
                variant="outlined"
                density="compact"
                hide-details
                clearable
            />
        </v-col>
        <v-col cols="6" sm="4" md="2">
            <v-text-field
                v-model="criteria.amount_from"
                :label="t('SearchView.document_fields.amount_from')"
                type="number"
                suffix="€"
                variant="outlined"
                density="compact"
                hide-details
                clearable
            />
        </v-col>
        <v-col cols="6" sm="4" md="2">
            <v-text-field
                v-model="criteria.amount_to"
                :label="t('SearchView.document_fields.amount_to')"
                type="number"
                suffix="€"
                variant="outlined"
                density="compact"
                hide-details
                clearable
            />
        </v-col>
    </v-row>
</template>

<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { useDisplay } from 'vuetify';

const { t } = useI18n();
const { mdAndUp } = useDisplay();

const props = defineProps({
    modelValue: {
        type: Object,
        default: () => ({})
    },
    documentType: {
        type: String,
        required: true
    }
});

const emit = defineEmits(['update:modelValue']);

/**
 * Reaktives Proxy-Objekt für v-model Bindungen der Suchkriterien
 */
const criteria = new Proxy({}, {
    get(_, key) {
        return props.modelValue[key] ?? null;
    },
    set(_, key, value) {
        emit('update:modelValue', { ...props.modelValue, [key]: value });
        return true;
    }
});

/**
 * Bestimmt das Label für das Kunden-/Lieferanten-Feld basierend auf dem Dokumenttyp
 */
const cvNameLabel = computed(() => {
    const vendorTypes = ['purchase_invoice', 'purchase_order'];
    if (vendorTypes.includes(props.documentType)) {
        return t('SearchView.document_fields.vendor_name');
    }
    return t('SearchView.document_fields.customer_name');
});

/**
 * Status-Optionen für das Dropdown; storniert gibt es nur bei Rechnungen und Gutschriften
 */
const stornoTypes = ['invoice', 'credit_note', 'purchase_invoice'];
const statusOptions = computed(() => [
    { title: t('SearchView.document_fields.status_open'), value: 'open' },
    { title: t('SearchView.document_fields.status_closed'), value: 'closed' },
    ...(stornoTypes.includes(props.documentType)
        ? [{ title: t('SearchView.document_fields.status_storno'), value: 'storno' }]
        : []),
]);
</script>

<style scoped>
.doc-filter__period {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: var(--oserp-gap-sm) var(--oserp-gap-lg);
    margin-bottom: var(--oserp-gap);
}
.doc-filter__dates {
    display: grid;
    grid-template-columns: repeat(2, minmax(150px, 190px));
    gap: var(--oserp-gap-sm);
}
.doc-filter__row {
    row-gap: var(--oserp-gap-sm);
}
@media (max-width: 599px) {
    .doc-filter__dates {
        grid-template-columns: repeat(2, minmax(0, 1fr));
        width: 100%;
    }
}
</style>
