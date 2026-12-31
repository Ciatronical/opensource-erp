<!-- src/core/views/config/tabs/add.tab.vue -->
<!-- Grundlagen für Belege und Buchungen: Buchungsgruppen, Steuerzonen, Steuern, Bankkonten -->

<template>
    <div class="add-tab">
        <section-card
            data-panel="buchungsgruppen"
            :title="t('add_fields.buchungsgruppen.title')"
            :subtitle="String(sortableBuchungsgruppen.length)"
            icon="mdi-file-document-multiple-outline"
            plain
        >
            <template #actions>
                <v-btn color="primary" variant="tonal" size="small" prepend-icon="mdi-plus" @click="createBuchungsgruppe">
                    {{ t('add_fields.buchungsgruppen.create_new') }}
                </v-btn>
            </template>
            <p class="add-tab__help">{{ t('add_fields.buchungsgruppen.description') }}</p>
            <VueDraggable v-model="sortableBuchungsgruppen" handle=".drag-handle" @end="saveBuchungsgruppeOrder">
                <div
                    v-for="item in sortableBuchungsgruppen"
                    :key="item.id"
                    class="add-tab__row"
                    role="button"
                    tabindex="0"
                    @click="editBuchungsgruppe(item)"
                    @keydown.enter.self="editBuchungsgruppe(item)"
                >
                    <v-icon class="drag-handle" size="small">mdi-drag</v-icon>
                    <div class="add-tab__text">
                        <div>{{ item.description }}</div>
                    </div>
                    <v-icon size="small" class="add-tab__edit">mdi-pencil-outline</v-icon>
                </div>
            </VueDraggable>
        </section-card>

        <section-card
            data-panel="taxzones"
            :title="t('add_fields.taxzones.title')"
            :subtitle="String(sortableTaxzones.length)"
            icon="mdi-earth"
            plain
        >
            <template #actions>
                <v-btn color="primary" variant="tonal" size="small" prepend-icon="mdi-plus" @click="createTaxzone">
                    {{ t('add_fields.taxzones.create_new') }}
                </v-btn>
            </template>
            <p class="add-tab__help">{{ t('add_fields.taxzones.description') }}</p>
            <VueDraggable v-model="sortableTaxzones" handle=".drag-handle" @end="saveTaxzoneOrder">
                <div
                    v-for="item in sortableTaxzones"
                    :key="item.id"
                    class="add-tab__row"
                    role="button"
                    tabindex="0"
                    @click="editTaxzone(item)"
                    @keydown.enter.self="editTaxzone(item)"
                >
                    <v-icon class="drag-handle" size="small">mdi-drag</v-icon>
                    <div class="add-tab__text">
                        <div>{{ item.description }}</div>
                        <div v-if="item.obsolete" class="add-tab__sub">{{ t('add_fields.obsolete') }}</div>
                    </div>
                    <v-icon size="small" class="add-tab__edit">mdi-pencil-outline</v-icon>
                </div>
            </VueDraggable>
        </section-card>

        <section-card data-panel="taxes" :title="t('add_fields.taxes.title')" :subtitle="String(taxesList.length)" icon="mdi-percent-outline" plain>
            <template #actions>
                <v-btn color="primary" variant="tonal" size="small" prepend-icon="mdi-plus" @click="createTax">
                    {{ t('add_fields.taxes.create_new') }}
                </v-btn>
            </template>
            <p class="add-tab__help">{{ t('add_fields.taxes.description') }}</p>
            <v-table density="compact" hover>
                <thead>
                    <tr>
                        <th>{{ t('tax.taxkey') }}</th>
                        <th>{{ t('tax.taxdescription') }}</th>
                        <th class="text-end">{{ t('tax.rate') }}</th>
                        <th>{{ t('tax.chart_auto') }}</th>
                        <th class="text-center">{{ t('tax.used') }}</th>
                    </tr>
                </thead>
                <tbody>
                    <tr v-for="item in taxesList" :key="item.id" class="add-tab__tax" @click="editTax(item)">
                        <td>{{ item.taxkey }}</td>
                        <td>{{ item.taxdescription }}</td>
                        <td class="text-end">{{ formatRate(item.rate) }}</td>
                        <td>{{ getChartByIdFromStore(item.chart_id)?.accno || '' }}</td>
                        <td class="text-center">
                            <v-icon v-if="item.used" size="small" color="success">mdi-check</v-icon>
                        </td>
                    </tr>
                </tbody>
            </v-table>
        </section-card>

        <section-card
            data-panel="bank_accounts"
            :title="t('add_fields.bank_accounts.title')"
            :subtitle="String(sortableBankAccounts.length)"
            icon="mdi-bank-outline"
            plain
        >
            <template #actions>
                <v-btn color="primary" variant="tonal" size="small" prepend-icon="mdi-plus" @click="createBankAccount">
                    {{ t('add_fields.bank_accounts.create_new') }}
                </v-btn>
            </template>
            <p class="add-tab__help">{{ t('add_fields.bank_accounts.description') }}</p>
            <VueDraggable v-model="sortableBankAccounts" handle=".drag-handle" @end="saveBankAccountsOrder">
                <div
                    v-for="item in sortableBankAccounts"
                    :key="item.id"
                    class="add-tab__row"
                    role="button"
                    tabindex="0"
                    @click="editBankAccount(item)"
                    @keydown.enter.self="editBankAccount(item)"
                >
                    <v-icon class="drag-handle" size="small">mdi-drag</v-icon>
                    <div class="add-tab__text">
                        <div>{{ item.name }}</div>
                        <div v-if="item.iban" class="add-tab__sub">{{ item.iban }}</div>
                    </div>
                    <v-icon size="small" class="add-tab__edit">mdi-pencil-outline</v-icon>
                </div>
            </VueDraggable>
        </section-card>

        <!-- Edit Dialog (wird für alle Typen verwendet) -->
        <v-dialog
            v-model="editDialog"
            max-width="800px"
            persistent
        >
            <v-card>
                <v-card-title class="d-flex align-center">
                    <v-icon class="me-2">{{ currentEditIcon }}</v-icon>
                    {{ currentEditTitle }}
                    <v-spacer />
                    <v-btn icon="mdi-close" size="x-small" variant="text" @click="cancelEdit" />
                </v-card-title>

                <v-card-text>
                    <!-- Der Inhalt wird dynamisch geladen basierend auf editType -->
                    <component
                        :is="currentEditComponent"
                        v-if="currentEditComponent"
                        :item="editingItem"
                        @save="saveItem"
                        @cancel="cancelEdit"
                        @delete="deleteItem"
                    />
                </v-card-text>
            </v-card>
        </v-dialog>

        <!-- Snackbar für Feedback -->
        <v-snackbar
            v-model="snackbar.show"
            :color="snackbar.color"
            :timeout="3000"
            location="top"
        >
            {{ snackbar.message }}
            <template v-slot:actions>
                <v-btn
                    variant="text"
                    @click="snackbar.show = false"
                >
                    Schließen
                </v-btn>
            </template>
        </v-snackbar>
    </div>
