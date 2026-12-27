// tests/part_search/signatur.mjs
//
// Test der Mozilla-Signatur für die Firefox-Erweiterung der Teilesuche, ganz ohne echtes
// addons.mozilla.org: ein nachgebauter AMO-Server auf 127.0.0.1 (API v5, prüft JWT und
// Anfragen so streng wie das Original) nimmt den Signierbefehl entgegen
// (backend/cli/part-search-extension-sign.php), und die Auslieferung
// (backend/webhook/part-search-extension.php) läuft über `php -S` auf 127.0.0.1.
// Nicht geprüft werden kann die echte Signatur und die Installation in Firefox: dafür
// braucht es ein Mozilla-Konto.
//
// Aufruf: node tests/part_search/signatur.mjs
// Temporäre Dateien liegen unter $TMPDIR (Vorgabe /tmp); der Linter (npx addons-linter)
// braucht Netz für das öffentliche npm-Paket, sonst wird er übersprungen und das gemeldet.

import http from 'node:http'
import net from 'node:net'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import crypto from 'node:crypto'
import zlib from 'node:zlib'
import { spawn, spawnSync } from 'node:child_process'

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '../..')
const CLI = root + '/backend/cli/part-search-extension-sign.php'
const TMP = fs.mkdtempSync(path.join(os.tmpdir(), 'oserp-signatur-'))
// Wie backend/data auf dem Server: setgid, damit der Webserver (Gruppe) lesen kann, was der Befehl anlegt
fs.chmodSync(TMP, 0o2750)
const EXT_DIR = path.join(TMP, 'ablage')
const ISSUER = 'user:12345:67'
const SECRET = 'geheimnis-' + crypto.randomBytes(12).toString('hex')

let failed = 0
const check = (what, ok, detail = '') => {
    if (!ok) failed++
    console.log(ok ? `  ok    ${what}` : `  FEHLER ${what}${detail ? ' — ' + (typeof detail === 'string' ? detail : JSON.stringify(detail)) : ''}`)
}
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms))

// ── Zip lesen und schreiben ──

function readZip(buf) {
    const end = buf.lastIndexOf(Buffer.from('PK\x05\x06', 'latin1'))
    if (end < 0) return null
    const entries = buf.readUInt16LE(end + 10)
    let pos = buf.readUInt32LE(end + 16)
    const out = {}
    for (let i = 0; i < entries; i++) {
        const method = buf.readUInt16LE(pos + 10)
        const csize = buf.readUInt32LE(pos + 20)
        const nlen = buf.readUInt16LE(pos + 28), elen = buf.readUInt16LE(pos + 30), clen = buf.readUInt16LE(pos + 32)
        const off = buf.readUInt32LE(pos + 42)
        const name = buf.toString('utf8', pos + 46, pos + 46 + nlen)
        pos += 46 + nlen + elen + clen
        const start = off + 30 + buf.readUInt16LE(off + 26) + buf.readUInt16LE(off + 28)
        const data = buf.subarray(start, start + csize)
        out[name] = method === 8 ? zlib.inflateRawSync(data) : Buffer.from(data)
    }
    return out
}

/** ZIP schreiben; Textdateien komprimiert, damit der Leser in der Erweiterung auch Methode 8 kennen muss */
function writeZip(files) {
    const parts = [], central = []
    let offset = 0
    for (const [name, content] of Object.entries(files)) {
        const raw = Buffer.from(content)
        const deflate = /\.(json|js|sf|mf)$/.test(name)
        const data = deflate ? zlib.deflateRawSync(raw) : raw
        const nameBuf = Buffer.from(name)
        const head = Buffer.alloc(30)
        head.write('PK\x03\x04', 0, 'latin1'); head.writeUInt16LE(20, 4); head.writeUInt16LE(deflate ? 8 : 0, 8)
        head.writeUInt32LE(zlib.crc32(raw), 14); head.writeUInt32LE(data.length, 18); head.writeUInt32LE(raw.length, 22); head.writeUInt16LE(nameBuf.length, 26)
        const cen = Buffer.alloc(46)
        cen.write('PK\x01\x02', 0, 'latin1'); cen.writeUInt16LE(20, 4); cen.writeUInt16LE(20, 6); cen.writeUInt16LE(deflate ? 8 : 0, 10)
        cen.writeUInt32LE(zlib.crc32(raw), 16); cen.writeUInt32LE(data.length, 20); cen.writeUInt32LE(raw.length, 24); cen.writeUInt16LE(nameBuf.length, 28); cen.writeUInt32LE(offset, 42)
        parts.push(head, nameBuf, data)
        central.push(cen, nameBuf)
        offset += head.length + nameBuf.length + data.length
    }
    const cd = Buffer.concat(central)
    const eocd = Buffer.alloc(22)
    eocd.write('PK\x05\x06', 0, 'latin1'); eocd.writeUInt16LE(Object.keys(files).length, 8); eocd.writeUInt16LE(Object.keys(files).length, 10)
    eocd.writeUInt32LE(cd.length, 12); eocd.writeUInt32LE(offset, 16)
    return Buffer.concat([...parts, cd, eocd])
}

// ── nachgebauter AMO-Server ──

const b64u = buf => Buffer.from(buf).toString('base64url')

class FakeAmo {
    constructor() {
        this.addons = new Map()   // guid → { owner, versions: [{ id, version, channel, status, polls, upload, files }] }
        this.uploads = new Map()
        this.jtis = new Set()
        this.requests = []        // { method, path }
        this.tokens = []          // gesehene JWT, die in keiner Ausgabe vorkommen dürfen
        this.problems = []        // Verstöße gegen die Regeln der Schnittstelle
        this.mirrorHeaders = []   // Köpfe, die der fremde Host beim Laden gesehen hat
        this.nextId = 100
        this.reset()
    }
    reset(opts = {}) {
        this.opts = { processedAfter: 1, approveAfter: 1, pageSize: 2, hidden: new Set(), foreign: new Set(), throttle: 0, flaky: 0, ...opts }
    }
    count(method, pattern) { return this.requests.filter(r => r.method === method && pattern.test(r.path)).length }

    /** Prüft das JWT wie AMO: HS256 gegen das Secret, Ablauf höchstens 300 s, jti nie doppelt */
    auth(req) {
        const header = req.headers.authorization || ''
        const m = /^JWT ([\w-]+)\.([\w-]+)\.([\w-]+)$/.exec(header)
        if (!m) return 'Authorization muss mit JWT beginnen'
        this.tokens.push(header.slice(4))
        let head, claims
        try { head = JSON.parse(Buffer.from(m[1], 'base64url')); claims = JSON.parse(Buffer.from(m[2], 'base64url')) } catch { return 'JWT nicht lesbar' }
        if (head.alg !== 'HS256') return 'Algorithmus ist nicht HS256'
        const expected = crypto.createHmac('sha256', SECRET).update(m[1] + '.' + m[2]).digest()
        const given = Buffer.from(m[3], 'base64url')
        if (given.length !== expected.length || !crypto.timingSafeEqual(given, expected)) return 'Signatur stimmt nicht'
        if (claims.iss !== ISSUER) return 'iss stimmt nicht'
        const now = Math.floor(Date.now() / 1000)
        if (!Number.isInteger(claims.iat) || !Number.isInteger(claims.exp) || claims.exp - claims.iat > 300 || claims.exp <= claims.iat) return 'exp - iat falsch'
        if (claims.exp < now || claims.iat > now + 60) return 'JWT abgelaufen oder aus der Zukunft'
        if (typeof claims.jti !== 'string' || claims.jti.length < 8) return 'jti fehlt'
        if (this.jtis.has(claims.jti)) { this.problems.push('jti doppelt verwendet'); return 'jti doppelt' }
        this.jtis.add(claims.jti)
        return ''
    }

