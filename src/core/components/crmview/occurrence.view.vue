<!-- src/core/components/crmview/occurrence.view.vue -->

<template>
    <v-sheet elevation="0">
        <v-tabs v-model="occurrenceTab" color="primary" density="compact" show-arrows>
            <v-tab value="offers">
                <span class="d-none d-sm-inline">{{ labelOffers }}</span>
                <v-btn icon size="x-small" variant="text" class="ms-1" @click.stop="createNew('quotation-new')">
                    <v-icon size="small">mdi-plus</v-icon>
                </v-btn>
            </v-tab>
            <v-tab value="orders">
                <span class="d-none d-sm-inline">{{ labelOrders }}</span>
                <v-btn icon size="x-small" variant="text" class="ms-1" @click.stop="createNew('order-new')">
                    <v-icon size="small">mdi-plus</v-icon>
                </v-btn>
            </v-tab>
            <v-tab value="delivery_orders">
                <span class="d-none d-sm-inline">{{ labelDeliveryOrders }}</span>
                <v-btn icon size="x-small" variant="text" class="ms-1" @click.stop="createNew('delivery-order-new')">
                    <v-icon size="small">mdi-plus</v-icon>
                </v-btn>
            </v-tab>
            <v-tab value="invoices">
                <span class="d-none d-sm-inline">{{ labelInvoices }}</span>
                <v-btn icon size="x-small" variant="text" class="ms-1" @click.stop="createNew('invoice-new')">
                    <v-icon size="small">mdi-plus</v-icon>
                </v-btn>
            </v-tab>
            <v-tab value="reclamations">
                <span class="d-none d-sm-inline">{{ labelReclamations }}</span>
            </v-tab>
        </v-tabs>
        <v-divider></v-divider>

        <!-- Aktionsleiste fuer ausgewaehlte Belege -->
        <v-expand-transition>
            <div v-if="activeSelection.length > 0" class="d-flex flex-wrap align-center ga-2 px-3 py-2 selection-bar">
                <v-icon size="small" color="primary">mdi-checkbox-multiple-marked-outline</v-icon>
                <span class="text-body-2 font-weight-medium">
                    {{ t('CrmView.nSelected', { n: activeSelection.length }) }}
                </span>
                <v-spacer />
                <v-btn
                    v-if="canPrintActiveTab"
                    size="small"
                    variant="tonal"
                    color="primary"
                    prepend-icon="mdi-printer"
                    @click="openPrintDialog"
                >
                    {{ t('CrmView.print') }}
                </v-btn>
                <!-- Alle ausgewählten Belege als PDF-Anhänge in einer E-Mail -->
                <v-btn
                    v-if="canPrintActiveTab"
                    size="small"
                    variant="tonal"
                    color="primary"
                    prepend-icon="mdi-email-send"
                    @click="openEmailDialog"
                >
                    {{ t('CrmView.docsEmailSend') }}
                </v-btn>
                <v-btn
                    size="small"
                    variant="tonal"
                    prepend-icon="mdi-microsoft-excel"
                    @click="exportSelected"
                >
                    {{ t('CrmView.export') }}
                </v-btn>
                <v-btn
                    size="small"
                    variant="text"
                    icon="mdi-close"
                    :title="t('CrmView.deselectAll')"
                    @click="clearActiveSelection"
                />
            </div>
        </v-expand-transition>

        <v-tabs-window v-model="occurrenceTab">
            <v-tabs-window-item value="offers">
                <v-data-table
                    v-model="selection.offers"
                    :headers="offersHeaders"
                    :items="offers"
                    :search="searchText"
                    show-select
                    return-object
                    density="compact"
                    :items-per-page="10"
                    :no-data-text="noOffersText"
                    hover
                    @click:row="(event, { item }) => navigateTo('faktura-quotation-view', item.id)"
                    class="cursor-pointer zebra-table"
                >
                    <!-- Beschreibung nimmt den Restplatz, höchstens zwei Zeilen, voller Text als Tooltip -->
                    <template #item.description="{ value }">
                        <div class="desc-clamp" :title="value">{{ value }}</div>
                    </template>
                    <!-- Status: was aus dem Angebot wurde, dahinter der Versand -->
                    <template #item.status="{ item }">
                        <div class="status-cell">
                            <v-chip
                                v-if="item.state === 'ordered'"
                                size="x-small"
                                variant="tonal"
                                color="success"
                                prepend-icon="mdi-clipboard-check-outline"
                                :title="t('CrmView.openOrder', { number: item.follow_order.number })"
                                @click.stop="navigateTo('faktura-order-view', item.follow_order.id)"
                            >
                                {{ item.follow_order.number }}
                            </v-chip>
                            <v-chip
                                v-else-if="item.state === 'invoiced'"
                                size="x-small"
                                variant="tonal"
                                color="success"
                                prepend-icon="mdi-file-document-check-outline"
                                :title="t('CrmView.openInvoice', { number: invoiceOf(item).number })"
                                @click.stop="openInvoice(invoiceOf(item))"
                            >
                                {{ invoiceOf(item).number }}
                            </v-chip>
                            <v-chip v-else-if="item.state === 'closed'" size="x-small" variant="tonal" color="grey">
                                {{ t('CrmView.statusClosed') }}
                            </v-chip>
                            <v-chip
                                v-else-if="item.state === 'expired'"
                                size="x-small"
                                variant="tonal"
                                color="warning"
                                prepend-icon="mdi-timer-sand-complete"
                                :title="t('CrmView.validUntil', { date: item.valid_until })"
                            >
                                {{ t('CrmView.statusExpired') }}
                            </v-chip>
                            <v-chip
                                v-else
                                size="x-small"
                                variant="tonal"
                                color="info"
                                :title="item.valid_until ? t('CrmView.validUntil', { date: item.valid_until }) : undefined"
                            >
                                {{ t('CrmView.statusOpen') }}
                            </v-chip>
                            <occurrence-sent :sent="item.sent" :show-unsent="!isVendor && item.state === 'open'" />
                        </div>
                    </template>
                    <template #item.amount="{ item }">
                        {{ formatNumber(item.amount, locale, 2) }} {{ item.currency }}
                    </template>
                </v-data-table>
            </v-tabs-window-item>
            <v-tabs-window-item value="orders">
                <!-- Aufträge ohne Rechnung: Anzahl auf einen Blick, Klick filtert darauf -->
                <div v-if="ordersUninvoiced > 0 || ordersWithoutInvoiceOnly" class="d-flex align-center px-3 pt-2">
                    <v-chip
                        size="small"
                        color="warning"
                        :variant="ordersWithoutInvoiceOnly ? 'flat' : 'tonal'"
                        :prepend-icon="ordersWithoutInvoiceOnly ? 'mdi-filter-check' : 'mdi-file-document-alert-outline'"
                        :title="t('CrmView.withoutInvoiceHint')"
                        @click="ordersWithoutInvoiceOnly = !ordersWithoutInvoiceOnly"
                    >
                        {{ t('CrmView.withoutInvoice', { n: ordersUninvoiced }) }}
                    </v-chip>
                </div>
                <v-data-table
                    v-model="selection.orders"
                    :headers="ordersHeaders"
                    :items="ordersShown"
                    :search="searchText"
                    show-select
                    return-object
                    density="compact"
                    :items-per-page="10"
                    :no-data-text="noOrdersText"
                    hover
                    @click:row="(event, { item }) => navigateTo('faktura-order-view', item.id)"
                    class="cursor-pointer zebra-table"
                >
                    <!-- Beschreibung nimmt den Restplatz, höchstens zwei Zeilen, voller Text als Tooltip -->
                    <template #item.description="{ value }">
                        <div class="desc-clamp" :title="value">{{ value }}</div>
                    </template>
                    <!-- Kopf nur als Symbol: spart in der halben Kartenbreite die Spaltenbreite -->
                    <template #header.record_type>
                        <v-icon size="small" :title="t('CrmView.confirmed')">mdi-check-decagram-outline</v-icon>
                    </template>
                    <template #item.record_type="{ item }">
                        <v-icon v-if="item.record_type === 'sales_order'" color="success" size="small" :title="t('CrmView.confirmed')">
                            mdi-check-circle
                        </v-icon>
                        <!-- Die KI hat in Anruf/WhatsApp/E-Mail eine Zusage oder Absage erkannt -->
                        <v-icon v-else-if="item.record_type === 'sales_order_intake' && item.confirmation_suggestions > 0" color="info" size="small" :title="t('CrmView.confirmationSuggested')">
                            mdi-message-question-outline
                        </v-icon>
                        <v-icon v-else-if="item.record_type === 'sales_order_intake'" color="grey" size="small" :title="t('CrmView.notConfirmed')">
                            mdi-clock-outline
                        </v-icon>
                    </template>
                    <!-- Status: Rechnung aus dem Auftrag (Klick öffnet sie), dahinter der Versand -->
                    <template #item.invoice="{ item }">
                      <div class="status-cell">
                        <v-chip
                            v-if="invoiceState(item) === 'invoiced'"
                            size="x-small"
                            variant="tonal"
                            color="success"
                            prepend-icon="mdi-file-document-check-outline"
                            :title="t('CrmView.openInvoice', { number: invoiceOf(item).number })"
                            @click.stop="openInvoice(invoiceOf(item))"
                        >
                            {{ invoiceOf(item).number }}<span v-if="item.invoice_status.count > 1" class="ms-1">+{{ item.invoice_status.count - 1 }}</span>
                        </v-chip>
                        <v-chip v-else-if="invoiceState(item) === 'storno'" size="x-small" variant="tonal" color="error" prepend-icon="mdi-file-document-remove-outline">
                            {{ t('CrmView.invoiceStorno') }}
                        </v-chip>
                        <span v-else class="text-caption text-medium-emphasis text-no-wrap">{{ t('CrmView.noInvoiceYet') }}</span>
                        <occurrence-sent :sent="item.sent" />
                      </div>
                    </template>
                    <template #item.amount="{ item }">
                        {{ formatNumber(item.amount, locale, 2) }} {{ item.currency }}
                    </template>
                </v-data-table>
            </v-tabs-window-item>
            <v-tabs-window-item value="delivery_orders">
                <v-data-table
                    v-model="selection.delivery_orders"
                    :headers="deliveryOrdersHeaders"
                    :items="deliveryOrders"
                    :search="searchText"
                    show-select
                    return-object
                    density="compact"
                    :items-per-page="10"
                    :no-data-text="noDeliveryOrdersText"
                    hover
                    :row-props="statusRowProps"
                    @click:row="(event, { item }) => navigateTo('faktura-delivery-order-view', item.id)"
                    class="cursor-pointer zebra-table"
                >
                    <!-- Beschreibung nimmt den Restplatz, höchstens zwei Zeilen, voller Text als Tooltip -->
                    <template #item.description="{ value }">
                        <div class="desc-clamp" :title="value">{{ value }}</div>
                    </template>
                    <template #item.status="{ item }">
                        <div class="status-cell">
                            <v-chip v-if="item.closed" color="grey" size="x-small" variant="tonal">{{ t('CrmView.statusClosed') }}</v-chip>
                            <v-chip v-else-if="item.delivered" color="success" size="x-small" variant="tonal">{{ t('CrmView.statusDelivered') }}</v-chip>
                            <v-chip v-else color="warning" size="x-small" variant="tonal">{{ t('CrmView.statusOpen') }}</v-chip>
                            <occurrence-sent :sent="item.sent" />
                        </div>
                    </template>
                </v-data-table>
            </v-tabs-window-item>
            <v-tabs-window-item value="invoices">
                <!-- Offene Posten auf einen Blick, Klick filtert darauf -->
                <div v-if="invoiceFilters.length" class="d-flex flex-wrap align-center ga-2 px-3 pt-2">
                    <v-chip
                        v-for="f in invoiceFilters"
                        :key="f.key"
                        size="small"
                        :color="f.color"
                        :variant="invoiceFilter === f.key ? 'flat' : 'tonal'"
                        :prepend-icon="invoiceFilter === f.key ? 'mdi-filter-check' : f.icon"
                        :title="f.hint"
                        @click="invoiceFilter = invoiceFilter === f.key ? null : f.key"
                    >
                        {{ f.label }}
                    </v-chip>
                </div>
                <v-data-table
                    v-model="selection.invoices"
                    :headers="invoicesHeaders"
                    :items="invoicesShown"
                    :search="searchText"
                    show-select
                    return-object
                    density="compact"
                    :items-per-page="10"
                    :no-data-text="noInvoicesText"
                    hover
                    :row-props="invoiceRowProps"
                    @click:row="(event, { item }) => navigateToInvoice(item)"
                    class="cursor-pointer zebra-table"
                >
                    <!-- Beschreibung nimmt den Restplatz, höchstens zwei Zeilen, voller Text als Tooltip -->
                    <template #item.description="{ value }">
                        <div class="desc-clamp" :title="value">{{ value }}</div>
                    </template>
                    <!-- Status: Art (Storno/Gutschrift), Zahlung, Mahnstufe, dahinter der Versand -->
                    <template #item.status="{ item }">
                        <div class="status-cell">
                            <v-chip v-if="isStorno(item)" color="error" size="x-small" variant="flat">{{ t('CrmView.storno') }}</v-chip>
                            <template v-else>
                                <v-chip v-if="isCreditNote(item)" color="warning" size="x-small" variant="flat">{{ t('CrmView.creditNote') }}</v-chip>
                                <v-chip
                                    size="x-small"
                                    variant="tonal"
                                    :color="paymentMeta(item).color"
                                    :prepend-icon="paymentMeta(item).icon"
                                    :title="paymentTitle(item)"
                                >
                                    {{ t(paymentMeta(item).label) }}
                                </v-chip>
                                <v-chip
                                    v-if="item.dunning_level > 0"
                                    size="x-small"
                                    variant="flat"
                                    color="error"
                                    prepend-icon="mdi-bell-alert-outline"
                                    :title="item.dunning_description || t('CrmView.dunningLevel', { n: item.dunning_level })"
                                >
                                    {{ item.dunning_level }}
                                </v-chip>
                            </template>
                            <occurrence-sent :sent="item.sent" :show-unsent="!isVendor && !isStorno(item)" />
                        </div>
                    </template>
                    <template #item.amount="{ item }">
                        {{ formatNumber(item.amount, locale, 2) }} {{ item.currency }}
                    </template>
                </v-data-table>
            </v-tabs-window-item>
            <v-tabs-window-item value="reclamations">
                <v-data-table
                    v-model="selection.reclamations"
                    :headers="reclamationsHeaders"
                    :items="reclamations"
                    :search="searchText"
                    show-select
                    return-object
                    density="compact"
                    :items-per-page="10"
                    :no-data-text="noReclamationsText"
                    hover
                    :row-props="statusRowProps"
                    class="zebra-table"
                >
                    <!-- Beschreibung nimmt den Restplatz, höchstens zwei Zeilen, voller Text als Tooltip -->
                    <template #item.description="{ value }">
                        <div class="desc-clamp" :title="value">{{ value }}</div>
                    </template>
                    <template #item.status="{ item }">
                        <div class="status-cell">
                            <v-chip v-if="item.closed" color="grey" size="x-small" variant="tonal">{{ t('CrmView.statusClosed') }}</v-chip>
                            <v-chip v-else color="warning" size="x-small" variant="tonal">{{ t('CrmView.statusOpen') }}</v-chip>
                            <occurrence-sent :sent="item.sent" />
                        </div>
                    </template>
                    <template #item.amount="{ item }">
                        {{ formatNumber(item.amount, locale, 2) }} {{ item.currency }}
                    </template>
                </v-data-table>
            </v-tabs-window-item>
        </v-tabs-window>

        <!-- Sammeldruck-Dialog -->
        <v-dialog v-model="printDialog.show" max-width="520">
            <v-card>
                <v-card-title class="d-flex align-center py-3">
                    <v-icon class="me-2" color="primary">mdi-printer</v-icon>
                    {{ t('CrmView.printDialogTitle', { n: printDialog.documents.length }) }}
                </v-card-title>
                <v-divider />
                <v-card-text class="py-4">
                    <div class="d-flex flex-wrap ga-1 mb-4">
                        <v-chip
                            v-for="d in printDialog.documents"
                            :key="d.id"
                            size="x-small"
                            variant="tonal"
                        >
                            {{ d.number }}
                        </v-chip>
                    </div>
                    <v-select
                        v-if="printerList.length > 0"
                        v-model="printDialog.printerId"
                        :items="printerList"
                        item-title="printer_description"
                        item-value="id"
                        :label="t('CrmView.printer')"
                        prepend-inner-icon="mdi-printer-settings"
                        variant="outlined"
                        density="compact"
                        hide-details
                        clearable
                    />
                    <p class="text-caption text-medium-emphasis mt-3 mb-0">
                        {{ t('CrmView.printDialogHint') }}
                    </p>
                </v-card-text>
                <v-divider />
                <v-card-actions class="px-4 py-3">
                    <v-btn variant="text" :disabled="!!printDialog.busy" @click="printDialog.show = false">
                        {{ t('CrmView.cancel') }}
                    </v-btn>
                    <v-spacer />
                    <v-btn
                        variant="tonal"
                        color="error"
                        prepend-icon="mdi-file-pdf-box"
                        :loading="printDialog.busy === 'pdf'"
                        :disabled="!!printDialog.busy"
                        @click="batchOpenPdf"
                    >
                        {{ t('CrmView.showPdf') }}
                    </v-btn>
                    <v-btn
                        variant="flat"
                        color="primary"
                        prepend-icon="mdi-printer"
                        :loading="printDialog.busy === 'printer'"
                        :disabled="!printDialog.printerId || !!printDialog.busy"
                        @click="batchPrintToPrinter"
                    >
                        {{ t('CrmView.sendToPrinter') }}
                    </v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <!-- Sammelversand: ausgewählte Belege als PDF-Anhänge einer E-Mail -->
        <send-email-dialog
            ref="emailDialogRef"
            v-model="emailDialog.show"
            :initial-to="emailDialog.to"
            :initial-cc="emailDialog.cc"
            :initial-bcc="emailDialog.bcc"
            :initial-subject="emailDialog.subject"
            :initial-body="emailDialog.body"
            :attachment-names="emailDialog.documents.map(d => d.filename)"
            @send="sendSelectedByEmail"
            @cancel="emailDialog.show = false"
        >
            <template v-if="printerList.length > 0" #options>
                <!-- Der Drucker bestimmt die Vorlagenvariante (template_code), wie beim Drucken -->
                <v-select
                    v-model="emailDialog.printerId"
                    :items="printerList"
                    item-title="printer_description"
                    item-value="id"
                    :label="t('CrmView.docsEmailTemplate')"
                    :hint="t('CrmView.docsEmailTemplateHint')"
                    persistent-hint
                    prepend-inner-icon="mdi-file-document-outline"
                    variant="outlined"
                    density="compact"
                    clearable
                    class="mb-2"
                />
            </template>
        </send-email-dialog>
    </v-sheet>
