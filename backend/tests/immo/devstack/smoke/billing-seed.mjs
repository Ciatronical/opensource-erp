// Testdaten des Bereichs Abrechnung (Kennung "U7"): ein Haus mit zwei Wohnungen, zwei Verträgen, Zählern, Ablesungen und Kostenpositionen
// über die echte API. Jeder Aufruf legt einen eigenen Eigentümer mit eigenem Haus an (eindeutige Kennung je Lauf), damit der Rauchtest
// beliebig oft grün bleibt. Neutrale Namen, keine echten Daten.
// Aufruf:  node backend/tests/immo/devstack/smoke/billing-seed.mjs            (legt einen Satz an und druckt die Kennungen als JSON)
//          node ... billing-seed.mjs --with-settlement                         (zusätzlich eine berechnete Abrechnung 2025)
import { makeApi } from './meters-fixture.mjs'
import { fileURLToPath } from 'node:url'

/** Kurzer eindeutiger Zusatz je Lauf (Großbuchstaben und Ziffern) */
export const uid = () => (Date.now() % 1679616).toString(36).toUpperCase().padStart(4, '0') + Math.floor(Math.random() * 36).toString(36).toUpperCase()

/**
 * Legt Eigentümer, Haus, Einheiten, Verträge, Zähler, Ablesungen (31.12.) und Kostenpositionen für das Jahr 2025 an.
 * @return {Promise<{uid, owner_id, group_id, building_id, units, contracts, tenants, name}>}
 */
