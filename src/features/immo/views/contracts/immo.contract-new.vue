<!-- src/features/immo/views/contracts/immo.contract-new.vue -->
<!--
    Assistent „Neuer Vertrag“ in acht Schritten: 1 Art, 2 Parteien, 3 Objekt und Einheiten (Stellplatz/Schuppen als Position oder als eigener
    Pachtvertrag), 4 Laufzeit und Kündigung, 5 Miete und Nebenkosten, 6 Staffel/Index, 7 Kaution, 8 Prüfung und Anlegen.
    Optional werden die Felder aus einem hochgeladenen Vertrag vorbefüllt (KI-Auslesung, nur nach Einwilligung).
    Gespeichert wird mit einem Aufruf (saveLease); der Vertrag entsteht als Entwurf, die Rechtsprüfung läuft, danach „Aktivieren“.
-->
<template>
    <div class="immo-lbl">
        <page-header :title="t('immo.contracts.wizard.title')" :subtitle="t('immo.contracts.wizard.subtitle')" :back-to="{ name: 'immo-contracts' }" />

        <v-stepper v-model="step" alt-labels flat class="immo-cn">
            <v-stepper-header>
                <v-stepper-item v-for="s in visible_steps" :key="s.n" :value="s.n" :title="t(`immo.contracts.wizard.st${s.n}`)" :complete="step > s.n" :color="step >= s.n ? 'primary' : undefined" />
            </v-stepper-header>

            <v-stepper-window class="immo-cn__body" :touch="false">
                <!-- 1 Art -->
                <v-stepper-window-item :value="1">
                    <section-card :title="t('immo.contracts.wizard.s1')" icon="mdi-file-sign">
                        <p class="immo-cn__hint">{{ t('immo.contracts.wizard.s1_hint') }}</p>
                        <div class="immo-cn__types" role="radiogroup" :aria-label="t('immo.contracts.wizard.s1')">
                            <button v-for="ty in type_choices" :key="ty.code" type="button" role="radio" :aria-checked="w.contract_type_code === ty.code" class="immo-cn__type" :class="{ 'immo-cn__type--on': w.contract_type_code === ty.code }" @click="pick_type(ty.code)">
                                <v-icon :icon="ty.icon" />
                                <span class="immo-cn__type-name">{{ catLabel('contract_types_immo', ty.code, ty.name) }}</span>
                                <span class="immo-cn__type-dir">{{ ty.direction_code === 'expense' ? t('immo.contracts.wizard.we_pay') : (ty.direction_code === 'income' ? t('immo.contracts.wizard.we_receive') : t('immo.contracts.wizard.neutral')) }}</span>
                            </button>
                        </div>
                        <contracts-lookup v-if="!store.owner_id" v-model="w.owner_id" entity="owners_immo" :label="t('immo.contracts.wizard.owner')" :error="errs.owner_id" class="immo-cn__gap" @update:model-value="on_owner" />
                    </section-card>
                    <section-card :title="t('immo.contracts.wizard.from_doc')" icon="mdi-file-search-outline" class="immo-cn__gap">
                        <p class="immo-cn__hint">{{ t('immo.contracts.wizard.from_doc_hint') }}</p>
                        <div class="immo-cn__row">
                            <v-btn variant="tonal" prepend-icon="mdi-upload" :disabled="!store.can('document.write')" @click="upload_open = true">{{ t('immo.contracts.wizard.from_doc_upload') }}</v-btn>
                            <v-btn v-if="doc_id" variant="tonal" prepend-icon="mdi-auto-fix" :loading="prefill_busy" @click="run_prefill">{{ t('immo.contracts.wizard.from_doc_run') }}</v-btn>
                        </div>
                        <v-alert v-if="prefill_msg" :type="prefill_type" variant="tonal" density="compact" class="immo-cn__gap">{{ prefill_msg }}</v-alert>
                    </section-card>
                </v-stepper-window-item>

                <!-- 2 Parteien -->
                <v-stepper-window-item :value="2">
                    <section-card :title="t('immo.contracts.wizard.s2')" icon="mdi-account-multiple-outline">
                        <p class="immo-cn__hint">{{ t('immo.contracts.wizard.s2_hint') }}</p>
                        <div v-if="owner_party" class="immo-cn__own"><v-icon>mdi-domain</v-icon><strong>{{ owner_party.label }}</strong><v-chip size="small" variant="tonal">{{ catLabel('role_types_immo', own_role) }}</v-chip></div>
                        <div v-for="(p, i) in w.parties" :key="p.k" class="immo-cn__party">
                            <contracts-lookup v-model="p.party_id" entity="parties_immo" :label="t('immo.contracts.wizard.party')" :error="errs[`party${i}`]" class="immo-cn__party-pick" />
                            <v-select v-model="p.role_type_code" :items="counter_roles" :label="t('immo.contracts.wizard.role')" class="immo-cn__party-role" />
                            <v-btn icon="mdi-delete-outline" variant="text" size="small" :aria-label="t('immo.remove')" @click="w.parties.splice(i, 1)" />
                        </div>
                        <div class="immo-cn__row">
                            <v-btn variant="tonal" size="small" prepend-icon="mdi-account-plus-outline" @click="add_party">{{ t('immo.contracts.wizard.add_party') }}</v-btn>
                            <v-btn variant="tonal" size="small" prepend-icon="mdi-account-edit-outline" @click="new_person_open = true">{{ t('immo.contracts.wizard.new_person') }}</v-btn>
                        </div>
                        <v-alert v-if="errs.parties" type="warning" variant="tonal" density="compact" class="immo-cn__gap">{{ errs.parties }}</v-alert>
                    </section-card>
                </v-stepper-window-item>

                <!-- 3 Objekt -->
                <v-stepper-window-item :value="3">
                    <section-card :title="t('immo.contracts.wizard.s3')" icon="mdi-home-outline">
                        <p class="immo-cn__hint">{{ t('immo.contracts.wizard.s3_hint') }}</p>
                        <contracts-lookup v-model="w.building_id" entity="buildings_immo" :label="t('immo.contracts.wizard.building')" @update:model-value="load_units" />
                        <v-progress-linear v-if="units_loading" indeterminate />
                        <template v-if="w.building_id">
                            <div v-if="!units.length && !units_loading" class="immo-cn__hint">{{ t('immo.contracts.wizard.no_units') }}</div>
                            <v-radio-group v-model="w.main_unit_id" :label="t('immo.contracts.wizard.main_unit')" :error-messages="errs.main_unit_id" @update:model-value="on_main">
                                <v-radio v-for="u in units" :key="u.key" :value="u.key"><template #label>{{ u.label }} <span class="immo-cn__muted">&nbsp;· {{ catLabel('unit_types_immo', u.values.unit_type_code) }}</span></template></v-radio>
                            </v-radio-group>
                            <div v-if="extra_candidates.length" class="immo-cn__extras">
                                <strong>{{ t('immo.contracts.wizard.extras') }}</strong>
                                <p class="immo-cn__hint">{{ t('immo.contracts.wizard.extras_hint') }}</p>
                                <div v-for="u in extra_candidates" :key="u.key" class="immo-cn__extra">
                                    <v-checkbox :model-value="!!extra_of(u.key)" :label="`${u.label}`" hide-details @update:model-value="toggle_extra(u, $event)" />
                                    <template v-if="extra_of(u.key)">
                                        <v-select v-model="extra_of(u.key).mode" :items="mode_items" :label="t('immo.contracts.wizard.extra_mode')" class="immo-cn__extra-mode" />
                                        <v-text-field v-model.number="extra_of(u.key).amount" type="number" step="0.01" suffix="€" :label="t('immo.contracts.wizard.extra_amount')" class="immo-cn__extra-amount" />
                                    </template>
                                </div>
                            </div>
                        </template>
                        <v-btn v-if="w.building_id" variant="text" size="small" prepend-icon="mdi-plus" class="immo-cn__gap" @click="unit_open = true">{{ t('immo.contracts.wizard.new_unit') }}</v-btn>
                    </section-card>
                </v-stepper-window-item>

                <!-- 4 Laufzeit -->
                <v-stepper-window-item :value="4">
                    <section-card :title="t('immo.contracts.wizard.s4')" icon="mdi-calendar-range">
                        <v-row density="compact">
                            <v-col cols="12" sm="6"><v-text-field v-model="w.valid_from" type="date" :label="t('immo.contracts.wizard.valid_from')" :error-messages="errs.valid_from" /></v-col>
                            <v-col cols="12" sm="6"><v-text-field v-model="w.handed_over_on" type="date" :label="t('immo.contracts.wizard.handed')" :hint="t('immo.contracts.wizard.handed_hint')" persistent-hint /></v-col>
                            <v-col cols="12" sm="6"><v-text-field v-model="w.signed_on" type="date" :label="t('immo.contracts.wizard.signed')" :hint="t('immo.contracts.wizard.signed_hint')" persistent-hint /></v-col>
                            <v-col cols="12" sm="6"><v-select v-model="w.term_type_code" :items="term_items" :label="t('immo.contracts.ov.f_term_type')" /></v-col>
                            <v-col v-if="w.term_type_code === 'fixed_term' || w.term_type_code === 'auto_renew'" cols="12" sm="6"><v-text-field v-model="w.valid_to" type="date" :label="t('immo.contracts.wizard.valid_to')" :error-messages="errs.valid_to" /></v-col>
                            <v-col v-if="w.term_type_code === 'min_term_then_open'" cols="12" sm="6"><v-text-field v-model="w.min_term_until" type="date" :label="t('immo.contracts.ov.f_min_term')" /></v-col>
                            <v-col v-if="w.term_type_code === 'auto_renew'" cols="12" sm="6"><v-text-field v-model.number="w.renewal_months" type="number" min="1" :label="t('immo.contracts.wizard.renewal')" /></v-col>
                            <v-col v-if="is_residential && w.term_type_code === 'fixed_term'" cols="12" sm="6"><v-select v-model="w.term_reason_code" :items="reason_items" :label="t('immo.contracts.wizard.term_reason')" :hint="t('immo.contracts.wizard.term_reason_hint')" persistent-hint :error-messages="errs.term_reason_code" /></v-col>
                            <v-col cols="12" sm="6"><v-text-field v-model.number="w.notice_months" type="number" min="0" :label="t('immo.contracts.wizard.notice')" :hint="t('immo.contracts.wizard.notice_hint')" persistent-hint clearable /></v-col>
                            <v-col cols="12" sm="6"><v-select v-model="w.usage_class_code" :items="usage_items" :label="t('immo.contracts.ov.f_usage')" /></v-col>
                        </v-row>
                        <v-alert v-if="is_residential && w.term_type_code === 'fixed_term'" type="warning" variant="tonal" density="compact" icon="mdi-scale-balance">{{ t('immo.contracts.wizard.term_legal') }}</v-alert>
                    </section-card>
                </v-stepper-window-item>

                <!-- 5 Miete -->
                <v-stepper-window-item :value="5">
                    <section-card :title="t('immo.contracts.wizard.s5')" icon="mdi-cash-multiple">
                        <v-row density="compact">
                            <v-col cols="12" sm="6"><v-text-field v-model.number="w.rent" type="number" step="0.01" suffix="€" :label="rent_label" :error-messages="errs.rent" /></v-col>
                            <v-col v-if="is_land_lease" cols="12" sm="6"><v-select v-model="w.rent_interval" :items="interval_items" :label="t('immo.contracts.wizard.rhythm')" :hint="t('immo.contracts.wizard.rhythm_hint')" persistent-hint /></v-col>
                            <v-col cols="12" sm="6"><v-select v-model="w.rent_model_code" :items="model_items" :label="t('immo.contracts.wizard.model')" /></v-col>
                            <v-col cols="12" sm="6"><v-select v-model="w.service_charge_mode_code" :items="sc_items" :label="t('immo.contracts.wizard.sc_mode')" /></v-col>
                            <v-col v-if="w.service_charge_mode_code === 'prepayment_settled'" cols="12" sm="6"><v-text-field v-model.number="w.prepay_operating" type="number" step="0.01" suffix="€" :label="t('immo.contracts.wizard.prepay_operating')" /></v-col>
                            <v-col v-if="w.service_charge_mode_code === 'prepayment_settled'" cols="12" sm="6"><v-text-field v-model.number="w.prepay_heating" type="number" step="0.01" suffix="€" :label="t('immo.contracts.wizard.prepay_heating')" /></v-col>
                            <v-col v-if="w.service_charge_mode_code === 'flat_rate'" cols="12" sm="6"><v-text-field v-model.number="w.flat_rate" type="number" step="0.01" suffix="€" :label="t('immo.contracts.wizard.flat_rate')" :hint="t('immo.contracts.wizard.flat_rate_hint')" persistent-hint /></v-col>
                            <v-col cols="12" sm="6"><v-select v-model="w.due_rule_code" :items="due_items" :label="t('immo.contracts.wizard.due_rule')" /></v-col>
                        </v-row>
                        <div class="immo-cn__extras-list" v-if="included_extras.length"><strong>{{ t('immo.contracts.wizard.included') }}</strong>
                            <ul><li v-for="e in included_extras" :key="e.unit_id">{{ e.label }}: {{ formatMoney(e.amount || 0) }}</li></ul></div>

                        <v-expansion-panels v-if="has_cost_agreements" variant="accordion" class="immo-cn__gap">
                            <v-expansion-panel :title="t('immo.contracts.wizard.costs')">
                                <v-expansion-panel-text>
                                    <p class="immo-cn__hint">{{ t('immo.contracts.wizard.costs_hint') }}</p>
                                    <v-btn size="small" variant="tonal" class="immo-cn__gap" @click="pick_betrkv">{{ t('immo.contracts.wizard.costs_betrkv') }}</v-btn>
                                    <v-btn size="small" variant="text" class="immo-cn__gap" @click="w.costs = {}">{{ t('immo.contracts.wizard.costs_none') }}</v-btn>
                                    <div class="immo-cn__costs">
                                        <v-checkbox v-for="c in cost_types" :key="c.code" :model-value="c.code in w.costs" density="compact" hide-details @update:model-value="toggle_cost(c, $event)">
                                            <template #label>{{ c.name }}<span v-if="c.betrkv_no" class="immo-cn__muted">&nbsp;(Nr. {{ c.betrkv_no }})</span><span v-if="c.code in w.costs" class="immo-cn__muted">&nbsp;· {{ catLabel('alloc_key_types_immo', w.costs[c.code]) }}</span></template>
                                        </v-checkbox>
                                    </div>
                                </v-expansion-panel-text>
                            </v-expansion-panel>
                            <v-expansion-panel v-if="is_residential" :title="t('immo.contracts.wizard.cap')">
                                <v-expansion-panel-text>
                                    <p class="immo-cn__hint">{{ t('immo.contracts.wizard.cap_hint') }}</p>
                                    <v-switch v-model="w.rent_cap_applicable" color="primary" :label="t('immo.contracts.wizard.cap_applicable')" />
                                    <template v-if="w.rent_cap_applicable">
                                        <v-select v-model="w.rent_cap_exemption_code" :items="cap_ex_items" :label="t('immo.contracts.wizard.cap_exemption')" />
                                        <v-text-field v-model.number="w.previous_rent_net" type="number" step="0.01" suffix="€" :label="t('immo.contracts.wizard.previous_rent')" />
                                    </template>
                                </v-expansion-panel-text>
                            </v-expansion-panel>
                        </v-expansion-panels>
                    </section-card>
                </v-stepper-window-item>

                <!-- 6 Staffel / Index -->
                <v-stepper-window-item :value="6">
                    <section-card :title="w.rent_model_code === 'step' ? t('immo.contracts.wizard.s6_step') : t('immo.contracts.wizard.s6_index')" icon="mdi-stairs-up">
                        <template v-if="w.rent_model_code === 'step'">
                            <p class="immo-cn__hint">{{ t('immo.contracts.wizard.step_hint') }}</p>
                            <div v-for="(s, i) in w.steps" :key="i" class="immo-cn__step">
                                <v-text-field v-model="s.valid_from" type="date" :label="t('immo.contracts.wizard.step_from')" />
                                <v-text-field v-model.number="s.amount" type="number" step="0.01" suffix="€" :label="t('immo.contracts.wizard.step_amount')" :hint="i === 0 ? '' : t('immo.contracts.wizard.step_gap', { n: step_gap(i) })" persistent-hint />
                                <v-btn icon="mdi-delete-outline" variant="text" size="small" :aria-label="t('immo.remove')" @click="w.steps.splice(i, 1)" />
                            </div>
                            <v-btn size="small" variant="tonal" prepend-icon="mdi-plus" @click="w.steps.push({ valid_from: '', amount: null })">{{ t('immo.contracts.wizard.step_add') }}</v-btn>
                            <v-alert type="info" variant="tonal" density="compact" icon="mdi-scale-balance" class="immo-cn__gap">{{ t('immo.contracts.wizard.step_legal') }}</v-alert>
                        </template>
                        <template v-else>
                            <p class="immo-cn__hint">{{ t('immo.contracts.wizard.index_hint') }}</p>
                            <v-row density="compact">
                                <v-col cols="12" sm="6"><v-select v-model="w.index.series_code" :items="series_items" :label="t('immo.contracts.rent.index_series')" /></v-col>
                                <v-col cols="12" sm="6"><v-text-field v-model="w.index.base_month" type="date" :label="t('immo.contracts.wizard.index_base')" :hint="t('immo.contracts.wizard.index_base_hint')" persistent-hint /></v-col>
                                <v-col cols="12" sm="6"><v-select v-model="w.index.threshold_kind_code" :items="threshold_items" :label="t('immo.contracts.wizard.index_threshold')" /></v-col>
                                <v-col v-if="w.index.threshold_kind_code && w.index.threshold_kind_code !== 'none'" cols="12" sm="6"><v-text-field v-model.number="w.index.threshold_value" type="number" step="0.1" :label="t('immo.contracts.wizard.index_threshold_value')" /></v-col>
                                <v-col cols="12" sm="6"><v-text-field v-model.number="w.index.lock_months" type="number" min="0" :label="t('immo.contracts.wizard.index_lock')" :hint="t('immo.contracts.wizard.index_lock_hint')" persistent-hint /></v-col>
                            </v-row>
                            <v-alert type="info" variant="tonal" density="compact" icon="mdi-scale-balance" class="immo-cn__gap">{{ t('immo.contracts.wizard.index_legal') }}</v-alert>
                        </template>
                    </section-card>
                </v-stepper-window-item>

                <!-- 7 Kaution -->
                <v-stepper-window-item :value="7">
                    <section-card :title="t('immo.contracts.wizard.s7')" icon="mdi-safe-square-outline">
                        <p class="immo-cn__hint">{{ t('immo.contracts.wizard.dep_hint') }}</p>
                        <v-select v-model="w.deposit.deposit_kind_code" :items="dep_kind_items" :label="t('immo.contracts.dep.kind_agreed')" />
                        <template v-if="w.deposit.deposit_kind_code !== 'none'">
                            <v-row density="compact">
                                <v-col cols="12" sm="6"><v-text-field v-model.number="w.deposit.basis_months" type="number" step="0.5" min="0" :label="t('immo.contracts.dep.months')" :hint="t('immo.contracts.dep.months_hint', { max: dep_max_months })" persistent-hint :error-messages="dep_over ? t('immo.contracts.wizard.dep_over', { max: dep_max_months }) : ''" @update:model-value="dep_from_months" /></v-col>
                                <v-col cols="12" sm="6"><v-text-field v-model.number="w.deposit.amount_agreed" type="number" step="0.01" suffix="€" :label="t('immo.contracts.dep.agreed')" /></v-col>
                                <v-col cols="12" sm="6"><v-text-field v-model.number="w.deposit.installments_count" type="number" min="1" max="3" :label="t('immo.contracts.dep.rate_count')" :hint="t('immo.contracts.dep.rate_hint')" persistent-hint /></v-col>
                                <v-col cols="12" sm="6"><v-switch v-model="w.deposit.is_interest_bearing" color="primary" :label="t('immo.contracts.dep.interest_bearing')" /></v-col>
                            </v-row>
                            <v-text-field v-model="w.deposit.account_note" :label="t('immo.contracts.dep.account_note')" :hint="t('immo.contracts.dep.separate_hint')" persistent-hint />
                            <v-alert v-if="rate_preview" type="info" variant="tonal" density="compact" class="immo-cn__gap">{{ rate_preview }}</v-alert>
                        </template>
                    </section-card>
                </v-stepper-window-item>

                <!-- 8 Prüfung -->
                <v-stepper-window-item :value="8">
                    <section-card :title="t('immo.contracts.wizard.s8')" icon="mdi-scale-balance">
                        <dl class="immo-cn__sum">
                            <dt>{{ t('immo.contracts.ov.f_type') }}</dt><dd>{{ catLabel('contract_types_immo', w.contract_type_code) }}</dd>
                            <dt>{{ t('immo.contracts.wizard.party') }}</dt><dd>{{ party_summary }}</dd>
                            <dt>{{ t('immo.contracts.col.objects') }}</dt><dd>{{ unit_summary }}</dd>
                            <dt>{{ t('immo.contracts.col.term') }}</dt><dd>{{ formatDate(w.valid_from) }} – {{ w.valid_to ? formatDate(w.valid_to) : t('immo.contracts.open_ended') }}</dd>
                            <dt>{{ t('immo.contracts.col.total') }}</dt><dd>{{ formatMoney(total_monthly) }} {{ t('immo.contracts.wizard.per_month') }}</dd>
                            <dt>{{ t('immo.contracts.akte.deposit') }}</dt><dd>{{ w.deposit.deposit_kind_code === 'none' ? '–' : formatMoney(w.deposit.amount_agreed || 0) }}</dd>
                        </dl>
                        <v-alert v-if="save_error" type="error" variant="tonal" density="compact" class="immo-cn__gap">{{ save_error }}</v-alert>
                        <template v-if="created">
                            <v-alert type="success" variant="tonal" density="compact" class="immo-cn__gap">{{ t('immo.contracts.wizard.created', { no: created.no }) }}</v-alert>
                            <p class="immo-cn__hint">{{ t('immo.contracts.wizard.check_hint') }}</p>
                            <immo-compliance-panel :key="`k${created.id}`" entity_type="contract" :entity_id="created.id" auto_run />
                        </template>
                        <p v-else class="immo-cn__hint">{{ t('immo.contracts.wizard.create_hint') }}</p>
                    </section-card>
                </v-stepper-window-item>
            </v-stepper-window>

            <div class="immo-cn__actions">
                <v-btn variant="text" :disabled="step === 1 || !!created" prepend-icon="mdi-arrow-left" @click="back">{{ t('immo.back') }}</v-btn>
                <v-spacer />
                <div class="immo-cn__next">
                    <v-btn v-if="step < 8" color="primary" variant="flat" append-icon="mdi-arrow-right" @click="next">{{ t('immo.contracts.wizard.next') }}</v-btn>
                    <template v-else-if="!created"><v-btn color="primary" variant="flat" prepend-icon="mdi-check" :loading="saving" @click="create">{{ t('immo.contracts.wizard.create') }}</v-btn></template>
                    <template v-else>
                        <v-btn variant="tonal" :to="{ name: 'immo-contract', params: { id: String(created.id) } }">{{ t('immo.contracts.wizard.keep_draft') }}</v-btn>
                        <v-btn color="primary" variant="flat" prepend-icon="mdi-check-all" :loading="saving" @click="activate">{{ t('immo.contracts.wizard.activate') }}</v-btn>
                    </template>
                </div>
            </div>
        </v-stepper>

        <immo-upload-dialog v-model="upload_open" @uploaded="on_uploaded" />
        <immo-entity-dialog v-model="unit_open" entity="units_immo" :defaults="{ building_id: w.building_id, valid_from: w.valid_from }" :hide="['building_id']" @saved="load_units" />

        <v-dialog v-model="new_person_open" max-width="480" :fullscreen="display.smAndDown.value">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.contracts.wizard.new_person') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="new_person_open = false" /></v-card-title>
                <v-card-text>
                    <v-alert v-if="person_error" type="error" variant="tonal" density="compact" class="immo-cn__gap">{{ person_error }}</v-alert>
                    <v-select v-model="person.party_type_code" :items="party_type_items" :label="t('immo.contracts.wizard.person_type')" />
                    <v-text-field v-if="person.party_type_code === 'natural_person'" v-model="person.first_name" :label="t('immo.contracts.wizard.first_name')" />
                    <v-text-field v-model="person.name" :label="person.party_type_code === 'natural_person' ? t('immo.contracts.wizard.last_name') : t('immo.contracts.wizard.company_name')" autofocus />
                </v-card-text>
                <v-card-actions><v-spacer /><v-btn variant="text" @click="new_person_open = false">{{ t('immo.cancel') }}</v-btn><v-btn color="primary" variant="flat" :loading="person_busy" :disabled="!person.name" @click="save_person">{{ t('immo.save') }}</v-btn></v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import '../../components/immo-labels.css'
