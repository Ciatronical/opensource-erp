<!-- src/features/immo/components/settings/immo-selfcheck.vue -->
<!-- Selbstprüfung des Moduls (immo_platform_selfcheck) als Ampel. -->
<template>
    <div>
        <div class="immo-set__bar">
            <v-chip :color="all_ok ? 'success' : 'warning'" variant="flat" :prepend-icon="all_ok ? 'mdi-check-circle-outline' : 'mdi-alert-outline'">
                {{ loading ? t('immo.badge.loading') : (all_ok ? t('immo.settings.check_ok') : t('immo.settings.check_issues')) }}
            </v-chip>
            <v-btn variant="text" size="small" prepend-icon="mdi-refresh" :loading="loading" @click="load">{{ t('immo.refresh') }}</v-btn>
            <v-spacer />
            <v-btn v-if="store.can('settings.manage')" variant="tonal" color="primary" prepend-icon="mdi-timer-play-outline" :loading="tick_running" data-test="tick-run" @click="runTick">{{ t('immo.settings.tick_run') }}</v-btn>
        </div>
        <p class="immo-set__hint">{{ t('immo.settings.tick_hint') }}</p>
        <v-alert v-if="tick_result" type="success" variant="tonal" density="compact" closable class="immo-set__tick" data-test="tick-result" @click:close="tick_result = null">
            {{ t('immo.settings.tick_done', { charges: tick_result.charges_created ?? 0, reminders: tick_result.reminders ?? 0, processes: tick_result.processes_started ?? 0 }) }}
        </v-alert>
        <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
        <v-list lines="two">
            <v-list-item v-for="c in items" :key="c.check" :title="immoLabel('immo.settings.check.' + c.check, c.check)">
                <template #prepend><v-icon :color="c.ok ? 'success' : 'warning'">{{ c.ok ? 'mdi-check-circle' : 'mdi-alert-circle' }}</v-icon></template>
                <template #subtitle>
                    <span v-if="c.ok">{{ t('immo.settings.check_item_ok') }}</span>
                    <span v-else>{{ t('immo.settings.check_n', { n: Array.isArray(c.details) ? c.details.length : 1 }) }}</span>
                </template>
            </v-list-item>
        </v-list>
    </div>
</template>

<script setup>
import { computed, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { useImmoLoad } from '../../composables/useImmoLoad.js'
import { immoLabel } from '../../composables/useImmoFormat.js'

const { t } = useI18n()
const store = immoStore()
const { items, data, loading, error, load } = useImmoLoad('getPlatformSelfcheck', {}, 'checks')
const all_ok = computed(() => !!data.value?.ok_all)

// Tagesabgleich (Taktgeber) von Hand anstossen: Sollstellungen des Monats, Erinnerungen, fällige Vorgänge.
// Im Normalbetrieb erledigt das der Hintergrunddienst (tools/oserp-immo-worker.php --tick).
const tick_running = ref(false)
const tick_result = ref(null)
const runTick = async () => {
    tick_running.value = true
    tick_result.value = null
    try {
        const res = await store.immoCall('runTick', {})
        tick_result.value = res?.steps ?? res ?? {}
        await load()
    } catch (e) {
        store.showError(e)
    } finally {
        tick_running.value = false
    }
}
onMounted(load)
</script>

<style scoped>
.immo-set__hint { margin: var(--oserp-gap-sm) 0; color: rgba(var(--v-theme-on-surface), var(--v-medium-emphasis-opacity)); }
.immo-set__tick { margin-bottom: var(--oserp-gap-sm); }
</style>
