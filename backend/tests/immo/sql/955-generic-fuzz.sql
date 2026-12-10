-- 955-generic-fuzz.sql: Paket 8, kaputte Nutzlasten dürfen nur IMMO_*-Fehler erzeugen, nie Rohfehler
-- Frei erfundene Daten.
\set VERBOSITY terse
BEGIN;
CREATE FUNCTION pg_temp.expect_fail(p_sql text, p_fragment text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        IF p_fragment IS NOT NULL AND position(p_fragment IN SQLERRM) = 0 THEN
            RAISE EXCEPTION 'Falsche Ablehnung: % (erwartet: %)', SQLERRM, p_fragment;
        END IF;
        RETURN;
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 150);
END
$f$;
-- Fehler mit Feldbezug: liefert Meldung und Parameter des Fehlers (DETAIL) als jsonb
CREATE FUNCTION pg_temp.fail_params(p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $f$
DECLARE v_d text;
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_d = PG_EXCEPTION_DETAIL;
        RETURN jsonb_build_object('message', SQLERRM, 'detail', CASE WHEN v_d ~ '^\{' THEN v_d::jsonb END);
    END;
    RAISE EXCEPTION 'Erwartete Ablehnung blieb aus: %', left(p_sql, 150);
END
$f$;
DO $$
DECLARE
    fn text; pl text; v_n integer := 0; v_ok integer := 0; v_err integer := 0; v_msg text;
    fns text[] := ARRAY['immo_api_boot','immo_api_meta_entities','immo_api_meta_entity','immo_api_entity_list','immo_api_entity_get','immo_api_entity_lookup','immo_api_search','immo_api_entity_save','immo_api_entity_delete','immo_api_entity_change_from'];
    pls text[] := ARRAY[
        'null','[]','"text"','42','true','{}','{"entity":null}','{"entity":42}','{"entity":[]}','{"entity":{}}','{"entity":""}','{"entity":"  "}',
        '{"entity":"nope_immo"}','{"entity":"buildings"}','{"entity":"pg_class"}','{"entity":"audit_logs_immo"}','{"entity":"unit_types_immo","id":null}',
        '{"entity":"unit_types_immo","id":[]}','{"entity":"unit_types_immo","id":{}}','{"entity":"unit_types_immo","id":"zzz"}','{"entity":"buildings_immo","id":"abc"}',
        '{"entity":"buildings_immo","id":-1}','{"entity":"buildings_immo","id":99999999999999999999}','{"entity":"buildings_immo","id":1.5}','{"entity":"buildings_immo","id":true}',
        '{"entity":"buildings_immo","values":null}','{"entity":"buildings_immo","values":[]}','{"entity":"buildings_immo","values":"x"}','{"entity":"buildings_immo","values":{}}',
        '{"entity":"buildings_immo","values":{"name":null}}','{"entity":"buildings_immo","values":{"name":[1]}}','{"entity":"buildings_immo","values":{"name":{"a":1}}}',
        '{"entity":"buildings_immo","values":{"valid_from":"31.12.2024"}}','{"entity":"buildings_immo","values":{"valid_from":"morgen"}}','{"entity":"buildings_immo","values":{"id":5,"name":"x","valid_from":"2020-01-01"}}',
        '{"entity":"buildings_immo","values":{"gibtsnicht":1}}','{"entity":"buildings_immo","values":{"name":"x","valid_from":"2020-01-01","valid_to":"2019-01-01"}}',
        '{"entity":"buildings_immo","values":{"name":"x","valid_from":"2020-01-01","year_built":"abc"}}','{"entity":"buildings_immo","values":{"name":"x","valid_from":"2020-01-01","year_built":99999999999}}',
        '{"entity":"deadlines_immo","values":{"entity_type":1,"entity_id":"x"}}','{"entity":"deadlines_immo","values":{"entity_type":"building","entity_id":-5,"title":"x","due_on":"2030-01-01"}}',
        '{"entity":"buildings_immo","filter":null}','{"entity":"buildings_immo","filter":"x"}','{"entity":"buildings_immo","filter":{}}','{"entity":"buildings_immo","filter":[1,2]}','{"entity":"buildings_immo","filter":[null]}',
        '{"entity":"buildings_immo","filter":[{}]}','{"entity":"buildings_immo","filter":[{"column":null}]}','{"entity":"buildings_immo","filter":[{"column":"name","op":"zzz","value":1}]}',
        '{"entity":"buildings_immo","filter":[{"column":"name","op":"in","value":"x"}]}','{"entity":"buildings_immo","filter":[{"column":"name","op":"in","value":[]}]}',
        '{"entity":"buildings_immo","filter":[{"column":"name","op":"between","value":[1]}]}','{"entity":"buildings_immo","filter":[{"column":"year_built","op":"gt","value":"abc"}]}',
        '{"entity":"buildings_immo","filter":[{"column":"valid_from","op":"eq","value":"kein datum"}]}','{"entity":"buildings_immo","filter":[{"column":"valid_from","op":"eq","value":{"a":1}}]}',
        '{"entity":"buildings_immo","sort":null}','{"entity":"buildings_immo","sort":"name"}','{"entity":"buildings_immo","sort":[]}','{"entity":"buildings_immo","sort":[{"column":"x y"}]}','{"entity":"buildings_immo","sort":[{"column":"name","dir":"sideways"}]}',
        '{"entity":"buildings_immo","sort":[1]}','{"entity":"buildings_immo","limit":-1}','{"entity":"buildings_immo","limit":0}','{"entity":"buildings_immo","limit":"x"}','{"entity":"buildings_immo","limit":99999999}','{"entity":"buildings_immo","limit":1.5}',
        '{"entity":"buildings_immo","offset":-5}','{"entity":"buildings_immo","offset":"x"}','{"entity":"buildings_immo","offset":99999999999999999999}','{"entity":"buildings_immo","on_date":"nein"}','{"entity":"buildings_immo","on_date":5}',
        '{"entity":"buildings_immo","search":null}','{"entity":"buildings_immo","search":[]}','{"entity":"buildings_immo","search":"%"}','{"entity":"buildings_immo","search":"\\"}','{"entity":"buildings_immo","scope":"x"}',
        '{"entity":"buildings_immo","columns":"x"}','{"entity":"buildings_immo","columns":[1,null]}','{"entity":"buildings_immo","ids":"x"}','{"entity":"buildings_immo","ids":[null,"a",{}]}',
        '{"entity":"buildings_immo","known_version":5}','{"entity":"buildings_immo","known_version":[]}','{"text":null}','{"text":[]}','{"text":"a","types":"x"}','{"text":"a","types":[1,null]}','{"text":"a","limit":"x"}','{"text":"''"}',
        '{"entity":"buildings_immo","id":1,"effective_on":"x"}','{"entity":"buildings_immo","id":1,"effective_on":"2020-01-01"}','{"entity":"buildings_immo","id":1,"effective_on":"2020-01-01","values":[]}','{"entity":"deadlines_immo","id":1,"effective_on":"2020-01-01","values":{"title":"x"}}',
        '{"entity":"unit_types_immo","id":"x","effective_on":"2020-01-01","values":{"name":"y"}}','{"entity":"buildings_immo","id":1,"version":5}','{"entity":"buildings_immo","id":1,"version":"alt"}'
    ];
BEGIN
    DELETE FROM user_scopes_immo;
    FOREACH fn IN ARRAY fns LOOP
        FOREACH pl IN ARRAY pls LOOP
            v_n := v_n + 1;
            BEGIN
                PERFORM immo_api(fn, pl::jsonb, 1119);
                v_ok := v_ok + 1;
            EXCEPTION WHEN OTHERS THEN
                v_msg := SQLERRM;
                IF v_msg !~ '^IMMO_[A-Z_]+$' THEN
                    RAISE EXCEPTION 'Rohfehler bei % mit %: %', fn, left(pl, 160), v_msg;
                END IF;
                v_err := v_err + 1;
            END;
        END LOOP;
    END LOOP;
    -- ohne Mitarbeiter und mit Mitarbeiter, der nicht existiert
    FOREACH pl IN ARRAY pls LOOP
        BEGIN
            PERFORM immo_api('immo_api_entity_list', pl::jsonb, 987654);
        EXCEPTION WHEN OTHERS THEN
            IF SQLERRM !~ '^IMMO_[A-Z_]+$' THEN RAISE EXCEPTION 'Rohfehler (fremder Mitarbeiter) mit %: %', left(pl, 160), SQLERRM; END IF;
        END;
    END LOOP;
    IF v_err < 200 OR v_ok < 20 THEN RAISE EXCEPTION 'Fuzz-Verteilung unplausibel: % Fälle, % ok, % Fehler', v_n, v_ok, v_err; END IF;
    RAISE NOTICE 'OK 955-generic-fuzz (% Fälle, % ok, % abgelehnt)', v_n, v_ok, v_err;
END $$;
ROLLBACK;
