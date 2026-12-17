<!-- src/core/views/config/components/config-printers.vue -->
<!--
    Drucker: Liste mit Zustand, Anlegen und Ändern im Dialog.

    Im Dialog wählt man einen der am Server eingerichteten Drucker; den
    Druckbefehl baut die Oberfläche daraus. Wer zusätzliche Optionen braucht,
    ändert ihn unter „Erweitert" von Hand.
-->
<template>
    <div class="config-printers">
        <v-progress-linear v-if="loading" indeterminate color="primary" />

        <div v-else-if="!printers.length" class="config-printers__empty">
            <v-icon size="40">mdi-printer-off-outline</v-icon>
            <p>{{ t('noPrintersConfigured') }}</p>
            <v-btn color="primary" variant="flat" prepend-icon="mdi-plus" @click="openDialog()">{{ t('addPrinter') }}</v-btn>
        </div>

        <template v-else>
            <div
                v-for="printer in printers"
                :key="printer.id"
                class="config-printers__row"
                role="button"
                tabindex="0"
                @click="openDialog(printer)"
                @keydown.enter.self="openDialog(printer)"
            >
                <v-icon class="config-printers__icon">mdi-printer-outline</v-icon>
                <div class="config-printers__text">
                    <div class="config-printers__name">{{ printer.printer_description }}</div>
                    <div class="config-printers__queue">{{ queueOf(printer.printer_command) || printer.printer_command || t('ConfigView.printers.noCommand') }}</div>
                </div>
                <div class="config-printers__chips">
                    <v-chip v-if="isMissing(printer)" size="small" color="warning" variant="tonal" prepend-icon="mdi-alert-outline">
                        {{ t('ConfigView.printers.missing') }}
                        <v-tooltip activator="parent" location="top" max-width="320">
                            {{ t('ConfigView.printers.missingHelp', { queue: queueOf(printer.printer_command) }) }}
                        </v-tooltip>
                    </v-chip>
                    <v-chip v-if="printer.template_code" size="small" variant="tonal" prepend-icon="mdi-file-document-outline">
                        {{ t('ConfigView.printers.ownTemplate', { code: printer.template_code }) }}
                    </v-chip>
                    <v-chip v-if="printer.hide_factura" size="small" variant="tonal" prepend-icon="mdi-eye-off-outline">
                        {{ t('ConfigView.printers.hidden') }}
                    </v-chip>
                </div>
                <div class="config-printers__actions">
                    <v-btn icon="mdi-pencil-outline" variant="text" size="small" :title="t('ConfigView.printers.edit')" @click.stop="openDialog(printer)" />
                    <v-btn icon="mdi-delete-outline" variant="text" size="small" color="error" :title="t('delete')" @click.stop="remove(printer)" />
                </div>
            </div>
            <div class="config-printers__foot">
                <v-btn color="primary" variant="tonal" prepend-icon="mdi-plus" @click="openDialog()">{{ t('addPrinter') }}</v-btn>
            </div>
        </template>

        <v-dialog v-model="dialogOpen" max-width="560" scrollable>
            <v-card v-if="form" prepend-icon="mdi-printer-outline" :title="form.id ? t('ConfigView.printers.edit') : t('addPrinter')">
                <v-card-text class="config-printers__form">
                    <v-text-field
                        v-model="form.printer_description"
                        :label="t('ConfigView.printers.name')"
                        :placeholder="t('ConfigView.printers.namePlaceholder')"
                        :hint="t('ConfigView.printers.nameHint')"
                        persistent-hint
                        variant="outlined"
                        density="comfortable"
                        autofocus
                        @keyup.enter="save"
                    />

                    <v-autocomplete
                        v-if="queues.length"
                        :model-value="queueOf(form.printer_command) || null"
                        :items="queueItems"
                        :label="t('ConfigView.printers.queue')"
                        :hint="t('ConfigView.printers.queueHint')"
                        persistent-hint
                        variant="outlined"
                        density="comfortable"
                        prepend-inner-icon="mdi-server-network-outline"
                        auto-select-first
                        @update:model-value="chooseQueue"
                    />
                    <v-alert v-else type="info" variant="tonal" density="compact">
                        {{ t('ConfigView.printers.noQueues') }}
                    </v-alert>

                    <v-switch
                        :model-value="!form.hide_factura"
                        :label="t('ConfigView.printers.offer')"
                        :hint="t('ConfigView.printers.offerHint')"
                        persistent-hint
                        color="primary"
                        density="compact"
                        inset
                        @update:model-value="value => { form.hide_factura = !value }"
                    />

                    <button type="button" class="config-printers__more" :aria-expanded="showAdvanced" @click="showAdvanced = !showAdvanced">
                        <v-icon size="small">{{ showAdvanced ? 'mdi-chevron-down' : 'mdi-chevron-right' }}</v-icon>
                        {{ t('ConfigView.printers.advanced') }}
                    </button>
                    <template v-if="showAdvanced">
                        <v-text-field
                            v-model="form.printer_command"
                            :label="t('printerCommand')"
                            placeholder="lpr -P HP_LASER"
                            :hint="t('ConfigView.printers.commandHint')"
                            persistent-hint
                            variant="outlined"
                            density="comfortable"
                        />
                        <v-text-field
                            v-model="form.template_code"
                            :label="t('ConfigView.printers.templateCode')"
                            :hint="t('ConfigView.printers.templateCodeHint')"
                            persistent-hint
                            variant="outlined"
                            density="comfortable"
                        />
                    </template>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn @click="dialogOpen = false">{{ t('cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="saving" :disabled="!form.printer_description.trim()" @click="save">
                        {{ t('save') }}
                    </v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, onMounted, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import axios from 'axios'
import { oserpStore } from '@/core/stores/oserp.store.js'
import * as toasts from '@/core/utils/toasts.js'
import * as alerts from '@/core/utils/alerts.js'

const { t } = useI18n()
const store = oserpStore()

const printers = ref([])
const queues = ref([])
const queuesKnown = ref(false)
const loading = ref(true)
const dialogOpen = ref(false)
const showAdvanced = ref(false)
const saving = ref(false)
const form = ref(null)

onMounted(async () => {
    await Promise.all([loadPrinters(), loadQueues()])
    loading.value = false
})

async function call(action, data = {}) {
    const response = await axios.post('/api/oserp_config/', { action, ...data })
    if (!response.data.success) throw new Error(response.data.text)
    return response.data.payload || {}
}

async function loadPrinters() {
    try {
        printers.value = (await call('getPrinters')).results || []
    } catch (e) {
        console.error('Drucker laden fehlgeschlagen:', e)
        toasts.error(t('ConfigView.printers.loadFailed'))
    }
}

async function loadQueues() {
    try {
        const payload = await call('getPrinterQueues')
        queuesKnown.value = !!payload.available
        queues.value = payload.queues || []
    } catch (e) {
        // Ohne Liste bleibt der Druckbefehl von Hand einzutragen
        console.warn('Drucker am Server nicht ermittelbar:', e)
    }
}

// Ziel im Druckbefehl: lpr -P <name> oder lp -d <name>
const QUEUE = /(\s-[Pd]\s*)(\S+)/

function queueOf(command) {
    return (command || '').match(QUEUE)?.[2] || ''
}

function isMissing(printer) {
    const queue = queueOf(printer.printer_command)
    return queuesKnown.value && !!queue && !queues.value.includes(queue)
}

/** Ein eingetragener, am Server fehlender Drucker bleibt in der Auswahl sichtbar */
const queueItems = computed(() => {
    const current = queueOf(form.value?.printer_command)
    return current && !queues.value.includes(current) ? [current, ...queues.value] : queues.value
})

/** Nur das Ziel tauschen — zusätzliche Optionen im Befehl bleiben stehen */
function chooseQueue(queue) {
    if (!queue) return
    const command = form.value.printer_command || ''
    form.value.printer_command = QUEUE.test(command)
        ? command.replace(QUEUE, (_, option) => option + queue)
        : `lpr -P ${queue}`
    if (!form.value.printer_description.trim()) form.value.printer_description = queue.replace(/_/g, ' ')
}

function openDialog(printer = null) {
    form.value = {
        id: printer?.id || null,
        printer_description: printer?.printer_description || '',
        printer_command: printer?.printer_command || '',
        template_code: printer?.template_code || '',
        hide_factura: !!printer?.hide_factura,
    }
    // Ohne Auswahlliste ist der Befehl das einzige Feld für das Ziel
    showAdvanced.value = !queues.value.length || !!form.value.template_code
        || (!!form.value.printer_command && !queueOf(form.value.printer_command))
    dialogOpen.value = true
}

async function save() {
    if (!form.value.printer_description.trim() || saving.value) return
    saving.value = true
    try {
        await call('savePrinter', form.value)
        await loadPrinters()
        syncStore()
        dialogOpen.value = false
        toasts.success(t('printerSaved'))
    } catch (e) {
        console.error('Drucker speichern fehlgeschlagen:', e)
        toasts.error(t('ConfigView.printers.saveFailed'))
    } finally {
        saving.value = false
    }
}

async function remove(printer) {
    const answer = await alerts.question(
        t('ConfigView.printers.deleteConfirm', { name: printer.printer_description }),
        t('ConfigView.printers.deleteTitle'),
        t('delete'),
        t('cancel')
    )
    if (!answer.isConfirmed) return
    try {
        await call('deletePrinter', { id: printer.id })
        printers.value = printers.value.filter(p => p.id !== printer.id)
        syncStore()
        toasts.success(t('printerDeleted'))
    } catch (e) {
        console.error('Drucker löschen fehlgeschlagen:', e)
        toasts.error(t('ConfigView.printers.deleteFailed'))
    }
}

/** Druckauswahl in Belegen liest die Liste aus dem Store */
function syncStore() {
    if (store.session.company_config) store.session.company_config.printers = printers.value.map(p => ({ ...p }))
}
</script>

<style scoped>
.config-printers__row {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap) var(--oserp-gap-lg);
    cursor: pointer;
}

.config-printers__row + .config-printers__row {
    border-top: 1px solid var(--oserp-border-soft);
}

.config-printers__row:hover,
.config-printers__row:focus-visible {
    background: var(--oserp-primary-faint);
}

.config-printers__icon {
    color: var(--oserp-primary);
}

.config-printers__text {
    flex: 1 1 auto;
    min-width: 0;
}

.config-printers__name {
    font-weight: 500;
}

.config-printers__queue {
    overflow: hidden;
    font-size: 0.8125rem;
    text-overflow: ellipsis;
    white-space: nowrap;
    color: var(--oserp-text-muted);
}

.config-printers__chips {
    display: flex;
    flex-wrap: wrap;
    justify-content: flex-end;
    gap: var(--oserp-gap-xs);
}

.config-printers__actions {
    display: flex;
    flex: 0 0 auto;
}

.config-printers__foot {
    padding: var(--oserp-gap) var(--oserp-gap-lg);
    border-top: 1px solid var(--oserp-border-soft);
}

.config-printers__empty {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap-xl);
    color: var(--oserp-text-muted);
}

.config-printers__empty p {
    margin: 0;
}

.config-printers__form {
    /* Platz für die Beschriftung im Rahmen des ersten Felds */
    padding-top: var(--oserp-gap) !important;
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-lg);
}

.config-printers__form :deep(.v-messages__message) {
    line-height: 1.35;
}

.config-printers__more {
    display: flex;
    align-items: center;
    align-self: flex-start;
    gap: var(--oserp-gap-xs);
    padding: 0;
    border: 0;
    background: none;
    font: inherit;
    font-weight: 600;
    color: var(--oserp-primary);
    cursor: pointer;
}

@media (max-width: 600px) {
    .config-printers__row {
        flex-wrap: wrap;
    }

    .config-printers__text {
        flex-basis: 60%;
    }

    .config-printers__chips {
        order: 3;
        justify-content: flex-start;
    }
}
</style>
