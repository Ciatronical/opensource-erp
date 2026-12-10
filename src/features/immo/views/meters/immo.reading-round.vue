<!-- src/features/immo/views/meters/immo.reading-round.vue -->
<!--
    Ablese-Rundgang fürs Handy: Zähler in sinnvoller Reihenfolge, je Zähler große Eingabe oder Foto, KI-Vorschläge zum
    Bestätigen (einzeln oder Stapel), Fortschritt, Unterbrechen und Fortsetzen (der Stand liegt in der Datenbank), Zusammenfassung
    mit Auffälligkeiten. Funktioniert auch ohne KI. Route immo-reading-round (/:id)
-->
<template>
    <div class="rr">
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <template v-else-if="round">
            <page-header :title="round.name" :subtitle="t('immo.meters.round.subtitle', { date: formatDate(round.key_date) })" :back-to="{ name: 'immo-meters', query: { building: String(round.building_id || ''), tab: 'round' } }">
                <v-chip v-if="round.is_closed" size="small" color="success" variant="tonal">{{ t('immo.meters.round.closed') }}</v-chip>
            </page-header>

            <div class="rr__progress" role="status">
                <v-progress-linear :model-value="pct_done" height="10" rounded :aria-label="t('immo.meters.round.progress', { done: progress.done, total: progress.total })" />
                <span>{{ t('immo.meters.round.progress', { done: progress.done, total: progress.total }) }}</span>
            </div>

            <v-btn-toggle v-if="view !== 'step'" v-model="view" mandatory divided variant="outlined" density="comfortable" class="rr__views">
                <v-btn class="meters-labelled" value="list" prepend-icon="mdi-format-list-checks">{{ t('immo.meters.round.view_list') }}</v-btn>
                <v-btn class="meters-labelled" value="review" prepend-icon="mdi-image-search-outline">{{ t('immo.meters.round.view_review') }}<v-badge v-if="open_proposals.length" :content="open_proposals.length" inline color="primary" /></v-btn>
                <v-btn class="meters-labelled" value="summary" prepend-icon="mdi-clipboard-text-outline">{{ t('immo.meters.round.view_summary') }}</v-btn>
            </v-btn-toggle>

            <!-- Liste der Zähler -->
            <section v-if="view === 'list'" class="rr__section">
                <div class="rr__start">
                    <v-btn class="meters-labelled" v-if="next_open" color="primary" variant="flat" size="x-large" block prepend-icon="mdi-play" data-test="round-continue" @click="open(next_open)">{{ progress.done ? t('immo.meters.round.continue') : t('immo.meters.round.start') }}</v-btn>
                    <v-alert v-else-if="steps.length" type="success" variant="tonal" density="compact">{{ t('immo.meters.round.all_done') }}</v-alert>
                </div>
                <v-alert v-if="!steps.length" type="info" variant="tonal">{{ t('immo.meters.round.no_meters') }}</v-alert>
                <ul class="rr__list">
                    <li v-for="(s, i) in steps" :key="s.meter_point_id">
                        <button type="button" class="rr__item" :class="`rr__item--${s.state}`" @click="open(s)">
                            <v-icon :icon="state_icon(s.state)" :color="state_color(s.state)" />
                            <span class="rr__main">
                                <span class="rr__name">{{ i + 1 }}. {{ s.name }}</span>
                                <span class="rr__meta">{{ [s.unit_name, s.location_text, s.serial_no ? t('immo.meters.node.serial', { no: s.serial_no }) : ''].filter(Boolean).join(' · ') }}</span>
                            </span>
                            <span class="rr__value">
                                <template v-if="s.current">{{ formatNumber(s.current.value, 4) }} {{ unitSymbol(s.unit_code) }}</template>
                                <template v-else-if="s.state === 'proposal'">{{ t('immo.meters.round.state_proposal') }}</template>
                            </span>
                        </button>
                    </li>
                </ul>
                <v-btn v-if="is_dev && steps.length" size="small" variant="text" prepend-icon="mdi-flask-outline" class="meters-labelled rr__dev" data-test="round-test-proposal" @click="makeTestProposal">{{ t('immo.meters.round.test_proposal') }}</v-btn>
            </section>

            <!-- Ein Zähler -->
            <section v-else-if="view === 'step' && current_step">
                <v-btn variant="text" prepend-icon="mdi-format-list-checks" size="small" class="meters-labelled rr__back" @click="view = 'list'">{{ t('immo.meters.round.view_list') }}</v-btn>
                <immo-round-step
                    :key="current_step.meter_point_id" :step="current_step" :round="round" :position="position + 1" :total="steps.length" :points="steps"
                    :proposals_of_point="current_step.proposals" @saved="load" @reload="load" @prev="go(-1)" @next="go(1)"
                />
            </section>

            <!-- Fotos prüfen -->
            <section v-else-if="view === 'review'" class="rr__section">
                <p class="rr__help">{{ t('immo.meters.round.review_help') }}</p>
                <div v-if="open_proposals.length" class="rr__batch">
                    <v-btn class="meters-labelled" color="primary" variant="flat" prepend-icon="mdi-check-all" :loading="batch_busy" :disabled="!sure_proposals.length || !store.can('reading.confirm')" data-test="round-confirm-sure" @click="confirmSure">{{ t('immo.meters.round.confirm_sure', { n: sure_proposals.length }) }}</v-btn>
                    <span class="rr__meta">{{ t('immo.meters.round.confirm_sure_hint') }}</span>
                </div>
                <v-alert v-if="batch_result" :type="batch_result.failed ? 'warning' : 'success'" variant="tonal" density="compact">{{ t('immo.meters.round.batch_result', { ok: batch_result.ok, failed: batch_result.failed }) }}</v-alert>
                <div v-if="!open_proposals.length" class="rr__empty"><v-icon size="x-large">mdi-image-check-outline</v-icon><p>{{ t('immo.meters.round.review_empty') }}</p></div>
                <div class="rr__cards">
                    <immo-round-proposal v-for="p in open_proposals" :key="p.id" :proposal="p" :point="point_of(p)" :points="steps" :key_date="round.key_date" show_point @changed="load" />
                </div>
            </section>

            <!-- Zusammenfassung -->
            <section v-else-if="view === 'summary'" class="rr__section">
                <section-card :title="t('immo.meters.round.summary_title')" icon="mdi-clipboard-text-outline">
                    <dl class="rr__facts">
                        <dt>{{ t('immo.meters.round.sum_done') }}</dt><dd>{{ progress.done }} / {{ progress.total }}</dd>
                        <dt>{{ t('immo.meters.round.sum_open_proposals') }}</dt><dd>{{ open_proposals.length }}</dd>
                        <dt>{{ t('immo.meters.round.sum_flagged') }}</dt><dd>{{ flagged.length }}</dd>
                    </dl>
                </section-card>
                <section-card :title="t('immo.meters.round.sum_missing', { n: missing.length })" icon="mdi-pencil-off-outline" class="rr__gap">
                    <p v-if="!missing.length" class="rr__meta"><v-icon icon="mdi-check-circle-outline" color="success" size="small" /> {{ t('immo.meters.round.sum_none_missing') }}</p>
                    <ul v-else class="rr__plain"><li v-for="s in missing" :key="s.meter_point_id"><button type="button" class="rr__link" @click="open(s)">{{ s.name }}</button></li></ul>
                </section-card>
                <section-card :title="t('immo.meters.round.sum_flagged_title', { n: flagged.length })" icon="mdi-alert-outline" class="rr__gap">
                    <p v-if="!flagged.length" class="rr__meta"><v-icon icon="mdi-check-circle-outline" color="success" size="small" /> {{ t('immo.meters.round.sum_none_flagged') }}</p>
                    <ul v-else class="rr__plain">
                        <li v-for="f in flagged" :key="f.point.meter_point_id">
                            <router-link :to="{ name: 'immo-meter-point', params: { id: String(f.point.meter_point_id) }, query: { tab: 'findings' } }" class="rr__link">{{ f.point.name }}</router-link>
                            <span v-for="(x, i) in f.list" :key="i" class="rr__meta"> · {{ x.message }}</span>
                        </li>
                    </ul>
                </section-card>
                <div class="rr__finish">
                    <v-btn class="meters-labelled" v-if="!round.is_closed" color="primary" variant="flat" prepend-icon="mdi-flag-checkered" :disabled="progress.done < progress.total || open_proposals.length > 0" :loading="closing" data-test="round-close" @click="closeRound">{{ t('immo.meters.round.close') }}</v-btn>
                    <span v-if="!round.is_closed && (progress.done < progress.total || open_proposals.length)" class="rr__meta">{{ t('immo.meters.round.close_hint') }}</span>
                </div>
            </section>
        </template>
    </div>
