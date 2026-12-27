<!-- src/core/views/email/components/email-rules.dialog.vue -->
<!--
    Filterregeln: neue Nachrichten im Posteingang von selbst sortieren.

    - Liste der Regeln in der Reihenfolge ihres Ablaufs; Schalter, Bearbeiten, Löschen.
    - Eine Regel: Bedingungen (Von, An, Betreff, Text) und Aktionen (verschieben,
      Schlagwort, gelesen, Stern, Papierkorb).
    - „Jetzt auf den Posteingang anwenden“ sortiert, was schon da ist.
    - Mit „seed“ öffnet der Dialog gleich eine neue Regel (aus einer Nachricht).
-->
<template>
    <v-dialog :model-value="modelValue" max-width="760" scrollable @update:model-value="$emit('update:modelValue', $event)">
        <v-card>
            <v-card-title class="rules__head">
                <v-icon size="small" class="mr-2">mdi-filter-cog-outline</v-icon>
                <span class="text-subtitle-1">{{ editing ? (editing.name || t('EmailView.rules.edit')) : t('EmailView.rules.title') }}</span>
                <v-spacer />
                <v-btn icon="mdi-close" size="x-small" variant="text" :title="t('EmailView.close')" @click="$emit('update:modelValue', false)" />
            </v-card-title>
            <v-divider />

            <!-- ==================== Eine Regel bearbeiten ==================== -->
            <v-card-text v-if="editing" class="rules__body">
                <v-text-field
                    v-model="editing.name"
                    :label="t('EmailView.tags.name')"
                    variant="outlined"
                    density="compact"
                    hide-details
                    maxlength="80"
                    autofocus
                />

                <section class="rules__block">
                    <div class="rules__blockhead">
                        <strong>{{ t('EmailView.rules.conditions') }}</strong>
                        <v-btn-toggle v-if="editing.conditions.length > 1" v-model="editing.match" mandatory density="compact" variant="outlined" color="primary" divided>
                            <v-btn value="all" size="small">{{ t('EmailView.rules.matchAll') }}</v-btn>
                            <v-btn value="any" size="small">{{ t('EmailView.rules.matchAny') }}</v-btn>
                        </v-btn-toggle>
                    </div>
                    <div v-for="(c, i) in editing.conditions" :key="'c' + i" class="rules__row">
                        <v-select v-model="c.field" :items="fieldItems" variant="outlined" density="compact" hide-details class="rules__sel" />
                        <v-select v-model="c.op" :items="opItems" variant="outlined" density="compact" hide-details class="rules__sel" />
                        <v-text-field
                            v-model="c.value"
                            :placeholder="t('EmailView.rules.value')"
                            :aria-label="t('EmailView.rules.value')"
                            variant="outlined"
                            density="compact"
                            hide-details
                            single-line
                            maxlength="200"
                            class="rules__grow"
                        />
                        <v-btn icon="mdi-close" size="x-small" variant="text" :title="t('EmailView.rules.removeRow')" :disabled="editing.conditions.length < 2" @click="editing.conditions.splice(i, 1)" />
                    </div>
                    <div>
                        <v-btn variant="text" size="small" color="primary" prepend-icon="mdi-plus" @click="editing.conditions.push({ field: 'from', op: 'contains', value: '' })">
                            {{ t('EmailView.rules.addCondition') }}
                        </v-btn>
                    </div>
                </section>

                <section class="rules__block">
                    <div class="rules__blockhead">
                        <strong>{{ t('EmailView.rules.actions') }}</strong>
                    </div>
                    <div v-for="(a, i) in editing.actions" :key="'a' + i" class="rules__row">
                        <v-select v-model="a.type" :items="actionItems" variant="outlined" density="compact" hide-details class="rules__sel rules__sel--wide" @update:model-value="a.value = ''" />
                        <v-select
                            v-if="a.type === 'move'"
                            v-model="a.value"
                            :items="folderItems(a.value)"
                            :placeholder="t('EmailView.folders')"
                            :aria-label="t('EmailView.folders')"
                            variant="outlined"
                            density="compact"
                            hide-details
                            class="rules__grow"
                        />
                        <v-select
                            v-else-if="a.type === 'tag'"
                            v-model="a.value"
                            :items="tagItems(a.value)"
                            :placeholder="t('EmailView.tags.title')"
                            :aria-label="t('EmailView.tags.title')"
                            variant="outlined"
                            density="compact"
                            hide-details
                            class="rules__grow"
                        >
                            <template #item="{ props: itemProps, item }">
                                <v-list-item v-bind="itemProps">
                                    <template #prepend><v-icon size="small" :color="entryOf(item).color">mdi-tag</v-icon></template>
                                </v-list-item>
                            </template>
                        </v-select>
                        <span v-else class="rules__grow" />
                        <v-btn icon="mdi-close" size="x-small" variant="text" :title="t('EmailView.rules.removeRow')" :disabled="editing.actions.length < 2" @click="editing.actions.splice(i, 1)" />
                    </div>
                    <div>
                        <v-btn variant="text" size="small" color="primary" prepend-icon="mdi-plus" @click="editing.actions.push({ type: 'tag', value: '' })">
                            {{ t('EmailView.rules.addAction') }}
                        </v-btn>
                    </div>
                </section>

                <v-alert v-if="warn" type="warning" variant="tonal" density="compact">{{ t('EmailView.rules.incomplete') }}</v-alert>
            </v-card-text>

            <!-- ==================== Liste ==================== -->
            <v-card-text v-else class="rules__body">
                <v-progress-linear v-if="loading" indeterminate />
                <p class="rules__hint">{{ t('EmailView.rules.intro') }}</p>

                <div v-if="!loading && !rules.length" class="rules__hint">{{ t('EmailView.rules.empty') }}</div>
                <div v-for="(rule, i) in rules" :key="rule.id" class="rules__item" :class="{ 'rules__item--off': !rule.enabled }">
                    <v-switch
                        v-model="rule.enabled"
                        color="primary"
                        density="compact"
                        hide-details
                        :disabled="!isComplete(rule)"
                        :aria-label="t('EmailView.rules.enabled')"
                        :title="t('EmailView.rules.enabled')"
                    />
                    <button type="button" class="rules__text" @click="edit(rule)">
                        <strong>{{ rule.name || summary(rule).when }}</strong>
                        <span>{{ rule.name ? summary(rule).when + ' → ' + summary(rule).then : '→ ' + summary(rule).then }}</span>
                    </button>
                    <v-btn icon="mdi-arrow-up" size="x-small" variant="text" :disabled="i === 0" :title="t('EmailView.tags.moveUp')" @click="move(i, -1)" />
                    <v-btn icon="mdi-arrow-down" size="x-small" variant="text" :disabled="i === rules.length - 1" :title="t('EmailView.tags.moveDown')" @click="move(i, 1)" />
                    <v-btn icon="mdi-pencil-outline" size="x-small" variant="text" :title="t('EmailView.rules.edit')" @click="edit(rule)" />
                    <v-btn icon="mdi-delete-outline" size="x-small" variant="text" :title="t('EmailView.rules.remove')" @click="rules.splice(i, 1)" />
                </div>

                <div>
                    <v-btn variant="text" size="small" color="primary" prepend-icon="mdi-plus" @click="add()">{{ t('EmailView.rules.add') }}</v-btn>
                </div>
            </v-card-text>

            <v-divider />
            <v-card-actions v-if="editing">
                <v-btn variant="text" prepend-icon="mdi-arrow-left" @click="cancelEdit">{{ t('EmailView.back') }}</v-btn>
                <v-spacer />
                <v-btn variant="flat" color="primary" @click="finishEdit">{{ t('EmailView.rules.done') }}</v-btn>
            </v-card-actions>
            <v-card-actions v-else>
                <v-btn variant="text" color="primary" prepend-icon="mdi-play-circle-outline" :loading="running" :disabled="saving || !rules.some(r => r.enabled)" @click="run">
                    {{ t('EmailView.rules.run') }}
                </v-btn>
                <v-spacer />
                <v-btn variant="text" @click="$emit('update:modelValue', false)">{{ t('EmailView.cancel') }}</v-btn>
                <v-btn variant="flat" color="primary" :loading="saving" :disabled="running" @click="save(true)">{{ t('EmailView.tags.save') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { ref, computed, watch } from 'vue'
import axios from 'axios'
import { useI18n } from 'vue-i18n'
import * as toast from '@/core/utils/toasts.js'

const props = defineProps({
    modelValue: { type: Boolean, default: false },
    folders: { type: Array, default: () => [] },    // [{name, label}]
    tags: { type: Array, default: () => [] },       // [{key, label, color}]
    seed: { type: Object, default: null },          // neue Regel vorbelegen: {name, conditions}
    accountId: { type: Number, default: 0 },        // gewähltes Postfach (0 = das eigene): darauf wirkt „Jetzt anwenden"
})
const emit = defineEmits(['update:modelValue', 'changed'])

const { t } = useI18n()

const rules = ref([])
const editing = ref(null)       // Arbeitskopie der Regel in Bearbeitung
let editingId = null            // null = neue Regel
const warn = ref(false)
const loading = ref(false)
const saving = ref(false)
const running = ref(false)

const FIELD_KEYS = { from: 'EmailView.from', to: 'EmailView.rules.field.to', subject: 'EmailView.subject', body: 'EmailView.rules.field.body' }
const ACTION_KEYS = { move: 'EmailView.rules.action.move', tag: 'EmailView.rules.action.tag', seen: 'EmailView.markRead', flag: 'EmailView.flag', trash: 'EmailView.rules.action.trash' }
const fieldItems = computed(() => Object.keys(FIELD_KEYS).map(value => ({ value, title: t(FIELD_KEYS[value]) })))
const opItems = computed(() => ['contains', 'not_contains', 'is', 'starts', 'ends'].map(value => ({ value, title: t('EmailView.rules.op.' + value) })))
const actionItems = computed(() => Object.keys(ACTION_KEYS).map(value => ({ value, title: t(ACTION_KEYS[value]) })))

// Ordner bzw. Schlagwort einer Regel kann inzwischen fehlen — dann bleibt der Wert sichtbar
const folderItems = (current) => {
    const items = props.folders.map(f => ({ value: f.name, title: f.label }))
    return current && !items.some(i => i.value === current) ? [...items, { value: current, title: current }] : items
}
const tagItems = (current) => {
    const items = props.tags.map(tag => ({ value: tag.key, title: tag.label, color: tag.color }))
    return current && !items.some(i => i.value === current) ? [...items, { value: current, title: current }] : items
}
const entryOf = (item) => item?.raw ?? item ?? {}

const folderLabel = (name) => props.folders.find(f => f.name === name)?.label || name
const tagLabel = (key) => props.tags.find(tag => tag.key === key)?.label || key

const isComplete = (rule) => rule.conditions.some(c => c.value.trim())
    && rule.actions.some(a => !['move', 'tag'].includes(a.type) || a.value)

function summary(rule) {
    const when = rule.conditions.filter(c => c.value.trim())
        .map(c => `${t(FIELD_KEYS[c.field])} ${t('EmailView.rules.op.' + c.op)} ${c.value}`).join(' · ')
    const then = rule.actions
        .map(a => a.type === 'move' ? `${t(ACTION_KEYS.move)} ${folderLabel(a.value)}`
            : a.type === 'tag' ? `${t(ACTION_KEYS.tag)}: ${tagLabel(a.value)}`
                : t(ACTION_KEYS[a.type])).join(' · ')
    return { when, then }
}

async function api(payload) {
    const resp = await axios.post('/api/email/', payload)
    if (!resp.data.success) throw new Error(typeof resp.data.payload === 'string' ? resp.data.payload : resp.data.text)
    return resp.data.payload
}

watch(() => props.modelValue, async (open) => {
    if (!open) return
    editing.value = null
    warn.value = false
    loading.value = true
    try {
        rules.value = (await api({ action: 'getEmailRules' })).rules
    } catch (err) {
        toast.error(err.message)
    } finally {
        loading.value = false
    }
    if (props.seed) add(props.seed)
})

function add(seed = null) {
    editingId = null
    warn.value = false
    editing.value = {
        name: seed?.name || '',
        enabled: true,
        match: 'all',
        conditions: seed?.conditions?.length ? seed.conditions.map(c => ({ ...c })) : [{ field: 'from', op: 'contains', value: '' }],
        actions: [{ type: 'move', value: '' }],
    }
}

function edit(rule) {
    editingId = rule.id
    warn.value = false
    const copy = JSON.parse(JSON.stringify(rule))
    if (!copy.conditions.length) copy.conditions.push({ field: 'from', op: 'contains', value: '' })
    if (!copy.actions.length) copy.actions.push({ type: 'move', value: '' })
    editing.value = copy
}

function cancelEdit() {
    editing.value = null
    warn.value = false
}

function finishEdit() {
    const rule = editing.value
    if (!isComplete(rule)) {
        warn.value = true
        return
    }
    rule.conditions = rule.conditions.filter(c => c.value.trim())
    rule.actions = rule.actions.filter(a => !['move', 'tag'].includes(a.type) || a.value)
    if (editingId === null) {
        rule.id = Math.max(0, ...rules.value.map(r => r.id)) + 1
        rules.value.push(rule)
    } else {
        rules.value.splice(rules.value.findIndex(r => r.id === editingId), 1, rule)
    }
    editing.value = null
}

function move(index, delta) {
    const [rule] = rules.value.splice(index, 1)
    rules.value.splice(index + delta, 0, rule)
}

async function save(close = false) {
    saving.value = true
    try {
        rules.value = (await api({ action: 'saveEmailRules', rules: rules.value })).rules
        if (close) {
            toast.success(t('EmailView.rules.saved'))
            emit('update:modelValue', false)
        }
        return true
    } catch (err) {
        toast.error(err.message)
        return false
    } finally {
        saving.value = false
    }
}

// Erst speichern, dann anwenden — es gelten die Regeln, die man gerade sieht
async function run() {
    if (!await save()) return
    running.value = true
    try {
        const result = await api({ action: 'applyEmailRules', account_id: props.accountId })
        const count = result.applied.length
        if (result.errors.length) toast.error(result.errors.join('\n'))
        if (count) toast.success(t('EmailView.rules.runDone', { count }, count))
        else if (!result.errors.length) toast.info(t('EmailView.rules.runNone'))
        if (count) emit('changed')
    } catch (err) {
        toast.error(err.message)
    } finally {
        running.value = false
    }
}
</script>

<style scoped>
.rules__head {
    display: flex;
    align-items: center;
    padding: var(--oserp-gap-sm) var(--oserp-gap);
    background: var(--oserp-section-head-bg);
}

.rules__body {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap);
}

.rules__hint {
    margin: 0;
    color: var(--oserp-text-muted);
    font-size: 0.8125rem;
    line-height: 1.5;
}

.rules__item {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-xs);
    padding: var(--oserp-gap-xs) var(--oserp-gap-sm);
    border: 1px solid var(--oserp-border-soft);
    border-radius: var(--oserp-radius-sm);
}

.rules__item--off .rules__text {
    opacity: 0.55;
}

.rules__text {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 2px;
    padding: 0 var(--oserp-gap-sm);
    border: 0;
    background: none;
    color: inherit;
    font: inherit;
    font-size: 0.875rem;
    text-align: left;
    cursor: pointer;
}

.rules__text span {
    color: var(--oserp-text-muted);
    font-size: 0.8125rem;
    overflow-wrap: anywhere;
}

.rules__block {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-sm);
}

.rules__blockhead {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: var(--oserp-gap);
    min-height: 36px;
}

.rules__row {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-xs);
}

.rules__sel {
    flex: 0 0 170px;
}

.rules__sel--wide {
    flex-basis: 240px;
}

.rules__grow {
    flex: 1;
    min-width: 0;
}

@media (max-width: 600px) {
    .rules__row {
        flex-wrap: wrap;
    }

    .rules__sel,
    .rules__sel--wide {
        flex: 1 1 45%;
    }

    .rules__grow {
        flex-basis: 70%;
    }
}
</style>