</template>

<script setup>
import { ref, computed, watch, onMounted } from 'vue';
import SectionCard from '@/core/components/layout/section-card.vue';
import { useI18n } from 'vue-i18n';
import { oserpStore } from '@/core/stores/oserp.store.js';
import BuchungsgruppeEdit from './edit/buchungsgruppe-edit.vue';
import TaxzoneEdit from './edit/taxzone-edit.vue';
import TaxEdit from './edit/tax-edit.vue';
import BankAccountEdit from './edit/bank-account-edit.vue';
import { VueDraggable } from 'vue-draggable-plus';

const { t, locale } = useI18n();
const store = oserpStore();

/** Steuersatz in der Sprache des Benutzers, z. B. 19 % */
const formatRate = rate => Number(rate).toLocaleString(locale.value, { style: 'percent', maximumFractionDigits: 2 });

// Edit Dialog State
const editDialog = ref(false);
const editType = ref(null);
const editingItem = ref(null);

// Snackbar für Feedback
const snackbar = ref({
    show: false,
    message: '',
    color: 'success'
});

// Listen aus Store
const buchungsgruppenList = computed(() => store.session?.company_config?.buchungsgruppen || []);
const taxzonesList = computed(() => store.session?.company_config?.tax_zones || []);
const taxesList = computed(() => {
    const taxes = store.session?.company_config?.tax || [];
    return [...taxes].sort((a, b) => (a.taxkey || 0) - (b.taxkey || 0));
});
const bankAccountsList = computed(() => store.session?.company_config?.bank_accounts || []);

// Sortierbare Buchungsgruppen (nach sortkey sortiert)
const sortableBuchungsgruppen = ref([]);

// Sortierbare Steuerzonen (nach sortkey sortiert)
const sortableTaxzones = ref([]);

// Sortierbare Bankkonten (nach sortkey sortiert)
const sortableBankAccounts = ref([]);

// Initialisiere sortableBuchungsgruppen wenn buchungsgruppenList sich ändert
watch(buchungsgruppenList, (newList) => {
    sortableBuchungsgruppen.value = [...newList].sort((a, b) => (a.sortkey || 0) - (b.sortkey || 0));
}, { immediate: true });

