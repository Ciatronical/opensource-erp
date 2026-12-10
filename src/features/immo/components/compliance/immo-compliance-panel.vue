<!-- src/features/immo/components/compliance/immo-compliance-panel.vue -->
<!--
    Rechtsprüfung eines Vorgangs (A14): Befunde nach Schwere, Rechtsgrundlage, Folge, Abhilfe-Link,
    Bestätigung warnender Befunde mit Begründung, nicht geprüfte und abgeschaltete Regeln, erneut prüfen.

      sperrend  – nicht überspringbar, muss behoben werden
      warnend   – nur mit Begründung bestätigbar (Benutzer und Zeit werden festgehalten)
      Hinweis   – nur zur Kenntnis

    Props: entity_type, entity_id, rule_code (Regel hervorheben), auto_run (beim Öffnen prüfen)
    Events: status({ blocking, warning_open, can_finalize })
-->
<template>
    <div class="immo-comp">
        <div class="immo-comp__bar">
            <div class="immo-comp__counts">
                <v-chip size="small" variant="flat" :color="counts.blocking ? 'error' : undefined">{{ t('immo.compliance.blocking', { n: counts.blocking || 0 }) }}</v-chip>
                <v-chip size="small" variant="flat" :color="counts.warning_open ? 'warning' : undefined">{{ t('immo.compliance.warning_open', { n: counts.warning_open || 0 }) }}</v-chip>
                <v-chip size="small" variant="tonal">{{ t('immo.compliance.warning_confirmed', { n: counts.warning_confirmed || 0 }) }}</v-chip>
                <v-chip size="small" variant="tonal">{{ t('immo.compliance.info', { n: counts.info || 0 }) }}</v-chip>
            </div>
            <v-btn variant="tonal" size="small" prepend-icon="mdi-shield-check-outline" :loading="running" @click="run">
                {{ last_run ? t('immo.compliance.run_again') : t('immo.compliance.run') }}
            </v-btn>
        </div>
        <p v-if="last_run" class="immo-comp__last">
            {{ t('immo.compliance.last_run', { when: formatDateTime(last_run.run_at), n: last_run.rules_checked }) }}
        </p>

        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <template v-else>
            <v-alert v-if="!last_run" type="info" variant="tonal" density="compact" class="mb-3">{{ t('immo.compliance.never_run') }}</v-alert>
            <v-alert v-else-if="!findings.length" type="success" variant="tonal" density="compact" class="mb-3">{{ t('immo.compliance.all_clear') }}</v-alert>

            <ul class="immo-comp__list">
                <li v-for="f in findings" :key="f.id" class="immo-comp__finding" :class="[`immo-comp__finding--${f.severity_code}`, { 'immo-comp__finding--hl': rule_code && f.rule_code === rule_code }]">
                    <div class="immo-comp__head">
                        <v-icon :icon="severity_icon(f.severity_code)" :color="severity_color(f.severity_code)" size="small" />
                        <span class="immo-comp__title">{{ f.rule_name }}</span>
                        <v-chip size="x-small" variant="tonal" :color="severity_color(f.severity_code)">{{ catLabel('compliance_severities_immo', f.severity_code, f.severity_code) }}</v-chip>
                        <v-chip v-if="f.status_code === 'confirmed'" size="x-small" variant="flat" color="success">{{ t('immo.compliance.confirmed') }}</v-chip>
                    </div>
                    <p class="immo-comp__msg">{{ f.message }}</p>
                    <dl class="immo-comp__facts">
                        <template v-if="f.legal_ref"><dt>{{ t('immo.compliance.legal_ref') }}</dt><dd>{{ f.legal_ref }}</dd></template>
                        <template v-if="f.consequence"><dt>{{ t('immo.compliance.consequence') }}</dt><dd>{{ f.consequence }}</dd></template>
                        <template v-if="f.subject_entity_type && f.subject_entity_id">
                            <dt>{{ t('immo.compliance.remedy') }}</dt>
                            <dd><immo-ref-link :entity_type="f.subject_entity_type" :entity_id="f.subject_entity_id" /></dd>
                        </template>
                    </dl>
                    <p v-if="f.severity_code === 'blocking'" class="immo-comp__hint immo-comp__hint--block">{{ t('immo.compliance.blocking_hint') }}</p>

                    <div v-if="f.status_code === 'confirmed'" class="immo-comp__confirmed">
                        {{ t('immo.compliance.confirmed_by', { who: '#' + f.confirmed_by, when: formatDateTime(f.confirmed_at) }) }}
                        <span v-if="f.confirmation_reason">: „{{ f.confirmation_reason }}“</span>
                    </div>
                    <div v-else-if="f.confirmable && f.status_code === 'open'" class="immo-comp__confirm">
                        <template v-if="confirming === f.id">
                            <v-textarea v-model="reason" :label="t('immo.compliance.reason')" :hint="t('immo.compliance.reason_hint', { n: min_reason })" persistent-hint rows="2" auto-grow :error-messages="reason_error" />
                            <div class="immo-comp__actions">
                                <v-btn variant="text" size="small" @click="confirming = null">{{ t('immo.cancel') }}</v-btn>
                                <v-btn color="warning" variant="flat" size="small" :loading="saving" @click="confirm(f)">{{ t('immo.compliance.confirm_do') }}</v-btn>
                            </div>
                        </template>
                        <v-btn v-else variant="tonal" size="small" color="warning" @click="startConfirm(f)">{{ t('immo.compliance.confirm') }}</v-btn>
                    </div>
                    <details v-if="f.details && Object.keys(f.details).length" class="immo-comp__details">
                        <summary>{{ t('immo.compliance.details') }}</summary>
                        <pre>{{ JSON.stringify(f.details, null, 2) }}</pre>
                    </details>
                </li>
            </ul>

            <details v-if="not_checked.length" class="immo-comp__rules">
                <summary>{{ t('immo.compliance.not_checked', { n: not_checked.length }) }}</summary>
                <p class="immo-comp__hint">{{ t('immo.compliance.not_checked_hint') }}</p>
                <ul><li v-for="r in not_checked" :key="r.code"><code>{{ r.code }}</code> {{ r.name }}</li></ul>
            </details>
            <details v-if="disabled.length" class="immo-comp__rules">
                <summary>{{ t('immo.compliance.disabled', { n: disabled.length }) }}</summary>
                <ul><li v-for="r in disabled" :key="r.code"><code>{{ r.code }}</code> {{ r.name }}<span v-if="r.reason"> – {{ r.reason }}</span></li></ul>
            </details>
        </template>
    </div>
