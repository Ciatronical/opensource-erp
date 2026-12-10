<!-- src/features/immo/views/immo.dashboard.vue -->
<!--
    Startseite: "Heute zu tun" oben, darunter Karten nach Dringlichkeit. Alle Daten kommen in EINEM immoBatch-Aufruf
    (components/dashboard/useDashboard.js); jede Karte ist robust gegen eine noch fehlende Fachfunktion.
-->
<template>
    <div class="immo-dash">
        <page-header :title="t('immo.dashboard.title')" :subtitle="t('immo.dashboard.subtitle')">
            <template #actions>
                <v-btn variant="text" size="small" prepend-icon="mdi-refresh" :loading="loading" @click="refreshAll">{{ t('immo.refresh') }}</v-btn>
            </template>
        </page-header>

        <section-card :title="t('immo.dashboard.quick')" icon="mdi-lightning-bolt-outline" class="immo-dash__quick">
            <div class="immo-dash__quick-grid">
                <v-btn v-for="q in quick" :key="q.key" variant="tonal" :prepend-icon="q.icon" :disabled="!q.enabled" :data-immo-quick="q.key" @click="q.go">{{ t(`immo.dashboard.quick_${q.key}`) }}</v-btn>
            </div>
        </section-card>

        <v-alert v-if="error" type="error" variant="tonal" class="immo-dash__alert">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <v-progress-linear v-if="loading && !loaded" indeterminate />

        <section-card :title="t('immo.dashboard.today')" icon="mdi-calendar-check-outline" class="immo-dash__today" data-immo-card="today">
            <p v-if="loaded && !todo.length" class="immo-dash__ok">{{ t('immo.dashboard.today_all_done') }}</p>
            <ul class="immo-dash__todo">
                <li v-for="x in todo" :key="x.key">
                    <router-link :to="x.to" class="immo-dash__row">
                        <v-icon :icon="x.icon" :color="x.level >= 3 ? 'error' : (x.level === 2 ? 'warning' : undefined)" size="small" />
                        <span class="immo-dash__row-text">{{ t(`immo.dashboard.todo_${x.key}`, { n: x.n, sum: x.sum_text }) }}</span>
                        <v-chip size="x-small" variant="tonal" :color="x.level >= 3 ? 'error' : (x.level === 2 ? 'warning' : undefined)">{{ x.n }}</v-chip>
                    </router-link>
                </li>
            </ul>
            <template v-if="steps.length">
                <h3 class="immo-dash__sub">{{ t('immo.dashboard.steps') }}</h3>
                <ul class="immo-dash__list">
                    <li v-for="s in steps" :key="s.step_instance_id">
                        <router-link :to="{ name: 'immo-process', params: { id: String(s.process_id) } }" class="immo-dash__row">
                            <v-icon :icon="s.overdue_days > 0 ? 'mdi-alert-circle-outline' : 'mdi-checkbox-blank-circle-outline'" :color="s.overdue_days > 0 ? 'error' : undefined" size="small" />
                            <span class="immo-dash__row-text">{{ s.step_name }} <small class="immo-dash__muted">· {{ s.process_name }}</small></span>
                            <span class="immo-dash__row-date">{{ formatDate(s.due_on) }}</span>
                        </router-link>
                    </li>
                </ul>
            </template>
        </section-card>

        <div class="immo-dash__grid">
            <section-card v-for="c in cards" :key="c.key" :title="t(`immo.dashboard.card_${c.key}`)" :icon="c.icon" :data-immo-card="c.key" :class="`immo-dash__card immo-dash__card--l${c.level}`">
                <template #actions><v-btn variant="text" size="small" :to="c.to">{{ t(`immo.dashboard.go_${c.key}`) }}</v-btn></template>
                <div v-if="c.missing" class="immo-dash__empty"><v-icon icon="mdi-timer-sand" /><p>{{ t('immo.dashboard.not_available') }}</p></div>
                <div v-else-if="c.empty" class="immo-dash__empty"><v-icon icon="mdi-check-circle-outline" /><p>{{ t(`immo.dashboard.empty_${c.empty_key || c.key}`) }}</p></div>
                <template v-else>
                    <div class="immo-dash__counts">
                        <v-chip v-for="chip in c.chips" :key="chip.k" size="small" variant="tonal" :color="chip.color">{{ t(`immo.dashboard.chip_${chip.k}`, { n: chip.n, sum: chip.sum }) }}</v-chip>
                    </div>
                    <ul class="immo-dash__list">
                        <li v-for="(r, i) in c.rows" :key="i">
                            <router-link :to="r.to || c.to" class="immo-dash__row">
                                <v-icon :icon="r.icon || 'mdi-circle-small'" :color="r.color" size="small" />
                                <span class="immo-dash__row-text">{{ r.text }}</span>
                                <span v-if="r.aside" class="immo-dash__row-date">{{ r.aside }}</span>
                            </router-link>
                        </li>
                    </ul>
                </template>
            </section-card>

            <section-card :title="t('immo.dashboard.profit')" icon="mdi-cash-multiple" data-immo-card="profit">
                <template #actions><v-btn variant="text" size="small" :to="{ name: 'immo-money' }">{{ t('immo.dashboard.go_profit') }}</v-btn></template>
                <immo-profit-badge />
            </section-card>

            <section-card :title="t('immo.dashboard.compliance')" icon="mdi-scale-balance" data-immo-card="compliance">
                <div class="immo-dash__counts">
                    <v-chip size="small" variant="tonal" :color="store.counters.blocking_findings ? 'error' : undefined">{{ t('immo.dashboard.blocking', { n: store.counters.blocking_findings || 0 }) }}</v-chip>
                    <v-chip size="small" variant="tonal">{{ t('immo.dashboard.findings', { n: store.counters.open_findings || 0 }) }}</v-chip>
                </div>
                <p v-if="!store.counters.open_findings" class="immo-dash__ok">{{ t('immo.dashboard.compliance_ok') }}</p>
                <v-btn variant="text" size="small" :to="{ name: 'immo-compliance' }">{{ t('immo.dashboard.compliance_open') }}</v-btn>
            </section-card>
        </div>
        <immo-upload-dialog v-model="upload_open" @uploaded="router.push({ name: 'immo-documents' })" />
    </div>
