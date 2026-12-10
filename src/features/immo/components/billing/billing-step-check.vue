<!-- src/features/immo/components/billing/billing-step-check.vue -->
<!--
    Schritt 1 – Vollständigkeit: was fehlt noch (Ablesungen, Kostenbelege, Klärungspunkte, Verteilregeln), jeweils mit Sprung zur Stelle,
    an der man es behebt. Quelle: getSettlementPrecheck (Datenbank). Die Texte der Punkte kommen von der Datenbank.
-->
<template>
    <section-card :title="t('immo.bill.check.title')" icon="mdi-format-list-checks">
        <template #actions>
            <v-btn variant="tonal" size="small" prepend-icon="mdi-refresh" class="immo-bill-touch" :loading="work.loading.value" @click="work.load({ quiet: true })">{{ t('immo.bill.check.again') }}</v-btn>
        </template>
        <p class="immo-bill-step__intro">{{ t('immo.bill.check.intro') }}</p>

        <v-alert v-if="!items.length" type="success" variant="tonal" icon="mdi-check-circle-outline" data-bill="check-ok">{{ t('immo.bill.check.all_ok') }}</v-alert>
        <template v-else>
            <div class="immo-bill-step__chips">
                <v-chip v-for="s in ['blocking', 'warning', 'info']" :key="s" :color="SEVERITY_COLOR[s]" variant="tonal" :prepend-icon="SEVERITY_ICON[s]" :class="{ 'immo-bill-step__zero': !counts[s] }">{{ t(`immo.bill.severity_count.${s}`, { n: counts[s] || 0 }) }}</v-chip>
            </div>
            <v-alert v-if="!precheck.can_calculate" type="error" variant="tonal" class="mb-3" icon="mdi-hand-back-left">{{ t('immo.bill.check.cannot_calculate') }}</v-alert>
            <v-alert v-else type="info" variant="tonal" class="mb-3">{{ t('immo.bill.check.can_calculate') }}</v-alert>
            <v-expansion-panels v-model="open_groups" multiple variant="accordion" class="immo-bill-groups">
                <v-expansion-panel v-for="g in groups" :key="g.key" :value="g.key">
                    <v-expansion-panel-title>
                        <v-icon :color="SEVERITY_COLOR[g.severity]" class="mr-2">{{ SEVERITY_ICON[g.severity] }}</v-icon>
                        <span>{{ t(`immo.bill.check.group.${g.kind}`, { n: g.items.length }, g.items.length) }}</span>
                        <span class="immo-bill-step__sub ml-2">{{ t(`immo.bill.severity.${g.severity}`) }}</span>
                    </v-expansion-panel-title>
                    <v-expansion-panel-text>
                        <ul class="immo-bill-list">
                            <li v-for="(it, i) in g.items" :key="i" class="immo-bill-list__item" :class="`immo-bill-list__item--${it.severity}`">
                                <div class="immo-bill-list__text">{{ it.message }}</div>
                                <v-btn v-if="target(it)?.route" variant="tonal" size="small" :prepend-icon="target(it).icon" class="immo-bill-touch" :to="target(it).route">{{ t(target(it).label) }}</v-btn>
                                <v-btn v-else-if="target(it)?.step" variant="tonal" size="small" :prepend-icon="target(it).icon" class="immo-bill-touch" @click="work.goStep(target(it).step, target(it))">{{ t(target(it).label) }}</v-btn>
                            </li>
                        </ul>
                    </v-expansion-panel-text>
                </v-expansion-panel>
            </v-expansion-panels>
        </template>
    </section-card>

    <section-card :title="t('immo.bill.check.more_title')" icon="mdi-toolbox-outline" class="mt-4">
        <p class="immo-bill-step__intro">{{ t('immo.bill.check.more_text') }}</p>
        <div class="immo-bill-step__links">
            <v-btn variant="tonal" prepend-icon="mdi-counter" class="immo-bill-touch" :to="{ name: 'immo-meters' }">{{ t('immo.bill.check.link_meters') }}</v-btn>
            <v-btn variant="tonal" prepend-icon="mdi-file-sign" class="immo-bill-touch" :to="{ name: 'immo-contracts' }">{{ t('immo.bill.check.link_contracts') }}</v-btn>
            <v-btn variant="tonal" prepend-icon="mdi-home-city-outline" class="immo-bill-touch" :to="{ name: 'immo-objects' }">{{ t('immo.bill.check.link_objects') }}</v-btn>
            <v-btn variant="tonal" prepend-icon="mdi-file-upload-outline" class="immo-bill-touch" @click="upload_open = true">{{ t('immo.bill.check.link_upload') }}</v-btn>
        </div>
        <immo-upload-dialog v-model="upload_open" @uploaded="onUploaded" />
    </section-card>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import * as toast from '@/core/utils/toasts.js'
import ImmoUploadDialog from '../immo-upload-dialog.vue'
import { useSettlementWork } from './useSettlementWork.js'
import { SEVERITY_COLOR, SEVERITY_ICON, precheckTarget } from './billing.lib.js'
import './billing-step.css'

const { t } = useI18n()
const work = useSettlementWork()
const upload_open = ref(false)
const precheck = computed(() => work.precheck.value || { items: [], counts: {} })
const rank = { blocking: 0, warning: 1, info: 2 }
const items = computed(() => [...(precheck.value.items || [])].sort((a, b) => (rank[a.severity] ?? 3) - (rank[b.severity] ?? 3)))
const counts = computed(() => precheck.value.counts || {})
const target = (it) => precheckTarget(it)
// Gruppen nach Schwere und Art des Sprungziels (Zähler, Kosten, Klärung …): 70 Einzelzeilen erschlagen, wenige Gruppen nicht
const kindOf = (it) => (target(it)?.label || 'immo.bill.go.other').split('.').pop()
const groups = computed(() => {
    const map = new Map()
    for (const it of items.value) {
        const kind = kindOf(it)
        const key = `${it.severity}:${kind}`
        if (!map.has(key)) map.set(key, { key, kind, severity: it.severity, items: [] })
        map.get(key).items.push(it)
    }
    return [...map.values()]
})
const open_groups = ref(null)
watch(groups, (g) => { if (open_groups.value === null && g.length) open_groups.value = g.filter(x => x.severity === 'blocking' || x.items.length <= 3).map(x => x.key) }, { immediate: true })
function onUploaded() { toast.success(t('immo.bill.check.uploaded')); work.goStep('costs') }
</script>
