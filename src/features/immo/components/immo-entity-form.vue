<!-- src/features/immo/components/immo-entity-form.vue -->
<!--
    Generisches Formular einer Tabelle aus den Metadaten (metaEntity).

    Props:
      entity   Tabellenname (z. B. buildings_immo)
      id       Schlüssel des Datensatzes; leer = Neuanlage
      defaults Vorbelegung bei Neuanlage, z. B. { building_id: 5 }
      mode     'auto' (Standard: create/edit nach id) | 'change' (zum Stichtag ändern)
      effective_on  Vorbelegung des Stichtags im Modus change
      hide     Spalten, die nicht gezeigt werden (z. B. die Verweisspalte einer Unterliste)
      primary  Spalten, die vorn stehen (in dieser Reihenfolge); alles andere liegt eingeklappt unter „Weitere Angaben“.
               Ohne Angabe entscheidet das Formular selbst.
    Events:
      saved(result)   Antwort von entitySave/entityChangeFrom
      cancel
      dirty(bool)
-->
<template>
    <div class="immo-form">
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-if="load_error" type="error" variant="tonal" class="mb-3">
            {{ store.errorText(load_error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <v-form v-else-if="meta && !loading" ref="form_ref" @submit.prevent="save">
            <v-alert v-if="form_error" type="error" variant="tonal" density="compact" class="mb-3">{{ form_error }}</v-alert>
            <v-alert v-if="conflict" type="warning" variant="tonal" density="compact" class="mb-3">{{ t('immo.error.IMMO_CONFLICT') }}</v-alert>
            <immo-prefill-button v-if="!is_change" class="immo-form__prefill" :entity="entity" :id="id" @fill="applyPrefill" />
            <v-text-field
                v-if="is_change"
                v-model="effective_on_value"
                type="date"
                :label="t('immo.change_from.effective_on') + ' *'"
                :error-messages="errors.effective_on"
                :hint="t('immo.change_from.hint')"
                persistent-hint
                class="mb-3"
            />
            <v-row density="compact">
                <v-col v-for="c in shown_columns" :key="c.name" cols="12" :sm="wide(c) ? 12 : 6">
                    <immo-field
                        :column="c"
                        :entity="entity"
                        :model-value="values[c.name]"
                        :label_text="labels[c.name]"
                        :error="errors[c.name]"
                        :disabled="field_disabled(c)"
                        @update:model-value="setValue(c.name, $event)"
                    />
                </v-col>
            </v-row>
            <details v-if="extra_columns.length" class="immo-form__advanced" :open="extra_columns.some(c => errors[c.name])">
                <summary>{{ t('immo.form.advanced') }} ({{ extra_columns.length }})</summary>
                <immo-field
                    v-for="c in extra_columns"
                    :key="c.name"
                    :column="c"
                    :entity="entity"
                    :model-value="values[c.name]"
                    :error="errors[c.name]"
                    :disabled="field_disabled(c)"
                    @update:model-value="setValue(c.name, $event)"
                />
            </details>
            <div class="immo-form__actions">
                <v-spacer />
                <v-btn variant="text" size="large" @click="emit('cancel')">{{ t('immo.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" size="large" type="submit" :loading="saving" :disabled="!can_save">
                    {{ is_change ? t('immo.change_from.apply') : t('immo.save') }}
                </v-btn>
            </div>
        </v-form>
    </div>
</template>

<script setup>
import { computed, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import { immoStore } from '../stores/immo.store.js'
import ImmoField from './immo-field.vue'
import ImmoPrefillButton from './documents/immo-prefill-button.vue'

const props = defineProps({
    entity: { type: String, required: true },
    id: { type: [String, Number], default: null },
    defaults: { type: Object, default: () => ({}) },
    mode: { type: String, default: 'auto' },
    effective_on: { type: String, default: '' },
    hide: { type: Array, default: () => [] },
    primary: { type: Array, default: () => [] },
})
const emit = defineEmits(['saved', 'cancel', 'dirty'])
const { t } = useI18n()
const store = immoStore()

const meta = ref(null)
const access = ref({})
const loading = ref(false)
const saving = ref(false)
const load_error = ref(null)
const form_error = ref('')
const conflict = ref(false)
const form_ref = ref(null)
const values = reactive({})
const original = ref({})
const labels = reactive({})
const errors = reactive({})
const version = ref(null)
const effective_on_value = ref(props.effective_on || '')
const needed = ref([])

const is_new = computed(() => props.id === null || props.id === '' || props.id === undefined)
const is_change = computed(() => props.mode === 'change' && !is_new.value)

const SYSTEM = ['created_at', 'created_by', 'updated_at', 'updated_by', 'is_demo']

const visible_columns = computed(() => {
    const cols = (meta.value?.columns || []).filter(c => {
        if (c.hidden || props.hide.includes(c.name) || SYSTEM.includes(c.name)) return false
        if (c.is_key && c.kind === 'integer' && c.readonly) return false     // serieller Schlüssel
        if (is_new.value && c.readonly) return false
        if (is_change.value && c.readonly) return false
        return true
    })
    // Pflichtfelder zuerst, übrige Reihenfolge der Datenbank
    return [...cols.filter(c => c.required), ...cols.filter(c => !c.required)]
})

// Nicht überladen: gezeigt wird, was man braucht – Pflichtfelder, ausgefüllte Felder und die ersten Alltagsfelder.
// Technik (JSON, Verweise auf interne Vorgänge, Kataloge mit Vorgabe, Sortierung …) liegt eingeklappt unter „Weitere Angaben“.
const TECH = ['extra', 'sort', 'position_no', 'external_ref', 'language', 'country', 'currency', 'valid_to', 'anonymized_on', 'restricted_on', 'source_code']
const MAX_OPTIONAL = 6
const filled = c => { const v = original.value[c.name]; return v !== null && v !== undefined && v !== '' && v !== false }
const technical = c => c.kind === 'json' || c.readonly || TECH.includes(c.name) || /(_unsure|_ref)$/.test(c.name) || (c.kind === 'reference' && !props.defaults?.[c.name]) || (/_code$/.test(c.name))
const split_columns = computed(() => {
    const shown = []
    const extra = []
    let optional = 0
    if (props.primary.length) {
        // feste Auswahl: genau diese Felder vorn, dazu Pflichtfelder, die beim Öffnen leer waren, und Felder mit Fehler
        const by_name = Object.fromEntries(visible_columns.value.map(c => [c.name, c]))
        for (const n of props.primary) if (by_name[n]) shown.push(by_name[n])
        for (const c of visible_columns.value) {
            if (props.primary.includes(c.name)) continue
            if (errors[c.name] || needed.value.includes(c.name)) shown.push(c)
            else extra.push(c)
        }
        return { shown, extra }
    }
    for (const c of visible_columns.value) {
        if (DERIVED[props.entity]?.[c.name]) { extra.push(c); continue }
        if (c.required || errors[c.name] || (!is_new.value && filled(c) && !c.readonly)) { shown.push(c); continue }
        if (technical(c) || optional >= MAX_OPTIONAL) { extra.push(c); continue }
        optional++
        shown.push(c)
    }
    return { shown, extra }
})
const shown_columns = computed(() => split_columns.value.shown)
const extra_columns = computed(() => split_columns.value.extra)

// Abgeleitete Felder tippt niemand doppelt: der volle Name entsteht aus Vor- und Nachname
const DERIVED = {
    party_names_immo: { name: v => [v.first_name, v.last_name].map(x => String(x || '').trim()).filter(Boolean).join(' ') },
}
const filledNow = name => String(values[name] ?? '').trim() !== ''
function applyDerived() {
    const rules = DERIVED[props.entity]
    if (!rules) return
    for (const k of Object.keys(rules)) {
        const v = rules[k](values)
        if (v) values[k] = v
    }
}

const wide = c => ['longtext', 'json', 'list'].includes(c.kind)
const field_disabled = c => c.readonly || (!is_new.value && c.is_key && !is_change.value) || (is_change.value && c.is_key)
const can_save = computed(() => is_new.value ? access.value.create !== false : access.value.update !== false)

async function load() {
    loading.value = true
    load_error.value = null
    form_error.value = ''
    conflict.value = false
    try {
        const m = await store.metaEntity(props.entity)
        meta.value = m.meta
        access.value = m.access || {}
        for (const k of Object.keys(errors)) delete errors[k]
        for (const k of Object.keys(values)) delete values[k]
        for (const k of Object.keys(labels)) delete labels[k]
        if (is_new.value) {
            const today = new Date().toISOString().slice(0, 10)
            for (const c of m.meta.columns) {
                if (c.default_today) values[c.name] = today
                else if (c.default !== null && c.default !== undefined && c.default !== '' && !/[()]/.test(String(c.default))) values[c.name] = c.kind === 'boolean' ? String(c.default) === 'true' : (['integer', 'number', 'money', 'percent'].includes(c.kind) && Number.isFinite(Number(c.default)) ? Number(c.default) : c.default)
            }
            Object.assign(values, props.defaults)
            original.value = {}
        } else {
            const rec = await store.immoCall('entityGet', { entity: props.entity, id: props.id })
            Object.assign(values, rec.values || {})
            Object.assign(labels, rec.labels || {})
            version.value = rec.version
            original.value = JSON.parse(JSON.stringify(rec.values || {}))
        }
        needed.value = m.meta.columns.filter(c => c.required && c.kind !== 'boolean' && (values[c.name] === null || values[c.name] === undefined || values[c.name] === '')).map(c => c.name)
    } catch (e) {
        load_error.value = e
    } finally {
        loading.value = false
    }
}

function setValue(name, v) {
    values[name] = v
    delete errors[name]
    emit('dirty', true)
}

function clientValidate() {
    let ok = true
    for (const c of visible_columns.value) {
        if (c.readonly || (!is_new.value && c.is_key)) continue
        const v = values[c.name]
        const empty = v === null || v === undefined || v === ''
        if (c.required && empty && c.kind !== 'boolean') {
            errors[c.name] = t('immo.error.IMMO_REQUIRED'); ok = false
        }
    }
    if (is_change.value && !effective_on_value.value) {
        errors.effective_on = t('immo.error.IMMO_REQUIRED'); ok = false
    }
    return ok
}

/** Vorschläge aus einem Dokument („Aus Dokument ausfüllen“) in die gleichnamigen Felder übernehmen; gespeichert wird erst mit Speichern */
function applyPrefill({ values: proposed }) {
    const cols = Object.fromEntries((meta.value?.columns || []).filter(c => !c.readonly && !c.hidden).map(c => [c.name, c]))
    for (const key of Object.keys(proposed || {})) {
        const c = cols[key]
        if (!c) continue
        let v = proposed[key]
        if (['integer', 'number', 'money', 'percent'].includes(c.kind) && v !== '' && Number.isFinite(Number(v))) v = Number(v)
        else if (c.kind === 'boolean') v = v === true || v === 'true'
        setValue(key, v)
    }
}

async function save() {
    form_error.value = ''
    conflict.value = false
    for (const k of Object.keys(errors)) delete errors[k]
    applyDerived()
    if (!clientValidate()) return
    saving.value = true
    try {
        let result
        if (is_new.value) {
            const out = {}
            for (const c of visible_columns.value) {
                const v = values[c.name]
                if (v !== null && v !== undefined && v !== '') out[c.name] = v
            }
            for (const k in props.defaults) if (!(k in out) && props.defaults[k] != null) out[k] = props.defaults[k]
            result = await store.immoCall('entitySave', { entity: props.entity, values: out })
        } else {
            const diff = {}
            for (const c of visible_columns.value) {
                if (c.readonly || c.is_key) continue
                if (JSON.stringify(values[c.name] ?? null) !== JSON.stringify(original.value[c.name] ?? null)) diff[c.name] = values[c.name] ?? null
            }
            if (is_change.value) {
                result = await store.immoCall('entityChangeFrom', { entity: props.entity, id: props.id, effective_on: effective_on_value.value, values: diff, version: version.value })
            } else if (!Object.keys(diff).length) {
                toast.info(t('immo.nothing_changed'))
                emit('saved', { changed: false })
                return
            } else {
                result = await store.immoCall('entitySave', { entity: props.entity, id: props.id, values: diff, version: version.value })
            }
        }
        toast.success(t('immo.saved'))
        emit('dirty', false)
        emit('saved', result)
    } catch (e) {
        const fe = store.fieldErrors(e)
        Object.assign(errors, fe)
        if (e.code === 'IMMO_CONFLICT' || e.code === 'IMMO_LOCKED') conflict.value = e.code === 'IMMO_CONFLICT'
        if (!Object.keys(fe).length || e.code === 'IMMO_LOCKED') form_error.value = store.errorText(e)
        else form_error.value = t('immo.check_fields')
    } finally {
        saving.value = false
    }
}

watch(() => [props.entity, props.id, props.mode], load, { immediate: true })
</script>

<style scoped>
.immo-form__advanced { margin-top: var(--oserp-gap-lg); }
.immo-form__advanced summary { cursor: pointer; min-height: 40px; color: var(--oserp-primary); font-weight: 600; margin-bottom: var(--oserp-gap-sm); }
.immo-form__actions { display: flex; gap: var(--oserp-gap-sm); margin-top: var(--oserp-gap-lg); }
</style>