</template>

<script setup>
import '../../components/meters/meters-buttons.css'
import { computed, onMounted, ref, watch } from 'vue'
import { useRoute } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatNumber } from '../../composables/useImmoFormat.js'
import ImmoRoundStep from '../../components/meters/immo-round-step.vue'
import ImmoRoundProposal from '../../components/meters/immo-round-proposal.vue'
import { unitSymbol } from '../../components/meters/useMeters.js'
import { useReadingRound } from '../../components/meters/useReadingRound.js'

const { t } = useI18n()
const route = useRoute()
const store = immoStore()
const id = computed(() => String(route.params.id))
const { round, steps, open_proposals, findings, progress, loading, error, load } = useReadingRound(route.params.id)

const view = ref('list')
const position = ref(0)
const closing = ref(false)
const batch_busy = ref(false)
const batch_result = ref(null)
const is_dev = import.meta.env.DEV

const pct_done = computed(() => (progress.value.total ? (progress.value.done / progress.value.total) * 100 : 0))
const next_open = computed(() => steps.value.find((s, i) => s.state !== 'done' && i >= position.value) || steps.value.find(s => s.state !== 'done') || null)
const current_step = computed(() => steps.value[position.value] || null)
const missing = computed(() => steps.value.filter(s => s.state !== 'done'))
const flagged = computed(() => steps.value.filter(s => findings.value[s.meter_point_id]?.length).map(s => ({ point: s, list: findings.value[s.meter_point_id] })))
const sure_proposals = computed(() => open_proposals.value.filter(p => point_of(p) && !p.suggest_exchange && !p.display_error && p.values.length
    && p.values.filter(v => ['proposed', 'reviewed'].includes(v.status)).every(v => v.value !== null && Number(v.confidence) >= 0.9)))