</template>

<script setup>
import { ref, computed, watch } from 'vue'
import { useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import axios from 'axios'
import { oserpStore } from '@/core/stores/oserp.store.js'
import { formatNumber } from '@/core/utils/numberFormat.js'
import * as toasts from '@/core/utils/toasts.js'
import OccurrenceSent from './occurrence.sent.component.vue'
import SendEmailDialog from '@/core/views/faktura/dialogs/send.email.dialog.vue'

const props = defineProps({
    // Volltextfilter aus der uebergeordneten "Vorgaenge"-Kopfzeile
    searchText: { type: String, default: '' }
});

const router = useRouter();
const { t, locale } = useI18n();
const oserpData = oserpStore();

const isVendor = computed(() => oserpData.customer_vendor?.profile?.src === 'V');
const lxCarsEnabled = computed(() => oserpData.isLxCars && oserpData.isLxCars());

// Reactive computed properties that update when customer_vendor changes
const offers = computed(() => oserpData.customer_vendor?.offers || []);
const orders = computed(() => oserpData.customer_vendor?.orders || []);

// Rechnungsstatus je Auftrag (invoice_status aus getCustomerVendor: state, count, invoices)
const invoiceState = (item) => item.invoice_status?.state || 'none';
const invoiceOf = (item) => item.invoice_status?.invoices?.[0] || null;
const ordersWithoutInvoiceOnly = ref(false);
const ordersUninvoiced = computed(() => orders.value.filter(o => invoiceState(o) === 'none').length);
const ordersShown = computed(() => ordersWithoutInvoiceOnly.value ? orders.value.filter(o => invoiceState(o) === 'none') : orders.value);
// Beim Wechsel des Kunden den Filter zurücksetzen
watch(orders, () => { ordersWithoutInvoiceOnly.value = false; });
const openInvoice = (inv) => {
    if (inv?.id) router.push({ name: 'faktura-invoice-view', params: { id: inv.id } });
};
const invoices = computed(() => oserpData.customer_vendor?.invoices || []);

// Zahlungsstatus je Rechnung (payment_state aus getCV: paid | overdue | partial | open | storno)
const PAYMENT_META = {
    paid:    { color: 'success', icon: 'mdi-check',              label: 'CrmView.paymentPaid',    rank: 3 },
    partial: { color: 'warning', icon: 'mdi-circle-half-full',   label: 'CrmView.paymentPartial', rank: 1 },
    overdue: { color: 'error',   icon: 'mdi-alert-circle-outline', label: 'CrmView.paymentOverdue', rank: 0 },
    open:    { color: 'info',    icon: 'mdi-clock-outline',      label: 'CrmView.statusOpen',     rank: 2 },
};
// Eine Gutschrift wird ausgezahlt oder verrechnet — „überfällig“ gibt es bei ihr nicht
const paymentState = (item) => (isCreditNote(item) && item.payment_state === 'overdue') ? 'open' : item.payment_state;
const paymentMeta = (item) => PAYMENT_META[paymentState(item)] || PAYMENT_META.open;
const isUnpaid = (item) => ['open', 'partial', 'overdue'].includes(item.payment_state);
const paymentTitle = (item) => {
    if (!isUnpaid(item)) return undefined;
    const parts = [];
    if (paymentState(item) === 'overdue') parts.push(t('CrmView.overdueDays', { n: item.overdue_days }));
    else if (item.duedate) parts.push(t('CrmView.dueOn', { date: item.duedate }));
    parts.push(t('CrmView.openAmount', { amount: `${formatNumber(item.open_amount, locale.value, 2)} ${item.currency || ''}`.trim() }));
    return parts.join(' · ');
};

// Filter-Chips über der Rechnungsliste: offen (mit Summe), überfällig, nicht versendet
const invoiceFilter = ref(null);
const invoiceMatches = {
    unpaid:  (item) => isUnpaid(item),
    overdue: (item) => paymentState(item) === 'overdue',
    unsent:  (item) => !isStorno(item) && !(item.sent?.length),
};
const invoiceFilters = computed(() => {
    const list = invoices.value;
    const unpaid = list.filter(invoiceMatches.unpaid);
    const overdue = list.filter(invoiceMatches.overdue);
    const unsent = isVendor.value ? [] : list.filter(invoiceMatches.unsent);
    const sum = unpaid.reduce((acc, item) => acc + Number(item.open_amount || 0), 0);
    const filters = [];
    if (unpaid.length) filters.push({
        key: 'unpaid', color: 'info', icon: 'mdi-cash-clock',
        label: t('CrmView.filterUnpaid', { n: unpaid.length, amount: `${formatNumber(sum, locale.value, 2)} ${unpaid[0].currency || ''}`.trim() }),
        hint: t('CrmView.filterUnpaidHint'),
    });
    if (overdue.length) filters.push({
        key: 'overdue', color: 'error', icon: 'mdi-alert-circle-outline',
        label: t('CrmView.filterOverdue', { n: overdue.length }),
        hint: t('CrmView.filterOverdueHint'),
    });
    if (unsent.length) filters.push({
        key: 'unsent', color: 'warning', icon: 'mdi-send-clock-outline',
        label: t('CrmView.filterUnsent', { n: unsent.length }),
        hint: t('CrmView.filterUnsentHint'),
    });
    return filters;
});
// Trifft der gewählte Filter nichts mehr (Chip verschwunden), gilt er als aus
const invoicesShown = computed(() => invoiceFilters.value.some(f => f.key === invoiceFilter.value)
    ? invoices.value.filter(invoiceMatches[invoiceFilter.value])
    : invoices.value);
// Beim Wechsel des Kunden den Filter zurücksetzen
watch(invoices, () => { invoiceFilter.value = null; });
const deliveryOrders = computed(() => oserpData.customer_vendor?.delivery_orders || []);
const reclamations = computed(() => oserpData.customer_vendor?.reclamations || []);

// Labels je nach Kontext (Kunde / Lieferant)
const labelOffers = computed(() => t(isVendor.value ? 'CrmView.vendorOffers' : 'CrmView.offers'));
const labelOrders = computed(() => t(isVendor.value ? 'CrmView.vendorOrders' : 'CrmView.orders'));
const labelInvoices = computed(() => t(isVendor.value ? 'CrmView.vendorInvoices' : 'CrmView.invoices'));
const labelDeliveryOrders = computed(() => t(isVendor.value ? 'CrmView.vendorDeliveryOrders' : 'CrmView.deliveryOrders'));
const labelReclamations = computed(() => t(isVendor.value ? 'CrmView.vendorReclamations' : 'CrmView.reclamations'));
const noOffersText = computed(() => t(isVendor.value ? 'CrmView.noVendorOffers' : 'CrmView.noOffers'));
const noOrdersText = computed(() => t(isVendor.value ? 'CrmView.noVendorOrders' : 'CrmView.noOrders'));
const noInvoicesText = computed(() => t(isVendor.value ? 'CrmView.noVendorInvoices' : 'CrmView.noInvoices'));
const noDeliveryOrdersText = computed(() => t(isVendor.value ? 'CrmView.noVendorDeliveryOrders' : 'CrmView.noDeliveryOrders'));
const noReclamationsText = computed(() => t(isVendor.value ? 'CrmView.noVendorReclamations' : 'CrmView.noReclamations'));

const occurrenceTab = ref(oserpData.getConfigValue('crm_occurrence_tab', 'offers'));

watch(occurrenceTab, (val) => {
    oserpData.setConfigValue('crm_occurrence_tab', val);
});

// Beschreibung: einzige Spalte, die wachsen und umbrechen darf (CSS .col-description)
const descriptionHeader = { title: t('CrmView.description'), key: 'description', sortable: false, cellProps: { class: 'col-description' } };

// Angebote: Status = was daraus wurde (Auftrag/Rechnung, geschlossen, abgelaufen, offen) + Versand.
// Sortierung: offene zuerst, dann abgelaufene, dann erledigte.
const OFFER_RANK = { open: 0, expired: 1, ordered: 2, invoiced: 2, closed: 3 };
const offersHeaders = [
    { title: t('CrmView.number'), key: 'number', sortable: true },
    { title: t('CrmView.date'), key: 'date', sortable: true },
    descriptionHeader,
    { title: t('CrmView.status'), key: 'status', value: item => OFFER_RANK[item.state] ?? 0, sortable: true },
    { title: t('CrmView.amount'), key: 'amount', sortable: true, align: 'end' }
];

// Rechnungen: Status = Art (Storno/Gutschrift), Zahlung, Mahnstufe + Versand.
// Sortierung: überfällige zuerst, dann Teilzahlung, offen, bezahlt, Storno.
const invoicesHeaders = [
    { title: t('CrmView.number'), key: 'number', sortable: true },
    { title: t('CrmView.date'), key: 'date', sortable: true },
    descriptionHeader,
    { title: t('CrmView.status'), key: 'status', value: item => isStorno(item) ? 4 : paymentMeta(item).rank, sortable: true },
    { title: t('CrmView.amount'), key: 'amount', sortable: true, align: 'end' }
];

// Headers für Aufträge: bei LxCars zusätzliche Kennzeichen-Spalte, plus Spalte "Bestätigt"
const ordersHeaders = computed(() => {
    const cols = [
        { title: t('CrmView.number'), key: 'number', sortable: true },
        { title: t('CrmView.date'), key: 'date', sortable: true },
        descriptionHeader,
    ];
    if (lxCarsEnabled.value) {
        cols.push({ title: t('CrmView.licensePlate'), key: 'license_plate', sortable: true });
    }
    cols.push(
        // Sortierung nach der Rechnungsnummer — Aufträge ohne Rechnung stehen zusammen
        { title: t('CrmView.status'), key: 'invoice', value: item => invoiceOf(item)?.number || '', sortable: true },
        { title: t('CrmView.confirmed'), key: 'record_type', sortable: true, align: 'center' },
        { title: t('CrmView.amount'), key: 'amount', sortable: true, align: 'end' }
    );
    return cols;
});

// Headers für Lieferscheine: bei LxCars zusätzliche Kennzeichen-Spalte
const deliveryOrdersHeaders = computed(() => {
    const cols = [
        { title: t('CrmView.number'), key: 'number', sortable: true },
        { title: t('CrmView.date'), key: 'date', sortable: true },
        descriptionHeader,
    ];
    if (lxCarsEnabled.value) {
        cols.push({ title: t('CrmView.licensePlate'), key: 'license_plate', sortable: true });
    }
    cols.push({ title: t('CrmView.status'), key: 'status', sortable: false });
    return cols;
});

// Headers für Reklamationen: bei LxCars zusätzliche Kennzeichen-Spalte
const reclamationsHeaders = computed(() => {
    const cols = [
        { title: t('CrmView.number'), key: 'number', sortable: true },
        { title: t('CrmView.date'), key: 'date', sortable: true },
        descriptionHeader,
    ];
    if (lxCarsEnabled.value) {
        cols.push({ title: t('CrmView.licensePlate'), key: 'license_plate', sortable: true });
    }
    cols.push(
        { title: t('CrmView.status'), key: 'status', sortable: false },
        { title: t('CrmView.amount'), key: 'amount', sortable: true, align: 'end' }
    );
    return cols;
});

const isStorno = (item) => item.type === 'invoice_storno' || item.storno === true || item.storno === 't';
const isCreditNote = (item) => item.type === 'credit_note';

const invoiceRowProps = ({ item }) => {
    if (isStorno(item)) return { class: 'row-storno' };
    if (isCreditNote(item)) return { class: 'row-credit-note' };
    return {};
};

const statusRowProps = ({ item }) => {
    if (item.closed) return { class: 'row-closed' };
    return {};
};

const navigateToInvoice = (item) => {
    const routeName = isCreditNote(item) ? 'faktura-credit-note-view' : 'faktura-invoice-view';
    router.push({ name: routeName, params: { id: item.id } });
};

const navigateTo = (routeName, id) => {
    router.push({ name: routeName, params: { id } });
};

const createNew = (routeName) => {
    router.push({ name: routeName });
};

// ===== Mehrfachauswahl, Druck & Export =====

// Auswahl je Tab (haelt vollstaendige Belegobjekte dank return-object)
const selection = ref({
    offers: [], orders: [], delivery_orders: [], invoices: [], reclamations: []
});

const activeSelection = computed(() => selection.value[occurrenceTab.value] || []);

function clearActiveSelection() {
    selection.value[occurrenceTab.value] = [];
}

function resetSelection() {
    selection.value = { offers: [], orders: [], delivery_orders: [], invoices: [], reclamations: [] };
}

// Bei Kunden-/Lieferantenwechsel Auswahl verwerfen
watch(() => oserpData.customer_vendor?.profile?.id, resetSelection);

// Drucken nur fuer Verkaufsbelege (Print-Backend kennt nur ar/oe + customer)
const PRINTABLE_TABS = ['offers', 'orders', 'delivery_orders', 'invoices'];
const canPrintActiveTab = computed(() => !isVendor.value && PRINTABLE_TABS.includes(occurrenceTab.value));

const printerList = computed(() =>
    (oserpData.session?.company_config?.printers || []).filter(p => !p.hide_factura)
);

// Tab + Beleg → fakturaType fuer das Print-Backend
function printTypeForItem(tab, item) {
    if (tab === 'offers') return 'quotation';
    if (tab === 'orders') return 'order';
    if (tab === 'delivery_orders') return 'delivery_order';
    if (tab === 'invoices') return isCreditNote(item) ? 'credit_note' : 'invoice';
    return 'invoice';
}

const printDialog = ref({ show: false, documents: [], printerId: null, busy: null });

function openPrintDialog() {
    const tab = occurrenceTab.value;
    printDialog.value = {
        show: true,
        documents: activeSelection.value.map(item => ({
            id: item.id,
            number: item.number,
            fakturaType: printTypeForItem(tab, item)
        })),
        printerId: printerList.value.length === 1 ? printerList.value[0].id : null,
        busy: null
    };
}

// Sammel-PDF erzeugen und im Browser-Tab oeffnen (zum Drucken via Strg+P)
async function batchOpenPdf() {
    printDialog.value.busy = 'pdf';
    try {
        const resp = await axios.post('/api/print/', {
            action: 'generateBatchPdf',
            documents: printDialog.value.documents.map(d => ({ id: d.id, fakturaType: d.fakturaType })),
            filename: `belege_${occurrenceTab.value}.pdf`,
            'content-type': 'application/pdf'
        }, { responseType: 'blob' });

        // Bei Fehlern liefert das Backend JSON statt PDF
        if (resp.data.type === 'application/json') {
            const errData = JSON.parse(await resp.data.text());
            throw new Error(errData.text || 'PDF error');
        }

        const url = URL.createObjectURL(new Blob([resp.data], { type: 'application/pdf' }));
        window.open(url, '_blank');
        printDialog.value.show = false;
    } catch {
        toasts.error(t('CrmView.printError'));
    } finally {
        printDialog.value.busy = null;
    }
}

// Jeden ausgewaehlten Beleg einzeln an den Drucker senden (bestehendes printToPrinter)
async function batchPrintToPrinter() {
    const printerId = printDialog.value.printerId;
    if (!printerId) return;
    printDialog.value.busy = 'printer';
    let ok = 0, fail = 0;
    for (const doc of printDialog.value.documents) {
        try {
            const resp = await axios.post('/api/print/', {
                action: 'printToPrinter',
                fakturaID: doc.id,
                fakturaType: doc.fakturaType,
                printerId
            });
            resp.data.success ? ok++ : fail++;
        } catch {
            fail++;
        }
    }
    printDialog.value.busy = null;
    printDialog.value.show = false;
    if (fail === 0) {
        toasts.success(t('CrmView.printSent', { n: ok }));
        clearActiveSelection();
    } else {
        toasts.error(t('CrmView.printPartial', { ok, fail }));
    }
}

// ===== Sammelversand per E-Mail =====
// Alle ausgewaehlten Belege des Tabs gehen als einzelne PDF-Anhaenge in EINER
// E-Mail an den Kunden (z. B. mehrere Angebotsvarianten). Die Vorlagenvariante
// folgt dem gewaehlten Drucker, vorbelegt mit dem zuletzt in der Belegansicht
// benutzten (default_printer_id) — so sieht das PDF aus wie beim Einzelversand.

// fakturaType → Absenderfeld der Firmenkonfiguration, Journal-Typ, Belegtabelle
const EMAIL_SENDER_FIELD = {
    quotation: 'email_sender_sales_quotation', order: 'email_sender_sales_order',
    delivery_order: 'email_sender_sales_delivery_order', invoice: 'email_sender_invoice', credit_note: 'email_sender_invoice'
};
const EMAIL_RECORD_TYPE = {
    quotation: 'sales_quotation', order: 'sales_order', delivery_order: 'sales_delivery_order', invoice: 'invoice'
};
const EMAIL_RECORD_TABLE = {
    quotation: 'oe', order: 'oe', delivery_order: 'delivery_orders', invoice: 'ar', credit_note: 'ar'
};

const emailDialogRef = ref(null);
const emailDialog = ref({ show: false, to: '', cc: '', bcc: '', subject: '', body: '', documents: [], printerId: null });

function openEmailDialog() {
    const tab = occurrenceTab.value;
    const profile = oserpData.customer_vendor?.profile || {};
    const documents = activeSelection.value
        .map(item => {
            const fakturaType = printTypeForItem(tab, item);
            const label = t(`FakturaView.dokumentTypes.${fakturaType}`);
            return {
                id: item.id,
                number: item.number,
                fakturaType,
                label,
                filename: `${label}_${item.number}.pdf`.replace(/\s+/g, '_')
            };
        })
        .sort((a, b) => String(a.number).localeCompare(String(b.number), undefined, { numeric: true }));
    if (!documents.length) return;

    const tabLabel = { offers: labelOffers, orders: labelOrders, delivery_orders: labelDeliveryOrders, invoices: labelInvoices }[tab]?.value || '';
    const single = documents.length === 1 ? documents[0] : null;
    const savedPrinterId = oserpData.getConfigValue('default_printer_id');
    const savedPrinter = printerList.value.find(p => String(p.id) === String(savedPrinterId));

    emailDialog.value = {
        show: true,
        to: profile.email || '',
        cc: profile.cc || '',
        bcc: profile.bcc || '',
        subject: single
            ? `${single.label} ${single.number}`
            : `${tabLabel} ${documents.map(d => d.number).join(', ')}`,
        body: single
            ? t('FakturaView.dialogs.sendEmail.defaultBody', { type: single.label, number: single.number, customer: profile.name || '' })
            : t('CrmView.docsEmailBody', { list: documents.map(d => `${d.label} ${d.number}`).join('\n') }),
        documents,
        printerId: savedPrinter ? savedPrinter.id : (printerList.value.length === 1 ? printerList.value[0].id : null)
    };
}

// Ein Beleg-PDF als Base64 (Print-Backend liefert bei Fehlern JSON statt PDF)
async function documentPdfBase64(doc, printerId) {
    const resp = await axios.post('/api/print/', {
        action: 'generatePDF',
        fakturaID: doc.id,
        fakturaType: doc.fakturaType,
        templateSet: null,
        printerId: printerId || null,
        'content-type': 'application/pdf'
    }, { responseType: 'blob' });
    if (resp.data.type === 'application/json') {
        const errData = JSON.parse(await resp.data.text());
        throw new Error(`${doc.label} ${doc.number}: ${errData.text || 'PDF error'}`);
    }
    return new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => resolve(String(reader.result).split(',')[1] || '');
        reader.onerror = reject;
        reader.readAsDataURL(resp.data);
    });
}

