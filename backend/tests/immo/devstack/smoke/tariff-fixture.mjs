// Testdaten des Bereichs Tarifcheck (Kürzel u8): ein Eigentümer, ein Haus mit Strom- und Gaszähler, zwei Versorger und drei Lieferverträge
//   * "U8 Strom Grundversorgung"  Grundversorgung, deutlich über dem Referenzpreis  -> Warnfall (rot)
//   * "U8 Gas Sondervertrag"      Sondervertrag nahe am Referenzpreis               -> unauffällig (grün)
//   * "U8 Wasser (ohne Angaben)"  Vertrag ohne Lieferant und Preis                  -> "Angaben fehlen" (grau)
// Alles trägt die Kennung "U8", ist beliebig oft aufrufbar (legt nur an, was fehlt) und enthält keine echten Daten.
import { fileURLToPath } from 'node:url'
import { makeApi } from './meters-fixture.mjs'

async function findOrCreate(api, entity, filter, values) {
    const list = await api.ok('entityList', { entity, filter, limit: 1 })
    if (list.rows?.length) return list.rows[0].key
    return (await api.ok('entitySave', { entity, values })).key
}

/** Legt die Testdaten an und liefert alle Kennungen */
export async function seedTariff(api = makeApi()) {
    const party = async (name, type) => {
        const hit = await api.ok('entityList', { entity: 'party_names_immo', filter: [{ column: 'name', op: 'eq', value: name }], limit: 1 })
        if (hit.rows?.length) return hit.rows[0].values.party_id
        const p = (await api.ok('entitySave', { entity: 'parties_immo', values: { party_type_code: type } })).key
        await api.ok('entitySave', { entity: 'party_names_immo', values: { party_id: p, name_kind_code: 'legal', name, valid_from: '2010-01-01' } })
        return p
    }
    const party_owner = await party('U8 Eigentümer Beispiel', 'company')
    const sup_basic = await party('U8 Grundversorger Beispiel', 'company')
    const sup_special = await party('U8 Stadtwerke Muster', 'company')
    const owner_id = await findOrCreate(api, 'owners_immo', [{ column: 'code', op: 'eq', value: 'U8OWN' }],
        { party_id: party_owner, code: 'U8OWN', short_name: 'U8 Eigentümer', management_type_code: 'own', valid_from: '2010-01-01' })
    const building_id = await findOrCreate(api, 'buildings_immo', [{ column: 'name', op: 'eq', value: 'U8 Haus Musterweg 8' }],
        { name: 'U8 Haus Musterweg 8', street: 'Musterweg 8', zipcode: '15344', city: 'Strausberg', building_type_code: 'apartment_building', valid_from: '2020-01-01' })
    const point = (name, v) => findOrCreate(api, 'meter_points_immo', [{ column: 'name', op: 'eq', value: name }], { name, valid_from: '2020-01-01', building_id, measure_mode_code: 'cumulative', point_kind_code: 'physical', ...v })
    const p_el = await point('U8 Strom Hauszähler', { medium_code: 'electricity', unit_code: 'kwh', meter_class_code: 'electricity_main' })
    const p_gas = await point('U8 Gaszähler', { medium_code: 'gas', unit_code: 'kwh', meter_class_code: 'gas_main' })
    const device = (meter_point_id, serial_no, meter_type_code) => findOrCreate(api, 'meter_devices_immo', [{ column: 'serial_no', op: 'eq', value: serial_no }],
        { meter_point_id, serial_no, valid_from: '2020-01-01', factor: 1, manufacturer: 'Muster', model: 'M-8', meter_type_code })
    const register = (device_id, unit_code) => findOrCreate(api, 'meter_registers_immo', [{ column: 'device_id', op: 'eq', value: device_id }, { column: 'register_type_code', op: 'eq', value: 'total' }],
        { device_id, register_type_code: 'total', valid_from: '2020-01-01', is_primary: true, unit_code })
    const r_el = await register(await device(p_el, 'U8-1001', 'elec_electronic'), 'kwh')
    const r_gas = await register(await device(p_gas, 'U8-2001', 'gas_meter_general'), 'kwh')
    // Ablesungen im Abstand von einem Jahr bis kurz vor heute: Strom 3 500 kWh, Gas 12 000 kWh
    const today = new Date()
    const iso = d => d.toISOString().slice(0, 10)
    const d2 = new Date(today.getTime() - 20 * 86400000)
    const d1 = new Date(d2.getTime() - 365 * 86400000)
    const reading = async (register_id, date, value) => {
        const j = await api.call('saveReading', { register_id, reading_date: iso(date), value, reading_mode_code: 'manual' })
        if (!j.success && j.text !== 'IMMO_DUPLICATE') throw new Error(`saveReading: ${j.text} ${j.payload?.message}`)
    }
    const have = async (register_id) => (await api.ok('entityList', { entity: 'meter_readings_immo', filter: [{ column: 'register_id', op: 'eq', value: register_id }], limit: 1 })).rows?.length
    if (!(await have(r_el))) { await reading(r_el, d1, 20000); await reading(r_el, d2, 23500) }
    if (!(await have(r_gas))) { await reading(r_gas, d1, 50000); await reading(r_gas, d2, 62000) }

    const contract = async (title, body) => {
        const hit = await api.ok('entityList', { entity: 'contracts_immo', filter: [{ column: 'title', op: 'eq', value: title }], limit: 1 })
        if (hit.rows?.length) return hit.rows[0].key
        return (await api.ok('saveSupplyContract', { owner_id, title, ...body })).contract_id
    }
    const c_basic = await contract('U8 Strom Grundversorgung', {
        medium_code: 'electricity', valid_from: '2020-01-01', supplier_party_id: sup_basic, tariff_name: 'Grundversorgung Strom', tariff_type_code: 'basic_supply', supply_zipcode: '15344',
        points: [{ meter_point_id: p_el, valid_from: '2020-01-01' }],
        prices: [
            { price_kind_code: 'work_price', amount: 0.489, unit_code: 'kwh', is_gross: true, valid_from: '2025-01-01' },
            { price_kind_code: 'base_price', amount: 14.5, per_interval_code: 'monthly', is_gross: true, valid_from: '2025-01-01' },
        ],
    })
    const c_ok = await contract('U8 Gas Sondervertrag', {
        medium_code: 'gas', valid_from: '2025-01-01', supplier_party_id: sup_special, tariff_name: 'Gas Fix 24', tariff_type_code: 'special_contract', supply_zipcode: '15344',
        term_type_code: 'auto_renew', renewal_months: 12, notice_months: 1, notice_term_code: 'month_end', price_guarantee_until: '2027-12-31',
        points: [{ meter_point_id: p_gas, valid_from: '2025-01-01' }],
        prices: [
            { price_kind_code: 'work_price', amount: 0.145, unit_code: 'kwh', is_gross: true, valid_from: '2025-01-01' },
            { price_kind_code: 'base_price', amount: 10, per_interval_code: 'monthly', is_gross: true, valid_from: '2025-01-01' },
        ],
    })
    const c_empty = await contract('U8 Wasser (ohne Angaben)', { medium_code: 'water_cold', valid_from: '2024-01-01' })
    return { owner_id, building_id, points: { el: p_el, gas: p_gas }, contracts: { basic: c_basic, ok: c_ok, empty: c_empty }, suppliers: { basic: sup_basic, special: sup_special } }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
    seedTariff().then(r => console.log(JSON.stringify(r)), e => { console.error('FEHLER', e.message); process.exit(1) })
}
