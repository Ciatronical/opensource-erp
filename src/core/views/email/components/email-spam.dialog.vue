<!-- src/core/views/email/components/email-spam.dialog.vue -->
<!--
    Spamfilter: Schalter, Umfang des Gelernten und das Protokoll der Einstufungen.
    Jede Einstufung lässt sich hier zurücknehmen („Kein Spam“) — daraus lernt der Filter.
    „Spamordner neu prüfen“ beurteilt den Ordner noch einmal und holt Erwünschtes zurück.
-->
<template>
    <v-dialog :model-value="modelValue" max-width="760" scrollable @update:model-value="$emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="spam__head">
                <v-icon size="small" class="mr-2">mdi-shield-check-outline</v-icon>
                <span class="text-subtitle-1">{{ t('EmailView.spam.title') }}</span>
                <v-spacer />
                <v-btn icon="mdi-close" size="x-small" variant="text" :title="t('EmailView.close')" @click="$emit('update:modelValue', false)" />
            </v-card-title>
            <v-divider />

            <v-card-text class="spam__body">
                <v-progress-linear v-if="loading" indeterminate />
                <template v-if="overview">
                    <p class="spam__intro">{{ t('EmailView.spam.intro') }}</p>

                    <!-- Spamordner neu prüfen: holt zu Unrecht verschobene Nachrichten zurück -->
                    <div v-if="overview.mode !== 'off'" class="spam__recheck">
                        <div class="spam__recheck-head">
                            <div class="spam__entry-text">
                                <strong>{{ t('EmailView.spam.recheck.title') }}</strong>
                                <div class="spam__hint">{{ t('EmailView.spam.recheck.hint') }}</div>
                            </div>
                            <v-btn v-if="recheck.running" variant="text" @click="recheck.cancel = true">{{ t('EmailView.cancel') }}</v-btn>
                            <v-btn v-else color="primary" variant="flat" prepend-icon="mdi-email-search-outline" @click="startRecheck">
                                {{ t('EmailView.spam.recheck.button') }}
                            </v-btn>
                        </div>
                        <template v-if="recheck.running || recheck.done">
                            <v-progress-linear v-if="recheck.running" :model-value="recheckPercent" :indeterminate="!recheck.checked" color="primary" rounded />
                            <div class="spam__hint">
                                {{ t('EmailView.spam.recheck.progress', { checked: recheck.checked, total: recheck.checked + recheck.remaining, restored: recheck.restored.length }) }}
                            </div>
                            <v-alert v-if="recheck.stopped" type="warning" variant="tonal" density="compact">{{ t('EmailView.spam.recheck.stopped') }}</v-alert>
                            <div v-for="(mail, i) in recheck.restored" :key="i" class="spam__restored">
                                <v-icon size="small" color="success">mdi-email-check-outline</v-icon>
                                <span class="spam__entry-subject">{{ mail.subject || t('EmailView.noSubject') }}</span>
                                <span class="spam__hint">{{ mail.from_name || mail.from }}</span>
                            </div>
                        </template>
                    </div>

                    <v-radio-group v-model="overview.mode" density="compact" hide-details @update:model-value="save">
                        <v-radio value="ai">
                            <template #label>
                                <div>
                                    <strong>{{ t('EmailView.spam.modeAi') }}</strong>
                                    <div class="spam__hint">{{ t('EmailView.spam.modeAiHint') }}</div>
                                </div>
                            </template>
                        </v-radio>
                        <v-radio value="local">
                            <template #label>
                                <div>
                                    <strong>{{ t('EmailView.spam.modeLocal') }}</strong>
                                    <div class="spam__hint">{{ t('EmailView.spam.modeLocalHint') }}</div>
                                </div>
                            </template>
                        </v-radio>
                        <v-radio value="off">
                            <template #label>
                                <div>
                                    <strong>{{ t('EmailView.spam.modeOff') }}</strong>
                                    <div class="spam__hint">{{ t('EmailView.spam.modeOffHint') }}</div>
                                </div>
                            </template>
                        </v-radio>
                    </v-radio-group>

                    <v-alert v-if="overview.mode === 'ai' && !overview.ai_available" type="info" variant="tonal" density="compact">
                        {{ t('EmailView.spam.aiUnavailable') }}
                    </v-alert>

                    <div v-if="overview.mode !== 'off'">
                        <div class="spam__label">{{ t('EmailView.spam.threshold', { percent: overview.threshold }) }}</div>
                        <v-slider
                            v-model="overview.threshold"
                            :min="50"
                            :max="99"
                            :step="1"
                            density="compact"
                            hide-details
                            color="primary"
                            @end="save"
                        />
                        <div class="spam__hint">{{ t('EmailView.spam.thresholdHint') }}</div>
                    </div>

                    <v-switch
                        v-if="overview.mode !== 'off'"
                        v-model="overview.blocklists"
                        color="primary"
                        density="compact"
                        hide-details
                        @update:model-value="save"
                    >
                        <template #label>
                            <div>
                                <strong>{{ t('EmailView.spam.blocklists') }}</strong>
                                <div class="spam__hint">{{ t('EmailView.spam.blocklistsHint', { zones: overview.blocklist_zones }) }}</div>
                            </div>
                        </template>
                    </v-switch>

                    <div class="spam__stats">
                        <div class="spam__stat">
                            <span class="spam__number">{{ overview.learned_spam }}</span>
                            {{ t('EmailView.spam.learnedSpam') }}
                        </div>
                        <div class="spam__stat">
                            <span class="spam__number">{{ overview.learned_ham }}</span>
                            {{ t('EmailView.spam.learnedHam') }}
                        </div>
                        <div class="spam__stat">
                            <span class="spam__number">{{ overview.moved_30_days }}</span>
                            {{ t('EmailView.spam.moved30') }}
                        </div>
                    </div>

                    <div class="spam__label">{{ t('EmailView.spam.log') }}</div>
                    <div v-if="!overview.log.length" class="spam__hint">{{ t('EmailView.spam.logEmpty') }}</div>
                    <div v-for="entry in overview.log" :key="entry.id" class="spam__entry">
                        <v-icon size="small" :color="entry.verdict === 'spam' ? 'warning' : 'success'">
                            {{ entry.verdict === 'spam' ? 'mdi-alert-octagon-outline' : 'mdi-check-circle-outline' }}
                        </v-icon>
                        <div class="spam__entry-text">
                            <div class="spam__entry-subject">{{ entry.subject || t('EmailView.noSubject') }}</div>
                            <div class="spam__hint">
                                {{ entry.from_address }} · {{ formatDate(entry.mtime) }} · {{ t('EmailView.spam.source.' + entry.source) }}
                            </div>
                            <div v-if="entry.reason" class="spam__hint">{{ entry.reason }}</div>
                        </div>
                        <v-btn
                            v-if="entry.verdict === 'spam'"
                            size="small"
                            variant="tonal"
                            color="primary"
                            :loading="busy === entry.id"
                            @click="notSpam(entry)"
                        >
                            {{ t('EmailView.notSpam') }}
                        </v-btn>
                    </div>
                </template>
            </v-card-text>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { ref, reactive, computed, watch } from 'vue'
