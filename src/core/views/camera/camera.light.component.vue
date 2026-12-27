<!-- src/core/views/camera/camera.light.component.vue -->
<!--
    Lichtautomatik auf einen Blick: Alarmzeit und ob sie gerade gilt, Leuchtdauer,
    die Lichter mit ihren Kameras und die Alarmbereiche der Außenkameras.

    Eingestellt wird an drei Stellen, auf die die Karte verweist: Alarmzeit und
    Leuchtdauer in der Firmenkonfiguration, Lichter bei den Schaltgeräten darunter,
    Alarmbereiche im Zonen-Editor der Kamera. Hier lässt sich nur die Alarmzeit testen.
-->
<template>
    <section-card :title="t('cam.lightTitle')" icon="mdi-lightbulb-on-outline" :subtitle="t('cam.lightHint')">
        <template #actions>
            <v-btn size="small" variant="tonal" prepend-icon="mdi-cog-outline" @click="openConfig">
                {{ t('cam.lightConfigure') }}
            </v-btn>
        </template>

        <div v-if="loading && !status" class="light-state"><v-progress-circular indeterminate size="24" /></div>
        <div v-else-if="!status || !status.schema_ready" class="light-state">{{ t('cam.lightSchemaMissing') }}</div>

        <template v-else>
            <v-alert v-if="!status.enabled" type="info" variant="tonal" density="compact" class="light-off">
                {{ t('cam.lightOff') }}
            </v-alert>

            <!-- Die drei Zahlen, auf die es ankommt -->
            <div class="light-tiles">
                <div class="light-tile">
                    <v-icon size="28" :color="status.alarm_active ? 'error' : undefined">mdi-alarm-light-outline</v-icon>
                    <div>
                        <div class="light-tile-label">{{ t('cam.lightAlarmTime') }}</div>
                        <div class="light-tile-value">{{ t('cam.lightAlarmRange', { from: status.alarm_from, to: status.alarm_to }) }}</div>
                        <v-chip size="x-small" variant="tonal" :color="status.alarm_active ? 'error' : undefined">
                            {{ status.test_until ? t('cam.lightTestRunning', { time: formatClock(status.test_until) })
                                : status.alarm_active ? t('cam.lightAlarmNow') : t('cam.lightAlarmNotNow') }}
                        </v-chip>
                    </div>
                </div>
                <div class="light-tile">
                    <v-icon size="28">mdi-timer-outline</v-icon>
                    <div>
                        <div class="light-tile-label">{{ t('cam.lightDuration') }}</div>
                        <div class="light-tile-value">{{ t('cam.lightMinutes', { n: status.minutes }) }}</div>
                    </div>
                </div>
            </div>

            <!-- Was passiert wann: zwei Sätze statt einer Regeltabelle -->
            <div class="light-rules">
                <div class="light-rule">
                    <v-icon size="20">mdi-white-balance-sunny</v-icon>
                    <span>{{ t('cam.lightRuleDay') }}</span>
                </div>
                <div class="light-rule">
                    <v-icon size="20" color="error">mdi-weather-night</v-icon>
                    <span>{{ t('cam.lightRuleAlarm') }}</span>
                </div>
            </div>

            <div class="light-columns">
                <div>
                    <div class="light-head">{{ t('cam.lightLights') }}</div>
                    <div v-if="status.lights.length === 0" class="light-muted">{{ t('cam.lightLightsNone') }}</div>
                    <div v-for="l in status.lights" :key="l.id" class="light-row" :class="{ 'light-row-off': !l.active }">
                        <v-icon size="20" :color="l.light_until ? 'warning' : undefined">
                            {{ l.light_until ? 'mdi-lightbulb-on' : 'mdi-lightbulb-outline' }}
                        </v-icon>
                        <div>
                            <div class="light-name">{{ l.name }}</div>
                            <div class="light-muted">
                                {{ l.cameras.length ? l.cameras.join(', ') : t('cam.lightOnlyAlarm') }}
                                <template v-if="l.light_until"> · {{ t('cam.deviceLitUntil', { time: formatClock(l.light_until) }) }}</template>
                            </div>
                        </div>
                    </div>
                </div>
                <div>
                    <div class="light-head">{{ t('cam.lightAlarmZones') }}</div>
                    <div v-if="status.alarm_zones.length === 0" class="light-muted">{{ t('cam.lightAlarmZonesNone') }}</div>
                    <div v-for="(z, i) in status.alarm_zones" :key="i" class="light-row">
                        <v-icon size="20">mdi-vector-polygon</v-icon>
                        <div>
                            <div class="light-name">{{ z.camera }}</div>
                            <div class="light-muted">{{ z.zone }}</div>
                        </div>
                    </div>
                    <div class="light-muted light-zone-hint">{{ t('cam.lightAlarmZonesHint') }}</div>
                </div>
            </div>

            <div class="light-test">
                <v-btn
                    v-if="!status.test_until" size="small" variant="tonal" color="warning" prepend-icon="mdi-test-tube"
                    :loading="testing" :disabled="!status.enabled" @click="setTest(30)"
                >{{ t('cam.lightTestStart') }}</v-btn>
                <v-btn
                    v-else size="small" variant="tonal" prepend-icon="mdi-stop-circle-outline"
                    :loading="testing" @click="setTest(0)"
                >{{ t('cam.lightTestStop') }}</v-btn>
                <span class="light-muted">{{ t('cam.lightTestHint') }}</span>
            </div>
        </template>
    </section-card>
