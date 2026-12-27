<!-- src/features/immo/components/place/person-dialog.vue -->
<!--
    Eine Person bearbeiten, so wie man sie kennt: Vorname, Nachname, Telefon, E-Mail. Der volle Name entsteht von selbst.
    „Der Name hat sich geändert“ (Heirat, Scheidung) fragt nur nach dem Tag; der alte Name bleibt als früherer Name erhalten.
    Mit contract_id lässt sich die Person aus dem Mietverhältnis nehmen (ausgezogen oder verstorben), solange noch jemand bleibt.
    Props: modelValue, party_id, contract_id?, can_leave?   Events: update:modelValue, saved
-->
<template>
    <v-dialog :model-value="modelValue" max-width="520" @update:model-value="emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="pd__title">
                <v-icon :icon="step === 'leave' ? 'mdi-account-arrow-right-outline' : 'mdi-account-outline'" />
                <span class="pd__title-text">{{ step === 'leave' ? t('immo.place.person.leave_title', { name: person?.name || '' }) : (is_create ? t('immo.place.person.new_title') : (person?.name || t('immo.place.person.title'))) }}</span>
                <v-spacer />
                <v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="emit('update:modelValue', false)" />
            </v-card-title>
            <v-progress-linear v-if="loading" indeterminate />

            <v-card-text v-if="person && step === 'edit'">
                <v-btn-toggle v-if="is_create" v-model="form.is_company" color="primary" divided mandatory class="pd__toggle">
                    <v-btn :value="false" prepend-icon="mdi-account-outline">{{ t('immo.place.person.kind_person') }}</v-btn>
                    <v-btn :value="true" prepend-icon="mdi-domain">{{ t('immo.place.person.kind_company') }}</v-btn>
                </v-btn-toggle>
                <div v-if="as_person" class="pd__row">
                    <v-text-field v-model="form.first_name" :label="t('immo.place.person.first_name')" autofocus hide-details />
                    <v-text-field v-model="form.last_name" :label="t('immo.place.person.last_name')" hide-details />
                </div>
                <v-text-field v-else v-model="form.name" :label="t('immo.place.person.company')" autofocus hide-details />
                <div class="pd__row">
                    <v-text-field v-model="form.phone" :label="t('immo.place.person.phone')" type="tel" prepend-inner-icon="mdi-phone-outline" hide-details />
                    <v-text-field v-model="form.email" :label="t('immo.place.person.email')" type="email" prepend-inner-icon="mdi-email-outline" hide-details />
                </div>
                <template v-if="name_changed">
                    <v-switch v-model="form.is_change" color="primary" hide-details :label="t('immo.place.person.is_change')" />
                    <p class="pd__hint">{{ form.is_change ? t('immo.place.person.change_hint', { name: person.name }) : t('immo.place.person.fix_hint') }}</p>
                    <v-text-field v-if="form.is_change" v-model="form.changed_on" type="date" :max="today" :label="t('immo.place.person.changed_on')" hide-details />
                </template>
                <ul v-if="person.former_names.length" class="pd__former">
                    <li v-for="(n, i) in person.former_names" :key="i">{{ t('immo.place.person.former_name', { name: n.name, until: formatDate(n.until) }) }}</li>
                </ul>
                <v-alert v-if="error" type="error" variant="tonal" density="compact" class="mt-3">{{ store.errorText(error) }}</v-alert>
            </v-card-text>

            <v-card-text v-if="person && step === 'leave'">
                <div class="pd__kinds">
                    <button type="button" class="pd__kind" :class="{ 'pd__kind--on': leave.reason === 'left' }" @click="leave.reason = 'left'">
                        <v-icon icon="mdi-truck-fast-outline" size="30" />
                        <strong>{{ t('immo.place.person.left') }}</strong>
                        <span>{{ t('immo.place.person.left_hint') }}</span>
                    </button>
                    <button type="button" class="pd__kind" :class="{ 'pd__kind--on': leave.reason === 'deceased' }" @click="leave.reason = 'deceased'">
                        <v-icon icon="mdi-candle" size="30" />
                        <strong>{{ t('immo.place.person.deceased') }}</strong>
                        <span>{{ t('immo.place.person.deceased_hint') }}</span>
                    </button>
                </div>
                <v-text-field v-model="leave.on" type="date" :max="today" :label="leave.reason === 'deceased' ? t('immo.place.person.died_on') : t('immo.place.person.left_on')" hide-details />
                <p class="pd__hint">{{ t('immo.place.person.leave_note') }}</p>
                <v-alert v-if="error" type="error" variant="tonal" density="compact" class="mt-3">{{ store.errorText(error) }}</v-alert>
            </v-card-text>

            <v-card-actions v-if="person && step === 'edit'">
                <v-btn v-if="contract_id && can_leave" color="primary" variant="text" prepend-icon="mdi-account-arrow-right-outline" @click="startLeave">{{ t('immo.place.person.leave') }}</v-btn>
                <v-spacer />
                <v-btn color="primary" variant="flat" size="large" :loading="saving" :disabled="!valid" @click="save">{{ t('immo.save') }}</v-btn>
            </v-card-actions>
            <v-card-actions v-if="person && step === 'leave'">
                <v-btn variant="text" prepend-icon="mdi-arrow-left" @click="step = 'edit'">{{ t('immo.back') }}</v-btn>
                <v-spacer />
                <v-btn color="primary" variant="flat" size="large" :loading="saving" :disabled="!leave.on" @click="doLeave">{{ t('immo.place.person.leave_confirm') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { computed, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate } from '../../composables/useImmoFormat.js'

const props = defineProps({
    modelValue: { type: Boolean, default: false },
    party_id: { type: Number, default: null },
    contract_id: { type: Number, default: null },
    can_leave: { type: Boolean, default: false },
})
const emit = defineEmits(['update:modelValue', 'saved'])
const { t } = useI18n()
const store = immoStore()
const today = new Date().toISOString().slice(0, 10)
const person = ref(null)
const loading = ref(false)
const saving = ref(false)
const error = ref(null)
const step = ref('edit')
const form = reactive({ first_name: '', last_name: '', name: '', phone: '', email: '', is_change: false, changed_on: today, is_company: false })
const is_create = computed(() => !props.party_id)
const as_person = computed(() => (is_create.value ? !form.is_company : !!person.value?.is_person))
const leave = reactive({ reason: 'left', on: today })

const full = computed(() => (as_person.value ? [form.first_name, form.last_name].map(s => String(s || '').trim()).filter(Boolean).join(' ') : String(form.name || '').trim()))
const name_changed = computed(() => !is_create.value && !!person.value && !!person.value.last_name && full.value !== '' && full.value !== person.value.name)
const valid = computed(() => (as_person.value ? String(form.last_name || '').trim() !== '' : full.value !== '') && (!form.is_change || !!form.changed_on))

async function load() {
    person.value = null
    error.value = null
    step.value = 'edit'
    if (!props.party_id) {
        Object.assign(form, { first_name: '', last_name: '', name: '', phone: '', email: '', is_change: false, changed_on: today, is_company: false })
        person.value = { is_person: true, name: '', former_names: [] }
        return
    }
    loading.value = true
    try {
        const res = await store.immoCall('immo_api_visual_person', { party_id: props.party_id })
        const p = res.person
        Object.assign(form, {
            first_name: p.first_name ?? p.guess?.first_name ?? '', last_name: p.last_name ?? p.guess?.last_name ?? '', name: p.name || '',
            phone: p.phone || '', email: p.email || '', is_change: false, changed_on: today,
        })
        Object.assign(leave, { reason: 'left', on: today })
        person.value = p
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}
watch(() => [props.modelValue, props.party_id], ([open]) => { if (open) load() }, { immediate: true })
watch(() => form.is_company, () => { error.value = null })

async function run(fn, payload) {
    saving.value = true
    error.value = null
    try {
        const res = await store.immoCall(fn, payload)
        emit('saved', res)
        emit('update:modelValue', false)
    } catch (e) {
        error.value = e
    } finally {
        saving.value = false
    }
}
const save = () => run('immo_api_visual_person_save', {
    party_id: props.party_id || undefined, is_company: is_create.value ? form.is_company : undefined, first_name: form.first_name, last_name: form.last_name, name: form.name, phone: form.phone, email: form.email,
    changed_on: name_changed.value && form.is_change ? form.changed_on : undefined,
})
function startLeave() { error.value = null; step.value = 'leave' }
const doLeave = () => run('immo_api_visual_tenant_leave', { contract_id: props.contract_id, party_id: props.party_id, on: leave.on, reason: leave.reason })
</script>

<style scoped>
.pd__title { display: flex; align-items: center; gap: var(--oserp-gap-sm); background: var(--oserp-primary); color: var(--oserp-on-primary, #fff); }
.pd__title-text { min-width: 0; overflow: hidden; text-overflow: ellipsis; }
.pd__row { display: grid; grid-template-columns: 1fr 1fr; gap: var(--oserp-gap); margin-top: var(--oserp-gap); }
.pd__toggle { width: 100%; margin-top: var(--oserp-gap); }
.pd__toggle :deep(.v-btn) { flex: 1 1 0; min-height: 44px; text-transform: none; }
.pd__hint { margin: var(--oserp-gap-xs) 0 var(--oserp-gap); }
.pd__former { margin: var(--oserp-gap) 0 0; padding-left: 1.2em; }
.pd__kinds { display: grid; grid-template-columns: 1fr 1fr; gap: var(--oserp-gap-sm); margin: var(--oserp-gap) 0 var(--oserp-gap-lg); }
.pd__kind { display: flex; flex-direction: column; align-items: center; gap: var(--oserp-gap-xs); padding: var(--oserp-gap); border: 2px solid var(--oserp-border-soft); border-radius: 12px; background: var(--oserp-surface); color: inherit; font: inherit; text-align: center; cursor: pointer; }
.pd__kind--on { border-color: var(--oserp-primary); background: var(--oserp-primary-soft); }
@media (max-width: 520px) { .pd__row, .pd__kinds { grid-template-columns: 1fr; } }
</style>