export async function seedBilling(api = makeApi(), { year = 2025 } = {}) {
    const u = uid()
    const tag = 'U7' + u
    const setup = await api.ok('setupBuilding', {
        tag, effective_from: `${year}-01-01`,
        owner: { name: `U7 Eigentümer ${u}`, code: `${tag}-OWN` },
        bank_accounts: [{ purpose_code: 'general', iban: 'DE00 0000 0000 0000 0000 00', bank_name: 'Musterbank' }],
        plot: { name: `U7 Grundstück ${u}`, street: 'Beispielweg 7', city: 'Musterstadt', parcels: [{ parcel_no: '7/1', area_m2: 800 }] },
        building: {
            code: `${tag}-H1`, name: `U7 Haus Beispielweg 7 (${u})`, building_type_code: 'apartment_building', street: 'Beispielweg 7', city: 'Musterstadt', year_built: 1990,
            units: [
                { ref: 'W1', name: `U7 Wohnung 1 ${u}`, unit_no: '1', unit_type_code: 'apartment', living_area: 60, billing_area: 60, persons: 2,
                  lease: { contract_no: `${tag}-MV1`, valid_from: `${year}-01-01`, rent_net: 500, tenants: [{ name: `U7 Mieter Eins ${u}` }], prepayments: [{ settlement_kind: 'operating_costs', amount: 150 }] } },
                { ref: 'W2', name: `U7 Wohnung 2 ${u}`, unit_no: '2', unit_type_code: 'apartment', living_area: 40, billing_area: 40, persons: 1,
                  lease: { contract_no: `${tag}-MV2`, valid_from: `${year}-01-01`, rent_net: 350, tenants: [{ name: `U7 Mieter Zwei ${u}` }], prepayments: [{ settlement_kind: 'operating_costs', amount: 100 }] } },
            ],
            media: [{ medium: 'electricity', main: { key: `${tag}-ELT-H`, serial_no: `${tag}-E-H`, initial_reading: { date: `${year - 1}-12-31`, value: 10000 } },
                unit_meters: [{ unit: 'W1', key: `${tag}-ELT-W1`, serial_no: `${tag}-E-W1`, initial_reading: { date: `${year - 1}-12-31`, value: 750 } },
                              { unit: 'W2', key: `${tag}-ELT-W2`, serial_no: `${tag}-E-W2`, initial_reading: { date: `${year - 1}-12-31`, value: 760 } }] }],
            cost_types: ['property_tax', 'chimney_sweep', 'lighting_common'],
        },
    })
    const ids = setup.ids
    const owner_id = ids.owner_id
    const building_id = ids.building_ids[0]
    const lookup = await api.ok('entityList', { entity: 'billing_groups_immo', filter: [{ column: 'owner_id', op: 'eq', value: owner_id }], limit: 5 })
    const group_id = lookup.rows[0].key
    const units = { W1: ids.units.W1, W2: ids.units.W2 }
    const contracts = { W1: ids.contracts.W1, W2: ids.contracts.W2 }

    // Ablesungen zum Jahresende: Hauptzähler 1000 kWh, Wohnungen 250 kWh je Zähler
    const ends = [[`${tag}-E-H`, 11000], [`${tag}-E-W1`, 1000], [`${tag}-E-W2`, 1010]]
    for (const [serial, value] of ends) {
        const dev = ids.devices[serial]
        const point = (await api.ok('entityGet', { entity: 'meter_devices_immo', id: dev })).values.meter_point_id
        const reg = (await api.ok('entityList', { entity: 'meter_registers_immo', filter: [{ column: 'device_id', op: 'eq', value: dev }], limit: 1 })).rows[0].key
        await api.ok('entitySave', { entity: 'meter_readings_immo', values: { meter_point_id: point, device_id: dev, register_id: reg, reading_date: `${year}-12-31`, value, unit_code: 'kwh', reading_kind_code: 'period_end', source_code: 'manual' } })
    }
    // Kostenpositionen: Grundsteuer und Allgemeinstrom über den Kreis, Schornsteinfeger je Einheit
    const item = (p) => api.ok('saveCostItem', { period_from: `${year}-01-01`, period_to: `${year}-12-31`, status_code: 'confirmed', ...p })
    await item({ cost_type_code: 'property_tax', billing_group_id: group_id, title: `U7 Grundsteuer ${year}`, invoice_no: `${tag}-GS`, invoice_date: `${year}-02-01`, amount_gross: 3000 })
    await item({ cost_type_code: 'chimney_sweep', unit_id: units.W1, title: `U7 Schornsteinfeger ${year}`, invoice_no: `${tag}-SF`, invoice_date: `${year}-05-10`, amount_gross: 80 })
    // offene Klärungspunkte des Eigentümers erledigen (sonst sperren sie die Berechnung); der Test zeigt den Sprung dorthin separat
    const cl = await api.call('immoClarificationsList', { owner_id })
    for (const c of cl.payload?.results?.clarifications || []) {
        if (c.owner_id === owner_id && c.topic_code === 'residual_electricity') await api.call('immoClarificationsDismiss', { id: c.id, reason: 'U7 Reststrom ist Allgemeinstrom, wird nach Fläche verteilt' })
    }
    // Anschriften der Mieter und des Eigentümers, E-Mail und bevorzugter Versandweg des ersten Mieters (für den Versand im Testbetrieb)
    const parties = {}
    for (const k of ['W1', 'W2']) {
        const cp = await api.ok('entityList', { entity: 'contract_parties_immo', filter: [{ column: 'contract_id', op: 'eq', value: contracts[k] }], limit: 1, columns: ['party_id'] })
        parties[k] = cp.rows[0].values.party_id
        await api.ok('entitySave', { entity: 'party_addresses_immo', values: { party_id: parties[k], address_type_code: 'main', street: 'Beispielweg 7', zipcode: '12345', city: 'Musterstadt', valid_from: '2020-01-01' } })
    }
    const own = await api.ok('entityGet', { entity: 'owners_immo', id: owner_id })
    const owner_party = (own.values || own.record || own).party_id
    await api.ok('entitySave', { entity: 'party_addresses_immo', values: { party_id: owner_party, address_type_code: 'main', street: 'Hauptstraße 1', zipcode: '12345', city: 'Musterstadt', valid_from: '2020-01-01' } })
    await api.ok('entitySave', { entity: 'party_contacts_immo', values: { party_id: parties.W1, contact_type_code: 'email', value: `mieter1-${u.toLowerCase()}@example.invalid`, is_preferred: true, valid_from: '2020-01-01' } })
    await api.ok('entitySave', { entity: 'party_channels_immo', values: { party_id: parties.W1, channel_code: 'email', is_preferred: true, for_legal_notices: true, consent_status_code: 'given', valid_from: '2020-01-01' } })
    const out = { uid: u, tag, parties, owner_party, owner_id, group_id, building_id, units, contracts, name: `U7 Haus Beispielweg 7 (${u})`, year }
    return out
}

/** Zusätzlich eine berechnete Abrechnung anlegen (für Ansichten, die eine brauchen) */
export async function seedSettlement(api, s) {
    const c = await api.ok('createSettlement', { billing_group_id: s.group_id, period_from: `${s.year}-01-01`, period_to: `${s.year}-12-31`, settlement_kind_code: 'operating_costs' })
    const settlement_id = c.settlement_id ?? c.settlement?.id
    await api.ok('immo_api_calculate_settlement', { settlement_id })
    return { ...s, settlement_id }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
    const api = makeApi()
    let s = await seedBilling(api)
    if (process.argv.includes('--with-settlement')) s = await seedSettlement(api, s)
    console.log(JSON.stringify(s))
}
