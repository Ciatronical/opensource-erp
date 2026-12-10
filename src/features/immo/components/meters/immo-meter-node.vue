<!-- src/features/immo/components/meters/immo-meter-node.vue -->
<!--
    Ein Knoten des Zählerbilds: Karte der Messstelle (Sparte, Zuordnung, Seriennummer, letzter Stand, Verbrauch im Zeitraum,
    Warnsymbole, Rechenweg) und darunter die Kinder. Rekursiv.

    Props: node (Knoten aus getMeterTree), findings (Map Messstelle -> offene Befunde), units (Map Einheit -> Name), to (Stichtag/Zeitraumende)
    Events: read(point), edit(point), swap(point), add_submeter(point)
-->
<template>
    <li class="m-item">
        <article class="m-card" :class="{ 'm-card--virtual': is_virtual, 'm-card--rest': node.as_rest }" :aria-label="point.name">
            <header class="m-card__head">
                <v-icon :icon="is_virtual ? 'mdi-calculator-variant-outline' : mediumIcon(point.medium_code)" size="small" />
                <router-link :to="{ name: 'immo-meter-point', params: { id: String(point.id) } }" class="m-card__name">{{ point.name }}</router-link>
                <v-chip v-if="sign_text" size="x-small" variant="tonal" :color="sign_text.startsWith('−') ? 'warning' : 'success'" :title="t('immo.meters.node.term_hint')">{{ sign_text }}</v-chip>
                <v-spacer />
                <v-menu v-if="has_menu">
                    <template #activator="{ props: act }">
                        <v-btn v-bind="act" icon="mdi-dots-vertical" size="x-small" variant="text" :aria-label="t('immo.meters.node.actions')" />
                    </template>
                    <v-list density="compact">
                        <v-list-item v-if="!is_virtual && store.can('reading.write')" prepend-icon="mdi-pencil-plus-outline" :title="t('immo.meters.node.read')" @click="emit('read', point)" />
                        <v-list-item v-if="store.can('meter.write')" prepend-icon="mdi-pencil-outline" :title="t('immo.meters.node.edit')" @click="emit('edit', point)" />
                        <v-list-item v-if="!is_virtual && store.can('meter.write')" prepend-icon="mdi-swap-horizontal" :title="t('immo.meters.node.swap')" @click="emit('swap', point)" />
                        <v-list-item v-if="is_virtual && store.can('meter.write')" prepend-icon="mdi-plus-circle-outline" :title="t('immo.meters.node.add_submeter')" @click="emit('add_submeter', point)" />
                    </v-list>
                </v-menu>
            </header>

            <p class="m-card__sub">
                <span>{{ node.as_rest ? t('immo.meters.node.rest') : is_virtual ? t('immo.meters.node.virtual') : catLabel('media_immo', point.medium_code, point.medium_code) }}</span>
                <span v-if="unit_name"> · {{ unit_name }}</span>
                <span v-if="node.device?.serial_no"> · {{ t('immo.meters.node.serial', { no: node.device.serial_no }) }}</span>
                <span v-if="point.location_text"> · {{ point.location_text }}</span>
            </p>

            <dl class="m-card__facts">
                <template v-if="!is_virtual">
                    <dt>{{ t('immo.meters.node.last_reading') }}</dt>
                    <dd v-if="node.last_reading">{{ formatNumber(node.last_reading.value, 4) }} {{ unitSymbol(node.last_reading.unit || point.unit_code) }} <span class="m-card__muted">({{ formatDate(node.last_reading.date) }})</span></dd>
                    <dd v-else class="m-card__muted">{{ t('immo.meters.node.no_reading') }}</dd>
                </template>
                <dt>{{ t('immo.meters.node.consumption') }}</dt>
                <dd v-if="consumption && consumption.quantity !== null && consumption.quantity !== undefined">
                    <strong>{{ formatNumber(consumption.quantity, 3) }} {{ unitSymbol(consumption.unit || point.unit_code) }}</strong>
                    <v-chip v-if="consumption.is_estimated" size="x-small" variant="tonal" color="warning" class="ml-1">{{ t('immo.meters.node.estimated') }}</v-chip>
                </dd>
                <dd v-else class="m-card__muted">{{ t('immo.meters.node.no_consumption') }}</dd>
            </dl>

            <div v-if="flags.length" class="m-card__flags">
                <v-chip v-for="f in flags" :key="f.key" size="x-small" variant="tonal" :color="f.color" :prepend-icon="f.icon" :title="f.title">{{ f.text }}</v-chip>
            </div>

            <details v-if="consumption?.terms?.length || node.rest_terms?.length" class="m-card__calc">
                <summary>{{ t('immo.meters.node.calc') }}</summary>
                <ol class="m-card__terms">
                    <li v-for="(term, i) in calc_terms" :key="i">
                        <span>{{ term.sign }} {{ term.name }}</span>
                        <span class="m-card__num">{{ term.quantity === null ? '–' : formatNumber(term.quantity, 3) }}</span>
                    </li>
                    <li class="m-card__sum"><span>{{ t('immo.meters.node.result') }}</span><span class="m-card__num">{{ consumption && consumption.quantity !== null ? formatNumber(consumption.quantity, 3) : '–' }} {{ unitSymbol(consumption?.unit || point.unit_code) }}</span></li>
                </ol>
                <p v-if="consumption?.basis" class="m-card__muted">{{ t('immo.meters.node.basis', { basis: basis_text(consumption.basis) }) }}</p>
            </details>
        </article>

        <ul v-if="node.children?.length" class="m-children">
            <immo-meter-node
                v-for="child in node.children"
                :key="child.point.id + ':' + (child.as_rest ? 'r' : 'n')"
                :node="child"
                :findings="findings"
                :units="units"
                :to="to"
                :names="names"
                @read="emit('read', $event)"
                @edit="emit('edit', $event)"
                @swap="emit('swap', $event)"
                @add_submeter="emit('add_submeter', $event)"
            />
        </ul>
    </li>
