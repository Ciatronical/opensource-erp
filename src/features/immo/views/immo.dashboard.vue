<!-- src/features/immo/views/immo.dashboard.vue -->
<!--
    „Heute“: oben genau eine Sache „Als Nächstes“ mit einem Knopf dorthin, darunter kurz „Danach“; die Reihenfolge legt die Datenbank fest
    (immo_api_visual_next). Darunter nur die Karten, in denen etwas ansteht. Alle Daten kommen in EINEM immoBatch-Aufruf
    (components/dashboard/useDashboard.js); jede Karte ist robust gegen eine noch fehlende Fachfunktion.
-->
<template>
    <div class="immo-dash">
        <page-header :title="t('immo.dashboard.title')" :subtitle="t('immo.dashboard.subtitle')">
            <template #actions>
                <v-btn variant="text" size="small" prepend-icon="mdi-refresh" :loading="loading" @click="refreshAll">{{ t('immo.refresh') }}</v-btn>
            </template>
        </page-header>

        <v-alert v-if="error" type="error" variant="tonal" class="immo-dash__alert">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <v-progress-linear v-if="loading && !loaded" indeterminate />

        <!-- Als Nächstes: genau eine Sache, groß, mit einem Knopf dorthin. Die Reihenfolge legt die Datenbank fest (immo_api_visual_next). -->
        <section v-if="next" class="immo-dash__next" :class="`immo-dash__next--l${next.level}`" data-immo-card="next">
            <v-icon :icon="meta(next).icon" class="immo-dash__next-icon" />
            <div class="immo-dash__next-body">
                <p class="immo-dash__next-label">{{ t('immo.dashboard.next_title') }}</p>
                <h2 class="immo-dash__next-title">{{ title(next) }}</h2>
                <p v-if="next.detail" class="immo-dash__next-detail">{{ t(next.n > 1 ? 'immo.dashboard.next_first' : 'immo.dashboard.next_one', { detail: next.detail }) }}</p>
                <p v-else-if="next.key === 'bank' && next.safe" class="immo-dash__next-detail">{{ t('immo.dashboard.next_bank_safe', { n: next.safe }, next.safe) }}</p>
            </div>
            <v-btn :to="meta(next).to" color="primary" variant="flat" size="x-large" append-icon="mdi-arrow-right" class="immo-dash__next-btn" data-immo-next="go">{{ t(`immo.dashboard.next_go_${meta(next).go}`) }}</v-btn>
        </section>
        <section v-else-if="loaded && !error && !missing.includes('next')" class="immo-dash__next immo-dash__next--done" data-immo-card="next">
            <v-icon icon="mdi-check-circle" class="immo-dash__next-icon" />
            <div class="immo-dash__next-body">
                <h2 class="immo-dash__next-title">{{ t('immo.dashboard.next_done_title') }}</h2>
                <p class="immo-dash__next-detail">{{ t('immo.dashboard.next_done_text') }}</p>
            </div>
        </section>

        <section-card v-if="then.length" :title="t('immo.dashboard.next_then')" icon="mdi-format-list-checks" data-immo-card="then">
            <ul class="immo-dash__todo">
                <li v-for="x in then" :key="x.key">
                    <router-link :to="meta(x).to" class="immo-dash__row immo-dash__row--then">
                        <v-icon :icon="meta(x).icon" :color="x.level >= 3 ? 'error' : (x.level === 2 ? 'warning' : 'primary')" />
                        <span class="immo-dash__row-text">{{ title(x) }}</span>
                        <v-icon icon="mdi-chevron-right" class="immo-dash__muted" />
                    </router-link>
                </li>
            </ul>
        </section-card>

        <div class="immo-dash__grid">
            <section-card v-for="c in cards.filter(x => !x.empty && !x.missing && x.key !== 'tariff')" :key="c.key" :title="t(`immo.dashboard.card_${c.key}`)" :icon="c.icon" :data-immo-card="c.key" :class="`immo-dash__card immo-dash__card--l${c.level}`">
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

