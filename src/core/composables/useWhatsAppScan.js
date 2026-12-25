// src/core/composables/useWhatsAppScan.js
//
// Bild oder PDF aus einer WhatsApp-Nachricht an den Fahrzeugscheinscanner geben
// (nur mit LxCars) und gleich zum Anlegen des Fahrzeugs wechseln. Die Rufnummer des
// Absenders geht mit (useScanHandover) und landet in den Halterdaten.

import { reactive, computed } from 'vue'
import axios from 'axios'
import { useI18n } from 'vue-i18n'
import { useRouter } from 'vue-router'
import { oserpStore } from '@/core/stores/oserp.store.js'
import * as toast from '@/core/utils/toasts.js'
import { rememberScanContact, internationalPhone } from '@/core/composables/useScanHandover.js'

export function useWhatsAppScan() {
    const { t } = useI18n()
    const router = useRouter()
    const oserp = oserpStore()

    const scanEnabled = computed(() => oserp.isLxCars())
    const scanningMedia = reactive({}) // Ladeanzeige je Nachricht

    // Dateiname der Nachricht, falls sie einen trägt (Dokumente: message_text, lokale Dateien: Pfad)
    function mediaFilename(msg) {
        const text = msg.message_text || ''
        if (/\.(pdf|jpe?g|png)$/i.test(text) && !text.startsWith('[')) return text
        const media_url = msg.media_url || ''
        return media_url.includes('/') ? media_url.split('/').pop() : ''
    }

    // Wörter, die eine Datei als „kein Fahrzeugschein“ ausweisen (Rechnung, Angebot …):
    // Firmenkonfiguration → LxCars, defaults_oserp.lxcars_scan_exclude_keywords, kommagetrennt
    const excludeKeywords = computed(() => oserp.getClientDefaultValue('lxcars_scan_exclude_keywords', '')
        .split(',').map(word => word.trim().toLowerCase()).filter(Boolean))

    // Dateiname, Nachrichtentext (bei Dokumenten der Dateiname) oder Bildunterschrift enthält eines der Wörter
    function isExcluded(msg) {
        const haystack = [msg.message_text, msg.media_caption, (msg.media_url || '').split('/').pop()]
            .filter(Boolean).join(' ').toLowerCase()
        return excludeKeywords.value.some(word => haystack.includes(word))
    }

    // Scanner nimmt Bilder (JPEG, PNG) und PDF — nur aus eingehenden Nachrichten:
    // selbst gesendete Dateien (Rechnungen, Angebote) sind nie ein Fahrzeugschein
    function canScanMedia(msg) {
        if (!scanEnabled.value || !msg?.media_url || msg.direction !== 'I') return false
        if (isExcluded(msg)) return false
        if (msg.message_type === 'image') return true
        const mime = (msg.media_mime_type || '').toLowerCase()
        if (mime) return ['application/pdf', 'image/jpeg', 'image/png'].includes(mime.split(';')[0].trim())
        return msg.message_type === 'document' && /\.(pdf|jpe?g|png)$/i.test(msg.message_text || '')
    }

    async function scanMedia(msg) {
        if (!msg?.media_url || scanningMedia[msg.id]) return
        scanningMedia[msg.id] = true
        try {
            const resp = await axios.post('/api/lxcars/', {
                action: 'scanWhatsAppMedia',
                media_id: msg.media_url,
                filename: mediaFilename(msg)
            })
            if (resp.data.success) {
                const { plate, scan_id } = resp.data.payload || {}
                rememberScanContact(scan_id, { source: 'whatsapp', phone: internationalPhone(msg.phone_number), name: msg.contact_name || '' })
                toast.success(plate ? t('WhatsAppView.scanSuccessPlate', { plate }) : t('WhatsAppView.scanSuccess'))
                router.push({ name: 'car-new-from-scan', query: scan_id ? { scan: scan_id } : {} })
            } else {
                toast.error(t('WhatsAppView.scanError'), { text: resp.data.text || '' })
            }
        } catch {
            toast.error(t('WhatsAppView.scanError'))
        } finally {
            delete scanningMedia[msg.id]
        }
    }

    return { scanEnabled, scanningMedia, canScanMedia, scanMedia }
}