const point_of = (p) => steps.value.find(s => s.meter_point_id === p.meter_point_id) || null
const state_icon = (s) => ({ done: 'mdi-check-circle', proposal: 'mdi-image-search-outline', open: 'mdi-circle-outline' })[s]
const state_color = (s) => ({ done: 'success', proposal: 'warning', open: undefined })[s]

function open(s) {
    position.value = Math.max(0, steps.value.findIndex(x => x.meter_point_id === s.meter_point_id))
    localStorage.setItem(`immo.round.${id.value}`, String(s.meter_point_id))
    view.value = 'step'
}
function go(delta) {
    const n = position.value + delta
    if (n < 0) return
    if (n >= steps.value.length) { view.value = 'summary'; return }
    position.value = n
    localStorage.setItem(`immo.round.${id.value}`, String(steps.value[n].meter_point_id))
    window.scrollTo?.({ top: 0 })
}

async function confirmSure() {
    batch_busy.value = true; batch_result.value = null
    let ok = 0, failed = 0
    for (const p of sure_proposals.value) {
        for (const v of p.values.filter(x => ['proposed', 'reviewed'].includes(x.status))) {
            try {
                await store.immoCall('confirmReadingProposal', { proposal_value_id: v.id, overrides: { reading_date: v.key_date || round.value.key_date } })
                ok++
            } catch { failed++ }
        }
    }
    batch_result.value = { ok, failed }
    batch_busy.value = false
    await load()
}

async function closeRound() {
    closing.value = true
    try {
        await store.immoCall('entitySave', { entity: 'reading_rounds_immo', id: Number(id.value), values: { is_closed: true, closed_at: new Date().toISOString() } }, { toast: true })
        await load()
    } catch { /* Meldung kam als Einblendung */ } finally {
        closing.value = false
    }
}

