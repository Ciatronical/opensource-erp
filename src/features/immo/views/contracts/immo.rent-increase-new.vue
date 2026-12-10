<!-- src/features/immo/views/contracts/immo.rent-increase-new.vue -->
<!--
    Assistent „Mieterhöhung“ in vier Schritten: 1 Vertrag und Art (§ 558, § 557a, § 557b, § 559, § 560, Vereinbarung),
    2 Berechnung mit Live-Rechnung und Begründungsmittel, 3 Entwurf und Rechtsprüfung, 4 Empfänger, Schreiben und Versand.
    Alle Zahlen und Fristen rechnet die Datenbank (getRentIncreaseOptions, getIndexRent, calcModernization, createRentIncrease);
    die Oberfläche zeigt sie an und bestätigt nur.
-->
<template>
    <div class="immo-lbl">
        <page-header :title="t('immo.contracts.wiz_inc.title')" :subtitle="t('immo.contracts.wiz_inc.subtitle')" :back-to="back_to" />

        <v-stepper v-model="step" alt-labels flat class="immo-wi">
            <v-stepper-header>
                <v-stepper-item v-for="s in steps" :key="s.n" :value="s.n" :title="t(s.title)" :complete="step > s.n" :color="step >= s.n ? 'primary' : undefined" />
            </v-stepper-header>

            <v-stepper-window class="immo-wi__body">
                <!-- 1 Vertrag und Art -->
                <v-stepper-window-item :value="1">
                    <section-card :title="t('immo.contracts.wiz_inc.s1')" icon="mdi-file-sign">
                        <contracts-lookup v-model="contract_id" entity="contracts_immo" :label="t('immo.contracts.wiz_inc.contract')" @update:model-value="on_contract" />
                        <v-select v-model="kind" :items="kind_items" :label="t('immo.contracts.wiz_inc.kind')" :disabled="!contract_id" />
                        <v-alert v-if="kind" type="info" variant="tonal" density="compact" icon="mdi-scale-balance">{{ legal_kind }}</v-alert>
                        <v-alert v-if="lease_error" type="error" variant="tonal" density="compact" class="immo-wi__gap">{{ store.errorText(lease_error) }}</v-alert>
                    </section-card>
                </v-stepper-window-item>

                <!-- 2 Berechnung -->
                <v-stepper-window-item :value="2">
                    <section-card :title="t('immo.contracts.wiz_inc.s2')" icon="mdi-calculator-variant-outline">
                        <v-progress-linear v-if="opt_loading" indeterminate />

                        <template v-if="kind === 'sec_558'">
                            <v-row density="compact">
                                <v-col cols="12" sm="6"><v-text-field v-model="planned_receipt_on" type="date" :label="t('immo.contracts.wiz_inc.receipt')" :hint="t('immo.contracts.wiz_inc.receipt_hint')" persistent-hint @update:model-value="load_options" /></v-col>
                            </v-row>
                            <v-alert v-if="opt_error" type="warning" variant="tonal" density="compact" class="immo-wi__gap">{{ store.errorText(opt_error) }}</v-alert>
                            <template v-else-if="opt">
                                <v-alert v-for="b in (opt.blocked || [])" :key="b.code" :type="b.hard ? 'error' : 'warning'" variant="tonal" density="compact" class="immo-wi__gap">{{ b.message }}<template v-if="b.until"> ({{ t('immo.contracts.inc.until', { date: formatDate(b.until) }) }})</template></v-alert>
                                <div class="immo-wi__grid">
                                    <div class="immo-wi__fact"><span>{{ t('immo.contracts.inc.current') }}</span><strong>{{ formatMoney(opt.current_rent) }}</strong><small>{{ formatNumber(opt.area_m2, 2) }} m² · {{ formatMoney(opt.current_per_m2) }}/m²</small></div>
                                    <div class="immo-wi__fact"><span>{{ t('immo.contracts.wiz_inc.cap') }}</span><strong>{{ formatMoney(opt.cap_max) }}</strong><small>{{ t('immo.contracts.wiz_inc.cap_of', { pct: opt.cap_pct, base: formatMoney(opt.cap_base_rent) }) }}</small></div>
                                    <div class="immo-wi__fact"><span>{{ t('immo.contracts.inc.comparative') }}</span><strong>{{ opt.comparative_max ? formatMoney(opt.comparative_max) : '–' }}</strong><small>{{ opt.comparative_per_m2 ? formatMoney(opt.comparative_per_m2) + '/m²' : t('immo.contracts.inc.no_comparative') }}</small></div>
                                    <div class="immo-wi__fact immo-wi__fact--main"><span>{{ t('immo.contracts.inc.max') }}</span><strong>{{ formatMoney(opt.max_amount) }}</strong><small>{{ catLabel('limit_reasons_immo', opt.limit_reason_code, opt.limit_reason_code) }}</small></div>
                                </div>
                                <ul class="immo-wi__dates">
                                    <li>{{ t('immo.contracts.wiz_inc.d_effective', { date: formatDate(opt.earliest_effective_from) }) }}</li>
                                    <li>{{ t('immo.contracts.wiz_inc.d_consent', { date: formatDate(opt.consent_deadline) }) }}</li>
                                    <li>{{ t('immo.contracts.wiz_inc.d_suit', { date: formatDate(opt.suit_deadline) }) }}</li>
                                    <li>{{ t('immo.contracts.wiz_inc.d_special', { until: formatDate(opt.special_termination_until), end: formatDate(opt.special_termination_end) }) }}</li>
                                </ul>
                                <v-alert v-if="opt.better_later" type="info" variant="tonal" density="compact" class="immo-wi__gap">{{ t('immo.contracts.wiz_inc.better_later', { date: formatDate(opt.better_later.receipt_from), amount: formatMoney(opt.better_later.max) }) }}</v-alert>
                                <v-alert v-if="!opt.comparative?.found" type="warning" variant="tonal" density="compact" class="immo-wi__gap">
                                    {{ t('immo.contracts.wiz_inc.no_comparative') }}
                                    <template #append><v-btn size="small" variant="tonal" prepend-icon="mdi-plus" @click="comp_open = true">{{ t('immo.contracts.wiz_inc.add_comparative') }}</v-btn></template>
                                </v-alert>
                            </template>
                            <v-divider class="immo-wi__gap" />
                            <v-row density="compact">
                                <v-col cols="12" sm="6"><v-text-field v-model.number="requested_amount" type="number" step="0.01" suffix="€" :label="t('immo.contracts.wiz_inc.new_rent')" :error-messages="over_max ? t('immo.contracts.wiz_inc.over_max') : ''" /></v-col>
                                <v-col cols="12" sm="6" class="immo-wi__live" aria-live="polite">
                                    <div v-if="live">{{ t('immo.contracts.wiz_inc.live', { diff: formatMoney(live.diff), pct: formatPercent(live.pct), m2: formatMoney(live.per_m2) }) }}</div>
                                    <v-btn v-if="opt?.max_amount" size="small" variant="text" @click="requested_amount = Number(opt.max_amount)">{{ t('immo.contracts.wiz_inc.use_max') }}</v-btn>
                                </v-col>
                                <v-col cols="12" sm="6"><v-select v-model="justification_means_code" :items="means_items" :label="t('immo.contracts.wiz_inc.means')" clearable /></v-col>
                                <v-col cols="12" sm="6"><v-text-field v-model="justification_ref" :label="t('immo.contracts.wiz_inc.ref')" :hint="t('immo.contracts.wiz_inc.ref_hint')" persistent-hint /></v-col>
                            </v-row>
                            <div v-if="justification_means_code === 'own_comparables'" class="immo-wi__comps">
                                <p class="immo-wi__hint">{{ t('immo.contracts.wiz_inc.comps_hint') }}</p>
                                <v-btn size="small" variant="tonal" prepend-icon="mdi-home-search-outline" :loading="comps_loading" @click="load_comparables">{{ t('immo.contracts.wiz_inc.comps_suggest') }}</v-btn>
                                <v-list v-if="comps.length" density="compact" select-strategy="leaf">
                                    <v-list-item v-for="(c, i) in comps" :key="i" @click="c._on = !c._on">
                                        <template #prepend><v-checkbox-btn :model-value="c._on" /></template>
                                        <v-list-item-title>{{ c.street }}, {{ c.zipcode }} {{ c.city }}</v-list-item-title>
                                        <v-list-item-subtitle>{{ formatNumber(c.living_area_m2, 1) }} m² · {{ formatMoney(c.rent_per_m2) }}/m² · {{ formatMoney(c.rent_net) }}</v-list-item-subtitle>
                                    </v-list-item>
                                </v-list>
                                <p class="immo-wi__hint">{{ t('immo.contracts.wiz_inc.comps_selected', { n: comps.filter(c => c._on).length }) }}</p>
                            </div>
                        </template>

                        <template v-else-if="kind === 'step'">
                            <p class="immo-wi__hint">{{ t('immo.contracts.wiz_inc.step_hint') }}</p>
                            <v-select v-model="lease_step_id" :items="step_items" :label="t('immo.contracts.wiz_inc.step_pick')" :no-data-text="t('immo.contracts.wiz_inc.step_none')" />
                        </template>

                        <template v-else-if="kind === 'index'">
                            <p class="immo-wi__hint">{{ t('immo.contracts.wiz_inc.index_hint') }}</p>
                            <v-select v-model="clause_id" :items="clause_items" :label="t('immo.contracts.wiz_inc.index_pick')" :no-data-text="t('immo.contracts.wiz_inc.index_none')" @update:model-value="load_index" />
                            <v-alert v-if="idx_error" type="warning" variant="tonal" density="compact">{{ store.errorText(idx_error) }}</v-alert>
                            <template v-else-if="idx">
                                <dl class="immo-wi__kv">
                                    <dt>{{ t('immo.contracts.rent.index_base_value') }}</dt><dd>{{ formatNumber(idx.base_value, 3) }} ({{ formatDate(idx.base_month) }})</dd>
                                    <dt>{{ t('immo.contracts.rent.index_now') }}</dt><dd>{{ formatNumber(idx.new_value, 3) }} ({{ formatDate(idx.new_month) }})</dd>
                                    <dt>{{ t('immo.contracts.rent.index_change') }}</dt><dd>{{ formatPercent(idx.change_pct) }} · {{ formatNumber(idx.change_points, 3) }} {{ t('immo.contracts.rent.index_points') }}</dd>
                                    <dt>{{ t('immo.contracts.rent.index_new_rent') }}</dt><dd><strong>{{ idx.new_rent ? formatMoney(idx.new_rent) : '–' }}</strong> ({{ t('immo.contracts.rent.index_old', { amount: formatMoney(idx.current_rent) }) }})</dd>
                                    <dt>{{ t('immo.contracts.rent.index_effective') }}</dt><dd>{{ idx.effective_from ? formatDate(idx.effective_from) : '–' }}</dd>
                                </dl>
                                <v-alert v-if="!idx.threshold_reached || !idx.new_rent" type="info" variant="tonal" density="compact">{{ t('immo.contracts.rent.index_no_threshold') }}</v-alert>
                                <v-alert v-for="(f, fi) in (idx.findings || [])" :key="fi" type="info" variant="tonal" density="compact" class="immo-wi__gap">{{ f.message }}</v-alert>
                            </template>
                        </template>

                        <template v-else-if="kind === 'sec_559'">
                            <p class="immo-wi__hint">{{ t('immo.contracts.wiz_inc.mod_hint') }}</p>
                            <v-select v-model="allocation_id" :items="alloc_items" :label="t('immo.contracts.wiz_inc.mod_pick')" :no-data-text="t('immo.contracts.wiz_inc.mod_none')" @update:model-value="load_alloc" />
                            <v-alert v-if="!alloc_items.length" type="info" variant="tonal" density="compact">
                                {{ t('immo.contracts.wiz_inc.mod_create') }}
                                <template #append><v-btn size="small" variant="tonal" :to="{ name: 'immo-entities', params: { entity: 'modernizations_immo' }, query: { new: '1' } }">{{ t('immo.contracts.wiz_inc.mod_create_go') }}</v-btn></template>
                            </v-alert>
                            <dl v-if="alloc_calc" class="immo-wi__kv">
                                <dt>{{ t('immo.contracts.wiz_inc.mod_cost') }}</dt><dd>{{ formatMoney(alloc_calc.eligible_cost) }}</dd>
                                <dt>{{ t('immo.contracts.wiz_inc.mod_increase') }}</dt><dd><strong>{{ formatMoney(alloc_calc.final_monthly_increase) }}</strong> {{ t('immo.contracts.wiz_inc.per_month') }}</dd>
                                <dt>{{ t('immo.contracts.wiz_inc.mod_delay') }}</dt><dd>{{ alloc_calc.delayed_months || 0 }}</dd>
                            </dl>
                            <v-alert v-if="alloc_calc?.requires_legal_review" type="warning" variant="tonal" density="compact" class="immo-wi__gap">{{ t('immo.contracts.wiz_inc.legal_review') }}</v-alert>
                        </template>

                        <template v-else-if="kind === 'sec_560_prepayment'">
                            <p class="immo-wi__hint">{{ t('immo.contracts.wiz_inc.prep_hint') }}</p>
                            <v-select v-model="settlement_id" :items="settlement_items" :label="t('immo.contracts.wiz_inc.prep_pick')" :no-data-text="t('immo.contracts.wiz_inc.prep_none')" />
                        </template>

                        <template v-else-if="kind">
                            <p class="immo-wi__hint">{{ t('immo.contracts.wiz_inc.free_hint') }}</p>
                            <v-row density="compact">
                                <v-col cols="12" sm="6"><v-select v-model="item_type_code" :items="item_type_items" :label="t('immo.contracts.rent.position')" /></v-col>
                                <v-col cols="12" sm="6"><v-text-field v-model.number="requested_amount" type="number" step="0.01" suffix="€" :label="t('immo.contracts.wiz_inc.new_amount')" /></v-col>
                                <v-col cols="12" sm="6"><v-text-field v-model="effective_from" type="date" :label="t('immo.contracts.wiz_inc.effective_from')" /></v-col>
                            </v-row>
                        </template>
                    </section-card>
                </v-stepper-window-item>

                <!-- 3 Entwurf und Rechtsprüfung -->
                <v-stepper-window-item :value="3">
                    <section-card :title="t('immo.contracts.wiz_inc.s3')" icon="mdi-scale-balance">
                        <v-progress-linear v-if="draft_loading" indeterminate />
                        <v-alert v-if="draft_error" type="error" variant="tonal" density="compact">{{ draft_error }}</v-alert>
                        <template v-else-if="draft">
                            <dl class="immo-wi__kv">
                                <dt>{{ t('immo.contracts.inc.old') }} → {{ t('immo.contracts.inc.new') }}</dt><dd><strong>{{ formatMoney(draft.old_amount) }} → {{ formatMoney(draft.requested_amount) }}</strong></dd>
                                <dt>{{ t('immo.contracts.inc.from') }}</dt><dd>{{ formatDate(draft.effective_from) }}</dd>
                                <dt>{{ t('immo.contracts.wiz_inc.consent_until') }}</dt><dd>{{ draft.consent_deadline ? formatDate(draft.consent_deadline) : '–' }}</dd>
                                <dt>{{ t('immo.contracts.wiz_inc.suit_until') }}</dt><dd>{{ draft.suit_deadline ? formatDate(draft.suit_deadline) : '–' }}</dd>
                            </dl>
                            <p class="immo-wi__hint">{{ t('immo.contracts.wiz_inc.check_hint') }}</p>
                            <immo-compliance-panel :key="`c${compliance_key}`" entity_type="rent_increase" :entity_id="draft_id" auto_run @status="on_status" />
                        </template>
                    </section-card>
                </v-stepper-window-item>

                <!-- 4 Empfänger, Schreiben, Versand -->
                <v-stepper-window-item :value="4">
                    <section-card :title="t('immo.contracts.wiz_inc.s4')" icon="mdi-send-outline">
                        <p class="immo-wi__hint">{{ t('immo.contracts.wiz_inc.recipients_hint') }}</p>
                        <v-table density="compact">
                            <thead><tr><th>{{ t('immo.contracts.wiz_inc.recipient') }}</th><th>{{ t('immo.contracts.wiz_inc.received_on') }}</th></tr></thead>
                            <tbody>
                                <tr v-for="r in recipients" :key="r.key">
                                    <td>{{ r.labels.party_id }}</td>
                                    <td><v-text-field v-model="received[r.values.party_id]" type="date" density="compact" hide-details :aria-label="t('immo.contracts.wiz_inc.received_on')" /></td>
                                </tr>
                            </tbody>
                        </v-table>
                        <v-row density="compact" class="immo-wi__gap">
                            <v-col cols="12" sm="6"><v-text-field v-model="sent_on" type="date" :label="t('immo.contracts.wiz_inc.sent_on')" /></v-col>
                        </v-row>
                        <div class="immo-wi__letter">
                            <v-btn variant="tonal" prepend-icon="mdi-email-edit-outline" :loading="letter_busy" @click="make_letter">{{ t('immo.contracts.wiz_inc.letter') }}</v-btn>
                            <span class="immo-wi__hint">{{ letter_msg || t('immo.contracts.wiz_inc.letter_hint') }}</span>
                        </div>
                        <v-alert v-if="send_error" type="error" variant="tonal" density="compact" class="immo-wi__gap">{{ send_error }}</v-alert>
                    </section-card>
                </v-stepper-window-item>
            </v-stepper-window>

            <v-stepper-actions class="immo-wi__actions">
                <template #prev><v-btn variant="text" :disabled="step === 1" prepend-icon="mdi-arrow-left" @click="back">{{ t('immo.back') }}</v-btn></template>
                <template #next>
                    <v-btn v-if="step < 4" color="primary" variant="flat" append-icon="mdi-arrow-right" :disabled="!can_next" :loading="next_busy" @click="next">{{ t('immo.contracts.wizard.next') }}</v-btn>
                    <v-btn v-else color="primary" variant="flat" prepend-icon="mdi-send" :loading="send_busy" :disabled="!store.can('rent_increase.send')" @click="send">{{ t('immo.contracts.wiz_inc.send') }}</v-btn>
                </template>
            </v-stepper-actions>
        </v-stepper>

        <immo-entity-dialog v-model="comp_open" entity="comparative_rents_immo" :defaults="comp_defaults" @saved="load_options" />
    </div>
