<!-- src/features/immo/components/documents/immo-correspondence-file.vue -->
<!--
    Korrespondenzakte: alle ein- und ausgehenden Schreiben zu einem Mieter, Vertrag, einer Einheit oder einem Haus,
    chronologisch (neueste zuerst) mit Versandstand und Zugang. Auch in anderen Bereichen einbindbar.

    Props: entity_type, entity_id, embedded
-->
<template>
    <div class="immo-corr">
        <div class="immo-corr__bar">
            <v-btn-toggle v-model="direction" density="compact" variant="outlined" divided mandatory>
                <v-btn value="">{{ t('immo.documents.letter.dir_all') }}</v-btn>
                <v-btn value="in">{{ t('immo.documents.letter.dir_in') }}</v-btn>
                <v-btn value="out">{{ t('immo.documents.letter.dir_out') }}</v-btn>
            </v-btn-toggle>
            <v-switch v-model="with_related" :label="t('immo.documents.letter.with_related')" hide-details color="primary" density="compact" />
            <v-spacer />
            <v-btn v-if="store.can('letter.write')" variant="tonal" size="small" prepend-icon="mdi-email-plus-outline" :to="{ name: 'immo-letter-new', query: { entity_type, entity_id: String(entity_id) } }">{{ t('immo.documents.letter.new') }}</v-btn>
        </div>
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-else-if="error" type="error" variant="tonal">
            {{ store.errorText(error) }}
            <template #append><v-btn size="small" variant="text" @click="load">{{ t('immo.retry') }}</v-btn></template>
        </v-alert>
        <div v-else-if="!items.length" class="immo-corr__empty">
            <v-icon size="x-large">mdi-email-open-multiple-outline</v-icon>
            <p>{{ t('immo.documents.letter.file_empty') }}</p>
        </div>
        <ol v-else class="immo-corr__list">
            <li v-for="c in items" :key="c.id" class="immo-corr__item">
                <v-icon :icon="c.direction_code === 'in' ? 'mdi-arrow-down-bold-box-outline' : 'mdi-arrow-up-bold-box-outline'" :aria-label="catLabel('communication_directions_immo', c.direction_code, c.direction_code)" />
                <div class="immo-corr__main">
                    <router-link class="immo-corr__subject" :to="{ name: 'immo-letter', params: { id: String(c.id) } }">{{ c.subject || catLabel('communication_types_immo', c.type_code, c.type_code) }}</router-link>
                    <span class="immo-corr__meta">
                        {{ formatDateTime(c.occurred_at) }} · {{ c.direction_code === 'in' ? (c.sender_name || '') : (c.recipient_summary || '') }}
                        <template v-if="c.dispatch"> · {{ catLabel('dispatch_channels_immo', c.dispatch.channel_code, c.dispatch.channel_code) }}</template>
                        <template v-if="c.dispatch?.legal_receipt_at"> · {{ t('immo.documents.letter.receipt_at', { date: formatDate(c.dispatch.legal_receipt_at) }) }}</template>
                    </span>
                </div>
                <v-chip size="x-small" variant="tonal" :color="status_color(c)">{{ status_text(c) }}</v-chip>
                <v-chip v-if="c.is_legally_relevant" size="x-small" variant="text" prepend-icon="mdi-scale-balance">{{ t('immo.documents.letter.legal') }}</v-chip>
            </li>
        </ol>
        <p v-if="total > items.length" class="immo-corr__more">{{ t('immo.documents.letter.more', { n: total - items.length }) }}</p>
    </div>
</template>

<script setup>
import { onMounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate, formatDateTime } from '../../composables/useImmoFormat.js'
import { catLabel } from '../../composables/useImmoCatalog.js'

const props = defineProps({ entity_type: { type: String, required: true }, entity_id: { type: [Number, String], required: true } })
const { t } = useI18n()
const store = immoStore()

const items = ref([])
const total = ref(0)
const loading = ref(false)
const error = ref(null)
const direction = ref('')
const with_related = ref(false)

const status_color = (c) => c.dispatch?.status_code === 'delivered' ? 'success' : ['returned', 'bounced', 'failed'].includes(c.dispatch?.status_code) ? 'error' : c.status_code === 'draft' ? undefined : 'primary'
const status_text = (c) => c.dispatch ? catLabel('dispatch_statuses_immo', c.dispatch.status_code, c.dispatch.status_code) : catLabel('communication_statuses_immo', c.status_code, c.status_code)

async function load() {
    loading.value = true
    error.value = null
    try {
        const res = await store.immoCall('immoCommunicationList', {
            entity_type: props.entity_type, entity_id: Number(props.entity_id), with_related: with_related.value, ...(direction.value ? { direction: direction.value } : {}), limit: 200,
        })
        items.value = res.communications || []
        total.value = res.total || 0
    } catch (e) {
        if (e.isMissing) items.value = []
        else error.value = e
    } finally { loading.value = false }
}
onMounted(load)
watch(() => [props.entity_type, props.entity_id, direction.value, with_related.value], load)
defineExpose({ reload: load })
</script>

<style scoped>
.immo-corr__bar { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-sm); margin-bottom: var(--oserp-gap-sm); }
.immo-corr__list { list-style: none; margin: 0; padding: 0; }
.immo-corr__item { display: flex; align-items: center; gap: var(--oserp-gap-sm); padding: var(--oserp-gap-sm) 0; border-bottom: 1px solid var(--oserp-border-soft); }
.immo-corr__main { display: flex; flex-direction: column; min-width: 0; flex: 1; }
.immo-corr__subject { color: var(--oserp-primary); text-decoration: none; overflow-wrap: anywhere; font-weight: 600; }
.immo-corr__meta, .immo-corr__more { color: var(--oserp-text-muted); font-size: 0.85em; }
.immo-corr__empty { text-align: center; color: var(--oserp-text-muted); padding: var(--oserp-gap-xl); }
</style>
