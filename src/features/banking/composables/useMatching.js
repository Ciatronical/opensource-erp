// src/features/banking/composables/useMatching.js

import { ref } from 'vue'
import axios from 'axios'

const API_URL = '/api/banking/'

/**
 * Composable fuer Zuordnungs-Operationen
 */
export function useMatching() {

    const loading = ref(false)
    const openInvoices = ref([])
    const autoMatches = ref([])
    const matchingRules = ref([])

    // ═══════════════════════════════════════════════
    // OFFENE POSTEN
    // ═══════════════════════════════════════════════

    async function fetchMatchCandidates(transactionId) {
        loading.value = true
        try {
            const response = await axios.post(API_URL, {
                action: 'getMatchCandidatesForTransaction',
                transaction_id: transactionId
            })
            if (response.data.success) {
                return response.data.payload
            }
            throw new Error(response.data.text)
        } finally {
            loading.value = false
        }
    }

    async function fetchOpenInvoices(type = 'all', search = '') {
        loading.value = true
        try {
            const response = await axios.post(API_URL, {
                action: 'getOpenInvoicesForMatching',
                type: type,
                search: search
            })
            if (response.data.success) {
                openInvoices.value = response.data.payload.invoices || []
            }
        } finally {
            loading.value = false
        }
    }

    // ═══════════════════════════════════════════════
    // AUTO-MATCHING
    // ═══════════════════════════════════════════════

    async function runAutoMatch(bankAccountId) {
        loading.value = true
        try {
            const response = await axios.post(API_URL, {
                action: 'runAutoMatch',
                bank_account_id: bankAccountId
            })
            if (response.data.success) {
                autoMatches.value = response.data.payload.matches || []
                return autoMatches.value
            }
            throw new Error(response.data.text)
        } finally {
            loading.value = false
        }
    }

    // ═══════════════════════════════════════════════
    // ZUORDNUNG
    // ═══════════════════════════════════════════════

    async function matchTransaction(bankTransactionId, targetType, targetId) {
        const response = await axios.post(API_URL, {
            action: 'matchTransaction',
            bank_transaction_id: bankTransactionId,
            target_type: targetType,
            target_id: targetId
        })
        if (!response.data.success) {
            throw new Error(response.data.payload || response.data.text)
        }
    }

    async function unbookTransaction(bankTransactionId) {
        const response = await axios.post(API_URL, {
            action: 'unbookTransaction',
            bank_transaction_id: bankTransactionId
        })
        if (!response.data.success) {
            throw new Error(response.data.payload || response.data.text)
        }
    }

    // Sammelbuchung: ein Umsatz gegen mehrere Belege (Rechnungen und
    // Gutschriften, AR und/oder AP). targets = [{target_type, target_id}]
    async function bookTransactionMultiple(transactionId, targets, bankAccountId) {
        const response = await axios.post(API_URL, {
            action: 'bookTransactionMultipleInvoices',
            transaction_id: transactionId,
            targets: targets,
            bank_account_id: bankAccountId
        })
        if (!response.data.success) {
            throw new Error(response.data.payload || response.data.text)
        }
        return response.data.payload
    }

    async function unmatchTransaction(bankTransactionId) {
        const response = await axios.post(API_URL, {
            action: 'unmatchTransaction',
            bank_transaction_id: bankTransactionId
        })
        if (!response.data.success) {
            throw new Error(response.data.payload || response.data.text)
        }
    }

    async function bookMatchedTransactions(transactionIds, bankAccountId) {
        const response = await axios.post(API_URL, {
            action: 'bookMatchedTransactions',
            transaction_ids: transactionIds,
            bank_account_id: bankAccountId
        })
        if (response.data.success) {
            return response.data.payload
        }
        throw new Error(response.data.payload || response.data.text)
    }

    // Aus einem offenen Bankumsatz direkt eine Eingangsrechnung anlegen und
    // sofort als bezahlt verbuchen (payload: {bank_transaction_id, vendor_id,
    // expense_chart_id|debit_account, rate, invnumber?, notes?})
    // ── Umsatz ohne Beleg auf ein Konto buchen (Dialogbuchung) ──────────────
    async function fetchChartBookingOptions(transactionId) {
        const response = await axios.post(API_URL, { action: 'getChartBookingOptions', bank_transaction_id: transactionId })
        if (response.data.success) return response.data.payload
        throw new Error(response.data.payload || response.data.text)
    }

    async function bookTransactionToChart(payload) {
        const response = await axios.post(API_URL, { action: 'bookTransactionToChart', ...payload })
        if (response.data.success) return response.data.payload
        throw new Error(typeof response.data.payload === 'string' ? response.data.payload : response.data.text)
    }

    async function linkTransactionToGl(transactionId, accTransId) {
        const response = await axios.post(API_URL, { action: 'linkTransactionToGl', bank_transaction_id: transactionId, acc_trans_id: accTransId })
        if (response.data.success) return response.data.payload
        throw new Error(typeof response.data.payload === 'string' ? response.data.payload : response.data.text)
    }

    // ── Gebuchte Vorgänge ansehen und ändern ────────────────────────────────
    async function fetchBookingDetail(params) {
        const response = await axios.post(API_URL, { action: 'getBookingDetail', ...params })
        if (response.data.success) return response.data.payload
        throw new Error(typeof response.data.payload === 'string' ? response.data.payload : response.data.text)
    }

    async function updateChartBooking(payload) {
        const response = await axios.post(API_URL, { action: 'updateChartBooking', ...payload })
        if (response.data.success) return response.data.payload
        throw new Error(typeof response.data.payload === 'string' ? response.data.payload : response.data.text)
    }

    async function updateApFromBankTransaction(payload) {
        const response = await axios.post(API_URL, { action: 'updateApFromBankTransaction', ...payload })
        if (response.data.success) return response.data.payload
        throw new Error(typeof response.data.payload === 'string' ? response.data.payload : response.data.text)
    }

    async function createApFromBankTransaction(payload) {
        const response = await axios.post(API_URL, {
            action: 'createApFromBankTransaction',
            ...payload
        })
        if (response.data.success) {
            return response.data.payload
        }
        throw new Error(typeof response.data.payload === 'string' ? response.data.payload : response.data.text)
    }

    // Einen Umsatz auf mehrere Rechnungen, Gutschriften und Konten aufteilen
    // (payload: {bank_transaction_id, entries}, siehe split_booking.php)
    async function bookTransactionSplit(payload) {
        const response = await axios.post(API_URL, { action: 'bookTransactionSplit', ...payload })
        if (response.data.success) return response.data.payload
        throw new Error(typeof response.data.payload === 'string' ? response.data.payload : response.data.text)
    }

    // Aufwandskonto + Steuersatz fuer einen Lieferanten vorschlagen (gelernte
    // Regel > zuletzt benutztes Konto > Hausstandard aus den Einstellungen)
    // Lieferant/Kunde zu einem Umsatz (für den direkt geöffneten AP-Dialog;
    // der Buchungsdialog bekommt den Kontakt schon mit den Kandidaten)
    // type 'vendor': nur Lieferanten, auch bei Geldeingang (Rückzahlung)
    async function suggestTransactionContact(transactionId, type = undefined) {
        const response = await axios.post(API_URL, {
            action: 'suggestTransactionContact',
            transaction_id: transactionId,
            type: type
        })
        return response.data.success ? (response.data.payload.contact ?? null) : null
    }

    async function suggestExpenseAccount(vendorId) {
        const response = await axios.post(API_URL, {
            action: 'suggestExpenseAccount',
            vendor_id: vendorId
        })
        if (response.data.success) {
            return response.data.payload
        }
        return { account: null, rate: 19 }
    }

    // ═══════════════════════════════════════════════
    // REGELN
    // ═══════════════════════════════════════════════

    async function fetchMatchingRules(bankAccountId = null) {
        const response = await axios.post(API_URL, {
            action: 'getMatchingRules',
            bank_account_id: bankAccountId
        })
        if (response.data.success) {
            matchingRules.value = response.data.payload.rules || []
        }
    }

    async function saveMatchingRule(rule) {
        const response = await axios.post(API_URL, {
            action: 'saveMatchingRule',
            rule: rule
        })
        if (!response.data.success) {
            throw new Error(response.data.payload || response.data.text)
        }
    }

    async function deleteMatchingRule(ruleId) {
        const response = await axios.post(API_URL, {
            action: 'deleteMatchingRule',
            rule_id: ruleId
        })
        if (!response.data.success) {
            throw new Error(response.data.text)
        }
    }

    return {
        loading,
        openInvoices,
        autoMatches,
        matchingRules,

        fetchMatchCandidates,
        unbookTransaction,
        bookTransactionMultiple,
        fetchOpenInvoices,
        runAutoMatch,
        matchTransaction,
        unmatchTransaction,
        bookMatchedTransactions,
        createApFromBankTransaction,
        bookTransactionSplit,
        fetchChartBookingOptions,
        bookTransactionToChart,
        linkTransactionToGl,
        fetchBookingDetail,
        updateChartBooking,
        updateApFromBankTransaction,
        suggestExpenseAccount,
        suggestTransactionContact,

        fetchMatchingRules,
        saveMatchingRule,
        deleteMatchingRule
    }
}
