<?php
// backend/api/email/rules.php
//
// Filterregeln des E-Mail-Clients — Bausteine ohne API-Funktionen. Benutzt von
// email.php (Verwalten, „Jetzt anwenden“) und vom Dienst backend/cli/email-eingang.php
// (neue Nachrichten sofort beim Eintreffen), deshalb nur PDO und ImapClient.
//
// Die Regeln der Firma liegen als JSON in defaults_oserp.email_rules:
//   [{id, name, enabled, match: all|any,
//     conditions: [{field: from|to|subject|body, op: contains|not_contains|is|starts|ends, value}],
//     actions:    [{type: move|tag|seen|flag|trash, value}]}]
// Sie laufen der Reihe nach. Verschiebt eine Regel die Nachricht (move, trash),
// folgen für diese Nachricht keine weiteren.

require_once __DIR__ . '/imap.class.php';

const EMAIL_RULE_FIELDS = ['from', 'to', 'subject', 'body'];
const EMAIL_RULE_OPS = ['contains', 'not_contains', 'is', 'starts', 'ends'];
const EMAIL_RULE_ACTIONS = ['move', 'tag', 'seen', 'flag', 'trash'];
const EMAIL_RULE_TRASH_NAME = 'Papierkorb';   // wird angelegt, wenn das Postfach keinen Papierkorb hat

/**
 * Regeln aus einer Eingabe (Oberfläche, Datenbank) in die gültige Form bringen.
 * Unvollständige Regeln (ohne Bedingung oder ohne Aktion) bleiben erhalten, aber
 * ausgeschaltet — so geht beim Speichern nichts verloren.
 */
function emailRulesClean($input): array {
    $rules = [];
    $ids = [];
    foreach (array_slice(is_array($input) ? $input : [], 0, 100) as $rule) {
        if (!is_array($rule)) continue;
        $conditions = [];
        foreach (array_slice((array)($rule['conditions'] ?? []), 0, 20) as $c) {
            $value = mb_substr(trim((string)($c['value'] ?? '')), 0, 200);
            if (!is_array($c) || $value === '' || !in_array($c['field'] ?? '', EMAIL_RULE_FIELDS, true)) continue;
            $conditions[] = [
                'field' => $c['field'],
                'op' => in_array($c['op'] ?? '', EMAIL_RULE_OPS, true) ? $c['op'] : 'contains',
                'value' => $value,
            ];
        }
        $actions = [];
        foreach (array_slice((array)($rule['actions'] ?? []), 0, 10) as $a) {
            $type = is_array($a) ? ($a['type'] ?? '') : '';
            $value = trim((string)($a['value'] ?? ''));
            if (!in_array($type, EMAIL_RULE_ACTIONS, true)) continue;
            if ($type === 'move' && ($value === '' || preg_match('/[\x00-\x1f]/', $value))) continue;
            if ($type === 'tag' && !ImapClient::isKeyword($value)) continue;
            $actions[] = ['type' => $type, 'value' => in_array($type, ['move', 'tag'], true) ? $value : ''];
        }
        $id = (int)($rule['id'] ?? 0);
        if ($id < 1 || isset($ids[$id])) $id = ($ids ? max(array_keys($ids)) : 0) + 1;
        $ids[$id] = true;
        $complete = $conditions && $actions;
        $rules[] = [
            'id' => $id,
            'name' => mb_substr(trim((string)($rule['name'] ?? '')), 0, 80),
            'enabled' => $complete && !empty($rule['enabled']),
            'match' => ($rule['match'] ?? 'all') === 'any' ? 'any' : 'all',
            'conditions' => $conditions,
            'actions' => $actions,
        ];
    }
    return $rules;
}

/** Regeln der Firma laden (leer, wenn keine angelegt sind) */
function emailRulesLoad(PDO $pdo): array {
    $value = $pdo->query("SELECT value FROM defaults_oserp WHERE key = 'email_rules'")->fetchColumn();
    return $value ? emailRulesClean(json_decode((string)$value, true)) : [];
}

/** Regeln der Firma speichern; gibt die bereinigte Liste zurück */
function emailRulesSave(PDO $pdo, $input): array {
    $rules = emailRulesClean($input);
    $stmt = $pdo->prepare(
        "INSERT INTO defaults_oserp (key, value) VALUES ('email_rules', :rules)
         ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value"
    );
    $stmt->execute([':rules' => json_encode($rules, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES)]);
    return $rules;
}

/** Eine Bedingung gegen einen Text prüfen (Groß-/Kleinschreibung egal) */
function emailRuleTest(string $op, string $haystack, string $needle): bool {
    $haystack = mb_strtolower($haystack);
    $needle = mb_strtolower($needle);
    switch ($op) {
        case 'not_contains': return !str_contains($haystack, $needle);
        case 'is':           return trim($haystack) === $needle;
        case 'starts':       return str_starts_with(ltrim($haystack), $needle);
        case 'ends':         return str_ends_with(rtrim($haystack), $needle);
        default:             return str_contains($haystack, $needle);
    }
}

/**
 * Trifft die Regel auf die Nachricht zu?
 *
 * „ist“ vergleicht bei Von/An mit jeder einzelnen Adresse, sonst mit dem ganzen Feld.
 *
 * @param array    $row  Zeile aus ImapClient::fetchList()
 * @param callable $body liefert den Nachrichtentext — wird nur aufgerufen, wenn eine Bedingung ihn braucht
 */