async function sendSelectedByEmail(emailData) {
    const { documents, printerId } = emailDialog.value;
    const profile = oserpData.customer_vendor?.profile || {};
    try {
        // Erst alle PDFs erzeugen: scheitert eines, geht keine halbe E-Mail raus
        const attachments = [];
        for (const doc of documents) {
            attachments.push({
                filename: doc.filename,
                content_base64: await documentPdfBase64(doc, printerId),
                content_type: 'application/pdf'
            });
        }

        const splitAddresses = (value) => (value || '').split(/[,;]/)
            .map(e => ({ email: e.trim(), name: '' }))
            .filter(e => e.email);
        const defaults = oserpData.session?.company_config?.defaults || {};
        const firstType = documents[0].fakturaType;

        const resp = await axios.post('/api/email/', {
            action: 'sendEmail',
            from_name: defaults[EMAIL_SENDER_FIELD[firstType] || ''] || '',
            to: splitAddresses(emailData.to),
            cc: splitAddresses(emailData.cc),
            bcc: splitAddresses(emailData.bcc),
            subject: emailData.subject,
            body_text: emailData.body,
            body_html: '',
            record_type: EMAIL_RECORD_TYPE[firstType] || null,
            // Versandanzeige: die E-Mail haengt an jedem der Belege
            record_table: EMAIL_RECORD_TABLE[firstType] || null,
            record_id: Number(documents[0].id),
            record_ids: documents.map(d => Number(d.id)),
            customer_id: profile.id ? Number(profile.id) : null,
            attachments: [...attachments, ...(emailData.attachments || [])]
        });
        if (!resp.data.success) {
            throw new Error(resp.data.payload?.message || resp.data.text || t('CrmView.docsEmailError'));
        }

        toasts.success(t('CrmView.docsEmailSent', { n: documents.length }));
        emailDialog.value.show = false;
        clearActiveSelection();
        // Versandsymbole in der Liste auffrischen
        if (profile.id) {
            oserpData.fetchCustomerOrVendor(profile.id, profile.src || 'C').catch(() => {});
        }
    } catch (e) {
        console.error('Sammelversand per E-Mail:', e);
        toasts.error(e?.message || t('CrmView.docsEmailError'));
        emailDialogRef.value?.resetSending();
    }
}