import { computed, onMounted, reactive, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { catItems, catLabel } from '../../composables/useImmoCatalog.js'
import { formatDate, formatMoney } from '../../composables/useImmoFormat.js'
import ImmoEntityDialog from '../../components/immo-entity-dialog.vue'
import ImmoUploadDialog from '../../components/immo-upload-dialog.vue'
import ImmoCompliancePanel from '../../components/compliance/immo-compliance-panel.vue'
import ContractsLookup from '../../components/contracts/contracts-lookup.vue'
import { contract_types, loadContractTypes, todayIso } from '../../components/contracts/contracts-common.js'

const route = useRoute()
const router = useRouter()
const { t } = useI18n()
const store = immoStore()
const display = useDisplay()

// Zuordnung Vertragsart -> Hauptposition, Gegenstandsart -> Position / eigene Vertragsart (Einträge der Datenbank-Kataloge)
const MAIN_ITEM = { lease_residential: 'net_cold_rent', lease_commercial: 'net_cold_rent', lease_in: 'net_cold_rent', lease_parking: 'parking_rent', lease_storage: 'storage_rent', land_lease_out: 'land_lease_rent', land_lease_in: 'land_lease_rent', ground_lease_out: 'ground_rent', ground_lease_in: 'ground_rent' }
const EXTRA_ITEM = { parking: 'parking_rent', garage: 'garage_rent', shed: 'shed_rent', storage: 'storage_rent', cellar: 'storage_rent', attic: 'storage_rent', garden: 'garden_rent', land_area: 'garden_rent', roof_area: 'roof_rent' }
const EXTRA_CONTRACT = { parking: 'lease_parking', garage: 'lease_parking', shed: 'land_lease_out', garden: 'land_lease_out', land_area: 'land_lease_out', roof_area: 'land_lease_out', storage: 'lease_storage', cellar: 'lease_storage', attic: 'lease_storage' }
const TYPE_ICON = { lease_residential: 'mdi-home-city-outline', lease_commercial: 'mdi-storefront-outline', lease_parking: 'mdi-car-outline', lease_storage: 'mdi-warehouse', right_of_use: 'mdi-home-heart', lease_in: 'mdi-home-import-outline', land_lease_out: 'mdi-sprout-outline', land_lease_in: 'mdi-sprout', ground_lease_out: 'mdi-terrain', ground_lease_in: 'mdi-terrain' }
const CHOICES = ['lease_residential', 'lease_commercial', 'lease_parking', 'lease_storage', 'land_lease_out', 'land_lease_in', 'lease_in', 'right_of_use', 'ground_lease_out', 'ground_lease_in']

const step = ref(1)
const w = reactive({
    contract_type_code: String(route.query.type || 'lease_residential'), owner_id: store.owner_id || null, parties: [{ k: 1, party_id: null, role_type_code: 'tenant' }],
    building_id: null, main_unit_id: null, extras: [],
    valid_from: '', valid_to: '', handed_over_on: '', signed_on: '', term_type_code: 'open_ended', min_term_until: '', renewal_months: null, term_reason_code: null, notice_months: null, usage_class_code: 'residential',
    rent: null, rent_interval: 'monthly', rent_model_code: 'free', service_charge_mode_code: 'prepayment_settled', prepay_operating: null, prepay_heating: null, flat_rate: null, due_rule_code: 'in_advance_first', costs: {},
    rent_cap_applicable: false, rent_cap_exemption_code: 'none', previous_rent_net: null,
    steps: [{ valid_from: '', amount: null }, { valid_from: '', amount: null }], index: { series_code: 'vpi_de_2020', base_month: '', threshold_kind_code: 'none', threshold_value: null, lock_months: 12 },
    deposit: { deposit_kind_code: 'cash', basis_months: 3, amount_agreed: null, installments_count: 3, is_interest_bearing: false, account_note: '' },
})
const errs = reactive({})
const owner_party = ref(null)
const units = ref([])
const units_loading = ref(false)
const cost_types = ref([])
const has_cost_agreements = computed(() => store.entityInfo('lease_cost_agreements_immo') !== null || true)
const upload_open = ref(false)
const unit_open = ref(false)
const doc_id = ref(null)
const prefill_busy = ref(false)
const prefill_msg = ref('')
const prefill_type = ref('info')
const new_person_open = ref(false)
const person = reactive({ party_type_code: 'natural_person', name: '', first_name: '' })
const person_error = ref('')
const person_busy = ref(false)
const saving = ref(false)
const save_error = ref('')
const created = ref(null)
const dep_max_months = ref(3)
let party_seq = 1

const type_choices = computed(() => CHOICES.filter(c => contract_types.value?.[c]).map(c => ({ code: c, name: contract_types.value[c].name, direction_code: contract_types.value[c].direction_code, icon: TYPE_ICON[c] || 'mdi-file-document-outline' })))
const family = computed(() => contract_types.value?.[w.contract_type_code]?.family_code)
const direction = computed(() => contract_types.value?.[w.contract_type_code]?.direction_code)
const is_land_lease = computed(() => family.value === 'land_lease')
const is_residential = computed(() => w.contract_type_code === 'lease_residential')
const own_role = computed(() => (direction.value === 'expense' ? (is_land_lease.value ? 'lessee' : 'tenant') : (is_land_lease.value ? 'lessor' : 'landlord')))
const counter_roles = computed(() => {
    const codes = direction.value === 'expense' ? (is_land_lease.value ? ['lessor'] : ['landlord']) : (is_land_lease.value ? ['lessee'] : (w.contract_type_code === 'right_of_use' ? ['occupant'] : ['tenant', 'co_tenant', 'occupant']))
    return codes.map(c => ({ value: c, title: catLabel('role_types_immo', c) }))
})
const visible_steps = computed(() => [1, 2, 3, 4, 5, 6, 7, 8].filter(n => n !== 6 || ['step', 'index'].includes(w.rent_model_code)).filter(n => n !== 7 || ['lease_residential', 'lease_commercial', 'lease_in', 'lease_parking', 'lease_storage', 'land_lease_out'].includes(w.contract_type_code)).map(n => ({ n })))
const rent_label = computed(() => ({ land_lease_out: t('immo.contracts.wizard.rent_pacht_out'), land_lease_in: t('immo.contracts.wizard.rent_pacht_in'), ground_lease_out: t('immo.contracts.wizard.rent_ground'), ground_lease_in: t('immo.contracts.wizard.rent_ground') })[w.contract_type_code] || t('immo.contracts.wizard.rent'))
const term_items = computed(() => catItems('term_types_immo'))
const reason_items = computed(() => catItems('term_reasons_immo'))
const usage_items = computed(() => catItems('usage_classes_immo'))
const model_items = computed(() => catItems('rent_models_immo').filter(x => ['free', 'step', 'index', 'fixed', 'turnover', 'review_clause'].includes(x.value)))
const sc_items = computed(() => catItems('service_charge_modes_immo'))
const due_items = computed(() => catItems('due_rules_immo'))
const interval_items = computed(() => catItems('billing_intervals_immo').filter(x => ['monthly', 'quarterly', 'half_yearly', 'yearly'].includes(x.value)))
const series_items = computed(() => catItems('index_series_immo'))
const threshold_items = computed(() => catItems('index_threshold_kinds_immo'))
const dep_kind_items = computed(() => catItems('deposit_kinds_immo'))
const cap_ex_items = computed(() => catItems('rent_cap_exemptions_immo'))
const party_type_items = computed(() => catItems('party_types_immo'))
const mode_items = computed(() => [{ value: 'included', title: t('immo.contracts.wizard.mode_included') }, { value: 'separate', title: t('immo.contracts.wizard.mode_separate') }])
const extra_candidates = computed(() => units.value.filter(u => u.key !== w.main_unit_id))
const included_extras = computed(() => w.extras.filter(e => e.mode === 'included'))
const total_monthly = computed(() => (Number(w.rent || 0) + Number(w.prepay_operating || 0) + Number(w.prepay_heating || 0) + Number(w.flat_rate || 0) + included_extras.value.reduce((s, e) => s + Number(e.amount || 0), 0)))
const dep_over = computed(() => Number(w.deposit.basis_months) > Number(dep_max_months.value))
const rate_preview = computed(() => {
    const n = Number(w.deposit.installments_count || 1), a = Number(w.deposit.amount_agreed || 0)
    return n > 0 && a > 0 ? t('immo.contracts.wizard.rate_preview', { n, amount: formatMoney(a / n) }) : ''
})
const party_summary = computed(() => [owner_party.value?.label, ...w.parties.filter(p => p.party_id).map(p => party_names[p.party_id] || ('#' + p.party_id))].filter(Boolean).join(', '))
const unit_summary = computed(() => [units.value.find(u => u.key === w.main_unit_id)?.label, ...w.extras.map(e => e.label)].filter(Boolean).join(', ') || '–')
const party_names = reactive({})

watch(() => w.parties.map(p => p.party_id), async (ids) => {
    const missing = ids.filter(i => i && !party_names[i])
    if (!missing.length) return
    try { for (const it of (await store.immoCall('entityLookup', { entity: 'parties_immo', ids: missing })).items || []) party_names[it.key] = it.label } catch { /* Anzeige nur */ }
})

function pick_type(code) {
    w.contract_type_code = code
    w.parties.forEach(p => { p.role_type_code = counter_roles.value[0].value })
    const fam = contract_types.value?.[code]?.family_code
    w.usage_class_code = code === 'lease_commercial' ? 'commercial' : (fam === 'land_lease' ? 'land' : 'residential')
    w.term_type_code = fam === 'land_lease' ? 'open_ended' : 'open_ended'
    if (code === 'right_of_use') w.rent = 0
}
async function on_owner() {
    owner_party.value = null
    if (!w.owner_id) return
    try {
        const o = await store.immoCall('entityGet', { entity: 'owners_immo', id: w.owner_id })
        owner_party.value = { id: o.values.party_id, label: o.labels.party_id || o.label }
    } catch { /* ohne Eigentümer-Anzeige */ }
}
function add_party() { w.parties.push({ k: ++party_seq, party_id: null, role_type_code: counter_roles.value[w.parties.length === 0 ? 0 : (counter_roles.value.length > 1 ? 1 : 0)].value }) }
async function save_person() {
    person_busy.value = true
    person_error.value = ''
    try {
        const natural = person.party_type_code === 'natural_person'
        const name = natural && person.first_name ? `${person.first_name} ${person.name}` : person.name
        const p = await store.immoCall('entitySave', { entity: 'parties_immo', values: { party_type_code: person.party_type_code } })
        await store.immoCall('entitySave', { entity: 'party_names_immo', values: { party_id: p.key, name_kind_code: 'legal', name, ...(natural ? { last_name: person.name, first_name: person.first_name || null } : {}), valid_from: w.valid_from || '2000-01-01' } })
        const slot = w.parties.find(x => !x.party_id)
        if (slot) slot.party_id = p.key; else w.parties.push({ k: ++party_seq, party_id: p.key, role_type_code: counter_roles.value[0].value })
        party_names[p.key] = name
        new_person_open.value = false
        person.name = ''; person.first_name = ''
    } catch (e) { person_error.value = store.errorText(e) } finally { person_busy.value = false }
}
async function load_units() {
    units.value = []
    if (!w.building_id) return
    units_loading.value = true
    try { units.value = (await store.immoCall('entityList', { entity: 'units_immo', filter: [{ column: 'building_id', op: 'eq', value: w.building_id }], limit: 200, sort: [{ column: 'name', dir: 'asc' }], columns: ['name', 'unit_type_code'] })).rows || [] } catch { units.value = [] } finally { units_loading.value = false }
}
function on_main(v) { w.extras = w.extras.filter(e => e.unit_id !== v) }
const extra_of = (id) => w.extras.find(e => e.unit_id === id)
function toggle_extra(u, on) {
    if (on) w.extras.push({ unit_id: u.key, label: u.label, unit_type_code: u.values.unit_type_code, mode: ['shed', 'garden', 'land_area', 'roof_area'].includes(u.values.unit_type_code) ? 'separate' : 'included', amount: null })
    else w.extras = w.extras.filter(e => e.unit_id !== u.key)
}
function toggle_cost(c, on) {
    const costs = { ...w.costs }
    if (on) costs[c.code] = c.typical_agreed_key_type_code || c.default_key_type_code || 'metric'
    else delete costs[c.code]
    w.costs = costs
}
function pick_betrkv() { const costs = {}; for (const c of cost_types.value) if (c.betrkv_no) costs[c.code] = c.typical_agreed_key_type_code || c.default_key_type_code || 'metric'; w.costs = costs }
function dep_from_months() { if (w.rent && w.deposit.basis_months) w.deposit.amount_agreed = Math.round(Number(w.deposit.basis_months) * Number(w.rent) * 100) / 100 }
function step_gap(i) {
    const a = w.steps[i - 1]?.valid_from, b = w.steps[i]?.valid_from
    if (!a || !b) return '–'
    const d = new Date(b), e = new Date(a)
    return (d.getFullYear() - e.getFullYear()) * 12 + d.getMonth() - e.getMonth()
}

function validate(n) {
    Object.keys(errs).forEach(k => delete errs[k])
    const req = t('immo.error.IMMO_REQUIRED')
    if (n === 1 && !w.owner_id) errs.owner_id = req
    if (n === 2 && w.contract_type_code !== 'right_of_use' && !w.parties.some(p => p.party_id)) errs.parties = t('immo.contracts.wizard.need_party')
    if (n === 3 && w.building_id && !w.main_unit_id) errs.main_unit_id = req
    if (n === 4) {
        if (!w.valid_from) errs.valid_from = req
        if (['fixed_term', 'auto_renew'].includes(w.term_type_code) && !w.valid_to) errs.valid_to = req
        if (is_residential.value && w.term_type_code === 'fixed_term' && !w.term_reason_code) errs.term_reason_code = req
    }
    if (n === 5 && (w.rent === null || w.rent === '' || Number(w.rent) < 0) && w.contract_type_code !== 'right_of_use') errs.rent = req
    return Object.keys(errs).length === 0
}
function next() {
    if (!validate(step.value)) return
    const order = visible_steps.value.map(s => s.n)
    const nx = order[order.indexOf(step.value) + 1]
    if (nx === 6 && w.rent_model_code === 'step' && w.steps.every(s => !s.valid_from) && w.valid_from) w.steps = [{ valid_from: addYears(w.valid_from, 1), amount: w.rent ? Math.round(Number(w.rent) * 1.05) : null }, { valid_from: addYears(w.valid_from, 2), amount: w.rent ? Math.round(Number(w.rent) * 1.1) : null }]
    if (nx === 6 && w.rent_model_code === 'index' && !w.index.base_month) w.index.base_month = w.valid_from
    if (nx === 7) dep_from_months()
    step.value = nx
}
function back() {
    const order = visible_steps.value.map(s => s.n)
    step.value = order[Math.max(0, order.indexOf(step.value) - 1)]
}
function addYears(iso, n) { const d = new Date(iso + 'T00:00:00'); d.setFullYear(d.getFullYear() + n); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}` }

// ---- Aus Dokument -------------------------------------------------------------------------------------------------
function on_uploaded(res) {
    doc_id.value = res?.document_id || res?.document?.id || null
    prefill_msg.value = doc_id.value ? t('immo.contracts.wizard.from_doc_uploaded') : ''
    prefill_type.value = 'info'
}
async function run_prefill() {
    prefill_busy.value = true
    prefill_msg.value = ''
    try {
        const res = await store.immoCall('immoFormsPrefill', { form_code: 'lease_create', entity: {}, document_ids: [doc_id.value] })
        const f = Object.fromEntries((res.fields || []).filter(x => x.value !== undefined && x.value !== null && x.value !== '').map(x => [x.key, x.value]))
        let n = 0
        const set = (obj, key, val, num = false) => { if (val !== undefined) { obj[key] = num ? Number(String(val).replace(',', '.')) : val; n++ } }
        set(w, 'valid_from', f.contract_start); set(w, 'signed_on', f.signed_on); set(w, 'term_type_code', f.term_type_code); set(w, 'rent', f.net_cold_rent, true)
        set(w, 'prepay_operating', f.operating_prepayment, true); set(w, 'prepay_heating', f.heating_prepayment, true); set(w.deposit, 'amount_agreed', f.deposit_amount, true); set(w, 'notice_months', f.notice_months, true)
        if (n) { prefill_msg.value = t('immo.contracts.wizard.from_doc_done', { n }); prefill_type.value = 'success' }
        else { prefill_msg.value = res.job ? t('immo.contracts.wizard.from_doc_wait') : t('immo.contracts.wizard.from_doc_none'); prefill_type.value = 'info' }
    } catch (e) { prefill_msg.value = e.isMissing ? t('immo.contracts.wizard.from_doc_missing') : store.errorText(e); prefill_type.value = 'warning' } finally { prefill_busy.value = false }
}

// ---- Anlegen --------------------------------------------------------------------------------------------------------
function build_main() {
    const from = w.valid_from
    const main_type = MAIN_ITEM[w.contract_type_code]
    const items = []
    if (main_type && w.rent !== null && w.rent !== '') items.push({ item_type_code: main_type, position_no: 1, amount: Number(w.rent), interval_code: is_land_lease.value ? w.rent_interval : null, valid_from: from, change_reason_code: 'contract' })
    if (w.service_charge_mode_code === 'prepayment_settled' && !is_land_lease.value) {
        if (w.prepay_operating) items.push({ item_type_code: 'prepayment_operating', position_no: 1, amount: Number(w.prepay_operating), valid_from: from, change_reason_code: 'contract' })
        if (w.prepay_heating) items.push({ item_type_code: 'prepayment_heating', position_no: 1, amount: Number(w.prepay_heating), valid_from: from, change_reason_code: 'contract' })
    }
    if (w.service_charge_mode_code === 'flat_rate' && w.flat_rate) items.push({ item_type_code: 'flat_rate_operating', position_no: 1, amount: Number(w.flat_rate), valid_from: from, change_reason_code: 'contract' })
    let pos = {}
    for (const e of included_extras.value) {
        const ty = EXTRA_ITEM[e.unit_type_code] || 'storage_rent'
        pos[ty] = (pos[ty] || 0) + 1
        items.push({ item_type_code: ty, position_no: pos[ty], amount: Number(e.amount || 0), valid_from: from, change_reason_code: 'contract', label: e.label })
    }
    const parties = [{ party_id: owner_party.value?.id, role_type_code: own_role.value, valid_from: from }, ...w.parties.filter(p => p.party_id).map((p, i) => ({ party_id: p.party_id, role_type_code: p.role_type_code, is_primary: i === 0, valid_from: from }))].filter(p => p.party_id)
    const objects = []
    if (w.main_unit_id) objects.push({ unit_id: w.main_unit_id, object_role_code: 'main', valid_from: from })
    for (const e of included_extras.value) objects.push({ unit_id: e.unit_id, object_role_code: 'included_ancillary', valid_from: from })
    const body = {
        contract: { contract_type_code: w.contract_type_code, owner_id: w.owner_id, valid_from: from, valid_to: w.valid_to || null, signed_on: w.signed_on || null, status_code: 'draft', term_type_code: w.term_type_code, min_term_until: w.min_term_until || null, renewal_months: w.renewal_months || null, notice_months: w.notice_months || null, due_rule_code: w.due_rule_code, due_day: 1, title: unit_summary.value !== '–' ? unit_summary.value : null },
        terms: { rent_model_code: w.rent_model_code, service_charge_mode_code: w.service_charge_mode_code, valid_from: from },
        parties, objects, items,
    }
    if (!is_land_lease.value && !['right_of_use'].includes(w.contract_type_code)) body.lease = { usage_class_code: w.usage_class_code, handed_over_on: w.handed_over_on || from, term_reason_code: w.term_type_code === 'fixed_term' ? w.term_reason_code : null, rent_cap_applicable: !!w.rent_cap_applicable, rent_cap_exemption_code: w.rent_cap_applicable ? w.rent_cap_exemption_code : null, previous_rent_net: w.rent_cap_applicable ? w.previous_rent_net : null }
    else body.lease = { usage_class_code: w.usage_class_code, handed_over_on: w.handed_over_on || from }
    if (w.rent_model_code === 'step' && main_type) {
        body.steps = w.steps.filter(s => s.valid_from && s.amount).map((s, i) => ({ item_type_code: main_type, position_no: 1, step_no: i + 2, amount: Number(s.amount), valid_from: s.valid_from }))
        body.steps.unshift({ item_type_code: main_type, position_no: 1, step_no: 1, amount: Number(w.rent), valid_from: from })
    }
    if (w.rent_model_code === 'index' && main_type) body.index_clauses = [{ item_type_code: main_type, position_no: 1, rent_model_code: 'index', series_code: w.index.series_code, base_month: w.index.base_month || from, threshold_kind_code: w.index.threshold_kind_code, threshold_value: w.index.threshold_kind_code !== 'none' ? w.index.threshold_value : null, lock_months: w.index.lock_months ?? 12, pass_through_pct: 100, valid_from: from }]
    if (visible_steps.value.some(s => s.n === 7) && w.deposit.deposit_kind_code !== 'none' && Number(w.deposit.amount_agreed) > 0) body.deposit = { deposit_kind_code: w.deposit.deposit_kind_code, amount_agreed: Number(w.deposit.amount_agreed), basis_months: w.deposit.basis_months, installments_count: w.deposit.installments_count, is_interest_bearing: w.deposit.is_interest_bearing, account_note: w.deposit.account_note || null, agreed_on: w.signed_on || null, valid_from: from }
    return body
}
function build_separate(e) {
    const from = w.valid_from
    const type = EXTRA_CONTRACT[e.unit_type_code] || 'lease_storage'
    const land = contract_types.value?.[type]?.family_code === 'land_lease'
    const counter = land ? 'lessee' : 'tenant'
    const own = land ? 'lessor' : 'landlord'
    const item = land ? 'land_lease_rent' : ({ lease_parking: 'parking_rent', lease_storage: 'storage_rent' })[type]
    const item_type = EXTRA_ITEM[e.unit_type_code] && land ? EXTRA_ITEM[e.unit_type_code] : item
    return {
        contract: { contract_type_code: type, owner_id: w.owner_id, valid_from: from, status_code: 'draft', due_rule_code: w.due_rule_code, due_day: 1, title: e.label, term_type_code: 'open_ended' },
        lease: { usage_class_code: land ? 'land' : 'ancillary', handed_over_on: w.handed_over_on || from },
        terms: { rent_model_code: 'free', service_charge_mode_code: 'none', valid_from: from },
        parties: [{ party_id: owner_party.value?.id, role_type_code: own, valid_from: from }, ...w.parties.filter(p => p.party_id).map((p, i) => ({ party_id: p.party_id, role_type_code: counter, is_primary: i === 0, valid_from: from }))].filter(p => p.party_id),
        objects: [{ unit_id: e.unit_id, object_role_code: 'main', valid_from: from }],
        items: [{ item_type_code: item_type, position_no: 1, amount: Number(e.amount || 0), interval_code: land ? 'monthly' : null, valid_from: from, change_reason_code: 'contract' }],
    }
}
async function create() {
    saving.value = true
    save_error.value = ''
    try {
        const body = build_main()
        const res = await store.immoCall('saveLease', body)
        const id = res.contract_id
        // vereinbarte Betriebskostenarten (Kostenvereinbarungen) je Art
        for (const [code, key] of Object.entries(w.costs)) {
            try { await store.immoCall('entitySave', { entity: 'lease_cost_agreements_immo', values: { contract_id: id, cost_type_code: code, is_agreed: true, key_type_code: key, valid_from: w.valid_from } }) } catch { /* einzelne Art nicht übernommen */ }
        }
        // eigene Pacht-/Mietverträge für Nebenobjekte
        const others = []
        for (const e of w.extras.filter(x => x.mode === 'separate')) {
            const r2 = await store.immoCall('saveLease', build_separate(e))
            others.push(r2.contract_id)
        }
        const g = await store.immoCall('entityGet', { entity: 'contracts_immo', id })
        created.value = { id, no: g.values.contract_no || ('#' + id), others }
    } catch (e) {
        Object.assign(errs, store.fieldErrors(e))
        save_error.value = store.errorText(e)
    } finally { saving.value = false }
}
async function activate() {
    saving.value = true
    save_error.value = ''
    try {
        for (const id of [created.value.id, ...created.value.others]) await store.immoCall('saveLease', { contract_id: id, contract: { status_code: 'active' } })
        router.push({ name: 'immo-contract', params: { id: String(created.value.id) } })
    } catch (e) { save_error.value = store.errorText(e) } finally { saving.value = false }
}

onMounted(async () => {
    await loadContractTypes()
    if (!w.valid_from) w.valid_from = todayIso()
    if (w.owner_id) on_owner()
    // Aufruf aus einer leeren Wohnung („Neu vermieten“): Haus und Wohnung sind schon gewählt
    if (route.query.unit_id) {
        try {
            const u = await store.immoCall('entityGet', { entity: 'units_immo', id: Number(route.query.unit_id) })
            w.building_id = u.values.building_id
            await load_units()
            w.main_unit_id = units.value.find(x => Number(x.key) === Number(route.query.unit_id))?.key ?? null
        } catch { /* ohne Vorbelegung weiter */ }
    }
    try { cost_types.value = ((await store.immoCall('entityList', { entity: 'cost_types_immo', limit: 200, sort: [{ column: 'sort', dir: 'asc' }], columns: ['name', 'betrkv_no', 'default_key_type_code', 'typical_agreed_key_type_code', 'allocable_residential'] })).rows || []).filter(r => r.values.allocable_residential !== false).map(r => ({ code: r.key, name: r.values.name || r.label, betrkv_no: r.values.betrkv_no, default_key_type_code: r.values.default_key_type_code, typical_agreed_key_type_code: r.values.typical_agreed_key_type_code })) } catch { cost_types.value = [] }
    try { dep_max_months.value = (await store.immoCall('getLegalParam', { key: 'immo.551.max_months' })).param?.value ?? 3 } catch { /* Standard 3 */ }
})
</script>

<style scoped>
.immo-cn { background: transparent; box-shadow: none; }
.immo-cn__body { padding: var(--oserp-gap) 0; }
.immo-cn__gap { margin-top: var(--oserp-gap); }
.immo-cn__hint, .immo-cn__muted { color: var(--oserp-text-muted); font-size: 0.875rem; }
.immo-cn__hint { margin-bottom: var(--oserp-gap); }
.immo-cn__row { display: flex; flex-wrap: wrap; gap: var(--oserp-gap); }
.immo-cn__types { display: grid; grid-template-columns: repeat(auto-fill, minmax(13rem, 1fr)); gap: var(--oserp-gap); }
.immo-cn__type { display: flex; flex-direction: column; align-items: flex-start; gap: var(--oserp-gap-xs); padding: var(--oserp-gap) var(--oserp-gap-lg); text-align: left; background: var(--oserp-surface); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); cursor: pointer; color: inherit; }
.immo-cn__type:hover, .immo-cn__type:focus-visible { border-color: var(--oserp-primary); outline: none; }
.immo-cn__type--on { border-color: var(--oserp-primary); background: var(--oserp-primary-soft); }
.immo-cn__type-name { font-weight: 600; }
.immo-cn__type-dir { color: var(--oserp-text-muted); font-size: 0.8125rem; }
.immo-cn__own { display: flex; align-items: center; gap: var(--oserp-gap); padding: var(--oserp-gap); margin-bottom: var(--oserp-gap); background: var(--oserp-surface-soft); border-radius: var(--oserp-radius-sm); }
.immo-cn__party { display: flex; align-items: flex-start; gap: var(--oserp-gap); flex-wrap: wrap; }
.immo-cn__party-pick { flex: 2 1 14rem; }
.immo-cn__party-role { flex: 1 1 10rem; }
.immo-cn__extras { margin-top: var(--oserp-gap); }
.immo-cn__extra { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap); }
.immo-cn__extra-mode { flex: 1 1 14rem; max-width: 22rem; }
.immo-cn__extra-amount { flex: 1 1 8rem; max-width: 12rem; }
.immo-cn__costs { column-count: 2; column-gap: var(--oserp-gap-lg); }
.immo-cn__step { display: flex; flex-wrap: wrap; gap: var(--oserp-gap); align-items: flex-start; }
.immo-cn__step > * { flex: 1 1 10rem; }
.immo-cn__step .v-btn { flex: 0 0 auto; }
.immo-cn__sum { display: grid; grid-template-columns: minmax(9rem, max-content) 1fr; gap: var(--oserp-gap-xs) var(--oserp-gap-lg); margin: 0; }
.immo-cn__sum dd { margin: 0; }
.immo-cn__actions { display: flex; align-items: center; gap: var(--oserp-gap); padding: var(--oserp-gap) 0; }
.immo-cn__next { display: flex; flex-wrap: wrap; gap: var(--oserp-gap); justify-content: flex-end; }
@media (max-width: 600px) { .immo-cn__costs { column-count: 1; } .immo-cn__sum { grid-template-columns: 1fr; } }
@media (max-width: 600px) {
    .immo-cn :deep(.v-stepper-item__content) { display: none; }
    .immo-cn :deep(.v-stepper-item) { padding-inline: 0; min-width: 0; flex: 1 1 0; justify-content: center; }
    .immo-cn :deep(.v-stepper-header .v-divider) { display: none; }
    .immo-cn :deep(.v-stepper-header) { justify-content: space-between; }
}
</style>
