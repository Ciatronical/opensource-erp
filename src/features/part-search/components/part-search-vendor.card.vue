<!-- src/features/part-search/components/part-search-vendor.card.vue -->
<!--
    Karte „Onlinesuche“ in der Lieferantenmaske (LxCars, Schalter
    feature_part_search): Haken setzen, Zugang eintragen, einrichten.
-->
<template>
    <section-card v-if="visible" :title="t('PartSearch.vendor.title')" icon="mdi-magnify-scan">
        <div v-if="!vendorId" class="ps-vendor__text">{{ t('PartSearch.vendor.saveFirst') }}</div>
        <template v-else-if="loaded">
            <v-checkbox
                :model-value="active"
                :label="t('PartSearch.vendor.checkbox')"
                :hint="t('PartSearch.vendor.hint')"
                persistent-hint
                :loading="saving"
                @update:model-value="toggle"
            />
            <part-search-source-form
                v-if="active"
                :key="vendorId"
                class="ps-vendor__form"
                :source="source"
                :vendor-id="vendorId"
                :vendor="vendor"
                :presets="presets"
                :terms="terms"
                @saved="reloadState"
            />
        </template>
        <div v-else-if="error" class="ps-vendor__text">{{ error }}</div>
        <v-progress-linear v-else indeterminate color="primary" rounded />
    </section-card>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import PartSearchSourceForm from './part-search-source.form.vue'
import { oserpStore } from '@/core/stores/oserp.store.js'
import * as toasts from '@/core/utils/toasts.js'
import { partSearchCall, partSearchErrorText } from '../composables/usePartSearch.js'

const props = defineProps({ id: { type: [Number, String], default: null } })

const { t } = useI18n()
const oserp = oserpStore()
const visible = computed(() => oserp.isPartSearchEnabled() && oserp.checkPermission(['customer_vendor_edit', 'customer_vendor_all_edit']))
const vendorId = computed(() => Number(props.id) || null)

const source = ref(null)
const vendor = ref(null)
const presets = ref([])
const terms = ref(false)        // Datenbank kennt Mindestbestellwert, Lieferzeit und Bestellschluss
const active = ref(false)
const loaded = ref(false)
const saving = ref(false)
const error = ref('')

async function load() {
    loaded.value = false
    error.value = ''
    if (!visible.value || !vendorId.value) return
    const id = vendorId.value
    try {
        const payload = await partSearchCall('getPartSearchSources', { vendor_id: id })
        if (id !== vendorId.value) return
        source.value = payload.sources[0] || null
        vendor.value = payload.vendor || null
        presets.value = payload.presets
        terms.value = payload.terms === true
        active.value = !!source.value?.active
        loaded.value = true
    } catch (e) {
        error.value = partSearchErrorText(e, t)
    }
}
watch([vendorId, visible], load, { immediate: true })

/** Zustand nach dem Speichern merken, ohne das offene Formular neu aufzubauen */
async function reloadState(id) {
    if (source.value) return
    source.value = { id, active: true }
}

async function toggle(value) {
    active.value = value
    // Ohne Quelle entsteht sie erst mit der ersten Angabe im Formular
    if (!source.value) return
    saving.value = true
    try {
        const s = (await partSearchCall('getPartSearchSources', { vendor_id: vendorId.value })).sources[0]
        await partSearchCall('savePartSearchSource', { ...s, vendor_id: vendorId.value, active: value })
        source.value = { ...s, active: value }
    } catch (e) {
        active.value = !value
        toasts.error(partSearchErrorText(e, t))
    } finally {
        saving.value = false
    }
}
</script>

<style scoped>
.ps-vendor__text {
    color: var(--oserp-text-muted);
}

.ps-vendor__form {
    margin-top: var(--oserp-gap-lg);
}
</style>
