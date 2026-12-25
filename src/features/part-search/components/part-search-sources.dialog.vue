<!-- src/features/part-search/components/part-search-sources.dialog.vue -->
<!--
    Alle Quellen der Online-Teilesuche auf einen Blick: Lieferanten (werden
    zuerst gefragt), eBay und weitere Shops (wenn dort nichts lieferbar ist).
-->
<template>
    <v-dialog :model-value="modelValue" max-width="53.75rem" scrollable @update:model-value="close">
        <v-card>
            <v-card-title class="d-flex align-center">
                <v-icon class="ps-sources__icon" size="small">mdi-magnify-scan</v-icon>
                {{ t('PartSearch.sources.title') }}
                <v-spacer />
                <v-btn icon="mdi-close" variant="text" size="small" :title="t('PartSearch.close')" :aria-label="t('PartSearch.close')" @click="close(false)" />
            </v-card-title>
            <v-divider />
            <v-card-text>
                <v-progress-linear v-if="loading && !data" indeterminate color="primary" rounded />
                <v-alert v-if="error" type="warning" variant="tonal" density="compact">{{ error }}</v-alert>
                <v-defaults-provider v-if="data" :defaults="fieldDefaults">
                    <section v-for="group in groups" :key="group.stage" class="ps-sources__group">
                        <h3>{{ t(`PartSearch.sources.stage${group.stage}`) }}</h3>
                        <p>{{ t(`PartSearch.sources.stage${group.stage}Text`) }}</p>
                        <p v-if="terms && group.sources.length > 1" class="ps-sources__order-hint">
                            <v-icon size="small">mdi-sort</v-icon> {{ t('PartSearch.sources.orderHint') }}
                        </p>
                        <v-expansion-panels v-model="open" variant="accordion">
                            <v-expansion-panel v-for="(s, i) in group.sources" :key="s.key" :value="s.key">
                                <v-expansion-panel-title>
                                    <template v-if="terms && group.sources.length > 1">
                                        <span class="ps-sources__place">{{ i + 1 }}</span>
                                        <span class="ps-sources__arrows" @click.stop @keydown.stop>
                                            <v-btn
                                                icon="mdi-chevron-up" size="x-small" variant="text" :disabled="i === 0 || !s.id || !!sorting"
                                                :aria-label="t('PartSearch.sources.moveUp')" :title="t('PartSearch.sources.moveUp')"
                                                @click.stop="move(group, i, -1)"
                                            />
                                            <v-btn
                                                icon="mdi-chevron-down" size="x-small" variant="text" :disabled="i === group.sources.length - 1 || !s.id || !group.sources[i + 1].id || !!sorting"
                                                :aria-label="t('PartSearch.sources.moveDown')" :title="t('PartSearch.sources.moveDown')"
                                                @click.stop="move(group, i, 1)"
                                            />
                                        </span>
                                    </template>
                                    <v-icon size="small" class="ps-sources__icon" :color="stateColor(s)">{{ stateIcon(s) }}</v-icon>
                                    <span class="ps-sources__name">{{ s.name || t('PartSearch.sources.new') }}</span>
                                    <span v-if="termsText(s)" class="ps-sources__terms">{{ termsText(s) }}</span>
                                    <span class="ps-sources__state">{{ stateText(s) }}</span>
                                </v-expansion-panel-title>
                                <v-expansion-panel-text>
                                    <part-search-source-form
                                        :source="s.id ? s : null" :vendor-id="s.vendor_id" :presets="data.presets" :start-preset="s.startPreset" :terms="terms"
                                        @saved="id => onSaved(s, id)"
                                    />
                                    <div class="ps-sources__foot">
                                        <v-switch v-if="s.id" :model-value="s.active" :label="t('PartSearch.sources.active')" @update:model-value="v => setActive(s, v)" />
                                        <v-spacer />
                                        <v-btn size="small" variant="text" color="error" prepend-icon="mdi-delete-outline" @click="remove(s)">{{ t('PartSearch.sources.remove') }}</v-btn>
                                    </div>
                                </v-expansion-panel-text>
                            </v-expansion-panel>
                        </v-expansion-panels>
                        <div class="ps-sources__add">
                            <v-autocomplete
                                v-if="group.stage === 1"
                                v-model="picked"
                                :items="data.vendors" item-title="name" item-value="id"
                                :label="t('PartSearch.sources.addVendor')"
                                prepend-inner-icon="mdi-plus"
                                @update:model-value="addVendor"
                            />
                            <template v-else>
                                <v-btn v-for="p in shopPresets" :key="p.name" size="small" variant="tonal" prepend-icon="mdi-plus" @click="add({ name: p.title, startPreset: p.name })">{{ p.title }}</v-btn>
                                <v-btn size="small" variant="tonal" prepend-icon="mdi-plus" @click="add({ name: '' })">{{ t('PartSearch.sources.addShop') }}</v-btn>
                            </template>
                        </div>
                    </section>
                </v-defaults-provider>
            </v-card-text>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import PartSearchSourceForm from './part-search-source.form.vue'