function emailRuleMatches(array $rule, array $row, callable $body): bool {
    if (!$rule['conditions']) return false;
    $any = $rule['match'] === 'any';
    foreach ($rule['conditions'] as $c) {
        switch ($c['field']) {
            case 'from':    $text = trim(($row['from_name'] ?? '') . ' ' . ($row['from'] ?? '')); break;
            case 'to':      $text = trim(($row['to'] ?? '') . ' ' . ($row['cc'] ?? '')); break;
            case 'subject': $text = (string)($row['subject'] ?? ''); break;
            default:        $text = (string)$body();
        }
        if ($c['op'] === 'is' && in_array($c['field'], ['from', 'to'], true)) {
            preg_match_all('/[^\s<>,;"\']+@[^\s<>,;"\']+/u', $text, $m);
            $hit = in_array(mb_strtolower($c['value']), array_map('mb_strtolower', $m[0]), true);
        } else {
            $hit = emailRuleTest($c['op'], $text, $c['value']);
        }
        if ($hit && $any) return true;
        if (!$hit && !$any) return false;
    }
    return !$any;
}

/**
 * Regeln auf Nachrichten des ausgewählten Posteingangs anwenden
 *
 * Erst die Kennzeichen (Schlagwort, gelesen, Stern), dann das Verschieben —
 * gesammelt je Ziel, damit der Server wenige Befehle bekommt. Scheitert ein
 * Schritt am Postfach (Ordner fehlt, Schlagwörter nicht erlaubt), wird er
 * protokolliert und der Rest läuft weiter.
 *
 * @param int[] $uids
 * @return array {applied: [{uid, rule, from, subject, actions: string[]}], errors: string[]}
 */
function emailRulesApply(array $rules, ImapClient $imap, array $uids): array {
    $result = ['applied' => [], 'errors' => []];
    $rules = array_values(array_filter($rules, fn($r) => !empty($r['enabled']) && $r['conditions'] && $r['actions']));
    $uids = array_values(array_filter(array_map('intval', $uids)));
    if (!$rules || !$uids) return $result;

    $tag = [];      // Schlagwort → UIDs
    $flag = [];     // \Seen | \Flagged → UIDs
    $move = [];     // Zielordner → UIDs
    $trash = [];

    foreach (array_chunk($uids, 100) as $chunk) {
        foreach ($imap->fetchList($chunk) as $uid => $row) {
            $text = null;
            $body = function () use ($imap, $uid, &$text) {
                if ($text === null) {
                    $text = '';
                    try {
                        $preview = $imap->fetchPreview((int)$uid);
                        $text = trim((string)$preview['body_text']);
                        if ($text === '') $text = html_entity_decode(strip_tags((string)$preview['body_html']), ENT_QUOTES | ENT_HTML5, 'UTF-8');
                    } catch (\RuntimeException $e) {
                        throw $e;   // Verbindung weg
                    } catch (\Throwable $e) {
                        // Nicht lesbarer Inhalt: Bedingung auf den Text trifft dann nicht zu
                    }
                }
                return $text;
            };

            $done = [];
            $names = [];
            foreach ($rules as $rule) {
                if (!emailRuleMatches($rule, $row, $body)) continue;
                $names[] = $rule['name'] !== '' ? $rule['name'] : '#' . $rule['id'];
                $moved = false;
                foreach ($rule['actions'] as $a) {
                    switch ($a['type']) {
                        case 'tag':   $tag[strtolower($a['value'])][] = $uid; $done[] = 'tag:' . $a['value']; break;
                        case 'seen':  $flag['\\Seen'][] = $uid; $done[] = 'seen'; break;
                        case 'flag':  $flag['\\Flagged'][] = $uid; $done[] = 'flag'; break;
                        case 'move':  if (!$moved) { $move[$a['value']][] = $uid; $done[] = 'move:' . $a['value']; $moved = true; } break;
                        case 'trash': if (!$moved) { $trash[] = $uid; $done[] = 'trash'; $moved = true; } break;
                    }
                }
                if ($moved) break;   // die Nachricht ist dann nicht mehr im Posteingang
            }
            if ($done) {
                $result['applied'][] = ['uid' => $uid, 'rule' => implode(', ', $names), 'from' => $row['from'], 'subject' => $row['subject'], 'actions' => array_values(array_unique($done))];
            }
        }
    }

    // Schritt am Postfach ausführen; Ablehnung des Servers merken, Verbindungsabbruch weiterreichen
    $step = function (callable $fn, string $what) use (&$result) {
        try {
            $fn();
        } catch (\RuntimeException $e) {
            if (stripos($e->getMessage(), 'unterbrochen') !== false) throw $e;
            $result['errors'][] = $what . ': ' . $e->getMessage();
        }
    };

    foreach ($tag as $keyword => $list) {
        $step(fn() => $imap->setKeyword(array_unique($list), $keyword, true), 'Schlagwort ' . $keyword);
    }
    foreach ($flag as $name => $list) {
        $step(fn() => $imap->setFlags(array_unique($list), $name, true), $name);
    }
    foreach ($move as $target => $list) {
        $step(fn() => $imap->moveMessages(array_unique($list), (string)$target), 'Ordner ' . $target);
    }
    if ($trash) {
        $step(function () use ($imap, $trash) {
            $folder = $imap->findSpecialFolder('trash', EMAIL_RULE_TRASH_NAME);
            if (!$folder) throw new \RuntimeException('Kein Papierkorb im Postfach');
            $imap->moveMessages(array_unique($trash), $folder);
        }, 'Papierkorb');
    }
    return $result;
}
