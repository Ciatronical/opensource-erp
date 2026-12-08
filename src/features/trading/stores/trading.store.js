// src/features/trading/stores/trading.store.js

import { defineStore } from 'pinia'
import { ref } from 'vue'
import axios from 'axios'

/**
 * Zustand der Erweiterung „KI-Trading“
 *
 * Dashboard und Startseiten-Kachel lesen dieselben Kennzahlen (summary) —
 * einmal geladen, von beiden benutzt.
 */
export const tradingStore = defineStore('tradingStore', () => {
    const summary = ref(null)
    const dashboard = ref(null)
    const ai_info = ref(null)
    const loading = ref(false)

    async function call(action, data = {}) {
        const response = await axios.post('/api/trading/', { action, ...data })
        if (!response.data.success) {
            throw new Error(response.data.payload || response.data.text || action)
        }
        return response.data.payload?.results ?? null
    }

    async function loadSummary() {
        summary.value = await call('getTradingSummary')
        return summary.value
    }

    // silent: Nachladen im Hintergrund (Live-Meldung) — ohne Ladeanzeige
    async function loadDashboard(days = 180, silent = false) {
        if (!silent) loading.value = true
        try {
            dashboard.value = await call('getTradingDashboard', { days })
            summary.value = dashboard.value?.summary ?? summary.value
            return dashboard.value
        } finally {
            if (!silent) loading.value = false
        }
    }

    async function loadAiInfo() {
        ai_info.value = await call('getTradingAiInfo')
        return ai_info.value
    }

    return { summary, dashboard, ai_info, loading, call, loadSummary, loadDashboard, loadAiInfo }
})