    manifestOf(zipBuf) {
        const files = readZip(zipBuf)
        if (!files || !files['manifest.json']) return { error: 'manifest.json fehlt ganz oben im Paket' }
        let manifest
        try { manifest = JSON.parse(files['manifest.json']) } catch { return { error: 'manifest.json ist kein JSON' } }
        return { files, manifest }
    }

    validate(zipBuf) {
        const { files, manifest, error } = this.manifestOf(zipBuf)
        const messages = []
        if (error) return { ok: false, messages: [{ type: 'error', message: error, description: ['Das Paket ist kein gültiges Add-on.'] }] }
        const gecko = manifest.browser_specific_settings?.gecko ?? {}
        if (!/^(\{[0-9a-f-]{36}\}|[a-zA-Z0-9-._]*@[a-zA-Z0-9-._]+)$/.test(gecko.id ?? '') || gecko.id.length > 80) messages.push({ type: 'error', message: 'Ungültige Kennung', description: gecko.id })
        if (!/^(0|[1-9]\d{0,8})(\.(0|[1-9]\d{0,8})){0,3}$/.test(manifest.version ?? '')) messages.push({ type: 'error', message: 'Ungültige Version', description: manifest.version })
        if (gecko.update_url !== undefined && !String(gecko.update_url).startsWith('https://')) messages.push({ type: 'error', message: 'update_url muss https sein' })
        if (!gecko.data_collection_permissions?.required?.length) messages.push({ type: 'warning', message: 'data_collection_permissions fehlt' })
        if (this.opts.failValidation) messages.push({ type: 'error', message: 'MANIFEST_FIELD_REQUIRED', description: ['Pflichtfeld fehlt (Test).'] })
        return { ok: !messages.some(m => m.type === 'error'), messages, files, manifest }
    }

    file(version) {
        // „signiert“: dieselben Dateien plus Signaturdateien; opts.unsigned liefert das Paket unverändert zurück
        if (this.opts.unsigned) return writeZip(version.files)
        version.signed ??= writeZip({
            ...version.files,
            'META-INF/mozilla.rsa': crypto.randomBytes(64),
            'META-INF/mozilla.sf': 'Signature-Version: 1.0\n',
            'META-INF/manifest.mf': 'Manifest-Version: 1.0\n',
        })
        return version.signed
    }

    async handle(req, res, port, mirrorPort) {
        const url = new URL(req.url, 'http://127.0.0.1')
        const chunks = []
        for await (const c of req) chunks.push(c)
        const body = Buffer.concat(chunks)
        const send = (status, json, headers = {}) => {
            const text = typeof json === 'string' ? json : JSON.stringify(json)
            res.writeHead(status, { 'Content-Type': 'application/json', ...headers })
            res.end(text)
        }
        this.requests.push({ method: req.method, path: url.pathname + url.search })

        const denied = this.auth(req)
        if (denied) return send(401, { detail: 'Signature verification failed: ' + denied, code: 'ERROR_SIGNATURE_INVALID' })
        if (this.opts.flaky > 0) { this.opts.flaky--; return send(503, 'Wartung') }
        if (this.opts.forbid) return send(403, { detail: 'Please accept the Firefox Add-on Distribution Agreement first (test).' })

        // Download der signierten Datei: nur mit gültigem Authorization-Kopf; leitet auf einen fremden Host weiter
        let m = /^\/download\/(\d+)\/(.+\.xpi)$/.exec(url.pathname)
        if (m) {
            const found = [...this.addons.values()].flatMap(a => a.versions).find(v => String(v.fileId) === m[1])
            if (!found) return send(404, { detail: 'Not found' })
            res.writeHead(302, { Location: `http://127.0.0.1:${mirrorPort}/mirror/${m[1]}/${m[2]}` })
            return res.end()
        }

        if (!url.pathname.startsWith('/api/v5/addons/')) return send(404, { detail: 'Not found' })
        const rest = url.pathname.slice('/api/v5/addons/'.length)

        // POST upload/
        if (req.method === 'POST' && rest === 'upload/') {
            if (this.opts.throttle > 0) {
                this.opts.throttle--
                return send(429, { detail: 'Request was throttled. Expected available in 1 seconds.' }, { 'Retry-After': '1' })
            }
            const ctype = req.headers['content-type'] || ''
            const bm = /^multipart\/form-data; boundary=(.+)$/.exec(ctype)
            if (!bm) return send(400, { upload: ['Kein multipart.'] })
            const fields = parseMultipart(body, bm[1])
            // Nur „unlisted“: mit „listed“ entstünde ein Eintrag im öffentlichen Katalog (Pflichtangaben, Handprüfung)
            if (fields.channel?.value !== 'unlisted') { this.problems.push(`channel ist nicht unlisted: ${fields.channel?.value}`); return send(400, { channel: ['Ungültig.'] }) }
            if (!fields.upload?.filename || !/\.(zip|xpi)$/.test(fields.upload.filename)) { this.problems.push('Dateiname endet nicht auf .zip/.xpi'); return send(400, { upload: ['Unsupported file type.'] }) }
            const uuid = crypto.randomUUID()
            this.uploads.set(uuid, { buf: fields.upload.data, channel: fields.channel.value, polls: 0, used: false })
            return send(201, { uuid, channel: fields.channel.value, processed: false, valid: false, submitted: false })
        }
        // GET upload/<uuid>/
        if (req.method === 'GET' && (m = /^upload\/([0-9a-f-]{36})\/$/.exec(rest))) {
            const up = this.uploads.get(m[1])
            if (!up) return send(404, { detail: 'Not found' })
            if (++up.polls <= this.opts.processedAfter) return send(200, { uuid: m[1], processed: false, valid: false, validation: null })
            const v = this.validate(up.buf)
            return send(200, { uuid: m[1], channel: up.channel, processed: true, valid: v.ok, submitted: up.used, validation: { messages: v.messages } })
        }
        // PUT addon/<guid>/
        if (req.method === 'PUT' && (m = /^addon\/([^/]+)\/$/.exec(rest))) {
            const guid = decodeURIComponent(m[1])
            if (!/^application\/json/.test(req.headers['content-type'] || '')) { this.problems.push('PUT ohne Content-Type: application/json'); return send(415, { detail: 'Unsupported media type' }) }
            let payload
            try { payload = JSON.parse(body) } catch { return send(400, { detail: 'JSON?' }) }
            const up = this.uploads.get(payload?.version?.upload)
            if (!up || up.used) return send(400, { version: { upload: ['Ungültiger oder schon verwendeter Upload.'] } })
            const v = this.validate(up.buf)
            if (!v.ok) return send(400, { upload: ['Prüfung nicht bestanden.'] })
            if (v.manifest.browser_specific_settings.gecko.id !== guid) { this.problems.push('GUID in der Adresse ≠ Kennung im Manifest'); return send(400, { version: ['Die Kennung im Manifest passt nicht zur Adresse.'] }) }
            let addon = this.addons.get(guid)
            if (!addon && this.opts.foreign.has(guid)) return send(409, { upload: ['Duplicate add-on ID found.'] })
            const number = v.manifest.version
            if (this.opts.hidden.has(number) || addon?.versions.some(x => x.version === number)) return send(409, { version: [`Version ${number} already exists.`] })
            const created = !addon
            if (created) { addon = { versions: [] }; this.addons.set(guid, addon) }
            up.used = true
            const entry = { id: this.nextId++, fileId: this.nextId++, version: number, channel: 'unlisted', polls: 0, files: v.files }
            addon.versions.push(entry)
            const view = { id: entry.id, version: number, edit_url: `https://addons.example.test/developers/addon/${encodeURIComponent(guid)}/versions/${entry.id}` }
            // Neu angelegt: „version“ wie web-ext es kennt; sonst nur latest_unlisted_version, damit der Client beides lesen können muss
            return send(created ? 201 : 200, created ? { guid, version: view } : { guid, latest_unlisted_version: view })
        }
        // GET addon/<guid>/versions/ (Liste) und versions/<id|vN>/ (Version)
        if (req.method === 'GET' && (m = /^addon\/([^/]+)\/versions\/(?:([^/]+)\/)?$/.exec(rest))) {
            const guid = decodeURIComponent(m[1])
            const addon = this.addons.get(guid)
            if (!addon) return send(404, { detail: 'Not found.' })
            if (!m[2]) {
                const all = url.searchParams.get('filter') === 'all_with_unlisted'
                const list = all ? addon.versions : addon.versions.filter(v => v.channel === 'listed')
                const size = Math.min(Number(url.searchParams.get('page_size')) || 25, this.opts.pageSize)
                const page = Number(url.searchParams.get('page')) || 1
                const next = page * size < list.length ? `http://127.0.0.1:${port}${url.pathname}?filter=${url.searchParams.get('filter')}&page_size=${size}&page=${page + 1}` : null
                return send(200, { count: list.length, next, previous: null, results: list.slice((page - 1) * size, page * size).map(v => ({ id: v.id, version: v.version, channel: v.channel })) })
            }
            const entry = addon.versions.find(v => String(v.id) === m[2] || 'v' + v.version === m[2])
            if (!entry) return send(404, { detail: 'Not found.' })
            const ready = !this.opts.neverApprove && ++entry.polls > this.opts.approveAfter
            return send(200, {
                id: entry.id, version: entry.version, channel: 'unlisted', is_disabled: false,
                file: { id: entry.fileId, status: ready ? 'public' : 'unreviewed', url: `http://127.0.0.1:${port}/download/${entry.fileId}/oserp-teilesuche-${entry.version}.xpi`, hash: 'sha256:' + (this.opts.badHash ? 'f'.repeat(64) : crypto.createHash('sha256').update(this.file(entry)).digest('hex')) },
            })
        }
        return send(404, { detail: 'Not found' })
    }
}