</template>

<script setup>
import { catItems, catLabel } from '../../composables/useImmoCatalog.js'
import { computed, onMounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDateTime } from '../../composables/useImmoFormat.js'
import ImmoRefLink from '../immo-ref-link.vue'

const props = defineProps({
    entity_type: { type: String, required: true },
    entity_id: { type: [Number, String], required: true },
    rule_code: { type: String, default: '' },
    auto_run: Boolean,
})
const emit = defineEmits(['status'])
const { t } = useI18n()
const store = immoStore()

const data = ref(null)
const loading = ref(false)
const running = ref(false)
const error = ref(null)
const confirming = ref(null)
const reason = ref('')
const reason_error = ref('')
const saving = ref(false)

const counts = computed(() => data.value?.counts || {})
const findings = computed(() => data.value?.findings || [])
const last_run = computed(() => data.value?.last_run || null)
const not_checked = computed(() => data.value?.not_checked || [])
const disabled = computed(() => data.value?.disabled_rules || [])
const min_reason = computed(() => Number(store.settings.compliance_reason_min_length) || 10)

const severity_icon = s => ({ blocking: 'mdi-close-octagon-outline', warning: 'mdi-alert-outline', info: 'mdi-information-outline' }[s] || 'mdi-information-outline')
const severity_color = s => ({ blocking: 'error', warning: 'warning', info: undefined }[s])

function publish() {
    emit('status', {
        blocking: counts.value.blocking || 0,
        warning_open: counts.value.warning_open || 0,
        can_finalize: data.value?.can_finalize ?? ((counts.value.blocking || 0) === 0 && (counts.value.warning_open || 0) === 0),
    })
}

