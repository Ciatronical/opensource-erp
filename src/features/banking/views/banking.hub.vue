<template>
    <NavbarView />
    <v-container fluid>

        <!-- Kopf: Konto, Kennzahlen und die zwei häufigsten Handgriffe -->
        <section class="bank-hero" :class="{ 'bank-hero--negative': (balanceCard.value ?? 0) < 0 }">
            <div class="bank-hero__main">
                <div class="bank-hero__account">
                    <v-select
                        v-model="selectedAccountId"
                        :items="banking.accounts.value"
                        item-title="name"
                        item-value="id"
                        density="comfortable"
                        hide-details
                        variant="solo"
                        flat
                        rounded="lg"
                        prepend-inner-icon="mdi-bank"
                        class="bank-hero__select"
                    />
                    <v-btn
                        icon="mdi-help-circle-outline"
                        variant="text"
                        class="bank-hero__help"
                        :title="t('BankingView.menu.help')"
                        @click="toggleHelp"
                    />
                </div>
                <div class="bank-hero__balance">{{ formatCurrency(balanceCard.value) }}</div>
                <div class="bank-hero__sub">{{ balanceCard.label }} · {{ balanceCard.sub }}</div>
            </div>

            <div class="bank-hero__kpis">
                <div class="bank-kpi">
                    <v-icon size="26">mdi-arrow-down-bold-circle-outline</v-icon>
                    <div>
                        <div class="bank-kpi__value">{{ formatCurrency(selectedAccount?.income_this_month) }}</div>
                        <div class="bank-kpi__label">{{ t('BankingView.overview.incomeThisMonth') }}</div>
                    </div>
                </div>
                <div class="bank-kpi">
                    <v-icon size="26">mdi-arrow-up-bold-circle-outline</v-icon>
                    <div>
                        <div class="bank-kpi__value">{{ formatCurrency(selectedAccount?.expenses_this_month) }}</div>
                        <div class="bank-kpi__label">{{ t('BankingView.overview.expensesThisMonth') }}</div>
                    </div>
                </div>
                <button
                    type="button"
                    class="bank-kpi bank-kpi--link"
                    :class="{ 'bank-kpi--warn': (selectedAccount?.unmatched_count ?? 0) > 0 }"
                    @click="activeTab = 'reconciliation'"
                >
                    <v-icon size="26">mdi-link-variant-off</v-icon>
                    <div>
                        <div class="bank-kpi__value">{{ selectedAccount?.unmatched_count ?? 0 }}</div>
                        <div class="bank-kpi__label">{{ t('BankingView.overview.unmatched') }}</div>
                    </div>
                </button>
            </div>

            <div class="bank-hero__actions">
                <v-btn size="large" variant="flat" class="bank-hero__primary" @click="openNewTransfer()"><v-icon start>mdi-bank-transfer-out</v-icon>
                    {{ t('BankingView.transfers.newTransfer') }}
                </v-btn>
                <v-btn
                    v-if="selectedAccount?.bank_access_ready"
                    size="large"
                    variant="outlined"
                    class="bank-hero__secondary"
                    :loading="banking.loading.value && syncingAccountId === selectedAccountId"
                    @click="openSyncDialog(selectedAccount)"
                ><v-icon start>mdi-sync</v-icon>
                    {{ t('BankingView.overview.syncButton') }}
                </v-btn>
                <v-btn
                    v-if="banking.accounts.value.filter(a => a.bank_access_ready).length > 1"
                    variant="text"
                    class="bank-hero__secondary"
                    :loading="syncingAll"
                    @click="syncAllAccounts"
                >
                    <v-icon start>mdi-sync-circle</v-icon>
                    {{ t('BankingView.utils.syncAll') }}
                </v-btn>
            </div>
        </section>

        <v-expand-transition>
            <v-alert
                v-if="showHelp"
                type="info" variant="tonal" icon="mdi-information-outline"
                closable class="mb-3" rounded="lg"
                :text="t('BankingView.menu.info')"
                @click:close="toggleHelp"
            />
        </v-expand-transition>

        <!-- Alerts -->
        <v-alert
            v-for="(alert, i) in bankUtils.alerts.value"
            :key="i"
            :type="alert.level === 'error' ? 'error' : alert.level === 'warning' ? 'warning' : 'info'"
            variant="tonal"
            density="compact"
            closable
            rounded="lg"
            class="mb-2"
        >{{ alert.message }}</v-alert>

        <!-- Tabs -->
        <v-tabs v-model="activeTab" color="primary" class="bank-tabs mb-4" show-arrows>
            <v-tab value="transactions"   prepend-icon="mdi-format-list-bulleted">{{ t('BankingView.transactions.title') }}</v-tab>
            <v-tab value="transfers"      prepend-icon="mdi-bank-transfer-out">
                {{ t('BankingView.transfers.title') }}
                <span v-if="draftCount > 0" class="bank-tabs__count bank-tabs__count--warn">{{ draftCount }}</span>
            </v-tab>
            <v-tab value="templates"      prepend-icon="mdi-content-copy">
                {{ t('BankingView.templates.title') }}
                <span v-if="tmplStore.templates.value.length > 0" class="bank-tabs__count">{{ tmplStore.templates.value.length }}</span>
            </v-tab>
            <v-tab value="standing"       prepend-icon="mdi-repeat">
                {{ t('BankingView.standing.title') }}
                <span v-if="soStore.standingOrders.value.length > 0" class="bank-tabs__count">{{ soStore.standingOrders.value.length }}</span>
            </v-tab>
            <v-tab value="directdebits"   prepend-icon="mdi-bank-minus">{{ t('BankingView.directdebit.title') }}</v-tab>
            <v-tab value="mandates"       prepend-icon="mdi-file-sign">{{ t('BankingView.mandate.title') }}</v-tab>
            <v-tab value="liquidity"      prepend-icon="mdi-chart-line">{{ t('BankingView.liquidity.title') }}</v-tab>
            <v-tab value="reconciliation" prepend-icon="mdi-scale-balance">
                {{ t('BankingView.reconciliation.title') }}
                <span v-if="(selectedAccount?.unmatched_count ?? 0) > 0" class="bank-tabs__count bank-tabs__count--warn">{{ selectedAccount.unmatched_count }}</span>
            </v-tab>
            <v-tab value="accounts"       prepend-icon="mdi-bank-outline">{{ t('BankingView.menu.overview') }}</v-tab>
        </v-tabs>

        <v-window v-model="activeTab" class="tab-window">

            <!-- ── UMSÄTZE ── -->
            <v-window-item value="transactions">
                <div class="tab-toolbar">
                    <v-btn-toggle v-model="matchFilter" mandatory density="compact" variant="outlined" rounded="lg">
                        <v-btn value="all" size="small">{{ t('BankingView.transactions.filterAll') }}</v-btn>
                        <v-btn value="unmatched" size="small" color="warning">{{ t('BankingView.transactions.filterUnmatched') }}</v-btn>
                        <v-btn value="matched" size="small" color="info">{{ t('BankingView.transactions.filterMatched') }}</v-btn>
                        <v-btn value="booked" size="small" color="success">{{ t('BankingView.transactions.filterBooked') }}</v-btn>
                        <v-btn value="ignored" size="small">{{ t('BankingView.transactions.filterIgnored') }}</v-btn>
                    </v-btn-toggle>
                    <v-text-field
                        v-model="txSearch"
                        :placeholder="t('BankingView.transactions.searchPlaceholder')"
                        prepend-inner-icon="mdi-magnify"
                        density="compact"
                        variant="outlined"
                        rounded="lg"
                        hide-details
                        clearable
                        style="max-width:320px"
                        class="ml-2"
                    >
                        <!-- Suchhilfe: die Betrags-Syntax ist sonst nirgends
                             ersichtlich — der Platzhalter ist zu kurz dafür und
                             verschwindet beim Tippen. -->
                        <template #append-inner>
                            <v-menu :close-on-content-click="false" location="bottom end">
                                <template #activator="{ props }">
                                    <v-icon
                                        v-bind="props"
                                        icon="mdi-help-circle-outline"
                                        size="small"
                                        class="text-medium-emphasis"
                                        style="cursor:pointer"
                                        :title="t('BankingView.transactions.searchHelpTitle')"
                                    />
                                </template>
                                <v-card min-width="380" rounded="lg">
                                    <v-card-title class="text-body-2 font-weight-semibold py-2">
                                        {{ t('BankingView.transactions.searchHelpTitle') }}
                                    </v-card-title>
                                    <v-divider />
                                    <v-list density="compact" class="py-1">
                                        <v-list-item
                                            v-for="ex in txSearchExamples"
                                            :key="ex.q"
                                            @click="txSearch = ex.q"
                                        >
                                            <template #prepend>
                                                <v-chip size="x-small" label variant="tonal" color="primary"
                                                        class="mr-3 font-weight-bold">{{ ex.q }}</v-chip>
                                            </template>
                                            <v-list-item-title class="text-caption">{{ ex.desc }}</v-list-item-title>
                                        </v-list-item>
                                    </v-list>
                                    <v-divider />
                                    <div class="text-caption text-medium-emphasis pa-3 pt-2">
                                        {{ t('BankingView.transactions.searchHelpFooter') }}
                                    </div>
                                </v-card>
                            </v-menu>
                        </template>
                    </v-text-field>
                    <!-- Live-Rückmeldung: zeigt, dass die Eingabe als Betrag
                         verstanden wurde (und nicht als Text). -->
                    <v-chip
                        v-if="txSearchHint"
                        size="small"
                        variant="tonal"
                        color="primary"
                        class="ml-2"
                        prepend-icon="mdi-cash-multiple"
                    >{{ txSearchHint }}</v-chip>
                    <v-spacer />
                    <!-- Zeitraum wie im Kassenbuch: Monat/Jahr/Gesamt mit Blätterpfeilen.
                         Die Datumsfelder rechts bleiben für freie Zeiträume; passt ein
                         frei eingegebener Zeitraum auf einen Monat oder ein Jahr, springt
                         der Wähler mit. -->
                    <PeriodPicker v-model:mode="txPeriodMode" v-model:year="txPeriodYear" v-model:month="txPeriodMonth" />
                    <v-text-field
                        v-model="fromDate"
                        :label="t('BankingView.transactions.fromDate')"
                        type="date"
                        density="compact"
                        variant="outlined"
                        rounded="lg"
                        hide-details
                        class="tx-date"
                    />
                    <v-text-field
                        v-model="toDate"
                        :label="t('BankingView.transactions.toDate')"
                        type="date"
                        density="compact"
                        variant="outlined"
                        rounded="lg"
                        hide-details
                        class="tx-date"
                    />
                </div>

                <div class="d-flex justify-end ga-2 mb-2">
                    <v-btn variant="text" size="small" :loading="exportingCsv" @click="doExportCsv">
                        <v-icon start>mdi-file-delimited-outline</v-icon>{{ t('BankingView.utils.exportCsv') }}
                    </v-btn>
                    <v-btn variant="text" size="small" :loading="exportingPdf" @click="doExportPdf">
                        <v-icon start>mdi-printer-outline</v-icon>{{ t('BankingView.utils.printStatement') }}
                    </v-btn>
                </div>

                <v-card rounded="lg" elevation="0" border>
                    <v-data-table
                        :headers="txHeaders"
                        :items="displayedTransactions"
                        :loading="banking.loading.value"
                        :items-per-page="50"
                        density="compact"
                        hover
                        :row-props="getTxRowProps"
                        @click:row="onTxRowClick"
                    >
                        <template #item.transdate="{ item }">
                            <span class="text-no-wrap text-body-2">{{ formatDateShort(item.transdate) }}</span>
                        </template>
                        <template #item.amount="{ item }">
                            <span :class="item.amount >= 0 ? 'text-success font-weight-semibold' : 'text-error font-weight-semibold'">
                                {{ formatCurrency(item.amount) }}
                            </span>
                        </template>
                        <template #item.remote_name="{ item }">
                            <div>
                                <div class="font-weight-medium text-body-2">{{ item.remote_name || '—' }}</div>
                                <div v-if="item.remote_iban" class="text-caption text-disabled">{{ formatIban(item.remote_iban) }}</div>
                            </div>
                        </template>
                        <template #item.purpose="{ item }">
                            <div class="text-body-2" style="max-width:380px; white-space:normal">{{ item.purpose || '—' }}</div>
                        </template>
                        <template #item.match_status="{ item }">
                            <v-chip :color="txStatusColor(item.match_status)" size="x-small" variant="tonal">
                                {{ t('BankingView.transactions.filter' + capitalize(item.match_status)) }}
                            </v-chip>
                        </template>
                        <template #item.assignments="{ item }">
                            <!-- Feste Breite + Kürzung: lange Buchungstexte drückten sonst die
                                 Aktionsspalte aus der Tabelle (gebuchte Monate ohne Knöpfe) -->
                            <div v-if="item.assignments?.length" class="text-caption tx-assignments">
                                <template v-for="(a, i) in item.assignments" :key="i">
                                    <a
                                        v-if="a.ar_id"
                                        href="#"
                                        class="d-block text-primary text-decoration-none font-weight-medium"
                                        :title="t('BankingView.transactions.openInvoice')"
                                        @click.stop.prevent="goToInvoice(a)"
                                    >{{ a.invnumber }}</a>
                                    <span v-else-if="a.invnumber" class="d-block">{{ a.invnumber }}</span>
                                    <!-- Dialogbuchung („Auf Konto buchen"): Gegenkonten; der Text
                                         steht im Tooltip. Bei Kartenabrechnungen stehen die
                                         Rechnungen schon da, die gl-Zeile entfällt. -->
                                    <span v-else-if="a.gl_accounts && !hasInvoiceAssignment(item)" class="d-block text-truncate" :title="a.gl_description">
                                        {{ a.gl_accounts }}
                                    </span>
                                </template>
                            </div>
                            <div v-else-if="item.pending_invnumber" class="text-caption text-medium-emphasis">
                                {{ item.pending_invnumber }}
                            </div>
                            <!-- Belegnachweis: grün = Beleg da, orange = Eingangsrechnung
                                 ohne Beleg (GoBD-Lücke), grau = nichts hinterlegt.
                                 Klick öffnet die Belege zum Umsatz — auch bei
                                 gebuchten und ignorierten Umsätzen. -->
                            <v-btn
                                :icon="item.has_document ? 'mdi-paperclip' : 'mdi-paperclip-off'"
                                :color="item.has_document ? 'success' : (hasApAssignment(item) ? 'warning' : undefined)"
                                size="x-small"
                                variant="text"
                                density="comfortable"
                                :title="item.has_document
                                    ? t('BankingView.transactions.documentPresent')
                                    : (hasApAssignment(item)
                                        ? t('BankingView.transactions.documentMissing')
                                        : t('BankingView.transactions.documentNone'))"
                                @click.stop="openDocuments(item)"
                            />
                        </template>
                        <template #item.actions="{ item }">
                            <div class="d-flex ga-1" @click.stop>
                                <v-btn
                                    v-if="item.match_status === 'unmatched' && item.amount > 0"
                                    icon="mdi-bank-transfer-in"
                                    size="x-small"
                                    variant="text"
                                    color="success"
                                    :title="t('BankingView.booking.titleShort')"
                                    @click="openBookingDialog(item)"
                                />
                                <v-btn
                                    v-if="item.match_status === 'unmatched' && item.amount > 0"
                                    icon="mdi-credit-card-sync-outline"
                                    size="x-small"
                                    variant="text"
                                    color="primary"
                                    :title="t('BankingView.settlement.assign')"
                                    @click="openSettlement(item)"
                                />
                                <v-btn
                                    v-if="item.match_status === 'unmatched' && item.amount < 0"
                                    icon="mdi-bank-transfer-out"
                                    size="x-small"
                                    variant="text"
                                    color="error"
                                    :title="t('BankingView.booking.titleShort')"
                                    @click="openBookingDialog(item)"
                                />
                                <v-btn
                                    v-if="item.match_status === 'unmatched'"
                                    icon="mdi-swap-horizontal"
                                    size="x-small"
                                    variant="text"
                                    color="primary"
                                    :title="t('BankingView.chartBooking.title')"
                                    @click="openChartBookingDialog(item)"
                                />
                                <v-btn
                                    v-if="item.match_status === 'unmatched'"
                                    icon="mdi-call-split"
                                    size="x-small"
                                    variant="text"
                                    color="primary"
                                    :title="t('BankingView.splitBooking.title')"
                                    @click="openSplitDialog(item)"
                                />
                                <v-btn
                                    v-if="item.match_status === 'unmatched'"
                                    icon="mdi-file-document-plus"
                                    size="x-small"
                                    variant="text"
                                    color="primary"
                                    :title="t(item.amount < 0 ? 'BankingView.reconciliation.createApTitle' : 'BankingView.reconciliation.createCreditTitle')"
                                    @click="openApDialog(item)"
                                />
                                <v-btn
                                    v-else-if="item.match_status === 'matched'"
                                    icon="mdi-check-circle-outline"
                                    size="x-small"
                                    variant="text"
                                    color="info"
                                    :title="t('BankingView.booking.titleMatched')"
                                    @click="openBookingDialog(item)"
                                />
                                <v-btn v-if="item.match_status === 'unmatched'" icon="mdi-eye-off" size="x-small" variant="text" @click="ignoreTransaction(item)" />
                                <v-btn v-if="item.match_status === 'ignored'" icon="mdi-undo" size="x-small" variant="text" @click="resetTransaction(item)" />
                                <v-btn
                                    v-if="item.match_status === 'booked'"
                                    icon="mdi-book-open-page-variant-outline"
                                    size="x-small"
                                    variant="text"
                                    color="primary"
                                    :title="t('BankingView.bookingDetail.title')"
                                    @click="openDetailDialog(item)"
                                />
                                <v-btn
                                    v-if="item.match_status === 'booked'"
                                    icon="mdi-undo"
                                    size="x-small"
                                    variant="text"
                                    color="warning"
                                    :title="t('BankingView.booking.unbookTitle')"
                                    @click="unbookTransaction(item)"
                                />
                            </div>
                        </template>
                        <template #no-data>
                            <div class="text-center pa-6 text-disabled">{{ t('BankingView.transactions.noTransactions') }}</div>
                        </template>
                    </v-data-table>
                </v-card>

                <!-- Buchungsdialog -->
                <BookingDialog
                    v-if="bookingDialogTransaction"
                    v-model="showBookingDialog"
                    :transaction="bookingDialogTransaction"
                    :account-id="selectedAccountId"
                    @done="onBookingDone"
                    @documents="onDocumentsChanged"
                    @ignore="onIgnoreFromDialog"
                    @settlement="onSettlementFromBooking"
                    @create-ap="onCreateApFromBooking"
                    @book-chart="openChartBookingDialog"
                    @split="openSplitDialog"
                />

                <!-- Umsatz auf mehrere Rechnungen aufteilen (Kreditkarte, Sammellastschrift, Gebühr) -->
                <SplitBookingDialog
                    v-model="showSplitDialog"
                    :transaction="splitTransaction"
                    :docs="splitDocs"
                    @done="onBookingDone"
                    @documents="onDocumentsChanged"
                />

                <!-- Umsatz ohne Beleg auf ein Konto buchen (Umbuchung, Lohn, Finanzamt …) -->
                <ChartBookingDialog
                    v-model="showChartBookingDialog"
                    :transaction="chartBookingTransaction"
                    :edit="chartBookingEdit"
                    @done="onBookingDone"
                />

                <!-- Gebuchten Vorgang ansehen, ändern, rückgängig machen -->
                <BookingDetailDialog
                    v-model="showDetailDialog"
                    mode="bank"
                    :bank-transaction-id="detailTransaction?.id ?? null"
                    @edit="onEditBooking"
                    @unbook="onUnbookFromDetail"
                    @open-invoice="onOpenInvoiceFromDetail"
                />

                <!-- Belege zum Umsatz (aus der Liste, für jeden Status) -->
                <v-dialog v-model="showDocsDialog" max-width="720" scrollable>
                    <v-card v-if="docsTransaction" rounded="xl">
                        <BankDialogHead icon="mdi-paperclip" @close="showDocsDialog = false">{{ t('BankingView.documents.dialogTitle') }}</BankDialogHead>
                        <BankTxSummary :transaction="docsTransaction" />
                        <v-card-text class="pt-4 pb-0">
                            <TransactionDocuments
                                :transaction-id="docsTransaction.id"
                                @changed="n => onDocumentsChanged(docsTransaction.id, n)"
                            />
                        </v-card-text>
                        <v-card-actions class="pa-3">
                            <v-spacer />
                            <v-btn variant="text" @click="showDocsDialog = false">{{ t('BankingView.booking.cancel') }}</v-btn>
                        </v-card-actions>
                    </v-card>
                </v-dialog>

                <!-- Kartenabrechnung zuordnen -->
                <SettlementDialog
                    v-model="showSettlementDialog"
                    :transaction="settlementTransaction"
                    @booked="onBookingDone"
                />

                <!-- Ausgehende Zahlung → Eingangsrechnung anlegen + bezahlen -->
                <v-dialog v-model="showApDialog" max-width="780">
                    <v-card v-if="apSource" rounded="xl">
                        <BankDialogHead icon="mdi-file-document-plus" @close="showApDialog = false">{{ apTitle }}</BankDialogHead>
                        <BankTxSummary :transaction="apSource" />
                        <v-card-text class="pt-4">
                            <v-autocomplete
                                v-model="apForm.vendor_id"
                                :items="apVendorOptions"
                                :item-title="v => v.vendornumber ? `${v.name} (${v.vendornumber})` : v.name"
                                item-value="id"
                                :label="t('BankingView.reconciliation.vendor') + ' *'"
                                density="comfortable" variant="outlined"
                                :loading="apVendorLoading || apVendorSuggesting" no-filter clearable
                                prepend-inner-icon="mdi-domain"
                                :hint="apVendorSource ? t('BankingView.reconciliation.vendorRecognized', { source: apVendorSourceLabel }) : ''"
                                persistent-hint
                                @update:search="onApVendorSearch" />
                            <!-- Aufwandskonto und Steuersatz je Position. „Aufteilen" macht
                                 aus dem Umsatz eine Splitbuchung (Rechnung 1 190 € = Wareneingang
                                 + Mahnkosten auf 6436), Summe muss den Umsatz treffen. -->
                            <div v-if="apAccountSource" class="text-caption text-medium-emphasis mt-2 mb-1">
                                <v-icon size="14" class="mr-1">mdi-lightbulb-outline</v-icon>
                                {{ t('BankingView.reconciliation.accountSource_' + apAccountSource) }}
                            </div>
                            <split-lines
                                v-model="apForm.lines"
                                :total="apTotal"
                                :search-accounts="searchAccountsForSplit"
                                :account-title="a => a ? `${a.accno} ${a.description}` : ''"
                                :account-label="t('BankingView.reconciliation.expenseAccount') + ' *'"
                                :tax-items="apTaxRateOptions"
                                :default-tax="defaultRateFor"
                                class="mt-2"
                            />
                            <v-text-field
                                v-model="apForm.invnumber"
                                :label="t('BankingView.reconciliation.invnumber')"
                                density="comfortable" variant="outlined" />
                            <v-file-input
                                v-if="!apEdit"
                                v-model="apForm.documents"
                                :label="t('BankingView.reconciliation.document')"
                                :hint="t('BankingView.reconciliation.documentHint')"
                                persistent-hint
                                multiple chips
                                accept=".pdf,.jpg,.jpeg,.png,.webp,.tif,.tiff"
                                density="comfortable" variant="outlined"
                                prepend-icon="" prepend-inner-icon="mdi-paperclip"
                                show-size clearable class="mt-3" />
                            <v-alert
                                v-if="!apEdit"
                                :type="apDocCount ? 'success' : 'warning'"
                                variant="tonal" density="compact" class="mt-3">
                                {{ apDocCount === 0
                                    ? t('BankingView.reconciliation.documentMissing')
                                    : (apDocCount === 1
                                        ? t('BankingView.reconciliation.documentAttached')
                                        : t('BankingView.reconciliation.documentsAttached', { count: apDocCount })) }}
                            </v-alert>
                            <v-alert type="info" variant="tonal" density="compact" class="mt-3">
                                {{ apHint }}
                            </v-alert>
                        </v-card-text>
                        <v-card-actions class="pa-4">
                            <v-spacer />
                            <v-btn variant="text" size="large" @click="showApDialog = false">{{ t('BankingView.reconciliation.cancel') }}</v-btn>
                            <v-btn color="primary" variant="flat" size="large" :loading="apSaving"
                                   :disabled="!apForm.vendor_id || !!apLinesProblem" @click="submitAp">
                                <v-icon start>mdi-check</v-icon>{{ apEdit ? t('BankingView.reconciliation.editApSave') : t('BankingView.reconciliation.createApBook') }}
                            </v-btn>
                        </v-card-actions>
                    </v-card>
                </v-dialog>
            </v-window-item>

            <!-- ── ÜBERWEISUNGEN ── -->
            <v-window-item value="transfers">
                <!-- Batch-Banner -->
                <v-alert v-if="batchSelectableCount >= 2 || batchDeletable.length >= 1" type="info" variant="tonal" density="compact" rounded="lg" class="mb-3">
                    <div class="d-flex align-center gap-2">
                        <span class="flex-grow-1">
                            {{ t('BankingView.transfers.batchSelected', { count: batchDeletable.length, total: formatCurrency(batchSelectableTotal) }) }}
                        </span>
                        <v-btn v-if="batchSelectableCount >= 2" color="primary" variant="elevated" size="small" @click="confirmSubmitBatch">
                            <v-icon start>mdi-bank-transfer</v-icon>
                            {{ t('BankingView.transfers.submitBatch') }}
                        </v-btn>
                        <v-btn v-if="batchDeletable.length >= 1" color="error" variant="elevated" size="small" @click="confirmDeleteBatch">
                            <v-icon start>mdi-delete</v-icon>
                            {{ t('BankingView.transfers.batchDeleteSelected', { count: batchDeletable.length }) }}
                        </v-btn>
                    </div>
                </v-alert>

                <div class="tab-toolbar">
                    <!-- Status als Filter mit Anzahl: zeigt auf einen Blick, was noch offen ist -->
                    <button
                        v-for="f in transferFilters"
                        :key="f.value"
                        type="button"
                        class="bank-pill"
                        :class="['bank-pill--' + f.tone, { 'bank-pill--active': transferFilter === f.value }]"
                        @click="transferFilter = f.value"
                    >
                        {{ f.label }}
                        <span class="bank-pill__count">{{ f.count }}</span>
                    </button>
                    <v-spacer />
                    <v-btn variant="text" :loading="reconciling" @click="runReconcile"><v-icon start>mdi-refresh</v-icon>
                        {{ t('BankingView.transfers.reconcile') }}
                    </v-btn>
                    <v-btn
                        v-if="draftCount > 0"
                        color="primary" variant="flat" size="large"
                        :loading="transfers.loading.value"
                        :title="t('BankingView.transfers.submitAllHint', { count: draftCount })"
                        @click="confirmSubmitAllDrafts"
                    >
                        <v-icon start>mdi-send</v-icon>
                        {{ t('BankingView.transfers.submitAll', { count: draftCount }) }} · {{ formatCurrency(draftTotal) }}
                    </v-btn>
                </div>

                <v-card rounded="lg" elevation="0" border>
                    <v-data-table
                        v-model="selectedIds"
                        :headers="transferHeaders"
                        :items="filteredTransferOrders"
                        :loading="transfers.loading.value"
                        :items-per-page="50"
                        hover
                        show-select
                        return-object
                        item-value="id"
                    >
                        <template #item.status="{ item }">
                            <div>
                                <v-chip :color="transferStatusColor(item.status)" size="small" variant="tonal">
                                    {{ t('BankingView.transfers.status' + capitalize(item.status)) }}
                                </v-chip>
                                <div v-if="item.status === 'executed' && item.executed_at" class="text-caption text-success mt-1">{{ formatDateShort(item.executed_at) }}</div>
                                <div v-else-if="item.status === 'submitted' && item.submitted_at" class="text-caption text-disabled mt-1">{{ formatDateShort(item.submitted_at) }}</div>
                            </div>
                        </template>
                        <template #item.amount="{ item }">
                            <span class="font-weight-semibold">{{ formatCurrency(item.amount) }}</span>
                        </template>
                        <template #item.remote_name="{ item }">
                            <div>
                                <div class="font-weight-medium text-body-2">{{ item.remote_name }}</div>
                                <div class="text-caption text-disabled">{{ formatIban(item.remote_iban) }}</div>
                            </div>
                        </template>
                        <template #item.itime="{ item }">
                            <span class="text-caption text-disabled">{{ formatDateShort(item.itime) }}</span>
                        </template>
                        <template #item.actions="{ item }">
                            <div class="d-flex ga-1">
                                <v-btn v-if="sendableStatuses.includes(item.status)" icon="mdi-pencil" size="small" variant="text" @click="editTransfer(item)" />
                                <v-btn v-if="sendableStatuses.includes(item.status)" icon="mdi-send" size="small" variant="text" color="primary" @click="confirmSubmitTransfer(item)" />
                                <v-btn v-if="item.status !== 'executed'" icon="mdi-delete" size="small" variant="text" color="error" @click="confirmDeleteTransfer(item)" />
                                <v-btn
                                    v-if="['submitted','executed'].includes(item.status)"
                                    icon="mdi-printer"
                                    size="small" variant="text"
                                    :title="t('BankingView.utils.printConfirmation')"
                                    @click="bankUtils.printTransferConfirmation(item.id).catch(e => alerts.error(e.message))"
                                />
                            </div>
                        </template>
                        <template #no-data>
                            <BankEmptyState icon="mdi-bank-transfer-out" :title="t('BankingView.transfers.noOrders')" :text="t('BankingView.transfers.emptyText')">
                                <v-btn color="primary" variant="flat" size="large" @click="openNewTransfer()"><v-icon start>mdi-plus</v-icon>{{ t('BankingView.transfers.newTransfer') }}</v-btn>
                                <v-btn color="primary" variant="tonal" size="large" class="ml-2" @click="activeTab = 'templates'"><v-icon start>mdi-content-copy</v-icon>{{ t('BankingView.templates.title') }}</v-btn>
                            </BankEmptyState>
                        </template>
                    </v-data-table>
                </v-card>
            </v-window-item>

            <!-- ── LIQUIDITÄT ── -->
            <v-window-item value="liquidity">
                <BankEmptyState v-if="!selectedAccountId" icon="mdi-bank-outline" :title="t('BankingView.overview.noAccounts')" />
                <template v-else>
                    <div class="tab-toolbar">
                        <span class="bank-heading">{{ t('BankingView.liquidity.forecast') }}</span>
                        <v-spacer />
                        <v-btn variant="tonal" color="deep-orange"
                               :loading="bankUtils.aiForecastLoading.value" @click="loadAIForecast"><v-icon start>mdi-brain</v-icon>
                            {{ t('BankingView.liquidity.aiButton') }}
                        </v-btn>
                        <v-btn variant="text" :loading="bankUtils.forecastLoading.value" @click="loadForecast"><v-icon start>mdi-refresh</v-icon>
                            {{ t('BankingView.liquidity.refresh') }}
                        </v-btn>
                    </div>

                    <!-- Was die Kurve bedeutet, in drei Zahlen -->
                    <div v-if="forecastSummary" class="bank-tiles mb-4">
                        <div class="bank-tile">
                            <div class="bank-tile__label">{{ t('BankingView.liquidity.today') }}</div>
                            <div class="bank-tile__value">{{ formatCurrency(forecastSummary.start) }}</div>
                            <div class="bank-tile__sub">{{ formatDateShort(forecastSummary.startDate) }}</div>
                        </div>
                        <div class="bank-tile" :class="forecastSummary.min < 0 ? 'bank-tile--error' : 'bank-tile--ok'">
                            <div class="bank-tile__label">{{ t('BankingView.liquidity.minBalance') }}</div>
                            <div class="bank-tile__value">{{ formatCurrency(forecastSummary.min) }}</div>
                            <div class="bank-tile__sub">{{ formatDateShort(forecastSummary.minDate) }}</div>
                        </div>
                        <div class="bank-tile" :class="forecastSummary.end < 0 ? 'bank-tile--error' : 'bank-tile--ok'">
                            <div class="bank-tile__label">{{ t('BankingView.liquidity.endBalance') }}</div>
                            <div class="bank-tile__value">{{ formatCurrency(forecastSummary.end) }}</div>
                            <div class="bank-tile__sub">{{ formatDateShort(forecastSummary.endDate) }}</div>
                        </div>
                    </div>
                    <v-alert v-if="forecastSummary && forecastSummary.firstNegative" type="warning" variant="tonal" rounded="lg" class="mb-4">
                        {{ t('BankingView.liquidity.shortfall', { date: formatDateShort(forecastSummary.firstNegative) }) }}
                    </v-alert>

                    <v-card v-if="bankUtils.forecast.value.length || bankUtils.aiForecast.value.length" rounded="lg" elevation="0" border class="mb-4 pa-3">
                        <LineChart :data="forecastChartData" :options="forecastChartOptions" style="height:260px" />
                    </v-card>

                    <!-- Kompakttabelle: nur Tage mit Bewegung + erster/letzter Tag -->
                    <v-card rounded="lg" elevation="0" border>
                        <v-data-table
                            :headers="forecastHeaders"
                            :items="forecastTableRows"
                            :items-per-page="20"
                            density="compact"
                        >
                            <template #item.date="{ item }">
                                <span class="text-body-2">{{ item.label || formatDateShort(item.date) }}</span>
                            </template>
                            <template #item.delta="{ item }">
                                <span v-if="item.delta !== 0" :class="item.delta > 0 ? 'text-success font-weight-medium' : 'text-error font-weight-medium'">
                                    {{ item.delta > 0 ? '+ ' : '− ' }}{{ formatCurrency(Math.abs(item.delta)) }}
                                </span>
                                <span v-else class="text-disabled">—</span>
                            </template>
                            <template #item.balance="{ item }">
                                <span :class="item.balance >= 0 ? 'text-success' : 'text-error'" class="font-weight-medium">
                                    {{ formatCurrency(item.balance) }}
                                </span>
                            </template>
                            <template #item.ai_balance="{ item }">
                                <span v-if="item.ai_balance !== null"
                                      :class="item.ai_balance >= 0 ? 'text-deep-orange' : 'text-error'"
                                      class="font-weight-medium">
                                    {{ formatCurrency(item.ai_balance) }}
                                </span>
                                <span v-else class="text-disabled">—</span>
                            </template>
                            <template #no-data>
                                <div class="text-center pa-6 text-disabled">{{ t('BankingView.liquidity.noForecast') }}</div>
                            </template>
                        </v-data-table>
                    </v-card>
                </template>
            </v-window-item>

            <!-- ── LASTSCHRIFTEN ── -->
            <v-window-item value="directdebits">
                <div class="tab-toolbar">
                    <span class="bank-heading">{{ t('BankingView.directdebit.intro') }}</span>
                    <v-spacer />
                    <v-btn v-if="bankUtils.directDebits.value.length > 0" color="primary" variant="flat" size="large" @click="openNewDirectDebit"><v-icon start>mdi-plus</v-icon>
                        {{ t('BankingView.directdebit.newOrder') }}
                    </v-btn>
                </div>
                <v-card rounded="lg" elevation="0" border>
                    <v-data-table
                        :headers="ddHeaders"
                        :items="bankUtils.directDebits.value"
                        :loading="bankUtils.ddLoading.value"
                        :items-per-page="50"
                        hover
                    >
                        <template #item.status="{ item }">
                            <v-chip :color="transferStatusColor(item.status)" size="small" variant="tonal">
                                {{ t('BankingView.transfers.status' + capitalize(item.status)) }}
                            </v-chip>
                        </template>
                        <template #item.amount="{ item }">
                            <span class="font-weight-semibold">{{ formatCurrency(item.amount) }}</span>
                        </template>
                        <template #item.actions="{ item }">
                            <div class="d-flex ga-1">
                                <v-btn
                                    v-if="item.status === 'draft'"
                                    size="small" variant="flat" color="primary"
                                    :title="t('BankingView.directdebit.submit')"
                                    @click="confirmSubmitDD(item)"
                                >
                                    <v-icon>mdi-send</v-icon>
                                </v-btn>
                                <v-btn v-if="item.status === 'draft'" icon="mdi-delete" size="small" variant="text" color="error" @click="confirmDeleteDD(item)" />
                            </div>
                        </template>
                        <template #no-data>
                            <BankEmptyState icon="mdi-bank-minus" :title="t('BankingView.directdebit.noOrders')" :text="t('BankingView.directdebit.emptyText')">
                                <v-btn color="primary" variant="flat" size="large" @click="openNewDirectDebit"><v-icon start>mdi-plus</v-icon>{{ t('BankingView.directdebit.newOrder') }}</v-btn>
                            </BankEmptyState>
                        </template>
                    </v-data-table>
                </v-card>
            </v-window-item>

            <!-- ── VORLAGEN ── -->
            <v-window-item value="templates">
                <TemplatesTab
                    ref="templatesTab"
                    :store="tmplStore"
                    :accounts="banking.accounts.value"
                    :selected-account-id="selectedAccountId"
                    :transfer-orders="transfers.transferOrders.value"
                    @created="onTemplateTransfersCreated"
                />
            </v-window-item>

            <!-- ── DAUERAUFTRÄGE ── -->
            <v-window-item value="standing">
                <div class="tab-toolbar">
                    <span class="bank-heading">{{ t('BankingView.standing.intro') }}</span>
                    <v-spacer />
                    <v-btn v-if="soStore.standingOrders.value.length > 0" color="primary" variant="flat" size="large" @click="openNewStandingOrder()"><v-icon start>mdi-plus</v-icon>
                        {{ t('BankingView.standing.newOrder') }}
                    </v-btn>
                </div>
                <v-card rounded="lg" elevation="0" border>
                    <v-data-table
                        :headers="standingHeaders"
                        :items="soStore.standingOrders.value"
                        :loading="soStore.loading.value"
                        :items-per-page="50"
                        hover
                    >
                        <template #item.status="{ item }">
                            <v-chip :color="soStatusColor(item.status)" size="small" variant="tonal">
                                {{ t('BankingView.standing.status' + capitalize(item.status)) }}
                            </v-chip>
                        </template>
                        <template #item.amount="{ item }">
                            <span class="font-weight-semibold">{{ formatCurrency(item.amount) }}</span>
                        </template>
                        <template #item.frequency="{ item }">
                            {{ t('BankingView.standing.freq' + capitalize(item.frequency)) }}
                        </template>
                        <template #item.next_execution_date="{ item }">
                            <div :class="isOverdue(item.next_execution_date) ? 'text-error font-weight-medium' : ''">
                                {{ formatDateShort(item.next_execution_date) }}
                            </div>
                            <div v-if="item.status === 'active' && dueLabel(item.next_execution_date)" class="text-caption" :class="isOverdue(item.next_execution_date) ? 'text-error' : ''">
                                {{ dueLabel(item.next_execution_date) }}
                            </div>
                        </template>
                        <template #item.actions="{ item }">
                            <div class="d-flex ga-1">
                                <v-btn
                                    v-if="item.status === 'active'"
                                    size="small" variant="flat" color="primary"
                                    :title="t('BankingView.standing.execute')"
                                    @click="runStandingOrder(item)"
                                >
                                    <v-icon>mdi-send</v-icon>
                                </v-btn>
                                <v-btn icon="mdi-pencil" size="small" variant="text" @click="editStandingOrder(item)" />
                                <v-btn
                                    :icon="item.status === 'active' ? 'mdi-pause' : 'mdi-play'"
                                    size="small" variant="text"
                                    :color="item.status === 'active' ? 'warning' : 'success'"
                                    @click="toggleStandingOrderStatus(item)"
                                />
                                <v-btn icon="mdi-delete" size="small" variant="text" color="error" @click="confirmDeleteStandingOrder(item)" />
                            </div>
                        </template>
                        <template #no-data>
                            <BankEmptyState icon="mdi-repeat" :title="t('BankingView.standing.noOrders')" :text="t('BankingView.standing.emptyText')">
                                <v-btn color="primary" variant="flat" size="large" @click="openNewStandingOrder()"><v-icon start>mdi-plus</v-icon>{{ t('BankingView.standing.newOrder') }}</v-btn>
                            </BankEmptyState>
                        </template>
                    </v-data-table>
                </v-card>
            </v-window-item>

            <!-- ── EINZUGSERMÄCHTIGUNGEN ── -->
            <v-window-item value="mandates">
                <div class="tab-toolbar">
                    <span class="bank-heading">{{ t('BankingView.mandate.intro') }}</span>
                    <v-spacer />
                    <v-btn v-if="soStore.mandates.value.length > 0" color="primary" variant="flat" size="large" @click="openNewMandate()"><v-icon start>mdi-plus</v-icon>
                        {{ t('BankingView.mandate.newMandate') }}
                    </v-btn>
                </div>
                <v-card rounded="lg" elevation="0" border>
                    <v-data-table
                        :headers="mandateHeaders"
                        :items="soStore.mandates.value"
                        :loading="soStore.loading.value"
                        :items-per-page="50"
                        hover
                    >
                        <template #item.status="{ item }">
                            <v-chip :color="item.status === 'active' ? 'success' : 'default'" size="small" variant="tonal">
                                {{ t('BankingView.mandate.status' + capitalize(item.status)) }}
                            </v-chip>
                        </template>
                        <template #item.max_amount="{ item }">
                            <span v-if="item.max_amount">{{ formatCurrency(item.max_amount) }}</span>
                            <span v-else class="text-disabled">—</span>
                        </template>
                        <template #item.revoked_date="{ item }">
                            <span v-if="item.revoked_date" class="text-error">{{ formatDateShort(item.revoked_date) }}</span>
                            <span v-else class="text-disabled">—</span>
                        </template>
                        <template #item.actions="{ item }">
                            <div class="d-flex ga-1">
                                <v-btn icon="mdi-pencil" size="small" variant="text" @click="editMandate(item)" />
                                <v-btn
                                    v-if="item.status === 'active'"
                                    icon="mdi-cancel"
                                    size="small" variant="text" color="warning"
                                    :title="t('BankingView.mandate.revoke')"
                                    @click="confirmRevokeMandate(item)"
                                />
                                <v-btn icon="mdi-delete" size="small" variant="text" color="error" @click="confirmDeleteMandate(item)" />
                            </div>
                        </template>
                        <template #no-data>
                            <BankEmptyState icon="mdi-file-sign" :title="t('BankingView.mandate.noMandates')" :text="t('BankingView.mandate.emptyText')">
                                <v-btn color="primary" variant="flat" size="large" @click="openNewMandate()"><v-icon start>mdi-plus</v-icon>{{ t('BankingView.mandate.newMandate') }}</v-btn>
                            </BankEmptyState>
                        </template>
                    </v-data-table>
                </v-card>
            </v-window-item>

            <!-- ── ABGLEICH ── -->
            <v-window-item value="reconciliation">
                <v-row v-if="selectedAccountId">
                    <v-col cols="12" lg="6">
                        <v-card rounded="lg" elevation="0" border>
                            <v-card-title class="d-flex align-center text-body-1 font-weight-semibold pa-3">
                                {{ t('BankingView.reconciliation.bankTransactions') }}
                                <v-spacer />
                                <v-btn color="primary" variant="flat" :loading="matching.loading.value" @click="runAutoMatchAction"><v-icon start>mdi-auto-fix</v-icon>
                                    {{ t('BankingView.reconciliation.autoMatch') }}
                                </v-btn>
                            </v-card-title>
                            <v-divider />
                            <div v-if="selectedForBooking.length > 0" class="pa-2 bg-primary-lighten-5 d-flex align-center">
                                <span class="font-weight-medium">{{ t('BankingView.reconciliation.selectedCount', { n: selectedForBooking.length }) }}</span>
                                <v-spacer />
                                <v-btn color="primary" variant="flat" @click="bookSelectedAction">
                                    {{ t('BankingView.reconciliation.bookSelected') }}
                                </v-btn>
                            </div>
                            <v-list density="compact" class="recon-list">
                                <v-list-item v-if="unmatchedTransactions.length === 0" class="text-center text-disabled py-6">
                                    {{ t('BankingView.transactions.noTransactions') }}
                                </v-list-item>
                                <v-list-item
                                    v-for="bt in unmatchedTransactions"
                                    :key="bt.id"
                                    :class="{ 'selected-tx': selectedTransaction?.id === bt.id }"
                                    rounded="0"
                                    @click="selectTransaction(bt)"
                                >
                                    <template #prepend>
                                        <v-checkbox-btn v-if="bt.match_status === 'matched'" v-model="selectedForBooking" :value="bt.id" density="compact" />
                                        <v-icon v-else :color="bt.amount >= 0 ? 'success' : 'error'" size="18">
                                            {{ bt.amount >= 0 ? 'mdi-arrow-down-circle' : 'mdi-arrow-up-circle' }}
                                        </v-icon>
                                    </template>
                                    <v-list-item-title class="d-flex align-center text-body-2">
                                        <span :class="bt.amount >= 0 ? 'text-success font-weight-semibold' : 'text-error font-weight-semibold'">{{ formatCurrency(bt.amount) }}</span>
                                        <span class="mx-2 text-disabled">·</span>
                                        <span class="text-truncate">{{ bt.remote_name || bt.purpose }}</span>
                                        <v-spacer />
                                        <v-btn
                                            v-if="bt.match_status === 'unmatched'"
                                            icon="mdi-file-document-plus"
                                            size="x-small"
                                            variant="text"
                                            color="primary"
                                            :title="t(bt.amount < 0 ? 'BankingView.reconciliation.createApTitle' : 'BankingView.reconciliation.createCreditTitle')"
                                            @click.stop="openApDialog(bt)"
                                        />
                                        <span class="text-caption text-disabled text-no-wrap">{{ formatDateShort(bt.transdate) }}</span>
                                    </v-list-item-title>
                                    <v-list-item-subtitle v-if="bt.match_status === 'matched' && bt.matched_invoice" class="text-caption text-success">
                                        ↔ {{ bt.matched_invoice }}
                                    </v-list-item-subtitle>
                                </v-list-item>
                            </v-list>
                        </v-card>
                    </v-col>

                    <v-col cols="12" lg="6">
                        <v-card rounded="lg" elevation="0" border>
                            <v-card-title class="d-flex align-center text-body-1 font-weight-semibold pa-3">
                                {{ t('BankingView.reconciliation.openInvoices') }}
                                <v-tabs v-model="invoiceTab" density="compact" class="ml-2">
                                    <v-tab value="receivables" size="small">{{ t('BankingView.reconciliation.receivables') }}</v-tab>
                                    <v-tab value="payables" size="small">{{ t('BankingView.reconciliation.payables') }}</v-tab>
                                </v-tabs>
                                <v-spacer />
                                <v-text-field v-model="invoiceSearch" :placeholder="t('BankingView.reconciliation.searchInvoices')" density="compact" variant="outlined" rounded="lg" hide-details clearable prepend-inner-icon="mdi-magnify" style="max-width:240px" />
                            </v-card-title>
                            <v-divider />
                            <v-list density="compact" class="recon-list">
                                <BankEmptyState
                                    v-if="filteredInvoices.length === 0"
                                    icon="mdi-check-circle-outline"
                                    :title="t('BankingView.reconciliation.noOpenInvoices')"
                                    :text="selectedTransaction ? '' : t('BankingView.reconciliation.pickHint')"
                                />
                                <v-list-item
                                    v-for="inv in filteredInvoices"
                                    :key="inv.id"
                                    rounded="0"
                                    @click="matchInvoiceToTransaction(inv)"
                                >
                                    <v-list-item-title class="d-flex align-center text-body-2">
                                        <span class="font-weight-medium">{{ inv.invnumber }}</span>
                                        <span class="mx-2 text-disabled">·</span>
                                        <span class="text-truncate">{{ inv.customer_name || inv.vendor_name }}</span>
                                        <v-spacer />
                                        <span :class="invoiceTab === 'receivables' ? 'text-success font-weight-semibold' : 'text-error font-weight-semibold'" class="text-no-wrap">
                                            {{ formatCurrency(inv.open_amount) }}
                                        </span>
                                    </v-list-item-title>
                                    <v-list-item-subtitle class="text-caption text-disabled">
                                        {{ t('BankingView.reconciliation.dueDate') }}: {{ formatDateShort(inv.duedate) }}
                                    </v-list-item-subtitle>
                                </v-list-item>
                            </v-list>
                        </v-card>
                    </v-col>
                </v-row>
                <v-alert v-else type="info" variant="tonal" rounded="lg">{{ t('BankingView.overview.noAccounts') }}</v-alert>
            </v-window-item>

            <!-- ── KONTEN ── -->
            <v-window-item value="accounts">
                <v-alert v-if="!banking.loading.value && banking.accounts.value.length === 0" type="info" variant="tonal" rounded="lg" class="mb-4">
                    {{ t('BankingView.overview.noAccounts') }}
                </v-alert>
                <v-row>
                    <v-col v-for="account in banking.accounts.value" :key="account.id" cols="12" md="6" lg="4">
                        <v-card rounded="xl" elevation="0" border class="account-card" :class="{ 'account-card--active': account.id === selectedAccountId }" @click="selectedAccountId = account.id; activeTab = 'transactions'">
                            <v-card-title class="d-flex align-center pa-4">
                                <v-avatar color="primary" size="40" class="mr-3">
                                    <v-icon color="white">mdi-bank</v-icon>
                                </v-avatar>
                                <div>
                                    <div class="text-body-1 font-weight-semibold">{{ account.name }}</div>
                                    <div class="text-caption text-disabled">{{ formatIban(account.iban) }}</div>
                                </div>
                                <v-spacer />
                                <v-chip v-if="account.bank_access" :color="account.bank_access_ready ? 'success' : 'warning'" size="small" variant="tonal">{{ account.bank_access === 'ebics' ? 'EBICS' : 'FinTS' }}</v-chip>
                            </v-card-title>
                            <v-divider />
                            <v-card-text class="pa-4">
                                <div class="text-h4 font-weight-bold mb-1" :class="account.balance >= 0 ? 'text-primary' : 'text-error'">
                                    {{ formatCurrency(account.balance) }}
                                </div>
                                <div class="d-flex flex-wrap ga-4 text-body-2">
                                    <span><v-icon size="18" color="success">mdi-arrow-down-bold</v-icon> {{ formatCurrency(account.income_this_month) }}</span>
                                    <span><v-icon size="18" color="warning">mdi-arrow-up-bold</v-icon> {{ formatCurrency(account.expenses_this_month) }}</span>
                                    <span v-if="account.unmatched_count > 0" class="text-warning">{{ account.unmatched_count }} {{ t('BankingView.overview.unmatched') }}</span>
                                </div>
                            </v-card-text>
                            <v-card-actions class="px-4 pb-3" @click.stop>
                                <v-btn variant="text" color="primary" @click="selectedAccountId = account.id; activeTab = 'transactions'"><v-icon start>mdi-format-list-bulleted</v-icon>
                                    {{ t('BankingView.transactions.title') }}
                                </v-btn>
                                <v-spacer />
                                <v-btn variant="text" @click="openBankAccess(account)"><v-icon start>mdi-cog</v-icon>
                                    {{ account.bank_access ? t('BankingView.access.edit') : t('BankingView.access.setup') }}
                                </v-btn>
                                <v-btn v-if="account.bank_access_ready" variant="flat" color="primary" @click="openSyncDialog(account)"><v-icon start>mdi-sync</v-icon>
                                    {{ t('BankingView.overview.syncShort') }}
                                </v-btn>
                            </v-card-actions>
                        </v-card>
                    </v-col>
                </v-row>
            </v-window-item>
        </v-window>
    </v-container>

    <!-- ══════════════════════ DIALOGE ══════════════════════ -->

    <!-- Bankzugang: FinTS oder EBICS -->
    <BankAccessDialog ref="bankAccessDialog" @changed="banking.fetchAccounts()" />

    <!-- Sync (PIN) -->
    <v-dialog v-model="showSyncDialog" max-width="420" persistent>
        <v-card rounded="xl">
            <BankDialogHead icon="mdi-sync" @close="closeSyncDialog()">{{ t('BankingView.sync.title') }}</BankDialogHead>
            <v-card-text class="pa-5 bank-form">
                <div class="text-body-1 mb-3">{{ syncAccount?.name }} — {{ formatIban(syncAccount?.iban) }}</div>
                <password-field variant="outlined" v-model="syncPin" :label="t('BankingView.sync.pin')" :hint="t('BankingView.sync.pinHint')" persistent-hint autocomplete="off" class="mb-3" @keyup.enter="startSync" />
                <div class="d-flex align-center">
                    <v-checkbox v-model="rememberPin" :label="t('BankingView.sync.rememberPin')" density="compact" hide-details />
                    <v-btn v-if="syncAccount?.has_saved_pin" size="x-small" variant="text" color="error" class="ml-2" @click="deleteSavedPin">{{ t('BankingView.sync.deletePin') }}</v-btn>
                </div>
            </v-card-text>
            <v-card-actions class="pa-4">
                <v-spacer />
                <v-btn variant="text" size="large" @click="closeSyncDialog">{{ t('BankingView.sync.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" size="large" :loading="banking.loading.value" @click="startSync">{{ t('BankingView.sync.start') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>

    <!-- TAN (Sync) -->
    <v-dialog v-model="showTanDialog" max-width="420" persistent>
        <v-card rounded="xl">
            <BankDialogHead icon="mdi-cellphone-key" @close="showTanDialog = false">{{ banking.tanChallenge.decoupled ? t('BankingView.tan.titleDecoupled') : t('BankingView.tan.title') }}</BankDialogHead>
            <v-card-text class="pa-5 bank-form">
                <div v-if="banking.tanChallenge.challenge" class="mb-3">
                    <div class="bank-form__hint">{{ t('BankingView.tan.challenge') }}</div>
                    <div class="text-body-1 font-weight-medium">{{ banking.tanChallenge.challenge }}</div>
                </div>
                <v-alert v-if="banking.tanChallenge.decoupled" type="info" variant="tonal" density="compact">
                    {{ banking.tanChallenge.message || t('BankingView.tan.decoupledHint') }}
                </v-alert>
                <v-text-field variant="outlined" v-else v-model="tanInput" :label="t('BankingView.tan.tanInput')" type="text" inputmode="numeric" autocomplete="one-time-code" @keyup.enter="submitTanAction" />
            </v-card-text>
            <v-card-actions class="pa-4">
                <v-spacer />
                <v-btn variant="text" size="large" @click="showTanDialog = false">{{ t('BankingView.tan.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" size="large" :loading="banking.loading.value" @click="submitTanAction">
                    {{ banking.tanChallenge.decoupled ? t('BankingView.tan.continue') : t('BankingView.tan.submit') }}
                </v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>

    <!-- Überweisung: Neu/Bearbeiten -->
    <v-dialog v-model="showTransferDialog" max-width="640" persistent>
        <v-card rounded="xl">
            <BankDialogHead icon="mdi-bank-transfer-out" @close="showTransferDialog = false">{{ editingId ? t('BankingView.transfers.editTransfer') : t('BankingView.transfers.newTransfer') }}</BankDialogHead>
            <v-card-text class="pa-5 bank-form">
                <v-select variant="outlined" v-model="transferForm.bank_account_id" :items="banking.accounts.value" item-title="name" item-value="id" :label="t('BankingView.transfers.fromAccount')" class="mb-3" />
                <RecipientAutocomplete v-if="!editingId" v-model="recipient" class="mb-2" />
                <div v-if="recipient" class="mb-3 bank-picked">
                    <v-chip size="x-small" :color="recipient.recipient_type === 'customer' ? 'primary' : 'secondary'" variant="tonal" class="mr-3">
                        {{ recipient.recipient_type === 'customer' ? t('BankingView.transfers.customerShort') : t('BankingView.transfers.vendorShort') }}
                    </v-chip>
                    <div class="flex-grow-1">
                        <div class="text-body-2 font-weight-medium">{{ recipient.name }}</div>
                        <div class="bank-form__hint">{{ recipient.number }}</div>
                    </div>
                    <v-btn icon="mdi-close-circle" size="small" variant="text" @click="clearRecipient" />
                </div>
                <v-text-field variant="outlined" v-if="!recipient" v-model="transferForm.remote_name" :label="t('BankingView.transfers.recipientName')" class="mb-3" />
                <v-text-field variant="outlined" v-model="transferForm.remote_iban" :label="t('BankingView.transfers.recipientIban')" :error-messages="ibanError ? [ibanError] : []" :hint="ibanHint" :persistent-hint="!!ibanHint" class="mb-3" @blur="autofillBicFromIban">
                    <template v-if="ibanValid" #append-inner><v-icon color="success">mdi-check-circle</v-icon></template>
                </v-text-field>
                <v-text-field variant="outlined" v-model="transferForm.remote_bic" :label="t('BankingView.transfers.recipientBic')" :error-messages="bicError ? [bicError] : []" :hint="bicAutoFillHint" :persistent-hint="!!bicAutoFillHint" class="mb-3" />
                <v-row dense>
                    <v-col cols="6">
                        <v-text-field variant="outlined" v-model.number="transferForm.amount" :label="t('BankingView.transfers.amount')" type="number" min="0.01" step="0.01" prefix="EUR" />
                    </v-col>
                    <v-col cols="6">
                        <v-text-field variant="outlined" v-model="transferForm.execution_date" :label="t('BankingView.transfers.executionDate')" :hint="t('BankingView.transfers.executionDateHint')" :persistent-hint="!!transferForm.execution_date" :error-messages="executionDateError ? [executionDateError] : []" :disabled="!!transferForm.instant" :min="todayIso" :max="maxExecutionDateIso" type="date" clearable />
                    </v-col>
                </v-row>
                <v-text-field variant="outlined" v-model="transferForm.purpose" :label="t('BankingView.transfers.purpose')" :hint="t('BankingView.transfers.purposeHint')" persistent-hint counter="140" maxlength="140" class="mb-2" />
                <v-checkbox v-model="transferForm.instant" :label="t('BankingView.transfers.instantLabel')" :hint="t('BankingView.transfers.instantHint')" :disabled="!!transferForm.execution_date" density="compact" hide-details />
                <!-- Als Vorlage speichern -->
                <v-divider class="my-3" />
                <v-checkbox v-model="transferForm.saveAsTemplate" :label="t('BankingView.templates.saveAsTemplate')" density="compact" hide-details class="mb-2" />
                <v-expand-transition>
                    <v-row v-if="transferForm.saveAsTemplate" dense>
                        <v-col cols="6">
                            <v-text-field variant="outlined" v-model="transferForm.templateName" :label="t('BankingView.templates.templateName')" density="compact" hide-details />
                        </v-col>
                        <v-col cols="6">
                            <v-select variant="outlined" v-model="transferForm.templateGroupId" :items="tmplStore.groups.value" item-title="name" item-value="id" :label="t('BankingView.templates.groupAssign')" density="compact" hide-details clearable />
                        </v-col>
                    </v-row>
                </v-expand-transition>
            </v-card-text>
            <v-card-actions class="pa-4">
                <v-spacer />
                <v-btn variant="text" size="large" @click="showTransferDialog = false">{{ t('BankingView.sync.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" size="large" :disabled="!canSave" @click="saveTransfer">{{ t('BankingView.transfers.save') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>

    <!-- PIN für Überweisung -->
    <v-dialog v-model="showPinDialog" max-width="400" persistent>
        <v-card rounded="xl">
            <BankDialogHead icon="mdi-send" @close="closePinDialog()">{{ isBatchSubmit ? t('BankingView.transfers.submitBatch') : t('BankingView.transfers.submit') }}</BankDialogHead>
            <v-card-text class="pa-5 bank-form">
                <div class="mb-3 pa-3 bank-picked text-body-2">
                    <span v-if="isBatchSubmit">{{ t('BankingView.transfers.batchSummary', { count: batchSubmitIds.length, total: formatCurrency(batchSubmitTotal) }) }}</span>
                    <span v-else><strong>{{ submitTarget?.remote_name }}</strong> — {{ formatCurrency(submitTarget?.amount) }}</span>
                </div>
                <password-field variant="outlined" v-model="submitPin" :label="t('BankingView.sync.pin')" :hint="t('BankingView.sync.pinHint')" persistent-hint autocomplete="off" @keyup.enter="executeSubmitTransfer" />
                <div class="d-flex align-center mt-2">
                    <v-checkbox v-model="rememberTransferPin" :label="t('BankingView.sync.rememberPin')" density="compact" hide-details />
                    <v-btn
                        v-if="submitAccountHasSavedPin"
                        size="x-small" variant="text" color="error" class="ml-2"
                        @click="banking.deleteBankingPin(submitBankAccountId).then(() => { banking.fetchAccounts(); alerts.info(t('BankingView.sync.pinDeleted')) }).catch(e => alerts.error(e.message))"
                    >{{ t('BankingView.sync.deletePin') }}</v-btn>
                </div>
            </v-card-text>
            <v-card-actions class="pa-4">
                <v-spacer />
                <v-btn variant="text" size="large" @click="closePinDialog">{{ t('BankingView.sync.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" size="large" :loading="transfers.loading.value" @click="executeSubmitTransfer">{{ t('BankingView.transfers.submit') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>

    <!-- Unterschrifts-Passwort für Überweisungen per EBICS -->
    <v-dialog v-model="showEbicsSignDialog" max-width="480" persistent>
        <v-card rounded="xl">
            <BankDialogHead icon="mdi-draw-pen" @close="closeEbicsSignDialog()">{{ ebicsSignOrders.length > 1 ? t('BankingView.transfers.submitBatch') : t('BankingView.transfers.submit') }}</BankDialogHead>
            <v-card-text class="pa-5 bank-form">
                <div class="mb-3 pa-3 bank-picked text-body-1">
                    <span v-if="ebicsSignOrders.length > 1">{{ t('BankingView.transfers.batchSummary', { count: ebicsSignOrders.length, total: formatCurrency(ebicsSignTotal) }) }}</span>
                    <span v-else><strong>{{ ebicsSignOrders[0]?.remote_name }}</strong> — {{ formatCurrency(ebicsSignOrders[0]?.amount) }}</span>
                </div>
                <password-field variant="outlined" v-model="ebicsSignPassword" :label="t('BankingView.ebics.signPassword')" :hint="t('BankingView.ebics.signPasswordAsk')" persistent-hint autocomplete="off" autofocus data-test="ebics-sign-pw" @keyup.enter="executeEbicsSubmit" />
                <div class="text-body-2 mt-3">{{ ebicsSignDirect ? t('BankingView.ebics.sendDirectHint') : t('BankingView.ebics.sendReleaseHint') }}</div>
            </v-card-text>
            <v-card-actions class="pa-4">
                <v-spacer />
                <v-btn variant="text" size="large" @click="closeEbicsSignDialog">{{ t('BankingView.sync.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" size="large" :loading="transfers.loading.value" :disabled="!ebicsSignPassword" data-test="ebics-sign-send" @click="executeEbicsSubmit">{{ t('BankingView.transfers.submit') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>

    <!-- VoP Dialog -->
    <v-dialog v-model="showVopDialog" max-width="480" persistent>
        <v-card rounded="xl">
            <BankDialogHead icon="mdi-account-question" @close="cancelVopApproval()">{{ t('BankingView.vop.title') }}</BankDialogHead>
            <v-card-text class="pa-5 bank-form">
                <v-alert type="warning" variant="tonal" density="compact" rounded="lg" class="mb-3">{{ t('BankingView.vop.mismatchHint') }}</v-alert>
                <div class="pa-3 bank-picked mb-3">
                    <div class="bank-form__hint">{{ t('BankingView.transfers.recipient') }}</div>
                    <div class="font-weight-medium">{{ submitTarget?.remote_name }}</div>
                    <div class="text-caption">{{ formatIban(submitTarget?.remote_iban) }}</div>
                </div>
                <div v-if="transfers.vopApproval.closeMatchName" class="mb-3 pa-3 bg-orange-lighten-5 rounded-lg">
                    <div class="bank-form__hint">{{ t('BankingView.vop.closeMatch') }}</div>
                    <div class="font-weight-medium">{{ transfers.vopApproval.closeMatchName }}</div>
                </div>
                <div v-if="transfers.vopApproval.naReason" class="text-caption text-warning mb-2">{{ transfers.vopApproval.naReason }}</div>
                <div v-if="transfers.vopApproval.notice" class="text-body-2 mb-2">{{ transfers.vopApproval.notice }}</div>
                <div class="bank-form__hint">{{ t('BankingView.vop.codeLabel') }}: <strong>{{ transfers.vopApproval.result }}</strong></div>
            </v-card-text>
            <v-card-actions class="pa-4">
                <v-spacer />
                <v-btn variant="text" size="large" @click="cancelVopApproval">{{ t('BankingView.vop.cancel') }}</v-btn>
                <v-btn color="warning" variant="flat" size="large" :loading="transfers.loading.value" @click="confirmVopApproval">{{ t('BankingView.vop.confirm') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>

    <!-- Lastschrift Dialog -->
    <v-dialog v-model="showDDDialog" max-width="560" persistent>
        <v-card rounded="xl">
            <BankDialogHead icon="mdi-bank-minus" @close="showDDDialog = false">{{ t('BankingView.directdebit.newOrder') }}</BankDialogHead>
            <v-card-text class="pa-5 bank-form">
                <v-select variant="outlined" v-model="ddForm.bank_account_id" :items="banking.accounts.value" item-title="name" item-value="id" :label="t('BankingView.transfers.fromAccount')" class="mb-3" />
                <v-text-field variant="outlined" v-model="ddForm.debtor_name" :label="t('BankingView.directdebit.debtor')" class="mb-3" />
                <v-text-field variant="outlined" v-model="ddForm.debtor_iban" :label="t('BankingView.directdebit.debtorIban')" class="mb-3" @blur="lookupDDDebtorBic" />
                <v-text-field variant="outlined" v-model="ddForm.debtor_bic" label="Schuldner-BIC" class="mb-3" />
                <v-text-field variant="outlined" v-model="ddForm.mandate_reference" :label="t('BankingView.directdebit.mandateRef')" class="mb-3" />
                <v-row dense>
                    <v-col cols="5">
                        <v-text-field variant="outlined" v-model.number="ddForm.amount" :label="t('BankingView.transfers.amount')" type="number" min="0.01" step="0.01" prefix="EUR" />
                    </v-col>
                    <v-col cols="4">
                        <v-text-field variant="outlined" v-model="ddForm.collection_date" :label="t('BankingView.directdebit.collectionDate')" type="date" />
                    </v-col>
                    <v-col cols="3">
                        <v-select variant="outlined" v-model="ddForm.sequence_type" :label="t('BankingView.directdebit.sequenceType')" :items="['FRST','RCUR','FNAL','OOFF']" />
                    </v-col>
                </v-row>
                <v-text-field variant="outlined" v-model="ddForm.purpose" :label="t('BankingView.transfers.purpose')" maxlength="140" class="mb-3" />
                <v-text-field variant="outlined" v-model="ddForm.creditor_id" :label="t('BankingView.directdebit.creditorId')" :hint="t('BankingView.directdebit.creditorIdHint')" persistent-hint />
            </v-card-text>
            <v-card-actions class="pa-4">
                <v-spacer />
                <v-btn variant="text" size="large" @click="showDDDialog = false">{{ t('BankingView.sync.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" size="large" :disabled="!canSaveDD" @click="saveDirectDebit">{{ t('BankingView.transfers.save') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>

    <!-- DD PIN Dialog -->
    <v-dialog v-model="showDDPinDialog" max-width="400" persistent>
        <v-card rounded="xl">
            <BankDialogHead icon="mdi-send" @close="showDDPinDialog = false">{{ t('BankingView.directdebit.submit') }}</BankDialogHead>
            <v-card-text class="pa-5 bank-form">
                <div class="mb-3 pa-3 bank-picked text-body-2">
                    <strong>{{ ddSubmitTarget?.debtor_name }}</strong> — {{ formatCurrency(ddSubmitTarget?.amount) }}
                </div>
                <password-field variant="outlined" v-model="ddPin" :label="t('BankingView.sync.pin')" autocomplete="off" class="mb-2" @keyup.enter="executeSubmitDD" />
                <v-text-field variant="outlined" v-model="ddCreditorId" :label="t('BankingView.directdebit.creditorId')" :hint="t('BankingView.directdebit.creditorIdHint')" persistent-hint />
            </v-card-text>
            <v-card-actions class="pa-4">
                <v-spacer />
                <v-btn variant="text" size="large" @click="showDDPinDialog = false">{{ t('BankingView.sync.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" size="large" @click="executeSubmitDD">{{ t('BankingView.transfers.submit') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>

    <!-- Dauerauftrag Dialog -->
    <v-dialog v-model="showSODialog" max-width="560" persistent>
        <v-card rounded="xl">
            <BankDialogHead icon="mdi-repeat" @close="showSODialog = false">{{ editingSOId ? t('BankingView.standing.editOrder') : t('BankingView.standing.newOrder') }}</BankDialogHead>
            <v-card-text class="pa-5 bank-form">
                <v-select variant="outlined" v-model="soForm.bank_account_id" :items="banking.accounts.value" item-title="name" item-value="id" :label="t('BankingView.transfers.fromAccount')" class="mb-3" />
                <v-text-field variant="outlined" v-model="soForm.remote_name" :label="t('BankingView.standing.recipient')" class="mb-3" />
                <v-text-field variant="outlined" v-model="soForm.remote_iban" :label="t('BankingView.transfers.recipientIban')" class="mb-3" />
                <v-text-field variant="outlined" v-model="soForm.remote_bic"  :label="t('BankingView.transfers.recipientBic')"  class="mb-3" />
                <v-row dense>
                    <v-col cols="6">
                        <v-text-field variant="outlined" v-model.number="soForm.amount" :label="t('BankingView.standing.amount')" type="number" min="0.01" step="0.01" prefix="EUR" />
                    </v-col>
                    <v-col cols="6">
                        <v-select variant="outlined" v-model="soForm.frequency" :label="t('BankingView.standing.frequency')" :items="freqOptions" />
                    </v-col>
                </v-row>
                <v-row dense>
                    <v-col cols="6">
                        <v-text-field variant="outlined" v-model.number="soForm.execution_day" :label="t('BankingView.standing.executionDay')" :hint="t('BankingView.standing.executionDayHint')" persistent-hint type="number" min="1" max="31" />
                    </v-col>
                    <v-col cols="6">
                        <v-text-field variant="outlined" v-model="soForm.start_date" :label="t('BankingView.standing.startDate')" type="date" />
                    </v-col>
                </v-row>
                <v-text-field variant="outlined" v-model="soForm.purpose"  :label="t('BankingView.standing.purpose')" maxlength="140" counter="140" class="mt-2 mb-3" />
                <v-text-field variant="outlined" v-model="soForm.end_date" :label="t('BankingView.standing.endDate')" type="date" clearable />
            </v-card-text>
            <v-card-actions class="pa-4">
                <v-spacer />
                <v-btn variant="text" size="large" @click="showSODialog = false">{{ t('BankingView.sync.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" size="large" :disabled="!canSaveSO" @click="saveStandingOrder">{{ t('BankingView.transfers.save') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>

    <!-- Einzugsermächtigung Dialog -->
    <v-dialog v-model="showMandateDialog" max-width="560" persistent>
        <v-card rounded="xl">
            <BankDialogHead icon="mdi-file-sign" @close="showMandateDialog = false">{{ editingMandateId ? t('BankingView.mandate.editMandate') : t('BankingView.mandate.newMandate') }}</BankDialogHead>
            <v-card-text class="pa-5 bank-form">
                <v-select variant="outlined" v-model="mandateForm.bank_account_id" :items="banking.accounts.value" item-title="name" item-value="id" :label="t('BankingView.transfers.fromAccount')" class="mb-3" />
                <v-text-field variant="outlined" v-model="mandateForm.mandate_reference" :label="t('BankingView.mandate.reference')" class="mb-3" />
                <v-text-field variant="outlined" v-model="mandateForm.creditor_name" :label="t('BankingView.mandate.creditorName')" class="mb-3" />
                <v-row dense>
                    <v-col cols="6">
                        <v-text-field variant="outlined" v-model="mandateForm.creditor_id"   :label="t('BankingView.mandate.creditorId')" />
                    </v-col>
                    <v-col cols="6">
                        <v-select variant="outlined" v-model="mandateForm.mandate_type" :label="t('BankingView.mandate.mandateType')" :items="mandateTypeOptions" />
                    </v-col>
                </v-row>
                <v-text-field variant="outlined" v-model="mandateForm.creditor_iban" :label="t('BankingView.mandate.creditorIban')" class="mt-2 mb-3" />
                <v-row dense>
                    <v-col cols="6">
                        <v-text-field variant="outlined" v-model.number="mandateForm.max_amount" :label="t('BankingView.mandate.maxAmount')" type="number" min="0" step="0.01" prefix="EUR" />
                    </v-col>
                    <v-col cols="6">
                        <v-text-field variant="outlined" v-model="mandateForm.issued_date" :label="t('BankingView.mandate.issuedDate')" type="date" />
                    </v-col>
                </v-row>
                <v-text-field variant="outlined" v-model="mandateForm.purpose" :label="t('BankingView.mandate.purpose')" maxlength="140" class="mt-2" />
            </v-card-text>
            <v-card-actions class="pa-4">
                <v-spacer />
                <v-btn variant="text" size="large" @click="showMandateDialog = false">{{ t('BankingView.sync.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" size="large" :disabled="!canSaveMandate" @click="saveMandate">{{ t('BankingView.transfers.save') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>

    <!-- TAN für Überweisung -->
    <v-dialog v-model="showTransferTanDialog" max-width="420" persistent>
        <v-card rounded="xl">
            <BankDialogHead icon="mdi-cellphone-key" @close="cancelTransferTan()">{{ transfers.tanChallenge.decoupled ? t('BankingView.tan.titleDecoupled') : t('BankingView.tan.title') }}</BankDialogHead>
            <v-card-text class="pa-5 bank-form">
                <div v-if="transfers.tanChallenge.challenge" class="mb-3">
                    <div class="bank-form__hint">{{ t('BankingView.tan.challenge') }}</div>
                    <div class="text-body-1 font-weight-medium">{{ transfers.tanChallenge.challenge }}</div>
                </div>
                <v-alert v-if="transfers.tanChallenge.decoupled" type="info" variant="tonal" density="compact">
                    {{ transfers.tanChallenge.message || t('BankingView.tan.decoupledHint') }}
                </v-alert>
                <v-text-field variant="outlined" v-else v-model="transferTanInput" :label="t('BankingView.tan.tanInput')" type="text" inputmode="numeric" autocomplete="one-time-code" @keyup.enter="submitTanForTransfer" />
            </v-card-text>
            <v-card-actions class="pa-4">
                <v-spacer />
                <v-btn variant="text" size="large" @click="cancelTransferTan">{{ t('BankingView.tan.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" size="large" :loading="transfers.loading.value" @click="submitTanForTransfer">
                    {{ transfers.tanChallenge.decoupled ? t('BankingView.tan.submitDecoupled') : t('BankingView.tan.submit') }}
                </v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { ref, reactive, computed, watch, onMounted } from 'vue'
import { useI18n } from 'vue-i18n'
import PasswordField from '@/core/components/password-field.vue'
import { useRoute, useRouter } from 'vue-router'
import { useBanking, startGlobalKeepAlive } from '../composables/useBanking.js'
import { useTransfers } from '../composables/useTransfers.js'
import { useMatching } from '../composables/useMatching.js'
import { useStandingOrders } from '../composables/useStandingOrders.js'
import { useTransferTemplates, resolvePurpose } from '../composables/useTransferTemplates.js'
import { useBankingUtils, lookupBicFromIban } from '../composables/useBankingUtils.js'
import { parseSearchAmount, amountMatcher } from '../composables/useTxSearch.js'
import { useAccounting } from '@/features/accounting/composables/useAccounting.js'
import { Line as LineChart } from 'vue-chartjs'
import { Chart as ChartJS, CategoryScale, LinearScale, PointElement, LineElement, Tooltip, Filler } from 'chart.js'
ChartJS.register(CategoryScale, LinearScale, PointElement, LineElement, Tooltip, Filler)
import RecipientAutocomplete from '../components/recipient-autocomplete.component.vue'
import BookingDialog from '../components/booking-dialog.component.vue'
import TransactionDocuments from '../components/transaction-documents.component.vue'
import SettlementDialog from '../components/settlement-dialog.component.vue'
import ChartBookingDialog from '../components/chart-booking-dialog.component.vue'
import SplitBookingDialog from '../components/split-booking-dialog.component.vue'
import BookingDetailDialog from '../components/booking-detail-dialog.component.vue'
import PeriodPicker from '../components/kasse.period-picker.component.vue'
import SplitLines from '../components/split-lines.component.vue'
import TemplatesTab from '../components/templates-tab.component.vue'
import BankDialogHead from '../components/bank-dialog-head.component.vue'
import BankAccessDialog from '../components/bank-access-dialog.component.vue'
import BankTxSummary from '../components/bank-tx-summary.component.vue'
import BankEmptyState from '../components/bank-empty-state.component.vue'
import { newLine, linesError } from '../composables/useSplitLines.js'
import { validateIban, validateBic, normalizeIban } from '@/core/utils/iban.js'
import NavbarView from '@/core/components/navbar/navbar.view.vue'
import * as alerts from '@/core/utils/alerts.js'
import Swal from 'sweetalert2'

const { t } = useI18n()
const route = useRoute()
const router = useRouter()
const banking   = useBanking()
const transfers  = useTransfers()
const matching   = useMatching()
const soStore    = useStandingOrders()
const tmplStore  = useTransferTemplates()
const bankUtils  = useBankingUtils()
const { searchVendors, searchAccounts } = useAccounting()

// ── Zustand ──────────────────────────────────────────────
const activeTab          = ref('transactions')
const selectedAccountId  = ref(null)
const syncingAccountId   = ref(null)

const selectedAccount = computed(() =>
    banking.accounts.value.find(a => a.id === selectedAccountId.value) ?? null
)

// ── BIC-Lookup ────────────────────────────────────────────
const bicAutoFillHint = ref('')

async function autofillBicFromIban() {
    if (!transferForm.remote_iban || transferForm.remote_bic) return
    const result = await lookupBicFromIban(transferForm.remote_iban)
    if (result?.bic) {
        transferForm.remote_bic = result.bic
        bicAutoFillHint.value = t('BankingView.utils.bicFound', { bic: result.bic })
    }
}

// ── Export ────────────────────────────────────────────────
const exportingCsv = ref(false)
const exportingPdf = ref(false)

async function doExportCsv() {
    exportingCsv.value = true
    try { await bankUtils.exportCsv(selectedAccountId.value, fromDate.value || null, toDate.value || null) }
    catch (e) { alerts.error(e.message) }
    finally { exportingCsv.value = false }
}

async function doExportPdf() {
    exportingPdf.value = true
    try { await bankUtils.exportPdf(selectedAccountId.value, fromDate.value || null, toDate.value || null) }
    catch (e) { alerts.error(e.message) }
    finally { exportingPdf.value = false }
}

// ── Multi-Sync ────────────────────────────────────────────
const syncingAll = ref(false)

async function syncAllAccounts() {
    const fintAccounts = banking.accounts.value.filter(a => a.bank_access_ready)
    if (!fintAccounts.length) return
    syncingAll.value = true
    let totalImported = 0
    for (const account of fintAccounts) {
        try {
            if (account.bank_access === 'ebics') {
                totalImported += (await banking.syncEbicsTransactions(account.id)).importedCount
                continue
            }
            const pin = await banking.loadBankingPin(account.id).catch(() => null)
            if (!pin) continue
            const result = await banking.syncTransactions(account.id, pin, null, null)
            totalImported += result.importedCount || 0
        } catch { /* einzelne Fehler überspringen */ }
    }
    await banking.fetchAccounts()
    await loadTransactions()
    syncingAll.value = false
    alerts.success(t('BankingView.utils.syncAllDone', { imported: totalImported, n: fintAccounts.length }))
}

// ── Liquidität ────────────────────────────────────────────
const forecastHeaders = computed(() => {
    const headers = [
        { title: 'Datum',                                key: 'date',       width: '110px' },
        { title: t('BankingView.liquidity.delta'),       key: 'delta',      width: '150px', align: 'end' },
        { title: t('BankingView.liquidity.balance'),     key: 'balance',    align: 'end' },
    ]
    if (bankUtils.aiForecast.value.length)
        headers.push({ title: t('BankingView.liquidity.aiForecast'), key: 'ai_balance', align: 'end' })
    return headers
})

const forecastTableRows = computed(() => {
    const data   = bankUtils.forecast.value
    const aiData = bankUtils.aiForecast.value
    const source = data.length ? data : aiData
    if (!source.length) return []

    const aiByDate = Object.fromEntries(aiData.map(d => [d.date, d]))
    const rows = source.map(r => ({
        ...r,
        ai_balance: aiByDate[r.date]?.balance ?? null,
        ai_delta:   aiByDate[r.date]?.delta   ?? null,
    }))

    const last = rows[rows.length - 1]
    return rows.filter((r, i) =>
        r.delta !== 0 || (r.ai_delta !== null && r.ai_delta !== 0) || i === 0 || r === last
    )
})

const forecastChartData = computed(() => {
    const data   = bankUtils.forecast.value
    const aiData = bankUtils.aiForecast.value

    // Wer hat Daten? AI allein als Fallback für Labels möglich
    const labelSource = data.length ? data : aiData
    const labels      = labelSource.map(d => d.label || d.date.slice(5))
    const datasets    = []

    if (data.length) {
        datasets.push({
            label: t('BankingView.liquidity.balance'),
            data: data.map(d => d.balance),
            borderColor: '#1565c0',
            backgroundColor: 'rgba(21,101,192,0.08)',
            fill: true,
            tension: 0.3,
            pointRadius: 2,
            pointHoverRadius: 5,
        })
    }

    if (aiData.length) {
        const aiByDate = Object.fromEntries(aiData.map(d => [d.date, d.balance]))
        datasets.push({
            label: t('BankingView.liquidity.aiForecast'),
            data: labelSource.map(d => aiByDate[d.date] ?? null),
            borderColor: '#e65100',
            backgroundColor: 'rgba(230,81,0,0.06)',
            fill: !data.length,  // Fläche nur wenn kein Basisforecast
            tension: 0.4,
            pointRadius: 2,
            pointHoverRadius: 5,
            borderDash: data.length ? [6, 4] : [],
            spanGaps: true,
        })
    }

    return { labels, datasets }
})

const forecastChartOptions = {
    responsive: true,
    maintainAspectRatio: false,
    plugins: { legend: { display: false } },
    scales: {
        y: { ticks: { callback: v => v.toLocaleString('de-DE', { style: 'currency', currency: 'EUR', maximumFractionDigits: 0 }) } }
    }
}

async function loadForecast() {
    if (selectedAccountId.value) await bankUtils.fetchForecast(selectedAccountId.value, 30)
}

async function loadAIForecast() {
    if (!selectedAccountId.value) return
    try {
        if (!bankUtils.forecast.value.length)
            await bankUtils.fetchForecast(selectedAccountId.value, 30)
        await bankUtils.fetchAIForecast(selectedAccountId.value, 30)
    } catch (e) {
        alerts.error(e.message)
    }
}

// ── Lastschriften ─────────────────────────────────────────
const showDDDialog     = ref(false)
const showDDPinDialog  = ref(false)
const ddSubmitTarget   = ref(null)
const ddPin            = ref('')
const ddCreditorId     = ref('')

const ddForm = reactive({
    bank_account_id: null, debtor_name: '', debtor_iban: '', debtor_bic: '',
    mandate_reference: '', amount: null, collection_date: new Date(Date.now() + 2*24*60*60*1000).toISOString().slice(0,10),
    purpose: '', sequence_type: 'RCUR', creditor_id: ''
})

const canSaveDD = computed(() =>
    !!ddForm.bank_account_id && !!ddForm.debtor_name && !!ddForm.debtor_iban
    && !!ddForm.mandate_reference && ddForm.amount > 0 && !!ddForm.purpose && !!ddForm.collection_date
)

const ddHeaders = computed(() => [
    { title: t('BankingView.transfers.status'),           key: 'status',           width: '110px' },
    { title: t('BankingView.directdebit.debtor'),         key: 'debtor_name'                       },
    { title: t('BankingView.directdebit.mandateRef'),     key: 'mandate_reference', width: '140px' },
    { title: t('BankingView.transfers.amount'),           key: 'amount',            width: '120px', align: 'end' },
    { title: t('BankingView.directdebit.collectionDate'), key: 'collection_date',   width: '130px' },
    { title: '',                                           key: 'actions',           width: '120px',  sortable: false },
])

function openNewDirectDebit() {
    Object.assign(ddForm, {
        bank_account_id: selectedAccountId.value ?? banking.accounts.value[0]?.id ?? null,
        debtor_name: '', debtor_iban: '', debtor_bic: '', mandate_reference: '',
        amount: null, collection_date: new Date(Date.now() + 2*24*60*60*1000).toISOString().slice(0,10),
        purpose: '', sequence_type: 'RCUR', creditor_id: ''
    })
    showDDDialog.value = true
    activeTab.value = 'directdebits'
}

async function lookupDDDebtorBic() {
    if (!ddForm.debtor_iban || ddForm.debtor_bic) return
    const r = await lookupBicFromIban(ddForm.debtor_iban)
    if (r?.bic) ddForm.debtor_bic = r.bic
}

async function saveDirectDebit() {
    try {
        await bankUtils.createDirectDebit(ddForm)
        showDDDialog.value = false
        await bankUtils.fetchDirectDebits(selectedAccountId.value)
    } catch (e) { alerts.error(e.message) }
}

function confirmSubmitDD(item) {
    ddSubmitTarget.value = item
    ddPin.value = ''
    ddCreditorId.value = item.creditor_id || ''
    showDDPinDialog.value = true
}

async function executeSubmitDD() {
    if (!ddPin.value) return
    try {
        const result = await bankUtils.submitDirectDebit(ddSubmitTarget.value.id, ddPin.value, ddCreditorId.value)
        if (result.text === 'TAN_REQUIRED') {
            showDDPinDialog.value = false
            // TAN-Dialog öffnen (shared)
            banking.tanChallenge.challenge = result.payload?.challenge || ''
            banking.tanChallenge.tanMedium = result.payload?.tan_medium || ''
            banking.tanChallenge.decoupled = !!result.payload?.decoupled
            banking.tanChallenge.message   = result.payload?.message || ''
            showTanDialog.value = true
            return
        }
        showDDPinDialog.value = false
        ddPin.value = ''
        alerts.success(t('BankingView.alerts.transferSubmitted'))
        await bankUtils.fetchDirectDebits(selectedAccountId.value)
    } catch (e) { alerts.error(e.message) }
}

async function confirmDeleteDD(item) {
    const r = await Swal.fire({ title: 'Lastschrift löschen?', icon: 'warning', showCancelButton: true, confirmButtonColor: '#d33' })
    if (!r.isConfirmed) return
    try { await bankUtils.deleteDirectDebit(item.id); await bankUtils.fetchDirectDebits(selectedAccountId.value) }
    catch (e) { alerts.error(e.message) }
}

// ── Tabs: Vorlagen ───────────────────────────────────────
// Die Vorlagen samt Dialogen leben in templates-tab.component.vue; hier bleibt
// nur der Rückweg: Entwürfe sind angelegt → Liste laden, Reiter wechseln.
const templatesTab = ref(null)

async function onTemplateTransfersCreated() {
    await transfers.fetchTransferOrders()
    transferFilter.value = 'open'
    activeTab.value = 'transfers'
}

// ── Hilfetext ────────────────────────────────────────────
// Der lange Einführungstext stand dauerhaft über der Seite. Jetzt: beim ersten
// Besuch sichtbar, danach hinter dem Fragezeichen.
const HELP_KEY = 'oserp.banking.helpSeen'
const showHelp = ref(false)
try { showHelp.value = localStorage.getItem(HELP_KEY) !== '1' } catch { /* privater Modus */ }
function toggleHelp() {
    showHelp.value = !showHelp.value
    try { localStorage.setItem(HELP_KEY, '1') } catch { /* privater Modus */ }
}

// ── Liquidität: Kennzahlen aus der Vorschau ──────────────
const forecastSummary = computed(() => {
    const data = bankUtils.forecast.value
    if (!data.length) return null
    let min = data[0]
    for (const d of data) if (d.balance < min.balance) min = d
    const last = data[data.length - 1]
    const neg  = data.find(d => d.balance < 0)
    return {
        start: data[0].balance, startDate: data[0].date,
        min: min.balance, minDate: min.date,
        end: last.balance, endDate: last.date,
        firstNegative: neg && data[0].balance >= 0 ? neg.date : null,
    }
})

// ── Überweisungen: Statusfilter ──────────────────────────
const transferFilter = ref('all')
const transferFilterGroups = {
    open:     ['draft', 'rejected', 'pending_tan'],
    sent:     ['submitted'],
    executed: ['executed'],
}
const transferFilters = computed(() => {
    const all = transfers.transferOrders.value
    const n = key => all.filter(o => transferFilterGroups[key].includes(o.status)).length
    return [
        { value: 'all',      tone: 'neutral', label: t('BankingView.transfers.filterAll'),      count: all.length },
        { value: 'open',     tone: 'warn',    label: t('BankingView.transfers.filterOpen'),     count: n('open') },
        { value: 'sent',     tone: 'info',    label: t('BankingView.transfers.statusSubmitted'), count: n('sent') },
        { value: 'executed', tone: 'ok',      label: t('BankingView.transfers.statusExecuted'),  count: n('executed') },
    ]
})
const filteredTransferOrders = computed(() => {
    const all = transfers.transferOrders.value
    const group = transferFilterGroups[transferFilter.value]
    return group ? all.filter(o => group.includes(o.status)) : all
})

// „in 3 Tagen“ / „überfällig“ neben dem nächsten Ausführungsdatum
function dueLabel(dateStr) {
    if (!dateStr) return ''
    const today = new Date(new Date().toISOString().slice(0, 10))
    const days  = Math.round((new Date(dateStr.slice(0, 10)) - today) / 86400000)
    if (days < 0)   return t('BankingView.standing.overdue')
    if (days === 0) return t('BankingView.standing.dueToday')
    if (days === 1) return t('BankingView.standing.dueTomorrow')
    if (days <= 31) return t('BankingView.standing.dueInDays', { n: days })
    return ''
}


const showSODialog   = ref(false)
const editingSOId    = ref(null)
const soForm = reactive({
    bank_account_id: null, remote_name: '', remote_iban: '', remote_bic: '',
    amount: null, purpose: '', frequency: 'monthly', execution_day: 1,
    start_date: new Date().toISOString().slice(0,10), end_date: ''
})

const freqOptions = computed(() => [
    { value: 'monthly',   title: t('BankingView.standing.freqMonthly')   },
    { value: 'quarterly', title: t('BankingView.standing.freqQuarterly') },
    { value: 'yearly',    title: t('BankingView.standing.freqYearly')    },
    { value: 'weekly',    title: t('BankingView.standing.freqWeekly')    },
])

const canSaveSO = computed(() =>
    !!soForm.bank_account_id && !!soForm.remote_name && !!soForm.remote_iban
    && soForm.amount > 0 && !!soForm.purpose && !!soForm.start_date
)

const standingHeaders = computed(() => [
    { title: t('BankingView.standing.status'),       key: 'status',              width: '100px' },
    { title: t('BankingView.standing.recipient'),    key: 'remote_name'                         },
    { title: t('BankingView.standing.amount'),       key: 'amount',              width: '120px', align: 'end' },
    { title: t('BankingView.standing.frequency'),    key: 'frequency',           width: '130px' },
    { title: t('BankingView.standing.nextExecution'),key: 'next_execution_date', width: '140px' },
    { title: t('BankingView.standing.purpose'),      key: 'purpose'                             },
    { title: '',                                      key: 'actions',             width: '190px', sortable: false },
])

function openNewStandingOrder() {
    editingSOId.value = null
    Object.assign(soForm, {
        bank_account_id: selectedAccountId.value ?? banking.accounts.value[0]?.id ?? null,
        remote_name: '', remote_iban: '', remote_bic: '', amount: null,
        purpose: '', frequency: 'monthly', execution_day: 1,
        start_date: new Date().toISOString().slice(0,10), end_date: ''
    })
    showSODialog.value = true
    activeTab.value = 'standing'
}

function editStandingOrder(item) {
    editingSOId.value = item.id
    Object.assign(soForm, {
        bank_account_id: item.bank_account_id, remote_name: item.remote_name,
        remote_iban: item.remote_iban, remote_bic: item.remote_bic || '',
        amount: parseFloat(item.amount), purpose: item.purpose,
        frequency: item.frequency, execution_day: item.execution_day,
        start_date: item.start_date, end_date: item.end_date || ''
    })
    showSODialog.value = true
}

async function saveStandingOrder() {
    try {
        if (editingSOId.value) {
            await soStore.updateStandingOrder({ id: editingSOId.value, ...soForm })
        } else {
            await soStore.createStandingOrder(soForm)
        }
        showSODialog.value = false
        alerts.success(editingSOId.value ? t('BankingView.alerts.ruleSaved') : t('BankingView.alerts.transferCreated'))
        await soStore.fetchStandingOrders(selectedAccountId.value)
    } catch (e) { alerts.error(e.message) }
}

async function toggleStandingOrderStatus(item) {
    const newStatus = item.status === 'active' ? 'paused' : 'active'
    try {
        await soStore.setStandingOrderStatus(item.id, newStatus)
        await soStore.fetchStandingOrders(selectedAccountId.value)
    } catch (e) { alerts.error(e.message) }
}

async function confirmDeleteStandingOrder(item) {
    const r = await Swal.fire({ title: t('BankingView.standing.confirmDelete'), icon: 'warning', showCancelButton: true, confirmButtonColor: '#d33' })
    if (!r.isConfirmed) return
    try { await soStore.deleteStandingOrder(item.id); await soStore.fetchStandingOrders(selectedAccountId.value) }
    catch (e) { alerts.error(e.message) }
}

async function runStandingOrder(item) {
    const r = await Swal.fire({ title: t('BankingView.standing.confirmExecute'), icon: 'question', showCancelButton: true })
    if (!r.isConfirmed) return
    try {
        const result = await soStore.executeStandingOrder(item.id)
        await soStore.fetchStandingOrders(selectedAccountId.value)
        await transfers.fetchTransferOrders()
        alerts.success(t('BankingView.standing.executed'))
        // Zum Überweisungen-Tab wechseln damit der User den Entwurf gleich sieht
        activeTab.value = 'transfers'
    } catch (e) { alerts.error(e.message) }
}

function isOverdue(dateStr) {
    if (!dateStr) return false
    return new Date(dateStr) < new Date(new Date().toISOString().slice(0,10))
}

function soStatusColor(s) { return { active: 'success', paused: 'warning', ended: 'default' }[s] || 'default' }

// ── Tabs: Einzugsermächtigungen ──────────────────────────
const showMandateDialog = ref(false)
const editingMandateId  = ref(null)
const mandateForm = reactive({
    bank_account_id: null, mandate_reference: '', creditor_name: '',
    creditor_id: '', creditor_iban: '', creditor_bic: '',
    max_amount: null, purpose: '', mandate_type: 'RCUR',
    issued_date: new Date().toISOString().slice(0,10), first_collection: ''
})

const mandateTypeOptions = [
    { value: 'RCUR', title: 'RCUR — Wiederkehrend' },
    { value: 'FRST', title: 'FRST — Erstlastschrift' },
    { value: 'FNAL', title: 'FNAL — Letztlastschrift' },
    { value: 'OOFF', title: 'OOFF — Einmalig'        },
]

const canSaveMandate = computed(() =>
    !!mandateForm.mandate_reference && !!mandateForm.creditor_name && !!mandateForm.issued_date
)

const mandateHeaders = computed(() => [
    { title: t('BankingView.mandate.status'),    key: 'status',            width: '90px'  },
    { title: t('BankingView.mandate.creditorName'), key: 'creditor_name'                  },
    { title: t('BankingView.mandate.reference'), key: 'mandate_reference', width: '150px' },
    { title: t('BankingView.mandate.creditorId'),key: 'creditor_id',       width: '140px' },
    { title: t('BankingView.mandate.maxAmount'), key: 'max_amount',        width: '120px', align: 'end' },
    { title: t('BankingView.mandate.issuedDate'),key: 'issued_date',       width: '120px' },
    { title: t('BankingView.mandate.revokedDate'),key: 'revoked_date',     width: '120px' },
    { title: '',                                  key: 'actions',           width: '150px', sortable: false },
])

function openNewMandate() {
    editingMandateId.value = null
    Object.assign(mandateForm, {
        bank_account_id: selectedAccountId.value ?? banking.accounts.value[0]?.id ?? null,
        mandate_reference: '', creditor_name: '', creditor_id: '',
        creditor_iban: '', creditor_bic: '', max_amount: null,
        purpose: '', mandate_type: 'RCUR',
        issued_date: new Date().toISOString().slice(0,10), first_collection: ''
    })
    showMandateDialog.value = true
    activeTab.value = 'mandates'
}

function editMandate(item) {
    editingMandateId.value = item.id
    Object.assign(mandateForm, {
        bank_account_id: item.bank_account_id, mandate_reference: item.mandate_reference,
        creditor_name: item.creditor_name, creditor_id: item.creditor_id || '',
        creditor_iban: item.creditor_iban || '', creditor_bic: item.creditor_bic || '',
        max_amount: item.max_amount ? parseFloat(item.max_amount) : null,
        purpose: item.purpose || '', mandate_type: item.mandate_type || 'RCUR',
        issued_date: item.issued_date, first_collection: item.first_collection || ''
    })
    showMandateDialog.value = true
}

async function saveMandate() {
    try {
        if (editingMandateId.value) {
            await soStore.updateMandate({ id: editingMandateId.value, ...mandateForm })
        } else {
            await soStore.createMandate(mandateForm)
        }
        showMandateDialog.value = false
        alerts.success(t('BankingView.alerts.ruleSaved'))
        await soStore.fetchMandates(selectedAccountId.value)
    } catch (e) { alerts.error(e.message) }
}

async function confirmRevokeMandate(item) {
    const r = await Swal.fire({ title: t('BankingView.mandate.confirmRevoke'), icon: 'warning', showCancelButton: true })
    if (!r.isConfirmed) return
    try {
        await soStore.revokeMandate(item.id, new Date().toISOString().slice(0,10))
        alerts.success(t('BankingView.mandate.revoke') + 'd')
        await soStore.fetchMandates(selectedAccountId.value)
    } catch (e) { alerts.error(e.message) }
}

async function confirmDeleteMandate(item) {
    const r = await Swal.fire({ title: t('BankingView.mandate.confirmDelete'), icon: 'warning', showCancelButton: true, confirmButtonColor: '#d33' })
    if (!r.isConfirmed) return
    try { await soStore.deleteMandate(item.id); await soStore.fetchMandates(selectedAccountId.value) }
    catch (e) { alerts.error(e.message) }
}

// ── Tabs: Umsätze ────────────────────────────────────────
// Standard-Zeitraum: aktuelles (Kalender-)Geschäftsjahr — es werden nur Umsätze
// des laufenden Jahres angezeigt. Über die Datumsfelder erweiterbar.
const FY_START = `${new Date().getFullYear()}-01-01`
const FY_END   = `${new Date().getFullYear()}-12-31`
const matchFilter = ref('all')
const fromDate    = ref(FY_START)
const toDate      = ref(FY_END)

// Zeitraumwähler (Monat/Jahr/Gesamt + Blättern) — steuert fromDate/toDate.
// Startet im Jahresmodus, weil der Standardzeitraum das laufende Jahr ist.
const txPeriodMode  = ref('year')          // 'month' | 'year' | 'all'
const txPeriodYear  = ref(new Date().getFullYear())
const txPeriodMonth = ref(new Date().getMonth())   // 0-basiert

function periodRange(mode, year, month) {
    if (mode === 'all') return ['', '']
    if (mode === 'year') return [`${year}-01-01`, `${year}-12-31`]
    const m = String(month + 1).padStart(2, '0')
    const last = new Date(year, month + 1, 0).getDate()
    return [`${year}-${m}-01`, `${year}-${m}-${String(last).padStart(2, '0')}`]
}

// Wähler → Datumsfelder (nur schreiben, wenn sich wirklich etwas ändert, sonst
// löst der Datums-Watcher die Liste doppelt aus).
watch([txPeriodMode, txPeriodYear, txPeriodMonth], ([mode, year, month]) => {
    const [from, to] = periodRange(mode, year, month)
    if (fromDate.value !== from) fromDate.value = from
    if (toDate.value !== to) toDate.value = to
})

// Datumsfelder → Wähler: ein frei eingegebener Zeitraum, der genau einem Monat
// oder Jahr entspricht, stellt den Wähler darauf; sonst bleibt er, wie er ist.
watch([fromDate, toDate], ([from, to]) => {
    if (!from && !to) { txPeriodMode.value = 'all'; return }
    const m = String(from || '').match(/^(\d{4})-(\d{2})-01$/)
    if (!m) return
    const year = parseInt(m[1], 10), month = parseInt(m[2], 10) - 1
    const [yFrom, yTo] = periodRange('year', year, 0)
    const [mFrom, mTo] = periodRange('month', year, month)
    if (from === yFrom && to === yTo) {
        txPeriodMode.value = 'year'; txPeriodYear.value = year
    } else if (from === mFrom && to === mTo) {
        txPeriodMode.value = 'month'; txPeriodYear.value = year; txPeriodMonth.value = month
    }
})

// true, während ein Sprung aus einer Rechnung angewandt wird — verhindert, dass
// der Konto-Watcher den (bewusst geleerten) Datumsfilter überschreibt.
let applyingJump = false

// Kluger Volltext-Filter über die Umsätze: durchsucht Gegenname, IBAN,
// Verwendungszweck, Betrag sowie zugeordnete Rechnungsnummern/Kunden. Mehrere
// Begriffe (durch Leerzeichen getrennt) müssen alle vorkommen (UND-Verknüpfung).
// Wird beim Sprung aus einer Rechnung mit der Rechnungsnummer vorbelegt.
const txSearch = ref('')

function txHaystack(tx) {
    const parts = [
        tx.remote_name, tx.remote_iban, tx.purpose, tx.transaction_text,
        tx.pending_invnumber, tx.pending_target_name, String(tx.amount ?? '')
    ]
    for (const a of (tx.assignments || [])) {
        parts.push(a.invnumber, a.customer_name, a.vendor_name)
    }
    return parts.filter(Boolean).join(' ').toLowerCase()
}

// Klickbare Beispiele für die Suchhilfe. Die Beschreibungen kommen aus i18n,
// die Suchbegriffe selbst sind bewusst nicht übersetzt — Operatoren und
// Zahlenformat sind in jeder Sprache gleich.
const txSearchExamples = computed(() => [
    { q: '159,03',  desc: t('BankingView.transactions.searchExampleExact') },
    { q: '>500',    desc: t('BankingView.transactions.searchExampleGreater') },
    { q: '<=50',    desc: t('BankingView.transactions.searchExampleLess') },
    { q: '100-200', desc: t('BankingView.transactions.searchExampleRange') },
    { q: '252143',  desc: t('BankingView.transactions.searchExampleInvoice') },
])

/** Betrag für die Anzeige formatieren (ohne Währungsanhang doppelt) */
function fmtAmount(v) {
    return formatCurrency(v)
}

// Beschreibt, wie ein Betrags-Token verstanden wurde — erscheint als Chip neben
// dem Suchfeld, sobald die Eingabe als Betrag greift.
const txSearchHint = computed(() => {
    const q = (txSearch.value || '').trim()
    if (!q) return null
    for (const tok of q.split(/\s+/).filter(Boolean)) {
        const m = tok.match(/^(>=|<=|>|<)?\s*([0-9][0-9.,]*)\s*(?:-\s*([0-9][0-9.,]*))?$/)
        if (!m) continue
        const from = parseSearchAmount(m[2])
        if (from === null || Number.isNaN(from)) continue
        const to = m[3] ? parseSearchAmount(m[3]) : null
        if (to !== null && !Number.isNaN(to)) {
            return t('BankingView.transactions.searchHintRange', {
                from: fmtAmount(Math.min(from, to)),
                to:   fmtAmount(Math.max(from, to))
            })
        }
        if (m[1]) {
            return t('BankingView.transactions.searchHintCompare', { op: m[1], amount: fmtAmount(from) })
        }
        return t('BankingView.transactions.searchHintExact', { amount: fmtAmount(from) })
    }
    return null
})

// Kontostand-Kachel: Zeitraum endet vor heute → Stand zum Zeitraumende aus der
// Umsatzliste; sonst der aktuelle Stand des Kontos.
const balanceCard = computed(() => {
    const b = banking.transactionBalance.value
    const today = new Date().toISOString().slice(0, 10)
    if (b?.to_date && b.to_date < today && b.balance !== null) {
        return {
            value: b.balance,
            label: t('BankingView.overview.balanceAsOf', { date: formatDateShort(b.to_date) }),
            sub:   t('BankingView.overview.balanceLastTx', { date: formatDateShort(b.date) }),
        }
    }
    return {
        value: selectedAccount.value?.balance,
        label: t('BankingView.overview.balance'),
        sub:   t('BankingView.overview.lastSync') + ': ' + formatDateShort(selectedAccount.value?.last_sync ?? selectedAccount.value?.last_transaction_date),
    }
})

const displayedTransactions = computed(() => {
    const all = banking.transactions.value
    const q = (txSearch.value || '').trim().toLowerCase()
    if (!q) return all
    const tokens = q.split(/\s+/).filter(Boolean)
    return all.filter(tx => {
        const hay = txHaystack(tx)
        const betrag = Math.round(Math.abs(Number(tx.amount) || 0) * 100) / 100
        return tokens.every(tok => {
            const cmp = amountMatcher(tok)
            if (cmp) return cmp(betrag)
            const val = parseSearchAmount(tok)
            if (val !== null && !Number.isNaN(val) && betrag === val) return true
            return hay.includes(tok)
        })
    })
})

/** Hängt am Umsatz mindestens eine Eingangsrechnung? Nur dort ist ein Beleg Pflicht. */
function hasApAssignment(tx) {
    return (tx.assignments || []).some(a => a.ap_id)
}
function hasInvoiceAssignment(tx) {
    return (tx.assignments || []).some(a => a.ar_id || a.ap_id)
}

/** Öffnet die zugeordnete (Ausgangs-)Rechnung aus der Umsatz-Liste */
function goToInvoice(assignment) {
    if (!assignment.ar_id) return
    router.push({ name: 'faktura-invoice-view', params: { id: assignment.ar_id } })
}

const txHeaders = computed(() => [
    { title: t('BankingView.transactions.date'),       key: 'transdate',    width: '90px' },
    { title: t('BankingView.transactions.amount'),     key: 'amount',       width: '110px', align: 'end' },
    { title: t('BankingView.transactions.remoteName'), key: 'remote_name',  width: '200px' },
    { title: t('BankingView.transactions.purpose'),    key: 'purpose' },
    { title: t('BankingView.transactions.status'),     key: 'match_status', width: '110px' },
    { title: '',                                        key: 'assignments',  width: '140px', sortable: false },
    { title: '',                                        key: 'actions',      width: '70px',  sortable: false },
])

watch([matchFilter, fromDate, toDate], () => loadTransactions())

// Suche serverseitig (debounced) — findet auch Treffer außerhalb der ersten 200
// geladenen Zeilen; das Client-Filter (displayedTransactions) sorgt für sofortiges
// Feedback während des Tippens.
let txSearchTimer = null
watch(txSearch, () => {
    clearTimeout(txSearchTimer)
    txSearchTimer = setTimeout(loadTransactions, 350)
})

async function loadTransactions() {
    if (!selectedAccountId.value) return
    await banking.fetchTransactions(selectedAccountId.value, {
        match_status: matchFilter.value,
        from_date: fromDate.value || undefined,
        to_date:   toDate.value   || undefined,
        search:    (txSearch.value || '').trim() || undefined,
    })
}

async function ignoreTransaction(item) {
    try { await banking.setTransactionStatus(item.id, 'ignored'); await loadTransactions() }
    catch (e) { alerts.error(e.message) }
}

async function resetTransaction(item) {
    try { await banking.setTransactionStatus(item.id, 'unmatched'); await loadTransactions() }
    catch (e) { alerts.error(e.message) }
}

const showBookingDialog      = ref(false)
const bookingDialogTransaction = ref(null)

// Geldeingänge UND Geldausgänge öffnen den Buchungsdialog — Lieferanten-
// Lastschriften werden dort gegen offene Eingangsrechnungen/Gutschriften gebucht.
function isBookable(item) {
    return item.match_status === 'unmatched' || item.match_status === 'matched'
}

function getTxRowProps({ item }) {
    if (isBookable(item)) return { class: 'tx-bookable' }
    if (item.match_status === 'booked') return { class: 'tx-booked' }
    return {}
}

// Gutschrift eines Kartendienstleisters mit API-Anbindung (SumUp): der Klick
// führt direkt zur Kartenabrechnung, die Auszahlung wird dort per API geholt
// und die Buchung nur noch bestätigt.
function isCardProviderCredit(item) {
    return item.amount > 0 && /SUMUP/i.test(String(item.purpose || '') + ' ' + String(item.remote_name || ''))
}

function onTxRowClick(_e, { item }) {
    if (!isBookable(item)) return
    if (item.match_status === 'unmatched' && isCardProviderCredit(item)) openSettlement(item)
    else openBookingDialog(item)
}

function openBookingDialog(item) {
    bookingDialogTransaction.value = item
    showBookingDialog.value = true
}

// ── Umsatz ohne Beleg auf ein Konto buchen (Dialogbuchung) ───────────────
const showChartBookingDialog  = ref(false)
const chartBookingTransaction = ref(null)
const chartBookingEdit        = ref(null)
function openChartBookingDialog(item) {
    showBookingDialog.value = false
    chartBookingTransaction.value = item
    chartBookingEdit.value = null
    showChartBookingDialog.value = true
}

// ── Gebuchten Vorgang ansehen / ändern ───────────────────────────────────
const showDetailDialog  = ref(false)
const detailTransaction = ref(null)
function openDetailDialog(item) {
    detailTransaction.value = item
    showDetailDialog.value = true
}

// Bearbeiten: Dialogbuchung → „Auf Konto buchen" vorbelegt; Eingangsrechnung aus
// dem Bankumsatz → AP-Dialog vorbelegt (Lieferant, Positionen, Rechnungsnummer)
function onEditBooking(booking) {
    const bt = detailTransaction.value
    showDetailDialog.value = false
    if (!bt) return
    if (booking.head.type === 'gl') {
        chartBookingTransaction.value = bt
        chartBookingEdit.value = { gl_id: booking.head.id, description: booking.head.description, lines: booking.lines }
        showChartBookingDialog.value = true
    } else if (booking.head.type === 'ap') {
        openApDialog(bt, null, booking)
    }
}

async function onUnbookFromDetail() {
    showDetailDialog.value = false
    if (detailTransaction.value) await unbookTransaction(detailTransaction.value)
}

function onOpenInvoiceFromDetail(booking) {
    if (booking.head.type === 'ar') goToInvoice({ ar_id: booking.head.id })
}

// ── Belege zum Umsatz ─────────────────────────────────────────────────────
const showDocsDialog  = ref(false)
const docsTransaction = ref(null)

function openDocuments(item) {
    docsTransaction.value = item
    showDocsDialog.value = true
}

// Büroklammer in der Liste nachführen, ohne alle Umsätze neu zu laden.
function onDocumentsChanged(transactionId, count) {
    const row = banking.transactions.value.find(tx => tx.id === transactionId)
    if (row) row.has_document = count > 0
}

const showSettlementDialog = ref(false)
const settlementTransaction = ref(null)

function openSettlement(item) {
    settlementTransaction.value = item
    showSettlementDialog.value = true
}

// Aus dem "Zahlung buchen"-Dialog heraus zur Kartenabrechnung wechseln.
function onSettlementFromBooking(item) {
    showBookingDialog.value = false
    openSettlement(item)
}

// Aus dem "Zahlung buchen"-Dialog heraus eine neue Eingangsrechnung anlegen —
// der dort erkannte Lieferant kommt mit und wird vorbelegt.
function onCreateApFromBooking(item, contact = null) {
    showBookingDialog.value = false
    openApDialog(item, contact)
}

// ── Umsatz auf mehrere Rechnungen aufteilen ──────────────────────────────────
const showSplitDialog  = ref(false)
const splitTransaction = ref(null)
const splitDocs        = ref([])

function openSplitDialog(item, docs = []) {
    splitTransaction.value = item
    splitDocs.value = docs
    showSplitDialog.value = true
}

// ── Zahlung → Eingangsrechnung (Geldausgang) bzw. Lieferantengutschrift
//    (Geldeingang) anlegen + sofort als bezahlt buchen ────────────────────────
const showApDialog     = ref(false)
const apSource         = ref(null)
const apSaving         = ref(false)
const apForm           = ref({ vendor_id: null, lines: [newLine()], invnumber: '', documents: [] })
// Bearbeiten einer aus dem Umsatz entstandenen Eingangsrechnung (ap_id gesetzt)
const apEdit           = ref(null)
// v-file-input liefert je nach Vuetify-Version Array oder einzelne Datei
const apDocCount       = computed(() => apDocFiles().length)
const apVendorOptions  = ref([])
const apVendorLoading  = ref(false)
// Der vorbelegte/gewählte Lieferant bleibt immer in der Optionsliste. Beim Öffnen
// setzt die Autocomplete ihren Suchtext auf den Titel des gewählten Eintrags,
// und eine Suche danach fand nichts — die Liste war leer und das Feld zeigte
// statt „Coler" nur noch die nackte ID.
const apVendorSelected = ref(null)
let   apVendorTimer    = null
// Steuersatz je Position (value = Prozentsatz fürs Backend, rate = Bruchteil für die Vorschau)
const apTaxRateOptions = [
    { title: '19 %', value: 19, rate: 0.19 },
    { title: '7 %',  value: 7,  rate: 0.07 },
    { title: t('BankingView.split.taxNone'), value: 0, rate: 0 }
]
// Aufteilung prüfbar: null = in Ordnung, sonst Fehlerschlüssel (BankingView.split.*)
const apLinesProblem = computed(() =>
    apSource.value ? linesError(apTotal.value, apForm.value.lines) : 'errorNoLines')
// Zu verteilender Betrag: der Umsatz, beim Bearbeiten die Rechnung selbst — bei
// einem aufgeteilten Umsatz ist sie nur ein Teil davon.
const apTotal  = computed(() => Math.abs(Number(apEdit.value ? apEdit.value.amount : apSource.value?.amount)) || 0)
// Geldeingang vom Lieferanten = Gutschrift
const apCredit = computed(() => Number(apSource.value?.amount) > 0)
const apTitle  = computed(() => t('BankingView.reconciliation.' + (apEdit.value ? 'editApTitle' : apCredit.value ? 'createCreditTitle' : 'createApTitle')))
const apHint   = computed(() => t('BankingView.reconciliation.' + (apEdit.value ? 'editApHint' : apCredit.value ? 'createCreditHint' : 'createApHint')))

// Woher der vorbelegte Lieferant stammt (iban | rule | history_iban |
// history_name | name) — als Hinweis unter dem Feld, damit nachvollziehbar ist,
// warum dort jemand steht.
const apVendorSource      = ref(null)
const apVendorSuggestedId = ref(null)
const apVendorSuggesting  = ref(false)
const apVendorSourceLabel = computed(() => {
    if (!apVendorSource.value) return ''
    const key = `BankingView.booking.contactSource_${apVendorSource.value}`
    const label = t(key)
    return label === key ? apVendorSource.value : label
})

async function openApDialog(bt, contact = null, booking = null) {
    apSource.value = bt
    apForm.value = { vendor_id: null, lines: [newLine()], invnumber: '', documents: [] }
    apVendorOptions.value = []
    apVendorSelected.value = null
    apAccountSource.value = null
    apVendorSource.value = null
    apVendorSuggestedId.value = null
    apEdit.value = null
    showApDialog.value = true

    // Bearbeiten: alles aus der gebuchten Rechnung vorbelegen, keine Erkennung
    if (booking) {
        apEdit.value = { ap_id: booking.head.id, amount: booking.head.amount }
        apVendorSelected.value = { id: booking.head.partner_id, name: booking.head.partner_name, vendornumber: '' }
        apVendorOptions.value = [apVendorSelected.value]
        apVendorSuggestedId.value = booking.head.partner_id
        apForm.value.vendor_id = booking.head.partner_id
        apForm.value.invnumber = booking.head.reference || ''
        apForm.value.lines = booking.lines.map(l => newLine(
            { id: l.chart_id, accno: l.accno, description: l.description, tax_rate: l.tax_rate },
            Math.round(Number(l.tax_rate || 0) * 100), Number(l.gross)))
        if (!apForm.value.lines.length) apForm.value.lines = [newLine()]
        return
    }

    // Lieferant vorbelegen: aus dem Buchungsdialog mitgegeben oder jetzt
    // ermitteln (Direktaufruf aus der Umsatzliste). Bisher blieb das Feld
    // immer leer, obwohl derselbe Empfänger längst bekannt war.
    if (contact?.type !== 'vendor') {
        apVendorSuggesting.value = true
        try { contact = await matching.suggestTransactionContact(bt.id, 'vendor') }
        catch (e) { contact = null }
        finally { apVendorSuggesting.value = false }
    }
    if (contact?.type === 'vendor' && apSource.value?.id === bt.id) {
        apVendorSelected.value = { id: contact.id, name: contact.name, vendornumber: contact.number }
        apVendorOptions.value = [apVendorSelected.value]
        apVendorSuggestedId.value = contact.id
        apVendorSource.value = contact.source
        apForm.value.vendor_id = contact.id
    }
}

// Woher der Kontovorschlag stammt — wird als Hinweis unter dem Feld gezeigt,
// damit nachvollziehbar bleibt, warum dort etwas steht.
const apAccountSource = ref(null)
const apSuggesting = ref(false)

// Sobald ein Lieferant gewählt ist, Aufwandskonto und Steuersatz der ersten
// Position vorbelegen. Eine bereits getroffene Auswahl wird nicht überschrieben.
watch(() => apForm.value.vendor_id, async (vendorId) => {
    apAccountSource.value = null
    // Manuell gewählter Lieferant: der Erkennungs-Hinweis gilt nicht mehr
    if (vendorId !== apVendorSuggestedId.value) apVendorSource.value = null
    apVendorSelected.value = apVendorOptions.value.find(v => v.id === vendorId) || apVendorSelected.value
    if (!vendorId) return
    apSuggesting.value = true
    try {
        const res = await matching.suggestExpenseAccount(vendorId)
        const first = apForm.value.lines[0]
        if (res?.account && first && !first.account) {
            first.account = res.account
            first.tax     = res.rate != null ? Math.round(Number(res.rate)) : defaultRateFor(res.account)
            apAccountSource.value = res.account.source
        }
    } finally {
        apSuggesting.value = false
    }
})

/** Steuersatz eines Kontos (heute gültiger Steuerschlüssel aus searchAccounts), sonst 19 % */
function defaultRateFor(account) {
    const r = Number(account?.tax_rate)
    if (!account || Number.isNaN(r) || account.tax_rate == null) return 19
    return Math.round(r * 100)
}

/** Kontensuche für die Positionen: Treffer mit Steuersatz, wie das Backend sie liefert */
async function searchAccountsForSplit(q) {
    const rows = await searchAccounts(q)
    return rows.map(a => ({ id: a.id, accno: a.accno, description: a.description, tax_rate: a.tax_rate }))
}

/** Datei als reines Base64 (ohne data:-Präfix) lesen */
function apDocFiles() {
    const d = apForm.value.documents
    if (!d) return []
    return Array.isArray(d) ? d.filter(Boolean) : [d]
}

function fileToBase64(file) {
    return new Promise((resolve, reject) => {
        const reader = new FileReader()
        reader.onload = () => resolve(String(reader.result).split(',')[1] || '')
        reader.onerror = reject
        reader.readAsDataURL(file)
    })
}

function apVendorTitle(v) {
    return v.vendornumber ? `${v.name} (${v.vendornumber})` : v.name
}

function onApVendorSearch(q) {
    clearTimeout(apVendorTimer)
    if (!q || q.length < 2) return
    // Der Suchtext ist nur der Titel des gewählten Lieferanten: keine Suche
    if (apVendorSelected.value && apVendorTitle(apVendorSelected.value) === q) return
    apVendorTimer = setTimeout(async () => {
        apVendorLoading.value = true
        const rows = await searchVendors(q)
        const sel  = apVendorSelected.value
        apVendorOptions.value = sel && !rows.some(r => r.id === sel.id) ? [sel, ...rows] : rows
        apVendorLoading.value = false
    }, 300)
}

async function submitAp() {
    if (!apForm.value.vendor_id || apLinesProblem.value) return

    // Bearbeiten: Positionen, Lieferant und Rechnungsnummer der gebuchten Rechnung ändern
    if (apEdit.value) {
        apSaving.value = true
        try {
            const res = await matching.updateApFromBankTransaction({
                bank_transaction_id: apSource.value.id,
                ap_id: apEdit.value.ap_id,
                vendor_id: apForm.value.vendor_id,
                invnumber: apForm.value.invnumber || undefined,
                lines: apForm.value.lines.map(l => ({ expense_chart_id: l.account.id, gross: Number(l.gross), rate: Number(l.tax ?? 19) }))
            })
            alerts.success(t('BankingView.reconciliation.editApSuccess', { gross: formatCurrency(res.gross) }))
            showApDialog.value = false
            await loadTransactions()
        } catch (e) {
            alerts.error(e.message)
        } finally {
            apSaving.value = false
        }
        return
    }

    // Ohne Beleg ist die Buchung für eine Betriebsprüfung angreifbar — einmal
    // nachfragen, aber nicht blockieren (Bankgebühren u. Ä. haben keinen).
    const belege = apDocFiles()
    if (!belege.length) {
        const res = await alerts.question(
            t('BankingView.reconciliation.noDocumentConfirm'),
            t('BankingView.reconciliation.noDocumentTitle'),
            t('BankingView.reconciliation.noDocumentContinue'),
            t('BankingView.reconciliation.cancel')
        )
        if (!res.isConfirmed) return
    }

    apSaving.value = true
    try {
        const payload = {
            bank_transaction_id: apSource.value.id,
            bank_account_id: selectedAccountId.value,
            vendor_id: apForm.value.vendor_id,
            // je Position Konto, Brutto und Steuersatz — eine Position = ganzer Umsatz
            lines: apForm.value.lines.map(l => ({
                expense_chart_id: l.account.id,
                gross: Number(l.gross),
                rate:  Number(l.tax ?? 19)
            })),
            invnumber: apForm.value.invnumber || undefined
        }
        if (belege.length) {
            payload.documents = await Promise.all(belege.map(async f => ({
                filename:    f.name,
                mime_type:   f.type || 'application/octet-stream',
                file_base64: await fileToBase64(f)
            })))
        }
        const res = await matching.createApFromBankTransaction(payload)
        alerts.success(res.line_count > 1
            ? t('BankingView.reconciliation.createApSuccessSplit', { gross: formatCurrency(res.gross), n: res.line_count })
            : t('BankingView.reconciliation.createApSuccess', { gross: formatCurrency(res.gross) }))
        if (res.doc_warning) alerts.error(t('BankingView.reconciliation.documentFailed', { reason: res.doc_warning }))
        showApDialog.value = false
        await loadTransactions()
    } catch (e) {
        alerts.error(e.message)
    } finally {
        apSaving.value = false
    }
}

async function onBookingDone() {
    await loadTransactions()
}

async function onIgnoreFromDialog(transactionId) {
    try { await banking.setTransactionStatus(transactionId, 'ignored'); await loadTransactions() }
    catch (e) { alerts.error(e.message) }
}

async function unbookTransaction(item) {
    const res = await alerts.question(
        t('BankingView.booking.unbookConfirm'),
        t('BankingView.booking.unbookTitle'),
        t('BankingView.booking.unbookConfirmBtn'),
        t('BankingView.booking.cancel')
    )
    if (!res.isConfirmed) return
    try {
        await matching.unbookTransaction(item.id)
        alerts.success(t('BankingView.booking.unbookSuccess'))
        await loadTransactions()
    } catch (e) {
        alerts.error(e.message)
    }
}

// ── Tabs: Überweisungen ──────────────────────────────────
const showTransferDialog = ref(false)
const editingId          = ref(null)
const recipient          = ref(null)
const selectedIds        = ref([])
const batchSubmitIds     = ref([])
const batchId            = ref(null)
const showPinDialog      = ref(false)
const showVopDialog      = ref(false)
const showTransferTanDialog = ref(false)
const submitTarget       = ref(null)
const submitPin          = ref('')
const rememberTransferPin = ref(true)
const transferTanInput   = ref('')
const reconciling        = ref(false)

const submitBankAccountId = computed(() =>
    submitTarget.value?.bank_account_id
    ?? transfers.transferOrders.value.find(o => o.id === batchSubmitIds.value[0])?.bank_account_id
    ?? null
)
const submitAccountHasSavedPin = computed(() =>
    !!banking.accounts.value.find(a => a.id === submitBankAccountId.value)?.has_saved_pin
)

const todayIso         = new Date().toISOString().slice(0, 10)
const maxExecutionDateIso = (() => { const d = new Date(); d.setFullYear(d.getFullYear()+1); return d.toISOString().slice(0,10) })()

const transferForm = reactive({
    bank_account_id: null, remote_name: '', remote_iban: '', remote_bic: '',
    amount: null, purpose: '', execution_date: '', instant: false, engine: 'vop_check',
    saveAsTemplate: false, templateName: '', templateGroupId: null
})

const isBatchSubmit      = computed(() => batchSubmitIds.value.length > 0)
const ibanCheck          = computed(() => validateIban(transferForm.remote_iban))
const ibanValid          = computed(() => ibanCheck.value.valid)
const ibanError          = computed(() => {
    if (!transferForm.remote_iban) return ''
    if (ibanCheck.value.valid) return ''
    const c = ibanCheck.value
    if (c.code === 'format')   return t('BankingView.transfers.ibanFormatError')
    if (c.code === 'length')   return t('BankingView.transfers.ibanLengthError', { country: c.country, expected: c.expectedLength })
    if (c.code === 'checksum') return t('BankingView.transfers.ibanChecksumError')
    return t('BankingView.transfers.ibanInvalid')
})
const ibanHint = computed(() => {
    if (!recipient.value || !ibanValid.value) return ''
    const entered = normalizeIban(transferForm.remote_iban)
    const stored  = normalizeIban(recipient.value.iban || '')
    if (!stored && entered) return t('BankingView.transfers.ibanWillBeSaved')
    if (stored && entered && stored !== entered) return t('BankingView.transfers.ibanWillBeUpdated')
    return ''
})
const bicError = computed(() => {
    if (!transferForm.remote_bic) return ''
    return validateBic(transferForm.remote_bic).valid ? '' : t('BankingView.transfers.bicFormatError')
})
const executionDateError = computed(() => {
    if (!transferForm.execution_date) return ''
    if (transferForm.instant) return t('BankingView.transfers.executionDateInstantConflict')
    if (transferForm.execution_date < todayIso) return t('BankingView.transfers.executionDatePast')
    if (transferForm.execution_date > maxExecutionDateIso) return t('BankingView.transfers.executionDateTooFar')
    return ''
})
const canSave = computed(() =>
    !!transferForm.bank_account_id && !!transferForm.remote_name
    && ibanValid.value && !bicError.value && !executionDateError.value
    && transferForm.amount > 0 && !!transferForm.purpose
)

const batchSelectable = computed(() => {
    const drafts = selectedIds.value
        .map(item => transfers.transferOrders.value.find(o => o.id === (item.id || item)))
        .filter(o => o && sendableStatuses.includes(o.status) && !o.instant)
    if (drafts.length < 2) return []
    const accountId = drafts[0].bank_account_id
    const execDate  = drafts[0].execution_date || null
    return drafts.filter(o => o.bank_account_id === accountId && (o.execution_date || null) === execDate)
})
const batchSelectableCount = computed(() => batchSelectable.value.length)
const batchSelectableTotal = computed(() => batchSelectable.value.reduce((s, o) => s + parseFloat(o.amount||0), 0))

// Sendbare Aufträge: Entwürfe und zuvor fehlgeschlagene (rejected) — ohne
// Instant, die sind per Definition Einzeltransaktionen. Basis für den
// "Alle senden"-Pfeil im Tabellenkopf.
const sendableStatuses = ['draft', 'rejected']
const draftOrders = computed(() => transfers.transferOrders.value.filter(o => sendableStatuses.includes(o.status) && !o.instant))
const draftCount  = computed(() => draftOrders.value.length)
const draftTotal  = computed(() => draftOrders.value.reduce((s, o) => s + parseFloat(o.amount||0), 0))

// Warteschlange fuer "Alle senden": nach (Konto, Ausfuehrungsdatum) gruppierte
// Drafts. Jede Gruppe geht als eigener SEPA-Sammelauftrag raus (eine TAN je
// Gruppe). Normalfall — alle Drafts gleiches Konto, sofort — ist genau eine
// Gruppe und damit eine einzige TAN-Bestaetigung fuer alles.
const pendingGroups = ref([])

// Ausführungsdatum für "Alle senden": macht aus dem (von der Bank blockierten)
// Sofort-Sammelauftrag eine terminierte Sammelüberweisung mit EINER pushTAN.
// Nur für den "Alle senden"-Weg gesetzt; manuelle Auswahl bleibt null (Sofort).
const batchExecutionDate = ref(null)

// Nächster Werktag (Mo–Fr) als Vorgabe-Ausführungsdatum, YYYY-MM-DD.
function nextBusinessDayIso() {
    const d = new Date()
    d.setDate(d.getDate() + 1)
    while (d.getDay() === 0 || d.getDay() === 6) d.setDate(d.getDate() + 1)
    return d.toISOString().slice(0, 10)
}

const batchDeletable = computed(() =>
    selectedIds.value
        .map(item => transfers.transferOrders.value.find(o => o.id === (item.id || item)))
        .filter(o => o && o.status !== 'executed')
)

const transferHeaders = computed(() => [
    { title: t('BankingView.transfers.status'),      key: 'status',      width: '130px' },
    { title: t('BankingView.transfers.recipient'),   key: 'remote_name' },
    { title: t('BankingView.transfers.amount'),      key: 'amount',      width: '120px', align: 'end' },
    { title: t('BankingView.transfers.purpose'),     key: 'purpose' },
    { title: t('BankingView.transfers.fromAccount'), key: 'account_name', width: '160px' },
    { title: '',                                      key: 'itime',        width: '90px' },
    { title: '',                                      key: 'actions',      width: '170px', sortable: false },
])

watch(recipient, (r) => {
    if (!r) return
    transferForm.remote_name = r.name
    if (!transferForm.remote_iban && r.iban) transferForm.remote_iban = r.iban
    if (!transferForm.remote_bic  && r.bic)  transferForm.remote_bic  = r.bic
})

function openNewTransfer(preselectId = null) {
    editingId.value    = null
    recipient.value    = null
    Object.assign(transferForm, {
        bank_account_id: preselectId ?? selectedAccountId.value ?? banking.accounts.value[0]?.id ?? null,
        remote_name: '', remote_iban: '', remote_bic: '',
        amount: null, purpose: '', execution_date: '', instant: false, engine: 'vop_check',
        saveAsTemplate: false, templateName: '', templateGroupId: null
    })
    showTransferDialog.value = true
    activeTab.value = 'transfers'
}

function clearRecipient() {
    recipient.value = null
    transferForm.remote_name = ''
    transferForm.remote_iban = ''
    transferForm.remote_bic  = ''
}

function editTransfer(item) {
    editingId.value = item.id
    recipient.value = null
    Object.assign(transferForm, {
        bank_account_id: item.bank_account_id,
        remote_name: item.remote_name, remote_iban: item.remote_iban,
        remote_bic: item.remote_bic || '', amount: parseFloat(item.amount),
        purpose: item.purpose, execution_date: item.execution_date || '',
        instant: !!item.instant, engine: item.engine || 'vop_check'
    })
    showTransferDialog.value = true
}

async function maybePersistRecipientBank() {
    if (!recipient.value) return
    const entered = normalizeIban(transferForm.remote_iban)
    const stored  = normalizeIban(recipient.value.iban || '')
    if (!entered) return
    if (stored === entered && (recipient.value.bic||'') === (transferForm.remote_bic||'')) return
    if (stored && stored !== entered) {
        const ok = await Swal.fire({
            title: t('BankingView.transfers.confirmIbanUpdateTitle'),
            text: t('BankingView.transfers.confirmIbanUpdateText', { name: recipient.value.name }),
            icon: 'question', showCancelButton: true,
            confirmButtonText: t('BankingView.transfers.confirmUpdate'),
            cancelButtonText:  t('BankingView.transfers.confirmKeep')
        })
        if (!ok.isConfirmed) return
    }
    try { await transfers.updateRecipientBank({ type: recipient.value.recipient_type, id: recipient.value.id, iban: entered, bic: transferForm.remote_bic||'' }) }
    catch (e) { alerts.warning(t('BankingView.transfers.recipientSaveFailed') + ': ' + e.message) }
}

async function saveTransfer() {
    // Verwendungszweck: leer → automatisch Datum einsetzen
    if (!transferForm.purpose.trim()) {
        const now = new Date()
        transferForm.purpose = now.toLocaleDateString('de-DE') + ' ' + now.toLocaleTimeString('de-DE', { hour: '2-digit', minute: '2-digit' })
        alerts.info(t('BankingView.templates.purposeAutoFill'))
    }
    try {
        if (editingId.value) {
            await transfers.updateTransfer({ id: editingId.value, ...transferForm })
        } else {
            await transfers.createTransfer({ ...transferForm, recipient_type: recipient.value?.recipient_type||null, recipient_id: recipient.value?.id||null })
            await maybePersistRecipientBank()
            // Als Vorlage speichern
            if (transferForm.saveAsTemplate) {
                await tmplStore.createTemplate({
                    group_id:        transferForm.templateGroupId,
                    bank_account_id: transferForm.bank_account_id,
                    remote_name:     transferForm.remote_name,
                    remote_iban:     transferForm.remote_iban,
                    remote_bic:      transferForm.remote_bic,
                    amount:          transferForm.amount,
                    purpose_template: transferForm.purpose,
                    name:            transferForm.templateName || null,
                })
                await Promise.all([tmplStore.fetchTemplates(), tmplStore.fetchGroups()])
            }
        }
        showTransferDialog.value = false
        alerts.success(t('BankingView.alerts.transferCreated'))
        await transfers.fetchTransferOrders()
    } catch (e) { alerts.error(e.message) }
}

async function confirmDeleteTransfer(item) {
    const r = await Swal.fire({ title: t('BankingView.transfers.confirmDelete'), icon: 'warning', showCancelButton: true, confirmButtonColor: '#d33' })
    if (!r.isConfirmed) return
    try { await transfers.deleteTransfer(item.id); alerts.success(t('BankingView.alerts.transferDeleted')); await transfers.fetchTransferOrders() }
    catch (e) { alerts.error(e.message) }
}

async function confirmDeleteBatch() {
    const items = batchDeletable.value
    if (!items.length) return
    const r = await Swal.fire({ title: t('BankingView.transfers.confirmDeleteBatch', { count: items.length }), icon: 'warning', showCancelButton: true, confirmButtonColor: '#d33' })
    if (!r.isConfirmed) return
    try {
        await Promise.all(items.map(o => transfers.deleteTransfer(o.id)))
        selectedIds.value = []
        alerts.success(t('BankingView.alerts.transfersBatchDeleted', { count: items.length }))
        await transfers.fetchTransferOrders()
    } catch (e) { alerts.error(e.message) }
}

async function confirmSubmitTransfer(item) {
    const account = banking.accounts.value.find(a => a.id === item.bank_account_id)
    if (account?.bank_access === 'ebics') { openEbicsSign([item]); return }
    submitTarget.value = item; batchSubmitIds.value = []; batchId.value = null; submitPin.value = ''
    if (account?.has_saved_pin) {
        try {
            const pin = await banking.loadBankingPin(item.bank_account_id)
            if (pin) { submitPin.value = pin; executeSubmitTransfer(); return }
        } catch { /* Fallback auf Dialog */ }
    }
    showPinDialog.value = true
}

// "Auswahl senden" (manuelle Checkbox-Auswahl) — ausgewählte Überweisungen
// einzeln nacheinander senden, jede mit eigener pushTAN (wie "Alle senden").
async function confirmSubmitBatch() {
    if (batchSelectable.value.length < 2) return
    batchExecutionDate.value = null
    pendingGroups.value = buildSubmitGroups(batchSelectable.value)
    await startSubmitGroup(pendingGroups.value[0])
}

// Startet das Senden einer Gruppe gleichartiger Drafts (gleiches Konto +
// Ausfuehrungsdatum). >= 2 -> Sammelauftrag, sonst Einzelueberweisung. Bei
// gespeicherter PIN wird ohne Dialog direkt gesendet.
async function startSubmitGroup(group) {
    if (!group || group.length === 0) return
    if (isEbicsAccount(group[0].bank_account_id)) { openEbicsSign(group); return }
    if (group.length < 2) { await confirmSubmitTransfer(group[0]); return }
    submitTarget.value = null; batchSubmitIds.value = group.map(d => d.id)
    batchSubmitTotalCache = group.reduce((s,d) => s + parseFloat(d.amount||0), 0)
    batchId.value = null; submitPin.value = ''
    const accountId = group[0].bank_account_id
    const account = banking.accounts.value.find(a => a.id === accountId)
    if (account?.has_saved_pin) {
        try {
            const pin = await banking.loadBankingPin(accountId)
            if (pin) { submitPin.value = pin; executeSubmitTransfer(); return }
        } catch { /* Fallback auf Dialog */ }
    }
    showPinDialog.value = true
}

// "Alle senden" — sammelt alle Drafts, gruppiert nach Konto+Datum und sendet
// Gruppe fuer Gruppe. Nach erfolgreichem Senden einer Gruppe startet
// advanceGroupQueue() automatisch die naechste.
async function confirmSubmitAllDrafts() {
    if (draftCount.value === 0) { alerts.info(t('BankingView.transfers.noDraftsToSubmit')); return }
    const r = await Swal.fire({
        title: t('BankingView.transfers.submitAllConfirmTitle'),
        text:  t(draftOrders.value.every(o => isEbicsAccount(o.bank_account_id)) ? 'BankingView.ebics.submitAllConfirmText' : 'BankingView.transfers.submitAllConfirmText', { count: draftCount.value, total: formatCurrency(draftTotal.value) }),
        icon: 'question', showCancelButton: true,
        confirmButtonText: t('BankingView.transfers.submit'),
        cancelButtonText:  t('BankingView.sync.cancel')
    })
    if (!r.isConfirmed) return
    batchExecutionDate.value = null
    // Einzeln nacheinander abarbeiten: jede Überweisung als eigener Auftrag mit
    // eigener pushTAN-Freigabe. Ein echter Sammelauftrag wird von der Sparkasse
    // blockiert (asynchroner VoP-Namensabgleich → keine Sammel-pushTAN); der
    // Einzelversand funktioniert dagegen zuverlässig. Ein Klick startet die
    // ganze Kette, der Nutzer bestätigt jede Freigabe am Handy.
    pendingGroups.value = buildSubmitGroups(draftOrders.value)
    await startSubmitGroup(pendingGroups.value[0])
}

// Aktuelle Gruppe als fertig markieren und ggf. die naechste starten.
async function advanceGroupQueue() {
    pendingGroups.value.shift()
    const next = pendingGroups.value[0]
    if (next) { await startSubmitGroup(next); return }
    ebicsQueuePassword = ''
    // Alles gesendet: Umsätze der beteiligten Konten gleich abrufen.
    syncAfterTransfer()
}

// ── Versand per EBICS ─────────────────────────────────────
// Statt PIN und TAN unterschreibt OSERP den Auftrag mit dem Unterschriftsschlüssel; das Passwort dazu wird nie
// gespeichert und nur für die laufende Kette („Alle senden“) im Speicher behalten.
const showEbicsSignDialog = ref(false)
const ebicsSignOrders     = ref([])
const ebicsSignPassword   = ref('')
let   ebicsQueuePassword  = ''

const isEbicsAccount  = id => banking.accounts.value.find(a => a.id === id)?.bank_access === 'ebics'
const ebicsSignTotal  = computed(() => ebicsSignOrders.value.reduce((s, o) => s + parseFloat(o.amount || 0), 0))
// Ohne Freigabe bei der Bank geht nur ein Sammelauftrag durch, und nur mit der Vereinbarung dazu
const ebicsSignDirect = computed(() => ebicsSignOrders.value.length > 1
    && !!banking.accounts.value.find(a => a.id === ebicsSignOrders.value[0]?.bank_account_id)?.ebics_vop_optout)

// FinTS: jede Überweisung einzeln (eigene TAN). EBICS: je Konto und Ausführungsdatum EIN Sammelauftrag.
function buildSubmitGroups(orders) {
    const groups = [], ebicsGroups = new Map()
    for (const order of orders) {
        if (!isEbicsAccount(order.bank_account_id)) { groups.push([order]); continue }
        const key = order.bank_account_id + '|' + (order.execution_date || '')
        if (!ebicsGroups.has(key)) { ebicsGroups.set(key, []); groups.push(ebicsGroups.get(key)) }
        ebicsGroups.get(key).push(order)
    }
    return groups
}

function openEbicsSign(orders) {
    ebicsSignOrders.value = orders
    if (ebicsQueuePassword) { ebicsSignPassword.value = ebicsQueuePassword; executeEbicsSubmit(); return }
    ebicsSignPassword.value = ''
    showEbicsSignDialog.value = true
}

function closeEbicsSignDialog() {
    ebicsSignPassword.value = ''; ebicsQueuePassword = ''; ebicsSignOrders.value = []; pendingGroups.value = []
    showEbicsSignDialog.value = false
}

async function executeEbicsSubmit() {
    if (!ebicsSignPassword.value || !ebicsSignOrders.value.length || transfers.loading.value) return
    const orders = ebicsSignOrders.value
    try {
        const result = await transfers.submitTransferEbics(orders.map(o => o.id), ebicsSignPassword.value, orders[0].execution_date || null)
        ebicsQueuePassword = ebicsSignPassword.value
        ebicsSignPassword.value = ''; showEbicsSignDialog.value = false; ebicsSignOrders.value = []; selectedIds.value = []
        const key = result.releaseRequired
            ? (orders.length > 1 ? 'BankingView.ebics.batchSentRelease' : 'BankingView.ebics.transferSentRelease')
            : 'BankingView.alerts.batchSubmitted'
        alerts.success(t(key, { count: result.count }))
        await transfers.fetchTransferOrders()
        await advanceGroupQueue()
    } catch (e) {
        alerts.error(e.message)
        ebicsSignPassword.value = ''; ebicsQueuePassword = ''
        // Falsches Passwort: noch einmal fragen. Alles andere bricht die Kette ab.
        if (e.code === 'EBICS_SIGN_FAILED') { showEbicsSignDialog.value = true; return }
        pendingGroups.value = []; ebicsSignOrders.value = []; showEbicsSignDialog.value = false
        await transfers.fetchTransferOrders()
    }
}

// ── Automatischer Abruf ───────────────────────────────────
// 1) Nach dem Senden von Überweisungen, 2) beim Öffnen der Seite, wenn der
// letzte Umsatz eines Kontos mindestens einen Tag alt ist.
const AUTO_SYNC_PAUSE_MS = 60 * 60 * 1000
const autoSyncKey = id => 'oserp.banking.autoSync.' + id
const sentAccountPins = new Map()
let autoSyncRunning = false

// Merkt Konto und PIN einer eben gesendeten Überweisung (vor dem Leeren der PIN aufrufen).
function noteTransferSent() {
    if (submitBankAccountId.value) sentAccountPins.set(submitBankAccountId.value, submitPin.value || '')
}

function localDayIso() {
    const d = new Date()
    return d.getFullYear() + '-' + String(d.getMonth() + 1).padStart(2, '0') + '-' + String(d.getDate()).padStart(2, '0')
}

function needsAutoSync(account) {
    if (!account?.bank_access_ready) return false
    if (account.bank_access !== 'ebics' && !account.has_saved_pin) return false
    const last = account.last_transaction_date ? String(account.last_transaction_date).slice(0, 10) : ''
    if (last && last >= localDayIso()) return false
    const lastTry = parseInt(localStorage.getItem(autoSyncKey(account.id)) || '0', 10)
    return !(lastTry && Date.now() - lastTry < AUTO_SYNC_PAUSE_MS)
}

// Ruft die Umsätze der Konten ohne Rückfrage ab. pins: Map Konto-ID → PIN
// (sonst wird die gespeicherte PIN geladen). Verlangt die Bank eine TAN,
// übernimmt der gewohnte TAN-Dialog.
async function autoSyncAccounts(accounts, { pins = null, quiet = false } = {}) {
    if (autoSyncRunning || !accounts.length) return
    autoSyncRunning = true
    let imported = 0, done = 0
    try {
        for (const account of accounts) {
            if (showSyncDialog.value || showTanDialog.value) break
            const ebics = account.bank_access === 'ebics'
            let pin = ebics ? '' : (pins?.get(account.id) || '')
            if (!ebics && !pin && account.has_saved_pin) pin = await banking.loadBankingPin(account.id).catch(() => '')
            if (!ebics && !pin) continue
            localStorage.setItem(autoSyncKey(account.id), String(Date.now()))
            syncingAccountId.value = account.id
            try {
                const result = ebics ? await banking.syncEbicsTransactions(account.id) : await banking.syncTransactions(account.id, pin, null, null)
                if (result.tanRequired) {
                    syncAccount.value = account; syncPin.value = pin; rememberPin.value = !!account.has_saved_pin
                    tanInput.value = ''; showTanDialog.value = true
                    if (banking.tanChallenge.decoupled) startDecoupledPolling()
                    return
                }
                imported += result.importedCount || 0
                done++
            } catch (e) {
                alerts.error(account.name + ': ' + e.message)
            }
            syncingAccountId.value = null
        }
        if (!done) return
        if (imported > 0) alerts.success(t('BankingView.alerts.syncSuccess', { count: imported }))
        else if (!quiet) alerts.info(t('BankingView.alerts.syncNoNew'))
        await banking.fetchAccounts()
        await loadTransactions()
    } finally {
        if (!showTanDialog.value) syncingAccountId.value = null
        autoSyncRunning = false
    }
}

function syncAfterTransfer() {
    const pins = new Map(sentAccountPins)
    sentAccountPins.clear()
    const accounts = banking.accounts.value.filter(a => a.bank_access === 'fints' && pins.has(a.id))
    return autoSyncAccounts(accounts, { pins })
}

let batchSubmitTotalCache = 0
const batchSubmitTotal = computed(() => batchSubmitTotalCache)

function closePinDialog() { if (sentAccountPins.size) syncAfterTransfer(); submitPin.value = ''; submitTarget.value = null; batchSubmitIds.value = []; batchId.value = null; pendingGroups.value = []; showPinDialog.value = false }

async function executeSubmitTransfer() {
    if (!submitPin.value) return
    try {
        const result = isBatchSubmit.value
            ? await transfers.submitTransferBatch(batchSubmitIds.value, submitPin.value, batchExecutionDate.value)
            : await transfers.submitTransfer(submitTarget.value.id, submitPin.value)
        if (result.vopApprovalRequired) { showPinDialog.value = false; showVopDialog.value = true; return }
        if (result.tanRequired) {
            if (isBatchSubmit.value && result.batchId) batchId.value = result.batchId
            showPinDialog.value = false; transferTanInput.value = ''; showTransferTanDialog.value = true
        } else {
            if (rememberTransferPin.value && submitBankAccountId.value) {
                banking.saveBankingPin(submitBankAccountId.value, submitPin.value).catch(() => {})
                banking.fetchAccounts()
            }
            noteTransferSent()
            const key = isBatchSubmit.value ? 'BankingView.alerts.batchSubmitted' : 'BankingView.alerts.transferSubmitted'
            const params = isBatchSubmit.value ? { count: result.count } : {}
            submitPin.value = ''; showPinDialog.value = false; selectedIds.value = []; batchSubmitIds.value = []
            alerts.success(t(key, params))
            await transfers.fetchTransferOrders()
            await advanceGroupQueue()
        }
    } catch (e) { pendingGroups.value = []; alerts.error(e.message) }
}

async function confirmVopApproval() {
    try {
        const result = await transfers.approveVopTransfer(submitTarget.value.id, submitPin.value)
        if (result.tanRequired) { showVopDialog.value = false; transferTanInput.value = ''; showTransferTanDialog.value = true }
        else { noteTransferSent(); showVopDialog.value = false; submitPin.value = ''; alerts.success(t('BankingView.alerts.transferSubmitted')); await transfers.fetchTransferOrders(); await advanceGroupQueue() }
    } catch (e) { pendingGroups.value = []; showVopDialog.value = false; submitPin.value = ''; alerts.error(e.message) }
}

function cancelVopApproval() { showVopDialog.value = false; submitPin.value = ''; submitTarget.value = null; pendingGroups.value = []; alerts.info(t('BankingView.alerts.transferCancelled')) }

async function submitTanForTransfer() {
    const tanValue = transfers.tanChallenge.decoupled ? '' : transferTanInput.value
    if (!transfers.tanChallenge.decoupled && !transferTanInput.value) return
    stopDecoupledPolling()
    try {
        const result = isBatchSubmit.value
            ? await transfers.submitTransferBatchTan(batchId.value, tanValue, submitPin.value)
            : await transfers.submitTransferTan(submitTarget.value.id, tanValue, submitPin.value)
        if (result.tanRequired) {
            if (result.batchId) batchId.value = result.batchId
            transferTanInput.value = ''
            if (transfers.tanChallenge.decoupled) startTransferDecoupledPolling()
            return
        }
        if (rememberTransferPin.value && submitBankAccountId.value) {
            banking.saveBankingPin(submitBankAccountId.value, submitPin.value).catch(() => {})
            banking.fetchAccounts()
        }
        // Erfolgsmeldung VOR dem Leeren von batchSubmitIds bestimmen — sonst ist
        // isBatchSubmit bereits false und es käme fälschlich der Einzel-Toast.
        noteTransferSent()
        const key = isBatchSubmit.value ? 'BankingView.alerts.batchSubmitted' : 'BankingView.alerts.transferSubmitted'
        const params = isBatchSubmit.value ? { count: result.count || batchSubmitIds.value.length } : {}
        showTransferTanDialog.value = false; submitPin.value = ''; transferTanInput.value = ''
        selectedIds.value = []; batchSubmitIds.value = []
        alerts.success(t(key, params))
        await transfers.fetchTransferOrders()
        await advanceGroupQueue()
    } catch (e) { pendingGroups.value = []; alerts.error(e.message) }
}

async function runReconcile() {
    reconciling.value = true
    try {
        const result = await transfers.reconcileTransfers(null)
        await transfers.fetchTransferOrders()
        const matched = result.matched_count || 0
        const expired = result.expired_count || 0
        if (!matched && !expired) alerts.info(t('BankingView.alerts.reconcileNoChanges'))
        else alerts.success(t('BankingView.alerts.reconcileResult', { matched, expired }))
    } catch (e) { alerts.error(e.message) }
    finally { reconciling.value = false }
}

// ── Tabs: Abgleich ────────────────────────────────────────
const invoiceTab           = ref('receivables')
const invoiceSearch        = ref('')
const selectedTransaction  = ref(null)
const selectedForBooking   = ref([])

const unmatchedTransactions = computed(() =>
    (banking.transactions.value || []).filter(t => ['unmatched','matched'].includes(t.match_status))
)

const filteredInvoices = computed(() => {
    const list = invoiceTab.value === 'receivables'
        ? (matching.openInvoices.value?.receivables || [])
        : (matching.openInvoices.value?.payables    || [])
    if (!invoiceSearch.value) return list
    const q = invoiceSearch.value.toLowerCase()
    return list.filter(i =>
        (i.invnumber||'').toLowerCase().includes(q) ||
        (i.customer_name||'').toLowerCase().includes(q) ||
        (i.vendor_name||'').toLowerCase().includes(q)
    )
})

function selectTransaction(bt) {
    selectedTransaction.value = bt
}

async function matchInvoiceToTransaction(inv) {
    if (!selectedTransaction.value) { alerts.info('Bitte zuerst einen Bankumsatz auswählen'); return }
    try {
        await matching.matchTransaction(selectedTransaction.value.id, invoiceTab.value === 'payables' ? 'ap' : 'ar', inv.id)
        alerts.success(t('BankingView.alerts.matchSuccess'))
        selectedTransaction.value = null
        await loadTransactions()
        await matching.fetchOpenInvoices(selectedAccountId.value)
    } catch (e) { alerts.error(e.message) }
}

async function runAutoMatchAction() {
    try {
        const result = await matching.runAutoMatch(selectedAccountId.value)
        alerts.success(t('BankingView.reconciliation.matchCount', { count: result.count || 0 }))
        await loadTransactions()
    } catch (e) { alerts.error(e.message) }
}

async function bookSelectedAction() {
    if (!selectedForBooking.value.length) return
    const ok = await Swal.fire({ title: t('BankingView.reconciliation.confirmBook'), icon: 'question', showCancelButton: true })
    if (!ok.isConfirmed) return
    try {
        await matching.bookMatchedTransactions(selectedForBooking.value, selectedAccountId.value)
        alerts.success(t('BankingView.reconciliation.bookSuccess', { count: selectedForBooking.value.length }))
        selectedForBooking.value = []
        await loadTransactions()
    } catch (e) { alerts.error(e.message) }
}

// ── Sync ──────────────────────────────────────────────────
const showSyncDialog  = ref(false)
const showTanDialog   = ref(false)
const syncAccount     = ref(null)
const syncPin         = ref('')
const rememberPin     = ref(true)
const tanInput        = ref('')
let   decoupledPollTimer = null

function openSyncDialog(account) {
    syncAccount.value = account
    syncingAccountId.value = account.id
    if (account.bank_access === 'ebics') { runEbicsSync(account); return }
    if (account.has_saved_pin) {
        banking.loadBankingPin(account.id).then(pin => {
            if (pin) { syncPin.value = pin; rememberPin.value = true; runSync(); return }
            syncPin.value = ''; showSyncDialog.value = true
        }).catch(() => { syncPin.value = ''; showSyncDialog.value = true })
    } else {
        syncPin.value = ''; rememberPin.value = true; showSyncDialog.value = true
    }
}

// EBICS braucht weder PIN noch TAN: gleich abrufen
async function runEbicsSync(account) {
    try {
        const result = await banking.syncEbicsTransactions(account.id)
        if (result.importedCount > 0) alerts.success(t('BankingView.alerts.syncSuccess', { count: result.importedCount }))
        else alerts.info(t('BankingView.alerts.syncNoNew'))
        await banking.fetchAccounts()
        await loadTransactions()
    } catch (e) { alerts.error(e.message) } finally { syncingAccountId.value = null }
}

function closeSyncDialog() { syncPin.value = ''; showSyncDialog.value = false; syncingAccountId.value = null }

async function deleteSavedPin() {
    try { await banking.deleteBankingPin(syncAccount.value.id); await banking.fetchAccounts(); alerts.info(t('BankingView.sync.pinDeleted')) }
    catch (e) { alerts.error(e.message) }
}

function stopDecoupledPolling() { if (decoupledPollTimer) { clearTimeout(decoupledPollTimer); decoupledPollTimer = null } }

function startDecoupledPolling() {
    stopDecoupledPolling()
    const tick = async () => {
        if (!showTanDialog.value) { stopDecoupledPolling(); return }
        try {
            const result = await banking.submitTan(syncAccount.value.id, '', syncPin.value)
            if (result.tanRequired) { decoupledPollTimer = setTimeout(tick, 2000); return }
            stopDecoupledPolling()
            if (rememberPin.value) banking.saveBankingPin(syncAccount.value.id, syncPin.value).catch(()=>{})
            showTanDialog.value = false; syncPin.value = ''; tanInput.value = ''; syncingAccountId.value = null
            if (result.importedCount > 0) alerts.success(t('BankingView.alerts.syncSuccess', { count: result.importedCount }))
            else alerts.info(t('BankingView.alerts.syncNoNew'))
            activeTab.value = 'transactions'
            await banking.fetchAccounts()
            await loadTransactions()
        } catch (e) { stopDecoupledPolling(); alerts.error(e.message) }
    }
    decoupledPollTimer = setTimeout(tick, 2000)
}

watch(showTanDialog, v => { if (!v) stopDecoupledPolling() })

function startTransferDecoupledPolling() {
    stopDecoupledPolling()
    const tick = async () => {
        if (!showTransferTanDialog.value) { stopDecoupledPolling(); return }
        try {
            const result = isBatchSubmit.value
                ? await transfers.submitTransferBatchTan(batchId.value, '', submitPin.value)
                : await transfers.submitTransferTan(submitTarget.value?.id, '', submitPin.value)
            if (result.tanRequired) {
                if (result.batchId) batchId.value = result.batchId
                decoupledPollTimer = setTimeout(tick, 2000)
                return
            }
            stopDecoupledPolling()
            if (rememberTransferPin.value && submitBankAccountId.value) {
                banking.saveBankingPin(submitBankAccountId.value, submitPin.value).catch(() => {})
                banking.fetchAccounts()
            }
            // Erfolgsmeldung VOR dem Leeren von batchSubmitIds bestimmen (sonst Einzel-Toast).
            noteTransferSent()
            const key = isBatchSubmit.value ? 'BankingView.alerts.batchSubmitted' : 'BankingView.alerts.transferSubmitted'
            const params = isBatchSubmit.value ? { count: result.count || batchSubmitIds.value.length } : {}
            showTransferTanDialog.value = false; submitPin.value = ''; transferTanInput.value = ''
            selectedIds.value = []; batchSubmitIds.value = []
            alerts.success(t(key, params))
            await transfers.fetchTransferOrders()
            await advanceGroupQueue()
        } catch (e) { stopDecoupledPolling(); pendingGroups.value = []; showTransferTanDialog.value = false; submitPin.value = ''; alerts.error(e.message) }
    }
    decoupledPollTimer = setTimeout(tick, 2000)
}

watch(showTransferTanDialog, v => {
    if (!v) { stopDecoupledPolling(); return }
    if (transfers.tanChallenge.decoupled) startTransferDecoupledPolling()
})

// Abbruch im TAN-Dialog: laufende Gruppen-Warteschlange verwerfen.
function cancelTransferTan() {
    pendingGroups.value = []
    showTransferTanDialog.value = false
    // Bereits gesendete Überweisungen der abgebrochenen Kette trotzdem abholen
    if (sentAccountPins.size) syncAfterTransfer()
}

async function runSync() {
    if (!syncPin.value) return
    try {
        const result = await banking.syncTransactions(syncAccount.value.id, syncPin.value, null, null)
        if (result.tanRequired) {
            showSyncDialog.value = false; tanInput.value = ''; showTanDialog.value = true
            if (banking.tanChallenge.decoupled) startDecoupledPolling()
        } else {
            if (rememberPin.value) banking.saveBankingPin(syncAccount.value.id, syncPin.value).catch(()=>{})
            syncPin.value = ''; showSyncDialog.value = false; syncingAccountId.value = null
            if (result.importedCount > 0) alerts.success(t('BankingView.alerts.syncSuccess', { count: result.importedCount }))
            else alerts.info(t('BankingView.alerts.syncNoNew'))
            activeTab.value = 'transactions'
            await banking.fetchAccounts()
            await loadTransactions()
        }
    } catch (e) { alerts.error(e.message) }
}

function startSync() { return runSync() }

async function submitTanAction() {
    const isDecoupled = banking.tanChallenge.decoupled
    if (!isDecoupled && !tanInput.value) return
    stopDecoupledPolling()
    try {
        const result = await banking.submitTan(syncAccount.value.id, isDecoupled ? '' : tanInput.value, syncPin.value)
        if (result.tanRequired) { if (isDecoupled) startDecoupledPolling(); return }
        if (rememberPin.value) banking.saveBankingPin(syncAccount.value.id, syncPin.value).catch(()=>{})
        showTanDialog.value = false; syncPin.value = ''; tanInput.value = ''; syncingAccountId.value = null
        if (result.importedCount > 0) alerts.success(t('BankingView.alerts.syncSuccess', { count: result.importedCount }))
        else alerts.info(t('BankingView.alerts.syncNoNew'))
        activeTab.value = 'transactions'
        await banking.fetchAccounts()
        await loadTransactions()
    } catch (e) { alerts.error(e.message) }
}

// ── Bankzugang (FinTS oder EBICS) ─────────────────────────
const bankAccessDialog = ref(null)
function openBankAccess(account) { bankAccessDialog.value?.open(account) }

// ── Hilfsfunktionen ───────────────────────────────────────
function formatCurrency(v)   { return new Intl.NumberFormat('de-DE', { style: 'currency', currency: 'EUR' }).format(v || 0) }
function formatIban(iban)     { return iban ? iban.replace(/(.{4})/g, '$1 ').trim() : '—' }
function formatDateShort(d)   { return d ? new Date(d).toLocaleDateString('de-DE') : '—' }
function capitalize(s)        { return s ? s.split('_').map(w => w.charAt(0).toUpperCase() + w.slice(1)).join('') : '' }
function txStatusColor(s)     { return { unmatched: 'warning', matched: 'info', booked: 'success', ignored: 'default' }[s] || 'default' }
function transferStatusColor(s) { return { draft: 'default', pending_tan: 'warning', submitted: 'info', executed: 'success', rejected: 'error', cancelled: 'default', expired: 'warning' }[s] || 'default' }

// ── Initialisierung ───────────────────────────────────────
onMounted(async () => {
    await Promise.all([banking.fetchAccounts(), transfers.fetchTransferOrders(), tmplStore.fetchGroups(), tmplStore.fetchTemplates()])
    if (!selectedAccountId.value && banking.accounts.value.length > 0) {
        selectedAccountId.value = banking.accounts.value[0].id
    }
    await Promise.all([
        loadTransactions(),
        soStore.fetchStandingOrders(selectedAccountId.value),
        soStore.fetchMandates(selectedAccountId.value),
        bankUtils.fetchAlerts(selectedAccountId.value),
        bankUtils.fetchDirectDebits(selectedAccountId.value),
        loadForecast(),
        selectedAccountId.value ? matching.fetchOpenInvoices(selectedAccountId.value) : Promise.resolve(),
    ])
    // Letzter Umsatz mindestens einen Tag alt → Umsätze ohne Zutun abrufen
    autoSyncAccounts(banking.accounts.value.filter(needsAutoSync), { quiet: true })
    // Query-Parameter: direkt Überweisungs-Dialog öffnen
    const newFor = parseInt(route.query.new_for, 10)
    if (newFor > 0) openNewTransfer(newFor)
    if (route.query.tab) activeTab.value = route.query.tab

    // Query-Parameter: aus einer Rechnung kommend den Such-Filter vorbelegen,
    // damit nur der/die betreffende(n) Umsatz/Umsätze sichtbar sind. Datumsfilter
    // wird hierfür geleert (die Zahlung kann auch aus einem früheren Jahr stammen).
    if (route.query.q) {
        applyingJump = true
        const focusAcct = parseInt(route.query.account, 10)
        if (focusAcct > 0) selectedAccountId.value = focusAcct
        activeTab.value = 'transactions'
        matchFilter.value = 'all'
        fromDate.value = ''
        toDate.value = ''
        txSearch.value = String(route.query.q)
        await loadTransactions()
        applyingJump = false
    }
    // Trust-Anker-Refresh global starten (läuft für die gesamte Browser-Session)
    startGlobalKeepAlive()
})

watch(selectedAccountId, async (id) => {
    if (!id) return
    if (!applyingJump) {
        matchFilter.value = 'all'; fromDate.value = FY_START; toDate.value = FY_END; txSearch.value = ''
    }
    await Promise.all([
        loadTransactions(),
        matching.fetchOpenInvoices(id),
        soStore.fetchStandingOrders(id),
        soStore.fetchMandates(id),
        bankUtils.fetchAlerts(id),
        bankUtils.fetchDirectDebits(id),
        loadForecast(),
    ])
})

watch(activeTab, async (tab) => {
    if (tab === 'transactions') await loadTransactions()
    if (tab === 'reconciliation' && selectedAccountId.value) {
        await banking.fetchTransactions(selectedAccountId.value, { match_status: 'all' })
        await matching.fetchOpenInvoices(selectedAccountId.value)
    }
    if (tab === 'liquidity' && selectedAccountId.value && !bankUtils.forecast.value.length) {
        await loadForecast()
    }
})
</script>

<style scoped>
/* ── Kopf der Seite ─────────────────────────────────────── */
.bank-hero {
    display: grid;
    grid-template-columns: minmax(280px, 1.1fr) minmax(0, 2fr) auto;
    gap: 24px;
    align-items: center;
    padding: 20px 24px;
    margin-bottom: 16px;
    border-radius: 20px;
    color: #fff;
    background:
        radial-gradient(120% 140% at 100% 0%, rgba(255, 255, 255, 0.18) 0%, rgba(255, 255, 255, 0) 55%),
        linear-gradient(135deg, rgb(var(--v-theme-primary)) 0%, color-mix(in srgb, rgb(var(--v-theme-primary)) 72%, #0b1b3a) 100%);
    box-shadow: 0 8px 24px rgba(var(--v-theme-primary), 0.25);
}
.bank-hero__account { display: flex; align-items: center; gap: 4px; }
.bank-hero__select { max-width: 320px; }
.bank-hero__select :deep(.v-field) {
    background: rgba(255, 255, 255, 0.16);
    color: #fff;
    font-weight: 600;
}
.bank-hero__select :deep(.v-icon) { color: #fff; opacity: 1; }
.bank-hero__help { color: #fff; }
.bank-hero__balance {
    margin-top: 10px;
    font-size: clamp(2rem, 1.4rem + 1.6vw, 2.9rem);
    font-weight: 700;
    line-height: 1.1;
    letter-spacing: -0.01em;
    font-variant-numeric: tabular-nums;
}
.bank-hero--negative .bank-hero__balance { color: #ffd0d0; }
.bank-hero__sub { margin-top: 4px; font-size: 0.95rem; }
.bank-hero__kpis {
    display: grid;
    grid-template-columns: repeat(3, minmax(0, 1fr));
    gap: 12px;
}
.bank-kpi {
    display: flex;
    align-items: center;
    gap: 12px;
    padding: 14px 16px;
    border: 0;
    border-radius: 14px;
    background: rgba(255, 255, 255, 0.14);
    color: #fff;
    text-align: left;
    min-width: 0;
}
.bank-kpi--link { cursor: pointer; transition: background 0.15s; }
.bank-kpi--link:hover { background: rgba(255, 255, 255, 0.24); }
.bank-kpi--warn { background: rgba(255, 183, 77, 0.3); }
.bank-kpi__value {
    font-size: 1.25rem;
    font-weight: 700;
    line-height: 1.2;
    white-space: nowrap;
    font-variant-numeric: tabular-nums;
}
.bank-kpi__label { font-size: 0.9rem; }
.bank-hero__actions { display: flex; flex-direction: column; gap: 8px; align-items: stretch; }
.bank-hero__primary {
    background: #fff !important;
    color: rgb(var(--v-theme-primary)) !important;
    font-weight: 700;
}
.bank-hero__secondary { color: #fff !important; border-color: rgba(255, 255, 255, 0.7) !important; }
@media (max-width: 1400px) {
    .bank-hero { grid-template-columns: minmax(260px, 1fr) minmax(0, 1.6fr); }
    .bank-hero__actions { grid-column: 1 / -1; flex-direction: row; flex-wrap: wrap; }
}
@media (max-width: 900px) {
    .bank-hero { grid-template-columns: 1fr; padding: 16px; }
    .bank-hero__kpis { grid-template-columns: 1fr; }
}

/* ── Reiter ─────────────────────────────────────────────── */
.bank-tabs :deep(.v-tab) {
    font-size: 0.95rem;
    font-weight: 600;
    letter-spacing: 0;
    text-transform: none;
    min-height: 48px;
}
.bank-tabs__count {
    margin-left: 8px;
    min-width: 22px;
    padding: 0 7px;
    border-radius: 11px;
    background: rgba(var(--v-theme-primary), 0.14);
    color: rgb(var(--v-theme-primary));
    font-size: 0.78rem;
    font-weight: 700;
    line-height: 22px;
}
.bank-tabs__count--warn { background: rgb(var(--v-theme-warning)); color: #fff; }

/* ── Werkzeugzeile der Reiter ───────────────────────────── */
.bank-heading { font-size: 1rem; font-weight: 500; }
.bank-pill {
    --pill: var(--v-theme-on-surface);
    display: inline-flex;
    align-items: center;
    height: 40px;
    padding: 0 14px;
    border-radius: 20px;
    border: 1.5px solid rgba(var(--pill), 0.3);
    background: rgba(var(--pill), 0.05);
    color: rgb(var(--v-theme-on-surface));
    font-size: 0.95rem;
    font-weight: 500;
    cursor: pointer;
    transition: background 0.15s, color 0.15s, border-color 0.15s;
}
.bank-pill--neutral { --pill: var(--v-theme-primary); }
.bank-pill--warn    { --pill: var(--v-theme-warning); }
.bank-pill--info    { --pill: var(--v-theme-info); }
.bank-pill--ok      { --pill: var(--v-theme-success); }
.bank-pill:hover { background: rgba(var(--pill), 0.14); }
.bank-pill--active { background: rgb(var(--pill)); border-color: rgb(var(--pill)); color: #fff; }
.bank-pill__count {
    margin-left: 8px;
    min-width: 22px;
    padding: 0 6px;
    border-radius: 11px;
    background: rgba(var(--pill), 0.18);
    font-size: 0.8rem;
    font-weight: 700;
    line-height: 22px;
    text-align: center;
}
.bank-pill--active .bank-pill__count { background: rgba(255, 255, 255, 0.28); }

/* ── Kennzahl-Kacheln (Liquidität) ──────────────────────── */
.bank-tiles {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(220px, 1fr));
    gap: 12px;
}
.bank-tile {
    padding: 16px 18px;
    border-radius: 16px;
    background: rgba(var(--v-theme-primary), 0.07);
    border-left: 6px solid rgb(var(--v-theme-primary));
}
.bank-tile--ok    { background: rgba(var(--v-theme-success), 0.09); border-left-color: rgb(var(--v-theme-success)); }
.bank-tile--error { background: rgba(var(--v-theme-error), 0.09);   border-left-color: rgb(var(--v-theme-error)); }
.bank-tile__label { font-size: 0.9rem; font-weight: 600; }
.bank-tile__value { font-size: 1.6rem; font-weight: 700; line-height: 1.25; font-variant-numeric: tabular-nums; }
.bank-tile--error .bank-tile__value { color: rgb(var(--v-theme-error)); }
.bank-tile__sub { font-size: 0.9rem; }

/* ── Kontenkarten ───────────────────────────────────────── */
.account-card { cursor: pointer; transition: box-shadow 0.15s, border-color 0.15s, transform 0.15s; }
.account-card:hover { box-shadow: 0 6px 18px rgba(0, 0, 0, 0.1); transform: translateY(-1px); }
.account-card--active { border-color: rgb(var(--v-theme-primary)); border-width: 2px; }

/* ── Dialoge ────────────────────────────────────────────── */
.bank-form__hint {
    font-size: 0.9rem;
    font-weight: 600;
    color: rgb(var(--v-theme-primary));
}
.bank-picked {
    display: flex;
    align-items: center;
    padding: 10px 12px;
    border-radius: 12px;
    background: rgba(var(--v-theme-primary), 0.07);
}

.tab-toolbar {
    display: flex;
    align-items: center;
    gap: 8px;
    margin-bottom: 12px;
    flex-wrap: wrap;
}
/* Datumsfelder: feste Breite statt max-width, sonst quetscht Flex das native
   Datumsfeld unter die Breite von "tt.mm.jjjj" + Kalender-Icon */
.tab-toolbar .tx-date {
    flex: 0 0 170px;
    max-width: 170px;
}
.recon-list {
    max-height: 480px;
    overflow-y: auto;
}
.selected-tx {
    background: rgba(var(--v-theme-primary), 0.08) !important;
    border-left: 3px solid rgb(var(--v-theme-primary));
}
:deep(.tx-bookable) {
    cursor: pointer;
}
:deep(.tx-booked) {
    opacity: 0.65;
}
.tx-assignments { max-width: 150px; }
.tx-assignments .text-truncate { max-width: 150px; }
</style>
