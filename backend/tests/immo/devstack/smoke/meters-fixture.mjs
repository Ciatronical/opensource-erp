// Testdaten des Bereichs Zähler (Kürzel u3): ein Haus mit Zählerbaum, Geräten, Registern und Ablesungen über die echte API.
// Alles trägt die Kennung "U3" und ist beliebig oft aufrufbar (legt nur an, was fehlt). Neutrale Namen, keine echten Daten.
import fs from 'node:fs'
import path from 'node:path'
import { execFileSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'

const here = path.dirname(fileURLToPath(import.meta.url))
const SCRATCH = process.env.IMMO_SCRATCH || '/tmp/claude-1000/s/401206789902/scratchpad/immo/work'
export const API = process.env.IMMO_API || 'http://127.0.0.1:8791/api/immo/'

export function cookie() {
    try { execFileSync(path.join(here, '..', 'devstack.sh'), ['login'], { stdio: 'ignore' }) } catch { /* Cookie evtl. schon da */ }
    const work = process.env.DEVSTACK_WORK || path.join(SCRATCH, 'devstack')
    const c = fs.readFileSync(path.join(work, 'cookies.txt'), 'utf8').split('\n').filter(l => l.includes('\t') && !l.startsWith('# ')).map(l => l.replace('#HttpOnly_', '').split('\t'))[0]
    return { name: c[5], value: c[6] }
}

export function makeApi() {
    const ck = cookie()
    const hdr = { 'content-type': 'application/json', cookie: `${ck.name}=${ck.value}` }
    async function call(fn, payload = {}) {
        const r = await fetch(API, { method: 'POST', headers: hdr, body: JSON.stringify({ action: 'immoCall', fn, payload }) })
        return r.json()
    }
    async function ok(fn, payload = {}) {
        const j = await call(fn, payload)
        if (!j.success) throw new Error(`${fn}: ${j.text} ${JSON.stringify(j.payload?.params || {})} ${j.payload?.message || ''}`)
        return j.payload?.results ?? {}
    }
    async function upload(buf, name, mime, payload) {
        const form = new FormData()
        form.append('action', 'immoDocumentUpload')
        form.append('file', new Blob([buf], { type: mime }), name)
        form.append('payload', JSON.stringify(payload))
        const r = await fetch(API, { method: 'POST', headers: { cookie: hdr.cookie }, body: form })
        return r.json()
    }
    return { call, ok, upload, ck }
}

async function findOrCreate(api, entity, filter, values) {
    const list = await api.ok('entityList', { entity, filter, limit: 1 })
    if (list.rows?.length) return list.rows[0].key
    const r = await api.ok('entitySave', { entity, values })
    return r.key
}

/** Legt das Testhaus mit Baum an; liefert die Kennungen. */
export async function seedMeters(api = makeApi()) {
    const building_id = await findOrCreate(api, 'buildings_immo', [{ column: 'name', op: 'eq', value: 'U3 Haus Musterstrasse 1' }],
        { name: 'U3 Haus Musterstrasse 1', street: 'Musterstrasse 1', zipcode: '15344', city: 'Strausberg', building_type_code: 'apartment_building', valid_from: '2020-01-01' })
    const unit = (name, type) => findOrCreate(api, 'units_immo', [{ column: 'name', op: 'eq', value: name }], { name, building_id, unit_type_code: type, valid_from: '2020-01-01' })
    const w1 = await unit('U3 Wohnung 1', 'apartment')
    const w2 = await unit('U3 Wohnung 2', 'apartment')
    const gast = await unit('U3 Gaststätte', 'restaurant')
    const point = (name, v) => findOrCreate(api, 'meter_points_immo', [{ column: 'name', op: 'eq', value: name }], { name, valid_from: '2020-01-01', ...v })
    const base = { medium_code: 'electricity', unit_code: 'kwh', measure_mode_code: 'cumulative', point_kind_code: 'physical' }
    const p_main = await point('U3 Strom Hauptzähler', { ...base, building_id, meter_class_code: 'electricity_main', location_text: 'Keller, Hausanschlussraum', sort: 10 })
    const p_w1 = await point('U3 Strom Wohnung 1', { ...base, unit_id: w1, meter_class_code: 'electricity_unit', location_text: 'EG links, Flur', sort: 20 })
    const p_w2 = await point('U3 Strom Wohnung 2', { ...base, unit_id: w2, meter_class_code: 'electricity_unit', location_text: 'OG rechts, Flur', sort: 30 })
    const p_rest = await point('U3 Strom Rest (Gaststätte)', { ...base, point_kind_code: 'virtual', unit_id: gast, location_text: '', sort: 40, negative_policy_code: 'warn' })
    const p_water = await point('U3 Kaltwasser Haus', { medium_code: 'water_cold', unit_code: 'm3', measure_mode_code: 'cumulative', point_kind_code: 'physical', building_id, meter_class_code: 'water_cold', location_text: 'Keller, Wasseranschluss', sort: 50 })
    const p_heat = await point('U3 Wärme Wohnung 1', { medium_code: 'heat', unit_code: 'kwh', measure_mode_code: 'cumulative', point_kind_code: 'physical', unit_id: w1, meter_class_code: 'heat_energy', location_text: 'EG links, Heizkörpernische', sort: 60 })
    const term = (parent, child, coefficient) => findOrCreate(api, 'meter_terms_immo', [{ column: 'parent_point_id', op: 'eq', value: parent }, { column: 'child_point_id', op: 'eq', value: child }],
        { parent_point_id: parent, child_point_id: child, coefficient, valid_from: '2020-01-01' })
    await term(p_rest, p_main, 1)
    await term(p_rest, p_w1, -1)
    await term(p_rest, p_w2, -1)
    const device = (meter_point_id, serial_no, v = {}) => findOrCreate(api, 'meter_devices_immo', [{ column: 'serial_no', op: 'eq', value: serial_no }],
        { meter_point_id, serial_no, valid_from: '2020-01-01', factor: 1, manufacturer: 'Muster', model: 'M-1', ...v })
    const register = (device_id, register_type_code, v = {}) => findOrCreate(api, 'meter_registers_immo', [{ column: 'device_id', op: 'eq', value: device_id }, { column: 'register_type_code', op: 'eq', value: register_type_code }],
        { device_id, register_type_code, valid_from: '2020-01-01', is_primary: true, unit_code: 'kwh', ...v })
    const d_main = await device(p_main, 'U3-1001', { meter_type_code: 'elec_electronic', calibration_year: 2019, calibration_years: 16, calibration_valid_until: '2035-12-31' })
    const d_w1 = await device(p_w1, 'U3-1002', { meter_type_code: 'elec_electronic', calibration_year: 2012, calibration_years: 16, calibration_valid_until: '2028-12-31' })
    const d_w2 = await device(p_w2, 'U3-1003', { meter_type_code: 'elec_electronic', calibration_year: 2010, calibration_years: 16, calibration_valid_until: '2026-06-30' })
    const d_water = await device(p_water, 'U3-2001', { meter_type_code: 'water_cold_meter', calibration_year: 2018, calibration_valid_until: '2024-12-31' })
    const d_heat = await device(p_heat, 'U3-3001', { meter_type_code: 'heat_meter', calibration_year: 2021, calibration_valid_until: '2027-12-31' })
    const r_main = await register(d_main, 'total')
    const r_w1 = await register(d_w1, 'total')
    const r_w2 = await register(d_w2, 'total')
    const r_water = await register(d_water, 'volume', { unit_code: 'm3' })
    const r_heat = await register(d_heat, 'heat_energy')
    const reading = async (register_id, reading_date, value, extra = {}) => {
        const j = await api.call('saveReading', { register_id, reading_date, value, ...extra })
        if (!j.success && j.text !== 'IMMO_DUPLICATE') throw new Error(`saveReading ${reading_date}: ${j.text} ${j.payload?.message}`)
    }
    // zwei volle Jahre, quartalsweise, plausibel steigend
    const dates = ['2023-12-31', '2024-12-31', '2025-12-31']
    const series = (r, start, per_year) => Promise.all(dates.map((d, i) => reading(r, d, start + per_year * i)))
    await series(r_main, 10000, 9000)
    await series(r_w1, 4000, 2500)
    await series(r_w2, 3000, 2200)
    await series(r_water, 200, 80)
    await series(r_heat, 5000, 6000)
    return { building_id, units: { w1, w2, gast }, points: { main: p_main, w1: p_w1, w2: p_w2, rest: p_rest, water: p_water, heat: p_heat },
        devices: { main: d_main, w1: d_w1, w2: d_w2, water: d_water, heat: d_heat }, registers: { main: r_main, w1: r_w1, w2: r_w2, water: r_water, heat: r_heat } }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
    seedMeters().then(r => console.log(JSON.stringify(r)), e => { console.error('FEHLER', e.message); process.exit(1) })
}
