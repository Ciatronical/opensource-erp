<!-- src/core/views/config/client-defaults.view.vue -->
<!--
    Firmenkonfiguration: links die Seiten nach Gruppen, rechts die
    Einstellungen der gewählten Seite. Aufbau und Zuordnung stehen in
    configCatalog.js, gezeichnet werden die Abschnitte von
    components/config-sections.vue.

    Gespeichert wird von selbst: Schalter und Auswahlen sofort, Textfelder beim
    Verlassen oder mit Enter. Die offene Seite steht in der Adresse (?tab=),
    damit Zurück und Lesezeichen funktionieren; ?focus= nennt ein Feld, ?panel=
    einen Abschnitt.
-->
<template>
    <div>
        <navbar-view :title="t('clientConfiguration')" :show-back-button="true" />

        <div class="config">
            <!-- Seitenleiste -->
            <aside class="config__nav">
                <v-text-field
                    ref="searchField"
                    v-model="query"
                    :placeholder="t('searchSettings')"
                    :aria-label="t('searchSettings')"
                    prepend-inner-icon="mdi-magnify"
                    variant="outlined"
                    density="compact"
                    clearable
                    hide-details
                    @keydown.enter="results.length && openResult(results[0])"
                    @keydown.esc="query = ''"
                >
                    <template #append-inner>
                        <kbd v-if="!query" class="config__kbd">{{ t('ConfigView.searchShortcut') }}</kbd>
                    </template>
                </v-text-field>

                <!-- Schmale Geräte: Auswahlfeld statt Liste -->
                <v-select
                    :model-value="page"
                    :items="mobileItems"
                    :aria-label="t('selectSection')"
                    variant="outlined"
                    density="compact"
                    hide-details
                    class="config__mobile"
                    @update:model-value="value => open({ page: value })"
                />

                <v-list v-model:opened="openedGroups" open-strategy="single" nav density="compact" class="config__list">
                    <v-list-item
                        prepend-icon="mdi-view-grid-outline"
                        :title="t('overview')"
                        :active="page === 'overview' && !isSearching"
                        color="primary"
                        @click="open({ page: 'overview' })"
                    />
                    <v-list-group v-for="group in groups" :key="group.key" :value="group.key">
                        <template #activator="{ props: activator }">
                            <v-list-item v-bind="activator" :prepend-icon="group.icon" :title="group.title" class="config__group" />
                        </template>
                        <v-list-item
                            v-for="item in group.pages"
                            :key="item.value"
                            :title="item.title"
                            :active="page === item.value && !isSearching"
                            color="primary"
                            class="config__page"
                            @click="open({ page: item.value })"
                        />
                    </v-list-group>
                </v-list>
            </aside>

            <!-- Inhalt -->
            <main class="config__main" :class="{ 'config__main--wide': current?.wide && !isSearching }">
                <div class="config__head">
                    <div class="config__head-text">
                        <div v-if="current && !isSearching" class="config__crumb">{{ current.group }}</div>
                        <h1 class="config__title">{{ headTitle }}</h1>
                        <p v-if="headText" class="config__desc">{{ headText }}</p>
                    </div>
                    <div class="config__status" role="status">
                        <template v-if="saving">
                            <v-progress-circular indeterminate size="16" width="2" color="primary" />
                            {{ t('savingChanges') }}
                        </template>
                        <template v-else-if="saveFailed">
                            <v-icon size="small" color="error">mdi-alert-circle-outline</v-icon>
                            {{ t('ConfigView.saveFailed') }}
                            <v-btn size="small" variant="text" color="primary" @click="saveConfig">{{ t('ConfigView.retry') }}</v-btn>
                        </template>
                        <template v-else-if="saved">
                            <v-icon size="small" color="success">mdi-check-circle-outline</v-icon>
                            {{ t('ConfigView.saved') }}
                        </template>
                        <template v-else>{{ t('ConfigView.autosave') }}</template>
                    </div>
                    <!-- Sprungmarken: bei langen Seiten immer griffbereit -->
                    <nav v-if="!isSearching && currentSections.length > 2" class="config__jumps">
                        <v-chip
                            v-for="section in currentSections"
                            :key="section.name"
                            size="small"
                            variant="tonal"
                            @click="jump({ section: section.name })"
                        >
                            {{ t(section.label) }}
                        </v-chip>
                    </nav>
                </div>

                <v-skeleton-loader v-if="!loaded" type="article, article" />

                <!-- Suche -->
                <template v-else-if="isSearching">
                    <section-card v-if="results.length" plain>
                        <v-list lines="two" class="config__results">
                            <v-list-item
                                v-for="result in results"
                                :key="result.id"
                                :prepend-icon="result.icon"
                                :title="result.title"
                                :subtitle="result.path"
                                @click="openResult(result)"
                            />
                        </v-list>
                    </section-card>
                    <div v-else class="config__empty">
                        <v-icon size="40">mdi-magnify-close</v-icon>
                        <p>{{ t('ConfigView.noResults', { query: query.trim() }) }}</p>
                        <v-btn variant="tonal" @click="query = ''">{{ t('ConfigView.clearSearch') }}</v-btn>
                    </div>
                </template>

                <overview-tab v-else-if="page === 'overview'" :groups="groups" @select="value => open({ page: value })" />

                <div v-else :key="page" class="config__body" @focusin="onFocusIn" @focusout="onFocusOut" @keydown.enter="onEnter">
                    <component :is="current.component" v-if="current.component" v-bind="componentProps" />
                    <config-sections
                        v-if="current.sections.length"
                        :sections="current.sections"
                        :defaults="defaults"
                        :crm-defaults="crmDefaults"
                        :secrets="crmSecrets"
                        :context="context"
                    />
                </div>
            </main>
        </div>

        <!-- Langfassung der Hilfe (Fragezeichen neben der Bezeichnung) -->
        <help-panel />

        <!-- Erweiterung umschalten: Rückfrage -->
        <v-dialog v-model="showExtensionChangeDialog" max-width="500" persistent>
            <v-card prepend-icon="mdi-puzzle-outline" :title="t('extensionChange.confirm_title')">
                <v-card-text>
                    <p>
                        {{ pendingExtensions.length
                            ? t('extensionChange.confirm_text', { extensions: pendingExtensions.join(', ') })
                            : t('extensionChange.confirm_text_none') }}
                    </p>
                    <p class="config__muted">{{ t('extensionChange.data_hint') }}</p>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn :disabled="extensionUpdateLoading" @click="cancelExtensionChange">{{ t('cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="extensionUpdateLoading" @click="applyExtensionChange">
                        {{ t('extensionChange.confirm_button') }}
                    </v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <!-- Feature-Dienst Ein/Aus-Dialog -->
        <v-dialog v-model="showFeatureServiceDialog" max-width="580" persistent>
            <v-card>
                <v-card-title class="d-flex align-center ga-2">
                    <v-icon :color="pendingFeatureService?.enabled ? 'success' : 'error'">{{ pendingFeatureService?.enabled ? 'mdi-power-plug' : 'mdi-power-plug-off' }}</v-icon>
                    {{ pendingFeatureService?.enabled
                        ? t('featureService.enable_title', { name: featureServiceLabel })
                        : t('featureService.disable_title', { name: featureServiceLabel }) }}
                </v-card-title>
                <v-card-text class="pa-4">
                    <!-- Normaler Bestätigungstext (kein Fehler) -->
                    <template v-if="!featureServiceErrorDetail">
                        <p v-if="pendingFeatureService?.enabled">
                            {{ t('featureService.enable_text', { name: featureServiceLabel, services: featureServiceNames }) }}
                        </p>
                        <p v-else>
                            {{ t('featureService.disable_text', { name: featureServiceLabel, services: featureServiceNames }) }}
                        </p>
                    </template>

                    <!-- Fehlerbereich -->
                    <template v-if="featureServiceErrorDetail">
                        <v-alert type="error" variant="tonal" density="compact" class="mb-3">
                            <div class="font-weight-medium mb-1">{{ t('featureService.stop_failed') }}</div>
                            <div class="config__muted">{{ featureServiceErrorDetail.message }}</div>
                        </v-alert>

                        <!-- systemctl-Output -->
                        <div v-if="featureServiceErrorDetail.output" class="mb-3">
                            <div class="config__muted">{{ t('featureService.systemctl_output') }}</div>
                            <pre class="feature-error-pre">{{ featureServiceErrorDetail.output }}</pre>
                        </div>

                        <!-- Manuelle Befehle -->
                        <div v-if="featureServiceErrorDetail.manualCommands?.length">
                            <div class="config__muted">{{ t('featureService.manual_fix') }}</div>
                            <div v-for="cmd in featureServiceErrorDetail.manualCommands" :key="cmd"
                                class="d-flex align-center ga-2 mb-1">
                                <code class="feature-cmd-code flex-grow-1">{{ cmd }}</code>
                                <v-btn
                                    size="x-small"
                                    variant="tonal"
                                    :color="copiedCmd === cmd ? 'success' : 'default'"
                                    :prepend-icon="copiedCmd === cmd ? 'mdi-check' : 'mdi-content-copy'"
                                    @click="copyCmd(cmd)"
                                >
                                    {{ copiedCmd === cmd ? t('ConfigView.copied') : t('ConfigView.copy') }}
                                </v-btn>
                            </div>
                        </div>
                    </template>
                </v-card-text>
                <v-card-actions>
                    <v-btn @click="cancelFeatureService">{{ t('cancel') }}</v-btn>
                    <v-spacer />
                    <v-btn
                        v-if="!featureServiceErrorDetail"
                        :color="pendingFeatureService?.enabled ? 'success' : 'error'"
                        variant="flat"
                        :loading="featureServiceLoading"
                        @click="applyFeatureService"
                    >
                        <v-icon start>mdi-check</v-icon>
                        {{ pendingFeatureService?.enabled ? t('featureService.confirm_enable') : t('featureService.confirm_disable') }}
                    </v-btn>
                    <v-btn
                        v-else
                        color="primary"
                        variant="flat"
                        @click="retryFeatureService"
                        :loading="featureServiceLoading"
                    >
                        <v-icon start>mdi-refresh</v-icon>
                        {{ t('featureService.retry') }}
                    </v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { ref, computed, watch, onMounted, onUnmounted, nextTick, provide } from 'vue';
import { useI18n } from 'vue-i18n';
import { useRoute, useRouter } from 'vue-router';
import { oserpStore } from '@/core/stores/oserp.store.js';
import axios from 'axios';
import NavbarView from '@/core/components/navbar/navbar.view.vue';
import HelpPanel from '@/core/components/layout/help-panel.vue';
import SectionCard from '@/core/components/layout/section-card.vue';
import { useHelpPanel } from '@/core/composables/useHelpPanel.js';
import OverviewTab from './tabs/overview.tab.vue';
import ConfigSections from './components/config-sections.vue';
import configGroups, { keptFields, resolveTarget } from './configCatalog.js';
import { isOn, isVisible } from './configSections.js';
import * as toasts from '@/core/utils/toasts.js';

const { t } = useI18n();
const route = useRoute();
const router = useRouter();
const store = oserpStore();
const { schliessen: closeHelp } = useHelpPanel();

// Axios Instanz mit Session-Handling
const api = axios.create({
    baseURL: '/api',
    withCredentials: true,
    headers: {
        'Content-Type': 'application/json'
    }
});

const defaults = ref({});
const crmDefaults = ref({});

/**
 * Welche Geheimnisse hinterlegt sind: Schlüssel -> true/false
 *
 * Ihre Werte liefert das Backend nicht aus. Die Oberfläche muss aber
 * unterscheiden können zwischen "hinterlegt, leer lassen zum Behalten" und
 * "noch nichts gesetzt". Welche Felder Geheimnisse sind, entscheidet das
 * Backend — hier steht keine Liste davon.
 */
const crmSecrets = ref({});

const loaded = ref(false);
const saving = ref(false);
const saved = ref(false);
const saveFailed = ref(false);

// Erweiterungen (Module wie LxCars) — Katalog kommt aus getExtensions
const availableExtensions = ref([]);
// Laufende wiederkehrende Abrechnungen — Hinweis beim Abschalten
const recurringActive = ref(0);
const showExtensionChangeDialog = ref(false);
const extensionUpdateLoading = ref(false);
const pendingExtensions = ref([]);
let saveTimeout = null;
let initialLoaded = false;

// Stand der Datenbank: Ein Feld gilt als geleert, wenn hier noch ein Wert steht
let storedDefaults = {};
let storedCrmDefaults = {};
let textInputFocused = false;
let hasPendingChanges = false;

/** Zusatzangaben für Felder und Bausteine (config-sections.vue) */
const context = computed(() => ({
    recurringActive: recurringActive.value,
    extensions: availableExtensions.value,
    toggleExtension: onToggleExtension,
}));

// ── Seiten und Navigation ─────────────────────────────────────────────

const page = ref('overview');
const openPanel = ref('');
const openedGroups = ref([]);
const query = ref('');
const searchField = ref(null);

/** Gruppen mit den Seiten, die es bei dieser Firma gibt, übersetzt */
const groups = computed(() => configGroups.map((group) => {
    const title = t(`ConfigView.groups.${group.key}`);
    return {
        key: group.key,
        icon: group.icon,
        title,
        pages: group.pages
            .filter(p => !p.showIf || p.showIf(store))
            .map(p => ({ ...p, group: title, title: t(`ConfigView.pages.${p.value}.title`), desc: t(`ConfigView.pages.${p.value}.desc`) })),
    };
}));

const pages = computed(() => groups.value.flatMap(group => group.pages));
const current = computed(() => pages.value.find(p => p.value === page.value));
const currentSections = computed(() => (current.value?.sections || []).filter(sectionVisible));

const mobileItems = computed(() => [
    { value: 'overview', title: t('overview') },
    ...groups.value.flatMap(group => [{ type: 'subheader', title: group.title }, ...group.pages.map(p => ({ value: p.value, title: p.title }))]),
]);

const valuesOf = entry => entry.table === 'defaults' ? defaults.value : crmDefaults.value;
const sectionVisible = entry => isVisible(entry, valuesOf(entry), store, context.value);

const componentProps = computed(() => {
    const available = { defaults: defaults.value, crmDefaults: crmDefaults.value, openPanel: openPanel.value };
    return Object.fromEntries((current.value?.props || []).map(name => [name, available[name]]));
});

const isSearching = computed(() => !!(query.value || '').trim());
const headTitle = computed(() => isSearching.value
    ? t('searchResults')
    : current.value?.title || t('clientConfiguration'));
const headText = computed(() => isSearching.value
    ? t('ConfigView.resultCount', { count: results.value.length })
    : current.value ? current.value.desc : t('overviewIntro'));

/** Öffnet eine Seite, wahlweise an einem Abschnitt oder Feld */
async function open({ page: value, section = '', field = '' }) {
    query.value = '';
    const target = {};
    if (value !== 'overview') target.tab = value;
    if (field) target.focus = field;
    else if (section) target.panel = section;

    const same = ['tab', 'focus', 'panel'].every(key => (route.query[key] || '') === (target[key] || ''));
    // Derselbe Link noch einmal: die Adresse ändert sich nicht, gesprungen wird trotzdem
    if (same) applyQuery();
    else await router.push({ query: target });
}

/** Stellt die Ansicht nach der Adresse ein — auch bei Zurück und Links von außen */
function applyQuery() {
    const target = resolveTarget(route.query);
    const changed = page.value !== target.page;
    page.value = pages.value.some(p => p.value === target.page) ? target.page : 'overview';
    openedGroups.value = configGroups.filter(g => g.pages.some(p => p.value === page.value)).map(g => g.key);
    if (changed) {
        closeHelp();
        window.scrollTo({ top: 0 });
    }
    // Erst leeren, damit die Ansicht auch beim selben Bereich erneut hinspringt
    openPanel.value = '';
    if (target.section || target.field) {
        nextTick(() => { openPanel.value = target.section; });
        jump(target);
    }
}

watch(() => route.query, () => {
    if (route.name === 'client-defaults' && loaded.value) applyQuery();
});

/**
 * Springt zu einem Feld (data-field-name) oder Abschnitt (data-panel) und hebt
 * es kurz hervor. Bausteine laden nach — darum einige Anläufe. Ein gerade
 * ausgeblendetes Feld führt zu seinem Abschnitt.
 */
let jumpTimer = null;
function jump({ section = '', field = '' }, tries = 0) {
    clearTimeout(jumpTimer);
    jumpTimer = setTimeout(() => {
        const fieldElement = field && document.querySelector(`[data-field-name="${CSS.escape(field)}"]`);
        const element = fieldElement || ((!field || tries > 10) && section && document.querySelector(`[data-panel="${CSS.escape(section)}"]`));
        if (!element) {
            if (tries < 20) jump({ section, field }, tries + 1);
            return;
        }
        element.scrollIntoView({ behavior: 'smooth', block: fieldElement ? 'center' : 'start' });
        if (!fieldElement) return;
        element.classList.add('is-focused');
        setTimeout(() => element.classList.remove('is-focused'), 2500);
        element.querySelector('.v-field__input input, .v-field__input textarea, textarea.v-field__input, input.v-field__input')?.focus({ preventScroll: true });
    }, tries ? 150 : 50);
}

// ── Suche ─────────────────────────────────────────────────────────────

/**
 * Alles Auffindbare: Seiten, Abschnitte und einzelne Felder mit Bezeichnung,
 * Hilfetext und Schlagwörtern. Ausgeblendete Felder und Abschnitte fehlen.
 */
const searchIndex = computed(() => pages.value.flatMap((p) => {
    const path = `${p.group} › ${p.title}`;
    const entries = [{ id: p.value, page: p.value, icon: p.icon, title: p.title, path: p.desc, help: p.desc, keywords: p.keywords || [] }];
    for (const panel of p.panels || []) {
        entries.push({ id: `${p.value}/${panel.name}`, page: p.value, section: panel.name, icon: p.icon, title: t(panel.titleKey), path, help: '', keywords: panel.keywords || [] });
    }
    for (const section of [...p.sections, ...(p.searchSections || [])].filter(sectionVisible)) {
        const title = t(section.label);
        entries.push({ id: `${p.value}/${section.name}`, page: p.value, section: section.name, icon: section.icon || p.icon, title, path, help: section.help ? t(section.help) : '', keywords: section.keywords || [] });
        for (const field of section.fields) {
            if (!field.label || ['info', 'component'].includes(field.type) || !sectionVisible(field)) continue;
            entries.push({
                id: `${p.value}#${field.name}`, page: p.value, section: section.name, field: field.name, icon: field.icon || section.icon || p.icon,
                title: t(field.label), path: `${path} › ${title}`, help: field.tooltip ? t(field.tooltip) : '', keywords: field.keywords || [],
            });
        }
    }
    return entries;
}));

/** Zum Vergleichen: klein und ohne Bindestriche — „Email" findet „E-Mail", „ustid" findet „USt-ID" */
const compact = text => String(text || '').toLowerCase().replace(/[-‐‑–]/g, '');

/** Suchindex mit den vorbereiteten Vergleichstexten */
const searchEntries = computed(() => searchIndex.value.map((entry) => {
    const title = entry.title.toLowerCase();
    return {
        entry,
        title,
        compactTitle: compact(title),
        // Wortanfänge: an Bindestrichen getrennt („Mail" in „E-Mail-Adresse") und zusammengeschrieben („Email")
        words: [...title.split(/[\s\-/().:„“"]+/), ...compact(title).split(/[\s/().:„“"]+/)],
        keywords: entry.keywords.map(compact),
        rest: compact(`${entry.help} ${entry.path}`),
    };
}));

/**
 * Rang je Suchwort: Titel beginnt damit, ein Wort im Titel beginnt damit, dann
 * Schlagwort, Titel enthält es, dann Hilfetext und Pfad. Alle Wörter müssen
 * vorkommen, das am schlechtesten getroffene bestimmt die Reihenfolge.
 * Bindestriche zählen nicht: „Email" und „E-Mail" finden dasselbe.
 */
const results = computed(() => {
    const terms = (query.value || '').toLowerCase().split(/\s+/)
        .map(term => ({ raw: term, compact: compact(term) }))
        .filter(term => term.compact);
    if (!terms.length) return [];
    const rankTerm = (item, term) => {
        if (item.title.startsWith(term.raw) || item.compactTitle.startsWith(term.compact)) return 0;
        if (item.words.some(word => word.startsWith(term.raw) || word.startsWith(term.compact))) return 1;
        if (item.keywords.some(keyword => keyword.includes(term.compact))) return 2;
        if (item.compactTitle.includes(term.compact)) return 3;
        return item.rest.includes(term.compact) ? 4 : -1;
    };
    const rank = (item) => {
        const ranks = terms.map(term => rankTerm(item, term));
        return ranks.includes(-1) ? -1 : Math.max(...ranks);
    };
    return searchEntries.value
        .map(item => ({ ...item.entry, score: rank(item) }))
        .filter(entry => entry.score >= 0)
        .sort((a, b) => a.score - b.score)
        .slice(0, 60);
});

function openResult(result) {
    open(result);
}

function onGlobalKeydown(e) {
    // Strg+K / Cmd+K setzt den Cursor in die Suche
    if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') {
        e.preventDefault();
        searchField.value?.focus();
    }
}

// ── Speichern ─────────────────────────────────────────────────────────

/**
 * Prüft ob ein DOM-Element ein Texteingabefeld ist
 */
function isTextInput(el) {
    if (!el) return false;
    const tag = el.tagName?.toLowerCase();
    if (tag === 'textarea') return true;
    if (tag === 'input') {
        // Ein v-select rendert ein schreibgeschütztes Eingabefeld: Auswahl speichert sofort
        if (el.readOnly) return false;
        const type = (el.type || 'text').toLowerCase();
        return ['text', 'number', 'password', 'email', 'url', 'search', 'tel', 'date'].includes(type);
    }
    return false;
}

function onFocusIn(event) {
    if (isTextInput(event.target)) {
        textInputFocused = true;
    }
}

function onFocusOut(event) {
    if (!isTextInput(event.target)) return;
    textInputFocused = false;
    flushPending();
}

/** Enter in einem einzeiligen Feld speichert, ohne dass man es verlassen muss */
function onEnter(event) {
    if (event.target.tagName === 'INPUT') flushPending();
}

function flushPending() {
    if (!hasPendingChanges) return;
    hasPendingChanges = false;
    triggerSave();
}

// Feature-Dienst-Toggle (ANPR / NVR)
const showFeatureServiceDialog = ref(false);
const featureServiceLoading = ref(false);
const featureServiceErrorDetail = ref(null); // { message, output, manualCommands }
const pendingFeatureService = ref(null); // { feature: 'anpr'|'nvr', enabled: bool }
const copiedCmd = ref('');
let previousFeatureAnpr = undefined;
let previousFeatureNvr = undefined;

const featureServiceMeta = {
    anpr: { label: 'ANPR', services: 'anpr.service' },
    nvr:  { label: 'NVR',  services: 'go2rtc.service, camera-monitor.service' },
};
const featureServiceLabel = computed(() => featureServiceMeta[pendingFeatureService.value?.feature]?.label ?? '');
const featureServiceNames = computed(() => featureServiceMeta[pendingFeatureService.value?.feature]?.services ?? '');

/**
 * Wird vom Deep Watcher aufgerufen.
 * Speichert sofort bei Schaltern und Auswahlen,
 * wartet bei Textfeldern bis der Fokus verloren geht.
 */
function onDataChange() {
    if (!initialLoaded || normalisierung) return;

    // ANPR und NVR starten bzw. stoppen Dienste: erst nachfragen
    const services = { anpr: [previousFeatureAnpr, crmDefaults.value.feature_anpr], nvr: [previousFeatureNvr, crmDefaults.value.feature_nvr] };
    for (const [feature, [before, now]] of Object.entries(services)) {
        if (before === undefined || isOn(before) === isOn(now)) continue;
        pendingFeatureService.value = { feature, enabled: isOn(now) };
        featureServiceErrorDetail.value = null;
        showFeatureServiceDialog.value = true;
        return;
    }

    if (textInputFocused) {
        hasPendingChanges = true;
        return;
    }
    triggerSave();
}

function triggerSave() {
    if (saveTimeout) clearTimeout(saveTimeout);
    saveTimeout = setTimeout(() => {
        saveConfig();
    }, 500);
}

/**
 * Führt fn aus, ohne dass der Deep Watcher daraus eine Nutzeränderung macht.
 *
 * Für Bausteine, die beim Öffnen einen Standardwert anzeigen, der nicht
 * gespeichert werden soll (scan-inbox-status). Über provide erreichbar, weil
 * die Bausteine asynchron nachgeladen werden.
 */
let normalisierung = false;

function ohneSpeichern(fn) {
    normalisierung = true;
    try {
        fn();
    } finally {
        // Deep Watcher laufen mit flush 'pre', also vor dem nächsten Rendern.
        nextTick(() => { normalisierung = false; });
    }
}

provide('ohneSpeichern', ohneSpeichern);

watch(defaults, onDataChange, { deep: true });
watch(crmDefaults, onDataChange, { deep: true });

/**
 * Lädt die Firmenkonfiguration frisch aus der Datenbank
 *
 * NICHT aus dem Store! Nummernkreise (Fakturanummern etc.) werden im
 * Backend hochgezählt und wären im Store veraltet.
 */
async function loadConfig() {
    let result = {};
    try {
        const response = await api.post('/oserp_config/', { action: 'getDefaults' });
        if (!response.data.success) throw new Error(response.data.text);
        result = response.data.payload?.results || {};
    } catch (error) {
        console.error('getDefaults Fehler:', error);
        toasts.error(t('ConfigView.loadFailed'));
    }
    const crm = result.defaults_oserp || {};

    // Schalter der Zusatzfunktionen in Wahrheitswerte wandeln. Nie gespeichert heißt
    // hier: eingeschaltet.
    for (const key of ['feature_anpr', 'feature_nvr', 'feature_recurring', 'feature_part_search', 'sumup_auto_send', 'ai_external_enabled']) {
        crm[key] = crm[key] === null || crm[key] === undefined || isOn(crm[key]);
    }
    // Nie gespeichert heißt hier: aus. Reverse Charge legt eine Steuerzone an, das
    // SQL-Werkzeug ist nur für Administratoren, Gutmann braucht die Apache-Weiterleitung,
    // der Werkstattplaner ist eine Zusatzfunktion von LxCars.
    for (const key of ['feature_reverse_charge', 'developer_sql_tool_enabled', 'feature_gutmann', 'feature_werkstattplaner']) {
        crm[key] = isOn(crm[key]);
    }
    previousFeatureAnpr = crm.feature_anpr;
    previousFeatureNvr = crm.feature_nvr;

    defaults.value = result.defaults || {};
    crmDefaults.value = crm;
    crmSecrets.value = result.defaults_oserp_secrets || {};
    recurringActive.value = Number(result.recurring_active) || 0;
    storedDefaults = { ...defaults.value };
    storedCrmDefaults = { ...crmDefaults.value };
}

const isBlank = value => value === null || value === undefined || (typeof value === 'string' && ['', 'null'].includes(value.trim()));

/** Spalten bzw. Schlüssel, die der Benutzer seit dem letzten Speichern geleert hat */
function clearedKeys(values, stored) {
    return Object.keys(stored).filter(key => !isBlank(stored[key]) && isBlank(values[key]));
}

/**
 * Setzt geleerte Pflichtfelder und Zugangsdaten auf den gespeicherten Wert zurück
 * und sagt es dem Benutzer — sonst stünde „Gespeichert" neben einem leeren Feld.
 */
function restoreKeptFields() {
    const labels = [];
    ohneSpeichern(() => {
        for (const [values, stored] of [[defaults.value, storedDefaults], [crmDefaults.value, storedCrmDefaults]]) {
            for (const key of clearedKeys(values, stored).filter(key => keptFields.has(key))) {
                values[key] = stored[key];
                labels.push(t(keptFields.get(key).label));
            }
        }
    });
    if (labels.length) toasts.info(t('ConfigView.cannotClear', { fields: labels.join(', ') }));
}

/**
 * Speichert die Firmenkonfiguration
 * Sendet BEIDE Datensets (defaults + crmDefaults) in EINEM Ajax-Call
 */
async function saveConfig() {
    saving.value = true;
    saveFailed.value = false;

    try {
        restoreKeptFields();
        // Abschrift: während der Anfrage kann weiter getippt werden
        const sentDefaults = { ...defaults.value };
        const sentCrmDefaults = { ...crmDefaults.value };
        const cleanedCrmDefaults = cleanData(sentCrmDefaults);
        const response = await api.post('/oserp_config/', {
            action: 'saveDefaults',
            data: cleanData(sentDefaults),
            crmData: cleanedCrmDefaults,
            cleared: clearedKeys(sentDefaults, storedDefaults),
            crmCleared: clearedKeys(sentCrmDefaults, storedCrmDefaults)
        });

        if (!response.data.success) {
            // Backend-Meldung mitgeben — sonst scheitert z. B. Reverse Charge
            // (§ 13b) still und der Schalter wirkt eingeschaltet.
            const detail = typeof response.data?.payload === 'string' ? response.data.payload : '';
            throw new Error(detail);
        }

        storedDefaults = sentDefaults;
        storedCrmDefaults = sentCrmDefaults;

        // Aktualisiere BEIDE im Store. Leere Einstellungen fehlen dort, damit wie in
        // der Datenbank die Vorgaben greifen (getClientDefaultValue).
        if (store.session?.company_config) {
            store.session.company_config.defaults = { ...sentDefaults };
            store.session.company_config.defaults_oserp = Object.fromEntries(
                Object.entries(sentCrmDefaults).filter(([, value]) => !isBlank(value))
            );
        }

        // Ein gerade gespeichertes Geheimnis ist ab jetzt hinterlegt.
        // Ohne das stünde bis zum nächsten Laden der Ansicht weiter
        // "nicht gesetzt" am Feld.
        Object.keys(crmSecrets.value).forEach((key) => {
            const wert = cleanedCrmDefaults[key];
            if (typeof wert === 'string' && wert.trim() !== '') {
                crmSecrets.value[key] = true;
            }
        });

        // Reverse Charge legt die Steuerzone an bzw. blendet sie aus —
        // die Steuerzonen-Liste im Store (Faktura, Kundenmaske) nachladen.
        if (response.data.payload?.reverse_charge) {
            await store.loadCompanyConfig();
        }
        saved.value = true;
    } catch (error) {
        console.error('Firmenkonfiguration speichern fehlgeschlagen:', error);
        saveFailed.value = true;
        toasts.error(error.message ? `${t('saveError')}: ${error.message}` : t('saveError'));
    } finally {
        saving.value = false;
    }
}

/**
 * Lädt den Katalog der verfügbaren Erweiterungen samt Aktivierungszustand
 */
async function loadExtensions() {
    try {
        const response = await api.post('/oserp_config/', { action: 'getExtensions' });
        availableExtensions.value = response.data.success
            ? (response.data.payload?.results || [])
            : [];
    } catch (error) {
        console.error('getExtensions fehlgeschlagen:', error);
        availableExtensions.value = [];
    }
}

/**
 * Ein Schalter im Erweiterungs-Abschnitt wurde umgelegt: Bestätigung einholen,
 * gespeichert wird erst nach Zustimmung. Die Anzeige bleibt bis dahin unverändert.
 */
function onToggleExtension({ name, enabled }) {
    // Schliesst sich mit einer aktiven Erweiterung aus: gar nicht erst nachfragen.
    // Verbindlich prüft saveExtensions im Backend.
    const blocking = availableExtensions.value.find(e => e.name === name)?.blocked_by || [];
    if (enabled && blocking.length) {
        toasts.error(t('extensionChange.conflict'));
        availableExtensions.value = [...availableExtensions.value];
        return;
    }

    const active = availableExtensions.value.filter(e => e.active).map(e => e.name);
    pendingExtensions.value = enabled
        ? [...new Set([...active, name])]
        : active.filter(n => n !== name);
    showExtensionChangeDialog.value = true;
}

/**
 * Bricht die Änderung ab — die Anzeige stellt sich von selbst zurück,
 * da der Schalter nur den Zustand aus dem Katalog spiegelt.
 */
function cancelExtensionChange() {
    showExtensionChangeDialog.value = false;
    pendingExtensions.value = [];
    availableExtensions.value = [...availableExtensions.value];
}

/**
 * Führt die Änderung durch: Erweiterungen speichern, Schema-Update, App-Reload
 */
async function applyExtensionChange() {
    extensionUpdateLoading.value = true;

    try {
        // 1. Aktive Erweiterungen speichern (Tabelle extensions_oserp)
        const saveResponse = await api.post('/oserp_config/', {
            action: 'saveExtensions',
            extensions: pendingExtensions.value
        });

        if (!saveResponse.data.success) {
            // Häufigster Fall: Die Tabelle extensions_oserp fehlt noch, weil auf dieser
            // Installation das Schema-Update nach dem Rollout nicht gelaufen ist.
            const code = saveResponse.data.text;
            toasts.error(code === 'SCHEMA_UPDATE_REQUIRED'
                ? t('extensionChange.schema_update_required')
                : code === 'EXTENSION_CONFLICT'
                    ? t('extensionChange.conflict')
                    : t('extensionChange.save_failed'));
            extensionUpdateLoading.value = false;
            showExtensionChangeDialog.value = false;
            pendingExtensions.value = [];
            return;
        }

        // 2. Schema-Update ausführen (nur Company-DB, Erweiterungen wirken nur dort)
        const updateResponse = await api.post('/update/', {
            action: 'updateSchema',
            dry_run: false,
            auth_db: false,
            company_db: true
        });

        if (!updateResponse.data.success) {
            console.error('Schema-Update fehlgeschlagen:', updateResponse.data);
        }

        // Shop neu eingeschaltet: nach dem Neuladen gleich die Einrichtung
        // Schritt für Schritt (shop.hub.vue öffnet sie mit ?setup=1; ohne
        // eingeschaltete Webseite zuerst die des Kundenportals)
        const vorher = availableExtensions.value.filter(e => e.active).map(e => e.name);
        if (pendingExtensions.value.includes('shop') && !vorher.includes('shop')) {
            sessionStorage.setItem('oserp.setupAfterReload', 'shop');
        }

        // 3. App neu laden — Menü, Routen und Store lesen die Erweiterungen neu ein
        window.location.reload();
    } catch (error) {
        console.error('Erweiterungs-Wechsel Fehler:', error);
        toasts.error(t('extensionChange.save_failed'));
        extensionUpdateLoading.value = false;
        showExtensionChangeDialog.value = false;
        pendingExtensions.value = [];
    }
}

/**
 * Bricht den Feature-Dienst-Toggle ab und stellt den alten Wert wieder her
 */
function cancelFeatureService() {
    if (!pendingFeatureService.value) return;
    const { feature, enabled } = pendingFeatureService.value;
    if (feature === 'anpr') {
        crmDefaults.value.feature_anpr = !enabled;
        previousFeatureAnpr = !enabled;
    } else if (feature === 'nvr') {
        crmDefaults.value.feature_nvr = !enabled;
        previousFeatureNvr = !enabled;
    }
    showFeatureServiceDialog.value = false;
    pendingFeatureService.value = null;
    featureServiceErrorDetail.value = null;
    copiedCmd.value = '';
}

/**
 * Führt den Feature-Dienst-Toggle durch: Config speichern + Dienst stoppen/starten
 */
async function applyFeatureService() {
    if (!pendingFeatureService.value) return;
    const { feature, enabled } = pendingFeatureService.value;
    featureServiceLoading.value = true;
    featureServiceErrorDetail.value = null;

    try {
        await saveConfig();

        const response = await api.post('/camera/', {
            action: 'setFeatureService',
            feature,
            enabled,
        });

        if (response.data.success) {
            if (feature === 'anpr') previousFeatureAnpr = enabled;
            else if (feature === 'nvr') previousFeatureNvr = enabled;
            showFeatureServiceDialog.value = false;
            pendingFeatureService.value = null;
            toasts.success(enabled ? t('featureService.enabled_toast') : t('featureService.disabled_toast'));
        } else {
            const payload = response.data.payload || {};
            const rawOutput = Object.values(payload.results || {})
                .map(r => r.output).filter(Boolean).join('\n').trim();
            featureServiceErrorDetail.value = {
                message:        payload.message || response.data.text || t('featureService.error'),
                output:         rawOutput || null,
                manualCommands: payload.manual_commands || [],
            };
        }
    } catch (error) {
        featureServiceErrorDetail.value = {
            message:        error.message,
            output:         null,
            manualCommands: featureServiceMeta[feature]?.services
                                .split(', ')
                                .map(s => `sudo systemctl ${enabled ? 'start' : 'stop'} ${s}`) ?? [],
        };
    }

    featureServiceLoading.value = false;
}

/**
 * Erneuter Versuch nach Fehler
 */
function retryFeatureService() {
    featureServiceErrorDetail.value = null;
    copiedCmd.value = '';
    applyFeatureService();
}

/**
 * Kopiert einen Befehl in die Zwischenablage
 */
async function copyCmd(cmd) {
    try {
        await navigator.clipboard.writeText(cmd);
        copiedCmd.value = cmd;
        setTimeout(() => { copiedCmd.value = ''; }, 2000);
    } catch {
        /* Fallback: nicht unterstützt */
    }
}

/**
 * Bereinigt Daten für die API. Leere Werte bleiben weg — was der Benutzer
 * geleert hat, meldet saveConfig() getrennt (clearedKeys).
 */
function cleanData(data) {
    const cleaned = {};

    for (const [key, value] of Object.entries(data)) {
        if (value === false || value === 0) {
            cleaned[key] = value;
            continue;
        }
        if (value === true) {
            cleaned[key] = true;
            continue;
        }
        if (typeof value === 'string') {
            const trimmed = value.trim();
            if (trimmed === '' || trimmed === 'null') {
                continue;
            } else if (trimmed === 'false') {
                cleaned[key] = false;
            } else if (trimmed === 'true') {
                cleaned[key] = true;
            } else {
                cleaned[key] = value;
            }
        } else if (value === null || value === undefined) {
            continue;
        } else {
            cleaned[key] = value;
        }
    }

    return cleaned;
}

// Lade Konfiguration beim Mounten
onMounted(async () => {
    // Erweiterung Shop wurde gerade eingeschaltet: zur Einrichtung (shop.hub.vue)
    if (sessionStorage.getItem('oserp.setupAfterReload') === 'shop') {
        sessionStorage.removeItem('oserp.setupAfterReload');
        router.push({ name: 'shop-overview', query: { setup: '1' } });
        return;
    }
    window.addEventListener('keydown', onGlobalKeydown);
    await Promise.all([loadConfig(), loadExtensions()]);

    loaded.value = true;
    applyQuery();

    // Watcher erst nach initialem Laden aktivieren
    nextTick(() => {
        initialLoaded = true;
    });
});

onUnmounted(() => {
    clearTimeout(jumpTimer);
    closeHelp();
    window.removeEventListener('keydown', onGlobalKeydown);
});
</script>

<style scoped>
.config {
    display: grid;
    grid-template-columns: 280px minmax(0, 1fr);
    align-items: start;
}

/* Seitenleiste bleibt beim Scrollen stehen; lange Listen scrollen in sich */
.config__nav {
    position: sticky;
    top: var(--v-layout-top, 0px);
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-sm);
    height: calc(100vh - var(--v-layout-top, 0px));
    padding: var(--oserp-gap-lg) var(--oserp-gap);
    border-inline-end: 1px solid var(--oserp-border);
    background: var(--oserp-surface);
}

.config__nav > .v-input {
    flex: 0 0 auto;
}

.config__mobile {
    display: none;
}

.config__list {
    flex: 1 1 auto;
    min-height: 0;
    overflow-y: auto;
    padding: 0;
}

.config__group :deep(.v-list-item-title) {
    font-weight: 600;
}

/* Seiten unter ihrer Gruppe: auf Höhe des Gruppentitels eingerückt */
.config__page {
    padding-inline-start: 64px !important;
}

.config__kbd {
    padding: 1px var(--oserp-gap-xs);
    font-family: inherit;
    font-size: 0.6875rem;
    white-space: nowrap;
    color: var(--oserp-text-muted);
    background: transparent;
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius-sm);
}