/** Zerlegt multipart/form-data in Felder */
function parseMultipart(body, boundary) {
    const fields = {}
    const text = body.toString('latin1')
    for (const part of text.split('--' + boundary).slice(1)) {
        if (part.startsWith('--')) break
        const split = part.indexOf('\r\n\r\n')
        const head = part.slice(0, split)
        const content = part.slice(split + 4, part.length - 2)
        const name = /name="([^"]+)"/.exec(head)?.[1]
        if (!name) continue
        const filename = /filename="([^"]*)"/.exec(head)?.[1]
        fields[name] = { value: filename === undefined ? content : undefined, filename, data: filename === undefined ? undefined : Buffer.from(content, 'latin1') }
    }
    return fields
}

const listen = server => new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve(server.address().port)))

// ── Hilfen für Befehl und Webserver ──

const baseEnv = { ...process.env }
for (const k of ['AMO_JWT_ISSUER', 'AMO_JWT_SECRET', 'OSERP_AMO_URL', 'OSERP_PART_SEARCH_EXTENSION_DIR', 'OSERP_AMO_PAUSE']) delete baseEnv[k]

/** Signierbefehl ausführen (asynchron: der nachgebaute Server läuft im selben Prozess) */
function sign(amoPort, origin, args = [], env = {}) {
    return new Promise(resolve => {
        const child = spawn('php', [CLI, origin, ...args], {
            stdio: ['ignore', 'pipe', 'pipe'],
            env: { ...baseEnv, AMO_JWT_ISSUER: ISSUER, AMO_JWT_SECRET: SECRET, OSERP_AMO_URL: `http://127.0.0.1:${amoPort}/api/v5/`, OSERP_PART_SEARCH_EXTENSION_DIR: EXT_DIR, OSERP_AMO_PAUSE: '0.05', ...env },
        })
        let out = '', err = ''
        child.stdout.on('data', d => out += d)
        child.stderr.on('data', d => err += d)
        child.on('close', code => resolve({ code, out, err, all: out + err }))
    })
}

const stateOf = host => { try { return JSON.parse(fs.readFileSync(path.join(EXT_DIR, host, 'state.json'), 'utf8')) } catch { return null } }
const xpis = host => { try { return fs.readdirSync(path.join(EXT_DIR, host)).filter(f => f.endsWith('.xpi')) } catch { return [] } }

/** PHP-Aufruf mit lib/extension.php; liefert JSON */
function php(code, env = {}) {
    const out = spawnSync('php', ['-r', `class ApiError extends Exception { function __construct($id, $message) { parent::__construct($message); } } require '${root}/backend/api/part_search/lib/extension.php'; ${code}`], { env: { ...baseEnv, ...env } })
    try { return JSON.parse(out.stdout.toString().trim().split('\n').pop()) } catch { return { fehler: out.stdout.toString() + out.stderr.toString() } }
}

/** Rohe HTTP-Anfrage, um auch Köpfe zu senden, die ein Client-Paket nicht erlaubt */
function raw(port, text) {
    return new Promise(resolve => {
        const socket = net.connect(port, '127.0.0.1', () => socket.write(text))
        const chunks = []
        socket.on('data', d => chunks.push(d))
        socket.on('close', () => {
            const buf = Buffer.concat(chunks)
            const split = buf.indexOf('\r\n\r\n')
            const head = buf.subarray(0, split).toString('latin1')
            resolve({ status: Number(/^HTTP\/1\.\d (\d+)/.exec(head)?.[1]), headers: Object.fromEntries(head.split('\r\n').slice(1).map(l => [l.slice(0, l.indexOf(':')).toLowerCase(), l.slice(l.indexOf(':') + 1).trim()])), body: buf.subarray(split + 4) })
        })
    })
}
const get = (port, query, host) => raw(port, `GET /webhook/part-search-extension.php${query} HTTP/1.1\r\nHost: ${host}\r\nConnection: close\r\n\r\n`)