</template>

<script setup>
import '../../components/immo-labels.css'
import { computed, onMounted, reactive, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { catItems, catLabel } from '../../composables/useImmoCatalog.js'
import { formatDate, formatMoney, formatNumber, formatPercent, immoLabel } from '../../composables/useImmoFormat.js'
import ImmoEntityDialog from '../../components/immo-entity-dialog.vue'
import ImmoCompliancePanel from '../../components/compliance/immo-compliance-panel.vue'
import ContractsLookup from '../../components/contracts/contracts-lookup.vue'
import { todayIso } from '../../components/contracts/contracts-common.js'

const route = useRoute()
const router = useRouter()
const { t } = useI18n()
const store = immoStore()

const steps = [
    { n: 1, title: 'immo.contracts.wiz_inc.st1' },
    { n: 2, title: 'immo.contracts.wiz_inc.st2' },
    { n: 3, title: 'immo.contracts.wiz_inc.st3' },
    { n: 4, title: 'immo.contracts.wiz_inc.st4' },
]
const step = ref(1)
const contract_id = ref(route.query.contract_id ? Number(route.query.contract_id) : null)
const kind = ref(String(route.query.kind || 'sec_558'))
const lease = ref(null)
const lease_error = ref(null)
const opt = ref(null)
const opt_error = ref(null)
const opt_loading = ref(false)
const planned_receipt_on = ref(todayIso())
const requested_amount = ref(null)
const justification_means_code = ref(null)
const justification_ref = ref('')
const comps = ref([])
const comps_loading = ref(false)
const comp_open = ref(false)
const lease_step_id = ref(route.query.lease_step_id ? Number(route.query.lease_step_id) : null)
const clause_id = ref(route.query.clause_id ? Number(route.query.clause_id) : null)
const idx = ref(null)
const idx_error = ref(null)
const allocation_id = ref(null)
const alloc_rows = ref([])
const alloc_calc = ref(null)
const settlement_id = ref(null)
const settlement_rows = ref([])
const item_type_code = ref('net_cold_rent')
const effective_from = ref('')
const draft = ref(null)
const draft_id = ref(0)
const draft_loading = ref(false)
const draft_error = ref('')
const compliance_key = ref(0)
const gate = ref({ blocking: 0, warning_open: 0, can_finalize: false })
const recipients = ref([])
const received = reactive({})
const sent_on = ref(todayIso())
const letter_busy = ref(false)
const letter_msg = ref('')
const send_busy = ref(false)
const send_error = ref('')
const next_busy = ref(false)

const back_to = computed(() => (contract_id.value ? { name: 'immo-contract', params: { id: String(contract_id.value) }, query: { tab: 'increases' } } : { name: 'immo-rent-increases' }))
const kind_items = computed(() => catItems('increase_kinds_immo').filter(k => k.value !== 'turnover'))
const means_items = computed(() => catItems('justification_means_immo'))
const item_type_items = computed(() => catItems('contract_item_types_immo'))
const legal_kind = computed(() => immoLabel(`immo.contracts.wiz_inc.legal_${kind.value}`, ''))
const over_max = computed(() => opt.value?.max_amount && requested_amount.value && Number(requested_amount.value) > Number(opt.value.max_amount))
const live = computed(() => {
    if (!opt.value || !requested_amount.value) return null
    const diff = Number(requested_amount.value) - Number(opt.value.current_rent)
    return { diff, pct: Number(opt.value.current_rent) ? (diff / Number(opt.value.current_rent)) * 100 : 0, per_m2: opt.value.area_m2 ? Number(requested_amount.value) / Number(opt.value.area_m2) : 0 }
})
const step_items = computed(() => (lease.value?.steps || []).filter(s => s.valid_from >= todayIso() || s.id === lease_step_id.value).map(s => ({ value: s.id, title: `${t('immo.contracts.rent.step_no')} ${s.step_no}: ${formatMoney(s.amount)} ${t('immo.contracts.rent.from', { date: formatDate(s.valid_from) })}` })))
const clause_items = computed(() => (lease.value?.index_clauses || []).map(c => ({ value: c.id, title: `${catLabel('contract_item_types_immo', c.item_type_code)} (${c.series_code || ''})` })))
const alloc_items = computed(() => alloc_rows.value.map(r => ({ value: r.key, title: r.label })))
const settlement_items = computed(() => settlement_rows.value.map(r => ({ value: r.key, title: r.label })))
const comp_defaults = computed(() => ({ unit_id: opt.value?.unit_id, valid_from: todayIso(), usage_class_code: 'residential', source_kind_code: 'manual' }))
const can_next = computed(() => {
    if (step.value === 1) return !!contract_id.value && !!kind.value && !!lease.value
    if (step.value === 2) {
        if (kind.value === 'sec_558') return !!(opt.value?.can_request_now ?? opt.value?.can_request) && !!requested_amount.value && Number(requested_amount.value) > Number(opt.value.current_rent)
        if (kind.value === 'step') return !!lease_step_id.value
        if (kind.value === 'index') return !!clause_id.value && !!idx.value?.new_rent
        if (kind.value === 'sec_559') return !!allocation_id.value
        if (kind.value === 'sec_560_prepayment') return !!settlement_id.value
        return !!requested_amount.value && !!item_type_code.value
    }
    if (step.value === 3) return !!draft.value && !Number(gate.value.blocking)
    return true
})

async function on_contract() {
    lease.value = null
    lease_error.value = null
    if (!contract_id.value) return
    try { lease.value = await store.immoCall('getLease', { contract_id: contract_id.value }) } catch (e) { lease_error.value = e }
}
async function load_options() {
    if (!contract_id.value || kind.value !== 'sec_558') return
    opt_loading.value = true
    opt_error.value = null
    try {
        opt.value = await store.immoCall('getRentIncreaseOptions', { contract_id: contract_id.value, as_of: planned_receipt_on.value || undefined })
        if (!requested_amount.value && opt.value.max_amount) requested_amount.value = Number(opt.value.max_amount)
        if (!justification_means_code.value && opt.value.comparative?.found) justification_means_code.value = opt.value.comparative.justification_means_code || null
    } catch (e) { opt.value = null; opt_error.value = e } finally { opt_loading.value = false }
}
async function load_comparables() {
    if (!opt.value?.unit_id) return
    comps_loading.value = true
    try { comps.value = ((await store.immoCall('suggestComparables', { unit_id: opt.value.unit_id, limit: 6 })).comparables || []).map(c => ({ ...c, _on: true })) } catch (e) { store.showError(e) } finally { comps_loading.value = false }
}
async function load_index() {
    idx.value = null
    idx_error.value = null
    if (!clause_id.value) return
    try { idx.value = await store.immoCall('getIndexRent', { clause_id: clause_id.value }) } catch (e) { idx_error.value = e }
}
async function load_alloc() {
    alloc_calc.value = null
    const row = alloc_rows.value.find(r => r.key === allocation_id.value)
    if (!row) return
    try { alloc_calc.value = await store.immoCall('calcModernization', { modernization_id: row.values.modernization_id, unit_id: row.values.unit_id }) } catch (e) { store.showError(e) }
}
async function load_lists() {
    try {
        const unit = lease.value ? (lease.value.objects || []).map(o => o.unit_id).filter(Boolean) : []
        alloc_rows.value = (await store.immoCall('entityList', { entity: 'modernization_allocations_immo', filter: unit.length ? [{ column: 'unit_id', op: 'in', value: unit }] : [{ column: 'contract_id', op: 'eq', value: contract_id.value }], limit: 50, columns: ['modernization_id', 'unit_id', 'monthly_increase'] })).rows || []
    } catch { alloc_rows.value = [] }
    try { settlement_rows.value = (await store.immoCall('entityList', { entity: 'settlements_immo', limit: 30, sort: [{ column: 'id', dir: 'desc' }], columns: ['status_code'] })).rows || [] } catch { settlement_rows.value = [] }
}

function payload() {
    const p = { contract_id: contract_id.value, increase_kind_code: kind.value }
    if (kind.value === 'sec_558') {
        p.planned_receipt_on = planned_receipt_on.value
        p.requested_amount = Number(requested_amount.value)
        if (justification_means_code.value) p.justification_means_code = justification_means_code.value
        if (justification_ref.value) p.justification_ref = justification_ref.value
        const own = comps.value.filter(c => c._on)
        if (justification_means_code.value === 'own_comparables' && own.length) p.comparables = own.map(({ _on, ...c }) => c)
    } else if (kind.value === 'step') p.lease_step_id = lease_step_id.value
    else if (kind.value === 'index') p.lease_index_clause_id = clause_id.value
    else if (kind.value === 'sec_559') { p.modernization_allocation_id = allocation_id.value; p.planned_receipt_on = todayIso() }
    else if (kind.value === 'sec_560_prepayment') { p.settlement_id = settlement_id.value; p.planned_receipt_on = todayIso() }
    else { p.item_type_code = item_type_code.value; p.requested_amount = Number(requested_amount.value); if (effective_from.value) p.effective_from = effective_from.value; p.planned_receipt_on = todayIso() }
    return p
}
async function create_draft() {
    draft_loading.value = true
    draft_error.value = ''
    draft.value = null
    try {
        if (draft_id.value) { try { await store.immoCall('withdrawRentIncrease', { rent_increase_id: draft_id.value, reason: t('immo.contracts.wiz_inc.superseded') }) } catch { /* war schon zurückgezogen */ } draft_id.value = 0 }
        const res = await store.immoCall('createRentIncrease', payload())
        draft.value = res
        draft_id.value = res.rent_increase_id
        compliance_key.value++
        recipients.value = ((await store.immoCall('entityList', { entity: 'rent_increase_recipients_immo', filter: [{ column: 'rent_increase_id', op: 'eq', value: draft_id.value }], limit: 50, columns: ['party_id', 'received_on'] })).rows) || []
    } catch (e) { draft_error.value = store.errorText(e) } finally { draft_loading.value = false }
}
function on_status(s) { gate.value = s || gate.value }
async function next() {
    if (step.value === 2) { next_busy.value = true; step.value = 3; try { await create_draft() } finally { next_busy.value = false }; return }
    step.value++
}
function back() { step.value-- }

async function make_letter() {
    letter_busy.value = true
    letter_msg.value = ''
    const code = { sec_558: 'rent_increase_558', index: 'rent_increase_index', sec_559: 'rent_increase_modernisation' }[kind.value] || 'rent_increase_agreement'
    try {
        await store.immoCall('immoCommunicationDraft', { template_code: code, entity: { contract_id: contract_id.value, rent_increase_id: draft_id.value } })
        letter_msg.value = t('immo.contracts.wiz_inc.letter_done')
    } catch (e) { letter_msg.value = e.isMissing ? t('immo.contracts.wiz_inc.letter_missing') : store.errorText(e) } finally { letter_busy.value = false }
}
async function send() {
    send_busy.value = true
    send_error.value = ''
    try {
        const rec = recipients.value.filter(r => received[r.values.party_id]).map(r => ({ party_id: r.values.party_id, received_on: received[r.values.party_id] }))
        await store.immoCall('sendRentIncrease', { rent_increase_id: draft_id.value, sent_on: sent_on.value, received: rec.length ? rec : undefined })
        router.push({ name: 'immo-rent-increase', params: { id: String(draft_id.value) } })
    } catch (e) { send_error.value = store.errorText(e) } finally { send_busy.value = false }
}

watch(kind, () => { opt.value = null; requested_amount.value = null })
watch(step, (s) => { if (s === 2) { load_lists(); if (kind.value === 'sec_558') load_options(); if (kind.value === 'index' && clause_id.value) load_index() } })
onMounted(async () => {
    await on_contract()
    if (contract_id.value && lease.value && route.query.kind) step.value = 2
})
</script>

<style scoped>
.immo-wi { background: transparent; box-shadow: none; }
.immo-wi__body { padding: var(--oserp-gap) 0; }
.immo-wi__gap { margin-top: var(--oserp-gap); margin-bottom: var(--oserp-gap); }
.immo-wi__grid { display: flex; flex-wrap: wrap; gap: var(--oserp-gap); margin: var(--oserp-gap) 0; }
.immo-wi__fact { flex: 1 1 10rem; display: flex; flex-direction: column; padding: var(--oserp-gap); background: var(--oserp-surface-soft); border-radius: var(--oserp-radius-sm); }
.immo-wi__fact--main { background: var(--oserp-primary-faint); }
.immo-wi__fact span, .immo-wi__fact small, .immo-wi__hint { color: var(--oserp-text-muted); font-size: 0.8125rem; }
.immo-wi__fact strong { font-size: 1.25rem; }
.immo-wi__dates { margin: var(--oserp-gap) 0; padding-left: var(--oserp-gap-lg); }
.immo-wi__live { display: flex; flex-direction: column; justify-content: center; gap: var(--oserp-gap-xs); }
.immo-wi__comps { margin-top: var(--oserp-gap); }
.immo-wi__kv { display: grid; grid-template-columns: minmax(10rem, max-content) 1fr; gap: var(--oserp-gap-xs) var(--oserp-gap-lg); margin: var(--oserp-gap) 0; }
.immo-wi__kv dd { margin: 0; }
.immo-wi__letter { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap); }
.immo-wi__actions { padding: var(--oserp-gap) 0; }
@media (max-width: 600px) { .immo-wi__kv { grid-template-columns: 1fr; } }
@media (max-width: 600px) {
    .immo-wi :deep(.v-stepper-item__content) { display: none; }
    .immo-wi :deep(.v-stepper-item) { padding-inline: 0; min-width: 0; flex: 1 1 0; justify-content: center; }
    .immo-wi :deep(.v-stepper-header .v-divider) { display: none; }
    .immo-wi :deep(.v-stepper-header) { justify-content: space-between; }
}
</style>
