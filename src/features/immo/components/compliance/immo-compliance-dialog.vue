<!-- src/features/immo/components/compliance/immo-compliance-dialog.vue -->
<!--
    Wiederverwendbarer Dialog „Rechtsprüfung“ für jeden Vorgang (Abrechnung, Mieterhöhung, Kündigung, Schreiben …).

    Props: modelValue, entity_type, entity_id, title (optional), rule_code (optional), auto_run
    Events: update:modelValue, status({ blocking, warning_open, can_finalize })
-->
<template>
    <v-dialog :model-value="modelValue" :fullscreen="display.smAndDown.value" max-width="860" scrollable @update:model-value="emit('update:modelValue', $event)">
        <v-card>
            <div class="immo-compdlg__head">
                <v-icon>mdi-scale-balance</v-icon>
                <h2 class="immo-compdlg__title">{{ title || t('immo.compliance.title') }}</h2>
                <immo-ref-link :entity_type="entity_type" :entity_id="entity_id" />
                <v-spacer />
                <v-btn icon="mdi-close" variant="text" size="small" :aria-label="t('immo.close')" @click="emit('update:modelValue', false)" />
            </div>
            <v-card-text>
                <immo-compliance-panel v-if="modelValue" :entity_type="entity_type" :entity_id="entity_id" :rule_code="rule_code" :auto_run="auto_run" @status="emit('status', $event)" />
            </v-card-text>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { useDisplay } from 'vuetify'
import { useI18n } from 'vue-i18n'
import ImmoRefLink from '../immo-ref-link.vue'
import ImmoCompliancePanel from './immo-compliance-panel.vue'

defineProps({
    modelValue: Boolean,
    entity_type: { type: String, required: true },
    entity_id: { type: [Number, String], required: true },
    title: { type: String, default: '' },
    rule_code: { type: String, default: '' },
    auto_run: { type: Boolean, default: true },
})
const emit = defineEmits(['update:modelValue', 'status'])
const { t } = useI18n()
const display = useDisplay()
</script>

<style scoped>
.immo-compdlg__head { display: flex; align-items: center; flex-wrap: wrap; gap: var(--oserp-gap); padding: var(--oserp-gap-lg) var(--oserp-gap-lg) 0; }
.immo-compdlg__title { font-size: var(--oserp-section-title-size); font-weight: var(--oserp-section-title-weight); }
</style>