import axios from 'axios'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'

const props = defineProps({
    modelValue: { type: Boolean, default: false },
    junkFolder: { type: String, default: '' },
    /** gewähltes Postfach (0 = das eigene): dort liegen Spamordner und Posteingang */
    accountId: { type: Number, default: 0 },
})
const emit = defineEmits(['update:modelValue', 'changed'])
const { t, locale } = useI18n()

const overview = ref(null)
const loading = ref(false)
const busy = ref(0)

async function load() {
    loading.value = true
    try {
        const resp = await axios.post('/api/email/', { action: 'getSpamOverview' })
        if (resp.data.success) overview.value = resp.data.payload
        else toast.error(resp.data.text)
    } catch (err) {
        toast.error(err.message || String(err))
    } finally {
        loading.value = false
    }
}

async function save() {
    try {
        const resp = await axios.post('/api/email/', {
            action: 'saveSpamSettings',
            mode: overview.value.mode,
            threshold: overview.value.threshold,
            blocklists: overview.value.blocklists,
        })
        if (resp.data.success) overview.value = resp.data.payload
        else toast.error(resp.data.text)
    } catch (err) {
        toast.error(err.message || String(err))
    }
}

// Einstufung zurücknehmen: Nachricht aus dem Spamordner in den Posteingang, Filter lernt um
async function notSpam(entry) {
    busy.value = entry.id
    try {
        const resp = await axios.post('/api/email/', {
            action: 'emailAction',
            account_id: props.accountId,
            op: 'ham',
            folder: props.junkFolder,
            message_ids: [entry.message_id],
        })
        if (resp.data.success) {
            toast.success(t('EmailView.spam.movedBack'))
            emit('changed')
            await load()
        } else {
            toast.error(resp.data.text === 'EMAIL_NOT_FOUND' ? t('EmailView.spam.notInJunk') : resp.data.text)
        }
    } catch (err) {
        toast.error(err.message || String(err))
    } finally {
        busy.value = 0
    }
}

