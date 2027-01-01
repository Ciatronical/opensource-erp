<!-- src/features/lxcars/components/car-instructions.section.card.vue -->
<!--
    Karte "Standard-Anweisungen" in der Fahrzeugmaske: Arbeitsanweisungen, die
    von selbst in jeden neuen Auftrag dieses Fahrzeugs kommen — auf Wunsch samt
    Artikel als Position (z. B. "Innenreinigung" für bestimmte Fahrzeuge).
    Die Übernahme erledigt die Datenbank, sobald der Auftrag das Fahrzeug
    bekommt (Trigger oe_ext_car_instructions_apply); hier wird nur die Liste
    gepflegt. Siehe docs/features/lxcars.md → Standard-Anweisungen.
-->
<template>
    <section-card v-if="cId" :title="t('CarEditView.carInstructions.title')" icon="mdi-clipboard-check-outline">
        <template v-if="car_instructions_lxcars.length" #actions>
            <v-chip size="x-small" variant="tonal" color="primary">{{ car_instructions_lxcars.length }}</v-chip>
        </template>

        <p class="car-instructions__hint">{{ t('CarEditView.carInstructions.hint') }}</p>

        <ul v-if="car_instructions_lxcars.length" class="car-instructions__list">
            <li v-for="car_instruction in car_instructions_lxcars" :key="car_instruction.id" class="car-instructions__item">
                <div class="car-instructions__text">
                    <div class="car-instructions__description">
                        <span v-if="car_instruction.instruction_number" class="car-instructions__number">{{ car_instruction.instruction_number }}</span>
                        {{ car_instruction.description }}
                    </div>
                    <div v-if="car_instruction.parts_id" class="car-instructions__part" :class="{ 'car-instructions__part--obsolete': car_instruction.part_obsolete }">
                        <v-icon size="x-small">mdi-package-variant-closed</v-icon>
                        {{ partLine(car_instruction) }}
                        <span v-if="car_instruction.part_obsolete">· {{ t('CarEditView.carInstructions.partObsolete') }}</span>
                    </div>
                </div>
                <v-chip
                    size="small"
                    :variant="car_instruction.once ? 'outlined' : 'tonal'"
                    color="primary"
                    :disabled="readonly"
                    :title="readonly ? '' : t('CarEditView.carInstructions.toggleHint')"
                    @click="toggleOnce(car_instruction)"
                >
                    <v-icon start size="x-small">{{ car_instruction.once ? 'mdi-numeric-1-circle-outline' : 'mdi-repeat' }}</v-icon>
                    {{ car_instruction.once ? t('CarEditView.carInstructions.once') : t('CarEditView.carInstructions.always') }}
                </v-chip>
                <v-btn
                    v-if="!readonly"
                    icon="mdi-delete-outline"
                    size="x-small"
                    variant="text"
                    color="error"
                    :title="t('CarEditView.carInstructions.delete')"
                    @click="remove(car_instruction)"
                />
            </li>
        </ul>
        <div v-else-if="!loading" class="car-instructions__empty">{{ t('CarEditView.carInstructions.empty') }}</div>

        <!-- Neue Standard-Anweisung: Text wie im Auftrag (mit Vorschlägen), Artikel optional -->
        <div v-if="!readonly" class="car-instructions__add">
            <v-combobox
                v-model="description"
                v-model:search="descriptionSearch"
                :items="suggestions"
                :label="t('CarEditView.carInstructions.instruction')"
                :no-filter="true"
                hide-no-data
                autocomplete="off"
                class="car-instructions__add-description"
                @keydown.enter.prevent="add"
            />
            <v-autocomplete
                v-model="part"
                v-model:search="partSearch"
                :items="parts"
                item-title="description"
                item-value="id"
                :label="t('CarEditView.carInstructions.part')"
                :no-filter="true"
                hide-no-data
                clearable
                return-object
                autocomplete="off"
                class="car-instructions__add-part"
            >
                <template #item="{ item, props: itemProps }">
                    <v-list-item v-bind="itemProps" :subtitle="partSubtitle(item)" />
                </template>
            </v-autocomplete>
            <v-text-field
                v-if="part"
                v-model.number="qty"
                :label="t('CarEditView.carInstructions.qty')"
                type="number"
                min="0"
                step="any"
                class="car-instructions__add-qty"
            />
            <v-chip
                size="small"
                :variant="once ? 'outlined' : 'tonal'"
                color="primary"
                :title="t('CarEditView.carInstructions.toggleHint')"
                @click="once = !once"
            >
                <v-icon start size="x-small">{{ once ? 'mdi-numeric-1-circle-outline' : 'mdi-repeat' }}</v-icon>
                {{ once ? t('CarEditView.carInstructions.once') : t('CarEditView.carInstructions.always') }}
            </v-chip>
            <v-btn color="primary" variant="tonal" :disabled="!currentDescription" :loading="saving" @click="add">
                <v-icon start size="small">mdi-plus</v-icon>
                {{ t('CarEditView.carInstructions.add') }}
            </v-btn>
        </div>
    </section-card>
</template>

