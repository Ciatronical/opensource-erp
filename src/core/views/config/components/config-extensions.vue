<!-- src/core/views/config/components/config-extensions.vue -->
<!--
    Erweiterungen: Module mit eigenem Datenbankschema (Tabelle extensions_oserp).
    Umschalten braucht ein Schema-Update und lädt die Anwendung neu — die
    Rückfrage dazu stellt die Elternansicht (context.toggleExtension).
-->
<template>
    <div>
        <setting-row
            v-for="extension in extensions"
            :key="extension.name"
            :name="'extension_' + extension.name"
            :label="extension.title"
            :help="extension.description"
            :icon="extension.icon"
            :active="extension.active"
            compact
        >
            <v-switch
                :model-value="extension.active"
                :disabled="isBlocked(extension)"
                :aria-label="extension.title"
                @update:model-value="value => context.toggleExtension({ name: extension.name, enabled: !!value })"
            />
            <template v-if="isBlocked(extension)" #details>
                <span class="config-extensions__blocked">
                    <v-icon size="small">mdi-lock-outline</v-icon>
                    {{ t('extensions.blocked_by', { names: blockingTitles(extension) }) }}
                </span>
            </template>
        </setting-row>
        <p v-if="!extensions.length" class="config-extensions__none">{{ t('extensions.none') }}</p>
    </div>
</template>

<script setup>
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'
import SettingRow from '@/core/components/layout/setting-row.vue'

const props = defineProps({
    context: { type: Object, required: true },
})

const { t } = useI18n()
const extensions = computed(() => props.context.extensions || [])

/** Gesperrt, solange eine Erweiterung aktiv ist, die sich mit dieser ausschließt */
function isBlocked(extension) {
    return !extension.active && (extension.blocked_by || []).length > 0
}

function blockingTitles(extension) {
    return extension.blocked_by.map(name => extensions.value.find(e => e.name === name)?.title || name).join(', ')
}
</script>

<style scoped>
.config-extensions__blocked,
.config-extensions__none {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.config-extensions__none {
    margin: 0;
    padding: var(--oserp-gap) var(--oserp-gap-lg);
}
</style>
