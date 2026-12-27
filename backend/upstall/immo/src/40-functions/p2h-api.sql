-- P2h: API-Aktionen der Verträge, Mieten, Mieterhöhungen, Kündigungen und Kautionen (jsonb nach jsonb, Aufruf über immo_api)
-- Jede Aktion prüft zuerst Recht und Geltungsbereich (Vertrag, Mieterhöhung, Kündigung), dann ruft sie die Fachfunktion auf.
-- Die Fachfunktionen selbst prüfen keine Rechte, damit Regeln, Prozesse und Tests sie ohne Sitzung nutzen können.

-- Pflichtangabe ganze Zahl
CREATE OR REPLACE FUNCTION immo_p2_req_int(p jsonb, k text) RETURNS integer LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v integer := immo_pj_int(p, k);
BEGIN
    IF v IS NULL THEN PERFORM immo_raise('param', 'Pflichtangabe fehlt: ' || k, jsonb_build_object('field', k)); END IF;
    RETURN v;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_get_lease(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v integer := immo_p2_req_int(p, 'contract_id');
BEGIN
    PERFORM immo_api_check_entity('contract.read', 'contract', v);
    -- place: sprechender Name der vermieteten Wohnung(en) für die Überschrift der Akte (statt des alten freien Vertragstitels)
    RETURN immo_lease_get(v, COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE))
        || jsonb_build_object('place', (SELECT string_agg(immo_short_unit(co.unit_id), ', ' ORDER BY co.id) FROM contract_objects_immo co WHERE co.contract_id = v AND co.unit_id IS NOT NULL));
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_save_lease(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    IF immo_pj_int(p, 'contract_id') IS NULL THEN
        PERFORM immo_api_check('contract.write', COALESCE(p -> 'contract', '{}'::jsonb));
    ELSE
        PERFORM immo_api_check_entity('contract.write', 'contract', immo_pj_int(p, 'contract_id'));
    END IF;
    RETURN immo_lease_save(p);
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_check_contract(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v integer := immo_p2_req_int(p, 'contract_id');
BEGIN
    PERFORM immo_api_check_entity('contract.read', 'contract', v);
    RETURN immo_contract_check(v);
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_get_rent_at(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v integer := immo_p2_req_int(p, 'contract_id');
BEGIN
    PERFORM immo_api_check_entity('contract.read', 'contract', v);
    RETURN immo_rent_at(v, COALESCE(immo_pj_date(p, 'date'), immo_pj_date(p, 'as_of'), CURRENT_DATE));
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_get_rent_history(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v integer := immo_p2_req_int(p, 'contract_id');
BEGIN
    PERFORM immo_api_check_entity('contract.read', 'contract', v);
    RETURN immo_rent_history(v, immo_pj_bool(p, 'all_types'));
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_get_rent_increase_options(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v integer := immo_p2_req_int(p, 'contract_id');
BEGIN
    PERFORM immo_api_check_entity('contract.read', 'contract', v);
    RETURN immo_rent_increase_options(v, COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE), immo_pj_date(p, 'effective_from'));
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_create_rent_increase(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v integer := immo_p2_req_int(p, 'contract_id');
BEGIN
    PERFORM immo_api_check_entity('rent_increase.write', 'contract', v);
    RETURN immo_rent_increase_create(p);
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_check_rent_increase(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v integer := immo_p2_req_int(p, 'rent_increase_id');
BEGIN
    PERFORM immo_api_check_entity('rent_increase.write', 'rent_increase', v);
    RETURN immo_rent_increase_check(v);
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_send_rent_increase(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v integer := immo_p2_req_int(p, 'rent_increase_id');
BEGIN
    PERFORM immo_api_check_entity('rent_increase.send', 'rent_increase', v);
    RETURN immo_rent_increase_send(v, COALESCE(immo_pj_date(p, 'sent_on'), CURRENT_DATE), p -> 'received');
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_record_consent(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v integer := immo_p2_req_int(p, 'rent_increase_id');
BEGIN
    PERFORM immo_api_check_entity('rent_increase.write', 'rent_increase', v);
    RETURN immo_rent_increase_consent(v, immo_p2_req_int(p, 'party_id'), COALESCE(immo_pj_text(p, 'status_code'), 'given'), COALESCE(immo_pj_date(p, 'consent_on'), CURRENT_DATE),
                                      immo_p2_pj_num(p, 'amount'), immo_pj_date(p, 'received_on'), immo_pj_text(p, 'note'));
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_apply_rent_increase(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v integer := immo_p2_req_int(p, 'rent_increase_id');
BEGIN
    PERFORM immo_api_check_entity('rent_increase.write', 'rent_increase', v);
    RETURN immo_rent_increase_apply(v);
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_withdraw_rent_increase(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v integer := immo_p2_req_int(p, 'rent_increase_id');
BEGIN
    PERFORM immo_api_check_entity('rent_increase.write', 'rent_increase', v);
    RETURN immo_rent_increase_withdraw(v, immo_pj_text(p, 'reason'));
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_get_index_rent(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v integer := immo_p2_req_int(p, 'clause_id');
BEGIN
    PERFORM immo_api_check_entity('contract.read', 'contract', (SELECT contract_id FROM lease_index_clauses_immo WHERE id = v));
    RETURN immo_index_rent(v, COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE), immo_pj_date(p, 'ref_month'));
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_save_index_value(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_api_check('contract.write', '{}'::jsonb);
    RETURN immo_index_value_save(p);
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_calc_modernization(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v integer := immo_p2_req_int(p, 'modernization_id');
BEGIN
    PERFORM immo_api_check('rent_increase.write', jsonb_build_object('building_id', (SELECT building_id FROM modernizations_immo WHERE id = v)));
    RETURN immo_modernization_calc(v, immo_p2_req_int(p, 'unit_id'), COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE), immo_pj_bool(p, 'save'));
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_save_modernization(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_api_check('rent_increase.write', jsonb_build_object('building_id', COALESCE(immo_pj_int(p, 'building_id'), (SELECT building_id FROM modernizations_immo WHERE id = immo_pj_int(p, 'modernization_id')))));
    RETURN immo_modernization_save(p);
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_get_comparative_rent(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v integer := immo_p2_req_int(p, 'unit_id');
BEGIN
    PERFORM immo_api_check('contract.read', jsonb_build_object('building_id', (SELECT building_id FROM units_immo WHERE id = v)));
    RETURN immo_ok(immo_comparative_rent_for(v, COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE)));
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_suggest_comparables(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v integer := immo_p2_req_int(p, 'unit_id');
BEGIN
    PERFORM immo_api_check('contract.read', jsonb_build_object('building_id', (SELECT building_id FROM units_immo WHERE id = v)));
    RETURN immo_comparables_suggest(v, COALESCE(immo_pj_int(p, 'limit'), 6));
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_get_notice_date(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v integer := immo_p2_req_int(p, 'contract_id');
BEGIN
    PERFORM immo_api_check_entity('contract.read', 'contract', v);
    RETURN immo_ok(immo_notice_date(v, COALESCE(immo_pj_text(p, 'side_code'), 'lessor'), COALESCE(immo_pj_date(p, 'receipt_on'), CURRENT_DATE),
                                    COALESCE(immo_pj_text(p, 'termination_kind_code'), 'ordinary'), immo_pj_date(p, 'requested_end'), immo_pj_text(p, 'rule_code'), immo_pj_date(p, 'event_on')));
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_save_termination(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
    v      integer := COALESCE(immo_pj_int(p, 'contract_id'), (SELECT contract_id FROM terminations_immo WHERE id = immo_pj_int(p, 'id')));
    v_own  integer := (SELECT contract_id FROM terminations_immo WHERE id = immo_pj_int(p, 'id'));
BEGIN
    IF v IS NULL THEN PERFORM immo_raise('param', 'Pflichtangabe fehlt: contract_id', jsonb_build_object('field', 'contract_id')); END IF;
    -- Vertrag und Kündigung müssen zusammengehören, sonst ließe sich über einen eigenen Vertrag eine fremde Kündigung ändern
    IF v_own IS NOT NULL AND v_own <> v THEN
        PERFORM immo_raise('param', 'Die Kündigung gehört nicht zu diesem Vertrag', jsonb_build_object('id', immo_pj_int(p, 'id'), 'contract_id', v));
    END IF;
    PERFORM immo_api_check_entity('contract.terminate', 'contract', v);
    RETURN immo_termination_save(p);
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_apply_termination(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v integer := immo_p2_req_int(p, 'termination_id');
BEGIN
    PERFORM immo_api_check_entity('contract.terminate', 'contract', (SELECT contract_id FROM terminations_immo WHERE id = v));
    RETURN immo_termination_apply(v);
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_book_deposit_transaction(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v integer := immo_p2_req_int(p, 'deposit_id');
BEGIN
    PERFORM immo_api_check_entity('contract.write', 'contract', (SELECT contract_id FROM deposits_immo WHERE id = v));
    RETURN immo_deposit_book(p);
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_get_lease_reminders(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    IF immo_pj_int(p, 'contract_id') IS NOT NULL THEN
        PERFORM immo_api_check_entity('contract.read', 'contract', immo_pj_int(p, 'contract_id'));
    ELSE
        PERFORM immo_api_check('contract.read', p);
    END IF;
    -- Geltungsbereich: nur Erinnerungen zu Verträgen, die der Mitarbeiter lesen darf (der Filter der Nutzlast ist nur eine Einschränkung, kein Recht)
    RETURN immo_ok(jsonb_build_object('reminders', COALESCE((
        SELECT jsonb_agg(x ORDER BY (x ->> 'due_on'), (x ->> 'entity_id')::integer)
          FROM jsonb_array_elements(immo_reminders_leases(COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE), p)) x
         WHERE immo_user_can(immo_current_employee(), 'contract.read', NULLIF(x ->> 'owner_id', '')::integer, NULL, NULL)), '[]'::jsonb)));
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION immo_api_get_rent_potential(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
    PERFORM immo_api_check('contract.read', p);
    RETURN immo_ok(jsonb_build_object('items', COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.earliest_receipt, x.contract_id)
                                       FROM immo_rent_potential(COALESCE(immo_pj_date(p, 'as_of'), CURRENT_DATE), p) x
                                      WHERE immo_user_can(immo_current_employee(), 'contract.read', x.owner_id, x.building_id, NULL)), '[]'::jsonb)));
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    -- kaputte Angaben (falscher Typ in einer Liste, unbekannte Kennung, Zahl zu groß) dürfen nie als Datenbank-Rohfehler beim Aufrufer ankommen
    PERFORM immo_raise('param', 'Eine Angabe in der Anfrage ist ungültig', jsonb_build_object('sqlstate', SQLSTATE, 'detail', left(SQLERRM, 160)));
    RETURN NULL;
END
$$;

COMMENT ON FUNCTION immo_p2_req_int(jsonb, text) IS 'Immo API: Pflichtangabe ganze Zahl aus der Nutzlast';
COMMENT ON FUNCTION immo_api_get_lease(jsonb) IS 'API-Aktion (getLease): der ganze Vertrag in einer Nutzlast; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_save_lease(jsonb) IS 'API-Aktion (saveLease): speichert den ganzen Vertrag in einem Aufruf; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_check_contract(jsonb) IS 'API-Aktion (checkContract): Vertragsprüfung; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_rent_at(jsonb) IS 'API-Aktion (getRentAt): Miete zum Stichtag; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_rent_history(jsonb) IS 'API-Aktion (getRentHistory): Mietverlauf; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_rent_increase_options(jsonb) IS 'API-Aktion (getRentIncreaseOptions): Möglichkeiten und Sperren einer Erhöhung nach § 558 BGB; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_create_rent_increase(jsonb) IS 'API-Aktion (createRentIncrease): legt eine Mieterhöhung als Entwurf an; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_check_rent_increase(jsonb) IS 'API-Aktion (checkRentIncrease): Rechtsprüfung einer Mieterhöhung; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_send_rent_increase(jsonb) IS 'API-Aktion (sendRentIncrease): Versand einer Mieterhöhung nach dem Tor der Rechtsprüfung; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_record_consent(jsonb) IS 'API-Aktion (recordConsent): Zustimmung oder Ablehnung eines Mieters festhalten; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_apply_rent_increase(jsonb) IS 'API-Aktion (applyRentIncrease): übernimmt die Mieterhöhung als neue Vertragsposition; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_withdraw_rent_increase(jsonb) IS 'API-Aktion (withdrawRentIncrease): nimmt eine Mieterhöhung zurück; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_index_rent(jsonb) IS 'API-Aktion (getIndexRent): Indexmiete einer Klausel; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_save_index_value(jsonb) IS 'API-Aktion (saveIndexValue): Indexwert eines Monats speichern; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_calc_modernization(jsonb) IS 'API-Aktion (calcModernization): Umlage einer Modernisierung auf eine Einheit; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_save_modernization(jsonb) IS 'API-Aktion (saveModernization): Modernisierung anlegen oder ändern; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_comparative_rent(jsonb) IS 'API-Aktion (getComparativeRent): ortsübliche Vergleichsmiete einer Einheit; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_suggest_comparables(jsonb) IS 'API-Aktion (suggestComparables): Vorschlag von Vergleichswohnungen; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_notice_date(jsonb) IS 'API-Aktion (getNoticeDate): Kündigungstermin, frühestes Ende und spätester Zugang; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_save_termination(jsonb) IS 'API-Aktion (saveTermination): Kündigung anlegen oder ändern; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_apply_termination(jsonb) IS 'API-Aktion (applyTermination): Kündigung anwenden und Vertragsende setzen; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_book_deposit_transaction(jsonb) IS 'API-Aktion (bookDepositTransaction): Kautionsbuchung; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_lease_reminders(jsonb) IS 'API-Aktion (getLeaseReminders): Erinnerungen der Verträge; prüft zuerst das Recht';
COMMENT ON FUNCTION immo_api_get_rent_potential(jsonb) IS 'API-Aktion (getRentPotential): Mietpotenzial je Einheit; prüft zuerst das Recht';
