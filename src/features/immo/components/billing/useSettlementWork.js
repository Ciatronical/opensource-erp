// src/features/immo/components/billing/useSettlementWork.js
// Gemeinsamer Zustand des Abrechnungs-Arbeitsplatzes: lädt die Abrechnung (ein immoBatch), reicht sie an die Schritte weiter (provide/inject)
// und bündelt die Aktionen (rechnen, prüfen, festschreiben …). Alles Rechnen und Entscheiden geschieht in der Datenbank.
import { computed, inject, provide, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { useRouter } from 'vue-router'
import * as toast from '@/core/utils/toasts.js'
import { immoStore } from '../../stores/immo.store.js'
import { billingCatalogs, ensureBillingCatalogs, optional } from './billing.lib.js'

const KEY = Symbol('immoSettlementWork')

export function provideSettlementWork(settlement_id) {
    const store = immoStore()
    const { t } = useI18n()
    const router = useRouter()
    const go_settlement = (id) => router.push({ name: 'immo-settlement', params: { id } })

    const loading = ref(true)
    const error = ref(null)
    const busy = ref('')            // Name der laufenden Aktion
    const head = ref(null)
    const tenants_all = ref([])
    const cost_totals = ref([])
    const cost_items = ref([])
    const lines = ref([])
    const calc_findings = ref([])
    const findings = ref([])
    const deadlines = ref([])
    const objections = ref([])
    const predecessor_id = ref(null)
    const successor_id = ref(null)
    const precheck = ref(null)
    const proposal = ref([])
    const overview = ref(null)
    const deadline_rows = ref([])   // Fristen je Mieter (getSettlementDeadlines): light kommt aus der Datenbank
    const adjustments = ref(null)   // null = Funktion fehlt in dieser Datenbank
    const adjustments_missing = ref(false)
    const statuses = ref({})
    const kinds = ref({})
    const review = ref(null)        // letzte Antwort von "prüfen" (can_finalize, counts)
    const calc = ref(null)          // letzte Antwort von "berechnen"
    const step = ref('check')       // aktiver Schritt des Ablaufs
    const focus = ref(null)         // Hinweis an den Zielschritt (z. B. { cost_item_id } oder { cost_type_code })
    const goStep = (key, f = null) => { focus.value = f; step.value = key }

    async function loadStatics() {
        await ensureBillingCatalogs()
        statuses.value = billingCatalogs.statuses
        kinds.value = billingCatalogs.kinds
    }

    /** Alles für den Bildschirm in einem Batch; danach die Kostenübersicht (braucht Kreis und Zeitraum aus dem Kopf) */
    async function load({ quiet = false } = {}) {
        if (!quiet) loading.value = true
        error.value = null
        try {
            const id = settlement_id.value
            const [g, pre, prop] = await store.immoBatch([
                { fn: 'getSettlement', payload: { settlement_id: id, include_lines: true } },
                { fn: 'getSettlementPrecheck', payload: { settlement_id: id } },
                { fn: 'getPrepaymentProposal', payload: { settlement_id: id } },
            ])
            await loadStatics()
            head.value = g.settlement
            tenants_all.value = (g.tenants || []).map((r) => ({ ...r, recipient_name: r.recipient_name || r.contract_no || r.unit_label }))  // Rückfall nur, wenn die Datenbank keinen Namen liefert
            cost_totals.value = g.cost_totals || []
            // getSettlement liefert cost_items auch im Entwurf (dieselbe Auswahl wie die Berechnung)
            cost_items.value = (g.cost_items || []).map((it) => ({ ...it, cost_item_id: it.cost_item_id ?? it.id, title: it.title ?? it.label, amount_gross: it.amount_gross ?? it.amount }))
            lines.value = g.lines || []
            calc_findings.value = g.calc_findings || []
            findings.value = g.compliance || []
            deadlines.value = g.deadlines || []
            objections.value = g.objections || []
            predecessor_id.value = g.predecessor_id
            successor_id.value = g.successor_id
            precheck.value = pre
            proposal.value = prop.rows || []
            const h = g.settlement
            const [ov, adj, dls] = await Promise.all([
                optional('getCostOverview', { billing_group_id: h.billing_group_id, period_from: h.period_from, period_to: h.period_to }),
                optional('getSettlementAdjustments', { settlement_id: id }),
                optional('getSettlementDeadlines', { settlement_id: id }),
            ])
            deadline_rows.value = dls.data?.rows || []
            overview.value = ov.data
            adjustments_missing.value = adj.missing
            adjustments.value = adj.data
        } catch (e) {
            error.value = e
        } finally {
            loading.value = false
        }
    }

    const status = computed(() => statuses.value[head.value?.status_code] || null)
    const locked = computed(() => !!head.value?.is_locked)
    /** Eingaben sind erlaubt, solange die Abrechnung nicht festgeschrieben ist (Statuskatalog der Datenbank: allows_recalc) */
    const editable = computed(() => !!head.value && !locked.value && status.value?.allows_recalc !== false)
    const tenants = computed(() => tenants_all.value.filter(r => r.contract_id && !kinds.value[r.recipient_kind_code]?.is_landlord_side))
    const landlord_rows = computed(() => tenants_all.value.filter(r => !r.contract_id || kinds.value[r.recipient_kind_code]?.is_landlord_side))
    const open_findings = computed(() => findings.value.filter(f => f.status_code === 'open'))
    const blocking = computed(() => open_findings.value.filter(f => f.blocks_finalize))
    const to_confirm = computed(() => open_findings.value.filter(f => !f.blocks_finalize && f.severity_code === 'warning'))
    const calculated = computed(() => !!head.value?.calculated_at)

    /** Aktion ausführen: Fehler als Meldung, danach neu laden; liefert die Antwort oder null */
    async function run(name, fn, payload, { success = '', reload = true, throwError = false } = {}) {
        busy.value = name
        try {
            const res = await store.immoCall(fn, payload)
            if (success) toast.success(t(success))
            if (reload) await load({ quiet: true })
            return res ?? true
        } catch (e) {
            if (throwError) throw e
            store.showError(e)
            return null
        } finally {
            busy.value = ''
        }
    }

    /** Berechnen und anschließend prüfen (Rechtsprüfung läuft mit) */
    async function calculateAndReview() {
        busy.value = 'calculate'
        try {
            calc.value = await store.immoCall('immo_api_calculate_settlement', { settlement_id: settlement_id.value })
            review.value = await store.immoCall('reviewSettlement', { settlement_id: settlement_id.value })
            toast.success(t('immo.bill.calc.done'))
            await load({ quiet: true })
            return true
        } catch (e) {
            store.showError(e)
            await load({ quiet: true })
            return false
        } finally {
            busy.value = ''
        }
    }

    const api = {
        settlement_id, loading, error, busy, head, tenants_all, tenants, landlord_rows, cost_totals, cost_items, lines, calc_findings, findings, deadlines, objections,
        predecessor_id, successor_id, deadline_rows, precheck, proposal, overview, adjustments, adjustments_missing, statuses, kinds, status, locked, editable, open_findings,
        blocking, to_confirm, calculated, review, calc, step, focus, goStep, load, run, calculateAndReview, store, go_settlement,
    }
    provide(KEY, api)
    return api
}

export const useSettlementWork = () => inject(KEY)
