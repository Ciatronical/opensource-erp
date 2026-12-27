<!-- src/features/shop/components/shop-shipping.config.vue -->
<!--
    Versandarten, Länderzonen und Preise — dev/shop-versand.md, Schritt 4.
    Eigene Ansicht im Shop-Menü (src/features/shop/views/shop.shipping.vue);
    bis dahin stand die Karte in der Firmenkonfiguration (Reiter Shop).

    Eine Versandart hat einen Anbieter (Lieferant, oder allgemein), einen
    eigenen Versandartikel, den sie verwaltet (Nummer, Bezeichnung auf der
    Rechnung, Buchungsgruppe für Erlöskonto und Steuer; immer eine
    Dienstleistung, nie im Shop angeboten),
    einen Rang (bei verschiedenen zugeordneten Versandarten gilt die
    ranghöchste), Grenzen für Gewicht und Abmessungen und Preisstufen je
    Kanal, Zone, Gewicht und Stückzahl.

    Postleitzahlgebiete (dev/shop-versand.md, 2026-12-10): Eine Zone kann ein
    Land auf Postleitzahlen begrenzen — je Land eine Liste von Anfangsstücken;
    eingegebene Bereiche zerlegt die Maske (utils/zipcode-prefixes.js). Eine
    Versandart mit Anbieter lässt sich allen seinen Artikeln auf einmal
    zuordnen (Sammelzuweisung).

    Gespeichert wird verzögert nach jeder Änderung, wie in den übrigen Karten.
    Versandarten und Zonen liegen in eigenen Tabellen; die Karte lädt und
    speichert deshalb selbst über die Shop-API.