/** Nur Entwicklung: legt zum ersten offenen Zähler einen Vorschlag an, als käme er aus einem Foto (createReadingProposal) */
async function makeTestProposal() {
    const s = next_open.value || steps.value[0]
    const prev = Number(s.previous?.value || 0)
    try {
        await store.immoCall('createReadingProposal', { round_id: Number(id.value), recognized_meter_no: s.serial_no, context_meter_point_id: s.meter_point_id, overall_confidence: 0.95,
            values: [{ register_type_code: 'total', raw_text: String(prev + 100), value: prev + 100, unit_code: s.unit_code, key_date: round.value.key_date, confidence: 0.95 }] }, { toast: true })
        await load()
    } catch { /* Meldung kam als Einblendung */ }
}

onMounted(async () => {
    await load()
    const saved = Number(localStorage.getItem(`immo.round.${id.value}`))
    const idx = steps.value.findIndex(s => s.meter_point_id === saved)
    if (idx >= 0) position.value = idx
})
watch(() => route.params.id, () => { view.value = 'list'; load() })
</script>

<style scoped>
.rr__progress { display: flex; align-items: center; gap: var(--oserp-gap); margin-bottom: var(--oserp-gap-lg); }
.rr__progress .v-progress-linear { flex: 1 1 auto; }
.rr__views { width: 100%; margin-bottom: var(--oserp-gap-lg); }
.rr__views .v-btn { flex: 1 1 0; min-width: 0; min-height: 3rem; height: auto; padding-block: var(--oserp-gap-sm); }
.rr__views :deep(.v-badge) { margin-inline-start: var(--oserp-gap-xs); }
@media (max-width: 480px) {
    .rr__views .v-btn { padding-inline: var(--oserp-gap-xs); font-size: 0.75rem; letter-spacing: 0; }
    .rr__views :deep(.v-btn__prepend) { display: none; }
    .rr__views :deep(.v-btn__content) { white-space: normal; text-align: center; line-height: 1.2; }
}
.rr__section { display: flex; flex-direction: column; gap: var(--oserp-gap); }
.rr__list { list-style: none; padding: 0; margin: 0; display: flex; flex-direction: column; gap: var(--oserp-gap-sm); }
.rr__item { width: 100%; display: flex; align-items: center; gap: var(--oserp-gap); padding: var(--oserp-gap); min-height: 3.5rem; text-align: left; background: var(--oserp-surface); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); cursor: pointer; font: inherit; color: inherit; }
.rr__item:hover, .rr__item:focus-visible { background: var(--oserp-surface-soft); }
.rr__item--done { background: var(--oserp-surface-soft); }
.rr__main { flex: 1 1 auto; min-width: 0; display: flex; flex-direction: column; }
.rr__name { font-weight: var(--oserp-section-title-weight); overflow-wrap: anywhere; }
.rr__meta { color: var(--oserp-text-muted); font-size: 0.85rem; overflow-wrap: anywhere; }
.rr__value { font-variant-numeric: tabular-nums; text-align: right; font-size: 0.9rem; }
.rr__help { color: var(--oserp-text-muted); }
.rr__batch { display: flex; flex-direction: column; gap: var(--oserp-gap-sm); align-items: flex-start; }
.rr__cards { display: flex; flex-direction: column; gap: var(--oserp-gap); }
.rr__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-xl); color: var(--oserp-text-muted); text-align: center; }
.rr__facts { display: grid; grid-template-columns: 1fr auto; gap: var(--oserp-gap-xs) var(--oserp-gap-lg); margin: 0; }
.rr__facts dd { margin: 0; text-align: right; font-weight: var(--oserp-section-title-weight); }
.rr__gap { margin-top: var(--oserp-gap); }
.rr__plain { list-style: none; padding: 0; margin: 0; display: flex; flex-direction: column; gap: var(--oserp-gap-sm); }
.rr__link { background: none; border: 0; padding: 0; font: inherit; font-weight: var(--oserp-section-title-weight); color: var(--oserp-primary); cursor: pointer; text-decoration: underline; }
.rr__finish { display: flex; flex-direction: column; gap: var(--oserp-gap-sm); align-items: flex-start; margin-top: var(--oserp-gap-lg); }
.rr__dev { align-self: flex-start; }
.rr__back { margin-bottom: var(--oserp-gap-sm); }
</style>
