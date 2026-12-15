<!-- src/features/immo/views/wizard/immo.wizard.vue -->
<!--
    Assistent "Haus anlegen": Start und Vorlage, Haus, Einheiten, Heizung, Zähler, Kostenarten, Grundstück,
    Mieter (später), Zusammenfassung mit Vorschau. Der Entwurf liegt in der Datenbank; alles ist später änderbar.
-->
<template>
    <div class="wz">
        <page-header :title="t('immo.wizard.title')" :subtitle="t('immo.wizard.subtitle')" :back-to="{ name: 'immo-objects' }" />

        <v-alert v-if="load_error" type="error" variant="tonal">{{ store.errorText(load_error) }}</v-alert>
        <v-progress-linear v-if="wz.loading.value" indeterminate />

        <!-- Fertig -->
        <section-card v-if="result" :title="t('immo.wizard.done.title')" icon="mdi-check-circle-outline" data-wizard="done">
            <p>{{ t('immo.wizard.done.text', { units: (result.unit_ids || []).length }) }}</p>
            <v-alert v-if="(result.steps_not_applied || []).length" type="info" variant="tonal" density="compact" class="mb-3">
                {{ t('immo.wizard.done.not_applied', { list: result.steps_not_applied.map(s => t(`immo.wizard.step_code.${s}`)).join(', ') }) }}
            </v-alert>
            <v-alert v-if="result.blocking_clarifications" type="warning" variant="tonal" density="compact" class="mb-3">{{ t('immo.wizard.done.clarifications', { n: result.blocking_clarifications }) }}</v-alert>
            <div class="wz__actions">
                <v-btn v-if="result.building_id" color="primary" variant="flat" prepend-icon="mdi-home-city-outline" :to="{ name: 'immo-building', params: { id: String(result.building_id) } }">{{ t('immo.wizard.done.open_building') }}</v-btn>
                <v-btn variant="tonal" prepend-icon="mdi-counter" :to="{ name: 'immo-meters' }">{{ t('immo.wizard.done.readings') }}</v-btn>
                <v-btn variant="tonal" prepend-icon="mdi-file-sign" :to="{ name: 'immo-contract-new' }">{{ t('immo.wizard.done.contract') }}</v-btn>
                <v-btn variant="text" prepend-icon="mdi-help-circle-outline" :to="{ name: 'immo-clarifications' }">{{ t('immo.wizard.done.to_clarify') }}</v-btn>
            </div>
        </section-card>

        <template v-else>
            <!-- Kopf: Schritte -->
            <nav class="wz__steps" :aria-label="t('immo.wizard.steps_label')">
                <div class="wz__mobile-step">{{ t('immo.wizard.step_of', { n: step + 1, total: WIZARD_STEPS.length, name: t(`immo.wizard.step.${current.key}`) }) }}</div>
                <v-progress-linear class="wz__progress" :model-value="((step + 1) / WIZARD_STEPS.length) * 100" height="4" />
                <ol class="wz__step-list">
                    <li v-for="(s, i) in WIZARD_STEPS" :key="s.key">
                        <button type="button" class="wz__step-btn" :class="{ 'wz__step-btn--on': i === step, 'wz__step-btn--done': i < step }" :disabled="i > 0 && !wz.draft.id" :data-wizard-step="s.key" @click="goto(i)">
                            <v-icon :icon="i < step ? 'mdi-check-circle' : s.icon" size="small" />
                            <span>{{ t(`immo.wizard.step.${s.key}`) }}</span>
                        </button>
                    </li>
                </ol>
            </nav>

            <v-alert v-if="wz.draft.expired" type="warning" variant="tonal">{{ t('immo.wizard.expired') }}</v-alert>
            <v-alert v-if="error" type="error" variant="tonal" closable @click:close="error = null">{{ store.errorText(error) }}</v-alert>

            <!-- 1 Eigentümer und Vorlage -->
            <section-card v-if="current.key === 'owner'" :title="t('immo.wizard.step.owner')" icon="mdi-account-tie-outline">
                <p class="wz__intro">{{ t('immo.wizard.owner.intro') }}</p>
                <div v-if="wz.lookups.drafts.length && !wz.draft.id" class="wz__drafts">
                    <h3>{{ t('immo.wizard.owner.drafts') }}</h3>
                    <v-chip v-for="d in wz.lookups.drafts" :key="d.id" class="mr-2 mb-2" prepend-icon="mdi-file-edit-outline" @click="resumeDraft(d.id)">{{ d.name }}</v-chip>
                </div>
                <v-row density="compact">
                    <v-col v-if="!store.owner_id" cols="12" md="6">
                        <contracts-lookup v-model="owner.owner_id" entity="owners_immo" :label="t('immo.wizard.owner.owner') + ' *'" :error="field_errors.owner_id" :disabled="!!wz.draft.id" />
                        <p v-if="!wz.draft.id" class="wz__hint">
                            {{ t('immo.wizard.owner.none') }}
                            <v-btn variant="text" size="small" prepend-icon="mdi-account-plus-outline" class="wz__inline-btn" data-wizard-new-owner @click="owner_dialog = true">{{ t('immo.wizard.owner.create') }}</v-btn>
                        </p>
                    </v-col>
                    <v-col cols="12" md="6"><v-text-field v-model="owner.effective_from" type="date" :label="t('immo.wizard.owner.from')" :hint="t('immo.wizard.owner.from_hint')" persistent-hint :disabled="!!wz.draft.id" /></v-col>
                </v-row>
                <h3 class="wz__h">{{ t('immo.wizard.owner.template') }}</h3>
                <p class="wz__hint">{{ t('immo.wizard.owner.template_hint') }}</p>
                <div class="wz__templates" role="radiogroup">
                    <button v-for="tp in templates_view" :key="tp.code" type="button" role="radio" :aria-checked="owner.template_code === tp.code" class="wz__tpl" :class="{ 'wz__tpl--on': owner.template_code === tp.code }" :disabled="!!wz.draft.id" :data-wizard-template="tp.code" @click="owner.template_code = tp.code">
                        <strong>{{ tp.name }}</strong>
                        <span>{{ tp.units }} {{ t('immo.wizard.owner.units_short') }}</span>
                    </button>
                    <button type="button" role="radio" :aria-checked="!owner.template_code" class="wz__tpl" :class="{ 'wz__tpl--on': !owner.template_code }" :disabled="!!wz.draft.id" data-wizard-template="" @click="owner.template_code = null">
                        <strong>{{ t('immo.wizard.owner.blank') }}</strong>
                        <span>{{ t('immo.wizard.owner.blank_hint') }}</span>
                    </button>
                </div>
                <div class="wz__doc">
                    <v-icon icon="mdi-file-search-outline" />
                    <span>{{ t('immo.wizard.owner.from_document') }}</span>
                    <v-btn size="small" variant="tonal" :to="{ name: 'immo-documents' }">{{ t('immo.wizard.owner.from_document_go') }}</v-btn>
                </div>
            </section-card>

            <!-- 2 Grundstück -->
            <section-card v-else-if="current.key === 'plot'" :title="t('immo.wizard.step.plot')" icon="mdi-map-outline">
                <p class="wz__intro">{{ t('immo.wizard.plot.intro') }}</p>
                <v-row density="compact">
                    <v-col cols="12" md="6"><v-select v-model="steps.plot.tenure_type_code" :items="wz.lookups.tenure_types" :label="t('immo.wizard.plot.tenure')" :hint="t('immo.wizard.plot.tenure_hint')" persistent-hint /></v-col>
                    <v-col cols="12" md="6"><v-text-field v-model="steps.plot.name" :label="t('immo.wizard.plot.name')" :hint="t('immo.wizard.plot.name_hint')" persistent-hint /></v-col>
                    <v-col cols="12" md="6"><v-text-field v-model="steps.plot.land_register_ref" :label="t('immo.wizard.plot.register')" /></v-col>
                </v-row>
            </section-card>

            <!-- 3 Haus -->
            <section-card v-else-if="current.key === 'building'" :title="t('immo.wizard.step.building')" icon="mdi-home-city-outline">
                <v-row density="compact">
                    <v-col cols="12" md="6"><v-text-field v-model="steps.master.name" :label="t('immo.wizard.building.name') + ' *'" :error-messages="field_errors.name" :hint="t('immo.wizard.building.name_hint')" persistent-hint /></v-col>
                    <v-col cols="12" md="6"><v-select v-model="steps.master.building_type_code" :items="wz.lookups.building_types" :label="t('immo.wizard.building.type') + ' *'" :error-messages="field_errors.building_type_code" /></v-col>
                    <v-col cols="12" md="6"><v-text-field v-model="steps.master.street" :label="t('immo.wizard.building.street')" /></v-col>
                    <v-col cols="6" md="2"><v-text-field v-model="steps.master.zipcode" :label="t('immo.wizard.building.zipcode')" /></v-col>
                    <v-col cols="6" md="4"><v-text-field v-model="steps.master.city" :label="t('immo.wizard.building.city')" /></v-col>
                    <v-col cols="6" md="3"><v-text-field v-model.number="steps.master.year_built" type="number" :label="t('immo.wizard.building.year')" /></v-col>
                    <v-col cols="6" md="3"><v-text-field v-model.number="steps.master.storeys" type="number" min="1" :label="t('immo.wizard.building.storeys')" /></v-col>
                </v-row>
            </section-card>

            <!-- 4 Einheiten -->
            <section-card v-else-if="current.key === 'units'" :title="t('immo.wizard.step.units')" icon="mdi-door">
                <p class="wz__intro">{{ t('immo.wizard.units.intro') }}</p>
                <wizard-units-table :units="steps.units" :unit_types="wz.lookups.unit_types" :occupancy="wz.lookups.occupancy" :errors="unit_errors" />
            </section-card>

            <!-- 5 Heizung und Warmwasser -->
            <section-card v-else-if="current.key === 'heating'" :title="t('immo.wizard.step.heating')" icon="mdi-radiator">
                <p class="wz__intro">{{ t('immo.wizard.heating.intro') }}</p>
                <v-row density="compact">
                    <v-col cols="12" md="6"><v-select v-model="steps.heating.heating_type_code" :items="wz.lookups.heating_types" :label="t('immo.wizard.heating.type')" clearable /></v-col>
                    <v-col cols="12" md="6"><v-select v-model="steps.hot_water.hot_water_kind_code" :items="wz.lookups.hot_water_kinds" :label="t('immo.wizard.heating.hot_water')" clearable /></v-col>
                    <v-col cols="12" md="6"><v-switch v-model="steps.heating.central" :label="t('immo.wizard.heating.central')" color="primary" /></v-col>
                    <v-col cols="12" md="6"><v-text-field v-model.number="steps.heating.consumption_share_pct" type="number" min="0" max="100" suffix="%" :label="t('immo.wizard.heating.share')" :hint="t('immo.wizard.heating.share_hint')" persistent-hint /></v-col>
                </v-row>
            </section-card>

            <!-- 6 Zähler -->
            <section-card v-else-if="current.key === 'meters'" :title="t('immo.wizard.step.meters')" icon="mdi-counter">
                <p class="wz__intro">{{ t('immo.wizard.meters.intro') }}</p>
                <div v-for="(m, i) in steps.media" :key="i" class="wz__medium" :data-wizard-medium="i">
                    <v-select :model-value="m.medium_code || m.medium" :items="media_options" :label="t('immo.wizard.meters.medium')" @update:model-value="m.medium_code = $event" />
                    <v-select :model-value="m.template || 'none'" :items="pattern_options" :label="t('immo.wizard.meters.pattern')" :hint="t(`immo.wizard.meters.pattern_hint.${m.template || 'none'}`)" persistent-hint @update:model-value="setPattern(m, $event)" />
                    <v-select v-if="m.template === 'main_with_rest'" :model-value="m.residual_bearer || 'owner'" :items="bearer_options" :label="t('immo.wizard.meters.bearer')" @update:model-value="m.residual_bearer = $event" />
                    <v-btn icon="mdi-delete-outline" variant="text" :aria-label="t('immo.wizard.meters.remove')" @click="steps.media.splice(i, 1)" />
                </div>
                <div class="wz__add-medium">
                    <v-select v-model="new_medium" :items="media_options" :label="t('immo.wizard.meters.add_medium')" clearable class="wz__add-medium-select" />
                    <v-btn variant="tonal" prepend-icon="mdi-plus" :disabled="!new_medium" @click="addMedium">{{ t('immo.wizard.meters.add') }}</v-btn>
                </div>
                <h3 class="wz__h">{{ t('immo.wizard.meters.tree') }}</h3>
                <wizard-meter-tree :media="steps.media" :units="steps.units" />
            </section-card>

            <!-- 7 Kostenarten -->
            <section-card v-else-if="current.key === 'costs'" :title="t('immo.wizard.step.costs')" icon="mdi-format-list-bulleted-type">
                <p class="wz__intro">{{ t('immo.wizard.costs.intro') }}</p>
                <div class="wz__costs">
                    <v-checkbox v-for="(c, i) in steps.cost_types" :key="c.cost_type_code || i" :model-value="c.active !== false" :label="cost_label(c.cost_type_code)" hide-details density="compact" @update:model-value="c.active = !!$event" />
                </div>
                <div class="wz__add-medium">
                    <v-select v-model="new_cost" :items="cost_options" :label="t('immo.wizard.costs.add')" clearable class="wz__add-medium-select" />
                    <v-btn variant="tonal" prepend-icon="mdi-plus" :disabled="!new_cost" @click="addCost">{{ t('immo.wizard.costs.add_btn') }}</v-btn>
                </div>
                <p class="wz__hint">{{ t('immo.wizard.costs.keys_hint') }}</p>
            </section-card>

            <!-- 8 Mieter und Verträge -->
            <section-card v-else-if="current.key === 'tenants'" :title="t('immo.wizard.step.tenants')" icon="mdi-account-key-outline">
                <p>{{ t('immo.wizard.tenants.text') }}</p>
                <p class="wz__hint">{{ t('immo.wizard.tenants.hint') }}</p>
            </section-card>

            <!-- 9 Zusammenfassung -->
            <section-card v-else :title="t('immo.wizard.step.summary')" icon="mdi-clipboard-check-outline">
                <ul class="wz__sum">
                    <li><strong>{{ t('immo.wizard.step.building') }}:</strong> {{ steps.master.name || '–' }}<template v-if="steps.master.city">, {{ steps.master.zipcode }} {{ steps.master.city }}</template></li>
                    <li><strong>{{ t('immo.wizard.step.units') }}:</strong> {{ steps.units.length }}</li>
                    <li><strong>{{ t('immo.wizard.step.meters') }}:</strong> {{ steps.media.length }} {{ t('immo.wizard.summary.media') }}</li>
                    <li><strong>{{ t('immo.wizard.step.costs') }}:</strong> {{ steps.cost_types.filter(c => c.active !== false).length }}</li>
                </ul>
                <v-progress-linear v-if="previewing" indeterminate />
                <v-alert v-for="(e, i) in preview?.validation?.errors || []" :key="`e${i}`" type="error" variant="tonal" density="compact" class="mb-2">
                    {{ t(`immo.wizard.err.${e.code}`) }}: {{ t(`immo.wizard.field.${e.field}`) }}<template v-if="e.index"> ({{ e.index }})</template>
                    <template #append><v-btn size="small" variant="text" @click="gotoKey(e.step)">{{ t('immo.wizard.summary.fix') }}</v-btn></template>
                </v-alert>
                <v-alert v-if="preview && preview.validation.valid" type="success" variant="tonal" density="compact" class="mb-2" data-wizard="valid">{{ t('immo.wizard.summary.valid') }}</v-alert>
                <template v-if="preview?.rich">
                    <h3 class="wz__h">{{ t('immo.wizard.summary.would_create') }}</h3>
                    <div class="wz__chips"><v-chip v-for="(n, k) in preview.rich.created || {}" :key="k" size="small" variant="tonal">{{ n }} × {{ created_label(k) }}</v-chip></div>
                    <v-alert v-for="(c, i) in (preview.rich.clarifications || []).slice(0, 8)" :key="`c${i}`" type="info" variant="tonal" density="compact" class="mt-2">{{ c.question || c.text }}</v-alert>
                    <v-alert v-for="(f, i) in (preview.rich.findings || []).slice(0, 8)" :key="`f${i}`" :type="f.severity === 'blocking' ? 'warning' : 'info'" variant="tonal" density="compact" class="mt-2">{{ f.text }}<template v-if="f.legal_ref"> ({{ f.legal_ref }})</template></v-alert>
                </template>
                <v-alert v-else-if="preview && preview.validation.valid" type="info" variant="tonal" density="compact" class="mb-2">{{ t('immo.wizard.summary.simple') }}</v-alert>
                <v-alert v-for="(w, i) in preview?.validation?.warnings || []" :key="`w${i}`" type="warning" variant="tonal" density="compact" class="mt-2">{{ t(`immo.wizard.warn.${w.code}`, { step: t(`immo.wizard.step_code.${w.step}`) }) }}</v-alert>
                <p class="wz__hint">{{ t('immo.wizard.summary.later') }}</p>
            </section-card>

            <div class="wz__nav">
                <v-btn variant="text" :disabled="step === 0" prepend-icon="mdi-chevron-left" data-wizard-prev @click="goto(step - 1)">{{ t('immo.wizard.back') }}</v-btn>
                <v-spacer />
                <span v-if="wz.saving.value" class="wz__hint">{{ t('immo.wizard.saving') }}</span>
                <v-btn v-if="wz.draft.id && current.key !== 'summary'" variant="text" prepend-icon="mdi-content-save-outline" @click="saveDraftAndLeave">{{ t('immo.wizard.save_later') }}</v-btn>
                <v-btn v-if="current.key !== 'summary'" color="primary" variant="flat" append-icon="mdi-chevron-right" :loading="busy" data-wizard-next @click="next">{{ t('immo.wizard.next') }}</v-btn>
                <v-btn v-else color="primary" variant="flat" prepend-icon="mdi-home-plus-outline" :loading="busy" :disabled="!preview?.validation?.valid" data-wizard-apply @click="applyNow">{{ t('immo.wizard.apply') }}</v-btn>
            </div>
        </template>
        <wizard-owner-dialog v-model="owner_dialog" @created="onOwnerCreated" />
    </div>
