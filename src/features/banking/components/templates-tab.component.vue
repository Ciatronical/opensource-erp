<!--
    Reiter „Vorlagen“ im Banking: wiederkehrende Überweisungen als Karten.

    Bedienidee: Jede Vorlage ist eine Karte mit Empfänger, Betrag und dem für
    heute aufgelösten Verwendungszweck. „Überweisen“ auf der Karte oder die
    Sammelleiste öffnet den Zahllauf — dort lassen sich Betrag und Zweck für
    diesen einen Lauf anpassen, bevor Entwürfe entstehen. Gesendet wird erst
    im Reiter „Überweisungen“ mit TAN.
-->
<template>
    <div class="tmpl-tab">
        <!-- Kopfzeile: Gruppen als Filter, Suche, Neu -->
        <div class="tmpl-bar">
            <div class="tmpl-groups">
                <button
                    type="button"
                    class="tmpl-group"
                    :class="{ 'tmpl-group--active': groupFilter === 'all' }"
                    @click="groupFilter = 'all'"
                >
                    <v-icon size="18" class="mr-1">mdi-view-grid-outline</v-icon>
                    {{ t('BankingView.templates.allLabel') }}
                    <span class="tmpl-group__count">{{ templates.length }}</span>
                </button>
                <button
                    v-for="g in groups"
                    :key="g.id"
                    type="button"
                    class="tmpl-group"
                    :class="{ 'tmpl-group--active': groupFilter === g.id }"
                    :style="{ '--tmpl-color': colorVar(g.color) }"
                    @click="groupFilter = g.id"
                >
                    <span class="tmpl-group__dot" />
                    {{ g.name }}
                    <span class="tmpl-group__count">{{ countByGroup[g.id] || 0 }}</span>
                </button>
                <button
                    v-if="ungroupedCount > 0 && groups.length > 0"
                    type="button"
                    class="tmpl-group"
                    :class="{ 'tmpl-group--active': groupFilter === -1 }"
                    @click="groupFilter = -1"
                >
                    <v-icon size="18" class="mr-1">mdi-folder-open-outline</v-icon>
                    {{ t('BankingView.templates.noGroupLabel') }}
                    <span class="tmpl-group__count">{{ ungroupedCount }}</span>
                </button>
                <v-btn
                    v-if="activeGroup"
                    icon="mdi-pencil"
                    variant="text"
                    color="primary"
                    :title="t('BankingView.templates.editGroup')"
                    @click="editGroup(activeGroup)"
                />
                <v-btn variant="text" color="primary" @click="openNewGroup"><v-icon start>mdi-folder-plus-outline</v-icon>
                    {{ t('BankingView.templates.newGroup') }}
                </v-btn>
            </div>
            <v-spacer />
            <v-text-field
                v-if="templates.length > 3"
                v-model="search"
                :placeholder="t('BankingView.templates.search')"
                prepend-inner-icon="mdi-magnify"
                variant="outlined"
                density="comfortable"
                rounded="lg"
                hide-details
                clearable
                class="tmpl-search"
            />
            <v-btn color="primary" variant="flat" size="large" @click="openNewTemplate()"><v-icon start>mdi-plus</v-icon>
                {{ t('BankingView.templates.newTemplate') }}
            </v-btn>
        </div>

        <!-- Noch gar keine Vorlage -->
        <BankEmptyState
            v-if="templates.length === 0 && !store.loading.value"
            icon="mdi-content-copy"
            :title="t('BankingView.templates.emptyTitle')"
            :text="t('BankingView.templates.emptyText')"
        >
            <v-btn color="primary" variant="flat" size="large" @click="openNewTemplate()"><v-icon start>mdi-plus</v-icon>
                {{ t('BankingView.templates.newTemplate') }}
            </v-btn>
        </BankEmptyState>

        <template v-else>
            <!-- Sammelleiste -->
            <div v-if="visibleTemplates.length > 0" class="tmpl-run">
                <v-checkbox-btn
                    :model-value="allSelected"
                    :indeterminate="someSelected"
                    color="primary"
                    class="flex-grow-0"
                    @click="toggleAll"
                />
                <span class="tmpl-run__label" @click="toggleAll">
                    <template v-if="selectedVisible.length > 0">
                        {{ t('BankingView.templates.selectedSummary', { n: selectedVisible.length, total: formatCurrency(selectedTotal) }) }}
                    </template>
                    <template v-else>{{ t('BankingView.templates.selectAll') }}</template>
                </span>
                <v-spacer />
                <v-btn
                    v-if="selectedVisible.length > 0"
                    variant="text"
                    @click="selectedIds = []"
                >{{ t('BankingView.templates.clearSelection') }}</v-btn>
                <v-btn
                    color="primary"
                    variant="flat"
                    size="large"
                    @click="openRun(selectedVisible.length > 0 ? selectedVisible : visibleTemplates)"
                >
                    <v-icon start>mdi-bank-transfer-out</v-icon>
                    {{ selectedVisible.length > 0
                        ? t('BankingView.templates.runSelected', { n: selectedVisible.length })
                        : t('BankingView.templates.runAll', { n: visibleTemplates.length }) }}
                </v-btn>
            </div>

            <!-- Karten -->
            <div class="tmpl-grid">
                <article
                    v-for="tmpl in visibleTemplates"
                    :key="tmpl.id"
                    class="tmpl-card"
                    :class="{ 'tmpl-card--selected': selectedIds.includes(tmpl.id) }"
                    :style="{ '--tmpl-color': colorVar(tmpl.group_color) }"
                    @click="toggleSelection(tmpl.id)"
                >
                    <div class="tmpl-card__top">
                        <v-checkbox-btn
                            :model-value="selectedIds.includes(tmpl.id)"
                            color="primary"
                            class="flex-grow-0 tmpl-card__check"
                            @click.stop="toggleSelection(tmpl.id)"
                        />
                        <div class="tmpl-card__avatar">{{ initials(tmpl.remote_name) }}</div>
                        <div class="tmpl-card__who">
                            <div class="tmpl-card__name">{{ tmpl.name || tmpl.remote_name }}</div>
                            <div v-if="tmpl.name" class="tmpl-card__sub">{{ tmpl.remote_name }}</div>
                        </div>
                        <div class="tmpl-card__amount">{{ formatCurrency(tmpl.amount) }}</div>
                    </div>

                    <div class="tmpl-card__purpose">
                        <v-icon size="18" class="mr-2">mdi-bank-outline</v-icon>
                        <span class="tmpl-card__iban">{{ formatIban(tmpl.remote_iban) }}</span>
                    </div>

                    <div class="tmpl-card__purpose">
                        <v-icon size="18" class="mr-2">mdi-text-box-outline</v-icon>
                        <span>{{ resolvePurpose(tmpl.purpose_template) }}</span>
                    </div>

                    <div class="tmpl-card__meta">
                        <span v-if="tmpl.group_name" class="tmpl-tag tmpl-tag--group">{{ tmpl.group_name }}</span>
                        <span v-if="ranThisMonth(tmpl)" class="tmpl-tag tmpl-tag--warn">
                            <v-icon size="16" class="mr-1">mdi-check-circle-outline</v-icon>
                            {{ t('BankingView.templates.ranThisMonth') }}
                        </span>
                        <span v-else-if="lastRun[tmpl.id]" class="tmpl-tag">
                            {{ t('BankingView.templates.lastRun', { date: formatDate(lastRun[tmpl.id]) }) }}
                        </span>
                    </div>

                    <div class="tmpl-card__actions" @click.stop>
                        <v-btn color="primary" variant="tonal" @click="openRun([tmpl])"><v-icon start>mdi-send</v-icon>
                            {{ t('BankingView.templates.transferNow') }}
                        </v-btn>
                        <v-spacer />
                        <v-btn icon="mdi-pencil" variant="text" :title="t('BankingView.templates.editTemplate')" @click="openEditTemplate(tmpl)" />
                        <v-btn icon="mdi-content-duplicate" variant="text" :title="t('BankingView.templates.duplicate')" @click="duplicateTemplate(tmpl)" />
                        <v-btn icon="mdi-delete-outline" variant="text" color="error" :title="t('BankingView.transfers.delete')" @click="confirmDeleteTemplate(tmpl)" />
                    </div>
                </article>

                <!-- Neue Vorlage als Kachel am Ende -->
                <button type="button" class="tmpl-card tmpl-card--new" @click="openNewTemplate()">
                    <v-icon size="40">mdi-plus-circle-outline</v-icon>
                    <span class="tmpl-card__newtitle">{{ t('BankingView.templates.newTemplate') }}</span>
                    <span class="tmpl-card__newhint">{{ t('BankingView.templates.newTileHint') }}</span>
                </button>
            </div>

            <div v-if="visibleTemplates.length === 0" class="tmpl-nomatch">
                {{ search ? t('BankingView.templates.noMatch') : t('BankingView.templates.noTemplates') }}
            </div>
        </template>
    </div>

    <!-- ═══ Vorlage anlegen / bearbeiten ═══ -->
    <v-dialog v-model="showTemplateDialog" max-width="640" persistent scrollable>
        <v-card rounded="xl">
            <BankDialogHead
                icon="mdi-content-copy"
                :title="editingTemplateId ? t('BankingView.templates.editTemplate') : t('BankingView.templates.newTemplate')"
                @close="showTemplateDialog = false"
            />
            <v-card-text class="pa-5 bank-form">
                <RecipientAutocomplete v-model="tmplRecipient" class="mb-1" />
                <div v-if="tmplRecipient" class="bank-picked mb-4">
                    <v-chip size="small" :color="tmplRecipient.recipient_type === 'customer' ? 'primary' : 'secondary'" variant="tonal" class="mr-3">
                        {{ tmplRecipient.recipient_type === 'customer' ? t('BankingView.transfers.customerShort') : t('BankingView.transfers.vendorShort') }}
                    </v-chip>
                    <div class="flex-grow-1">
                        <div class="font-weight-medium">{{ tmplRecipient.name }}</div>
                        <div class="text-body-2">{{ tmplRecipient.number }}</div>
                    </div>
                    <v-btn icon="mdi-close-circle" variant="text" @click="clearRecipient" />
                </div>
                <v-text-field
                    v-if="!tmplRecipient"
                    v-model="tmplForm.remote_name"
                    :label="t('BankingView.transfers.recipientName')"
                    variant="outlined"
                    class="mb-1"
                />
                <v-text-field
                    v-model="tmplForm.remote_iban"
                    :label="t('BankingView.transfers.recipientIban')"
                    :error-messages="ibanError ? [ibanError] : []"
                    variant="outlined"
                    class="mb-1"
                    @blur="autofillBic"
                >
                    <template v-if="ibanValid" #append-inner><v-icon color="success">mdi-check-circle</v-icon></template>
                </v-text-field>
                <v-row dense>
                    <v-col cols="12" sm="5">
                        <v-text-field
                            v-model.number="tmplForm.amount"
                            :label="t('BankingView.transfers.amount')"
                            type="number" min="0.01" step="0.01" prefix="EUR"
                            variant="outlined"
                        />
                    </v-col>
                    <v-col cols="12" sm="7">
                        <v-text-field v-model="tmplForm.remote_bic" :label="t('BankingView.transfers.recipientBic')" variant="outlined" />
                    </v-col>
                </v-row>

                <v-text-field
                    ref="purposeField"
                    v-model="tmplForm.purpose_template"
                    :label="t('BankingView.templates.purposeTemplate')"
                    variant="outlined"
                    counter="140"
                    maxlength="140"
                />
                <div class="d-flex align-center flex-wrap ga-2 mb-3">
                    <span class="bank-form__hint">{{ t('BankingView.templates.placeholders') }}:</span>
                    <v-chip
                        v-for="ph in purposePlaceholders"
                        :key="ph.val"
                        color="primary"
                        variant="tonal"
                        :title="ph.desc"
                        @click="insertPlaceholder(ph.val)"
                    >{{ ph.val }}</v-chip>
                </div>
                <div v-if="tmplPurposePreview" class="bank-preview mb-4">
                    <span>{{ t('BankingView.templates.purposePreview') }}</span>
                    <strong class="ml-2">{{ tmplPurposePreview }}</strong>
                </div>

                <v-row dense>
                    <v-col cols="12" sm="6">
                        <v-text-field v-model="tmplForm.name" :label="t('BankingView.templates.templateName')" variant="outlined" hide-details />
                    </v-col>
                    <v-col cols="12" sm="6">
                        <v-select
                            v-model="tmplForm.group_id"
                            :items="groups" item-title="name" item-value="id"
                            :label="t('BankingView.templates.groupAssign')"
                            variant="outlined" hide-details clearable
                        />
                    </v-col>
                    <v-col cols="12">
                        <v-select
                            v-model="tmplForm.bank_account_id"
                            :items="accounts" item-title="name" item-value="id"
                            :label="t('BankingView.transfers.fromAccount')"
                            variant="outlined" hide-details class="mt-2"
                        />
                    </v-col>
                </v-row>
            </v-card-text>
            <v-card-actions class="pa-4">
                <v-spacer />
                <v-btn variant="text" size="large" @click="showTemplateDialog = false">{{ t('BankingView.sync.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" size="large" :disabled="!canSaveTemplate" :loading="saving" @click="saveTemplate">
                    {{ t('BankingView.transfers.save') }}
                </v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>

    <!-- ═══ Gruppe ═══ -->
    <v-dialog v-model="showGroupDialog" max-width="460" persistent>
        <v-card rounded="xl">
            <BankDialogHead
                icon="mdi-folder-outline"
                :title="editingGroupId ? t('BankingView.templates.editGroup') : t('BankingView.templates.newGroup')"
                @close="showGroupDialog = false"
            />
            <v-card-text class="pa-5 bank-form">
                <v-text-field v-model="groupForm.name" :label="t('BankingView.templates.groupName')" variant="outlined" autofocus @keyup.enter="groupForm.name && saveGroup()" />
                <div class="bank-form__hint mb-2">{{ t('BankingView.templates.groupColor') }}</div>
                <div class="d-flex ga-3 flex-wrap">
                    <button
                        v-for="c in groupColors"
                        :key="c"
                        type="button"
                        class="tmpl-swatch"
                        :class="{ 'tmpl-swatch--active': groupForm.color === c }"
                        :style="{ '--tmpl-color': colorVar(c) }"
                        :aria-label="c"
                        @click="groupForm.color = c"
                    >
                        <v-icon v-if="groupForm.color === c" color="white" size="22">mdi-check</v-icon>
                    </button>
                </div>
            </v-card-text>
            <v-card-actions class="pa-4">
                <v-btn v-if="editingGroupId" variant="text" color="error" size="large" @click="confirmDeleteGroup">{{ t('BankingView.transfers.delete') }}</v-btn>
                <v-spacer />
                <v-btn variant="text" size="large" @click="showGroupDialog = false">{{ t('BankingView.sync.cancel') }}</v-btn>
                <v-btn color="primary" variant="flat" size="large" :disabled="!groupForm.name" @click="saveGroup">{{ t('BankingView.transfers.save') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>

    <!-- ═══ Zahllauf: Vorlagen → Überweisungsentwürfe ═══ -->
    <v-dialog v-model="showRunDialog" max-width="920" persistent scrollable>
        <v-card rounded="xl">
            <BankDialogHead icon="mdi-bank-transfer-out" :title="t('BankingView.templates.runTitle')" @close="showRunDialog = false" />
            <v-card-text class="pa-5 bank-form">
                <p class="tmpl-runhint">{{ t('BankingView.templates.runHint') }}</p>

                <v-alert
                    v-if="runDuplicates.length > 0"
                    type="warning" variant="tonal" rounded="lg" class="mb-4"
                >
                    <div class="d-flex align-center flex-wrap ga-2">
                        <span class="flex-grow-1">{{ t('BankingView.templates.runDuplicateWarn', { n: runDuplicates.length }) }}</span>
                        <v-btn variant="outlined" @click="deselectDuplicates">{{ t('BankingView.templates.runDeselectDuplicates') }}</v-btn>
                    </div>
                </v-alert>

                <div class="tmpl-runlist">
                    <div
                        v-for="row in runRows"
                        :key="row.template_id"
                        class="tmpl-runrow"
                        :class="{ 'tmpl-runrow--off': !row.on }"
                    >
                        <v-checkbox-btn v-model="row.on" color="primary" class="flex-grow-0" />
                        <div class="tmpl-runrow__who">
                            <div class="font-weight-medium">{{ row.remote_name }}</div>
                            <div class="tmpl-card__iban">{{ formatIban(row.remote_iban) }}</div>
                            <div v-if="row.duplicate" class="tmpl-tag tmpl-tag--warn mt-1">{{ t('BankingView.templates.ranThisMonth') }}</div>
                        </div>
                        <v-text-field
                            v-model="row.purpose"
                            :label="t('BankingView.transfers.purpose')"
                            :disabled="!row.on"
                            variant="outlined" density="comfortable" hide-details maxlength="140"
                            class="tmpl-runrow__purpose"
                        />
                        <v-text-field
                            v-model.number="row.amount"
                            :label="t('BankingView.transfers.amount')"
                            :disabled="!row.on"
                            type="number" min="0.01" step="0.01" suffix="€"
                            variant="outlined" density="comfortable" hide-details
                            class="tmpl-runrow__amount"
                        />
                    </div>
                </div>

                <v-select
                    v-if="runNeedsAccount"
                    v-model="runAccountId"
                    :items="accounts" item-title="name" item-value="id"
                    :label="t('BankingView.transfers.fromAccount')"
                    variant="outlined" hide-details class="mt-4"
                />
            </v-card-text>
            <v-card-actions class="pa-4 tmpl-runfoot">
                <div>
                    <div class="tmpl-runfoot__label">{{ t('BankingView.templates.runTotal') }}</div>
                    <div class="tmpl-runfoot__sum">{{ formatCurrency(runTotal) }}</div>
                </div>
                <v-spacer />
                <v-btn variant="text" size="large" @click="showRunDialog = false">{{ t('BankingView.sync.cancel') }}</v-btn>
                <v-btn
                    color="primary" variant="flat" size="large"
                    :disabled="!canRun" :loading="store.loading.value"
                    @click="executeRun"
                ><v-icon start>mdi-check</v-icon>{{ t('BankingView.templates.runCreate', { n: runActive.length }) }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { ref, reactive, computed, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import Swal from 'sweetalert2'
import * as alerts from '@/core/utils/alerts.js'
import { validateIban } from '@/core/utils/iban.js'
import { resolvePurpose } from '../composables/useTransferTemplates.js'
import { lookupBicFromIban } from '../composables/useBankingUtils.js'
import RecipientAutocomplete from './recipient-autocomplete.component.vue'
import BankDialogHead from './bank-dialog-head.component.vue'
import BankEmptyState from './bank-empty-state.component.vue'

const props = defineProps({
    // Instanz von useTransferTemplates() der Banking-Seite — der Dialog „Neue
    // Überweisung“ speichert in dieselbe Liste („Als Vorlage speichern“).
    store:             { type: Object, required: true },
    accounts:          { type: Array,  default: () => [] },
    selectedAccountId: { type: [Number, String], default: null },
    transferOrders:    { type: Array,  default: () => [] },
})
// created: Entwürfe wurden angelegt — die Seite lädt die Überweisungen neu und
// wechselt in deren Reiter.
const emit = defineEmits(['created'])

const { t } = useI18n()

const groups    = computed(() => props.store.groups.value)
const templates = computed(() => props.store.templates.value)

// ── Filter ───────────────────────────────────────────────
// 'all' | -1 (ohne Gruppe) | Gruppen-ID. Start mit „Alle“, damit der Reiter
// nie leer wirkt, obwohl Vorlagen da sind.
const groupFilter = ref('all')
const search      = ref('')
const selectedIds = ref([])

const countByGroup = computed(() => {
    const out = {}
    for (const tmpl of templates.value) if (tmpl.group_id) out[tmpl.group_id] = (out[tmpl.group_id] || 0) + 1
    return out
})
const ungroupedCount = computed(() => templates.value.filter(tmpl => !tmpl.group_id).length)
const activeGroup    = computed(() => groups.value.find(g => g.id === groupFilter.value) || null)

const visibleTemplates = computed(() => {
    const q = (search.value || '').trim().toLowerCase()
    return templates.value.filter(tmpl => {
        if (groupFilter.value === -1 && tmpl.group_id) return false
        if (groupFilter.value !== 'all' && groupFilter.value !== -1 && tmpl.group_id !== groupFilter.value) return false
        if (!q) return true
        return [tmpl.name, tmpl.remote_name, tmpl.remote_iban, tmpl.purpose_template, tmpl.group_name]
            .some(v => (v || '').toLowerCase().includes(q))
    })
})

// Eine gelöschte Gruppe oder der letzte Eintrag „ohne Gruppe“ darf den Filter
// nicht auf einer leeren Ansicht stehen lassen.
watch([groups, ungroupedCount], () => {
    if (groupFilter.value === -1 && ungroupedCount.value === 0) groupFilter.value = 'all'
    if (typeof groupFilter.value === 'number' && groupFilter.value > 0 && !activeGroup.value) groupFilter.value = 'all'
})

const selectedVisible = computed(() => visibleTemplates.value.filter(tmpl => selectedIds.value.includes(tmpl.id)))
const selectedTotal   = computed(() => selectedVisible.value.reduce((s, tmpl) => s + (parseFloat(tmpl.amount) || 0), 0))
const allSelected     = computed(() => visibleTemplates.value.length > 0 && selectedVisible.value.length === visibleTemplates.value.length)
const someSelected    = computed(() => selectedVisible.value.length > 0 && !allSelected.value)

function toggleAll() {
    selectedIds.value = allSelected.value ? [] : visibleTemplates.value.map(tmpl => tmpl.id)
}
function toggleSelection(id) {
    const idx = selectedIds.value.indexOf(id)
    if (idx >= 0) selectedIds.value.splice(idx, 1)
    else selectedIds.value.push(id)
}

// ── Letzte Ausführung je Vorlage ─────────────────────────
// Aus den Überweisungen, die aus einer Vorlage entstanden sind. Schützt vor
// dem doppelten Lohnlauf: „diesen Monat schon angelegt“.
const lastRun = computed(() => {
    const out = {}
    for (const o of props.transferOrders) {
        if (o.source_type !== 'template' || !o.source_id) continue
        if (['cancelled', 'rejected', 'expired'].includes(o.status)) continue
        const when = o.itime || o.submitted_at || o.executed_at
        if (when && (!out[o.source_id] || when > out[o.source_id])) out[o.source_id] = when
    }
    return out
})
function ranThisMonth(tmpl) {
    const when = lastRun.value[tmpl.id]
    if (!when) return false
    const d = new Date(when), now = new Date()
    return d.getFullYear() === now.getFullYear() && d.getMonth() === now.getMonth()
}

// ── Gruppen ──────────────────────────────────────────────
const groupColors     = ['primary', 'success', 'warning', 'error', 'info', 'secondary']
const showGroupDialog = ref(false)
const editingGroupId  = ref(null)
const groupForm       = reactive({ name: '', color: 'primary', description: '' })

function colorVar(color) {
    return `var(--v-theme-${groupColors.includes(color) ? color : 'primary'})`
}

function openNewGroup() {
    editingGroupId.value = null
    Object.assign(groupForm, { name: '', color: 'primary', description: '' })
    showGroupDialog.value = true
}
function editGroup(g) {
    editingGroupId.value = g.id
    Object.assign(groupForm, { name: g.name, color: g.color || 'primary', description: g.description || '' })
    showGroupDialog.value = true
}
async function saveGroup() {
    try {
        if (editingGroupId.value) {
            await props.store.updateGroup({ id: editingGroupId.value, ...groupForm })
        } else {
            const r = await props.store.createGroup(groupForm)
            groupFilter.value = r.id
        }
        showGroupDialog.value = false
        await Promise.all([props.store.fetchGroups(), props.store.fetchTemplates()])
    } catch (e) { alerts.error(e.message) }
}
async function confirmDeleteGroup() {
    const r = await Swal.fire({ title: t('BankingView.templates.confirmDeleteGroup'), icon: 'warning', showCancelButton: true, confirmButtonColor: '#d33' })
    if (!r.isConfirmed) return
    try {
        await props.store.deleteGroup(editingGroupId.value)
        showGroupDialog.value = false
        await props.store.fetchGroups()
    } catch (e) { alerts.error(e.message) }
}

// ── Vorlage anlegen / bearbeiten ─────────────────────────
const showTemplateDialog = ref(false)
const editingTemplateId  = ref(null)
const saving             = ref(false)
const tmplRecipient      = ref(null)
const purposeField       = ref(null)
const tmplForm = reactive({
    group_id: null, bank_account_id: null, name: '',
    recipient_type: null, recipient_id: null,
    remote_name: '', remote_iban: '', remote_bic: '',
    amount: null, purpose_template: '', sort_order: 0
})

const purposePlaceholders = [
    { val: '{MM/JJJJ}', desc: resolvePurpose('{MM/JJJJ}') },
    { val: '{MONAT}',   desc: resolvePurpose('{MONAT}') },
    { val: '{MM}',      desc: resolvePurpose('{MM}') },
    { val: '{JJJJ}',    desc: resolvePurpose('{JJJJ}') },
    { val: '{DATUM}',   desc: resolvePurpose('{DATUM}') },
]

const ibanCheck = computed(() => validateIban(tmplForm.remote_iban))
const ibanValid = computed(() => ibanCheck.value.valid)
const ibanError = computed(() =>
    tmplForm.remote_iban && !ibanValid.value && ibanCheck.value.code !== 'empty'
        ? t('BankingView.templates.ibanInvalid') : ''
)
const canSaveTemplate = computed(() =>
    !!tmplForm.remote_name && ibanValid.value && tmplForm.amount > 0 && !!tmplForm.purpose_template
)
const tmplPurposePreview = computed(() =>
    /\{[^}]+\}/.test(tmplForm.purpose_template || '') ? resolvePurpose(tmplForm.purpose_template) : ''
)

watch(tmplRecipient, (r) => {
    if (!r) return
    tmplForm.remote_name    = r.name
    tmplForm.recipient_type = r.recipient_type ?? null
    tmplForm.recipient_id   = r.id ?? r.recipient_id ?? null
    if (!tmplForm.remote_iban && r.iban) tmplForm.remote_iban = r.iban
    if (!tmplForm.remote_bic  && r.bic)  tmplForm.remote_bic  = r.bic
})

function clearRecipient() {
    tmplRecipient.value = null
    Object.assign(tmplForm, { remote_name: '', remote_iban: '', remote_bic: '', recipient_type: null, recipient_id: null })
}

async function autofillBic() {
    if (!ibanValid.value || tmplForm.remote_bic) return
    const r = await lookupBicFromIban(tmplForm.remote_iban).catch(() => null)
    if (r?.bic && !tmplForm.remote_bic) tmplForm.remote_bic = r.bic
}

// Platzhalter an der Schreibmarke einfügen, nicht stur ans Ende
function insertPlaceholder(ph) {
    const input = purposeField.value?.$el?.querySelector('input')
    const text  = tmplForm.purpose_template || ''
    const pos   = input && document.activeElement === input ? input.selectionStart : text.length
    const next  = text.slice(0, pos) + ph + text.slice(pos)
    if (next.length > 140) return
    tmplForm.purpose_template = next
    if (input) {
        requestAnimationFrame(() => { input.focus(); input.setSelectionRange(pos + ph.length, pos + ph.length) })
    }
}

function openNewTemplate(preset = null) {
    editingTemplateId.value = null
    tmplRecipient.value = null
    Object.assign(tmplForm, {
        group_id: typeof groupFilter.value === 'number' && groupFilter.value > 0 ? groupFilter.value : null,
        bank_account_id: props.selectedAccountId ?? props.accounts[0]?.id ?? null,
        name: '', recipient_type: null, recipient_id: null,
        remote_name: '', remote_iban: '', remote_bic: '',
        amount: null, purpose_template: '', sort_order: 0,
        ...(preset || {})
    })
    showTemplateDialog.value = true
}

function openEditTemplate(tmpl) {
    editingTemplateId.value = tmpl.id
    tmplRecipient.value = null
    Object.assign(tmplForm, {
        group_id: tmpl.group_id, bank_account_id: tmpl.bank_account_id,
        name: tmpl.name || '', recipient_type: tmpl.recipient_type ?? null, recipient_id: tmpl.recipient_id ?? null,
        remote_name: tmpl.remote_name, remote_iban: tmpl.remote_iban,
        remote_bic: tmpl.remote_bic || '', amount: parseFloat(tmpl.amount),
        purpose_template: tmpl.purpose_template, sort_order: tmpl.sort_order || 0
    })
    showTemplateDialog.value = true
}

function duplicateTemplate(tmpl) {
    openNewTemplate({
        group_id: tmpl.group_id, bank_account_id: tmpl.bank_account_id,
        name: ((tmpl.name || tmpl.remote_name) + ' ' + t('BankingView.templates.copySuffix')).trim(),
        recipient_type: tmpl.recipient_type ?? null, recipient_id: tmpl.recipient_id ?? null,
        remote_name: tmpl.remote_name, remote_iban: tmpl.remote_iban,
        remote_bic: tmpl.remote_bic || '', amount: parseFloat(tmpl.amount),
        purpose_template: tmpl.purpose_template, sort_order: tmpl.sort_order || 0
    })
}

async function saveTemplate() {
    saving.value = true
    try {
        if (editingTemplateId.value) {
            await props.store.updateTemplate({ id: editingTemplateId.value, ...tmplForm })
        } else {
            await props.store.createTemplate({ ...tmplForm })
            // Die neue Karte soll sichtbar sein: Filter passend zur Gruppe stellen
            if (groupFilter.value !== 'all') groupFilter.value = tmplForm.group_id || 'all'
            search.value = ''
        }
        showTemplateDialog.value = false
        await Promise.all([props.store.fetchTemplates(), props.store.fetchGroups()])
    } catch (e) { alerts.error(e.message) }
    finally { saving.value = false }
}

async function confirmDeleteTemplate(tmpl) {
    const r = await Swal.fire({
        title: t('BankingView.templates.confirmDeleteTemplate'),
        text: tmpl.name || tmpl.remote_name,
        icon: 'warning', showCancelButton: true, confirmButtonColor: '#d33'
    })
    if (!r.isConfirmed) return
    try {
        await props.store.deleteTemplate(tmpl.id)
        selectedIds.value = selectedIds.value.filter(id => id !== tmpl.id)
        await Promise.all([props.store.fetchTemplates(), props.store.fetchGroups()])
    } catch (e) { alerts.error(e.message) }
}

// ── Zahllauf ─────────────────────────────────────────────
const showRunDialog = ref(false)
const runRows       = ref([])
const runAccountId  = ref(null)

const runActive       = computed(() => runRows.value.filter(r => r.on))
const runTotal        = computed(() => runActive.value.reduce((s, r) => s + (parseFloat(r.amount) || 0), 0))
const runDuplicates   = computed(() => runActive.value.filter(r => r.duplicate))
const runNeedsAccount = computed(() => runRows.value.some(r => !r.bank_account_id))
const canRun = computed(() =>
    runActive.value.length > 0
    && runActive.value.every(r => parseFloat(r.amount) > 0 && (r.purpose || '').trim())
    && (!runNeedsAccount.value || !!runAccountId.value)
)

function openRun(list) {
    const now = new Date()
    runRows.value = list.map(tmpl => ({
        on:              true,
        duplicate:       ranThisMonth(tmpl),
        template_id:     tmpl.id,
        recipient_type:  tmpl.recipient_type,
        recipient_id:    tmpl.recipient_id,
        remote_name:     tmpl.remote_name,
        remote_iban:     tmpl.remote_iban,
        remote_bic:      tmpl.remote_bic,
        amount:          parseFloat(tmpl.amount),
        purpose:         resolvePurpose(tmpl.purpose_template, now),
        bank_account_id: tmpl.bank_account_id,
    }))
    runAccountId.value = props.selectedAccountId ?? props.accounts[0]?.id ?? null
    showRunDialog.value = true
}

function deselectDuplicates() {
    for (const r of runRows.value) if (r.duplicate) r.on = false
}

async function executeRun() {
    const list = runActive.value.map(r => ({
        template_id:     r.template_id,
        recipient_type:  r.recipient_type,
        recipient_id:    r.recipient_id,
        remote_name:     r.remote_name,
        remote_iban:     r.remote_iban,
        remote_bic:      r.remote_bic,
        amount:          r.amount,
        purpose:         r.purpose.trim(),
        bank_account_id: r.bank_account_id ?? runAccountId.value,
    }))
    try {
        const result = await props.store.createTransfersFromTemplates(list)
        showRunDialog.value = false
        selectedIds.value = []
        alerts.success(t('BankingView.templates.created', { n: result.created }))
        emit('created', result)
    } catch (e) { alerts.error(e.message) }
}

// ── Darstellung ──────────────────────────────────────────
function formatCurrency(v) { return new Intl.NumberFormat('de-DE', { style: 'currency', currency: 'EUR' }).format(v || 0) }
function formatIban(iban)  { return iban ? iban.replace(/(.{4})/g, '$1 ').trim() : '—' }
function formatDate(d)     { return d ? new Date(d).toLocaleDateString('de-DE') : '—' }
function initials(name) {
    const parts = (name || '').trim().split(/\s+/).filter(Boolean)
    if (!parts.length) return '?'
    return (parts[0][0] + (parts.length > 1 ? parts[parts.length - 1][0] : '')).toUpperCase()
}

defineExpose({ openNewTemplate })
</script>

<style scoped>
.tmpl-bar {
    display: flex;
    align-items: center;
    gap: 12px;
    flex-wrap: wrap;
    margin-bottom: 16px;
}
.tmpl-groups {
    display: flex;
    align-items: center;
    gap: 8px;
    flex-wrap: wrap;
}
.tmpl-search {
    flex: 0 1 280px;
    min-width: 200px;
}

/* Gruppen-Filter als große Pillen */
.tmpl-group {
    --tmpl-color: var(--v-theme-primary);
    display: inline-flex;
    align-items: center;
    height: 40px;
    padding: 0 14px;
    border-radius: 20px;
    border: 1.5px solid rgba(var(--tmpl-color), 0.35);
    background: rgba(var(--tmpl-color), 0.06);
    color: rgb(var(--v-theme-on-surface));
    font-size: 0.95rem;
    font-weight: 500;
    cursor: pointer;
    transition: background 0.15s, border-color 0.15s, color 0.15s;
}
.tmpl-group:hover { background: rgba(var(--tmpl-color), 0.14); }
.tmpl-group--active {
    background: rgb(var(--tmpl-color));
    border-color: rgb(var(--tmpl-color));
    color: #fff;
}
.tmpl-group__dot {
    width: 10px;
    height: 10px;
    border-radius: 50%;
    background: rgb(var(--tmpl-color));
    margin-right: 8px;
}
.tmpl-group--active .tmpl-group__dot { background: #fff; }
.tmpl-group__count {
    margin-left: 8px;
    min-width: 22px;
    padding: 0 6px;
    border-radius: 11px;
    background: rgba(var(--tmpl-color), 0.16);
    font-size: 0.8rem;
    font-weight: 700;
    line-height: 22px;
    text-align: center;
}
.tmpl-group--active .tmpl-group__count { background: rgba(255, 255, 255, 0.25); }

/* Sammelleiste */
.tmpl-run {
    display: flex;
    align-items: center;
    gap: 8px;
    flex-wrap: wrap;
    padding: 8px 12px 8px 6px;
    margin-bottom: 16px;
    border-radius: 14px;
    background: rgba(var(--v-theme-primary), 0.07);
    position: sticky;
    top: 8px;
    z-index: 2;
    backdrop-filter: blur(6px);
}
.tmpl-run__label {
    font-size: 1rem;
    font-weight: 600;
    cursor: pointer;
    color: rgb(var(--v-theme-on-surface));
}

/* Karten */
.tmpl-grid {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(340px, 1fr));
    gap: 16px;
}
.tmpl-card {
    --tmpl-color: var(--v-theme-primary);
    position: relative;
    display: flex;
    flex-direction: column;
    gap: 10px;
    padding: 16px 16px 12px 20px;
    border-radius: 16px;
    border: 1.5px solid var(--oserp-border-soft, rgba(0, 0, 0, 0.08));
    background: rgb(var(--v-theme-surface));
    box-shadow: 0 1px 3px rgba(0, 0, 0, 0.05);
    cursor: pointer;
    overflow: hidden;
    transition: box-shadow 0.15s, border-color 0.15s, transform 0.15s;
}
.tmpl-card::before {
    content: '';
    position: absolute;
    inset: 0 auto 0 0;
    width: 6px;
    background: rgb(var(--tmpl-color));
}
.tmpl-card:hover {
    box-shadow: 0 6px 18px rgba(0, 0, 0, 0.1);
    transform: translateY(-1px);
}
.tmpl-card--selected {
    border-color: rgb(var(--v-theme-primary));
    background: rgba(var(--v-theme-primary), 0.05);
}
.tmpl-card__top {
    display: flex;
    align-items: flex-start;
    gap: 10px;
}
.tmpl-card__check { margin: 2px -4px 0 -8px; }
.tmpl-card__avatar {
    flex: 0 0 44px;
    height: 44px;
    border-radius: 50%;
    display: flex;
    align-items: center;
    justify-content: center;
    background: rgba(var(--tmpl-color), 0.14);
    color: rgb(var(--tmpl-color));
    font-weight: 700;
    font-size: 1rem;
}
.tmpl-card__who { flex: 1 1 auto; min-width: 0; }
.tmpl-card__name {
    font-size: 1.05rem;
    font-weight: 600;
    line-height: 1.3;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
}
.tmpl-card__sub {
    font-size: 0.9rem;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
}
.tmpl-card__iban {
    font-family: ui-monospace, 'SFMono-Regular', Menlo, Consolas, monospace;
    font-size: 0.82rem;
    letter-spacing: 0.02em;
    margin-top: 2px;
}
.tmpl-card__amount {
    flex: 0 0 auto;
    font-size: 1.25rem;
    font-weight: 700;
    white-space: nowrap;
    color: rgb(var(--v-theme-primary));
}
.tmpl-card__purpose {
    display: flex;
    align-items: flex-start;
    font-size: 0.95rem;
    line-height: 1.35;
}
.tmpl-card__purpose .v-icon { color: rgb(var(--tmpl-color)); margin-top: 1px; }
.tmpl-card__meta {
    display: flex;
    flex-wrap: wrap;
    gap: 6px;
    min-height: 26px;
}
.tmpl-tag {
    display: inline-flex;
    align-items: center;
    height: 26px;
    padding: 0 10px;
    border-radius: 13px;
    background: rgba(var(--v-theme-on-surface), 0.07);
    font-size: 0.82rem;
    font-weight: 500;
}
.tmpl-tag--group {
    background: rgba(var(--tmpl-color), 0.14);
    color: rgb(var(--tmpl-color));
}
.tmpl-tag--warn {
    background: rgba(var(--v-theme-warning), 0.18);
    color: #8a4b00;
}
.tmpl-card__actions {
    display: flex;
    align-items: center;
    gap: 2px;
    margin-top: auto;
    padding-top: 8px;
    border-top: 1px solid var(--oserp-border-soft, rgba(0, 0, 0, 0.08));
    cursor: default;
}

/* Kachel „Neue Vorlage“ */
.tmpl-card--new {
    align-items: center;
    justify-content: center;
    text-align: center;
    min-height: 200px;
    padding: 20px;
    border: 2px dashed rgba(var(--v-theme-primary), 0.5);
    background: rgba(var(--v-theme-primary), 0.04);
    color: rgb(var(--v-theme-primary));
    box-shadow: none;
}
.tmpl-card--new::before { display: none; }
.tmpl-card--new:hover {
    background: rgba(var(--v-theme-primary), 0.1);
    border-color: rgb(var(--v-theme-primary));
}
.tmpl-card__newtitle { font-size: 1.15rem; font-weight: 600; }
.tmpl-card__newhint {
    max-width: 260px;
    font-size: 0.9rem;
    color: rgb(var(--v-theme-on-surface));
}
.tmpl-nomatch {
    padding: 24px 8px;
    text-align: center;
    font-size: 1rem;
}

/* Farbwahl der Gruppe */
.tmpl-swatch {
    width: 44px;
    height: 44px;
    border-radius: 50%;
    border: 3px solid transparent;
    background: rgb(var(--tmpl-color));
    display: flex;
    align-items: center;
    justify-content: center;
    cursor: pointer;
    transition: transform 0.12s;
}
.tmpl-swatch:hover { transform: scale(1.08); }
.tmpl-swatch--active { box-shadow: 0 0 0 3px rgba(var(--tmpl-color), 0.35); }

/* Formulare der Banking-Dialoge */
.bank-form__hint {
    font-size: 0.9rem;
    font-weight: 600;
    color: rgb(var(--v-theme-primary));
}
.bank-picked {
    display: flex;
    align-items: center;
    padding: 10px 12px;
    border-radius: 12px;
    background: rgba(var(--v-theme-primary), 0.07);
}
.bank-preview {
    padding: 10px 14px;
    border-radius: 12px;
    background: rgba(var(--v-theme-primary), 0.07);
    font-size: 0.95rem;
}
.bank-preview strong { color: rgb(var(--v-theme-primary)); }

/* Zahllauf */
.tmpl-runhint { font-size: 1rem; margin-bottom: 16px; }
.tmpl-runlist { display: flex; flex-direction: column; }
.tmpl-runrow {
    display: flex;
    align-items: center;
    gap: 12px;
    padding: 10px 0;
    border-bottom: 1px solid var(--oserp-border-soft, rgba(0, 0, 0, 0.08));
}
.tmpl-runrow:last-child { border-bottom: 0; }
.tmpl-runrow--off .tmpl-runrow__who { opacity: 0.5; }
.tmpl-runrow__who { flex: 0 0 240px; min-width: 0; }
.tmpl-runrow__purpose { flex: 1 1 auto; }
.tmpl-runrow__amount { flex: 0 0 150px; }
.tmpl-runrow__amount :deep(input) { text-align: right; font-weight: 600; }
.tmpl-runfoot { border-top: 1px solid var(--oserp-border-soft, rgba(0, 0, 0, 0.08)); }
.tmpl-runfoot__label { font-size: 0.85rem; font-weight: 600; color: rgb(var(--v-theme-primary)); }
.tmpl-runfoot__sum { font-size: 1.4rem; font-weight: 700; line-height: 1.2; }

@media (max-width: 700px) {
    .tmpl-runrow { flex-wrap: wrap; }
    .tmpl-runrow__who { flex: 1 1 60%; }
    .tmpl-runrow__purpose { flex: 1 1 100%; order: 3; }
}
</style>
