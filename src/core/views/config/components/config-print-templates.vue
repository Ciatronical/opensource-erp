<!-- src/core/views/config/components/config-print-templates.vue -->
<!--
    Druckvorlagen: aktives Set wählen, neues Set aus einer mitgelieferten
    Vorlage anlegen, Vorlageneditor öffnen.
-->
<template>
    <div>
        <setting-row name="templates" :label="t('ConfigView.templates.active')" :help="t('templateSetAppliesImmediately')">
            <v-select
                :model-value="defaults.templates"
                :items="templateSets"
                item-title="label"
                item-value="name"
                :loading="activating"
                :no-data-text="t('noTemplateSetsFound')"
                :aria-label="t('ConfigView.templates.active')"
                @update:model-value="activate"
            >
                <!-- Herkunft am Eintrag, damit Kopien derselben Vorlage unterscheidbar sind -->
                <template #item="{ props: itemProps, item }">
                    <v-list-item v-bind="itemProps" :subtitle="item.basedOn ? t('basedOnMaster', { master: item.basedOn }) : ''" />
                </template>
            </v-select>
            <template #details>
                <div class="config-templates__buttons">
                    <v-btn variant="tonal" size="small" prepend-icon="mdi-plus" @click="openCreate">
                        {{ t('ConfigView.templates.create') }}
                    </v-btn>
                    <!-- Vorlageneditor: nur Systemadministratoren (Route verlangt requiresAdmin) -->
                    <v-btn
                        v-if="store.session.is_admin"
                        variant="tonal"
                        size="small"
                        prepend-icon="mdi-drawing-box"
                        :to="{ name: 'template-designer' }"
                    >
                        {{ t('openTemplateDesigner') }}
                    </v-btn>
                </div>
            </template>
        </setting-row>

        <v-dialog v-model="dialogOpen" max-width="480">
            <v-card :title="t('ConfigView.templates.create')" :subtitle="t('ConfigView.templates.createHelp')">
                <v-card-text class="config-templates__form">
                    <v-select
                        v-model="master"
                        :items="masterSets"
                        item-title="label"
                        item-value="name"
                        :label="t('masterTemplate')"
                        variant="outlined"
                        density="compact"
                        hide-details="auto"
                    />
                    <v-text-field
                        v-model="name"
                        :label="t('newName')"
                        :error-messages="nameError"
                        variant="outlined"
                        density="compact"
                        hide-details="auto"
                        autofocus
                        @keyup.enter="create"
                    />
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn @click="dialogOpen = false">{{ t('cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="creating" :disabled="!canCreate" @click="create">
                        {{ t('createCopy') }}
                    </v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import SettingRow from '@/core/components/layout/setting-row.vue'
import { oserpStore } from '@/core/stores/oserp.store.js'
import { fakturaStore } from '@/core/stores/faktura.store.js'
import * as toasts from '@/core/utils/toasts.js'

const props = defineProps({
    defaults: { type: Object, required: true },
})

const { t } = useI18n()
const store = oserpStore()
const faktura = fakturaStore()

const templateSets = ref([])
const masterSets = ref([])
const activating = ref(false)
const dialogOpen = ref(false)
const creating = ref(false)
const master = ref('')
const name = ref('')

onMounted(load)

async function load() {
    try {
        const data = await faktura.getTemplateList()
        templateSets.value = data.templateSets || []
        masterSets.value = data.masterSets || []
    } catch (e) {
        console.error('Fehler beim Laden der Druckvorlagen:', e)
        toasts.error(t('templateSetsLoadFailed'))
    }
}

// Dieselben Zeichen, die das Backend durchlässt — sonst würde der Name still beschnitten
const nameError = computed(() => {
    const value = name.value.trim()
    if (!value) return ''
    if (!/^[a-zA-Z0-9_-]+$/.test(value)) return t('templateSetNameInvalid')
    if (templateSets.value.some(s => s.label.toLowerCase() === value.toLowerCase())) return t('templateSetNameExists')
    return ''
})
const canCreate = computed(() => !!master.value && !!name.value.trim() && !nameError.value)

/**
 * Set aktivieren: sofort gegen das Backend, denn saveTemplateSet prüft, ob das
 * Verzeichnis existiert — ein toter Pfad in defaults.templates bricht jeden
 * Druck. Das Formular zieht erst nach dem Erfolg nach.
 */
async function activate(templateSet) {
    if (!templateSet) return
    activating.value = true
    try {
        await faktura.saveTemplateSet(templateSet)
        props.defaults.templates = templateSet
        toasts.success(t('templateSetActivated'))
    } catch (e) {
        console.error('Fehler beim Aktivieren der Druckvorlagen:', e)
        toasts.error(t('templateSetActivateFailed'))
    } finally {
        activating.value = false
    }
}

function openCreate() {
    name.value = ''
    master.value = master.value || masterSets.value[0]?.name || ''
    dialogOpen.value = true
}

async function create() {
    if (!canCreate.value) return
    creating.value = true
    try {
        const created = await faktura.createTemplateSet(master.value, name.value.trim())
        await load()
        // Das Backend hat das neue Set schon aktiviert — nachziehen, sonst
        // schreibt das nächste Speichern wieder das alte
        if (created?.name) props.defaults.templates = created.name
        dialogOpen.value = false
        toasts.success(t('templateSetCreated'))
    } catch (e) {
        console.error('Fehler beim Anlegen der Druckvorlagen:', e)
        toasts.error(e?.text || t('templateSetCreateFailed'))
    } finally {
        creating.value = false
    }
}
</script>

<style scoped>
.config-templates__buttons {
    display: flex;
    flex-wrap: wrap;
    gap: var(--oserp-gap-sm);
}

.config-templates__form {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-lg);
}
</style>