</template>

<script setup>
import { computed, onMounted, reactive, ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import ContractsLookup from '../../components/contracts/contracts-lookup.vue'
import WizardUnitsTable from '../../components/wizard/wizard-units-table.vue'
import WizardOwnerDialog from '../../components/wizard/wizard-owner-dialog.vue'
import WizardMeterTree from '../../components/wizard/wizard-meter-tree.vue'
import { useWizard, WIZARD_STEPS } from '../../components/wizard/useWizard.js'
import { entityLabel } from '../../composables/useImmoFormat.js'

const { t } = useI18n()
const route = useRoute()
const router = useRouter()
const store = immoStore()
const wz = useWizard()
const steps = wz.steps
const step = ref(0)
const busy = ref(false)
const previewing = ref(false)
const error = ref(null)
const load_error = ref(null)
const result = ref(null)
const preview = ref(null)
const field_errors = reactive({})
const owner = reactive({ owner_id: store.owner_id || null, template_code: null, effective_from: new Date().toISOString().slice(0, 10) })
const new_medium = ref(null)
const new_cost = ref(null)
const current = computed(() => WIZARD_STEPS[step.value])
const owner_dialog = ref(false)
const onOwnerCreated = (o) => { owner.owner_id = o.key; delete field_errors.owner_id }

const templates_view = computed(() => wz.lookups.templates.map(tp => ({ code: tp.code, name: tp.name, units: (tp.definition?.units || []).length })))
const media_options = computed(() => store.catalogOptions('media_immo').map(o => ({ value: o.value, title: o.label })))
const cost_options = computed(() => store.catalogOptions('cost_types_immo').filter(o => !steps.cost_types.some(c => c.cost_type_code === o.value)).map(o => ({ value: o.value, title: o.label })))
const cost_label = (code) => store.catalogOptions('cost_types_immo').find(o => o.value === code)?.label || code
const pattern_options = ['main_with_rest', 'main_only', 'unit_meters_only', 'none'].map(v => ({ value: v, title: t(`immo.wizard.meters.pattern_${v}`) }))
const bearer_options = computed(() => [{ value: 'owner', title: t('immo.wizard.meters.owner') }, ...wz.unit_refs.value])
const unit_errors = computed(() => Object.fromEntries((preview.value?.validation?.errors || []).filter(e => e.step === 'units' && e.index).map(e => [e.index - 1, t(`immo.wizard.err.${e.code}`)])))
const created_label = (k) => immoLabelOf(k)
const immoLabelOf = (k) => { const tbl = `${k}_immo`; return entityLabel(tbl, k.replace(/_/g, ' ')) }

function setPattern(m, v) {
    m.template = v
    if (v === 'main_with_rest' || v === 'main_only') m.main_meter = m.main_meter || { label: t('immo.wizard.meters.main') }
    if (v === 'main_with_rest' || v === 'unit_meters_only') m.submeters = m.submeters?.length ? m.submeters : [{ label: media_options.value.find(o => o.value === (m.medium_code || m.medium))?.title || '', per_unit: true }]
    if (v === 'main_only' || v === 'none') m.submeters = []
    if (v === 'unit_meters_only' || v === 'none') m.main_meter = null
}
function addMedium() {
    const m = { medium_code: new_medium.value, template: 'main_with_rest', residual_bearer: 'owner', supplier_contract_party: 'landlord', main_meter: null, submeters: [] }
    setPattern(m, 'main_with_rest')
    steps.media.push(m)
    new_medium.value = null
}
function addCost() { steps.cost_types.push({ cost_type_code: new_cost.value, active: true }); new_cost.value = null }

// Muster der Vorlage ableiten: Hauptzähler und Unterzähler vorhanden?
function normalizeMedia() {
    for (const m of steps.media) {
        if (m.template) continue
        const main = !!m.main_meter, subs = (m.submeters || []).length > 0
        m.template = main && subs ? 'main_with_rest' : (main ? 'main_only' : (subs ? 'unit_meters_only' : 'none'))
    }
}

async function goto(i) {
    if (i < 0 || i >= WIZARD_STEPS.length || i === step.value) return
    if (i > step.value && !(await leave())) return
    enter(i)
}
const gotoKey = (key) => { const i = { master: 'building', heating: 'heating', media: 'meters', cost_types: 'costs' }[key] || key; const n = WIZARD_STEPS.findIndex(s => s.key === i); if (n >= 0) enter(n) }
function enter(i) {
    step.value = i
    error.value = null
    if (WIZARD_STEPS[i].key === 'meters') normalizeMedia()
    if (WIZARD_STEPS[i].key === 'summary') runPreview()
    window.scrollTo({ top: 0 })
}
async function next() { if (await leave()) enter(step.value + 1) }

// Verlassen eines Schrittes: Pflichtangaben prüfen, Entwurf speichern (beim ersten Schritt anlegen)
async function leave() {
    for (const k of Object.keys(field_errors)) delete field_errors[k]
    busy.value = true
    try {
        if (current.value.key === 'owner' && !wz.draft.id) {
            if (!owner.owner_id) { field_errors.owner_id = t('immo.wizard.owner.required'); return false }
            await wz.start({ owner_id: Number(owner.owner_id), template_code: owner.template_code, effective_from: owner.effective_from })
            router.replace({ query: { draft: String(wz.draft.id) } })
        } else if (current.value.key === 'building') {
            if (!steps.master.name) field_errors.name = t('immo.wizard.err.required')
            if (!steps.master.building_type_code) field_errors.building_type_code = t('immo.wizard.err.required')
            if (Object.keys(field_errors).length) return false
        }
        await wz.save(current.value.key)
        return true
    } catch (e) {
        error.value = e
        return false
    } finally {
        busy.value = false
    }
}
async function saveDraftAndLeave() { if (await leave()) router.push({ name: 'immo-objects' }) }

async function runPreview() {
    previewing.value = true
    preview.value = null
    try { preview.value = await wz.preview() } catch (e) { error.value = e } finally { previewing.value = false }
}
async function applyNow() {
    busy.value = true
    try {
        const res = await wz.apply()
        result.value = res.result || res
        store.refreshCounters().catch(() => {})
    } catch (e) { error.value = e } finally { busy.value = false }
}

async function resumeDraft(id) {
    try {
        const code = await wz.resume(id)
        Object.assign(owner, { owner_id: wz.draft.owner_id, template_code: wz.draft.template_code })
        const keyOf = { plot: 'plot', master: 'building', units: 'units', heating: 'heating', hot_water: 'heating', media: 'meters', more_meters: 'meters', cost_types: 'costs', prepayments: 'tenants', start_readings: 'tenants', summary: 'summary' }[code] || 'plot'
        step.value = Math.max(1, WIZARD_STEPS.findIndex(s => s.key === keyOf))
        router.replace({ query: { draft: String(id) } })
    } catch (e) { error.value = e }
}

onMounted(async () => {
    try {
        await wz.loadStart()
        if (route.query.draft) await resumeDraft(route.query.draft)
    } catch (e) { load_error.value = e }
})
</script>

<style scoped>
.wz { display: flex; flex-direction: column; gap: var(--oserp-gap-lg); max-width: 1100px; }
.wz__steps { display: flex; flex-direction: column; gap: var(--oserp-gap-sm); }
.wz__mobile-step { display: none; font-weight: 600; }
.wz__step-list { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs); list-style: none; margin: 0; padding: 0; }
.wz__step-btn { display: inline-flex; align-items: center; gap: var(--oserp-gap-xs); padding: var(--oserp-gap-xs) var(--oserp-gap); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); background: var(--oserp-surface); color: inherit; cursor: pointer; min-height: 36px; }
.wz__step-btn:disabled { opacity: 0.5; cursor: default; }
.wz__step-btn--on { background: var(--oserp-primary-soft); border-color: var(--oserp-primary); font-weight: 600; }
.wz__step-btn--done { color: var(--oserp-primary-strong); }
.wz__progress { display: none; }
.wz__intro { margin: 0 0 var(--oserp-gap); max-width: 70ch; }
.wz__hint { color: var(--oserp-text-muted); margin: var(--oserp-gap-xs) 0 0; font-size: 0.9em; }
.wz__h { margin: var(--oserp-gap-lg) 0 var(--oserp-gap-xs); font-size: 1.05em; }
.wz__templates { display: grid; grid-template-columns: repeat(auto-fill, minmax(min(100%, 240px), 1fr)); gap: var(--oserp-gap); margin-top: var(--oserp-gap); }
.wz__tpl { display: flex; flex-direction: column; gap: var(--oserp-gap-xs); text-align: left; padding: var(--oserp-gap); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); background: var(--oserp-surface); color: inherit; cursor: pointer; min-height: 64px; }
.wz__tpl span { color: var(--oserp-text-muted); font-size: 0.9em; }
.wz__tpl--on { border-color: var(--oserp-primary); background: var(--oserp-primary-faint); }
.wz__tpl:disabled { opacity: 0.6; cursor: default; }
.wz__doc { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap); margin-top: var(--oserp-gap-lg); padding: var(--oserp-gap); background: var(--oserp-surface-soft); border-radius: var(--oserp-radius); }
.wz__medium { display: grid; grid-template-columns: 1fr 1.4fr 1fr auto; gap: var(--oserp-gap-sm); align-items: start; margin-bottom: var(--oserp-gap-sm); }
.wz__add-medium { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap); }
.wz__add-medium-select { max-width: 360px; }
.wz__costs { display: grid; grid-template-columns: repeat(auto-fill, minmax(min(100%, 280px), 1fr)); gap: 0 var(--oserp-gap); margin-bottom: var(--oserp-gap); }
.wz__sum { list-style: none; padding: 0; margin: 0 0 var(--oserp-gap); }
.wz__chips { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs); }
.wz__nav { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap); position: sticky; bottom: 0; padding: var(--oserp-gap) 0; background: var(--oserp-surface); border-top: 1px solid var(--oserp-border-soft); }
.wz__actions { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); }
@media (max-width: 959px) {
    .wz__step-list { display: none; }
    .wz__mobile-step { display: block; }
    .wz__progress { display: block; }
    .wz__medium { grid-template-columns: 1fr; }
}
</style>