// Spamordner neu prüfen: das Backend arbeitet in Häppchen, hier zählt der Fortschritt
const recheck = reactive({ running: false, done: false, cancel: false, stopped: false, checked: 0, remaining: 0, restored: [] })
const recheckPercent = computed(() => Math.round(100 * recheck.checked / Math.max(1, recheck.checked + recheck.remaining)))

async function startRecheck() {
    Object.assign(recheck, { running: true, done: false, cancel: false, stopped: false, checked: 0, remaining: 0, restored: [] })
    const started = Date.now()
    try {
        do {
            const resp = await axios.post('/api/email/', {
                action: 'recheckSpam', account_id: props.accountId, days: 30, elapsed: Math.round((Date.now() - started) / 1000),
            })
            if (!resp.data.success) {
                toast.error(resp.data.text)
                break
            }
            const part = resp.data.payload
            recheck.checked += part.checked
            recheck.remaining = part.remaining
            recheck.stopped = part.stopped
            recheck.restored.push(...part.restored)
            if (!part.checked) break
        } while (recheck.remaining && !recheck.stopped && !recheck.cancel)
    } catch (err) {
        toast.error(err.message || String(err))
    } finally {
        recheck.running = false
        recheck.done = true
        if (recheck.restored.length) emit('changed')
        load()
    }
}

function formatDate(value) {
    const d = new Date(value)
    return isNaN(d.getTime()) ? '' : d.toLocaleString(locale.value, { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' })
}

watch(() => props.modelValue, (open) => {
    if (!open) {
        recheck.cancel = true   // Dialog zu: nach dem laufenden Häppchen aufhören
        return
    }
    if (!recheck.running) recheck.done = false
    load()
}, { immediate: true })
</script>

<style scoped>
.spam__head {
    display: flex;
    align-items: center;
    padding: var(--oserp-gap-sm) var(--oserp-gap);
    background: var(--oserp-section-head-bg);
}

.spam__body {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap-lg) !important;
}

.spam__intro {
    margin: 0;
}

.spam__hint {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.spam__recheck {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap);
    background: var(--oserp-primary-faint);
    border-radius: var(--oserp-radius-sm);
}

.spam__recheck-head {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap);
}

.spam__restored {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
    min-width: 0;
}

.spam__restored .spam__hint {
    flex-shrink: 0;
}

.spam__label {
    font-weight: 600;
}

.spam__stats {
    display: flex;
    flex-wrap: wrap;
    gap: var(--oserp-gap);
}

.spam__stat {
    flex: 1 1 140px;
    padding: var(--oserp-gap-sm) var(--oserp-gap);
    border: 1px solid var(--oserp-border-soft);
    border-radius: var(--oserp-radius-sm);
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.spam__number {
    display: block;
    font-size: 1.375rem;
    font-weight: 600;
    color: rgb(var(--v-theme-on-surface));
}

.spam__entry {
    display: flex;
    align-items: flex-start;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap-sm) 0;
    border-top: 1px solid var(--oserp-border-soft);
}

.spam__entry-text {
    flex: 1;
    min-width: 0;
}

.spam__entry-subject {
    font-weight: 500;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
}
</style>
