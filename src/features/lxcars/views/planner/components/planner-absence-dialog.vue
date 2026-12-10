<!-- src/features/lxcars/views/planner/components/planner-absence-dialog.vue -->
<!--
    Abwesenheit eines Mechanikers eintragen: Krankheit, Schulung, Berufsschule …
    Die Arten sind Kalenderkategorien — eine neue Art wird einfach eingetippt
    und steht danach zur Auswahl. Urlaub kommt aus Personal → Urlaub und
    erscheint von selbst im Planer. Unter dem Formular steht das
    Änderungsprotokoll (planner-changes).
-->
<template>
    <v-dialog :model-value="modelValue" max-width="560" scrollable @update:model-value="$emit('update:modelValue', $event)">
        <v-card rounded="lg">
            <v-card-title class="d-flex align-center pa-4 pb-2">
                <v-icon color="primary" class="mr-2">mdi-account-off-outline</v-icon>
                <span class="text-subtitle-1 font-weight-bold">
                    {{ absence ? t('PlannerView.absence.editTitle') : t('PlannerView.absence.newTitle') }}
                </span>
                <v-spacer />
                <v-btn icon="mdi-close" variant="text" size="small" :aria-label="t('PlannerView.cancel')" @click="$emit('update:modelValue', false)" />
            </v-card-title>

            <v-card-text class="pt-2">
                <v-row density="compact">
                    <v-col cols="12" sm="6">
                        <v-select
                            v-model="form.mechanic_id"
                            :items="planner.mechanics"
                            item-title="name"
                            item-value="id"
                            :label="t('PlannerView.mechanic')"
                            variant="outlined"
                            density="compact"
                            hide-details="auto"
                        />
                    </v-col>
                    <v-col cols="12" sm="6">
                        <v-combobox
                            v-model="form.kind"
                            :items="planner.absenceCategories"
                            item-title="label"
                            item-value="id"
                            :label="t('PlannerView.absence.kind')"
                            :hint="t('PlannerView.absence.kindHint')"
                            persistent-hint
                            variant="outlined"
                            density="compact"
                        />
                    </v-col>
                    <v-col cols="12">
                        <v-switch v-model="form.all_day" :label="t('PlannerView.absence.allDay')" color="primary" density="compact" hide-details />
                    </v-col>
                    <v-col cols="6">
                        <v-text-field v-model="form.date_from" type="date" :label="t('PlannerView.absence.from')" variant="outlined" density="compact" hide-details="auto" />
                    </v-col>
                    <v-col cols="6">
                        <v-text-field
                            v-model="form.date_to"
                            type="date"
                            :min="form.date_from"
                            :label="t('PlannerView.absence.to')"
                            :error-messages="rangeError"
                            variant="outlined"
                            density="compact"
                            hide-details="auto"
                        />
                    </v-col>
                    <template v-if="!form.all_day">
                        <v-col cols="6">
                            <v-text-field v-model="form.time_from" type="time" step="300" :label="t('PlannerView.absence.timeFrom')" variant="outlined" density="compact" hide-details="auto" />
                        </v-col>
                        <v-col cols="6">
                            <v-text-field v-model="form.time_to" type="time" step="300" :label="t('PlannerView.absence.timeTo')" variant="outlined" density="compact" hide-details="auto" />
                        </v-col>
                    </template>
                    <v-col cols="12">
                        <v-text-field v-model="form.note" :label="t('PlannerView.absence.note')" variant="outlined" density="compact" hide-details="auto" />
                    </v-col>
                </v-row>

                <v-alert type="info" variant="tonal" density="compact" class="mt-3">
                    {{ t('PlannerView.absence.vacationHint') }}
                    <router-link :to="{ name: 'hr-vacation' }" class="ml-1">{{ t('PlannerView.absence.vacationLink') }}</router-link>
                </v-alert>

                <!-- Wer hat wann was eingetragen, geändert oder gelöscht: diese Abwesenheit, sonst alle des Mechanikers -->
                <planner-changes kind="absence" :mechanic-id="Number(form.mechanic_id) || null" :absence-id="absence?.id || null" :active="modelValue" />

                <!-- Welche Kalenderkategorien zählen als Abwesenheit? -->
                <v-expansion-panels variant="accordion" class="mt-3" flat>
                    <v-expansion-panel>
                        <v-expansion-panel-title class="pad__kinds-title">{{ t('PlannerView.absence.kindsTitle') }}</v-expansion-panel-title>
                        <v-expansion-panel-text>
                            <div class="pad__muted mb-2">{{ t('PlannerView.absence.kindsHint') }}</div>
                            <v-chip-group v-model="flagged" multiple column :disabled="!planner.can_plan" @update:model-value="saveKinds">
                                <v-chip
                                    v-for="c in selectableCategories"
                                    :key="c.id"
                                    :value="c.id"
                                    filter
                                    size="small"
                                    variant="outlined"
                                >
                                    {{ c.label }}
                                </v-chip>
                            </v-chip-group>
                        </v-expansion-panel-text>
                    </v-expansion-panel>
                </v-expansion-panels>
            </v-card-text>

            <v-card-actions class="px-4 pb-4">
                <v-btn v-if="absence && planner.can_plan" variant="text" color="error" prepend-icon="mdi-delete-outline" :loading="deleting" @click="remove">
                    {{ t('PlannerView.delete') }}
                </v-btn>
                <v-spacer />
                <v-btn variant="text" @click="$emit('update:modelValue', false)">{{ t('PlannerView.cancel') }}</v-btn>
                <v-btn v-if="planner.can_plan" color="primary" variant="flat" :disabled="!valid" :loading="saving" @click="save">{{ t('PlannerView.save') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { ref, computed, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import PlannerChanges from './planner-changes.vue'
import { plannerStore } from '@/features/lxcars/stores/planner.store.js'
import { addDays, splitTs, fmtTime, toMin, isoDate } from '@/features/lxcars/utils/plannerTime.js'
import * as toasts from '@/core/utils/toasts.js'

const props = defineProps({
    modelValue: { type: Boolean, default: false },
    absence: { type: Object, default: null },     // bestehende Abwesenheit (Kalendertermin) oder null
    preset: { type: Object, default: null },      // { mechanicId, date }
})

const emit = defineEmits(['update:modelValue', 'saved'])

const { t } = useI18n()
const planner = plannerStore()

const form = ref({})
const flagged = ref([])
const saving = ref(false)
const deleting = ref(false)

// Die Planer-Kategorie selbst ist keine Abwesenheit
const selectableCategories = computed(() => planner.categories.filter(c => Number(c.id) !== Number(planner.plannerCategoryId)))

const rangeError = computed(() => (form.value.date_from && form.value.date_to && form.value.date_to < form.value.date_from
    ? t('PlannerView.absence.rangeInvalid') : ''))

const kindLabel = computed(() => {
    const k = form.value.kind
    if (!k) return ''
    return typeof k === 'string' ? k.trim() : (k.label || '')
})

const valid = computed(() => {
    const f = form.value
    if (!f.mechanic_id || !kindLabel.value || !f.date_from || !f.date_to || rangeError.value) return false
    if (f.all_day) return true
    const a = toMin(f.time_from)
    const b = toMin(f.time_to)
    return a !== null && b !== null && (f.date_to > f.date_from || b > a)
})

async function save() {
    if (!valid.value) return
    const f = form.value
    // Eingetippter Name einer vorhandenen Art = diese Art, sonst neue Kategorie
    const typed = typeof f.kind === 'string'
        ? planner.categories.find(c => c.label.trim().toLowerCase() === f.kind.trim().toLowerCase())
        : null
    const category = typeof f.kind === 'object' ? f.kind : typed
    saving.value = true
    try {
        await planner.saveAbsence({
            id: props.absence?.id || null,
            mechanic_id: f.mechanic_id,
            category_id: category?.id || null,
            category_label: category ? '' : kindLabel.value,
            dtstart: f.date_from + ' ' + (f.all_day ? '00:00' : f.time_from),
            dtend: f.all_day ? addDays(f.date_to, 1) + ' 00:00' : f.date_to + ' ' + f.time_to,
            all_day: f.all_day,
            note: f.note || '',
        })
        emit('saved')
        emit('update:modelValue', false)
    } catch (e) {
        if (e?.code === 'NO_PERMISSION') return   // meldet die Ansicht (Hinweis + Neuladen)
        toasts.error(t('PlannerView.error.save'), { text: e?.message || '' })
    } finally {
        saving.value = false
    }
}

async function remove() {
    if (!props.absence?.id) return
    deleting.value = true
    try {
        await planner.removeAbsence(props.absence.id)
        emit('saved')
        emit('update:modelValue', false)
    } catch (e) {
        if (e?.code === 'NO_PERMISSION') return   // meldet die Ansicht (Hinweis + Neuladen)
        toasts.error(t('PlannerView.error.save'), { text: e?.message || '' })
    } finally {
        deleting.value = false
    }
}

async function saveKinds(ids) {
    try {
        await planner.setAbsenceCategories((ids || []).map(Number))
        emit('saved')
    } catch (e) {
        flagged.value = [...planner.absenceCategoryIds]
        if (e?.code === 'NO_PERMISSION') return
        toasts.error(t('PlannerView.error.save'), { text: e?.message || '' })
    }
}

watch(() => props.modelValue, (open) => {
    if (!open) return
    flagged.value = [...planner.absenceCategoryIds]
    const a = props.absence
    if (a) {
        const s = splitTs(a.dtstart)
        const e = splitTs(a.dtend)
        form.value = {
            mechanic_id: a.mechanic_id,
            kind: planner.categoryOf(a.category_id) || null,
            all_day: !!a.all_day,
            date_from: s.date,
            // ganztägig endet exklusiv am Folgetag 00:00
            date_to: a.all_day ? addDays(e.date, -1) : e.date,
            time_from: fmtTime(s.min),
            time_to: fmtTime(e.min),
            note: a.note || '',
        }
    } else {
        const date = props.preset?.date || isoDate(new Date())
        form.value = {
            mechanic_id: props.preset?.mechanicId || null,
            kind: planner.absenceCategories[0] || null,
            all_day: true,
            date_from: date,
            date_to: date,
            time_from: fmtTime(planner.company.start),
            time_to: fmtTime(planner.company.end),
            note: '',
        }
    }
}, { immediate: true })

// Beginn hinter das Ende geschoben: Ende zieht mit
watch(() => form.value.date_from, (from) => {
    if (from && form.value.date_to && form.value.date_to < from) form.value.date_to = from
})
</script>

<style scoped>
.pad__muted { font-size: 0.78rem; color: var(--oserp-text-muted); }
.pad__kinds-title { font-size: 0.85rem; min-height: 40px; }
</style>
