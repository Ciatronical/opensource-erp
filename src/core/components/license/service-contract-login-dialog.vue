<!-- src/core/components/license/service-contract-login-dialog.vue -->
<!--
    Hinweis nach dem Anmelden: „Für diese Funktionen ist ein Servicevertrag
    nötig" — für jede eingeschaltete Funktion des Servicevertrags, deren
    Testzeitraum vorbei ist und für die kein gültiger Lizenzschlüssel
    eingetragen ist (Stand: serviceLicense.store.js).

    Erscheint einmal je Anmeldung und, wer angemeldet bleibt, einmal am Tag.
    Die Funktionen laufen weiter. Einmal in App.vue eingebunden.
-->
<template>
    <v-dialog v-model="open" max-width="600">
        <v-card>
            <v-card-title class="scl__title">
                <v-icon color="warning" class="mr-2">mdi-handshake-outline</v-icon>
                {{ t('ServiceLicense.title') }}
            </v-card-title>
            <v-card-text>
                <p class="scl__lead">{{ features.length === 1 ? t('ServiceLicense.requiredFor', { feature: features[0] }) : t('ServiceLicense.requiredList') }}</p>
                <ul v-if="features.length > 1" class="scl__list">
                    <li v-for="name in features" :key="name">{{ name }}</li>
                </ul>
                <p class="scl__muted">{{ t('ServiceLicense.runsOn') }}</p>
            </v-card-text>
            <v-card-actions class="scl__actions">
                <v-btn variant="text" @click="enterKey">{{ t('ServiceLicense.enterKey') }}</v-btn>
                <v-spacer />
                <v-btn variant="text" @click="open = false">{{ t('ServiceLicense.later') }}</v-btn>
                <v-btn
                    v-if="license.shopUrl"
                    :href="license.shopUrl"
                    target="_blank"
                    rel="noopener"
                    color="primary"
                    variant="flat"
                    append-icon="mdi-open-in-new"
                    @click="open = false"
                >
                    {{ t('ServiceLicense.buy') }}
                </v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { ref, computed, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import { oserpStore } from '@/core/stores/oserp.store.js'
import { serviceLicenseStore } from '@/core/stores/serviceLicense.store.js'

const { t } = useI18n()
const route = useRoute()
const router = useRouter()
const oserp = oserpStore()
const license = serviceLicenseStore()

const open = ref(false)
const shown = ref([])
const features = computed(() => shown.value.map(name => t('ServiceLicense.feature.' + name)))

function today() {
    const d = new Date()
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
}

/** Schon gezeigt? Gemerkt wird je Benutzer und Firma: diese Anmeldung und dieser Tag */
function seenKey() {
    return `oserp_service_notice_${oserp.session.user}_${oserp.session.client}`
}
function currentMark() {
    let loginTs = ''
    try { loginTs = localStorage.getItem(`oserp_infobar_login_ts_${oserp.session.user}_${oserp.session.client}`) || '' } catch (e) { /* ohne Speicher: nur der Tag zählt */ }
    return `${loginTs}|${today()}`
}

let checking = false
async function check() {
    // angemeldet und nicht mehr auf der Anmeldeseite (dort läuft ggf. noch das Datenbank-Update)
    if (checking || open.value || !oserp.session.logged_in_employee?.id || !route.name || route.name === 'login') return
    const mark = currentMark()
    try { if (localStorage.getItem(seenKey()) === mark) return } catch (e) { /* dann eben jedes Mal */ }
    checking = true
    try {
        await license.load()
        if (!license.unlicensed.length) return
        shown.value = [...license.unlicensed]
        try { localStorage.setItem(seenKey(), mark) } catch (e) { /* privater Modus */ }
        open.value = true
    } catch (e) {
        // der Hinweis ist Beiwerk: ohne Antwort des Servers kommt er eben später
    } finally {
        checking = false
    }
}

function enterKey() {
    open.value = false
    router.push({ name: 'client-defaults', query: { tab: 'features' } })
}

watch(() => [oserp.session.logged_in_employee?.id, oserp.session.client, route.name], check, { immediate: true })
</script>

<style scoped>
.scl__title { display: flex; align-items: center; padding: var(--oserp-gap-lg) var(--oserp-gap-xl) 0; }
.scl__lead { margin-bottom: var(--oserp-gap-sm); font-weight: 600; }
.scl__list { margin: 0 0 var(--oserp-gap) var(--oserp-gap-xl); }
.scl__muted { margin: 0; color: var(--oserp-text-muted); }
.scl__actions { padding: var(--oserp-gap-sm) var(--oserp-gap-lg) var(--oserp-gap-lg); flex-wrap: wrap; }
</style>
