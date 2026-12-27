<!-- src/features/immo/components/billing/billing-reason-dialog.vue -->
<!--
    Allgemeine Rückfrage mit Begründung (bestätigen, stornieren, neue Fassung, Verspätung entschuldigen, Vorauszahlung korrigieren …).
    Props: modelValue, title, text, label, confirm (Knopftext), color, busy, error, required (Begründung Pflicht), no_reason (nur Rückfrage).
    Der Slot "fields" nimmt zusätzliche Felder auf. Event: confirm(reason)
-->
<template>
    <v-dialog :model-value="modelValue" :fullscreen="display.smAndDown.value" max-width="520" @update:model-value="emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="d-flex align-center">{{ title }}<v-spacer /><v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="emit('update:modelValue', false)" /></v-card-title>
            <v-card-text>
                <p v-if="text" class="immo-bill-rd__text">{{ text }}</p>
                <slot name="fields" />
                <v-textarea v-if="!no_reason" v-model="reason" :label="label || t('immo.bill.reason.label')" rows="3" auto-grow :error-messages="error ? [error] : []" data-bill="reason" />
                <v-alert v-else-if="error" type="error" variant="tonal" density="compact">{{ error }}</v-alert>
            </v-card-text>
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" class="immo-bill-touch" @click="emit('update:modelValue', false)">{{ t('immo.cancel') }}</v-btn>
                <v-btn :color="color" variant="flat" class="immo-bill-touch" data-bill="reason-ok" :loading="busy" :disabled="disabled || (!no_reason && required && !reason.trim())" @click="emit('confirm', reason.trim())">{{ confirm }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { ref, watch } from 'vue'
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'

const props = defineProps({
    modelValue: Boolean, title: { type: String, default: '' }, text: { type: String, default: '' }, label: { type: String, default: '' }, confirm: { type: String, default: 'OK' },
    color: { type: String, default: 'primary' }, busy: Boolean, error: { type: String, default: '' }, required: { type: Boolean, default: true }, no_reason: Boolean, disabled: Boolean,
})
const emit = defineEmits(['update:modelValue', 'confirm'])
const { t } = useI18n()
const display = useDisplay()
const reason = ref('')
watch(() => props.modelValue, (v) => { if (v) reason.value = '' })
</script>

<style scoped>
.immo-bill-touch { min-height: 44px; }
.immo-bill-rd__text { margin: 0 0 var(--oserp-gap); }
</style>