// Excel-Export der ausgewaehlten Belege (Verkauf + Einkauf).
// Betrag als echte Zahl \u2192 Excel rechnet/formatiert korrekt, kein CSV-Trennzeichen-Problem.
// xlsx ist rund 0,5 MB und wird nur beim Export gebraucht — deshalb erst dann
// laden statt in jeden Seitenaufruf packen.
async function exportSelected() {
    const rows = activeSelection.value;
    if (!rows.length) return;

    const header = [
        t('CrmView.number'), t('CrmView.date'),
        t('CrmView.description'), t('CrmView.amount'), t('CrmView.currency')
    ];
    const data = rows.map(r => {
        const amount = Number(r.amount);
        return [
            r.number,
            r.date,
            r.description,
            Number.isFinite(amount) ? amount : null,
            r.currency || ''
        ];
    });

    const XLSX = await import('xlsx');

    const ws = XLSX.utils.aoa_to_sheet([header, ...data]);
    ws['!cols'] = [{ wch: 12 }, { wch: 12 }, { wch: 42 }, { wch: 12 }, { wch: 10 }];

    const wb = XLSX.utils.book_new();
    XLSX.utils.book_append_sheet(wb, ws, t('CrmView.occurrences').slice(0, 31));

    const cvName = oserpData.customer_vendor?.profile?.name || 'export';
    const filename = `vorgaenge_${occurrenceTab.value}_${cvName}.xlsx`.replace(/[^\w.\-]+/g, '_');
    XLSX.writeFile(wb, filename);
}
</script>

