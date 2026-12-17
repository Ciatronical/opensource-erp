<!-- src/core/views/config/tabs/whisper-glossary.config.vue -->
<!--
    Fachbegriffe für die Spracheingabe: aus Artikeln und Arbeitsanweisungen
    gelernt, von Hand ergänzbar. Gehen als Vorgabe an den Whisper-Dienst.
-->
<template>
    <setting-row name="whisper_glossary" :label="t('aiHealth.glossaryTitle')" :help="t('aiHealth.glossaryIntro')" stacked>
        <v-textarea
            v-model="crmDefaults.whisper_glossary"
            :hint="t('aiHealth.glossary_help')"
            :aria-label="t('aiHealth.glossary')"
            persistent-hint
            rows="4"
            auto-grow
        />
        <template #details>
            <v-btn color="primary" variant="tonal" size="small" prepend-icon="mdi-school-outline" :loading="learning" @click="learnTerms">
                {{ t('aiHealth.learnButton') }}
            </v-btn>
        </template>
    </setting-row>
</template>

<script setup>
import { ref } from 'vue'
import { useI18n } from 'vue-i18n'
import axios from 'axios'
import SettingRow from '@/core/components/layout/setting-row.vue'
import * as toasts from '@/core/utils/toasts.js'

const props = defineProps({
    /** defaults_oserp der Firmenkonfiguration; das Ergebnis landet direkt im Feld */
    crmDefaults: { type: Object, required: true },
})

const { t } = useI18n()
const learning = ref(false)

async function learnTerms() {
    learning.value = true
    try {
        const { data } = await axios.post('/api/voice/', { action: 'learnWhisperTerms' })
        if (!data?.success || !data.payload) throw new Error(data?.text || '')
        props.crmDefaults.whisper_glossary = data.payload.glossary || ''
        toasts.success(t('aiHealth.learnDone', {
            count: data.payload.term_count || 0,
            articles: data.payload.from_articles || 0,
            instructions: data.payload.from_instructions || 0,
        }))
    } catch (e) {
        toasts.error(e.message || t('aiHealth.learnFailed'))
    } finally {
        learning.value = false
    }
}
</script>
