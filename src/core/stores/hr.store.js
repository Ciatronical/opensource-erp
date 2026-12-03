// src/core/stores/hr.store.js

import { defineStore } from 'pinia'
import axios from 'axios'
import { ApiError } from '@/core/utils/error.js'

export const hrStore = defineStore('hrStore', () => {

    async function post(action, payload = {}) {
        const response = await axios.post('/api/hr/', { action, ...payload })
        if (!response.data.success) {
            throw new ApiError('ApiError', response.data.text, typeof response.data.payload === 'string' ? response.data.payload : '')
        }
        return response.data.payload
    }

    // Dashboard
    async function fetchDashboard(employee_id) {
        return (await post('getHrDashboard', { employee_id })).result
    }

    // Gehaltseinstellungen
    async function fetchSalarySettings() {
        return (await post('getSalarySettings')).result.employees
    }

    async function saveSalarySettings(data) {
        return await post('saveSalarySettings', data)
    }

    // Lohnabrechnungsläufe
    async function fetchPayrollRuns() {
        return (await post('getPayrollRuns')).result.runs
    }

    async function fetchPayrollRun(id) {
        return (await post('getPayrollRun', { id })).result
    }

    async function createPayrollRun(data) {
        return await post('createPayrollRun', data)
    }

    async function updatePayrollItem(data) {
        return await post('updatePayrollItem', data)
    }

    async function finalizePayrollRun(id, employee_id) {
        return await post('finalizePayrollRun', { id, employee_id })
    }

    async function deletePayrollRun(id) {
        return await post('deletePayrollRun', { id })
    }

    // Urlaubsplanung
    async function fetchVacationOverview(year) {
        return (await post('getVacationOverview', { year })).result
    }

    async function saveVacationRequest(data) {
        return await post('saveVacationRequest', data)
    }

    async function approveVacationRequest(id, employee_id) {
        return await post('approveVacationRequest', { id, employee_id })
    }

    async function rejectVacationRequest(id, employee_id, rejection_reason) {
        return await post('rejectVacationRequest', { id, employee_id, rejection_reason })
    }

    async function deleteVacationRequest(id, employee_id) {
        return await post('deleteVacationRequest', { id, employee_id })
    }

    async function saveVacationEntitlement(data) {
        return await post('saveVacationEntitlement', data)
    }

    // Lohnsteuer-PAP
    async function fetchLohnsteuerTableStatus() {
        return (await post('getLohnsteuerTableStatus')).result
    }

    async function buildLohnsteuerTable(data) {
        return await post('buildLohnsteuerTable', data)
    }

    async function fetchLohnsteuerTable(year, steuerklasse) {
        return (await post('getLohnsteuerTable', { year, steuerklasse })).result
    }

    async function calculatePayrollTaxes(run_id, kirchensteuer = false, year = null) {
        return await post('calculatePayrollTaxes', { run_id, kirchensteuer, year })
    }

    async function previewLohnsteuer(data) {
        return await post('previewLohnsteuer', data)
    }

    // Leistung (LxCars): Mechaniker-Kennzahlen, eine Abfrage für alle Mechaniker
    async function fetchMechanicPerformance(params) {
        const response = await axios.post('/api/lxcars/', { action: 'getMechanicPerformance', ...params })
        if (!response.data.success) {
            throw new ApiError('ApiError', response.data.text)
        }
        return response.data.payload.result
    }

    // Regelarbeitszeit (Sollstunden je Wochentag) eines Mitarbeiters speichern
    async function saveEmployeeWorkHours(params) {
        const response = await axios.post('/api/lxcars/', { action: 'saveEmployeeWorkHours', ...params })
        if (!response.data.success) {
            throw new ApiError('ApiError', response.data.text)
        }
        return response.data.payload
    }

    // ── Personalverwaltung: Fragebogen, Personalakte, Schreiben ──
    // employee_id ist hier immer der Mitarbeiter, dessen Akte bearbeitet wird.

    async function fetchPersonnelOverview(include_inactive = false) {
        return (await post('getPersonnelOverview', { include_inactive })).results
    }

    async function fetchPersonnelFile(employee_id) {
        return (await post('getPersonnelFile', { employee_id })).results
    }

    async function savePersonnelData(employee_id, data) {
        return (await post('savePersonnelData', { employee_id, data })).results
    }

    async function fetchPersonnelQuestionnairePdf(employee_id, blank = false) {
        return (await post('getPersonnelQuestionnairePdf', { employee_id, blank })).results
    }

    // Mitarbeiter einstellen: legt Mitarbeiter, Stammdaten, Gehalt und Urlaub an
    async function hirePersonnelEmployee(data, brutto, steuerklasse) {
        return (await post('hirePersonnelEmployee', { data, brutto, steuerklasse })).results
    }

    // Personalstammblatt; file = true legt es zusätzlich in der Akte ab
    async function fetchPersonnelMasterSheetPdf(employee_id, file = false) {
        return (await post('getPersonnelMasterSheetPdf', { employee_id, file })).results
    }

    // Mehrere abgelegte PDF als ein Druckstück, wahlweise mit vorausgefülltem Fragebogen
    async function fetchPersonnelDocumentsPdf(ids, questionnaire_employee_id = 0) {
        return (await post('getPersonnelDocumentsPdf', { ids, questionnaire_employee_id })).results
    }

    async function fetchPersonnelExport(include_inactive = false) {
        return (await post('getPersonnelExport', { include_inactive })).results
    }

    // Benutzerkonto als Mitarbeiter führen oder ausnehmen (Wandanzeige …)
    async function savePersonnelStaff(employee_id, is_staff) {
        return (await post('savePersonnelStaff', { employee_id, is_staff })).results
    }

    async function fetchPersonnelPlaceholders() {
        return (await post('getPersonnelPlaceholders')).results
    }

    // Orte zu einer Postleitzahl (Tabelle zipcode_location_oserp)
    async function lookupZipcode(zipcode) {
        const response = await axios.post('/api/customer_vendor/', { action: 'lookupZipcode', zipcode })
        return response.data.success ? (response.data.payload.cities || []) : []
    }

    // Upload als multipart: der Axios-Interceptor lässt FormData unangetastet
    async function uploadPersonnelDocument(fields, file) {
        const formData = new FormData()
        formData.append('action', 'uploadPersonnelDocument')
        Object.entries(fields).forEach(([key, value]) => formData.append(key, value ?? ''))
        formData.append('file', file)
        const response = await axios.post('/api/hr/', formData)
        if (!response.data.success) {
            throw new ApiError('ApiError', response.data.text, typeof response.data.payload === 'string' ? response.data.payload : '')
        }
        return response.data.payload.results
    }

    async function updatePersonnelDocument(data) {
        return (await post('updatePersonnelDocument', data)).results
    }

    async function deletePersonnelDocument(id) {
        return await post('deletePersonnelDocument', { id })
    }

    function personnelDocumentUrl(id, download = false) {
        return '/api/hr/?action=getPersonnelDocument&id=' + encodeURIComponent(id) + (download ? '&download=1' : '')
    }

    async function savePersonnelTemplate(data) {
        return (await post('savePersonnelTemplate', data)).results
    }

    async function deletePersonnelTemplate(id) {
        return await post('deletePersonnelTemplate', { id })
    }

    // receipt_date: Zugang einer Kündigung — Grundlage der berechneten Kündigungsfrist
    async function fetchPersonnelLetterDraft(employee_id, template, receipt_date = '') {
        return (await post('getPersonnelLetterDraft', {
            employee_id, template_id: template.id || 0, default_key: template.id ? '' : template.default_key, receipt_date
        })).results
    }

    async function fetchPersonnelLetterPdf(employee_id, letter) {
        return (await post('getPersonnelLetterPdf', { employee_id, letter })).results
    }

    // apply: Stammdaten, die das Schreiben mitschreibt (z. B. Austrittsdatum)
    async function savePersonnelLetter(employee_id, category, title, letter, apply = {}) {
        return (await post('savePersonnelLetter', { employee_id, category, title, letter, apply })).results
    }

    return {
        fetchDashboard,
        fetchSalarySettings, saveSalarySettings,
        fetchPayrollRuns, fetchPayrollRun, createPayrollRun,
        updatePayrollItem, finalizePayrollRun, deletePayrollRun,
        fetchVacationOverview, saveVacationRequest,
        approveVacationRequest, rejectVacationRequest, deleteVacationRequest,
        saveVacationEntitlement,
        fetchLohnsteuerTableStatus, buildLohnsteuerTable, fetchLohnsteuerTable,
        calculatePayrollTaxes, previewLohnsteuer,
        fetchMechanicPerformance, saveEmployeeWorkHours,
        fetchPersonnelOverview, fetchPersonnelFile, savePersonnelData, fetchPersonnelQuestionnairePdf,
        uploadPersonnelDocument, updatePersonnelDocument, deletePersonnelDocument, personnelDocumentUrl,
        savePersonnelTemplate, deletePersonnelTemplate, savePersonnelStaff,
        fetchPersonnelLetterDraft, fetchPersonnelLetterPdf, savePersonnelLetter,
        hirePersonnelEmployee, fetchPersonnelMasterSheetPdf, fetchPersonnelDocumentsPdf,
        fetchPersonnelExport, fetchPersonnelPlaceholders, lookupZipcode
    }
})