const key = () => ({ entity_type: props.entity_type, entity_id: Number(props.entity_id) })

async function load() {
    loading.value = true
    error.value = null
    try {
        data.value = await store.immoCall('getComplianceStatus', key())
        publish()
        if (props.auto_run && !data.value.last_run) await run()
    } catch (e) {
        error.value = e
    } finally {
        loading.value = false
    }
}

async function run() {
    running.value = true
    try {
        await store.immoCall('runCompliance', key(), { toast: true })
        data.value = await store.immoCall('getComplianceStatus', key())
        publish()
        store.refreshCounters().catch(() => {})
    } catch { /* Fehler ist als Einblendung sichtbar */ } finally {
        running.value = false
    }
}

function startConfirm(f) {
    confirming.value = f.id
    reason.value = ''
    reason_error.value = ''
}

async function confirm(f) {
    if (f.requires_reason && reason.value.trim().length < min_reason.value) {
        reason_error.value = t('immo.compliance.reason_short', { n: min_reason.value })
        return
    }
    saving.value = true
    try {
        await store.immoCall('confirmComplianceFinding', { finding_id: f.id, reason: reason.value.trim() }, { toast: true })
        confirming.value = null
        data.value = await store.immoCall('getComplianceStatus', key())
        publish()
        store.refreshCounters().catch(() => {})
    } catch { /* Einblendung */ } finally {
        saving.value = false
    }
}

onMounted(load)
watch(() => [props.entity_type, props.entity_id], load)
defineExpose({ reload: load, run })
</script>

<style scoped>
.immo-comp__bar { display: flex; flex-wrap: wrap; justify-content: space-between; align-items: center; gap: var(--oserp-gap); margin-bottom: var(--oserp-gap-sm); }
.immo-comp__counts { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs); }
.immo-comp__last { color: var(--oserp-text-muted); font-size: 0.85em; margin-bottom: var(--oserp-gap); }
.immo-comp__list { list-style: none; padding: 0; display: flex; flex-direction: column; gap: var(--oserp-gap); }
.immo-comp__finding { padding: var(--oserp-gap); border: 1px solid var(--oserp-border); border-left-width: 4px; border-radius: var(--oserp-radius-sm); background: var(--oserp-surface); }
.immo-comp__finding--blocking { border-left-color: rgb(var(--v-theme-error)); }
.immo-comp__finding--warning { border-left-color: rgb(var(--v-theme-warning)); }
.immo-comp__finding--hl { background: var(--oserp-primary-faint); }
.immo-comp__head { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-sm); }
.immo-comp__title { font-weight: 600; }
.immo-comp__msg { margin: var(--oserp-gap-xs) 0; overflow-wrap: anywhere; }
.immo-comp__facts { display: grid; grid-template-columns: max-content 1fr; gap: var(--oserp-gap-xs) var(--oserp-gap); font-size: 0.9em; }
.immo-comp__facts dt { color: var(--oserp-text-muted); }
.immo-comp__facts dd { margin: 0; overflow-wrap: anywhere; }
.immo-comp__hint { color: var(--oserp-text-muted); font-size: 0.85em; }
.immo-comp__hint--block { color: rgb(var(--v-theme-error)); margin-top: var(--oserp-gap-xs); }
.immo-comp__confirmed { margin-top: var(--oserp-gap-sm); font-size: 0.9em; }
.immo-comp__confirm { margin-top: var(--oserp-gap-sm); }
.immo-comp__actions { display: flex; justify-content: flex-end; gap: var(--oserp-gap-sm); }
.immo-comp__details, .immo-comp__rules { margin-top: var(--oserp-gap-sm); font-size: 0.9em; }
.immo-comp__details pre { overflow: auto; max-height: 200px; font-size: 0.85em; background: var(--oserp-surface-soft); padding: var(--oserp-gap-sm); border-radius: var(--oserp-radius-sm); }
.immo-comp__rules ul { padding-left: var(--oserp-gap-xl); }
</style>
