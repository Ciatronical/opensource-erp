<!-- src/features/immo/components/place/place-profile.vue -->
<!--
    Steckbrief eines Hauses: Der Vermieter beschreibt das Haus in eigenen Worten (Heizung, Versicherer, Schornsteinfeger, wie die
    Nebenkosten verteilt werden, Besonderheiten). Auf Knopfdruck liest die KI die Beschreibung und legt daraus die Angaben zum Haus
    und einen Vorschlag an, wie jede Kostenart verteilt wird. Alles bleibt von Hand änderbar; ohne KI funktioniert die Karte auch.
    Props: building_id
-->
<template>
    <place-card icon="mdi-home-heart" :title="t('immo.place.profile.title')">
        <template v-if="can_write && profile?.description" #action>
            <v-btn variant="text" color="primary" prepend-icon="mdi-pencil-outline" data-immo-profile="edit" @click="openEdit">{{ t('immo.place.profile.edit') }}</v-btn>
        </template>

        <v-progress-linear v-if="loading && !profile" indeterminate />
        <v-alert v-else-if="error && !profile" type="warning" variant="tonal" density="compact">
            {{ store.errorText(error) }}
            <template #append><v-btn variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>

        <template v-else-if="profile">
            <!-- Noch nichts beschrieben: Einladung -->
            <div v-if="!profile.description && !facts.length" class="pf__empty">
                <p>{{ t('immo.place.profile.empty') }}</p>
                <v-btn v-if="can_write" color="primary" variant="flat" size="large" prepend-icon="mdi-pencil-outline" data-immo-profile="start" @click="openEdit">{{ t('immo.place.profile.start') }}</v-btn>
            </div>

            <template v-else>
                <p v-if="profile.summary" class="pf__summary">{{ profile.summary }}</p>
                <p v-if="profile.description" class="pf__text" :class="{ 'pf__text--short': !show_all && long_text }">{{ profile.description }}</p>
                <button v-if="long_text" type="button" class="pf__more" @click="show_all = !show_all">{{ t(show_all ? 'immo.place.profile.less' : 'immo.place.profile.more') }}</button>

                <!-- Angaben zum Haus -->
                <dl v-if="facts.length" class="pf__facts">
                    <div v-for="(f, i) in facts" :key="i" class="pf__fact">
                        <dt>{{ f.label }}</dt>
                        <dd>{{ f.value }}</dd>
                    </div>
                </dl>
                <v-btn v-if="can_write" variant="text" color="primary" prepend-icon="mdi-playlist-edit" class="pf__facts-btn" data-immo-profile="facts" @click="openFacts">
                    {{ t(facts.length ? 'immo.place.profile.facts_edit' : 'immo.place.profile.facts_add') }}
                </v-btn>

                <!-- Auswertung durch die KI -->
                <div v-if="running" class="pf__run">
                    <v-progress-circular indeterminate size="22" width="3" color="primary" />
                    <span>{{ t('immo.place.profile.running') }}</span>
                </div>
                <v-alert v-else-if="job_error" type="warning" variant="tonal" class="mt-4">
                    {{ job_error }}
                    <template v-if="can_ai" #append>
                        <v-btn v-if="blocked && can_defaults" variant="text" :to="{ name: 'client-defaults' }">{{ t('immo.place.profile.to_defaults') }}</v-btn>
                        <v-btn v-else variant="text" @click="analyse">{{ t('immo.retry') }}</v-btn>
                    </template>
                </v-alert>
                <div v-else-if="can_ai && profile.description && (!profile.analysed_at || profile.outdated)" class="pf__ask">
                    <span>{{ t(profile.outdated ? 'immo.place.profile.outdated' : 'immo.place.profile.ask') }}</span>
                    <v-btn color="primary" variant="flat" size="large" prepend-icon="mdi-auto-fix" data-immo-profile="analyse" @click="analyse">{{ t('immo.place.profile.analyse') }}</v-btn>
                </div>

                <!-- So werden die Nebenkosten verteilt -->
                <template v-if="rules.length">
                    <h4 class="pf__h">{{ t('immo.place.profile.rules') }}</h4>
                    <ul class="pf__rules">
                        <li v-for="(r, i) in rules" :key="i">
                            <span class="pf__cost">{{ r.cost_name }}</span>
                            <span class="pf__key">{{ r.key_name }}</span>
                            <span v-if="r.text" class="pf__why">{{ r.text }}</span>
                            <span v-if="r.state" class="pf__state" :class="'pf__state--' + r.state">
                                <v-icon :icon="state_icon[r.state]" size="18" /> {{ stateText(r) }}
                            </span>
                        </li>
                    </ul>
                    <div v-if="open_rules.length && can_apply" class="pf__ask">
                        <span>{{ t('immo.place.profile.apply_ask', { n: open_rules.length }, open_rules.length) }}</span>
                        <v-btn color="primary" variant="flat" size="large" prepend-icon="mdi-check-all" data-immo-profile="apply" @click="openApply">{{ t('immo.place.profile.apply') }}</v-btn>
                    </div>
                    <p v-else class="pf__note"><v-icon icon="mdi-information-outline" size="18" /> {{ t(open_rules.length ? 'immo.place.profile.rules_note' : skipped ? 'immo.place.profile.rules_part' : 'immo.place.profile.rules_done') }}</p>
                </template>
                <template v-if="questions.length">
                    <h4 class="pf__h">{{ t('immo.place.profile.questions') }}</h4>
                    <ul class="pf__questions"><li v-for="(q, i) in questions" :key="i">{{ q }}</li></ul>
                    <p class="pf__note">{{ t('immo.place.profile.questions_note') }}</p>
                </template>
            </template>
        </template>

        <!-- Verteilung in die Abrechnung übernehmen -->
        <v-dialog v-model="apply_open" max-width="680" scrollable>
            <v-card>
                <v-card-title class="pf__title">
                    <v-icon icon="mdi-check-all" /> {{ t('immo.place.profile.apply_title') }}
                    <v-spacer />
                    <v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="apply_open = false" />
                </v-card-title>
                <v-card-text>
                    <p class="pf__lead">{{ t('immo.place.profile.apply_lead', { date: formatDate(profile?.apply?.from) }) }}</p>
                    <label v-for="r in open_rules" :key="r.cost_type_code" class="pf__pick">
                        <input v-model="apply_codes" type="checkbox" :value="r.cost_type_code">
                        <span>
                            <strong>{{ r.cost_name }}</strong>
                            <span class="pf__pick-new">{{ r.key_name }}</span>
                            <span class="pf__pick-old">{{ r.current_name ? t('immo.place.profile.state_change', { old: r.current_name }) : t('immo.place.profile.state_new') }}</span>
                        </span>
                    </label>
                    <p class="pf__note"><v-icon icon="mdi-shield-check-outline" size="18" /> {{ t('immo.place.profile.apply_safe') }}</p>
                    <v-alert v-if="save_error" type="error" variant="tonal" density="compact" class="mt-3">{{ store.errorText(save_error) }}</v-alert>
                </v-card-text>
                <v-card-actions class="pf__actions">
                    <v-spacer />
                    <v-btn variant="text" size="large" :disabled="!!saving" @click="apply_open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" size="large" prepend-icon="mdi-check-all" :loading="saving === 'apply'" :disabled="!!saving || !apply_codes.length" data-immo-profile="apply-ok" @click="applyRules">{{ t('immo.place.profile.apply') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <!-- Beschreibung schreiben -->
        <v-dialog v-model="edit_open" max-width="720">
            <v-card>
                <v-card-title class="pf__title">
                    <v-icon icon="mdi-home-heart" /> {{ t('immo.place.profile.edit_title') }}
                    <v-spacer />
                    <v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="edit_open = false" />
                </v-card-title>
                <v-card-text>
                    <p class="pf__lead">{{ t('immo.place.profile.edit_lead') }}</p>
                    <div class="pf__chips">
                        <button v-for="c in topics" :key="c" type="button" class="pf__chip" @click="addTopic(c)">{{ c }}</button>
                    </div>
                    <v-textarea ref="text_field" v-model="draft" :placeholder="t('immo.place.profile.example')" rows="9" auto-grow autofocus hide-details variant="outlined" data-immo-profile="text" />
                    <v-alert v-if="save_error" type="error" variant="tonal" density="compact" class="mt-3">{{ store.errorText(save_error) }}</v-alert>
                </v-card-text>
                <v-card-actions class="pf__actions">
                    <v-spacer />
                    <v-btn variant="text" size="large" :loading="saving === 'save'" :disabled="!!saving" data-immo-profile="save" @click="saveText(false)">{{ t('immo.save') }}</v-btn>
                    <v-btn v-if="can_ai" color="primary" variant="flat" size="large" prepend-icon="mdi-auto-fix" :loading="saving === 'ai'" :disabled="!!saving || !draft.trim()" data-immo-profile="save-ai" @click="saveText(true)">{{ t('immo.place.profile.save_analyse') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <!-- Angaben von Hand -->
        <v-dialog v-model="facts_open" max-width="640">
            <v-card>
                <v-card-title class="pf__title">
                    <v-icon icon="mdi-playlist-edit" /> {{ t('immo.place.profile.facts_title') }}
                    <v-spacer />
                    <v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="facts_open = false" />
                </v-card-title>
                <v-card-text>
                    <div v-for="(f, i) in facts_draft" :key="i" class="pf__row">
                        <v-combobox v-model="f.label" :items="topics" :label="t('immo.place.profile.fact_label')" hide-details />
                        <v-text-field v-model="f.value" :label="t('immo.place.profile.fact_value')" hide-details />
                        <v-btn icon="mdi-trash-can-outline" variant="text" :aria-label="t('immo.remove')" @click="facts_draft.splice(i, 1)" />
                    </div>
                    <v-btn variant="tonal" color="primary" prepend-icon="mdi-plus" class="mt-2" @click="facts_draft.push({ label: '', value: '' })">{{ t('immo.place.profile.fact_more') }}</v-btn>
                    <v-alert v-if="save_error" type="error" variant="tonal" density="compact" class="mt-3">{{ store.errorText(save_error) }}</v-alert>
                </v-card-text>
                <v-card-actions class="pf__actions">
                    <v-spacer />
                    <v-btn color="primary" variant="flat" size="large" :loading="saving === 'facts'" data-immo-profile="facts-save" @click="saveFacts">{{ t('immo.save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <!-- Was für die KI noch fehlt -->
        <v-dialog v-model="consent_open" max-width="680" scrollable>
            <v-card>
                <v-card-title class="pf__title">
                    <v-icon icon="mdi-shield-lock-outline" /> {{ t('immo.place.profile.consent_title') }}
                    <v-spacer />
                    <v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="consent_open = false" />
                </v-card-title>
                <v-card-text>
                    <p class="pf__lead">{{ t('immo.place.profile.consent_lead') }}</p>
                    <immo-ai-consent :owner_id="owner_id" scope="context_analysis" @status="onConsent" />
                </v-card-text>
                <v-card-actions class="pf__actions">
                    <v-spacer />
                    <v-btn color="primary" variant="flat" size="large" prepend-icon="mdi-auto-fix" :disabled="!ai_ok" @click="consent_open = false; analyse()">{{ t('immo.place.profile.analyse') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </place-card>
</template>

<script setup>
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate } from '../../composables/useImmoFormat.js'
import PlaceCard from './place-card.vue'
import ImmoAiConsent from '../documents/immo-ai-consent.vue'

const props = defineProps({ building_id: { type: [Number, String], required: true } })
const { t } = useI18n()
const store = immoStore()
const can_defaults = useRouter().hasRoute('client-defaults')

const profile = ref(null)
const owner_id = ref(null)
const ai_ok = ref(false)
const ai_missing = ref([])
const loading = ref(false)
const error = ref(null)
const show_all = ref(false)

const edit_open = ref(false)
const draft = ref('')
const text_field = ref(null)
const facts_open = ref(false)
const facts_draft = ref([])
const consent_open = ref(false)
const saving = ref('')
const save_error = ref(null)

const running = ref(false)
const job_error = ref('')
let timer = null
let alive = true

const can_write = computed(() => store.can('masterdata.write'))
const can_ai = computed(() => can_write.value && store.can('ai.use'))
const facts = computed(() => profile.value?.facts || [])
const rules = computed(() => profile.value?.rules || [])
const open_rules = computed(() => rules.value.filter(r => r.state === 'new' || r.state === 'change'))
const skipped = computed(() => rules.value.some(r => r.state === 'skip'))
const can_apply = computed(() => can_write.value && store.can('meter.write'))
const state_icon = { same: 'mdi-check-circle', new: 'mdi-arrow-right-circle-outline', change: 'mdi-arrow-right-circle-outline', skip: 'mdi-hand-back-right-outline' }
const apply_open = ref(false)
const apply_codes = ref([])
const questions = computed(() => (profile.value?.questions || []).map(q => (typeof q === 'string' ? q : q?.text || q?.question || '')).filter(Boolean))
const long_text = computed(() => (profile.value?.description || '').length > 320)
const topics = computed(() => t('immo.place.profile.topics').split(';'))

function apply(res) {
    if (res?.profile) profile.value = res.profile
    if (res?.owner_id) owner_id.value = res.owner_id
    if (res?.ai) { ai_ok.value = !!res.ai.ok; ai_missing.value = res.ai.missing || [] }
}

async function load() {
    loading.value = true
    error.value = null
    try {
        apply(await store.immoCall('immo_api_visual_profile', { building_id: Number(props.building_id) }))
        const st = profile.value?.job?.status
        if (st === 'queued' && blocked.value) { if (can_ai.value) job_error.value = t(blocked.value === 'external' ? 'immo.place.profile.err_external' : 'immo.place.profile.err_key') }
        else if (st === 'queued' || st === 'running') poll(0)
        else if (st === 'done' && can_write.value && !profile.value.analysed_at) take()
    } catch (e) { error.value = e } finally { loading.value = false }
}

function stateText(r) {
    if (r.state === 'same') return t('immo.place.profile.state_same')
    if (r.state === 'new') return t('immo.place.profile.state_new')
    if (r.state === 'change') return t('immo.place.profile.state_change', { old: r.current_name })
    return t('immo.place.profile.skip_' + (r.why || 'unknown'))
}

function openApply() {
    save_error.value = null
    apply_codes.value = open_rules.value.map(r => r.cost_type_code)
    apply_open.value = true
}

async function applyRules() {
    saving.value = 'apply'
    save_error.value = null
    try {
        const res = await store.immoCall('immo_api_visual_profile_apply', { building_id: Number(props.building_id), cost_type_codes: apply_codes.value })
        apply(res)
        apply_open.value = false
        toast.success(t('immo.place.profile.applied', { n: res.applied }, res.applied))
    } catch (e) { save_error.value = e } finally { saving.value = '' }
}

function openEdit() {
    draft.value = profile.value?.description || ''
    save_error.value = null
    edit_open.value = true
}

function addTopic(topic) {
    const text = draft.value.replace(/\s+$/, '')
    draft.value = (text ? text + '\n' : '') + topic + ': '
    text_field.value?.focus?.()
}

async function saveText(then_ai) {
    saving.value = then_ai ? 'ai' : 'save'
    save_error.value = null
    try {
        apply(await store.immoCall('immo_api_visual_profile_save', { building_id: Number(props.building_id), description: draft.value }))
        edit_open.value = false
        if (then_ai) analyse()
        else toast.success(t('immo.place.profile.saved'))
    } catch (e) { save_error.value = e } finally { saving.value = '' }
}

function openFacts() {
    facts_draft.value = facts.value.map(f => ({ label: f.label, value: f.value }))
    if (!facts_draft.value.length) facts_draft.value.push({ label: '', value: '' })
    save_error.value = null
    facts_open.value = true
}

async function saveFacts() {
    saving.value = 'facts'
    save_error.value = null
    try {
        const list = facts_draft.value.map(f => ({ label: String(f.label || '').trim(), value: String(f.value || '').trim() })).filter(f => f.label && f.value)
        apply(await store.immoCall('immo_api_visual_profile_save', { building_id: Number(props.building_id), facts: list }))
        facts_open.value = false
        toast.success(t('immo.place.profile.saved'))
    } catch (e) { save_error.value = e } finally { saving.value = '' }
}

/** Der Schalter „Externe KI“ oder der Zugangsschlüssel fehlt: das lässt sich nur in den Grundeinstellungen des Programms ändern */
const blocked = computed(() => (ai_missing.value.includes('AI-EXTERNAL-DISABLED') ? 'external' : ai_missing.value.includes('AI-NO-KEY') ? 'key' : ''))

async function onConsent(st) {
    if (!st?.ok) { ai_ok.value = false; return }
    try { apply(await store.immoCall('immo_api_visual_profile', { building_id: Number(props.building_id) })) } catch { ai_ok.value = true }
}

/** Fehlertext eines gescheiterten Auftrags: bekannte Ursachen in Klartext, sonst die Meldung des Auftrags */
function jobErrorText(job) {
    const code = String(job?.error_code || '').toUpperCase()
    if (code === 'EXTERNAL_DISABLED') return t('immo.place.profile.err_external')
    if (code === 'NO_API_KEY') return t('immo.place.profile.err_key')
    return t('immo.place.profile.err_other') + (job?.message ? ' (' + job.message + ')' : '')
}

async function analyse() {
    job_error.value = ''
    if (blocked.value) { job_error.value = t(blocked.value === 'external' ? 'immo.place.profile.err_external' : 'immo.place.profile.err_key'); return }
    if (!ai_ok.value) { consent_open.value = true; return }
    running.value = true
    try {
        const res = await store.immoCall('immo_api_visual_profile_analyse', { building_id: Number(props.building_id) })
        apply(res)
        try { await store.immoAiRun(res.job_id) } catch { /* der Hintergrunddienst holt den Auftrag sonst beim nächsten Lauf ab */ }
        poll(0)
    } catch (e) {
        running.value = false
        if (String(e?.code || '').includes('CONSENT') || String(e?.code || '').includes('AGREEMENT')) { ai_ok.value = false; consent_open.value = true } else job_error.value = store.errorText(e)
    }
}

/** Fertiges Ergebnis an das Haus übernehmen; liefert true, wenn der Auftrag abgeschlossen ist (gut oder schlecht) */
async function take() {
    const res = await store.immoCall('immo_api_visual_profile_take', { building_id: Number(props.building_id) })
    apply(res)
    const st = res.profile?.job?.status
    if (res.taken) { toast.success(t('immo.place.profile.done')); return true }
    if (st === 'done') return true
    if (st && !['queued', 'running'].includes(st)) { job_error.value = jobErrorText(res.profile.job); return true }
    return false
}

function poll(n) {
    running.value = true
    clearTimeout(timer)
    timer = setTimeout(async () => {
        if (!alive) return
        try {
            if (await take()) { running.value = false; return }
        } catch (e) { running.value = false; job_error.value = store.errorText(e); return }
        if (n >= 60) { running.value = false; job_error.value = t('immo.place.profile.err_slow'); return }
        poll(n + 1)
    }, n < 10 ? 2000 : 4000)
}

onMounted(load)
onBeforeUnmount(() => { alive = false; clearTimeout(timer) })
watch(() => props.building_id, () => { clearTimeout(timer); running.value = false; job_error.value = ''; profile.value = null; load() })
</script>

<style scoped>
.pf__empty { display: grid; gap: var(--oserp-gap); justify-items: start; }
.pf__empty p { margin: 0; font-size: 1.05rem; max-width: 60ch; }
.pf__summary { margin: 0 0 var(--oserp-gap-sm); font-size: 1.1rem; font-weight: 600; }
.pf__text { margin: 0; white-space: pre-line; max-width: 80ch; }
.pf__text--short { display: -webkit-box; -webkit-line-clamp: 4; line-clamp: 4; -webkit-box-orient: vertical; overflow: hidden; }
.pf__more { margin-top: var(--oserp-gap-xs); padding: 0; border: 0; background: none; color: var(--oserp-primary); font-weight: 600; cursor: pointer; min-height: 40px; }
.pf__facts { display: grid; grid-template-columns: repeat(auto-fill, minmax(230px, 1fr)); gap: var(--oserp-gap) var(--oserp-gap-lg); margin: var(--oserp-gap-lg) 0 0; }
.pf__fact dt { color: var(--oserp-text-muted); font-size: 0.9rem; }
.pf__fact dd { margin: 0; font-size: 1.05rem; font-weight: 600; overflow-wrap: anywhere; }
.pf__facts-btn { margin-top: var(--oserp-gap-sm); margin-left: -12px; }
.pf__run, .pf__ask { display: flex; align-items: center; flex-wrap: wrap; gap: var(--oserp-gap); margin-top: var(--oserp-gap-lg); padding: var(--oserp-gap) var(--oserp-gap-lg); border-radius: 14px; background: var(--oserp-primary-soft); color: var(--oserp-primary-strong); font-weight: 600; }
.pf__ask span { flex: 1 1 260px; }
.pf__h { margin: var(--oserp-gap-xl, 28px) 0 var(--oserp-gap-sm); font-size: 1.05rem; font-weight: 700; color: var(--oserp-primary-strong); }
.pf__rules { list-style: none; margin: 0; padding: 0; }
.pf__rules li { display: grid; grid-template-columns: minmax(180px, 1fr) minmax(180px, 1fr); gap: 2px var(--oserp-gap-lg); padding: var(--oserp-gap-sm) 0; border-top: 1px solid var(--oserp-border-soft); }
.pf__rules li:first-child { border-top: 0; }
.pf__cost { font-weight: 600; }
.pf__key { color: var(--oserp-primary-strong); font-weight: 600; }
.pf__why { grid-column: 1 / -1; color: var(--oserp-text-muted); font-size: 0.95rem; }
.pf__state { grid-column: 1 / -1; display: flex; align-items: center; gap: var(--oserp-gap-xs); font-size: 0.95rem; font-weight: 600; }
.pf__state--same { color: var(--oserp-success, #2e7d32); }
.pf__state--new, .pf__state--change { color: var(--oserp-primary-strong); }
.pf__state--skip { color: var(--oserp-warning-strong, #9a5b00); font-weight: 500; }
.pf__pick { display: flex; align-items: flex-start; gap: var(--oserp-gap); min-height: 48px; padding: var(--oserp-gap-sm) 0; border-top: 1px solid var(--oserp-border-soft); cursor: pointer; }
.pf__pick input { width: 22px; height: 22px; margin-top: 2px; accent-color: var(--oserp-primary); }
.pf__pick > span { display: grid; gap: 2px; }
.pf__pick-new { color: var(--oserp-primary-strong); font-weight: 600; }
.pf__pick-old { color: var(--oserp-text-muted); font-size: 0.95rem; }
.pf__questions { margin: 0; padding-left: 1.2em; }
.pf__questions li { padding: 2px 0; }
.pf__note { display: flex; align-items: flex-start; gap: var(--oserp-gap-xs); margin: var(--oserp-gap-sm) 0 0; color: var(--oserp-text-muted); font-size: 0.95rem; }
.pf__title { display: flex; align-items: center; gap: var(--oserp-gap-sm); }
.pf__lead { margin: 0 0 var(--oserp-gap); font-size: 1.05rem; }
.pf__chips { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs); margin-bottom: var(--oserp-gap); }
.pf__chip { min-height: 40px; padding: 0 14px; border: 1px solid var(--oserp-primary); border-radius: 20px; background: var(--oserp-surface); color: var(--oserp-primary-strong); font-weight: 600; cursor: pointer; }
.pf__chip:hover { background: var(--oserp-primary-soft); }
.pf__row { display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 1.3fr) 48px; gap: var(--oserp-gap-sm); align-items: center; margin-bottom: var(--oserp-gap-sm); }
.pf__actions { padding: var(--oserp-gap) var(--oserp-gap-lg) var(--oserp-gap-lg); }
@media (max-width: 600px) {
    .pf__rules li { grid-template-columns: 1fr; }
    .pf__row { grid-template-columns: 1fr 48px; }
    .pf__row > :nth-child(2) { grid-row: 2; }
}
</style>
