<!-- src/features/ledwall/components/ledwall.area.editor.vue -->
<!--
    Ein Bereich einer Seite der LED-Anzeige: oben die Wahl des Inhalts (Text,
    Bild/Video, Uhr, Countdown, QR-Code), darunter nur die Einstellungen, die
    zu diesem Inhalt gehören.

    Der Bereich (area) ist die Arbeitskopie der Seiten-Karte; dieser Baustein
    ändert sie direkt und meldet jede Änderung mit „change“ — die Seiten-Karte
    speichert und erneuert die Vorschau.
-->
<template>
    <div class="ledwall-area">
        <div class="ledwall-area__head">
            <span v-if="count > 1" class="ledwall-area__title">{{ t('LedwallView.area.title', { n: index + 1 }) }}</span>
            <v-chip-group :model-value="kind" mandatory color="primary" @update:model-value="setKind">
                <v-chip v-for="entry in kinds" :key="entry.value" :value="entry.value" size="small" variant="outlined">
                    <v-icon start size="small">{{ entry.icon }}</v-icon>{{ t('LedwallView.kind.' + entry.value) }}
                </v-chip>
            </v-chip-group>
            <v-spacer />
            <template v-if="count > 1">
                <v-text-field
                    v-model="area.width"
                    type="number"
                    min="8"
                    :max="device.width"
                    :label="t('LedwallView.area.width')"
                    :placeholder="t('LedwallView.auto')"
                    persistent-placeholder
                    :title="t('LedwallView.area.widthHint', { width: device.width })"
                    class="ledwall-area__number"
                    @update:model-value="changed"
                />
                <v-btn icon="mdi-arrow-left" size="small" variant="text" :disabled="index === 0" :title="t('LedwallView.area.left')" @click="emit('move', -1)" />
                <v-btn icon="mdi-arrow-right" size="small" variant="text" :disabled="index === count - 1" :title="t('LedwallView.area.right')" @click="emit('move', 1)" />
                <v-btn icon="mdi-delete-outline" size="small" variant="text" color="error" :title="t('LedwallView.area.delete')" @click="emit('remove')" />
            </template>
        </div>

        <!-- Text -->
        <template v-if="kind === 'text'">
            <v-textarea v-model="area.text" :label="t('LedwallView.text.text')" rows="1" auto-grow @update:model-value="changed" />
            <div class="ledwall-area__row">
                <v-chip-group v-model="area.motion" mandatory color="primary" @update:model-value="changed">
                    <v-chip v-for="entry in motions" :key="entry.value" :value="entry.value" size="small" variant="outlined">
                        <v-icon start size="small">{{ entry.icon }}</v-icon>{{ t('LedwallView.motion.' + entry.value) }}
                    </v-chip>
                </v-chip-group>
                <v-slider
                    v-if="area.motion !== 'none'"
                    v-model="area.speed"
                    :min="speed_min"
                    :max="speed_max"
                    step="1"
                    show-ticks="always"
                    tick-size="2"
                    color="primary"
                    density="compact"
                    hide-details
                    prepend-icon="mdi-tortoise"
                    append-icon="mdi-rabbit"
                    class="ledwall-area__speed"
                    :title="t('LedwallView.text.speed')"
                    :aria-label="t('LedwallView.text.speed')"
                    @update:model-value="changed"
                />
            </div>
            <div v-if="area.motion === 'none'" class="ledwall-area__row">
                <span class="ledwall-area__label">{{ t('LedwallView.animation.label') }}</span>
                <v-chip-group v-model="area.animation" mandatory color="primary" @update:model-value="changed">
                    <v-chip v-for="entry in animations" :key="entry" :value="entry" size="small" variant="outlined">{{ t('LedwallView.animation.' + entry) }}</v-chip>
                </v-chip-group>
            </div>
            <div class="ledwall-area__row">
                <ledwall-color-field v-model="area.color" :label="t('LedwallView.text.color')" @update:model-value="changed" />
                <ledwall-color-field v-if="area.animation !== 'rainbow' || area.motion !== 'none'" v-model="area.color2" clearable fallback="#ff0000" :label="t('LedwallView.text.color2')" @update:model-value="changed" />
                <ledwall-color-field v-model="area.outline" clearable :label="t('LedwallView.text.outline')" @update:model-value="changed" />
                <ledwall-color-field v-model="area.background" clearable fallback="#000080" :label="t('LedwallView.text.background')" @update:model-value="changed" />
                <v-btn icon="mdi-format-bold" size="small" :variant="area.bold ? 'tonal' : 'text'" :color="area.bold ? 'primary' : undefined" :title="t('LedwallView.text.bold')" @click="toggle('bold')" />
                <v-btn icon="mdi-box-shadow" size="small" :variant="area.shadow ? 'tonal' : 'text'" :color="area.shadow ? 'primary' : undefined" :title="t('LedwallView.text.shadow')" @click="toggle('shadow')" />
                <v-btn-toggle v-if="area.motion === 'none' || area.motion === 'up'" v-model="area.align" mandatory density="compact" variant="outlined" divided color="primary" @update:model-value="changed">
                    <v-btn value="left" size="small" icon="mdi-format-align-left" :title="t('LedwallView.text.alignLeft')" />
                    <v-btn value="center" size="small" icon="mdi-format-align-center" :title="t('LedwallView.text.alignCenter')" />
                    <v-btn value="right" size="small" icon="mdi-format-align-right" :title="t('LedwallView.text.alignRight')" />
                </v-btn-toggle>
            </div>
            <div class="ledwall-area__row">
                <v-autocomplete
                    v-model="area.font"
                    :items="store.fonts"
                    :label="t('LedwallView.text.font')"
                    :placeholder="t('LedwallView.text.fontDefault')"
                    persistent-placeholder
                    clearable
                    class="ledwall-area__font"
                    @focus="store.loadFonts()"
                    @update:model-value="changed"
                />
                <v-text-field
                    v-model="area.font_size"
                    type="number"
                    min="6"
                    :max="device.height"
                    :label="t('LedwallView.text.fontSize')"
                    :placeholder="t('LedwallView.auto')"
                    persistent-placeholder
                    :title="t('LedwallView.text.fontSizeHint')"
                    class="ledwall-area__number"
                    @update:model-value="changed"
                />
            </div>
        </template>

        <!-- Bild, Animation oder Video aus der Mediathek -->
        <template v-else-if="kind === 'image'">
            <div class="ledwall-area__row">
                <div v-if="ledwall_file" class="ledwall-area__file">
                    <img v-if="store.thumbnails[ledwall_file.id]" :src="store.thumbnails[ledwall_file.id]" :alt="ledwall_file.name" />
                    <span>{{ ledwall_file.name }}</span>
                </div>
                <v-btn variant="tonal" size="small" color="primary" @click="picker = true">
                    <v-icon start size="small">mdi-folder-image</v-icon>{{ t(ledwall_file ? 'LedwallView.file.change' : 'LedwallView.file.choose') }}
                </v-btn>
                <v-btn-toggle v-model="area.fit" mandatory density="compact" variant="outlined" divided color="primary" @update:model-value="changed">
                    <v-btn v-for="entry in fits" :key="entry.value" :value="entry.value" size="small" :title="t('LedwallView.file.fitHint.' + entry.value)">
                        <v-icon start size="small">{{ entry.icon }}</v-icon>{{ t('LedwallView.file.fit.' + entry.value) }}
                    </v-btn>
                </v-btn-toggle>
                <ledwall-color-field v-if="ledwall_file?.kind !== 'video'" v-model="area.background" clearable fallback="#000080" :label="t('LedwallView.text.background')" @update:model-value="changed" />
            </div>
            <p v-if="ledwall_file?.kind === 'video'" class="ledwall-area__note">{{ t('LedwallView.file.videoNote', { n: Math.round(ledwall_file.duration || 0) }) }}</p>
            <v-dialog v-model="picker" max-width="64em">
                <section-card :title="t('LedwallView.media.title')" icon="mdi-folder-image">
                    <template #actions>
                        <v-btn icon="mdi-close" size="small" variant="text" :title="t('LedwallView.cancel')" @click="picker = false" />
                    </template>
                    <ledwall-media-library pick :selected="area.ledwall_file_id" @pick="pickFile" />
                </section-card>
            </v-dialog>
        </template>

        <!-- Uhr -->
        <template v-else-if="kind === 'clock'">
            <div class="ledwall-area__row">
                <v-btn-toggle :model-value="area.style === 'analog' ? 'analog' : 'digital'" mandatory density="compact" variant="outlined" divided color="primary" @update:model-value="setStyle">
                    <v-btn value="digital" size="small"><v-icon start size="small">mdi-clock-digital</v-icon>{{ t('LedwallView.clock.digital') }}</v-btn>
                    <v-btn value="analog" size="small"><v-icon start size="small">mdi-clock-outline</v-icon>{{ t('LedwallView.clock.analog') }}</v-btn>
                </v-btn-toggle>
                <v-switch v-model="area.show_date" :label="t('LedwallView.clock.date')" class="ledwall-area__switch" @update:model-value="changed" />
                <v-switch v-model="area.show_weekday" :label="t('LedwallView.clock.weekday')" class="ledwall-area__switch" @update:model-value="changed" />
                <v-switch v-model="area.show_seconds" :label="t('LedwallView.clock.seconds')" class="ledwall-area__switch" @update:model-value="changed" />
            </div>
            <div class="ledwall-area__row">
                <ledwall-color-field v-model="area.color" :label="t(area.style === 'analog' ? 'LedwallView.clock.colorHands' : 'LedwallView.clock.colorTime')" @update:model-value="changed" />
                <ledwall-color-field v-model="area.color2" clearable fallback="#00ff00" :label="t(area.style === 'analog' ? 'LedwallView.clock.colorDial' : 'LedwallView.clock.colorDate')" @update:model-value="changed" />
                <v-btn icon="mdi-format-bold" size="small" :variant="area.bold ? 'tonal' : 'text'" :color="area.bold ? 'primary' : undefined" :title="t('LedwallView.text.bold')" @click="toggle('bold')" />
            </div>
        </template>

        <!-- Countdown -->
        <template v-else-if="kind === 'countdown'">
            <div class="ledwall-area__row">
                <v-text-field v-model="area.text" :label="t('LedwallView.countdown.label')" :placeholder="t('LedwallView.countdown.labelPlaceholder')" class="ledwall-area__grow" @update:model-value="changed" />
                <v-text-field
                    :model-value="String(area.countdown_to || '').slice(0, 16)"
                    type="datetime-local"
                    :label="t('LedwallView.countdown.target')"
                    class="ledwall-area__datetime"
                    @update:model-value="value => { area.countdown_to = value || null; changed() }"
                />
            </div>
            <div class="ledwall-area__row">
                <v-btn-toggle :model-value="area.style === 'colon' ? 'colon' : 'units'" mandatory density="compact" variant="outlined" divided color="primary" @update:model-value="setStyle">
                    <v-btn value="units" size="small">{{ t('LedwallView.countdown.units') }}</v-btn>
                    <v-btn value="colon" size="small">{{ t('LedwallView.countdown.colon') }}</v-btn>
                </v-btn-toggle>
                <v-switch v-model="area.show_date" :label="t('LedwallView.countdown.days')" class="ledwall-area__switch" @update:model-value="changed" />
                <v-switch v-model="area.show_seconds" :label="t('LedwallView.clock.seconds')" class="ledwall-area__switch" @update:model-value="changed" />
                <ledwall-color-field v-model="area.color" :label="t('LedwallView.countdown.colorLabel')" @update:model-value="changed" />
                <ledwall-color-field v-model="area.color2" clearable fallback="#ff0000" :label="t('LedwallView.countdown.colorNumber')" @update:model-value="changed" />
                <v-btn icon="mdi-format-bold" size="small" :variant="area.bold ? 'tonal' : 'text'" :color="area.bold ? 'primary' : undefined" :title="t('LedwallView.text.bold')" @click="toggle('bold')" />
            </div>
            <p class="ledwall-area__note">{{ t('LedwallView.countdown.note') }}</p>
        </template>

        <!-- QR-Code -->
        <template v-else-if="kind === 'qr'">
            <v-text-field v-model="area.text" :label="t('LedwallView.qr.text')" :placeholder="t('LedwallView.qr.placeholder')" @update:model-value="changed" />
            <p class="ledwall-area__note">{{ t('LedwallView.qr.note') }}</p>
        </template>

        <!-- Standzeit und Effekte: für alles, was steht -->
        <div v-if="standing" class="ledwall-area__row">
            <v-text-field
                v-model="area.hold_seconds"
                type="number"
                min="1"
                :max="hold_seconds_max"
                :label="t('LedwallView.effect.hold')"
                :suffix="t('LedwallView.secondsUnit')"
                :title="t('LedwallView.effect.holdHint')"
                class="ledwall-area__number"
                @update:model-value="changed"
            />
            <template v-if="kind !== 'clock' && kind !== 'countdown'">
                <v-select v-model="area.effect_in" :items="effectItems(effects_in)" :label="t('LedwallView.effect.in')" class="ledwall-area__effect" @update:model-value="changed" />
                <v-select v-model="area.effect_out" :items="effectItems(effects_out)" :label="t('LedwallView.effect.out')" :disabled="shared" :title="shared ? t('LedwallView.effect.outShared') : undefined" class="ledwall-area__effect" @update:model-value="changed" />
                <v-slider
                    v-if="area.effect_in || area.effect_out"
                    v-model="area.effect_speed"
                    :min="speed_min"
                    :max="speed_max"
                    step="1"
                    show-ticks="always"
                    tick-size="2"
                    color="primary"
                    density="compact"
                    hide-details
                    prepend-icon="mdi-tortoise"
                    append-icon="mdi-rabbit"
                    class="ledwall-area__speed"
                    :title="t('LedwallView.effect.speed')"
                    :aria-label="t('LedwallView.effect.speed')"
                    @update:model-value="changed"
                />
            </template>
        </div>
    </div>
