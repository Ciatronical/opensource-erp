#!/usr/bin/env node
// tools/changelog-update.mjs
// Trägt die neue Version in changelog.json ein: Nummer, Datum und die
// Änderungen aus den Commit-Nachrichten seit der letzten Version (dem letzten
// Versions-Tag) — einschließlich der Zwischenstände, die ohne neue Nummer
// gepusht wurden.
//
// changelog.json liegt eingecheckt neben version.json (neueste Version zuerst).
// Die Anwendung zeigt die Liste unter „Über OSERP“, die Website unter
// /changelog/ — beide lesen dieselbe Datei, von Hand wird dort nichts gepflegt.
// Was im Änderungsprotokoll stehen soll, gehört deshalb in die Commit-Nachricht:
// Die Betreffzeile wird an „; “ in einzelne Punkte zerlegt, Zeilen des
// Nachrichtentexts mit „- “ oder „* “ kommen als weitere Punkte dazu.
//
// Aufgerufen von tools/fix-ws.sh -v (nach dem Commit; die Datei wird dem Commit
// per --amend mitgegeben) und vom Hook tools/hooks/pre-push.
//
// Aufruf:  node tools/changelog-update.mjs [remote-stand]
//   remote-stand  Commit oder Ref des Remote-Stands, Vorgabe: Upstream des
//                 aktuellen Zweigs
// Ausgabe: die Versionsnummer, falls changelog.json geändert wurde, sonst nichts.
// Ohne Angabe geschieht außerhalb des Hauptzweigs nichts.

import { execFileSync } from 'node:child_process'
import { readFileSync, writeFileSync, existsSync } from 'node:fs'
import { join } from 'node:path'

function git(...args) {
    try {
        return execFileSync('git', args, { encoding: 'utf-8', stdio: ['ignore', 'pipe', 'ignore'] }).trim()
    } catch {
        return ''
    }
}

/** Zerlegt eine Commit-Nachricht in die Punkte des Änderungsprotokolls */
export function changesFromMessage(message) {
    const [subject, ...body] = message.split('\n')
    const items = subject.split(/;\s+/)
    for (const line of body) {
        const match = line.match(/^\s*[-*]\s+(.+)$/)
        if (match) items.push(match[1])
    }
    return items.map(item => item.trim().replace(/\.$/, '')).filter(Boolean)
}

/** Commits ohne Nachrichtenwert: Merges und die reinen Versions-Commits des Hooks */
export function isNoise(subject) {
    return /^Version \d+$/.test(subject) || /^Merge\b/.test(subject)
}

function main() {
    const top = git('rev-parse', '--show-toplevel')
    if (!top || !existsSync(join(top, 'version.json'))) return
    let remote_ref = process.argv[2] || ''
    if (!remote_ref) {
        const main_branch = git('symbolic-ref', '--quiet', '--short', 'refs/remotes/origin/HEAD').replace(/^origin\//, '') || 'main'
        if (git('rev-parse', '--abbrev-ref', 'HEAD') !== main_branch) return
        remote_ref = '@{upstream}'
    }
    const version = JSON.parse(readFileSync(join(top, 'version.json'), 'utf-8')).version
    if (!Number.isInteger(version)) return
    let remote_version = null
    try {
        remote_version = JSON.parse(git('show', `${remote_ref}:version.json`)).version
    } catch {
        // Das Remote kennt noch keine version.json
    }
    if (Number.isInteger(remote_version) && version <= remote_version) return

    // Seit der letzten Version, nicht nur seit dem Remote-Stand: Zwischenstände
    // gehen ohne neue Nummer ins Remote (fix-ws.sh ohne -v), ihre Änderungen
    // gehören trotzdem zur nächsten Version. Die letzte Version ist der nächste
    // Versions-Tag unter HEAD; fehlt er, bleibt es beim Remote-Stand.
    const last_tag = git('describe', '--tags', '--abbrev=0', '--match', '[0-9]*', '--exclude', String(version), 'HEAD')
    const since = /^\d+$/.test(last_tag) ? last_tag : remote_ref
    const log = git('log', '--no-merges', '--reverse', '--format=%B%x00', `${since}..HEAD`)
    const changes = []
    for (const message of log.split('\0').map(m => m.trim()).filter(Boolean)) {
        if (isNoise(message.split('\n')[0])) continue
        for (const item of changesFromMessage(message)) {
            if (!changes.includes(item)) changes.push(item)
        }
    }
    if (!changes.length) return

    const file = join(top, 'changelog.json')
    let changelog = []
    try {
        changelog = JSON.parse(readFileSync(file, 'utf-8'))
    } catch {
        // Datei fehlt oder ist unlesbar: neu anfangen
    }
    const entry = { version, date: git('log', '-1', '--format=%cd', '--date=short', 'HEAD'), changes }
    const before = JSON.stringify(changelog)
    changelog = [entry, ...changelog.filter(e => e.version !== version)].sort((a, b) => b.version - a.version)
    if (JSON.stringify(changelog) === before) return
    writeFileSync(file, JSON.stringify(changelog, null, 4) + '\n', 'utf-8')
    console.log(version)
}

if (process.argv[1] && process.argv[1].endsWith('changelog-update.mjs')) main()
