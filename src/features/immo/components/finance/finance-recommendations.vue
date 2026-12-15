<!-- src/features/immo/components/finance/finance-recommendations.vue -->
<!--
    Empfehlungen mit Quelle und Rechenweg (Beleg aus der Datenbank, Rechtsgrundlage, Regel). Annehmen legt eine Frist an, Verwerfen verlangt einen Grund,
    "Später" stellt zurück. Es sind Hinweise aus festen Regeln, keine Beratung. Bereich: finance (Darlehen, Steuer ...) oder operations (Betrieb, Gebäude).
-->
<template>
    <div class="u4-stack">
        <div class="u4-row">
            <p class="u4-note u4-grow">{{ t('immo.finance.rec.intro') }}</p>
            <v-btn class="u4-labelled" variant="tonal" size="small" prepend-icon="mdi-refresh" :loading="refreshing" :disabled="!store.can('masterdata.write')" @click="refresh">{{ t('immo.finance.rec.refresh') }}</v-btn>
        </div>
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
        <div v-if="!loading && !rows.length" class="u4-empty"><v-icon size="x-large">mdi-lightbulb-outline</v-icon><p>{{ t('immo.finance.rec.empty') }}</p><p class="u4-small">{{ t('immo.finance.rec.empty_hint') }}</p></div>
        <ul class="u4-card-list">
            <li v-for="r in rows" :key="r.id" class="u4-card">
                <div class="u4-row">
                    <v-chip size="x-small" :color="r.priority_code === 'high' || r.priority_code === 'urgent' ? 'error' : undefined" variant="tonal">{{ catLabel('priority_levels_immo', r.priority_code) }}</v-chip>
                    <span class="u4-card__title u4-grow">{{ r.title }}</span>
                    <span v-if="r.due_on" class="u4-small">{{ t('immo.finance.rec.due', { date: formatDate(r.due_on) }) }}</span>
                </div>
                <div class="u4-row u4-small u4-muted">
                    <span>{{ catLabel('recommendation_categories_immo', r.category_code) }}</span>
                    <immo-ref-link :entity_type="r.entity_type" :entity_id="r.entity_id" />
                    <span v-if="r.saving_per_year">{{ t('immo.finance.rec.saving', { n: formatMoney(r.saving_per_year) }) }}</span>
                    <span v-else-if="r.amount">{{ formatMoney(r.amount) }}</span>
                </div>
                <p v-if="r.needs_professional_advice" class="u4-small"><v-icon icon="mdi-account-tie-outline" size="x-small" /> {{ t('immo.finance.rec.advice') }}</p>
                <details class="u4-rec__how" @toggle="how($event, r)">
                    <summary>{{ t('immo.finance.rec.how') }}</summary>
                    <dl class="u4-rec__dl">
                        <dt>{{ t('immo.finance.rec.rule') }}</dt><dd>{{ rules[r.rule_id]?.name || '…' }}</dd>
                        <template v-if="rules[r.rule_id]?.legal_basis"><dt>{{ t('immo.finance.rec.legal') }}</dt><dd>{{ rules[r.rule_id].legal_basis }}</dd></template>
                        <template v-for="e in evidence(r)" :key="e.k"><dt>{{ e.k }}</dt><dd>{{ e.v }}</dd></template>
                    </dl>
                </details>
                <div class="u4-row u4-row--end">
                    <v-btn size="small" variant="text" @click="ask(r, 'later')">{{ t('immo.finance.rec.later') }}</v-btn>
                    <v-btn size="small" variant="text" @click="ask(r, 'dismissed')">{{ t('immo.finance.rec.dismiss') }}</v-btn>
                    <v-btn class="u4-labelled" color="primary" variant="flat" prepend-icon="mdi-check" :disabled="!store.can('masterdata.write')" @click="decide(r, 'accepted')">{{ t('immo.finance.rec.accept') }}</v-btn>
                </div>
            </li>
        </ul>

        <v-dialog v-model="dlg.open" max-width="460">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t(dlg.decision === 'later' ? 'immo.finance.rec.later' : 'immo.finance.rec.dismiss') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="dlg.open = false" /></v-card-title>
                <v-card-text class="u4-stack">
                    <v-text-field v-if="dlg.decision === 'later'" v-model="dlg.until" type="date" :min="tomorrow" :label="t('immo.finance.rec.until')" />
                    <v-textarea v-model="dlg.note" rows="2" :label="t(dlg.decision === 'dismissed' ? 'immo.finance.rec.reason_required' : 'immo.finance.rec.note')" />
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="dlg.open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :disabled="dlg.decision === 'dismissed' ? !dlg.note : !dlg.until" @click="decide(dlg.rec, dlg.decision, dlg.note, dlg.until)">{{ t('immo.save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, onMounted, reactive, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatMoney, immoLabel } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import ImmoRefLink from '../immo-ref-link.vue'
import { addDays, compact, today } from './finance-util.js'
import './finance.css'