</template>

<script setup>
import { ref, computed } from 'vue'
import { useI18n } from 'vue-i18n'
import SectionCard from '@/core/components/layout/section-card.vue'
import LedwallColorField from '@/features/ledwall/components/ledwall.color.field.vue'
import LedwallMediaLibrary from '@/features/ledwall/components/ledwall.media.library.vue'
import { ledwallStore } from '@/features/ledwall/stores/ledwall.store'
import { kinds, motions, animations, fits, effects_in, effects_out, speed_min, speed_max, hold_seconds_max } from '@/features/ledwall/constants/ledwall.constants'

const props = defineProps({
    // Arbeitskopie des Bereichs (Zeile aus ledwall_areas)
    area: { type: Object, required: true },
    // Anzeige (width, height)
    device: { type: Object, required: true },
    // Stelle des Bereichs auf der Seite und Zahl der Bereiche
    index: { type: Number, required: true },
    count: { type: Number, required: true },
    // Die Seite hat mehrere Bereiche oder einen Rahmen: sie endet gemeinsam, der Ausblendeffekt entfällt
    shared: { type: Boolean, default: false },
})
const emit = defineEmits(['change', 'move', 'remove'])
const { t } = useI18n()
const store = ledwallStore()

const picker = ref(false)

// „video“ ist für die Auswahl dasselbe wie „image“: die Datei bestimmt, was läuft
const kind = computed(() => (props.area.kind === 'video' ? 'image' : props.area.kind))
const ledwall_file = computed(() => store.ledwall_files.find(entry => entry.id === props.area.ledwall_file_id) || null)