.config__main {
    width: 100%;
    max-width: 1040px;
    padding: 0 var(--oserp-gap-xl) var(--oserp-gap-xl);
}

.config__main--wide {
    max-width: none;
}

.config__head {
    position: sticky;
    top: var(--v-layout-top, 0px);
    z-index: 5;
    display: flex;
    align-items: flex-start;
    flex-wrap: wrap;
    gap: var(--oserp-gap-sm) var(--oserp-gap-lg);
    padding: var(--oserp-gap-lg) 0 var(--oserp-gap);
    background: rgb(var(--v-theme-background));
}

.config__head-text {
    flex: 1 1 320px;
    min-width: 0;
}

.config__crumb {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.config__title {
    margin: 0;
    font-size: var(--oserp-title-size);
    font-weight: var(--oserp-title-weight);
    line-height: 1.25;
}

.config__desc {
    margin: 0;
    font-size: 0.9375rem;
    color: var(--oserp-text-muted);
}

.config__status {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-xs);
    min-height: 32px;
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.config__jumps {
    display: flex;
    flex: 1 1 100%;
    flex-wrap: wrap;
    gap: var(--oserp-gap-xs);
}

.config__body {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-xl);
    padding-top: var(--oserp-gap-sm);
}

/* Sprungziele in eigenen Ansichten; Einstellungszeilen bringen ihre Hervorhebung mit */
.config__body :deep(.is-focused) {
    background: var(--oserp-primary-soft);
    border-radius: var(--oserp-radius-sm);
}

