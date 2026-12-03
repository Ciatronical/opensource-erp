<!-- src/core/views/hr/tabs/personnel/hr.personnel.staff.dialog.vue -->
<!--
    Wer ist Mitarbeiter?

    Nicht jedes Benutzerkonto gehört zu einem Menschen mit Arbeitsvertrag: die
    Wandanzeige in der Werkstatt, ein Tablet, ein Schnittstellen-Benutzer. Hier
    wird je Konto gewählt, ob es als Mitarbeiter geführt wird. Ausgenommene
    Konten erscheinen weder in den Personalakten noch in Lohn und Urlaub; ihre
    Anmeldung und ihre Daten bleiben unberührt. Jeder Schalter speichert sofort.
-->
<template>
    <v-dialog :model-value="modelValue" max-width="620" scrollable @update:model-value="emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="hr-staff__title">
                <v-icon class="me-2">mdi-account-check-outline</v-icon>
                {{ t('HrView.personnel.staff.title') }}
                <v-spacer />
                <v-btn icon="mdi-close" size="x-small" variant="text" @click="emit('update:modelValue', false)" />
            </v-card-title>
            <v-divider />
            <v-card-text>
                <p class="hr-staff__hint">{{ t('HrView.personnel.staff.hint') }}</p>
                <v-text-field
                    v-if="accounts.length > 8"
                    v-model="search"
                    :placeholder="t('HrView.personnel.staff.search')"
                    prepend-inner-icon="mdi-magnify"
                    density="compact"
                    variant="outlined"
                    hide-details
                    clearable
                    autofocus
                    class="hr-staff__search"
                />
                <v-list density="compact" class="hr-staff__list">
                    <v-list-item v-for="account in visible" :key="account.employee_id" class="hr-staff__row">
                        <v-list-item-title :class="{ 'hr-staff__off': !account.is_staff }">{{ account.name }}</v-list-item-title>
                        <v-list-item-subtitle>
                            {{ account.login }}
                            <template v-if="!account.is_staff && account.has_data"> · {{ t('HrView.personnel.staff.keepsData') }}</template>
                        </v-list-item-subtitle>
                        <template #append>
                            <v-switch
                                :model-value="account.is_staff"
                                :loading="saving === account.employee_id"
                                :disabled="saving !== null"
                                :label="account.is_staff ? t('HrView.personnel.staff.yes') : t('HrView.personnel.staff.no')"
                                :aria-label="account.name"
                                color="primary"
                                density="compact"
                                hide-details
                                @update:model-value="toggle(account, $event)"
                            />
                        </template>
                    </v-list-item>
                </v-list>
                <p v-if="!visible.length" class="hr-staff__hint">{{ t('HrView.personnel.staff.none') }}</p>
            </v-card-text>
            <v-divider />
            <v-card-actions>
                <span class="hr-staff__count">{{ t('HrView.personnel.staff.count', { staff: staffCount, total: accounts.length }) }}</span>
                <v-spacer />
                <v-btn color="primary" variant="flat" @click="emit('update:modelValue', false)">{{ t('HrView.personnel.staff.done') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { ref, computed, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { hrStore } from '@/core/stores/hr.store.js'
import * as toasts from '@/core/utils/toasts.js'

const props = defineProps({
    modelValue: { type: Boolean, default: false },
    // Zeilen aus getPersonnelOverview.accounts: { employee_id, name, login, is_staff, has_data }
    accounts: { type: Array, default: () => [] },
})
const emit = defineEmits(['update:modelValue', 'changed'])

const { t } = useI18n()
const hr = hrStore()

const search = ref('')
const saving = ref(null)

const visible = computed(() => {
    const term = (search.value || '').trim().toLowerCase()
    if (!term) return props.accounts
    return props.accounts.filter(a => [a.name, a.login].some(v => String(v || '').toLowerCase().includes(term)))
})
const staffCount = computed(() => props.accounts.filter(a => a.is_staff).length)

watch(() => props.modelValue, open => { if (open) search.value = '' })

async function toggle(account, is_staff) {
    saving.value = account.employee_id
    try {
        await hr.savePersonnelStaff(account.employee_id, !!is_staff)
        emit('changed')
    } catch (e) {
        toasts.error(t('HrView.personnel.error'))
    } finally {
        saving.value = null
    }
}
</script>

<style scoped>
.hr-staff__title {
    display: flex;
    align-items: center;
}

.hr-staff__hint {
    color: var(--oserp-text-muted);
    margin-bottom: var(--oserp-gap);
}

.hr-staff__search {
    margin-bottom: var(--oserp-gap-sm);
}

.hr-staff__list {
    padding: 0;
}

.hr-staff__row + .hr-staff__row {
    border-top: 1px solid var(--oserp-border);
}

.hr-staff__off {
    color: var(--oserp-text-muted);
}

.hr-staff__count {
    color: var(--oserp-text-muted);
    padding-inline-start: var(--oserp-gap);
}
</style>