</template>

<script setup>
import { computed, onMounted, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../stores/immo.store.js'
import { formatDate, formatMoney, formatPercent } from '../composables/useImmoFormat.js'
import { catLabel } from '../composables/useImmoCatalog.js'
import ImmoUploadDialog from '../components/immo-upload-dialog.vue'
import ImmoProfitBadge from '../components/immo-profit-badge.vue'
import { useDashboard } from '../components/dashboard/useDashboard.js'

const { t } = useI18n()
const router = useRouter()
const store = immoStore()
const upload_open = ref(false)
const { data, loading, error, missing, loaded, load } = useDashboard()

const has = (name) => router.hasRoute(name)
const enabled = e => store.entityInfo(e)?.access?.create !== false && !!store.entityInfo(e)
const quick = computed(() => [
    { key: 'building', icon: 'mdi-home-plus-outline', enabled: has('immo-wizard'), go: () => router.push({ name: 'immo-wizard' }) },
    { key: 'document', icon: 'mdi-file-upload-outline', enabled: !!store.entityInfo('documents_immo'), go: () => { upload_open.value = true } },
    { key: 'reading', icon: 'mdi-counter', enabled: has('immo-meters'), go: () => router.push({ name: 'immo-meters' }) },
    { key: 'contract', icon: 'mdi-file-sign', enabled: has('immo-contract-new'), go: () => router.push({ name: 'immo-contract-new' }) },
    { key: 'letter', icon: 'mdi-email-edit-outline', enabled: has('immo-letter-new'), go: () => router.push({ name: 'immo-letter-new' }) },
    { key: 'process', icon: 'mdi-sitemap-outline', enabled: !!store.entityInfo('processes_immo'), go: () => router.push({ name: 'immo-processes', query: { tab: 'start' } }) },
])

// ───────── Heute zu tun: eine Zeile je Arbeitsbereich, nach Dringlichkeit ─────────
const reminders = computed(() => data.reminders?.reminders || [])
const own_sources = ['clarifications_open', 'recommendations_open', 'charges_overdue']  // erscheinen schon in eigenen Zeilen/Karten
const rem_counts = computed(() => {
    const own = reminders.value.filter(r => !own_sources.includes(r.source))
    return { overdue: own.filter(r => r.state === 'overdue').length, due: own.filter(r => r.state === 'due').length }
})
const todo = computed(() => {
    const out = []
    const add = (key, n, level, icon, to, sum_text = '') => { if (n > 0) out.push({ key, n, level, icon, to, sum_text }) }
    add('overdue_steps', data.today?.overdue || (data.today?.items || []).filter(s => s.overdue_days > 0).length, 3, 'mdi-alert-circle-outline', { name: 'immo-processes', query: { tab: 'today' } })
    add('overdue_deadlines', rem_counts.value.overdue, 3, 'mdi-bell-alert-outline', { name: 'immo-reminders' })
    const dun = data.dunning?.items || []
    add('dunning', dun.filter(d => !(d.blocked || []).length).length || dun.length, 3, 'mdi-email-alert-outline', { name: 'immo-money-dunning' }, formatMoney(dun.reduce((s, d) => s + Number(d.total || d.open || 0), 0)))
    add('bank', data.inbox?.count, 2, 'mdi-bank-transfer-in', { name: 'immo-money-bank' }, String(data.inbox?.safe || 0))
    add('steps', (data.today?.items || []).length, 2, 'mdi-checkbox-marked-circle-outline', { name: 'immo-processes', query: { tab: 'today' } })
    add('due_deadlines', rem_counts.value.due, 2, 'mdi-bell-outline', { name: 'immo-reminders' })
    add('extractions', data.extractions?.total, 2, 'mdi-robot-outline', { name: 'immo-documents' })
    add('readings', reminders.value.filter(r => /reading|ablesung/i.test(r.source || '')).length, 2, 'mdi-counter', { name: 'immo-meters' })
    add('clarifications', (data.clarifications?.clarifications || []).length, 1, 'mdi-help-circle-outline', { name: 'immo-clarifications' })
    return out.sort((a, b) => b.level - a.level)
})
const steps = computed(() => (data.today?.items || []).slice().sort((a, b) => (b.overdue_days || 0) - (a.overdue_days || 0)).slice(0, 5))

// ───────── Karten ─────────
const cards = computed(() => {
    const list = []
    const m = (k) => missing.value.includes(k)
    // Zu klären
    const cl = data.clarifications?.clarifications || []
    const blocking = data.clarifications?.blocking || 0
    list.push({
        key: 'clarifications', icon: 'mdi-help-circle-outline', to: { name: 'immo-clarifications' }, level: blocking ? 3 : (cl.length ? 1 : 0), empty: !cl.length, missing: m('clarifications'),
        chips: blocking ? [{ k: 'blocking', n: blocking, color: 'error' }] : [],
        rows: cl.slice(0, 5).map(c => ({ text: c.question, icon: c.blocks_finalize ? 'mdi-lock-alert-outline' : 'mdi-help-circle-outline', color: c.blocks_finalize ? 'error' : undefined, to: { name: 'immo-clarifications' } })),
    })
    // Mieterhöhungs-Möglichkeiten
    const pot = (data.potential?.items || []).filter(x => (x.can_request_now ?? x.can_request))
    const pot_later = (data.potential?.items || []).filter(x => x.can_request && x.can_request_now === false)   // Sperrfrist läuft noch
    const pot_sum = pot.reduce((s, x) => s + Number(x.potential_amount || 0), 0)
    list.push({
        key: 'potential', icon: 'mdi-trending-up', to: { name: 'immo-rent-increases' }, level: pot.length ? 1 : 0, empty: !pot.length, missing: m('potential'),
        chips: [{ k: 'count', n: pot.length }, { k: 'potential_sum', n: pot.length, sum: formatMoney(pot_sum) }, ...(pot_later.length ? [{ k: 'possible_from', n: pot_later.length, color: 'info' }] : [])],
        rows: pot.slice(0, 4).map(x => ({ text: t('immo.dashboard.potential_row', { cur: formatMoney(x.current_rent), max: formatMoney(x.max_amount) }), aside: x.earliest_effective_from ? formatDate(x.earliest_effective_from) : '', icon: 'mdi-arrow-up-bold-outline', to: x.contract_id ? { name: 'immo-contract', params: { id: String(x.contract_id) } } : undefined })),
    })
    // Rückstände
    const oi = data.open_items
    const total_open = Number(oi?.total_open || 0)
    const old = Number(oi?.aging?.d90_plus || 0) + Number(oi?.aging?.d61_90 || 0)
    const arrears = (oi?.contracts || []).filter(c => Number(c.open ?? c.total_open ?? 0) > 0)
    list.push({
        key: 'arrears', icon: 'mdi-cash-clock', to: { name: 'immo-money-accounts' }, level: old > 0 ? 3 : (total_open > 0 ? 2 : 0), empty: !total_open, missing: m('open_items'),
        chips: [{ k: 'open_sum', n: arrears.length, sum: formatMoney(total_open), color: old > 0 ? 'error' : 'warning' }, ...(old > 0 ? [{ k: 'old_sum', n: 0, sum: formatMoney(old), color: 'error' }] : [])],
        rows: arrears.slice(0, 4).map(c => ({ text: c.party || c.contract_number || c.label || t('immo.dashboard.contract'), aside: formatMoney(c.open ?? c.total_open), icon: 'mdi-account-alert-outline', to: c.contract_id ? { name: 'immo-money-account', params: { id: String(c.contract_id) } } : undefined })),
    })
    // Zinsbindungs-Radar
    const loans = (data.radar?.loans || [])
    const urgent = loans.filter(l => l.status === 'urgent' || l.expired).length
    list.push({
        key: 'radar', icon: 'mdi-radar', to: { name: 'immo-finance' }, level: urgent ? 2 : (loans.length ? 1 : 0), empty: !loans.length, missing: m('radar'),
        chips: [{ k: 'count', n: loans.length, color: urgent ? 'warning' : undefined }],
        rows: loans.slice(0, 4).map(l => ({ text: l.title, aside: l.expired ? t('immo.dashboard.expired') : t('immo.dashboard.days_left', { n: l.days_left }), icon: 'mdi-bank-outline', color: l.status === 'urgent' ? 'warning' : undefined, to: { name: 'immo-loan', params: { id: String(l.loan_id) } } })),
    })
    // Tarif-Warnungen: rot = Handlungsbedarf (Grundversorgung, zu teuer), gelb = prüfen; Ampel und Ersparnis rechnet die Datenbank
    const tf = data.tariff
    const tf_items = (tf?.contracts || []).filter(x => ['red', 'yellow'].includes(x.ampel)).sort((a, b) => (a.ampel === b.ampel ? 0 : a.ampel === 'red' ? -1 : 1))
    const tf_red = tf_items.filter(x => x.ampel === 'red').length
    // Verträge ohne Preisangaben kann die Datenbank nicht beurteilen (Ampel grau): das darf nicht als "alles in Ordnung" erscheinen
    const tf_grey = (tf?.contracts || []).filter(x => x.ampel === 'grey').length
    list.push({
        key: 'tariff', icon: 'mdi-flash-alert-outline', to: { name: 'immo-tariff' }, level: tf_red ? 3 : (tf_items.length || tf_grey ? 2 : 0), empty: !!tf && !tf_items.length && !tf_grey, missing: m('tariff') || (loaded.value && !tf),
        chips: [...(tf_red ? [{ k: 'tariff_red', n: tf_red, color: 'error' }] : []), ...(tf_items.length - tf_red ? [{ k: 'tariff_yellow', n: tf_items.length - tf_red, color: 'warning' }] : []), ...(tf_grey ? [{ k: 'tariff_grey', n: tf_grey, color: 'warning' }] : [])],
        rows: tf_items.slice(0, 4).map(x => ({
            text: [x.supplier_name || x.tariff_name || x.title || t('immo.dashboard.tariff_row'), catLabel('media_immo', x.medium_code, '')].filter(Boolean).join(' · '),
            aside: Number(x.saving_year) > 0 ? t('immo.dashboard.tariff_saving', { saving: formatMoney(x.saving_year) }) : (x.next_notice_on ? formatDate(x.next_notice_on) : undefined),
            icon: x.ampel === 'red' ? 'mdi-alert-octagon-outline' : 'mdi-alert-outline', color: x.ampel === 'red' ? 'error' : 'warning', to: { name: 'immo-supply-contract', params: { id: String(x.contract_id) } },
        })),
    })
    // Leerstand (nur mit gewähltem Eigentümer)
    const vac = data.kpis?.kpis?.kpis?.vacancy_rate_pct ?? data.kpis?.kpis?.vacancy_rate_pct
    list.push({
        key: 'vacancy', empty_key: store.owner_id ? 'vacancy_owner' : 'vacancy', icon: 'mdi-door-open', to: { name: 'immo-objects' }, level: Number(vac) > 0 ? 1 : 0, empty: !store.owner_id || vac === null || vac === undefined || Number(vac) === 0, missing: m('kpis'),
        chips: vac ? [{ k: 'vacancy', n: 0, sum: formatPercent(vac) }] : [], rows: [],
    })
    return list.sort((a, b) => b.level - a.level)
})

async function refreshAll() {
    await Promise.all([load(), store.refreshCounters().catch(() => {}), store.loadProfitBadge(true).catch(() => {})])
}
onMounted(load)
watch(() => store.owner_id, load)
</script>

<style scoped>
.immo-dash { display: flex; flex-direction: column; gap: var(--oserp-gap-lg); }
.immo-dash__quick-grid { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); }
.immo-dash__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(min(100%, 320px), 1fr)); gap: var(--oserp-gap-lg); }
.immo-dash__counts { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs); margin-bottom: var(--oserp-gap-sm); }
.immo-dash__list, .immo-dash__todo { list-style: none; padding: 0; margin: 0; }
.immo-dash__row { display: flex; align-items: center; gap: var(--oserp-gap); padding: var(--oserp-gap-sm) var(--oserp-gap-xs); color: inherit; text-decoration: none; border-bottom: 1px solid var(--oserp-border-soft); min-height: 44px; }
.immo-dash__row:hover { background: var(--oserp-primary-faint); }
.immo-dash__row-text { flex: 1; min-width: 0; overflow-wrap: anywhere; }
.immo-dash__row-date { color: var(--oserp-text-muted); font-size: 0.85em; white-space: nowrap; }
.immo-dash__muted { color: var(--oserp-text-muted); }
.immo-dash__sub { margin: var(--oserp-gap) 0 var(--oserp-gap-xs); font-size: 1em; color: var(--oserp-text-muted); }
.immo-dash__ok { color: var(--oserp-text-muted); margin-bottom: var(--oserp-gap-sm); }
.immo-dash__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-xs); color: var(--oserp-text-muted); text-align: center; padding: var(--oserp-gap); }
.immo-dash__empty p { margin: 0; }
</style>
