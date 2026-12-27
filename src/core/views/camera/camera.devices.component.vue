<!-- src/core/views/camera/camera.devices.component.vue -->
<!--
    Schaltgeräte (z. B. Shelly am Rolltorantrieb oder am Licht): anlegen, bearbeiten,
    löschen, von Hand schalten und das Schaltprotokoll ansehen.

    Zwei Arten: Impuls (Tor, schaltet per Regel oder von Hand) und Licht (schaltet die
    Lichtautomatik; dazu gehören die Kameras, die den Raum des Lichts sehen).

    Die Geräteliste gehört der Elternansicht (wird auch im Regel-Dialog gebraucht);
    nach jeder Änderung meldet die Komponente `changed`, die Elternansicht lädt neu.
    Geschaltet wird ausschließlich im Backend (switchDevice).
-->
<template>
    <section-card :title="t('cam.devicesTitle')" icon="mdi-gate" :subtitle="t('cam.devicesHint')">
        <template #actions>
            <v-btn size="small" variant="tonal" prepend-icon="mdi-plus" @click="openEdit(null)">
                {{ t('cam.deviceAdd') }}
            </v-btn>
        </template>

        <div v-if="loading && devices.length === 0" class="dev-state">
            <v-progress-circular indeterminate size="24" />
        </div>
        <div v-else-if="devices.length === 0" class="dev-state">{{ t('cam.deviceNone') }}</div>

        <v-table v-else density="compact" class="dev-table">
            <thead>
                <tr>
                    <th>{{ t('cam.deviceName') }}</th>
                    <th>{{ t('cam.deviceType') }}</th>
                    <th>{{ t('cam.deviceHost') }}</th>
                    <th>{{ t('cam.deviceChannel') }}</th>
                    <th>{{ t('cam.devicePulseOrLight') }}</th>
                    <th>{{ t('cam.deviceActive') }}</th>
                    <th>{{ t('cam.deviceLast') }}</th>
                    <th class="dev-actions-col"></th>
                </tr>
            </thead>
            <tbody>
                <tr v-for="d in devices" :key="d.id" :class="{ 'dev-off': !isActive(d) }">
                    <td class="dev-name">{{ d.name }}</td>
                    <td>{{ typeLabel(d.device_type) }}</td>
                    <td>{{ d.host }}</td>
                    <td>{{ d.channel }}</td>
                    <td v-if="isLight(d)">
                        <v-chip size="x-small" variant="tonal" color="warning" prepend-icon="mdi-lightbulb-on-outline">{{ t('cam.deviceKinds.light') }}</v-chip>
                        <div class="dev-muted">{{ cameraNames(d) || t('cam.deviceCamerasNone') }}</div>
                    </td>
                    <td v-else>{{ d.pulse_ms > 0 ? d.pulse_ms + ' ms' : t('cam.devicePulseNone') }}</td>
                    <td>
                        <v-icon size="small" :color="isActive(d) ? 'success' : undefined">
                            {{ isActive(d) ? 'mdi-check-circle-outline' : 'mdi-minus-circle-outline' }}
                        </v-icon>
                        <span class="dev-sr">{{ isActive(d) ? t('cam.yes') : t('cam.no') }}</span>
                    </td>
                    <td>
                        <template v-if="d.last_switched_at">
                            <v-icon size="x-small" :color="isOk(d.last_success) ? 'success' : 'error'" class="mr-1">
                                {{ isOk(d.last_success) ? 'mdi-check' : 'mdi-alert-circle-outline' }}
                            </v-icon>
                            <span>{{ formatTime(d.last_switched_at) }}</span>
                            <div v-if="d.last_message" class="dev-muted">{{ d.last_message }}</div>
                        </template>
                        <span v-else class="dev-muted">{{ t('cam.deviceNever') }}</span>
                        <div v-if="d.light_until" class="dev-lit">{{ t('cam.deviceLitUntil', { time: formatClock(d.light_until) }) }}</div>
                    </td>
                    <td class="dev-actions-col">
                        <v-btn
                            size="small" variant="tonal" color="primary" prepend-icon="mdi-flash-outline"
                            :disabled="!isActive(d)" @click="askSwitch(d)"
                        >{{ t('cam.deviceSwitchNow') }}</v-btn>
                        <v-btn icon="mdi-pencil-outline" size="small" variant="text" :title="t('cam.deviceEdit')" :aria-label="t('cam.deviceEdit')" @click="openEdit(d)" />
                        <v-btn icon="mdi-delete-outline" size="small" variant="text" color="error" :title="t('cam.deviceDelete')" :aria-label="t('cam.deviceDelete')" @click="askDelete(d)" />
                    </td>
                </tr>
            </tbody>
        </v-table>

        <!-- Schaltprotokoll -->
        <div class="dev-log">
            <v-btn
                variant="text" size="small" :prepend-icon="logOpen ? 'mdi-chevron-down' : 'mdi-chevron-right'"
                :aria-expanded="logOpen" @click="toggleLog"
            >{{ t('cam.deviceLog') }}</v-btn>
            <v-expand-transition>
                <div v-show="logOpen">
                    <div v-if="loadingLog" class="dev-state"><v-progress-circular indeterminate size="24" /></div>
                    <div v-else-if="log.length === 0" class="dev-state">{{ t('cam.deviceLogEmpty') }}</div>
                    <v-table v-else density="compact">
                        <thead>
                            <tr>
                                <th>{{ t('cam.deviceLogTime') }}</th>
                                <th>{{ t('cam.deviceLogDevice') }}</th>
                                <th>{{ t('cam.deviceLogSource') }}</th>
                                <th>{{ t('cam.deviceLogResult') }}</th>
                                <th>{{ t('cam.deviceLogMessage') }}</th>
                            </tr>
                        </thead>
                        <tbody>
                            <tr v-for="row in log" :key="row.id">
                                <td>{{ formatTime(row.itime) }}</td>
                                <td>{{ row.device_name }}</td>
                                <td>{{ sourceText(row) }}</td>
                                <td>
                                    <v-chip size="x-small" variant="tonal" :color="isOk(row.success) ? 'success' : 'error'">
                                        {{ isOk(row.success) ? t('cam.deviceLogOk') : t('cam.deviceLogFailed') }}
                                    </v-chip>
                                </td>
                                <td class="dev-muted">{{ row.message }}</td>
                            </tr>
                        </tbody>
                    </v-table>
                </div>
            </v-expand-transition>
        </div>
    </section-card>

    <!-- Anlegen / Bearbeiten -->
    <v-dialog v-model="showEdit" max-width="560" scrollable :fullscreen="$vuetify.display.xs">
        <v-card rounded="lg">
            <v-card-title class="d-flex align-center">
                <span>{{ editing.id ? t('cam.deviceEdit') : t('cam.deviceAdd') }}</span>
                <v-spacer />
                <v-btn icon="mdi-close" size="x-small" variant="text" :title="t('cam.close')" :aria-label="t('cam.close')" @click="showEdit = false" />
            </v-card-title>
            <v-divider />
            <v-card-text>
                <v-form ref="form" class="dev-form" @submit.prevent="save">
                    <v-text-field v-model="editing.name" :label="t('cam.deviceName')" :rules="[requiredRule]" autofocus prepend-inner-icon="mdi-tag-outline" />
                    <v-btn-toggle
                        v-if="device_kinds.length > 1" v-model="editing.kind" mandatory divided color="primary" density="comfortable"
                        :aria-label="t('cam.deviceKind')"
                    >
                        <v-btn value="pulse" prepend-icon="mdi-gate">{{ t('cam.deviceKinds.pulse') }}</v-btn>
                        <v-btn value="light" prepend-icon="mdi-lightbulb-on-outline">{{ t('cam.deviceKinds.light') }}</v-btn>
                    </v-btn-toggle>
                    <v-select
                        v-model="editing.device_type" :items="typeOptions" :label="t('cam.deviceType')"
                        :rules="[requiredRule]" prepend-inner-icon="mdi-chip"
                    />
                    <v-text-field
                        v-model="editing.host" :label="t('cam.deviceHost')" :rules="[requiredRule, hostRule]"
                        :hint="t('cam.deviceHostHint')" persistent-hint prepend-inner-icon="mdi-lan"
                        autocomplete="off" autocapitalize="off" spellcheck="false"
                    />
                    <div class="dev-grid">
                        <v-text-field
                            v-model.number="editing.channel" :label="t('cam.deviceChannel')" type="number" min="0" max="15" step="1"
                            :rules="[channelRule]" prepend-inner-icon="mdi-electric-switch"
                        />
                        <v-text-field
                            v-if="editing.kind !== 'light'"
                            v-model.number="editing.pulse_ms" :label="t('cam.devicePulse')" type="number" min="0" max="60000" step="50"
                            suffix="ms" :rules="[pulseRule]" :hint="t('cam.devicePulseHint')" persistent-hint
                            prepend-inner-icon="mdi-timer-outline"
                        />
                    </div>
                    <v-select
                        v-if="editing.kind === 'light'"
                        v-model="editing.camera_ids" :items="cameraOptions" :label="t('cam.deviceCameras')"
                        :hint="t('cam.deviceCamerasHint')" persistent-hint multiple chips closable-chips
                        prepend-inner-icon="mdi-cctv"
                    />
                    <v-switch v-model="editing.active" :label="t('cam.deviceActive')" color="primary" density="compact" inset hide-details />
                    <button type="submit" class="dev-sr" tabindex="-1">{{ t('cam.save') }}</button>
                </v-form>
            </v-card-text>
            <v-divider />
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" @click="showEdit = false">{{ t('cam.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" prepend-icon="mdi-content-save-outline" :loading="saving" @click="save">{{ t('cam.save') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>

    <!-- Bestätigung: Schalten bewegt ein echtes Tor, Löschen entfernt das Gerät -->
    <v-dialog v-model="showConfirm" max-width="460" :persistent="busy">
        <v-card rounded="lg" v-if="confirm.device">
            <v-card-title class="d-flex align-center">
                <v-icon class="mr-2" :color="confirm.type === 'switch' ? 'warning' : 'error'">
                    {{ confirm.type === 'switch' ? 'mdi-alert-outline' : 'mdi-delete-outline' }}
                </v-icon>
                <span>{{ confirm.type === 'switch' ? t('cam.deviceSwitchTitle') : t('cam.deviceDeleteTitle') }}</span>
            </v-card-title>
            <v-card-text>
                <template v-if="confirm.type === 'switch'">
                    <p><strong>{{ confirm.device.name }}</strong></p>
                    <p>{{ isLight(confirm.device) ? t('cam.deviceSwitchLight') : t('cam.deviceSwitchWarn') }}</p>
                </template>
                <p v-else>{{ t('cam.deviceDeleteText', { name: confirm.device.name }) }}</p>
            </v-card-text>
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" :disabled="busy" @click="showConfirm = false">{{ t('cam.cancel') }}</v-btn>
                <v-btn
                    v-if="confirm.type === 'switch'" color="warning" variant="flat" prepend-icon="mdi-flash-outline"
                    :loading="busy" @click="doSwitch"
                >{{ t('cam.deviceSwitchConfirm') }}</v-btn>
                <v-btn v-else color="error" variant="flat" prepend-icon="mdi-delete-outline" :loading="busy" @click="doDelete">
                    {{ t('cam.deviceDelete') }}
                </v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { ref, reactive, computed } from 'vue'
import { useI18n } from 'vue-i18n'
import axios from 'axios'
import SectionCard from '@/core/components/layout/section-card.vue'
import * as toast from '@/core/utils/toasts.js'

const props = defineProps({
    // Geräte und Gerätearten aus der Elternansicht (dort über getDevices geladen)
    devices: { type: Array, default: () => [] },
    device_types: { type: Array, default: () => [] },
    // Arten (pulse, light); ohne das Schema der Lichtautomatik nur pulse
    device_kinds: { type: Array, default: () => ['pulse'] },
    // Kameras für die Zuordnung „Kameras im Raum" eines Lichts
    cameras: { type: Array, default: () => [] },
    loading: { type: Boolean, default: false },
})
const emit = defineEmits(['changed'])

const { t, locale } = useI18n()
/** Fehlermeldung einer API-Antwort: der Klartext (payload), sonst der Fehlercode */
const apiError = res => (typeof res.data.payload === 'string' && res.data.payload) || res.data.text

const showEdit = ref(false)
const saving = ref(false)
const form = ref(null)
const editing = reactive({
    id: null, name: '', device_type: 'shelly', host: '',
    channel: 0, pulse_ms: 300, active: true, kind: 'pulse', camera_ids: [],
})

const showConfirm = ref(false)
const busy = ref(false)
const confirm = reactive({ type: '', device: null })

const logOpen = ref(false)
const loadingLog = ref(false)
const log = ref([])

const typeOptions = computed(() =>
    props.device_types.map(value => ({ title: typeLabel(value), value }))
)

// ── Prüfregeln (spiegeln die Prüfung im Backend) ───────────────────────────

const requiredRule = v => !!String(v ?? '').trim() || t('cam.fieldRequired')
const hostRule = v => /^[A-Za-z0-9.-]+(:\d{1,5})?$/.test(String(v ?? '').trim()) || t('cam.deviceHostInvalid')
const channelRule = v => (Number.isInteger(v) && v >= 0 && v <= 15) || t('cam.deviceChannelInvalid')
const pulseRule = v => (Number.isInteger(v) && v >= 0 && v <= 60000) || t('cam.devicePulseInvalid')

// ── Anzeige ────────────────────────────────────────────────────────────────

const isActive = d => d.active === true || d.active === 't'
const isLight = d => d?.kind === 'light'

const cameraOptions = computed(() => props.cameras.map(c => ({ title: c.name, value: c.id })))

/** Namen der Kameras, die den Raum eines Lichts sehen */
function cameraNames(d) {
    return (d.camera_ids || [])
        .map(id => props.cameras.find(c => c.id === id)?.name)
        .filter(Boolean)
        .join(', ')
}

function formatClock(dt) {
    return new Date(dt).toLocaleTimeString(locale.value, { hour: '2-digit', minute: '2-digit' })
}
const isOk = v => v === true || v === 't'

function typeLabel(type) {
    return t('cam.deviceTypes.' + type, type)
}

function formatTime(dt) {
    if (!dt) return ''
    return new Date(dt).toLocaleString(locale.value, {
        day: '2-digit', month: '2-digit', year: 'numeric',
        hour: '2-digit', minute: '2-digit', second: '2-digit',
    })
}

function sourceText(row) {
    if (row.source === 'light') return t('cam.deviceLogLight')
    if (row.source === 'rule') {
        return row.rule_name ? t('cam.deviceLogRule', { name: row.rule_name }) : t('cam.deviceLogRuleGone')
    }
    return row.employee_name ? t('cam.deviceLogUser', { name: row.employee_name }) : t('cam.deviceLogManual')
}

// ── Anlegen / Bearbeiten ───────────────────────────────────────────────────

function openEdit(d) {
    Object.assign(editing, {
        id: d?.id ?? null,
        name: d?.name ?? '',
        device_type: d?.device_type ?? props.device_types[0] ?? 'shelly',
        host: d?.host ?? '',
        channel: Number(d?.channel ?? 0),
        pulse_ms: Number(d?.pulse_ms ?? 300),
        active: d ? isActive(d) : true,
        kind: d?.kind ?? 'pulse',
        camera_ids: [...(d?.camera_ids ?? [])],
    })
    showEdit.value = true
}

async function save() {
    const { valid } = await form.value.validate()
    if (!valid) return
    saving.value = true
    try {
        const res = await axios.post('/api/camera/', {
            action: 'saveDevice',
            id: editing.id, name: editing.name.trim(), device_type: editing.device_type,
            host: editing.host.trim(), channel: editing.channel, pulse_ms: editing.pulse_ms, active: editing.active,
            kind: editing.kind, camera_ids: editing.kind === 'light' ? editing.camera_ids : [],
        })
        if (res.data.success) {
            showEdit.value = false
            toast.success(t('cam.deviceSaved'))
            emit('changed')
        } else {
            toast.error(apiError(res))
        }
    } catch (e) { toast.error(e.message) }
    saving.value = false
}

// ── Schalten und Löschen ───────────────────────────────────────────────────

function askSwitch(d) {
    Object.assign(confirm, { type: 'switch', device: d })
    showConfirm.value = true
}

function askDelete(d) {
    Object.assign(confirm, { type: 'delete', device: d })
    showConfirm.value = true
}

async function doSwitch() {
    if (busy.value) return
    busy.value = true
    try {
        const res = await axios.post('/api/camera/', { action: 'switchDevice', id: confirm.device.id })
        if (res.data.success) toast.success(t('cam.deviceSwitched', { name: confirm.device.name }))
        else toast.error(apiError(res) || t('cam.deviceSwitchFailed'))
    } catch (e) { toast.error(e.message) }
    busy.value = false
    showConfirm.value = false
    emit('changed')
    if (logOpen.value) loadLog()
}

async function doDelete() {
    if (busy.value) return
    busy.value = true
    try {
        const res = await axios.post('/api/camera/', { action: 'deleteDevice', id: confirm.device.id })
        if (res.data.success) {
            toast.success(t('cam.deviceDeleted'))
            emit('changed')
        } else {
            toast.error(apiError(res))
        }
    } catch (e) { toast.error(e.message) }
    busy.value = false
    showConfirm.value = false
}

// ── Schaltprotokoll ────────────────────────────────────────────────────────

async function loadLog() {
    loadingLog.value = true
    try {
        const res = await axios.post('/api/camera/', { action: 'getDeviceLog', limit: 50 })
        if (res.data.success) log.value = res.data.payload.log || []
        else toast.error(apiError(res))
    } catch (e) { toast.error(e.message) }
    loadingLog.value = false
}

function toggleLog() {
    logOpen.value = !logOpen.value
    if (logOpen.value) loadLog()
}
</script>

<style scoped>
.dev-state {
    display: flex;
    justify-content: center;
    padding: var(--oserp-gap-lg);
    color: var(--oserp-text-muted);
}
.dev-table { margin-bottom: var(--oserp-gap-lg); }
.dev-name { font-weight: 600; }
.dev-off { opacity: 0.6; }
.dev-muted {
    color: var(--oserp-text-muted);
}
.dev-lit {
    color: var(--oserp-text-muted);
    font-weight: 600;
}
.dev-actions-col {
    white-space: nowrap;
    text-align: right;
}
.dev-log {
    border-top: 1px solid var(--oserp-border-soft);
    padding-top: var(--oserp-gap-sm);
}
.dev-form {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap);
}
.dev-grid {
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: var(--oserp-gap);
}
@media (max-width: 599px) {
    .dev-grid { grid-template-columns: 1fr; }
}
/* nur für Screenreader sichtbar; der unsichtbare Submit-Knopf lässt Enter im Formular speichern */
.dev-sr {
    position: absolute;
    width: 1px;
    height: 1px;
    overflow: hidden;
    clip: rect(0 0 0 0);
    white-space: nowrap;
}
</style>
