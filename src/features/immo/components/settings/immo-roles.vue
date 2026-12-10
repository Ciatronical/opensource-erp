<!-- src/features/immo/components/settings/immo-roles.vue -->
<!-- Rollen mit ihren Rechten (bearbeitbar außer Systemrollen) und Geltungsbereiche je Benutzer. -->
<template>
    <div>
        <v-progress-linear v-if="loading" indeterminate />
        <v-alert v-if="error" type="error" variant="tonal" density="compact">{{ store.errorText(error) }}</v-alert>
        <v-expansion-panels variant="accordion" class="mb-6">
            <v-expansion-panel v-for="r in items" :key="r.code">
                <v-expansion-panel-title>
                    {{ r.name }}
                    <v-chip size="x-small" variant="tonal" class="ms-2">{{ r.actions.length }}</v-chip>
                    <v-chip v-if="r.is_system" size="x-small" variant="tonal" class="ms-1" prepend-icon="mdi-lock-outline">{{ t('immo.settings.system') }}</v-chip>
                </v-expansion-panel-title>
                <v-expansion-panel-text>
                    <p v-if="r.description" class="immo-set__muted mb-2">{{ r.description }}</p>
                    <v-autocomplete v-model="draft[r.code]" :items="all_actions" multiple chips closable-chips :disabled="r.is_system" :label="t('immo.settings.rights')" />
                    <v-btn v-if="!r.is_system" color="primary" variant="flat" size="small" :loading="saving === r.code" @click="saveRole(r)">{{ t('immo.save') }}</v-btn>
                </v-expansion-panel-text>
            </v-expansion-panel>
        </v-expansion-panels>
        <h3 class="immo-set__h">{{ t('immo.settings.scopes') }}</h3>
        <p class="immo-set__muted mb-2">{{ t('immo.settings.scopes_hint') }}</p>
        <immo-entity-list entity="user_scopes_immo" embedded />
    </div>
</template>

<script setup>
import { computed, onMounted, reactive, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'
import { immoStore } from '../../stores/immo.store.js'
import { useImmoLoad } from '../../composables/useImmoLoad.js'
import ImmoEntityList from '../immo-entity-list.vue'

const { t } = useI18n()
const store = immoStore()
const { items, loading, error, load } = useImmoLoad('getRoles', {}, 'roles')
const draft = reactive({})
const saving = ref('')
const all_actions = computed(() => [...new Set(items.value.flatMap(r => r.actions))].sort())
watch(items, list => { for (const r of list) draft[r.code] = [...r.actions] })

async function saveRole(r) {
    saving.value = r.code
    try {
        await store.immoCall('saveRolePermissions', { code: r.code, name: r.name, actions: draft[r.code] })
        toast.success(t('immo.saved'))
        load()
    } catch (e) { store.showError(e) } finally { saving.value = '' }
}
onMounted(load)
</script>
