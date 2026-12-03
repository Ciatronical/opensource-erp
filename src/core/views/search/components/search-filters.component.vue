<!-- src/modules/customer_vendor/views/components/search-filters.component.vue -->
<template>
    <div class="search-type">
        <div class="search-type__bar">
            <!-- Was wird gesucht: Kunden, Lieferanten oder Personen. Symbole im Inhalt statt als
                 prepend-icon — der Tablet-Modus (style.css) blendet sonst die Beschriftung aus -->
            <v-btn-toggle
                :model-value="typeFilter"
                @update:model-value="handleTypeChange"
                mandatory
                divided
                density="compact"
                variant="outlined"
                color="primary"
                class="search-type__toggle"
            >
                <v-btn value="customer" class="text-none">
                    <v-icon start>mdi-account-outline</v-icon>
                    {{ t('CustomerVendorSearchView.fields.radio_customer') }}
                </v-btn>
                <v-btn value="vendor" class="text-none">
                    <v-icon start>mdi-truck-outline</v-icon>
                    {{ t('CustomerVendorSearchView.fields.radio_vendor') }}
                </v-btn>
                <v-btn value="contacts" class="text-none">
                    <v-icon start>mdi-card-account-details-outline</v-icon>
                    {{ t('CustomerVendorSearchView.fields.radio_person') }}
                </v-btn>
            </v-btn-toggle>

            <div class="search-type__tools">
                <slot />
                <v-btn
                    :variant="useSqlQuery ? 'tonal' : 'text'"
                    :color="useSqlQuery ? 'primary' : undefined"
                    size="small"
                    prepend-icon="mdi-database-search-outline"
                    :aria-pressed="useSqlQuery"
                    :title="t('CustomerVendorSearchView.fields.switch_sql_query')"
                    @click="handleSqlQueryChange(!useSqlQuery)"
                >
                    {{ t('CustomerVendorSearchView.fields.switch_sql_query') }}
                </v-btn>
            </div>
        </div>

        <div v-show="useSqlQuery" class="search-type__sql">
            <v-text-field
                ref="sqlQueryInput"
                :model-value="sqlQuery"
                @update:model-value="$emit('update:sqlQuery', $event)"
                @keydown.enter="$emit('search')"
                variant="outlined"
                density="compact"
                hide-details
                clearable
                prepend-inner-icon="mdi-database-search-outline"
                class="search-type__sql-field"
                :label="t('CustomerVendorSearchView.fields.sql_query')"
                :prefix="'SELECT * FROM '+typeFilter+' WHERE '"
            ></v-text-field>
            <div class="search-type__sql-actions">
                <slot name="sql-actions" />
            </div>
        </div>
    </div>
</template>

<script setup>
import { ref, nextTick } from 'vue';
import { useI18n } from 'vue-i18n';

const { t } = useI18n();

// Props
const props = defineProps({
    typeFilter: {
        type: String,
        required: true
    },
    useSqlQuery: {
        type: Boolean,
        required: true
    },
    sqlQuery: {
        type: String,
        required: true
    }
});

// Emits
const emit = defineEmits(['update:typeFilter', 'update:useSqlQuery', 'update:sqlQuery', 'search']);

// Ref für das Input-Feld
const sqlQueryInput = ref(null);

/**
 * Fokus-Funktion
 *
 * OPTIMIERT: Nur noch 1x nextTick statt 2x
 */
const setFocus = async () => {
    await nextTick();

    if (sqlQueryInput.value) {
        const nativeInput = sqlQueryInput.value.$el?.querySelector('input');
        if (nativeInput) {
            nativeInput.focus();
        }
    }
};

/**
 * Handler für Type-Änderung
 *
 * OPTIMIERT: Reduzierte Verzögerung von 100ms auf 50ms
 */
const handleTypeChange = (value) => {
    emit('update:typeFilter', value);

    // Wenn SQL-Query aktiv ist, fokussiere nach Type-Änderung
    if (props.useSqlQuery) {
        setTimeout(setFocus, 50);
    }
};

/**
 * Handler für SQL-Query Switch
 *
 * OPTIMIERT: Reduzierte Verzögerung von 100ms auf 50ms
 */
const handleSqlQueryChange = (value) => {
    emit('update:useSqlQuery', !!value);

    // Wenn SQL-Query aktiviert wird, fokussiere
    if (value) {
        setTimeout(setFocus, 50);
    }
};
</script>

<style scoped>
.search-type__bar {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: var(--oserp-gap-sm) var(--oserp-gap);
    margin-bottom: var(--oserp-gap);
}
.search-type__toggle {
    max-width: 100%;
}
/* Handy: die drei Typen teilen sich die volle Breite, nichts wird abgeschnitten */
@media (max-width: 599px) {
    .search-type__toggle {
        width: 100%;
    }
    .search-type__toggle :deep(.v-btn) {
        flex: 1 1 0;
        min-width: 0;
        padding-inline: var(--oserp-gap-xs);
        letter-spacing: 0;
    }
    .search-type__toggle :deep(.v-icon) {
        display: none;
    }
}
.search-type__tools {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: var(--oserp-gap-xs);
    margin-left: auto;
}
.search-type__sql {
    padding: var(--oserp-gap);
    border: 1px solid var(--oserp-border-soft);
    border-radius: var(--oserp-radius);
    background: var(--oserp-primary-faint);
}
.search-type__sql-field {
    background: var(--oserp-surface);
    border-radius: var(--oserp-radius-sm);
}
.search-type__sql-field :deep(input),
.search-type__sql-field :deep(.v-text-field__prefix) {
    font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
    font-size: 0.875rem;
}
.search-type__sql-actions {
    display: flex;
    flex-wrap: wrap;
    gap: var(--oserp-gap-sm);
    margin-top: var(--oserp-gap);
}
</style>