// ───────── Als Nächstes: die Liste kommt fertig geordnet aus der Datenbank; hier stehen nur Symbol und Ziel je Art ─────────
const next_meta = {
    overdue_deadlines: { icon: 'mdi-bell-alert-outline', go: 'deadlines', to: { name: 'immo-reminders' } },
    due_deadlines: { icon: 'mdi-bell-outline', go: 'deadlines', to: { name: 'immo-reminders' } },
    overdue_steps: { icon: 'mdi-alert-circle-outline', go: 'steps', to: { name: 'immo-processes', query: { tab: 'today' } } },
    steps: { icon: 'mdi-checkbox-marked-circle-outline', go: 'steps', to: { name: 'immo-processes', query: { tab: 'today' } } },
    dunning: { icon: 'mdi-email-alert-outline', go: 'dunning', to: { name: 'immo-money-dunning' } },
    bank: { icon: 'mdi-bank-transfer-in', go: 'bank', to: { name: 'immo-money-bank' } },
    extractions: { icon: 'mdi-file-check-outline', go: 'extractions', to: { name: 'immo-documents' } },
    readings: { icon: 'mdi-counter', go: 'readings', to: { name: 'immo-meters' } },
    clarifications_blocking: { icon: 'mdi-help-circle-outline', go: 'clarifications', to: { name: 'immo-clarifications' } },
    clarifications: { icon: 'mdi-help-circle-outline', go: 'clarifications', to: { name: 'immo-clarifications' } },
}
const meta = (x) => next_meta[x.key]
const title = (x) => t(`immo.dashboard.next_t_${x.key}`, { n: x.n, sum: x.sum != null ? formatMoney(x.sum) : '' }, Number(x.n))
const todo = computed(() => (data.next?.items || []).filter(x => next_meta[x.key] && has(next_meta[x.key].to.name)))
const next = computed(() => todo.value[0] || null)
const then = computed(() => todo.value.slice(1, 5))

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
.immo-dash__row--then { min-height: 52px; font-size: 1.05rem; font-weight: 600; }
.immo-dash__next { display: flex; align-items: center; flex-wrap: wrap; gap: var(--oserp-gap-lg); padding: var(--oserp-gap-xl, 28px); border-radius: var(--oserp-radius-lg, 16px); background: var(--oserp-primary-soft); border-left: 8px solid var(--oserp-primary); }
.immo-dash__next--l3 { border-left-color: rgb(var(--v-theme-error)); }
.immo-dash__next--l2 { border-left-color: rgb(var(--v-theme-warning)); }
.immo-dash__next--done { border-left-color: rgb(var(--v-theme-success)); }
.immo-dash__next-icon { font-size: 56px; color: var(--oserp-primary-strong); }
.immo-dash__next--l3 .immo-dash__next-icon { color: rgb(var(--v-theme-error)); }
.immo-dash__next--done .immo-dash__next-icon { color: rgb(var(--v-theme-success)); }
.immo-dash__next-body { flex: 1 1 320px; min-width: 0; }
.immo-dash__next-label { margin: 0; font-weight: 700; letter-spacing: 0.04em; text-transform: uppercase; font-size: 0.85rem; color: var(--oserp-primary-strong); }
.immo-dash__next-title { margin: var(--oserp-gap-xs) 0; font-size: 1.6rem; line-height: 1.25; font-weight: 700; }
.immo-dash__next-detail { margin: 0; font-size: 1.05rem; overflow-wrap: anywhere; }
.immo-dash__next-btn { flex: 0 0 auto; }
.immo-dash__row-text { flex: 1; min-width: 0; overflow-wrap: anywhere; }
.immo-dash__row-date { color: var(--oserp-text-muted); font-size: 0.85em; white-space: nowrap; }
.immo-dash__muted { color: var(--oserp-text-muted); }
.immo-dash__sub { margin: var(--oserp-gap) 0 var(--oserp-gap-xs); font-size: 1em; color: var(--oserp-text-muted); }
.immo-dash__ok { color: var(--oserp-text-muted); margin-bottom: var(--oserp-gap-sm); }
.immo-dash__empty { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-xs); color: var(--oserp-text-muted); text-align: center; padding: var(--oserp-gap); }
.immo-dash__empty p { margin: 0; }
</style>