async function waitPort(port) {
    for (let i = 0; i < 100; i++) {
        if (await new Promise(r => { const s = net.connect(port, '127.0.0.1', () => { s.destroy(); r(true) }); s.on('error', () => r(false)) })) return
        await sleep(100)
    }
    throw new Error('php -S startet nicht')
}
const freePort = () => new Promise(resolve => { const s = net.createServer(); s.listen(0, '127.0.0.1', () => { const p = s.address().port; s.close(() => resolve(p)) }) })

const children = []
async function phpServer(dir) {
    const port = await freePort()
    const child = spawn('php', ['-S', `127.0.0.1:${port}`, '-t', root + '/backend'], { stdio: 'ignore', env: { ...baseEnv, OSERP_PART_SEARCH_EXTENSION_DIR: dir } })
    children.push(child)
    await waitPort(port)
    return port
}

// ── Lauf ──

const fake = new FakeAmo()
const amoServer = http.createServer((req, res) => fake.handle(req, res, amoServer.address().port, mirrorServer.address().port).catch(error => { res.writeHead(500); res.end(String(error)) }))
const mirrorServer = http.createServer((req, res) => {
    fake.mirrorHeaders.push(req.headers)
    const m = /^\/mirror\/(\d+)\//.exec(req.url)
    const found = [...fake.addons.values()].flatMap(a => a.versions).find(v => String(v.fileId) === m?.[1])
    if (!found) { res.writeHead(404); return res.end() }
    const body = fake.file(found)
    res.writeHead(200, { 'Content-Type': 'application/octet-stream', 'Content-Length': body.length })
    res.end(body)
})
const amoPort = await listen(amoServer)
await listen(mirrorServer)
const origin = host => `https://${host}`
const outputs = []   // alles, was der Befehl je ausgegeben hat: darf kein Secret und kein Token enthalten
const run = async (...args) => { const r = await sign(amoPort, ...args); outputs.push(r.all); return r }

