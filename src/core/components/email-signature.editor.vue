<!-- src/core/components/email-signature.editor.vue -->
<!--
    E-Mail-Signatur mit Impressum: zeigt, was unter jeder E-Mail steht.

    Ohne Zutun gilt die Standardvorlage aus den Firmendaten. Was im Impressum
    noch fehlt, wird direkt darunter eingetragen und gilt für die ganze Firma.
    „Anpassen“ öffnet den Editor; Platzhalter kommen aus einem Menü, niemand
    muss sie auswendig kennen. Platzhalter setzt allein die Datenbank ein
    (email_signature), auch für die Vorschau — so stimmt sie mit dem Versand überein.

    Benutzt von der Benutzerkonfiguration und vom Verfassen-Dialog.
    saved: Signatur oder Firmenangaben geändert, Nutzlast = Antwort von getEmailSignature
-->
<template>
    <div class="mail-signature">
        <v-alert v-if="!data && failed" type="error" variant="tonal" density="compact">
            {{ t('EmailSignature.loadFailed') }}
            <template #append>
                <v-btn size="small" variant="text" @click="load">{{ t('EmailSignature.retry') }}</v-btn>
            </template>
        </v-alert>
        <v-progress-linear v-else-if="!data" indeterminate color="primary" />
        <template v-else>
            <div class="mail-signature__hint">{{ t('EmailSignature.intro') }}</div>

            <!-- Vorschau: so kommt sie beim Empfänger an -->
            <div class="mail-signature__paper">
                <email-body-frame :html="data.html" :title="t('EmailSignature.preview')" />
            </div>

            <v-alert v-if="!data.has_imprint" type="warning" variant="tonal" density="compact">
                {{ t('EmailSignature.noImprint') }}
                <template #append>
                    <v-btn size="small" variant="text" @click="addImprint">{{ t('EmailSignature.addImprint') }}</v-btn>
                </template>
            </v-alert>

            <!-- Fehlende Firmenangaben: hier eintragen statt erst die Firmenkonfiguration suchen -->
            <div v-if="companyOpen" class="mail-signature__company">
                <div>
                    <strong>{{ t(openFields.length ? 'EmailSignature.missingTitle' : 'EmailSignature.companyTitle') }}</strong>
                    <div class="mail-signature__hint">{{ t('EmailSignature.companyHint') }}</div>
                </div>
                <div class="mail-signature__fields">
                    <v-text-field
                        v-for="field in companyFields"
                        :key="field.key"
                        v-model="company[field.key]"
                        :label="field.label"
                        :placeholder="field.placeholder"
                        :prepend-inner-icon="field.icon"
                        variant="outlined"
                        density="compact"
                        hide-details
                        @blur="saveCompany(field.key)"
                        @keydown.enter="$event.target.blur()"
                    />
                </div>
                <div v-if="masterMissing.length" class="mail-signature__hint">
                    {{ t('EmailSignature.masterMissing', { fields: masterMissing.join(', ') }) }}
                    <router-link :to="{ name: 'client-defaults', query: { tab: 'company' } }">{{ t('EmailSignature.toCompany') }}</router-link>
                </div>
            </div>

            <!-- Eigene Vorlage -->
            <html-editor-component v-if="editing" v-model="template" :min-height="140" :max-height="320">
                <template #toolbar-end="{ editor }">
                    <v-menu>
                        <template #activator="{ props: menuProps }">
                            <v-btn v-bind="menuProps" size="small" variant="tonal" color="primary" prepend-icon="mdi-code-braces" append-icon="mdi-menu-down">
                                {{ t('EmailSignature.placeholders') }}
                            </v-btn>
                        </template>
                        <v-list density="compact">
                            <v-list-item
                                v-for="item in placeholders"
                                :key="item.key"
                                :title="item.label"
                                :subtitle="item.value"
                                @click="editor.chain().focus().insertContent(`{{${item.key}}}`).run()"
                            />
                        </v-list>
                    </v-menu>
                </template>
            </html-editor-component>

            <div class="mail-signature__actions">
                <template v-if="editing">
                    <v-btn color="primary" variant="flat" :loading="saving" @click="save(template)">{{ t('EmailSignature.save') }}</v-btn>
                    <v-btn variant="text" @click="cancelEdit">{{ t('EmailSignature.cancel') }}</v-btn>
                </template>
                <template v-else>
                    <v-btn variant="tonal" color="primary" prepend-icon="mdi-pencil-outline" @click="startEdit">{{ t('EmailSignature.edit') }}</v-btn>
                    <v-btn v-if="!companyOpen" variant="text" prepend-icon="mdi-domain" @click="showCompany = true">{{ t('EmailSignature.companyEdit') }}</v-btn>
                </template>
                <v-btn v-if="data.own" variant="text" prepend-icon="mdi-restore" :disabled="saving" @click="save('')">{{ t('EmailSignature.reset') }}</v-btn>
            </div>
        </template>
    </div>
