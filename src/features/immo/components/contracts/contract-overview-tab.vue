<!-- src/features/immo/components/contracts/contract-overview-tab.vue -->
<!--
    Reiter „Übersicht“ der Vertragsakte: Eckdaten, Parteien, Gegenstände, Laufzeit und Kündigungsregeln, Bedingungen,
    Optionen, Klauseln und (bei Pacht) die Pachtangaben. Listen sind die generischen Listen der Plattform (Anlegen/Ändern/Löschen
    mit allen Prüfungen der Datenbank).
-->
<template>
    <div class="immo-ov">
        <section-card :title="t('immo.contracts.ov.facts')" icon="mdi-information-outline">
            <dl class="immo-ov__facts">
                <template v-for="f in facts" :key="f.key">
                    <dt>{{ f.label }}</dt>
                    <dd>{{ f.value || '–' }}</dd>
                </template>
            </dl>
            <p v-if="!is_rental_known" class="immo-ov__hint">{{ t('immo.contracts.ov.no_lease_data') }}</p>
            <template #actions>
                <v-btn v-if="!readonly && store.can('contract.write')" variant="tonal" color="primary" prepend-icon="mdi-pencil-outline" @click="lease_open = true">{{ t('immo.contracts.ov.edit_lease') }}</v-btn>
            </template>
        </section-card>

        <section-card :title="t('immo.contracts.ov.parties')" icon="mdi-account-multiple-outline">
            <place-people :contract_id="contract_id" :people="residents" :contacts="contacts" @changed="peopleChanged" />
            <details class="immo-ov__more">
                <summary>{{ t('immo.contracts.ov.parties_all') }}</summary>
                <immo-entity-list :key="`p${bump}`" entity="contract_parties_immo" parent_column="contract_id" :parent_id="contract_id" embedded :navigate="false" @changed="peopleChanged" />
            </details>
        </section-card>

        <section-card :title="t('immo.contracts.ov.objects')" icon="mdi-home-outline">
            <p class="immo-ov__hint">{{ t('immo.contracts.ov.objects_hint') }}</p>
            <immo-entity-list :key="`o${bump}`" entity="contract_objects_immo" parent_column="contract_id" :parent_id="contract_id" embedded :navigate="false" @changed="$emit('changed')" />
        </section-card>

        <details class="immo-ov__more immo-ov__more--block">
        <summary>{{ t('immo.contracts.ov.more_details') }}</summary>
        <section-card :title="t('immo.contracts.ov.terms')" icon="mdi-file-cog-outline">
            <p class="immo-ov__hint">{{ t('immo.contracts.ov.terms_hint') }}</p>
            <immo-entity-list :key="`t${bump}`" entity="lease_terms_immo" parent_column="contract_id" :parent_id="contract_id" embedded :navigate="false" @changed="$emit('changed')" />
        </section-card>

        <section-card :title="t('immo.contracts.ov.options')" icon="mdi-calendar-refresh-outline">
            <p class="immo-ov__hint">{{ t('immo.contracts.ov.options_hint') }}</p>
            <immo-entity-list :key="`n${bump}`" entity="lease_options_immo" parent_column="contract_id" :parent_id="contract_id" embedded :navigate="false" @changed="$emit('changed')" />
        </section-card>

        <section-card :title="t('immo.contracts.ov.clauses')" icon="mdi-format-list-checks">
            <immo-entity-list :key="`c${bump}`" entity="contract_clauses_immo" parent_column="contract_id" :parent_id="contract_id" embedded :navigate="false" />
        </section-card>
        </details>

        <section-card v-if="is_land_lease" :title="t('immo.contracts.ov.land_lease')" icon="mdi-sprout-outline">
            <p class="immo-ov__hint">{{ t('immo.contracts.ov.land_lease_hint') }}</p>
            <immo-entity-list :key="`l${bump}`" entity="land_leases_immo" parent_column="contract_id" :parent_id="contract_id" embedded :navigate="false" />
        </section-card>

        <immo-entity-dialog v-model="lease_open" entity="leases_immo" :id="lease_exists ? contract_id : null" :title="t('immo.contracts.ov.edit_lease')" :defaults="{ contract_id }" :hide="['contract_id']" :primary="['handed_over_on', 'rent_payment_start', 'usage_class_code', 'is_furnished', 'landlord_notice_months']" @saved="saved" />
    </div>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { catLabel } from '../../composables/useImmoCatalog.js'
