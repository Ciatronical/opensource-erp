// src/core/stores/oserp.store.js

/**
 * ═══════════════════════════════════════════════════════════════════════════
 * OSERP STORE - ZENTRALE DATENVERWALTUNG
 * ═══════════════════════════════════════════════════════════════════════════
 *
 * KONZEPT: REACTIVE STATE MANAGEMENT
 *
 * Der Pinia Store ist die zentrale Datenverwaltung der Anwendung:
 *
 * 1. SINGLE SOURCE OF TRUTH
 *    - Alle Komponenten greifen auf dieselben Daten zu
 *    - Keine Duplikate, keine Synchronisationsprobleme
 *
 * 2. ZENTRALE GESCHÄFTSLOGIK
 *    - API-Calls an einem Ort, nicht verstreut über 50 Komponenten
 *    - Wiederverwendbar und wartbar
 *
 * 3. REACTIVE UPDATES
 *    - Store ändert Daten → ALLE Komponenten aktualisieren sich automatisch
 *    - Component A speichert → Component B, C, D sehen sofort die neuen Daten
 *
 * 4. WORKFLOW
 *    Component → Store Action → API Call → Store Update → All Components Update
 *
 * ═══════════════════════════════════════════════════════════════════════════
 */

import { defineStore } from 'pinia';
import { ref, reactive } from 'vue';
import { ApiError, PermissionDeniedError } from '@/core/utils/error.js';
import { AuthStatus } from '@/core/constants/auth.js';
import axios from 'axios';

