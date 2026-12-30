
<!-- src/core/views/faktura/faktura.view.vue -->

<template>
    <v-container fluid class="pa-0">
        <NavbarView />

        <v-container fluid class="faktura-container">
            <!-- Action Bar -->
            <section class="faktura-section">
                <action-bar-component
                    :printer-list="printerList"
                    :selected-printer="selectedPrinter"
                    :template-list="templateList"
                    :selected-template-id="selectedTemplate"
                    :faktura-type="fakturaType"
                    :closed="!!faktura.data?.common?.closed"
                    :show-closed="!!faktura.data && !['invoice', 'purchase_invoice', 'credit_note', 'invoice_storno'].includes(fakturaType)"
                    @toggle-closed="toggleClosed"
                    @save="saveFaktura"
                    @close="closeView"
                    @reuse="reuseFaktura"
                    @create-quotation="createQuotationFromFaktura"
                    @create-order="createOrderFromFaktura"
                    @create-delivery-order="createDeliveryOrderFromFaktura"
                    @create-invoice="createInvoiceFromFaktura"
                    :invoice-status="invoiceStatus"
                    @open-invoice="openLinkedInvoice"
                    @create-credit-note="createCreditNoteFromFaktura"
                    @cancel="cancelFaktura"
                    @create-supplier-inquiry="createSupplierInquiryFromFaktura"
                    @create-supplier-order="createSupplierOrderFromFaktura"
                    @create-complaint="createComplaintFromFaktura"
                    @save-as-draft="saveAsDraft"
                    @select-printer="selectPrinter"
                    @select-template="selectTemplate"
                    @print="printFaktura"
                    @pdf-preview="showPdfPreview"
                    @send-email="sendEmail"
                    @send-whatsapp="sendWhatsApp"
                    @send-sms="openSmsDialog"
                    :show-sms-button="true"
                    :sent-sms-count="sentCounts.sms"
                    @send-post="openPostalDialog"
                    @create-dhl-label="openDhlDialog"
                    :show-dhl-button="dhlEnabled"
                    @show-on-display="showOnDisplay"
                    @show-history="historyOpen = true"
                    :history-enabled="!!fakturaId && !!faktura.data"
                    :last-change="faktura.data?.last_change || null"
                    @set-followup="setFollowUp"
                    @edit-followup="editFollowUp"
                    @done-followup="markFollowUpDone"
                    :follow-ups="openFollowUps"
                    :follow-up-enabled="!!followUpContextLink"
                    :show-vehicle-voice="!!vehicle && !!vehicle.selectedCarId.value"
                    @voice-vehicle="onVoiceVehicle"
                    @export-xinvoice="exportXInvoice"
                    @delete="items.deleteFaktura"
                    :show-vehicle-button="!!vehicle && !!vehicle.selectedCarId.value"
                    :show-special-button="showSpecialButton"
                    :show-display-button="wallDisplayEnabled"
                    :display-active="wallDisplayActive"
                    :has-customer="hasCustomer"
                    :compact-view="compactView"
                    @toggle-compact="compactView = !compactView"
                    @open-vehicle="openVehicleEdit"
                    @import-silverdat="onImportSilverdat"
                    :show-gutachten-button="!!gutachtenImport"
                    @import-gutachten="onImportGutachten"
                    @weroni-review="onWeroniReview"
                    :show-abtretung-button="!!gutachtenImport"
                    @abtretung="abtretungDialogVisible = true"
                    @open-special="openSpecialDialog"
                    :sent-email-count="sentCounts.email"
                    :sent-whatsapp-count="sentCounts.whatsapp"
                    :sent-post-count="sentCounts.post"
                />
            </section>

            <!-- Versandstatus: wurde der Beleg schon per E-Mail / WhatsApp / Post / DHL verschickt?
                 Bei Aufträgen daneben: hat der Kunde zugesagt (auch von der KI erkannt)?
                 Und wurde daraus schon eine Rechnung gemacht? -->
            <section class="faktura-section faktura-section--sent" v-if="fakturaId && faktura.data && faktura.data.common">
                <sent-status-component
                    :entries="sentLog"
                    :auto-send-hint="autoSendHint"
                    :invoice-status="invoiceStatus"
                    :can-create-invoice="hasCustomer"
                    :with-confirmation="!!confirmationStatus"
                    @open-invoice="openLinkedInvoice"
                    @create-invoice="createInvoiceFromFaktura"
                >
                    <template v-if="confirmationStatus" #confirmation>
                        <order-confirmation-component
                            :status="confirmationStatus"
                            :busy="confirmBusy"
                            @confirm="openConfirmDialog"
                            @dismiss="dismissConfirmationSuggestion"
                            @revoke="revokeOrderConfirmation"
                            @open-source="openConfirmationSource"
                        />
                    </template>
                </sent-status-component>
            </section>

            <!-- Auftrag bestätigen: Kanal, Zeitpunkt, Notiz bzw. Vorschlag der KI übernehmen -->
            <order-confirm-dialog
                v-if="confirmationStatus"
                v-model="confirmDialog.show"
                :suggestion="confirmDialog.suggestion"
                :amount="confirmationStatus.amount"
                :subtitle="[faktura.data.common.ordnumber, customerName].filter(Boolean).join(' · ')"
                :busy="confirmBusy"
                @submit="submitOrderConfirmation"
            />

            <!-- Postversand (Hybridbrief): Beleg beim Briefdienstleister einliefern -->
            <postal-dialog-component
                v-if="fakturaId"
                v-model="postalDialogVisible"
                :record-type="fakturaType"
                :record-id="fakturaId"
                @sent="onPostalSent"
            />

            <special-dialog
                v-if="showSpecialButton"
                v-model="specialDialogVisible"
                :car-id="vehicle?.selectedCarId?.value"
                :km-stand="vehicle?.oeExtData?.value?.km_stand"
            />

            <!-- Verlauf (Belegchronik): wer hat wann was geändert -->
            <history-drawer-component
                v-if="fakturaId"
                v-model="historyOpen"
                :faktura-id="fakturaId"
                :faktura-type="fakturaType"
                :current="faktura.data"
                :positions="fakturaItems"
                :doc-label="t(`FakturaView.dokumentTypes.${fakturaType}`) + ' ' + (compactDocNumber || '')"
                @open-record="openHistoryRecord"
            />

            <!-- Wiedervorlage zum Beleg (kivitendo follow_ups, Verknüpfung fest auf diesen Beleg) -->
            <follow-up-dialog
                v-if="followUpContextLink"
                v-model="followUpDialogOpen"
                :follow-up="followUpEditItem"
                :employees="followUpEmployees"
                :context-link="followUpContextLink"
                @save="saveFollowUp"
            />

            <!-- Stammdaten: Kompakt oder vollständig -->
            <section class="faktura-section" v-if="faktura.data && faktura.data.common">

                <!-- Kompaktansicht -->
                <v-card v-if="compactView" variant="outlined" class="faktura-card" :class="{ 'section-disabled': !hasCustomer }">
                    <v-card-text class="py-2 px-4">
                        <div class="d-flex align-center flex-wrap ga-4">
                            <!-- Kundenname -->
                            <div class="d-flex align-center">
                                <v-icon size="small" color="primary" class="mr-1">mdi-account</v-icon>
                                <span class="font-weight-bold text-body-1">{{ customerName || '–' }}</span>
                            </div>
                            <!-- Belegnummer -->
                            <div class="d-flex align-center">
                                <v-icon size="small" color="grey-darken-1" class="mr-1">mdi-pound</v-icon>
                                <span class="text-body-2">{{ compactDocNumber || '–' }}</span>
                            </div>
                            <!-- Datum -->
                            <div class="d-flex align-center">
                                <v-icon size="small" color="grey-darken-1" class="mr-1">mdi-calendar</v-icon>
                                <span class="text-body-2">{{ compactTransdate || '–' }}</span>
                            </div>
                            <!-- Mitarbeiter -->
                            <div class="d-flex align-center">
                                <v-icon size="small" color="grey-darken-1" class="mr-1">mdi-account-tie</v-icon>
                                <span class="text-body-2">{{ compactEmployeeName || '–' }}</span>
                            </div>
                            <v-divider vertical class="mx-1" />
                            <!-- Telefonnummern: primäre Nummer ganz links, Reihenfolge per Drag & Drop am Fahrzeug gespeichert -->
                            <VueDraggable
                                v-model="phoneEntries"
                                tag="div"
                                class="d-flex align-center flex-wrap ga-4"
                                handle=".phone-drag"
                                :disabled="!phoneDragEnabled"
                            >
                                <div v-for="(entry, idx) in phoneEntries" :key="'cpn-' + entry.number" class="d-flex align-center">
                                    <v-icon v-if="phoneDragEnabled" class="phone-drag" size="small" color="grey" :title="t('FakturaView.faktura.phoneDragHint')">mdi-drag-vertical</v-icon>
                                    <v-icon v-if="phoneDragEnabled && idx === 0" size="x-small" color="warning" class="mr-1" :title="t('FakturaView.faktura.primaryPhone')">mdi-star</v-icon>
                                    <PhoneActionBar :phone="entry.number" :name="customerName" whatsapp-tab @whatsapp="switchToWhatsAppTabFromFaktura" :show-number="true" />
                                    <span v-if="entry.label" class="text-caption text-grey ml-n1">{{ entry.label }}</span>
                                </div>
                            </VueDraggable>
                        </div>
                    </v-card-text>
                </v-card>

                <!-- Vollständige Ansicht -->
                <v-row v-else>
                    <v-col cols="12" md="6" lg="4">
                        <customer-info-card
                            v-model="faktura.data.common"
                            :customer-list="customerList"
                            :delivery-address-list="deliveryAddressList"
                            :billing-address-list="billingAddressList"
                            :contact-phone2="contactPhone2"
                            :contact-email="contactEmail"
                            :customer-name="customerName"
                            :phone-entries="phoneEntries"
                            :phone-drag-enabled="phoneDragEnabled"
                            :credit-limit="creditLimit"
                            :is-vendor="isVendor"
                            :has-customer="hasCustomer"
                            @update:customer-id="onCustomerChange"
                            @field-change="onFakturaFieldChange"
                            @reorder-phones="phoneEntries = $event"
                        />
                    </v-col>

                    <v-col cols="12" md="6" lg="4" :class="{ 'section-disabled': !hasCustomer }">
                        <faktura-details-card
                            v-model="faktura.data.common"
                            :faktura-type="fakturaType"
                            @field-change="onFakturaFieldChange"
                        />
                    </v-col>

                    <v-col cols="12" md="6" lg="4" :class="{ 'section-disabled': !hasCustomer }">
                        <additional-info-card
                            v-model="faktura.data.common"
                            :ar-amount-list="accounting.arAmountList.value"
                            :currency-list="currencyList"
                            :tax-zone-list="taxZoneList"
                            :language-list="languageList"
                            :department-list="departmentList"
                            :employee-list="employeeList"
                            :payment-term-list="paymentTermList"
                            :delivery-term-list="deliveryTermList"
                            @field-change="onFakturaFieldChange"
                        />
                    </v-col>
                </v-row>
            </section>

            <!-- Fahrzeug / Auftragsdaten (lxcars Feature, bei Auftrag/Angebot/Rechnung) -->
            <section class="faktura-section" v-if="vehicle && (fakturaType === 'order' || fakturaType === 'quotation' || fakturaType === 'invoice') && faktura.data" :class="{ 'section-disabled': !hasCustomer }">
                <vehicle-section-card
                    ref="vehicleSectionRef"
                    :is-invoice="vehicle.isInvoice.value"
                    :oe-ext-data="vehicle.oeExtData.value"
                    :selected-car-id="vehicle.selectedCarId.value"
                    :planner-order-id="fakturaType === 'order' && faktura.data?.common?.id ? Number(faktura.data.common.id) : null"
                    :customer-cars="vehicle.customerCars.value"
                    :kfz-ort-options="vehicle.kfzOrtOptions.value"
                    :status-options="vehicle.statusOptions.value"
                    :display-km-stand="vehicle.displayKmStand.value"
                    :display-bringetermin="vehicle.displayBringetermin.value"
                    :display-fertigstellung="vehicle.displayFertigstellung.value"
                    :picker-date-bringetermin="vehicle.pickerDateBringetermin.value"
                    :picker-time-bringetermin="vehicle.pickerTimeBringetermin.value"
                    :picker-date-fertigstellung="vehicle.pickerDateFertigstellung.value"
                    :picker-time-fertigstellung="vehicle.pickerTimeFertigstellung.value"
                    :time-slots="vehicle.timeSlots.value"
                    :show-picker-bringetermin="vehicle.showPickerBringetermin.value"
                    :show-picker-fertigstellung="vehicle.showPickerFertigstellung.value"
                    :is-trailer="vehicle.isTrailer.value"
                    :aag-available="portals.aagAvailable.value"
                    :aag-loading="portals.aagLoading.value"
                    :hgs-available="portals.hgsAvailable.value"
                    :hgs-loading="portals.hgsLoading.value"
                    @open-vehicle="openVehicleEdit"
                    @open-aag="portals.openAag"
                    @open-hgs="portals.openHgs"
                    @toggle-intern="vehicle.toggleIntern"
                    @update:display-km-stand="v => vehicle.displayKmStand.value = v"
                    @blur-km-stand="vehicle.onBlurKmStand"
                    @car-change="vehicle.onCarChange"
                    @car-create="plate => vehicle.createCarFromPlate(plate, faktura.data?.common?.customer_id || faktura.data?.common?.vendor_id)"
                    @oe-ext-field-change="vehicle.onOeExtFieldChange"
                    @picker-date-select="vehicle.onPickerDateSelect"
                    @picker-time-select="vehicle.onPickerTimeSelect"
                    @clear-datetime="vehicle.onClearDatetime"
                    @repair-time-change="vehicle.onRepairTimeChange"
                />
            </section>

            <!-- Wartung & Service (lxcars Feature, Auftrag und Rechnung, nicht bei Anhängern) -->
            <section class="faktura-section" v-if="vehicle && (fakturaType === 'order' || fakturaType === 'invoice') && faktura.data && !vehicle.isTrailer.value && wartungEnabled" :class="{ 'section-disabled': !hasCustomer }">
                <maintenance-section-card
                    :oe-ext-data="vehicle.oeExtData.value"
                    :has-car="!!vehicle.selectedCarId.value"
                    :show-voice="false"
                    @oe-ext-field-change="vehicle.onOeExtFieldChange"
                />
            </section>

            <!-- Arbeitsanweisungen (lxcars Feature, nur bei Auftrag) -->
            <section class="faktura-section" v-if="vehicle && fakturaType === 'order' && faktura.data" :class="{ 'section-disabled': !hasCustomer }">
                <instructions-section-card
                    ref="instructionsRef"
                    :oe-id="fakturaId"
                    :ensure-oe-id="ensureOrderAndGetId"
                    :completion-validator="validateMaintenanceBeforeComplete"
                    @jump-to-positions="focusNewPosition"
                />
            </section>

            <!-- Bilder am Auftrag (lxcars Feature, nur bei Auftrag) -->
            <section class="faktura-section" v-if="vehicle && fakturaType === 'order' && faktura.data" :class="{ 'section-disabled': !hasCustomer }">
                <order-images-section-card
                    ref="orderImagesRef"
                    :oe-id="fakturaId"
                    :ensure-oe-id="ensureOrderAndGetId"
                />
            </section>

            <!-- Wiederkehrende Abrechnung (nur bei gespeicherten Verkaufsaufträgen).
                 Die Karte rendert ihren Abschnitt selbst: abgeschaltet und ohne
                 bestehende Abrechnung bleibt kein leerer Abschnitt zurück. -->
            <recurring-section-card
                v-if="fakturaType === 'order' && faktura.data && fakturaId"
                :oe-id="Number(fakturaId)"
                :has-customer="hasCustomer"
                @invoices-created="onRecurringInvoicesCreated"
            />

            <!-- Bestell- und Lieferstatus: Komponente der Shop-Erweiterung, nur
                 geladen, wenn sie aktiv ist; erscheint nur bei Rechnungen aus
                 einem Verkaufskanal (dev/shop-bestellstatus.md). Die Klasse
                 faktura-section landet auf der Karte selbst: ohne Shop-Bestellung
                 rendert sie nichts und hinterlässt keinen leeren Abstand -->
            <InvoiceShopStatusCard
                v-if="shopEnabled && fakturaType === 'invoice' && faktura.data && fakturaId"
                class="faktura-section"
                :ar-id="fakturaId"
            />

            <!-- Online-Teilesuche (LxCars, Schalter feature_part_search, nur Auftrag) -->
            <section class="faktura-section" v-if="partSearchVisible" :class="{ 'section-disabled': !hasCustomer }">
                <PartSearchSectionCard
                    :car-id="vehicle?.selectedCarId.value"
                    :taxzone-id="faktura.data.common?.taxzone_id"
                    :transdate="faktura.data.common?.transdate || ''"
                    :reqdate="String(faktura.data.common?.reqdate || '').slice(0, 10)"
                    @take="onPartSearchTake"
                />
            </section>

            <!-- Positionen -->
            <section class="faktura-section" v-if="faktura.data" :class="{ 'section-disabled': !hasCustomer }">
                <faktura-items-table-component
                    ref="itemsTableRef"
                    v-model="fakturaItems"
                    :article-list="articleList"
                    :article-loading="articleLoading"
                    :net-amount="accounting.calculatedNetAmount.value"
                    :gross-amount="accounting.calculatedGrossAmount.value"
                    :tax-breakdown="accounting.taxBreakdown.value"
                    :taxincluded="!!faktura.data.common?.taxincluded"
                    @update:taxincluded="onTaxIncludedChange"
                    :calculate-item-total="accounting.calculateItemTotal"
                    :calculate-totals="accounting.calculateTotals"
                    :show-ai-suggest="showAiSuggest"
                    :ai-loading="aiLoading"
                    @article-search="items.onArticleSearch"
                    @article-select="items.onArticleSelect"
                    @article-replace="items.onArticleReplace"
                    @create-article="items.createArticle"
                    @delete-item="items.deleteItem"
                    @delete-selected="items.deleteSelectedItems"
                    @edit-article="items.editArticle"
                    @set-item-discount="items.setItemDiscount"
                    @set-all-discounts="items.setAllDiscounts"
                    @add-new-row="items.addNewItemRow"
                    @items-changed="saveAllItems"
                    @ai-suggest="onAiSuggest"
                    :show-parts-requests="fakturaType === 'order' && (mechanicModeEnabled || partsRequestsList.length > 0)"
                    :parts-requests="partsRequestsList"
                    :recent-vendors="recentVendorsList"
                    @request-part="onRequestPart"
                    @order-part="onOrderPart"
                    @revert-part="onRevertPart"
                    @delete-part="onDeletePart"
                    @photo-part="onPhotoPart"
                />
            </section>

            <!-- Mängel (lxcars Feature, bei Aufträgen, Angeboten und Rechnungen) -->
            <section class="faktura-section" v-if="vehicle && (fakturaType === 'order' || fakturaType === 'invoice' || fakturaType === 'quotation') && faktura.data && wartungEnabled" :class="{ 'section-disabled': !hasCustomer }">
                <maengel-section-card ref="maengelRef" :oe-id="fakturaId" :ensure-oe-id="ensureOrderAndGetId" :doc-type="fakturaType === 'invoice' ? 'invoice' : 'order'" />
            </section>

            <!-- Zahlungen (nur bei Rechnungen) -->
            <section class="faktura-section" v-if="fakturaType === 'invoice' && faktura.data">
                <PaymentSectionCard
                    v-model="paymentList"
                    :payment-acc-list="paymentAccList"
                    :gross-amount="accounting.calculatedGrossAmount.value"
                    :show-exchange-rate="accounting.isForeignCurrency.value"
                    :invnumber="faktura.data.common?.invnumber || ''"
                    :terminal="sumupEnabled ? terminal : null"
                    :card-payments="cardPayments"
                    @save="() => saveAllItems(true)"
                    @terminal-send="sendToTerminal"
                    @terminal-cancel="cancelTerminal"
                    @terminal-reprint="onTerminalReprint"
                />
            </section>

            <!-- Notizen -->
            <section class="faktura-section" v-if="faktura.data && faktura.data.common" :class="{ 'section-disabled': !hasCustomer }">
                <v-card variant="outlined" class="faktura-card">
                    <v-card-title class="faktura-card__header">
                        <v-icon class="mr-2" size="small">mdi-note-text</v-icon>
                        {{ t('FakturaView.faktura.notes') }}
                    </v-card-title>
                    <v-divider />
                    <v-card-text class="faktura-card__body">
                        <v-row>
                            <v-col cols="12" md="3">
                                <v-textarea
                                    v-model="customerNotes"
                                    :label="t('FakturaView.faktura.customerNotes')"
                                    variant="outlined"
                                    density="compact"
                                    rows="6"
                                    hide-details
                                    autocomplete="off"
                                    readonly
                                    bg-color="grey-lighten-4"
                                />
                            </v-col>
                            <v-col cols="12" md="3" v-if="vehicle">
                                <v-textarea
                                    v-model="vehicle.vehicleNotes.value"
                                    :label="t('FakturaView.faktura.vehicleNotes')"
                                    variant="outlined"
                                    density="compact"
                                    rows="6"
                                    hide-details
                                    autocomplete="off"
                                    readonly
                                    bg-color="grey-lighten-4"
                                />
                            </v-col>
                            <v-col cols="12" md="3">
                                <v-textarea
                                    v-model="faktura.data.common.intnotes"
                                    @blur="onFakturaFieldChange('intnotes', faktura.data.common.intnotes)"
                                    :label="t('FakturaView.faktura.internalNotes')"
                                    variant="outlined"
                                    density="compact"
                                    rows="6"
                                    hide-details
                                    autocomplete="off"
                                />
                            </v-col>
                            <v-col cols="12" md="3">
                                <html-editor-component
                                    v-model="faktura.data.common.notes"
                                    :label="t('FakturaView.faktura.publicNotes')"
                                    @blur="onFakturaFieldChange('notes', faktura.data.common.notes)"
                                />
                            </v-col>
                        </v-row>
                    </v-card-text>
                </v-card>
            </section>
        </v-container>

        <!-- Wandanzeige: Steuerleiste, solange der Beleg dort gezeigt wird.
             Nicht modal, damit der Beleg währenddessen weiter bearbeitet werden kann
             (die Anzeige lädt Änderungen live nach). Schließen = zurück zum Kalender. -->
        <v-snackbar v-model="wallDisplayActive" :timeout="-1" location="bottom" color="deep-orange" variant="elevated">
            <div class="d-flex align-center ga-2">
                <v-icon>mdi-monitor</v-icon>
                <span>{{ t('FakturaView.faktura.wallDisplayActive') }}</span>
            </div>
            <template #actions>
                <v-tooltip location="top" :text="t('FakturaView.faktura.wallDisplayPrev')">
                    <template #activator="{ props: tip }">
                        <v-btn v-bind="tip" icon="mdi-chevron-left" variant="text" @click="turnWallDisplayPage('prev')" />
                    </template>
                </v-tooltip>
                <v-tooltip location="top" :text="t('FakturaView.faktura.wallDisplayNext')">
                    <template #activator="{ props: tip }">
                        <v-btn v-bind="tip" icon="mdi-chevron-right" variant="text" @click="turnWallDisplayPage('next')" />
                    </template>
                </v-tooltip>
                <v-btn variant="text" prepend-icon="mdi-close" @click="wallDisplayActive = false">
                    {{ t('FakturaView.faktura.wallDisplayStop') }}
                </v-btn>
            </template>
        </v-snackbar>

        <!-- km-Stand Plausibilitäts-Dialog (beim Verlassen des km-Feldes) -->
        <v-dialog v-if="kmPlausibilityDialog" v-model="kmPlausibilityDialog.show" max-width="520" @keydown.esc="kmPlausibilityDialog.show = false">
            <v-card>
                <v-card-title class="d-flex align-center py-3 px-4 bg-warning">
                    <v-icon class="mr-2">mdi-speedometer-slow</v-icon>
                    {{ t('FakturaView.faktura.kmPlausibility.title') }}
                    <v-spacer />
                    <v-btn icon="mdi-close" variant="text" density="compact" size="small" @click="kmPlausibilityDialog.show = false" />
                </v-card-title>
                <v-card-text class="pt-4 pb-2">
                    <p>{{ t('FakturaView.faktura.kmPlausibility.text', { current: kmPlausibilityDialog.currentKm?.toLocaleString('de-DE'), last: kmPlausibilityDialog.lastKm?.toLocaleString('de-DE') }) }}</p>
                    <p v-if="kmPlausibilityDialog.source" class="mt-3 mb-0">
                        {{ t('FakturaView.faktura.kmPlausibility.recordedIn') }}
                        <a :href="kmSourceHref" target="_blank" rel="noopener" class="font-weight-bold">
                            <v-icon size="small" class="mr-1">mdi-open-in-new</v-icon>{{ t('FakturaView.faktura.kmPlausibility.source.' + kmPlausibilityDialog.source.type, { number: kmPlausibilityDialog.source.number }) }}
                        </a>
                    </p>
                </v-card-text>
                <v-card-actions class="pa-4 pt-0">
                    <v-spacer />
                    <v-btn color="warning" variant="elevated" prepend-icon="mdi-pencil" @click="kmPlausibilityDialog.show = false">
                        {{ t('FakturaView.faktura.kmPlausibility.cancel') }}
                    </v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <!-- Delete Item Confirmation Dialog -->
        <v-dialog v-model="items.deleteDialog.value.show" max-width="400" @keydown.esc="items.deleteDialog.value.show = false">
            <v-card>
                <v-card-title class="d-flex align-center py-3 px-4 bg-error text-white">
                    <v-icon class="mr-2">mdi-delete-alert</v-icon>
                    {{ t('FakturaView.dialogs.deleteItem.title') }}
                    <v-spacer />
                    <v-btn
                        icon="mdi-close"
                        variant="text"
                        density="compact"
                        size="small"
                        @click="items.deleteDialog.value.show = false"
                    />
                </v-card-title>
                <v-card-text class="pt-4 pb-2">
                    <p>{{ t('FakturaView.dialogs.deleteItem.text') }}</p>
                    <p v-if="items.deleteDialog.value.item" class="mt-2 font-weight-medium">
                        {{ items.deleteDialog.value.item.partnumber }} - {{ items.deleteDialog.value.item.description }}
                    </p>
                </v-card-text>
                <v-card-actions class="pa-4 pt-0">
                    <v-spacer />
                    <v-btn
                        variant="text"
                        @click="items.deleteDialog.value.show = false"
                    >
                        {{ t('FakturaView.dialogs.deleteItem.cancel') }}
                    </v-btn>
                    <v-btn
                        color="error"
                        variant="elevated"
                        prepend-icon="mdi-delete"
                        @click="items.confirmDeleteItem"
                    >
                        {{ t('FakturaView.dialogs.deleteItem.confirm') }}
                    </v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <!-- Bulk Delete Items Confirmation Dialog -->
        <v-dialog v-model="items.bulkDeleteDialog.value.show" max-width="420" @keydown.esc="items.bulkDeleteDialog.value.show = false">
            <v-card>
                <v-card-title class="d-flex align-center py-3 px-4 bg-error text-white">
                    <v-icon class="mr-2">mdi-delete-sweep</v-icon>
                    {{ t('FakturaView.dialogs.deleteBulk.title') }}
                    <v-spacer />
                    <v-btn
                        icon="mdi-close"
                        variant="text"
                        density="compact"
                        size="small"
                        @click="items.bulkDeleteDialog.value.show = false"
                    />
                </v-card-title>
                <v-card-text class="pt-4 pb-2">
                    <p>{{ t('FakturaView.dialogs.deleteBulk.text', { count: items.bulkDeleteDialog.value.items.length }) }}</p>
                    <v-list density="compact" class="mt-2 pa-0">
                        <v-list-item
                            v-for="item in items.bulkDeleteDialog.value.items"
                            :key="item.id || item.tempId"
                            class="px-0"
                            density="compact"
                        >
                            <template #prepend>
                                <v-icon size="small" color="error" class="mr-2">mdi-circle-small</v-icon>
                            </template>
                            <v-list-item-title class="text-body-2">
                                <span class="font-weight-medium">{{ item.partnumber }}</span>
                                <span v-if="item.description" class="text-medium-emphasis ml-1">– {{ item.description }}</span>
                            </v-list-item-title>
                        </v-list-item>
                    </v-list>
                </v-card-text>
                <v-card-actions class="pa-4 pt-0">
                    <v-spacer />
                    <v-btn
                        variant="text"
                        @click="items.bulkDeleteDialog.value.show = false"
                    >
                        {{ t('FakturaView.dialogs.deleteBulk.cancel') }}
                    </v-btn>
                    <v-btn
                        color="error"
                        variant="elevated"
                        prepend-icon="mdi-delete-sweep"
                        @click="items.confirmBulkDeleteItems"
                    >
                        {{ t('FakturaView.dialogs.deleteBulk.confirm', { count: items.bulkDeleteDialog.value.items.length }) }}
                    </v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <!-- Delete Faktura Confirmation Dialog -->
        <v-dialog v-model="items.deleteFakturaDialog.value.show" max-width="500" persistent>
            <v-card>
                <v-card-title class="d-flex align-center py-3 px-4 bg-error text-white">
                    <v-icon class="mr-2">mdi-alert-octagon</v-icon>
                    {{ t('FakturaView.dialogs.deleteFaktura.title') }}
                    <v-spacer />
                    <v-btn
                        icon="mdi-close"
                        variant="text"
                        density="compact"
                        size="small"
                        @click="items.deleteFakturaDialog.value.show = false"
                    />
                </v-card-title>
                <v-card-text class="pt-4 pb-2">
                    <p class="text-h6 mb-3">{{ t('FakturaView.dialogs.deleteFaktura.text') }}</p>
                    <v-alert
                        type="warning"
                        variant="tonal"
                        density="compact"
                        class="mb-3"
                    >
                        {{ t('FakturaView.dialogs.deleteFaktura.warning') }}
                    </v-alert>
                    <p v-if="faktura.data?.common" class="mt-2 font-weight-medium">
                        {{ t(`FakturaView.dokumentTypes.${fakturaType}`) }} #{{ compactDocNumber }}
                    </p>
                </v-card-text>
                <v-card-actions class="pa-4 pt-0">
                    <v-spacer />
                    <v-btn
                        variant="text"
                        @click="items.deleteFakturaDialog.value.show = false"
                    >
                        {{ t('FakturaView.dialogs.deleteFaktura.cancel') }}
                    </v-btn>
                    <v-btn
                        color="error"
                        variant="elevated"
                        prepend-icon="mdi-delete-forever"
                        @click="items.confirmDeleteFaktura"
                    >
                        {{ t('FakturaView.dialogs.deleteFaktura.confirm') }}
                    </v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <!-- Storno Dialog -->
        <v-dialog v-model="showStornoDialog" max-width="500" persistent>
            <v-card>
                <v-card-title class="d-flex align-center py-3 px-4 bg-warning text-white">
                    <v-icon class="mr-2">mdi-cancel</v-icon>
                    {{ t('FakturaView.dialogs.storno.title') }}
                    <v-spacer />
                    <v-btn
                        icon="mdi-close"
                        variant="text"
                        density="compact"
                        size="small"
                        @click="showStornoDialog = false"
                    />
                </v-card-title>
                <v-card-text class="pt-4 pb-2">
                    <p class="text-h6 mb-3">{{ t('FakturaView.dialogs.storno.text') }}</p>
                    <v-alert
                        type="warning"
                        variant="tonal"
                        density="compact"
                        class="mb-3"
                    >
                        {{ t('FakturaView.dialogs.storno.warning') }}
                    </v-alert>
                    <p v-if="faktura.data?.common" class="mt-2 font-weight-medium">
                        {{ t('FakturaView.dokumentTypes.invoice') }} #{{ faktura.data.common.invnumber }}
                    </p>
                </v-card-text>
                <v-card-actions class="pa-4 pt-0">
                    <v-spacer />
                    <v-btn
                        variant="text"
                        @click="showStornoDialog = false"
                    >
                        {{ t('FakturaView.dialogs.storno.cancel') }}
                    </v-btn>
                    <v-btn
                        color="warning"
                        variant="elevated"
                        prepend-icon="mdi-cancel"
                        @click="confirmStorno"
                    >
                        {{ t('FakturaView.dialogs.storno.confirm') }}
                    </v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <!-- Edit Item Dialog -->
        <edit-part-dialog
            v-model="items.editDialog.value.show"
            :item="items.editDialog.value.item"
            @save="items.onEditItemSave"
            @save-as-new="items.onEditItemSaveAsNewPart"
        />

        <!-- Send Email Dialog -->
        <send-email-dialog
            v-model="emailDialogVisible"
            :initial-to="emailDialogTo"
            :initial-cc="emailDialogCc"
            :initial-bcc="emailDialogBcc"
            :initial-subject="emailDialogSubject"
            :initial-body="emailDialogBody"
            :attachment-name="emailDialogAttachmentName"
            allow-later
            @send="onEmailSend"
            @cancel="emailDialogVisible = false"
        />

        <!-- Beleg per SMS (PDF als Link) -->
        <sms-send-dialog
            v-model="smsDialogVisible"
            :phone-options="waPhoneOptions"
            :default-phone="smsDialogPhone"
            :default-text="smsDialogText"
            :attachment-name="smsDialogAttachmentName"
            :loading="smsSending"
            allow-later
            @send="onSmsSend"
        />

        <!-- Send WhatsApp Dialog -->
        <v-dialog v-model="waDialogVisible" max-width="600" persistent>
            <v-card>
                <v-card-title class="d-flex align-center bg-green-darken-1">
                    <v-icon class="mr-2">mdi-whatsapp</v-icon>
                    {{ t('FakturaView.dialogs.sendWhatsApp.title') }}
                    <v-spacer />
                    <v-btn
                        icon="mdi-close"
                        variant="text"
                        density="compact"
                        size="x-small"
                        @click="waDialogVisible = false"
                    />
                </v-card-title>

                <v-card-text class="pt-4">
                    <v-row dense>
                        <v-col cols="12">
                            <v-select
                                v-if="waPhoneOptions.length > 1"
                                v-model="waDialogPhone"
                                :items="waPhoneOptions"
                                :label="t('FakturaView.dialogs.sendWhatsApp.phone')"
                                variant="outlined"
                                density="compact"
                                prepend-inner-icon="mdi-phone"
                                :rules="[v => !!v || t('FakturaView.dialogs.sendWhatsApp.phoneRequired')]"
                            />
                            <v-text-field
                                v-else
                                v-model="waDialogPhone"
                                :label="t('FakturaView.dialogs.sendWhatsApp.phone')"
                                variant="outlined"
                                density="compact"
                                autocomplete="off"
                                prepend-inner-icon="mdi-phone"
                                :rules="[v => !!v || t('FakturaView.dialogs.sendWhatsApp.phoneRequired')]"
                            />
                        </v-col>

                        <!-- Template Parameter Fields -->
                        <v-col v-if="waSelectedTemplate" cols="12">
                            <v-text-field
                                v-for="(param, index) in waTemplateParams"
                                :key="index"
                                v-model="param.value"
                                :label="param.label"
                                variant="outlined"
                                density="compact"
                                class="mb-1"
                            />
                        </v-col>

                        <!-- Template Preview -->
                        <v-col v-if="waSelectedTemplate" cols="12">
                            <v-alert
                                type="info"
                                variant="tonal"
                                density="compact"
                                :title="t('FakturaView.dialogs.sendWhatsApp.templatePreview')"
                            >
                                <div class="text-body-2" style="white-space: pre-wrap;">{{ waRenderedPreview }}</div>
                            </v-alert>
                        </v-col>

                        <v-col cols="12">
                            <v-chip color="green" variant="tonal" prepend-icon="mdi-paperclip">
                                {{ waDialogAttachmentName }}
                            </v-chip>
                        </v-col>
                    </v-row>
                </v-card-text>

                <v-divider />

                <v-card-actions class="pa-4">
                    <!-- Später senden: leer = sofort, nachts mit dem nächsten Morgen vorbelegt -->
                    <send-time-field v-model="waSendAt" :disabled="pdfLoading" location="top start" />
                    <v-spacer />
                    <v-btn
                        variant="text"
                        @click="waDialogVisible = false"
                    >
                        {{ t('FakturaView.dialogs.sendWhatsApp.cancel') }}
                    </v-btn>
                    <v-btn
                        color="green-darken-1"
                        variant="elevated"
                        size="large"
                        :prepend-icon="waSendAt ? 'mdi-send-clock-outline' : 'mdi-whatsapp'"
                        :disabled="!waDialogPhone || !waSelectedTemplate"
                        :loading="pdfLoading"
                        @click="onWhatsAppSend({ phone: waDialogPhone, send_at: waSendAt })"
                    >
                        {{ waSendAt ? t('Scheduled.sendLater') : t('FakturaView.dialogs.sendWhatsApp.send') }}
                    </v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <!-- DHL Versandetikett Dialog -->
        <v-dialog v-model="dhlDialogVisible" max-width="550" persistent>
            <v-card>
                <v-card-title class="d-flex align-center bg-amber-darken-3">
                    <v-icon class="mr-2">mdi-package-variant-closed</v-icon>
                    {{ t('FakturaView.dialogs.dhl.title') }}
                    <v-spacer />
                    <v-btn
                        icon="mdi-close"
                        variant="text"
                        density="compact"
                        size="x-small"
                        @click="dhlDialogVisible = false"
                    />
                </v-card-title>

                <v-card-text class="pt-4">
                    <v-row dense>
                        <v-col cols="12">
                            <v-text-field
                                v-model="dhlRecipientDisplay"
                                :label="t('FakturaView.dialogs.dhl.recipient')"
                                variant="outlined"
                                density="compact"
                                prepend-inner-icon="mdi-account"
                                readonly
                            />
                        </v-col>
                        <v-col cols="6">
                            <v-text-field
                                v-model="dhlWeight"
                                :label="t('FakturaView.dialogs.dhl.weight')"
                                variant="outlined"
                                density="compact"
                                type="number"
                                step="0.1"
                                min="0.1"
                                suffix="kg"
                                prepend-inner-icon="mdi-weight-kilogram"
                                :rules="[v => !!v && parseFloat(v) > 0 || t('FakturaView.dialogs.dhl.weightRequired')]"
                            />
                        </v-col>
                        <v-col cols="6">
                            <v-select
                                v-model="dhlProduct"
                                :label="t('FakturaView.dialogs.dhl.product')"
                                variant="outlined"
                                density="compact"
                                :items="dhlProducts"
                                item-title="title"
                                item-value="value"
                            />
                        </v-col>
                        <v-col cols="12">
                            <span class="text-caption text-grey">{{ t('FakturaView.dialogs.dhl.dimensions') }}</span>
                        </v-col>
                        <v-col cols="4">
                            <v-text-field
                                v-model="dhlLength"
                                :label="t('FakturaView.dialogs.dhl.length')"
                                variant="outlined"
                                density="compact"
                                type="number"
                                suffix="cm"
                            />
                        </v-col>
                        <v-col cols="4">
                            <v-text-field
                                v-model="dhlWidth"
                                :label="t('FakturaView.dialogs.dhl.width')"
                                variant="outlined"
                                density="compact"
                                type="number"
                                suffix="cm"
                            />
                        </v-col>
                        <v-col cols="4">
                            <v-text-field
                                v-model="dhlHeight"
                                :label="t('FakturaView.dialogs.dhl.height')"
                                variant="outlined"
                                density="compact"
                                type="number"
                                suffix="cm"
                            />
                        </v-col>
                    </v-row>

                    <!-- Bestehende Sendungen -->
                    <v-list v-if="dhlExistingShipments.length > 0" density="compact" class="mt-2">
                        <v-list-subheader>{{ t('FakturaView.dialogs.dhl.existingShipments') }}</v-list-subheader>
                        <v-list-item
                            v-for="s in dhlExistingShipments"
                            :key="s.id"
                            prepend-icon="mdi-package-variant-closed-check"
                        >
                            <v-list-item-title>
                                <a :href="'https://www.dhl.de/de/privatkunden/pakete-empfangen/verfolgen.html?piececode=' + s.shipment_no" target="_blank" class="text-decoration-none">
                                    {{ s.shipment_no }}
                                </a>
                            </v-list-item-title>
                            <v-list-item-subtitle>{{ s.product }} · {{ s.weight }} kg · {{ s.created_at }}</v-list-item-subtitle>
                            <template #append>
                                <v-btn icon="mdi-download" size="x-small" variant="text" @click="downloadDhlLabel(s.shipment_no)" />
                                <v-btn icon="mdi-delete" size="x-small" variant="text" color="error" @click="onDhlDelete(s.shipment_no)" />
                            </template>
                        </v-list-item>
                    </v-list>
                </v-card-text>

                <v-card-actions class="px-4 pb-4">
                    <v-spacer />
                    <v-btn
                        variant="text"
                        @click="dhlDialogVisible = false"
                    >
                        {{ t('FakturaView.common.cancel') }}
                    </v-btn>
                    <v-btn
                        color="amber-darken-3"
                        variant="elevated"
                        prepend-icon="mdi-package-variant-closed"
                        :disabled="!dhlWeight || parseFloat(dhlWeight) <= 0"
                        :loading="dhlLoading"
                        @click="onDhlCreate"
                    >
                        {{ t('FakturaView.dialogs.dhl.create') }}
                    </v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <!-- Instructions Incomplete Dialog -->
        <v-dialog v-model="instructionsIncompleteDialog.show" max-width="500" @keydown.esc="instructionsIncompleteDialog.show = false">
            <v-card>
                <v-card-title class="d-flex align-center py-3 px-4 bg-warning">
                    <v-icon class="mr-2">mdi-clipboard-alert-outline</v-icon>
                    {{ t('FakturaView.faktura.instructions.incompleteTitle') }}
                    <v-spacer />
                    <v-btn
                        icon="mdi-close"
                        variant="text"
                        density="compact"
                        size="small"
                        @click="instructionsIncompleteDialog.show = false"
                    />
                </v-card-title>
                <v-card-text class="pt-4 pb-2">
                    <p>{{ t('FakturaView.faktura.instructions.incompleteText') }}</p>
                    <p class="mt-3 font-weight-medium">{{ t('FakturaView.faktura.instructions.incompleteList') }}</p>
                    <v-list density="compact" class="mt-1">
                        <v-list-item
                            v-for="instr in instructionsIncompleteDialog.items"
                            :key="instr.id"
                            class="px-2"
                        >
                            <template #prepend>
                                <v-icon size="small" color="warning">mdi-alert-circle</v-icon>
                            </template>
                            <v-list-item-title class="text-body-2">
                                #{{ instr.instruction_number }} — {{ instr.description }}
                            </v-list-item-title>
                            <v-list-item-subtitle class="text-caption">
                                <span v-if="!instr.employee_id" class="text-error mr-3">{{ t('FakturaView.faktura.instructions.completedBy') }}</span>
                                <span v-if="!instr.actual_minutes" class="text-error">{{ t('FakturaView.faktura.instructions.actualTime') }}</span>
                            </v-list-item-subtitle>
                        </v-list-item>
                    </v-list>
                </v-card-text>
                <v-card-actions class="pa-4 pt-0">
                    <v-spacer />
                    <v-btn
                        color="primary"
                        variant="elevated"
                        @click="instructionsIncompleteDialog.show = false"
                    >
                        {{ t('FakturaView.common.ok') }}
                    </v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <!-- Maintenance Incomplete Dialog -->
        <v-dialog v-model="maintenanceIncompleteDialog.show" max-width="500" @keydown.esc="maintenanceIncompleteDialog.show = false">
            <v-card>
                <v-card-title class="d-flex align-center py-3 px-4 bg-warning">
                    <v-icon class="mr-2">mdi-wrench-outline</v-icon>
                    {{ t('MaintenanceSectionCard.incompleteTitle') }}
                    <v-spacer />
                    <v-btn
                        icon="mdi-close"
                        variant="text"
                        density="compact"
                        size="small"
                        @click="maintenanceIncompleteDialog.show = false"
                    />
                </v-card-title>
                <v-card-text class="pt-4 pb-2">
                    <p>{{ t('MaintenanceSectionCard.incompleteText') }}</p>
                    <v-list density="compact" class="mt-2">
                        <v-list-item
                            v-for="field in maintenanceIncompleteDialog.fields"
                            :key="field"
                            class="px-2"
                        >
                            <template #prepend>
                                <v-icon size="small" color="warning">mdi-alert-circle</v-icon>
                            </template>
                            <v-list-item-title class="text-body-2">
                                {{ field === 'km_stand' ? t('FakturaView.faktura.kmStand') : t('MaintenanceSectionCard.fields.' + field) }}
                            </v-list-item-title>
                        </v-list-item>
                    </v-list>
                </v-card-text>
                <v-card-actions class="pa-4 pt-0">
                    <v-spacer />
                    <v-btn
                        color="primary"
                        variant="elevated"
                        @click="maintenanceIncompleteDialog.show = false"
                    >
                        {{ t('MaintenanceSectionCard.close') }}
                    </v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <!-- Create Item Dialog -->
        <create-part-dialog
            v-model="items.createDialog.value.show"
            :search-text="items.createDialog.value.searchText"
            :item-index="items.createDialog.value.itemIndex"
            @save="items.onCreateArticleSave"
        />

        <!-- SilverDAT Import: verstecktes Dateifeld – Dateidialog erscheint sofort beim Klick -->
        <input
            v-if="silverdatImport"
            ref="silverdatFileInput"
            type="file"
            accept=".xml"
            class="d-none"
            @change="onSilverdatFileSelect"
        />

        <!-- SilverDAT Import Dialog (Vorschau nach Dateiauswahl) -->
        <silverdat-import-dialog
            v-if="silverdatImport"
            v-model="silverdatImport.showDialog.value"
            :import-items="silverdatImport.importItems.value"
            :vehicle-info="silverdatImport.vehicleInfo.value"
            :importing="silverdatImport.importing.value"
            :import-error="silverdatImport.importError.value"
            :file-name="silverdatImport.fileName.value"
            :summary="silverdatImport.summary.value"
            @do-import="onSilverdatImport"
            @close="onSilverdatClose"
            @change-file="onImportSilverdat"
            @clear-error="silverdatImport.importError.value = ''"
        />

        <!-- Gutachten-Import: verstecktes Dateifeld – Dateidialog erscheint sofort beim Klick -->
        <input
            v-if="gutachtenImport"
            ref="gutachtenFileInput"
            type="file"
            accept=".pdf,image/jpeg,image/png,image/webp"
            class="d-none"
            @change="onGutachtenFileSelect"
        />

        <!-- Gutachten-Import Dialog (KI-Vorschau nach Dateiauswahl) -->
        <gutachten-import-dialog
            v-if="gutachtenImport"
            v-model="gutachtenImport.showDialog.value"
            :items="gutachtenImport.items.value"
            :vehicle="gutachtenImport.vehicle.value"
            :appraisal="gutachtenImport.appraisal.value"
            :context="gutachtenImport.context.value"
            :options="gutachtenImport.options.value"
            :vehicle-action="gutachtenImport.vehicleAction.value"
            :plate-mismatch="gutachtenImport.plateMismatch.value"
            :repair-days="gutachtenImport.repairDays.value"
            :confidence="gutachtenImport.confidence.value"
            :ai-notes="gutachtenImport.aiNotes.value"
            :analyzing="gutachtenImport.analyzing.value"
            :importing="gutachtenImport.importing.value"
            :import-error="gutachtenImport.importError.value"
            :file-name="gutachtenImport.fileName.value"
            :summary="gutachtenImport.summary.value"
            @do-import="onGutachtenImport"
            @close="onGutachtenClose"
            @change-file="onImportGutachten"
            @reanalyze="gutachtenImport.analyze(fakturaId)"
            @clear-error="gutachtenImport.importError.value = ''"
        />

        <!-- Weroni Rechtsprüfung des Gutachtens -->
        <weroni-review-dialog
            v-if="gutachtenImport"
            v-model="weroniDialogVisible"
            :loading="weroniLoading"
            :sending="weroniSending"
            :error="weroniError"
            :review="weroniData?.review || null"
            :pending="!!weroniData?.extracted && !weroniData?.review"
            :created-at="weroniData?.review ? weroniData.created_at : ''"
            :communicated="weroniData?.communicated || []"
            :customer="weroniData?.customer || null"
            :contact-email="contactEmail"
            :contact-phone="weroniPhone"
            :order-number="faktura.data?.common?.ordnumber || ''"
            @rerun="onWeroniRerun"
            @import-gutachten="weroniDialogVisible = false; onImportGutachten()"
            @send-email="onWeroniSendEmail"
            @send-whatsapp="onWeroniSendWhatsApp"
            @copied="ch => markWeroniCommunicated(ch)"
            @clear-error="weroniError = ''"
        />

        <!-- Abtretungserklärung (Unfallschaden): Unfalldaten abfragen, Formular als PDF oder auf den Drucker -->
        <abtretung-dialog
            v-if="gutachtenImport"
            v-model="abtretungDialogVisible"
            :oe-id="fakturaId"
            :ordnumber="faktura.data?.common?.ordnumber || ''"
            :customer-name="(customerName || faktura.data?.customer?.name || '').trim()"
            :printer="selectedPrinter"
        />

        <!-- KI-Positionsvorschläge Dialog -->
        <suggest-positions-dialog
            v-model="aiDialogVisible"
            :items="aiSuggestedItems"
            @confirmed="onAiConfirmed"
            @skipped="aiDialogVisible = false"
        />
        <!-- Foto-Dialog für Ersatzteil (Multi-Foto-Galerie) -->
        <v-dialog v-model="photoDialog.show" max-width="600">
            <v-card>
                <v-card-title class="d-flex align-center">
                    {{ t('FakturaView.faktura.partPhoto') }}
                    <v-chip v-if="photoDialog.photos.length" size="x-small" class="ml-2" color="primary" variant="tonal">
                        {{ photoDialog.photos.length }}
                    </v-chip>
                </v-card-title>
                <v-divider />
                <v-card-text class="pa-4">
                    <!-- Foto-Galerie -->
                    <div v-if="photoDialog.photos.length" class="d-flex flex-wrap ga-2 mb-4">
                        <div
                            v-for="(photo, idx) in photoDialog.photos"
                            :key="photo.path"
                            class="position-relative"
                            style="width: 130px; height: 130px"
                        >
                            <v-img
                                :src="'data:image/jpeg;base64,' + photo.image"
                                width="130"
                                height="130"
                                cover
                                class="rounded border"
                                style="cursor: zoom-in"
                                @click="openFullscreen(idx)"
                            />
                            <v-btn
                                icon="mdi-close-circle"
                                size="x-small"
                                color="red"
                                variant="flat"
                                class="position-absolute"
                                style="top: -6px; right: -6px; z-index: 1"
                                @click.stop="deletePhoto(photo.path)"
                            />
                        </div>
                    </div>
                    <div v-else class="text-center text-medium-emphasis py-4 mb-3">
                        <v-icon size="48" color="grey-lighten-1">mdi-camera-off</v-icon>
                        <div class="text-body-2 mt-2">{{ t('FakturaView.faktura.noPhotos') }}</div>
                    </div>
                    <!-- Upload-Bereich -->
                    <v-file-input
                        :key="photoDialog.uploadKey"
                        :label="t('FakturaView.faktura.selectPhoto')"
                        accept="image/*"
                        capture="environment"
                        prepend-icon="mdi-camera"
                        variant="outlined"
                        density="compact"
                        hide-details
                        show-size
                        @update:model-value="onPhotoFileSelected"
                    />
                    <div v-if="photoDialog.uploading" class="text-center mt-3">
                        <v-progress-circular indeterminate size="24" color="primary" />
                    </div>
                </v-card-text>
                <v-divider />
                <v-card-actions class="justify-end pa-3">
                    <v-btn
                        color="primary"
                        variant="flat"
                        prepend-icon="mdi-check"
                        @click="closePhotoDialog"
                    >
                        {{ t('FakturaView.faktura.photoDone') }}
                    </v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <!-- Fullscreen Foto-Viewer mit Navigation -->
        <v-dialog v-model="photoDialog.fullscreen" max-width="90vw">
            <v-card class="pa-0 position-relative" style="background: #000">
                <v-btn
                    icon="mdi-close"
                    size="small"
                    variant="text"
                    color="white"
                    class="position-absolute"
                    style="top: 8px; right: 8px; z-index: 2"
                    @click="photoDialog.fullscreen = false"
                />
                <v-btn
                    v-if="photoDialog.photos.length > 1"
                    icon="mdi-chevron-left"
                    size="large"
                    variant="text"
                    color="white"
                    class="position-absolute"
                    style="top: 50%; left: 4px; transform: translateY(-50%); z-index: 2"
                    @click.stop="photoDialog.fullscreenIdx = (photoDialog.fullscreenIdx - 1 + photoDialog.photos.length) % photoDialog.photos.length"
                />
                <v-btn
                    v-if="photoDialog.photos.length > 1"
                    icon="mdi-chevron-right"
                    size="large"
                    variant="text"
                    color="white"
                    class="position-absolute"
                    style="top: 50%; right: 4px; transform: translateY(-50%); z-index: 2"
                    @click.stop="photoDialog.fullscreenIdx = (photoDialog.fullscreenIdx + 1) % photoDialog.photos.length"
                />
                <v-img
                    v-if="photoDialog.photos[photoDialog.fullscreenIdx]"
                    :src="'data:image/jpeg;base64,' + photoDialog.photos[photoDialog.fullscreenIdx].image"
                    max-height="85vh"
                    contain
                />
                <div v-if="photoDialog.photos.length > 1" class="text-center pa-2" style="color: white; font-size: 0.8rem">
                    {{ photoDialog.fullscreenIdx + 1 }} / {{ photoDialog.photos.length }}
                </div>
            </v-card>
        </v-dialog>
    </v-container>
