<!-- src/features/immo/components/visual/house-schema.vue -->
<!--
    Schemazeichnung eines Hauses: Dach, darunter die Etagen von oben nach unten, je Etage die Einheiten von links nach rechts.
    Farbe = Belegung (vermietet, leer, Eigennutzung). Einheiten ohne Etage (Schuppen, Stellplätze) stehen als Nebenflächen daneben.
    Ohne Einheiten erscheint ein leeres Haus.

    units: [{ id, name, part, floor, position, status, is_ancillary, tenants[] }]   (part = Kurzname in der Zeichnung, z. B. „EG-links“)   compact: ohne Beschriftung (für Karten)
    selected: gewählte Einheit   Event select(unit): Klick auf eine Einheit (nur wenn nicht compact)
-->
<template>
    <div class="house" :class="{ 'house--compact': compact }">
        <div class="house__body">
            <div class="house__roof" aria-hidden="true" />
            <div class="house__floors">
                <div v-for="f in floors" :key="f.key" class="house__floor">
                    <span v-if="!compact" class="house__floor-label">{{ f.label }}</span>
                    <component
                        :is="compact ? 'div' : 'button'"
                        v-for="u in f.units"
                        :key="u.id"
                        :type="compact ? undefined : 'button'"
                        class="house__unit"
                        :class="['house__unit--' + statusClass(u), { 'house__unit--sel': !compact && selected === u.id }]"
                        :title="compact ? unitTitle(u) : undefined"
                        @click="!compact && emit('select', u)"
                    >
                        <template v-if="!compact">
                            <span class="house__unit-name">{{ u.part || u.name }}</span>
                            <span class="house__unit-who">{{ who(u) }}</span>
                        </template>
                    </component>
                </div>
                <div v-if="!floors.length" class="house__floor house__floor--empty">
                    <div v-for="n in 2" :key="n" class="house__unit house__unit--none" />
                </div>
            </div>
            <div class="house__ground" aria-hidden="true" />
        </div>
        <div v-if="extras.length" class="house__extras">
            <component
                :is="compact ? 'div' : 'button'"
                v-for="u in extras"
                :key="u.id"
                :type="compact ? undefined : 'button'"
                class="house__unit house__unit--extra"
                :class="['house__unit--' + statusClass(u), { 'house__unit--sel': !compact && selected === u.id }]"
                :title="compact ? unitTitle(u) : undefined"
                @click="!compact && emit('select', u)"
            >
                <template v-if="!compact">
                    <span class="house__unit-name">{{ u.part || u.name }}</span>
                    <span class="house__unit-who">{{ who(u) }}</span>
                </template>
            </component>
        </div>
    </div>
</template>

<script setup>
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'

const props = defineProps({
    units: { type: Array, default: () => [] },
    compact: { type: Boolean, default: false },
    selected: { type: Number, default: null },
})
const emit = defineEmits(['select'])
const { t } = useI18n()

// Etagen von oben nach unten; 90 = Dachgeschoss (immer oben)
const floors = computed(() => {
    const map = new Map()
    for (const u of props.units) {
        if (u.floor === null || u.floor === undefined) continue
        if (!map.has(u.floor)) map.set(u.floor, [])
        map.get(u.floor).push(u)
    }
    return [...map.entries()]
        .sort((a, b) => b[0] - a[0])
        .map(([no, units]) => ({ key: no, label: floorLabel(no), units: [...units].sort((a, b) => (a.position || 2) - (b.position || 2) || a.id - b.id) }))
})
const extras = computed(() => props.units.filter(u => u.floor === null || u.floor === undefined))

function floorLabel(no) {
    if (no === 90) return t('immo.visual.floor.attic')
    if (no < 0) return t('immo.visual.floor.basement')
    if (no === 0) return t('immo.visual.floor.ground')
    return t('immo.visual.floor.upper', { n: no })
}
const statusClass = (u) => (u.status === 'let' ? 'let' : u.status === 'vacant' ? 'vacant' : 'other')
const statusLabel = (u) => t(`immo.visual.status.${statusClass(u)}`)
const who = (u) => ((u.tenants || []).length ? u.tenants.map(x => x.name).join(', ') : statusLabel(u))
const unitTitle = (u) => `${u.part || u.name}: ${who(u)}`
</script>

<style scoped>
.house { display: flex; align-items: flex-end; justify-content: center; gap: var(--oserp-gap); width: 100%; }
.house__body { flex: 1 1 auto; min-width: 0; max-width: 640px; }
.house__roof { height: 56px; background: var(--oserp-primary-strong); clip-path: polygon(50% 0, 100% 100%, 0 100%); }
.house__floors { border: 2px solid var(--oserp-primary-strong); border-top: 0; background: var(--oserp-surface); padding: var(--oserp-gap-xs); display: flex; flex-direction: column; gap: var(--oserp-gap-xs); }
.house__floor { position: relative; display: flex; gap: var(--oserp-gap-xs); }
.house__floor-label { position: absolute; right: calc(100% + var(--oserp-gap)); top: 50%; transform: translateY(-50%); white-space: nowrap; font-size: 0.75rem; color: var(--oserp-text-muted); }
.house__ground { height: 4px; margin: 0 calc(-1 * var(--oserp-gap)); background: var(--oserp-border); border-radius: 2px; }
.house__unit { flex: 1 1 0; min-width: 0; min-height: 84px; display: flex; flex-direction: column; justify-content: center; gap: 2px; padding: var(--oserp-gap-sm); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius-sm); text-align: left; font: inherit; color: inherit; background: var(--oserp-surface-soft); }
button.house__unit { cursor: pointer; transition: box-shadow 0.15s, transform 0.15s; }
button.house__unit:hover, button.house__unit:focus-visible { box-shadow: 0 2px 8px var(--oserp-border); transform: translateY(-1px); outline: none; }
.house__unit--let { background: var(--oserp-primary-soft); border-color: color-mix(in srgb, var(--oserp-primary) 40%, transparent); }
.house__unit--vacant { background: color-mix(in srgb, rgb(var(--v-theme-warning)) 14%, var(--oserp-surface)); border: 1px dashed rgb(var(--v-theme-warning)); }
.house__unit--other { background: var(--oserp-surface-soft); }
.house__unit--none { background: var(--oserp-surface-soft); border-style: dashed; }
.house__unit--sel { background: var(--oserp-primary); border-color: var(--oserp-primary); color: var(--oserp-on-primary, #fff); }
.house__unit-name { font-weight: 700; font-size: 1rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.house__unit-who { font-size: 0.875rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.house__extras { flex: 0 0 auto; display: flex; flex-direction: column; gap: var(--oserp-gap-xs); max-width: 220px; }
.house__unit--extra { min-height: 48px; flex: 0 0 auto; }

.house--compact { gap: var(--oserp-gap-sm); }
.house--compact .house__body { max-width: 220px; }
.house--compact .house__roof { height: 34px; }
.house--compact .house__unit { min-height: 22px; padding: 0; }
@media (max-width: 600px) { .house:not(.house--compact) { flex-direction: column; align-items: stretch; } .house:not(.house--compact) .house__extras { max-width: none; flex-direction: row; flex-wrap: wrap; } .house:not(.house--compact) .house__unit--extra { flex: 1 1 140px; } .house__floor-label { display: none; } }
.house--compact .house__extras { max-width: 34px; }
.house--compact .house__unit--extra { min-height: 16px; width: 30px; }
</style>
