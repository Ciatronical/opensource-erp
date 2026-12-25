<!-- src/features/banking/components/kasse.tse.component.vue -->
<!--
    TSE-Leiste der Kassenansicht: zeigt, ob die Kasse abgesichert ist, und führt
    zu Inbetriebnahme, Tagesabschluss, Abschlussliste mit DSFinV-K-Export und
    den Angaben zur TSE. Der Zustand selbst liegt im Composable useTse, das die
    Kassenansicht anlegt und hereinreicht — sie braucht ihn auch für die
    Kennzeichnung der Kassenbuchzeilen.
-->
<template>
    <div v-if="register && overview" class="tse-bar" :class="barClass">
        <v-icon class="tse-bar__icon" size="28">{{ barIcon }}</v-icon>
        <div class="tse-bar__text">
            <div class="tse-bar__title">{{ barTitle }}</div>
            <div class="tse-bar__sub">{{ barSub }}</div>
        </div>
        <div class="tse-bar__actions">
        <template v-if="secured">
            <v-btn color="primary" variant="flat" size="large" class="text-none" @click="openClosing">
                <v-icon start>mdi-calendar-check</v-icon>
                {{ t('KasseTse.closing.button') }}
            </v-btn>
            <v-btn variant="tonal" size="large" class="text-none" @click="openClosings">
                <v-icon start>mdi-format-list-bulleted</v-icon>
                {{ t('KasseTse.closings.button') }}
            </v-btn>
            <v-btn variant="tonal" size="large" class="text-none" @click="showDevice = true">
                <v-icon start>mdi-shield-key-outline</v-icon>
                {{ t('KasseTse.device.button') }}
            </v-btn>
        </template>
        <template v-else>
            <v-btn v-if="closingsAvailable" variant="tonal" size="large" class="text-none" @click="openClosings">
                <v-icon start>mdi-format-list-bulleted</v-icon>
                {{ t('KasseTse.closings.button') }}
            </v-btn>
            <v-btn color="primary" variant="flat" size="large" class="text-none" @click="openSetup">
                <v-icon start>mdi-shield-plus-outline</v-icon>
                {{ t('KasseTse.setup.button') }}
            </v-btn>
        </template>
        </div>
    </div>

    <!-- ── Inbetriebnahme ── -->
    <v-dialog v-model="showSetup" max-width="620" scrollable>
        <v-card rounded="lg">
            <v-card-title class="tse-dialog__head">
                <v-icon class="me-2">mdi-shield-plus-outline</v-icon>
                {{ t('KasseTse.setup.title') }}
                <v-spacer />
                <v-btn icon="mdi-close" size="x-small" variant="text" @click="showSetup = false" />
            </v-card-title>
            <v-card-text class="tse-dialog__body">
                <p class="mb-4">{{ t('KasseTse.setup.intro') }}</p>

                <div class="tse-label">{{ t('KasseTse.setup.driver') }}</div>
                <v-select
                    v-model="setup.driver"
                    :items="drivers"
                    :item-title="driverLabel"
                    item-value="name"
                    variant="outlined"
                    hide-details
                    class="mb-4"
                />
                <v-alert v-if="setupDriver && !setupDriver.certified" type="warning" variant="tonal" class="mb-4">
                    {{ t('KasseTse.setup.notCertified') }}
                </v-alert>

                <div class="tse-label">{{ t('KasseTse.setup.name') }}</div>
                <v-text-field v-model="setup.name" variant="outlined" hide-details class="mb-4" />

                <template v-for="field in setupDriver?.fields ?? []" :key="field.key">
                    <div class="tse-label">{{ field.label }}</div>
                    <v-text-field
                        v-model="setup.config[field.key]"
                        :type="field.secret ? 'password' : 'text'"
                        variant="outlined"
                        hide-details
                        class="mb-4"
                    />
                </template>

                <div class="tse-label">{{ t('KasseTse.setup.registers') }}</div>
                <v-checkbox
                    v-for="r in registers"
                    :key="r.id"
                    v-model="setup.chartIds"
                    :value="r.id"
                    :label="`${r.chart_accno} – ${r.name}`"
                    color="primary"
                    hide-details
                    density="comfortable"
                />
                <p class="tse-hint mt-3">{{ t('KasseTse.setup.legacyHint') }}</p>
            </v-card-text>
            <v-card-actions class="tse-dialog__actions">
                <v-spacer />
                <v-btn variant="text" size="large" class="text-none" @click="showSetup = false">{{ t('KasseTse.cancel') }}</v-btn>
                <v-btn
                    color="primary"
                    variant="flat"
                    size="large"
                    class="text-none"
                    :loading="busy"
                    :disabled="!setup.driver || !setup.chartIds.length"
                    @click="confirmSetup"
                >
                    <v-icon start>mdi-shield-check</v-icon>
                    {{ t('KasseTse.setup.confirm') }}
                </v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>

    <!-- ── Angaben zur TSE ── -->
    <v-dialog v-model="showDevice" max-width="680" scrollable>
        <v-card v-if="device" rounded="lg">
            <v-card-title class="tse-dialog__head">
                <v-icon class="me-2">mdi-shield-key-outline</v-icon>
                {{ t('KasseTse.device.title') }}
                <v-spacer />
                <v-btn icon="mdi-close" size="x-small" variant="text" @click="showDevice = false" />
            </v-card-title>
            <v-card-text class="tse-dialog__body">
                <v-alert v-if="!certified" type="warning" variant="tonal" class="mb-4">
                    {{ t('KasseTse.setup.notCertified') }}
                </v-alert>
                <v-alert v-if="outage" type="error" variant="tonal" class="mb-4">
                    {{ t('KasseTse.outage.since', { since: formatDateTime(outage.since) }) }}
                    <span v-if="outage.detail"> · {{ outage.detail }}</span>
                    <div class="mt-1">{{ t('KasseTse.outage.hint') }}</div>
                </v-alert>

                <dl class="tse-facts">
                    <dt>{{ t('KasseTse.device.name') }}</dt><dd>{{ device.name }}</dd>
                    <dt>{{ t('KasseTse.device.driver') }}</dt><dd>{{ driverLabel(drivers.find(d => d.name === device.driver) ?? { name: device.driver }) }}</dd>
                    <dt>{{ t('KasseTse.device.kasseId') }}</dt><dd>{{ overview.kasse_id }}</dd>
                    <dt>{{ t('KasseTse.device.serial') }}</dt><dd class="tse-mono">{{ device.serial_number }}</dd>
                    <dt>{{ t('KasseTse.device.algorithm') }}</dt><dd>{{ device.signature_algorithm }}</dd>
                    <dt>{{ t('KasseTse.device.activated') }}</dt><dd>{{ formatDateTime(device.activated_at) }}</dd>
                    <dt>{{ t('KasseTse.device.counts') }}</dt>
                    <dd>{{ t('KasseTse.device.countsText', { signed: overview.counts.signed, failed: overview.counts.failed, legacy: overview.counts.legacy }) }}</dd>
                </dl>

                <div class="tse-label mt-5">{{ t('KasseTse.device.events') }}</div>
                <v-table density="comfortable">
                    <tbody>
                        <tr v-for="e in overview.events" :key="e.id">
                            <td class="text-no-wrap">{{ formatDateTime(e.itime) }}</td>
                            <td>
                                <v-chip size="small" variant="tonal" :color="eventColor(e.event)">{{ t('KasseTse.events.' + e.event) }}</v-chip>
                            </td>
                            <td>{{ e.detail }}</td>
                            <td>{{ e.employee }}</td>
                        </tr>
                    </tbody>
                </v-table>

                <template v-if="device.driver === 'test'">
                    <div class="tse-label mt-5">{{ t('KasseTse.device.test') }}</div>
                    <v-switch
                        :model-value="device.simulate_outage"
                        :label="t('KasseTse.device.simulateOutage')"
                        color="error"
                        hide-details
                        :loading="busy"
                        @update:model-value="toggleOutage"
                    />
                    <p class="tse-hint">{{ t('KasseTse.device.simulateOutageHint') }}</p>
                </template>
            </v-card-text>
            <v-card-actions class="tse-dialog__actions">
                <v-btn color="error" variant="text" size="large" class="text-none" @click="confirmDeactivate">
                    <v-icon start>mdi-shield-off-outline</v-icon>
                    {{ t('KasseTse.device.deactivate') }}
                </v-btn>
                <v-btn variant="text" size="large" class="text-none" @click="showDevice = false; openSetup()">
                    <v-icon start>mdi-swap-horizontal</v-icon>
                    {{ t('KasseTse.device.replace') }}
                </v-btn>
                <v-spacer />
                <v-btn color="primary" variant="flat" size="large" class="text-none" @click="showDevice = false">{{ t('KasseTse.close') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>

    <!-- ── Tagesabschluss ── -->
    <v-dialog v-model="showClosing" max-width="760" scrollable>
        <v-card rounded="lg">
            <v-card-title class="tse-dialog__head">
                <v-icon class="me-2">mdi-calendar-check</v-icon>
                {{ t('KasseTse.closing.title') }}
                <v-spacer />
                <v-btn icon="mdi-close" size="x-small" variant="text" @click="showClosing = false" />
            </v-card-title>
            <v-card-text v-if="overview" class="tse-dialog__body">
                <div class="tse-tiles mb-4">
                    <div class="tse-tile">
                        <div class="tse-tile__label">{{ t('KasseTse.closing.open') }}</div>
                        <div class="tse-tile__value">{{ overview.open.count }}</div>
                    </div>
                    <div class="tse-tile">
                        <div class="tse-tile__label">{{ t('KasseTse.closing.income') }}</div>
                        <div class="tse-tile__value text-success">{{ formatCurrency(overview.open.income) }}</div>
                    </div>
                    <div class="tse-tile">
                        <div class="tse-tile__label">{{ t('KasseTse.closing.expense') }}</div>
                        <div class="tse-tile__value text-error">{{ formatCurrency(overview.open.expense) }}</div>
                    </div>
                    <div class="tse-tile tse-tile--strong">
                        <div class="tse-tile__label">{{ t('KasseTse.closing.expected') }}</div>
                        <div class="tse-tile__value">{{ formatCurrency(overview.balance) }}</div>
                    </div>
                </div>
                <v-alert v-if="overview.open.failed > 0" type="warning" variant="tonal" class="mb-4">
                    {{ t('KasseTse.closing.failedHint', { n: overview.open.failed }) }}
                </v-alert>

                <div class="tse-label">{{ t('KasseTse.closing.countTitle') }}</div>
                <p class="tse-hint mb-3">{{ t('KasseTse.closing.countHint') }}</p>
                <div class="tse-count">
                    <div v-for="c in closing.counts" :key="c.value" class="tse-count__row">
                        <span class="tse-count__value">{{ formatCurrency(c.value) }}</span>
                        <v-text-field
                            v-model.number="c.count"
                            type="number"
                            min="0"
                            variant="outlined"
                            density="compact"
                            hide-details
                            class="tse-count__field"
                            @update:model-value="closing.manual = false"
                        />
                        <span class="tse-count__sum">{{ c.count > 0 ? formatCurrency(c.value * c.count) : '' }}</span>
                    </div>
                </div>

                <v-row class="mt-3" align="center">
                    <v-col cols="12" sm="6">
                        <div class="tse-label">{{ t('KasseTse.closing.counted') }}</div>
                        <v-text-field
                            :model-value="countedInput"
                            variant="outlined"
                            hide-details
                            suffix="€"
                            class="text-right-input"
                            @update:model-value="setCounted"
                        />
                    </v-col>
                    <v-col cols="12" sm="6">
                        <div class="tse-label">{{ t('KasseTse.closing.difference') }}</div>
                        <div class="tse-difference" :class="differenceClass">
                            {{ difference === null ? '–' : (difference > 0 ? '+' : '') + formatCurrency(difference) }}
                        </div>
                    </v-col>
                </v-row>

                <div class="tse-label mt-4">{{ t('KasseTse.closing.note') }}</div>
                <v-textarea v-model="closing.note" variant="outlined" rows="2" auto-grow hide-details :placeholder="t('KasseTse.closing.notePlaceholder')" />
            </v-card-text>
            <v-card-actions class="tse-dialog__actions">
                <v-spacer />
                <v-btn variant="text" size="large" class="text-none" @click="showClosing = false">{{ t('KasseTse.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" size="large" class="text-none" :loading="busy" @click="confirmClosing">
                    <v-icon start>mdi-calendar-check</v-icon>
                    {{ t('KasseTse.closing.confirm') }}
                </v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>

    <!-- ── Abschlüsse und DSFinV-K ── -->
    <v-dialog v-model="showClosings" max-width="980" scrollable>
        <v-card rounded="lg">
            <v-card-title class="tse-dialog__head">
                <v-icon class="me-2">mdi-format-list-bulleted</v-icon>
                {{ t('KasseTse.closings.title') }}
                <v-spacer />
                <v-btn icon="mdi-close" size="x-small" variant="text" @click="showClosings = false" />
            </v-card-title>
            <v-card-text class="tse-dialog__body">
                <div class="tse-export mb-4">
                    <div class="tse-export__text">
                        <div class="tse-label mb-1">{{ t('KasseTse.export.title') }}</div>
                        <div class="tse-hint">{{ t('KasseTse.export.hint') }}</div>
                    </div>
                    <v-text-field v-model="exportRange.from" type="date" :label="t('KasseTse.export.from')" variant="outlined" density="comfortable" hide-details class="tse-export__date" />
                    <v-text-field v-model="exportRange.to" type="date" :label="t('KasseTse.export.to')" variant="outlined" density="comfortable" hide-details class="tse-export__date" />
                    <v-btn color="primary" variant="flat" size="large" class="text-none" :loading="busy" :disabled="!closings.length" @click="runExport">
                        <v-icon start>mdi-folder-zip-outline</v-icon>
                        {{ t('KasseTse.export.button') }}
                    </v-btn>
                </div>

                <v-table density="comfortable">
                    <thead>
                        <tr>
                            <th class="text-end">{{ t('KasseTse.closings.number') }}</th>
                            <th>{{ t('KasseTse.closings.closedAt') }}</th>
                            <th class="text-end">{{ t('KasseTse.closings.count') }}</th>
                            <th class="text-end">{{ t('KasseTse.closing.income') }}</th>
                            <th class="text-end">{{ t('KasseTse.closing.expense') }}</th>
                            <th class="text-end">{{ t('KasseTse.closing.expected') }}</th>
                            <th class="text-end">{{ t('KasseTse.closing.counted') }}</th>
                            <th class="text-end">{{ t('KasseTse.closing.difference') }}</th>
                            <th />
                        </tr>
                    </thead>
                    <tbody>
                        <tr v-for="z in closings" :key="z.id">
                            <td class="text-end font-weight-medium">{{ z.z_nr }}</td>
                            <td class="text-no-wrap">
                                {{ formatDateTime(z.closed_at) }}
                                <div v-if="z.employee" class="tse-hint">{{ z.employee }}</div>
                            </td>
                            <td class="text-end">
                                {{ z.count }}
                                <v-icon v-if="z.failed > 0" color="warning" size="small" :title="t('KasseTse.closing.failedHint', { n: z.failed })">mdi-alert</v-icon>
                            </td>
                            <td class="text-end">{{ formatNumber(z.income) }}</td>
                            <td class="text-end">{{ formatNumber(z.expense) }}</td>
                            <td class="text-end">{{ formatNumber(z.expected_balance) }}</td>
                            <td class="text-end">{{ z.counted_balance === null ? '–' : formatNumber(z.counted_balance) }}</td>
                            <td class="text-end" :class="Math.abs(z.difference ?? 0) >= 0.005 ? 'text-error font-weight-medium' : ''">
                                {{ z.difference === null ? '–' : formatNumber(z.difference) }}
                            </td>
                            <td class="text-end">
                                <v-btn icon="mdi-printer-outline" variant="text" color="primary" :title="t('KasseTse.closings.print')" @click="tse.openClosingPdf(z.id)" />
                            </td>
                        </tr>
                        <tr v-if="!closings.length">
                            <td colspan="9" class="text-center pa-6">{{ t('KasseTse.closings.empty') }}</td>
                        </tr>
                    </tbody>
                </v-table>
            </v-card-text>
            <v-card-actions class="tse-dialog__actions">
                <v-spacer />
                <v-btn color="primary" variant="flat" size="large" class="text-none" @click="showClosings = false">{{ t('KasseTse.close') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { ref, reactive, computed } from 'vue'
import { useI18n } from 'vue-i18n'
import Swal from 'sweetalert2'
import * as alerts from '@/core/utils/alerts.js'

const props = defineProps({
    tse:       { type: Object, required: true },   // Ergebnis von useTse()
    register:  { type: Object, default: null },    // gewählte Kasse
    registers: { type: Array,  default: () => [] },
})
const emit = defineEmits(['changed'])

const { t, te } = useI18n()
const { overview, closings, busy, secured, device, outage, drivers, certified } = props.tse

// Stückelung des Euro für das Zählprotokoll
const EURO_DENOMINATIONS = [500, 200, 100, 50, 20, 10, 5, 2, 1, 0.5, 0.2, 0.1, 0.05, 0.02, 0.01]

const showSetup    = ref(false)
const showDevice   = ref(false)
const showClosing  = ref(false)
const showClosings = ref(false)

const setup = reactive({ driver: null, name: '', chartIds: [], config: {} })
const closing = reactive({ counts: [], counted: null, manual: false, note: '' })
const exportRange = reactive({ from: null, to: null })

const setupDriver = computed(() => drivers.value.find(d => d.name === setup.driver) ?? null)
const closingsAvailable = computed(() => (overview.value?.last_closing ?? null) !== null)

// ── Leiste ───────────────────────────────────────────────────────────────────

const barClass = computed(() => {
    if (!secured.value) return 'tse-bar--off'
    if (outage.value) return 'tse-bar--outage'
    return certified.value ? 'tse-bar--ok' : 'tse-bar--test'
})
const barIcon = computed(() => {
    if (!secured.value) return 'mdi-shield-off-outline'
    if (outage.value) return 'mdi-shield-alert'
    return 'mdi-shield-check'
})
const barTitle = computed(() => {
    if (!secured.value) return t('KasseTse.bar.off')
    if (outage.value) return t('KasseTse.bar.outage', { since: formatDateTime(outage.value.since) })
    return certified.value ? t('KasseTse.bar.ok') : t('KasseTse.bar.test')
})
const barSub = computed(() => {
    if (!secured.value) return t('KasseTse.bar.offHint')
    const open = overview.value.open
    const last = overview.value.last_closing
    const parts = [t('KasseTse.bar.open', { n: open.count })]
    parts.push(last
        ? t('KasseTse.bar.lastClosing', { nr: last.z_nr, at: formatDateTime(last.closed_at) })
        : t('KasseTse.bar.noClosing'))
    if (outage.value) parts.unshift(t('KasseTse.bar.outageHint'))
    return parts.join(' · ')
})

// ── Inbetriebnahme und Angaben zur TSE ───────────────────────────────────────

/** Bezeichnung eines Treibers: übersetzt, sonst die des Treibers selbst */
function driverLabel(driver) {
    const key = 'KasseTse.drivers.' + driver.name
    return te(key) ? t(key) : (driver.label ?? driver.name)
}

function openSetup() {
    setup.driver   = drivers.value[0]?.name ?? null
    setup.name     = ''
    setup.config   = {}
    // Vorauswahl: bereits abgesicherte Kassen, sonst die gewählte
    const securedIds = overview.value?.registers ?? []
    setup.chartIds = securedIds.length ? [...securedIds] : (props.register ? [props.register.id] : [])
    showSetup.value = true
}

async function confirmSetup() {
    const res = await props.tse.activate(setup.driver, setup.name, setup.chartIds, setup.config)
    if (!res.success) { alerts.error(errorText(res)); return }
    showSetup.value = false
    alerts.success(t('KasseTse.setup.done'))
    emit('changed')
}

async function confirmDeactivate() {
    const result = await Swal.fire({
        title: t('KasseTse.device.deactivateTitle'), text: t('KasseTse.device.deactivateText'), icon: 'warning',
        showCancelButton: true, confirmButtonColor: '#d33',
        confirmButtonText: t('KasseTse.device.deactivate'), cancelButtonText: t('KasseTse.cancel'),
    })
    if (!result.isConfirmed) return
    const res = await props.tse.deactivate()
    if (!res.success) { alerts.error(errorText(res)); return }
    showDevice.value = false
    emit('changed')
}

async function toggleOutage(enabled) {
    const res = await props.tse.simulateOutage(!!enabled)
    if (!res.success) alerts.error(errorText(res))
    emit('changed')
}

// ── Tagesabschluss ───────────────────────────────────────────────────────────

const countedFromCounts = computed(() =>
    Math.round(closing.counts.reduce((sum, c) => sum + c.value * (Number(c.count) || 0), 0) * 100) / 100)
const hasCounts = computed(() => closing.counts.some(c => Number(c.count) > 0))

// Gezählter Bestand: aus dem Zählprotokoll, solange nichts von Hand eingetragen ist
const counted = computed(() => {
    if (closing.manual) return closing.counted
    return hasCounts.value ? countedFromCounts.value : null
})
const countedInput = computed(() => counted.value === null ? '' : formatNumber(counted.value))
const difference = computed(() =>
    counted.value === null ? null : Math.round((counted.value - Number(overview.value?.balance ?? 0)) * 100) / 100)
const differenceClass = computed(() => {
    if (difference.value === null) return ''
    return Math.abs(difference.value) < 0.005 ? 'tse-difference--ok' : 'tse-difference--off'
})

/** Eingabe des gezählten Bestands (deutsches Zahlenformat) übernehmen */
function setCounted(text) {
    const cleaned = String(text ?? '').replace(/\./g, '').replace(',', '.').trim()
    closing.manual  = cleaned !== ''
    closing.counted = cleaned === '' || isNaN(Number(cleaned)) ? null : Math.round(Number(cleaned) * 100) / 100
}

function openClosing() {
    closing.counts  = EURO_DENOMINATIONS.map(value => ({ value, count: null }))
    closing.counted = null
    closing.manual  = false
    closing.note    = ''
    showClosing.value = true
}

async function confirmClosing() {
    const counts = closing.counts.filter(c => Number(c.count) > 0).map(c => ({ value: c.value, count: Number(c.count) }))
    const res = await props.tse.closeDay(props.register.id, counted.value, counts, closing.note)
    if (!res.success || !res.payload?.closing) { alerts.error(errorText(res)); return }
    showClosing.value = false
    alerts.success(t('KasseTse.closing.done', { nr: res.payload.closing.z_nr }))
    emit('changed')
    props.tse.openClosingPdf(res.payload.closing.id)
}

// ── Abschlüsse und DSFinV-K ──────────────────────────────────────────────────

async function openClosings() {
    await props.tse.loadClosings(props.register.id)
    showClosings.value = true
}

async function runExport() {
    const res = await props.tse.exportDsfinvk(props.register.id, exportRange.from || null, exportRange.to || null)
    if (!res.success) alerts.error(res.text === 'NO_CLOSINGS' ? t('KasseTse.export.none') : errorText(res))
}

// ── Darstellung ──────────────────────────────────────────────────────────────

/** Lesbare Fehlermeldung: steht im payload, text ist nur der Fehlercode */
function errorText(res) {
    if (typeof res?.payload === 'string' && res.payload !== '') return res.payload
    return res?.text || t('KasseTse.error')
}

function eventColor(event) {
    if (event === 'ausfall_beginn') return 'error'
    if (event === 'ausfall_ende' || event === 'aktiviert') return 'success'
    return undefined
}

function formatCurrency(v) { return new Intl.NumberFormat('de-DE', { style: 'currency', currency: 'EUR' }).format(Number(v) || 0) }
function formatNumber(v)   { return new Intl.NumberFormat('de-DE', { minimumFractionDigits: 2, maximumFractionDigits: 2 }).format(Number(v) || 0) }
function formatDateTime(d) {
    return d ? new Date(d).toLocaleString('de-DE', { dateStyle: 'short', timeStyle: 'short' }) : '–'
}
</script>

<style scoped>
.tse-bar {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap) var(--oserp-gap-lg);
    margin-bottom: var(--oserp-gap-lg);
    border-radius: var(--oserp-radius);
    border: 1px solid var(--oserp-border);
    border-left-width: 6px;
    background: var(--oserp-surface);
}
.tse-bar--ok     { border-left-color: rgb(var(--v-theme-success)); }
.tse-bar--test   { border-left-color: rgb(var(--v-theme-warning)); }
.tse-bar--outage { border-left-color: rgb(var(--v-theme-error)); background: color-mix(in srgb, rgb(var(--v-theme-error)) 7%, var(--oserp-surface)); }
.tse-bar--off    { border-left-color: var(--oserp-primary); background: var(--oserp-primary-faint); }
.tse-bar--ok .tse-bar__icon     { color: rgb(var(--v-theme-success)); }
.tse-bar--test .tse-bar__icon   { color: rgb(var(--v-theme-warning)); }
.tse-bar--outage .tse-bar__icon { color: rgb(var(--v-theme-error)); }
.tse-bar--off .tse-bar__icon    { color: var(--oserp-primary); }
.tse-bar__icon  { flex: 0 0 auto; }
.tse-bar__text  { flex: 1 1 auto; min-width: 0; }
.tse-bar__title { font-size: 1.05rem; font-weight: 600; }
.tse-bar__sub   { font-size: 0.9rem; }
.tse-bar__actions { flex: 0 0 auto; display: flex; flex-wrap: wrap; gap: var(--oserp-gap-sm); }
/* Schmale Fenster: Knöpfe unter den Text */
@media (max-width: 900px) {
    .tse-bar { flex-wrap: wrap; }
    .tse-bar__text { flex-basis: calc(100% - 28px - var(--oserp-gap)); }
    .tse-bar__actions { flex-basis: 100%; }
}

.tse-dialog__head {
    display: flex;
    align-items: center;
    background: var(--oserp-primary);
    color: var(--oserp-on-primary);
    padding: var(--oserp-gap) var(--oserp-gap-lg);
}
.tse-dialog__body    { padding: var(--oserp-gap-xl) !important; font-size: 1rem; }
.tse-dialog__actions { padding: var(--oserp-gap) var(--oserp-gap-lg); border-top: 1px solid var(--oserp-border-soft); }

.tse-label { color: var(--oserp-primary); font-weight: 600; font-size: 0.9rem; margin-bottom: var(--oserp-gap-xs); }
.tse-hint  { font-size: 0.875rem; }
.tse-mono  { font-family: monospace; word-break: break-all; }

.tse-facts { display: grid; grid-template-columns: max-content 1fr; gap: var(--oserp-gap-sm) var(--oserp-gap-lg); margin: 0; }
.tse-facts dt { color: var(--oserp-primary); font-weight: 600; }
.tse-facts dd { margin: 0; }

.tse-tiles { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: var(--oserp-gap); }
.tse-tile {
    padding: var(--oserp-gap) var(--oserp-gap-lg);
    border-radius: var(--oserp-radius);
    background: var(--oserp-primary-faint);
}
.tse-tile--strong { background: var(--oserp-primary-soft); }
.tse-tile__label  { font-size: 0.875rem; color: var(--oserp-primary); font-weight: 600; }
.tse-tile__value  { font-size: 1.35rem; font-weight: 600; }

.tse-count {
    display: grid;
    /* Spaltenweise füllen: links die großen Werte, rechts das Kleingeld */
    grid-template-rows: repeat(8, auto);
    grid-auto-flow: column;
    grid-auto-columns: minmax(0, 1fr);
    gap: var(--oserp-gap-sm) var(--oserp-gap-xl);
}
@media (max-width: 600px) {
    .tse-count { grid-template-rows: none; grid-auto-flow: row; }
}
.tse-count__row   { display: grid; grid-template-columns: 80px 100px 1fr; align-items: center; gap: var(--oserp-gap-sm); }
.tse-count__value { text-align: right; font-weight: 500; }
.tse-count__sum   { text-align: right; }

.tse-difference { font-size: 1.5rem; font-weight: 600; }
.tse-difference--ok  { color: rgb(var(--v-theme-success)); }
.tse-difference--off { color: rgb(var(--v-theme-error)); }

.tse-export {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap-lg);
    border-radius: var(--oserp-radius);
    background: var(--oserp-primary-faint);
}
.tse-export__text { flex: 1 1 260px; }
.tse-export__date { flex: 0 0 170px; }

.text-right-input :deep(input) { text-align: right; }
</style>
