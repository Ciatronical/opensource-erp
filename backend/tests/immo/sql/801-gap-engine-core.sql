-- 801-gap-engine-core.sql: Bausteine der Vorgangsmaschine: Bedingungen, Werktage, Fristen (Beispiele des Entwurfs auf den Tag), Verjährung, Periodenabschluss
-- frei erfundene Beispieldaten; jeder Test läuft in einer Transaktion mit ROLLBACK
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    EXECUTE p_sql;
    RAISE EXCEPTION 'Fehler erwartet, aber nicht aufgetreten: %', left(p_sql, 100);
EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE 'Fehler erwartet%' THEN RAISE; END IF;
    IF p_fragment IS NOT NULL AND SQLERRM NOT LIKE '%' || p_fragment || '%' THEN
        RAISE EXCEPTION 'falscher Fehler (erwartet %): %', p_fragment, SQLERRM;
    END IF;
END $f$;
CREATE FUNCTION pg_temp.assert_eq(p_name text, p_actual anyelement, p_expected anyelement) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    IF p_actual IS DISTINCT FROM p_expected THEN RAISE EXCEPTION '% : erwartet %, erhalten %', p_name, p_expected, p_actual; END IF;
END $f$;

\echo '#G01-a Bedingungen als Daten'
DO $$
DECLARE c jsonb := '{"a":{"n":5,"s":"x","b":true},"l":[1,2]}';
BEGIN
    PERFORM pg_temp.assert_eq('leer', immo_process_cond(c, NULL), true);
    PERFORM pg_temp.assert_eq('leer2', immo_process_cond(c, '{}'), true);
    PERFORM pg_temp.assert_eq('eq', immo_process_cond(c, '{"path":"a.s","op":"eq","value":"x"}'), true);
    PERFORM pg_temp.assert_eq('eq falsch', immo_process_cond(c, '{"path":"a.s","op":"eq","value":"y"}'), false);
    PERFORM pg_temp.assert_eq('eq fehlt', immo_process_cond(c, '{"path":"a.zz","op":"eq","value":"y"}'), false);
    PERFORM pg_temp.assert_eq('ne', immo_process_cond(c, '{"path":"a.s","op":"ne","value":"y"}'), true);
    PERFORM pg_temp.assert_eq('ne fehlt', immo_process_cond(c, '{"path":"a.zz","op":"ne","value":"y"}'), true);
    PERFORM pg_temp.assert_eq('gt', immo_process_cond(c, '{"path":"a.n","op":"gt","value":4}'), true);
    PERFORM pg_temp.assert_eq('ge', immo_process_cond(c, '{"path":"a.n","op":"ge","value":5}'), true);
    PERFORM pg_temp.assert_eq('lt', immo_process_cond(c, '{"path":"a.n","op":"lt","value":5}'), false);
    PERFORM pg_temp.assert_eq('le', immo_process_cond(c, '{"path":"a.n","op":"le","value":5}'), true);
    PERFORM pg_temp.assert_eq('gt auf Text', immo_process_cond(c, '{"path":"a.s","op":"gt","value":1}'), false);
    PERFORM pg_temp.assert_eq('in', immo_process_cond(c, '{"path":"a.s","op":"in","value":["x","y"]}'), true);
    PERFORM pg_temp.assert_eq('in fehlt', immo_process_cond(c, '{"path":"a.zz","op":"in","value":["x","y"]}'), false);
    PERFORM pg_temp.assert_eq('exists', immo_process_cond(c, '{"path":"a.b","op":"exists"}'), true);
    PERFORM pg_temp.assert_eq('exists fehlt', immo_process_cond(c, '{"path":"q","op":"exists"}'), false);
    PERFORM pg_temp.assert_eq('all', immo_process_cond(c, '{"all":[{"path":"a.n","op":"eq","value":5},{"path":"a.b","op":"eq","value":true}]}'), true);
    PERFORM pg_temp.assert_eq('all falsch', immo_process_cond(c, '{"all":[{"path":"a.n","op":"eq","value":5},{"path":"a.b","op":"eq","value":false}]}'), false);
    PERFORM pg_temp.assert_eq('any', immo_process_cond(c, '{"any":[{"path":"a.n","op":"eq","value":1},{"path":"a.b","op":"eq","value":true}]}'), true);
    PERFORM pg_temp.assert_eq('not', immo_process_cond(c, '{"not":{"path":"a.n","op":"eq","value":1}}'), true);
    PERFORM pg_temp.assert_eq('verschachtelt', immo_process_cond(c, '{"not":{"any":[{"path":"a.n","op":"eq","value":1},{"path":"a.s","op":"eq","value":"z"}]}}'), true);