<style scoped>
.cursor-pointer :deep(tbody tr) {
    cursor: pointer;
}

.zebra-table :deep(tbody tr:nth-child(odd)) {
    background-color: rgba(0, 0, 0, 0.05);
}

.zebra-table :deep(tbody tr:hover) {
    background-color: rgba(0, 0, 0, 0.1) !important;
}

.zebra-table :deep(tbody tr.row-credit-note) {
    background-color: rgba(255, 152, 0, 0.12);
}

.zebra-table :deep(tbody tr.row-credit-note:hover) {
    background-color: rgba(255, 152, 0, 0.22) !important;
}

.zebra-table :deep(tbody tr.row-storno) {
    background-color: rgba(244, 67, 54, 0.12);
    text-decoration: line-through;
}

.zebra-table :deep(tbody tr.row-storno:hover) {
    background-color: rgba(244, 67, 54, 0.22) !important;
}

.zebra-table :deep(tbody tr.row-closed) {
    color: rgba(0, 0, 0, 0.55);
}

/* Die Karte hat nur gut die halbe Seitenbreite (7/12, auf Laptops ~700 px).
   Damit kein horizontaler Scrollbalken entsteht: engere Zellen, feste Spalten (Nummer, Datum,
   Kennzeichen, Betrag …) brechen nicht um, und allein die Beschreibung nimmt den
   Restplatz — max-width: 0 verhindert, dass ihr Inhalt die Tabelle aufweitet. */
.zebra-table :deep(th),
.zebra-table :deep(td) {
    padding: 0 8px !important;
    white-space: nowrap;
}

.zebra-table :deep(td.col-description) {
    max-width: 0;
    width: 100%;
    /* Unter ~9 em wird nicht weiter gequetscht (Tablet-Breiten): dann lieber
       innerhalb der Tabelle scrollen als „Fehlerdiagno|se“ zu zeigen */
    min-width: 9em;
    white-space: normal;
}

/* Statuszelle: Chips und Versand-Symbole in einer Zeile */
.status-cell {
    display: inline-flex;
    align-items: center;
    gap: var(--oserp-gap-xs);
}

.desc-clamp {
    display: -webkit-box;
    -webkit-line-clamp: 2;
    -webkit-box-orient: vertical;
    overflow: hidden;
    overflow-wrap: break-word;
    line-height: 1.3;
}

.selection-bar {
    background-color: rgba(var(--v-theme-primary), 0.08);
    border-bottom: 1px solid rgba(var(--v-theme-primary), 0.2);
}
</style>