const props = defineProps({
    owner_id: { type: Number, default: null },
    area: { type: String, default: 'finance' },              // finance | operations
})
const { t } = useI18n()
const store = immoStore()

const all = ref([])
const rules = reactive({})
const loading = ref(false)
const refreshing = ref(false)
const error = ref(null)
const dlg = reactive({ open: false, rec: null, decision: '', note: '', until: '' })
const tomorrow = computed(() => addDays(today(), 1))

// Zuordnung der Kategorien zum Bereich (Betrieb = Energie, Versicherung, Wartung, Leerstand); alles andere gehört zu den Finanzen
const OPS = ['energy', 'insurance', 'maintenance', 'vacancy']
const rows = computed(() => all.value.filter(r => (props.area === 'operations') === OPS.includes(r.category_code)))

async function load() {
    loading.value = true
    error.value = null
    try {
        const res = await store.immoCall('immoRecommendationsList', props.owner_id ? { owner_id: props.owner_id } : {})
        all.value = res.recommendations || []
    } catch (e) { error.value = e } finally { loading.value = false }
}
async function refresh() {
    refreshing.value = true
    try { await store.immoCall('immoRecommendationsRefresh', props.owner_id ? { owner_id: props.owner_id } : {}); await load() } catch (e) { store.showError(e) } finally { refreshing.value = false }
}
async function how(event, r) {
    if (!event.target.open || rules[r.rule_id] || !r.rule_id) return
    try {
        const res = await store.immoCall('entityGet', { entity: 'recommendation_rules_immo', id: r.rule_id })
        rules[r.rule_id] = { name: res.label, legal_basis: res.values?.legal_basis }
    } catch { rules[r.rule_id] = { name: '' } }
}
function evidence(r) {
    return Object.entries(r.evidence || {}).filter(([k, v]) => v !== null && typeof v !== 'object' && !/(^|_)ids?$/.test(k) && k !== 'rule').map(([k, v]) => ({
        k: immoLabel(`immo.finance.rec.ev.${k}`, k.replace(/_/g, ' ')), v: /_(on|date)$|^fixed_rate_until$/.test(k) ? formatDate(v) : (typeof v === 'number' && /amount|balance|saving|cost/.test(k) ? formatMoney(v) : String(v)),
    }))
}
function ask(rec, decision) { Object.assign(dlg, { open: true, rec, decision, note: '', until: '' }) }
async function decide(rec, decision, note, until) {
    try {
        await store.immoCall('immoRecommendationsDecide', compact({ id: rec.id, decision, note, until }))
        dlg.open = false
        toast.success(t(`immo.finance.rec.done_${decision}`))
        await load()
    } catch (e) { store.showError(e) }
}
onMounted(load)
</script>

<style scoped>
.u4-rec__how summary { cursor: pointer; color: var(--oserp-primary); font-size: 0.9em; }
.u4-rec__dl { display: grid; grid-template-columns: minmax(7rem, 12rem) 1fr; gap: var(--oserp-gap-xs) var(--oserp-gap); margin: var(--oserp-gap-sm) 0 0; font-size: 0.9em; }
.u4-rec__dl dt { color: var(--oserp-text-muted); }
.u4-rec__dl dd { margin: 0; overflow-wrap: anywhere; }
</style>
