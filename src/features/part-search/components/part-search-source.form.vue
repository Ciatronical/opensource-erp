<!-- src/features/part-search/components/part-search-source.form.vue -->
<!--
    Eine Quelle der Online-Teilesuche einrichten: Adresse, Zugang, Testnummer,
    dann „Einrichten“. Der Server öffnet das Portal selbst, meldet sich an und
    lernt den Abruf. Gelingt das nicht, zeigt der Benutzer es einmal vor
    (Browser-Erweiterung oder HAR-Datei).

    Genutzt in der Lieferantenmaske (vendorId) und im Verwaltungsdialog.
-->
<template>
    <div class="ps-form">
        <v-text-field
            v-if="!vendorId"
            v-model="form.name"
            :label="t('PartSearch.form.name')"
            @change="save"
        />

        <!-- Offizielle Schnittstelle: eigene Zugangsfelder statt Benutzer und Passwort -->
        <template v-if="preset">
            <v-alert type="info" variant="tonal" density="compact" icon="mdi-api">
                {{ t('PartSearch.form.presetActive', { name: preset.title }) }}
                <template #append>
                    <v-btn size="small" variant="text" @click="setPreset(null)">{{ t('PartSearch.form.presetLeave') }}</v-btn>
                </template>
            </v-alert>
            <v-row density="compact">
                <v-col v-for="field in preset.fields" :key="field.name" cols="12" sm="6">
                    <password-field
                        v-if="field.secret"
                        v-model="form.params[field.name]"
                        :label="t(`PartSearch.fields.${field.name}`)"
                        :placeholder="source?.has_params?.includes(field.name) ? t('PartSearch.form.stored') : ''"
                        persistent-placeholder
                        autocomplete="new-password"
                        variant="outlined" density="compact" hide-details="auto"
                        @change="save"
                    />
                    <v-text-field
                        v-else
                        v-model="form.params[field.name]"
                        :label="t(`PartSearch.fields.${field.name}`)"
                        :placeholder="source?.has_params?.includes(field.name) ? t('PartSearch.form.stored') : ''"
                        persistent-placeholder
                        autocomplete="off"
                        @change="save"
                    />
                </v-col>
            </v-row>
        </template>
        <v-row v-else density="compact">
            <v-col cols="12">
                <v-text-field
                    v-model="form.url"
                    :label="t('PartSearch.form.url')"
                    :hint="t('PartSearch.form.urlHint')"
                    prepend-inner-icon="mdi-web"
                    placeholder="https://"
                    autocomplete="off"
                    @change="save"
                />
            </v-col>
            <v-col cols="12" sm="6">
                <v-text-field v-model="form.username" :label="t('PartSearch.form.username')" autocomplete="off" @change="save" />
            </v-col>
            <v-col cols="12" sm="6">
                <password-field
                    v-model="form.password"
                    :label="t('PartSearch.form.password')"
                    :placeholder="hasPassword ? t('PartSearch.form.stored') : ''"
                    persistent-placeholder
                    autocomplete="new-password"
                    variant="outlined" density="compact" hide-details="auto"
                    @change="save"
                />
            </v-col>
        </v-row>

        <div class="ps-form__row">
            <v-text-field
                v-model="form.test_number"
                class="ps-form__number"
                :label="t('PartSearch.form.testNumber')"
                :hint="t('PartSearch.form.testNumberHint')"
                persistent-hint
                autocomplete="off"
                @change="save"
                @keyup.enter="preset || configured ? test() : learn()"
            />
            <v-btn
                v-if="!preset && !configured"
                color="primary" variant="flat" prepend-icon="mdi-auto-fix"
                :loading="busy === 'learn'" :disabled="!canLearn || !!busy"
                @click="learn()"
            >{{ t('PartSearch.form.setUp') }}</v-btn>
            <v-btn
                v-else
                color="primary" variant="flat" prepend-icon="mdi-magnify"
                :loading="busy === 'test'" :disabled="!form.test_number || !!busy"
                @click="test"
            >{{ t('PartSearch.form.test') }}</v-btn>
        </div>

        <div v-if="busy" class="ps-form__busy" role="status">
            <v-progress-linear indeterminate color="primary" rounded />
            <span>{{ t(`PartSearch.form.busy.${busy}`) }}</span>
        </div>

        <!-- Ergebnis von Einrichtung oder Test -->
        <template v-if="result && !busy">
            <v-alert type="success" variant="tonal" density="compact">
                <strong>{{ t('PartSearch.form.works', { seconds: formatNumber(result.ms / 1000, locale, 1) }) }}</strong>
                {{ t(result.offers.length ? 'PartSearch.form.compare' : 'PartSearch.form.noHits') }}
                <div v-if="result.engine === 'browser'">{{ t('PartSearch.form.viaBrowser') }}</div>
                <div v-for="note in notes" :key="note">{{ t(`PartSearch.notes.${note}`) }}</div>
            </v-alert>
            <v-table v-if="result.offers.length" density="compact" class="ps-form__preview">
                <thead>
                    <tr>
                        <th>{{ t('PartSearch.col.number') }}</th>
                        <th>{{ t('PartSearch.col.description') }}</th>
                        <th class="text-right">{{ t('PartSearch.col.cost') }}</th>
                        <th>{{ t('PartSearch.col.stock') }}</th>
                    </tr>
                </thead>
                <tbody>
                    <tr v-for="(offer, i) in result.offers.slice(0, 5)" :key="i">
                        <td>{{ offer.number || '–' }}</td>
                        <td>{{ [offer.brand, offer.description].filter(Boolean).join(' ') }}</td>
                        <td class="text-right text-no-wrap">{{ originalPrice(offer) }}</td>
                        <td><part-search-stock :offer="offer" /></td>
                    </tr>
                </tbody>
            </v-table>
            <v-checkbox
                v-if="!preset && result.offers.length"
                v-model="form.options.gross"
                :label="t('PartSearch.form.gross')"
                @update:model-value="save"
            />
        </template>

        <v-alert v-if="failure && !busy" type="warning" variant="tonal" density="compact">
            <strong>{{ t(`PartSearch.status.${failure.status}`, failure.message) }}</strong>
            <div v-if="te(`PartSearch.help.${failure.status}`)">{{ t(`PartSearch.help.${failure.status}`) }}</div>
            <div v-else-if="failure.message">{{ failure.message }}</div>
        </v-alert>

        <!-- Zustand aus dem laufenden Betrieb -->
        <div v-if="!result && !failure && !busy && source?.last_status" class="ps-form__state">
            <v-icon size="small" :color="source.last_status === 'ok' ? 'success' : 'warning'">
                {{ source.last_status === 'ok' ? 'mdi-check-circle' : 'mdi-alert' }}
            </v-icon>
            {{ t(`PartSearch.status.${source.last_status}`, source.last_message || '') }}
            <span v-if="source.last_run_at" class="text-medium-emphasis">{{ new Date(source.last_run_at).toLocaleString(locale) }}</span>
        </div>

        <!-- Selbst vormachen -->
        <v-expansion-panels v-if="!preset" v-model="openPanel" variant="accordion" class="ps-form__other">
            <v-expansion-panel value="other" :title="t(configured ? 'PartSearch.other.titleAgain' : 'PartSearch.other.title')">
                <v-expansion-panel-text>
                    <div class="ps-way">
                        <v-icon color="primary">mdi-puzzle-outline</v-icon>
                        <div class="ps-way__text">
                            <strong>{{ t('PartSearch.other.extension') }}</strong>
                            <p>{{ t('PartSearch.other.extensionText') }}</p>
                            <ol v-if="!extensionReady">
                                <li>{{ t('PartSearch.other.install1') }}</li>
                                <li>{{ t('PartSearch.other.install2') }} <code>chrome://extensions</code></li>
                                <li>{{ t('PartSearch.other.install3') }}</li>
                            </ol>
                            <v-btn
                                v-if="extensionReady"
                                size="small" color="primary" variant="tonal" prepend-icon="mdi-record-circle-outline"
                                :disabled="!form.url || !form.test_number || !!busy" @click="record"
                            >{{ t('PartSearch.other.record') }}</v-btn>
                            <v-btn v-else size="small" variant="tonal" prepend-icon="mdi-download" @click="loadExtension">
                                {{ t('PartSearch.other.download') }}
                            </v-btn>
                        </div>
                    </div>
                    <div class="ps-way">
                        <v-icon color="primary">mdi-file-upload-outline</v-icon>
                        <div class="ps-way__text">
                            <strong>{{ t('PartSearch.other.har') }}</strong>
                            <p>{{ t('PartSearch.other.harText') }}</p>
                            <v-btn size="small" variant="tonal" prepend-icon="mdi-folder-open-outline" :disabled="!form.test_number || !!busy" @click="harInput.click()">
                                {{ t('PartSearch.other.harChoose') }}
                            </v-btn>
                            <input ref="harInput" type="file" accept=".har,application/json" hidden @change="loadHar">
                        </div>
                    </div>
                    <div v-if="configured && form.url" class="ps-way">
                        <v-icon color="primary">mdi-auto-fix</v-icon>
                        <div class="ps-way__text">
                            <strong>{{ t('PartSearch.other.auto') }}</strong>
                            <p>{{ t('PartSearch.other.autoText') }}</p>
                            <v-btn size="small" variant="tonal" :disabled="!canLearn || !!busy" @click="learn()">{{ t('PartSearch.form.setUp') }}</v-btn>
                        </div>
                    </div>
                    <div v-if="offeredPresets.length" class="ps-way">
                        <v-icon color="primary">mdi-api</v-icon>
                        <div class="ps-way__text">
                            <strong>{{ t('PartSearch.other.api') }}</strong>
                            <p>{{ t('PartSearch.other.apiText') }}</p>
                            <v-btn v-for="p in offeredPresets" :key="p.name" size="small" variant="tonal" class="mr-2" @click="setPreset(p.name)">{{ p.title }}</v-btn>
                        </div>
                    </div>
                </v-expansion-panel-text>
            </v-expansion-panel>
        </v-expansion-panels>
    </div>