// Initialisiere sortableTaxzones wenn taxzonesList sich ändert
watch(taxzonesList, (newList) => {
    sortableTaxzones.value = [...newList].sort((a, b) => (a.sortkey || 0) - (b.sortkey || 0));
}, { immediate: true });

// Initialisiere sortableBankAccounts wenn bankAccountsList sich ändert
watch(bankAccountsList, (newList) => {
    sortableBankAccounts.value = [...newList].sort((a, b) => (a.sortkey || 0) - (b.sortkey || 0));
}, { immediate: true });

// Dialog Properties
const currentEditIcon = computed(() => {
    const icons = {
        'buchungsgruppe': 'mdi-file-document-multiple',
        'taxzone': 'mdi-earth',
        'tax': 'mdi-percent',
        'bank_account': 'mdi-bank'
    };
    return icons[editType.value] || 'mdi-pencil';
});

const currentEditTitle = computed(() => {
    if (!editType.value) return '';
    const key = editingItem.value?.id
        ? `${editType.value}.edit_title`
        : `${editType.value}.create_title`;
    return t(key);
});

const currentEditComponent = computed(() => {
    const components = {
        'buchungsgruppe': BuchungsgruppeEdit,
        'taxzone': TaxzoneEdit,
        'tax': TaxEdit,
        'bank_account': BankAccountEdit
    };
    return components[editType.value] || null;
});

// === Buchungsgruppen Actions ===
function createBuchungsgruppe() {
    editType.value = 'buchungsgruppe';
    editingItem.value = {
        description: '',
        inventory_accno_id: null,
        obsolete: false
    };


    editDialog.value = true;
}

function editBuchungsgruppe(item) {
    editType.value = 'buchungsgruppe';
    editingItem.value = { ...item };


    editDialog.value = true;
}

// === Steuerzonen Actions ===
function createTaxzone() {
    editType.value = 'taxzone';
    editingItem.value = {
        description: '',
        obsolete: false
    };
    editDialog.value = true;
}

function editTaxzone(item) {
    editType.value = 'taxzone';
    editingItem.value = { ...item };
    editDialog.value = true;
}

// === Steuern Actions ===
function createTax() {
    editType.value = 'tax';
    editingItem.value = {
        taxdescription: '',
        rate: 0,
        taxkey: null,
        chart_id: null
    };
    editDialog.value = true;
}

function editTax(item) {
    editType.value = 'tax';
    editingItem.value = { ...item };
    editDialog.value = true;
}

// === Bankkonten Actions ===
function createBankAccount() {
    editType.value = 'bank_account';
    editingItem.value = {
        description: '',
        iban: '',
        bic: '',
        bank: '',
        chart_id: null,
        obsolete: false
    };
    editDialog.value = true;
}

function editBankAccount(item) {
    editType.value = 'bank_account';
    editingItem.value = { ...item };
    editDialog.value = true;
}

// Ohne geöffneten Kunden liefert die Anmeldung nur eine schlanke Firmenkonfiguration
// (ohne Kontenplan, Buchungsgruppen, Steuern). Dann hier nachladen, sonst bleiben
// die Listen und die Kontenauswahl in den Dialogen leer.
onMounted(async () => {
    if (!store.session?.company_config?.chart) {
        try {
            await store.loadCompanyConfig();
        } catch (error) {
            console.error('Firmenkonfiguration laden fehlgeschlagen:', error);
        }
    }
});

// === Dialog Actions ===
// Fehlercodes des Servers, für die es einen Text in der Sprache des Benutzers gibt
const saveErrorTexts = {
    BUCHUNGSGRUPPE_DESCRIPTION_REQUIRED: 'buchungsgruppe.description_required',
    BUCHUNGSGRUPPE_INVENTORY_REQUIRED: 'buchungsgruppe.inventory_required',
    BUCHUNGSGRUPPE_ACCOUNTS_INCOMPLETE: 'buchungsgruppe.accounts_incomplete',
    BUCHUNGSGRUPPE_ACCOUNTS_REQUIRED: 'buchungsgruppe.accounts_incomplete'
};
async function saveItem(updatedItem) {
    try {
        let response;

        if (editType.value === 'buchungsgruppe') {
            response = await store.saveBuchungsgruppe(updatedItem);
        } else if (editType.value === 'taxzone') {
            response = await store.saveTaxzone(updatedItem);
        } else if (editType.value === 'tax') {
            response = await store.saveTax(updatedItem);
        } else if (editType.value === 'bank_account') {
            response = await store.saveBankAccount(updatedItem);
        }

        if (response && response.success) {
            editDialog.value = false;
            snackbar.value = {
                show: true,
                message: editType.value === 'buchungsgruppe'
                    ? 'Buchungsgruppe gespeichert'
                    : editType.value === 'taxzone'
                    ? 'Steuerzone gespeichert'
                    : editType.value === 'tax'
                    ? 'Steuer gespeichert'
                    : 'Bankkonto gespeichert',
                color: 'success'
            };
        }
    } catch (error) {
        console.error('❌ Fehler:', error);
        snackbar.value = {
            show: true,
            message: saveErrorTexts[error.code] ? t(saveErrorTexts[error.code]) : (error.message || 'Fehler beim Speichern'),
            color: 'error'
        };
    }
}

