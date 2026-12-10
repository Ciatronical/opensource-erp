<!-- src/features/immo/components/documents/immo-ai-consent.vue -->
<!--
    KI-Einwilligung und Auftragsverarbeitung (Datenschutz), bevor das erste Dokument an einen KI-Dienst geht.
    Zeigt Schalter, Einwilligung und Vertrag, den Einwilligungstext und die fehlenden Schritte.
    Ohne Freigabe bleibt alles von Hand nutzbar – die KI ist nie Voraussetzung.

    Props: owner_id (Eigentümer; leer = für den ganzen Mandanten), compact (nur Kurzzeile)
    Events: status({ ok, missing[], provider_code, is_external })
-->
<template>
    <div class="immo-ai">
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-else-if="error" type="warning" variant="tonal" density="compact">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <template v-else-if="info">
            <v-alert v-if="status.ok" type="success" variant="tonal" density="compact" icon="mdi-shield-check-outline">
                {{ t('immo.documents.ai.ready', { provider: provider_name }) }}
                <template v-if="can_manage && consent" #append>
                    <v-btn size="small" variant="text" :loading="busy" @click="revoke">{{ t('immo.documents.ai.revoke') }}</v-btn>
                </template>
            </v-alert>
            <template v-else>
                <v-alert type="info" variant="tonal" density="compact" icon="mdi-shield-lock-outline">
                    <strong>{{ t('immo.documents.ai.off_title') }}</strong><br>
                    {{ t('immo.documents.ai.off_text') }}
                </v-alert>
                <p v-if="compact" class="immo-ai__hint"><router-link :to="{ name: 'immo-documents', query: { tab: 'ai' } }">{{ t('immo.documents.ai.to_setup') }}</router-link></p>
                <ul v-if="!compact" class="immo-ai__steps">
                    <li :class="{ 'immo-ai__step--ok': status.enabled }"><v-icon :icon="status.enabled ? 'mdi-check-circle' : 'mdi-circle-outline'" size="small" /> {{ t('immo.documents.ai.step_switch') }}
                        <router-link v-if="!status.enabled" :to="{ name: 'immo-settings', query: { tab: 'settings' } }">{{ t('immo.documents.ai.to_settings') }}</router-link>
                    </li>
                    <li :class="{ 'immo-ai__step--ok': !missing.includes('AI-CONSENT-MISSING') }"><v-icon :icon="missing.includes('AI-CONSENT-MISSING') ? 'mdi-circle-outline' : 'mdi-check-circle'" size="small" /> {{ t('immo.documents.ai.step_consent') }}</li>
                    <li v-if="status.is_external" :class="{ 'immo-ai__step--ok': !missing.includes('AI-AGREEMENT-MISSING') }"><v-icon :icon="missing.includes('AI-AGREEMENT-MISSING') ? 'mdi-circle-outline' : 'mdi-check-circle'" size="small" /> {{ t('immo.documents.ai.step_agreement', { provider: provider_name }) }}</li>
                </ul>
                <template v-if="!compact && can_manage">
                    <details v-if="info.text && missing.includes('AI-CONSENT-MISSING')" class="immo-ai__text" open>
                        <summary>{{ info.text.title }}</summary>
                        <p>{{ info.text.body }}</p>
                        <p class="immo-ai__legal">{{ t('immo.documents.ai.legal_ref') }}: {{ info.text.legal_ref }}</p>
                        <v-alert v-if="info.text.needs_review" type="warning" variant="tonal" density="compact">{{ t('immo.documents.ai.needs_review') }}</v-alert>
                    </details>
                    <div v-if="missing.includes('AI-CONSENT-MISSING')" class="immo-ai__accept">
                        <v-checkbox v-model="read" :label="t('immo.documents.ai.read')" hide-details />
                        <v-checkbox v-model="tenant_wide" :label="t('immo.documents.ai.tenant_wide')" hide-details />
                        <v-btn color="primary" variant="flat" size="small" :disabled="!read" :loading="busy" @click="accept">{{ t('immo.documents.ai.accept') }}</v-btn>
                    </div>
                    <div v-if="status.is_external && missing.includes('AI-AGREEMENT-MISSING')" class="immo-ai__avv">
                        <p class="immo-ai__hint">{{ t('immo.documents.ai.agreement_hint') }}</p>
                        <v-row density="compact">
                            <v-col cols="12" sm="6"><v-select v-model="agreement.transfer_basis_code" :items="bases" item-title="title" item-value="value" :label="t('immo.documents.ai.basis')" /></v-col>
                            <v-col cols="12" sm="6"><v-text-field v-model="agreement.signed_on" type="date" :label="t('immo.documents.ai.signed_on')" /></v-col>
                        </v-row>
                        <v-btn color="primary" variant="flat" size="small" :disabled="!agreement.transfer_basis_code || !agreement.signed_on" :loading="busy" @click="saveAgreement">{{ t('immo.documents.ai.save_agreement') }}</v-btn>
                    </div>
                </template>
                <p v-else-if="!compact" class="immo-ai__hint">{{ t('immo.documents.ai.ask_manager') }}</p>
            </template>
        </template>
    </div>