</template>

<script>
import { defineComponent } from 'vue'
import NavbarView from '@/core/components/navbar/navbar.view.vue'
import CustomerInfoCard from './cards/customer.info.card.vue'
import FakturaDetailsCard from './cards/faktura.details.card.vue'
import AdditionalInfoCard from './cards/additional.info.card.vue'
import VehicleSectionCard from './cards/vehicle.section.card.vue'
import ActionBarComponent from './components/action.bar.component.vue'
import SentStatusComponent from './components/sent.status.component.vue'
import OrderConfirmationComponent from './components/order.confirmation.component.vue'
import OrderConfirmDialog from './dialogs/order.confirm.dialog.vue'
import PostalDialogComponent from '@/core/components/postal/postal.dialog.component.vue'
import FakturaItemsTableComponent from './components/faktura.items.table.component.vue'
import EditPartDialog from './dialogs/edit.part.dialog.vue'
import CreatePartDialog from './dialogs/create.part.dialog.vue'
import SendEmailDialog from './dialogs/send.email.dialog.vue'
import SmsSendDialog from './dialogs/sms.send.dialog.vue'
import { useSmsConfig } from '@/core/composables/useSmsConfig.js'
import SilverdatImportDialog from './dialogs/silverdat.import.dialog.vue'
import GutachtenImportDialog from './dialogs/gutachten.import.dialog.vue'
import WeroniReviewDialog from './dialogs/weroni.review.dialog.vue'
import PaymentSectionCard from './cards/payment.section.card.vue'
import RecurringSectionCard from './cards/recurring.section.card.vue'
import HtmlEditorComponent from '@/core/components/html.editor.component.vue'
import InstructionsSectionCard from '@/features/lxcars/components/instructions.section.card.vue'
import MaengelSectionCard from '@/features/lxcars/components/maengel.section.card.vue'
import OrderImagesSectionCard from '@/features/lxcars/components/order-images.section.card.vue'
import MaintenanceSectionCard from '@/features/lxcars/components/maintenance.section.card.vue'
import { maintenanceMissingFields } from '@/features/lxcars/utils/maintenanceDue.js'
import SuggestPositionsDialog from '@/features/lxcars/components/suggest-positions-dialog.vue'
import AbtretungDialog from '@/features/lxcars/components/abtretung.dialog.vue'
import PhoneActionBar from '@/core/components/phone-action-bar.vue'
import { VueDraggable } from 'vue-draggable-plus'
import FollowUpDialog from '@/core/views/follow-up/components/follow-up-dialog.vue'
import HistoryDrawerComponent from './components/history.drawer.component.vue'
import axios from 'axios'
import { useI18n } from 'vue-i18n'
import SendTimeField from '@/core/components/scheduled/send-time.field.vue'
import { scheduleMessage, nightDefaultSendAt } from '@/core/composables/useScheduled.js'
import { oserpStore } from '@/core/stores/oserp.store.js'
import { fakturaStore } from '@/core/stores/faktura.store.js'
import { lxcarsStore } from '@/features/lxcars/stores/lxcars.store.js'
import { aiModelStore } from '@/core/stores/ai-model.store.js'
import { useAccounting } from './composables/useAccounting.js'
import { useItemManagement } from './composables/useItemManagement.js'
import { useVehicleSection } from './composables/useVehicleSection.js'
import { useSilverDATImport } from './composables/useSilverDATImport.js'
import { useGutachtenImport } from './composables/useGutachtenImport.js'
import { onMounted, onBeforeUnmount, ref, reactive, computed, nextTick, defineAsyncComponent, shallowRef, watch } from 'vue'
import { useRouter, useRoute } from 'vue-router'
import * as alerts from '@/core/utils/alerts.js'
import { DOCUMENT_LIST_ROUTE_NAMES, entityRoute } from '@/core/constants/routes.js'
import * as toasts from '@/core/utils/toasts.js'
import { useDiagPortals } from '@/features/lxcars/composables/useDiagPortals.js'
import { parseMonthYear, formatMonthYear } from '@/features/lxcars/utils/validation.js'

