<!-- src/features/immo/components/documents/immo-prefill-button.vue -->
<!--
    Knopf „Aus Dokument ausfüllen“ für beliebige Formulare. Dokument wählen (oder neu hochladen), Vorschlag mit Quelle,
    Vertrauen und Zitat ansehen, die gewünschten Felder ankreuzen – sie werden ins Formular übernommen, aber noch nicht
    gespeichert. Gespeichert wird erst mit dem Speichern-Knopf des Formulars.

    Props:
      entity     Tabelle des Formulars (z. B. contracts_immo); daraus ergibt sich das Formular der Vorbelegung
      form_code  Formular der Vorbelegung ausdrücklich (sonst aus entity)
      id         Datensatz (leer bei Neuanlage)
    Events: fill({ values, fields, applied, skipped }) – values: Schlüssel -> Wert der angekreuzten Felder
-->
<template>
    <span v-if="available" class="immo-pf">
        <v-btn size="small" variant="tonal" prepend-icon="mdi-file-search-outline" data-test="prefill-open" @click="open = true">{{ t('immo.documents.prefill.button') }}</v-btn>
        <v-dialog v-model="open" max-width="760" scrollable :fullscreen="display.smAndDown.value">
            <v-card>
                <v-card-title class="d-flex align-center">{{ t('immo.documents.prefill.title') }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="open = false" /></v-card-title>
                <v-card-text>
                    <p class="immo-pf__hint">{{ t('immo.documents.prefill.hint') }}</p>
                    <v-autocomplete v-model="picked" v-model:search="search" :items="hits" item-title="label" item-value="key" return-object no-filter clearable :label="t('immo.documents.prefill.document')" :no-data-text="t('immo.documents.link.no_hits')" data-test="prefill-doc" @update:model-value="run" />
                    <v-file-input v-model="upload_file" :label="t('immo.documents.prefill.upload')" prepend-icon="" prepend-inner-icon="mdi-paperclip" accept="application/pdf,image/*,text/plain" show-size @update:model-value="do_upload" />
                    <v-progress-linear v-if="busy" indeterminate />
                    <v-alert v-if="error" type="warning" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
                    <template v-if="result">
                        <v-alert v-if="result.job" type="info" variant="tonal" density="compact" class="mb-2">{{ t('immo.documents.prefill.job') }}</v-alert>
                        <ul class="immo-pf__fields">
                            <li v-for="f in result.fields" :key="f.key" class="immo-pf__field" :class="{ 'immo-pf__field--empty': f.value === undefined || f.value === null }">
                                <v-checkbox-btn v-model="checked[f.key]" :disabled="f.value === undefined || f.value === null" :aria-label="f.label" />
                                <div class="immo-pf__body">
                                    <strong>{{ f.label }}</strong>
                                    <span v-if="f.value !== undefined && f.value !== null" class="immo-pf__value">{{ f.value }}</span>
                                    <span v-else class="immo-pf__none">{{ t('immo.documents.prefill.no_value') }}</span>
                                    <span v-if="f.differs_from_current && f.current_value != null" class="immo-pf__meta">{{ t('immo.documents.review.current', { value: f.current_value }) }}</span>
                                    <span v-if="f.source && f.source.startsWith('extraction')" class="immo-pf__meta">
                                        {{ t('immo.documents.prefill.from_document') }}<template v-if="f.page">, {{ t('immo.documents.prefill.page', { n: f.page }) }}</template><template v-if="f.confidence != null">, {{ t('immo.documents.review.conf_' + (Number(f.confidence) >= 0.9 ? 'sure' : Number(f.confidence) >= 0.7 ? 'check' : 'low'), { value: formatPercent(Number(f.confidence) * 100) }) }}</template><template v-if="f.quote">: „{{ f.quote }}“</template>
                                    </span>
                                    <span v-else-if="f.source === 'current'" class="immo-pf__meta">{{ t('immo.documents.prefill.from_current') }}</span>
                                    <v-chip v-if="f.is_legal_critical && f.value != null" size="x-small" variant="tonal" color="warning" prepend-icon="mdi-scale-balance">{{ t('immo.documents.review.legal_critical') }}</v-chip>
                                </div>
                            </li>
                        </ul>
                        <p v-if="result.missing?.length" class="immo-pf__hint">{{ t('immo.documents.prefill.missing', { list: missing_names }) }}</p>
                    </template>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn variant="text" @click="open = false">{{ t('immo.cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :disabled="!selected_count" data-test="prefill-apply" @click="apply">{{ t('immo.documents.prefill.apply', { n: selected_count }) }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </span>
</template>

<script setup>
import { computed, onMounted, reactive, ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatPercent } from '../../composables/useImmoFormat.js'
import { loadEntityTypes } from '../../composables/useImmoRefs.js'
import { searchDocuments, uploadDocument } from './documents.lib.js'

const props = defineProps({
    entity: { type: String, default: '' },
    form_code: { type: String, default: '' },
    id: { type: [Number, String], default: null },
})
const emit = defineEmits(['fill'])
const { t } = useI18n()
const display = useDisplay()
const store = immoStore()

const code = ref(props.form_code)
const open = ref(false)
const search = ref('')
const hits = ref([])
const picked = ref(null)
const upload_file = ref(null)
const busy = ref(false)
const error = ref(null)
const result = ref(null)
const checked = reactive({})
let timer = null

const available = computed(() => !!code.value && store.can('document.read'))
const selected_count = computed(() => (result.value?.fields || []).filter(f => checked[f.key] && f.value != null).length)
const missing_names = computed(() => (result.value?.missing || []).map(k => (result.value.fields || []).find(f => f.key === k)?.label || k).join(', '))

async function resolveForm() {
    if (props.form_code) { code.value = props.form_code; return }
    if (!props.entity) return
    try {
        await loadEntityTypes()
        const type = Object.values(await loadEntityTypes()).find(x => x.table_name === props.entity)
        if (!type) return
        const res = await store.immoCall('entityList', { entity: 'form_definitions_immo', limit: 100, columns: ['code', 'entity_type_code', 'active'], filter: [{ column: 'entity_type_code', op: 'eq', value: type.code }] })
        code.value = (res.rows || []).find(r => r.values.active !== false)?.values.code || ''
    } catch { code.value = '' }
}

watch(search, (v) => {
    clearTimeout(timer)
    timer = setTimeout(async () => {
        try { hits.value = await searchDocuments(v || '') } catch { hits.value = [] }
    }, 250)
})

async function run(item) {
    result.value = null
    error.value = null
    if (!item) return
    busy.value = true
    try {
        const entity = props.id ? { id: Number(props.id) } : {}
        const res = await store.immoCall('immoFormsPrefill', { form_code: code.value, entity, document_ids: [Number(item.key)] })
        result.value = res
        for (const k of Object.keys(checked)) delete checked[k]
        // sichere Vorschläge aus dem Dokument sind vorgewählt, rechtlich kritische bleiben bewusst ungewählt
        for (const f of res.fields || []) checked[f.key] = f.value != null && f.source !== 'current' && !f.is_legal_critical && Number(f.confidence ?? 1) >= 0.9
    } catch (e) { error.value = e } finally { busy.value = false }
}

async function do_upload(files) {
    const file = Array.isArray(files) ? files[0] : files
    if (!file) return
    busy.value = true
    try {
        const out = await uploadDocument(file, {})
        picked.value = { key: out.document_id, label: file.name }
        hits.value = [picked.value]
        await run(picked.value)
    } catch (e) { error.value = e; busy.value = false }
}

function apply() {
    const values = {}
    const applied = []
    for (const f of result.value.fields || []) if (checked[f.key] && f.value != null) { values[f.key] = f.value; applied.push(f) }
    emit('fill', { values, fields: result.value.fields || [], applied, skipped: (result.value.fields || []).filter(f => !(f.key in values)) })
    open.value = false
}

onMounted(resolveForm)
watch(() => [props.entity, props.form_code], resolveForm)
</script>

<style scoped>
.immo-pf { display: block; margin-bottom: var(--oserp-gap-sm); }
.immo-pf__hint, .immo-pf__meta { color: var(--oserp-text-muted); font-size: 0.85em; }
.immo-pf__fields { list-style: none; margin: var(--oserp-gap-sm) 0; padding: 0; }
.immo-pf__field { display: flex; align-items: flex-start; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-xs) 0; border-bottom: 1px solid var(--oserp-border-soft); }
.immo-pf__field--empty { opacity: 0.6; }
.immo-pf__body { display: flex; flex-direction: column; min-width: 0; overflow-wrap: anywhere; }
.immo-pf__none { color: var(--oserp-text-muted); }
</style>