</template>

<script setup>
import { computed, onMounted, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import { immoStore } from '../../stores/immo.store.js'
import { catLabel } from '../../composables/useImmoCatalog.js'

const props = defineProps({ owner_id: { type: [Number, String], default: null }, compact: { type: Boolean, default: false } })
const emit = defineEmits(['status'])
const { t } = useI18n()
const store = immoStore()

const info = ref(null)
const loading = ref(false)
const error = ref(null)
const busy = ref(false)
const read = ref(false)
const tenant_wide = ref(false)
const bases = ref([])
const agreement = reactive({ transfer_basis_code: null, signed_on: '' })

const status = computed(() => info.value?.status || { ok: false, missing: [] })
const missing = computed(() => status.value.missing || [])
const consent = computed(() => (info.value?.consents || [])[0] || null)
const can_manage = computed(() => store.can('consent.manage'))
const provider_name = computed(() => catLabel('ai_providers_immo', status.value.provider_code, status.value.provider_code || ''))
const owner = computed(() => (props.owner_id ? Number(props.owner_id) : undefined))

async function load() {
    loading.value = true
    error.value = null
    try {
        info.value = await store.immoCall('immoAiConsentGet', { owner_id: owner.value, scope: 'document_upload' })
        emit('status', { ...status.value })
    } catch (e) {
        error.value = e
        emit('status', { ok: false, missing: [], unavailable: true })
    } finally {
        loading.value = false
    }
}

async function loadBases() {
    try {
        const res = await store.immoCall('entityList', { entity: 'data_transfer_bases_immo', limit: 50, columns: ['code', 'name'] })
        bases.value = (res.rows || []).map(r => ({ value: r.key, title: catLabel('data_transfer_bases_immo', r.key, r.label) }))
    } catch { bases.value = [] }
}

async function accept() {
    busy.value = true
    try {
        await store.immoCall('immoAiConsentAccept', { owner_id: owner.value, scope: 'document_upload', tenant_wide: tenant_wide.value })
        toast.success(t('immo.documents.ai.accepted'))
        read.value = false
        await load()
    } catch (e) { store.showError(e) } finally { busy.value = false }
}

async function saveAgreement() {
    busy.value = true
    try {
        await store.immoCall('immoAiAgreementSave', {
            owner_id: owner.value, provider_code: status.value.provider_code, agreement_kind: 'avv',
            transfer_basis_code: agreement.transfer_basis_code, signed_on: agreement.signed_on, valid_from: agreement.signed_on,
        })
        toast.success(t('immo.documents.ai.agreement_saved'))
        await load()
    } catch (e) { store.showError(e) } finally { busy.value = false }
}

async function revoke() {
    if (!consent.value) return
    busy.value = true
    try {
        await store.immoCall('immoAiConsentRevoke', { consent_id: consent.value.id })
        toast.success(t('immo.documents.ai.revoked'))
        await load()
    } catch (e) { store.showError(e) } finally { busy.value = false }
}

onMounted(() => { load(); if (!props.compact) loadBases() })
watch(() => props.owner_id, load)
defineExpose({ reload: load })
</script>

<style scoped>
.immo-ai__steps { list-style: none; padding: 0; margin: var(--oserp-gap-sm) 0; display: grid; gap: var(--oserp-gap-xs); }
.immo-ai__step--ok { color: var(--oserp-text-muted); }
.immo-ai__text { margin: var(--oserp-gap-sm) 0; padding: var(--oserp-gap-sm); background: var(--oserp-surface-soft); border-radius: var(--oserp-radius-sm); }
.immo-ai__text summary { cursor: pointer; font-weight: 600; }
.immo-ai__legal, .immo-ai__hint { color: var(--oserp-text-muted); font-size: 0.9em; }
.immo-ai__accept, .immo-ai__avv { margin-top: var(--oserp-gap-sm); }
</style>
