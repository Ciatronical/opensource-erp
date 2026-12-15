<!-- src/features/immo/components/immo-entity-dialog.vue -->
<!--
    Dialog mit dem generischen Formular (Anlegen, Bearbeiten, zum Stichtag ändern).

    Props: modelValue (offen), entity, id, defaults, mode ('auto'|'change'), title, hide, primary (Felder, die vorn stehen)
    Events: update:modelValue, saved(result)
-->
<template>
    <v-dialog
        :model-value="modelValue"
        :fullscreen="display.smAndDown.value"
        :max-width="primary.length ? 680 : 900"
        scrollable
        @update:model-value="emit('update:modelValue', $event)"
    >
        <v-card>
            <div class="immo-dialog__head">
                <h2 class="immo-dialog__title">{{ title_text }}</h2>
                <v-spacer />
                <v-btn icon="mdi-close" variant="text" size="small" :aria-label="t('immo.close')" @click="emit('update:modelValue', false)" />
            </div>
            <v-card-text>
                <immo-entity-form
                    v-if="modelValue"
                    :entity="entity"
                    :id="id"
                    :defaults="defaults"
                    :mode="mode"
                    :hide="hide"
                    :primary="primary"
                    @saved="onSaved"
                    @cancel="emit('update:modelValue', false)"
                />
            </v-card-text>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { computed } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../stores/immo.store.js'
import { entityLabel } from '../composables/useImmoFormat.js'
import ImmoEntityForm from './immo-entity-form.vue'

const props = defineProps({
    modelValue: Boolean,
    entity: { type: String, required: true },
    id: { type: [String, Number], default: null },
    defaults: { type: Object, default: () => ({}) },
    mode: { type: String, default: 'auto' },
    title: { type: String, default: '' },
    hide: { type: Array, default: () => [] },
    primary: { type: Array, default: () => [] },
})
const emit = defineEmits(['update:modelValue', 'saved'])
const { t } = useI18n()
const display = useDisplay()
const store = immoStore()

const title_text = computed(() => {
    if (props.title) return props.title
    const name = entityLabel(props.entity, store.entityInfo(props.entity)?.name)
    if (props.mode === 'change') return t('immo.change_from.title', { name })
    return props.id === null || props.id === '' ? t('immo.new_record', { name }) : t('immo.edit_record', { name })
})

function onSaved(result) {
    emit('saved', result)
    emit('update:modelValue', false)
}
</script>

<style scoped>
.immo-dialog__head { display: flex; align-items: center; padding: var(--oserp-gap-lg) var(--oserp-gap-lg) 0; }
.immo-dialog__title { font-size: var(--oserp-section-title-size); font-weight: var(--oserp-section-title-weight); }
</style>