<script setup>
import { ref, computed, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import { lxcarsStore } from '@/features/lxcars/stores/lxcars.store.js'
import { fakturaStore } from '@/core/stores/faktura.store.js'
import { formatNumber } from '@/core/utils/numberFormat.js'
import * as toasts from '@/core/utils/toasts.js'
import SectionCard from '@/core/components/layout/section-card.vue'

const props = defineProps({
    cId: { type: [Number, String], default: null },
    readonly: { type: Boolean, default: false },
})

const { t, locale } = useI18n()
const carsStore = lxcarsStore()
const faktura = fakturaStore()

const car_instructions_lxcars = ref([])
const loading = ref(false)
const saving = ref(false)

// Eingabezeile
const description = ref('')
const descriptionSearch = ref('')
const suggestions = ref([])
const part = ref(null)
const partSearch = ref('')
const parts = ref([])
const qty = ref(1)
const once = ref(false)
let descriptionTimer = null
let partTimer = null

// Das Kombinationsfeld übernimmt getippten Text erst beim Verlassen ins Modell —
// der Suchtext gilt deshalb mit, sonst wäre der Knopf beim Tippen noch gesperrt
const currentDescription = computed(() => String(descriptionSearch.value || description.value || '').trim())

function rows(payload) {
    return (payload || []).map(r => ({
        ...r,
        once: r.once === true || r.once === 't',
        part_obsolete: r.part_obsolete === true || r.part_obsolete === 't',
    }))
}

async function load() {
    const id = Number(props.cId)
    if (!id) { car_instructions_lxcars.value = []; return }
    loading.value = true
    try { car_instructions_lxcars.value = rows(await carsStore.loadCarInstructions(id)) }
    catch (e) { car_instructions_lxcars.value = [] }
    finally { loading.value = false }
}

watch(() => props.cId, load, { immediate: true })

// Vorschläge aus dem Anweisungsstamm — dieselbe Suche wie im Auftrag
watch(descriptionSearch, (val) => {
    if (descriptionTimer) clearTimeout(descriptionTimer)
    if (!val || val.length < 2) { suggestions.value = []; return }
    descriptionTimer = setTimeout(async () => {
        try { suggestions.value = (await carsStore.searchInstructions(val)).map(r => r.description) }
        catch (e) { suggestions.value = [] }
    }, 150)
})

// Artikelvorschläge — dieselbe Suche wie bei den Positionen im Auftrag
watch(partSearch, (val) => {
    if (partTimer) clearTimeout(partTimer)
    if (!val || val.length < 2 || val === part.value?.description) { return }
    partTimer = setTimeout(async () => {
        try { parts.value = (await faktura.fetchParts(val, null)) || [] }
        catch (e) { parts.value = [] }
    }, 300)
})

function price(value) {
    return formatNumber(value, locale.value) + ' €'
}

function partSubtitle(item) {
    return [item.partnumber, item.sellprice != null ? price(item.sellprice) : null].filter(Boolean).join(' · ')
}

/** "10166 Innenreinigung · 1 Std · 49,00 €" */
function partLine(car_instruction) {
    const amount = [new Intl.NumberFormat(locale.value, { maximumFractionDigits: 2 }).format(Number(car_instruction.qty) || 1), car_instruction.part_unit].filter(Boolean).join(' ')
    return [
        [car_instruction.partnumber, car_instruction.part_description].filter(Boolean).join(' '),
        amount,
        car_instruction.part_sellprice != null ? price(car_instruction.part_sellprice) : null,
    ].filter(Boolean).join(' · ')
}

function fail(e) {
    const needsUpdate = String(e?.code || e?.message || '').includes('SCHEMA_UPDATE_NEEDED')
    toasts.error(t(needsUpdate ? 'CarEditView.carInstructions.updateNeeded' : 'CarEditView.carInstructions.error'))
}

async function add() {
    const text = currentDescription.value
    if (!text || saving.value) return
    saving.value = true
    try {
        car_instructions_lxcars.value = rows(await carsStore.addCarInstruction(Number(props.cId), {
            description: text,
            parts_id: part.value?.id || null,
            qty: Number(qty.value) > 0 ? Number(qty.value) : 1,
            once: once.value,
        }))
        description.value = ''
        descriptionSearch.value = ''
        suggestions.value = []
        part.value = null
        partSearch.value = ''
        parts.value = []
        qty.value = 1
        once.value = false
    } catch (e) {
        fail(e)
    } finally {
        saving.value = false
    }
}

async function toggleOnce(car_instruction) {
    if (props.readonly) return
    const next = !car_instruction.once
    try {
        await carsStore.setCarInstructionOnce(car_instruction.id, next)
        car_instruction.once = next
    } catch (e) {
        fail(e)
    }
}

async function remove(car_instruction) {
    try {
        await carsStore.deleteCarInstruction(car_instruction.id)
        car_instructions_lxcars.value = car_instructions_lxcars.value.filter(r => r.id !== car_instruction.id)
    } catch (e) {
        fail(e)
    }
}

defineExpose({ reload: load })
</script>

<style scoped>
.car-instructions__hint {
    margin: 0 0 var(--oserp-gap-sm);
    color: var(--oserp-text-muted);
    font-size: 0.875rem;
}

.car-instructions__list {
    list-style: none;
    margin: 0 0 var(--oserp-gap);
    padding: 0;
}

.car-instructions__item {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap-sm) 0;
    border-bottom: 1px solid var(--oserp-border-soft);
}

.car-instructions__text {
    flex: 1 1 auto;
    min-width: 0;
}

.car-instructions__description {
    font-weight: 500;
}

.car-instructions__number {
    margin-right: var(--oserp-gap-xs);
    color: var(--oserp-text-muted);
    font-weight: 400;
}

.car-instructions__part {
    color: var(--oserp-text-muted);
    font-size: 0.8125rem;
}

.car-instructions__part--obsolete {
    text-decoration: line-through;
}

.car-instructions__empty {
    margin-bottom: var(--oserp-gap);
    color: var(--oserp-text-muted);
    font-size: 0.875rem;
}

.car-instructions__add {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-sm);
}

.car-instructions__add-description {
    flex: 2 1 220px;
}

.car-instructions__add-part {
    flex: 2 1 200px;
}

.car-instructions__add-qty {
    flex: 0 0 90px;
}
</style>
