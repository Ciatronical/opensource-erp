<!-- src/features/immo/components/place/place-people.vue -->
<!--
    Die Menschen eines Mietverhältnisses, einzeln: jede Person mit Einzug und Kontakt. Antippen öffnet die Person
    (Name, Telefon, ausgezogen, verstorben). „Person zieht ein“ nimmt jemanden dazu. Steckt in einem Namen ein Paar
    („A / B“), bietet die Zeile das Aufteilen in einzelne Personen an.
    Props: contract_id, people [{ party_id, name, since, split }], contacts [{ party_id, type, value }]   Events: changed
-->
<template>
    <div class="pp">
        <div v-for="p in people" :key="p.party_id" class="pp__item">
            <button type="button" class="pp__person" :disabled="!can_write" :data-immo-person="p.party_id" @click="openPerson(p)">
                <span class="pp__avatar">{{ initials(p.name) }}</span>
                <span class="pp__text">
                    <span class="pp__name">{{ p.name }}</span>
                    <span v-if="p.until" class="pp__until">{{ t('immo.place.until', { date: formatDate(p.until) }) }}</span>
                    <span v-else-if="people.length > 1 && p.since">{{ t('immo.place.people.since', { date: formatDate(p.since) }) }}</span>
                </span>
                <v-icon v-if="can_write" icon="mdi-chevron-right" class="pp__go" />
            </button>
            <div v-if="contactsOf(p.party_id).length" class="pp__contacts">
                <a v-for="c in contactsOf(p.party_id)" :key="c.type + c.value" :href="contactHref(c)"><v-icon :icon="String(c.value).includes('@') ? 'mdi-email-outline' : 'mdi-phone-outline'" size="18" /> {{ c.value }}</a>
            </div>
            <div v-if="can_write && p.split?.length > 1" class="pp__split">
                <span>{{ t('immo.place.people.split_hint', { n: p.split.length }) }}</span>
                <v-btn color="primary" variant="tonal" prepend-icon="mdi-account-multiple-outline" :data-immo-split="p.party_id" @click="openSplit(p)">{{ t('immo.place.people.split') }}</v-btn>
            </div>
        </div>
        <button v-if="can_write" type="button" class="pp__person pp__person--add" data-immo-person="new" @click="openAdd">
            <span class="pp__avatar pp__avatar--add"><v-icon icon="mdi-plus" /></span>
            <span class="pp__text"><span class="pp__name">{{ t('immo.place.people.add') }}</span></span>
        </button>

        <person-dialog v-model="person_open" :party_id="person_id" :contract_id="contract_id" :can_leave="people.filter(x => !x.until).length > 1" @saved="emit('changed')" />

        <!-- Person zieht ein -->
        <v-dialog v-model="add_open" max-width="520">
            <v-card>
                <v-card-title class="pp__title">
                    <v-icon icon="mdi-account-plus-outline" /> {{ t('immo.place.people.add') }}
                    <v-spacer />
                    <v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="add_open = false" />
                </v-card-title>
                <v-card-text>
                    <div class="pp__row">
                        <v-text-field v-model="add.first_name" :label="t('immo.place.person.first_name')" autofocus hide-details />
                        <v-text-field v-model="add.last_name" :label="t('immo.place.person.last_name')" hide-details />
                    </div>
                    <div class="pp__row">
                        <v-text-field v-model="add.phone" :label="t('immo.place.person.phone')" type="tel" prepend-inner-icon="mdi-phone-outline" hide-details />
                        <v-text-field v-model="add.email" :label="t('immo.place.person.email')" type="email" prepend-inner-icon="mdi-email-outline" hide-details />
                    </div>
                    <v-text-field v-model="add.from" type="date" :label="t('immo.place.people.from')" hide-details class="mt-4" />
                    <p class="pp__hint">{{ t('immo.place.people.add_hint') }}</p>
                    <v-alert v-if="error" type="error" variant="tonal" density="compact" class="mt-3">{{ store.errorText(error) }}</v-alert>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn color="primary" variant="flat" size="large" :loading="saving" :disabled="!add.last_name.trim() || !add.from" @click="saveAdd">{{ t('immo.place.people.add_confirm') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <!-- Doppelnamen aufteilen -->
        <v-dialog v-model="split_open" max-width="560">
            <v-card>
                <v-card-title class="pp__title">
                    <v-icon icon="mdi-account-multiple-outline" /> {{ t('immo.place.people.split_title') }}
                    <v-spacer />
                    <v-btn icon="mdi-close" size="x-small" variant="text" :aria-label="t('immo.close')" @click="split_open = false" />
                </v-card-title>
                <v-card-text>
                    <p class="pp__hint">{{ t('immo.place.people.split_text', { name: split_name }) }}</p>
                    <div v-for="(s, i) in split" :key="i" class="pp__row pp__row--split">
                        <v-text-field v-model="s.first_name" :label="t('immo.place.person.first_name')" hide-details />
                        <v-text-field v-model="s.last_name" :label="t('immo.place.person.last_name')" hide-details />
                        <v-btn v-if="split.length > 2" icon="mdi-close" variant="text" :aria-label="t('immo.delete')" @click="split.splice(i, 1)" />
                    </div>
                    <v-btn variant="text" color="primary" prepend-icon="mdi-plus" class="mt-2" @click="split.push({ first_name: '', last_name: '' })">{{ t('immo.place.people.split_more') }}</v-btn>
                    <v-alert v-if="error" type="error" variant="tonal" density="compact" class="mt-3">{{ store.errorText(error) }}</v-alert>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn color="primary" variant="flat" size="large" :loading="saving" :disabled="split.some(s => !s.last_name.trim())" @click="saveSplit">{{ t('immo.place.people.split_confirm', { n: split.length }) }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, reactive, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { immoStore } from '../../stores/immo.store.js'
import { formatDate } from '../../composables/useImmoFormat.js'
import PersonDialog from './person-dialog.vue'

const props = defineProps({ contract_id: { type: Number, required: true }, people: { type: Array, default: () => [] }, contacts: { type: Array, default: () => [] } })
const emit = defineEmits(['changed'])
const { t } = useI18n()
const store = immoStore()
const can_write = computed(() => store.can('contract.write'))
const today = new Date().toISOString().slice(0, 10)

const person_open = ref(false)
const person_id = ref(null)
const add_open = ref(false)
const split_open = ref(false)
const split_party = ref(null)
const split_name = ref('')
const saving = ref(false)
const error = ref(null)
const add = reactive({ first_name: '', last_name: '', phone: '', email: '', from: today })
const split = ref([])

const initials = (name) => String(name || '?').split(/[\s/]+/).filter(Boolean).slice(0, 2).map(w => w[0].toUpperCase()).join('')
const contactsOf = (party_id) => props.contacts.filter(c => c.party_id === party_id).slice(0, 3)
const contactHref = (c) => (String(c.value).includes('@') ? `mailto:${c.value}` : `tel:${String(c.value).replace(/[^+\d]/g, '')}`)

function openPerson(p) { person_id.value = p.party_id; person_open.value = true }
function openAdd() { Object.assign(add, { first_name: '', last_name: '', phone: '', email: '', from: today }); error.value = null; add_open.value = true }
function openSplit(p) {
    split_party.value = p.party_id
    split_name.value = p.name
    split.value = p.split.map(s => ({ first_name: s.first_name || '', last_name: s.last_name || '' }))
    error.value = null
    split_open.value = true
}
async function run(fn, payload, close) {
    saving.value = true
    error.value = null
    try {
        await store.immoCall(fn, payload)
        close()
        emit('changed')
    } catch (e) {
        error.value = e
    } finally {
        saving.value = false
    }
}
const saveAdd = () => run('immo_api_visual_tenant_add', { contract_id: props.contract_id, ...add }, () => { add_open.value = false })
const saveSplit = () => run('immo_api_visual_tenant_split', { party_id: split_party.value, persons: split.value }, () => { split_open.value = false })
</script>

<style scoped>
.pp__item { padding: var(--oserp-gap-xs) 0; }
.pp__person { display: flex; align-items: center; gap: var(--oserp-gap); width: 100%; min-height: 60px; padding: var(--oserp-gap-xs) var(--oserp-gap-sm); border: 0; border-radius: 12px; background: none; color: inherit; font: inherit; text-align: left; cursor: pointer; }
.pp__person:not(:disabled):hover, .pp__person:focus-visible { background: var(--oserp-primary-soft); outline: none; }
.pp__person:disabled { cursor: default; }
.pp__person--add { margin-top: var(--oserp-gap-xs); color: var(--oserp-primary); }
.pp__avatar { flex: 0 0 48px; width: 48px; height: 48px; border-radius: 50%; display: flex; align-items: center; justify-content: center; background: var(--oserp-primary-soft); color: var(--oserp-primary-strong); font-weight: 800; font-size: 1.0625rem; }
.pp__avatar--add { border: 2px dashed var(--oserp-primary); background: none; color: var(--oserp-primary); }
.pp__text { display: flex; flex-direction: column; flex: 1 1 auto; min-width: 0; }
.pp__name { font-size: 1.1875rem; font-weight: 700; overflow-wrap: anywhere; }
.pp__until { color: rgb(var(--v-theme-warning)); font-weight: 600; }
.pp__go { color: var(--oserp-primary); }
.pp__contacts { display: flex; flex-wrap: wrap; gap: var(--oserp-gap-xs) var(--oserp-gap-lg); padding: 0 var(--oserp-gap-sm) 0 calc(48px + var(--oserp-gap) + var(--oserp-gap-sm)); }
.pp__contacts a { display: inline-flex; align-items: center; gap: 4px; min-height: 32px; }
.pp__split { display: flex; flex-wrap: wrap; align-items: center; gap: var(--oserp-gap-sm); margin: var(--oserp-gap-xs) 0 0 calc(48px + var(--oserp-gap) + var(--oserp-gap-sm)); padding: var(--oserp-gap-sm) var(--oserp-gap); border-radius: 12px; background: var(--oserp-primary-soft); }
.pp__split :deep(.v-btn) { min-height: 40px; text-transform: none; }
.pp__title { display: flex; align-items: center; gap: var(--oserp-gap-sm); background: var(--oserp-primary); color: var(--oserp-on-primary, #fff); }
.pp__row { display: grid; grid-template-columns: 1fr 1fr; gap: var(--oserp-gap); margin-top: var(--oserp-gap); }
.pp__row--split { grid-template-columns: 1fr 1fr auto; align-items: center; }
.pp__hint { margin: var(--oserp-gap) 0 0; }
@media (max-width: 520px) { .pp__row { grid-template-columns: 1fr; } .pp__row--split { grid-template-columns: 1fr; } }
</style>