</template>

<script setup>
import { ref, reactive, computed, watch, onMounted, onBeforeUnmount } from 'vue'
import axios from 'axios'
import { useI18n } from 'vue-i18n'
import { oserpStore } from '@/core/stores/oserp.store.js'
import * as toast from '@/core/utils/toasts.js'
import HtmlEditorComponent from '@/core/components/html.editor.component.vue'
import EmailBodyFrame from '@/core/views/email/components/email-body-frame.vue'

const emit = defineEmits(['saved'])
const { t } = useI18n()
const store = oserpStore()

// Angaben in defaults_oserp, die hier gepflegt werden (Platzhalter → Schlüssel)
const COMPANY_KEYS = { geschaeftsfuehrer: 'company_ceo', register: 'company_register', telefon: 'company_phone', website: 'company_homepage' }

const data = ref(null)
const failed = ref(false)
const company = reactive({ geschaeftsfuehrer: '', register: '', telefon: '', website: '' })
const showCompany = ref(false)
const editing = ref(false)
const saving = ref(false)
const template = ref('')
let previewTimer = null
let previewRun = 0

const labels = computed(() => ({
    impressum: t('EmailSignature.fields.imprint'),
    name: t('EmailSignature.fields.name'),
    firma: t('EmailSignature.fields.company'),
    strasse: t('EmailSignature.fields.street'),
    plz: t('EmailSignature.fields.zipcode'),
    ort: t('EmailSignature.fields.city'),
    telefon: t('EmailSignature.fields.phone'),
    email: t('EmailSignature.fields.email'),
    website: t('EmailSignature.fields.website'),
    geschaeftsfuehrer: data.value?.ceo_label || t('EmailSignature.fields.ceo'),
    register: t('EmailSignature.fields.register'),
    ustid: t('EmailSignature.fields.vatId'),
}))

const placeholders = computed(() => Object.entries(labels.value).map(([key, label]) => ({
    key, label,
    value: key === 'impressum' ? t('EmailSignature.imprintHint') : (data.value?.values?.[key] || t('EmailSignature.notSet')),
})))

const companyFields = computed(() => [
    { key: 'geschaeftsfuehrer', icon: 'mdi-account-tie-outline', label: labels.value.geschaeftsfuehrer, placeholder: 'Max Mustermann' },
    { key: 'register', icon: 'mdi-scale-balance', label: labels.value.register, placeholder: t('EmailSignature.registerExample') },
    { key: 'telefon', icon: 'mdi-phone-outline', label: labels.value.telefon, placeholder: '' },
    { key: 'website', icon: 'mdi-web', label: labels.value.website, placeholder: 'www.example.com' },
])