-->
<template>
    <div>
        <v-row v-if="mitUeberschrift" class="mt-6 mb-2">
            <v-col cols="12">
                <h3 class="text-h6 text-primary">{{ t('ShopView.shippingConfig.title') }}</h3>
                <v-divider class="mt-2" />
            </v-col>
        </v-row>

        <div class="text-body-2 text-medium-emphasis mb-3">{{ t('ShopView.shippingConfig.intro') }}</div>

        <v-alert v-if="fehler" type="error" variant="tonal" density="compact" class="mb-3">{{ fehler }}</v-alert>
        <div v-else-if="laedt" class="d-flex align-center pa-2">
            <v-progress-circular indeterminate size="20" width="2" class="mr-2" />
        </div>

        <template v-else>
            <!-- ── Länderzonen ── (die id-Anker nutzt die Seitennavigation der
                 Ansicht „Versandarten“, siehe gliederung) -->
            <div id="versand-zonen" class="versand-anker d-flex align-center mt-2 mb-1">
                <div class="text-subtitle-1 font-weight-medium">{{ t('ShopView.shippingConfig.zones') }}</div>
                <v-spacer />
                <v-btn size="small" variant="text" prepend-icon="mdi-plus" @click="zoneNeu">
                    {{ t('ShopView.shippingConfig.addZone') }}
                </v-btn>
            </div>
            <div class="text-caption text-medium-emphasis mb-2">{{ t('ShopView.shippingConfig.zonesHint') }}</div>

            <v-card v-for="zone in zonen" :id="`versand-zone-${zone.schluessel}`" :key="zone.schluessel" variant="outlined" class="versand-anker mb-2">
                <v-card-text class="py-2">
                    <v-row dense align="center">
                        <v-col cols="12" sm="4" class="py-1">
                            <v-text-field
                                v-model="zone.description"
                                :label="t('ShopView.shippingConfig.description')"
                                :rules="[pflicht]"
                                variant="outlined"
                                density="compact"
                                hide-details="auto"
                                autocomplete="off"
                            />
                        </v-col>
                        <v-col cols="12" sm="7" class="py-1">
                            <v-autocomplete
                                v-model="zone.countries"
                                :items="landAuswahl"
                                :label="t('ShopView.shippingConfig.countries')"
                                :error-messages="zone.countries.length ? [] : [t('ShopView.shippingConfig.countriesRequired')]"
                                multiple
                                chips
                                closable-chips
                                variant="outlined"
                                density="compact"
                                hide-details="auto"
                            />
                        </v-col>
                        <v-col cols="12" sm="1" class="py-1 d-flex justify-end align-center">
                            <v-progress-circular v-if="zone.speichert" indeterminate size="16" width="2" class="mr-1" />
                            <v-btn
                                icon="mdi-delete-outline"
                                size="small"
                                variant="text"
                                color="error"
                                :title="t('ShopView.shippingConfig.deleteZone')"
                                @click="loeschenFragen('zone', zone)"
                            />
                        </v-col>
                    </v-row>

                    <!-- Postleitzahlgebiete: je Land der Zone eine Liste von Anfangsstücken -->
                    <div class="d-flex align-center flex-wrap ga-2">
                        <v-btn
                            size="small"
                            variant="text"
                            :prepend-icon="zone.plzOffen ? 'mdi-chevron-up' : 'mdi-map-marker-radius-outline'"
                            :disabled="!zone.countries.length"
                            @click="plzUmschalten(zone)"
                        >
                            {{ t('ShopView.shippingConfig.zipcodes') }}
                        </v-btn>
                        <v-chip
                            v-for="land in plzLaender(zone)"
                            :key="land"
                            size="x-small"
                            variant="tonal"
                            @click="plzOeffnen(zone, land)"
                        >
                            {{ t('ShopView.shippingConfig.zipcodesChip', { country: land, count: zone.zipcodes[land].length }) }}
                        </v-chip>
                    </div>
                    <v-expand-transition>
                        <div v-if="zone.plzOffen && zone.countries.length">
                            <div class="text-caption text-medium-emphasis mb-2">{{ t('ShopView.shippingConfig.zipcodesHint') }}</div>
                            <v-row dense>
                                <v-col cols="12" sm="4" class="py-1">
                                    <v-select
                                        v-model="zone.plzLand"
                                        :items="landAuswahl.filter(l => zone.countries.includes(l.value))"
                                        :label="t('ShopView.shippingConfig.zipcodesCountry')"
                                        variant="outlined"
                                        density="compact"
                                        hide-details
                                        @update:model-value="plzTextSetzen(zone)"
                                    />
                                </v-col>
                                <v-col cols="12" sm="8" class="py-1">
                                    <v-textarea
                                        v-model="zone.plzText"
                                        :label="t('ShopView.shippingConfig.zipcodesList')"
                                        :placeholder="t('ShopView.shippingConfig.zipcodesWholeCountry')"
                                        persistent-placeholder
                                        :error-messages="zone.plzUngueltig.length
                                            ? [t('ShopView.shippingConfig.zipcodesInvalid', { entries: zone.plzUngueltig.join(', ') })]
                                            : []"
                                        :disabled="!zone.plzLand"
                                        rows="2"
                                        auto-grow
                                        variant="outlined"
                                        density="compact"
                                        hide-details="auto"
                                        autocomplete="off"
                                        @blur="plzUebernehmen(zone)"
                                    />
                                </v-col>
                            </v-row>
                        </div>
                    </v-expand-transition>
                </v-card-text>
            </v-card>
            <div v-if="!zonen.length" class="text-caption text-medium-emphasis mb-2">{{ t('ShopView.shippingConfig.noZones') }}</div>

            <!-- Platz zwischen Länderzonen und Versandarten, etwa für die
                 Lieferzeiten der Ansicht „Versandarten“ -->
            <slot name="nach-zonen" />

            <!-- ── Versandarten ── -->
            <div id="versand-arten" class="versand-anker d-flex align-center mt-6 mb-1">
                <div class="text-subtitle-1 font-weight-medium">{{ t('ShopView.shippingConfig.methods') }}</div>
                <v-spacer />
                <v-btn size="small" variant="text" prepend-icon="mdi-plus" @click="methodeNeu">
                    {{ t('ShopView.shippingConfig.addMethod') }}
                </v-btn>
            </div>

            <v-alert v-if="!methoden.some(m => m.active && m.id)" type="warning" variant="tonal" density="compact" class="mb-2">
                {{ t('ShopView.shippingConfig.noActiveMethod') }}
            </v-alert>

            <v-card v-for="methode in methoden" :id="`versand-art-${methode.schluessel}`" :key="methode.schluessel" variant="outlined" class="versand-anker mb-3">
                <v-card-item>
                    <v-card-title class="text-subtitle-1 d-flex align-center">
                        <v-icon icon="mdi-truck-delivery-outline" class="mr-2" />
                        {{ methode.description || t('ShopView.shippingConfig.newMethod') }}
                        <v-chip v-if="methode.parts" size="x-small" variant="tonal" class="ml-2">
                            {{ t('ShopView.shippingConfig.assignedParts', { count: methode.parts }) }}
                        </v-chip>
                        <v-spacer />
                        <v-progress-circular v-if="methode.speichert" indeterminate size="16" width="2" class="mr-2" />
                        <v-switch
                            v-model="methode.active"
                            :label="t('ShopView.shippingConfig.active')"
                            color="primary"
                            density="compact"
                            hide-details
                            class="mr-2"
                        />
                        <v-btn
                            icon="mdi-delete-outline"
                            size="small"
                            variant="text"
                            color="error"
                            :title="t('ShopView.shippingConfig.deleteMethod')"
                            @click="loeschenFragen('methode', methode)"
                        />
                    </v-card-title>
                </v-card-item>

                <v-card-text class="pt-0">
                    <!-- Gespeichert wird automatisch, aber erst mit vollständigen Pflichtangaben.
                         Ohne diesen Hinweis blieb eine neue Versandart ohne Preis still ungespeichert. -->
                    <v-alert
                        v-if="!methodeGueltig(methode)"
                        type="info"
                        variant="tonal"
                        density="compact"
                        class="mb-3"
                    >
                        {{ t('ShopView.shippingConfig.notSavedMissing', { fields: methodeFehlt(methode).join(', ') }) }}
                    </v-alert>
                    <v-row dense>
                        <v-col cols="12" sm="6" md="4" class="py-1">
                            <v-text-field
                                v-model="methode.description"
                                :label="t('ShopView.shippingConfig.description')"
                                :rules="[pflicht]"
                                variant="outlined"
                                density="compact"
                                hide-details="auto"
                                autocomplete="off"
                            />
                        </v-col>
                        <v-col cols="12" sm="6" md="4" class="py-1">
                            <v-autocomplete
                                v-model="methode.vendor_id"
                                :items="anbieterAuswahl"
                                :label="t('ShopView.shippingConfig.vendor')"
                                :placeholder="t('ShopView.shippingConfig.vendorGeneric')"
                                persistent-placeholder
                                clearable
                                variant="outlined"
                                density="compact"
                                hide-details
                            />
                        </v-col>
                        <v-col cols="6" sm="3" md="2" class="py-1">
                            <v-text-field
                                v-model="methode.rank"
                                type="number"
                                step="1"
                                :label="t('ShopView.shippingConfig.rank')"
                                :hint="t('ShopView.shippingConfig.rankHint')"
                                persistent-hint
                                variant="outlined"
                                density="compact"
                                hide-details="auto"
                            />
                        </v-col>
                        <v-col cols="6" sm="3" md="2" class="py-1">
                            <v-text-field
                                persistent-placeholder
                                v-model="methode.max_weight"
                                type="number"
                                step="0.001"
                                min="0"
                                :label="t('ShopView.shippingConfig.maxWeight')"
                                :suffix="gewichtseinheit"
                                :rules="[grenzePruefen]"
                                variant="outlined"
                                density="compact"
                                hide-details="auto"
                            />
                        </v-col>
                        <v-col cols="6" sm="3" md="2" class="py-1">
                            <v-text-field
                                persistent-placeholder
                                v-model="methode.max_length"
                                type="number"
                                step="0.1"
                                min="0"
                                :label="t('ShopView.shippingConfig.maxLength')"
                                suffix="cm"
                                :rules="[grenzePruefen]"
                                variant="outlined"
                                density="compact"
                                hide-details="auto"
                            />
                        </v-col>
                        <v-col cols="6" sm="3" md="2" class="py-1">
                            <v-text-field
                                persistent-placeholder
                                v-model="methode.max_girth"
                                type="number"
                                step="0.1"
                                min="0"
                                :label="t('ShopView.shippingConfig.maxGirth')"
                                :title="t('ShopView.shippingConfig.maxGirthHint')"
                                suffix="cm"
                                :rules="[grenzePruefen]"
                                variant="outlined"
                                density="compact"
                                hide-details="auto"
                            />
                        </v-col>
                        <!-- Einzelgrenzen und Größe nach Hermes: die Maße des Artikels
                             sortiert — Breite = mittlere, Höhe = kürzeste Seite -->
                        <v-col cols="6" sm="3" md="2" class="py-1">
                            <v-text-field
                                persistent-placeholder
                                v-model="methode.max_width"
                                type="number"
                                step="0.1"
                                min="0"
                                :label="t('ShopView.shippingConfig.maxWidth')"
                                :title="t('ShopView.shippingConfig.maxWidthHint')"
                                suffix="cm"
                                :rules="[grenzePruefen]"
                                variant="outlined"
                                density="compact"
                                hide-details="auto"
                            />
                        </v-col>
                        <v-col cols="6" sm="3" md="2" class="py-1">
                            <v-text-field
                                persistent-placeholder
                                v-model="methode.max_height"
                                type="number"
                                step="0.1"
                                min="0"
                                :label="t('ShopView.shippingConfig.maxHeight')"
                                :title="t('ShopView.shippingConfig.maxHeightHint')"
                                suffix="cm"
                                :rules="[grenzePruefen]"
                                variant="outlined"
                                density="compact"
                                hide-details="auto"
                            />
                        </v-col>
                        <v-col cols="6" sm="3" md="2" class="py-1">
                            <v-text-field
                                persistent-placeholder
                                v-model="methode.max_size"
                                type="number"
                                step="0.1"
                                min="0"
                                :label="t('ShopView.shippingConfig.maxSize')"
                                :title="t('ShopView.shippingConfig.maxSizeHint')"
                                suffix="cm"
                                :rules="[grenzePruefen]"
                                variant="outlined"
                                density="compact"
                                hide-details="auto"
                            />
                        </v-col>

                        <!-- Sammelzuweisung: die Versandart allen Artikeln ihres Anbieters zuordnen -->
                        <v-col v-if="methode.id && methode.vendor_id && methode.vendor_parts" cols="12" class="py-1 d-flex align-center flex-wrap ga-2">
                            <span class="text-body-2">
                                {{ t('ShopView.shippingConfig.vendorParts', { assigned: methode.vendor_parts_assigned, count: methode.vendor_parts }) }}
                            </span>
                            <v-btn
                                size="small"
                                variant="tonal"
                                prepend-icon="mdi-playlist-plus"
                                :loading="methode.zuweist"
                                :disabled="methode.vendor_parts_assigned >= methode.vendor_parts"
                                @click="zuweisenFragen(methode, true)"
                            >
                                {{ t('ShopView.shippingConfig.vendorPartsAssign') }}
                            </v-btn>
                            <v-btn
                                size="small"
                                variant="text"
                                prepend-icon="mdi-playlist-remove"
                                :disabled="!methode.vendor_parts_assigned || methode.zuweist"
                                @click="zuweisenFragen(methode, false)"
                            >
                                {{ t('ShopView.shippingConfig.vendorPartsRemove') }}
                            </v-btn>
                        </v-col>
                    </v-row>

                    <!-- Versandartikel: gehört dieser Versandart, hier verwaltet -->
                    <div class="text-body-2 font-weight-medium mt-3">{{ t('ShopView.shippingConfig.partSection') }}</div>
                    <div class="text-caption text-medium-emphasis mb-1">{{ t('ShopView.shippingConfig.partSectionHint') }}</div>
                    <v-row dense>
                        <v-col cols="12" sm="3" class="py-1">
                            <v-text-field
                                v-model="methode.part.partnumber"
                                :label="t('ShopView.shippingConfig.partnumber')"
                                :placeholder="methode.id ? '' : t('ShopView.shippingConfig.partnumberAuto')"
                                :hint="methode.part.used
                                    ? t('ShopView.shippingConfig.partnumberLocked')
                                    : (!methode.id && methode.part.partnumber === naechsteNummer ? t('ShopView.shippingConfig.partnumberSuggested') : '')"
                                :readonly="methode.part.used"
                                :rules="methode.id ? [pflicht] : []"
                                persistent-hint
                                persistent-placeholder
                                variant="outlined"
                                density="compact"
                                hide-details="auto"
                                autocomplete="off"
                            />
                        </v-col>
                        <v-col cols="12" sm="5" class="py-1">
                            <v-text-field
                                v-model="methode.part.description"
                                :label="t('ShopView.shippingConfig.partDescription')"
                                :rules="[pflicht]"
                                variant="outlined"
                                density="compact"
                                hide-details="auto"
                                autocomplete="off"
                            />
                        </v-col>
                        <v-col cols="12" sm="4" class="py-1">
                            <v-select
                                v-model="methode.part.buchungsgruppen_id"
                                :items="buchungsgruppenAuswahl"
                                :label="t('ShopView.shippingConfig.buchungsgruppe')"
                                :rules="[pflicht]"
                                variant="outlined"
                                density="compact"
                                hide-details="auto"
                            />
                        </v-col>
                    </v-row>

                    <!-- Versandwahl in der Kasse (dev/shop-versand.md, 2026-10-30):
                         was der Kunde zu dieser Versandart liest -->
                    <v-text-field
                        v-model="methode.customer_note"
                        :label="t('ShopView.shippingConfig.customerNote')"
                        :hint="t('ShopView.shippingConfig.customerNoteHint')"
                        persistent-hint
                        variant="outlined"
                        density="compact"
                        autocomplete="off"
                        class="mt-2"
                    />

                    <!-- Freischaltung (Bedeutung 1): nicht freigeschaltet = für Kunden nicht
                         frei wählbar, kommt aber zum Zug, wenn ein Artikel sie vorgibt -->
                    <v-checkbox
                        v-model="methode.selectable"
                        :label="t('ShopView.shippingConfig.selectable')"
                        :hint="t('ShopView.shippingConfig.selectableHint')"
                        persistent-hint
                        color="primary"
                        density="compact"
                        class="mt-1"
                    />

                    <v-checkbox
                        v-model="methode.free_shipping_applies"
                        :label="t('ShopView.shippingConfig.freeShippingApplies')"
                        :hint="t('ShopView.shippingConfig.freeShippingAppliesHint')"
                        persistent-hint
                        color="primary"
                        density="compact"
                        class="mt-1"
                    />

                    <!-- Preisstufen -->
                    <div class="d-flex align-center mt-3">
                        <div class="text-body-2 font-weight-medium">{{ t('ShopView.shippingConfig.rates') }}</div>
                        <v-spacer />
                        <v-btn size="small" variant="text" prepend-icon="mdi-plus" @click="stufeNeu(methode)">
                            {{ t('ShopView.shippingConfig.addRate') }}
                        </v-btn>
                    </div>
                    <div class="text-caption text-medium-emphasis mb-1">
                        {{ t('ShopView.shippingConfig.ratesHint', { art: t(bruttoPreise ? 'ShopView.partCard.gross' : 'ShopView.partCard.net') }) }}
                    </div>
                    <v-alert v-if="!methode.rates.length" type="info" variant="tonal" density="compact" class="mb-1">
                        {{ t('ShopView.shippingConfig.noRates') }}
                    </v-alert>
                    <v-alert v-else-if="doppelteStufe(methode)" type="error" variant="tonal" density="compact" class="mb-1">
                        {{ t('ShopView.shippingConfig.duplicateRate') }}
                    </v-alert>
                    <v-row v-for="(stufe, index) in methode.rates" :key="index" dense align="center">
                        <v-col cols="6" md="2" class="py-1">
                            <v-select
                                v-model="stufe.channel_id"
                                :items="kanalAuswahl"
                                :label="t('ShopView.shippingConfig.channel')"
                                variant="outlined"
                                density="compact"
                                hide-details
                            />
                        </v-col>
                        <v-col cols="6" md="2" class="py-1">
                            <v-select
                                v-model="stufe.zone_id"
                                :items="zonenAuswahl"
                                :label="t('ShopView.shippingConfig.zone')"
                                variant="outlined"
                                density="compact"
                                hide-details
                            />
                        </v-col>
                        <!-- Die Einheit gilt nur für die Eingabe; gespeichert wird in der
                             Gewichtseinheit des Mandanten (stufenGewicht) -->
                        <v-col cols="6" md="2" class="py-1">
                            <v-text-field
                                persistent-placeholder
                                v-model="stufe.weight_from"
                                type="number"
                                step="any"
                                min="0"
                                :label="t('ShopView.shippingConfig.weightFrom')"
                                :suffix="gewichtseinheiten.length > 1 ? '' : gewichtseinheit"
                                variant="outlined"
                                density="compact"
                                hide-details
                            >
                                <template v-if="gewichtseinheiten.length > 1" #append-inner>
                                    <v-menu>
                                        <template #activator="{ props: menue }">
                                            <v-btn
                                                v-bind="menue"
                                                size="small"
                                                variant="text"
                                                class="px-1 text-none"
                                                min-width="0"
                                                append-icon="mdi-menu-down"
                                                :title="t('weightUnit')"
                                                :aria-label="`${t('weightUnit')}: ${stufe.weight_unit}`"
                                            >
                                                {{ stufe.weight_unit }}
                                            </v-btn>
                                        </template>
                                        <v-list density="compact">
                                            <v-list-item
                                                v-for="einheit in gewichtseinheiten"
                                                :key="einheit.name"
                                                :title="einheit.name"
                                                :active="einheit.name === stufe.weight_unit"
                                                @click="stufe.weight_unit = einheit.name"
                                            />
                                        </v-list>
                                    </v-menu>
                                </template>
                            </v-text-field>
                        </v-col>
                        <v-col cols="6" md="1" class="py-1">
                            <v-text-field
                                v-model="stufe.qty_from"
                                type="number"
                                step="1"
                                min="0"
                                :label="t('ShopView.shippingConfig.qtyFrom')"
                                variant="outlined"
                                density="compact"
                                hide-details
                            />
                        </v-col>
                        <v-col cols="6" md="2" class="py-1">
                            <v-text-field
                                persistent-placeholder
                                v-model="stufe.price"
                                type="number"
                                step="0.01"
                                min="0"
                                :label="t('ShopView.shippingConfig.price')"
                                :suffix="waehrung"
                                :rules="[preisPruefen]"
                                variant="outlined"
                                density="compact"
                                hide-details="auto"
                            />
                        </v-col>
                        <!-- Kosten des Versanddienstleisters, netto — nur zur Anzeige in der Artikelkarte -->
                        <v-col cols="5" md="2" class="py-1">
                            <v-text-field
                                persistent-placeholder
                                v-model="stufe.cost"
                                type="number"
                                step="0.01"
                                min="0"
                                :label="t('ShopView.shippingConfig.cost')"
                                :title="t('ShopView.shippingConfig.costHint')"
                                :suffix="waehrung"
                                :rules="[kostenPruefen]"
                                variant="outlined"
                                density="compact"
                                hide-details="auto"
                            />
                        </v-col>
                        <v-col cols="1" class="py-1 d-flex justify-end">
                            <v-btn
                                icon="mdi-close"
                                size="small"
                                variant="text"
                                :title="t('ShopView.shippingConfig.deleteRate')"
                                @click="methode.rates.splice(index, 1)"
                            />
                        </v-col>
                    </v-row>
                </v-card-text>
            </v-card>
        </template>

        <!-- Rückfrage vor dem Löschen -->
        <v-dialog v-model="loeschDialog" max-width="480">
            <v-card>
                <v-card-title>{{ loeschZiel?.art === 'zone' ? t('ShopView.shippingConfig.deleteZone') : t('ShopView.shippingConfig.deleteMethod') }}</v-card-title>
                <v-card-text>
                    {{ loeschZiel?.art === 'zone'
                        ? t('ShopView.shippingConfig.deleteZoneConfirm', { name: loeschZiel?.eintrag.description })
                        : t('ShopView.shippingConfig.deleteMethodConfirm', { name: loeschZiel?.eintrag.description }) }}
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="loeschDialog = false">{{ t('ShopView.shippingConfig.cancel') }}</v-btn>
                    <v-btn color="error" variant="flat" @click="loeschen">{{ t('ShopView.shippingConfig.delete') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <!-- Rückfrage vor der Sammelzuweisung -->
        <v-dialog v-model="zuweisDialog" max-width="520">
            <v-card>
                <v-card-title>
                    {{ zuweisZiel?.zuordnen ? t('ShopView.shippingConfig.vendorPartsAssign') : t('ShopView.shippingConfig.vendorPartsRemove') }}
                </v-card-title>
                <v-card-text>
                    {{ zuweisZiel?.zuordnen
                        ? t('ShopView.shippingConfig.vendorPartsAssignConfirm', {
                            name: zuweisZiel?.methode.description,
                            count: zuweisZiel?.methode.vendor_parts - zuweisZiel?.methode.vendor_parts_assigned,
                        })
                        : t('ShopView.shippingConfig.vendorPartsRemoveConfirm', {
                            name: zuweisZiel?.methode.description,
                            count: zuweisZiel?.methode.vendor_parts_assigned,
                        }) }}
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="zuweisDialog = false">{{ t('ShopView.shippingConfig.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" @click="zuweisen">{{ t('ShopView.shippingConfig.confirm') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { ref, computed, watch, onMounted, onBeforeUnmount, nextTick } from 'vue'
import { useI18n } from 'vue-i18n'
import axios from 'axios'
import { shopFehler } from '../composables/useShop.js'
import { parseZipcodeList } from '../utils/zipcode-prefixes.js'
import { oserpStore } from '@/core/stores/oserp.store.js'
import { getConvertibleUnits, getConversionFactor } from '@/core/views/config/composables/useUnits.js'
import * as toasts from '@/core/utils/toasts.js'

const props = defineProps({
    /**
     * shop_tax_included aus einem Formular — Preise netto oder brutto wie
     * parts.sellprice. null = der gespeicherte Wert aus getShopShipping.
     */
    taxIncluded: { type: [Boolean, String, Number], default: null },
    /** Eigene Überschrift — in der eigenen Ansicht steht sie schon oben */
    mitUeberschrift: { type: Boolean, default: true },
})

const i18n = useI18n()
const { t, te, locale } = i18n
const oserp = oserpStore()

const WAHR = [true, 't', 'true', '1', 1]
const ausBackend = ref(false)
const bruttoPreise = computed(() => (props.taxIncluded === null ? ausBackend.value : WAHR.includes(props.taxIncluded)))
const waehrung = computed(() => oserp.getClientDefaultValue('shop_standard_currency', 'EUR') || 'EUR')

const methoden = ref([])
const zonen = ref([])
const kanaele = ref([])
const anbieter = ref([])
const laender = ref([])
/** Gewichtseinheit des Mandanten (defaults.weightunit) — in ihr stehen alle gespeicherten Gewichte */
const gewichtseinheit = ref('')
const laedt = ref(false)
const fehler = ref('')

// ── Auswahllisten ──

const anzeige = computed(() => {
    try {
        return new Intl.DisplayNames([locale.value], { type: 'region' })
    } catch {
        return null
    }
})
const landAuswahl = computed(() => laender.value
    .map(code => ({ value: code, title: `${anzeige.value?.of(code) || code} (${code})` }))
    .sort((a, b) => a.title.localeCompare(b.title, locale.value)))

const anbieterAuswahl = computed(() => anbieter.value.map(v => ({
    value: Number(v.id), title: v.vendornumber ? `${v.name} (${v.vendornumber})` : v.name,
})))

/** Name des Kanals, sonst die Bezeichnung seiner Art */
const kanalName = kanal => kanal.name
    || (te(`ShopView.channels.${kanal.type}`) ? t(`ShopView.channels.${kanal.type}`) : kanal.type)
/** eBay rechnet den Versand selbst (W4) — dort gibt es keine Preisstufen */
const kanalAuswahl = computed(() => [
    { value: null, title: t('ShopView.shippingConfig.allChannels') },
    ...kanaele.value.filter(k => k.type !== 'ebay').map(k => ({ value: Number(k.channel_id), title: kanalName(k) })),
])
const zonenAuswahl = computed(() => [
    { value: null, title: t('ShopView.shippingConfig.otherCountries') },
    ...zonen.value.filter(z => z.id).map(z => ({ value: z.id, title: z.description })),
])

// Versandartikel: Buchungsgruppen zur Auswahl, Vorschlag für die Nummer
const buchungsgruppen = ref([])
const buchungsgruppenAuswahl = computed(() => buchungsgruppen.value.map(b => ({ value: Number(b.id), title: b.description })))
/** Nächste freie Dienstleistungsnummer — verbraucht, sobald eine neue Versandart sie bekommen hat */
const naechsteNummer = ref('')

// ── Gewichtseinheit je Preisstufe ──

/** Nachkommastellen von shipping_rate_shop.weight_from */
const GEWICHT_STELLEN = 5

/**
 * Einheiten für „ab Gewicht“ aus der Einheiten-Tabelle, größte zuerst; factor
 * rechnet in die Gewichtseinheit des Mandanten um. Einheiten, die feiner sind
 * als die gespeicherten Nachkommastellen (Gramm bei Tonnen), fehlen — ihre
 * Werte gingen beim Runden verloren.
 */
const gewichtseinheiten = computed(() => {
    const alle = oserp.session?.company_config?.units || []
    return getConvertibleUnits(alle, gewichtseinheit.value)
        .map(u => ({ name: u.name, factor: Number(getConversionFactor(alle, u.name, gewichtseinheit.value)) }))
        .filter(u => u.factor >= 10 ** -GEWICHT_STELLEN)
        .sort((a, b) => b.factor - a.factor)
})

/** „ab Gewicht“ einer Stufe in der Gewichtseinheit des Mandanten, wie es gespeichert wird */
function stufenGewicht(stufe) {
    const factor = gewichtseinheiten.value.find(u => u.name === stufe.weight_unit)?.factor ?? 1
    return Number(((Number(stufe.weight_from) || 0) * factor).toFixed(GEWICHT_STELLEN))
}

/**
 * Gespeichertes Gewicht für die Anzeige: in der Einheit des Mandanten, unter 1
 * in der nächstkleineren, die eine Zahl ab 1 ergibt (0,03 t → 30 kg)
 */
function gewichtAnzeige(wert) {
    const gewicht = Number(wert) || 0
    const kleinere = gewichtseinheiten.value.filter(u => u.factor <= 1)
    const einheit = gewicht > 0 && gewicht < 1
        ? kleinere.find(u => gewicht / u.factor >= 1) || kleinere[kleinere.length - 1]
        : null
    if (!einheit) return { weight_from: zahlOderLeer(wert), weight_unit: gewichtseinheit.value }
    return { weight_from: String(Number((gewicht / einheit.factor).toPrecision(12))), weight_unit: einheit.name }
}

// ── Prüfungen ──

const leer = wert => wert === null || wert === undefined || String(wert).trim() === ''
const pflicht = wert => !leer(wert) || t('ShopView.shippingConfig.required')
const grenzePruefen = wert => leer(wert) || Number(wert) > 0 || t('ShopView.shippingConfig.limitInvalid')
const preisPruefen = wert => (!leer(wert) && Number(wert) >= 0) || t('ShopView.shippingConfig.priceInvalid')
const kostenPruefen = wert => leer(wert) || Number(wert) >= 0 || t('ShopView.shippingConfig.priceInvalid')
const stufenSchluessel = s => [s.channel_id ?? 0, s.zone_id ?? 0, stufenGewicht(s), Number(s.qty_from) || 0].join('|')
function doppelteStufe(methode) {
    const schluessel = methode.rates.map(stufenSchluessel)
    return new Set(schluessel).size !== schluessel.length
}
function methodeGueltig(m) {
    // Die Nummer darf bei einer neuen Versandart leer sein: dann vergibt das Backend die nächste freie
    return !leer(m.description) && !leer(m.part.description) && m.part.buchungsgruppen_id
        && (!m.id || !leer(m.part.partnumber))
        && [m.max_weight, m.max_length, m.max_girth, m.max_width, m.max_height, m.max_size].every(w => grenzePruefen(w) === true)
        && m.rates.every(s => preisPruefen(s.price) === true && kostenPruefen(s.cost) === true
            && Number(s.weight_from || 0) >= 0 && Number(s.qty_from || 0) >= 0)
        && !doppelteStufe(m)
}

/**
 * Was einer Versandart zum Speichern fehlt, als Feldnamen aus der Oberfläche —
 * für den Hinweis auf der Karte. Leer, wenn methodeGueltig.
 */
function methodeFehlt(m) {
    const fehlt = []
    if (leer(m.description)) fehlt.push(t('ShopView.shippingConfig.description'))
    if (leer(m.part.description)) fehlt.push(t('ShopView.shippingConfig.partDescription'))
    if (!m.part.buchungsgruppen_id) fehlt.push(t('ShopView.shippingConfig.buchungsgruppe'))
    if (m.id && leer(m.part.partnumber)) fehlt.push(t('ShopView.shippingConfig.partnumber'))
    if (![m.max_weight, m.max_length, m.max_girth, m.max_width, m.max_height, m.max_size].every(w => grenzePruefen(w) === true)) {
        fehlt.push(t('ShopView.shippingConfig.limitInvalid'))
    }
    if (!m.rates.every(s => preisPruefen(s.price) === true)) fehlt.push(t('ShopView.shippingConfig.price'))
    if (!m.rates.every(s => kostenPruefen(s.cost) === true && Number(s.weight_from || 0) >= 0 && Number(s.qty_from || 0) >= 0)) {
        fehlt.push(t('ShopView.shippingConfig.rates'))
    }
    if (doppelteStufe(m)) fehlt.push(t('ShopView.shippingConfig.duplicateRate'))
    return fehlt
}

// ── Laden ──

let bereit = false
let laufend = 0
const zahlOderLeer = wert => (wert === null || wert === undefined ? '' : String(Number(wert)))

function alsMethode(m) {
    return {
        schluessel: `m${m.id}`,
        id: Number(m.id),
        description: m.description || '',
        vendor_id: m.vendor_id ? Number(m.vendor_id) : null,
        parts_id: m.parts_id ? Number(m.parts_id) : null,
        // Versandartikel; used = steht auf Rechnungen, die Nummer bleibt dann
        part: {
            partnumber: m.partnumber || '',
            description: m.part_description || t('ShopView.shippingConfig.partDefaultName'),
            buchungsgruppen_id: m.part_buchungsgruppen_id ? Number(m.part_buchungsgruppen_id) : null,
            used: WAHR.includes(m.part_used),
        },
        rank: String(m.rank ?? 0),
        max_weight: zahlOderLeer(m.max_weight),
        max_length: zahlOderLeer(m.max_length),
        max_girth: zahlOderLeer(m.max_girth),
        max_width: zahlOderLeer(m.max_width),
        max_height: zahlOderLeer(m.max_height),
        max_size: zahlOderLeer(m.max_size),
        free_shipping_applies: WAHR.includes(m.free_shipping_applies),
        customer_note: m.customer_note || '',
        // Vorgabe freigeschaltet (neue Versandart, ältere Antworten ohne das Feld)
        selectable: m.selectable === undefined || m.selectable === null ? true : WAHR.includes(m.selectable),
        active: WAHR.includes(m.active),
        parts: Number(m.parts) || 0,
        // Sammelzuweisung: Artikel des Anbieters und wie viele die Versandart schon tragen
        vendor_parts: Number(m.vendor_parts) || 0,
        vendor_parts_assigned: Number(m.vendor_parts_assigned) || 0,
        zuweist: false,
        rates: (m.rates || []).map(s => ({
            channel_id: s.channel_id ? Number(s.channel_id) : null,
            zone_id: s.zone_id ? Number(s.zone_id) : null,
            ...gewichtAnzeige(s.weight_from),
            qty_from: zahlOderLeer(s.qty_from),
            price: zahlOderLeer(s.price),
            cost: zahlOderLeer(s.cost),
        })),
        speichert: false,
    }
}

function alsZone(z) {
    return {
        schluessel: `z${z.id}`,
        id: Number(z.id),
        description: z.description || '',
        sortkey: Number(z.sortkey) || 0,
        countries: z.countries || [],
        // Postleitzahlgebiete: je Land die Anfangsstücke, kein Eintrag = ganzes Land
        zipcodes: { ...(z.zipcodes || {}) },
        // Eingabe: aufgeklappt, gewähltes Land, Text der Liste, nicht erkannte Einträge
        plzOffen: false,
        plzLand: null,
        plzText: '',
        plzUngueltig: [],
        speichert: false,
    }
}

// ── Postleitzahlgebiete ──

/** Länder der Zone, die auf Postleitzahlen begrenzt sind */
const plzLaender = zone => zone.countries.filter(land => zone.zipcodes[land]?.length).sort()

/** Text des Eingabefelds aus der Liste des gewählten Lands */
function plzTextSetzen(zone) {
    zone.plzText = (zone.zipcodes[zone.plzLand] || []).join(', ')
    zone.plzUngueltig = []
}

function plzOeffnen(zone, land) {
    zone.plzLand = land
    plzTextSetzen(zone)
    zone.plzOffen = true
}

function plzUmschalten(zone) {
    if (zone.plzOffen) {
        zone.plzOffen = false
        return
    }
    // zuerst ein Land mit Postleitzahlen, sonst das erste der Zone
    plzOeffnen(zone, zone.countries.includes(zone.plzLand) ? zone.plzLand : (plzLaender(zone)[0] || zone.countries[0] || null))
}

/**
 * Eingabe übernehmen: Liste lesen, Bereiche zerlegen, in Vergleichsform
 * zurückschreiben. Gespeichert wird danach wie jede Änderung der Zone.
 */
function plzUebernehmen(zone) {
    if (!zone.plzLand) return
    const { prefixes, invalid } = parseZipcodeList(zone.plzText)
    const neu = { ...zone.zipcodes }
    if (prefixes.length) neu[zone.plzLand] = prefixes
    else delete neu[zone.plzLand]
    zone.zipcodes = neu
    zone.plzText = prefixes.join(', ')
    zone.plzUngueltig = invalid
}

async function laden() {
    bereit = false
    laedt.value = true
    fehler.value = ''
    try {
        const antwort = await axios.post('/api/shop/', { action: 'getShopShipping' })
        if (!antwort.data?.success) {
            fehler.value = shopFehler(antwort.data, i18n, 'ShopView.shippingConfig.loadError').text
            return
        }
        const daten = antwort.data.payload || {}
        // Vor den Versandarten: ihre Preisstufen rechnen mit der Einheit
        gewichtseinheit.value = daten.weightunit || ''
        methoden.value = (daten.methods || []).map(alsMethode)
        zonen.value = (daten.zones || []).map(alsZone)
        kanaele.value = daten.channels || []
        anbieter.value = daten.vendors || []
        laender.value = daten.countries || []
        ausBackend.value = WAHR.includes(daten.tax_included)
        buchungsgruppen.value = daten.buchungsgruppen || []
        naechsteNummer.value = daten.next_partnumber || ''
        methoden.value.forEach(m => { zuletzt[m.schluessel] = JSON.stringify(methodeNutzdaten(m)) })
        zonen.value.forEach(z => { zuletzt[z.schluessel] = JSON.stringify(zoneNutzdaten(z)) })
    } catch (e) {
        fehler.value = shopFehler(e?.response?.data, i18n, 'ShopView.shippingConfig.loadError').text
    } finally {
        laedt.value = false
    }
    await nextTick()
    bereit = true
}

// ── Speichern ──

const zuletzt = {}
const timer = {}
/** Je Eintrag nur ein Speichern zur Zeit — eine neue Versandart sonst zweimal angelegt */
const inArbeit = {}

const zahl = wert => (leer(wert) ? null : Number(wert))
function methodeNutzdaten(m) {
    return {
        id: m.id || 0,
        description: m.description.trim(),
        vendor_id: m.vendor_id || null,
        part: {
            partnumber: m.part.partnumber.trim(),
            description: m.part.description.trim(),
            buchungsgruppen_id: m.part.buchungsgruppen_id || 0,
            // Der Vorschlag wird beim Anlegen erst verbraucht — ist er
            // inzwischen vergeben, nimmt das Backend die nächste freie
            suggested: !m.id && (!m.part.partnumber.trim() || m.part.partnumber.trim() === naechsteNummer.value),
        },
        rank: Number(m.rank) || 0,
        max_weight: zahl(m.max_weight),
        max_length: zahl(m.max_length),
        max_girth: zahl(m.max_girth),
        max_width: zahl(m.max_width),
        max_height: zahl(m.max_height),
        max_size: zahl(m.max_size),
        free_shipping_applies: m.free_shipping_applies,
        customer_note: m.customer_note.trim(),
        selectable: m.selectable,
        active: m.active,
        rates: m.rates.map(s => ({
            channel_id: s.channel_id || null,
            zone_id: s.zone_id || null,
            weight_from: stufenGewicht(s),
            qty_from: Number(s.qty_from) || 0,
            price: zahl(s.price),
            cost: zahl(s.cost),
        })),
    }
}
function zoneNutzdaten(z) {
    const countries = [...z.countries].sort()
    // Postleitzahlen nur für Länder der Zone; ein Land ohne Liste gilt ganz
    const zipcodes = {}
    countries.forEach(land => {
        if (z.zipcodes[land]?.length) zipcodes[land] = z.zipcodes[land]
    })
    return { id: z.id || 0, description: z.description.trim(), sortkey: z.sortkey, countries, zipcodes }
}

async function speichern(eintrag, art) {
    const daten = art === 'zone' ? zoneNutzdaten(eintrag) : methodeNutzdaten(eintrag)
    const stand = JSON.stringify(daten)
    if (stand === zuletzt[eintrag.schluessel]) return
    // Eine Zone ohne Land gälte für kein Lieferland — sie wird erst mit
    // Bezeichnung und mindestens einem Land gespeichert
    if (art === 'zone' ? (leer(eintrag.description) || !eintrag.countries.length) : !methodeGueltig(eintrag)) return
    if (inArbeit[eintrag.schluessel]) {
        // Läuft schon — danach noch einmal, mit dem dann aktuellen Stand
        inArbeit[eintrag.schluessel] = 'nochmal'
        return
    }

    inArbeit[eintrag.schluessel] = true
    eintrag.speichert = true
    // Stand vor dem Speichern — für den Vergleich des Anbieters
    const vorher = zuletzt[eintrag.schluessel] ? JSON.parse(zuletzt[eintrag.schluessel]) : null
    try {
        const antwort = await axios.post('/api/shop/', {
            action: art === 'zone' ? 'saveShopShippingZone' : 'saveShopShippingMethod', ...daten,
        })
        if (!antwort.data?.success) {
            toasts.error(shopFehler(antwort.data, i18n, 'ShopView.shippingConfig.saveError').text)
            return
        }
        eintrag.id = Number(antwort.data.payload?.id) || eintrag.id
        if (art !== 'zone') {
            const antwortDaten = antwort.data.payload || {}
            eintrag.parts_id = Number(antwortDaten.parts_id) || eintrag.parts_id
            // Neu angelegt: die vergebene Nummer zeigen; der Vorschlag ist verbraucht
            if (antwortDaten.partnumber && eintrag.part.partnumber !== antwortDaten.partnumber) {
                if (eintrag.part.partnumber === naechsteNummer.value || !eintrag.part.partnumber) naechsteNummer.value = ''
                eintrag.part.partnumber = antwortDaten.partnumber
            } else if (antwortDaten.partnumber === naechsteNummer.value) {
                naechsteNummer.value = ''
            }
            // Anderer Anbieter: seine Artikel neu zählen (Sammelzuweisung)
            if ((vorher?.vendor_id ?? null) !== (daten.vendor_id ?? null)) zaehlerLaden()
        }
        zuletzt[eintrag.schluessel] = JSON.stringify(art === 'zone' ? zoneNutzdaten(eintrag) : methodeNutzdaten(eintrag))
        toasts.success(t('ShopView.shippingConfig.saved'))
    } catch (e) {
        toasts.error(shopFehler(e?.response?.data, i18n, 'ShopView.shippingConfig.saveError').text)
    } finally {
        eintrag.speichert = false
        const nochmal = inArbeit[eintrag.schluessel] === 'nochmal'
        delete inArbeit[eintrag.schluessel]
        if (nochmal) speichern(eintrag, art)
    }
}

function planen(liste, art) {
    if (!bereit) return
    liste.forEach(eintrag => {
        const daten = art === 'zone' ? zoneNutzdaten(eintrag) : methodeNutzdaten(eintrag)
        if (JSON.stringify(daten) === zuletzt[eintrag.schluessel]) return
        clearTimeout(timer[eintrag.schluessel])
        timer[eintrag.schluessel] = setTimeout(() => {
            delete timer[eintrag.schluessel]
            speichern(eintrag, art)
        }, 800)
    })
}

watch(methoden, liste => planen(liste, 'methode'), { deep: true })
watch(zonen, liste => planen(liste, 'zone'), { deep: true })

// ── Neu und Löschen ──

/**
 * Gliederung für die Seitennavigation der Ansicht „Versandarten“: die
 * Länderzonen und Versandarten in der gezeigten Reihenfolge, je mit der id
 * ihres Ankers im Dokument
 */
const gliederung = computed(() => ({
    zonen: zonen.value.map(z => ({ id: `versand-zone-${z.schluessel}`, title: String(z.description || '').trim() })),
    methoden: methoden.value.map(m => ({
        id: `versand-art-${m.schluessel}`, title: String(m.description || '').trim(), active: !!m.active,
    })),
}))
defineExpose({ gliederung })

function methodeNeu() {
    laufend += 1
    // Versandartikel vorbelegt: nächste freie Nummer, „Versand“, erste Buchungsgruppe.
    // Die neue Versandart steht oben, direkt unter der Schaltfläche — am Ende
    // der Liste fiele sie nicht auf. Nach dem nächsten Laden steht sie nach Rang.
    methoden.value.unshift(alsMethode({
        id: 0, description: '', rank: 0, free_shipping_applies: true, active: true,
        partnumber: naechsteNummer.value,
        part_buchungsgruppen_id: buchungsgruppen.value[0]?.id ?? null,
        rates: [{ channel_id: null, zone_id: null, weight_from: 0, qty_from: 0, price: null, cost: null }],
    }))
    methoden.value[0].schluessel = `neu-m${laufend}`
}

function zoneNeu() {
    laufend += 1
    zonen.value.push({ ...alsZone({ id: 0, description: '', sortkey: zonen.value.length + 1, countries: [] }), schluessel: `neu-z${laufend}` })
}

function stufeNeu(methode) {
    const letzte = methode.rates[methode.rates.length - 1]
    methode.rates.push({
        channel_id: letzte?.channel_id ?? null,
        zone_id: letzte?.zone_id ?? null,
        weight_from: '',
        weight_unit: letzte?.weight_unit || gewichtseinheit.value,
        qty_from: '',
        price: '',
        cost: '',
    })
}

// ── Sammelzuweisung ──

/** Zähler der Versandarten (zugeordnete Artikel, Artikel des Anbieters) neu lesen, ohne die Eingaben anzufassen */
async function zaehlerLaden() {
    try {
        const antwort = await axios.post('/api/shop/', { action: 'getShopShipping' })
        if (!antwort.data?.success) return
        ;(antwort.data.payload?.methods || []).forEach(neu => {
            const methode = methoden.value.find(m => m.id === Number(neu.id))
            if (!methode) return
            methode.parts = Number(neu.parts) || 0
            methode.vendor_parts = Number(neu.vendor_parts) || 0
            methode.vendor_parts_assigned = Number(neu.vendor_parts_assigned) || 0
        })
    } catch {
        // Die Zähler sind nur Anzeige — der nächste Aufruf der Ansicht liest sie neu
    }
}

const zuweisDialog = ref(false)
const zuweisZiel = ref(null)
function zuweisenFragen(methode, zuordnen) {
    zuweisZiel.value = { methode, zuordnen }
    zuweisDialog.value = true
}

async function zuweisen() {
    const { methode, zuordnen } = zuweisZiel.value
    zuweisDialog.value = false
    methode.zuweist = true
    try {
        const antwort = await axios.post('/api/shop/', {
            action: 'assignShopShippingVendorParts', id: methode.id, assign: zuordnen,
        })
        if (!antwort.data?.success) {
            toasts.error(shopFehler(antwort.data, i18n, 'ShopView.shippingConfig.saveError').text)
            return
        }
        const daten = antwort.data.payload || {}
        toasts.success(zuordnen
            ? t('ShopView.shippingConfig.vendorPartsAssigned', { count: Number(daten.assigned) || 0 })
            : t('ShopView.shippingConfig.vendorPartsRemoved', { count: Number(daten.removed) || 0 }))
        await zaehlerLaden()
    } catch (e) {
        toasts.error(shopFehler(e?.response?.data, i18n, 'ShopView.shippingConfig.saveError').text)
    } finally {
        methode.zuweist = false
    }
}

const loeschDialog = ref(false)
const loeschZiel = ref(null)
function loeschenFragen(art, eintrag) {
    // Noch nicht gespeichert: einfach weg
    if (!eintrag.id) {
        const liste = art === 'zone' ? zonen : methoden
        liste.value = liste.value.filter(e => e !== eintrag)
        return
    }
    loeschZiel.value = { art, eintrag }
    loeschDialog.value = true
}

async function loeschen() {
    const { art, eintrag } = loeschZiel.value
    loeschDialog.value = false
    try {
        const antwort = await axios.post('/api/shop/', {
            action: art === 'zone' ? 'deleteShopShippingZone' : 'deleteShopShippingMethod', id: eintrag.id,
        })
        if (!antwort.data?.success) {
            toasts.error(shopFehler(antwort.data, i18n, 'ShopView.shippingConfig.saveError').text)
            return
        }
        clearTimeout(timer[eintrag.schluessel])
        if (art === 'zone') {
            zonen.value = zonen.value.filter(z => z !== eintrag)
            // Stufen dieser Zone hat die Datenbank mitgelöscht
            methoden.value.forEach(m => {
                m.rates = m.rates.filter(s => s.zone_id !== eintrag.id)
                zuletzt[m.schluessel] = JSON.stringify(methodeNutzdaten(m))
            })
        } else {
            methoden.value = methoden.value.filter(m => m !== eintrag)
        }
        toasts.success(t('ShopView.shippingConfig.deleted'))
    } catch (e) {
        toasts.error(shopFehler(e?.response?.data, i18n, 'ShopView.shippingConfig.saveError').text)
    }
}

onMounted(laden)
onBeforeUnmount(() => {
    // Ausstehendes sofort speichern, statt es zu verlieren
    Object.keys(timer).forEach(schluessel => {
        clearTimeout(timer[schluessel])
        const methode = methoden.value.find(m => m.schluessel === schluessel)
        if (methode) speichern(methode, 'methode')
        const zone = zonen.value.find(z => z.schluessel === schluessel)
        if (zone) speichern(zone, 'zone')
    })
})
</script>

<style scoped>
/* Sprungziele der Seitennavigation: nicht bündig am oberen Rand */
.versand-anker {
    scroll-margin-top: var(--oserp-gap-lg);
}
</style>