// Steht der Inhalt (mit Standzeit) oder läuft er von selbst durch?
const standing = computed(() => {
    if (kind.value === 'text') return props.area.motion === 'none'
    if (kind.value === 'image') return ledwall_file.value?.kind !== 'video'
    return true
})

const changed = () => emit('change')

function toggle(key) {
    props.area[key] = !props.area[key]
    changed()
}

function setKind(value) {
    props.area.kind = value === 'image' && ledwall_file.value?.kind === 'video' ? 'video' : value
    // style bedeutet je Inhalt etwas anderes
    props.area.style = ''
    changed()
}

function setStyle(value) {
    props.area.style = value
    changed()
}

/** Datei aus der Mediathek übernehmen; eine Animation steht zunächst einmal ihre Laufzeit lang */
function pickFile(file) {
    props.area.ledwall_file_id = file.id
    props.area.kind = file.kind === 'video' ? 'video' : 'image'
    if (file.kind === 'animation' && file.duration) props.area.hold_seconds = Math.max(1, Math.ceil(file.duration))
    picker.value = false
    changed()
}

const effectItems = numbers => numbers.map(value => ({ value, title: t('LedwallView.effects.' + value) }))
</script>

<style scoped>
.ledwall-area {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap-sm) var(--oserp-gap);
    border: 1px solid var(--oserp-border-soft);
    border-radius: var(--oserp-radius-sm);
    background: var(--oserp-surface-soft);
}

.ledwall-area__head,
.ledwall-area__row {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: var(--oserp-gap-sm);
}

.ledwall-area__title {
    font-weight: var(--oserp-section-title-weight);
}

.ledwall-area__label,
.ledwall-area__note {
    color: var(--oserp-text-muted);
}

.ledwall-area__note {
    margin: 0;
}

.ledwall-area__number {
    flex: 0 0 8.5em;
}

.ledwall-area__effect {
    flex: 0 1 15em;
    min-width: 11em;
}

.ledwall-area__font {
    flex: 0 1 20em;
    min-width: 12em;
}

.ledwall-area__datetime {
    flex: 0 0 15em;
}

.ledwall-area__grow {
    flex: 1 1 16em;
}

.ledwall-area__speed {
    flex: 0 1 16em;
    min-width: 12em;
}

.ledwall-area__switch {
    flex: 0 0 auto;
}

.ledwall-area__file {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
}

.ledwall-area__file img {
    display: block;
    height: 2.5em;
    border-radius: var(--oserp-radius-sm);
    background: #000;
}
</style>
