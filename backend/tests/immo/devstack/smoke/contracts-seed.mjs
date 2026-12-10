// Testdaten für den Bereich Verträge (Kürzel u1): legt neutrale Daten mit Präfix "U1" in oserp_immo_dev an (idempotent).
// Aufruf: node backend/tests/immo/devstack/smoke/contracts-seed.mjs   (gibt die Kennungen als JSON aus)
import { execFileSync } from 'node:child_process'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
const here = path.dirname(fileURLToPath(import.meta.url))
const stack = path.join(here, '..', 'devstack.sh')

export function call(fn, payload = {}) {
    let out
    try { out = execFileSync(stack, ['call', fn, JSON.stringify(payload)], { encoding: 'utf8', maxBuffer: 64e6 }) } catch (e) { out = e.stdout || '{"success":false,"text":"EXEC"}' }
    const j = JSON.parse(out)
    if (!j.success) throw Object.assign(new Error(`${fn}: ${j.text} ${JSON.stringify(j.payload?.params || {})}`), { text: j.text, j })
    return j.payload.results
}
export const sql = (q) => execFileSync(stack, ['sql', q], { encoding: 'utf8' })

const find = (entity, column, value) => (call('entityList', { entity, search: value, limit: 50 }).rows || []).find(r => (r.values?.[column] ?? r[column]) === value)
const save = (entity, values) => call('entitySave', { entity, values })