.config__results {
    padding: 0;
}

.config__results > * + * {
    border-top: 1px solid var(--oserp-border-soft);
}

.config__empty {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap-xl);
    color: var(--oserp-text-muted);
}

.config__muted {
    margin-top: var(--oserp-gap-sm);
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

@media (max-width: 960px) {
    .config {
        grid-template-columns: minmax(0, 1fr);
    }

    .config__nav {
        position: static;
        height: auto;
        padding: var(--oserp-gap) var(--oserp-page-pad) 0;
        border: 0;
        background: transparent;
    }

    .config__list,
    .config__kbd,
    .config__jumps {
        display: none;
    }

    .config__mobile {
        display: block;
    }

    .config__main {
        padding: 0 var(--oserp-page-pad) var(--oserp-page-pad);
    }

    .config__head {
        position: static;
    }
}

.feature-error-pre {
    max-height: 140px;
    margin: 0;
    padding: var(--oserp-gap-sm);
    overflow-y: auto;
    font-size: 0.6875rem;
    white-space: pre-wrap;
    word-break: break-all;
    background: var(--oserp-surface-soft);
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius-sm);
}

.feature-cmd-code {
    padding: var(--oserp-gap-xs) var(--oserp-gap-sm);
    font-family: monospace;
    font-size: 0.75rem;
    word-break: break-all;
    background: var(--oserp-surface-soft);
    border-radius: var(--oserp-radius-sm);
}
</style>

<!-- Ohne scoped: die Regeln betreffen den Rahmen der Anwendung, nur solange diese Ansicht offen ist -->
<style>
/* overflow-x: hidden (style.css) macht html, body und .v-application zu eigenen
   Scrollbereichen, darin klebt nichts am Fenster. clip schneidet genauso ab, ohne das. */
html:has(.config__nav),
html:has(.config__nav) body,
.v-application:has(.config__nav) {
    overflow-x: clip;
}

/* Die Infoleiste scrollt wie auf allen anderen Seiten mit weg, sonst läge sie auf Suche und Seitenkopf */
.v-application:has(.config__nav) .info-bar {
    position: static;
}
</style>