</template>

<script setup>
import { computed, onBeforeUnmount, onMounted, reactive, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import PasswordField from '@/core/components/password-field.vue'
import PartSearchStock from './part-search-stock.vue'
import { formatNumber } from '@/core/utils/numberFormat.js'
import * as toasts from '@/core/utils/toasts.js'
import { partSearchCall, readHar, onExtension, startRecording, cancelRecording, downloadExtension } from '../composables/usePartSearch.js'

const props = defineProps({
    source: { type: Object, default: null },        // Zeile aus getPartSearchSources, null = neu
    vendorId: { type: Number, default: null },
    vendor: { type: Object, default: null },        // Vorgaben aus dem Lieferantenstamm
    presets: { type: Array, default: () => [] },
    startPreset: { type: String, default: null },   // neue Quelle mit offizieller Schnittstelle
})
const emit = defineEmits(['saved'])

const { t, te, locale } = useI18n()

const sourceId = ref(props.source?.id || null)
const presetName = ref(props.source?.preset || props.startPreset)
const preset = computed(() => props.presets.find(p => p.name === presetName.value) || null)
const offeredPresets = computed(() => props.presets.filter(p => p.stage === (props.vendorId ? 1 : 2)))

const form = reactive({
    name: props.source?.name || props.presets.find(p => p.name === props.startPreset)?.title || '',
    url: props.source?.url || props.vendor?.homepage || '',
    username: props.source?.username ?? props.vendor?.username ?? '',
    password: '',
    params: {},
    options: { ...(props.source?.options || {}) },
    test_number: props.source?.test_number || '',
})
const vendorLogin = !props.source && isTrue(props.vendor?.has_password)
const storedPassword = ref(!!props.source?.has_password)
const hasPassword = computed(() => storedPassword.value || vendorLogin)
const configured = ref(!!props.source?.configured)

const busy = ref('')            // '', 'learn', 'record', 'test'
const result = ref(null)
const failure = ref(null)
const openPanel = ref(null)
const extensionReady = ref(false)
const harInput = ref(null)
const notes = computed(() => (result.value?.notes || []).filter(n => te(`PartSearch.notes.${n}`)))
const canLearn = computed(() => !!form.url && form.test_number.trim().length >= 3)

function isTrue(v) { return v === true || v === 't' || v === 'true' || v === 1 }

function originalPrice(offer) {
    return offer.price_original === null ? '–' : `${formatNumber(offer.price_original, locale.value)} ${offer.currency}`
}

// Speichern nacheinander: das Verlassen eines Feldes und der Klick auf „Einrichten“
// kommen fast gleichzeitig, und eine neue Quelle darf nur einmal entstehen
let queue = Promise.resolve()
function save() {
    queue = queue.catch(() => {}).then(async () => {
        if (!props.vendorId && !form.name.trim()) {
            if (!form.url) return
            form.name = form.url.replace(/^https?:\/\/(www\.)?/i, '').split('/')[0]
        }
        const password = form.password
        const { id } = await partSearchCall('savePartSearchSource', {
            id: sourceId.value, vendor_id: props.vendorId, name: form.name, active: props.source?.active ?? true,
            url: form.url, username: form.username, password, preset: presetName.value,
            params: form.params, options: form.options, test_number: form.test_number, use_vendor_login: vendorLogin,
        })
        sourceId.value = id
        if (password || vendorLogin) storedPassword.value = true
        // Was der Benutzer während des Speicherns weitertippt, bleibt stehen
        if (form.password === password) form.password = ''
        emit('saved', id)
    }).catch(error => { toasts.error(error.message || t('PartSearch.form.saveError')) ; throw error })
    return queue.catch(() => {})
}

async function run(mode, action, data = {}) {
    busy.value = mode
    result.value = failure.value = null
    try {
        save()
        await queue
        result.value = await partSearchCall(action, { id: sourceId.value, test_number: form.test_number.trim(), ...data })
        configured.value = true
        openPanel.value = null
        if (action === 'learnPartSearchSource') {
            // Beim Vormachen getippte Zugangsdaten hat der Server übernommen
            form.username = result.value.username || form.username
            storedPassword.value = result.value.has_password
        }
        emit('saved', sourceId.value)
    } catch (error) {
        failure.value = { status: error.status || 'failed', message: error.message }
        // Der automatische Weg kam nicht durch: den nächsten gleich anbieten
        if (action === 'learnPartSearchSource' && failure.value.status !== 'login_failed') openPanel.value = 'other'
    } finally {
        busy.value = ''
    }
}

const learn = recording => run('learn', 'learnPartSearchSource', recording ? { recording } : {})
const test = () => run('test', 'testPartSearchSource')

async function setPreset(name) {
    presetName.value = name
    configured.value = !!name
    result.value = failure.value = null
    await save()
}

async function loadHar(event) {
    const file = event.target.files[0]
    event.target.value = ''
    if (!file) return
    try {
        await learn(await readHar(file))
    } catch {
        failure.value = { status: 'har_invalid', message: '' }
    }
}

async function loadExtension() {
    try { await downloadExtension() } catch (error) { toasts.error(error.message) }
}

function record() {
    busy.value = 'record'
    result.value = failure.value = null
    startRecording(form.url, {
        hint: t('PartSearch.recorder.hint', { number: form.test_number }),
        done: t('PartSearch.recorder.done'),
        cancel: t('PartSearch.recorder.cancel'),
        sending: t('PartSearch.recorder.sending'),
    })
}

let detach = null
onMounted(() => {
    detach = onExtension(message => {
        if (message.type === 'ready') extensionReady.value = true
        // Mehrere Formulare können offen sein; nur das aufzeichnende reagiert
        if (busy.value !== 'record') return
        if (message.type === 'recorded') learn(message.recording)
        if (message.type === 'cancelled') busy.value = ''
        if (message.type === 'failed') { busy.value = ''; failure.value = { status: 'record_failed', message: message.message } }
    })
})
onBeforeUnmount(() => {
    if (busy.value === 'record') cancelRecording()
    detach?.()
})
</script>

<style scoped>
.ps-form {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap);
}

.ps-form__row {
    display: flex;
    flex-wrap: wrap;
    align-items: flex-start;
    gap: var(--oserp-gap);
}

.ps-form__number {
    flex: 1 1 240px;
}

.ps-form__busy {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-sm);
    color: var(--oserp-text-muted);
}

.ps-form__state {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-sm);
}

.ps-form__preview {
    border: 1px solid var(--oserp-border-soft);
    border-radius: var(--oserp-radius-sm);
}

.ps-way {
    display: flex;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap-sm) 0;
}

.ps-way + .ps-way {
    border-top: 1px solid var(--oserp-border-soft);
}

.ps-way__text p {
    margin: 0 0 var(--oserp-gap-sm);
    color: var(--oserp-text-muted);
}

.ps-way__text ol {
    margin: 0 0 var(--oserp-gap-sm);
    padding-left: var(--oserp-gap-xl);
}
</style>
