<!-- src/features/immo/components/meters/immo-reading-rounds.vue -->
<!--
    Ablese-Rundgänge eines Hauses: neuen Rundgang starten (Stichtag, Name) und angefangene Rundgänge fortsetzen.
    Der Rundgang selbst ist die Handy-Ansicht (Route immo-reading-round).

    Props: building_id, key_date
-->
<template>
    <div class="rds">
        <section-card :title="t('immo.meters.rounds.new_title')" icon="mdi-walk">
            <p class="rds__help">{{ t('immo.meters.rounds.new_help') }}</p>
            <div class="rds__form">
                <v-text-field v-model="key_date" type="date" :label="t('immo.meters.batch.key_date')" class="rds__field" :error-messages="errors.key_date" />
                <v-text-field v-model="name" :label="t('immo.meters.rounds.name')" :placeholder="t('immo.meters.rounds.name_hint')" class="rds__field" />
                <v-btn class="meters-labelled" color="primary" variant="flat" size="large" prepend-icon="mdi-play" :loading="starting" :disabled="!store.can('reading.write')" data-test="round-start" @click="start">{{ t('immo.meters.rounds.start') }}</v-btn>
            </div>
            <v-alert v-if="error" type="error" variant="tonal" density="compact" class="mt-2">{{ store.errorText(error) }}</v-alert>
        </section-card>

        <section-card :title="t('immo.meters.rounds.list_title')" icon="mdi-history" class="rds__gap">
            <v-progress-linear v-if="loading" indeterminate />
            <p v-else-if="!rounds.length" class="rds__empty">{{ t('immo.meters.rounds.empty') }}</p>
            <ul v-else class="rds__list">
                <li v-for="r in rounds" :key="r.id">
                    <router-link :to="{ name: 'immo-reading-round', params: { id: String(r.id) } }" class="rds__item">
                        <v-icon :icon="r.is_closed ? 'mdi-check-circle' : 'mdi-timer-sand'" :color="r.is_closed ? 'success' : 'warning'" />
                        <span class="rds__main"><strong>{{ r.name }}</strong><span class="rds__meta">{{ t('immo.meters.round.subtitle', { date: formatDate(r.key_date) }) }}</span></span>
                        <v-chip size="small" variant="tonal" :color="r.is_closed ? 'success' : undefined">{{ r.is_closed ? t('immo.meters.round.closed') : t('immo.meters.rounds.open') }}</v-chip>
                        <v-icon icon="mdi-chevron-right" />
                    </router-link>
                </li>
            </ul>
        </section-card>
    </div>
</template>

<script setup>
import { ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate } from '../../composables/useImmoFormat.js'
import { isoDate } from './useMeters.js'

const props = defineProps({ building_id: { type: [Number, String], required: true }, key_date: { type: String, default: '' } })
const { t } = useI18n()
const router = useRouter()
const store = immoStore()

const key_date = ref(props.key_date || isoDate())
const name = ref('')
const rounds = ref([])
const loading = ref(false)
const starting = ref(false)
const error = ref(null)
const errors = ref({})

async function load() {
    loading.value = true
    try {
        const res = await store.immoCall('entityList', { entity: 'reading_rounds_immo', limit: 50, sort: [{ column: 'key_date', dir: 'desc' }, { column: 'id', dir: 'desc' }],
            filter: [{ column: 'building_id', op: 'eq', value: Number(props.building_id) }] })
        rounds.value = (res.rows || []).map(r => ({ id: r.key, ...r.values }))
    } catch { rounds.value = [] } finally { loading.value = false }
}

async function start() {
    starting.value = true; error.value = null; errors.value = {}
    try {
        const res = await store.immoCall('createReadingRound', { building_id: Number(props.building_id), key_date: key_date.value, ...(name.value ? { name: name.value } : {}) })
        router.push({ name: 'immo-reading-round', params: { id: String(res.round_id) } })
    } catch (e) {
        errors.value = store.fieldErrors(e)
        if (!Object.keys(errors.value).length) error.value = e
    } finally {
        starting.value = false
    }
}
watch(() => props.key_date, v => { if (v) key_date.value = v })
watch(() => props.building_id, load, { immediate: true })
</script>

<style scoped>
.rds__help { color: var(--oserp-text-muted); margin-bottom: var(--oserp-gap); max-width: 44rem; }
.rds__form { display: flex; flex-wrap: wrap; gap: var(--oserp-gap); align-items: flex-start; }
.rds__field { flex: 1 1 14rem; max-width: 22rem; }
.rds__gap { margin-top: var(--oserp-gap); }
.rds__empty { color: var(--oserp-text-muted); }
.rds__list { list-style: none; padding: 0; margin: 0; display: flex; flex-direction: column; gap: var(--oserp-gap-sm); }
.rds__item { display: flex; align-items: center; gap: var(--oserp-gap); padding: var(--oserp-gap); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius); color: inherit; text-decoration: none; min-height: 3.25rem; }
.rds__item:hover, .rds__item:focus-visible { background: var(--oserp-surface-soft); }
.rds__main { flex: 1 1 auto; display: flex; flex-direction: column; min-width: 0; }
.rds__meta { color: var(--oserp-text-muted); font-size: 0.85rem; }
</style>