try {
    console.log('\nPaket je Installation (lib/extension.php)')
    const pkg = php(`
        $a = partSearchExtensionFiles('https://ERP.Example.de:8443', 'firefox', 7);
        $b = partSearchExtensionFiles('https://erp.example.de', 'firefox');
        $c = partSearchExtensionFiles('http://erp.example.de', 'firefox', 2);
        $d = partSearchExtensionFiles('https://erp.example.de', 'chrome');
        $e = partSearchExtensionFiles('https://erp.example.de', 'chrome', 3);
        $long = str_repeat('a', 70).'.example.de';
        echo json_encode([
            'a' => json_decode($a['manifest.json'], true), 'b' => json_decode($b['manifest.json'], true), 'c' => json_decode($c['manifest.json'], true),
            'd' => json_decode($d['oserp-teilesuche/manifest.json'], true), 'e' => json_decode($e['oserp-teilesuche/manifest.json'], true),
            'id_long' => partSearchExtensionId($long), 'fp1' => partSearchExtensionFingerprint('https://erp.example.de'), 'fp1b' => partSearchExtensionFingerprint('https://erp.example.de'),
            'fp2' => partSearchExtensionFingerprint('https://andere.example.de'), 'fp_http' => partSearchExtensionFingerprint('http://erp.example.de'),
            'source' => partSearchExtensionSourceVersion(), 'zip_ok' => str_starts_with(partSearchExtensionZip('https://erp.example.de', 'firefox', 1), "PK\\x03\\x04"),
            'bad' => (function () { try { partSearchExtensionFiles('https://erp.example.de', 'firefox', 0); } catch (Throwable $e) { return 'abgelehnt'; } return 'angenommen'; })(),
        ]);`)
    const gecko = pkg.a?.browser_specific_settings?.gecko ?? {}
    check('Kennung je Installation, Host kleingeschrieben und ohne Port', gecko.id === 'oserp-teilesuche@erp.example.de', gecko.id)
    check('Version mit Build-Nummer: <Quellversion>.<build>', pkg.a?.version === `${pkg.source}.7`, pkg.a?.version)
    check('https mit Build: update_url zeigt auf die Auslieferung (mit Port)', gecko.update_url === 'https://erp.example.de:8443/webhook/part-search-extension.php?f=updates', gecko.update_url)
    check('Datenangaben und Mindestversion 140.0', gecko.strict_min_version === '140.0' && JSON.stringify(gecko.data_collection_permissions?.required) === '["websiteContent","browsingActivity","authenticationInfo"]')
    check('ohne Build: Version des Quell-Manifests, keine update_url, trotzdem eigene Kennung',
        pkg.b?.version === pkg.source && !pkg.b.browser_specific_settings.gecko.update_url && pkg.b.browser_specific_settings.gecko.id === 'oserp-teilesuche@erp.example.de')
    check('Adresse ohne https: kein update_url, auch mit Build', pkg.c?.browser_specific_settings?.gecko?.update_url === undefined && pkg.c?.version === `${pkg.source}.2`)
    check('Chrome-Fassung unverändert (keine Kennung, keine Version mit Build)', pkg.d?.browser_specific_settings === undefined && pkg.e?.version === pkg.d?.version && pkg.d?.content_scripts?.[0]?.matches?.[0] === 'https://erp.example.de/*')
    check('lange Hosts: Kennung höchstens 80 Zeichen, mit Hash', /^oserp-teilesuche@h[0-9a-f]{24}$/.test(pkg.id_long) && pkg.id_long.length <= 80, pkg.id_long)
    check('Fingerabdruck stabil, je Adresse verschieden, mit https anders als ohne', pkg.fp1 === pkg.fp1b && pkg.fp1 !== pkg.fp2 && pkg.fp1 !== pkg.fp_http && /^[0-9a-f]{64}$/.test(pkg.fp1))
    check('Build-Nummer 0 wird abgelehnt', pkg.bad === 'abgelehnt')
    check('Paket ist ein ZIP', pkg.zip_ok === true)

    console.log('\nSignieren (nachgebauter AMO-Server)')
    const A = 'erp.example.test'
    let r = await run(origin(A))
    const st1 = stateOf(A)
    const version1 = `${pkg.source}.1`
    check('erste Signatur: Rückgabewert 0', r.code === 0, r.all.slice(-400))
    check('state.json: Kennung, Version, Build, Datei, Hash, Fingerabdruck, Zeitpunkt',
        st1 && st1.id === `oserp-teilesuche@${A}` && st1.version === version1 && st1.build === 1 && st1.file === `oserp-teilesuche-${version1}.xpi`
        && st1.origin === origin(A) && /^[0-9a-f]{64}$/.test(st1.sha256) && st1.fingerprint === php(`echo json_encode(partSearchExtensionFingerprint('${origin(A)}'));`) && !!st1.signed_at && !st1.pending, st1)
    const xpi1 = xpis(A)
    check('genau eine .xpi liegt in der Ablage', xpi1.length === 1 && xpi1[0] === st1?.file, xpi1)
    const bytes1 = fs.readFileSync(path.join(EXT_DIR, A, st1.file))
    check('sha256 in state.json ist der der Datei', crypto.createHash('sha256').update(bytes1).digest('hex') === st1.sha256)
    const mode = p => (fs.statSync(p).mode & 0o7777).toString(8)
    check('Rechte: Verzeichnisse 0750 und setgid vom Elternverzeichnis übernommen, Dateien 0640', mode(path.join(EXT_DIR, A)) === '2750' && mode(EXT_DIR) === '2750' && mode(path.join(EXT_DIR, A, st1.file)) === '640' && mode(path.join(EXT_DIR, A, 'state.json')) === '640',
        [mode(path.join(EXT_DIR, A)), mode(path.join(EXT_DIR, A, st1.file)), mode(path.join(EXT_DIR, A, 'state.json'))])
    check('keine liegengebliebenen temporären Dateien', fs.readdirSync(path.join(EXT_DIR, A)).every(f => !f.endsWith('.tmp')))
    const signedZip = readZip(bytes1)
    const signedManifest = JSON.parse(signedZip['manifest.json'])
    check('signierte Datei: Signatur, Kennung, Version, update_url im Manifest',
        !!signedZip['META-INF/mozilla.rsa'] && signedManifest.browser_specific_settings.gecko.id === st1.id && signedManifest.version === version1
        && signedManifest.browser_specific_settings.gecko.update_url === `https://${A}/webhook/part-search-extension.php?f=updates`)
    check('Add-on wurde neu angelegt (PUT, vorher Versionsliste = 404)', fake.addons.has(st1.id) && fake.count('PUT', /addon\//) === 1 && fake.count('GET', /versions\/\?filter=all_with_unlisted/) >= 1)
    check('Hochladen: Kanal unlisted, multipart, Name auf .zip (der Server prüft das streng)', fake.count('POST', /upload\/$/) === 1 && fake.problems.length === 0 && [...fake.uploads.values()].every(u => u.channel === 'unlisted'), fake.problems)
    const foreignSaw = fake.mirrorHeaders
    check('Weiterleitung auf fremden Host: kein Authorization-Kopf dorthin', foreignSaw.length === 1 && foreignSaw[0].authorization === undefined, foreignSaw.map(h => Object.keys(h)))

    // Nichts geändert → nichts hochgeladen
    const postsBefore = fake.count('POST', /upload\/$/)
    r = await run(origin(A))
    check('zweiter Lauf ohne Änderung: Hinweis, nichts hochgeladen, Rückgabewert 0',
        r.code === 0 && /nichts geändert/.test(r.out) && fake.count('POST', /upload\/$/) === postsBefore && stateOf(A).version === version1, r.all.slice(-300))
    r = await run(origin(A), ['--status'])
    check('--status zeigt den Stand und rührt nichts an', r.code === 0 && r.out.includes(version1) && r.out.includes('ja, seit der Signatur') && fake.count('POST', /upload\/$/) === postsBefore, r.out)

    // --force → nächster Build, alte Datei weg
    r = await run(origin(A), ['--force'])
    const version2 = `${pkg.source}.2`
    check('--force: nächster Build, alte .xpi entfernt', r.code === 0 && stateOf(A)?.version === version2 && JSON.stringify(xpis(A)) === JSON.stringify([`oserp-teilesuche-${version2}.xpi`]), [r.all.slice(-300), xpis(A)])

    // Fingerabdruck geändert (Quelle geändert) → ohne --force signieren
    const stFp = stateOf(A)
    fs.writeFileSync(path.join(EXT_DIR, A, 'state.json'), JSON.stringify({ ...stFp, fingerprint: 'alt' }))
    r = await run(origin(A))
    check('geänderter Inhalt (anderer Fingerabdruck): signiert ohne --force', r.code === 0 && stateOf(A)?.version === `${pkg.source}.3`, r.all.slice(-300))

    // Zustand gelöscht → Build aus der Versionsliste (Seiten zu 2 Einträgen)
    fs.rmSync(path.join(EXT_DIR, A), { recursive: true })
    r = await run(origin(A))
    check('Zustand gelöscht: Build aus der Versionsliste von AMO (alle Seiten), nächste ist .4',
        r.code === 0 && stateOf(A)?.version === `${pkg.source}.4` && fake.count('GET', /page=2/) >= 1, [r.all.slice(-300), stateOf(A)?.version])

    // 409: Version existiert, ohne dass wir es wussten
    fake.reset({ hidden: new Set([`${pkg.source}.5`, `${pkg.source}.6`]) })
    r = await run(origin(A), ['--force'])
    check('409 „already exists“: Build erhöht und erneut hochgeladen', r.code === 0 && stateOf(A)?.version === `${pkg.source}.7` && /gibt es bei Mozilla schon/.test(r.out), [r.all.slice(-400), stateOf(A)?.version])
    fake.reset()

    // 429 mit Retry-After
    const T = 'throttle.example.test'
    fake.reset({ throttle: 2 })
    const t0 = Date.now()
    r = await run(origin(T))
    check('429 mit Retry-After: wartet und macht weiter', r.code === 0 && stateOf(T)?.version === version1 && Date.now() - t0 >= 1900 && fake.count('POST', /upload\/$/) >= 3, [r.all.slice(-300), Date.now() - t0])

    // 5xx
    const J = 'flaky.example.test'
    fake.reset({ flaky: 3 })
    r = await run(origin(J))
    check('5xx: einige Wiederholungen mit Pause, dann Erfolg', r.code === 0 && stateOf(J)?.version === version1, r.all.slice(-300))

    // Prüfung schlägt fehl
    const C = 'invalid.example.test'
    fake.reset({ failValidation: true })
    const putsBefore = fake.count('PUT', /addon\//)
    r = await run(origin(C))
    check('Prüfung abgelehnt: Meldungen lesbar, Rückgabewert 1', r.code === 1 && /MANIFEST_FIELD_REQUIRED/.test(r.err) && /Pflichtfeld fehlt/.test(r.err), r.all.slice(-400))
    check('Prüfung abgelehnt: nichts gespeichert, kein PUT', stateOf(C) === null && xpis(C).length === 0 && fake.count('PUT', /addon\//) === putsBefore)
    fake.reset()

    // falsches Secret
    const D = 'auth.example.test'
    const wrong = 'falsches-secret-' + crypto.randomBytes(6).toString('hex')
    r = await run(origin(D), [], { AMO_JWT_SECRET: wrong })
    check('falsches Secret: 401-Meldung auf Deutsch, Rückgabewert 1', r.code === 1 && /401/.test(r.err) && /Uhr/.test(r.err), r.all.slice(-400))
    check('falsches Secret taucht in keiner Ausgabe auf', !r.all.includes(wrong) && !r.all.includes(SECRET) && !r.all.includes(ISSUER))
    check('nichts gespeichert nach 401', stateOf(D) === null && xpis(D).length === 0)

    // 403 Vereinbarung
    const F = 'forbidden.example.test'
    fake.reset({ forbid: true })
    r = await run(origin(F))
    check('403: Hinweis auf die Vereinbarung und Text von AMO', r.code === 1 && /Vereinbarung/.test(r.err) && /Distribution Agreement first/.test(r.err), r.all.slice(-400))
    fake.reset()

    // Kennung gehört anderem Konto
    const H = 'dup.example.test'
    fake.reset({ foreign: new Set([`oserp-teilesuche@${H}`]) })
    r = await run(origin(H))
    check('409 „Duplicate add-on ID“: Kennung gehört einem anderen Konto', r.code === 1 && /anderen Mozilla-Konto/.test(r.err), r.all.slice(-400))
    fake.reset()

    // Zugangsdaten fehlen (kein Terminal)
    r = await run(origin('nokeys.example.test'), [], { AMO_JWT_ISSUER: '', AMO_JWT_SECRET: '' })
    check('ohne Zugangsdaten und ohne Terminal: Hinweis auf die Umgebungsvariablen, Rückgabewert 1', r.code === 1 && /AMO_JWT_ISSUER/.test(r.err) && /AMO_JWT_SECRET/.test(r.err), r.all.slice(-300))
    r = await run('kein-url', ['--force'])
    check('ungültige Adresse: Rückgabewert 1', r.code === 1 && /http/.test(r.err))
    const argSecret = 'argument-secret-' + crypto.randomBytes(6).toString('hex')
    r = await run(origin(A), [`--secret=${argSecret}`])
    check('Zugangsdaten als Argument werden nicht angenommen und nicht zurückgeschrieben', r.code === 1 && /Unbekannte Option: --secret\b/.test(r.err) && !r.all.includes(argSecret), r.all)

    // Host wird zum Verzeichnisnamen: nur streng geprüfte Hosts
    const dirMode = () => fs.statSync(EXT_DIR).mode & 0o7777
    const modeBefore = dirMode()
    const entriesBefore = fs.readdirSync(EXT_DIR).sort().join(',')
    const hostFails = []
    for (const badOrigin of ['https://..', 'https://.', 'https://erp.example.de.', 'https://-erp.example.de', 'https://erp..example.de', 'https://[::1]']) {
        r = await run(badOrigin)
        if (r.code !== 1) hostFails.push(`${badOrigin}: ${r.code}`)
    }
    check('ungültige Hosts („..“, „.“, Punkt/Bindestrich am Rand): abgelehnt, Rückgabewert 1', hostFails.length === 0, hostFails)
    check('ungültige Hosts: Ablage unverändert (Rechte, Einträge), nichts außerhalb angelegt', dirMode() === modeBefore && fs.readdirSync(EXT_DIR).sort().join(',') === entriesBefore && !fs.existsSync(path.join(EXT_DIR, 'state.json')), [modeBefore.toString(8), dirMode().toString(8)])
    const origins = php(`$r = []; foreach (['https://..', 'https://erp.example.de.', 'https://a..b', 'https://erp.example.de'] as $o) { try { partSearchExtensionOrigin($o); $r[] = 'ok'; } catch (Throwable $e) { $r[] = 'abgelehnt'; } } echo json_encode($r);`)
    check('partSearchExtensionOrigin() lehnt dieselben Hosts ab (gilt auch für die API)', JSON.stringify(origins) === '["abgelehnt","abgelehnt","abgelehnt","ok"]', origins)

    // Sperre: ein zweiter Lauf für denselben Host wartet nicht, sondern meldet es
    const LK = 'lock.example.test'
    fs.mkdirSync(path.join(EXT_DIR, LK), { recursive: true })
    const holder = spawn('php', ['-r', `$h = fopen('${path.join(EXT_DIR, LK)}/.lock', 'c'); flock($h, LOCK_EX); echo "bereit\n"; sleep(30);`], { stdio: ['ignore', 'pipe', 'ignore'] })
    children.push(holder)
    await new Promise(res => holder.stdout.once('data', res))
    const putsLocked = fake.count('POST', /upload\/$/)
    r = await run(origin(LK))
    check('Sperre: läuft schon ein Befehl für diesen Host, meldet der zweite das und lädt nichts hoch', r.code === 1 && /läuft bereits/.test(r.err) && fake.count('POST', /upload\/$/) === putsLocked && !stateOf(LK), r.all)
    r = await run(origin(LK), ['--status'])
    check('Sperre: --status geht trotzdem', r.code === 0 && /noch nicht/.test(r.out), r.all)
    holder.kill()
    fake.reset()
    r = await run(origin(LK))
    check('Sperre frei: der Lauf geht durch', r.code === 0 && stateOf(LK)?.version, r.all.slice(-300))
    check('Sperrdatei: Rechte 0640', (fs.statSync(path.join(EXT_DIR, LK, '.lock')).mode & 0o777) === 0o640)
    fake.reset()

    // Schnittstelle nur über https (Test-Ausnahme: der eigene Rechner)
    r = await run(origin('plainapi.example.test'), [], { OSERP_AMO_URL: 'http://addons.example.invalid/api/v5/' })
    check('OSERP_AMO_URL mit http:// zu einem fremden Host: abgelehnt, bevor ein Token gesendet wird', r.code === 1 && /https/.test(r.err) && !stateOf('plainapi.example.test'), r.all)

    // Kennung und Ablage hängen nur am Host: eine andere Adresse mit anderem Port ersetzt die Signatur, und der Befehl sagt es
    const PT = 'port.example.test'
    r = await run(origin(PT))
    const ptFirst = r.code === 0
    r = await run(`https://${PT}:8443`)
    check('zweite Adresse mit anderem Port auf demselben Host: Hinweis, dass sie die erste ersetzt', ptFirst && r.code === 0 && /bisher https:\/\/port\.example\.test signiert/.test(r.out) && stateOf(PT)?.origin === `https://${PT}:8443`, r.all.slice(-400))

    // Weiterleitungen und Zip-Leser
    const urls = php(`require '${root}/backend/api/part_search/lib/amo.php'; $b = 'https://cdn.example.net:8443/a/b/c.xpi?x=1#f';
        echo json_encode(array_map(fn($l) => PartSearchAmo::resolveUrl($b, $l), ['https://other.example/y', '//other.example/y', '/z/d.xpi', 'd.xpi', '../d.xpi?y=2', './e/../d.xpi', '?q=3', '../../../../up.xpi']));`)
    check('Weiterleitungen nach RFC 3986: absolut, „//host“, „/pfad“, relativ, „..“, „?query“',
        JSON.stringify(urls) === JSON.stringify(['https://other.example/y', 'https://other.example/y', 'https://cdn.example.net:8443/z/d.xpi', 'https://cdn.example.net:8443/a/b/d.xpi',
            'https://cdn.example.net:8443/a/d.xpi?y=2', 'https://cdn.example.net:8443/a/b/d.xpi', 'https://cdn.example.net:8443/a/b/c.xpi?q=3', 'https://cdn.example.net:8443/up.xpi']), urls)
    const bomb = php(`require '${root}/backend/api/part_search/lib/amo.php';
        $data = gzdeflate(str_repeat('A', 5_000_000)); $name = 'manifest.json';
        $loc = "PK\x03\x04".pack('vvvvvVVVvv', 20, 0, 8, 0, 0, 0, strlen($data), 100, strlen($name), 0).$name.$data;
        $cen = "PK\x01\x02".pack('vvvvvvVVVvvvvvVV', 20, 20, 0, 8, 0, 0, 0, strlen($data), 100, strlen($name), 0, 0, 0, 0, 0, 0).$name;
        $zip = $loc.$cen."PK\x05\x06".pack('vvvvVVv', 0, 0, 1, 1, strlen($cen), strlen($loc), 0);
        echo json_encode(['bomb' => partSearchZipRead($zip)]);`)
    check('ZIP-Leser: entpackt nie mehr als die angegebene Größe (Zip-Bombe mit falscher Größenangabe = unlesbar)', bomb.bomb === null, bomb)

    // Freigabe kommt nicht rechtzeitig
    const E = 'slow.example.test'
    fake.reset({ neverApprove: true })
    r = await run(origin(E), ['--wait=1'])
    const stE = stateOf(E)
    check('Freigabe nicht rechtzeitig: Rückgabewert 2, Zustand „wartet“', r.code === 2 && stE?.pending?.version === version1 && !!stE.pending.version_id && /^https:\/\//.test(stE.pending.edit_url) && !stE.file && xpis(E).length === 0, [r.all.slice(-300), stE])
    r = await run(origin(E), ['--status'])
    check('--status nennt die wartende Version', r.code === 0 && /Wartet/.test(r.out) && r.out.includes(version1))
    const postsE = fake.count('POST', /upload\/$/), putsE = fake.count('PUT', /addon\//)
    fake.reset()
    r = await run(origin(E))
    check('nächster Lauf setzt fort: kein neuer Upload, kein PUT', r.code === 0 && fake.count('POST', /upload\/$/) === postsE && fake.count('PUT', /addon\//) === putsE && /Setze fort/.test(r.out), r.all.slice(-300))
    check('nach dem Fortsetzen: signierte Datei da, „wartet“ weg', stateOf(E)?.version === version1 && !stateOf(E).pending && xpis(E).length === 1)

    // unsignierte Datei
    const U = 'unsigned.example.test'
    fake.reset({ unsigned: true })
    r = await run(origin(U))
    check('Server liefert unsignierte Datei: verworfen', r.code === 1 && /nicht übernommen/.test(r.err) && /Signatur/.test(r.err) && xpis(U).length === 0 && !stateOf(U)?.file, r.all.slice(-300))
    fake.reset()

    // Prüfsumme von Mozilla stimmt nicht
    const B = 'hash.example.test'
    fake.reset({ badHash: true })
    r = await run(origin(B))
    check('Prüfsumme von Mozilla passt nicht zur geladenen Datei: verworfen', r.code === 1 && /Prüfsumme/.test(r.err) && xpis(B).length === 0, r.all.slice(-300))
    fake.reset()

    // ohne https
    const P = 'plain.example.test'
    r = await run(`http://${P}`)
    const zipP = stateOf(P) && readZip(fs.readFileSync(path.join(EXT_DIR, P, stateOf(P).file)))
    check('Adresse ohne https: signiert, Hinweis auf „Add-on aus Datei installieren“, kein update_url',
        r.code === 0 && /Add-on aus Datei installieren/.test(r.out) && zipP && JSON.parse(zipP['manifest.json']).browser_specific_settings.gecko.update_url === undefined, r.all.slice(-300))

    check('der nachgebaute Server hat nie gegen die Regeln der Schnittstelle verstoßen (jti, Content-Type, Dateiname …)', fake.problems.length === 0, fake.problems)
    check(`jede Anfrage hatte ein neues JWT (${fake.tokens.length} Anfragen, ${new Set(fake.tokens.map(t => JSON.parse(Buffer.from(t.split('.')[1], 'base64url')).jti)).size} verschiedene jti)`,
        new Set(fake.tokens.map(t => JSON.parse(Buffer.from(t.split('.')[1], 'base64url')).jti)).size === fake.tokens.length)
    const everything = outputs.join('\n') + fs.readdirSync(EXT_DIR, { recursive: true }).filter(f => fs.statSync(path.join(EXT_DIR, f)).isFile() && /\.json$/.test(f)).map(f => fs.readFileSync(path.join(EXT_DIR, f), 'utf8')).join('\n')
    check('Secret und Token stehen in keiner Ausgabe und in keiner Datei der Ablage', !everything.includes(SECRET) && !fake.tokens.some(t => everything.includes(t)) && !everything.includes(ISSUER))

    // ── Auslieferung ──
    console.log('\nAuslieferung (php -S)')
    const web = await phpServer(EXT_DIR)
    const stA = stateOf(A)
    const fileA = fs.readFileSync(path.join(EXT_DIR, A, stA.file))
    let res = await get(web, '?f=updates', A)
    const upd = (() => { try { return JSON.parse(res.body.toString()) } catch { return null } })()
    const entry = upd?.addons?.[stA.id]?.updates?.[0]
    check('updates: JSON mit Kennung, Version, update_link, Hash = sha256 der Datei, Mindestversion',
        res.status === 200 && entry?.version === stA.version && entry.update_hash === 'sha256:' + crypto.createHash('sha256').update(fileA).digest('hex')
        && entry.update_link === `https://${A}/webhook/part-search-extension.php?f=xpi&v=${stA.version}` && entry.applications?.gecko?.strict_min_version === '140.0', res.body.toString())
    res = await get(web, `?f=xpi&v=${stA.version}`, A)
    check('xpi: Content-Type application/x-xpinstall, Content-Length, kein Content-Disposition, Bytes gleich',
        res.status === 200 && res.headers['content-type'] === 'application/x-xpinstall' && Number(res.headers['content-length']) === fileA.length
        && res.headers['content-disposition'] === undefined && /no-cache/.test(res.headers['cache-control']) && res.body.equals(fileA), res.headers)
    res = await get(web, '?f=xpi', `${A.toUpperCase()}:8443`)
    check('Host mit Port und Großbuchstaben wird erkannt; v ist freiwillig', res.status === 200 && res.body.equals(fileA))
    res = await get(web, '?f=updates', 'anderer.example.test')
    check('fremder Host bei mehreren Installationen: updates leer', res.status === 200 && res.body.toString().replace(/\s/g, '') === '{"addons":{}}', res.body.toString())
    res = await get(web, '?f=xpi', 'anderer.example.test')
    check('fremder Host bei mehreren Installationen: xpi 404', res.status === 404)

    // genau eine Installation (Betrieb hinter einem Proxy)
    const single = path.join(TMP, 'einzeln')
    fs.cpSync(path.join(EXT_DIR, A), path.join(single, A), { recursive: true })
    const webSingle = await phpServer(single)
    res = await get(webSingle, '?f=xpi', 'intern.proxy.local')
    check('genau eine Installation vorhanden: sie wird auch bei anderem Host geliefert', res.status === 200 && res.body.equals(fileA))

    // Datei verschwindet, während der Befehl aufräumt: kein halbes Ergebnis
    fs.rmSync(path.join(single, A, stA.file))
    res = await get(webSingle, '?f=xpi', A)
    const resU = await get(webSingle, '?f=updates', A)
    check('Datei fehlt trotz state.json: xpi 404 ohne Körper, updates leer (kein Hash ohne Datei)', res.status === 404 && res.body.length === 0 && resU.body.toString().replace(/\s/g, '') === '{"addons":{}}', [res.status, resU.body.toString()])

    // kaputte Parameter
    const bad = []
    for (const [query, host] of [
        ['', A], ['?f=x', A], ['?f[]=xpi', A], ['?f=xpi&v=../../etc/passwd', A], ['?f=xpi&v[]=1', A], ['?f=xpi&v=1.1.1.1.1', A], ['?f=updates&v=%00', A],
        ['?f=xpi', '../../etc'], ['?f=xpi', 'a/b'], ['?f=xpi', '[::1]:8000'], ['?f=xpi', 'a b'], ['?f=xpi', '-x.de'], ['?f=xpi', ''],
    ]) {
        res = await get(web, query, host)
        if (res.status !== 400) bad.push(`${query} @ ${host}: ${res.status}`)
    }
    check('kaputte Parameter und Hosts: immer 400', bad.length === 0, bad)

    // Pfad-Ausbruch über state.json
    const evil = path.join(TMP, 'boese')
    fs.cpSync(path.join(EXT_DIR, A), path.join(evil, A), { recursive: true })
    fs.writeFileSync(path.join(TMP, 'geheim.xpi'), 'GEHEIM')
    const webEvil = await phpServer(evil)
    const tamper = async (file, label) => {
        const s = JSON.parse(fs.readFileSync(path.join(evil, A, 'state.json'), 'utf8'))
        fs.writeFileSync(path.join(evil, A, 'state.json'), JSON.stringify({ ...s, file }))
        const rx = await get(webEvil, '?f=xpi', A)
        const ru = await get(webEvil, '?f=updates', A)
        check(`Pfad-Ausbruch ${label}: nichts ausgeliefert`, rx.status === 404 && !rx.body.toString().includes('GEHEIM') && ru.body.toString().replace(/\s/g, '') === '{"addons":{}}', [rx.status, ru.body.toString()])
    }
    await tamper('../geheim.xpi', 'über „../“')
    await tamper('/etc/passwd', 'mit absolutem Pfad')
    await tamper('oserp-teilesuche-1.1.1.xpi/../../geheim.xpi', 'mit eingebettetem „..“')
    fs.symlinkSync(path.join(TMP, 'geheim.xpi'), path.join(evil, A, 'oserp-teilesuche-9.9.9.xpi'))
    await tamper('oserp-teilesuche-9.9.9.xpi', 'über Symlink aus dem Verzeichnis hinaus')
    // eine Datei mit passendem Namen, aber keinem Eintrag in state.json, wird nicht geliefert
    fs.writeFileSync(path.join(evil, A, 'oserp-teilesuche-8.8.8.xpi'), 'FREMD')
    res = await get(webEvil, `?f=xpi&v=8.8.8`, A)
    check('Name aus der Anfrage zählt nicht: v=… liefert nur die Datei aus state.json', !res.body.toString().includes('FREMD'))

    // Hilfsfunktionen für die API
    const api = php(`$h = partSearchExtensionHostDir('${A}'); $s = partSearchExtensionState($h); echo json_encode(['h' => $h, 'signed' => $s['path'] !== null, 'v' => $s['version'], 'none' => partSearchExtensionState('gibt-es-nicht.example.test'), 'bad' => partSearchExtensionState('../x')]);`, { OSERP_PART_SEARCH_EXTENSION_DIR: EXT_DIR })
    check('Stand für die Oberfläche (partSearchExtensionState): signiert, Version; unbekannt/ungültig = null', api.h === A && api.signed === true && api.v === stA.version && api.none === null && api.bad === null, api)

    // API-Funktion der Oberfläche (getPartSearchExtension), mit Platzhaltern für Rechte und Ausgabe
    const apiCall = origin => php(`
        function permit(...$a) {} function partSearchAssertEnabled($db) {} class DbhCompany { static function begin() { return null; } }
        function resultInfo($ok, $text = '', $payload = null) { echo json_encode([$ok, $text, $payload]), "\\n"; }
        preg_match('/function getPartSearchExtension\\(\\$data\\) \\{.*?\\n\\}\\n/s', file_get_contents('${root}/backend/api/part_search/part_search.php'), $m);
        eval($m[0]); getPartSearchExtension(['origin' => '${origin}']);`, { OSERP_PART_SEARCH_EXTENSION_DIR: EXT_DIR })
    const apiA = apiCall(origin(A))
    check('getPartSearchExtension: signiert, Version, relative Adresse der Datei, nicht wartend',
        apiA[0] === true && apiA[2].results.signed === true && apiA[2].results.version === stA.version && apiA[2].results.pending === false
        && apiA[2].results.url === `/webhook/part-search-extension.php?f=xpi&v=${stA.version}` && apiA[2].results.source_version === pkg.source, apiA)
    const apiE = apiCall(origin(E)), apiU = apiCall(origin(U))
    check('getPartSearchExtension: wartende Version ohne Datei ist „nicht signiert, wartet“', apiU[2].results.signed === false && apiU[2].results.pending === true && apiE[2].results.signed === true, [apiU, apiE])
    check('getPartSearchExtension: ungültige Adresse = Fehler', apiCall('ftp://x')[0] === false)

    // ── Linter ──
    console.log('\nPaket mit addons-linter (Mozilla)')
    const lintDir = path.join(TMP, 'lint')
    fs.mkdirSync(lintDir)
    const zipFile = path.join(lintDir, 'paket.zip')
    const built = spawnSync('php', ['-r', `class ApiError extends Exception { function __construct($id, $message) { parent::__construct($message); } } require '${root}/backend/api/part_search/lib/extension.php'; echo partSearchExtensionZip('https://erp.example.de', 'firefox', 1);`], { maxBuffer: 1 << 24 })
    fs.writeFileSync(zipFile, built.stdout)
    // ADDONS_LINTER: schon installierter Linter (spart den Abruf bei jedem Lauf); sonst npx
    const linter = process.env.ADDONS_LINTER ? [process.env.ADDONS_LINTER] : ['npx', '--yes', 'addons-linter']
    const lint = spawnSync(linter[0], [...linter.slice(1), '--self-hosted', '--output', 'json', zipFile], { cwd: lintDir, maxBuffer: 1 << 26, env: { ...baseEnv, npm_config_cache: path.join(TMP, 'npm-cache') }, timeout: 240_000 })
    let report = null
    try { report = JSON.parse(lint.stdout.toString()) } catch { /* unten gemeldet */ }
    if (!report) {
        console.log('  übersprungen: addons-linter ließ sich nicht starten (kein Netz für npm?): ' + (lint.stderr.toString().trim().split('\n').pop() || ''))
    } else {
        check(`keine Fehler (Warnungen: ${report.summary.warnings}, Hinweise: ${report.summary.notices})`, report.summary.errors === 0, report.errors)
        for (const w of report.warnings) console.log(`        Warnung ${w.code}: ${w.message}`)
        const unexpected = report.warnings.filter(w => w.code !== 'KEY_FIREFOX_ANDROID_UNSUPPORTED_BY_MIN_VERSION')
        check('Warnungen: nur der Hinweis auf Firefox für Android (die Erweiterung ist für den Desktop gebaut, siehe dev/teilesuche.md)', unexpected.length === 0, unexpected.map(w => w.code))
    }
} finally {
    for (const child of children) child.kill()
    amoServer.close(); mirrorServer.close()
    fs.rmSync(TMP, { recursive: true, force: true })
}

console.log(failed ? `\n${failed} Prüfung(en) fehlgeschlagen` : '\nAlles in Ordnung')
process.exit(failed ? 1 : 0)
