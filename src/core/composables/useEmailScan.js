// src/core/composables/useEmailScan.js
//
// Anhang einer E-Mail (Bild oder PDF) an den Fahrzeugscheinscanner geben (nur mit
// LxCars) und gleich zum Anlegen des Fahrzeugs wechseln — Gegenstück zu
// useWhatsAppScan für das E-Mail-Programm. Die Adresse des Absenders geht mit
// (useScanHandover) und landet in den Halterdaten.

import { reactive, computed } from 'vue'
import axios from 'axios'
import { useI18n } from 'vue-i18n'
import { useRouter } from 'vue-router'
import { oserpStore } from '@/core/stores/oserp.store.js'
import * as toast from '@/core/utils/toasts.js'
import { rememberScanContact } from '@/core/composables/useScanHandover.js'

/** Der Scanner nimmt Bilder (JPEG, PNG) und PDF */
const SCAN_TYPES = ['application/pdf', 'image/jpeg', 'image/png']
const SCAN_EXTENSION = /\.(pdf|jpe?g|png)$/i

export function useEmailScan() {
    const { t } = useI18n()
    const router = useRouter()
    const oserp = oserpStore()

    const scanEnabled = computed(() => oserp.isLxCars())
    /** Ladeanzeige je Anhang (Schlüssel: scanKey) */
    const scanning = reactive({})

    // Wörter, die eine Datei als „kein Fahrzeugschein“ ausweisen (Rechnung, Angebot …):
    // Firmenkonfiguration → LxCars, defaults_oserp.lxcars_scan_exclude_keywords, kommagetrennt
    const excludeKeywords = computed(() => oserp.getClientDefaultValue('lxcars_scan_exclude_keywords', '')
        .split(',').map(word => word.trim().toLowerCase()).filter(Boolean))

    const scanKey = att => `${att.filename}|${att.size}`

    /**
     * Lässt sich der Anhang scannen? Nur Bilder und PDF, deren Dateiname keines der
     * Ausschlusswörter enthält. Manche Programme schicken Bilder ohne passenden
     * Typ — dann zählt die Endung.
     */
    function canScan(att) {
        if (!scanEnabled.value || !att?.content_base64) return false
        const name = (att.filename || '').toLowerCase()
        if (excludeKeywords.value.some(word => name.includes(word))) return false
        const type = (att.content_type || '').toLowerCase().split(';')[0].trim()
        return SCAN_TYPES.includes(type) || SCAN_EXTENSION.test(name)
    }

    /**
     * Anhang erkennen lassen und den Scan zum Anlegen des Fahrzeugs öffnen
     * @param {object} att Anhang der Nachricht
     * @param {{email?: string, name?: string}|null} sender Absender der Nachricht — wird Halter-E-Mail, wenn dort keine steht
     */
    async function scan(att, sender = null) {
        const key = scanKey(att)
        if (scanning[key]) return
        scanning[key] = true
        try {
            const resp = await axios.post('/api/lxcars/', {
                action: 'scanEmailAttachment',
                content_base64: att.content_base64,
                content_type: att.content_type || '',
                filename: att.filename || '',
            })
            if (resp.data.success) {
                const { plate, scan_id } = resp.data.payload || {}
                if (sender?.email) rememberScanContact(scan_id, { source: 'email', email: sender.email, name: sender.name || '' })
                toast.success(plate ? t('EmailView.scan.successPlate', { plate }) : t('EmailView.scan.success'))
                router.push({ name: 'car-new-from-scan', query: scan_id ? { scan: scan_id } : {} })
            } else {
                const message = typeof resp.data.payload === 'string' ? resp.data.payload : ''
                toast.error(t('EmailView.scan.error'), { text: message })
            }
        } catch {
            toast.error(t('EmailView.scan.error'))
        } finally {
            delete scanning[key]
        }
    }

    return { scanEnabled, scanning, scanKey, canScan, scan }
}
