// src/core/views/config/tabs/aiDefaultsConfig.js
//
// Seite „KI und Spracheingabe" (Schlüssel in defaults_oserp). Aufbau wie
// crmDefaultsConfig.js.
//
// ai_external_enabled ist der zentrale Schalter: aus heißt, kein Assistent
// ruft die Anthropic-API auf (Backend: resolveAiModel → AI_EXTERNAL_DISABLED).
// Der Datenschutzhinweis steht bewusst vor den Schlüsseln.

import { AI_ASSISTANTS, aiModelsFor } from '@/core/constants/aiModels.js'
import { isOn } from '../configSections.js'

const cloudOff = d => !isOn(d.ai_external_enabled ?? true)

const aiDefaultsConfig = [
    {
        name: 'ai_cloud', type: 'headline', icon: 'mdi-cloud-lock-outline', label: 'aiHealth.cloudTitle', help: 'aiHealth.cloudIntro',
        actionKey: 'crm_fields.anthropicBilling', actionUrl: 'https://console.anthropic.com/settings/billing',
    },
    { name: 'ai_cloud_notice', type: 'info', color: 'warning', label: 'aiHealth.cloudNotice' },
    { name: 'ai_external_enabled', type: 'checkbox', default: true, label: 'aiHealth.cloudSwitch' },
    { name: 'ai_cloud_off', type: 'info', label: 'aiHealth.cloudOffHint', showIf: cloudOff },
    { name: 'anthropic_api_key', type: 'password', label: 'crm_fields.anthropicApiKey', tooltip: 'crm_fields.anthropicApiKey_help', disabledIf: cloudOff },
    { name: 'openai_api_key', type: 'password', label: 'crm_fields.openaiApiKey', tooltip: 'crm_fields.openaiApiKey_help', disabledIf: cloudOff },

    { name: 'ai_models', type: 'headline', icon: 'mdi-robot-outline', label: 'aiModels.configTitle', help: 'aiModels.configIntro', keywords: ['claude', 'opus', 'sonnet', 'haiku', 'modell', 'model', 'assistent'] },
    // Leerer Wert: das Backend nimmt seine Vorgabe. Modelle, die ein Assistent
    // nicht verträgt, stehen bei ihm nicht zur Wahl.
    ...AI_ASSISTANTS.map(assistant => ({
        name: assistant.key,
        type: 'select',
        items: [
            { value: '', titleKey: 'aiModels.serverDefault' },
            ...aiModelsFor(assistant.id).map(m => ({ value: m.value, title: m.label, hintKey: m.hintKey })),
        ],
        label: assistant.labelKey,
        tooltip: assistant.prompt ? 'aiModels.configHintPrompt' : undefined,
        disabledIf: cloudOff,
    })),

    { name: 'ai_voice', type: 'headline', icon: 'mdi-microphone-outline', label: 'aiHealth.voiceTitle', help: 'aiHealth.voiceIntro', keywords: ['whisper', 'sprache', 'diktieren', 'glossar', 'fachbegriffe'] },
    { name: 'whisper_url', type: 'input', size: 60, placeholder: 'http://127.0.0.1:3002', label: 'aiHealth.whisperUrl', tooltip: 'aiHealth.whisperUrl_help' },
    { name: 'whisper_token', type: 'password', label: 'aiHealth.whisperToken', tooltip: 'aiHealth.whisperToken_help' },
    { name: 'whisper_glossary', type: 'component', component: 'whisper-glossary' },

    { name: 'ai_local', type: 'headline', icon: 'mdi-server-outline', label: 'crm_fields.localAi', help: 'aiHealth.localAiIntro', keywords: ['ollama', 'llm', 'lokal'] },
    { name: 'llm_url', type: 'input', size: 60, placeholder: 'http://127.0.0.1:11434', label: 'crm_fields.llmUrl', tooltip: 'crm_fields.llmUrl_help' },
    { name: 'llm_model', type: 'input', size: 60, label: 'crm_fields.llmModel', tooltip: 'crm_fields.llmModel_help' },

    { name: 'ai_weights', type: 'headline', icon: 'mdi-tune', label: 'aiHealth.weightsTitle', help: 'aiHealth.weightsIntro' },
    { name: 'ai_gewicht_rechnungen', type: 'input', inputType: 'number', label: 'crm_fields.aiGewichtRechnungen', tooltip: 'crm_fields.aiGewichtRechnungen_help' },
    { name: 'ai_gewicht_auftraege', type: 'input', inputType: 'number', label: 'crm_fields.aiGewichtAuftraege', tooltip: 'crm_fields.aiGewichtAuftraege_help' },
    { name: 'ai_gewicht_angebote', type: 'input', inputType: 'number', label: 'crm_fields.aiGewichtAngebote', tooltip: 'crm_fields.aiGewichtAngebote_help' },
]

export default aiDefaultsConfig
