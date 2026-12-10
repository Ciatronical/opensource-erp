<!-- src/features/immo/components/documents/immo-letter-text.vue -->
<!--
    Text eines Schreibens als Vorschau. Der Server liefert HTML mit Platzhaltern <%name%>; hier wird nur Text
    angezeigt (kein v-html). Platzhalter ohne Wert stehen rot markiert im Text – das Schreiben ist dann nicht versendbar.

    Props: html (Text vom Server), subject (Betreff, optional)
-->
<template>
    <article class="immo-lt">
        <h4 v-if="subject" class="immo-lt__subject">
            <template v-for="(part, j) in subject_parts" :key="j">
                <mark v-if="part.placeholder" class="immo-lt__ph">{{ label_of(part.placeholder) }}</mark>
                <template v-else>{{ part.text }}</template>
            </template>
        </h4>
        <p v-for="(par, i) in paragraphs" :key="i" class="immo-lt__par">
            <template v-for="(part, j) in par" :key="j">
                <mark v-if="part.placeholder" class="immo-lt__ph" :title="t('immo.documents.letter.unresolved_hint')">{{ label_of(part.placeholder) }}</mark>
                <template v-else>{{ part.text }}</template>
            </template>
        </p>
    </article>
</template>

<script setup>
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'
import { letterParagraphs } from './documents.lib.js'

const props = defineProps({ html: { type: String, default: '' }, subject: { type: String, default: '' }, labels: { type: Object, default: () => ({}) } })
const { t } = useI18n()
const paragraphs = computed(() => letterParagraphs(props.html))
const subject_parts = computed(() => letterParagraphs(props.subject)[0] || [])
const label_of = (code) => `[${props.labels[code] || code}]`
</script>

<style scoped>
.immo-lt { padding: var(--oserp-gap); background: var(--oserp-paper); color: var(--oserp-paper-ink); border: 1px solid var(--oserp-border); border-radius: var(--oserp-radius-sm); overflow-wrap: anywhere; }
.immo-lt__subject { margin: 0 0 var(--oserp-gap); font-size: 1em; font-weight: 700; }
.immo-lt__par { margin: 0 0 var(--oserp-gap-sm); white-space: pre-line; }
.immo-lt__ph { background: transparent; color: rgb(var(--v-theme-error)); border-bottom: 2px solid rgb(var(--v-theme-error)); font-weight: 600; }
</style>
