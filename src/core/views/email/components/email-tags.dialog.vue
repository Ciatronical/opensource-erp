<!-- src/core/views/email/components/email-tags.dialog.vue -->
<!--
    Schlagwörter verwalten: Name, Farbe, Reihenfolge (die ersten neun liegen auf
    den Tasten 1–9). Gespeichert wird die ganze Liste für die Firma; an den
    Nachrichten selbst hält der Mailserver die Schlagwörter fest.
-->
<template>
    <v-dialog :model-value="modelValue" max-width="520" scrollable @update:model-value="$emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="tags__head">
                <v-icon size="small" class="mr-2">mdi-tag-multiple-outline</v-icon>
                <span class="text-subtitle-1">{{ t('EmailView.tags.title') }}</span>
                <v-spacer />
                <v-btn icon="mdi-close" size="x-small" variant="text" :title="t('EmailView.close')" @click="$emit('update:modelValue', false)" />
            </v-card-title>
            <v-divider />

            <v-card-text class="tags__body">
                <p class="tags__hint">{{ t('EmailView.tags.hint') }}</p>

                <div v-if="!rows.length" class="tags__hint">{{ t('EmailView.tags.empty') }}</div>
                <div v-for="(row, i) in rows" :key="row.id" class="tags__row">
                    <kbd class="tags__key">{{ i < 9 ? i + 1 : '' }}</kbd>
                    <input v-model="row.color" type="color" class="tags__color" :title="t('EmailView.tags.color')" :aria-label="t('EmailView.tags.color')">
                    <v-text-field
                        v-model="row.name"
                        :placeholder="t('EmailView.tags.name')"
                        :aria-label="t('EmailView.tags.name')"
                        variant="outlined"
                        density="compact"
                        hide-details
                        single-line
                        maxlength="40"
                        @keydown.enter.prevent="save"
                    />
                    <v-btn icon="mdi-arrow-up" size="x-small" variant="text" :disabled="i === 0" :title="t('EmailView.tags.moveUp')" @click="move(i, -1)" />
                    <v-btn icon="mdi-arrow-down" size="x-small" variant="text" :disabled="i === rows.length - 1" :title="t('EmailView.tags.moveDown')" @click="move(i, 1)" />
                    <v-btn icon="mdi-delete-outline" size="x-small" variant="text" :title="t('EmailView.tags.remove')" @click="rows.splice(i, 1)" />
                </div>

                <div>
                    <v-btn variant="text" size="small" color="primary" prepend-icon="mdi-plus" @click="add">{{ t('EmailView.tags.add') }}</v-btn>
                </div>
            </v-card-text>

            <v-divider />
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" @click="$emit('update:modelValue', false)">{{ t('EmailView.cancel') }}</v-btn>
                <v-btn variant="flat" color="primary" :loading="saving" @click="save">{{ t('EmailView.tags.save') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { ref, watch, nextTick } from 'vue'
import axios from 'axios'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'

const props = defineProps({
    modelValue: { type: Boolean, default: false },
    tags: { type: Array, default: () => [] },
})
const emit = defineEmits(['update:modelValue', 'saved'])

const { t } = useI18n()
// Farben für neue Schlagwörter, der Reihe nach
const PALETTE = ['#00897B', '#C2185B', '#5D4037', '#0277BD', '#EF6C00', '#558B2F', '#6A1B9A', '#455A64']

const rows = ref([])
const saving = ref(false)
let nextId = 1

watch(() => props.modelValue, (open) => {
    if (!open) return
    // Arbeitskopie; die Vorgaben bekommen ihren Namen in der Sprache des Nutzers
    rows.value = props.tags.map(tag => {
        const preset = /^\$label([1-5])$/.exec(tag.key)
        return { id: nextId++, key: tag.key, color: tag.color, name: tag.name || (preset ? t('EmailView.tags.defaults.label' + preset[1]) : tag.key) }
    })
})

function add() {
    rows.value.push({ id: nextId++, key: '', name: '', color: PALETTE[rows.value.length % PALETTE.length] })
    nextTick(() => {
        const fields = document.querySelectorAll('.tags__row input[type="text"]')
        fields[fields.length - 1]?.focus()
    })
}

function move(index, delta) {
    const [row] = rows.value.splice(index, 1)
    rows.value.splice(index + delta, 0, row)
}

async function save() {
    saving.value = true
    try {
        const resp = await axios.post('/api/email/', {
            action: 'saveEmailTags',
            tags: rows.value.filter(r => r.name.trim()).map(({ key, name, color }) => ({ key, name: name.trim(), color })),
        })
        if (!resp.data.success) throw new Error(resp.data.payload || resp.data.text)
        emit('saved', resp.data.payload.tags)
        toast.success(t('EmailView.tags.saved'))
        emit('update:modelValue', false)
    } catch (err) {
        toast.error(err.message)
    } finally {
        saving.value = false
    }
}
</script>

<style scoped>
.tags__head {
    display: flex;
    align-items: center;
    padding: var(--oserp-gap-sm) var(--oserp-gap);
    background: var(--oserp-section-head-bg);
}

.tags__body {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-sm);
}

.tags__hint {
    margin: 0;
    color: var(--oserp-text-muted);
    font-size: 0.8125rem;
    line-height: 1.5;
}

.tags__row {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-xs);
}

.tags__key {
    flex: 0 0 22px;
    color: var(--oserp-text-muted);
    font-size: 0.75rem;
    text-align: center;
}

.tags__color {
    flex: 0 0 34px;
    width: 34px;
    height: 34px;
    padding: 2px;
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius-sm);
    background: transparent;
    cursor: pointer;
}
</style>
