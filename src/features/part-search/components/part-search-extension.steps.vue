<!-- src/features/part-search/components/part-search-extension.steps.vue -->
<!--
    Anleitung, wie die Browser-Erweiterung der Teilesuche in diesem Browser
    geladen wird, samt Knopf zum Herunterladen. Je Browser eigene Schritte
    (Firefox lädt die Datei, Chrome und Edge einen entpackten Ordner).

    Genutzt beim Einrichten einer Quelle und in der Suche im Auftrag, wenn eine
    Quelle im eigenen Browser abgefragt wird und die Erweiterung dort fehlt.
-->
<template>
    <div class="ps-steps">
        <!-- Firefox mit signierter Fassung: ein echter Link, denn Firefox startet die Installation nur bei einem Klick auf einen Link -->
        <template v-if="installable">
            <p class="ps-steps__text">{{ t(updateAvailable ? 'PartSearch.other.signed.updateText' : 'PartSearch.other.signed.installText') }}</p>
            <v-btn
                :href="signedExtension.url" size="small" variant="tonal"
                :prepend-icon="updateAvailable ? 'mdi-update' : 'mdi-puzzle-plus'"
                :title="t(updateAvailable ? 'PartSearch.other.signed.update' : 'PartSearch.other.signed.install')"
                :aria-label="t(updateAvailable ? 'PartSearch.other.signed.update' : 'PartSearch.other.signed.install')"
            >{{ t(updateAvailable ? 'PartSearch.other.signed.update' : 'PartSearch.other.signed.install') }}</v-btn>
        </template>
        <template v-else-if="fileOnly">
            <p class="ps-steps__text">{{ t('PartSearch.other.signed.fileText') }}</p>
            <v-btn
                :href="signedExtension.url" download="oserp-teilesuche.xpi" size="small" variant="tonal"
                prepend-icon="mdi-download"
                :title="t('PartSearch.other.signed.file')" :aria-label="t('PartSearch.other.signed.file')"
            >{{ t('PartSearch.other.signed.file') }}</v-btn>
        </template>
        <template v-else>
            <ol>
                <li>{{ t(`PartSearch.other.${extensionBrowser}.install1`) }}</li>
                <li>
                    {{ t(`PartSearch.other.${extensionBrowser}.install2`) }} <code>{{ extensionPage }}</code>
                    <v-btn
                        icon="mdi-content-copy" size="x-small" variant="text"
                        :title="t('HelpPanel.copy')" :aria-label="t('HelpPanel.copy')" @click="copyPage"
                    />
                </li>
                <li>{{ t(`PartSearch.other.${extensionBrowser}.install3`) }}</li>
            </ol>
            <v-btn size="small" variant="tonal" prepend-icon="mdi-download" :title="t('PartSearch.other.download')" :aria-label="t('PartSearch.other.download')" @click="load">{{ t('PartSearch.other.download') }}</v-btn>
            <p v-if="extensionBrowser === 'firefox'" class="ps-steps__note">
                {{ t(signedExtension.pending ? 'PartSearch.other.signed.pending' : 'PartSearch.other.signed.temporary') }}
            </p>
        </template>
    </div>
</template>

<script setup>
import { computed, onMounted } from 'vue'
import { useI18n } from 'vue-i18n'
import * as toasts from '@/core/utils/toasts.js'
import {
    downloadExtension, partSearchErrorText, extension, extensionBrowser, extensionPage, loadSignedExtension, signedExtension, versionOlder, watchExtension,
} from '../composables/usePartSearch.js'

const { t } = useI18n()

const isSigned = computed(() => extensionBrowser === 'firefox' && signedExtension.signed && !!signedExtension.url)
/** Firefox installiert nur von https-Seiten per Klick (extensions.install.requireSecureOrigin) */
const installable = computed(() => isSigned.value && window.location.protocol === 'https:')
const fileOnly = computed(() => isSigned.value && window.location.protocol !== 'https:')
/** Die geladene Erweiterung ist älter als die signierte (ohne Angabe der Version war sie sehr alt) */
const updateAvailable = computed(() => extension.ready && (!extension.version || versionOlder(extension.version, signedExtension.version)))

onMounted(() => {
    watchExtension()
    loadSignedExtension().catch(() => { /* ohne Angabe bleibt die bisherige Anleitung */ })
})

async function load() {
    try { await downloadExtension() } catch (error) { toasts.error(partSearchErrorText(error, t)) }
}

/** Die Adresse lässt sich nicht anklicken: Browser öffnen ihre eigenen Seiten nicht aus einer Webseite heraus */
async function copyPage() {
    try {
        await navigator.clipboard.writeText(extensionPage)
        toasts.success(t('HelpPanel.copied'))
    } catch { /* ohne HTTPS gibt es keine Zwischenablage; die Adresse steht daneben */ }
}
</script>

<style scoped>
.ps-steps ol {
    margin: 0 0 var(--oserp-gap-sm);
    padding-left: var(--oserp-gap-xl);
}
.ps-steps__text {
    margin: 0 0 var(--oserp-gap-sm);
}
.ps-steps__note {
    margin: var(--oserp-gap-sm) 0 0;
    color: var(--oserp-text-muted);
}
</style>