import * as alerts from '@/core/utils/alerts.js'
import * as toasts from '@/core/utils/toasts.js'
import { formatNumber } from '@/core/utils/numberFormat.js'
import { partSearchCall, partSearchErrorText } from '../composables/usePartSearch.js'

const props = defineProps({ modelValue: { type: Boolean, default: false } })
const emit = defineEmits(['update:modelValue', 'changed'])
const { t, locale } = useI18n()

const fieldDefaults = Object.fromEntries(
    ['VTextField', 'VAutocomplete', 'VCheckbox', 'VSwitch'].map(name => [name, { variant: 'outlined', density: 'compact', hideDetails: 'auto', color: 'primary' }]))

const data = ref(null)
const loading = ref(false)
const error = ref('')
const open = ref(null)
const picked = ref(null)
let changed = false
let counter = 0

const sorting = ref(false)
// Reihenfolge, Mindestbestellwert, Lieferzeit und Bestellschluss gibt es erst nach dem Datenbank-Update
const terms = computed(() => data.value?.terms === true)
const shopPresets = computed(() => data.value.presets.filter(p => p.stage === 2 && !data.value.sources.some(s => s.preset === p.name || s.startPreset === p.name)))
const groups = computed(() => [1, 2].map(stage => ({ stage, sources: data.value.sources.filter(s => s.stage === stage) })))

async function load() {
    loading.value = true
    error.value = ''
    try {
        const payload = await partSearchCall('getPartSearchSources')
        payload.sources.forEach(s => { s.key = 's' + s.id })
        data.value = payload
    } catch (e) {
        error.value = partSearchErrorText(e, t)
    } finally {
        loading.value = false
    }
}
watch(() => props.modelValue, visible => { if (visible) { open.value = null; load() } }, { immediate: true })

function close(value) {
    if (value) return
    emit('update:modelValue', false)
    if (changed) emit('changed')
    changed = false
}

function add(source) {
    const key = 'n' + (++counter)
    data.value.sources.push({ key, id: null, vendor_id: null, stage: 2, active: true, ...source })
    open.value = key
}

function addVendor(id) {
    const vendor = data.value.vendors.find(v => v.id === id)
    picked.value = null
    if (!vendor) return
    data.value.vendors = data.value.vendors.filter(v => v.id !== id)
    add({ vendor_id: vendor.id, name: vendor.name, stage: 1 })
}

/** Das offene Formular bleibt stehen; nur der Zustand der Zeile zieht nach */
async function onSaved(source, id) {
    changed = true
    const payload = await partSearchCall('getPartSearchSources')
    const fresh = payload.sources.find(s => s.id === id)
    if (fresh) Object.assign(source, fresh)
}

async function setActive(source, value) {
    changed = true
    try {
        await partSearchCall('savePartSearchSource', { ...source, active: value })
        source.active = value
    } catch (e) {
        toasts.error(partSearchErrorText(e, t))
    }
}

