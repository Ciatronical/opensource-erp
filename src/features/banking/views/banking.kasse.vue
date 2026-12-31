<template>
    <NavbarView />
    <v-container fluid>

        <v-alert type="info" variant="tonal" density="comfortable" icon="mdi-information-outline" class="mb-3" :text="t('KasseView.info')" />

        <!-- Header -->
        <v-row align="center" class="mb-3">
            <v-col>
                <h1 class="text-h5">
                    <v-icon start>mdi-cash-register</v-icon>
                    {{ t('KasseView.title') }}
                    <span v-if="selectedRegister" class="text-body-2 text-disabled ml-2">
                        {{ selectedRegister.chart_description }} · {{ t('KasseView.chartAccount') }} {{ selectedRegister.chart_accno }}
                    </span>
                </h1>
            </v-col>
            <v-col v-if="registers.length > 1" cols="auto">
                <v-select
                    v-model="selectedRegisterId"
                    :items="registers"
                    :item-title="r => `${r.chart_accno} – ${r.name}`"
                    item-value="id"
                    density="compact"
                    hide-details
                    variant="outlined"
                    style="min-width:240px"
                    prepend-inner-icon="mdi-cash-register"
                />
            </v-col>
            <v-col cols="auto">
                <!-- Anfangsbestand: Bargeld am Stichtag (Start mit OSERP, Übernahme aus einem anderen Kassenbuch) -->
                <v-btn
                    v-if="selectedRegister"
                    variant="tonal"
                    size="small"
                    class="mr-2"
                    @click="showOpeningDialog = true"
                >
                    <v-icon start>mdi-ray-start-arrow</v-icon>
                    {{ t('KasseView.opening.button') }}
                </v-btn>
                <v-btn
                    v-if="selectedRegister"
                    color="primary"
                    variant="flat"
                    size="small"
                    @click="openNewTransaction()"
                >
                    <v-icon start>mdi-cash-plus</v-icon>
                    {{ t('KasseView.newTransaction') }}
                </v-btn>
                <v-progress-circular v-else-if="loading" indeterminate size="24" />
            </v-col>
        </v-row>

        <v-alert
            v-if="!loading && registers.length === 0"
            type="info"
            variant="tonal"
            class="mb-4"
        >
            {{ t('KasseView.noKassaAccount') }}
        </v-alert>

        <!-- Statistik-Karten -->
        <v-row v-if="selectedRegister" class="mb-3">
            <v-col cols="12" sm="4">
                <v-card :color="(selectedRegister.balance ?? 0) >= 0 ? 'primary' : 'error'" variant="tonal">
                    <v-card-text class="text-center py-3">
                        <div class="text-h5 font-weight-bold">{{ formatCurrency(selectedRegister.balance) }}</div>
                        <div class="text-body-2">{{ t('KasseView.balance') }}</div>
                        <div class="text-caption text-disabled mt-1">
                            {{ t('KasseView.chartAccount') }}: {{ selectedRegister.chart_accno }}
                            <span v-if="selectedRegister.last_transaction_date"> · {{ t('KasseView.lastEntry') }}: {{ formatDateShort(selectedRegister.last_transaction_date) }}</span>
                        </div>
                    </v-card-text>
                </v-card>
            </v-col>
            <v-col cols="6" sm="4">
                <v-card color="success" variant="tonal">
                    <v-card-text class="text-center py-3">
                        <v-icon size="24" class="mb-1">mdi-arrow-down-bold</v-icon>
                        <div class="text-h6 font-weight-bold">{{ formatCurrency(selectedRegister.income_this_month) }}</div>
                        <div class="text-body-2">{{ t('KasseView.incomeThisMonth') }}</div>
                    </v-card-text>
                </v-card>
            </v-col>
            <v-col cols="6" sm="4">
                <v-card color="warning" variant="tonal">
                    <v-card-text class="text-center py-3">
                        <v-icon size="24" class="mb-1">mdi-arrow-up-bold</v-icon>
                        <div class="text-h6 font-weight-bold">{{ formatCurrency(selectedRegister.expenses_this_month) }}</div>
                        <div class="text-body-2">{{ t('KasseView.expensesThisMonth') }}</div>
                    </v-card-text>
                </v-card>
            </v-col>
        </v-row>

        <!-- TSE: Absicherung der Kasse, Tagesabschluss, DSFinV-K -->
        <KasseTse v-if="selectedRegister" :tse="tse" :register="selectedRegister" :registers="registers" @changed="reloadTse" />

        <!-- Tabs -->
        <v-tabs v-if="selectedRegister" v-model="activeTab" color="primary" class="mb-4">
            <v-tab value="transactions" prepend-icon="mdi-book-open-variant">
                {{ t('KasseView.tabCashbook') }}
            </v-tab>
            <v-tab value="invoices" prepend-icon="mdi-file-document-outline">
                {{ t('KasseView.tabInvoices') }}
            </v-tab>
            <v-tab value="payables" prepend-icon="mdi-file-document-arrow-right-outline">
                {{ t('KasseView.tabPayables') }}
            </v-tab>
        </v-tabs>

        <v-window v-if="selectedRegister" v-model="activeTab">

            <!-- ── KASSENBUCH ── -->
            <v-window-item value="transactions">
                <div class="tab-toolbar mb-3">
                    <PeriodPicker v-model:mode="periodMode" v-model:year="periodYear" v-model:month="periodMonth" />

                    <v-spacer />

                    <v-text-field
                        v-model="search"
                        :label="t('KasseView.searchBookings')"
                        density="compact"
                        hide-details
                        variant="outlined"
                        prepend-inner-icon="mdi-magnify"
                        clearable
                        style="max-width:260px"
                    />

                    <v-btn-toggle v-model="typeFilter" mandatory density="compact" variant="outlined" rounded="lg">
                        <v-btn value="all" size="small">{{ t('KasseView.filterAll') }}</v-btn>
                        <v-btn value="income" size="small" color="success">{{ t('KasseView.filterIncome') }}</v-btn>
                        <v-btn value="expense" size="small" color="error">{{ t('KasseView.filterExpense') }}</v-btn>
                    </v-btn-toggle>

                    <!-- Gedruckt wird immer der volle Zeitraum: ein Kassenbuch mit
                         herausgefiltertem Teil wäre kein Kassenbuch mehr. -->
                    <v-btn variant="tonal" size="small" class="text-none" :loading="printing" @click="printCashbook">
                        <v-icon start size="small">mdi-printer-outline</v-icon>
                        {{ t('KasseView.print') }}
                    </v-btn>

                    <!-- Export: PDF/CSV zum Speichern, DATEV-Paket (Buchungsstapel + Belege) als ZIP -->
                    <v-menu>
                        <template #activator="{ props: menu }">
                            <v-btn v-bind="menu" variant="tonal" size="small" class="text-none" :loading="exporting">
                                <v-icon start size="small">mdi-download-outline</v-icon>
                                {{ t('KasseView.export.button') }}
                                <v-icon end size="small">mdi-menu-down</v-icon>
                            </v-btn>
                        </template>
                        <v-list density="compact">
                            <v-list-item prepend-icon="mdi-file-pdf-box" :title="t('KasseView.export.pdf')" @click="downloadPdf" />
                            <v-list-item prepend-icon="mdi-file-delimited-outline" :title="t('KasseView.export.csv')" @click="downloadCsv" />
                            <v-list-item prepend-icon="mdi-folder-zip-outline" :title="t('KasseView.export.datev')" :subtitle="t('KasseView.export.datevHint')" @click="downloadDatevPackage" />
                        </v-list>
                    </v-menu>

                    <v-btn variant="tonal" size="small" class="text-none" color="primary" @click="showSendDialog = true">
                        <v-icon start size="small">mdi-email-send-outline</v-icon>
                        {{ t('KasseView.send.button') }}
                    </v-btn>
                </div>

                <!-- Summenleiste (sortier-/filterunabhängig) -->
                <v-sheet class="kassenbuch-summary-bar mb-3 px-4 py-2 d-flex flex-wrap align-center" rounded="lg" border>
                    <div class="summary-item">
                        <span class="text-caption text-medium-emphasis">{{ t('KasseView.openingBalance') }}<span v-if="periodMode !== 'all'"> ({{ periodHint }})</span></span>
                        <span class="text-body-1 font-weight-medium">{{ formatCurrency(openingBalance) }}</span>
                    </div>
                    <v-divider vertical class="mx-3" />
                    <div class="summary-item">
                        <span class="text-caption text-medium-emphasis">{{ t('KasseView.sumIncome') }}</span>
                        <span class="text-body-1 font-weight-medium text-success">+{{ formatNumber(sumIncome) }}</span>
                    </div>
                    <v-divider vertical class="mx-3" />
                    <div class="summary-item">
                        <span class="text-caption text-medium-emphasis">{{ t('KasseView.sumExpense') }}</span>
                        <span class="text-body-1 font-weight-medium text-error">−{{ formatNumber(sumExpense) }}</span>
                    </div>
                    <v-spacer />
                    <div class="summary-item text-right">
                        <span class="text-caption text-medium-emphasis">{{ t('KasseView.closingBalance') }}</span>
                        <span class="text-h6 font-weight-bold" :class="closingBalance < 0 ? 'text-error' : 'text-primary'">{{ formatCurrency(closingBalance) }}</span>
                    </div>
                </v-sheet>

                <v-card rounded="lg" elevation="0" border>
                    <v-data-table
                        v-model:sort-by="sortBy"
                        :headers="txHeaders"
                        :items="filteredTransactions"
                        :loading="txLoading"
                        :items-per-page="-1"
                        density="comfortable"
                        hide-default-footer
                        multi-sort
                        class="kassenbuch-table"
                        @click:row="(e, { item }) => openCashbookRow(item)"
                    >
                        <template #item.transdate="{ item }">
                            <span class="text-no-wrap text-body-2">{{ formatDateShort(item.transdate) }}</span>
                        </template>

                        <template #item.reference="{ item }">
                            <span class="text-body-2">{{ item.reference || '—' }}</span>
                            <!-- Von der TSE abgesichert: Schild führt zum Kassenbeleg mit QR-Code -->
                            <v-btn
                                v-if="tse.signatureFor(item)"
                                :icon="tseIcon(tse.signatureFor(item)).icon"
                                :color="tseIcon(tse.signatureFor(item)).color"
                                :title="t(tseIcon(tse.signatureFor(item)).title)"
                                size="small"
                                variant="text"
                                @click.stop="tse.openReceipt(tse.signatureFor(item).id)"
                            />
                        </template>

                        <template #item.description="{ item }">
                            <div>
                                <div class="text-body-2">
                                    {{ item.description || (item.amount >= 0 ? t('KasseView.income') : t('KasseView.expense')) }}
                                    <span v-if="item.partner_name" class="text-disabled"> · {{ item.partner_name }}</span>
                                </div>
                                <v-chip v-if="item.source_type !== 'gl'" size="x-small" variant="tonal" :color="item.source_type === 'ar' ? 'info' : 'warning'" class="mt-1">
                                    {{ item.source_type === 'ar' ? t('KasseView.sourceAR') : t('KasseView.sourceAP') }}
                                </v-chip>
                            </div>
                        </template>

                        <template #item.gegenkonto="{ item }">
                            <div v-if="item.split_count > 1" class="text-caption text-medium-emphasis">
                                <v-chip size="x-small" variant="tonal" color="primary" prepend-icon="mdi-call-split" class="mb-1">
                                    {{ t('BankingView.split.badge', { n: item.split_count }) }}
                                </v-chip>
                                <div v-for="(l, k) in item.split_lines" :key="k" class="text-no-wrap" :title="l.description">
                                    {{ l.accno }} · {{ formatNumber(l.gross) }}<span v-if="l.tax_rate > 0"> · {{ Math.round(l.tax_rate * 100) }}&nbsp;%</span>
                                </div>
                            </div>
                            <span v-else-if="item.gegenkonto_accno" class="text-caption text-medium-emphasis">
                                {{ item.gegenkonto_accno }}<br>{{ item.gegenkonto_description }}
                            </span>
                            <span v-else class="text-disabled">—</span>
                        </template>

                        <template #item.einnahme="{ item }">
                            <span v-if="item.amount > 0" class="text-success font-weight-medium">{{ formatNumber(item.amount) }}</span>
                        </template>

                        <template #item.ausgabe="{ item }">
                            <span v-if="item.amount < 0" class="text-error font-weight-medium">{{ formatNumber(-item.amount) }}</span>
                        </template>

                        <template #item.saldo="{ item }">
                            <span class="font-weight-medium" :class="item.saldo < 0 ? 'text-error' : ''">{{ formatNumber(item.saldo) }}</span>
                        </template>

                        <template v-if="documentsEnabled" #item.document="{ item }">
                            <v-tooltip v-if="item.document_id" :text="item.document_name || t('KasseView.viewDocument')">
                                <template #activator="{ props }">
                                    <v-btn v-bind="props" icon="mdi-paperclip" size="x-small" variant="text" color="primary" @click="previewDocument(item.document_id)" />
                                </template>
                            </v-tooltip>
                            <v-tooltip v-else-if="item.source_type === 'gl'" :text="t('KasseView.uploadDocument')">
                                <template #activator="{ props }">
                                    <v-btn v-bind="props" icon="mdi-upload" size="x-small" variant="text" @click="triggerDocumentUpload(item)" />
                                </template>
                            </v-tooltip>
                        </template>

                        <template #item.actions="{ item }">
                          <div class="d-flex ga-1 justify-end" @click.stop>
                            <v-btn
                                v-if="item.source_type === 'gl'"
                                icon="mdi-pencil"
                                size="x-small"
                                variant="text"
                                color="primary"
                                :title="t('KasseView.editTransaction')"
                                @click.stop="openEditTransaction(item.gl_id)"
                            />
                            <v-btn
                                v-if="item.source_type === 'gl'"
                                icon="mdi-delete"
                                size="x-small"
                                variant="text"
                                color="error"
                                :title="t('KasseView.delete')"
                                @click="confirmDelete(item)"
                            />
                          </div>
                        </template>

                        <template #no-data>
                            <div class="text-center pa-6 text-disabled">{{ t('KasseView.noTransactions') }}</div>
                        </template>
                    </v-data-table>
                </v-card>
            </v-window-item>

            <!-- ── OFFENE AUSGANGSRECHNUNGEN ── -->
            <v-window-item value="invoices">
                <div class="tab-toolbar mb-2">
                    <PeriodPicker v-model:mode="invPeriodMode" v-model:year="invPeriodYear" v-model:month="invPeriodMonth" />
                    <v-spacer />
                    <v-text-field
                        v-model="arSearch"
                        :label="t('KasseView.searchInvoice')"
                        density="compact"
                        hide-details
                        prepend-inner-icon="mdi-magnify"
                        clearable
                        style="max-width:320px"
                        @update:model-value="debouncedLoadOpenAr"
                    />
                </div>
                <!-- Ohne diesen Hinweis wirkt es wie ein Fehler, wenn die Suche
                     Rechnungen aus einem anderen Monat zutage fördert. -->
                <div v-if="arSearch" class="text-caption text-medium-emphasis mb-2">
                    <v-icon size="14" class="mr-1">mdi-information-outline</v-icon>
                    {{ t('KasseView.searchAllPeriods') }}
                </div>

                <v-card rounded="lg" elevation="0" border>
                    <v-data-table
                        :headers="arHeaders"
                        :items="openAr"
                        :loading="arLoading"
                        :items-per-page="50"
                        density="compact"
                        hover
                        class="cursor-pointer"
                        @click:row="(e, { item }) => openInvoice(item)"
                    >
                        <template #item.transdate="{ item }">
                            <span class="text-no-wrap text-body-2">{{ formatDateShort(item.transdate) }}</span>
                        </template>
                        <template #item.duedate="{ item }">
                            <span class="text-no-wrap text-body-2" :class="isOverdue(item.duedate) ? 'text-error' : ''">
                                {{ formatDateShort(item.duedate) }}
                            </span>
                        </template>
                        <template #item.open_amount="{ item }">
                            <span class="font-weight-semibold">{{ formatCurrency(item.open_amount) }}</span>
                        </template>
                        <template #item.actions="{ item }">
                            <div class="d-flex align-center justify-end ga-1">
                                <!-- Ein Klick, voller offener Betrag, heutiges Datum,
                                     Belegnummer vergibt die Kasse selbst. -->
                                <v-btn size="small" variant="flat" color="success"
                                       :loading="bookingRow === item.id" :disabled="!!bookingRow"
                                       @click.stop="bookArNow(item)">
                                    <v-icon start>mdi-cash</v-icon>
                                    {{ t('KasseView.bookAsCash') }}
                                </v-btn>
                                <!-- Teilbetrag oder abweichendes Datum: der alte Weg
                                     ueber den Dialog bleibt daneben stehen. -->
                                <v-btn icon="mdi-tune-variant" size="small" variant="text"
                                       :disabled="!!bookingRow" :title="t('KasseView.bookWithDetails')"
                                       @click.stop="bookArAsCashDialog(item)" />
                            </div>
                        </template>
                        <template #no-data>
                            <div class="text-center pa-6 text-disabled">{{ t('KasseView.noOpenInvoices') }}</div>
                        </template>
                    </v-data-table>
                </v-card>
            </v-window-item>

            <!-- ── OFFENE EINGANGSRECHNUNGEN (Lieferanten) ── -->
            <v-window-item value="payables">
                <div class="tab-toolbar mb-2">
                    <PeriodPicker v-model:mode="invPeriodMode" v-model:year="invPeriodYear" v-model:month="invPeriodMonth" />
                    <v-spacer />
                    <v-text-field
                        v-model="apSearch"
                        :label="t('KasseView.searchPayable')"
                        density="compact"
                        hide-details
                        prepend-inner-icon="mdi-magnify"
                        clearable
                        style="max-width:320px"
                        @update:model-value="debouncedLoadOpenAp"
                    />
                </div>
                <div v-if="apSearch" class="text-caption text-medium-emphasis mb-2">
                    <v-icon size="14" class="mr-1">mdi-information-outline</v-icon>
                    {{ t('KasseView.searchAllPeriods') }}
                </div>

                <v-card rounded="lg" elevation="0" border>
                    <v-data-table
                        :headers="apHeaders"
                        :items="openAp"
                        :loading="apLoading"
                        :items-per-page="50"
                        density="compact"
                        hover
                    >
                        <template #item.transdate="{ item }">
                            <span class="text-no-wrap text-body-2">{{ formatDateShort(item.transdate) }}</span>
                        </template>
                        <template #item.duedate="{ item }">
                            <span class="text-no-wrap text-body-2" :class="isOverdue(item.duedate) ? 'text-error' : ''">
                                {{ formatDateShort(item.duedate) }}
                            </span>
                        </template>
                        <template #item.open_amount="{ item }">
                            <span class="font-weight-semibold">{{ formatCurrency(item.open_amount) }}</span>
                        </template>
                        <template #item.actions="{ item }">
                            <div class="d-flex align-center justify-end ga-1">
                                <v-btn size="small" variant="flat" color="warning"
                                       :loading="bookingRow === item.id" :disabled="!!bookingRow"
                                       @click.stop="bookApNow(item)">
                                    <v-icon start>mdi-cash-minus</v-icon>
                                    {{ t('KasseView.payCash') }}
                                </v-btn>
                                <v-btn icon="mdi-tune-variant" size="small" variant="text"
                                       :disabled="!!bookingRow" :title="t('KasseView.bookWithDetails')"
                                       @click.stop="bookApAsCashDialog(item)" />
                            </div>
                        </template>
                        <template #no-data>
                            <div class="text-center pa-6 text-disabled">{{ t('KasseView.noOpenPayables') }}</div>
                        </template>
                    </v-data-table>
                </v-card>
            </v-window-item>

        </v-window>

        <!-- ── Dialog: gebuchten Vorgang ansehen (Beine, Positionen) ── -->
        <BookingDetailDialog
            v-model="showDetail"
            mode="cash"
            :trans-id="detailTransId"
            :cash-register-id="selectedRegisterId"
            @edit="b => openEditTransaction(b.head.id)"
            @delete="b => { showDetail = false; confirmDelete({ gl_id: b.head.id }) }"
            @open-invoice="b => router.push({ name: 'faktura-invoice-view', params: { id: b.head.id } })"
        />

        <!-- ── Dialog: Kassenbuch per E-Mail versenden ── -->
        <KasseSendDialog
            v-model="showSendDialog"
            :register-id="selectedRegisterId"
            :from-date="fromDate"
            :to-date="toDate"
            :period-label="periodMode === 'all' ? '' : periodHint"
            @download-package="downloadDatevPackage"
        />

        <!-- ── Dialog: Anfangsbestand der Kasse ── -->
        <KasseOpeningDialog
            v-model="showOpeningDialog"
            :register-id="selectedRegisterId"
            :year="periodYear"
            @saved="onOpeningSaved"
        />

        <!-- ── Dialog: Neue manuelle Buchung ── -->
        <v-dialog v-model="showTransactionDialog" max-width="760" persistent>
            <v-card>
                <v-card-title>{{ editGlId ? t('KasseView.editTransaction') : t('KasseView.newTransaction') }}</v-card-title>
                <v-card-text>
                    <v-btn-toggle
                        v-model="txData.type"
                        mandatory
                        density="compact"
                        variant="outlined"
                        rounded="lg"
                        color="primary"
                        class="mb-4"
                    >
                        <v-btn value="income">
                            <v-icon start>mdi-arrow-down-bold</v-icon>
                            {{ t('KasseView.income') }}
                        </v-btn>
                        <v-btn value="expense">
                            <v-icon start>mdi-arrow-up-bold</v-icon>
                            {{ t('KasseView.expense') }}
                        </v-btn>
                    </v-btn-toggle>

                    <v-text-field
                        v-model="txData.transdate"
                        :label="t('KasseView.date')"
                        type="date"
                        density="compact"
                        variant="outlined"
                        class="mb-3"
                    />
                    <v-text-field
                        v-model="txData.amount"
                        :label="t('KasseView.amount')"
                        type="number"
                        step="0.01"
                        min="0.01"
                        density="compact"
                        variant="outlined"
                        class="mb-3"
                        prepend-inner-icon="mdi-currency-eur"
                        @blur="suggestFromAmount"
                        @keydown.enter="suggestFromAmount"
                    />

                    <!-- Gegenkonto bzw. Positionen (Splitbuchung: ein Bon, mehrere
                         Konten/Steuersätze — kivitendo-Dialogbuchung mit mehreren Zeilen) -->
                    <split-lines
                        v-model="txLines"
                        :total="Number(txData.amount) || 0"
                        :items="filteredCounterCharts"
                        :account-label="t('KasseView.counterAccount')"
                        :tax-items="kasseTaxItems"
                        :default-tax="c => c.tax_id || 0"
                        class="mb-1"
                        @account-change="suggestFromCounter"
                    />

                    <v-text-field
                        v-model="txData.description"
                        :label="t('KasseView.description')"
                        density="compact"
                        variant="outlined"
                        class="mb-3"
                    />
                    <!-- Belegnummer: nur Vorschau. Vergeben wird sie fortlaufend vom
                         Server beim Buchen — nie aus dem Dialog, damit keine Dubletten,
                         Lücken oder Rechnungsnummern ins Kassenbuch geraten. -->
                    <v-text-field
                        v-model="txData.reference"
                        :label="t('KasseView.reference')"
                        :hint="t('KasseView.autoBelegHint')"
                        persistent-hint
                        readonly
                        prepend-inner-icon="mdi-counter"
                        density="compact"
                        variant="outlined"
                        class="mb-3"
                    />
                    <v-file-input
                        v-if="documentsEnabled"
                        v-model="txData.documentFile"
                        :label="t('KasseView.uploadDocument')"
                        density="compact"
                        variant="outlined"
                        accept="image/*,application/pdf"
                        prepend-icon=""
                        prepend-inner-icon="mdi-paperclip"
                        clearable
                    />
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn @click="showTransactionDialog = false">{{ t('KasseView.cancel') }}</v-btn>
                    <v-btn color="primary" :loading="txSaving" @click="saveTransaction">{{ t('KasseView.save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <!-- ── Dialog: Ausgangsrechnung bar verbuchen ── -->
        <v-dialog v-model="showArDialog" max-width="440" persistent>
            <v-card>
                <v-card-title>{{ t('KasseView.bookAsCash') }}</v-card-title>
                <v-card-text v-if="arDialogItem">
                    <v-alert type="info" variant="tonal" density="compact" class="mb-4">
                        <div>{{ arDialogItem.invnumber }} · {{ arDialogItem.customer_name }}</div>
                        <div class="text-caption">{{ t('KasseView.openAmount') }}: {{ formatCurrency(arDialogItem.open_amount) }}</div>
                    </v-alert>
                    <v-text-field
                        v-model="arData.transdate"
                        :label="t('KasseView.date')"
                        type="date"
                        density="compact"
                        variant="outlined"
                        class="mb-3"
                    />
                    <v-text-field
                        v-model="arData.amount"
                        :label="t('KasseView.amount')"
                        type="number"
                        step="0.01"
                        min="0.01"
                        density="compact"
                        variant="outlined"
                        prepend-inner-icon="mdi-currency-eur"
                    />
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn @click="showArDialog = false">{{ t('KasseView.cancel') }}</v-btn>
                    <v-btn color="success" :loading="arSaving" @click="confirmBookAr">
                        <v-icon start>mdi-cash</v-icon>
                        {{ t('KasseView.bookAsCash') }}
                    </v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <!-- ── Dialog: Eingangsrechnung bar bezahlen ── -->
        <v-dialog v-model="showApDialog" max-width="440" persistent>
            <v-card>
                <v-card-title>{{ t('KasseView.payCash') }}</v-card-title>
                <v-card-text v-if="apDialogItem">
                    <v-alert type="warning" variant="tonal" density="compact" class="mb-4">
                        <div>{{ apDialogItem.invnumber }} · {{ apDialogItem.vendor_name }}</div>
                        <div class="text-caption">{{ t('KasseView.openAmount') }}: {{ formatCurrency(apDialogItem.open_amount) }}</div>
                    </v-alert>
                    <v-text-field
                        v-model="apData.transdate"
                        :label="t('KasseView.date')"
                        type="date"
                        density="compact"
                        variant="outlined"
                        class="mb-3"
                    />
                    <v-text-field
                        v-model="apData.amount"
                        :label="t('KasseView.amount')"
                        type="number"
                        step="0.01"
                        min="0.01"
                        density="compact"
                        variant="outlined"
                        prepend-inner-icon="mdi-currency-eur"
                    />
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn @click="showApDialog = false">{{ t('KasseView.cancel') }}</v-btn>
                    <v-btn color="warning" :loading="apSaving" @click="confirmBookAp">
                        <v-icon start>mdi-cash-minus</v-icon>
                        {{ t('KasseView.payCash') }}
                    </v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <!-- ── Dialog: Beleg-Vorschau ── -->
        <v-dialog v-model="showDocPreview" max-width="860">
            <v-card>
                <v-card-title class="d-flex align-center">
                    <span>{{ t('KasseView.documentPreview') }}</span>
                    <v-spacer />
                    <v-btn icon="mdi-close" variant="text" @click="showDocPreview = false" />
                </v-card-title>
                <v-card-text class="text-center pa-2">
                    <v-progress-circular v-if="docPreviewLoading" indeterminate class="my-8" />
                    <img
                        v-else-if="docPreviewMime && docPreviewMime.startsWith('image/')"
                        :src="`data:${docPreviewMime};base64,${docPreviewData}`"
                        style="max-width:100%; max-height:640px"
                    />
                    <iframe
                        v-else-if="docPreviewMime === 'application/pdf'"
                        :src="`data:application/pdf;base64,${docPreviewData}`"
                        style="width:100%; height:640px; border:none"
                    />
                </v-card-text>
            </v-card>
        </v-dialog>

    </v-container>
</template>

<script setup>
import { ref, reactive, computed, watch, onMounted } from 'vue'
import { useI18n } from 'vue-i18n'
import { useRoute, useRouter } from 'vue-router'
import axios from 'axios'
import NavbarView from '@/core/components/navbar/navbar.view.vue'
import PeriodPicker from '../components/kasse.period-picker.component.vue'
import SplitLines from '../components/split-lines.component.vue'
import BookingDetailDialog from '../components/booking-detail-dialog.component.vue'
import KasseSendDialog from '../components/kasse.send-dialog.component.vue'
import KasseOpeningDialog from '../components/kasse.opening-dialog.component.vue'
import KasseTse from '../components/kasse.tse.component.vue'
import { useTse } from '../composables/useTse.js'
import { newLine, linesError } from '../composables/useSplitLines.js'
import * as alerts from '@/core/utils/alerts.js'
import { openBase64Pdf, downloadBase64File } from '@/core/utils/download.js'
import Swal from 'sweetalert2'

const { t } = useI18n()
const route  = useRoute()
const router = useRouter()
const API_URL = '/api/banking/'

// TSE der Kasse: Stand, Signaturen der angezeigten Zeilen, Tagesabschluss
const tse = useTse()

/**
 * Symbol einer Kassenbuchzeile je nach Stand ihrer Absicherung.
 *
 * @param {object} signature Aufzeichnung der TSE (status: signed|failed|legacy)
 * @returns {{icon: string, color: string|undefined, title: string}}
 */
function tseIcon(signature) {
    if (signature.status === 'signed') return { icon: 'mdi-shield-check', color: 'success', title: 'KasseTse.row.signed' }
    if (signature.status === 'failed') return { icon: 'mdi-shield-alert', color: 'error', title: 'KasseTse.row.failed' }
    return { icon: 'mdi-shield-outline', color: undefined, title: 'KasseTse.row.legacy' }
}

/** Stand der TSE und Signaturen des angezeigten Zeitraums neu laden */
function reloadTse() {
    return tse.load(selectedRegisterId.value, fromDate.value, toDate.value)
}

/**
 * Fehlermeldung einer API-Antwort: Die lesbare Meldung steht im payload,
 * text ist nur der Fehlercode (z. B. DATA_ERROR).
 *
 * @param {object} res axios-Antwort
 * @returns {string}
 */
function apiErrorText(res) {
    const payload = res?.data?.payload
    if (typeof payload === 'string' && payload !== '') return payload
    return res?.data?.text || t('KasseView.saveError')
}

// ── State ──────────────────────────────────────────────────────────────────

const loading            = ref(false)
const registers          = ref([])
const selectedRegisterId = ref(null)
const counterCharts      = ref([])    // Gegenkonten (Aufwand/Ertrag)
const counterTaxes       = ref([])    // heute gültige Steuerschlüssel (Vorsteuer/Umsatzsteuer)
const transactions       = ref([])
const txLoading          = ref(false)
const printing           = ref(false)
const exporting          = ref(false)
const showSendDialog     = ref(false)
const showOpeningDialog  = ref(false)
const openingBalance     = ref(0)
const closingBalance     = ref(0)
const sumIncome          = ref(0)
const sumExpense         = ref(0)
const documentsEnabled   = ref(false)
const openAr             = ref([])
const arLoading          = ref(false)
const arSearch           = ref('')
const openAp             = ref([])     // offene Eingangsrechnungen (Lieferanten)
const apLoading          = ref(false)
const apSearch           = ref('')
const typeFilter         = ref('all')
const bookingRow         = ref(null)      // id der Rechnung, die gerade gebucht wird
const search             = ref('')        // Freitextsuche im Kassenbuch
const sortBy             = ref([{ key: 'transdate', order: 'desc' }])
// Der offene Reiter steht in der Adresse, nicht nur im Speicher der Seite.
// Nur so findet der Zurück-Knopf des Browsers nach dem Sprung in eine Rechnung
// wieder den Reiter, aus dem heraus geklickt wurde.
const TABS               = ['transactions', 'invoices', 'payables']
const activeTab          = ref(TABS.includes(route.query.tab) ? route.query.tab : 'transactions')

// Zeitraum-Filter: Monat (Standard), Jahr oder gesamter Zeitraum.
// Der laufende Monat ist bewusst die Voreinstellung: ein volles Jahr sind
// schnell mehrere hundert Zeilen, und die Seite braucht dann spürbar länger
// zum Aufbauen. Anfangsbestand und laufender Saldo stimmen trotzdem, weil der
// Bestand vor dem Von-Datum als Übertrag mitgeliefert wird.
const now          = new Date()
const periodYear   = ref(now.getFullYear())
const periodMonth  = ref(now.getMonth())   // 0-basiert
const periodMode   = ref('month')          // 'month' | 'year' | 'all'

// Eigener Zeitraum fuer die beiden Rechnungslisten. Sie teilen ihn miteinander
// — wer im August nach offenen Posten sieht, meint beide Richtungen —, aber
// nicht mit dem Kassenbuch: dort blaettert man in der Vergangenheit, hier
// kassiert man im Heute.
const invPeriodYear  = ref(now.getFullYear())
const invPeriodMonth = ref(now.getMonth())
const invPeriodMode  = ref('month')

// ── Dialogs ────────────────────────────────────────────────────────────────

const showTransactionDialog = ref(false)
const showArDialog          = ref(false)
const showApDialog          = ref(false)
const showDocPreview        = ref(false)
const txSaving              = ref(false)
const arSaving              = ref(false)
const apSaving              = ref(false)
const docPreviewLoading     = ref(false)
const docPreviewData        = ref('')
const docPreviewMime        = ref('')

const txData = reactive({
    type:           'income',
    transdate:      new Date().toISOString().slice(0, 10),
    amount:         '',
    description:    '',
    reference:      '',
    documentFile:   null,
})
// Positionen der Buchung: eine = gewöhnliche Buchung, mehrere = Splitbuchung
const txLines = ref([newLine()])
// Bearbeiten statt Anlegen: gl.id der Buchung
const editGlId = ref(null)

// Gebuchten Vorgang ansehen
const showDetail    = ref(false)
const detailTransId = ref(null)

const arDialogItem = ref(null)
const arData = reactive({
    transdate: new Date().toISOString().slice(0, 10),
    amount:    '',
})

const apDialogItem = ref(null)
const apData = reactive({
    transdate: new Date().toISOString().slice(0, 10),
    amount:    '',
})

// ── Computed ────────────────────────────────────────────────────────────────

const selectedRegister = computed(() =>
    registers.value.find(r => r.id === selectedRegisterId.value)
)

const filteredCounterCharts = computed(() => {
    // Transferkonten (category A: Geldtransit, Bank) immer anbieten – in beide Richtungen
    if (txData.type === 'expense') return counterCharts.value.filter(c => c.category === 'E' || c.category === 'A')
    if (txData.type === 'income')  return counterCharts.value.filter(c => c.category === 'I' || c.category === 'A')
    return counterCharts.value
})

// Steuer je Position: Vorsteuer bei Ausgaben, Umsatzsteuer bei Einnahmen, plus
// „ohne Steuer" (Geldtransit, steuerfreie Posten). value = tax.id fürs Backend.
const kasseTaxItems = computed(() => {
    const kind = txData.type === 'expense' ? 'expense' : 'income'
    return [
        ...counterTaxes.value
            .filter(x => x.kind === kind)
            // Bezeichnung aus der tax-Tabelle: „19 % Vorsteuer" — und bei gleichem
            // Satz unterscheidbar (innergemeinschaftlicher Erwerb, §13b)
            .map(x => ({
                value: Number(x.tax_id),
                rate:  Number(x.rate),
                title: `${Math.round(Number(x.rate) * 100)} % ${x.taxdescription || ''}`.trim(),
            })),
        { value: 0, rate: 0, title: t('BankingView.split.taxNone') },
    ]
})

// Freitextsuche über Beleg, Buchungstext, Partner, Gegenkonto, Beträge, Datum
const filteredTransactions = computed(() => {
    const q = (search.value || '').trim().toLowerCase()
    if (!q) return transactions.value
    return transactions.value.filter(tx => {
        const hay = [
            tx.reference, tx.description, tx.partner_name,
            tx.gegenkonto_accno, tx.gegenkonto_description,
            ...(tx.split_lines || []).map(l => `${l.accno} ${l.description}`),
            formatDateShort(tx.transdate),
            String(tx.amount ?? ''), String(tx.saldo ?? ''),
        ].filter(Boolean).join(' ').toLowerCase()
        return hay.includes(q)
    })
})

const monthNames = computed(() => [
    t('KasseView.months.jan'), t('KasseView.months.feb'), t('KasseView.months.mar'),
    t('KasseView.months.apr'), t('KasseView.months.may'), t('KasseView.months.jun'),
    t('KasseView.months.jul'), t('KasseView.months.aug'), t('KasseView.months.sep'),
    t('KasseView.months.oct'), t('KasseView.months.nov'), t('KasseView.months.dec'),
])

const periodLabel = computed(() => `${monthNames.value[periodMonth.value]} ${periodYear.value}`)

// Kurzhinweis auf den aktiven Zeitraum (für die Anfangsbestand-Zeile)
const periodHint = computed(() => {
    if (periodMode.value === 'year')  return String(periodYear.value)
    if (periodMode.value === 'month') return periodLabel.value
    return ''
})

const fromDate = computed(() => {
    if (periodMode.value === 'all')  return undefined
    if (periodMode.value === 'year') return `${periodYear.value}-01-01`
    const m = String(periodMonth.value + 1).padStart(2, '0')
    return `${periodYear.value}-${m}-01`
})
const invFromDate = computed(() => {
    if (invPeriodMode.value === 'all')  return undefined
    if (invPeriodMode.value === 'year') return `${invPeriodYear.value}-01-01`
    return `${invPeriodYear.value}-${String(invPeriodMonth.value + 1).padStart(2, '0')}-01`
})

const invToDate = computed(() => {
    if (invPeriodMode.value === 'all')  return undefined
    if (invPeriodMode.value === 'year') return `${invPeriodYear.value}-12-31`
    // Tag 0 des Folgemonats = letzter Tag des gewaehlten Monats
    const last = new Date(invPeriodYear.value, invPeriodMonth.value + 1, 0)
    return `${last.getFullYear()}-${String(last.getMonth() + 1).padStart(2, '0')}-${String(last.getDate()).padStart(2, '0')}`
})

const toDate = computed(() => {
    if (periodMode.value === 'all')  return undefined
    if (periodMode.value === 'year') return `${periodYear.value}-12-31`
    const last = new Date(periodYear.value, periodMonth.value + 1, 0).getDate()
    const m = String(periodMonth.value + 1).padStart(2, '0')
    return `${periodYear.value}-${m}-${String(last).padStart(2, '0')}`
})

const txHeaders = computed(() => {
    const h = [
        { title: t('KasseView.date'),        key: 'transdate',   width: '105px', sortable: true },
        { title: t('KasseView.reference'),   key: 'reference',   width: '120px', sortable: true,
          value: item => isNaN(Number(item.reference)) ? (item.reference || '') : Number(item.reference) },
        { title: t('KasseView.bookingText'), key: 'description', sortable: true,
          value: item => [item.description, item.partner_name].filter(Boolean).join(' ') },
        { title: t('KasseView.counterAccount'), key: 'gegenkonto', width: '170px', sortable: true,
          value: item => item.split_count > 1
              ? item.split_lines.map(l => l.accno).join(' ')
              : [item.gegenkonto_accno, item.gegenkonto_description].filter(Boolean).join(' ') },
        { title: t('KasseView.income'),      key: 'einnahme',    width: '110px', align: 'end', sortable: true,
          value: item => Number(item.amount) > 0 ? Number(item.amount) : null },
        { title: t('KasseView.expense'),     key: 'ausgabe',     width: '110px', align: 'end', sortable: true,
          value: item => Number(item.amount) < 0 ? Math.abs(Number(item.amount)) : null },
        { title: t('KasseView.saldo'),       key: 'saldo',       width: '120px', align: 'end', sortable: true,
          value: item => Number(item.saldo) },
    ]
    if (documentsEnabled.value) {
        h.splice(4, 0, { title: '', key: 'document', width: '48px', sortable: false })
    }
    h.push({ title: '', key: 'actions', width: '96px', sortable: false })
    return h
})

const arHeaders = computed(() => [
    { title: t('KasseView.invoice'),     key: 'invnumber',   width: '130px' },
    { title: t('KasseView.customer'),    key: 'customer_name' },
    { title: t('KasseView.invoiceDate'), key: 'transdate',   width: '100px' },
    { title: t('KasseView.dueDate'),     key: 'duedate',     width: '100px' },
    { title: t('KasseView.openAmount'),  key: 'open_amount', width: '120px' },
    { title: '',                         key: 'actions',     width: '160px', sortable: false },
])

const apHeaders = computed(() => [
    { title: t('KasseView.invoice'),     key: 'invnumber',   width: '130px' },
    { title: t('KasseView.vendor'),      key: 'vendor_name' },
    { title: t('KasseView.invoiceDate'), key: 'transdate',   width: '100px' },
    { title: t('KasseView.dueDate'),     key: 'duedate',     width: '100px' },
    { title: t('KasseView.openAmount'),  key: 'open_amount', width: '120px' },
    { title: '',                         key: 'actions',     width: '160px', sortable: false },
])

// ── API ─────────────────────────────────────────────────────────────────────

async function loadRegisters() {
    loading.value = true
    try {
        const res = await axios.post(API_URL, { action: 'getCashRegisters' })
        if (res.data?.success) {
            registers.value = res.data.payload.registers
            if (registers.value.length > 0 && !selectedRegisterId.value) {
                selectedRegisterId.value = registers.value[0].id
            }
        }
    } finally {
        loading.value = false
    }
}

/**
 * Kassenbuch als PDF öffnen (Aufbau wie bei Lexware).
 * Der Zeitraum ist der der Ansicht, der Typfilter bewusst nicht — gedruckt wird
 * das vollständige Buch, sonst fehlten Zeilen und der Bestand wäre nicht mehr
 * nachvollziehbar.
 */
async function printCashbook() {
    if (!selectedRegisterId.value) return
    printing.value = true
    try {
        const res = await axios.post(API_URL, {
            action:           'getCashbookPdf',
            cash_register_id: selectedRegisterId.value,
            from_date:        fromDate.value,
            to_date:          toDate.value,
            period_label:     periodMode.value === 'all' ? '' : periodHint.value,
        })
        if (!res.data?.success) throw new Error(apiErrorText(res))
        openBase64Pdf(res.data.payload.data, res.data.payload.filename)
    } catch (e) {
        alerts.error(e.message)
    } finally {
        printing.value = false
    }
}

// ── Export: PDF/CSV speichern, DATEV-Paket als ZIP ─────────────────────────
// Exportiert wird wie beim Druck immer der volle Zeitraum ohne Typfilter.

function exportParams() {
    return {
        cash_register_id: selectedRegisterId.value,
        from_date:        fromDate.value,
        to_date:          toDate.value,
        period_label:     periodMode.value === 'all' ? '' : periodHint.value,
    }
}

async function downloadPdf() {
    if (!selectedRegisterId.value) return
    exporting.value = true
    try {
        const res = await axios.post(API_URL, { action: 'getCashbookPdf', ...exportParams() })
        if (!res.data?.success) throw new Error(apiErrorText(res))
        downloadBase64File(res.data.payload.data, res.data.payload.filename, res.data.payload.mime)
    } catch (e) {
        alerts.error(e.message)
    } finally {
        exporting.value = false
    }
}

async function downloadCsv() {
    if (!selectedRegisterId.value) return
    exporting.value = true
    try {
        const res = await axios.post(API_URL, { action: 'getCashbookCsv', ...exportParams() })
        if (!res.data?.success) throw new Error(apiErrorText(res))
        downloadBase64File(res.data.payload.data, res.data.payload.filename, res.data.payload.mime)
    } catch (e) {
        alerts.error(e.message)
    } finally {
        exporting.value = false
    }
}

// Das Paket kommt als Binärantwort (ZIP). Ein Fehler kommt trotzdem als JSON —
// dann steckt er im Blob und wird hier herausgelesen.
async function downloadDatevPackage() {
    if (!selectedRegisterId.value) return
    exporting.value = true
    try {
        const res = await axios.post(API_URL, { action: 'getCashbookDatevPackage', ...exportParams() }, { responseType: 'blob' })
        if ((res.headers['content-type'] || '').includes('json')) {
            const j = JSON.parse(await res.data.text())
            throw new Error(typeof j.payload === 'string' ? j.payload : (j.text || t('KasseView.saveError')))
        }
        const name = (res.headers['content-disposition'] || '').match(/filename="([^"]+)"/)?.[1]
            || `Kassenbuch_${fromDate.value || 'gesamt'}.zip`
        const url  = window.URL.createObjectURL(res.data)
        const link = document.createElement('a')
        link.href = url
        link.setAttribute('download', name)
        document.body.appendChild(link)
        link.click()
        link.remove()
        window.URL.revokeObjectURL(url)
    } catch (e) {
        alerts.error(e.message)
    } finally {
        exporting.value = false
    }
}

async function loadCharts() {
    const res = await axios.post(API_URL, { action: 'getCashCounterCharts' })
    if (res.data?.success) {
        counterCharts.value = res.data.payload.charts || []
        counterTaxes.value  = res.data.payload.taxes  || []
    }
}

async function loadTransactions() {
    if (!selectedRegisterId.value) return
    txLoading.value = true
    try {
        const res = await axios.post(API_URL, {
            action:           'getCashTransactions',
            cash_register_id: selectedRegisterId.value,
            type_filter:      typeFilter.value,
            from_date:        fromDate.value,
            to_date:          toDate.value,
        })
        if (res.data?.success) {
            const p = res.data.payload
            transactions.value    = p.transactions ?? []
            openingBalance.value  = p.opening_balance ?? 0
            closingBalance.value  = p.closing_balance ?? 0
            sumIncome.value       = p.sum_income ?? 0
            sumExpense.value      = p.sum_expense ?? 0
            documentsEnabled.value = !!p.documents_enabled
        }
        // Jede Änderung am Kassenbuch lädt hier neu — der Signaturstand gleich mit
        reloadTse()
    } finally {
        txLoading.value = false
    }
}

async function loadOpenAr() {
    if (!selectedRegisterId.value) return
    arLoading.value = true
    try {
        const res = await axios.post(API_URL, {
            action:    'getOpenArForCash',
            search:    arSearch.value || undefined,
            from_date: invFromDate.value,
            to_date:   invToDate.value,
        })
        if (res.data?.success) openAr.value = res.data.payload.invoices ?? []
    } finally {
        arLoading.value = false
    }
}

let arSearchTimer = null
function debouncedLoadOpenAr() {
    clearTimeout(arSearchTimer)
    arSearchTimer = setTimeout(loadOpenAr, 350)
}

async function loadOpenAp() {
    if (!selectedRegisterId.value) return
    apLoading.value = true
    try {
        const res = await axios.post(API_URL, {
            action:    'getOpenApForCash',
            search:    apSearch.value || undefined,
            from_date: invFromDate.value,
            to_date:   invToDate.value,
        })
        if (res.data?.success) openAp.value = res.data.payload.invoices ?? []
    } finally {
        apLoading.value = false
    }
}

let apSearchTimer = null
function debouncedLoadOpenAp() {
    clearTimeout(apSearchTimer)
    apSearchTimer = setTimeout(loadOpenAp, 350)
}

// ── Neue Buchung ─────────────────────────────────────────────────────────────

function openNewTransaction() {
    editGlId.value = null
    Object.assign(txData, {
        type:           'income',
        transdate:      new Date().toISOString().slice(0, 10),
        amount:         '',
        description:    '',
        reference:      '',
        documentFile:   null,
    })
    txLines.value = [newLine()]
    showTransactionDialog.value = true
    loadNextBeleg()
}

/**
 * Vorhandene Kassenbuchung zum Ändern in den Dialog laden: Richtung aus dem
 * Vorzeichen des Kassenbeins, Positionen aus den Beinen (Netto + Steuer = Brutto),
 * Belegnummer bleibt.
 */
async function openEditTransaction(glId) {
    showDetail.value = false
    try {
        const res = await axios.post(API_URL, { action: 'getBookingDetail', trans_id: glId, cash_register_id: selectedRegisterId.value })
        const b = res.data?.payload?.bookings?.[0]
        if (!res.data?.success || !b || b.head.type !== 'gl') { alerts.error(apiErrorText(res)); return }
        if (b.closed_error) { alerts.error(b.closed_error); return }
        const cashAccno = selectedRegister.value?.chart_accno
        const cashLeg   = b.legs.find(l => l.accno === cashAccno) || b.legs[0]
        editGlId.value = glId
        Object.assign(txData, {
            type:         Number(cashLeg?.amount) < 0 ? 'income' : 'expense',
            transdate:    b.head.transdate,
            amount:       Math.round(b.lines.reduce((s, l) => s + Number(l.gross), 0) * 100) / 100,
            description:  b.head.description || '',
            reference:    b.head.reference || '',
            documentFile: null,
        })
        txLines.value = b.lines.map(l => newLine(
            counterCharts.value.find(c => c.id === l.chart_id) || { id: l.chart_id, accno: l.accno, description: l.description, tax_id: l.tax_id, category: 'E' },
            Number(l.tax_id) || 0, Number(l.gross)))
        if (!txLines.value.length) txLines.value = [newLine()]
        showTransactionDialog.value = true
    } catch (e) {
        alerts.error(e.message)
    }
}

// Vorschau der nächsten Belegnummer. Vergeben wird sie erst beim Buchen vom
// Server (nextBelegnummer) — die Vorschau kann bis dahin überholt sein.
async function loadNextBeleg() {
    if (!selectedRegisterId.value) return
    const res = await axios.post(API_URL, {
        action:           'getNextCashBelegnummer',
        cash_register_id: selectedRegisterId.value,
        transdate:        txData.transdate,
    })
    if (res.data?.success) txData.reference = res.data.payload.belegnummer
}

// Buchungsvorschlag aus der Historie, sobald ein Betrag eingegeben wurde und noch
// kein Gegenkonto gewählt ist (füllt Typ, Gegenkonto und Buchungstext vor).
// Vorschlag nach Betrag: nur aus Buchungen der gewählten Richtung. Die Richtung
// selbst bleibt, wie der Benutzer sie gesetzt hat — früher sprang sie auf die
// der ähnlichsten alten Buchung um, und das Erlöskonto war bei der Einnahme
// plötzlich nicht mehr wählbar, weil der Dialog unbemerkt auf „Ausgabe" stand.
async function suggestFromAmount() {
    const amt = Number(txData.amount)
    if (!amt || amt <= 0 || txLines.value[0].account) return
    try {
        const res = await axios.post(API_URL, {
            action:           'getCashBookingSuggestion',
            cash_register_id: selectedRegisterId.value,
            amount:           amt,
            type:             txData.type,
        })
        const s = res.data?.payload?.suggestion
        if (!s) return
        const acc = filteredCounterCharts.value.find(c => c.id === s.counter_chart_id) || null
        txLines.value[0].account = acc
        txLines.value[0].tax     = acc ? (acc.tax_id || 0) : null
        if (!txData.description) txData.description = s.description || ''
    } catch (e) { /* Vorschlag ist optional */ }
}

// Beim manuellen Wählen des (ersten) Gegenkontos den letzten Buchungstext dazu vorschlagen.
async function suggestFromCounter(index, account) {
    if (index !== 0 || !account || txData.description) return
    try {
        const res = await axios.post(API_URL, {
            action:           'getCashBookingSuggestion',
            cash_register_id: selectedRegisterId.value,
            counter_chart_id: account.id,
            type:             txData.type,
        })
        const s = res.data?.payload?.suggestion
        if (s && s.description && !txData.description) txData.description = s.description
    } catch (e) { /* Vorschlag ist optional */ }
}

async function saveTransaction() {
    const amt = Number(txData.amount)
    if (!amt || amt <= 0) { alerts.error(t('KasseView.amountRequired')); return }
    const lineProblem = linesError(amt, txLines.value)
    if (lineProblem) { alerts.error(t('BankingView.split.' + lineProblem)); return }

    txSaving.value = true
    try {
        let documentId = null
        const rawFile = Array.isArray(txData.documentFile) ? txData.documentFile[0] : txData.documentFile
        if (rawFile && documentsEnabled.value) {
            const base64 = await fileToBase64(rawFile)
            const upRes  = await axios.post(API_URL, {
                action: 'uploadCashDocument', filename: rawFile.name,
                mime_type: rawFile.type, file_base64: base64,
            })
            if (upRes.data?.success) documentId = upRes.data.payload.document_id
        }

        const res = await axios.post(API_URL, {
            action:           editGlId.value ? 'updateCashTransaction' : 'createCashTransaction',
            gl_id:            editGlId.value || undefined,
            cash_register_id: selectedRegisterId.value,
            transdate:        txData.transdate,
            amount:           amt,
            type:             txData.type,
            // Positionen (brutto je Konto, tax_id: 0 = ohne Steuer, fehlt = Kontostandard)
            lines:            txLines.value.map(l => ({
                chart_id: l.account.id,
                gross:    Number(l.gross),
                tax_id:   l.tax === null || l.tax === undefined ? undefined : Number(l.tax),
            })),
            description:      txData.description || undefined,
            document_id:      documentId          || undefined,
        })

        if (res.data?.success) {
            alerts.success(t(editGlId.value ? 'KasseView.transactionUpdated' : 'KasseView.transactionCreated'))
            showTransactionDialog.value = false
            editGlId.value = null
            await loadRegisters()
            await loadTransactions()
        } else {
            alerts.error(apiErrorText(res))
        }
    } finally {
        txSaving.value = false
    }
}

// Anfangsbestand geändert: Bestand der Kasse und Kassenbuch neu laden
async function onOpeningSaved() {
    await loadRegisters()
    await loadTransactions()
}

// ── AR als Barzahlung buchen ─────────────────────────────────────────────────

function bookArAsCashDialog(invoice) {
    arDialogItem.value = invoice
    arData.transdate   = new Date().toISOString().slice(0, 10)
    arData.amount      = String(invoice.open_amount)
    showArDialog.value = true
}

/**
 * Rechnung in einem Zug bar buchen: voller offener Betrag, heutiges Datum,
 * fortlaufende Belegnummer aus der Kasse.
 *
 * Bewusst ohne Rueckfrage — genau das ist der Sinn des Knopfes. Was gebucht
 * wurde, steht danach in der Meldung: Rechnungsnummer, Betrag und Belegnummer.
 * Ohne diese drei Angaben waere eine Buchung ohne Dialog nicht nachvollziehbar.
 *
 * @param {object} invoice Zeile aus der Liste der offenen Rechnungen
 * @param {'ar'|'ap'} kind Ausgangs- oder Eingangsrechnung
 */
async function bookInvoiceNow(invoice, kind) {
    if (!invoice?.id || !selectedRegisterId.value || bookingRow.value) return
    bookingRow.value = invoice.id
    try {
        const res = await axios.post(API_URL, {
            action:           kind === 'ar' ? 'bookArAsCash' : 'bookApAsCash',
            cash_register_id: selectedRegisterId.value,
            [kind === 'ar' ? 'ar_id' : 'ap_id']: invoice.id,
            transdate:        new Date().toISOString().slice(0, 10),
        })
        if (!res.data?.success) {
            alerts.error(apiErrorText(res))
            return
        }
        const p = res.data.payload
        alerts.success(t(kind === 'ar' ? 'KasseView.bookedInSuccess' : 'KasseView.bookedOutSuccess', {
            invnumber: p.invnumber,
            amount:    formatCurrency(p.booked_amount),
            beleg:     p.beleg,
        }))
        await Promise.all([
            loadRegisters(),
            loadTransactions(),
            kind === 'ar' ? loadOpenAr() : loadOpenAp(),
        ])
    } finally {
        bookingRow.value = null
    }
}

const bookArNow = (invoice) => bookInvoiceNow(invoice, 'ar')
const bookApNow = (invoice) => bookInvoiceNow(invoice, 'ap')

function openInvoice(invoice) {
    if (!invoice?.id) return
    router.push({ name: 'faktura-invoice-view', params: { id: invoice.id } })
}

// Klick auf eine Kassenbuch-Zeile: Kundenrechnung (AR) öffnen.
// Manuelle Buchungen (gl) und Lieferantenzahlungen (ap) haben keine Kundenrechnung.
function openCashbookRow(item) {
    if (!item?.gl_id) return
    if (item.source_type === 'ar') {
        router.push({ name: 'faktura-invoice-view', params: { id: item.gl_id } })
        return
    }
    detailTransId.value = item.gl_id
    showDetail.value = true
}

async function confirmBookAr() {
    const amt = Number(arData.amount)
    if (!amt || amt <= 0) { alerts.error(t('KasseView.amountRequired')); return }

    arSaving.value = true
    try {
        const res = await axios.post(API_URL, {
            action:           'bookArAsCash',
            cash_register_id: selectedRegisterId.value,
            ar_id:            arDialogItem.value.id,
            amount:           amt,
            transdate:        arData.transdate,
        })
        if (res.data?.success) {
            alerts.success(t('KasseView.transactionCreated'))
            showArDialog.value = false
            await loadRegisters()
            await loadTransactions()
            await loadOpenAr()
        } else {
            alerts.error(apiErrorText(res))
        }
    } finally {
        arSaving.value = false
    }
}

// ── AP (Eingangsrechnung) bar bezahlen ────────────────────────────────────────

function bookApAsCashDialog(invoice) {
    apDialogItem.value = invoice
    apData.transdate   = new Date().toISOString().slice(0, 10)
    apData.amount      = String(invoice.open_amount)
    showApDialog.value = true
}

async function confirmBookAp() {
    const amt = Number(apData.amount)
    if (!amt || amt <= 0) { alerts.error(t('KasseView.amountRequired')); return }

    apSaving.value = true
    try {
        const res = await axios.post(API_URL, {
            action:           'bookApAsCash',
            cash_register_id: selectedRegisterId.value,
            ap_id:            apDialogItem.value.id,
            amount:           amt,
            transdate:        apData.transdate,
        })
        if (res.data?.success) {
            alerts.success(t('KasseView.paymentBooked'))
            showApDialog.value = false
            await loadRegisters()
            await loadTransactions()
            await loadOpenAp()
        } else {
            alerts.error(apiErrorText(res))
        }
    } finally {
        apSaving.value = false
    }
}

// ── Buchung löschen ────────────────────────────────────────────────────────────

async function confirmDelete(item) {
    const result = await Swal.fire({
        title: t('KasseView.deleteConfirm'), icon: 'warning',
        showCancelButton: true, confirmButtonColor: '#d33',
        confirmButtonText: t('KasseView.delete'), cancelButtonText: t('KasseView.cancel'),
    })
    if (!result.isConfirmed) return

    const res = await axios.post(API_URL, { action: 'deleteCashTransaction', gl_id: item.gl_id })
    if (res.data?.success) {
        alerts.success(t('KasseView.transactionDeleted'))
        await loadRegisters()
        await loadTransactions()
    }
}

// ── Beleg nachträglich hochladen ─────────────────────────────────────────────

function triggerDocumentUpload(txItem) {
    const input  = document.createElement('input')
    input.type   = 'file'
    input.accept = 'image/*,application/pdf'
    input.onchange = async (e) => {
        const file = e.target.files[0]
        if (!file) return
        const base64  = await fileToBase64(file)
        const upRes   = await axios.post(API_URL, {
            action: 'uploadCashDocument', filename: file.name, mime_type: file.type, file_base64: base64,
        })
        if (!upRes.data?.success) { alerts.error(t('KasseView.uploadError')); return }
        const linkRes = await axios.post(API_URL, {
            action: 'linkDocumentToCashTransaction', gl_id: txItem.gl_id,
            document_id: upRes.data.payload.document_id,
        })
        if (linkRes.data?.success) {
            alerts.success(t('KasseView.documentUploaded'))
            await loadTransactions()
        }
    }
    input.click()
}

// ── Beleg-Vorschau ─────────────────────────────────────────────────────────

async function previewDocument(documentId) {
    showDocPreview.value    = true
    docPreviewLoading.value = true
    docPreviewData.value    = ''
    docPreviewMime.value    = ''
    try {
        const res = await axios.post(API_URL, { action: 'getCashDocumentContent', document_id: documentId })
        if (res.data?.success) {
            docPreviewData.value = res.data.payload.content_base64
            docPreviewMime.value = res.data.payload.mime_type
        }
    } finally {
        docPreviewLoading.value = false
    }
}

// ── Helpers ────────────────────────────────────────────────────────────────

function fileToBase64(file) {
    return new Promise((resolve, reject) => {
        const reader = new FileReader()
        reader.onload  = e => resolve(e.target.result.split(',')[1])
        reader.onerror = reject
        reader.readAsDataURL(file)
    })
}

function formatCurrency(v)  { return new Intl.NumberFormat('de-DE', { style: 'currency', currency: 'EUR' }).format(Number(v) || 0) }
function formatNumber(v)    { return new Intl.NumberFormat('de-DE', { minimumFractionDigits: 2, maximumFractionDigits: 2 }).format(Number(v) || 0) }
function formatDateShort(d) { return d ? new Date(d).toLocaleDateString('de-DE') : '—' }
function isOverdue(d)       { return d && new Date(d) < new Date() }

// ── Watchers & Init ────────────────────────────────────────────────────────

watch(selectedRegisterId, () => {
    loadTransactions()
    if (activeTab.value === 'invoices') loadOpenAr()
    if (activeTab.value === 'payables') loadOpenAp()
})
watch(typeFilter,   loadTransactions)
watch(periodYear,   loadTransactions)
watch(periodMonth,  loadTransactions)
watch(periodMode,   loadTransactions)
watch([invPeriodMode, invPeriodYear, invPeriodMonth], () => {
    if (activeTab.value === 'invoices') loadOpenAr()
    if (activeTab.value === 'payables') loadOpenAp()
})
watch(activeTab,    (tab) => {
    if (tab === 'invoices') loadOpenAr()
    if (tab === 'payables') loadOpenAp()

    // replace statt push: ein Reiterwechsel ist kein eigener Schritt in der
    // Verlaufskette. Sonst müsste man sich mit dem Zurück-Knopf erst durch
    // alle angetippten Reiter arbeiten, statt die Kasse zu verlassen.
    if ((route.query.tab || 'transactions') === tab) return
    const query = { ...route.query }
    if (tab === 'transactions') delete query.tab
    else query.tab = tab
    router.replace({ query })
})

// Zurück/Vorwärts im Browser: bleibt die Seite dabei stehen (gleiche Route,
// andere Adresse), meldet nur die Adresse den Wechsel — der Reiter zieht nach.
watch(() => route.query.tab, (tab) => {
    activeTab.value = TABS.includes(tab) ? tab : 'transactions'
})
// Typwechsel: gewählte Gegenkonten nur verwerfen, wenn sie nicht mehr passen.
// Transferkonten (Geldtransit/Bank, category A) gelten für beide Richtungen.
// Die Steuer folgt dem Konto (Vorsteuer ↔ Umsatzsteuer sind andere Schlüssel).
watch(() => txData.type, () => {
    for (const line of txLines.value) {
        const c = line.account
        if (c && c.category !== 'A' &&
            ((txData.type === 'expense' && c.category !== 'E') ||
             (txData.type === 'income'  && c.category !== 'I'))) {
            line.account = null
        }
        line.tax = line.account ? (line.account.tax_id || 0) : null
    }
})
// Bei Jahreswechsel im Datum die Vorschau der Belegnummer neu holen
watch(() => txData.transdate, (nd, od) => {
    if (showTransactionDialog.value && !editGlId.value && (nd || '').slice(0, 4) !== (od || '').slice(0, 4)) {
        loadNextBeleg()
    }
})

onMounted(() => {
    loadRegisters()
    loadCharts()
    // Kommt die Seite mit einem Reiter aus der Adresse hoch, feuert der Watcher
    // darauf nicht — die Liste dieses Reiters bliebe sonst leer.
    if (activeTab.value === 'invoices') loadOpenAr()
    if (activeTab.value === 'payables') loadOpenAp()
})
</script>

<style scoped>
.tab-toolbar {
    display: flex;
    align-items: center;
    gap: 12px;
    flex-wrap: wrap;
}
.cursor-pointer :deep(tbody tr) {
    cursor: pointer;
}
.kassenbuch-summary-bar {
    background: rgba(var(--v-theme-primary), 0.04);
}
.summary-item {
    display: flex;
    flex-direction: column;
    line-height: 1.2;
}
</style>
