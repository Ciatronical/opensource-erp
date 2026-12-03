<!-- search-results-table.component.vue -->
<template>
    <section-card
        plain
        :icon="typeIcon"
        :title="t('CustomerVendorSearchView.table.title')"
        :subtitle="countLabel"
    >
        <template #actions>
            <v-menu v-if="selected.length > 0">
                <template v-slot:activator="{ props }">
                    <v-btn
                        color="primary"
                        variant="flat"
                        size="small"
                        class="text-none"
                        append-icon="mdi-menu-down"
                        v-bind="props"
                    >
                        {{ t('CustomerVendorSearchView.buttons.bulk_actions') }} ({{ selected.length }})
                    </v-btn>
                </template>
                <v-list density="compact">
                    <v-list-item
                        prepend-icon="mdi-email-fast"
                        :title="t('CustomerVendorSearchView.buttons.brevo_marketing_mail')"
                        @click="$emit('open-brevo-dialog', null)"
                    ></v-list-item>
                </v-list>
            </v-menu>
            <v-btn
                icon="mdi-refresh"
                variant="text"
                size="small"
                @click="$emit('refresh')"
                :loading="loading"
            ></v-btn>
        </template>

            <v-data-table-server
                :headers="headers"
                :items="searchResults || []"
                :items-length="totalResults"
                :items-per-page="itemsPerPage"
                :page="page"
                :items-per-page-options="[10, 25, 50, 100, { title: $t('SearchView.all'), value: -1 }]"
                :loading="loading"
                :model-value="selected"
                @update:model-value="$emit('update:selected', $event)"
                show-select
                select-strategy="all"
                :no-data-text="noDataText"
                hover
                class="zebra-table"
                @click:row="handleRowClick"
                @update:options="opts => $emit('update:options', opts)"
            >
                <template #item.cv_number="{ item }">
                    <span class="font-weight-medium text-no-wrap">{{ item.cv_number }}</span>
                </template>

                <template #item.name="{ item }">
                    <span class="font-weight-medium">{{ item.name }}</span>
                </template>

                <template #item.phone="{ item }">
                    <span class="text-no-wrap">{{ item.phone }}</span>
                </template>

                <template #item.cv_type="{ item }">
                    <template v-if="item.cv_type">
                        {{ item.cv_type === 'C' ? t('CustomerVendorSearchView.labels.customer') : t('CustomerVendorSearchView.labels.vendor') }}
                    </template>
                </template>

                <template #item.itime="{ item }">
                    <span class="text-no-wrap results-muted" :title="formatDateTime(item.itime)">{{ formatDate(item.itime) }}</span>
                </template>

                <template #item.mtime="{ item }">
                    <span class="text-no-wrap results-muted" :title="formatDateTime(item.mtime)">{{ formatDate(item.mtime) }}</span>
                </template>

                <template #item.menu="{ item }">
                    <v-menu offset-y>
                        <template #activator="{ props }">
                            <v-btn icon="mdi-dots-vertical" variant="text" size="small" v-bind="props"></v-btn>
                        </template>
                        <v-list density="compact">
                            <v-list-item
                                v-if="loadedDataType === 'customer'"
                                prepend-icon="mdi-pencil"
                                :title="t('CustomerVendorSearchView.buttons.edit')"
                                :to="{name: 'customer-edit', params: { id: item.id }}"
                            ></v-list-item>
                            <v-list-item
                                prepend-icon="mdi-email-fast"
                                :title="t('CustomerVendorSearchView.buttons.brevo_marketing_mail')"
                                @click="$emit('open-brevo-dialog', item.id)"
                            ></v-list-item>
                        </v-list>
                    </v-menu>
                </template>
            </v-data-table-server>
    </section-card>
</template>

<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { formatDate, formatDateTime } from '@/core/utils/dateFormatter.js';
import SectionCard from '@/core/components/layout/section-card.vue';

const { t, locale } = useI18n();

/**
 * Props Definition
 */
const props = defineProps({
    searchResults: {
        type: Array,
        default: () => []
    },
    totalResults: {
        type: Number,
        default: 0
    },
    itemsPerPage: {
        type: Number,
        default: 10
    },
    page: {
        type: Number,
        default: 1
    },
    loading: {
        type: Boolean,
        default: false
    },
    loadedDataType: {
        type: String,
        required: true
    },
    selected: {
        type: Array,
        default: () => []
    }
});

/**
 * Emits Definition
 */
const emit = defineEmits(['update:selected', 'update:options', 'row-click', 'refresh', 'open-brevo-dialog']);

/**
 * Berechnet die Spaltenüberschriften basierend auf dem geladenen Datentyp
 */