const missing = computed(() => data.value?.missing || [])
const openFields = computed(() => missing.value.filter(key => key in COMPANY_KEYS))
// Name, Anschrift und USt-IdNr. stehen in den Firmenstammdaten
const masterMissing = computed(() => missing.value.filter(key => !(key in COMPANY_KEYS)).map(key => labels.value[key]))
const companyOpen = computed(() => showCompany.value || missing.value.length > 0)

async function call(payload) {
    const resp = await axios.post('/api/email/', payload)
    if (!resp.data.success) throw new Error(resp.data.payload?.message || resp.data.text)
    return resp.data.payload
}

function apply(result) {
    data.value = result
    for (const key of Object.keys(COMPANY_KEYS)) company[key] = result.values?.[key] || ''
}

async function load() {
    failed.value = false
    try {
        apply(await call({ action: 'getEmailSignature' }))
    } catch (err) {
        failed.value = true
        toast.error(err.message || String(err))
    }
}

async function saveCompany(key) {
    const value = company[key].trim()
    if (value === (data.value.values?.[key] || '')) return
    // Offen lassen: das Feld verschwände sonst, sobald die letzte Angabe da ist
    showCompany.value = true
    try {
        const payload = { action: 'saveEmailImprint', values: { [key]: value } }
        if (editing.value) payload.template = template.value
        const result = await call(payload)
        // Nur die Anzeige erneuern — im nächsten Feld wird womöglich schon getippt
        data.value = { ...result, own: data.value.own }
        const config = store.session?.company_config
        if (config) config.defaults_oserp = { ...(config.defaults_oserp || {}), [COMPANY_KEYS[key]]: value }
        if (!editing.value) emit('saved', data.value)
        toast.success(t('EmailSignature.companySaved'))
    } catch (err) {
        toast.error(err.message || String(err))
    }
}

function startEdit() {
    template.value = data.value.template
    editing.value = true
}

function cancelEdit() {
    editing.value = false
    clearTimeout(previewTimer)
    previewRun++
    load()
}

/** Impressum-Platzhalter ans Ende der Vorlage setzen und gleich speichern bzw. im Editor zeigen */
function addImprint() {
    const base = editing.value ? template.value : data.value.template
    const next = base.replace(/(<p>\s*<\/p>\s*)+$/, '') + '<p>{{impressum}}</p>'
    if (editing.value) template.value = next
    else save(next)
}

async function save(value) {
    saving.value = true
    clearTimeout(previewTimer)
    previewRun++
    try {
        apply(await call({ action: 'saveEmailSignature', signature: value }))
        editing.value = false
        emit('saved', data.value)
        toast.success(t(value ? 'EmailSignature.saved' : 'EmailSignature.resetDone'))
    } catch (err) {
        toast.error(err.message || String(err))
    } finally {
        saving.value = false
    }
}

// Vorschau beim Tippen, mit kurzer Pause; ältere Antworten verfallen
watch(template, (value) => {
    if (!editing.value) return
    clearTimeout(previewTimer)
    previewTimer = setTimeout(async () => {
        const run = ++previewRun
        try {
            const result = await call({ action: 'getEmailSignature', template: value })
            if (run === previewRun) data.value = { ...result, own: data.value.own }
        } catch { /* Vorschau bleibt auf dem letzten Stand */ }
    }, 350)
})

onMounted(load)
onBeforeUnmount(() => clearTimeout(previewTimer))
</script>

<style scoped>
.mail-signature {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap);
}

.mail-signature__hint {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

/* Wie beim Empfänger: helles Blatt, auch im Dunkelmodus */
.mail-signature__paper {
    background: var(--oserp-paper);
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius-sm);
    overflow: hidden;
}

.mail-signature__company {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap);
    background: var(--oserp-primary-faint);
    border-radius: var(--oserp-radius-sm);
}

.mail-signature__fields {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(min(100%, 240px), 1fr));
    gap: var(--oserp-gap);
}

.mail-signature__actions {
    display: flex;
    flex-wrap: wrap;
    gap: var(--oserp-gap-sm);
}
</style>