</template>

<script setup>
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatNumber } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import { calibrationState, findingText, mediumIcon, unitSymbol, SEVERITY } from './useMeters.js'

const props = defineProps({
    node: { type: Object, required: true },
    findings: { type: Object, default: () => ({}) },
    units: { type: Object, default: () => ({}) },
    names: { type: Object, default: () => ({}) },
    to: { type: String, default: '' },
})
const emit = defineEmits(['read', 'edit', 'swap', 'add_submeter'])
const { t, te } = useI18n()
const store = immoStore()
const basis_text = (b) => (te(`immo.meters.basis.${b}`) ? t(`immo.meters.basis.${b}`) : b)

const point = computed(() => props.node.point)
const is_virtual = computed(() => point.value.point_kind_code === 'virtual')
const consumption = computed(() => props.node.consumption)
const has_menu = computed(() => store.can('meter.write') || store.can('reading.write'))
const unit_name = computed(() => (point.value.unit_id ? props.units[point.value.unit_id] : ''))

const sign_text = computed(() => {
    const c = Number(props.node.shown_coefficient ?? props.node.coefficient)
    if (props.node.as_rest || !Number.isFinite(c) || c === 1) return ''
    const factor = Math.abs(c) === 1 ? '' : formatNumber(Math.abs(c), 4) + ' × '
    return c < 0 ? `− ${factor}${t('immo.meters.node.term_sub')}`.trim() : `+ ${factor}`.trim()
})

/** Posten der Rechnung: aus den Termen der Verbrauchsberechnung, Namen aus dem Baum */
const calc_terms = computed(() => {
    const terms = consumption.value?.terms || []
    const rows = terms.length ? terms : (props.node.rest_terms || []).map(k => ({ child_point_id: k.point.id, coefficient: k.coefficient, quantity: k.consumption?.quantity ?? null }))
    return rows.map(r => {
        const c = Number(r.coefficient)
        return { sign: c < 0 ? '−' : '+', name: props.names[r.child_point_id] || ('#' + r.child_point_id), quantity: r.quantity === undefined ? null : r.quantity }
    })
})

/** Warnsymbole: Befunde der Berechnung, offene Plausibilitätsbefunde, Eichfrist, fehlende Ablesung */
const flags = computed(() => {
    const out = []
    for (const code of consumption.value?.findings || []) out.push({ key: 'f:' + code, text: findingText(code), icon: SEVERITY.warning.icon, color: 'warning', title: code })
    const open = props.findings[point.value.id]
    if (open?.length) {
        const worst = open.some(f => f.severity_code === 'blocking') ? 'blocking' : open.some(f => f.severity_code === 'warning') ? 'warning' : 'info'
        out.push({ key: 'plaus', text: t('immo.meters.node.open_findings', { n: open.length }), icon: SEVERITY[worst].icon, color: SEVERITY[worst].color, title: open[0].message })
    }
    if (!is_virtual.value && props.node.device) {
        const c = calibrationState(props.node.device, props.to ? new Date(props.to + 'T00:00:00') : new Date())
        if (c.state === 'expired') out.push({ key: 'cal', text: t('immo.meters.node.cal_expired', { date: formatDate(c.until) }), icon: 'mdi-calendar-alert', color: 'error', title: '' })
        else if (c.state === 'soon') out.push({ key: 'cal', text: t('immo.meters.node.cal_soon', { date: formatDate(c.until) }), icon: 'mdi-calendar-clock', color: 'warning', title: '' })
    }
    if (!is_virtual.value && !props.node.last_reading) out.push({ key: 'noread', text: t('immo.meters.node.no_reading'), icon: 'mdi-pencil-off-outline', color: 'warning', title: '' })
    return out
})
</script>

