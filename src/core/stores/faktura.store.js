// src/core/stores/faktura.store.js

import { defineStore } from 'pinia';
import { ref } from 'vue';
import axios from 'axios';
import { ApiError } from '@/core/utils/error.js';
import { oserpStore } from './oserp.store.js';
import { partsSearchWeights } from '@/core/utils/partsSearch.js';

export const fakturaStore = defineStore('fakturaStore', () => {
    const data = ref(false);

    /**
     * Lädt Faktura-Daten (Rechnung, Auftrag, Angebot, Lieferschein)
     *
     * @param {number} fakturaID - ID des Dokuments
     * @param {string} fakturaType - Typ: 'invoice', 'order', 'quotation', 'delivery_order'
     * @return {Promise<void>}
     */
    async function fetchFakturaData(fakturaID, fakturaType = 'invoice') {
        const response = await axios.post('/api/faktura/', {
            action: 'getFakturaData',
            fakturaID: fakturaID,
            fakturaType: fakturaType
        });

        if (response.data.success) {
            data.value = response.data.payload;
        }
        else {
            const error = new ApiError('ApiError', response.data.text, 'Error fetching faktura data: ' + response.data.text);
            // FAKTURA_LEDGER_ONLY bringt das Ziel im Journal mit
            error.payload = response.data.payload;
            throw error;
        }
    }

    /**
     * Artikel für die Positionssuche laden — die Sortierung macht die Datenbank
     * (Rangstufe nach Treffer-Art, darin Verwendungshäufigkeit, parts.php
     * findParts). Die Gewichte stehen in der Firmenkonfiguration und liegen im
     * Store; sie gehen mit, damit das Backend nichts nachlädt.
     *
     * @param {string} term - Suchbegriff
     * @param {number} taxzone - Steuerzone ID
     * @return {Promise<Array>}
     */
    async function fetchParts(term, taxzone) {
        const oserp = oserpStore();
        const response = await axios.post('/api/parts/', {
            action: 'findParts',
            term: term,
            taxzone: taxzone,
            ...partsSearchWeights(key => oserp.getClientDefaultValue(key, null))
        });

        if (response.data.success) {
            return response.data.payload.parts;
        }
        else {
            throw new ApiError('ApiError', response.data.text, 'Error fetching parts: ' + response.data.text);
        }
    }

    /**
     * Speichert Faktura-Daten
     *
     * @param {Object} fakturaData - Zu speichernde Daten
     * @param {string} fakturaType - Typ des Dokuments
     * @return {Promise<Object>}
     */
    async function saveFakturaData(fakturaData, fakturaType = 'invoice') {
        const response = await axios.post('/api/faktura/', {
            action: 'saveFakturaData',
            fakturaData: fakturaData,
            fakturaType: fakturaType
        });

        if (response.data.success) {
            return response.data.payload;
        }
        else {
            throw new ApiError('ApiError', response.data.text, 'Error saving faktura: ' + response.data.text);
        }
    }

    /**
     * Erstellt ein neues leeres Faktura-Dokument
     *
     * @param {string} fakturaType - Typ: 'order', 'quotation', 'invoice'
     * @param {number|null} cvId - Kunden-/Lieferanten-ID (optional)
     * @param {string|null} cvSrc - 'C' für Kunde, 'V' für Lieferant (optional)
     * @return {Promise<Object>} Objekt mit { id: number }
     */
    async function createFaktura(fakturaType = 'order', cvId = null, cvSrc = null) {
        const response = await axios.post('/api/faktura/', {
            action: 'createFaktura',
            fakturaType: fakturaType,
            cvId: cvId,
            cvSrc: cvSrc
        });

        if (response.data.success) {
            return response.data.payload;
        }
        else {
            throw new ApiError('ApiError', response.data.text, 'Error creating faktura: ' + response.data.text);
        }
    }

    /**
     * Eine Faktura-Position anlegen
     *
     * @param {number} fakturaID - ID des Dokuments
     * @param {Object} itemData - Daten der Position
     * @param {string} fakturaType - Typ des Dokuments
     * @return {Promise<Object>} Die neue Position mit ID
     */
    async function createFakturaItem(fakturaID, itemData, fakturaType = 'invoice') {
        const response = await axios.post('/api/faktura/', {
            action: 'createFakturaItem',
            fakturaID: fakturaID,
            item: itemData,
            fakturaType: fakturaType
        });

        if (response.data.success) {
            return response.data.payload;
        }
        else {
            throw new ApiError('ApiError', response.data.text, 'Error creating item: ' + response.data.text);
        }
    }

    /**
     * Ersetzt den Artikel einer bestehenden Position (isoliertes Einzel-Update).
     * @param {number} itemId
     * @param {number} partsId
     * @param {Object} fields - { description, qty, sellprice, unit }
     * @param {string} fakturaType
     */
    async function replaceFakturaItemArticle(itemId, partsId, fields, fakturaType = 'order') {
        const response = await axios.post('/api/faktura/', {
            action: 'replaceFakturaItemArticle',
            item_id: itemId,
            parts_id: partsId,
            description: fields.description ?? '',
            qty: fields.qty ?? 1,
            sellprice: fields.sellprice ?? 0,
            unit: fields.unit ?? '',
            fakturaType
        });
        if (!response.data.success) {
            throw new ApiError('ApiError', response.data.text, 'Error replacing article: ' + response.data.text);
        }
        return response.data.payload || {};
    }

    /**
     * Speichert eine bearbeitete Position als neuen Artikel und ordnet sie ihm zu.
     * @param {number} itemId
     * @param {string} fakturaType
     * @param {Object} fields - { description, longdescription, sellprice, unit, qty, discount, part_type, partnumber }
     * @return {Promise<Object>} { parts_id, partnumber, unit }
     */
    async function saveItemAsNewPart(itemId, fakturaType, fields) {
        const response = await axios.post('/api/faktura/', {
            action: 'saveFakturaItemAsNewPart',
            item_id: itemId,
            fakturaType,
            description: fields.description ?? '',
            longdescription: fields.longdescription ?? '',
            sellprice: fields.sellprice ?? 0,
            unit: fields.unit ?? '',
            qty: fields.qty ?? 1,
            discount: fields.discount ?? 0,
            part_type: fields.part_type ?? 'part',
            partnumber: fields.partnumber ?? ''
        });
        if (!response.data.success) {
            throw new ApiError('ApiError', response.data.text, 'Error saving item as new part: ' + response.data.text);
        }
        return response.data.payload || {};
    }

    /**
     * Importiert SilverDAT VXS-Positionen als Faktura-Positionen (Bulk)
     *
     * @param {number} fakturaID - ID des Dokuments
     * @param {string} fakturaType - Typ des Dokuments
     * @param {Array} items - Array mit {description, partnumber, qty, sellprice, unit, part_type, longdescription}
     * @param {number} buchungsgruppeTeile - Buchungsgruppen-ID für Ersatzteile
     * @param {number} buchungsgruppeArbeit - Buchungsgruppen-ID für Dienstleistungen
     * @return {Promise<Array>} Array mit angelegten Positionen
     */
    async function importSilverDATItems(fakturaID, fakturaType, items, buchungsgruppeTeile, buchungsgruppeArbeit) {
        const response = await axios.post('/api/faktura/', {
            action: 'importSilverDATItems',
            fakturaID,
            fakturaType,
            buchungsgruppeTeile,
            buchungsgruppeArbeit,
            items
        })

        if (response.data.success) {
            return response.data.payload
        } else {
            // Backend liefert den Grund (z. B. DB-Fehler) in payload.message – für den Dialog durchreichen
            throw new ApiError('ApiError', response.data.text, response.data.payload?.message || response.data.text)
        }
    }


    /**
     * Gutachten (PDF/Foto) per KI auslesen – Vorschau, speichert nichts
     *
     * @param {Object} p {oeId, fileBase64, filename, mimeType, aiModel}
     * @return {Promise<Object>} {vehicle, appraisal, items, items_net, delta_net, confidence, notes, context}
     */
    async function analyzeGutachten({ oeId, fileBase64, filename, mimeType, aiModel }) {
        const response = await axios.post('/api/faktura/', {
            action: 'analyzeGutachtenPdf',
            oe_id: oeId,
            file_base64: fileBase64,
            filename,
            mime_type: mimeType,
            ai_model: aiModel || ''
        })
        if (!response.data.success) {
            throw new ApiError('ApiError', response.data.text, response.data.payload?.message || response.data.text)
        }
        return response.data.payload
    }

    /**
     * Ausgelesenes Gutachten in den Auftrag übernehmen (Fahrzeug, km, Notizen, Positionen, Ablage)
     *
     * @param {Object} p {oeId, items, buchungsgruppeId, vehicle, appraisal, options, repairDays, fileBase64, filename, extracted}
     * @return {Promise<Object>} {count, c_id, car_created, …} oder {exists_other_owner, owner_name, plate}
     */
    async function applyGutachten({ oeId, items, buchungsgruppeId, vehicle, appraisal, options, repairDays, fileBase64, filename, extracted }) {
        const response = await axios.post('/api/faktura/', {
            action: 'applyGutachtenToOrder',
            oe_id: oeId,
            items,
            buchungsgruppeTeile: buchungsgruppeId,
            buchungsgruppeArbeit: buchungsgruppeId,
            vehicle,
            appraisal,
            options,
            repair_days: Number(repairDays) || 0,
            file_base64: fileBase64 || '',
            filename,
            extracted: extracted || null
        })
        if (!response.data.success) {
            throw new ApiError('ApiError', response.data.text, response.data.payload?.message || response.data.text)
        }
        return response.data.payload
    }

    /**
     * Weroni Rechtsprüfung des ausgelesenen Gutachtens – Entscheidung, Ansprüche, Kommunikation
     *
     * @param {Object} p {oeId, extracted, cId, storedPath, aiModel}
     * @return {Promise<Object>} {id, created_at, review, communicated, customer}
     */
    async function reviewGutachten({ oeId, extracted, cId, storedPath, aiModel }) {
        const response = await axios.post('/api/faktura/', {
            action: 'reviewGutachten',
            oe_id: oeId,
            extracted,
            c_id: cId || 0,
            stored_path: storedPath || '',
            ai_model: aiModel || ''
        })
        if (!response.data.success) {
            throw new ApiError('ApiError', response.data.text, response.data.payload?.message || response.data.text)
        }
        return response.data.payload
    }

    /**
     * Neueste Weroni-Prüfung eines Auftrags ({id: null} wenn keine vorhanden)
     */
    async function getGutachtenReview(oeId) {
        const response = await axios.post('/api/faktura/', { action: 'getGutachtenReview', oe_id: oeId })
        if (!response.data.success) {
            throw new ApiError('ApiError', response.data.text, response.data.payload?.message || response.data.text)
        }
        return response.data.payload
    }

    /**
     * Protokolliert die Kommunikation der Entscheidung (Kanal + Empfänger)
     */
    async function markGutachtenReviewCommunicated(id, channel, to = '') {
        const response = await axios.post('/api/faktura/', { action: 'markGutachtenReviewCommunicated', id, channel, to })
        if (!response.data.success) {
            throw new ApiError('ApiError', response.data.text, response.data.payload?.message || response.data.text)
        }
        return response.data.payload
    }

    /**
     * Lädt das AAG-Online-Token im Hintergrund vor, damit der langsame Login
     * (~3 s) nicht erst beim Klick auf den AAG-Button anfällt. Bewusst
     * "feuern und vergessen" – Fehler werden ignoriert, der Auftrag darf
     * dadurch nicht langsamer werden.
     */
    function warmAagToken() {
        axios.post('/api/faktura/', { action: 'warmAagToken' }).catch(() => {})
    }

    /**
     * Aktualisiert mehrere Faktura-Positionen (Bulk-Update) und Buchungen
     *
     * @param {number} fakturaID - ID des Dokuments
     * @param {Array} items - Array mit Positions-Daten (müssen id enthalten)
     * @param {string} fakturaType - Typ des Dokuments
     * @param {Array} accTransEntries - Array mit Buchungssätzen für acc_trans (Positionen)
     * @param {Array} paymentEntries - Array mit Buchungssätzen für acc_trans (Zahlungen)
     * @param {number} netAmount - Nettobetrag
     * @param {number} grossAmount - Bruttobetrag
     * @return {Promise<Object>}
     */
    async function updateFakturaItems(fakturaID, items, fakturaType = 'invoice', accTransEntries = [], paymentEntries = null, netAmount = 0, grossAmount = 0) {
        // Nur Items mit ID (bereits gespeichert) senden
        const itemsWithId = items.filter(item => item.id)

        const hasPayments = paymentEntries !== null && paymentEntries.length > 0
        if (itemsWithId.length === 0 && accTransEntries.length === 0 && !hasPayments) {
            return { success: true, count: 0 }
        }

        // Nur relevante Felder senden
        const cleanItems = itemsWithId.map(item => ({
            id: item.id,
            position: item.position,
            description: item.description || '',
            longdescription: item.longdescription || '',
            qty: item.qty || 1,
            sellprice: item.sellprice || 0,
            discount: item.discount || 0,
            unit: item.unit || '',
            fxsellprice: item.sellprice || 0
        }))

        const body = {
            action: 'updateFakturaItems',
            fakturaID: fakturaID,
            items: cleanItems,
            fakturaType: fakturaType,
            accTransEntries: accTransEntries,
            netAmount: netAmount,
            grossAmount: grossAmount
        }

        // paymentEntries nur mitsenden wenn explizit übergeben (null = nicht anfassen)
        if (paymentEntries !== null) {
            body.paymentEntries = paymentEntries
        }

        const response = await axios.post('/api/faktura/', body);

        if (response.data.success) {
            return response.data.payload;
        }
        else {
            throw new ApiError('ApiError', response.data.text, 'Error updating items: ' + response.data.text);
        }
    }

    /**
     * Löscht eine Faktura-Position
     *
     * @param {number} itemID - ID der Position
     * @param {string} fakturaType - Typ des Dokuments
     * @return {Promise<void>}
     */
    async function deleteFakturaItem(itemID, fakturaType = 'invoice') {
        const response = await axios.post('/api/faktura/', {
            action: 'deleteFakturaItem',
            itemID: itemID,
            fakturaType: fakturaType
        });

        if (!response.data.success) {
            throw new ApiError('ApiError', response.data.text, 'Error deleting item: ' + response.data.text);
        }
    }

    /**
     * Löscht eine komplette Faktura (Rechnung, Auftrag, Angebot, Lieferschein)
     *
     * @param {number} fakturaID - ID des Dokuments
     * @param {string} fakturaType - Typ: 'invoice', 'order', 'quotation', 'delivery_order'
     * @return {Promise<void>}
     */
    async function deleteFaktura(fakturaID, fakturaType = 'invoice') {
        const response = await axios.post('/api/faktura/', {
            action: 'deleteFaktura',
            fakturaID: fakturaID,
            fakturaType: fakturaType
        });

        if (!response.data.success) {
            const err = new ApiError('ApiError', response.data.text, response.data.text);
            err.payload = response.data.payload || null;
            throw err;
        }
    }

    /**
     * Aktualisiert einen Artikel in den Stammdaten (parts Tabelle)
     *
     * @param {Object} partData - Artikel-Daten
     * @param {number} partData.parts_id - ID des Artikels
     * @param {string} partData.description - Beschreibung
     * @param {string} partData.notes - Langbeschreibung
     * @param {number} partData.sellprice - Verkaufspreis
     * @param {string} partData.unit - Einheit
     * @return {Promise<Object>}
     */
    async function updatePart(partData) {
        const response = await axios.post('/api/parts/', {
            action: 'updatePart',
            parts_id: partData.parts_id,
            description: partData.description,
            notes: partData.notes,
            sellprice: partData.sellprice,
            unit: partData.unit
        });

        if (response.data.success) {
            return response.data.payload;
        }
        else {
            throw new ApiError('ApiError', response.data.text, 'Error updating part: ' + response.data.text);
        }
    }

    /**
     * Aktualisiert ein einzelnes Feld in der Faktura
     *
     * @param {number} fakturaID - ID des Dokuments
     * @param {string} fakturaType - Typ des Dokuments
     * @param {string} field - Feldname
     * @param {any} value - Neuer Wert
     * @return {Promise<Object>}
     */
    async function updateFakturaField(fakturaID, fakturaType, field, value) {
        const response = await axios.post('/api/faktura/', {
            action: 'updateFakturaField',
            fakturaID: fakturaID,
            fakturaType: fakturaType,
            field: field,
            value: value
        });

        if (response.data.success) {
            return response.data.payload;
        }
        else {
            throw new ApiError('ApiError', response.data.text, 'Error updating field: ' + response.data.text);
        }
    }

    /**
     * Bestätigt einen Verkaufsauftrag oder nimmt die Bestätigung zurück
     * (record_type sales_order ↔ sales_order_intake) und hält fest, wie der
     * Kunde zugesagt hat. Der neue Bestätigungsstand landet direkt in data.
     *
     * @param {number} fakturaID - Auftrags-ID
     * @param {boolean} confirmed - true = bestätigen, false = zurücknehmen
     * @param {Object} [opts] - { channel, agreed_at (ms), note, suggestion_id, employee_id }
     * @return {Promise<Object>} { record_type, confirmation_status }
     */
    async function setOrderConfirmed(fakturaID, confirmed, opts = {}) {
        const response = await axios.post('/api/faktura/', {
            action: 'setOrderConfirmed',
            fakturaID,
            confirmed,
            channel: opts.channel || null,
            agreed_at: opts.agreed_at || null,
            note: opts.note || null,
            suggestion_id: opts.suggestion_id || null,
            employee_id: opts.employee_id || null,
        });

        if (response.data.success) {
            applyConfirmationStatus(fakturaID, response.data.payload);
            return response.data.payload;
        }
        throw new ApiError('ApiError', response.data.text, 'Error confirming order: ' + response.data.text);
    }

    /**
     * Verwirft einen Vorschlag der KI bzw. nimmt eine erkannte Absage zur Kenntnis
     *
     * @param {number} fakturaID - Auftrags-ID (zum Abgleich mit dem offenen Beleg)
     * @param {number} suggestionId - oe_confirmation_oserp.id
     * @param {number|null} employeeId - Mitarbeiter aus dem Store
     * @return {Promise<Object>} { confirmation_status }
     */
    async function dismissOrderConfirmation(fakturaID, suggestionId, employeeId) {
        const response = await axios.post('/api/faktura/', {
            action: 'dismissOrderConfirmation',
            id: suggestionId,
            employee_id: employeeId || null,
        });

        if (response.data.success) {
            applyConfirmationStatus(fakturaID, response.data.payload);
            return response.data.payload;
        }
        throw new ApiError('ApiError', response.data.text, 'Error dismissing suggestion: ' + response.data.text);
    }

    /** Antwort von setOrderConfirmed/dismissOrderConfirmation in den offenen Beleg übernehmen */
    function applyConfirmationStatus(fakturaID, payload) {
        if (!data.value?.common || Number(data.value.common.id) !== Number(fakturaID)) return;
        if (payload.record_type) data.value.common.record_type = payload.record_type;
        if (payload.confirmation_status) data.value.confirmation_status = payload.confirmation_status;
    }

    /**
     * Legt einen neuen Artikel in der parts Tabelle an
     *
     * @param {Object} partData - Artikel-Daten
     * @param {string} partData.description - Beschreibung (Pflicht)
     * @param {string} partData.part_type - 'part' oder 'service' (Pflicht)
     * @param {number} partData.buchungsgruppen_id - Buchungsgruppen-ID (Pflicht)
     * @param {string} partData.partnumber - Artikelnummer (optional)
     * @param {number} partData.sellprice - Verkaufspreis
     * @param {string} partData.unit - Einheit
     * @param {string} partData.notes - Langbeschreibung
     * @return {Promise<Object>}
     */
    async function createPart(partData) {
        const response = await axios.post('/api/parts/', {
            action: 'createPart',
            description: partData.description,
            part_type: partData.part_type,
            buchungsgruppen_id: partData.buchungsgruppen_id,
            partnumber: partData.partnumber || '',
            sellprice: partData.sellprice || 0,
            unit: partData.unit || 'Stck',
            notes: partData.notes || '',
            // Steuerzone und Belegdatum: das Backend liefert dazu das Buchungsziel
            // (Steuersatz) des neuen Artikels gleich mit
            taxzone_id: partData.taxzone_id ?? 0,
            transdate: partData.transdate || ''
        });

        if (response.data.success) {
            return response.data.payload;
        }
        else {
            throw new ApiError('ApiError', response.data.text, 'Error creating part: ' + response.data.text);
        }
    }

    /**
     * Laedt die Liste verfuegbarer Template-Sets
     *
     * @return {Promise<Object>} {activeSet, templateSets: [{name, label}], masterSets: [{name, label}]}
     */
    async function getTemplateList() {
        const response = await axios.post('/api/print/', {
            action: 'getTemplateList'
        });

        if (response.data.success) {
            return response.data.payload;
        }
        else {
            throw new ApiError('ApiError', response.data.text, 'Error fetching template list: ' + response.data.text);
        }
    }

    /**
     * Erstellt ein neues Template-Set durch Kopie eines Master-Sets
     *
     * @param {string} masterSet - Name des Master-Sets (RB, lxcars, marei, mersiha, rev-odt)
     * @param {string} newName - Name fuer das neue Template-Set
     * @return {Promise<Object>} {name, basedOn}
     */
    async function createTemplateSet(masterSet, newName) {
        const response = await axios.post('/api/print/', {
            action: 'createTemplateSet',
            masterSet: masterSet,
            newName: newName
        });

        if (response.data.success) {
            return response.data.payload;
        }
        else {
            throw new ApiError('ApiError', response.data.text, 'Error creating template set: ' + response.data.text);
        }
    }

    /**
     * Setzt das aktive Druckvorlagen-Set in den Firmen-Defaults
     *
     * Das Backend prueft dabei, ob das Verzeichnis wirklich existiert — anders
     * als beim generischen saveDefaults.
     *
     * @param {string} templateSet - Set-Name ('Standard') oder Pfad ('templates/oserp')
     * @return {Promise<Object>} {templateSet}
     */
    async function saveTemplateSet(templateSet) {
        const response = await axios.post('/api/print/', {
            action: 'saveTemplateSet',
            templateSet: templateSet
        });

        if (response.data.success) {
            return response.data.payload;
        }
        else {
            throw new ApiError('ApiError', response.data.text, 'Error saving template set: ' + response.data.text);
        }
    }

    /**
     * Generiert eine PDF-Vorschau und gibt eine Blob-URL zurueck
     *
     * @param {number} fakturaID - ID des Dokuments
     * @param {string} fakturaType - Typ: 'invoice', 'order'
     * @param {string|null} templateSet - Template-Set-Name oder null fuer Default
     * @return {Promise<string>} Blob-URL fuer window.open()
     */
    async function generatePDFPreview(fakturaID, fakturaType, templateSet = null, printerId = null) {
        const response = await axios.post('/api/print/', {
            action: 'generatePDF',
            fakturaID: fakturaID,
            fakturaType: fakturaType,
            templateSet: templateSet,
            printerId: printerId,
            'content-type': 'application/pdf'
        }, {
            responseType: 'blob'
        });

        // Backend setzt Content-Type auf JSON zurueck bei Fehlern
        if (response.data.type === 'application/json') {
            const text = await response.data.text();
            const errorData = JSON.parse(text);
            const debugInfo = errorData.debug ? '\n\n' + errorData.debug : '';
            throw new ApiError('ApiError', errorData.text || 'PDF generation failed', debugInfo);
        }

        return URL.createObjectURL(new Blob([response.data], { type: 'application/pdf' }));
    }

    /**
     * Generiert eine PDF und gibt sie als Base64-String zurueck (fuer E-Mail-Anhang)
     *
     * @param {number} fakturaID - ID des Dokuments
     * @param {string} fakturaType - Typ: 'invoice', 'order', 'quotation', 'delivery_order'
     * @param {string|null} templateSet - Template-Set-Name oder null fuer Default
     * @param {number|null} printerId - Drucker, dessen Vorlagen-Kürzel die Variante bestimmt (wie beim Drucken)
     * @return {Promise<string>} Base64-kodierter PDF-Inhalt
     */
    async function generatePDFBase64(fakturaID, fakturaType, templateSet = null, printerId = null) {
        const response = await axios.post('/api/print/', {
            action: 'generatePDF',
            fakturaID: fakturaID,
            fakturaType: fakturaType,
            templateSet: templateSet,
            printerId: printerId,
            'content-type': 'application/pdf'
        }, {
            responseType: 'blob'
        });

        if (response.data.type === 'application/json') {
            const text = await response.data.text();
            const errorData = JSON.parse(text);
            const debugInfo = errorData.debug ? '\n\n' + errorData.debug : '';
            throw new ApiError('ApiError', errorData.text || 'PDF generation failed', debugInfo);
        }

        // Blob zu Base64 konvertieren
        return new Promise((resolve, reject) => {
            const reader = new FileReader();
            reader.onload = () => {
                // data:application/pdf;base64,... → nur den Base64-Teil extrahieren
                const base64 = reader.result.split(',')[1];
                resolve(base64);
            };
            reader.onerror = reject;
            reader.readAsDataURL(response.data);
        });
    }

    /**
     * Sendet ein Dokument an einen Drucker
     *
     * @param {number} fakturaID - ID des Dokuments
     * @param {string} fakturaType - Typ: 'invoice', 'order'
     * @param {string|null} templateSet - Template-Set-Name oder null fuer Default
     * @param {number} printerId - ID des Druckers
     * @return {Promise<Object>}
     */
    async function printToPrinter(fakturaID, fakturaType, templateSet = null, printerId, copies = 1) {
        const response = await axios.post('/api/print/', {
            action: 'printToPrinter',
            fakturaID: fakturaID,
            fakturaType: fakturaType,
            templateSet: templateSet,
            printerId: printerId,
            copies: copies
        });

        if (response.data.success) {
            return response.data;
        }
        else {
            throw new ApiError('ApiError', response.data.text, 'Error printing: ' + response.data.text);
        }
    }

    /**
     * Sendet einen Betrag an das gekoppelte SumUp-Kartenterminal (Cloud API).
     * Liefert synchron nur die Bestätigung, dass der Checkout am Terminal
     * gestartet wurde, samt client_transaction_id – das Ergebnis wird mit
     * getSumupCheckoutStatus() abgefragt.
     *
     * @param {number} amount - Zu kassierender Betrag (brutto)
     * @param {Object} [opts] - { fakturaID, currency, description, employeeId }
     * @return {Promise<Object>} { client_transaction_id, reader_name, amount }
     */
    async function sendSumupCheckout(amount, { fakturaID = null, currency = 'EUR', description = '', employeeId = null } = {}) {
        const response = await axios.post('/api/payment/', {
            action: 'sumupCheckout',
            amount: amount,
            fakturaID: fakturaID,
            currency: currency,
            description: description,
            employee_id: employeeId
        });

        if (response.data.success) {
            return response.data.payload;
        }
        else {
            // Backend liefert den Fehlercode in text und die lesbare SumUp-Meldung in payload
            throw new ApiError('ApiError', response.data.text, typeof response.data.payload === 'string' ? response.data.payload : response.data.text);
        }
    }

    /**
     * Fragt das Ergebnis eines laufenden Terminal-Checkouts ab (Polling).
     *
     * @param {string} clientTransactionId - Kennung aus sendSumupCheckout()
     * @return {Promise<Object>} { status: pending|successful|failed|cancelled, reader_state, transaction_code, card_type, amount }
     */
    async function getSumupCheckoutStatus(clientTransactionId) {
        const response = await axios.post('/api/payment/', {
            action: 'sumupCheckoutStatus',
            client_transaction_id: clientTransactionId
        });

        if (response.data.success) {
            return response.data.payload;
        }
        else {
            throw new ApiError('ApiError', response.data.text, typeof response.data.payload === 'string' ? response.data.payload : response.data.text);
        }
    }

    /**
     * Gleicht die noch nicht geklärten Checkouts einer Rechnung mit SumUp ab
     * (Aufruf beim Öffnen, wenn getFakturaData card_unresolved > 0 liefert).
     *
     * @param {number} fakturaID - ar.id der Rechnung
     * @return {Promise<Object>} { new_payments: [...], card_payments: [...] }
     */
    async function syncSumupCheckouts(fakturaID) {
        const response = await axios.post('/api/payment/', {
            action: 'sumupSyncCheckouts',
            fakturaID: fakturaID
        });

        if (response.data.success) {
            return response.data.payload;
        }
        else {
            throw new ApiError('ApiError', response.data.text, typeof response.data.payload === 'string' ? response.data.payload : response.data.text);
        }
    }

    /**
     * Bricht den laufenden Checkout am Terminal ab.
     *
     * @param {string} clientTransactionId - Kennung aus sendSumupCheckout()
     * @return {Promise<Object>}
     */
    async function terminateSumupCheckout(clientTransactionId) {
        const response = await axios.post('/api/payment/', {
            action: 'sumupTerminate',
            client_transaction_id: clientTransactionId
        });

        if (response.data.success) {
            return response.data.payload;
        }
        else {
            throw new ApiError('ApiError', response.data.text, typeof response.data.payload === 'string' ? response.data.payload : response.data.text);
        }
    }

    /**
     * Konvertiert ein Dokument in einen anderen Dokumenttyp
     * (z.B. Angebot → Auftrag, Auftrag → Rechnung)
     *
     * @param {number} sourceId - ID des Quelldokuments
     * @param {string} sourceType - Quelltyp (order, quotation, invoice, ...)
     * @param {string} targetType - Zieltyp (order, quotation, invoice, ...)
     * @return {Promise<Object>} { id: number, fakturaType: string }
     */
    async function convertFaktura(sourceId, sourceType, targetType) {
        const response = await axios.post('/api/faktura/', {
            action: 'convertFaktura',
            sourceId: sourceId,
            sourceType: sourceType,
            targetType: targetType
        });

        if (response.data.success) {
            return response.data.payload;
        }
        else {
            throw new ApiError('ApiError', response.data.text, 'Error converting faktura: ' + response.data.text);
        }
    }

    // =========================================================================
    // VORLAGENEDITOR (backend/api/print/template_designer.php, nur Administrator)
    // =========================================================================

    /**
     * Ruft eine Aktion des Vorlageneditors auf
     *
     * @param {string} action - Aktionsname
     * @param {Object} data - Parameter
     * @returns {Object} payload
     * @throws {ApiError} code = Fehlercode des Backends, message = Meldung, debug = Details
     */
    async function designerCall(action, data = {}) {
        const response = await axios.post('/api/print/', { action, ...data });
        if (response.data.success) {
            return response.data.payload;
        }
        // resultInfo(false, CODE, Meldung, Details): text = Code, payload = lesbare Meldung
        const payload = response.data.payload;
        const err = new ApiError('ApiError', response.data.text || 'UNKNOWN_ERROR',
            typeof payload === 'string' && payload ? payload : (response.data.text || 'UNKNOWN_ERROR'));
        err.debug = response.data.debug || '';
        throw err;
    }

    /** Designs, Versionen, Belegarten, Bilder und Beispieldaten eines Vorlagensatzes */
    const designerLoad = (params = {}) => designerCall('getTemplateDesigner', params);
    /** Speichert Designs und schreibt die .tex-Dateien; designs: [{documentType, design}] */
    const designerSave = (templateSet, designs, alsoKfz = false) =>
        designerCall('saveTemplateDesigns', { templateSet, designs, alsoKfz });
    /** Design-JSON einer älteren Version */
    const designerVersion = (id) => designerCall('getTemplateDesignVersion', { id });
    /** Entfernt das Design einer Belegart und holt die gesicherte Handvorlage zurück */
    const designerRemove = (templateSet, documentType) =>
        designerCall('removeTemplateDesign', { templateSet, documentType });
    /** Legt ein Bild im Vorlagensatz ab; dataUrl = data:image/png;base64,... */
    const designerUploadImage = (templateSet, filename, dataUrl) =>
        designerCall('uploadTemplateDesignImage', { templateSet, filename, dataUrl });

    /**
     * Rendert ein Design als PDF-Vorschau und gibt eine Blob-URL zurück
     *
     * @param {string} templateSet - Vorlagensatz
     * @param {string} documentType - Belegart
     * @param {Object} design - Design-JSON (auch ungespeichert)
     * @param {number|null} documentId - Beleg für die Vorschau, sonst der neueste
     * @return {Promise<string>} Blob-URL für iframe/window.open()
     */
    async function designerPreview(templateSet, documentType, design, documentId = null) {
        const response = await axios.post('/api/print/', {
            action: 'previewTemplateDesign',
            templateSet,
            documentType,
            design,
            documentId,
            'content-type': 'application/pdf'
        }, { responseType: 'blob' });

        if (response.data.type === 'application/json') {
            const errorData = JSON.parse(await response.data.text());
            const err = new ApiError('ApiError', errorData.text || 'PDF_ERROR',
                typeof errorData.payload === 'string' && errorData.payload ? errorData.payload : (errorData.text || 'PDF_ERROR'));
            err.debug = errorData.debug || '';
            throw err;
        }
        return URL.createObjectURL(new Blob([response.data], { type: 'application/pdf' }));
    }

    /**
     * Vorschau als gerasterte Seiten (Browser ohne PDF-Anzeige)
     *
     * @return {Promise<string[]>} data:-URLs der Seiten
     */
    async function designerPreviewPages(templateSet, documentType, design, documentId = null) {
        const r = await designerCall('previewTemplateDesign', { templateSet, documentType, design, documentId, format: 'png' });
        return (r.pages || []).map(p => 'data:image/png;base64,' + p);
    }

    // Quelltext: vorhandene Vorlagendateien des Satzes
    /** Dateien des Vorlagensatzes mit Art und Belegart */
    const designerFiles = (templateSet) => designerCall('getTemplateFiles', { templateSet });
    /** Inhalt und \\newcommand-Werte einer Datei */
    const designerFile = (templateSet, path) => designerCall('getTemplateFile', { templateSet, path });
    /** Speichert eine Datei (Sicherung .bak-<Zeit> des alten Stands) */
    const designerSaveFile = (templateSet, path, content) => designerCall('saveTemplateFile', { templateSet, path, content });

    /**
     * Rendert eine (ungespeicherte) Vorlagendatei als PDF-Vorschau (Blob-URL)
     */
    async function designerPreviewFile(templateSet, path, content, documentType = null, documentId = null) {
        const response = await axios.post('/api/print/', {
            action: 'previewTemplateFile', templateSet, path, content, documentType, documentId,
            'content-type': 'application/pdf'
        }, { responseType: 'blob' });
        if (response.data.type === 'application/json') {
            const errorData = JSON.parse(await response.data.text());
            const err = new ApiError('ApiError', errorData.text || 'PDF_ERROR',
                typeof errorData.payload === 'string' && errorData.payload ? errorData.payload : (errorData.text || 'PDF_ERROR'));
            err.debug = errorData.debug || '';
            throw err;
        }
        return URL.createObjectURL(new Blob([response.data], { type: 'application/pdf' }));
    }

    /** Vorschau einer Vorlagendatei als gerasterte Seiten */
    async function designerPreviewFilePages(templateSet, path, content, documentType = null, documentId = null) {
        const r = await designerCall('previewTemplateFile', { templateSet, path, content, documentType, documentId, format: 'png' });
        return (r.pages || []).map(p => 'data:image/png;base64,' + p);
    }

    /**
     * Holt ein Bild des Vorlagensatzes als Blob-URL (für die Anzeige im Editor)
     *
     * @param {string} templateSet - Vorlagensatz
     * @param {string} path - Relativer Pfad im Set
     * @return {Promise<string|null>} Blob-URL oder null, wenn das Bild nicht lesbar ist
     */
    async function designerImageUrl(templateSet, path) {
        const response = await axios.post('/api/print/', {
            action: 'getTemplateDesignImage',
            templateSet,
            path
        }, { responseType: 'blob' });
        if (response.data.type === 'application/json') return null;
        return URL.createObjectURL(response.data);
    }

    return {
        fetchFakturaData,
        fetchParts,
        saveFakturaData,
        createFaktura,
        convertFaktura,
        deleteFakturaItem,
        deleteFaktura,
        createFakturaItem,
        replaceFakturaItemArticle,
        saveItemAsNewPart,
        importSilverDATItems,
        analyzeGutachten,
        applyGutachten,
        reviewGutachten,
        getGutachtenReview,
        markGutachtenReviewCommunicated,
        warmAagToken,
        updateFakturaItems,
        updateFakturaField,
        setOrderConfirmed,
        dismissOrderConfirmation,
        updatePart,
        createPart,
        getTemplateList,
        createTemplateSet,
        saveTemplateSet,
        designerLoad,
        designerSave,
        designerVersion,
        designerRemove,
        designerUploadImage,
        designerPreview,
        designerPreviewPages,
        designerFiles,
        designerFile,
        designerSaveFile,
        designerPreviewFile,
        designerPreviewFilePages,
        designerImageUrl,
        generatePDFPreview,
        generatePDFBase64,
        printToPrinter,
        sendSumupCheckout,
        getSumupCheckoutStatus,
        terminateSumupCheckout,
        syncSumupCheckouts,
        data
    };
});