export function seed() {
    const ids = {}
    const party = (name, type = 'natural_person') => {
        const hit = find('party_names_immo', 'name', name)
        if (hit) return Number(hit.values?.party_id ?? hit.party_id)
        const p = save('parties_immo', { party_type_code: type }).key
        save('party_names_immo', { party_id: p, name_kind_code: 'legal', name, valid_from: '2010-01-01' })
        return p
    }
    ids.party_owner = party('U1 Eigentümer Beispiel', 'company')
    ids.party_a = party('U1 Mieter A')
    ids.party_a2 = party('U1 Mieterin A2')
    ids.party_b = party('U1 Mieter B')
    ids.party_c = party('U1 Mieter C')
    ids.party_d = party('U1 Pächter D')
    const own = find('owners_immo', 'code', 'U1OWN')
    ids.owner = own ? Number(own.key ?? own.values?.id) : save('owners_immo', { party_id: ids.party_owner, code: 'U1OWN', short_name: 'U1 Eigentümer', management_type_code: 'own', valid_from: '2010-01-01' }).key
    const b = find('buildings_immo', 'name', 'U1 Haus Musterstrasse 1')
    ids.building = b ? Number(b.key ?? b.values.id) : save('buildings_immo', { name: 'U1 Haus Musterstrasse 1', building_type_code: 'apartment_building', street: 'Musterstrasse 1', zipcode: '15344', city: 'Strausberg' }).key
    const unit = (name, type, area) => {
        const u = find('units_immo', 'name', name)
        if (u) return Number(u.key ?? u.values.id)
        const id = save('units_immo', { building_id: ids.building, name, unit_type_code: type, valid_from: '2010-01-01' }).key
        if (area) save('unit_metrics_immo', { metric_type_code: 'living_area', unit_id: id, value: area, valid_from: '2010-01-01' })
        return id
    }
    ids.unit_w1 = unit('U1 Wohnung 1', 'apartment', 62)
    ids.unit_w2 = unit('U1 Wohnung 2', 'apartment', 48)
    ids.unit_p1 = unit('U1 Stellplatz 1', 'parking', 0)
    ids.unit_s1 = unit('U1 Schuppen', 'shed', 0)
    const existing = (no) => (call('entityList', { entity: 'contracts_immo', search: no, limit: 5 }).rows || []).find(r => (r.values?.contract_no ?? r.contract_no) === no)
    const mk = (no, body) => {
        const e = existing(no)
        if (e) return Number(e.key ?? e.values.id)
        return call('saveLease', body).contract_id
    }
    // A: Wohnung mit Stellplatz als Position, Kaution in 3 Raten, Mieter seit 2023 (Erhöhung nach § 558 möglich)
    ids.c_a = mk('U1-0001', {
        contract: { contract_type_code: 'lease_residential', owner_id: ids.owner, contract_no: 'U1-0001', title: 'U1 Wohnung 1 mit Stellplatz', term_type_code: 'open_ended', valid_from: '2023-03-01', due_rule_code: 'in_advance_first', due_day: 1 },
        lease: { usage_class_code: 'residential', handed_over_on: '2023-03-01' },
        terms: { rent_model_code: 'free', service_charge_mode_code: 'prepayment_settled', valid_from: '2023-03-01' },
        parties: [
            { party_id: ids.party_owner, role_type_code: 'landlord', valid_from: '2023-03-01' },
            { party_id: ids.party_a, role_type_code: 'tenant', is_primary: true, valid_from: '2023-03-01' },
            { party_id: ids.party_a2, role_type_code: 'co_tenant', valid_from: '2023-03-01' },
        ],
        objects: [{ unit_id: ids.unit_w1, object_role_code: 'main', valid_from: '2023-03-01' }, { unit_id: ids.unit_p1, object_role_code: 'included_ancillary', valid_from: '2023-03-01' }],
        items: [
            { item_type_code: 'net_cold_rent', position_no: 1, amount: 600, valid_from: '2023-03-01', change_reason_code: 'contract' },
            { item_type_code: 'prepayment_operating', position_no: 1, amount: 120, valid_from: '2023-03-01', change_reason_code: 'contract' },
            { item_type_code: 'prepayment_heating', position_no: 1, amount: 80, valid_from: '2023-03-01', change_reason_code: 'contract' },
            { item_type_code: 'parking_rent', position_no: 1, amount: 25, valid_from: '2023-03-01', change_reason_code: 'contract' },
        ],
        deposit: { deposit_kind_code: 'cash', amount_agreed: 1800, basis_months: 3, installments_count: 3, agreed_on: '2023-02-15' },
    })
    // B: Indexmiete
    ids.c_b = mk('U1-0002', {
        contract: { contract_type_code: 'lease_residential', owner_id: ids.owner, contract_no: 'U1-0002', title: 'U1 Wohnung 2 Indexmiete', term_type_code: 'open_ended', valid_from: '2024-01-01', due_rule_code: 'in_advance_first', due_day: 1 },
        lease: { usage_class_code: 'residential', handed_over_on: '2024-01-01' },
        terms: { rent_model_code: 'index', service_charge_mode_code: 'prepayment_settled', valid_from: '2024-01-01' },
        parties: [{ party_id: ids.party_owner, role_type_code: 'landlord', valid_from: '2024-01-01' }, { party_id: ids.party_b, role_type_code: 'tenant', is_primary: true, valid_from: '2024-01-01' }],
        objects: [{ unit_id: ids.unit_w2, object_role_code: 'main', valid_from: '2024-01-01' }],
        items: [{ item_type_code: 'net_cold_rent', position_no: 1, amount: 500, valid_from: '2024-01-01', change_reason_code: 'contract' }, { item_type_code: 'prepayment_operating', position_no: 1, amount: 100, valid_from: '2024-01-01', change_reason_code: 'contract' }],
        index_clauses: [{ item_type_code: 'net_cold_rent', position_no: 1, rent_model_code: 'index', series_code: 'vpi_de_2020', base_month: '2024-01-01', lock_months: 12, valid_from: '2024-01-01' }],
        deposit: { deposit_kind_code: 'cash', amount_agreed: 1500, basis_months: 3, installments_count: 1 },
    })
    // C: Schuppen als eigener Pachtvertrag (ausgehend), Pächter D
    ids.c_c = mk('U1-0003', {
        contract: { contract_type_code: 'land_lease_out', owner_id: ids.owner, contract_no: 'U1-0003', title: 'U1 Schuppen Pacht', term_type_code: 'open_ended', valid_from: '2022-01-01', due_rule_code: 'in_advance_first' },
        parties: [{ party_id: ids.party_owner, role_type_code: 'lessor', valid_from: '2022-01-01' }, { party_id: ids.party_d, role_type_code: 'lessee', is_primary: true, valid_from: '2022-01-01' }],
        objects: [{ unit_id: ids.unit_s1, object_role_code: 'main', valid_from: '2022-01-01' }],
        items: [{ item_type_code: 'shed_rent', position_no: 1, amount: 40, interval_code: 'monthly', valid_from: '2022-01-01', change_reason_code: 'contract' }],
    })
    // Indexwerte (frei erfunden, nur für Tests) für die Indexreihe des Vertrags U1-0002
    for (const [m, v] of [['2024-01-01', 120.0], ['2025-01-01', 123.0], ['2026-10-01', 128.0]]) save_index(m, v)
    ids.clause_b = Number((call('entityList', { entity: 'lease_index_clauses_immo', filter: [{ column: 'contract_id', op: 'eq', value: ids.c_b }], limit: 1 }).rows || [])[0]?.key)
    return ids
}
function save_index(m, v) { try { call('saveIndexValue', { series_code: 'vpi_de_2020', ref_month: m, value: v, source: 'manual' }) } catch { /* vorhanden */ } }
if (process.argv[1] === fileURLToPath(import.meta.url)) console.log(JSON.stringify(seed(), null, 1))