// Shop-Erweiterung: Bestell- und Lieferstatus der Rechnung, nur bei aktiver Erweiterung geladen
const PartSearchSectionCard = defineAsyncComponent(() => import('@/features/part-search/components/part-search.section.card.vue'))
const InvoiceShopStatusCard = defineAsyncComponent(() => import('@/features/shop/components/invoice-shop-status.card.vue'))

const specialDialogModules = import.meta.glob('../special/special.dialog.vue')
const SpecialDialog = specialDialogModules['../special/special.dialog.vue']
    ? defineAsyncComponent(specialDialogModules['../special/special.dialog.vue'])
    : { render: () => null }

export default defineComponent({
    name: 'FakturaView',
    components: {
        NavbarView,
        VueDraggable,
        CustomerInfoCard,
        FakturaDetailsCard,
        AdditionalInfoCard,
        VehicleSectionCard,
        ActionBarComponent,
        SentStatusComponent,
        OrderConfirmationComponent,
        OrderConfirmDialog,
        PostalDialogComponent,
        FakturaItemsTableComponent,
        EditPartDialog,
        CreatePartDialog,
        SendEmailDialog,
        SendTimeField,
        SmsSendDialog,
        SilverdatImportDialog,
        GutachtenImportDialog,
        WeroniReviewDialog,
        AbtretungDialog,
        PaymentSectionCard,
        InvoiceShopStatusCard,
        PartSearchSectionCard,
        RecurringSectionCard,
        HtmlEditorComponent,
        InstructionsSectionCard,
        MaengelSectionCard,
        OrderImagesSectionCard,
        MaintenanceSectionCard,
        SuggestPositionsDialog,
        SpecialDialog,
        PhoneActionBar,
        FollowUpDialog,
        HistoryDrawerComponent
    },
    props: {
        fakturaID: {
            type: [Number, String],
            required: false,
            default: null,
        },
    },
    setup(props) {
        const route = useRoute()
        const router = useRouter()
        const { t, locale } = useI18n()
        const oserp = oserpStore()
        const faktura = fakturaStore()
        const carsStore = oserp.isLxCars() ? lxcarsStore() : null

        // Dokumenttyp aus der Route ermitteln (kann durch Backend-Antwort überschrieben werden)
        const fakturaTypeOverride = ref(null)
        const fakturaType = computed(() => {
            if (fakturaTypeOverride.value) return fakturaTypeOverride.value
            if (route.meta && route.meta.documentType) {
                return route.meta.documentType
            }
            const pathSegments = route.path.split('/')
            const typeIndex = pathSegments.indexOf('faktura') + 1
            if (typeIndex > 0 && pathSegments[typeIndex]) {
                return pathSegments[typeIndex]
            }
            return 'invoice'
        })

        const fakturaId = ref(props.fakturaID || Number(route.params.id) || null)

        const isVendor = computed(() => {
            return ['purchase_order', 'purchase_invoice', 'request_quotation', 'purchase_delivery_order'].includes(fakturaType.value)
        })

        const hasCustomer = computed(() => {
            return !!(faktura.data?.common?.customer_id || faktura.data?.common?.vendor_id)
        })

        // Storno-Dialog
        const showStornoDialog = ref(false)

        // Basis-Refs
        const itemsTableRef = ref(null)
        const instructionsRef = ref(null)
        const maengelRef = ref(null)
        const orderImagesRef = ref(null)
        const fakturaItems = ref([])
        const paymentList = ref([])
        const customerList = ref([])
        const articleList = ref([])
        const articleLoading = ref(false)

        // Dropdown-Listen
        const deliveryAddressList = ref([])
        const billingAddressList = ref([])
        const currencyList = ref([])
        const taxZoneList = ref([])
        const languageList = ref([])
        const departmentList = ref([])
        const employeeList = ref([])
        const printerList = ref([])
        const templateList = ref([])
        const selectedTemplate = ref(null)
        const selectedPrinter = ref(null)
        const pdfLoading = ref(false)
        const paymentTermList = ref([])
        const deliveryTermList = ref([])
        const paymentAccList = ref([])
        const pendingRouteReplace = ref(null)

        // Kontaktdaten
        const contactPhone1 = ref('')
        const contactPhone2 = ref('')
        const contactEmail = ref('')
        const contactLabel = ref('')
        const customerName = ref('')
        const phoneNumbers = ref([])
        const creditLimit = ref(0)
        const customerNotes = ref('')

        /**
         * Kontaktdaten (Telefon, E-Mail, Name, Notizen, Kreditlimit) aus einem
         * Kunden-/Lieferanten-Datensatz übernehmen. Wird beim Laden, beim
         * SSE-Reload, im Neu-Modus und beim Kundenwechsel genutzt – damit die
         * Versand-Dialoge (E-Mail/WhatsApp) immer vorbelegte Daten haben.
         */
        function applyCustomerData(customer) {
            const c = customer || {}
            // E-Mail: Stammfeld, sonst erste Adresse aus customer_ext.emails (JSONB-Array)
            let emails = c.emails
            if (typeof emails === 'string') {
                try { emails = JSON.parse(emails) } catch { emails = [] }
            }
            const firstExtEmail = Array.isArray(emails)
                ? (emails.find(e => typeof e === 'string' && e.trim()) || '')
                : ''
            contactEmail.value = (c.email || '').trim() || firstExtEmail.trim()
            contactPhone1.value = c.phone || ''
            contactPhone2.value = c.fax || ''
            contactLabel.value = c.contact || ''
            customerName.value = c.name || ''
            const pn = c.phone_numbers
            let parsed = []
            if (typeof pn === 'string') {
                try { parsed = JSON.parse(pn) } catch { parsed = [] }
            } else if (Array.isArray(pn)) {
                parsed = pn
            }
            phoneNumbers.value = parsed
            customerNotes.value = c.notes || ''
            creditLimit.value = c.creditlimit || 0
        }

        // Kompaktansicht (gespeichert in employee_config_oserp)
        const rawCompact = oserp.getConfigValue('faktura_compact_view', false)
        const compactView = ref(rawCompact === true || rawCompact === 'true' || rawCompact === 't' || rawCompact === '1')

        watch(compactView, (val) => {
            oserp.setConfigValue('faktura_compact_view', val)
        })

        const compactDocNumber = computed(() => {
            const c = faktura.data?.common
            if (!c) return ''
            switch (fakturaType.value) {
                case 'invoice': case 'purchase_invoice': return c.invnumber
                case 'order': case 'purchase_order': return c.ordnumber
                case 'quotation': case 'request_quotation': return c.quonumber
                case 'delivery_order': case 'purchase_delivery_order': return c.donumber
                default: return c.invnumber
            }
        })

        const compactTransdate = computed(() => {
            const d = faktura.data?.common?.transdate
            if (!d) return ''
            const parts = d.split('-')
            if (parts.length === 3) return `${parts[2]}.${parts[1]}.${parts[0]}`
            return d
        })

        const compactEmployeeName = computed(() => {
            const empId = faktura.data?.common?.employee_id
            if (!empId) return ''
            const emp = employeeList.value.find(e => e.id === empId)
            return emp?.name || ''
        })

        function switchToWhatsAppTabFromFaktura(phone) {
            const cvId = isVendor.value
                ? faktura.data?.common?.vendor_id
                : faktura.data?.common?.customer_id
            if (!cvId) return
            const routeName = isVendor.value ? 'change-vendor' : 'change-customer'
            router.push({
                name: routeName,
                params: { id: cvId },
                query: { tab: 'whatsapp', whatsappPhone: phone }
            })
        }

        // ===== Composables =====

        const accounting = useAccounting({
            fakturaItems, faktura, fakturaType, paymentList, oserp, currencyList
        })

        const vehicle = carsStore ? useVehicleSection({
            carsStore, fakturaId, fakturaType, t
        }) : null

        // Fahrzeug-Dropdown fokussieren bei mehreren Fahrzeugen nach Kundenwechsel
        const vehicleSectionRef = ref(null)
        if (vehicle) {
            watch(() => vehicle.shouldFocusCar.value, (shouldFocus) => {
                if (shouldFocus) {
                    vehicle.shouldFocusCar.value = false
                    nextTick(() => {
                        vehicleSectionRef.value?.focusCarSelect()
                    })
                }
            })
        }

        /**
         * Alle Telefonnummern des Kunden in einer Liste: Stammnummer (customer.phone,
         * mit Ansprechpartner als Beschriftung) + Zusatznummern aus customer_ext.
         * Bei aktivem LxCars und gewähltem Fahrzeug gilt die am Fahrzeug gespeicherte
         * Reihenfolge (cars_lxcars.phone_order); die erste Nummer ist die primäre.
         * Nummern, die dort nicht vorkommen, hängen sich in Stammreihenfolge hinten an.
         * Setter = Drag & Drop: neue Reihenfolge am Fahrzeug speichern.
         */
        const phoneEntries = computed({
            get() {
                const list = []
                const seen = new Set()
                const add = (number, label, main) => {
                    const num = String(number || '').trim()
                    if (!num || seen.has(num)) return
                    seen.add(num)
                    list.push({ number: num, label: label || '', main })
                }
                add(contactPhone1.value, contactLabel.value, true)
                for (const e of phoneNumbers.value) add(e?.number, e?.label, false)
                const order = vehicle?.phoneOrder?.value || []
                if (order.length) {
                    const pos = n => { const i = order.indexOf(n); return i < 0 ? order.length : i }
                    list.sort((a, b) => pos(a.number) - pos(b.number))
                }
                return list
            },
            set(entries) {
                vehicle?.savePhoneOrder((entries || []).map(e => e.number))
            }
        })

        // Verschieben nur sinnvoll, wenn die Reihenfolge an einem Fahrzeug gespeichert werden kann
        const phoneDragEnabled = computed(() =>
            !!vehicle && !!vehicle.selectedCarId.value && phoneEntries.value.length > 1
        )

        // SilverDAT Import (nur bei aktivem LxCars)
        const silverdatImport = carsStore ? useSilverDATImport({ t }) : null

        // Gutachten-Import (nur bei aktivem LxCars): fremde Gutachten als PDF/Foto per KI
        const gutachtenImport = carsStore ? useGutachtenImport({ t }) : null

        const specialDialogVisible = ref(false)
        const wallDisplayEnabled = computed(() => {
            const val = oserp.getClientDefaultValue('wall_display_enabled', false)
            return val === true || val === 'true' || val === 't' || val === '1'
        })

        const shopEnabled = computed(() => oserp.isExtensionEnabled('shop'))

        const dhlEnabled = computed(() => {
            const val = oserp.getClientDefaultValue('dhl_enabled', false)
            return val === true || val === 'true' || val === 't' || val === '1'
        })

        const mechanicModeEnabled = computed(() => {
            if (!oserp.isLxCars()) return false
            const val = oserp.getClientDefaultValue('lxcars_mechanic_mode', false)
            return val === true || val === 'true' || val === 't' || val === '1'
        })

        const wartungEnabled = computed(() => {
            if (!oserp.isLxCars()) return false
            const val = oserp.getClientDefaultValue('lxcars_wartung_enabled', true)
            if (val === null || val === undefined || val === '') return true
            return val === true || val === 'true' || val === 't' || val === '1'
        })

        // Config-Schalter "Rechnung bei ungefülltem Auftrag": Rechnung darf auch ohne
        // km-Stand, Mechaniker und Ist-Zeit der Arbeitsanweisungen erstellt werden
        const invoiceIncompleteOrderAllowed = computed(() => {
            if (!oserp.isLxCars()) return false
            const val = oserp.getClientDefaultValue('lxcars_invoice_incomplete_order', false)
            return val === true || val === 'true' || val === 't' || val === '1'
        })

        // Ersatzteil-Bestellstatus pro Position
        const partsRequestsList = ref([])

        async function loadPartsRequests() {
            if (!carsStore || !fakturaId.value || fakturaType.value !== 'order') return
            try {
                partsRequestsList.value = await carsStore.getPartsRequestsByOrder(fakturaId.value)
            } catch { partsRequestsList.value = [] }
        }

        // ── Online-Teilesuche ──
        const partSearchVisible = computed(() =>
            oserp.isPartSearchEnabled() && fakturaType.value === 'order' && !isVendor.value && !!faktura.data && oserp.checkPermission('sales_order_edit'))

        /** Gefundenes Teil wie einen ausgewählten Artikel in die letzte leere Zeile setzen */
        async function onPartSearchTake(article, placed) {
            const list = fakturaItems.value
            const last = list[list.length - 1]
            if (!last || last.id || last.parts_id || last.description) list.push(items.createEmptyItem())
            // Position merken: nach dem Speichern trägt sie ihre id
            const item = list[list.length - 1]
            await items.onArticleSelect(item, list.length - 1, article)
            // Ohne gespeicherte Position (onArticleSelect hat den Fehler schon gemeldet) gibt es nichts zu bestellen
            await placed?.(item.id && fakturaId.value ? { oe_id: fakturaId.value, orderitem_id: item.id } : null)
        }

        async function onRequestPart(item) {
            if (!fakturaId.value || !item.id) return
            try {
                await carsStore.requestPartsForItem(fakturaId.value, item.id)
                loadPartsRequests()
                window.dispatchEvent(new CustomEvent('parts-requests-changed'))
            } catch (e) {
                console.error('Error requesting part:', e)
            }
        }

        async function onOrderPart(item, vendor) {
            const req = partsRequestsList.value.find(r => r.orderitem_id === item.id)
            if (!req) return
            try {
                await carsStore.markPartsRequestOrdered(req.id, vendor.id)
                loadPartsRequests()
                window.dispatchEvent(new CustomEvent('parts-requests-changed'))
            } catch (e) {
                console.error('Error ordering part:', e)
            }
        }

        async function onRevertPart(item) {
            const req = partsRequestsList.value.find(r => r.orderitem_id === item.id)
            if (!req) return
            try {
                await carsStore.revertPartsRequestToPending(req.id)
                loadPartsRequests()
                window.dispatchEvent(new CustomEvent('parts-requests-changed'))
            } catch (e) {
                console.error('Error reverting part:', e)
            }
        }

        async function onDeletePart(item) {
            const req = partsRequestsList.value.find(r => r.orderitem_id === item.id)
            if (!req) return
            try {
                await carsStore.deletePartsRequest(req.id)
                loadPartsRequests()
                window.dispatchEvent(new CustomEvent('parts-requests-changed'))
            } catch (e) {
                console.error('Error deleting part:', e)
            }
        }

        // Foto-Dialog (Multi-Foto)
        const photoDialog = ref({
            show: false,
            fullscreen: false,
            fullscreenIdx: 0,
            requestId: null,
            photos: [],
            uploading: false,
            uploadKey: 0
        })

        async function onPhotoPart(item) {
            const req = partsRequestsList.value.find(r => r.orderitem_id === item.id)
            if (!req) return
            photoDialog.value = { show: true, fullscreen: false, fullscreenIdx: 0, requestId: req.id, photos: [], uploading: false, uploadKey: 0 }
            // Vorhandene Fotos laden
            if (req.photo) {
                try {
                    const result = await carsStore.getPartsRequestPhoto(req.id)
                    photoDialog.value.photos = result.photos || []
                } catch { /* keine Fotos vorhanden */ }
            }
        }

        function closePhotoDialog() {
            photoDialog.value.show = false
            photoDialog.value.fullscreen = false
        }

        function openFullscreen(idx) {
            photoDialog.value.fullscreenIdx = idx
            photoDialog.value.fullscreen = true
        }

        async function onPhotoFileSelected(files) {
            const file = Array.isArray(files) ? files[0] : files
            if (!file || !photoDialog.value.requestId) return
            photoDialog.value.uploading = true
            try {
                const base64 = await fileToBase64(file)
                const result = await carsStore.savePartsRequestPhoto(photoDialog.value.requestId, base64)
                // Fotos neu laden um aktuelle Base64-Daten zu bekommen
                const loaded = await carsStore.getPartsRequestPhoto(photoDialog.value.requestId)
                photoDialog.value.photos = loaded.photos || []
                photoDialog.value.uploadKey++ // v-file-input zurücksetzen
                loadPartsRequests()
            } catch (e) {
                console.error('Error uploading photo:', e)
            } finally {
                photoDialog.value.uploading = false
            }
        }

        async function deletePhoto(path) {
            if (!photoDialog.value.requestId) return
            try {
                await carsStore.deletePartsRequestPhoto(photoDialog.value.requestId, path)
                photoDialog.value.photos = photoDialog.value.photos.filter(p => p.path !== path)
                loadPartsRequests()
            } catch (e) {
                console.error('Error deleting photo:', e)
            }
        }

        function fileToBase64(file) {
            return new Promise((resolve, reject) => {
                const reader = new FileReader()
                reader.onload = () => resolve(reader.result)
                reader.onerror = reject
                reader.readAsDataURL(file)
            })
        }

        const recentVendorsList = ref([])

        async function loadRecentVendors() {
            if (!carsStore || fakturaType.value !== 'order') return
            try {
                recentVendorsList.value = await carsStore.getRecentVendors()
            } catch { recentVendorsList.value = [] }
        }

        const showSpecialButton = computed(() => {
            if (fakturaType.value !== 'order') return false
            if (!oserp.isLxCars()) return false
            if (!vehicle?.selectedCarId?.value) return false
            return (oserp.session.auth_groups || []).some(g => g.name === 'Special')
        })

        function openSpecialDialog() {
            specialDialogVisible.value = true
        }

        // saveAllItems braucht accounting — wird als Funktion definiert bevor useItemManagement aufgerufen wird
        async function saveAllItems(updatePayments = false) {
            try {
                accounting.flushCalculation()
                const accTransEntries = accounting.calculateAccTransEntries()
                // paymentEntries nur berechnen und übergeben wenn PaymentSectionCard
                // explizit speichert — sonst würde ein Item-Save alle Zahlungen löschen
                const paymentEntries = updatePayments ? accounting.calculatePaymentEntries() : null
                await faktura.updateFakturaItems(
                    fakturaId.value,
                    fakturaItems.value,
                    fakturaType.value,
                    accTransEntries,
                    paymentEntries,
                    faktura.data.common?.netamount || 0,
                    faktura.data.common?.amount || 0
                )
            } catch (e) {
                console.error('Fehler beim Speichern der Positionen:', e)
                alerts.error(t('FakturaView.faktura.itemUpdateError'))
            }
        }

        const items = useItemManagement({
            fakturaItems, fakturaId, fakturaType, faktura, itemsTableRef,
            calculateItemTotal: accounting.calculateItemTotal,
            calculateTotals: accounting.calculateTotals,
            saveAllItems, ensureFakturaExists, flushRouteReplace,
            t, router,
            suppressSSEReload() { suppressSSEReloadUntil = Date.now() + 2000 }
        })

        // ===== Lifecycle =====

        const routeNameMap = {
            order: 'faktura-order-view',
            purchase_order: 'faktura-order-view',
            quotation: 'faktura-quotation-view',
            request_quotation: 'faktura-quotation-view',
            invoice: 'faktura-invoice-view',
            purchase_invoice: 'faktura-invoice-view',
            delivery_order: 'faktura-delivery-order-view',
            purchase_delivery_order: 'faktura-delivery-order-view',
            credit_note: 'faktura-credit-note-view',
            invoice_storno: 'faktura-invoice-view'
        }

        /**
         * Stellt sicher, dass ein Faktura-Dokument in der DB existiert.
         * Wird beim Erstellen der ersten Position aufgerufen.
         * Das Backend bestimmt den effektiven Dokumenttyp anhand von cvSrc
         * (z.B. order + Vendor → purchase_order, invoice + Vendor → purchase_invoice).
         */
        async function ensureFakturaExists() {
            if (fakturaId.value) return

            // Im Beleg gewählter Kunde/Lieferant hat Vorrang vor dem Hintergrund-Kunden
            const common = faktura.data?.common || {}
            const cvProfile = oserp.customer_vendor?.profile || {}
            let cvId = cvProfile.id || null
            let cvSrc = cvProfile.src || null
            if (common.vendor_id) {
                cvId = common.vendor_id
                cvSrc = 'V'
            } else if (common.customer_id) {
                cvId = common.customer_id
                cvSrc = 'C'
            }
            const result = await faktura.createFaktura(fakturaType.value, cvId, cvSrc)
            fakturaId.value = result.id
            faktura.data.common.id = result.id

            // Dokumentnummer in den lokalen Daten setzen
            if (result.docNumber) {
                const effectiveType = result.fakturaType || fakturaType.value
                const numberField = { invoice: 'invnumber', purchase_invoice: 'invnumber', quotation: 'quonumber', request_quotation: 'quonumber', delivery_order: 'donumber', purchase_delivery_order: 'donumber' }[effectiveType] || 'ordnumber'
                faktura.data.common[numberField] = result.docNumber
            }
            // Neuer Verkaufsauftrag startet als Auftragseingang (createFakturaCore) —
            // damit erscheint die Bestätigung sofort, ohne die Maske neu zu laden
            if (result.fakturaType === 'order' || (!result.fakturaType && fakturaType.value === 'order' && cvSrc !== 'V')) {
                faktura.data.common.record_type = 'sales_order_intake'
            }

            // lxcars: Fahrzeug verknüpfen – aus Query-Parameter c_id oder im Neu-Modus bereits gewählt/angelegt
            const queryCId = route.query.c_id ? parseInt(route.query.c_id) : null
            const pendingCId = queryCId || vehicle?.selectedCarId?.value || null
            if (pendingCId && carsStore) {
                const linkFn = fakturaType.value === 'invoice'
                    ? carsStore.linkCarToInvoice
                    : carsStore.linkCarToFaktura
                await linkFn(result.id, pendingCId).catch(() => {})
                // Fahrzeugdaten nachladen damit oe_ext-Felder befüllt werden
                if (vehicle) {
                    const customerId = faktura.data?.common?.customer_id || faktura.data?.common?.vendor_id
                    vehicle.loadVehicleData(customerId)
                }
            }

            // Effektiven Dokumenttyp vom Backend übernehmen (z.B. 'purchase_order')
            if (result.fakturaType && result.fakturaType !== fakturaType.value) {
                fakturaTypeOverride.value = result.fakturaType
            }

            // URL-Aktualisierung zurückstellen: erst nach dem ersten Item-Speichern durchführen,
            // damit die neue Position sichtbar ist wenn die Komponente neu mountet.
            const targetRoute = routeNameMap[fakturaType.value]
            if (targetRoute) {
                pendingRouteReplace.value = { name: targetRoute, params: { id: result.id } }
            }
        }

        async function flushRouteReplace() {
            if (!pendingRouteReplace.value) return
            const pending = pendingRouteReplace.value
            pendingRouteReplace.value = null
            // URL per history.replaceState aktualisieren statt router.replace(),
            // damit kein Remount der Komponente ausgelöst wird (der den Fokus stiehlt).
            const resolved = router.resolve(pending)
            window.history.replaceState(history.state, '', resolved.href)
        }

        async function ensureOrderAndGetId() {
            await ensureFakturaExists()
            flushRouteReplace()
            return fakturaId.value
        }

        // ===== Focus: Von Anweisungen zur neuen Position springen =====

        function focusNewPosition() {
            nextTick(() => {
                if (itemsTableRef.value) {
                    itemsTableRef.value.focusArticleField(fakturaItems.value.length - 1)
                }
            })
        }

        // ===== SSE: Echtzeit-Aktualisierung =====

        let sseSource = null
        let sseReloadPending = false
        let suppressSSEReloadUntil = 0

        async function reloadFakturaData() {
            if (!fakturaId.value || sseReloadPending) return
            if (Date.now() < suppressSSEReloadUntil) return
            sseReloadPending = true
            try {
                const lastChangeBefore = faktura.data?.last_change?.itime || null
                await faktura.fetchFakturaData(fakturaId.value, fakturaType.value)
                if (!faktura.data) return

                // Jemand anderes hat den offenen Beleg geändert: sagen, wer (Belegchronik)
                const lc = faktura.data.last_change
                const myId = oserp.session?.logged_in_employee?.id
                if (lc?.itime && lc.itime !== lastChangeBefore && lc.employee_id && lc.employee_id !== myId) {
                    toasts.info(t('FakturaView.history.changedBy', { name: lc.employee_name || '' }))
                }

                fakturaItems.value = (faktura.data.positions || []).map(item => {
                    let buchungsziel = item.buchungsziel
                    if (typeof buchungsziel === 'string') {
                        try { buchungsziel = JSON.parse(buchungsziel) }
                        catch { buchungsziel = null }
                    }
                    return { ...item, buchungsziel, localArticleList: [], localArticleLoading: false }
                })

                // Leere Zeile am Ende sicherstellen
                const lastItem = fakturaItems.value[fakturaItems.value.length - 1]
                if (!lastItem || lastItem.parts_id) {
                    fakturaItems.value.push(items.createEmptyItem())
                }

                applyCustomerData(faktura.data.customer)
                deliveryAddressList.value = faktura.data.shiptos || []
                billingAddressList.value = faktura.data.billing_addresses || []

                if (fakturaType.value === 'invoice') {
                    const defaultChartId = paymentAccList.value.length > 0 ? paymentAccList.value[0].id : null
                    paymentList.value = faktura.data.payment ? faktura.data.payment.map(p => ({
                        ...p, chart_id: p.chart_id || defaultChartId
                    })) : []
                }

                accounting.calculateTotals()
            } catch (e) {
                console.error('SSE reload error:', e)
            } finally {
                sseReloadPending = false
            }
        }

        function connectSSE() {
            sseSource = new EventSource('/sse/events')
            sseSource.onmessage = (event) => {
                try {
                    const data = JSON.parse(event.data)
                    // Kunde/Lieferant des offenen Belegs in einem anderen Fenster geaendert:
                    // Stammdaten (E-Mail, CC, BCC, Telefon, Notizen) neu laden
                    if (data.table === 'customer' || data.table === 'vendor') {
                        if (Number(data.id) === Number(faktura.data?.customer?.id)) reloadFakturaData()
                        return
                    }
                    // Nur Ereignisse der eigenen Haupttabelle: oe- und ar-IDs stammen aus
                    // verschiedenen Sequenzen und können gleich sein
                    const sseTables = {
                        oe: ['oe', 'orderitems', 'oe_instructions_lxcars', 'oe_defects', 'oe_parts_requests_lxcars', 'oe_ext', 'oe_images_lxcars'],
                        ar: ['ar', 'invoice', 'ar_defects']
                    }[recordTable.value] || []
                    if (!sseTables.includes(data.table)) return
                    if (Number(data.id) !== Number(fakturaId.value)) return
                    if (data.table === 'oe_instructions_lxcars') {
                        instructionsRef.value?.loadInstructions()
                    } else if (data.table === 'oe_ext') {
                        // Reparaturzeit gemessen (letzte Anweisung abgehakt) → Fahrzeugkarte nachladen
                        vehicle?.loadVehicleData(null)
                    } else if (data.table === 'oe_defects' || data.table === 'ar_defects') {
                        maengelRef.value?.loadMaengel()
                    } else if (data.table === 'oe_parts_requests_lxcars') {
                        loadPartsRequests()
                    } else if (data.table === 'oe_images_lxcars') {
                        orderImagesRef.value?.loadImages()
                    } else {
                        reloadFakturaData()
                    }
                } catch { /* kein Faktura-Event */ }
            }
            sseSource.onerror = () => { /* reconnect ist automatisch */ }
        }

        onBeforeUnmount(() => {
            if (sseSource) {
                sseSource.close()
                sseSource = null
            }
            stopTerminalPolling()
        })

        // ===== SumUp-Kartenterminal =====
        //
        // Ablauf: Betrag an den gekoppelten Reader senden -> Ergebnis per Polling
        // abfragen -> bei Erfolg Kartenzahlung am Beleg vermerken (keine Buchung,
        // die kommt mit der SumUp-Auszahlung im Banking) -> Rechnung automatisch
        // mehrfach drucken (Anzahl aus der Konfiguration).
        // Ohne aktiviertes SumUp (sumup_enabled) passiert hier nichts.
        const sumupEnabled = computed(() => {
            const en = oserp.getClientDefaultValue('sumup_enabled', null)
            return en === true || en === 'true' || en === 't' || en === '1' || en === 1
        })
        // Auto-Senden beim Erzeugen einer Rechnung aus Angebot/Auftrag (Standard: ein)
        const sumupAutoSend = computed(() => {
            const v = oserp.getClientDefaultValue('sumup_auto_send', null)
            if (v === null || v === undefined) return true
            return v === true || v === 'true' || v === 't' || v === '1' || v === 1
        })

        const terminal = reactive({
            status: 'idle',          // idle | sending | waiting | success | failed | cancelled | timeout
            amount: 0,
            readerState: '',
            message: '',
            clientTransactionId: null
        })

        // Erfolgreiche Kartenzahlungen dieser Rechnung (sumup_checkouts). Sie werden
        // bewusst NICHT sofort gebucht: die Zahlung wird erst mit der SumUp-Auszahlung
        // im Banking gegen die Rechnung gebucht (ohne Verrechnungskonto). Hier dienen
        // sie der Anzeige und verhindern, dass der Betrag erneut ans Terminal geht.
        const cardPayments = computed(() => faktura.data?.card_payments || [])
        const cardPaidTotal = computed(() => cardPayments.value.reduce((sum, p) => sum + Math.abs(Number(p.amount) || 0), 0))

        const TERMINAL_POLL_MS = 2500
        const TERMINAL_TIMEOUT_MS = 4 * 60 * 1000
        let terminalPollTimer = null
        let terminalPollStarted = 0

        function stopTerminalPolling() {
            if (terminalPollTimer) {
                clearTimeout(terminalPollTimer)
                terminalPollTimer = null
            }
        }

        /**
         * Sendet einen Betrag an das Terminal und startet die Ergebnisabfrage.
         * Das Backend gleicht offene Checkouts dieser Rechnung vorher mit SumUp
         * ab: ein inzwischen bezahlter wird übernommen statt erneut kassiert
         * (already_paid), ein noch laufender am Terminal abgebrochen.
         *
         * @param {number} amount Bruttobetrag, der am Terminal kassiert werden soll
         */
        async function sendToTerminal(amount) {
            if (!sumupEnabled.value || fakturaType.value !== 'invoice' || !fakturaId.value) return
            if (!(amount > 0)) return

            stopTerminalPolling()
            terminal.status = 'sending'
            terminal.amount = amount
            terminal.readerState = ''
            terminal.message = ''
            terminal.clientTransactionId = null

            try {
                toasts.info(t('FakturaView.faktura.terminalSending', { amount: amount.toFixed(2) }))
                const res = await faktura.sendSumupCheckout(amount, {
                    fakturaID: fakturaId.value,
                    description: faktura.data?.common?.invnumber || '',
                    employeeId: oserp.session?.logged_in_employee?.id || null
                })
                if (res?.already_paid) {
                    // Zahlung war schon durch (Seite neu geladen, zweiter Reiter):
                    // übernehmen und drucken wie nach einer frischen Zahlung
                    const paid = (res.new_payments || []).reduce((sum, p) => sum + Math.abs(Number(p.amount) || 0), 0)
                    if (faktura.data) {
                        faktura.data.card_payments = res.card_payments || []
                        faktura.data.card_unresolved = 0
                    }
                    toasts.info(t('FakturaView.faktura.terminal.alreadyPaid', { amount: paid.toFixed(2) }))
                    await onTerminalPaid({ amount: paid, status: 'successful' }, false)
                    return
                }
                terminal.clientTransactionId = res?.client_transaction_id || null
                terminal.status = 'waiting'
                toasts.success(t('FakturaView.faktura.terminalSent'))
                if (terminal.clientTransactionId) {
                    terminalPollStarted = Date.now()
                    terminalPollTimer = setTimeout(pollTerminalStatus, TERMINAL_POLL_MS)
                }
            } catch (e) {
                terminal.status = 'failed'
                terminal.message = e.message || ''
                toasts.error(t('FakturaView.faktura.terminalError', { msg: e.message || '' }))
            }
        }

        /**
         * Fragt das Zahlungsergebnis ab, bis SumUp ein Endergebnis liefert
         * oder die Wartezeit abgelaufen ist.
         */
        async function pollTerminalStatus() {
            terminalPollTimer = null
            if (terminal.status !== 'waiting' || !terminal.clientTransactionId) return

            try {
                const res = await faktura.getSumupCheckoutStatus(terminal.clientTransactionId)
                if (terminal.status !== 'waiting') return // zwischenzeitlich abgebrochen

                if (res.status === 'successful') {
                    await onTerminalPaid(res)
                    return
                }
                if (res.status === 'failed' || res.status === 'cancelled') {
                    terminal.status = res.status
                    toasts.warning(t('FakturaView.faktura.terminal.' + res.status))
                    return
                }
                terminal.readerState = res.reader_state || ''
            } catch (e) {
                // Vorübergehender Fehler (Netz, SumUp): weiter versuchen
                console.warn('SumUp-Status:', e.message)
            }

            if (Date.now() - terminalPollStarted > TERMINAL_TIMEOUT_MS) {
                terminal.status = 'timeout'
                toasts.warning(t('FakturaView.faktura.terminal.timeout'))
                return
            }
            terminalPollTimer = setTimeout(pollTerminalStatus, TERMINAL_POLL_MS)
        }

        /**
         * Erfolgreiche Kartenzahlung: am Beleg vermerken (sumup_checkouts hat das
         * Backend bereits geschrieben) und die Rechnung automatisch drucken.
         * Keine Zahlungsbuchung — die kommt mit der SumUp-Auszahlung im Banking.
         *
         * @param {Object}  res       Ergebnis aus getSumupCheckoutStatus()
         * @param {boolean} addToList Zahlung in card_payments eintragen (false, wenn
         *                            das Backend die Liste bereits geliefert hat)
         */
        async function onTerminalPaid(res, addToList = true) {
            const amount = Math.round(((res.amount > 0 ? res.amount : terminal.amount) || 0) * 100) / 100
            terminal.amount = amount
            terminal.status = 'success'

            if (faktura.data && addToList) {
                faktura.data.card_payments = [...cardPayments.value, {
                    id: null,
                    amount,
                    currency: res.currency || 'EUR',
                    transaction_code: res.transaction_code || '',
                    card_type: res.card_type || '',
                    itime: new Date().toISOString()
                }]
            }
            toasts.success(t('FakturaView.faktura.terminal.paid', { amount: amount.toFixed(2) }))

            const copies = Math.max(0, parseInt(oserp.getClientDefaultValue('sumup_print_copies', 2), 10) || 0)
            if (copies > 0) {
                // Noch kein Drucker gewählt, aber nur einer verfügbar: diesen nehmen,
                // damit der Druck nach der Kartenzahlung nicht an der Auswahl scheitert
                if (!selectedPrinter.value && printerList.value.length === 1) {
                    selectPrinter(printerList.value[0])
                }
                await printFaktura(copies)
            }
        }

        /**
         * Laufenden Checkout am Terminal abbrechen.
         */
        async function cancelTerminal() {
            stopTerminalPolling()
            const ctid = terminal.clientTransactionId
            terminal.status = 'cancelled'
            if (!ctid) return
            try {
                await faktura.terminateSumupCheckout(ctid)
            } catch (e) {
                toasts.error(t('FakturaView.faktura.terminalError', { msg: e.message || '' }))
            }
        }

        /**
         * Rechnung ist vollständig bezahlt: der Terminal-Knopf druckt den
         * Zahlungsbeleg (Rechnung mit Kartenvermerk und Kundenbeleg) noch einmal.
         */
        async function onTerminalReprint() {
            toasts.success(t('FakturaView.faktura.terminal.fullyPaid'))
            await printFaktura(1)
        }

        /**
         * Offene Checkouts dieser Rechnung mit SumUp abgleichen (Abfrage im
         * Browser abgebrochen, Seite verlassen, lokal storniert). Eine dabei
         * erkannte Zahlung wird übernommen und gemeldet, nicht gedruckt — der
         * Beleg kommt über den Knopf „Zahlungsbeleg erneut drucken".
         */
        async function syncCardPayments() {
            if (!sumupEnabled.value || fakturaType.value !== 'invoice' || !fakturaId.value) return
            if (!(Number(faktura.data?.card_unresolved) > 0)) return
            try {
                const res = await faktura.syncSumupCheckouts(fakturaId.value)
                if (faktura.data) {
                    faktura.data.card_payments = res.card_payments || []
                    faktura.data.card_unresolved = 0
                }
                for (const p of res.new_payments || []) {
                    toasts.info(t('FakturaView.faktura.terminal.synced', { amount: Math.abs(Number(p.amount) || 0).toFixed(2) }))
                }
            } catch (e) {
                console.warn('SumUp-Abgleich:', e.message)
            }
        }

        /**
         * Auto-Senden: Wurde die Rechnung gerade aus Angebot/Auftrag erzeugt
         * (Query-Flag converted=1 aus convertAndNavigate), geht der offene Betrag
         * sofort ans Terminal — sofern SumUp und das Auto-Senden aktiv sind und
         * noch etwas offen ist. Das Flag wird aus der URL entfernt, damit ein
         * Neuladen den Betrag nicht erneut sendet.
         */
        async function maybeSendInvoiceToTerminal() {
            if (route.query.converted !== '1') return
            const url = new URL(window.location.href)
            url.searchParams.delete('converted')
            window.history.replaceState(history.state, '', url.pathname + url.search + url.hash)

            if (fakturaType.value !== 'invoice' || !fakturaId.value) return
            if (!sumupEnabled.value || !sumupAutoSend.value) return

            // Bruttobetrag sofort berechnen (Debounce umgehen) und offenen Rest ermitteln
            accounting.flushCalculation()
            const gross = accounting.calculatedGrossAmount.value || 0
            const paid = (paymentList.value || []).reduce((sum, p) => sum + Math.abs(p.amount || 0), 0)
            const remaining = Math.round((gross - paid - cardPaidTotal.value) * 100) / 100
            if (remaining <= 0) return // bereits bezahlt bzw. am Terminal kassiert

            await sendToTerminal(remaining)
        }

        onMounted(async () => {
            try {
                if (!fakturaId.value) {
                    // Neu-Modus: Leeren Zustand initialisieren
                    const defaults = oserp.session.company_config?.defaults || {}
                    const cvProfile = oserp.customer_vendor?.profile || {}
                    const isCustomer = cvProfile.src === 'C' || !cvProfile.src
                    faktura.data = {
                        common: {
                            id: null,
                            transdate: new Date().toISOString().split('T')[0],
                            taxzone_id: cvProfile.taxzone_id || defaults.taxzone_id || 4,
                            currency_id: cvProfile.currency_id || defaults.currency_id || 1,
                            customer_id: isCustomer ? (cvProfile.id || null) : null,
                            vendor_id: !isCustomer ? (cvProfile.id || null) : null,
                            taxincluded: !!cvProfile.taxincluded_checked,
                            closed: false
                        },
                        customer: cvProfile.id ? cvProfile : {},
                        positions: [],
                        shiptos: [],
                        billing_addresses: [],
                        payment: [],
                        customers: cvProfile.id && cvProfile.name
                            ? [{ id: cvProfile.id, name: cvProfile.name }]
                            : []
                    }
                    customerList.value = faktura.data.customers || []
                    loadDropdownLists()
                    // Telefon/E-Mail des vorbelegten Kunden sofort übernehmen –
                    // ein neuer Beleg lädt sonst nie Kontaktdaten (kein Remount nach Anlage)
                    if (cvProfile.id) applyCustomerData(cvProfile)
                    fakturaItems.value.push(items.createEmptyItem())

                    // lxcars: Fahrzeuge des Kunden laden bzw. vorauswählen
                    const queryCId = route.query.c_id ? parseInt(route.query.c_id) : null
                    const customerId = faktura.data.common.customer_id || faktura.data.common.vendor_id
                    if (vehicle && customerId && (fakturaType.value === 'order' || fakturaType.value === 'quotation' || fakturaType.value === 'invoice')) {
                        if (queryCId) {
                            vehicle.preselectCar(customerId, queryCId)
                        } else {
                            vehicle.loadVehicleData(customerId)
                        }
                    }

                    // Fokus: Bei LxCars-Aufträgen ins Instruction-Feld, sonst ins Artikel-Feld
                    nextTick(() => {
                        setTimeout(() => {
                            if (vehicle && fakturaType.value === 'order' && instructionsRef.value) {
                                instructionsRef.value.focusInput()
                            } else if (itemsTableRef.value) {
                                itemsTableRef.value.focusArticleField(0)
                            }
                        }, 300)
                    })

                    return
                }

                // getTemplateList parallel zu getFakturaData starten
                // Beleg der vorigen Ansicht verwerfen (Store überlebt den Wechsel): sonst
                // zeigen die Karten bis zur Antwort fremde Daten mit dem neuen Routentyp
                faktura.data = false

                const templatePromise = faktura.getTemplateList().catch(() => null)

                // LxCars: alle Initialdaten in einem Call vorladen (nur wenn aktiv).
                // customer_id = 0 → Backend leitet sie selbst aus der Faktura ab.
                // Vorab mit dem Routentyp gestartet; passt die echte Belegart nicht, wird es verworfen.
                const lxCarsTypes = ['order', 'quotation', 'invoice']
                const lxCarsPromise = (vehicle && carsStore && lxCarsTypes.includes(fakturaType.value))
                    ? carsStore.loadLxCarsFakturaInit(fakturaId.value, 0, fakturaType.value).catch(() => null)
                    : Promise.resolve(null)

                await faktura.fetchFakturaData(fakturaId.value, fakturaType.value)

                // Belegart aus dem Datensatz übernehmen (Bestellung über die Auftragsroute,
                // Gutschrift über die Rechnungsroute …), BEVOR typabhängige Teile laufen
                const effectiveType = faktura.data?.fakturaType
                if (effectiveType && effectiveType !== fakturaType.value) fakturaTypeOverride.value = effectiveType
                const needsLxCars = !!vehicle && lxCarsTypes.includes(fakturaType.value)

                if (faktura.data) {
                    fakturaItems.value = (faktura.data.positions || []).map(item => {
                        let buchungsziel = item.buchungsziel
                        if (typeof buchungsziel === 'string') {
                            try { buchungsziel = JSON.parse(buchungsziel) }
                            catch (e) { buchungsziel = null }
                        }
                        return {
                            ...item,
                            buchungsziel,
                            localArticleList: [],
                            localArticleLoading: false
                        }
                    })

                    customerList.value = faktura.data.customers || []
                    await loadDropdownLists()

                    // Hintergrund-Kunde/-Lieferant auf das Dokument synchronisieren
                    const cvId = isVendor.value
                        ? faktura.data.common?.vendor_id
                        : faktura.data.common?.customer_id
                    if (cvId) {
                        oserp.fetchCustomerOrVendor(cvId, isVendor.value ? 'V' : 'C').catch(() => {})
                    }

                    if (fakturaItems.value.length > 0) {
                        const lastItem = fakturaItems.value[fakturaItems.value.length - 1]
                        if (lastItem.parts_id) {
                            fakturaItems.value.push(items.createEmptyItem())
                        }
                    } else {
                        fakturaItems.value.push(items.createEmptyItem())
                    }

                    nextTick(() => {
                        setTimeout(() => {
                            if (itemsTableRef.value) {
                                itemsTableRef.value.focusArticleField(fakturaItems.value.length - 1)
                            }
                        }, 300)
                    })

                    if (fakturaType.value === 'invoice') {
                        const defaultChartId = paymentAccList.value.length > 0 ? paymentAccList.value[0].id : null
                        paymentList.value = faktura.data.payment ? faktura.data.payment.map(payment => ({
                            ...payment,
                            chart_id: payment.chart_id || defaultChartId
                        })) : []
                    }

                    applyCustomerData(faktura.data.customer)

                    // lxcars: Fahrzeuge + Ersatzteile + Lieferanten aus dem zusammengeführten Call
                    if (needsLxCars) {
                        const lxData = await lxCarsPromise
                        if (lxData) {
                            vehicle.loadVehicleData(null, lxData)
                            partsRequestsList.value = lxData.parts_requests || []
                            recentVendorsList.value = lxData.recent_vendors || []
                        } else {
                            // Fallback: Einzelaufrufe
                            vehicle.loadVehicleData(faktura.data.common?.customer_id)
                            loadPartsRequests()
                            loadRecentVendors()
                        }
                    }

                    accounting.calculateTotals()

                    // SumUp: offene Checkouts klären, dann ggf. (frisch aus Angebot/
                    // Auftrag erzeugte Rechnung) den offenen Betrag ans Terminal senden
                    await syncCardPayments()
                    maybeSendInvoiceToTerminal()

                    // Druckvorlagen aus dem parallel gestarteten Call
                    try {
                        const templateData = await templatePromise
                        if (templateData) {
                            templateList.value = (templateData.templateSets || []).map(set => ({
                                id: set.name,
                                name: set.label
                            }))
                            if (templateData.activeSet) {
                                selectedTemplate.value = templateData.activeSet
                            }
                        }
                    } catch (e) {
                        console.error('Fehler beim Laden der Druckvorlagen:', e)
                    }
                }
            } catch (e) {
                console.error('Faktura-Initialisierung fehlgeschlagen:', e)
                if (e?.code === 'FAKTURA_LEDGER_ONLY') {
                    // Eingangsrechnung ohne Positionen (Belegerfassung): Buchung im Journal zeigen
                    router.replace({ name: 'accounting-bookings', query: { src: e.payload?.src || 'ap', id: fakturaId.value } })
                    return
                }
                if (e?.code === 'NO_PERMISSION') {
                    faktura.data = false
                    alerts.error(t('FakturaView.alerts.warning_no_permission'))
                    return
                }
                if (e?.code === 'FAKTURA_NOT_FOUND') {
                    // Gelöschte oder fremde ID (z. B. altes Lesezeichen): keinen
                    // halb leeren Beleg zeigen, sondern zurück in die Übersicht
                    faktura.data = false
                    alerts.error(t('FakturaView.faktura.notFound'))
                    const listRoute = DOCUMENT_LIST_ROUTE_NAMES[fakturaType.value]
                    if (listRoute) router.replace({ name: listRoute })
                    return
                }
                alerts.error(t('FakturaView.faktura.loadError'))
            }

            // SSE starten fuer Echtzeit-Updates
            if (fakturaId.value) {
                connectSSE()
            }
        })

        // ===== Anweisungen-Validierung (lxcars) =====

        const instructionsIncompleteDialog = ref({ show: false, items: [] })

        async function validateInstructionsComplete() {
            if (!vehicle || !carsStore || !fakturaId.value) return true
            try {
                const instructions = await carsStore.loadInstructions(fakturaId.value)
                const incomplete = instructions.filter(i => !i.employee_id || !i.actual_minutes)
                if (incomplete.length > 0) {
                    instructionsIncompleteDialog.value = { show: true, items: incomplete }
                    return false
                }
                return true
            } catch (e) {
                console.error('Fehler beim Laden der Anweisungen:', e)
                return true
            }
        }

        // ===== Wartung-Validierung beim Abschluss der letzten Anweisung =====

        const maintenanceIncompleteDialog = ref({ show: false, fields: [] })

        function validateMaintenanceBeforeComplete() {
            if (!vehicle || !vehicle.selectedCarId.value) return true
            if (vehicle.isTrailer.value) return true
            if (!wartungEnabled.value) return true
            // Wert oder Hand-Markierung „fällig“ zählt als Angabe (maintenanceMissingFields)
            const missing = maintenanceMissingFields(vehicle.oeExtData.value || {})
            if (missing.length === 0) return true
            maintenanceIncompleteDialog.value = { show: true, fields: missing }
            return false
        }

        // ===== Feld-Persistenz =====

        async function onFakturaFieldChange(field, value) {
            const fakturaID = faktura.data.common?.id
            if (!fakturaID) return
            try {
                await faktura.updateFakturaField(fakturaID, fakturaType.value, field, value)
                if (field === 'taxincluded') {
                    // "Steuer im Preis inbegriffen" ändert die Netto/Brutto-Aufteilung
                    // jeder Position → Summen neu berechnen UND die persistierten
                    // Beträge (netamount/amount) samt Buchungssätzen (acc_trans) neu schreiben.
                    await saveAllItems()
                } else if (field === 'taxzone_id') {
                    // Steuerzone bestimmt Konten und Steuersatz jeder Position →
                    // Positionen samt buchungsziel neu laden, Summen neu berechnen ...
                    suppressSSEReloadUntil = 0
                    await reloadFakturaData()
                    // ... und die Buchungssätze (acc_trans) mit den neuen
                    // Konten/Steuersätzen neu schreiben
                    await saveAllItems()
                }
            } catch (e) {
                console.error('Fehler beim Speichern des Feldes:', e)
                alerts.error(t('FakturaView.faktura.fieldUpdateError'))
            }
        }

        // Schalter "Steuer im Preis inbegriffen" sitzt im Summenbereich der Positionen
        // und emittiert nur den neuen Wert → erst im Speicher setzen (damit Neuberechnung
        // und Schalterzustand stimmen), dann speichern + Summen/Buchungssätze neu schreiben.
        async function onTaxIncludedChange(value) {
            if (!faktura.data?.common) return
            faktura.data.common.taxincluded = value
            // Summen sofort sichtbar neu berechnen (vor dem Speichern-Roundtrip),
            // onFakturaFieldChange persistiert anschließend Flag + Buchungssätze.
            accounting.flushCalculation()
            await onFakturaFieldChange('taxincluded', value)
        }

        async function toggleClosed() {
            if (!faktura.data?.common) return
            const newVal = !faktura.data.common.closed
            // Beim Schließen: Anweisungen validieren (nur lxcars) – entfällt bei "Rechnung bei ungefülltem Auftrag"
            if (newVal && vehicle && !invoiceIncompleteOrderAllowed.value) {
                const valid = await validateInstructionsComplete()
                if (!valid) return
            }
            faktura.data.common.closed = newVal
            onFakturaFieldChange('closed', newVal)
        }

        // ===== Kundenwechsel =====

        async function onCustomerChange(newCvId) {
            // Datenmodell aktualisieren
            const field = isVendor.value ? 'vendor_id' : 'customer_id'
            faktura.data.common[field] = newCvId

            // In DB speichern
            await onFakturaFieldChange(field, newCvId)

            // Kontaktdaten (Telefon/E-Mail), Liefer- und Rechnungsadressen des
            // neuen Kunden nachladen – sonst bleiben die Versand-Dialoge leer.
            const cvSrc = isVendor.value ? 'V' : 'C'
            if (newCvId) {
                if (fakturaId.value) {
                    // Beleg existiert: ein getFakturaData-Call liefert Kunde + Adressen
                    suppressSSEReloadUntil = 0
                    await reloadFakturaData()
                    // Hintergrund-Kunde synchronisieren (Navbar, ensureFakturaExists)
                    oserp.fetchCustomerOrVendor(newCvId, cvSrc).catch(() => {})
                } else {
                    // Noch kein Beleg: Kunde über den Store laden und übernehmen
                    try {
                        await oserp.fetchCustomerOrVendor(newCvId, cvSrc)
                        const profile = oserp.customer_vendor?.profile || {}
                        faktura.data.customer = profile
                        applyCustomerData(profile)
                    } catch (e) {
                        console.error('Fehler beim Laden der Kundendaten:', e)
                    }
                }
            } else {
                faktura.data.customer = {}
                applyCustomerData({})
            }

            // Vehicle-Daten aktualisieren (lxcars)
            if (vehicle && (fakturaType.value === 'order' || fakturaType.value === 'quotation' || fakturaType.value === 'invoice')) {
                vehicle.onCustomerChangeVehicle(newCvId)
            }
        }

        // ===== Dropdown-Listen laden =====

        async function loadDropdownLists() {
            try {
                deliveryAddressList.value = faktura.data.shiptos || []
                billingAddressList.value = faktura.data.billing_addresses || []
                currencyList.value = oserp.session.company_config.currencies || []
                taxZoneList.value = oserp.session.company_config.tax_zones || []
                languageList.value = oserp.session.company_config.languages || []
                departmentList.value = oserp.session.company_config.department || []
                creditLimit.value = faktura.data.customer?.creditlimit || 0
                employeeList.value = oserp.session.company_config.employees || []
                printerList.value = (oserp.session.company_config.printers || []).filter(p => !p.hide_factura)

                // Gespeicherten Drucker aus Employee-Config laden
                const savedPrinterId = oserp.getConfigValue('default_printer_id')
                if (savedPrinterId) {
                    selectedPrinter.value = printerList.value.find(p => String(p.id) === String(savedPrinterId)) || null
                }
                paymentTermList.value = oserp.session.company_config.payment_terms || []
                deliveryTermList.value = oserp.session.company_config.delivery_terms || []

                paymentAccList.value = (oserp.session.company_config.payment_acc || []).map(acc => ({
                    ...acc,
                    label: `${acc.accno} - ${acc.description}`
                }))
            } catch (e) {
                // Error loading dropdown lists
            }
        }

        // ===== Action-Stubs =====

        function saveFaktura() {
            // TODO: Implement save
        }

        function closeView() {
            router.back()
        }

        function openVehicleEdit() {
            if (vehicle?.selectedCarId.value) {
                router.push({ name: 'car', params: { id: vehicle.selectedCarId.value } })
            }
        }

        // ===== Werkstatt-Portale (AAG-Online, HGS-Data) =====
        //
        // Knöpfe sitzen in der Fahrzeugkarte (wie in der Fahrzeugmaske); die
        // Logik liefert useDiagPortals.js. Nur bei Aufträgen mit verknüpftem
        // Fahrzeug – die Kundenfahrzeug-Liste enthält c_2/c_3/c_fin.
        const selectedCarObj = computed(() =>
            fakturaType.value === 'order'
                ? (vehicle?.customerCars?.value?.find(c => c.c_id === vehicle?.selectedCarId?.value) || null)
                : null
        )
        const portals = useDiagPortals({ carObj: selectedCarObj, oserp, t, warmToken: faktura.warmAagToken })

        // ===== Wandanzeige =====
        //
        // "Auf Display zeigen" schickt per pg_notify ein Kommando an die
        // Wandanzeige (wall-display.view.vue), die daraufhin den Beleg statt des
        // Kalenders zeigt. Solange wallDisplayActive ist, steht unten eine
        // Steuerleiste zum Blättern und Beenden. Beenden, Verlassen der Seite
        // oder Wechsel des Belegs schalten die Anzeige zurück auf den Kalender.
        const wallDisplayActive = ref(false)

        function postWallDisplay(payload) {
            return axios.post('/api/calendar/', { action: 'setWallDisplayFaktura', ...payload })
        }

        async function showOnDisplay() {
            if (wallDisplayActive.value) {
                wallDisplayActive.value = false
                return
            }
            if (!fakturaId.value) return
            try {
                const { data } = await postWallDisplay({ fakturaType: fakturaType.value, fakturaId: fakturaId.value })
                if (!data.success) throw new Error(data.message || 'setWallDisplayFaktura')
                wallDisplayActive.value = true
            } catch (e) {
                console.error('Wandanzeige:', e)
                alerts.error(t('FakturaView.faktura.wallDisplayError'))
            }
        }

        function turnWallDisplayPage(direction) {
            if (!wallDisplayActive.value) return
            postWallDisplay({ fakturaType: fakturaType.value, fakturaId: fakturaId.value, page: direction }).catch(() => {})
        }

        // Jede Art des Schließens (Snackbar-X, Knopf erneut, Belegwechsel) läuft
        // über diesen einen Watcher — so geht das Kalender-Kommando sicher raus.
        watch(wallDisplayActive, (on) => {
            if (!on) postWallDisplay({ fakturaId: null }).catch(() => {})
        })
        watch(fakturaId, () => { wallDisplayActive.value = false })

        // Seite verlassen (Tab zu, Reload, Navigation): Watcher laufen dann nicht
        // mehr zuverlässig, deshalb sendBeacon — der kommt auch beim Entladen an.
        function wallDisplayOnPageHide() {
            if (!wallDisplayActive.value) return
            wallDisplayActive.value = false
            const body = new Blob([JSON.stringify({ action: 'setWallDisplayFaktura', fakturaId: null })], { type: 'application/json' })
            navigator.sendBeacon('/api/calendar/', body)
        }
        window.addEventListener('pagehide', wallDisplayOnPageHide)
        onBeforeUnmount(() => {
            window.removeEventListener('pagehide', wallDisplayOnPageHide)
            if (wallDisplayActive.value) {
                wallDisplayActive.value = false
                postWallDisplay({ fakturaId: null }).catch(() => {})
            }
        })

        // ===== SilverDAT Import =====

        const silverdatFileInput = ref(null)

        // Öffnet sofort den Dateiauswahldialog (ohne Zwischen-Dropzone)
        function onImportSilverdat() {
            if (!silverdatImport) return
            silverdatImport.reset()
            silverdatImport.showDialog.value = false
            const input = silverdatFileInput.value
            if (input) {
                input.value = '' // gleiche Datei erneut wählbar
                input.click()
            }
        }

        // Nach Dateiauswahl: parsen und Vorschau-Dialog öffnen
        async function onSilverdatFileSelect(event) {
            if (!silverdatImport) return
            await silverdatImport.onFileSelect(event)
            if (silverdatImport.importItems.value.length || silverdatImport.importError.value) {
                silverdatImport.showDialog.value = true
            }
        }

        async function onSilverdatImport() {
            if (!silverdatImport) return

            try {
                // Neuer Auftrag: erst jetzt anlegen, damit ein abgebrochener Import keinen leeren Beleg hinterlässt
                await ensureOrderAndGetId()
                const result = await silverdatImport.doImport(
                    fakturaId.value, fakturaType.value
                )

                if (!result) return // doImport zeigt Fehler im Dialog

                // Reparaturdauer der Kalkulation vor dem Zurücksetzen sichern
                const repairDays = Number(silverdatImport.vehicleInfo.value?.repairDays || 0)

                // Dialog sofort schließen
                silverdatImport.showDialog.value = false
                silverdatImport.reset()
                toasts.success(t('FakturaView.faktura.silverdat.success', { count: result.count || 0 }))

                // Reparaturzeit laut Kalkulation übernehmen und zum Druck markieren
                if (vehicle && repairDays > 0) await vehicle.applyAppraisalRepairTime(repairDays)

                // Faktura-Daten komplett neu laden (Items mit allen Properties)
                await faktura.fetchFakturaData(fakturaId.value, fakturaType.value)
                if (faktura.data) {
                    fakturaItems.value = (faktura.data.positions || []).map(item => {
                        let buchungsziel = item.buchungsziel
                        if (typeof buchungsziel === 'string') {
                            try { buchungsziel = JSON.parse(buchungsziel) }
                            catch (e) { buchungsziel = null }
                        }
                        return { ...item, buchungsziel, localArticleList: [], localArticleLoading: false }
                    })
                    accounting.calculateTotals()
                }
            } catch (e) {
                console.error('SilverDAT import handler error:', e)
                if (silverdatImport) {
                    silverdatImport.importError.value = String(e?.message || e)
                    silverdatImport.importing.value = false
                }
            }
        }

        function onSilverdatClose() {
            if (silverdatImport) {
                silverdatImport.showDialog.value = false
                silverdatImport.reset()
            }
        }

        // ===== Gutachten-Import (PDF/Foto per KI) =====

        const gutachtenFileInput = ref(null)

        // Öffnet sofort den Dateiauswahldialog
        function onImportGutachten() {
            if (!gutachtenImport) return
            gutachtenImport.reset()
            gutachtenImport.showDialog.value = false
            const input = gutachtenFileInput.value
            if (input) {
                input.value = '' // gleiche Datei erneut wählbar
                input.click()
            }
        }

        // Nach Dateiauswahl: Dialog mit Ladeanzeige öffnen, KI-Analyse läuft im Hintergrund
        async function onGutachtenFileSelect(event) {
            if (!gutachtenImport) return
            const file = event.target?.files?.[0]
            if (!file) return
            gutachtenImport.showDialog.value = true
            // Die Analyse braucht den Fahrzeug-Kontext des Auftrags – neuen Auftrag daher bei Dateiauswahl anlegen
            try {
                await ensureOrderAndGetId()
            } catch (e) {
                console.error('Gutachten: Auftrag anlegen fehlgeschlagen:', e)
                gutachtenImport.importError.value = String(e?.message || e)
                return
            }
            await gutachtenImport.onFileSelect(event, fakturaId.value)
        }

        async function onGutachtenImport(takeOver = false) {
            if (!gutachtenImport || !fakturaId.value) return
            try {
                const result = await gutachtenImport.doImport(fakturaId.value, takeOver)
                if (!result) return // doImport zeigt Fehler im Dialog
                // Kennzeichen gehört einem anderen Kunden: Rückfrage wie beim Schnellanlegen per Kennzeichen
                if (result.exists_other_owner) {
                    const answer = await alerts.question(
                        t('FakturaView.faktura.quickCar.existsOtherOwner', { plate: result.plate, owner: result.owner_name || '?' }),
                        t('FakturaView.faktura.quickCar.takeOverTitle'),
                        t('FakturaView.faktura.quickCar.takeOverYes'),
                        t('FakturaView.faktura.quickCar.takeOverNo')
                    )
                    if (answer.isConfirmed) await onGutachtenImport(true)
                    return
                }

                gutachtenImport.showDialog.value = false
                gutachtenImport.reset()
                toasts.success(t('FakturaView.faktura.gutachten.success', { count: result.count || 0 }))
                if (result.car_created) {
                    toasts.success(t('FakturaView.faktura.quickCar.created', { plate: result.plate || '' }))
                }

                // Beleg (Positionen, Notizen) und Fahrzeugdaten (Verknüpfung, km-Stand) neu laden
                await faktura.fetchFakturaData(fakturaId.value, fakturaType.value)
                if (faktura.data) {
                    fakturaItems.value = (faktura.data.positions || []).map(item => {
                        let buchungsziel = item.buchungsziel
                        if (typeof buchungsziel === 'string') {
                            try { buchungsziel = JSON.parse(buchungsziel) }
                            catch (e) { buchungsziel = null }
                        }
                        return { ...item, buchungsziel, localArticleList: [], localArticleLoading: false }
                    })
                    accounting.calculateTotals()
                }
                if (vehicle) {
                    const customerId = faktura.data?.common?.customer_id || faktura.data?.common?.vendor_id
                    await vehicle.loadVehicleData(customerId)
                }

                // Weroni prüft erst auf Knopfdruck – der Button lädt die beim Import gespeicherte Analyse
                weroniData.value = null
            } catch (e) {
                console.error('Gutachten import handler error:', e)
                if (gutachtenImport) {
                    gutachtenImport.importError.value = String(e?.message || e)
                    gutachtenImport.importing.value = false
                }
            }
        }

        function onGutachtenClose() {
            if (gutachtenImport) {
                gutachtenImport.showDialog.value = false
                gutachtenImport.reset()
            }
        }

        // ===== Weroni Rechtsprüfung (Gutachten) =====

        // Abtretungserklärung (LxCars): der Dialog lädt und druckt selbst
        const abtretungDialogVisible = ref(false)

        const weroniDialogVisible = ref(false)
        const weroniLoading = ref(false)
        const weroniSending = ref('')
        const weroniError = ref('')
        const weroniData = ref(null)   // {id, created_at, review, communicated, customer, extracted}

        // Handynummer des Kunden für WhatsApp (wie im WhatsApp-Dialog)
        const weroniPhone = computed(() => {
            const firstMobile = waPhoneOptions.value.find(p => p.mobile)
            return firstMobile?.value || ''
        })

        // Prüfung starten (nach Import oder erneut)
        async function runWeroniReview(extracted, applyResult = null) {
            if (!fakturaId.value || !extracted) return
            weroniDialogVisible.value = true
            weroniLoading.value = true
            weroniError.value = ''
            try {
                const payload = await faktura.reviewGutachten({
                    oeId: fakturaId.value,
                    extracted,
                    cId: applyResult?.c_id || weroniData.value?.c_id || 0,
                    storedPath: applyResult?.stored_path || weroniData.value?.stored_path || '',
                    aiModel: aiModels.requestModel('gutachten_review')
                })
                weroniData.value = { ...payload, extracted }
                // Entscheidung steht jetzt auch in den internen Notizen
                if (faktura.data?.common) {
                    const note = `Weroni Rechtsprüfung: ${payload.review?.headline || ''}`
                    faktura.data.common.intnotes = (faktura.data.common.intnotes ? faktura.data.common.intnotes + '\n\n' : '') + note
                }
            } catch (e) {
                console.error('Weroni review error:', e)
                weroniError.value = t('FakturaView.faktura.weroni.error') + (e?.message ? ': ' + e.message : '')
            } finally {
                weroniLoading.value = false
            }
        }

        // Button in der Aktionsleiste: letzte Prüfung zeigen (oder Einstieg zum Import)
        async function onWeroniReview() {
            if (!fakturaId.value) return
            weroniDialogVisible.value = true
            weroniError.value = ''
            if (weroniData.value?.review) return
            weroniLoading.value = true
            try {
                const payload = await faktura.getGutachtenReview(fakturaId.value)
                weroniData.value = payload?.id ? payload : null
            } catch (e) {
                console.error('Weroni load error:', e)
                weroniError.value = t('FakturaView.faktura.weroni.error') + (e?.message ? ': ' + e.message : '')
            } finally {
                weroniLoading.value = false
            }
        }

        function onWeroniRerun() {
            const extracted = weroniData.value?.extracted
            if (extracted) runWeroniReview(extracted)
        }

        async function markWeroniCommunicated(channel, to = '') {
            if (!weroniData.value?.id) return
            try {
                const res = await faktura.markGutachtenReviewCommunicated(weroniData.value.id, channel, to)
                weroniData.value = { ...weroniData.value, communicated: res.communicated || [] }
            } catch (e) {
                console.error('Weroni mark error:', e)
            }
        }

        // E-Mail ohne Beleg-PDF, verknüpft mit dem Auftrag (Versandanzeige)
        async function onWeroniSendEmail({ channel, to, subject, body }) {
            if (!body) return
            let recipient = (to || '').trim()
            if (!recipient) {
                const answer = await alerts.prompt(
                    t('FakturaView.faktura.weroni.askRecipient'),
                    t('FakturaView.faktura.weroni.toInsurer')
                )
                recipient = (answer?.value || '').trim()
                if (!recipient) return
            }
            weroniSending.value = channel
            try {
                const defaults = oserp.session.company_config?.defaults || {}
                const fromName = defaults[emailSenderFieldMap[fakturaType.value] || ''] || ''
                const toList = recipient.split(/[,;]/).map(e => ({ email: e.trim(), name: '' })).filter(e => e.email)
                const response = await axios.post('/api/email/', {
                    action: 'sendEmail',
                    from_name: fromName,
                    to: toList,
                    cc: [],
                    bcc: [],
                    subject,
                    body_text: body,
                    body_html: '',
                    record_type: emailRecordTypeMap[fakturaType.value] || null,
                    record_table: recordTable.value,
                    record_id: fakturaId.value ? Number(fakturaId.value) : null,
                    attachments: []
                })
                if (!response.data.success) throw new Error(response.data.payload?.message || response.data.text)
                toasts.success(t('FakturaView.faktura.emailSent'))
                await markWeroniCommunicated(channel, recipient)
            } catch (e) {
                console.error('Weroni email error:', e)
                alerts.error(e?.message || t('FakturaView.faktura.emailError'))
            } finally {
                weroniSending.value = ''
            }
        }

        // WhatsApp-Freitext an den Kunden (innerhalb des 24-h-Fensters; sonst meldet das Backend)
        async function onWeroniSendWhatsApp({ channel, to, body }) {
            if (!to || !body) return
            weroniSending.value = channel
            try {
                const response = await axios.post('/api/whatsapp/', {
                    action: 'sendWhatsAppMessage',
                    to,
                    message: body,
                    customer_id: faktura.data?.common?.customer_id || 0,
                    customer_name: customerName.value || ''
                })
                if (!response.data.success) throw new Error(response.data.payload?.message || response.data.payload || response.data.text)
                toasts.success(t('FakturaView.faktura.weroni.whatsAppSent'))
                await markWeroniCommunicated(channel, to)
            } catch (e) {
                console.error('Weroni WhatsApp error:', e)
                alerts.error(e?.message || t('FakturaView.faktura.weroni.whatsAppError'))
            } finally {
                weroniSending.value = ''
            }
        }

        // ===== Dokument-Konvertierung (generisch) =====

        async function convertAndNavigate(targetType) {
            if (!fakturaId.value) return
            try {
                const result = await faktura.convertFaktura(fakturaId.value, fakturaType.value, targetType)
                toasts.success(t('FakturaView.workflow.created'))
                const targetRoute = routeNameMap[result.fakturaType]
                if (targetRoute) {
                    // converted=1: die neue Rechnung darf ihren Betrag automatisch ans
                    // Kartenterminal senden (siehe maybeSendInvoiceToTerminal)
                    const query = result.fakturaType === 'invoice' ? { converted: '1' } : {}
                    router.push({ name: targetRoute, params: { id: result.id }, query })
                }
            } catch (e) {
                console.error('Fehler bei Dokumentkonvertierung:', e)
                // API-Fehlermeldung anzeigen (z.B. Duplikat-Hinweis), sonst generischer Text
                const msg = e?.code || t('FakturaView.workflow.error')
                toasts.error(msg)
            }
        }

        // Aus der Karte „Wiederkehrende Abrechnung" erzeugte Rechnungen:
        // Beleg neu laden, damit Verknüpfungen und Verlauf sie zeigen
        async function onRecurringInvoicesCreated() {
            if (!fakturaId.value) return
            await faktura.fetchFakturaData(fakturaId.value, fakturaType.value)
        }

        function reuseFaktura() {
            convertAndNavigate(fakturaType.value)
        }

        function createQuotationFromFaktura() {
            convertAndNavigate('quotation')
        }

        function createOrderFromFaktura() {
            convertAndNavigate('order')
        }

        function createDeliveryOrderFromFaktura() {
            convertAndNavigate('delivery_order')
        }

        // km-Plausibilitätsdialog wird vom Vehicle-Composable beim Verlassen des km-Feldes befüllt
        const kmPlausibilityDialog = vehicle?.kmPlausibility ?? null
        const kmSourceRoutes = { invoice: 'faktura-invoice-view', order: 'faktura-order-view', quotation: 'faktura-quotation-view' }
        const kmSourceHref = computed(() => {
            const src = kmPlausibilityDialog?.value?.source
            if (!src || !kmSourceRoutes[src.type]) return '#'
            return router.resolve({ name: kmSourceRoutes[src.type], params: { id: src.id } }).href
        })

        async function createInvoiceFromFaktura() {
            // Anweisungen validieren (nur lxcars) – entfällt bei "Rechnung bei ungefülltem Auftrag"
            if (vehicle && !invoiceIncompleteOrderAllowed.value) {
                const valid = await validateInstructionsComplete()
                if (!valid) return
                // km_stand ist Pflicht für Autos und Motorräder (nicht Anhänger)
                if (vehicle.selectedCarId.value && !vehicle.isTrailer.value && !vehicle.oeExtData.value?.km_stand) {
                    toasts.error(t('FakturaView.faktura.kmStandRequired'))
                    return
                }
            }
            convertAndNavigate('invoice')
        }

        function createCreditNoteFromFaktura() {
            convertAndNavigate('credit_note')
        }

        function cancelFaktura() {
            showStornoDialog.value = true
        }

        async function confirmStorno() {
            showStornoDialog.value = false
            convertAndNavigate('invoice_storno')
        }

        function createSupplierInquiryFromFaktura() {
            convertAndNavigate('request_quotation')
        }

        function createSupplierOrderFromFaktura() {
            convertAndNavigate('purchase_order')
        }

        function createComplaintFromFaktura() {
            // TODO: Reklamation (späterer Schritt)
        }

        function saveAsDraft() {
            // TODO: Implement save as draft
        }

        // ===== Verlauf (Belegchronik) =====
        const historyOpen = ref(false)
        /** Sprung aus der Belegkette der Chronik: Belegart kommt aus dem Backend (kind) */
        function openHistoryRecord(link) {
            const target = entityRoute(link?.kind, link?.record_id)
            if (!target) return
            historyOpen.value = false
            router.push(target)
        }

        // ===== Wiedervorlage =====
        // Offene Wiedervorlagen kommen mit getFakturaData (follow_ups). Neue hängen über
        // follow_up_links am Beleg — mit dem kivitendo-trans_type, Einkauf bei Lieferanten.
        const FOLLOW_UP_TRANS_TYPES = {
            quotation: ['sales_quotation', 'request_quotation'],
            request_quotation: ['sales_quotation', 'request_quotation'],
            order: ['sales_order', 'purchase_order'],
            purchase_order: ['sales_order', 'purchase_order'],
            delivery_order: ['sales_delivery_order', 'purchase_delivery_order'],
            purchase_delivery_order: ['sales_delivery_order', 'purchase_delivery_order'],
            invoice: ['sales_invoice', 'purchase_invoice'],
            purchase_invoice: ['sales_invoice', 'purchase_invoice'],
            invoice_storno: ['sales_invoice', 'purchase_invoice'],
            credit_note: ['credit_note', 'credit_note']
        }
        const openFollowUps = computed(() => faktura.data?.follow_ups || [])
        const followUpDialogOpen = ref(false)
        const followUpEditItem = ref(null)
        const followUpEmployees = computed(() => oserp.session?.company_config?.employees || [])

        // Verknüpfung wie im kivitendo-Wiedervorlagedialog: "Nummer (Kunde)"
        const followUpContextLink = computed(() => {
            const types = FOLLOW_UP_TRANS_TYPES[fakturaType.value]
            if (!types || !fakturaId.value) return null
            const vendor = isVendor.value || !!faktura.data?.common?.vendor_id
            const number = String(compactDocNumber.value || fakturaId.value)
            const name = (customerName.value || '').trim()
            return {
                type: types[vendor ? 1 : 0],
                id: fakturaId.value,
                info: name ? `${number} (${name})` : number
            }
        })

        function setFollowUp() {
            followUpEditItem.value = null
            followUpDialogOpen.value = true
        }

        function editFollowUp(item) {
            followUpEditItem.value = item
            followUpDialogOpen.value = true
        }

        function setOpenFollowUps(list) {
            if (!faktura.data) return
            faktura.data.follow_ups = [...list].sort((a, b) =>
                String(a.follow_up_date).localeCompare(String(b.follow_up_date)) || a.id - b.id)
        }

        // Der Dialog wartet auf dieses Promise und hält Speichern so lange gesperrt
        async function saveFollowUp(data) {
            try {
                const response = await axios.post('/api/followup/', {
                    action: data.id ? 'updateFollowUp' : 'createFollowUp',
                    ...data
                })
                const saved = response.data?.payload?.result?.follow_up
                if (!response.data?.success || !saved) {
                    alerts.error(t('FakturaView.faktura.followUpError'))
                    return
                }
                followUpDialogOpen.value = false
                setOpenFollowUps([...openFollowUps.value.filter(f => f.id !== saved.id), saved])
                toasts.success(t('FakturaView.faktura.followUpSaved'))
            } catch (e) {
                alerts.error(t('FakturaView.faktura.followUpError'))
            }
        }

        async function markFollowUpDone(item) {
            try {
                const response = await axios.post('/api/followup/', { action: 'markFollowUpDone', id: item.id })
                // ALREADY_DONE: ein Kollege war schneller — trotzdem aus der Liste nehmen
                if (!response.data?.success && response.data?.text !== 'ALREADY_DONE') {
                    alerts.error(t('FakturaView.faktura.followUpError'))
                    return
                }
                setOpenFollowUps(openFollowUps.value.filter(f => f.id !== item.id))
                toasts.success(t('FakturaView.faktura.followUpMarkedDone'))
            } catch (e) {
                alerts.error(t('FakturaView.faktura.followUpError'))
            }
        }

        // Fahrzeugdaten per Sprache: der Kollege spricht frei ("Kilometerstand
        // 120369, Zahnriemen fällig bei 20000, Bremsflüssigkeit 02/2029"). Whisper
        // transkribiert, der lokale LLM strukturiert, wir tragen die Felder in die
        // Auftrags-Fahrzeugdaten (oe_ext) ein — Auto-Save läuft über
        // onOeExtFieldChange. Bei Steuerkette gibt es keine Zahnriemen-Felder.
        async function onVoiceVehicle(text) {
            const spoken = (text || '').trim()
            if (!spoken || !vehicle || !vehicle.selectedCarId.value) return
            try {
                const { data } = await axios.post('/api/lxcars/', { action: 'extractVehicleData', text: spoken })
                if (!data?.success) {
                    alerts.error(data?.text || t('CarEditView.voice.failed'))
                    return
                }
                const f = data.payload?.fields || {}
                const ext = vehicle.onOeExtFieldChange
                const chain = !!vehicle.oeExtData.value?.c_sk
                const kmFmt = (v) => Number(v) ? Number(v).toLocaleString('de-DE') : ''
                const done = []

                if (f.c_km != null) {
                    const v = parseInt(f.c_km, 10)
                    if (v > 0) { ext('km_stand', v); done.push(`${t('MaintenanceSectionCard.voice.kmStand')}: ${kmFmt(v)} km`) }
                }
                if (f.c_zrk != null && !chain) {
                    let n = parseInt(f.c_zrk, 10)
                    if (n > 0) { n = n < 1000 ? n * 1000 : n; ext('c_zrk', n); done.push(`${t('MaintenanceSectionCard.fields.c_zrk')}: ${kmFmt(n)} km`) }
                }
                if (f.c_zrd && !chain) {
                    const d = parseMonthYear(f.c_zrd)
                    if (d) { ext('c_zrd', d); done.push(`${t('MaintenanceSectionCard.fields.c_zrd')}: ${formatMonthYear(d)}`) }
                }
                if (f.c_bf) {
                    const d = parseMonthYear(f.c_bf)
                    if (d) { ext('c_bf', d); done.push(`${t('MaintenanceSectionCard.fields.c_bf')}: ${formatMonthYear(d)}`) }
                }
                if (f.c_wd) {
                    const d = parseMonthYear(f.c_wd)
                    if (d) { ext('c_wd', d); done.push(`${t('MaintenanceSectionCard.fields.c_wd')}: ${formatMonthYear(d)}`) }
                }

                if (done.length) toasts.success(t('MaintenanceSectionCard.voice.applied') + ' ' + done.join(' · '))
                else toasts.info(t('MaintenanceSectionCard.voice.nothing'))
            } catch (e) {
                alerts.error(t('CarEditView.voice.failed'))
            }
        }

        async function exportXInvoice() {
            if (!fakturaId.value) {
                alerts.warning(t('FakturaView.faktura.einvoice.saveFirst'))
                return
            }
            if (fakturaType.value !== 'invoice') {
                alerts.warning(t('FakturaView.faktura.einvoice.onlyInvoice'))
                return
            }

            try {
                const response = await axios.post('/api/faktura/', {
                    action: 'generateEInvoice',
                    fakturaID: fakturaId.value,
                    fakturaType: fakturaType.value,
                })

                if (!response.data?.success) {
                    const code = response.data?.text || 'EINVOICE_ERROR'
                    const violations = response.data?.payload?.violations
                    if (Array.isArray(violations) && violations.length) {
                        alerts.error(t('FakturaView.faktura.einvoice.invalid') + '\n' + violations.slice(0, 5).join('\n'))
                    } else if (code === 'EINVOICE_DISABLED') {
                        alerts.warning(t('FakturaView.faktura.einvoice.disabled'))
                    } else {
                        alerts.error(t('FakturaView.faktura.einvoice.failed'))
                    }
                    return
                }

                const payload = response.data.payload
                const bin = atob(payload.content)
                const bytes = new Uint8Array(bin.length)
                for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i)
                const blob = new Blob([bytes], { type: payload.mimetype })

                const url = URL.createObjectURL(blob)
                const a = document.createElement('a')
                a.href = url
                a.download = payload.filename
                document.body.appendChild(a)
                a.click()
                document.body.removeChild(a)
                URL.revokeObjectURL(url)

                const key = payload.testMode
                    ? 'FakturaView.faktura.einvoice.doneTest'
                    : 'FakturaView.faktura.einvoice.done'
                alerts.success(t(key, { format: payload.format }))
            } catch (e) {
                console.error('exportXInvoice error', e)
                alerts.error(t('FakturaView.faktura.einvoice.failed'))
            }
        }

        function selectPrinter(printer) {
            selectedPrinter.value = printer
            oserp.setConfigValue('default_printer_id', String(printer.id))
            alerts.success(t('FakturaView.faktura.printerSelected', { name: printer.printer_description }))
        }

        function selectTemplate(template) {
            selectedTemplate.value = template.id
        }

        /**
         * Druckt den Beleg auf dem gewählten Drucker.
         *
         * @param {number} copies Anzahl Exemplare (z. B. 2 nach Kartenzahlung); der
         *                        Klick in der Aktionsleiste übergibt nichts -> 1
         */
        async function printFaktura(copies = 1) {
            const n = Number.isInteger(copies) && copies > 0 ? copies : 1
            if (!selectedPrinter.value) {
                alerts.warning(t('FakturaView.faktura.selectPrinterFirst'))
                return
            }
            try {
                pdfLoading.value = true
                await faktura.printToPrinter(
                    fakturaId.value,
                    fakturaType.value,
                    selectedTemplate.value,
                    selectedPrinter.value.id,
                    n
                )
                // Der Server hat den Druck vermerkt (status) — hier sofort anzeigen
                addSentLogEntry({ channel: 'print', employee_name: '' })
                if (n > 1) {
                    alerts.success(t('FakturaView.faktura.terminal.printed', { copies: n }))
                } else {
                    alerts.success(t('FakturaView.faktura.printSuccess', { name: selectedPrinter.value.printer_description }))
                }
            } catch (e) {
                console.error('Fehler beim Drucken:', e)
                alerts.error(t('FakturaView.faktura.printError'))
                return
            } finally {
                pdfLoading.value = false
            }

            // Konfigurierter Auto-Versand (E-Mail / WhatsApp) nach erfolgreichem Druck
            try {
                pdfLoading.value = true
                await autoSendAfterPrint()
            } finally {
                pdfLoading.value = false
            }
        }

        /**
         * Baut einen sprechenden Dateinamen für den PDF-Download,
         * z. B. "Angebot-0815--Ronny-Zimmermann.pdf"
         */
        function buildPdfFilename() {
            const typePart = t(`FakturaView.dokumentTypes.${fakturaType.value}`)
            const numberPart = compactDocNumber.value || fakturaId.value || ''
            const namePart = (customerName.value || faktura.data?.customer?.name || '').trim()

            // Für Dateisysteme unzulässige Zeichen entfernen, Leerzeichen → Bindestrich
            const sanitize = (s) => String(s)
                .replace(/[\\/:*?"<>|]/g, '')
                .replace(/\s+/g, '-')
                .replace(/-+/g, '-')
                .replace(/^-|-$/g, '')

            const parts = [sanitize(typePart), sanitize(numberPart)].filter(Boolean)
            let filename = parts.join('-')
            const cleanName = sanitize(namePart)
            if (cleanName) filename += '--' + cleanName
            return (filename || 'Dokument') + '.pdf'
        }

        async function showPdfPreview() {
            let blobUrl = null
            try {
                pdfLoading.value = true
                blobUrl = await faktura.generatePDFPreview(
                    fakturaId.value,
                    fakturaType.value,
                    selectedTemplate.value,
                    selectedPrinter.value?.id ?? null
                )
                const link = document.createElement('a')
                link.href = blobUrl
                link.download = buildPdfFilename()
                document.body.appendChild(link)
                link.click()
                document.body.removeChild(link)
            } catch (e) {
                console.error('Fehler bei PDF-Vorschau:', e)
                const detail = e.code || ''
                alerts.error(detail || t('FakturaView.faktura.pdfError'))
                if (e.message) console.error('LaTeX Debug:', e.message)
            } finally {
                if (blobUrl) setTimeout(() => URL.revokeObjectURL(blobUrl), 10000)
                pdfLoading.value = false
            }
        }

        // ===== E-Mail Dialog =====
        const emailDialogVisible = ref(false)
        const emailDialogTo = ref('')
        const emailDialogCc = ref('')
        const emailDialogBcc = ref('')
        const emailDialogSubject = ref('')
        const emailDialogBody = ref('')
        const emailDialogAttachmentName = ref('')

        /**
         * Mapping: fakturaType → email_sender_* Feld in defaults
         */
        const emailSenderFieldMap = {
            invoice: 'email_sender_invoice',
            quotation: 'email_sender_sales_quotation',
            order: 'email_sender_sales_order',
            delivery_order: 'email_sender_sales_delivery_order',
            purchase_invoice: 'email_sender_purchase_invoice',
            purchase_order: 'email_sender_purchase_order',
            request_quotation: 'email_sender_request_quotation',
            purchase_delivery_order: 'email_sender_purchase_delivery_order'
        }

        // ===== Versandstatus =====
        // sent_log kommt mit getFakturaData (record_links → email_journal / whatsapp_messages, dhl_shipments)
        const sentLog = computed(() => faktura.data?.sent_log || [])
        const sentCounts = computed(() => ({
            email: sentLog.value.filter(e => e.channel === 'email').length,
            whatsapp: sentLog.value.filter(e => e.channel === 'whatsapp').length,
            sms: sentLog.value.filter(e => e.channel === 'sms').length,
            post: sentLog.value.filter(e => e.channel === 'post').length,
        }))

        // ===== Rechnungsstatus des Auftrags =====
        // ===== Auftragsbestätigung =====
        // confirmation_status kommt mit getFakturaData (SQL-Funktion oe_confirmation_status) —
        // nur bei Verkaufsaufträgen gesetzt. Vorschläge der KI treffen per SSE ein
        // (faktura_change auf oe), dann lädt reloadFakturaData den neuen Stand.
        // Der Betrag kommt live aus der Positionsberechnung (Brutto), damit „seit der
        // Bestätigung gestiegen“ und der Dialog auch ungespeicherte Änderungen sehen.
        // Fehlt confirmation_status (neu angelegter Auftrag), ergibt er sich aus record_type.
        const confirmationStatus = computed(() => {
            const common = faktura.data?.common
            if (fakturaType.value !== 'order' || !common?.id || Number(common.id) !== Number(fakturaId.value)) return null
            if (!['sales_order', 'sales_order_intake'].includes(common.record_type)) return null
            const status = faktura.data.confirmation_status
                || { confirmed: common.record_type === 'sales_order', confirmation: null, suggestions: [] }
            return { ...status, amount: accounting.calculatedGrossAmount.value }
        })
        const confirmDialog = reactive({ show: false, suggestion: null })
        const confirmBusy = ref(false)
        const currentEmployeeId = () => oserp.session?.logged_in_employee?.id || null

        function openConfirmDialog(suggestion = null) {
            confirmDialog.suggestion = suggestion
            confirmDialog.show = true
        }

        async function runConfirmation(action, successText) {
            if (confirmBusy.value || !fakturaId.value) return
            confirmBusy.value = true
            suppressSSEReloadUntil = Date.now() + 2000
            try {
                await action()
                if (successText) toasts.success(successText)
                return true
            } catch (e) {
                // Meist hat jemand anderes den Vorschlag schon erledigt — Hinweis und frischen Stand laden
                console.error('Auftragsbestätigung:', e)
                alerts.error(t('FakturaView.faktura.confirmation.saveError'), t('FakturaView.faktura.confirmation.dialogTitle'))
                suppressSSEReloadUntil = 0
                reloadFakturaData()
                return false
            } finally {
                confirmBusy.value = false
            }
        }

        async function submitOrderConfirmation(payload) {
            const ok = await runConfirmation(
                () => faktura.setOrderConfirmed(fakturaId.value, true, { ...payload, employee_id: currentEmployeeId() }),
                t('FakturaView.faktura.confirmation.savedConfirmed'))
            if (ok) confirmDialog.show = false
        }

        async function dismissConfirmationSuggestion(suggestion) {
            await runConfirmation(
                () => faktura.dismissOrderConfirmation(fakturaId.value, suggestion.id, currentEmployeeId()),
                t(suggestion.intent === 'decline' ? 'FakturaView.faktura.confirmation.savedAcknowledged' : 'FakturaView.faktura.confirmation.savedDismissed'))
        }

        async function revokeOrderConfirmation() {
            const answer = await alerts.warning(
                t('FakturaView.faktura.confirmation.revokeQuestion'),
                t('FakturaView.faktura.confirmation.revoke'),
                t('FakturaView.faktura.confirmation.revoke'),
                t('FakturaView.faktura.confirmation.cancel'))
            if (!answer.isConfirmed) return
            await runConfirmation(
                () => faktura.setOrderConfirmed(fakturaId.value, false, { employee_id: currentEmployeeId() }),
                t('FakturaView.faktura.confirmation.savedRevoked'))
        }

        // Quelle eines Vorschlags: Anrufaufnahme abspielen bzw. den WhatsApp-Chat öffnen
        async function openConfirmationSource(suggestion) {
            if (suggestion.channel === 'whatsapp') {
                switchToWhatsAppTabFromFaktura()
                return
            }
            try {
                const response = await axios.post('/api/customer_vendor/', { action: 'playPhoneCall', unique_call_id: suggestion.source_ref })
                if (!response.data.success) {
                    toasts.error(t('FakturaView.faktura.confirmation.recordingMissing'))
                    return
                }
                window.open('/api/customer_vendor/monitor/' + response.data.payload.filename, '_blank')
            } catch {
                toasts.error(t('FakturaView.faktura.confirmation.recordingMissing'))
            }
        }

        // invoice_status kommt mit getFakturaData (SQL-Funktion oe_invoice_status) — nur in der Auftragsmaske gezeigt
        const invoiceStatus = computed(() => (fakturaType.value === 'order' && faktura.data?.invoice_status) ? faktura.data.invoice_status : null)
        function openLinkedInvoice(inv) {
            if (inv?.id) router.push({ name: 'faktura-invoice-view', params: { id: inv.id } })
        }

        // ===== Postversand (Hybridbrief) =====
        const postalDialogVisible = ref(false)
        function openPostalDialog() {
            postalDialogVisible.value = true
        }
        function onPostalSent(entry) {
            addSentLogEntry({ channel: 'post', recipient: entry.recipient, subject: entry.subject, status: entry.status })
        }

        // Haupttabelle des Belegs — Ziel der record_links-Verknüpfung beim Versand
        const recordTableMap = {
            invoice: 'ar', credit_note: 'ar', invoice_storno: 'ar',
            purchase_invoice: 'ap',
            order: 'oe', purchase_order: 'oe', quotation: 'oe', request_quotation: 'oe',
            delivery_order: 'delivery_orders', purchase_delivery_order: 'delivery_orders'
        }
        const recordTable = computed(() => recordTableMap[fakturaType.value] || null)

        /** Versand sofort in der Anzeige eintragen (ohne Neuladen des Belegs) */
        function addSentLogEntry(entry) {
            if (!faktura.data) return
            if (!Array.isArray(faktura.data.sent_log)) faktura.data.sent_log = []
            faktura.data.sent_log.unshift({
                sent_at: new Date().toISOString(),
                status: 'sent',
                employee_name: oserp.session?.logged_in_employee?.name || '',
                ...entry
            })
        }

        // Auto-Versand beim Drucken (Firmenkonfiguration → CRM → Belegversand): off | email | whatsapp | both
        const printAutoSend = computed(() => String(oserp.getClientDefaultValue('print_auto_send', 'off') || 'off'))
        const autoSendChannels = computed(() => {
            const mode = printAutoSend.value
            if (mode === 'both') return ['email', 'whatsapp']
            if (mode === 'email' || mode === 'whatsapp') return [mode]
            return []
        })
        const autoSendHint = computed(() => {
            if (!autoSendChannels.value.length) return ''
            const names = autoSendChannels.value.map(ch => t(ch === 'email' ? 'FakturaView.faktura.sent.channelEmail' : 'FakturaView.faktura.sent.channelWhatsapp'))
            return t('FakturaView.faktura.autoSend.hint', { channels: names.join(' + ') })
        })

        // Mapping fakturaType -> email_journal_record_type enum
        const emailRecordTypeMap = {
            invoice: 'invoice',
            quotation: 'sales_quotation',
            order: 'sales_order',
            delivery_order: 'sales_delivery_order',
            purchase_invoice: 'purchase_invoice',
            purchase_order: 'purchase_order',
            request_quotation: 'request_quotation',
            purchase_delivery_order: 'purchase_delivery_order'
        }

        /**
         * Oeffnet den E-Mail-Dialog mit vorausgefuellten Werten aus der Config
         */
        /**
         * Vorbelegung für den E-Mail-Versand: Empfänger aus Kunde/Kundenstamm,
         * Betreff, Text und Anhangname — für Dialog und automatischen Versand.
         */
        function buildEmailDefaults() {
            const defaults = oserp.session.company_config?.defaults || {}
            const common = faktura.data?.common || {}
            const docTypeLabel = t(`FakturaView.dokumentTypes.${fakturaType.value}`)
            const docNumber = common.invnumber || common.ordnumber || common.quonumber || common.donumber || ''

            // Betreff: Dokumenttyp + Nummer, optional mit Vorgangsbeschreibung
            let subject = `${docTypeLabel} ${docNumber}`.trim()
            if (defaults.email_subject_transaction_description && common.transaction_description) {
                subject += ` - ${common.transaction_description}`
            }

            const customerName = common.customer_name || common.vendor_name || ''
            return {
                // Empfaenger: Kunden-E-Mail; CC/BCC aus dem Kundenstamm (customer.cc / customer.bcc)
                to: contactEmail.value || '',
                cc: faktura.data?.customer?.cc || '',
                bcc: faktura.data?.customer?.bcc || '',
                subject,
                body: t('FakturaView.dialogs.sendEmail.defaultBody', {
                    type: docTypeLabel,
                    number: docNumber,
                    customer: customerName
                }),
                attachmentName: `${docTypeLabel}_${docNumber}.pdf`.replace(/\s+/g, '_')
            }
        }

        /**
         * Oeffnet den E-Mail-Dialog mit vorausgefuellten Werten aus der Config
         */
        function sendEmail() {
            const d = buildEmailDefaults()
            emailDialogTo.value = d.to
            emailDialogCc.value = d.cc
            emailDialogBcc.value = d.bcc
            emailDialogSubject.value = d.subject
            emailDialogBody.value = d.body
            emailDialogAttachmentName.value = d.attachmentName
            emailDialogVisible.value = true
        }

        /**
         * Erzeugt das PDF und schickt die E-Mail über das Backend.
         * Liefert true bei Erfolg, wirft bei Fehlern (Aufrufer meldet).
         */
        async function performEmailSend(emailData, attachmentName) {
            const pdfBase64 = await faktura.generatePDFBase64(
                fakturaId.value,
                fakturaType.value,
                selectedTemplate.value,
                selectedPrinter.value?.id ?? null
            )

            const defaults = oserp.session.company_config?.defaults || {}
            const senderField = emailSenderFieldMap[fakturaType.value] || ''
            const fromName = defaults[senderField] || ''

            const splitAddresses = (value) => (value || '').split(/[,;]/)
                .map(e => ({ email: e.trim(), name: '' }))
                .filter(e => e.email)
            const toList = splitAddresses(emailData.to)
            const ccList = splitAddresses(emailData.cc)
            const bccList = splitAddresses(emailData.bcc)

            const message = {
                from_name: fromName,
                to: toList,
                cc: ccList,
                bcc: bccList,
                subject: emailData.subject,
                body_text: emailData.body,
                body_html: '',
                record_type: emailRecordTypeMap[fakturaType.value] || null,
                // Verknüpfung zum Beleg für die Versandanzeige
                record_table: recordTable.value,
                record_id: fakturaId.value ? Number(fakturaId.value) : null,
                attachments: [
                    {
                        filename: attachmentName,
                        content_base64: pdfBase64,
                        content_type: 'application/pdf'
                    },
                    // Zusätzliche Dateien aus dem E-Mail-Dialog
                    ...(emailData.attachments || [])
                ]
            }

            // Später senden: Das PDF von jetzt geht zum gewählten Zeitpunkt hinaus;
            // die Versandanzeige am Beleg entsteht erst mit dem Versand
            if (emailData.send_at) {
                const planned = await scheduleMessage('email', emailData.send_at, message)
                if (!planned.ok) throw new Error(planned.error)
                return 'scheduled'
            }

            const response = await axios.post('/api/email/', { action: 'sendEmail', ...message })

            if (!response.data.success) {
                throw new Error(response.data.text || t('FakturaView.faktura.emailError'))
            }

            addSentLogEntry({
                channel: 'email',
                recipient: [...toList, ...ccList].map(e => e.email).join(', '),
                subject: emailData.subject
            })
            return true
        }

        /**
         * Sendet die E-Mail mit PDF-Anhang (aus dem Dialog)
         */
        async function onEmailSend(emailData) {
            try {
                pdfLoading.value = true
                const result = await performEmailSend(emailData, emailDialogAttachmentName.value)
                if (result !== 'scheduled') toasts.success(t('FakturaView.faktura.emailSent'))
            } catch (e) {
                console.error('Fehler beim E-Mail-Versand:', e)
                alerts.error(e?.message || t('FakturaView.faktura.emailError'))
            } finally {
                pdfLoading.value = false
                emailDialogVisible.value = false
            }
        }

        // ===== WhatsApp Dialog =====
        const waDialogVisible = ref(false)
        const waDialogPhone = ref('')
        const waDialogMessage = ref('')
        const waDialogAttachmentName = ref('')
        const waTemplates = ref([])
        const waSelectedTemplate = ref(null)
        const waTemplateParams = ref([])
        const waTemplatesLoading = ref(false)
        // Sendezeit (Später senden): leer = sofort
        const waSendAt = ref('')

        const waPhoneOptions = computed(() => {
            const isMobile = (num) => {
                const n = (num || '').replace(/[\s\-\(\)\.]/g, '')
                return /^(\+4915|\+4916|\+4917|\+436|\+417|015|016|017|06[^4]|07[^2])/.test(n)
            }
            const all = phoneEntries.value.map(entry => ({
                title: entry.label ? `${entry.number} (${entry.label})` : entry.number,
                value: entry.number,
                mobile: isMobile(entry.number)
            }))
            all.sort((a, b) => (b.mobile ? 1 : 0) - (a.mobile ? 1 : 0))
            return all
        })

        /**
         * Berechnet die gerenderte Template-Vorschau
         */
        const waRenderedPreview = computed(() => {
            if (!waSelectedTemplate.value?.body_text) return ''
            let body = waSelectedTemplate.value.body_text
            for (const param of waTemplateParams.value) {
                body = body.replace(param.placeholder, param.value || param.placeholder)
            }
            return body
        })

        /**
         * Laedt genehmigte WhatsApp-Templates vom Backend
         */
        async function loadWaTemplates() {
            try {
                waTemplatesLoading.value = true
                const response = await axios.post('/api/whatsapp/', {
                    action: 'getWhatsAppTemplates'
                })
                if (response.data.success) {
                    const templates = response.data.payload?.templates || []
                    waTemplates.value = templates

                    // Zugeordnetes Faktura-Template aus Config waehlen
                    const configTplId = Number(oserp.session?.company_config?.defaults_oserp?.whatsapp_tpl_faktura || 0)
                    const matched = configTplId > 0 ? templates.find(t => t.id === configTplId) : null
                    waSelectedTemplate.value = matched || templates.find(t => t.template_type === 'document') || null
                } else {
                    waTemplates.value = []
                }
            } catch (e) {
                console.error('Fehler beim Laden der WhatsApp-Templates:', e)
                waTemplates.value = []
            } finally {
                waTemplatesLoading.value = false
            }
        }

        /**
         * Extrahiert Platzhalter aus Template-Body und befuellt bekannte Parameter
         */
        function initTemplateParams(template) {
            if (!template?.body_text) {
                waTemplateParams.value = []
                return
            }
            const common = faktura.data?.common || {}
            const customer = faktura.data?.customer || {}
            const docNumber = common.invnumber || common.ordnumber || common.quonumber || common.donumber || ''
            const grossAmount = accounting.calculatedGrossAmount.value || common.amount || 0

            // Anrede + Nachname (z.B. "Herr Müller")
            const greeting = customer.greeting || ''
            const name = customerName.value || ''
            const salutation = greeting ? `${greeting} ${name}`.trim() : name

            // Dokumenttyp mit Artikel + Nummer (z.B. "Ihre Rechnung Nr. 12345")
            const docTypeArticleMap = {
                invoice: 'Ihre Rechnung',
                quotation: 'Ihr Angebot',
                order: 'Ihr Auftrag',
                delivery_order: 'Ihr Lieferschein'
            }
            const docTypeWithArticle = docTypeArticleMap[fakturaType.value] || t(`FakturaView.dokumentTypes.${fakturaType.value}`)
            const docRef = docNumber ? `${docTypeWithArticle} Nr. ${docNumber}` : docTypeWithArticle

            // Platzhalter {{1}}, {{2}}, ... extrahieren
            const placeholders = template.body_text.match(/\{\{\d+\}\}/g) || []
            const unique = [...new Set(placeholders)]

            // Bekannte Parameter auto-befuellen
            const autoFill = {
                '{{1}}': salutation,
                '{{2}}': docRef,
                '{{3}}': typeof grossAmount === 'number'
                    ? grossAmount.toLocaleString(locale.value === 'de' ? 'de-DE' : 'en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })
                    : String(grossAmount)
            }

            const paramLabels = {
                '{{1}}': t('FakturaView.dialogs.sendWhatsApp.paramSalutation'),
                '{{2}}': t('FakturaView.dialogs.sendWhatsApp.paramDocRef'),
                '{{3}}': t('FakturaView.dialogs.sendWhatsApp.paramAmount')
            }

            waTemplateParams.value = unique.map(ph => ({
                placeholder: ph,
                label: paramLabels[ph] || `${t('FakturaView.dialogs.sendWhatsApp.paramGeneric')} ${ph}`,
                value: autoFill[ph] || ''
            }))
        }

        /**
         * Oeffnet den WhatsApp-Dialog mit vorausgefuellten Werten
         */
        function sendWhatsApp() {
            const common = faktura.data?.common || {}
            const docTypeLabel = t(`FakturaView.dokumentTypes.${fakturaType.value}`)
            const docNumber = common.invnumber || common.ordnumber || common.quonumber || common.donumber || ''

            // Telefonnummer: Handynummer bevorzugen (kein WhatsApp auf Festnetz)
            const firstMobile = waPhoneOptions.value.find(p => p.mobile)
            waDialogPhone.value = firstMobile?.value || waPhoneOptions.value[0]?.value || contactPhone1.value || ''

            // Nachricht
            waDialogMessage.value = t('FakturaView.dialogs.sendWhatsApp.defaultMessage', {
                type: docTypeLabel,
                number: docNumber
            })

            // Anhang-Name: Firmenname-Dokumenttyp-Nummer
            const companyName = oserp.session.company_config?.defaults?.company || 'Dokument'
            waDialogAttachmentName.value = `${companyName}-${docTypeLabel}-${docNumber}.pdf`.replace(/\s+/g, '_')

            // Template laden und automatisch waehlen
            waSelectedTemplate.value = null
            waTemplateParams.value = []
            loadWaTemplates()

            // Sendezeit: tagsüber leer (sofort), nachts der nächste Morgen
            waSendAt.value = nightDefaultSendAt()
            waDialogVisible.value = true
        }

        /**
         * Sendet das Dokument per WhatsApp mit PDF-Anhang
         */
        /**
         * Erzeugt das PDF und sendet es als WhatsApp-Template-Nachricht.
         * Nutzt waSelectedTemplate / waTemplateParams / waDialogAttachmentName.
         * Liefert true bei Erfolg, wirft bei Fehlern (Aufrufer meldet).
         */
        async function performWhatsAppSend(phone, sendAt = '') {
            if (!waSelectedTemplate.value) {
                throw new Error(t('FakturaView.faktura.whatsappNoTemplate'))
            }

            const pdfBase64 = await faktura.generatePDFBase64(
                fakturaId.value,
                fakturaType.value,
                selectedTemplate.value,
                selectedPrinter.value?.id ?? null
            )

            const common = faktura.data?.common || {}
            const customerId = common.customer_id || common.vendor_id || 0
            const paramValues = waTemplateParams.value.map(p => p.value)

            // Template + Dokument in einem Call senden
            const message = {
                to: phone,
                customer_id: customerId,
                document_base64: pdfBase64,
                filename: waDialogAttachmentName.value,
                template_id: waSelectedTemplate.value.id,
                parameters: paramValues,
                // Verknüpfung zum Beleg für die Versandanzeige
                record_table: recordTable.value,
                record_id: fakturaId.value ? Number(fakturaId.value) : null
            }

            // Später senden: Das PDF von jetzt geht zum gewählten Zeitpunkt hinaus
            if (sendAt) {
                const planned = await scheduleMessage('whatsapp_document', sendAt, { ...message, customer_name: common.customer_name || common.vendor_name || '' })
                if (!planned.ok) throw new Error(planned.error)
                return 'scheduled'
            }

            const response = await axios.post('/api/whatsapp/', { action: 'sendWhatsAppDocument', ...message })

            if (!response.data.success) {
                throw new Error(response.data.text || t('FakturaView.faktura.whatsappError'))
            }

            // WhatsApp nicht zustellbar → das Backend hat eine SMS mit Link geschickt
            // (Hinweis kommt global aus main.js)
            const fallback = response.data.payload?.sms_fallback
            addSentLogEntry({
                channel: fallback ? 'sms' : 'whatsapp',
                recipient: fallback?.phone || phone,
                subject: waDialogAttachmentName.value
            })
            return fallback ? 'sms' : true
        }

        /**
         * Sendet das Dokument per WhatsApp mit PDF-Anhang (aus dem Dialog)
         */
        async function onWhatsAppSend(waData) {
            try {
                pdfLoading.value = true
                const result = await performWhatsAppSend(waData.phone, waData.send_at || '')
                if (result !== 'sms' && result !== 'scheduled') toasts.success(t('FakturaView.faktura.whatsappSent'))
            } catch (e) {
                console.error('Fehler beim WhatsApp-Versand:', e)
                alerts.error(e?.message || t('FakturaView.faktura.whatsappError'))
            } finally {
                pdfLoading.value = false
                waDialogVisible.value = false
            }
        }

        // ===== Beleg per SMS =====
        // Text frei änderbar, PDF als Link ({link}); Versand über sendSmsDocument,
        // die SMS erscheint in der Versandanzeige und im SMS-Verlauf des Kunden.
        const { smsConfig, loadSmsConfig } = useSmsConfig()
        loadSmsConfig()
        const smsDialogVisible = ref(false)
        const smsDialogPhone = ref('')
        const smsDialogText = ref('')
        const smsDialogAttachmentName = ref('')
        const smsSending = ref(false)

        function openSmsDialog() {
            const common = faktura.data?.common || {}
            const customer = faktura.data?.customer || {}
            const type = fakturaType.value
            const docTypeLabel = t(`FakturaView.dokumentTypes.${type}`)
            const docNumber = common.invnumber || common.ordnumber || common.quonumber || common.donumber || ''
            const grossAmount = Number(accounting.calculatedGrossAmount.value || common.amount || 0)
            const salutation = [customer.greeting, customerName.value].filter(Boolean).join(' ').trim()
            const docRefKey = `FakturaView.dialogs.sendSms.docRef.${type}`
            const docRef = t(docRefKey, { number: docNumber }) !== docRefKey
                ? t(docRefKey, { number: docNumber })
                : `${docTypeLabel} ${docNumber}`.trim()
            const company = oserp.session.company_config?.defaults?.company || ''

            smsDialogPhone.value = (waPhoneOptions.value.find(p => p.mobile) || waPhoneOptions.value[0])?.value || contactPhone1.value || ''
            smsDialogText.value = t(grossAmount ? 'FakturaView.dialogs.sendSms.defaultText' : 'FakturaView.dialogs.sendSms.defaultTextNoAmount', {
                salutation: salutation ? ' ' + salutation : '',
                docRef,
                amount: grossAmount.toLocaleString(locale.value, { style: 'currency', currency: 'EUR' }),
                company,
                link: '{link}',
            }).trim()
            smsDialogAttachmentName.value = `${company || 'Dokument'}-${docTypeLabel}-${docNumber}.pdf`.replace(/\s+/g, '_')
            smsDialogVisible.value = true
        }

        async function onSmsSend({ phone, text, send_at }) {
            smsSending.value = true
            try {
                const pdfBase64 = await faktura.generatePDFBase64(
                    fakturaId.value,
                    fakturaType.value,
                    selectedTemplate.value,
                    selectedPrinter.value?.id ?? null
                )
                const common = faktura.data?.common || {}
                const message = {
                    to: phone,
                    message: text,
                    customer_id: common.customer_id || common.vendor_id || 0,
                    document_base64: pdfBase64,
                    filename: smsDialogAttachmentName.value,
                    record_table: recordTable.value,
                    record_id: fakturaId.value ? Number(fakturaId.value) : null,
                }
                // Später senden: Das PDF von jetzt geht zum gewählten Zeitpunkt als Link hinaus
                if (send_at) {
                    const planned = await scheduleMessage('sms_document', send_at, message)
                    if (!planned.ok) throw new Error(planned.error)
                    smsDialogVisible.value = false
                    return
                }
                const response = await axios.post('/api/sms/', { action: 'sendSmsDocument', ...message })
                if (!response.data.success) {
                    const code = response.data.payload?.seven_code || response.data.text
                    const key = 'SmsChat.errors.' + code
                    throw new Error(t(key) !== key ? t(key) : (response.data.payload?.error || t('FakturaView.faktura.smsError')))
                }
                addSentLogEntry({ channel: 'sms', recipient: response.data.payload?.phone || phone, subject: smsDialogAttachmentName.value })
                toasts.success(t('FakturaView.faktura.smsSent'))
                smsDialogVisible.value = false
            } catch (e) {
                alerts.error(e?.message || t('FakturaView.faktura.smsError'))
            } finally {
                smsSending.value = false
            }
        }

        /**
         * Auto-Versand beim Drucken: schickt den Beleg auf den konfigurierten Kanälen,
         * aber je Kanal nur einmal — ein zweiter Ausdruck schreibt den Kunden nicht erneut an.
         * Kanäle ohne Empfängerdaten werden übersprungen und gemeldet.
         */
        async function autoSendAfterPrint() {
            if (!fakturaId.value || !autoSendChannels.value.length) return

            for (const channel of autoSendChannels.value) {
                const label = t(channel === 'email' ? 'FakturaView.faktura.sent.channelEmail' : 'FakturaView.faktura.sent.channelWhatsapp')

                if (sentLog.value.some(e => e.channel === channel)) {
                    toasts.info(t('FakturaView.faktura.autoSend.alreadySent', { channel: label }))
                    continue
                }

                try {
                    if (channel === 'email') {
                        const d = buildEmailDefaults()
                        if (!d.to) {
                            toasts.warning(t('FakturaView.faktura.autoSend.noRecipient', { channel: label }))
                            continue
                        }
                        await performEmailSend(d, d.attachmentName)
                        toasts.success(t('FakturaView.faktura.autoSend.sent', { channel: label, recipient: d.to }))
                    } else {
                        const firstMobile = waPhoneOptions.value.find(p => p.mobile)
                        const phone = firstMobile?.value || ''
                        if (!phone) {
                            toasts.warning(t('FakturaView.faktura.autoSend.noRecipient', { channel: label }))
                            continue
                        }
                        const common = faktura.data?.common || {}
                        const docTypeLabel = t(`FakturaView.dokumentTypes.${fakturaType.value}`)
                        const docNumber = common.invnumber || common.ordnumber || common.quonumber || common.donumber || ''
                        const companyName = oserp.session.company_config?.defaults?.company || 'Dokument'
                        waDialogAttachmentName.value = `${companyName}-${docTypeLabel}-${docNumber}.pdf`.replace(/\s+/g, '_')
                        await loadWaTemplates()
                        initTemplateParams(waSelectedTemplate.value)
                        await performWhatsAppSend(phone)
                        toasts.success(t('FakturaView.faktura.autoSend.sent', { channel: label, recipient: phone }))
                    }
                } catch (e) {
                    console.error('Auto-Versand fehlgeschlagen:', channel, e)
                    toasts.error(t('FakturaView.faktura.autoSend.failed', { channel: label, error: e?.message || '' }))
                }
            }
        }

        // Template-Parameter initialisieren bei Auswahl
        watch(waSelectedTemplate, (tpl) => {
            initTemplateParams(tpl)
        })

        // ===== DHL Versand =====
        const dhlDialogVisible = ref(false)
        const dhlWeight = ref('')
        const dhlProduct = ref('V01PAK')
        const dhlLength = ref('')
        const dhlWidth = ref('')
        const dhlHeight = ref('')
        const dhlLoading = ref(false)
        const dhlExistingShipments = ref([])
        const dhlRecipientDisplay = ref('')

        const dhlProducts = [
            { value: 'V01PAK', title: 'DHL Paket' },
            { value: 'V53WPAK', title: 'DHL Paket International' },
            { value: 'V62WP', title: 'DHL Warenpost' },
            { value: 'V66WPI', title: 'DHL Warenpost International' }
        ]

        /**
         * Oeffnet den DHL-Dialog
         */
        function openDhlDialog() {
            const common = faktura.data?.common || {}
            const customer = faktura.data?.customer || {}

            // Empfaenger-Anzeige
            const name = customerName.value || customer.name || ''
            const street = customer.street || ''
            const zipCity = [customer.zipcode, customer.city].filter(Boolean).join(' ')
            dhlRecipientDisplay.value = [name, street, zipCity].filter(Boolean).join(', ')

            // Standard-Produkt aus Config
            const defaultProduct = oserp.getClientDefaultValue('dhl_default_product', 'V01PAK')
            dhlProduct.value = defaultProduct || 'V01PAK'

            // Felder zuruecksetzen
            dhlWeight.value = ''
            dhlLength.value = ''
            dhlWidth.value = ''
            dhlHeight.value = ''

            // Bestehende Sendungen laden
            loadDhlShipments()

            dhlDialogVisible.value = true
        }

        /**
         * Bestehende DHL-Sendungen zum aktuellen Beleg laden
         */
        async function loadDhlShipments() {
            try {
                const response = await axios.post('/api/dhl/', {
                    action: 'getDhlShipments',
                    record_id: fakturaId.value,
                    record_type: fakturaType.value
                })
                if (response.data.success) {
                    dhlExistingShipments.value = response.data.payload?.shipments || []
                }
            } catch (e) {
                console.error('Fehler beim Laden der DHL-Sendungen:', e)
            }
        }

        /**
         * DHL-Label erstellen
         */
        async function onDhlCreate() {
            try {
                dhlLoading.value = true
                const response = await axios.post('/api/dhl/', {
                    action: 'createDhlLabel',
                    record_id: fakturaId.value,
                    record_type: fakturaType.value,
                    weight: parseFloat(dhlWeight.value),
                    product: dhlProduct.value,
                    length: dhlLength.value ? parseInt(dhlLength.value) : null,
                    width: dhlWidth.value ? parseInt(dhlWidth.value) : null,
                    height: dhlHeight.value ? parseInt(dhlHeight.value) : null
                })

                if (response.data.success) {
                    const payload = response.data.payload
                    toasts.success(t('FakturaView.dialogs.dhl.success', { shipmentNo: payload.shipment_no }))

                    // Label-PDF zum Download anbieten
                    if (payload.label_b64) {
                        const link = document.createElement('a')
                        link.href = 'data:application/pdf;base64,' + payload.label_b64
                        link.download = `DHL-Label-${payload.shipment_no}.pdf`
                        link.click()
                    }

                    // Liste aktualisieren
                    loadDhlShipments()
                } else {
                    const detail = response.data.text || ''
                    alerts.error(detail || t('FakturaView.dialogs.dhl.error'))
                }
            } catch (e) {
                console.error('Fehler beim DHL-Label-Erstellen:', e)
                alerts.error(t('FakturaView.dialogs.dhl.error'))
            } finally {
                dhlLoading.value = false
            }
        }

        /**
         * Bestehendes DHL-Label herunterladen
         */
        async function downloadDhlLabel(shipmentNo) {
            try {
                const response = await axios.post('/api/dhl/', {
                    action: 'getDhlLabelPdf',
                    shipment_no: shipmentNo
                })
                if (response.data.success && response.data.payload?.label_b64) {
                    const link = document.createElement('a')
                    link.href = 'data:application/pdf;base64,' + response.data.payload.label_b64
                    link.download = `DHL-Label-${shipmentNo}.pdf`
                    link.click()
                }
            } catch (e) {
                console.error('Fehler beim Label-Download:', e)
            }
        }

        /**
         * DHL-Sendung stornieren
         */
        async function onDhlDelete(shipmentNo) {
            try {
                const response = await axios.post('/api/dhl/', {
                    action: 'deleteDhlLabel',
                    shipment_no: shipmentNo
                })
                if (response.data.success) {
                    toasts.success(t('FakturaView.dialogs.dhl.deleted'))
                    loadDhlShipments()
                } else {
                    alerts.error(response.data.text || t('FakturaView.dialogs.dhl.error'))
                }
            } catch (e) {
                console.error('Fehler beim DHL-Storno:', e)
            }
        }

        // KI-Positionsvorschläge
        const aiModels = aiModelStore()
        const showAiSuggest = computed(() => fakturaType.value === 'order' && !!vehicle)
        const aiLoading = ref(false)
        const aiDialogVisible = ref(false)
        const aiSuggestedItems = ref([])

        async function onAiSuggest() {
            const oeId = await ensureOrderAndGetId()
            if (!oeId) return
            aiLoading.value = true
            try {
                const response = await axios.post('/api/lxcars/', {
                    action: 'suggestPositions',
                    oe_id: oeId,
                    // Modellwahl des Benutzers am Prompt, gilt nur fuer seine Sitzung
                    ai_model: aiModels.requestModel('ai_positions')
                }, { timeout: 60000 })
                const data = response.data
                if (!data.success) {
                    const detail = typeof data.payload === 'string' ? data.payload : ''
                    toasts.error(t('FakturaView.faktura.aiError') + (detail ? '\n' + detail : ''))
                    return
                }
                const suggestions = data.payload.suggested_items || []
                if (suggestions.length > 0) {
                    aiSuggestedItems.value = suggestions
                    aiDialogVisible.value = true
                } else {
                    toasts.info(t('FakturaView.faktura.aiNoSuggestions'))
                }
            } catch {
                toasts.error(t('FakturaView.faktura.aiError'))
            } finally {
                aiLoading.value = false
            }
        }

        async function onAiConfirmed(selectedItems) {
            try {
                const response = await axios.post('/api/lxcars/', {
                    action: 'addSuggestedItems',
                    oe_id: fakturaId.value,
                    items: selectedItems
                })
                if (response.data.success) {
                    toasts.success(t('FakturaView.faktura.aiPositionsAdded', { count: selectedItems.length }))
                    await faktura.fetchFakturaData(fakturaId.value, fakturaType.value)
                    if (faktura.data) {
                        fakturaItems.value = (faktura.data.positions || []).map(item => {
                            let buchungsziel = item.buchungsziel
                            if (typeof buchungsziel === 'string') {
                                try { buchungsziel = JSON.parse(buchungsziel) }
                                catch (e) { buchungsziel = null }
                            }
                            return { ...item, buchungsziel, localArticleList: [], localArticleLoading: false }
                        })
                        fakturaItems.value.push(items.createEmptyItem())
                    }
                } else {
                    toasts.error(t('FakturaView.faktura.aiPositionsError'))
                }
            } catch {
                toasts.error(t('FakturaView.faktura.aiPositionsError'))
            } finally {
                aiDialogVisible.value = false
            }
        }

        return {
            onRecurringInvoicesCreated,
            sentLog,
            postalDialogVisible, openPostalDialog, onPostalSent,
            sentCounts,
            autoSendHint,
            invoiceStatus,
            confirmationStatus, confirmDialog, confirmBusy, openConfirmDialog, submitOrderConfirmation,
            dismissConfirmationSuggestion, revokeOrderConfirmation, openConfirmationSource,
            openLinkedInvoice,
            t,
            oserp,
            faktura,
            fakturaType,
            fakturaId,
            isVendor,
            hasCustomer,
            fakturaItems,
            itemsTableRef,
            instructionsRef,
            maengelRef,
            orderImagesRef,
            vehicleSectionRef,
            customerList,
            articleList,
            articleLoading,
            deliveryAddressList,
            billingAddressList,
            currencyList,
            taxZoneList,
            languageList,
            departmentList,
            employeeList,
            printerList,
            templateList,
            selectedTemplate,
            selectedPrinter,
            pdfLoading,
            paymentTermList,
            deliveryTermList,
            paymentAccList,
            contactPhone1,
            contactPhone2,
            contactEmail,
            contactLabel,
            customerName,
            phoneNumbers,
            phoneEntries,
            phoneDragEnabled,
            creditLimit,
            customerNotes,
            compactView,
            compactDocNumber,
            compactTransdate,
            compactEmployeeName,
            switchToWhatsAppTabFromFaktura,
            paymentList,
            // Composables
            accounting,
            vehicle,
            items,
            // Orchestrierung
            ensureOrderAndGetId,
            focusNewPosition,
            saveAllItems,
            toggleClosed,
            onFakturaFieldChange,
            onTaxIncludedChange,
            onCustomerChange,
            instructionsIncompleteDialog,
            maintenanceIncompleteDialog,
            validateMaintenanceBeforeComplete,
            kmPlausibilityDialog,
            kmSourceHref,
            // Actions
            saveFaktura,
            closeView,
            reuseFaktura,
            createQuotationFromFaktura,
            createOrderFromFaktura,
            createDeliveryOrderFromFaktura,
            createInvoiceFromFaktura,
            createCreditNoteFromFaktura,
            cancelFaktura,
            confirmStorno,
            showStornoDialog,
            createSupplierInquiryFromFaktura,
            createSupplierOrderFromFaktura,
            createComplaintFromFaktura,
            saveAsDraft,
            historyOpen,
            openHistoryRecord,
            setFollowUp,
            editFollowUp,
            saveFollowUp,
            markFollowUpDone,
            openFollowUps,
            followUpDialogOpen,
            followUpEditItem,
            followUpEmployees,
            followUpContextLink,
            onVoiceVehicle,
            exportXInvoice,
            selectPrinter,
            sumupEnabled,
            terminal,
            cardPayments,
            onTerminalReprint,
            sendToTerminal,
            cancelTerminal,
            selectTemplate,
            printFaktura,
            showPdfPreview,
            sendEmail,
            emailDialogVisible,
            emailDialogTo,
            emailDialogCc,
            emailDialogBcc,
            emailDialogSubject,
            emailDialogBody,
            emailDialogAttachmentName,
            onEmailSend,
            // WhatsApp
            sendWhatsApp,
            // SMS
            smsConfig,
            smsDialogVisible,
            smsDialogPhone,
            smsDialogText,
            smsDialogAttachmentName,
            smsSending,
            openSmsDialog,
            onSmsSend,
            // DHL
            dhlEnabled,
            shopEnabled,
            portals,
            dhlDialogVisible,
            dhlWeight,
            dhlProduct,
            dhlProducts,
            dhlLength,
            dhlWidth,
            dhlHeight,
            dhlLoading,
            dhlExistingShipments,
            dhlRecipientDisplay,
            openDhlDialog,
            onDhlCreate,
            downloadDhlLabel,
            onDhlDelete,
            waDialogVisible,
            waSendAt,
            waDialogPhone,
            waDialogAttachmentName,
            waPhoneOptions,
            waSelectedTemplate,
            waTemplateParams,
            waRenderedPreview,
            onWhatsAppSend,
            openVehicleEdit,
            showOnDisplay,
            wallDisplayActive,
            turnWallDisplayPage,
            silverdatImport,
            silverdatFileInput,
            onSilverdatFileSelect,
            onImportSilverdat,
            onSilverdatImport,
            onSilverdatClose,
            gutachtenImport,
            gutachtenFileInput,
            onGutachtenFileSelect,
            onImportGutachten,
            onGutachtenImport,
            onGutachtenClose,
            weroniDialogVisible,
            abtretungDialogVisible,
            weroniLoading,
            weroniSending,
            weroniError,
            weroniData,
            weroniPhone,
            onWeroniReview,
            onWeroniRerun,
            onWeroniSendEmail,
            onWeroniSendWhatsApp,
            markWeroniCommunicated,
            // KI-Positionsvorschläge
            showAiSuggest,
            aiLoading,
            aiDialogVisible,
            aiSuggestedItems,
            onAiSuggest,
            onAiConfirmed,
            specialDialogVisible,
            showSpecialButton,
            wallDisplayEnabled,
            mechanicModeEnabled,
            wartungEnabled,
            partSearchVisible,
            onPartSearchTake,
            partsRequestsList,
            recentVendorsList,
            onRequestPart,
            onOrderPart,
            onRevertPart,
            onDeletePart,
            onPhotoPart,
            photoDialog,
            closePhotoDialog,
            openFullscreen,
            onPhotoFileSelected,
            deletePhoto,
            openSpecialDialog
        }
    }
})
</script>

<style scoped>
.phone-drag {
    cursor: move;
}
/* ============================================
   FAKTURA VIEW - PROFESSIONELLES LAYOUT
   ============================================ */

/* Container */
.faktura-container {
    padding: 24px;
    max-width: 1800px;
}

/* Sektionen mit einheitlichem Abstand */
.faktura-section {
    margin-bottom: 24px;
}

.faktura-section:last-child {
    margin-bottom: 0;
}

.faktura-section--sent {
    margin-top: -8px;
    margin-bottom: 16px;
}

.section-disabled {
    pointer-events: none;
    opacity: 0.45;
    user-select: none;
}

/* ============================================
   CARD STYLING - EINHEITLICH
   ============================================ */

.faktura-card {
    height: 100%;
    border-radius: 8px;
}

.faktura-card__header {
    padding: 14px 16px !important;
    background-color: var(--oserp-section-head-bg);
    font-size: 14px;
    font-weight: 600;
    color: #333;
    display: flex;
    align-items: center;
}

.faktura-card__body {
    padding: 16px !important;
}

/* ============================================
   INPUT FELDER
   ============================================ */

.faktura-card__body :deep(.v-input) {
    flex: unset;
    grid-template-rows: auto !important;
}

.faktura-card__body :deep(.v-input__details) {
    display: none !important;
}

.faktura-card__body :deep(.v-field--variant-outlined) {
    --v-field-padding-start: 12px;
    --v-field-padding-end: 12px;
}
</style>