const headers = computed(() => {
    if (props.loadedDataType === 'customer' || props.loadedDataType === 'vendor') {
        return [
            {
                title: props.loadedDataType === 'customer'
                    ? t('CustomerVendorSearchView.fields.customer_number')
                    : t('CustomerVendorSearchView.fields.vendor_number'),
                key: 'cv_number',
                sortable: true
            },
            { title: t('CustomerVendorSearchView.fields.greeting'), key: 'greeting', sortable: true },
            { title: t('CustomerVendorSearchView.fields.name'), key: 'name', sortable: true },
            { title: t('CustomerVendorSearchView.fields.mail'), key: 'email', sortable: true },
            { title: t('CustomerVendorSearchView.fields.phone'), key: 'phone', sortable: true },
            { title: t('CustomerVendorSearchView.fields.street'), key: 'street', sortable: true },
            { title: t('CustomerVendorSearchView.fields.zipcode'), key: 'zipcode', sortable: true },
            { title: t('CustomerVendorSearchView.fields.city'), key: 'city', sortable: true },
            { title: t('CustomerVendorSearchView.fields.created_at'), key: 'itime', sortable: true },
            { title: t('CustomerVendorSearchView.fields.updated_at'), key: 'mtime', sortable: true },
            { title: '', key: 'menu', align: 'end' },
        ];
    }

    if (props.loadedDataType === 'contacts') {
        return [
            { title: t('CustomerVendorSearchView.fields.type'), key: 'cv_type', sortable: true },
            { title: t('CustomerVendorSearchView.fields.number'), key: 'cv_number', sortable: true },
            { title: t('CustomerVendorSearchView.fields.name'), key: 'cv_name', sortable: true },
            { title: t('CustomerVendorSearchView.fields.greeting'), key: 'cp_title', sortable: true },
            { title: t('CustomerVendorSearchView.fields.first_name'), key: 'cp_givenname', sortable: true },
            { title: t('CustomerVendorSearchView.fields.last_name'), key: 'cp_name', sortable: true },
            { title: t('CustomerVendorSearchView.fields.mail'), key: 'cp_email', sortable: true },
            { title: t('CustomerVendorSearchView.fields.position_title'), key: 'cp_position', sortable: true },
            { title: t('CustomerVendorSearchView.fields.project'), key: 'cp_project', sortable: true },
            { title: t('CustomerVendorSearchView.fields.department'), key: 'cp_abteilung', sortable: true },
            { title: t('CustomerVendorSearchView.fields.created_at'), key: 'itime', sortable: true },
            { title: t('CustomerVendorSearchView.fields.updated_at'), key: 'mtime', sortable: true },
            { title: '', key: 'menu', align: 'end' },
        ];
    }

    return [];
});

const typeIcon = computed(() => ({
    customer: 'mdi-account-outline',
    vendor: 'mdi-truck-outline',
    contacts: 'mdi-card-account-details-outline'
}[props.loadedDataType] || 'mdi-account-group-outline'));

/**
 * Trefferzahl neben der Überschrift
 */
const countLabel = computed(() => `${Number(props.totalResults).toLocaleString(locale.value)} ${t('SearchView.results_count')}`);

/**
 * Berechnet den Text für leere Suchergebnisse basierend auf dem Datentyp
 */
const noDataText = computed(() => {
    switch (props.loadedDataType) {
        case 'customer': return t('CustomerVendorSearchView.table.text_no_results_customer');
        case 'vendor': return t('CustomerVendorSearchView.table.text_no_results_vendor');
        case 'contacts': return t('CustomerVendorSearchView.table.text_no_results_person');
        default: return t('CustomerVendorSearchView.table.text_no_results_default');
    }
});

/**
 * Handler für Zeilen-Klick Events
 *
 * @param {Event} event - Das Klick-Event
 * @param {Object} row - Die angeklickte Zeile
 */
const handleRowClick = (event, row) => {
    emit('row-click', event, row);
};
</script>

<style scoped>
.results-muted {
    color: var(--oserp-text-muted);
}
.zebra-table :deep(tbody tr:nth-child(odd)) {
    background-color: rgba(var(--v-theme-on-surface), 0.03);
}
.zebra-table :deep(tbody tr:hover) {
    background-color: rgba(var(--v-theme-primary), 0.08) !important;
}
.zebra-table :deep(tbody tr) {
    cursor: pointer;
}
.zebra-table :deep(thead th) {
    white-space: nowrap;
}
/* Viele Spalten: engere Zellen, damit die Liste bei 1366 px ohne Querrollen auskommt */
.zebra-table :deep(th),
.zebra-table :deep(td) {
    padding-inline: calc(var(--oserp-gap) / 2) !important;
}
.zebra-table :deep(th),
.zebra-table :deep(td) {
    font-size: 0.8125rem;
}
</style>