</template>

<script setup>
import { ref, onMounted } from 'vue'
import { useI18n } from 'vue-i18n'
import { useRouter } from 'vue-router'
import axios from 'axios'
import SectionCard from '@/core/components/layout/section-card.vue'
import * as toast from '@/core/utils/toasts.js'

const { t, locale } = useI18n()
const router = useRouter()

const status = ref(null)
const loading = ref(false)
const testing = ref(false)

/** Fehlermeldung einer API-Antwort: der Klartext (payload), sonst der Fehlercode */
const apiError = res => (typeof res.data.payload === 'string' && res.data.payload) || res.data.text

function formatClock(dt) {
    return new Date(dt).toLocaleTimeString(locale.value, { hour: '2-digit', minute: '2-digit' })
}

async function load() {
    loading.value = true
    try {
        const res = await axios.post('/api/camera/', { action: 'getLightStatus' })
        if (res.data.success) status.value = res.data.payload
        else toast.error(apiError(res))
    } catch (e) { toast.error(e.message) }
    loading.value = false
}

/** Alarmzeit testen: minutes = Dauer, 0 = Test beenden */
async function setTest(minutes) {
    testing.value = true
    try {
        const res = await axios.post('/api/camera/', { action: 'setAlarmTest', minutes })
        if (res.data.success) {
            toast.success(minutes > 0 ? t('cam.lightTestStarted') : t('cam.lightTestStopped'))
            await load()
        } else {
            toast.error(apiError(res))
        }
    } catch (e) { toast.error(e.message) }
    testing.value = false
}

function openConfig() {
    router.push({ name: 'client-defaults', query: { tab: 'features', focus: 'camera_light_active' } })
}

onMounted(load)

// Die Elternansicht lädt neu, wenn sich Schaltgeräte oder Zonen geändert haben
defineExpose({ load })
</script>

<style scoped>
.light-state {
    display: flex;
    justify-content: center;
    padding: var(--oserp-gap-lg);
    color: var(--oserp-text-muted);
}
.light-off { margin-bottom: var(--oserp-gap-lg); }
.light-tiles {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(220px, 1fr));
    gap: var(--oserp-gap);
    margin-bottom: var(--oserp-gap-lg);
}
.light-tile {
    display: flex;
    align-items: flex-start;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap);
    border: 1px solid var(--oserp-border-soft);
    border-radius: var(--oserp-radius);
    background: var(--oserp-surface-soft);
}
.light-tile-label { color: var(--oserp-text-muted); }
.light-tile-value {
    font-size: var(--oserp-title-size);
    font-weight: 600;
}
.light-rules {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-sm);
    margin-bottom: var(--oserp-gap-lg);
}
.light-rule {
    display: flex;
    align-items: flex-start;
    gap: var(--oserp-gap-sm);
}
.light-columns {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(260px, 1fr));
    gap: var(--oserp-gap-xl);
    margin-bottom: var(--oserp-gap-lg);
}
.light-head {
    font-weight: 600;
    margin-bottom: var(--oserp-gap-sm);
}
.light-row {
    display: flex;
    align-items: flex-start;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap-xs) 0;
}
.light-row-off { opacity: 0.6; }
.light-name { font-weight: 600; }
.light-muted { color: var(--oserp-text-muted); }
.light-zone-hint { margin-top: var(--oserp-gap-sm); }
.light-test {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: var(--oserp-gap);
    border-top: 1px solid var(--oserp-border-soft);
    padding-top: var(--oserp-gap);
}
</style>