END $$;
SELECT pg_temp.expect_fail($q$SELECT immo_process_cond('{"a":1}', '{"path":"a","op":"nahe","value":1}')$q$, 'IMMO_PROCESS_BAD_CONDITION');

\echo '#G01-b Werktage: Wochenende, bundesweiter Feiertag, Landesfeiertag nur im Gebiet'
DO $$
BEGIN
    PERFORM pg_temp.assert_eq('Montag', immo_is_workday('2026-06-01'), true);
    PERFORM pg_temp.assert_eq('Sonntag', immo_is_workday('2026-05-31'), false);
    PERFORM pg_temp.assert_eq('Samstag', immo_is_workday('2026-02-28'), false);
    PERFORM pg_temp.assert_eq('Samstag als Werktag', immo_is_workday('2026-02-28', NULL, true), true);
    PERFORM pg_temp.assert_eq('Karfreitag bundesweit', immo_is_workday('2026-04-03'), false);
    PERFORM pg_temp.assert_eq('Reformationstag ohne Gebiet', immo_is_workday('2024-10-31'), true);
    PERFORM pg_temp.assert_eq('Reformationstag Kürzel BB', immo_is_workday('2024-10-31', 'BB'), false);
    PERFORM pg_temp.assert_eq('Reformationstag voller Code', immo_is_workday('2024-10-31', 'DE-BB'), false);
    PERFORM pg_temp.assert_eq('Reformationstag anderes Land', immo_is_workday('2024-10-31', 'DE-BY'), true);
    PERFORM pg_temp.assert_eq('Bundesfeiertag im Land', immo_is_workday('2026-04-03', 'BB'), false);
    PERFORM pg_temp.assert_eq('unbekanntes Gebiet', immo_is_workday('2026-06-01', 'XX'), true);
END $$;

\echo '#G01-c Fristen: Beispiele des Entwurfs (Teil f.5) auf den Tag'
DO $$
BEGIN
    -- § 558b Abs. 2: Zugang 15.03.2026, Ende des zweiten Kalendermonats = 31.05. (Sonntag), Fristende Montag 01.06.2026
    PERFORM pg_temp.assert_eq('558b Zugang 15.03.', immo_deadline_compute('2026-03-15', 'bgb_558b_consent'), '2026-06-01'::date);
    PERFORM pg_temp.assert_eq('558b Zugang 10.12.', immo_deadline_compute('2026-12-10', 'bgb_558b_consent'), '2027-03-01'::date);
    PERFORM pg_temp.assert_eq('558b Klage', immo_deadline_compute('2027-03-01', 'bgb_558b_suit'), '2027-06-01'::date);
    -- § 548: Rückgabe 31.08.2026 plus sechs Monate = 28.02.2027 (Sonntag), Fristende 01.03.2027
    PERFORM pg_temp.assert_eq('548 sechs Monate', immo_deadline_compute('2026-08-31', 'bgb_548_6m'), '2027-03-01'::date);
    -- § 555d: Zugang 31.01., Ende des Folgemonats = 28.02.2026 (Samstag), Fristende Montag 02.03.2026
    PERFORM pg_temp.assert_eq('555d Härtefrist', immo_deadline_compute('2026-01-31', 'bgb_555d_hardship'), '2026-03-02'::date);
    -- Beginn-Termine werden nie verschoben: Zugang 25.08.2027, Beginn des dritten Kalendermonats = 01.11.2027
    PERFORM pg_temp.assert_eq('559b geschuldet ab', immo_deadline_compute('2027-08-25', 'bgb_559b_effective'), '2027-11-01'::date);
    -- Mindestfrist vor der Beurkundung: 14 Tage, ohne Verschiebung (Soll-Frist)
    PERFORM pg_temp.assert_eq('Beurkundung 14 Tage', immo_deadline_compute('2026-12-10', 'beurkg_17_2a'), '2026-12-24'::date);
    -- Bekanntgabefiktion: Anker plus 4 Tage (Regeldaten), dann ein Monat
    PERFORM pg_temp.assert_eq('Einspruch', immo_deadline_compute('2026-05-04', 'ao_355_appeal'), '2026-06-08'::date);
    -- 02.03.2026 plus 4 Tage plus ein Monat = 06.04.2026 ist Ostermontag, Fristende Dienstag 07.04.2026
    PERFORM pg_temp.assert_eq('Einspruch über Ostermontag', immo_deadline_compute('2026-03-02', 'ao_355_appeal'), '2026-04-07'::date);
    PERFORM pg_temp.assert_eq('NULL-Anker', immo_deadline_compute(NULL, 'bgb_548_6m'), NULL::date);