export const oserpStore = defineStore('oserpStore', () => {

    // =========================================================================
    // STATE - ZENTRALE DATEN
    // =========================================================================

    /**
     * Customer/Vendor Daten
     */
    const customer_vendor = ref(false);

    /**
     * Session-Daten (User, Client, Config, Permissions)
     */
    const session = reactive({
        user: '',
        client: '',
        auth_user_data: null,
        auth_groups: [],
        permissions: [],
        logged_in_employee: null,
        company_config: null,
        is_demo: false,
        demo_inactivity_minutes: 20,
        is_admin: false,
        can_create_company: false
    });

    /**
     * Aktivierte Erweiterungen (Module wie LxCars)
     *
     * Nicht zu verwechseln mit den Features (feature_anpr, feature_nvr, ...):
     * das sind einfache Ein-/Aus-Schalter und liegen in den Client-Defaults.
     */
    const extensions = reactive([]);

    function isDebugMode() {
        return getClientDefaultValue('debug', 'f') === 't';
    }

    // =========================================================================
    // HELPER FUNCTIONS - HILFSFUNKTIONEN
    // =========================================================================

    /**
     * Prüft ob eine Erweiterung aktiviert ist
     */
    function isExtensionEnabled(extensionName) {
        return extensions.includes(extensionName);
    }

    /**
     * Ist eine Webseite des Kundenportals eingeschaltet? (company_config.portal_websites,
     * Firmenkonfiguration → Funktionen → Kundenportal) — die Kundenakte zeigt dann den
     * Reiter „Kundenkonto“ mit dem Zugang zum Kundenkonto
     */
    function hasPortalWebsite() {
        return Number(session.company_config?.portal_websites || 0) > 0;
    }

    /**
     * Prüft ob die Erweiterung LxCars aktiviert ist
     */
    function isLxCars() {
        return isExtensionEnabled('lxcars');
    }

    /**
     * Prüft ob die Erweiterung Immoabrechnung aktiviert ist
     */
    function isImmo() {
        return isExtensionEnabled('immo');
    }

    /**
     * Darf der Benutzer Personal → Leistung sehen? Nur mit LxCars und
     * kivitendo-Recht „Produktivität" oder als Mitglied der konfigurierten
     * Werkstattleitungs-Gruppe (Backend prüft dasselbe, performance.php).
     */
    function canSeeMechanicPerformance() {
        if (!isLxCars()) return false;
        if (checkPermission('productivity')) return true;
        const groupId = parseInt(getClientDefaultValue('lxcars_werkstattleitung_group', 0));
        if (!groupId) return false;
        const group = (session.auth_groups || []).find(g => parseInt(g.id) === groupId);
        return !!group && (group.logins || []).includes(session.user);
    }

    /**
     * Darf der Benutzer Personal verwalten (Lohn, Gehalt, Personalakten,
     * Urlaub aller Mitarbeiter)? Recht „hr_management" oder Systemadministrator —
     * das Backend prüft dasselbe (backend/api/hr/hr.php). Sonst bleibt der eigene Urlaub.
     */
    function canManageHr() {
        return checkPermission('hr_management') || isAdmin();
    }

    /**
     * Prüft ob ANPR aktiviert ist (Standard: true wenn nicht explizit deaktiviert)
     */
    function isAnprEnabled() {
        const v = getClientDefaultValue('feature_anpr', null);
        if (v === null) return true;
        return v === true || v === 'true' || v === '1' || v === 1;
    }

    /**
     * Gutmann-Diagnose (mega macs in LxCars) — Standard: aus, weil die
     * Apache-Weiterleitung erst eingerichtet werden muss (install/gutmann-proxy.sh)
     */
    function isGutmannEnabled() {
        if (!isLxCars()) return false;
        const v = getClientDefaultValue('feature_gutmann', null);
        return v === true || v === 'true' || v === '1' || v === 1;
    }

    /**
     * Werkstattplaner (Aufträge je Mechaniker und Uhrzeit einplanen) — nur mit
     * LxCars, Standard: aus. Schalter feature_werkstattplaner in
     * Firmenkonfiguration → Features → Werkstatt; das Backend prüft dasselbe
     * (backend/api/lxcars/planner.php).
     */
    function isWorkshopPlannerEnabled() {
        if (!isLxCars()) return false;
        const v = getClientDefaultValue('feature_werkstattplaner', null);
        return v === true || v === 'true' || v === '1' || v === 1;
    }

    /**
     * Prüft ob NVR aktiviert ist (Standard: true wenn nicht explizit deaktiviert)
     */
    function isNvrEnabled() {
        const v = getClientDefaultValue('feature_nvr', null);
        if (v === null) return true;
        return v === true || v === 'true' || v === '1' || v === 1;
    }

    /**
     * Online-Teilesuche im Auftrag (nur LxCars) — Standard: an
     */
    function isPartSearchEnabled() {
        if (!isLxCars()) return false;
        const v = getClientDefaultValue('feature_part_search', null);
        if (v === null) return true;
        return v === true || v === 'true' || v === '1' || v === 1;
    }

    /**
     * Prüft ob wiederkehrende Rechnungen angeboten werden (Standard: true).
     * Aus: kein Hinweis im Auftrag, kein Menüpunkt — bestehende Abrechnungen
     * laufen weiter und bleiben an ihrem Auftrag sichtbar.
     */
    function isRecurringEnabled() {
        const v = getClientDefaultValue('feature_recurring', null);
        if (v === null) return true;
        return v === true || v === 'true' || v === '1' || v === 1;
    }

    /**
     * Externe KI (Anthropic-Cloud) freigegeben? Zentraler Schalter in
     * Firmenkonfiguration → KI und Gesundheit. Nicht gesetzt = an (der Upstall
     * legt den Schlüssel an: bestehende Installationen mit Schlüssel bleiben an,
     * neue starten aus). Das Backend lehnt jeden Aufruf mit AI_EXTERNAL_DISABLED ab.
     */
    function isExternalAiEnabled() {
        const v = getClientDefaultValue('ai_external_enabled', null);
        if (v === null) return true;
        return v === true || v === 'true' || v === 't' || v === '1' || v === 1;
    }

    /**
     * SQL-Werkzeug (Developer-Tools) freigegeben? Standard: aus. Sichtbar und
     * nutzbar nur für Systemadministratoren — das Backend prüft dasselbe.
     */
    function isSqlToolEnabled() {
        const v = getClientDefaultValue('developer_sql_tool_enabled', null);
        return v === true || v === 'true' || v === 't' || v === '1' || v === 1;
    }

    /**
     * Steuerzone für Reverse Charge (§ 13b UStG) — null, wenn nie angelegt.
     * Ein Beleg in dieser Zone bekommt 0 % und den Hinweissatz auf dem Ausdruck.
     */
    function reverseChargeTaxzoneId() {
        const v = getClientDefaultValue('reverse_charge_taxzone_id', null);
        const id = parseInt(v, 10);
        return Number.isFinite(id) && id > 0 ? id : null;
    }

    /**
     * Prüft ob der Benutzer Systemadministrator ist (Benutzer, Gruppen, Firmen verwalten)
     */
    function isAdmin() {
        return session.is_admin === true;
    }

    /**
     * Prüft ob User eine Permission hat — bei einer Liste genügt eine davon
     */
    function checkPermission(permissionName) {
        const granted = session.permissions || [];
        return Array.isArray(permissionName)
            ? permissionName.some(p => granted.includes(p))
            : granted.includes(permissionName);
    }

    /**
     * Wirft Fehler wenn Permission fehlt
     */
    function permit(permissionName) {
        if (!checkPermission(permissionName)) {
            throw new PermissionDeniedError(permissionName, 'Permission denied: ' + permissionName);
        }
    }

    /**
     * Holt einen Config-Wert aus company_employee_config
     */
    function getConfigValue(key, defaultValue = null) {
        return session['company_config']?.['company_employee_config']?.[key] ?? defaultValue;
    }

    /**
     * Speichert einen Employee-Config-Wert (Key/Value)
     */
    function setConfigValue(key, value) {
        if (!session.company_config) session.company_config = {};
        if (!session.company_config.company_employee_config) session.company_config.company_employee_config = {};
        session.company_config.company_employee_config[key] = value;
        axios.post('/api/oserp_config/', { action: 'saveEmployeeConfig', key, value });
    }

    /**
     * Löscht einen Employee-Config-Wert
     */
    function deleteConfigValue(key) {
        if (session.company_config?.company_employee_config) {
            delete session.company_config.company_employee_config[key];
        }
        axios.post('/api/oserp_config/', { action: 'deleteEmployeeConfig', key });
    }

    /**
     * Holt den Startup-View aus der Konfiguration.
     * Reihenfolge: Benutzereinstellung, Firmenvorgabe, sonst CRM-Ansicht.
     * Ein leerer Wert (Auswahl geleert) zählt wie "nicht gewählt".
     */
    function getStartupViewConfig() {
        return getConfigValue('startup-view', null)
            || getClientDefaultValue('startup-view', null)
            || getAuthUserData('startup_view', null)
            || 'customer-vendor';
    }

    /**
     * Holt einen Client-Default-Wert aus defaults_oserp
     */
    function getClientDefaultValue(key, defaultValue = null) {
        return session['company_config']?.['defaults_oserp']?.[key] ?? defaultValue;
    }

    /**
     * Gibt Wert aus auth_user_data zurück
     *
     * @param {*} key Schlüssel im auth_user_data Objekt
     * @param {*} defaultValue default Wert falls key nicht existiert
     * @returns Wert aus auth_user_data oder defaultValue
     */
    function getAuthUserData(key, defaultValue = null) {
        return session['auth_user_data']?.[key] ?? defaultValue;
    }

    /**
     * Transformiert API-Response in Store-Daten
     */
    function transformResponseToStoreData(responseData) {
        session.user = responseData.payload.login;
        session.client = responseData.payload.client;
        session.auth_user_data = responseData.payload.auth_user_data;
        session.auth_groups = responseData.payload.auth_groups || [];
        session.permissions = responseData.payload.permissions;
        session.logged_in_employee = responseData.payload.main.logged_in_employee;
        session.company_config = responseData.payload.main.company_config;
        session.is_demo = responseData.payload.is_demo || false;
        session.demo_inactivity_minutes = responseData.payload.demo_inactivity_minutes || 20;
        session.is_admin = responseData.payload.is_admin || false;
        session.can_create_company = responseData.payload.can_create_company || false;
        extensions.splice(0, extensions.length, ...(responseData.payload.main.company_config?.extensions || []));
        customer_vendor.value = responseData.payload.main.customer_vendor;

        // Letzten CV in localStorage merken
        const cv = customer_vendor.value;
        if (cv?.profile?.id) {
            localStorage.setItem('oserp_last_cv_id', cv.profile.id);
            localStorage.setItem('oserp_last_cv_src', cv.profile.src || 'C');
        }
    }

    /**
     * Gibt gespeicherte CV-Daten aus localStorage zurück
     */
    function getLastCvParams() {
        const savedId = localStorage.getItem('oserp_last_cv_id');
        const savedSrc = localStorage.getItem('oserp_last_cv_src');
        const params = {};
        if (savedId) {
            params.customerId = savedId;
            params.src = savedSrc || 'C';
        }
        return params;
    }

    // =========================================================================
    // AUTHENTICATION - LOGIN/LOGOUT/SESSION
    // =========================================================================

    /**
     * Lädt verfügbare Mandanten
     *
     * @return {Object} { clients: Array, is_demo: boolean }
     */
    async function fetchClients() {
        const result = await axios.post('/api/', { action: 'getClients' });

        if (result.data.success) {
            return {
                clients: result.data.payload.clients || [],
                is_demo: result.data.payload.is_demo || false
            };
        } else {
            throw new ApiError('ApiError', result.data.text);
        }
    }

    /**
     * Login
     */
    async function login(username, password, client, rememberMe = false) {
        const payload = {
            action: 'login',
            username: username,
            password: password,
            client: client,
            remember_me: rememberMe,
            ...getLastCvParams()
        };

        const response = await axios.post('/api/', payload);

        if (response.data.success) {
            transformResponseToStoreData(response.data);
            // Login-Zeitstempel fuer Info Bar speichern
            localStorage.setItem(`oserp_infobar_login_ts_${session.user}_${session.client}`, String(Date.now()))
            announceClient();
            // Upstall-Dateien neuer als das Schema: die Login-Ansicht stößt das Update an
            if (response.data.payload?.schema_update_needed) {
                return AuthStatus.UPDATE_REQUIRED;
            }
            return AuthStatus.AUTHENTICATED;
        }

        throw new ApiError('ApiError', response.data.text, response.data.payload);
    }

    /**
     * Mandantenwechsel an die anderen Tabs melden.
     *
     * Alle Tabs eines Browsers teilen sich das Session-Cookie: Wechselt ein Tab
     * die Firma, arbeitet der Server auch für alle anderen Tabs in der neuen
     * Firma. Die halten aber noch die company_config der alten (Kontenliste,
     * Konten-IDs …) und würden deren IDs in die neue Datenbank schreiben —
     * etwa das Forderungskonto einer Rechnung auf ein fremdes Konto. Deshalb
     * lädt jeder Tab neu, sobald ein anderer eine andere Firma meldet.
     */
    const clientChannel = typeof BroadcastChannel !== 'undefined' ? new BroadcastChannel('oserp-client') : null;
    clientChannel?.addEventListener('message', (event) => {
        if (session.client && event.data?.client !== session.client) {
            window.location.reload();
        }
    });

    function announceClient() {
        clientChannel?.postMessage({ client: session.client });
    }

    /**
     * Mandant wechseln (ohne erneuten Login)
     *
     * @param {number|string} clientCode - Mandant, in den gewechselt wird
     * @returns {string} AuthStatus.UPDATE_REQUIRED wenn die Firmen-Datenbank
     *                   älter ist als die Upstall-Dateien, sonst AUTHENTICATED
     */
    async function switchClient(clientCode) {
        // Keine getLastCvParams(): die CV-IDs gehören zum alten Mandanten.
        // Das Backend ermittelt den CV aus der View-History des neuen Mandanten.
        const response = await axios.post('/api/', {
            action: 'switchClient',
            client: clientCode
        });

        if (response.data.success) {
            transformResponseToStoreData(response.data);
            localStorage.setItem(`oserp_infobar_login_ts_${session.user}_${session.client}`, String(Date.now()));
            announceClient();
            // Wie beim Login: die aufrufende Ansicht stößt das Update an
            if (response.data.payload?.schema_update_needed) {
                return AuthStatus.UPDATE_REQUIRED;
            }
            return AuthStatus.AUTHENTICATED;
        }

        throw new ApiError('ApiError', response.data.text, response.data.payload);
    }

    /**
     * Schema einer Firmen-Datenbank und der Auth-Datenbank aktualisieren
     *
     * Aktualisiert wird genau der genannte Mandant; die übrigen Firmen holen
     * ihr Update bei ihrer nächsten Anmeldung. Ein Lauf über alle Firmen
     * steht dem Systemadministrator in der Update-Ansicht offen.
     *
     * @param {number|string|null} clientCode - Mandant; ohne Angabe die Firma der Sitzung
     * @returns {boolean} true wenn das Update durchgelaufen ist
     */
    async function updateClientSchema(clientCode = null) {
        const response = await axios.post('/api/update/', {
            action: 'updateSchema',
            client: clientCode,
            dry_run: false
        });

        if (response.data.success) {
            return true;
        }

        // Der Text des Backends ist der Fehlercode, die Einzelheiten stehen im
        // payload. Als Objekt würde Error() daraus "[object Object]" machen —
        // deshalb die Fehlerliste als Text, das Rohergebnis daneben.
        const einzelheiten = typeof response.data.payload === 'string'
            ? response.data.payload
            : (response.data.payload?.errors || []).join('\n');

        const fehler = new ApiError('ApiError', response.data.text, einzelheiten);
        fehler.payload = response.data.payload;
        throw fehler;
    }

    /**
     * Neue Firma inkl. Datenbank anlegen (nur Systemadministrator)
     *
     * @param {Object} data - { companyName, dbName, skr, isDefault, userIds, groupIds }
     * @returns {Object} payload { companyName, dbName, skr, clientId, warnings }
     */
    async function createCompany(data) {
        const response = await axios.post('/api/company/', { action: 'createCompany', ...data });

        if (response.data.success) {
            return response.data.payload;
        }

        throw new ApiError('ApiError', response.data.text || 'UNKNOWN_ERROR', response.data.payload);
    }

    // =========================================================================
    // ADMINISTRATION - BENUTZER, GRUPPEN, FIRMEN
    // =========================================================================

    /**
     * Ruft eine Aktion der Systemadministration auf
     *
     * @param {string} action - Aktionsname (backend/api/admin/admin.php)
     * @param {Object} data - Parameter
     * @returns {Object} payload
     * @throws {ApiError} code = Fehlercode des Backends, message = Meldung
     */
    async function adminCall(action, data = {}) {
        const response = await axios.post('/api/admin/', { action, ...data });

        if (response.data.success) {
            return response.data.payload;
        }

        const payload = response.data.payload;
        throw new ApiError('ApiError', response.data.text || 'UNKNOWN_ERROR',
            typeof payload === 'string' ? payload : (payload?.error || response.data.text));
    }

    const adminOverview = () => adminCall('getAdminOverview');
    const adminSaveUser = (user) => adminCall('saveUser', user);
    /** Systemeinstellungen (settings.ini): Formularschema, Werte, Zeitzonen */
    const adminSystemSettings = () => adminCall('getSystemSettings');
    /** Speichert geänderte Einträge; values: Abschnitt -> Schlüssel -> Wert */
    const adminSaveSystemSettings = (values) => adminCall('saveSystemSettings', { values });
    /** Signaturschlüssel der Shop-Erweiterung (dev/shop-php-signatur.md) */
    const adminShopSigningKeyStatus = () => adminCall('getShopSigningKeyStatus');
    const adminCreateShopSigningKey = (replace = false) => adminCall('createShopSigningKey', { replace });
    const adminDeleteUser = (id) => adminCall('deleteUser', { id });
    const adminSaveGroup = (group) => adminCall('saveGroup', group);
    const adminDeleteGroup = (id) => adminCall('deleteGroup', { id });
    const adminSaveClient = (client) => adminCall('saveClient', client);
    const adminDeleteClient = (params) => adminCall('deleteClient', params);
    const adminTestClientConnection = (params) => adminCall('testClientConnection', params);
    const adminListServerDatabases = (inspect = true) => adminCall('listServerDatabases', { inspect });
    const adminUpgradeClientSchema = (id) => adminCall('upgradeClientSchema', { id });

    /**
     * Login-Zeitstempel aus localStorage lesen
     */
    function getLoginTimestamp() {
        return parseInt(localStorage.getItem(`oserp_infobar_login_ts_${session.user}_${session.client}`) || '0', 10)
    }

    /**
     * Logout
     */
    async function logout() {
        const response = await axios.post('/api/', { action: 'logout' });

        if (response.data.success) {
            session.user = '';
            session.client = '';
            announceClient();
        } else {
            throw new ApiError('ApiError', response.data.text);
        }
    }

    /**
     * Session wiederherstellen
     *
     * @returns {AuthStatus} Status der Session-Wiederherstellung
     */
    async function restoreSession() {
        const response = await axios.post('/api/', { action: 'restoreSession', ...getLastCvParams() });

        if (response.data.success) {
            transformResponseToStoreData(response.data);
            return AuthStatus.AUTHENTICATED;
        }

        switch (response.data.text) {
            case 'SETUP_REQUIRED':
                return AuthStatus.SETUP_REQUIRED;
            default:
                return AuthStatus.NOT_AUTHENTICATED;
        }
    }

    /**
     * Prüft ob User authentifiziert ist
     *
     * @returns {AuthStatus} Authentifizierungs-Status
     */
    async function isAuthenticated() {
        if (session.user !== '' && session.client !== '') {
            return AuthStatus.AUTHENTICATED;
        }
        return await restoreSession();
    }

    // =========================================================================
    // CONFIG - MANDANTENKONFIGURATION
    // =========================================================================

    /**
     * Lädt Company Config neu (ohne vollständigen Session-Reload).
     * WICHTIG: Nach jedem Config-Save aufrufen damit alle Komponenten aktuelle Daten sehen!
     */
    async function loadCompanyConfig() {
        const response = await axios.post('/api/oserp_config/', { action: 'getCompanyConfig' });
        if (response.data.success && response.data.payload?.company_config) {
            session.company_config = response.data.payload.company_config;
            extensions.splice(0, extensions.length, ...(response.data.payload.company_config.extensions || []));
        }
    }

    /**
     * Speichert CRM Client Config (defaults_oserp)
     */
    async function saveCrmClientConfig() {
        const response = await axios.post('/api/oserp_config/', {
            action: 'saveCrmDefaults',
            config: session.company_config.defaults_oserp
        });

        if (!response.data.success) {
            throw new ApiError('ApiError', response.data.text, 'Error saving CRM client config: ' + response.data.text);
        }
    }

    // =========================================================================
    // BUCHUNGSGRUPPEN - CRUD
    // =========================================================================

    /**
     * Speichert eine Buchungsgruppe (INSERT/UPDATE)
     *
     * @param {Object} buchungsgruppe - Buchungsgruppen-Daten inkl. taxzone_charts
     * @returns {Object} Response mit success/error
     */
    async function saveBuchungsgruppe(buchungsgruppe) {
        const response = await axios.post('/api/oserp_config/', {
            action: 'saveBuchungsgruppe',
            data: buchungsgruppe
        });

        if (response.data.success) {
            // Lade Config neu damit alle Komponenten die aktualisierten Daten sehen
            await loadCompanyConfig();
            return response.data;
        } else {
            throw new ApiError('ApiError', response.data.text, 'Error saving Buchungsgruppe: ' + response.data.text);
        }
    }

    /**
     * Löscht eine Buchungsgruppe
     *
     * @param {number} id - Buchungsgruppen-ID
     * @returns {Object} Response mit success/error
     */
    async function deleteBuchungsgruppe(id) {
        const response = await axios.post('/api/oserp_config/', {
            action: 'deleteBuchungsgruppe',
            id: id
        });

        if (response.data.success) {
            // Lade Config neu damit alle Komponenten die aktualisierten Daten sehen
            await loadCompanyConfig();
            return response.data;
        } else {
            // Wenn "IN_USE" dann werfe keinen Error sondern gebe Response zurück
            if (response.data.error === 'IN_USE') {
                return response.data;
            }
            throw new ApiError('ApiError', response.data.text, 'Error deleting Buchungsgruppe: ' + response.data.text);
        }
    }

    /**
     * Sortiert Buchungsgruppen neu
     *
     * @param {Array} buchungsgruppeIds - Array von IDs in neuer Reihenfolge
     * @returns {Object} Response mit success/error
     */
    async function reorderBuchungsgruppen(buchungsgruppeIds) {
        const response = await axios.post('/api/oserp_config/', {
            action: 'reorderBuchungsgruppen',
            bg_id: buchungsgruppeIds
        });

        if (response.data.success) {
            await loadCompanyConfig();
            return response.data;
        } else {
            throw new ApiError('ApiError', response.data.text, 'Error reordering Buchungsgruppen: ' + response.data.text);
        }
    }

    // =========================================================================
    // STEUERZONEN - CRUD
    // =========================================================================

    /**
     * Speichert eine Steuerzone (INSERT/UPDATE)
     *
     * @param {Object} taxzone - Steuerzonen-Daten inkl. taxzone_charts
     * @returns {Object} Response mit success/error
     */
    async function saveTaxzone(taxzone) {
        const response = await axios.post('/api/oserp_config/', {
            action: 'saveTaxzone',
            data: taxzone
        });

        if (response.data.success) {
            await loadCompanyConfig();
            return response.data;
        } else {
            throw new ApiError('ApiError', response.data.text, 'Error saving Taxzone: ' + response.data.text);
        }
    }

    /**
     * Löscht eine Steuerzone
     *
     * @param {number} id - Steuerzonen-ID
     * @returns {Object} Response mit success/error
     */
    async function deleteTaxzone(id) {
        const response = await axios.post('/api/oserp_config/', {
            action: 'deleteTaxzone',
            id: id
        });

        if (response.data.success) {
            await loadCompanyConfig();
            return response.data;
        } else {
            if (response.data.error === 'IN_USE') {
                return response.data;
            }
            throw new ApiError('ApiError', response.data.text, 'Error deleting Taxzone: ' + response.data.text);
        }
    }

    /**
     * Sortiert Steuerzonen neu
     *
     * @param {Array} taxzoneIds - Array von IDs in neuer Reihenfolge
     * @returns {Object} Response mit success/error
     */
    async function reorderTaxzones(taxzoneIds) {
        const response = await axios.post('/api/oserp_config/', {
            action: 'reorderTaxzones',
            tzone_id: taxzoneIds
        });

        if (response.data.success) {
            await loadCompanyConfig();
            return response.data;
        } else {
            throw new ApiError('ApiError', response.data.text, 'Error reordering Taxzones: ' + response.data.text);
        }
    }

    // =========================================================================
    // STEUERN - CRUD
    // =========================================================================

    /**
     * Speichert eine Steuer (INSERT/UPDATE)
     *
     * @param {Object} tax - Steuer-Daten
     * @returns {Object} Response mit success/error
     */
    async function saveTax(tax) {
        const response = await axios.post('/api/oserp_config/', {
            action: 'saveTax',
            data: tax
        });

        if (response.data.success) {
            await loadCompanyConfig();
            return response.data;
        } else {
            throw new ApiError('ApiError', response.data.text, 'Error saving Tax: ' + response.data.text);
        }
    }

    /**
     * Löscht eine Steuer
     *
     * @param {number} id - Steuer-ID
     * @returns {Object} Response mit success/error
     */
    async function deleteTax(id) {
        const response = await axios.post('/api/oserp_config/', {
            action: 'deleteTax',
            id: id
        });

        if (response.data.success) {
            await loadCompanyConfig();
            return response.data;
        } else {
            if (response.data.error === 'IN_USE') {
                return response.data;
            }
            throw new ApiError('ApiError', response.data.text, 'Error deleting Tax: ' + response.data.text);
        }
    }

    // =========================================================================
    // BANK ACCOUNTS - BANKKONTEN
    // =========================================================================

    /**
     * Speichert Bankkonto
     */
    async function saveBankAccount(bankAccount) {
        const response = await axios.post('/api/oserp_config/', {
            action: 'saveBankAccount',
            data: bankAccount
        });

        if (response.data.success) {
            await loadCompanyConfig();
            return response.data;
        } else {
            throw new ApiError('ApiError', response.data.text, 'Error saving Bank Account: ' + response.data.text);
        }
    }

    /**
     * Löscht Bankkonto
     */
    async function deleteBankAccount(id) {
        const response = await axios.post('/api/oserp_config/', {
            action: 'deleteBankAccount',
            id: id
        });

        if (response.data.success) {
            await loadCompanyConfig();
            return response.data;
        } else {
            if (response.data.error === 'IN_USE') {
                return response.data;
            }
            throw new ApiError('ApiError', response.data.text, 'Error deleting Bank Account: ' + response.data.text);
        }
    }

    /**
     * Speichert neue Sortierung der Bankkonten
     */
    async function reorderBankAccounts(bankAccountIds) {
        const response = await axios.post('/api/oserp_config/', {
            action: 'reorderBankAccounts',
            ba_id: bankAccountIds
        });

        if (response.data.success) {
            await loadCompanyConfig();
            return response.data;
        } else {
            throw new ApiError('ApiError', response.data.text, 'Error reordering Bank Accounts: ' + response.data.text);
        }
    }

    /**
     * Holt Bankdaten aus blz_de Tabelle anhand IBAN
     */
    async function getBankDataFromIban(iban) {
        const response = await axios.post('/api/oserp_config/', {
            action: 'getBankDataFromIban',
            iban: iban
        });

        return response.data;
    }

    // =========================================================================
    // BANKING - BANKKONTEN
    // =========================================================================

    const banking_accounts = ref([]);
    const banking_unmatched_total = ref(0);

    /**
     * Laedt Banking-Uebersicht (Konten mit Salden)
     */
    async function fetchBankingOverview() {
        const response = await axios.post('/api/banking/', { action: 'getBankingOverview' });
        if (response.data.success) {
            banking_accounts.value = response.data.payload.accounts || [];
            banking_unmatched_total.value = banking_accounts.value.reduce(
                (sum, a) => sum + (a.unmatched_count || 0), 0
            );
        }
    }

    // =========================================================================
    // CUSTOMER/VENDOR - KUNDEN/LIEFERANTEN
    // =========================================================================

    /**
     * Duplikat-Pruefung fuer Kunden/Lieferanten (Exakt + Teilname)
     */
    async function checkDuplicateCV(name, street, zipcode, excludeId = 0, src = 'C') {
        const response = await axios.post('/api/customer_vendor/', {
            action: 'checkDuplicateCV',
            name, street, zipcode, exclude_id: excludeId, src
        });
        return response.data?.payload || { exact: [], partial: [] };
    }

    /**
     * Speichert Customer/Vendor
     */
    async function saveCV() {
        const response = await axios.post('/api/customer_vendor/', {
            action: 'saveCV',
            employee_id: session.logged_in_employee?.id || null,
            profile: customer_vendor.value.profile,
            additional_billing_addresses: customer_vendor.value.additional_billing_addresses,
            contacts: customer_vendor.value.contacts,
            shiptos: customer_vendor.value.shiptos,
            custom_vars: customer_vendor.value.custom_vars
        });

        if (!response.data.success) {
            throw new ApiError('ApiError', response.data.text, response.data.payload || response.data.text);
        }

        return response.data;
    }

    /**
     * Löscht Customer/Vendor (Backend prüft Belege und Rechte)
     */
    async function deleteCV(id, src = 'C') {
        const response = await axios.post('/api/customer_vendor/', {
            action: 'deleteCV',
            employee_id: session.logged_in_employee?.id || null,
            id: Number(id),
            src
        });

        if (!response.data.success) {
            throw new ApiError('ApiError', response.data.text, response.data.payload || response.data.text);
        }

        // Gelöschten Datensatz aus Store und "zuletzt geöffnet" entfernen
        if (Number(customer_vendor.value?.profile?.id) === Number(id)) {
            customer_vendor.value = false;
        }
        if (localStorage.getItem('oserp_last_cv_id') === String(id)) {
            localStorage.removeItem('oserp_last_cv_id');
            localStorage.removeItem('oserp_last_cv_src');
        }

        return response.data;
    }

    /**
     * Lädt letzten Customer/Vendor — nutzt gespeicherte ID aus localStorage falls vorhanden
     */
    async function fetchLastCustomerOrVendor() {
        const params = { action: 'getCV' };
        const savedId = localStorage.getItem('oserp_last_cv_id');
        const savedSrc = localStorage.getItem('oserp_last_cv_src');
        if (savedId) {
            params.customerId = savedId;
            params.src = savedSrc || 'C';
        }
        const response = await axios.post('/api/customer_vendor/', params);

        if (response.data.success) {
            customer_vendor.value = response.data.payload.main.customer_vendor;
        } else {
            customer_vendor.value = null;
        }
    }

    /**
     * Lädt spezifischen Customer/Vendor und speichert ID im Browser
     */
    async function fetchCustomerOrVendor(customerId, src) {
        const response = await axios.post('/api/customer_vendor/', {
            action: 'getCV',
            customerId: customerId,
            src: src
        });

        if (response.data.success) {
            const cv = response.data.payload.main.customer_vendor;
            if (cv?.profile?.id) {
                customer_vendor.value = cv;
                localStorage.setItem('oserp_last_cv_id', cv.profile.id);
                localStorage.setItem('oserp_last_cv_src', src || 'C');
            } else {
                customer_vendor.value = null;
            }
        } else {
            customer_vendor.value = null;
        }
    }

    // =========================================================================
    // EXPORTS - PUBLIC API
    // =========================================================================

    return {
        // Constants
        AuthStatus,

        // State
        session,
        customer_vendor,
        extensions,

        // Helper Functions
        getConfigValue,
        setConfigValue,
        deleteConfigValue,
        getClientDefaultValue,
        isExtensionEnabled,
        hasPortalWebsite,
        isLxCars,
        isImmo,
        canSeeMechanicPerformance,
        canManageHr,
        isAnprEnabled,
        isRecurringEnabled,
        isPartSearchEnabled,
        isNvrEnabled,
        isGutmannEnabled,
        isWorkshopPlannerEnabled,
        isExternalAiEnabled,
        isSqlToolEnabled,
        checkPermission,
        permit,
        isAdmin,
        isDebugMode,

        // Authentication
        fetchClients,
        login,
        logout,
        switchClient,
        updateClientSchema,
        createCompany,
        adminOverview,
        adminSaveUser,
        adminSystemSettings,
        adminSaveSystemSettings,
        adminShopSigningKeyStatus,
        adminCreateShopSigningKey,
        adminDeleteUser,
        adminSaveGroup,
        adminDeleteGroup,
        adminSaveClient,
        adminDeleteClient,
        adminTestClientConnection,
        adminListServerDatabases,
        adminUpgradeClientSchema,
        getLoginTimestamp,
        restoreSession,
        isAuthenticated,

        // Config
        loadCompanyConfig,
        reverseChargeTaxzoneId,
        saveCrmClientConfig,
        getStartupViewConfig,
        getAuthUserData,

        // Buchungsgruppen
        saveBuchungsgruppe,
        deleteBuchungsgruppe,
        reorderBuchungsgruppen,

        // Steuerzonen
        saveTaxzone,
        deleteTaxzone,
        reorderTaxzones,

        // Steuern
        saveTax,
        deleteTax,

        // Bank Accounts
        saveBankAccount,
        deleteBankAccount,
        reorderBankAccounts,
        getBankDataFromIban,

        // Banking
        banking_accounts,
        banking_unmatched_total,
        fetchBankingOverview,

        // Customer/Vendor
        checkDuplicateCV,
        saveCV,
        deleteCV,
        fetchLastCustomerOrVendor,
        fetchCustomerOrVendor
    };
});