import { fieldLabel, formatDate } from '../../composables/useImmoFormat.js'
import PlacePeople from '../place/place-people.vue'
import ImmoEntityList from '../immo-entity-list.vue'
import ImmoEntityDialog from '../immo-entity-dialog.vue'
import { contract_types, isLandLease } from './contracts-common.js'

const props = defineProps({ data: { type: Object, required: true }, contract_id: { type: Number, required: true }, readonly: Boolean })
const emit = defineEmits(['changed'])
const { t } = useI18n()
const store = immoStore()
const lease_open = ref(false)
const residents = ref([])
const contacts = ref([])
async function loadPeople() {
    try {
        const res = await store.immoCall('immo_api_visual_residents', { contract_id: props.contract_id })
        residents.value = res.residents || []
        contacts.value = res.contacts || []
    } catch { residents.value = [] }
}
function peopleChanged() { bump.value++; loadPeople(); emit('changed') }
watch(() => props.contract_id, loadPeople, { immediate: true })
const bump = ref(0)

const c = computed(() => props.data.contract || {})
const lease = computed(() => props.data.lease)
const lease_exists = computed(() => !!props.data.lease)
const is_rental_known = computed(() => !!props.data.lease || isLandLease(c.value.contract_type_code))
const is_land_lease = computed(() => isLandLease(c.value.contract_type_code))
const facts = computed(() => {
    const x = c.value
    const l = lease.value || {}
    const lbl = (col, table) => (v) => v ? catLabel(table, v) : ''
    return [
        { key: 'type', label: t('immo.contracts.ov.f_type'), value: catLabel('contract_types_immo', x.contract_type_code, contract_types.value?.[x.contract_type_code]?.name) },
        { key: 'no', label: t('immo.contracts.ov.f_no'), value: x.contract_no },
        { key: 'signed', label: t('immo.contracts.ov.f_signed'), value: x.signed_on ? formatDate(x.signed_on) : '' },
        { key: 'term_type', label: t('immo.contracts.ov.f_term_type'), value: lbl('term_type_code', 'term_types_immo')(x.term_type_code) },
        { key: 'min_term', label: t('immo.contracts.ov.f_min_term'), value: x.min_term_until ? formatDate(x.min_term_until) : '' },
        { key: 'notice', label: t('immo.contracts.ov.f_notice'), value: x.notice_months ? t('immo.contracts.ov.months', { n: x.notice_months }) : t('immo.contracts.ov.by_law') },
        { key: 'usage', label: t('immo.contracts.ov.f_usage'), value: lbl('usage_class_code', 'usage_classes_immo')(l.usage_class_code) },
        { key: 'handed', label: t('immo.contracts.ov.f_handed'), value: l.handed_over_on ? formatDate(l.handed_over_on) : '' },
        { key: 'term_reason', label: t('immo.contracts.ov.f_term_reason'), value: lbl('term_reason_code', 'term_reasons_immo')(l.term_reason_code) },
        { key: 'due', label: t('immo.contracts.ov.f_due'), value: [lbl('due_rule_code', 'due_rules_immo')(x.due_rule_code), x.due_day ? t('immo.contracts.ov.due_day', { n: x.due_day }) : ''].filter(Boolean).join(', ') },
    ]
})
function saved() { bump.value++; emit('changed') }
</script>

<style scoped>
.immo-ov { display: flex; flex-direction: column; gap: var(--oserp-gap-lg); }
.immo-ov__facts { display: grid; grid-template-columns: minmax(9rem, max-content) 1fr; gap: var(--oserp-gap-xs) var(--oserp-gap-lg); margin: 0; }
.immo-ov__facts dt { color: var(--oserp-text-muted); }
.immo-ov__facts dd { margin: 0; }
.immo-ov__hint { color: var(--oserp-text-muted); font-size: 0.875rem; margin-bottom: var(--oserp-gap); }
@media (max-width: 600px) { .immo-ov__facts { grid-template-columns: 1fr; } .immo-ov__facts dd { margin-bottom: var(--oserp-gap-sm); } }
.immo-ov__more { margin-top: var(--oserp-gap); }
.immo-ov__more > summary { cursor: pointer; min-height: 40px; color: var(--oserp-primary); font-weight: 600; }
.immo-ov__more--block { margin-bottom: var(--oserp-gap-lg); }
</style>