END $$;

\echo '#G01-d Fristen: Monatsletzter, Werktage, Gebiet (Regeln nur in dieser Transaktion)'
INSERT INTO deadline_rules_immo (code, name, unit_code, amount, end_mode_code, shift_to_workday) VALUES
 ('t_month1', 'Test ein Monat', 'month', 1, 'exact', false),
 ('t_wd3', 'Test drei Werktage', 'workday', 3, 'exact', false),
 ('t_wd3sat', 'Test drei Werktage mit Samstag', 'workday_sat', 3, 'exact', false),
 ('t_day0', 'Test null Tage mit Verschiebung', 'day', 0, 'exact', true),
 ('t_week2', 'Test zwei Wochen', 'week', 2, 'exact', false),
 ('t_year1', 'Test ein Jahr', 'year', 1, 'exact', false);
DO $$
BEGIN
    PERFORM pg_temp.assert_eq('31.01. plus Monat (§ 188 Abs. 3)', immo_deadline_compute('2026-01-31', 't_month1'), '2026-02-28'::date);
    PERFORM pg_temp.assert_eq('Schaltjahr', immo_deadline_compute('2028-01-31', 't_month1'), '2028-02-29'::date);
    PERFORM pg_temp.assert_eq('29.02. plus Jahr', immo_deadline_compute('2028-02-29', 't_year1'), '2029-02-28'::date);
    PERFORM pg_temp.assert_eq('zwei Wochen', immo_deadline_compute('2026-12-10', 't_week2'), '2026-12-24'::date);
    -- Mittwoch 23.12.2026: Do 24. (1), Fr 25. und Sa 26. Feiertag, So, Mo 28. (2), Di 29. (3)
    PERFORM pg_temp.assert_eq('drei Werktage über Weihnachten', immo_deadline_compute('2026-12-23', 't_wd3'), '2026-12-29'::date);
    -- mit Samstag als Werktag: Do 24. (1), Fr 25. Feiertag, Sa 26. Feiertag, Mo 28. (2), Di 29. (3)
    PERFORM pg_temp.assert_eq('Samstag als Werktag, aber Feiertag', immo_deadline_compute('2026-12-23', 't_wd3sat'), '2026-12-29'::date);
    PERFORM pg_temp.assert_eq('Gebiet BB verschiebt Reformationstag', immo_deadline_compute('2024-10-31', 't_day0', 'BB'), '2024-11-01'::date);
    PERFORM pg_temp.assert_eq('ohne Gebiet', immo_deadline_compute('2024-10-31', 't_day0'), '2024-10-31'::date);
END $$;
SELECT pg_temp.expect_fail($q$SELECT immo_deadline_compute('2026-01-01', 'gibt_es_nicht')$q$, 'IMMO_PROCESS_RULE_UNKNOWN');

\echo '#G01-e Verjährungsvorschlag nach Regeldaten'
DO $$
BEGIN
    PERFORM pg_temp.assert_eq('Regelverjährung ab 04.03.2026', immo_claim_limitation_end('regular_195', '2026-03-04'), '2029-12-31'::date);
    PERFORM pg_temp.assert_eq('Regelverjährung ab 31.12.2026', immo_claim_limitation_end('regular_195', '2026-12-31'), '2029-12-31'::date);
    PERFORM pg_temp.assert_eq('§ 548 ab 01.12.2026', immo_claim_limitation_end('lease_548_landlord', '2026-12-01'), '2027-06-01'::date);
    PERFORM pg_temp.assert_eq('§ 548 ab 31.08.2026', immo_claim_limitation_end('lease_548_landlord', '2026-08-31'), '2027-02-28'::date);
    PERFORM pg_temp.assert_eq('titulierter Anspruch', immo_claim_limitation_end('titled_197', '2026-05-10'), '2056-05-10'::date);
    PERFORM pg_temp.assert_eq('unbekannte Regel', immo_claim_limitation_end('nein', '2026-05-10'), NULL::date);
    PERFORM pg_temp.assert_eq('ohne Bezugsdatum', immo_claim_limitation_end('regular_195', NULL), NULL::date);
END $$;