function cancelEdit() {
    editDialog.value = false;
    editingItem.value = null;
}

async function deleteItem(item) {
    try {
        let response;

        if (editType.value === 'buchungsgruppe') {
            response = await store.deleteBuchungsgruppe(item.id);
        } else if (editType.value === 'taxzone') {
            response = await store.deleteTaxzone(item.id);
        } else if (editType.value === 'tax') {
            response = await store.deleteTax(item.id);
        } else if (editType.value === 'bank_account') {
            response = await store.deleteBankAccount(item.id);
        }

        if (response && response.success) {
            editDialog.value = false;
            snackbar.value = {
                show: true,
                message: editType.value === 'buchungsgruppe'
                    ? 'Buchungsgruppe gelöscht'
                    : editType.value === 'taxzone'
                    ? 'Steuerzone gelöscht'
                    : editType.value === 'tax'
                    ? 'Steuer gelöscht'
                    : 'Bankkonto gelöscht',
                color: 'success'
            };
        }
    } catch (error) {
        console.error('❌ Fehler:', error);
        snackbar.value = {
            show: true,
            message: error.message || 'Fehler beim Löschen',
            color: 'error'
        };
    }
}

/**
 * Speichert die neue Sortierung der Steuerzonen
 */
async function saveTaxzoneOrder() {
    try {
        // Erstelle Array mit IDs in neuer Reihenfolge
        const taxzoneIds = sortableTaxzones.value.map(tz => tz.id);

        const response = await store.reorderTaxzones(taxzoneIds);

        if (response && response.success) {
            snackbar.value = {
                show: true,
                message: 'Reihenfolge gespeichert',
                color: 'success'
            };
        }
    } catch (error) {
        console.error('❌ Fehler beim Sortieren:', error);
        snackbar.value = {
            show: true,
            message: 'Fehler beim Speichern der Reihenfolge',
            color: 'error'
        };
    }
}

/**
 * Speichert die neue Sortierung der Bankkonten
 */
async function saveBankAccountsOrder() {
    const bankAccountIds = sortableBankAccounts.value.map(ba => ba.id);

    try {
        await store.reorderBankAccounts(bankAccountIds);
    } catch (error) {
        console.error('❌ Fehler beim Speichern der Reihenfolge:', error);
    }
}

/**
 * Holt ein Konto aus dem Store anhand der ID
 */
function getChartByIdFromStore(chartId) {
    if (!chartId) return null;
    const chart = store.session?.company_config?.chart || [];
    return chart.find(c => c.id === chartId);
}

/**
 * Speichert die neue Sortierung der Buchungsgruppen
 */
async function saveBuchungsgruppeOrder() {
    try {
        const buchungsgruppeIds = sortableBuchungsgruppen.value.map(bg => bg.id);

        const response = await store.reorderBuchungsgruppen(buchungsgruppeIds);

        if (response && response.success) {
            snackbar.value = {
                show: true,
                message: 'Reihenfolge gespeichert',
                color: 'success'
            };
        }
    } catch (error) {
        console.error('❌ Fehler beim Sortieren:', error);
        snackbar.value = {
            show: true,
            message: 'Fehler beim Speichern der Reihenfolge',
            color: 'error'
        };
    }
}
</script>

<style scoped>
.add-tab {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-xl);
}

.add-tab > [data-panel] {
    scroll-margin-top: calc(var(--v-layout-top, 0px) + 184px);
}

.add-tab__help {
    margin: 0;
    padding: var(--oserp-gap) var(--oserp-gap-lg);
    font-size: 0.875rem;
    color: var(--oserp-text-muted);
}

.add-tab__row {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap-sm) var(--oserp-gap-lg);
    border-top: 1px solid var(--oserp-border-soft);
    cursor: pointer;
}

.add-tab__row:hover,
.add-tab__row:focus-visible {
    background: var(--oserp-primary-faint);
}

.add-tab__row .drag-handle {
    color: var(--oserp-text-muted);
    cursor: grab;
}

.add-tab__text {
    flex: 1 1 auto;
    min-width: 0;
}

.add-tab__sub {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.add-tab__edit {
    color: var(--oserp-text-muted);
}

.add-tab__tax {
    cursor: pointer;
}
</style>