<style scoped>
.m-item { position: relative; list-style: none; padding: var(--oserp-gap-lg) var(--oserp-gap-sm) 0; display: flex; flex-direction: column; align-items: center; }
.m-item::before, .m-item::after { content: ''; position: absolute; top: 0; right: 50%; width: 50%; height: var(--oserp-gap-lg); border-top: 1px solid var(--oserp-border); }
.m-item::after { right: auto; left: 50%; border-left: 1px solid var(--oserp-border); }
.m-item:only-child::before, .m-item:only-child::after { display: none; }
.m-item:only-child { padding-top: 0; }
.m-item:first-child::before, .m-item:last-child::after { border: 0 none; }
.m-item:last-child::before { border-right: 1px solid var(--oserp-border); border-radius: 0 var(--oserp-radius-sm) 0 0; }
.m-item:first-child::after { border-radius: var(--oserp-radius-sm) 0 0 0; }
.m-card { width: 17rem; max-width: 100%; background: var(--oserp-surface); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); padding: var(--oserp-gap-sm) var(--oserp-gap); text-align: left; position: relative; z-index: 1; }
.m-card--virtual { background: var(--oserp-surface-soft); border-style: dashed; }
.m-card__head { display: flex; align-items: center; gap: var(--oserp-gap-xs); }
.m-card__name { font-weight: var(--oserp-section-title-weight); color: inherit; text-decoration: none; overflow-wrap: anywhere; }
.m-card__name:hover, .m-card__name:focus-visible { text-decoration: underline; }
.m-card__sub { margin: var(--oserp-gap-xs) 0; color: var(--oserp-text-muted); font-size: 0.85rem; overflow-wrap: anywhere; }
.m-card__facts { display: grid; grid-template-columns: auto 1fr; gap: var(--oserp-gap-xs) var(--oserp-gap-sm); margin: var(--oserp-gap-xs) 0; font-size: 0.9rem; }
.m-card__facts dt { color: var(--oserp-text-muted); }
.m-card__facts dd { margin: 0; text-align: right; }
.m-card__muted { color: var(--oserp-text-muted); }
.m-card__flags { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs); margin-top: var(--oserp-gap-xs); }
.m-card__calc { margin-top: var(--oserp-gap-xs); font-size: 0.85rem; }
.m-card__calc summary { cursor: pointer; color: var(--oserp-primary); }
.m-card__terms { list-style: none; margin: var(--oserp-gap-xs) 0 0; padding: 0; }
.m-card__terms li { display: flex; justify-content: space-between; gap: var(--oserp-gap-sm); padding: 2px 0; }
.m-card__sum { border-top: 1px solid var(--oserp-border); font-weight: var(--oserp-section-title-weight); }
.m-card__num { font-variant-numeric: tabular-nums; }
.m-children { display: flex; justify-content: center; margin: 0; padding: var(--oserp-gap-lg) 0 0; list-style: none; position: relative; }
.m-children::before { content: ''; position: absolute; top: 0; left: 50%; height: var(--oserp-gap-lg); border-left: 1px solid var(--oserp-border); }
@media (max-width: 760px) {
    .m-item { align-items: stretch; padding: var(--oserp-gap) 0 0 var(--oserp-gap-lg); }
    .m-item::before { display: none; }
    .m-item::after { left: 0; right: auto; top: 0; width: var(--oserp-gap-lg); height: 100%; border-top: 0; border-left: 1px solid var(--oserp-border); border-radius: 0; }
    .m-item:only-child { padding-top: var(--oserp-gap); }
    .m-item:only-child::after { display: block; }
    .m-item:first-child::after, .m-item:last-child::after { border-left: 1px solid var(--oserp-border); }
    .m-item:last-child::after { height: calc(var(--oserp-gap) + 1.2rem); border-bottom: 1px solid var(--oserp-border); border-radius: 0 0 0 var(--oserp-radius-sm); }
    .m-card { width: 100%; }
    .m-children { flex-direction: column; padding: 0 0 0 var(--oserp-gap-xl); }
    .m-children::before { display: none; }
}
</style>