\echo '#G01-f Verjährungsvorschlag über die API (Forderung, mit und ohne Übernahme)'
INSERT INTO parties_immo (id,party_type_code) VALUES (98001,'natural_person');
INSERT INTO party_names_immo (party_id,name_kind_code,name,valid_from) VALUES (98001,'legal','Erika Mustermann','2000-01-01');
INSERT INTO owners_immo (id,party_id,short_name,valid_from) VALUES (98001,98001,'Verwaltung Mustermann','2000-01-01'),(98002,98001,'Zweite Verwaltung','2000-01-01');
INSERT INTO contracts_immo (id,contract_type_code,owner_id,status_code,valid_from) VALUES (98021,'lease_residential',98001,'active','2020-01-01');
INSERT INTO claims_immo (id,contract_id,owner_id,claim_type_code,amount,reason_text,arose_on) VALUES (98051,98021,98001,'damage',420.00,'Schaden an der Wohnungstür','2026-08-31');
DO $$
DECLARE r jsonb;
BEGIN
    r := immo_claim_limitation_propose('{"claim_id":98051,"rule_code":"lease_548_landlord"}');
    PERFORM pg_temp.assert_eq('Vorschlag Ende', r ->> 'limitation_ends_on', '2027-02-28');
    PERFORM pg_temp.assert_eq('Vorschlag ist Vorschlag', (r ->> 'is_suggestion')::boolean, true);
    PERFORM pg_temp.assert_eq('nicht übernommen', (SELECT limitation_ends_on FROM claims_immo WHERE id = 98051), NULL::date);
    r := immo_claim_limitation_propose('{"claim_id":98051,"rule_code":"lease_548_landlord","apply":true}');
    PERFORM pg_temp.assert_eq('übernommen', (SELECT limitation_ends_on FROM claims_immo WHERE id = 98051), '2027-02-28'::date);
    PERFORM pg_temp.assert_eq('Regel gemerkt', (SELECT limitation_rule_code FROM claims_immo WHERE id = 98051), 'lease_548_landlord');
    r := immo_claim_limitation_propose('{"rule_code":"regular_195","basis_on":"2026-03-04"}');
    PERFORM pg_temp.assert_eq('freier Vorschlag', r ->> 'limitation_ends_on', '2029-12-31');
END $$;
SELECT pg_temp.expect_fail($q$SELECT immo_claim_limitation_propose('{"claim_id":1999999}')$q$, 'IMMO_NOT_FOUND');
SELECT pg_temp.expect_fail($q$SELECT immo_claim_limitation_propose('{"claim_id":98051,"rule_code":"gibt_es_nicht"}')$q$, 'IMMO_NOT_FOUND');
SELECT pg_temp.expect_fail($q$SELECT immo_claim_limitation_propose('{"rule_code":"regular_195"}')$q$, 'IMMO_INVALID_INPUT');

\echo '#G01-g Periodenabschluss: festgeschrieben, Wiedereröffnung nur mit Begründung'
INSERT INTO period_closings_immo (id,owner_id,period_kind_code,period_from,period_to,status_code,closed_on) VALUES (98061,98001,'year','2025-01-01','2025-12-31','closed','2026-02-01');
DO $$
BEGIN
    PERFORM pg_temp.assert_eq('im Zeitraum', immo_period_is_closed(98001, '2025-06-15'), true);
    PERFORM pg_temp.assert_eq('Randtag', immo_period_is_closed(98001, '2025-12-31'), true);
    PERFORM pg_temp.assert_eq('nach dem Zeitraum', immo_period_is_closed(98001, '2026-01-01'), false);
    PERFORM pg_temp.assert_eq('anderer Eigentümer', immo_period_is_closed(98002, '2025-06-15'), false);
END $$;
SELECT pg_temp.expect_fail($q$SELECT immo_period_reopen('{"closing_id":98061,"reason":"zu kurz"}')$q$, 'IMMO_PROCESS_REASON_REQUIRED');
SELECT pg_temp.expect_fail($q$SELECT immo_period_reopen('{"closing_id":1999999,"reason":"Korrektur einer Buchung nach Prüfung"}')$q$, 'IMMO_NOT_FOUND');
DO $$
BEGIN
    PERFORM immo_period_reopen('{"closing_id":98061,"reason":"Korrektur einer Buchung nach Prüfung durch den Steuerberater"}');
    PERFORM pg_temp.assert_eq('wieder offen', immo_period_is_closed(98001, '2025-06-15'), false);
    PERFORM pg_temp.assert_eq('Status', (SELECT status_code FROM period_closings_immo WHERE id = 98061), 'reopened');
    PERFORM pg_temp.assert_eq('Begründung gespeichert', (SELECT reopen_reason IS NOT NULL FROM period_closings_immo WHERE id = 98061), true);
END $$;
SELECT pg_temp.expect_fail($q$SELECT immo_period_reopen('{"closing_id":98061,"reason":"zweiter Versuch ohne Abschluss"}')$q$, 'IMMO_PERIOD_NOT_CLOSED');

DO $$ BEGIN RAISE NOTICE 'OK 801-gap-engine-core'; END $$;
ROLLBACK;