async function remove(source) {
    if (source.id) {
        const answer = await alerts.question(t('PartSearch.sources.removeConfirm', { name: source.name }), '', t('PartSearch.sources.remove'), t('PartSearch.recorder.cancel'))
        if (!answer?.isConfirmed && answer !== true) return
        await partSearchCall('deletePartSearchSource', { id: source.id })
        changed = true
    }
    data.value.sources = data.value.sources.filter(s => s !== source)
}

/** Mindestbestellwert und Lieferzeit kurz in der Liste */
function termsText(s) {
    if (!terms.value) return ''
    const parts = []
    if (s.min_order !== null && s.min_order !== undefined && s.min_order !== '' && Number(s.min_order) > 0) {
        parts.push(t('PartSearch.terms.minOrder', { amount: formatNumber(s.min_order, locale.value) }))
    }
    if (s.delivery_days !== null && s.delivery_days !== undefined && s.delivery_days !== '') {
        const days = Number(s.delivery_days)
        parts.push(days === 0 ? t('PartSearch.terms.deliverySame') : days === 1 ? t('PartSearch.terms.deliveryOne') : t('PartSearch.terms.delivery', { days }))
    }
    return parts.join(' · ')
}

/** Quelle in ihrer Gruppe um eine Stelle verschieben und die neue Reihenfolge sofort speichern */
async function move(group, index, step) {
    const list = group.sources.filter(s => s.id)
    const other = list[index + step]
    const current = list[index]
    if (!current || !other) return
    const order = list.slice()
    order[index] = other
    order[index + step] = current
    const previous = data.value.sources
    // Gruppe in neuer Reihenfolge, noch nicht gespeicherte Quellen bleiben am Ende
    const rest = group.sources.filter(s => !s.id)
    data.value.sources = [...previous.filter(s => s.stage !== group.stage), ...order, ...rest]
    sorting.value = true
    try {
        await partSearchCall('sortPartSearchSources', { ids: order.map(s => s.id) })
        changed = true
    } catch (e) {
        data.value.sources = previous
        toasts.error(partSearchErrorText(e, t))
    } finally {
        sorting.value = false
    }
}

function stateColor(s) { return !s.configured ? 'grey' : (!s.last_status || s.last_status === 'ok' ? 'success' : 'warning') }
function stateIcon(s) { return !s.configured ? 'mdi-circle-outline' : (!s.last_status || s.last_status === 'ok' ? 'mdi-check-circle' : 'mdi-alert') }
function stateText(s) {
    if (s.id && !s.active) return t('PartSearch.sources.inactive')
    if (!s.configured) return t('PartSearch.status.not_configured')
    return s.last_status ? t(`PartSearch.status.${s.last_status}`, s.last_message || '') : ''
}
</script>

<style scoped>
.ps-sources__icon {
    margin-inline-end: var(--oserp-gap-sm);
}

.ps-sources__group + .ps-sources__group {
    margin-top: var(--oserp-gap-xl);
}

.ps-sources__group h3 {
    margin: 0;
    font-size: var(--oserp-section-title-size);
    font-weight: var(--oserp-section-title-weight);
}

.ps-sources__group p {
    margin: 0 0 var(--oserp-gap-sm);
    color: var(--oserp-text-muted);
}

.ps-sources__name {
    font-weight: var(--oserp-section-title-weight);
}

.ps-sources__order-hint {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-xs);
}

.ps-sources__place {
    flex: none;
    min-width: 1.5em;
    margin-right: var(--oserp-gap-xs);
    font-weight: var(--oserp-section-title-weight);
    color: var(--oserp-text-muted);
}

.ps-sources__arrows {
    flex: none;
    display: inline-flex;
    margin-right: var(--oserp-gap);
}

.ps-sources__terms {
    margin-left: var(--oserp-gap);
    color: var(--oserp-text-muted);
}

.ps-sources__state {
    margin-left: var(--oserp-gap);
    color: var(--oserp-text-muted);
}

.ps-sources__foot,
.ps-sources__add {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-sm);
    margin-top: var(--oserp-gap);
}
</style>
