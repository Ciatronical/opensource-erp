<!-- src/core/components/license/service-contract-card.vue -->
<!--
    Karte „Servicevertrag" in der Firmenkonfiguration (Reiter Features):
    Lizenzschlüssel eintragen oder entfernen und sehen, für wen und bis wann
    er gilt und wie es um die Funktionen des Servicevertrags steht
    (Testzeitraum, enthalten, Servicevertrag nötig).

    Der Server prüft den Schlüssel beim Speichern und lehnt einen ungültigen
    ab (saveServiceLicense); der bisherige bleibt dann stehen.
-->
<template>
    <section-card :title="t('ServiceLicense.title')" icon="mdi-handshake-outline" class="scc">
        <template #actions>
            <v-btn
                v-if="license.shopUrl"
                :href="license.shopUrl"
                target="_blank"
                rel="noopener"
                size="small"
                variant="tonal"
                append-icon="mdi-open-in-new"
            >
                {{ t('ServiceLicense.buy') }}
            </v-btn>
        </template>

        <p class="scc__muted">{{ t('ServiceLicense.config.intro') }}</p>

        <div v-if="license.info" class="scc__status">
            <div class="scc__line">
                <v-icon size="18" :color="keyOk ? 'success' : (license.info.key_state === 'none' ? undefined : 'error')" class="mr-2">{{ keyOk ? 'mdi-check-decagram' : 'mdi-key-alert-outline' }}</v-icon>
                <strong>{{ keyText }}</strong>
            </div>
            <div v-if="license.info.holder && includes" class="scc__muted scc__indent">{{ t('ServiceLicense.config.includes', { features: includes }) }}</div>
            <div v-for="f in featureRows" :key="f.name" class="scc__line scc__indent">
                <span>{{ f.label }}</span>
                <v-chip size="x-small" variant="tonal" :color="f.color" class="ml-2">{{ f.text }}</v-chip>
            </div>
        </div>

        <v-textarea
            v-model="key"
            :label="t('ServiceLicense.config.keyLabel')"
            :error-messages="error"
            placeholder="OSERP1.…"
            rows="3"
            auto-grow
            spellcheck="false"
            autocomplete="off"
            class="scc__key"
        />
        <div class="scc__buttons">
            <v-btn color="primary" variant="flat" size="small" :loading="saving" :disabled="!key.trim()" @click="save(key)">
                {{ t('ServiceLicense.config.save') }}
            </v-btn>
            <v-btn v-if="license.info && license.info.key_state !== 'none'" variant="text" size="small" :disabled="saving" @click="save('')">
                {{ t('ServiceLicense.config.remove') }}
            </v-btn>
        </div>
    </section-card>
</template>

<script setup>
import { ref, computed, onMounted } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { serviceLicenseStore } from '@/core/stores/serviceLicense.store.js'
import * as toasts from '@/core/utils/toasts.js'

const { t, locale } = useI18n()
const license = serviceLicenseStore()

const key = ref('')
const saving = ref(false)
const error = ref('')

function fmtDate(iso) {
    return iso ? new Date(iso + 'T00:00:00').toLocaleDateString(locale.value, { day: '2-digit', month: '2-digit', year: 'numeric' }) : ''
}

const keyOk = computed(() => license.info?.key_state === 'valid' && !license.info.expired)

const keyText = computed(() => {
    const i = license.info
    if (!i) return ''
    if (i.key_state === 'unverifiable') return t('ServiceLicense.config.unverifiable')
    if (i.key_state === 'invalid') return t('ServiceLicense.config.invalid')
    if (i.key_state === 'none') return t('ServiceLicense.config.none')
    return i.expired
        ? t('ServiceLicense.config.expired', { holder: i.holder, date: fmtDate(i.valid_until) })
        : t('ServiceLicense.config.licensedFor', { holder: i.holder, date: fmtDate(i.valid_until) })
})

/** Was der Schlüssel enthält, in Worten */
const includes = computed(() => {
    const list = license.info?.licensed || []
    if (list.includes('*')) return t('ServiceLicense.allFeatures')
    return list.filter(name => name in (license.info?.features || {})).map(name => t('ServiceLicense.feature.' + name)).join(', ')
})

const STATE_COLORS = { valid: 'success', grace: 'warning', trial: 'info', unlicensed: 'error' }
/** Eingeschaltete Funktionen des Servicevertrags mit ihrem Stand */
const featureRows = computed(() => Object.entries(license.info?.features || {})
    .filter(([, f]) => f.enabled)
    .map(([name, f]) => ({
        name,
        label: t('ServiceLicense.feature.' + name),
        color: STATE_COLORS[f.state],
        text: t('ServiceLicense.state.' + f.state, { date: fmtDate(f.until) }),
    })))

async function save(value) {
    saving.value = true
    error.value = ''
    try {
        const result = await license.save(value)
        if (result === 'SAVED') { key.value = ''; toasts.success(t('ServiceLicense.config.saved')) }
        else if (result === 'REMOVED') { key.value = ''; toasts.success(t('ServiceLicense.config.removed')) }
        else if (result === 'LICENSE_UNVERIFIABLE') error.value = t('ServiceLicense.config.unverifiable')
        else error.value = t('ServiceLicense.config.rejected')
    } catch (e) {
        toasts.error(t('ServiceLicense.config.error'), { text: e?.message || '' })
    } finally {
        saving.value = false
    }
}

// der Schalter einer Funktion kann gerade erst umgelegt worden sein: frisch laden
onMounted(() => { license.load(true).catch(() => {}) })
</script>

<style scoped>
.scc__muted { color: var(--oserp-text-muted); font-size: 0.875rem; }
.scc__status { margin: var(--oserp-gap) 0 var(--oserp-gap-lg); }
.scc__line { display: flex; align-items: center; flex-wrap: wrap; padding: var(--oserp-gap-xs) 0; }
.scc__indent { padding-left: 26px; }
.scc__key :deep(textarea) { font-family: monospace; font-size: 0.8rem; word-break: break-all; }
.scc__buttons { display: flex; gap: var(--oserp-gap-sm); margin-top: var(--oserp-gap-sm); }
</style>
