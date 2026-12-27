-- tests/part_search/korb.sql
--
-- Bestellkorb, Lieferzeit und Reihenfolge der Online-Teilesuche gegen eine
-- Firmen-Datenbank prüfen. Alles läuft in einer Transaktion, die am Ende
-- zurückgerollt wird: in der Datenbank bleibt nichts zurück.
--
--   psql -h localhost -U postgres -d <Firmen-DB> -v ON_ERROR_STOP=1 -f tests/part_search/korb.sql
--
-- Voraussetzung: Schema der Erweiterung lxcars ist eingespielt, es gibt
-- mindestens zwei Lieferanten, zwei Teile und einen Kunden.

\set QUIET on
\pset format unaligned
\pset tuples_only on
BEGIN;

-- Eigener Feiertagsstand für ein Jahr, das sonst niemand pflegt: Donnerstag, 1. Mai 2031,
-- und Weihnachten (Heiligabend, Mittwoch 24.12.2031, bleibt Arbeitstag)
INSERT INTO defaults_oserp (key, value, mtime) VALUES ('holidays_2031_XX_TEST',
    '[{"date":"2031-05-01","name":"Testfeiertag"},{"date":"2031-12-25","name":"1. Weihnachtstag"},{"date":"2031-12-26","name":"2. Weihnachtstag"}]', now())
ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, mtime = now();
-- Ebenso für die Tage um den Jahreswechsel 2026/2027, unabhängig davon, was die Firma gepflegt hat: Freitag 25.12.2026 ist Feiertag,
-- Samstag der 26.12. (zählt ohnehin nicht), Donnerstag 24. und 31.12.2026 sind Arbeitstage, Freitag 01.01.2027 ist Feiertag.
-- Der zuletzt geholte Stand eines Jahres gilt, und dieser ist der jüngste.
INSERT INTO defaults_oserp (key, value, mtime) VALUES
    ('holidays_2026_XX_TEST', '[{"date":"2026-12-25","name":"1. Weihnachtstag"},{"date":"2026-12-26","name":"2. Weihnachtstag"}]', now()),
    ('holidays_2027_XX_TEST', '[{"date":"2027-01-01","name":"Neujahr"}]', now())
ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, mtime = now();

-- Die Ankunftsrechnung vor der Änderung des Bestellschlusses: die neue darf nie früher sein
CREATE FUNCTION pg_temp.korb_old_arrival(p_tier jsonb, p_delivery_days integer, p_order_until time, p_now timestamp) RETURNS date
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_today date := CAST(p_now AS date);
    v_days  integer := CASE WHEN p_tier->>'days' ~ '^\d{1,4}$' THEN CAST(p_tier->>'days' AS integer) END;
    v_date  date := CASE WHEN p_tier->>'date' ~ '^\d{4}-\d{2}-\d{2}$' THEN CAST(p_tier->>'date' AS date) END;
    v_start date := part_search_workday_lxcars(CASE WHEN p_order_until IS NOT NULL AND CAST(p_now AS time) > p_order_until THEN v_today + 1 ELSE v_today END);
    v_day   date;
BEGIN
    IF v_date IS NOT NULL THEN v_day := part_search_workday_lxcars(GREATEST(v_date, v_start));
    ELSIF v_days IS NULL THEN RETURN NULL;
    ELSIF COALESCE(p_tier->>'workdays' = 'true', FALSE) THEN v_day := part_search_workday_lxcars(v_start, v_days);
    ELSE v_day := part_search_workday_lxcars(GREATEST(v_today + v_days, v_start)); END IF;
    IF COALESCE(p_tier->>'firm' = 'true', FALSE) THEN RETURN v_day; END IF;
    IF p_delivery_days IS NULL THEN RETURN NULL; END IF;
    RETURN part_search_workday_lxcars(v_day, p_delivery_days);
END;
$$;

-- Die Arbeitstag-Rechnung, wie sie vor dem Kalenderfeld war (ein Schritt je Tag): Maßstab für die schnelle
CREATE FUNCTION pg_temp.korb_old_workday(p_day date, p_add integer) RETURNS date
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_day   date := p_day;
    v_left  integer := GREATEST(COALESCE(p_add, 0), 0);
    v_steps integer := 0;
BEGIN
    LOOP
        IF part_search_is_workday_lxcars(v_day) THEN
            EXIT WHEN v_left = 0;
            v_left := v_left - 1;
        END IF;
        v_day := v_day + 1;
        v_steps := v_steps + 1;
        EXIT WHEN v_steps > 800;
    END LOOP;
    RETURN v_day;
END;
$$;

DO $test$
DECLARE
    morning   timestamp := '2031-04-30 10:00';   -- Mittwoch vor dem Feiertag
    afternoon timestamp := '2031-04-30 16:00';
    until     time := '15:00';
    tiers     jsonb := '[{"days":0,"qty":1},{"days":1,"qty":10,"more":true},{"days":6,"qty":2}]';
    got       date;
BEGIN
    -- Arbeitstage
    ASSERT part_search_is_workday_lxcars('2031-04-30'), 'Mittwoch ist ein Arbeitstag';
    ASSERT NOT part_search_is_workday_lxcars('2031-05-01'), 'Feiertag ist kein Arbeitstag';
    ASSERT NOT part_search_is_workday_lxcars('2031-05-03'), 'Samstag ist kein Arbeitstag';
    ASSERT part_search_workday_lxcars('2031-05-01') = '2031-05-02', 'erster Arbeitstag ab Feiertag';
    ASSERT part_search_workday_lxcars('2031-05-02', 1) = '2031-05-05', 'ein Arbeitstag nach Freitag ist Montag';
    ASSERT part_search_workday_lxcars('2031-04-30', 3) = '2031-05-06', 'drei Arbeitstage über Feiertag und Wochenende';

    -- Ankunft einer Staffel
    ASSERT part_search_arrival_lxcars('{"days":0}', 0, until, morning) = '2031-04-30', 'Lagerware vor Bestellschluss: heute';
    ASSERT part_search_arrival_lxcars('{"days":0}', 0, until, afternoon) = '2031-05-02', 'Lagerware nach Bestellschluss: nächster Arbeitstag';
    ASSERT part_search_arrival_lxcars('{"days":0}', 0, NULL, afternoon) = '2031-04-30', 'ohne Bestellschluss: heute';
    ASSERT part_search_arrival_lxcars('{"days":1}', 0, until, morning) = '2031-05-02', 'morgen ist Feiertag: Freitag';
    ASSERT part_search_arrival_lxcars('{"days":1}', 0, until, afternoon) = '2031-05-05', 'nach Bestellschluss: „morgen“ ist der Arbeitstag nach dem Bearbeitungstag (Freitag)';
    ASSERT part_search_arrival_lxcars('{"days":6}', 0, until, morning) = '2031-05-06', 'in 6 Tagen';
    ASSERT part_search_arrival_lxcars('{"days":3,"workdays":true}', 0, until, morning) = '2031-05-06', '3 Werktage';
    ASSERT part_search_arrival_lxcars('{"date":"2031-05-03"}', 0, until, morning) = '2031-05-05', 'Datum am Samstag: Montag';
    ASSERT part_search_arrival_lxcars('{"date":"2031-04-01"}', 0, until, morning) = '2031-04-30', 'Datum in der Vergangenheit: frühestens heute';
    ASSERT part_search_arrival_lxcars('{"days":0}', 2, until, morning) = '2031-05-05', 'Lagerware mit zwei Arbeitstagen Lieferzeit';
    ASSERT part_search_arrival_lxcars('{"days":0}', NULL, until, morning) IS NULL, 'Lieferzeit unbekannt: Ankunft unbekannt';
    ASSERT part_search_arrival_lxcars('{"days":2,"workdays":true,"firm":true}', NULL, until, morning) = '2031-05-05', 'feste Lieferangabe braucht keine Lieferzeit der Quelle';
    ASSERT part_search_arrival_lxcars('{"days":2,"workdays":true,"firm":true}', 3, until, morning) = '2031-05-05', 'feste Lieferangabe: nichts kommt dazu';
    ASSERT part_search_arrival_lxcars('{}', 0, until, morning) IS NULL, 'Staffel ohne Zeitangabe';
    ASSERT part_search_arrival_lxcars('{"days":"x"}', 0, until, morning) IS NULL, 'unlesbare Staffel';

    -- Ankunft einer Menge über mehrere Staffeln
    ASSERT part_search_qty_arrival_lxcars(tiers, 1, 0, until, morning) = '2031-04-30', '1 Stück: aus der Filiale';
    ASSERT part_search_qty_arrival_lxcars(tiers, 2, 0, until, morning) = '2031-05-02', '2 Stück: erst mit der zweiten Staffel';
    ASSERT part_search_qty_arrival_lxcars(tiers, 50, 0, until, morning) = '2031-05-02', '„mehr als“ reicht für jede Menge';
    ASSERT part_search_qty_arrival_lxcars('[{"days":0,"qty":1},{"days":6,"qty":2}]', 3, 0, until, morning) = '2031-05-06', '3 Stück: beide Staffeln';
    ASSERT part_search_qty_arrival_lxcars('[{"days":0,"qty":1},{"days":6,"qty":2}]', 9, 0, until, morning) IS NULL, 'Bestand reicht nicht: keine Ankunft';
    ASSERT part_search_qty_arrival_lxcars('[{"days":0,"qty":2}]', 4, 0, until, morning) IS NULL AND part_search_qty_arrival_lxcars('[{"days":0,"qty":2}]', 2, 0, until, morning) = '2031-04-30', 'genau die Menge reicht';
    ASSERT part_search_tiers_stock_lxcars('[{"days":0,"qty":2},{"days":3,"qty":1.5}]') = 3.5, 'bekannte Menge: Summe der Staffeln';
    ASSERT part_search_tiers_stock_lxcars('[]') IS NULL AND part_search_tiers_stock_lxcars(NULL) IS NULL, 'ohne Staffel: Menge unbekannt';
    ASSERT part_search_tiers_stock_lxcars('[{"days":0,"qty":2},{"days":3}]') IS NULL, 'Staffel ohne Menge: unbegrenzt';
    ASSERT part_search_tiers_stock_lxcars('[{"days":0,"qty":2},{"days":3,"qty":5,"more":true}]') IS NULL, 'mit „mehr als“: unbegrenzt';
    ASSERT part_search_qty_arrival_lxcars('[{"days":6,"qty":2},{"days":0,"qty":1}]', 1, 0, until, morning) = '2031-04-30', 'Reihenfolge der Staffeln ist gleich';
    ASSERT part_search_qty_arrival_lxcars('[{"days":0}]', 7, 0, until, morning) = '2031-04-30', 'ohne Mengenangabe reicht die Staffel';
    ASSERT part_search_qty_arrival_lxcars('[]', 1, 0, until, morning) IS NULL, 'keine Staffel';
    ASSERT part_search_qty_arrival_lxcars(NULL, 1, 0, until, morning) IS NULL, 'keine Angabe';

    -- Bestellschluss 15:00: Montag 05.05.2031 um 10 und um 16 Uhr, Freitag 09.05. und Samstag 10.05. um 16 Uhr, Heiligabend
    ASSERT part_search_arrival_lxcars('{"days":0}', 0, until, '2031-05-05 10:00') = '2031-05-05', 'Montag vormittags: ab Lager heute';
    ASSERT part_search_arrival_lxcars('{"days":1}', 0, until, '2031-05-05 10:00') = '2031-05-06', 'Montag vormittags: für morgen';
    ASSERT part_search_arrival_lxcars('{"days":2,"firm":true}', NULL, until, '2031-05-05 10:00') = '2031-05-07', 'Montag vormittags: 2 Tage ab Bestellung';
    ASSERT part_search_arrival_lxcars('{"days":0}', 0, until, '2031-05-05 16:00') = '2031-05-06', 'Montag nachmittags: ab Lager morgen';
    ASSERT part_search_arrival_lxcars('{"days":1}', 0, until, '2031-05-05 16:00') = '2031-05-07', 'Montag nachmittags: „für morgen“ kommt einen Arbeitstag später';
    ASSERT part_search_arrival_lxcars('{"days":2}', 0, until, '2031-05-05 16:00') = '2031-05-07', 'Montag nachmittags: 2 Tage ab Lager bleiben';
    ASSERT part_search_arrival_lxcars('{"days":2,"firm":true}', NULL, until, '2031-05-05 16:00') = '2031-05-08', 'Montag nachmittags: 2 Tage ab Bestellung zählen ab Dienstag, Donnerstag statt Mittwoch';
    ASSERT part_search_arrival_lxcars('{"days":2,"firm":true,"workdays":true}', NULL, until, '2031-05-05 16:00') = '2031-05-08', 'Montag nachmittags: 2 Werktage';
    ASSERT part_search_arrival_lxcars('{"date":"2031-05-06"}', 0, until, '2031-05-05 16:00') = '2031-05-06', 'festes Datum: frühestens am Bearbeitungstag';
    ASSERT part_search_arrival_lxcars('{"days":0}', 0, until, '2031-05-09 16:00') = '2031-05-12', 'Freitag nachmittags: ab Lager Montag';
    ASSERT part_search_arrival_lxcars('{"days":1}', 0, until, '2031-05-09 16:00') = '2031-05-13', 'Freitag nachmittags: für morgen Dienstag';
    ASSERT part_search_arrival_lxcars('{"days":2}', 0, until, '2031-05-09 16:00') = '2031-05-13', 'Freitag nachmittags: 2 Tage nie vor „für morgen“';
    ASSERT part_search_arrival_lxcars('{"days":3}', 0, until, '2031-05-09 16:00') = '2031-05-13', 'Freitag nachmittags: 3 Tage';
    ASSERT part_search_arrival_lxcars('{"days":1,"firm":true}', NULL, until, '2031-05-09 16:00') = '2031-05-13', 'Freitag nachmittags: 1 Tag ab Bestellung';
    ASSERT part_search_arrival_lxcars('{"days":0}', 0, until, '2031-05-10 16:00') = '2031-05-12', 'Samstag: ab Lager Montag';
    ASSERT part_search_arrival_lxcars('{"days":1}', 0, until, '2031-05-10 16:00') = '2031-05-13', 'Samstag: wie nach verpasstem Bestellschluss, „für morgen“ ist der Arbeitstag nach Montag';
    ASSERT part_search_arrival_lxcars('{"days":2}', 0, until, '2031-05-10 16:00') = '2031-05-13', 'Samstag: 2 Tage ab Lager nie vor „für morgen“';
    ASSERT part_search_arrival_lxcars('{"days":1}', 0, NULL, '2031-05-10 10:00') = '2031-05-13', 'Samstag, auch ohne Bestellschluss: „für morgen“ am Arbeitstag nach Montag';
    ASSERT part_search_arrival_lxcars('{"days":0}', 0, NULL, '2031-05-11 10:00') = '2031-05-12', 'Sonntag: ab Lager Montag';
    ASSERT part_search_arrival_lxcars('{"days":1}', 0, NULL, '2031-05-11 10:00') = '2031-05-13', 'Sonntag: für morgen Dienstag';
    ASSERT part_search_arrival_lxcars('{"date":"2031-05-11"}', 0, until, '2031-05-10 10:00') = '2031-05-12', 'festes Datum am Wochenende: frühestens am Bearbeitungstag';
    ASSERT part_search_arrival_lxcars('{"days":0}', 0, NULL, '2031-05-01 10:00') = '2031-05-02', 'Feiertag: ab Lager am nächsten Arbeitstag';
    ASSERT part_search_arrival_lxcars('{"days":1}', 0, NULL, '2031-05-01 10:00') = '2031-05-05', 'Feiertag: für morgen am Arbeitstag danach (Montag)';
    ASSERT part_search_arrival_lxcars('{"days":1,"firm":true}', NULL, NULL, '2031-05-01 10:00') = '2031-05-05', 'Feiertag: 1 Tag ab Bestellung zählt ab dem Freitag';
    ASSERT part_search_arrival_lxcars('{"days":2,"firm":true}', NULL, until, '2031-05-10 16:00') = '2031-05-14', 'Samstag bestellt: Lieferfrist zählt ab Montag';
    ASSERT part_search_arrival_lxcars('{"days":0}', 0, until, '2031-12-24 10:00') = '2031-12-24', 'Heiligabend vormittags: heute';
    ASSERT part_search_arrival_lxcars('{"days":1}', 0, until, '2031-12-24 10:00') = '2031-12-29', 'Heiligabend vormittags: morgen ist Feiertag';
    ASSERT part_search_arrival_lxcars('{"days":0}', 0, until, '2031-12-24 16:00') = '2031-12-29', 'Heiligabend nachmittags: nach den Feiertagen und dem Wochenende';
    ASSERT part_search_arrival_lxcars('{"days":1}', 0, until, '2031-12-24 16:00') = '2031-12-30', 'Heiligabend nachmittags: für morgen';
    ASSERT part_search_arrival_lxcars('{"days":2,"firm":true}', NULL, until, '2031-12-24 16:00') = '2031-12-31', 'Heiligabend nachmittags: 2 Tage ab Bestellung';

    -- nie früher als bisher, und in der Staffelnummer nie rückwärts
    DECLARE
        n   timestamp;
        d   integer;
        t   jsonb;
        prev date;
        cur date;
    BEGIN
        FOR n IN SELECT g FROM generate_series(timestamp '2031-05-02 08:00', timestamp '2031-05-13 20:00', interval '3 hours') g LOOP
            FOREACH t IN ARRAY ARRAY['{}', '{"workdays":true}', '{"firm":true}', '{"firm":true,"workdays":true}']::jsonb[] LOOP
                prev := NULL;
                FOR d IN 0..10 LOOP
                    cur := part_search_arrival_lxcars(t || jsonb_build_object('days', d), 1, until, n);
                    ASSERT cur >= pg_temp.korb_old_arrival(t || jsonb_build_object('days', d), 1, until, n), format('nie früher als bisher: %s %s Tage %s', n, d, t);
                    ASSERT prev IS NULL OR cur >= prev, format('Staffeln in Reihenfolge: %s %s Tage %s', n, d, t);
                    prev := cur;
                END LOOP;
            END LOOP;
            ASSERT part_search_arrival_lxcars('{"date":"2031-05-07"}', 1, until, n) >= pg_temp.korb_old_arrival('{"date":"2031-05-07"}', 1, until, n), 'festes Datum nie früher';
        END LOOP;
    END;

    -- Wochenende und Feiertag zählen wie „nach Bestellschluss“: Freitagabend, Samstag, Sonntag bekommen dasselbe;
    -- mit späterem Bestellzeitpunkt wird die Ankunft nie früher, und ein Bestellschluss macht sie nie früher
    DECLARE
        n     timestamp;
        d     integer;
        t     jsonb;
        o     time;
        dl    integer;
        cur   date;
        kal   date[] := part_search_cal_build_lxcars('2031-04-29', '2031-06-10');
        prev  date;
    BEGIN
        FOREACH t IN ARRAY ARRAY['{}', '{"workdays":true}', '{"firm":true}', '{"firm":true,"workdays":true}']::jsonb[] LOOP
            FOREACH o IN ARRAY ARRAY[time '15:00', NULL]::time[] LOOP
                FOREACH dl IN ARRAY ARRAY[NULL, 0, 2]::integer[] LOOP
                    FOR d IN 0..6 LOOP
                        prev := NULL;
                        FOR n IN SELECT g FROM generate_series(timestamp '2031-04-29 00:00', timestamp '2031-05-14 23:00', interval '1 hour') g LOOP
                            cur := part_search_arrival_cal_lxcars(t || jsonb_build_object('days', d), dl, o, n, kal);
                            ASSERT cur IS NULL OR cur >= CAST(n AS date), format('nie vor heute: %s %s Tage %s', n, d, t);
                            ASSERT cur IS NULL OR part_search_is_workday_lxcars(cur), format('kein Wochenende, kein Feiertag: %s %s Tage %s', n, d, t);
                            ASSERT prev IS NULL OR cur >= prev, format('mit späterem Bestellzeitpunkt nie früher: %s %s Tage %s Schluss %s', n, d, t, o);
                            ASSERT cur IS NOT DISTINCT FROM NULL OR cur >= part_search_arrival_cal_lxcars(t || jsonb_build_object('days', d), dl, NULL, n, kal),
                                   format('Bestellschluss macht nie früher: %s %s Tage %s', n, d, t);
                            prev := cur;
                        END LOOP;
                    END LOOP;
                END LOOP;
            END LOOP;
        END LOOP;
        ASSERT part_search_arrival_lxcars('{"days":1}', 0, until, '2031-05-09 23:00') = part_search_arrival_lxcars('{"days":1}', 0, until, '2031-05-10 00:00')
           AND part_search_arrival_lxcars('{"days":1}', 0, until, '2031-05-10 00:00') = part_search_arrival_lxcars('{"days":1}', 0, until, '2031-05-11 23:00'),
               'Freitag nach Bestellschluss, Samstag und Sonntag: dieselbe Ankunft';
    END;

    -- Kalenderfeld: die schnelle Arbeitstag-Rechnung gibt dasselbe wie die Schritt-für-Schritt-Rechnung, auch außerhalb des Feldes
    DECLARE
        cal date[] := part_search_cal_build_lxcars('2031-04-28', '2031-05-12');
        d   date;
        a   integer;
    BEGIN
        ASSERT cal[1] = '2031-04-28' AND cal[2] = '2031-05-12' AND cal[3] = '2031-04-28' AND cardinality(cal) = 2 + 10, 'Kalender: Grenzen und zehn Arbeitstage ohne den Feiertag';
        ASSERT NOT ('2031-05-01'::date = ANY(cal[3:])) AND NOT ('2031-05-03'::date = ANY(cal[3:])), 'Feiertag und Wochenende fehlen im Feld';
        FOR d IN SELECT g::date FROM generate_series(date '2031-04-20', date '2031-06-20', interval '1 day') g LOOP
            FOREACH a IN ARRAY CASE WHEN d < date '2031-05-06' THEN ARRAY[0, 1, 2, 5, 9, 15, 40, 300, 1000] ELSE ARRAY[0, 1, 2, 5, 9, 15, 40] END LOOP
                ASSERT part_search_cal_workday_lxcars(cal, d, a) = pg_temp.korb_old_workday(d, a), format('Arbeitstag %s + %s im und außerhalb des Kalenders', d, a);
                ASSERT part_search_workday_lxcars(d, a) = pg_temp.korb_old_workday(d, a), format('Arbeitstag %s + %s', d, a);
            END LOOP;
        END LOOP;
        ASSERT part_search_cal_workday_lxcars(NULL, '2031-05-01', 0) = '2031-05-02' AND part_search_cal_workday_lxcars('{}', '2031-05-01', 1) = '2031-05-05', 'ohne Kalender rechnet es auf dem langsamen Weg';
        ASSERT part_search_cal_workday_lxcars(cal, NULL, 1) IS NULL AND part_search_workday_lxcars(NULL, 1) IS NULL, 'ohne Tag keine Antwort';
        ASSERT part_search_arrival_cal_lxcars('{"days":400}', 1, until, morning, cal) = part_search_arrival_lxcars('{"days":400}', 1, until, morning), 'Staffel weit hinter dem Kalender';
        ASSERT part_search_arrival_cal_lxcars('{"days":6}', 1, until, morning, cal) = part_search_arrival_lxcars('{"days":6}', 1, until, morning), 'Staffel innerhalb';
        ASSERT part_search_arrival_lxcars('{"date":"2099-12-31"}', 0, until, morning) = '2099-12-31', 'sehr fernes Datum';
        ASSERT part_search_arrival_lxcars('{"days":800,"workdays":true}', 0, until, morning) = pg_temp.korb_old_workday(pg_temp.korb_old_workday('2031-04-30', 800), 0), 'sehr ferne Staffel in Arbeitstagen';
        ASSERT part_search_arrival_lxcars('{"days":5}', 0, until, '2040-03-05 10:00') = '2040-03-12', 'Zeitpunkt ohne hinterlegte Feiertage: nur Wochenenden';
    END;

    -- Datum aus einer Staffel: Unmögliches zählt als „ohne Datum“, ohne Ausnahme
    ASSERT part_search_valid_date_lxcars('2032-02-29') = '2032-02-29' AND part_search_valid_date_lxcars('2031-02-29') IS NULL AND part_search_valid_date_lxcars('2031-02-30') IS NULL
       AND part_search_valid_date_lxcars('2031-13-01') IS NULL AND part_search_valid_date_lxcars('2031-00-10') IS NULL AND part_search_valid_date_lxcars('2031-04-31') IS NULL
       AND part_search_valid_date_lxcars('0000-01-01') IS NULL AND part_search_valid_date_lxcars('2031-4-1') IS NULL AND part_search_valid_date_lxcars(NULL) IS NULL
       AND part_search_valid_date_lxcars('9999-12-31') = '9999-12-31', 'Datum prüfen';
    ASSERT part_search_arrival_lxcars('{"date":"2031-02-30","days":2}', 0, until, morning) = part_search_arrival_lxcars('{"days":2}', 0, until, morning), 'unmögliches Datum: die Staffel gilt als ohne Datum';
    ASSERT part_search_arrival_lxcars('{"date":"2031-02-30"}', 0, until, morning) IS NULL, 'unmögliches Datum ohne days: Ankunft unbekannt';

    got := part_search_workday_lxcars(CURRENT_DATE);
    ASSERT (part_search_calendar_lxcars()->'workdays'->>0) = CAST(got AS text), 'Kalender beginnt mit dem ersten Arbeitstag';
    ASSERT (part_search_calendar_lxcars()->>'today') = CAST(CURRENT_DATE AS text), 'Kalender nennt heute';
    RAISE NOTICE 'ok    Arbeitstage und Ankunft';
END
$test$;

-- ═══ Jeder Tag um Weihnachten und Neujahr: Ankunft, Bestellschluss und „eilig“ aus dem Kalender abgeleitet ═══
-- Maßstab ist ein eigener Kalender (Wochenende, 25.12.2026, 26.12.2026, 01.01.2027), nicht die Funktion selbst.
CREATE FUNCTION pg_temp.k_free(p_day date) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
    SELECT EXTRACT(ISODOW FROM p_day) >= 6 OR p_day IN (DATE '2026-12-25', DATE '2026-12-26', DATE '2027-01-01');
$$;
CREATE FUNCTION pg_temp.k_next(p_day date, p_add integer DEFAULT 0) RETURNS date LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    d date := p_day;
    n integer := p_add;
BEGIN
    LOOP
        WHILE pg_temp.k_free(d) LOOP d := d + 1; END LOOP;
        EXIT WHEN n = 0;
        n := n - 1;
        d := d + 1;
    END LOOP;
    RETURN d;
END;
$$;
-- Erwartete Ankunft (wie im Kopfkommentar von part_search_arrival_cal_lxcars beschrieben): verpasst ist die Bestellung, wenn heute kein Arbeitstag ist
-- oder der Bestellschluss vorbei ist; sie wird dann am nächsten Arbeitstag bearbeitet (Beginn). Feste Lieferangaben zählen ab Beginn, Lagerware in
-- Kalendertagen ab heute (nach verpasstem Bestellschluss nie vor „für morgen“), Arbeitstage ab Beginn; zuletzt kommt die Lieferzeit dazu.
CREATE FUNCTION pg_temp.k_expect(p_days integer, p_workdays boolean, p_firm boolean, p_delivery integer, p_until time, p_now timestamp, p_date date DEFAULT NULL) RETURNS date
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    v_today  date := CAST(p_now AS date);
    v_missed boolean := pg_temp.k_free(v_today) OR (p_until IS NOT NULL AND CAST(p_now AS time) > p_until);
    v_start  date := pg_temp.k_next(CASE WHEN v_missed THEN v_today + 1 ELSE v_today END);
    v_day    date;
BEGIN
    IF p_date IS NOT NULL THEN v_day := pg_temp.k_next(GREATEST(p_date, v_start));
    ELSIF p_workdays THEN v_day := pg_temp.k_next(v_start, p_days);
    ELSIF p_firm THEN v_day := pg_temp.k_next(v_start + p_days);
    ELSE
        v_day := pg_temp.k_next(GREATEST(v_today + p_days, v_start));
        IF v_missed AND p_days >= 1 THEN v_day := GREATEST(v_day, pg_temp.k_next(v_start, 1)); END IF;
    END IF;
    IF p_firm THEN RETURN v_day; END IF;
    RETURN pg_temp.k_next(v_day, p_delivery);
END;
$$;

DO $test$
DECLARE
    d       date;
    t       time;
    u       time;
    n       timestamp;
    tier    record;
    dd      integer;
    got     date;
    want    date;
    a_now   date;
    a_next  date;
    cases   integer := 0;
BEGIN
    -- Der eigene Kalender stimmt mit dem der Funktionen überein: jeder Tag vom 20.12.2026 bis 10.01.2027
    FOR d IN SELECT g::date FROM generate_series(date '2026-12-20', date '2027-01-10', interval '1 day') g LOOP
        ASSERT part_search_is_workday_lxcars(d) = NOT pg_temp.k_free(d), format('Arbeitstag am %s', d);
        ASSERT part_search_workday_lxcars(d) = pg_temp.k_next(d) AND part_search_workday_lxcars(d, 3) = pg_temp.k_next(d, 3), format('erster Arbeitstag ab %s', d);
    END LOOP;
    -- Feste Tage: heute oder morgen bestellt, kommt es am Montag nach dem Feiertag
    ASSERT NOT part_search_is_workday_lxcars('2026-12-25') AND part_search_is_workday_lxcars('2026-12-24') AND part_search_is_workday_lxcars('2026-12-31')
       AND NOT part_search_is_workday_lxcars('2027-01-01') AND part_search_is_workday_lxcars('2026-12-28'), 'Kalender um den Jahreswechsel';
    ASSERT part_search_arrival_lxcars('{"days":0}', 0, NULL, '2026-12-24 10:00') = '2026-12-24', 'Donnerstag 24.12. vormittags: heute';
    ASSERT part_search_arrival_lxcars('{"days":1}', 0, NULL, '2026-12-24 10:00') = '2026-12-28', 'Donnerstag 24.12.: morgen ist Feiertag, dann Wochenende';
    ASSERT part_search_arrival_lxcars('{"days":0}', 0, NULL, '2026-12-25 10:00') = '2026-12-28', 'Freitag 25.12. (Feiertag): Montag';
    ASSERT part_search_arrival_lxcars('{"days":0}', 0, NULL, '2026-12-26 10:00') = '2026-12-28' AND part_search_arrival_lxcars('{"days":0}', 0, NULL, '2026-12-27 10:00') = '2026-12-28', 'Samstag und Sonntag: Montag';
    ASSERT part_search_arrival_lxcars('{"days":0}', 0, '15:00', '2026-12-28 10:00') = '2026-12-28' AND part_search_arrival_lxcars('{"days":0}', 0, '15:00', '2026-12-28 16:00') = '2026-12-29', 'Montag 28.12. vor und nach Bestellschluss';
    ASSERT part_search_arrival_lxcars('{"days":0}', 0, '15:00', '2026-12-31 10:00') = '2026-12-31' AND part_search_arrival_lxcars('{"days":0}', 0, '15:00', '2026-12-31 16:00') = '2027-01-04', '31.12. nach Bestellschluss: Montag 04.01.';
    ASSERT part_search_arrival_lxcars('{"days":0}', 0, NULL, '2026-12-31 23:59:59') = '2026-12-31' AND part_search_arrival_lxcars('{"days":0}', 0, '15:00', '2026-12-31 23:59:59') = '2027-01-04', 'kurz vor Mitternacht';

    -- Jeder Tag, Uhrzeit, Bestellschluss, Staffel und Lieferzeit gegen die Rechnung mit dem eigenen Kalender
    FOR d IN SELECT g::date FROM generate_series(date '2026-12-20', date '2027-01-10', interval '1 day') g LOOP
        FOREACH t IN ARRAY ARRAY[time '00:00:00', time '10:00:00', time '15:00:00', time '15:00:01', time '23:59:59'] LOOP
            n := d + t;
            FOREACH u IN ARRAY ARRAY[NULL, time '15:00']::time[] LOOP
                FOR tier IN SELECT * FROM (VALUES (0, FALSE, FALSE, NULL::date), (1, FALSE, FALSE, NULL), (3, TRUE, FALSE, NULL), (2, FALSE, TRUE, NULL), (2, TRUE, TRUE, NULL), (9, FALSE, FALSE, NULL),
                                                     (0, FALSE, FALSE, DATE '2026-12-29'), (0, FALSE, TRUE, DATE '2027-01-02')) v(days, workdays, firm, date) LOOP
                    FOREACH dd IN ARRAY ARRAY[0, 1, 3] LOOP
                        got := part_search_arrival_lxcars(CASE WHEN tier.date IS NULL THEN jsonb_build_object('days', tier.days, 'workdays', tier.workdays, 'firm', tier.firm)
                                                               ELSE jsonb_build_object('date', tier.date, 'firm', tier.firm) END, dd, u, n);
                        want := pg_temp.k_expect(tier.days, tier.workdays, tier.firm, dd, u, n, tier.date);
                        ASSERT got = want, format('Ankunft am %s um %s (Bestellschluss %s, %s Tage, Werktage %s, fest %s, Datum %s, Lieferzeit %s): %s statt %s', d, t, u, tier.days, tier.workdays, tier.firm, tier.date, dd, got, want);
                        cases := cases + 1;
                    END LOOP;
                END LOOP;
                -- „eilig“ wie die Übersicht es rechnet: nur rechtzeitig, wenn heute bestellt wird; ohne Bestellschluss gilt das an jedem Arbeitstag,
                -- mit Bestellschluss an jedem Arbeitstag bis zum Bestellschluss
                a_now := part_search_arrival_lxcars('{"days":0}', 0, u, n);
                a_next := part_search_arrival_lxcars('{"days":0}', 0, u, CAST(part_search_workday_lxcars(d + 1) AS timestamp));
                ASSERT (a_next > a_now) = (NOT pg_temp.k_free(d) AND (u IS NULL OR t <= u)), format('eilig am %s um %s (Bestellschluss %s): %s %s', d, t, u, a_now, a_next);
                cases := cases + 1;
            END LOOP;
        END LOOP;
    END LOOP;
    RAISE NOTICE 'ok    Jahreswechsel: % Fälle gegen den eigenen Kalender', cases;
END
$test$;

-- Zwei Lieferanten als Quellen: A zuerst (mit Mindestbestellwert), B danach
CREATE TEMP TABLE t ON COMMIT DROP AS
SELECT (SELECT array_agg(id) FROM (SELECT id FROM vendor WHERE NOT COALESCE(obsolete, FALSE)
            AND NOT EXISTS (SELECT 1 FROM part_search_sources_lxcars s WHERE s.vendor_id = vendor.id) ORDER BY id LIMIT 2) v) AS vendors,
       (SELECT array_agg(id) FROM (SELECT p.id FROM parts p WHERE p.part_type = 'part' AND NOT COALESCE(p.obsolete, FALSE)
            AND p.buchungsgruppen_id IS NOT NULL ORDER BY p.id DESC LIMIT 2) p) AS parts,
       (SELECT id FROM customer WHERE NOT COALESCE(obsolete, FALSE) ORDER BY id LIMIT 1) AS customer_id,
       (SELECT id FROM employee ORDER BY id LIMIT 1) AS employee_id,
       (SELECT ponumber FROM defaults) AS ponumber,
       CAST(NULL AS integer) AS source_a, CAST(NULL AS integer) AS source_b, CAST(NULL AS integer) AS shop,
       CAST(NULL AS integer) AS oe_id, CAST(NULL AS integer[]) AS items, CAST(NULL AS integer[]) AS lines;

UPDATE part_search_sources_lxcars SET active = FALSE;
WITH a AS (INSERT INTO part_search_sources_lxcars (vendor_id, stage, active, url, priority, min_order, delivery_days, order_until)
           SELECT vendors[1], 1, TRUE, 'https://a.invalid', 10, 50, 0, NULL FROM t RETURNING id),
     b AS (INSERT INTO part_search_sources_lxcars (vendor_id, stage, active, url, priority, min_order, delivery_days, order_until)
           SELECT vendors[2], 1, TRUE, 'https://b.invalid', 20, NULL, 0, NULL FROM t RETURNING id),
     c AS (INSERT INTO part_search_sources_lxcars (name, stage, active, url, priority) VALUES ('Testshop', 2, TRUE, 'https://shop.invalid', 30) RETURNING id)
UPDATE t SET source_a = a.id, source_b = b.id, shop = c.id FROM a, b, c;

-- Ein Auftrag mit zwei Positionen
WITH o AS (INSERT INTO oe (ordnumber, transdate, customer_id, taxzone_id, currency_id, record_type)
           SELECT 'TEST-KORB', CURRENT_DATE, customer_id, (SELECT taxzone_id FROM customer WHERE id = t.customer_id),
                  (SELECT currency_id FROM defaults), 'sales_order' FROM t RETURNING id),
     i AS (INSERT INTO orderitems (trans_id, parts_id, position, description, qty, sellprice, discount, unit)
           SELECT o.id, p.id, n, p.description, CASE n WHEN 1 THEN 2 ELSE 1 END, 10, 0, p.unit
             FROM o, t, unnest(t.parts) WITH ORDINALITY AS x(pid, n) JOIN parts p ON p.id = x.pid RETURNING id, position)
UPDATE t SET oe_id = (SELECT id FROM o), items = (SELECT array_agg(id ORDER BY position) FROM i);

-- Zeile und Lieferant im Ergebnis über ihre Kennung finden
CREATE FUNCTION pg_temp.korb_line(p_view jsonb, p_id integer) RETURNS jsonb LANGUAGE sql AS $$
    SELECT l FROM jsonb_array_elements(p_view->'suppliers') s, jsonb_array_elements(s->'lines') l WHERE l->>'id' = CAST(p_id AS text);
$$;
CREATE FUNCTION pg_temp.korb_supplier(p_view jsonb, p_source integer) RETURNS jsonb LANGUAGE sql AS $$
    SELECT s FROM jsonb_array_elements(p_view->'suppliers') s WHERE s->>'source_id' = CAST(p_source AS text);
$$;

DO $test$
DECLARE
    x        t%ROWTYPE;
    far      date := CURRENT_DATE + 40;
    alt_b    jsonb;
    line1    integer;
    line2    integer;
    line3    integer;
    v        jsonb;
    sup      jsonb;
    row      jsonb;
    done     jsonb;
    po       oe%ROWTYPE;
    n        integer;
BEGIN
    SELECT * INTO x FROM t;
    ASSERT cardinality(x.vendors) = 2 AND cardinality(x.parts) = 2 AND x.customer_id IS NOT NULL, 'Testdaten: zwei Lieferanten, zwei Teile, ein Kunde';
    alt_b := jsonb_build_array(jsonb_build_object('source_id', x.source_b, 'supplier', 'B', 'number', 'W 712', 'brand', 'MANN', 'price', 3.10,
                                                  'url', 'https://b.invalid/w712', 'tiers', '[{"days":0,"qty":5}]'::jsonb));

    -- Zwei Zeilen bei A (zusammen 2 × 2,59 + 1 × 12,00 = 17,18 €, Mindestbestellwert 50 €)
    line1 := part_search_basket_add_lxcars(jsonb_build_object('source_id', x.source_a, 'parts_id', x.parts[1], 'number', 'W 712', 'brand', 'MANN+HUMMEL',
                 'description', 'Ölfilter', 'qty', 1, 'price', 2.59, 'url', 'https://a.invalid/w712', 'tiers', '[{"days":0,"qty":9}]'::jsonb,
                 'alternatives', alt_b, 'oe_id', x.oe_id, 'orderitem_id', x.items[1], 'needed_date', far), x.employee_id);
    line2 := part_search_basket_add_lxcars(jsonb_build_object('source_id', x.source_a, 'parts_id', x.parts[2], 'number', 'OP 551', 'price', 12,
                 'tiers', '[{"days":0}]'::jsonb, 'oe_id', x.oe_id, 'orderitem_id', x.items[2], 'needed_date', far), x.employee_id);
    v := part_search_basket_overview_lxcars();
    ASSERT (v->>'count') = '2', 'zwei offene Zeilen';
    ASSERT jsonb_array_length(v->'suppliers') = 1, 'ein Lieferant im Korb';
    sup := v->'suppliers'->0;
    ASSERT (sup->>'source_id') = CAST(x.source_a AS text) AND (sup->>'vendor_id') = CAST(x.vendors[1] AS text), 'Korb gehört zu Lieferant A';
    ASSERT CAST(sup->>'total' AS numeric) = 17.18, 'Summe: die Menge kommt aus der Auftragsposition (2 Stück)';
    ASSERT CAST(sup->>'min_order' AS numeric) = 50 AND CAST(sup->>'missing' AS numeric) = 32.82, 'fehlender Betrag zum Mindestbestellwert';
    row := pg_temp.korb_line(v, line1);
    ASSERT (row->>'ordnumber') = 'TEST-KORB' AND CAST(row->>'qty' AS numeric) = 2, 'Zeile nennt Auftrag und Menge';
    ASSERT (row->>'late') = 'false' AND (row->>'arrival') IS NOT NULL, 'Ankunft bekannt und rechtzeitig';
    ASSERT jsonb_array_length(row->'alternatives') = 1 AND (row->'alternatives'->0->>'reaches') = 'true', 'Ausweichmöglichkeit bei B ohne Mindestbestellwert';
    ASSERT (row->>'suggest') = '0', 'unter dem Mindestbestellwert wird das Ausweichen vorgeschlagen';
    ASSERT (pg_temp.korb_line(v, line2)->>'suggest') IS NULL, 'ohne Alternative kein Vorschlag';

    -- Dasselbe Teil noch einmal übernommen: die offene Zeile der Position wird ersetzt
    n := part_search_basket_add_lxcars(jsonb_build_object('source_id', x.source_a, 'parts_id', x.parts[1], 'number', 'W 712', 'brand', 'MANN+HUMMEL',
                 'description', 'Ölfilter', 'qty', 1, 'price', 2.59, 'url', 'https://a.invalid/w712', 'tiers', '[{"days":0,"qty":9}]'::jsonb,
                 'alternatives', alt_b, 'oe_id', x.oe_id, 'orderitem_id', x.items[1], 'needed_date', far), x.employee_id);
    ASSERT (SELECT count(*) FROM part_search_basket_lxcars WHERE orderitem_id = x.items[1]) = 1 AND n <> line1, 'erneute Übernahme ersetzt die Zeile';
    line1 := n;

    -- Zu spät: gebraucht bis gestern
    UPDATE part_search_basket_lxcars SET needed_date = CURRENT_DATE - 1 WHERE id = line2;
    v := part_search_basket_overview_lxcars();
    ASSERT (v->'suppliers'->0->>'late') = '1' AND (pg_temp.korb_line(v, line2)->>'late') = 'true' AND (pg_temp.korb_line(v, line1)->>'late') = 'false', 'zu spät wird gezählt';
    UPDATE part_search_basket_lxcars SET needed_date = far WHERE id = line2;

    -- Nur rechtzeitig, wenn heute bestellt wird
    UPDATE part_search_basket_lxcars SET needed_date = part_search_workday_lxcars(CURRENT_DATE) WHERE id = line2;
    v := part_search_basket_overview_lxcars();
    -- „eilig“ gilt nur an einem Arbeitstag: am Wochenende oder Feiertag kommt es heute und morgen bestellt am selben Tag
    ASSERT (pg_temp.korb_line(v, line2)->>'urgent') = CAST(part_search_is_workday_lxcars(CURRENT_DATE) AS text)
       AND (v->'suppliers'->0->>'urgent') = CASE WHEN part_search_is_workday_lxcars(CURRENT_DATE) THEN '1' ELSE '0' END,
       'eilig: morgen bestellt käme es zu spät (nur an Arbeitstagen)';
    ASSERT part_search_is_workday_lxcars(CURRENT_DATE) = (part_search_workday_lxcars(CURRENT_DATE + 1) > part_search_workday_lxcars(CURRENT_DATE)), 'eilig heißt: morgen bestellt kommt später als heute bestellt';
    UPDATE part_search_basket_lxcars SET needed_date = far WHERE id = line2;

    -- Ausweichen: Zeile 1 geht zu B, der Korb von A enthält nur noch Zeile 2
    PERFORM part_search_basket_move_lxcars(line1, 0);
    v := part_search_basket_overview_lxcars();
    ASSERT jsonb_array_length(v->'suppliers') = 2, 'zwei Lieferanten nach dem Ausweichen';
    ASSERT (v->'suppliers'->0->>'source_id') = CAST(x.source_a AS text) AND (v->'suppliers'->1->>'source_id') = CAST(x.source_b AS text), 'Reihenfolge der Lieferanten: A vor B';
    ASSERT CAST(v->'suppliers'->1->>'total' AS numeric) = 6.20 AND CAST(v->'suppliers'->1->>'missing' AS numeric) = 0, 'Korb von B: 2 × 3,10 €';
    row := pg_temp.korb_line(v, line1);
    ASSERT (row->>'number') = 'W 712' AND (row->>'brand') = 'MANN' AND CAST(row->>'price' AS numeric) = 3.10, 'Zeile trägt das Angebot von B';
    ASSERT (row->'alternatives'->0->>'source_id') = CAST(x.source_a AS text) AND CAST(row->'alternatives'->0->>'price' AS numeric) = 2.59, 'der Weg zurück zu A bleibt';
    ASSERT (row->'alternatives'->0->>'reaches') = 'false' AND (row->>'suggest') IS NULL, 'zurück zu A wird nicht vorgeschlagen (Mindestbestellwert)';

    -- Reihenfolge umdrehen: B vor A
    UPDATE part_search_sources_lxcars SET priority = 5 WHERE id = x.source_b;
    v := part_search_basket_overview_lxcars();
    ASSERT (v->'suppliers'->0->>'source_id') = CAST(x.source_b AS text), 'geänderte Reihenfolge wirkt im Korb';

    -- Bestellen bei B: Lieferantenbestellung mit einer Position
    BEGIN
        PERFORM part_search_basket_order_lxcars(ARRAY[line1, line2], x.employee_id);
        ASSERT FALSE, 'zwei Lieferanten in einer Bestellung müssen abgewiesen werden';
    EXCEPTION WHEN raise_exception THEN NULL;
    END;
    ASSERT (SELECT ponumber FROM defaults) = x.ponumber, 'abgewiesene Bestellung verbraucht keine Nummer';
    done := part_search_basket_order_lxcars(ARRAY[line1], x.employee_id);
    SELECT * INTO po FROM oe WHERE id = CAST(done->>'id' AS integer);
    ASSERT po.record_type = 'purchase_order' AND po.vendor_id = x.vendors[2] AND po.customer_id IS NULL, 'Lieferantenbestellung für B';
    ASSERT po.ordnumber = (done->>'ordnumber') AND CAST(po.ordnumber AS integer) = CAST(x.ponumber AS integer) + 1, 'Nummer aus dem Nummernkreis';
    ASSERT po.netamount = 6.20 AND po.amount >= po.netamount AND NOT po.taxincluded, 'Summen netto und brutto';
    ASSERT po.reqdate IS NOT NULL AND po.employee_id = x.employee_id, 'Liefertermin und Mitarbeiter';
    ASSERT (SELECT count(*) FROM orderitems WHERE trans_id = po.id) = 1, 'eine Position';
    ASSERT (SELECT qty = 2 AND sellprice = 3.10 AND parts_id = x.parts[1] AND position = 1 AND reqdate = po.reqdate FROM orderitems WHERE trans_id = po.id), 'Position: Menge, Einkaufspreis, Artikel';
    ASSERT EXISTS (SELECT 1 FROM record_links WHERE from_table = 'oe' AND from_id = x.oe_id AND to_table = 'oe' AND to_id = po.id), 'Belegkette Auftrag → Bestellung';
    ASSERT (SELECT status = 'ordered' AND vendor_id = x.vendors[2] AND qty = 2 FROM oe_parts_requests_lxcars WHERE orderitem_id = x.items[1]), 'Position steht als bestellt';
    ASSERT (SELECT model = 'W 712' AND lastcost = 3.10 FROM makemodel WHERE parts_id = x.parts[1] AND make = x.vendors[2]), 'Lieferanten-Artikelnummer am Artikel';
    v := part_search_basket_overview_lxcars();
    ASSERT (v->>'count') = '1' AND jsonb_array_length(v->'ordered') = 1, 'eine Zeile offen, eine Bestellung';
    ASSERT (v->'ordered'->0->>'ordnumber') = po.ordnumber AND (v->'ordered'->0->>'order_oe_id') = CAST(po.id AS text), 'Bestellung in der Liste';
    BEGIN
        PERFORM part_search_basket_order_lxcars(ARRAY[line1], x.employee_id);
        ASSERT FALSE, 'schon Bestelltes darf nicht noch einmal bestellt werden';
    EXCEPTION WHEN raise_exception THEN NULL;
    END;

    -- Zurücknehmen: Bestellung weg, Nummer frei, Zeile und Position wieder offen
    done := part_search_basket_revert_lxcars(line1);
    ASSERT (done->>'deleted') = 'true' AND NOT EXISTS (SELECT 1 FROM oe WHERE id = po.id), 'Bestellung gelöscht';
    ASSERT NOT EXISTS (SELECT 1 FROM orderitems WHERE trans_id = po.id), 'Positionen der Bestellung gelöscht';
    ASSERT (SELECT ponumber FROM defaults) = x.ponumber, 'Nummernkreis zurückgestellt';
    ASSERT (SELECT status = 'pending' AND vendor_id IS NULL FROM oe_parts_requests_lxcars WHERE orderitem_id = x.items[1]), 'Position wieder „zu bestellen“';
    v := part_search_basket_overview_lxcars();
    ASSERT (v->>'count') = '2' AND jsonb_array_length(v->'ordered') = 0, 'beide Zeilen wieder offen';

    -- Bestellung von Hand gelöscht: die Zeile liegt von selbst wieder im Korb
    done := part_search_basket_order_lxcars(ARRAY[line1], x.employee_id);
    DELETE FROM oe WHERE id = CAST(done->>'id' AS integer);
    v := part_search_basket_overview_lxcars();
    ASSERT (v->>'count') = '2' AND jsonb_array_length(v->'ordered') = 0, 'gelöschte Bestellung gibt die Zeile frei';
    done := part_search_basket_order_lxcars(ARRAY[line1], x.employee_id);
    ASSERT (done->>'id') IS NOT NULL, 'freigegebene Zeile lässt sich neu bestellen';
    PERFORM part_search_basket_revert_lxcars(line1);

    -- Shop ohne Lieferanten: nur als bestellt vermerken, keine Bestellung
    x.ponumber := (SELECT ponumber FROM defaults);
    line3 := part_search_basket_add_lxcars(jsonb_build_object('source_id', x.shop, 'supplier', 'Testshop', 'parts_id', x.parts[2], 'number', 'X 1', 'price', 9.99,
                 'url', 'https://shop.invalid/x1', 'tiers', '[{"days":3,"workdays":true,"firm":true}]'::jsonb), x.employee_id);
    v := part_search_basket_overview_lxcars();
    ASSERT jsonb_array_length(v->'suppliers') = 3 AND (pg_temp.korb_supplier(v, x.shop)->>'name') = 'Testshop' AND (pg_temp.korb_supplier(v, x.shop)->>'vendor_id') IS NULL, 'Shop als dritter Korb';
    ASSERT (pg_temp.korb_line(v, line3)->>'arrival') = CAST(part_search_workday_lxcars(part_search_workday_lxcars(CURRENT_DATE), 3) AS text), 'Ankunft aus der Lieferangabe des Shops';
    done := part_search_basket_order_lxcars(ARRAY[line3], x.employee_id);
    ASSERT (done->>'id') IS NULL AND (SELECT ordered_at IS NOT NULL AND order_oe_id IS NULL FROM part_search_basket_lxcars WHERE id = line3), 'Shop: vermerkt, ohne Bestellung';
    ASSERT (SELECT ponumber FROM defaults) = x.ponumber, 'Shop verbraucht keine Bestellnummer';
    done := part_search_basket_revert_lxcars(line3);
    ASSERT (done->>'deleted') = 'false' AND (SELECT ordered_at IS NULL FROM part_search_basket_lxcars WHERE id = line3), 'Vermerk zurückgenommen';

    -- Position aus dem Auftrag gelöscht: das Teil verschwindet aus dem Korb
    DELETE FROM orderitems WHERE id = x.items[2];
    ASSERT NOT EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = line2), 'gelöschte Position nimmt die Zeile mit';

    -- Quelle gelöscht: die Zeile bleibt beim Lieferanten
    DELETE FROM part_search_sources_lxcars WHERE id = x.source_b;
    v := part_search_basket_overview_lxcars();
    ASSERT EXISTS (SELECT 1 FROM jsonb_array_elements(v->'suppliers') s WHERE s->>'key' = 'v' || x.vendors[2] AND s->>'source_id' IS NULL), 'ohne Quelle zählt der Lieferant';

    -- Staffeln mehrerer Angebote auf einmal
    v := part_search_arrivals_lxcars(x.source_a, '[[{"days":0,"qty":1},{"days":6,"qty":2}],[],[{"days":2,"workdays":true,"firm":true}]]');
    ASSERT jsonb_array_length(v) = 3 AND jsonb_array_length(v->0) = 2 AND jsonb_array_length(v->1) = 0, 'Form bleibt erhalten';
    ASSERT (v->0->0->>'arrival') = CAST(part_search_workday_lxcars(CURRENT_DATE) AS text) AND (v->0->0->>'qty') = '1', 'Ankunft je Staffel';
    v := part_search_arrivals_lxcars(NULL, '[[{"days":0}],[{"days":1,"firm":true}]]');
    ASSERT (v->0->0->>'arrival') IS NULL AND (v->1->0->>'arrival') IS NOT NULL, 'ohne Quelle zählt nur eine feste Lieferangabe';
    RAISE NOTICE 'ok    Bestellkorb, Ausweichen, Bestellung, Zurücknehmen';
END
$test$;

-- ═══ Reihenfolge, Bestand, Mindestbestellwert des ganzen Korbs, Verwaiste, Bearbeitete ═══
-- Hilfen: Quellen und Zeilen ohne Umstände anlegen (alles bleibt in dieser Transaktion)
CREATE FUNCTION pg_temp.k_reset() RETURNS void LANGUAGE sql AS $$
    DELETE FROM part_search_basket_lxcars;
    DELETE FROM part_search_sources_lxcars;
$$;
CREATE FUNCTION pg_temp.k_src(p_name text, p_stage integer, p_prio integer, p_min numeric DEFAULT NULL, p_days integer DEFAULT 0,
                              p_vendor integer DEFAULT NULL, p_preset text DEFAULT NULL) RETURNS integer LANGUAGE sql AS $$
    INSERT INTO part_search_sources_lxcars (vendor_id, name, stage, active, url, priority, min_order, delivery_days, preset)
    VALUES (p_vendor, p_name, p_stage, TRUE, 'https://' || lower(p_name) || '.invalid', p_prio, p_min, p_days, p_preset) RETURNING id;
$$;
CREATE FUNCTION pg_temp.k_alt(p_source integer, p_price numeric, p_tiers jsonb DEFAULT '[{"days":0}]') RETURNS jsonb LANGUAGE sql AS $$
    SELECT jsonb_build_object('source_id', p_source, 'supplier', 'alt' || p_source, 'number', 'N', 'price', p_price, 'tiers', p_tiers);
$$;
CREATE FUNCTION pg_temp.k_line(p_source integer, p_number text, p_qty numeric, p_price numeric, p_alts jsonb DEFAULT '[]', p_tiers jsonb DEFAULT '[{"days":0}]',
                               p_needed date DEFAULT NULL, p_item integer DEFAULT NULL, p_part integer DEFAULT NULL) RETURNS integer LANGUAGE sql AS $$
    SELECT part_search_basket_add_lxcars(jsonb_build_object('source_id', p_source, 'number', p_number, 'qty', p_qty, 'price', p_price, 'alternatives', p_alts,
               'tiers', p_tiers, 'needed_date', p_needed, 'orderitem_id', p_item, 'parts_id', p_part), (SELECT id FROM employee ORDER BY id LIMIT 1));
$$;
-- Meldung einer abgewiesenen Rücknahme (oder „ok“, wenn sie durchging)
CREATE FUNCTION pg_temp.k_revert_msg(p_id integer) RETURNS text LANGUAGE plpgsql AS $$
BEGIN
    PERFORM part_search_basket_revert_lxcars(p_id);
    RETURN 'ok';
EXCEPTION WHEN raise_exception THEN
    RETURN SQLERRM;
END;
$$;
CREATE FUNCTION pg_temp.k_order_msg(p_ids integer[]) RETURNS text LANGUAGE plpgsql AS $$
BEGIN
    PERFORM part_search_basket_order_lxcars(p_ids, (SELECT id FROM employee ORDER BY id LIMIT 1));
    RETURN 'ok';
EXCEPTION WHEN raise_exception THEN
    RETURN SQLERRM;
END;
$$;
CREATE FUNCTION pg_temp.k_act_msg(p_action text, p_data jsonb) RETURNS text LANGUAGE plpgsql AS $$
BEGIN
    PERFORM part_search_basket_act_lxcars(p_action, p_data, (SELECT id FROM employee ORDER BY id LIMIT 1));
    RETURN 'ok';
EXCEPTION WHEN raise_exception THEN
    RETURN SQLERRM;
END;
$$;
CREATE FUNCTION pg_temp.k_alt_of(p_line jsonb, p_source integer) RETURNS jsonb LANGUAGE sql AS $$
    SELECT a FROM jsonb_array_elements(p_line->'alternatives') a WHERE a->>'source_id' = CAST(p_source AS text);
$$;
CREATE FUNCTION pg_temp.k_indexes(p_line jsonb) RETURNS text LANGUAGE sql AS $$
    SELECT string_agg(a->>'index', ',' ORDER BY n) FROM jsonb_array_elements(p_line->'alternatives') WITH ORDINALITY AS x(a, n);
$$;

DO $test$
DECLARE
    x     t%ROWTYPE;
    emp   integer;
    nd    date := part_search_workday_lxcars(CURRENT_DATE, 1);
    sa integer; sb integer; sc integer; sd integer; se integer; sh integer;
    l1 integer; l2 integer; l3 integer; l4 integer;
    v jsonb; row jsonb; sup jsonb; done jsonb;
    po integer; msg text; num text;
BEGIN
    SELECT * INTO x FROM t;
    emp := x.employee_id;

    -- Die Gruppe geht der Reihenfolge voran; der günstigste kommt vor der Reihenfolge; Vorschlag nur bei Bedarf
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('A', 1, 10, 50); sb := pg_temp.k_src('B', 1, 20); sc := pg_temp.k_src('C', 1, 30); sh := pg_temp.k_src('Shop', 2, 10);
    l1 := pg_temp.k_line(sa, 'N1', 1, 20, jsonb_build_array(pg_temp.k_alt(sb, 9), pg_temp.k_alt(sc, 5), pg_temp.k_alt(sh, 1, '[{"days":0,"firm":true}]')));
    l2 := pg_temp.k_line(sb, 'N2', 1, 5);
    l3 := pg_temp.k_line(sh, 'N3', 1, 5);
    v := part_search_basket_overview_lxcars();
    ASSERT (SELECT string_agg(s->>'name', ',' ORDER BY n) FROM jsonb_array_elements(v->'suppliers') WITH ORDINALITY AS y(s, n)) = 'A,B,Shop', 'Shop (Gruppe 2, Reihenfolge 10) steht hinter den Lieferanten (20)';
    ASSERT (v->'suppliers'->0->>'stage') = '1' AND (v->'suppliers'->2->>'stage') = '2', 'Gruppe je Lieferant';
    row := pg_temp.korb_line(v, l1);
    ASSERT pg_temp.k_indexes(row) = '1,0,2', 'Alternativen: günstigster Lieferant vor der Reihenfolge, Shop nach den Lieferanten';
    ASSERT (row->>'suggest') = '1' AND (row->'alternatives'->0->>'stage') = '1' AND (row->'alternatives'->2->>'stage') = '2', 'vorgeschlagen wird der günstigste Lieferant';
    ASSERT (pg_temp.korb_line(v, l2)->>'suggest') IS NULL, 'ohne Problem kein Vorschlag';

    -- Bestand: eine Alternative ohne gedeckte Menge oder ohne Angabe wird nicht vorgeschlagen
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('A', 1, 10, 50); sb := pg_temp.k_src('B', 1, 20); sc := pg_temp.k_src('C', 1, 30); sd := pg_temp.k_src('D', 1, 40);
    l1 := pg_temp.k_line(sa, 'S1', 2, 10, jsonb_build_array(pg_temp.k_alt(sb, 4, '[{"days":0,"qty":1}]'), pg_temp.k_alt(sc, 3, '[]')));
    row := pg_temp.korb_line(part_search_basket_overview_lxcars(), l1);
    ASSERT (row->>'suggest') IS NULL, 'ohne gedeckten Bestand kein Vorschlag';
    ASSERT (row->'alternatives'->0->>'in_stock') = 'false' AND (row->'alternatives'->1->>'in_stock') = 'false'
       AND (row->'alternatives'->0->>'on_time') = 'false' AND (row->'alternatives'->0->>'arrival') IS NULL, 'in_stock und on_time fehlen ohne Bestand und ohne Angabe';
    UPDATE part_search_basket_lxcars SET alternatives = alternatives || jsonb_build_array(pg_temp.k_alt(sd, 8, '[{"days":0,"qty":5}]')) WHERE id = l1;
    row := pg_temp.korb_line(part_search_basket_overview_lxcars(), l1);
    ASSERT (row->>'suggest') = '2' AND (row->'alternatives'->0->>'index') = '2' AND (row->'alternatives'->0->>'in_stock') = 'true', 'mit gedecktem Bestand wird sie vorgeschlagen, auch wenn sie teurer ist';

    -- Menge nicht gedeckt: short, ohne Ankunft; wie eine verspätete Zeile
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('A', 1, 10); sb := pg_temp.k_src('B', 1, 20);
    l1 := pg_temp.k_line(sa, 'K1', 4, 5, jsonb_build_array(pg_temp.k_alt(sb, 6, '[{"days":0,"qty":10}]')), '[{"days":0,"qty":2}]');
    l2 := pg_temp.k_line(sa, 'K2', 1, 5, '[]', '[]');
    v := part_search_basket_overview_lxcars();
    row := pg_temp.korb_line(v, l1);
    ASSERT (row->>'short') = 'true' AND CAST(row->>'stock' AS numeric) = 2 AND (row->>'arrival') IS NULL AND (row->>'late') = 'false', 'Menge nicht gedeckt: short, bekannte Menge 2, keine Ankunft';
    ASSERT (row->>'suggest') = '0', 'short wird wie „zu spät“ behandelt: Ausweichen vorgeschlagen';
    ASSERT (pg_temp.korb_line(v, l2)->>'short') = 'false' AND (pg_temp.korb_line(v, l2)->>'stock') IS NULL, 'ohne Staffeln: Menge unbekannt, nicht short';
    ASSERT (pg_temp.korb_supplier(v, sa)->>'short') = '1' AND (pg_temp.korb_supplier(v, sa)->>'stage') = '1', 'Lieferant zählt die Zeilen mit zu wenig Bestand';
    UPDATE part_search_basket_lxcars SET alternatives = jsonb_build_array(pg_temp.k_alt(sb, 6, '[{"days":0,"qty":3}]')) WHERE id = l1;
    ASSERT (pg_temp.korb_line(part_search_basket_overview_lxcars(), l1)->>'suggest') IS NULL, 'auch die Alternative deckt die Menge nicht: kein Vorschlag';

    -- Zu spät: die rechtzeitige Alternative darf nicht unter ihrem Mindestbestellwert bleiben
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('A', 1, 10, NULL, 40); sb := pg_temp.k_src('B', 1, 20, 100);
    l1 := pg_temp.k_line(sa, 'L1', 1, 10, jsonb_build_array(pg_temp.k_alt(sb, 10)), '[{"days":0}]', nd);
    v := part_search_basket_overview_lxcars();
    row := pg_temp.korb_line(v, l1);
    ASSERT (row->>'late') = 'true' AND (row->'alternatives'->0->>'on_time') = 'true' AND (row->'alternatives'->0->>'reaches') = 'false', 'zu spät, Alternative rechtzeitig, aber unter ihrem Mindestbestellwert';
    ASSERT (row->>'suggest') IS NULL, 'zu spät und Ziel unter dem Mindestbestellwert: kein Vorschlag';
    l2 := pg_temp.k_line(sb, 'L2', 1, 95);
    row := pg_temp.korb_line(part_search_basket_overview_lxcars(), l1);
    ASSERT (row->'alternatives'->0->>'reaches') = 'true' AND (row->>'suggest') = '0', 'erreicht der Korb dort den Mindestbestellwert, wird vorgeschlagen';

    -- Der ganze Korb unter dem Mindestbestellwert zieht gemeinsam um
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('A', 1, 10, 50); sb := pg_temp.k_src('B', 1, 20, 15); sc := pg_temp.k_src('C', 1, 30, 100);
    sd := pg_temp.k_src('D', 1, 40); se := pg_temp.k_src('E', 1, 50);
    l1 := pg_temp.k_line(sa, 'M1', 1, 10, jsonb_build_array(pg_temp.k_alt(sb, 10), pg_temp.k_alt(sc, 8), pg_temp.k_alt(sd, 12), pg_temp.k_alt(se, 3)));
    l2 := pg_temp.k_line(sa, 'M2', 1, 10, jsonb_build_array(pg_temp.k_alt(sb, 10), pg_temp.k_alt(sd, 12)));
    l3 := pg_temp.k_line(sa, 'M3', 1, 10);
    v := part_search_basket_overview_lxcars();
    sup := pg_temp.korb_supplier(v, sa);
    ASSERT (sup->'move_all'->>'source_id') = CAST(sb AS text) AND (sup->'move_all'->>'count') = '2' AND (sup->'move_all'->>'of') = '3'
       AND CAST(sup->'move_all'->>'total' AS numeric) = 20 AND CAST(sup->'move_all'->>'basket_total' AS numeric) = 20 AND CAST(sup->'move_all'->>'min_order' AS numeric) = 15
       AND (sup->'move_all'->>'supplier') = 'B', 'zwei kleine Zeilen erreichen gemeinsam den Mindestbestellwert bei B';
    ASSERT (pg_temp.korb_line(v, l1)->>'suggest') = '0' AND (pg_temp.korb_line(v, l2)->>'suggest') = '0' AND (pg_temp.korb_line(v, l3)->>'suggest') IS NULL, 'Vorschlag: beide Zeilen zu B';
    ASSERT (pg_temp.k_alt_of(pg_temp.korb_line(v, l2), sb)->>'reaches') = 'true', 'reaches ist mit dem gemeinsamen Umzug gerechnet';
    ASSERT (pg_temp.k_alt_of(pg_temp.korb_line(v, l1), sd)->>'reaches') = 'true' AND (pg_temp.k_alt_of(pg_temp.korb_line(v, l1), sc)->>'reaches') = 'false', 'andere Alternativen: Einzelbetrachtung (C mit Mindestbestellwert 100 nicht)';
    ASSERT (pg_temp.korb_supplier(v, sa)->'lines'->0->>'id') IS NOT NULL AND pg_temp.korb_supplier(v, sb) IS NULL, 'B hat noch keinen Korb';
    -- B erreicht den Mindestbestellwert nicht: D (kein Mindestbestellwert, gleich viele Zeilen) bekommt den Korb
    UPDATE part_search_sources_lxcars SET min_order = 25 WHERE id = sb;
    sup := pg_temp.korb_supplier(part_search_basket_overview_lxcars(), sa);
    ASSERT (sup->'move_all'->>'source_id') = CAST(sd AS text) AND CAST(sup->'move_all'->>'total' AS numeric) = 24, 'erreicht B den Mindestbestellwert nicht, kommt D in Frage';
    -- bei gleich vielen Zeilen gewinnt die kleinere Summe vor der Reihenfolge: D (40) kostet 12 + 9 gegen B (20) 10 + 13
    UPDATE part_search_sources_lxcars SET min_order = 15 WHERE id = sb;
    UPDATE part_search_basket_lxcars SET alternatives = jsonb_build_array(pg_temp.k_alt(sb, 13), pg_temp.k_alt(sd, 9)) WHERE id = l2;
    sup := pg_temp.korb_supplier(part_search_basket_overview_lxcars(), sa);
    ASSERT (sup->'move_all'->>'source_id') = CAST(sd AS text) AND CAST(sup->'move_all'->>'total' AS numeric) = 21, 'bei gleich vielen Zeilen gewinnt die kleinere Summe';
    UPDATE part_search_basket_lxcars SET alternatives = jsonb_build_array(pg_temp.k_alt(sb, 10), pg_temp.k_alt(sd, 12)) WHERE id = l2;
    -- eine Aktion, eine Transaktion: beide Zeilen und die Zeile ohne Vorschlag
    done := part_search_basket_act_lxcars('move_suggested', jsonb_build_object('ids', jsonb_build_array(l1, l2, l3)), emp);
    ASSERT (done->'result'->>'moved') = '2', 'zwei Zeilen umgestellt';
    v := done->'basket';
    ASSERT jsonb_array_length(pg_temp.korb_supplier(v, sb)->'lines') = 2 AND CAST(pg_temp.korb_supplier(v, sb)->>'total' AS numeric) = 20, 'Korb von B: beide Zeilen, 20 €';
    ASSERT jsonb_array_length(pg_temp.korb_supplier(v, sa)->'lines') = 1 AND (pg_temp.korb_line(v, l3)->>'id') IS NOT NULL AND (pg_temp.korb_supplier(v, sa)->'move_all') = 'null'::jsonb, 'die Zeile ohne Vorschlag bleibt, kein Ziel mehr';
    done := part_search_basket_act_lxcars('move_suggested', jsonb_build_object('ids', jsonb_build_array(l3, 0)), emp);
    ASSERT (done->'result'->>'moved') = '0', 'ohne Vorschlag wird nichts umgestellt';

    -- Eine von Hand gelöschte Bestellung gibt die Zeile frei: ändern, entfernen, umstellen und ersetzen gehen wieder
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('V1', 1, 10, NULL, 0, x.vendors[1]); sb := pg_temp.k_src('V2', 1, 20, NULL, 0, x.vendors[2]);
    l1 := pg_temp.k_line(sa, 'O1', 1, 5, '[]', '[{"days":0}]', NULL, x.items[1], x.parts[1]);
    done := part_search_basket_order_lxcars(ARRAY[l1], emp);
    DELETE FROM oe WHERE id = CAST(done->>'id' AS integer);
    ASSERT (SELECT status = 'ordered' FROM oe_parts_requests_lxcars WHERE orderitem_id = x.items[1]), 'vor dem Aufräumen steht die Position noch als bestellt';
    PERFORM part_search_basket_act_lxcars('update', jsonb_build_object('id', l1, 'needed_date', nd), emp);
    ASSERT (SELECT ordered_at IS NULL AND order_oe_id IS NULL AND ordered_by IS NULL AND arrival IS NULL AND needed_date = nd FROM part_search_basket_lxcars WHERE id = l1), 'verwaiste Zeile ist änderbar und zurückgesetzt';
    ASSERT (SELECT status = 'pending' AND ordered_by IS NULL AND vendor_id IS NULL AND ordered_at IS NULL FROM oe_parts_requests_lxcars WHERE orderitem_id = x.items[1]), 'Anfrage an der Position wieder „zu bestellen“';
    done := part_search_basket_order_lxcars(ARRAY[l1], emp);
    DELETE FROM oe WHERE id = CAST(done->>'id' AS integer);
    PERFORM part_search_basket_act_lxcars('delete', jsonb_build_object('id', l1), emp);
    ASSERT NOT EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l1), 'verwaiste Zeile lässt sich entfernen';
    l2 := pg_temp.k_line(sa, 'O2', 1, 5, jsonb_build_array(pg_temp.k_alt(sb, 4)), '[{"days":0}]', NULL, NULL, x.parts[2]);
    done := part_search_basket_order_lxcars(ARRAY[l2], emp);
    DELETE FROM oe WHERE id = CAST(done->>'id' AS integer);
    PERFORM part_search_basket_act_lxcars('move', jsonb_build_object('id', l2, 'index', 0), emp);
    ASSERT (SELECT source_id = sb AND ordered_at IS NULL FROM part_search_basket_lxcars WHERE id = l2), 'verwaiste Zeile lässt sich umstellen';
    l3 := pg_temp.k_line(sa, 'O3', 1, 5, '[]', '[{"days":0}]', NULL, x.items[1], x.parts[1]);
    done := part_search_basket_order_lxcars(ARRAY[l3], emp);
    DELETE FROM oe WHERE id = CAST(done->>'id' AS integer);
    l4 := pg_temp.k_line(sa, 'O4', 1, 5, '[]', '[{"days":0}]', NULL, x.items[1], x.parts[1]);
    ASSERT (SELECT count(*) FROM part_search_basket_lxcars WHERE orderitem_id = x.items[1]) = 1 AND NOT EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l3), 'erneute Übernahme ersetzt auch die verwaiste Zeile';

    -- Zurücknehmen löscht nur eine unveränderte Bestellung
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('V1', 1, 10, NULL, 0, x.vendors[1]);
    l1 := pg_temp.k_line(sa, 'R1', 2, 5, '[]', '[{"days":0}]', NULL, NULL, x.parts[1]);
    l2 := pg_temp.k_line(sa, 'R2', 1, 7, '[]', '[{"days":0}]', NULL, NULL, x.parts[2]);
    num := (SELECT ponumber FROM defaults);
    done := part_search_basket_order_lxcars(ARRAY[l1, l2], emp);
    po := CAST(done->>'id' AS integer);
    ASSERT (SELECT ponumber FROM defaults) = CAST(CAST(num AS integer) + 1 AS text), 'Bestellnummer vergeben';
    INSERT INTO orderitems (trans_id, parts_id, position, description, qty, sellprice, discount, unit)
    SELECT po, p.id, 3, 'von Hand', 1, 1, 0, p.unit FROM parts p WHERE p.id = x.parts[1];
    msg := pg_temp.k_revert_msg(l1);
    ASSERT msg LIKE 'Die Bestellung % wurde inzwischen bearbeitet oder gedruckt. Bitte im Beleg ändern oder dort löschen.', msg;
    ASSERT EXISTS (SELECT 1 FROM oe WHERE id = po) AND (SELECT ponumber FROM defaults) = CAST(CAST(num AS integer) + 1 AS text), 'ergänzte Bestellung bleibt, Nummernkreis bleibt';
    DELETE FROM orderitems WHERE trans_id = po AND description = 'von Hand';
    UPDATE oe SET printed = TRUE WHERE id = po;
    ASSERT pg_temp.k_revert_msg(l1) LIKE '%bearbeitet oder gedruckt%' AND EXISTS (SELECT 1 FROM oe WHERE id = po), 'gedruckte Bestellung bleibt';
    UPDATE oe SET printed = FALSE, intnotes = 'wichtig' WHERE id = po;
    ASSERT pg_temp.k_revert_msg(l1) LIKE '%bearbeitet oder gedruckt%' AND EXISTS (SELECT 1 FROM oe WHERE id = po), 'Bestellung mit Notiz bleibt';
    UPDATE oe SET intnotes = NULL, shipvia = 'DHL' WHERE id = po;
    ASSERT pg_temp.k_revert_msg(l1) LIKE '%bearbeitet oder gedruckt%', 'Versandart gesetzt';
    UPDATE oe SET shipvia = NULL WHERE id = po;
    UPDATE orderitems SET qty = qty + 1 WHERE trans_id = po AND parts_id = x.parts[1];
    ASSERT pg_temp.k_revert_msg(l1) LIKE '%bearbeitet oder gedruckt%', 'Menge geändert';
    UPDATE orderitems SET qty = qty - 1, sellprice = 6 WHERE trans_id = po AND parts_id = x.parts[1];
    ASSERT pg_temp.k_revert_msg(l1) LIKE '%bearbeitet oder gedruckt%', 'Preis geändert';
    UPDATE orderitems SET sellprice = 5, discount = 0.1 WHERE trans_id = po AND parts_id = x.parts[1];
    ASSERT pg_temp.k_revert_msg(l1) LIKE '%bearbeitet oder gedruckt%', 'Rabatt eingetragen';
    UPDATE orderitems SET discount = 0 WHERE trans_id = po AND parts_id = x.parts[1];
    UPDATE orderitems SET description = description || ' (geändert)', longdescription = 'Text' WHERE trans_id = po;
    UPDATE oe SET reqdate = CURRENT_DATE + 99 WHERE id = po;
    ASSERT (SELECT count(*) FROM part_search_basket_lxcars WHERE order_oe_id = po) = 2, 'Beschreibung und Termine werden nicht verglichen (bleiben ungeprüft)';
    DELETE FROM orderitems WHERE trans_id = po AND parts_id = x.parts[2];
    ASSERT pg_temp.k_revert_msg(l1) LIKE '%bearbeitet oder gedruckt%', 'Position fehlt';
    ASSERT (SELECT count(*) FROM part_search_basket_lxcars WHERE order_oe_id = po) = 2, 'bei Abbruch bleiben die Zeilen bestellt';
    INSERT INTO orderitems (trans_id, parts_id, position, description, qty, sellprice, discount, unit)
    SELECT po, p.id, 2, p.description, 1, 7, 0, p.unit FROM parts p WHERE p.id = x.parts[2];
    msg := pg_temp.k_revert_msg(l1);
    ASSERT msg = 'ok' AND NOT EXISTS (SELECT 1 FROM oe WHERE id = po), 'unverändert (wieder wie bestellt): zurückgenommen: ' || msg;
    ASSERT (SELECT ponumber FROM defaults) = num, 'Nummernkreis nur in diesem Fall zurückgestellt';

    -- Menge 0 wird abgewiesen, ein fehlender Preis nicht
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('V1', 1, 10, NULL, 0, x.vendors[1]);
    l1 := pg_temp.k_line(sa, 'Q1', 1, 5, '[]', '[{"days":0}]', NULL, x.items[1], x.parts[1]);
    UPDATE orderitems SET qty = 0 WHERE id = x.items[1];
    msg := pg_temp.k_order_msg(ARRAY[l1]);
    ASSERT msg = 'Bei Q1 ist die Menge 0 – bitte die Position im Auftrag prüfen oder die Zeile entfernen.', msg;
    ASSERT (SELECT ordered_at IS NULL FROM part_search_basket_lxcars WHERE id = l1), 'nichts bestellt';
    UPDATE orderitems SET qty = 2 WHERE id = x.items[1];
    l2 := pg_temp.k_line(sa, 'Q2', 1, NULL, '[]', '[{"days":0}]', NULL, NULL, x.parts[2]);
    ASSERT pg_temp.korb_line(part_search_basket_overview_lxcars(), l2)->>'price' IS NULL, 'ohne Preis: price ist leer (die Oberfläche kennzeichnet es)';
    done := part_search_basket_order_lxcars(ARRAY[l2], emp);
    ASSERT (SELECT sellprice = 0 AND qty = 1 FROM orderitems WHERE trans_id = CAST(done->>'id' AS integer)), 'ohne Preis lässt sich bestellen (Preis 0 im Beleg)';

    -- Quelle mit Vorlage: keine Portal-Adresse; Quelle ohne Vorlage behält sie
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('API', 1, 10, NULL, 0, x.vendors[1], 'intercars_api'); sb := pg_temp.k_src('Portal', 1, 20, NULL, 0, x.vendors[2]);
    sh := pg_temp.k_src('Vorlagenshop', 2, 10, NULL, 0, NULL, 'ebay');
    l1 := pg_temp.k_line(sa, 'P1', 1, 5, '[]', '[{"days":0}]', NULL, NULL, x.parts[1]);
    l2 := pg_temp.k_line(sb, 'P2', 1, 5, '[]', '[{"days":0}]', NULL, NULL, x.parts[2]);
    l3 := pg_temp.k_line(sh, 'P3', 1, 5);
    v := part_search_basket_overview_lxcars();
    ASSERT (pg_temp.korb_supplier(v, sa)->>'url') IS NULL AND (pg_temp.korb_supplier(v, sb)->>'url') = 'https://portal.invalid' AND (pg_temp.korb_supplier(v, sh)->>'url') IS NULL, 'Adresse nur ohne Vorlage';
    PERFORM part_search_basket_order_lxcars(ARRAY[l1], emp);
    PERFORM part_search_basket_order_lxcars(ARRAY[l3], emp);
    v := part_search_basket_overview_lxcars();
    ASSERT jsonb_array_length(v->'ordered') = 2 AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v->'ordered') o WHERE (o->>'url') IS NOT NULL), 'auch bei den Bestellungen keine Adresse der Schnittstelle';
    -- Zwei Körbe zeigen gegenseitig aufeinander: nur der Umzug in den vorderen Lieferanten bleibt, nichts wird getauscht
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('G', 1, 10, 50); sb := pg_temp.k_src('T', 1, 20, 50);
    l1 := pg_temp.k_line(sa, 'G1', 1, 30, jsonb_build_array(pg_temp.k_alt(sb, 30)));
    l2 := pg_temp.k_line(sb, 'T1', 1, 30, jsonb_build_array(pg_temp.k_alt(sa, 30)));
    v := part_search_basket_overview_lxcars();
    ASSERT (pg_temp.korb_supplier(v, sa)->'move_all') = 'null'::jsonb, 'G (vorn) zieht nicht zu T';
    ASSERT (pg_temp.korb_supplier(v, sb)->'move_all'->>'source_id') = CAST(sa AS text) AND (pg_temp.korb_supplier(v, sb)->'move_all'->>'count') = '1'
       AND CAST(pg_temp.korb_supplier(v, sb)->'move_all'->>'basket_total' AS numeric) = 60, 'T zieht zu G: immer zuerst beim vorderen Lieferanten';
    ASSERT (pg_temp.korb_line(v, l1)->>'suggest') IS NULL AND (pg_temp.korb_line(v, l2)->>'suggest') = '0', 'G behält keinen Vorschlag in den Kreis, T zieht um';
    done := part_search_basket_act_lxcars('move_suggested', jsonb_build_object('ids', jsonb_build_array(l1, l2)), emp);
    v := done->'basket';
    ASSERT (done->'result'->>'moved') = '1' AND pg_temp.korb_supplier(v, sb) IS NULL AND jsonb_array_length(pg_temp.korb_supplier(v, sa)->'lines') = 2
       AND CAST(pg_temp.korb_supplier(v, sa)->>'total' AS numeric) = 60, 'eine Zeile zieht um, G hat beide und erreicht den Mindestbestellwert';
    ASSERT (SELECT source_id = sa FROM part_search_basket_lxcars WHERE id = l1) AND (SELECT source_id = sa FROM part_search_basket_lxcars WHERE id = l2), 'beide Zeilen liegen bei G';
    -- die Reihenfolge der Lieferanten entscheidet, nicht die Reihenfolge der Anlage
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('T', 1, 20, 50); sb := pg_temp.k_src('G', 1, 10, 50);
    l1 := pg_temp.k_line(sa, 'T1', 1, 30, jsonb_build_array(pg_temp.k_alt(sb, 30)));
    l2 := pg_temp.k_line(sb, 'G1', 1, 30, jsonb_build_array(pg_temp.k_alt(sa, 30)));
    v := part_search_basket_overview_lxcars();
    ASSERT (pg_temp.korb_supplier(v, sa)->'move_all'->>'source_id') = CAST(sb AS text) AND (pg_temp.korb_supplier(v, sb)->'move_all') = 'null'::jsonb, 'maßgeblich ist die Priorität, nicht die Nummer der Quelle';
    -- Gruppe vor Priorität: ein Lieferant (Gruppe 1) steht vor dem Shop, auch mit schlechterer Priorität
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('Shop', 2, 1, 50); sb := pg_temp.k_src('Lief', 1, 99, 50);
    l1 := pg_temp.k_line(sa, 'S1', 1, 30, jsonb_build_array(pg_temp.k_alt(sb, 30)));
    l2 := pg_temp.k_line(sb, 'L1', 1, 30, jsonb_build_array(pg_temp.k_alt(sa, 30)));
    v := part_search_basket_overview_lxcars();
    ASSERT (pg_temp.korb_supplier(v, sa)->'move_all'->>'source_id') = CAST(sb AS text) AND (pg_temp.korb_supplier(v, sb)->'move_all') = 'null'::jsonb, 'der Lieferant (Gruppe 1) geht dem Shop vor';

    -- Kette A → B → C: die Vorschläge werden vor jedem Lieferanten neu bestimmt, jede Zeile zieht höchstens einmal um
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('A', 1, 10, 100); sb := pg_temp.k_src('B', 1, 20, 50); sc := pg_temp.k_src('C', 1, 30);
    l1 := pg_temp.k_line(sa, 'KA', 1, 30, jsonb_build_array(pg_temp.k_alt(sb, 30)));
    l2 := pg_temp.k_line(sb, 'KB', 1, 30, jsonb_build_array(pg_temp.k_alt(sc, 30)));
    v := part_search_basket_overview_lxcars();
    ASSERT (pg_temp.korb_supplier(v, sa)->'move_all'->>'source_id') = CAST(sb AS text) AND (pg_temp.korb_supplier(v, sb)->'move_all'->>'source_id') = CAST(sc AS text), 'Kette: beide Körbe zeigen weiter';
    done := part_search_basket_act_lxcars('move_suggested', jsonb_build_object('ids', jsonb_build_array(l2, l1)), emp);
    v := done->'basket';
    ASSERT (done->'result'->>'moved') = '1' AND (SELECT source_id = sb FROM part_search_basket_lxcars WHERE id = l1) AND (SELECT source_id = sb FROM part_search_basket_lxcars WHERE id = l2),
           'A zieht zu B; B erreicht damit den Mindestbestellwert und bleibt, nichts läuft weiter nach C';
    ASSERT pg_temp.korb_supplier(v, sa) IS NULL AND CAST(pg_temp.korb_supplier(v, sb)->>'total' AS numeric) = 60 AND pg_temp.korb_supplier(v, sc) IS NULL, 'Korb von B: 60 €, A und C leer';
    -- ein Aufruf mit Zeilen aus mehreren Körben, jede Zeile höchstens einmal
    done := part_search_basket_act_lxcars('move_suggested', jsonb_build_object('ids', jsonb_build_array(l1, l2, l1)), emp);
    ASSERT (done->'result'->>'moved') = '0', 'ohne Vorschlag und doppelt genannt: nichts';
    -- zwei getrennte Paare in einem Aufruf
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('P1', 1, 10, 50); sb := pg_temp.k_src('P2', 1, 20, 50); sc := pg_temp.k_src('P3', 1, 30, 50); sd := pg_temp.k_src('P4', 1, 40, 50);
    l1 := pg_temp.k_line(sa, 'Z1', 1, 30, jsonb_build_array(pg_temp.k_alt(sb, 30)));
    l2 := pg_temp.k_line(sb, 'Z2', 1, 30, jsonb_build_array(pg_temp.k_alt(sa, 30)));
    l3 := pg_temp.k_line(sc, 'Z3', 1, 30, jsonb_build_array(pg_temp.k_alt(sd, 30)));
    l4 := pg_temp.k_line(sd, 'Z4', 1, 30, jsonb_build_array(pg_temp.k_alt(sc, 30)));
    done := part_search_basket_act_lxcars('move_suggested', jsonb_build_object('ids', jsonb_build_array(l4, l3, l2, l1)), emp);
    v := done->'basket';
    ASSERT (done->'result'->>'moved') = '2' AND jsonb_array_length(pg_temp.korb_supplier(v, sa)->'lines') = 2 AND jsonb_array_length(pg_temp.korb_supplier(v, sc)->'lines') = 2
       AND pg_temp.korb_supplier(v, sb) IS NULL AND pg_temp.korb_supplier(v, sd) IS NULL, 'zwei Paare: je eine Zeile zieht zum vorderen Lieferanten';

    -- Grenzen: Menge höchstens 99999, Preis höchstens 9999999,99
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('V1', 1, 10, NULL, 0, x.vendors[1]);
    msg := pg_temp.k_act_msg('add', jsonb_build_object('source_id', sa, 'number', 'G1', 'qty', 100000, 'price', 1));
    ASSERT msg = 'Die Menge ist zu groß: höchstens 99999 sind möglich.', msg;
    msg := pg_temp.k_act_msg('add', jsonb_build_object('source_id', sa, 'number', 'G1', 'qty', 1, 'price', 10000000));
    ASSERT msg = 'Der Preis ist zu groß: höchstens 9.999.999,99 sind möglich.', msg;
    msg := pg_temp.k_act_msg('add', jsonb_build_object('source_id', sa, 'number', 'G1', 'qty', 12345678901234, 'price', 1));
    ASSERT msg LIKE 'Die Menge ist zu groß%', 'sehr große Menge: ' || msg;
    msg := pg_temp.k_act_msg('add', jsonb_build_object('source_id', sa, 'number', 'G1', 'qty', 1, 'price', 99999999999.5));
    ASSERT msg LIKE 'Der Preis ist zu groß%', 'sehr großer Preis: ' || msg;
    ASSERT (SELECT count(*) FROM part_search_basket_lxcars) = 0, 'abgewiesene Zeilen liegen nicht im Korb';
    l1 := pg_temp.k_line(sa, 'G2', 99999, 9999999.99);
    ASSERT (SELECT qty = 99999 AND price = 9999999.99 FROM part_search_basket_lxcars WHERE id = l1), 'genau die Grenze geht';
    v := part_search_basket_overview_lxcars();
    ASSERT CAST(pg_temp.korb_line(v, l1)->>'total' AS numeric) = ROUND(99999 * 9999999.99, 2), 'Summe rechnet';
    msg := pg_temp.k_order_msg(ARRAY[l1]);
    ASSERT msg = 'Die Summe dieser Bestellung ist zu groß: höchstens 1.000.000.000 EUR sind möglich.', msg;
    msg := pg_temp.k_act_msg('update', jsonb_build_object('id', l1, 'qty', 100000));
    ASSERT msg = 'Die Menge ist zu groß: höchstens 99999 sind möglich.', msg;
    msg := pg_temp.k_act_msg('update', jsonb_build_object('id', l1, 'qty', 5));
    ASSERT msg = 'ok' AND (SELECT qty = 5 FROM part_search_basket_lxcars WHERE id = l1), 'Menge ändern geht';
    -- die Menge kommt aus der Auftragsposition
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('V1', 1, 10, NULL, 0, x.vendors[1]);
    l1 := pg_temp.k_line(sa, 'Q9', 1, 5, '[]', '[{"days":0}]', NULL, x.items[1], x.parts[1]);
    UPDATE orderitems SET qty = 100000 WHERE id = x.items[1];
    msg := pg_temp.k_order_msg(ARRAY[l1]);
    ASSERT msg = 'Bei Q9 ist die Menge zu groß: höchstens 99999 sind möglich. Bitte die Position im Auftrag prüfen.', msg;
    ASSERT (SELECT ordered_at IS NULL FROM part_search_basket_lxcars WHERE id = l1), 'nichts bestellt';
    UPDATE orderitems SET qty = 2 WHERE id = x.items[1];
    msg := pg_temp.k_order_msg(ARRAY[l1]);
    ASSERT msg = 'ok', 'mit passender Menge geht es: ' || msg;

    -- Ein unmögliches Datum in einer Staffel (direkt in der Tabelle) bricht die Übersicht nicht ab
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('V1', 1, 10, NULL, 0, x.vendors[1]); sb := pg_temp.k_src('V2', 1, 20);
    l1 := pg_temp.k_line(sa, 'D1', 1, 5, jsonb_build_array(pg_temp.k_alt(sb, 4, '[{"date":"2026-02-30"}]')), '[{"date":"2026-02-30","days":1}]');
    UPDATE part_search_basket_lxcars SET tiers = '[{"date":"2026-02-30","days":1}]', alternatives = jsonb_build_array(pg_temp.k_alt(sb, 4, '[{"date":"2026-13-01"}]')) WHERE id = l1;
    v := part_search_basket_overview_lxcars();
    row := pg_temp.korb_line(v, l1);
    ASSERT (row->>'arrival') = CAST(part_search_arrival_lxcars('{"days":1}', 0, NULL) AS text), 'Staffel mit unmöglichem Datum zählt ohne Datum';
    ASSERT (pg_temp.k_alt_of(row, sb)->>'arrival') IS NULL, 'Alternative mit unmöglichem Datum und ohne Tage: Ankunft unbekannt';
    msg := pg_temp.k_act_msg('add', jsonb_build_object('source_id', sa, 'number', 'D2', 'qty', 1, 'price', 1, 'needed_date', '2026-02-30'));
    ASSERT msg = 'ok' AND (SELECT needed_date IS NULL FROM part_search_basket_lxcars WHERE number = 'D2'), 'unmögliches „gebraucht bis“ wird nicht übernommen';
    RAISE NOTICE 'ok    Reihenfolge, Bestand, Mindestbestellwert des Korbs, Verwaiste, Bearbeitete';
END
$test$;

-- ═══ Dritte Korrekturrunde: Umstellen wiederholungssicher, Mengen und Datum, Adressen ═══
-- (die Fälle mit zwei gleichzeitigen Sitzungen stehen in korb.php)
DO $test$
DECLARE
    x     t%ROWTYPE;
    sa integer; sb integer; sc integer; sh integer;
    l1 integer; l2 integer; l3 integer;
    v jsonb; r jsonb; msg text; alts jsonb;
BEGIN
    SELECT * INTO x FROM t;

    -- K-2: move mit from_number/from_source_id ist wiederholungssicher
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('A', 1, 10, 50); sb := pg_temp.k_src('B', 1, 20);
    l1 := pg_temp.k_line(sa, 'M1', 1, 20, jsonb_build_array(jsonb_set(pg_temp.k_alt(sb, 9), '{number}', '"M1b"')));
    r := part_search_basket_act_lxcars('move', jsonb_build_object('id', l1, 'index', 0, 'from_number', 'M1', 'from_source_id', sa), x.employee_id);
    ASSERT (r->'result'->>'moved') = 'true' AND (r->'result'->>'id') = CAST(l1 AS text), 'move mit passendem from: umgestellt, moved true: ' || (r->'result')::text;
    ASSERT (SELECT source_id = sb AND number = 'M1b' FROM part_search_basket_lxcars WHERE id = l1), 'Zeile liegt bei B';
    r := part_search_basket_act_lxcars('move', jsonb_build_object('id', l1, 'index', 0, 'from_number', 'M1', 'from_source_id', sa), x.employee_id);
    ASSERT (r->'result'->>'moved') = 'false' AND (r->'result'->>'id') = CAST(l1 AS text), 'derselbe Aufruf noch einmal: nichts, moved false: ' || (r->'result')::text;
    ASSERT (SELECT source_id = sb AND number = 'M1b' FROM part_search_basket_lxcars WHERE id = l1), 'zweiter Aufruf stellt nicht zurück auf A';
    r := part_search_basket_act_lxcars('move', jsonb_build_object('id', l1, 'index', 0, 'from_number', 'M1b', 'from_source_id', sa), x.employee_id);
    ASSERT (r->'result'->>'moved') = 'false' AND (SELECT source_id = sb FROM part_search_basket_lxcars WHERE id = l1), 'richtige Nummer, falsche Quelle: nichts';
    r := part_search_basket_act_lxcars('move', jsonb_build_object('id', l1, 'index', 0, 'from_number', 'M1', 'from_source_id', sb), x.employee_id);
    ASSERT (r->'result'->>'moved') = 'false' AND (SELECT source_id = sb AND number = 'M1b' FROM part_search_basket_lxcars WHERE id = l1), 'falsche Nummer, richtige Quelle: nichts';
    r := part_search_basket_act_lxcars('move', jsonb_build_object('id', l1, 'index', 0, 'from_number', 'M1b'), x.employee_id);
    ASSERT (r->'result'->>'moved') = 'false', 'from_number ohne from_source_id heisst Quelle null: die Zeile liegt bei B, also nichts';
    r := part_search_basket_act_lxcars('move', jsonb_build_object('id', 99999999, 'index', 0, 'from_number', 'X', 'from_source_id', NULL), x.employee_id);
    ASSERT (r->'result'->>'moved') = 'false', 'fehlende Zeile mit from_number: nichts, keine Ausnahme';
    -- ohne den Schlüssel from_number: wie früher (die ältere Oberfläche), jetzt mit moved true
    r := part_search_basket_act_lxcars('move', jsonb_build_object('id', l1, 'index', 0), x.employee_id);
    ASSERT (r->'result'->>'moved') = 'true' AND (SELECT source_id = sa AND number = 'M1' FROM part_search_basket_lxcars WHERE id = l1), 'ohne from_number: stellt um (zurück zu A), moved true';
    -- Zeile ohne Quelle (Anbieter ohne eingerichtete Quelle): from_source_id null passt
    l2 := part_search_basket_add_lxcars(jsonb_build_object('supplier', 'Ohne Quelle', 'number', 'M2', 'qty', 1, 'price', 5,
                'alternatives', jsonb_build_array(pg_temp.k_alt(sb, 4))), x.employee_id);
    r := part_search_basket_act_lxcars('move', jsonb_build_object('id', l2, 'index', 0, 'from_number', 'M2', 'from_source_id', NULL), x.employee_id);
    ASSERT (r->'result'->>'moved') = 'true' AND (SELECT source_id = sb FROM part_search_basket_lxcars WHERE id = l2), 'Zeile ohne Quelle: from_source_id null passt';

    -- K-2: move_suggested mit from_source_id
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('A', 1, 10, 50); sb := pg_temp.k_src('B', 1, 20);
    l1 := pg_temp.k_line(sa, 'S1', 1, 20, jsonb_build_array(pg_temp.k_alt(sb, 9)));
    l2 := pg_temp.k_line(sa, 'S2', 1, 20, jsonb_build_array(pg_temp.k_alt(sb, 9)));
    r := part_search_basket_act_lxcars('move_suggested', jsonb_build_object('ids', jsonb_build_array(l1, l2), 'from_source_id', sb), x.employee_id);
    ASSERT (r->'result'->>'moved') = '0', 'from_source_id passt nicht (Zeilen liegen bei A): nichts umgestellt: ' || (r->'result')::text;
    r := part_search_basket_act_lxcars('move_suggested', jsonb_build_object('ids', jsonb_build_array(l1, l2), 'from_source_id', NULL), x.employee_id);
    ASSERT (r->'result'->>'moved') = '0', 'from_source_id null: Zeilen mit Quelle zählen nicht';
    r := part_search_basket_act_lxcars('move_suggested', jsonb_build_object('ids', jsonb_build_array(l1, l2), 'from_source_id', sa), x.employee_id);
    ASSERT (r->'result'->>'moved') = '2' AND (SELECT count(*) FROM part_search_basket_lxcars WHERE source_id = sb) = 2, 'from_source_id passt: beide ziehen um';
    r := part_search_basket_act_lxcars('move_suggested', jsonb_build_object('ids', jsonb_build_array(l1, l2), 'from_source_id', sa), x.employee_id);
    ASSERT (r->'result'->>'moved') = '0' AND (SELECT count(*) FROM part_search_basket_lxcars WHERE source_id = sb) = 2, 'derselbe Aufruf noch einmal: moved 0, die Zeilen bleiben bei B';
    -- ohne den Schlüssel: keine Einschränkung (ältere Oberfläche); die Zeilen liegen bei B, B hat den Rückweg als Alternative, aber keinen Bedarf
    r := part_search_basket_act_lxcars('move_suggested', jsonb_build_object('ids', jsonb_build_array(l1, l2)), x.employee_id);
    ASSERT (r->'result'->>'moved') IS NOT NULL, 'ohne from_source_id weiterhin möglich';

    -- K-2 / NAHT-2: to_source_id nur für Zeilen, deren Vorschlag zu genau dieser Quelle führt
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('NA', 1, 1, 100); sb := pg_temp.k_src('NB', 1, 2, 5); sc := pg_temp.k_src('NC', 1, 3, 5);
    l1 := pg_temp.k_line(sa, 'P1', 2, 10, jsonb_build_array(pg_temp.k_alt(sb, 11)));
    l2 := pg_temp.k_line(sa, 'P2', 2, 10, jsonb_build_array(pg_temp.k_alt(sc, 9)));
    v := part_search_basket_overview_lxcars();
    ASSERT (pg_temp.korb_supplier(v, sa)->'move_all'->>'source_id') = CAST(sc AS text), 'Voraussetzung: der gemeinsame Umzug nennt NC: ' || (pg_temp.korb_supplier(v, sa)->'move_all')::text;
    ASSERT (pg_temp.korb_line(v, l1)->>'suggest') = '0' AND (pg_temp.korb_line(v, l2)->>'suggest') = '0', 'Voraussetzung: beide Zeilen haben einen Vorschlag';
    r := part_search_basket_act_lxcars('move_suggested', jsonb_build_object('ids', jsonb_build_array(l1, l2), 'to_source_id', sc), x.employee_id);
    ASSERT (r->'result'->>'moved') = '1', 'to_source_id = NC: nur P2 zieht um: ' || (r->'result')::text;
    ASSERT (SELECT source_id = sa FROM part_search_basket_lxcars WHERE id = l1) AND (SELECT source_id = sc FROM part_search_basket_lxcars WHERE id = l2), 'P1 bleibt bei NA, P2 liegt bei NC';
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('NA', 1, 1, 100); sb := pg_temp.k_src('NB', 1, 2, 5); sc := pg_temp.k_src('NC', 1, 3, 5);
    l1 := pg_temp.k_line(sa, 'P1', 2, 10, jsonb_build_array(pg_temp.k_alt(sb, 11)));
    l2 := pg_temp.k_line(sa, 'P2', 2, 10, jsonb_build_array(pg_temp.k_alt(sc, 9)));
    r := part_search_basket_act_lxcars('move_suggested', jsonb_build_object('ids', jsonb_build_array(l1, l2), 'to_source_id', 999999), x.employee_id);
    ASSERT (r->'result'->>'moved') = '0' AND (SELECT count(*) FROM part_search_basket_lxcars WHERE source_id = sa) = 2, 'to_source_id einer fremden Quelle: nichts';
    r := part_search_basket_act_lxcars('move_suggested', jsonb_build_object('ids', jsonb_build_array(l1, l2), 'to_source_id', NULL), x.employee_id);
    ASSERT (r->'result'->>'moved') = '0', 'to_source_id null: nichts';
    r := part_search_basket_act_lxcars('move_suggested', jsonb_build_object('ids', jsonb_build_array(l1, l2), 'to_source_id', sb, 'from_source_id', sa), x.employee_id);
    ASSERT (r->'result'->>'moved') = '1' AND (SELECT source_id = sb FROM part_search_basket_lxcars WHERE id = l1) AND (SELECT source_id = sa FROM part_search_basket_lxcars WHERE id = l2),
           'to_source_id = NB mit from_source_id: nur P1 zieht um';
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('NA', 1, 1, 100); sb := pg_temp.k_src('NB', 1, 2, 5); sc := pg_temp.k_src('NC', 1, 3, 5);
    l1 := pg_temp.k_line(sa, 'P1', 2, 10, jsonb_build_array(pg_temp.k_alt(sb, 11)));
    l2 := pg_temp.k_line(sa, 'P2', 2, 10, jsonb_build_array(pg_temp.k_alt(sc, 9)));
    r := part_search_basket_act_lxcars('move_suggested', jsonb_build_object('ids', jsonb_build_array(l1, l2)), x.employee_id);
    ASSERT (r->'result'->>'moved') = '2', 'ohne to_source_id: wie bisher, jede Zeile auf ihren Vorschlag';

    -- K-3: eine inzwischen bestellte Zeile wird nicht mehr umgestellt (die Prüfung steht nach dem Sperren in einer eigenen Anweisung)
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('A', 1, 10, NULL, 0, x.vendors[1]); sb := pg_temp.k_src('B', 1, 20, NULL, 0, x.vendors[2]);
    l1 := pg_temp.k_line(sa, 'B1', 1, 20, jsonb_build_array(pg_temp.k_alt(sb, 9)), '[{"days":0}]', NULL, NULL, x.parts[1]);
    msg := pg_temp.k_order_msg(ARRAY[l1]);
    ASSERT msg = 'ok', 'Voraussetzung: bestellt: ' || msg;
    msg := pg_temp.k_act_msg('move', jsonb_build_object('id', l1, 'index', 0));
    ASSERT msg = 'Die Zeile liegt nicht mehr offen im Bestellkorb.', 'bestellte Zeile umstellen: ' || msg;
    msg := pg_temp.k_act_msg('move', jsonb_build_object('id', l1, 'index', 0, 'from_number', 'B1', 'from_source_id', sa));
    ASSERT msg = 'Die Zeile liegt nicht mehr offen im Bestellkorb.', 'auch mit from_number: ' || msg;
    ASSERT (SELECT source_id = sa AND price = 20 FROM part_search_basket_lxcars WHERE id = l1), 'die bestellte Zeile bleibt unverändert';

    -- K-4: Mengen werden nach dem Runden auf fünf Stellen geprüft
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('A', 1, 10);
    l1 := part_search_basket_add_lxcars('{"number":"Q1","qty":1.0e-7,"price":1}'::jsonb || jsonb_build_object('source_id', sa), x.employee_id);
    ASSERT (SELECT qty = 1 FROM part_search_basket_lxcars WHERE id = l1), '1.0e-7 beim Hineinlegen: Menge 1 statt 0';
    l2 := part_search_basket_add_lxcars(jsonb_build_object('source_id', sa, 'number', 'Q2', 'qty', 0.000004, 'price', 1), x.employee_id);
    ASSERT (SELECT qty = 1 FROM part_search_basket_lxcars WHERE id = l2), '0,000004 rundet auf 0: Menge 1';
    l3 := part_search_basket_add_lxcars(jsonb_build_object('source_id', sa, 'number', 'Q3', 'qty', 0.000006, 'price', 1), x.employee_id);
    ASSERT (SELECT qty = 0.00001 FROM part_search_basket_lxcars WHERE id = l3), '0,000006 rundet auf 0,00001: bleibt';
    msg := pg_temp.k_act_msg('update', jsonb_build_object('id', l1, 'qty', 5));
    ASSERT msg = 'ok' AND (SELECT qty = 5 FROM part_search_basket_lxcars WHERE id = l1), 'Vorbereitung: Menge 5';
    msg := pg_temp.k_act_msg('update', '{"qty":1.0e-7}'::jsonb || jsonb_build_object('id', l1));
    ASSERT msg = 'ok' AND (SELECT qty = 5 FROM part_search_basket_lxcars WHERE id = l1), 'Menge ändern auf 1.0e-7: die alte bleibt: ' || msg;
    msg := pg_temp.k_act_msg('update', jsonb_build_object('id', l1, 'qty', 0.000004));
    ASSERT msg = 'ok' AND (SELECT qty = 5 FROM part_search_basket_lxcars WHERE id = l1), 'Menge ändern auf 0,000004: die alte bleibt';
    msg := pg_temp.k_act_msg('update', jsonb_build_object('id', l1, 'qty', 0.5));
    ASSERT msg = 'ok' AND (SELECT qty = 0.5 FROM part_search_basket_lxcars WHERE id = l1), 'gewöhnliche Menge geht weiter';

    -- K-4: ungültiges Datum beim Ändern wird abgewiesen, leer/null löscht, fehlend lässt stehen
    msg := pg_temp.k_act_msg('update', jsonb_build_object('id', l1, 'needed_date', '2031-06-10'));
    ASSERT msg = 'ok' AND (SELECT needed_date = DATE '2031-06-10' FROM part_search_basket_lxcars WHERE id = l1), 'gültiges Datum gesetzt';
    msg := pg_temp.k_act_msg('update', jsonb_build_object('id', l1, 'needed_date', '2031-02-30'));
    ASSERT msg = 'Das Datum ist ungültig.', 'unmögliches Datum: ' || msg;
    msg := pg_temp.k_act_msg('update', jsonb_build_object('id', l1, 'needed_date', 'morgen', 'qty', 7));
    ASSERT msg = 'Das Datum ist ungültig.', 'Unsinn als Datum: ' || msg;
    msg := pg_temp.k_act_msg('update', jsonb_build_object('id', l1, 'needed_date', 20310610));
    ASSERT msg = 'Das Datum ist ungültig.', 'Zahl als Datum: ' || msg;
    ASSERT (SELECT needed_date = DATE '2031-06-10' AND qty = 0.5 FROM part_search_basket_lxcars WHERE id = l1), 'abgewiesen heisst: nichts verändert, auch die Menge nicht';
    msg := pg_temp.k_act_msg('update', jsonb_build_object('id', l1, 'qty', 2));
    ASSERT msg = 'ok' AND (SELECT needed_date = DATE '2031-06-10' FROM part_search_basket_lxcars WHERE id = l1), 'ohne needed_date bleibt der Termin';
    msg := pg_temp.k_act_msg('update', jsonb_build_object('id', l1, 'needed_date', ''));
    ASSERT msg = 'ok' AND (SELECT needed_date IS NULL FROM part_search_basket_lxcars WHERE id = l1), 'leer löscht den Termin';
    UPDATE part_search_basket_lxcars SET needed_date = DATE '2031-06-10' WHERE id = l1;
    msg := pg_temp.k_act_msg('update', '{"needed_date":null}'::jsonb || jsonb_build_object('id', l1));
    ASSERT msg = 'ok' AND (SELECT needed_date IS NULL FROM part_search_basket_lxcars WHERE id = l1), 'null löscht den Termin';

    -- K-6: Adressen nur mit http:// oder https://
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('A', 1, 10);
    alts := jsonb_build_array(
        jsonb_build_object('source_id', sa, 'number', 'U1', 'url', 'javascript:alert(1)'),
        jsonb_build_object('source_id', sa, 'number', 'U2', 'url', 'https://ok.example.com/p'),
        jsonb_build_object('source_id', sa, 'number', 'U3', 'url', 'HTTP://ok.example.com/p'),
        jsonb_build_object('source_id', sa, 'number', 'U4', 'url', 'data:text/html,x'),
        jsonb_build_object('source_id', sa, 'number', 'U5', 'url', jsonb_build_object('a', 1)),
        jsonb_build_object('source_id', sa, 'number', 'U6'),
        '"kaputt"'::jsonb);
    l1 := part_search_basket_add_lxcars(jsonb_build_object('source_id', sa, 'number', 'U0', 'url', 'javascript:alert(1)', 'alternatives', alts), x.employee_id);
    ASSERT (SELECT url IS NULL FROM part_search_basket_lxcars WHERE id = l1), 'javascript:-Adresse der Zeile wird nicht gespeichert';
    SELECT alternatives INTO v FROM part_search_basket_lxcars WHERE id = l1;
    ASSERT jsonb_array_length(v) = 7 AND NOT jsonb_exists(v->0, 'url') AND (v->1->>'url') = 'https://ok.example.com/p' AND (v->2->>'url') = 'HTTP://ok.example.com/p'
       AND NOT jsonb_exists(v->3, 'url') AND NOT jsonb_exists(v->4, 'url') AND NOT jsonb_exists(v->5, 'url') AND (v->0->>'number') = 'U1' AND (v->4->>'number') = 'U5',
       'Adressen der Alternativen: nur http(s) bleibt, Reihenfolge bleibt: ' || v::text;
    l2 := part_search_basket_add_lxcars(jsonb_build_object('source_id', sa, 'number', 'U7', 'url', 'https://ok.example.com/x', 'alternatives', 'kein feld'::text), x.employee_id);
    ASSERT (SELECT url = 'https://ok.example.com/x' AND alternatives = '[]'::jsonb FROM part_search_basket_lxcars WHERE id = l2), 'https-Adresse der Zeile bleibt, ungültige Alternativen werden zur leeren Liste';

    RAISE NOTICE 'ok    Umstellen wiederholungssicher, Mengen, Datum, Adressen';
END
$test$;

-- ═══ Fünfte Runde: bestellte Zeilen bleiben unangetastet, Mindestbestellwert und Ankunft an der Grenze, Adressen, Mengen ═══
DO $test$
DECLARE
    x     t%ROWTYPE;
    sa integer; sb integer; sc integer;
    l1 integer; l2 integer; l3 integer; l4 integer;
    v jsonb; r jsonb; msg text; alts jsonb; po oe%ROWTYPE; other_oe integer;
    long_ok text := 'https://ok.example.com/' || repeat('a', 977);   -- genau 1000 Zeichen
BEGIN
    SELECT * INTO x FROM t;

    -- Eine bestellte Zeile lässt sich nicht mehr ändern, entfernen, umstellen oder ersetzen (nacheinander; gleichzeitig steht es in korb.php)
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('V1', 1, 10, NULL, 0, x.vendors[1]); sb := pg_temp.k_src('V2', 1, 20, NULL, 0, x.vendors[2]);
    l1 := pg_temp.k_line(sa, 'B1', 1, 5, jsonb_build_array(pg_temp.k_alt(sb, 4)), '[{"days":0}]', NULL, x.items[1], x.parts[1]);
    l2 := pg_temp.k_line(sa, 'B2', 1, 5, jsonb_build_array(pg_temp.k_alt(sb, 4)), '[{"days":0}]', NULL, NULL, x.parts[2]);
    r := part_search_basket_order_lxcars(ARRAY[l1, l2], x.employee_id);
    msg := pg_temp.k_act_msg('update', jsonb_build_object('id', l2, 'qty', 7));
    ASSERT msg = 'Die Zeile liegt nicht mehr offen im Bestellkorb.', 'Menge einer bestellten Zeile ändern: ' || msg;
    msg := pg_temp.k_act_msg('update', jsonb_build_object('id', l1, 'needed_date', '2031-06-10'));
    ASSERT msg = 'Die Zeile liegt nicht mehr offen im Bestellkorb.', 'Termin einer bestellten Zeile ändern: ' || msg;
    ASSERT (SELECT qty = 1 AND needed_date IS NULL AND ordered_at IS NOT NULL FROM part_search_basket_lxcars WHERE id = l2)
       AND (SELECT needed_date IS NULL FROM part_search_basket_lxcars WHERE id = l1), 'bestellte Zeilen bleiben, wie sie waren';
    msg := pg_temp.k_act_msg('delete', jsonb_build_object('id', l1));
    ASSERT msg = 'ok' AND EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l1 AND ordered_at IS NOT NULL), 'bestellte Zeile wird nicht entfernt';
    msg := pg_temp.k_act_msg('move', jsonb_build_object('id', l2, 'index', 0));
    ASSERT msg = 'Die Zeile liegt nicht mehr offen im Bestellkorb.' AND (SELECT source_id = sa FROM part_search_basket_lxcars WHERE id = l2), 'bestellte Zeile wird nicht umgestellt';
    l3 := pg_temp.k_line(sa, 'B1n', 1, 5, '[]', '[{"days":0}]', NULL, x.items[1], x.parts[1]);
    ASSERT l3 <> l1 AND (SELECT count(*) FROM part_search_basket_lxcars WHERE orderitem_id = x.items[1]) = 2
       AND EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l1 AND ordered_at IS NOT NULL) AND EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l3 AND ordered_at IS NULL),
       'erneute Übernahme ersetzt keine bestellte Zeile: die neue kommt dazu';
    l4 := pg_temp.k_line(sa, 'B1m', 1, 5, '[]', '[{"days":0}]', NULL, x.items[1], x.parts[1]);
    ASSERT NOT EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l3) AND (SELECT count(*) FROM part_search_basket_lxcars WHERE orderitem_id = x.items[1]) = 2,
       'die offene Zeile wird ersetzt, die bestellte bleibt';
    -- Zurücknehmen und Bestellen derselben Position danach
    msg := pg_temp.k_revert_msg(l1);
    ASSERT msg = 'ok' AND NOT EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l1) AND EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l4 AND ordered_at IS NULL),
       'Zurücknehmen: die neuere offene Zeile der Position gilt, die zurückgenommene entfällt: ' || msg;
    msg := pg_temp.k_revert_msg(l1);
    ASSERT msg = 'Diese Zeile ist nicht als bestellt vermerkt.', 'zweites Zurücknehmen: ' || msg;

    -- Bestellung: Liefertermin ist die späteste Ankunft, jede Position trägt ihre eigene
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('V1', 1, 10, NULL, 0, x.vendors[1]);
    l1 := pg_temp.k_line(sa, 'R1', 1, 5, '[]', '[{"days":0}]', NULL, NULL, x.parts[1]);
    l2 := pg_temp.k_line(sa, 'R2', 1, 7, '[]', '[{"days":6}]', NULL, NULL, x.parts[2]);
    r := part_search_basket_order_lxcars(ARRAY[l1, l2], x.employee_id);
    SELECT * INTO po FROM oe WHERE id = CAST(r->>'id' AS integer);
    ASSERT po.reqdate = part_search_arrival_lxcars('{"days":6}', 0, NULL) AND po.reqdate > part_search_arrival_lxcars('{"days":0}', 0, NULL), 'Liefertermin der Bestellung: die späteste Ankunft';
    ASSERT (r->>'reqdate') = CAST(po.reqdate AS text), 'Antwort nennt denselben Termin';
    ASSERT (SELECT reqdate = part_search_arrival_lxcars('{"days":0}', 0, NULL) FROM orderitems WHERE trans_id = po.id AND parts_id = x.parts[1])
       AND (SELECT reqdate = po.reqdate FROM orderitems WHERE trans_id = po.id AND parts_id = x.parts[2]), 'jede Position trägt ihre Ankunft';

    -- Mindestbestellwert: genau erreicht gilt als erreicht, einen Cent darunter nicht (A ohne Mindestbestellwert: kein gemeinsamer Umzug, nur die Einzelbetrachtung)
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('A', 1, 10); sb := pg_temp.k_src('B', 1, 20, 20);
    l1 := pg_temp.k_line(sa, 'W1', 2, 10, jsonb_build_array(pg_temp.k_alt(sb, 10)));
    v := part_search_basket_overview_lxcars();
    ASSERT (pg_temp.k_alt_of(pg_temp.korb_line(v, l1), sb)->>'reaches') = 'true', 'Mindestbestellwert genau erreicht (2 × 10 = 20)';
    UPDATE part_search_basket_lxcars SET alternatives = jsonb_build_array(pg_temp.k_alt(sb, 9.99)) WHERE id = l1;
    v := part_search_basket_overview_lxcars();
    ASSERT (pg_temp.k_alt_of(pg_temp.korb_line(v, l1), sb)->>'reaches') = 'false', 'einen Cent darunter: nicht erreicht';
    -- mit dem, was dort schon liegt, genau erreicht
    l2 := pg_temp.k_line(sb, 'W2', 1, 10, '[]');
    UPDATE part_search_basket_lxcars SET alternatives = jsonb_build_array(pg_temp.k_alt(sb, 5)) WHERE id = l1;
    v := part_search_basket_overview_lxcars();
    ASSERT (pg_temp.k_alt_of(pg_temp.korb_line(v, l1), sb)->>'reaches') = 'true', 'Korb von B (10) und die Zeile (2 × 5) ergeben genau den Mindestbestellwert';
    -- der Korb von B mit genau 20 € hat sein Problem nicht
    UPDATE part_search_basket_lxcars SET price = 20 WHERE id = l2;
    v := part_search_basket_overview_lxcars();
    ASSERT CAST(pg_temp.korb_supplier(v, sb)->>'total' AS numeric) = 20 AND CAST(pg_temp.korb_supplier(v, sb)->>'missing' AS numeric) = 0, 'Korb genau auf dem Mindestbestellwert: nichts fehlt';
    -- gemeinsamer Umzug eines Korbs unter dem Mindestbestellwert: B wird genau erreicht (10 + 10 = 20), einen Cent weniger reicht nicht
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('A', 1, 10, 100); sb := pg_temp.k_src('B', 1, 20, 20);
    l1 := pg_temp.k_line(sa, 'W3', 1, 10, jsonb_build_array(pg_temp.k_alt(sb, 10)));
    l2 := pg_temp.k_line(sa, 'W4', 1, 10, jsonb_build_array(pg_temp.k_alt(sb, 10)));
    v := part_search_basket_overview_lxcars();
    ASSERT (pg_temp.korb_supplier(v, sa)->'move_all'->>'source_id') = CAST(sb AS text) AND (pg_temp.korb_line(v, l1)->>'suggest') = '0', 'gemeinsamer Umzug: der Mindestbestellwert bei B wird genau erreicht';
    UPDATE part_search_basket_lxcars SET alternatives = jsonb_build_array(pg_temp.k_alt(sb, 9.99)) WHERE id = l2;
    v := part_search_basket_overview_lxcars();
    ASSERT (pg_temp.korb_supplier(v, sa)->'move_all') = 'null'::jsonb AND (pg_temp.korb_line(v, l1)->>'suggest') IS NULL, 'einen Cent weniger: kein gemeinsamer Umzug, kein Vorschlag';

    -- Ankunft genau an dem Tag, an dem das Teil gebraucht wird, ist rechtzeitig; ein Tag früher gebraucht ist zu spät
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('A', 1, 10, NULL, 40); sb := pg_temp.k_src('B', 1, 20);
    l1 := pg_temp.k_line(sa, 'T1', 1, 10, jsonb_build_array(pg_temp.k_alt(sb, 10)), '[{"days":0}]', part_search_workday_lxcars(CURRENT_DATE));
    v := part_search_basket_overview_lxcars();
    ASSERT (pg_temp.k_alt_of(pg_temp.korb_line(v, l1), sb)->>'arrival') = CAST(part_search_workday_lxcars(CURRENT_DATE) AS text)
       AND (pg_temp.k_alt_of(pg_temp.korb_line(v, l1), sb)->>'on_time') = 'true' AND (pg_temp.korb_line(v, l1)->>'suggest') = '0', 'Ankunft genau am Tag „gebraucht bis“: rechtzeitig, wird vorgeschlagen';
    UPDATE part_search_basket_lxcars SET needed_date = part_search_workday_lxcars(CURRENT_DATE) - 1 WHERE id = l1;
    v := part_search_basket_overview_lxcars();
    ASSERT (pg_temp.k_alt_of(pg_temp.korb_line(v, l1), sb)->>'on_time') = 'false' AND (pg_temp.korb_line(v, l1)->>'suggest') IS NULL, 'einen Tag früher gebraucht: auch die Alternative kommt zu spät, kein Vorschlag';

    -- Die Position muss zum Auftrag gehören: sonst zählt nur der Auftrag
    SELECT o.id INTO other_oe FROM oe o WHERE o.id <> x.oe_id AND o.record_type = 'sales_order' ORDER BY o.id LIMIT 1;
    ASSERT other_oe IS NOT NULL, 'Testdaten: ein zweiter Auftrag';
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('A', 1, 10);
    l1 := part_search_basket_add_lxcars(jsonb_build_object('source_id', sa, 'number', 'F1', 'qty', 1, 'oe_id', other_oe, 'orderitem_id', x.items[1]), x.employee_id);
    ASSERT (SELECT orderitem_id IS NULL AND oe_id = other_oe FROM part_search_basket_lxcars WHERE id = l1), 'Position eines fremden Auftrags wird nicht übernommen, der Auftrag bleibt';
    l2 := part_search_basket_add_lxcars(jsonb_build_object('source_id', sa, 'number', 'F2', 'qty', 1, 'orderitem_id', x.items[1]), x.employee_id);
    ASSERT (SELECT orderitem_id = x.items[1] AND oe_id = x.oe_id FROM part_search_basket_lxcars WHERE id = l2), 'ohne Auftrag gilt der Auftrag der Position';

    -- Adressen (Zeile und Alternativen): nur http(s) mit Host, ohne Leer- und Steuerzeichen, höchstens 1000 Zeichen; nichts wird gekürzt
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('A', 1, 10);
    FOR msg IN SELECT * FROM unnest(ARRAY[
        'https://', 'http://', 'https:///pfad', 'https://?x=1', 'https://a b', E'https://a\tb', E'https://ok.example\r\nX: y', E'https://ok.example\x01', 'https://ok.example/ ',
        ' https://ok.example', 'https://ok.example/' || repeat('a', 982), 'ftp://ok.example', 'javascript:alert(1)', '//ok.example', 'https:/ok.example', 'https://ok.example/a' || chr(160) || 'b',
        long_ok || 'a']) LOOP
        l1 := part_search_basket_add_lxcars(jsonb_build_object('source_id', sa, 'number', 'AD', 'url', msg, 'alternatives', jsonb_build_array(jsonb_build_object('source_id', sa, 'number', 'AD2', 'url', msg))), x.employee_id);
        ASSERT (SELECT url IS NULL AND NOT jsonb_exists(alternatives->0, 'url') AND (alternatives->0->>'number') = 'AD2' FROM part_search_basket_lxcars WHERE id = l1),
               'ungültige Adresse wird nicht gespeichert (auch nicht gekürzt): ' || left(msg, 60);
    END LOOP;
    FOR msg IN SELECT * FROM unnest(ARRAY['https://a', 'http://ok.example/p?q=1&r=%20#x', 'HtTpS://OK.example/ü', long_ok, 'https://[::1]:8080/x']) LOOP
        l1 := part_search_basket_add_lxcars(jsonb_build_object('source_id', sa, 'number', 'AD', 'url', msg, 'alternatives', jsonb_build_array(jsonb_build_object('source_id', sa, 'number', 'AD2', 'url', msg))), x.employee_id);
        ASSERT (SELECT url = msg AND (alternatives->0->>'url') = msg FROM part_search_basket_lxcars WHERE id = l1), 'gültige Adresse bleibt unverändert: ' || left(msg, 60);
    END LOOP;
    ASSERT length(long_ok) = 1000, 'Testadresse hat 1000 Zeichen';
    -- beim Umstellen gilt dieselbe Regel (die Alternative wurde schon beim Hineinlegen geprüft; hier wird eine verfälschte geprüft)
    l1 := pg_temp.k_line(sa, 'MV', 1, 5, jsonb_build_array(pg_temp.k_alt(sa, 4)));
    UPDATE part_search_basket_lxcars SET alternatives = jsonb_build_array(jsonb_build_object('source_id', sa, 'number', 'MV2', 'url', E'https://x.example\r\nX: y')) WHERE id = l1;
    PERFORM part_search_basket_move_lxcars(l1, 0);
    ASSERT (SELECT url IS NULL AND number = 'MV2' FROM part_search_basket_lxcars WHERE id = l1), 'Umstellen übernimmt keine ungültige Adresse';

    -- Mengen und Preise: Komma als Dezimalzeichen, unlesbare Menge wird abgewiesen, Grenzen nach dem Runden
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('A', 1, 10);
    FOR r IN SELECT * FROM jsonb_array_elements('[["1,5", 1.5], ["1.5", 1.5], ["0,25", 0.25], ["99999,00000", 99999], ["99999.000004", 99999], ["1e2", 100], ["2E0", 2], ["1e-9", 1], ["0", 1], ["", 1], ["  ", 1], [null, 1], [3, 3], [1.5, 1.5]]') LOOP
        msg := pg_temp.k_act_msg('add', jsonb_build_object('source_id', sa, 'number', 'Z' || md5((r->0)::text), 'qty', r->0, 'price', 1));
        ASSERT msg = 'ok' AND (SELECT qty = CAST(r->>1 AS numeric) FROM part_search_basket_lxcars WHERE number = 'Z' || md5((r->0)::text) ORDER BY id DESC LIMIT 1), 'Menge ' || (r->0)::text || ' wird ' || (r->>1) || ': ' || msg;
    END LOOP;
    PERFORM pg_temp.k_reset();
    FOR r IN SELECT * FROM jsonb_array_elements('["abc", "1,5,5", "1.2.3", "1 5", "-1", ".5", "5.", "0x10", "NaN", "Infinity", "1,", "1e", "ein", [1], {"a": 1}, true, false]') LOOP
        msg := pg_temp.k_act_msg('add', jsonb_build_object('source_id', sa, 'number', 'Y', 'qty', r, 'price', 1));
        ASSERT msg = 'Die Menge ist ungültig.', 'unlesbare Menge ' || r::text || ' beim Hineinlegen: ' || msg;
    END LOOP;
    ASSERT (SELECT count(*) FROM part_search_basket_lxcars) = 0, 'abgewiesene Mengen legen nichts in den Korb';
    FOR r IN SELECT * FROM jsonb_array_elements('["1e1000", "1e999", "1e99999999999", "99999.00001", "99999,5", "100000", "1e5", "9e99999"]') LOOP
        msg := pg_temp.k_act_msg('add', jsonb_build_object('source_id', sa, 'number', 'X', 'qty', r, 'price', 1));
        ASSERT msg = 'Die Menge ist zu groß: höchstens 99999 sind möglich.', 'zu große Menge ' || r::text || ': ' || msg;
    END LOOP;
    FOR r IN SELECT * FROM jsonb_array_elements('["0e5000", "1e-99999999999", "0,0000001"]') LOOP
        msg := pg_temp.k_act_msg('add', jsonb_build_object('source_id', sa, 'number', 'X' || md5(r::text), 'qty', r, 'price', 1));
        ASSERT msg = 'ok' AND (SELECT qty = 1 FROM part_search_basket_lxcars WHERE number = 'X' || md5(r::text)), 'verschwindend kleine Menge wird zu 1 (0 gilt als fehlend): ' || (r->>0) || ' ' || msg;
    END LOOP;
    -- Preis: Komma geht, Unlesbares bleibt leer, zu groß wird abgewiesen
    FOR r IN SELECT * FROM jsonb_array_elements('[["2,5", 2.5], ["2.5", 2.5], ["abc", null], ["", null], ["1,5,5", null], ["-3", null], [null, null], [[1], null], [7, 7]]') LOOP
        msg := pg_temp.k_act_msg('add', jsonb_build_object('source_id', sa, 'number', 'P' || md5((r->0)::text), 'qty', 1, 'price', r->0));
        ASSERT msg = 'ok' AND (SELECT price IS NOT DISTINCT FROM CAST(r->>1 AS numeric) FROM part_search_basket_lxcars WHERE number = 'P' || md5((r->0)::text)), 'Preis ' || (r->0)::text || ' wird ' || COALESCE(r->>1, 'leer') || ': ' || msg;
    END LOOP;
    msg := pg_temp.k_act_msg('add', jsonb_build_object('source_id', sa, 'number', 'PX', 'qty', 1, 'price', '9999999,995'));
    ASSERT msg = 'Der Preis ist zu groß: höchstens 9.999.999,99 sind möglich.', 'Preis über der Grenze mit Komma: ' || msg;
    msg := pg_temp.k_act_msg('add', jsonb_build_object('source_id', sa, 'number', 'PX', 'qty', 1, 'price', '1e1000'));
    ASSERT msg = 'Der Preis ist zu groß: höchstens 9.999.999,99 sind möglich.', 'Preis mit überlangem Exponenten: ' || msg;
    -- ändern: Komma, unlesbar wird abgewiesen und ändert nichts (auch den Termin nicht), leer/fehlend lässt die Menge stehen
    PERFORM pg_temp.k_reset();
    l1 := pg_temp.k_line(sa, 'U1', 2, 5);
    msg := pg_temp.k_act_msg('update', jsonb_build_object('id', l1, 'qty', '1,5'));
    ASSERT msg = 'ok' AND (SELECT qty = 1.5 FROM part_search_basket_lxcars WHERE id = l1), 'Menge ändern mit Komma: ' || msg;
    msg := pg_temp.k_act_msg('update', jsonb_build_object('id', l1, 'qty', 'abc', 'needed_date', '2031-06-10'));
    ASSERT msg = 'Die Menge ist ungültig.' AND (SELECT qty = 1.5 AND needed_date IS NULL FROM part_search_basket_lxcars WHERE id = l1), 'unlesbare Menge beim Ändern: abgewiesen, nichts geändert: ' || msg;
    msg := pg_temp.k_act_msg('update', jsonb_build_object('id', l1, 'qty', '1e1000'));
    ASSERT msg = 'Die Menge ist zu groß: höchstens 99999 sind möglich.', 'überlanger Exponent beim Ändern: ' || msg;
    msg := pg_temp.k_act_msg('update', jsonb_build_object('id', l1, 'qty', '99999.000004'));
    ASSERT msg = 'ok' AND (SELECT qty = 99999 FROM part_search_basket_lxcars WHERE id = l1), 'Grenze nach dem Runden: ' || msg;
    FOREACH msg IN ARRAY ARRAY['', '  ', NULL] LOOP
        r := jsonb_build_object('id', l1, 'qty', msg);
        ASSERT pg_temp.k_act_msg('update', r) = 'ok' AND (SELECT qty = 99999 FROM part_search_basket_lxcars WHERE id = l1), 'leere Menge beim Ändern: unverändert (' || COALESCE(msg, 'null') || ')';
    END LOOP;
    ASSERT pg_temp.k_act_msg('update', jsonb_build_object('id', l1, 'needed_date', '2031-06-10')) = 'ok' AND (SELECT qty = 99999 FROM part_search_basket_lxcars WHERE id = l1), 'ohne Menge: unverändert';
    -- mit Auftragsposition gilt deren Menge; eine unlesbare Menge wird trotzdem abgewiesen
    l2 := pg_temp.k_line(sa, 'U2', 1, 5, '[]', '[{"days":0}]', NULL, x.items[1], x.parts[1]);
    ASSERT pg_temp.k_act_msg('update', jsonb_build_object('id', l2, 'qty', 'abc')) = 'Die Menge ist ungültig.', 'unlesbare Menge bei einer Zeile mit Auftragsposition';

    -- Umstellen: jede Zeile zieht je Aufruf höchstens einmal um. Von den beiden Zeilen von A wird nur eine genannt (dazu eine Zeile bei B, damit auch
    -- B abgearbeitet wird); bei B liegt sie dann unter dem Mindestbestellwert und hätte dort einen Vorschlag (zu C), dem sie in diesem Aufruf nicht noch folgt.
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('A', 1, 10, 100); sb := pg_temp.k_src('B', 1, 20, 40); sc := pg_temp.k_src('C', 1, 30);
    l1 := pg_temp.k_line(sa, 'H1', 1, 20, jsonb_build_array(pg_temp.k_alt(sb, 20), pg_temp.k_alt(sc, 21)));
    l2 := pg_temp.k_line(sa, 'H2', 1, 20, jsonb_build_array(pg_temp.k_alt(sb, 20), pg_temp.k_alt(sc, 21)));
    l3 := pg_temp.k_line(sb, 'H3', 1, 10);
    v := part_search_basket_overview_lxcars();
    ASSERT (pg_temp.korb_line(v, l1)->>'suggest') = '0' AND (pg_temp.korb_supplier(v, sa)->'move_all'->>'source_id') = CAST(sb AS text), 'beide Zeilen zusammen erreichen bei B den Mindestbestellwert';
    r := part_search_basket_act_lxcars('move_suggested', jsonb_build_object('ids', jsonb_build_array(l1, l3)), x.employee_id);
    ASSERT (r->'result'->>'moved') = '1' AND (SELECT source_id = sb FROM part_search_basket_lxcars WHERE id = l1) AND (SELECT source_id = sa FROM part_search_basket_lxcars WHERE id = l2),
       'die genannte Zeile zieht einmal zu B und nicht weiter zu C: ' || (r->'result')::text;
    ASSERT (SELECT (pg_temp.korb_line(part_search_basket_overview_lxcars(), l1)->>'suggest') = '1'), 'bei B hätte sie jetzt einen Vorschlag (zu C): ein zweiter Aufruf stellt sie um';
    r := part_search_basket_act_lxcars('move_suggested', jsonb_build_object('ids', jsonb_build_array(l1)), x.employee_id);
    ASSERT (r->'result'->>'moved') = '1' AND (SELECT source_id = sc FROM part_search_basket_lxcars WHERE id = l1), 'im zweiten Aufruf zieht sie zu C';

    RAISE NOTICE 'ok    Fünfte Runde: bestellte Zeilen, Grenzen, Adressen, Mengen';
END
$test$;

-- ═══ Zurücknehmen: ausdrückliches Löschen (mit und ohne Kaskaden), doppelt offene Position, Leerraum um Mengen ═══
DO $test$
DECLARE
    x     t%ROWTYPE;
    sa integer; sb integer; sh integer;
    l1 integer; l2 integer; l3 integer; l4 integer;
    r jsonb; msg text; po integer; po2 integer; item_row integer; n integer; n2 integer; ws text; d text; num text; it2 integer;
BEGIN
    SELECT * INTO x FROM t;
    -- eine zweite Position im Auftrag (die zweite der Testdaten wurde weiter oben gelöscht)
    INSERT INTO orderitems (trans_id, parts_id, position, description, longdescription, qty, sellprice, discount, unit)
    SELECT i.trans_id, x.parts[2], 9, i.description, i.longdescription, i.qty, i.sellprice, 0, i.unit FROM orderitems i WHERE i.id = x.items[1] RETURNING id INTO it2;
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('V1', 1, 10, NULL, 0, x.vendors[1]); sb := pg_temp.k_src('V2', 1, 20, NULL, 0, x.vendors[2]);
    sh := pg_temp.k_src('SHOP', 2, 10);

    -- Die Bestellung samt Positionen und Verknüpfungen verschwindet, mit Kaskaden und Auslösern („origin“) wie ohne sie („replica“):
    -- revert löscht ausdrücklich, was die Bestellung angelegt hat
    FOREACH ws IN ARRAY ARRAY['origin', 'replica'] LOOP
        EXECUTE format('SET LOCAL session_replication_role = %L', ws);
        PERFORM pg_temp.k_reset();
        sa := pg_temp.k_src('V1', 1, 10, NULL, 0, x.vendors[1]);
        l1 := pg_temp.k_line(sa, 'R1' || ws, 1, 5, '[]', '[{"days":0}]', NULL, NULL, x.parts[1]);
        l2 := pg_temp.k_line(sa, 'R2' || ws, 2, 6, '[]', '[{"days":0}]', NULL, x.items[1], x.parts[2]);
        r := part_search_basket_order_lxcars(ARRAY[l1, l2], x.employee_id);
        po := CAST(r->>'id' AS integer);
        ASSERT (SELECT count(*) FROM orderitems WHERE trans_id = po) = 2 AND EXISTS (SELECT 1 FROM record_links WHERE to_table = 'oe' AND to_id = po AND from_id = x.oe_id),
               'Bestellung (' || ws || ') hat Positionen und Verknüpfung zum Auftrag: ' || (SELECT count(*) FROM orderitems WHERE trans_id = po) || ' Positionen, '
                   || (SELECT count(*) FROM record_links WHERE to_table = 'oe' AND to_id = po) || ' Verknüpfungen';
        -- eine Verknüpfung an einer Position der Bestellung (ginge ohne Auslöser sonst verloren)
        SELECT min(id) INTO item_row FROM orderitems WHERE trans_id = po;
        INSERT INTO record_links (from_table, from_id, to_table, to_id) VALUES ('orderitems', item_row, 'orderitems', item_row);
        r := part_search_basket_revert_lxcars(l1);
        ASSERT (r->>'deleted') = 'true' AND (r->>'lines') = '2' AND (r->>'dropped') = '0', 'Zurücknehmen (' || ws || '): ' || r::text;
        ASSERT NOT EXISTS (SELECT 1 FROM oe WHERE id = po) AND NOT EXISTS (SELECT 1 FROM orderitems WHERE trans_id = po), 'Beleg und Positionen gelöscht (' || ws || ')';
        ASSERT NOT EXISTS (SELECT 1 FROM record_links WHERE (to_table = 'oe' AND to_id = po) OR (from_table = 'oe' AND from_id = po) OR from_id = item_row OR to_id = item_row AND to_table = 'orderitems'),
               'Verknüpfungen der Bestellung gelöscht (' || ws || ')';
        EXECUTE 'SET LOCAL session_replication_role = origin';
    END LOOP;

    -- Position doppelt offen verhindern: x bestellt, y neu in den Korb (dieselbe Position), x zurücknehmen -> x entfällt, y bleibt
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('V1', 1, 10, NULL, 0, x.vendors[1]);
    l1 := pg_temp.k_line(sa, 'D1', 1, 5, '[]', '[{"days":0}]', NULL, x.items[1], x.parts[1]);
    PERFORM part_search_basket_order_lxcars(ARRAY[l1], x.employee_id);
    ASSERT (SELECT status = 'ordered' FROM oe_parts_requests_lxcars WHERE orderitem_id = x.items[1]), 'Anfrage der Position steht auf bestellt';
    l2 := pg_temp.k_line(sa, 'D1neu', 1, 5, '[]', '[{"days":0}]', NULL, x.items[1], x.parts[1]);
    ASSERT EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l1 AND ordered_at IS NOT NULL) AND EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l2 AND ordered_at IS NULL), 'x bestellt, y offen';
    r := part_search_basket_act_lxcars('revert', jsonb_build_object('id', l1), x.employee_id)->'result';
    ASSERT (r->>'lines') = '1' AND (r->>'dropped') = '1' AND (r->>'deleted') = 'true' AND (r->>'ordnumber') IS NOT NULL, 'Zurücknehmen meldet die entfernte Zeile: ' || r::text;
    ASSERT NOT EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l1) AND EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l2 AND ordered_at IS NULL)
       AND (SELECT count(*) FROM part_search_basket_lxcars WHERE orderitem_id = x.items[1]) = 1, 'die neuere Wahl gilt: nur y liegt offen';
    ASSERT (SELECT status = 'pending' AND vendor_id IS NULL AND ordered_at IS NULL FROM oe_parts_requests_lxcars WHERE orderitem_id = x.items[1]), 'Anfrage der Position wieder offen, nichts bestellt';
    -- Gegenfälle: ohne andere offene Zeile bleibt die zurückgenommene (dropped 0); eine bestellte andere Zeile zählt nicht
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('V1', 1, 10, NULL, 0, x.vendors[1]);
    l1 := pg_temp.k_line(sa, 'G1', 1, 5, '[]', '[{"days":0}]', NULL, x.items[1], x.parts[1]);
    PERFORM part_search_basket_order_lxcars(ARRAY[l1], x.employee_id);
    r := part_search_basket_revert_lxcars(l1);
    ASSERT (r->>'dropped') = '0' AND (r->>'lines') = '1' AND EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l1 AND ordered_at IS NULL), 'ohne andere offene Zeile bleibt die Zeile: ' || r::text;
    PERFORM part_search_basket_order_lxcars(ARRAY[l1], x.employee_id);
    l2 := pg_temp.k_line(sa, 'G1neu', 1, 5, '[]', '[{"days":0}]', NULL, x.items[1], x.parts[1]);
    PERFORM part_search_basket_order_lxcars(ARRAY[l2], x.employee_id);
    r := part_search_basket_revert_lxcars(l1);
    ASSERT (r->>'dropped') = '0' AND EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l1 AND ordered_at IS NULL) AND EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l2 AND ordered_at IS NOT NULL),
       'eine bestellte andere Zeile der Position zählt nicht als offen: ' || r::text;
    -- Zeilen ohne Auftragsposition bleiben immer, auch bei gleicher Nummer
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('V1', 1, 10, NULL, 0, x.vendors[1]);
    l1 := pg_temp.k_line(sa, 'N1', 1, 5, '[]', '[{"days":0}]', NULL, NULL, x.parts[1]);
    PERFORM part_search_basket_order_lxcars(ARRAY[l1], x.employee_id);
    l2 := pg_temp.k_line(sa, 'N1', 1, 5, '[]', '[{"days":0}]', NULL, NULL, x.parts[1]);
    r := part_search_basket_revert_lxcars(l1);
    ASSERT (r->>'dropped') = '0' AND (SELECT count(*) FROM part_search_basket_lxcars WHERE ordered_at IS NULL) = 2, 'Zeilen ohne Position bleiben alle: ' || r::text;
    -- Shop (ohne Bestellung): derselbe Schutz
    PERFORM pg_temp.k_reset();
    sh := pg_temp.k_src('SHOP', 2, 10);
    l1 := pg_temp.k_line(sh, 'S1', 1, 5, '[]', '[{"days":0}]', NULL, it2, x.parts[2]);
    PERFORM part_search_basket_order_lxcars(ARRAY[l1], x.employee_id);
    l2 := pg_temp.k_line(sh, 'S1neu', 1, 5, '[]', '[{"days":0}]', NULL, it2, x.parts[2]);
    r := part_search_basket_revert_lxcars(l1);
    ASSERT (r->>'dropped') = '1' AND (r->>'deleted') = 'false' AND NOT EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l1) AND EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l2), 'Shop-Vermerk: die ältere Zeile entfällt: ' || r::text;
    -- Eine Bestellung mit zwei Zeilen, nur eine davon hat eine neuere offene Schwester: lines 2, dropped 1
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('V1', 1, 10, NULL, 0, x.vendors[1]);
    l1 := pg_temp.k_line(sa, 'M1', 1, 5, '[]', '[{"days":0}]', NULL, x.items[1], x.parts[1]);
    l2 := pg_temp.k_line(sa, 'M2', 1, 6, '[]', '[{"days":0}]', NULL, it2, x.parts[2]);
    PERFORM part_search_basket_order_lxcars(ARRAY[l1, l2], x.employee_id);
    l3 := pg_temp.k_line(sa, 'M1neu', 1, 5, '[]', '[{"days":0}]', NULL, x.items[1], x.parts[1]);
    r := part_search_basket_revert_lxcars(l2);
    ASSERT (r->>'lines') = '2' AND (r->>'dropped') = '1' AND NOT EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l1) AND EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l2 AND ordered_at IS NULL)
       AND EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l3), 'zwei Zeilen zurück, eine entfällt: ' || r::text;
    ASSERT (SELECT status = 'pending' FROM oe_parts_requests_lxcars WHERE orderitem_id = x.items[1]) AND (SELECT status = 'pending' FROM oe_parts_requests_lxcars WHERE orderitem_id = it2), 'Anfragen beider Positionen offen';
    -- Eine verwaiste Zeile (Bestellung von Hand gelöscht) zählt als offen
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('V1', 1, 10, NULL, 0, x.vendors[1]);
    l1 := pg_temp.k_line(sa, 'W1', 1, 5, '[]', '[{"days":0}]', NULL, x.items[1], x.parts[1]);
    PERFORM part_search_basket_order_lxcars(ARRAY[l1], x.employee_id);
    l2 := pg_temp.k_line(sa, 'W1neu', 1, 5, '[]', '[{"days":0}]', NULL, x.items[1], x.parts[1]);
    PERFORM part_search_basket_order_lxcars(ARRAY[l2], x.employee_id);
    po2 := (SELECT order_oe_id FROM part_search_basket_lxcars WHERE id = l2);
    DELETE FROM oe WHERE id = po2;
    r := part_search_basket_revert_lxcars(l1);
    ASSERT (r->>'dropped') = '1' AND NOT EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l1), 'die verwaiste Zeile zählt als offen: ' || r::text;
    -- Zwei Zeilen derselben Position kommen zugleich zurück (zwei Positionen in einer Bestellung): die mit der höheren id bleibt
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('V1', 1, 10, NULL, 0, x.vendors[1]);
    l1 := pg_temp.k_line(sa, 'Z1', 1, 5, '[]', '[{"days":0}]', NULL, x.items[1], x.parts[1]);
    PERFORM part_search_basket_order_lxcars(ARRAY[l1], x.employee_id);
    l2 := pg_temp.k_line(sa, 'Z1b', 1, 5, '[]', '[{"days":0}]', NULL, x.items[1], x.parts[1]);
    po := (SELECT order_oe_id FROM part_search_basket_lxcars WHERE id = l1);
    UPDATE part_search_basket_lxcars b SET order_oe_id = po, ordered_at = now(), qty = (SELECT b1.qty FROM part_search_basket_lxcars b1 WHERE b1.id = l1) WHERE b.id = l2;
    INSERT INTO orderitems (trans_id, parts_id, position, description, longdescription, qty, sellprice, discount, unit)
    SELECT trans_id, parts_id, 2, description, longdescription, qty, sellprice, discount, unit FROM orderitems WHERE trans_id = po;
    r := part_search_basket_revert_lxcars(l1);
    ASSERT (r->>'lines') = '2' AND (r->>'dropped') = '1' AND NOT EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l1)
       AND EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l2 AND ordered_at IS NULL), 'gleichzeitig zurück: die neuere bleibt: ' || r::text;

    -- Folgebeleg und abgeschlossene Bestellung werden nie zurückgenommen: die Bestellung und ihre Zeile bleiben
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('V1', 1, 10, NULL, 0, x.vendors[1]);
    l1 := pg_temp.k_line(sa, 'F1', 1, 5, '[]', '[{"days":0}]', NULL, NULL, x.parts[1]);
    r := part_search_basket_order_lxcars(ARRAY[l1], x.employee_id);
    po := CAST(r->>'id' AS integer);
    num := (SELECT ponumber FROM defaults);
    INSERT INTO record_links (from_table, from_id, to_table, to_id) VALUES ('oe', po, 'oe', x.oe_id) RETURNING id INTO n;
    msg := pg_temp.k_revert_msg(l1);
    ASSERT msg LIKE 'Die Bestellung % ist abgeschlossen oder hat Folgebelege und lässt sich nicht zurücknehmen.', 'Folgebeleg: abgewiesen mit der Meldung zu Folgebelegen: ' || msg;
    ASSERT EXISTS (SELECT 1 FROM oe WHERE id = po) AND EXISTS (SELECT 1 FROM orderitems WHERE trans_id = po) AND EXISTS (SELECT 1 FROM record_links WHERE id = n)
       AND EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l1 AND order_oe_id = po AND ordered_at IS NOT NULL) AND (SELECT ponumber FROM defaults) = num,
           'Folgebeleg: Bestellung, Position, Verknüpfung, Korbzeile und Nummernkreis bleiben';
    -- Gegenfall: eine Verknüpfung, die auf die Bestellung zeigt (der Auftrag davor), ist kein Folgebeleg
    DELETE FROM record_links WHERE id = n;
    INSERT INTO record_links (from_table, from_id, to_table, to_id) VALUES ('oe', x.oe_id, 'oe', po);
    msg := pg_temp.k_revert_msg(l1);
    ASSERT msg = 'ok' AND NOT EXISTS (SELECT 1 FROM oe WHERE id = po), 'Verknüpfung vom Auftrag zur Bestellung ist kein Folgebeleg: ' || msg;
    -- abgeschlossen (closed) und geliefert (delivered)
    l1 := pg_temp.k_line(sa, 'F2', 1, 5, '[]', '[{"days":0}]', NULL, NULL, x.parts[1]);
    r := part_search_basket_order_lxcars(ARRAY[l1], x.employee_id);
    po := CAST(r->>'id' AS integer);
    UPDATE oe SET closed = TRUE WHERE id = po;
    msg := pg_temp.k_revert_msg(l1);
    ASSERT msg LIKE 'Die Bestellung % ist abgeschlossen oder hat Folgebelege und lässt sich nicht zurücknehmen.', 'abgeschlossen: abgewiesen: ' || msg;
    ASSERT EXISTS (SELECT 1 FROM oe WHERE id = po) AND EXISTS (SELECT 1 FROM orderitems WHERE trans_id = po)
       AND EXISTS (SELECT 1 FROM part_search_basket_lxcars WHERE id = l1 AND order_oe_id = po AND ordered_at IS NOT NULL), 'abgeschlossen: Bestellung und Zeile bleiben';
    UPDATE oe SET closed = FALSE, delivered = TRUE WHERE id = po;
    ASSERT pg_temp.k_revert_msg(l1) LIKE '%abgeschlossen oder hat Folgebelege%' AND EXISTS (SELECT 1 FROM oe WHERE id = po), 'geliefert: abgewiesen, Bestellung bleibt';
    UPDATE oe SET delivered = FALSE WHERE id = po;
    msg := pg_temp.k_revert_msg(l1);
    ASSERT msg = 'ok' AND NOT EXISTS (SELECT 1 FROM oe WHERE id = po), 'weder abgeschlossen noch geliefert: zurückgenommen: ' || msg;

    -- Termine der Bestellung und Verknüpfungen an ihren Positionen (jede Richtung einzeln) sind danach weg, mit Auslösern und ohne
    FOREACH ws IN ARRAY ARRAY['origin', 'replica'] LOOP
        FOREACH d IN ARRAY ARRAY['from', 'to'] LOOP
            EXECUTE format('SET LOCAL session_replication_role = %L', ws);
            PERFORM pg_temp.k_reset();
            sa := pg_temp.k_src('V1', 1, 10, NULL, 0, x.vendors[1]);
            l1 := pg_temp.k_line(sa, 'T1' || ws || d, 1, 5, '[]', '[{"days":0}]', NULL, NULL, x.parts[1]);
            r := part_search_basket_order_lxcars(ARRAY[l1], x.employee_id);
            po := CAST(r->>'id' AS integer);
            SELECT min(id) INTO item_row FROM orderitems WHERE trans_id = po;
            -- zwei Termine der Bestellung und einer, der zum Auftrag gehört (bleibt)
            INSERT INTO calendar_events (title, dtstart, dtend, order_id) VALUES ('Test Termin 1', now(), now(), po), ('Test Termin 2', now(), now(), po);
            INSERT INTO calendar_events (title, dtstart, dtend, order_id) VALUES ('Test Termin Auftrag', now(), now(), x.oe_id) RETURNING id INTO n;
            -- eine Verknüpfung zwischen einer Position der Bestellung und einer Position des Auftrags, nur in einer Richtung
            IF d = 'from' THEN
                INSERT INTO record_links (from_table, from_id, to_table, to_id) VALUES ('orderitems', item_row, 'orderitems', it2) RETURNING id INTO n2;
            ELSE
                INSERT INTO record_links (from_table, from_id, to_table, to_id) VALUES ('orderitems', it2, 'orderitems', item_row) RETURNING id INTO n2;
            END IF;
            ASSERT EXISTS (SELECT 1 FROM record_links WHERE id = n2) AND (SELECT count(*) FROM calendar_events WHERE order_id = po) = 2,
                   'Aufbau (' || ws || ', ' || d || '): Verknüpfung und zwei Termine liegen vor';
            r := part_search_basket_revert_lxcars(l1);
            ASSERT (r->>'deleted') = 'true', 'Zurücknehmen (' || ws || ', ' || d || '): ' || r::text;
            ASSERT NOT EXISTS (SELECT 1 FROM calendar_events WHERE order_id = po), 'Termine der Bestellung gelöscht (' || ws || ')';
            ASSERT EXISTS (SELECT 1 FROM calendar_events WHERE id = n), 'Termin des Auftrags bleibt (' || ws || ')';
            ASSERT NOT EXISTS (SELECT 1 FROM record_links WHERE id = n2), 'Verknüpfung an der Position, Richtung ' || d || ', gelöscht (' || ws || ')';
            ASSERT EXISTS (SELECT 1 FROM orderitems WHERE id = it2), 'Position des Auftrags bleibt (' || ws || ')';
            EXECUTE 'SET LOCAL session_replication_role = origin';
        END LOOP;
    END LOOP;

    -- Zwei Bestellungen nacheinander, die erste zurücknehmen: der Nummernkreis bleibt auf der Nummer der zweiten
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('V1', 1, 10, NULL, 0, x.vendors[1]);
    sb := pg_temp.k_src('V2', 1, 20, NULL, 0, x.vendors[2]);
    l1 := pg_temp.k_line(sa, 'Nk1', 1, 5, '[]', '[{"days":0}]', NULL, NULL, x.parts[1]);
    l2 := pg_temp.k_line(sb, 'Nk2', 1, 6, '[]', '[{"days":0}]', NULL, NULL, x.parts[2]);
    num := (SELECT ponumber FROM defaults);
    r := part_search_basket_order_lxcars(ARRAY[l1], x.employee_id);
    po := CAST(r->>'id' AS integer);
    r := part_search_basket_order_lxcars(ARRAY[l2], x.employee_id);
    po2 := CAST(r->>'id' AS integer);
    ASSERT (SELECT ordnumber FROM oe WHERE id = po2) = CAST(CAST(num AS integer) + 2 AS text) AND (SELECT ponumber FROM defaults) = (SELECT ordnumber FROM oe WHERE id = po2), 'zwei Bestellnummern vergeben';
    r := part_search_basket_revert_lxcars(l1);
    ASSERT (r->>'deleted') = 'true' AND NOT EXISTS (SELECT 1 FROM oe WHERE id = po) AND EXISTS (SELECT 1 FROM oe WHERE id = po2), 'erste zurückgenommen, zweite bleibt: ' || r::text;
    ASSERT (SELECT ponumber FROM defaults) = (SELECT ordnumber FROM oe WHERE id = po2), 'Nummernkreis bleibt auf der Nummer der zweiten Bestellung';
    -- Gegenfall: die zweite zurücknehmen stellt den Nummernkreis um eins zurück
    r := part_search_basket_revert_lxcars(l2);
    ASSERT (r->>'deleted') = 'true' AND (SELECT ponumber FROM defaults) = CAST(CAST(num AS integer) + 1 AS text), 'zweite zurückgenommen: Nummernkreis um eins zurück';

    -- Menge und Preis mit Leerraum außen gelten, in der Mitte nicht
    PERFORM pg_temp.k_reset();
    sa := pg_temp.k_src('V1', 1, 10);
    FOR r IN SELECT * FROM jsonb_array_elements(jsonb_build_array(
            jsonb_build_array(' 3 ', 3), jsonb_build_array(E'3\t', 3), jsonb_build_array(E'\n 2,5 \r\n', 2.5), jsonb_build_array(E'\u00a0 4\u00a0', 4),
            jsonb_build_array(E'\u2007 5 \u202f', 5), jsonb_build_array(E'\u3000 6\u2003', 6), jsonb_build_array(E'\u000b7\u000c', 7), jsonb_build_array(' 1e1 ', 10))) LOOP
        msg := pg_temp.k_act_msg('add', jsonb_build_object('source_id', sa, 'number', 'WS' || md5(r->>0), 'qty', r->0, 'price', r->0));
        ASSERT msg = 'ok' AND (SELECT qty = CAST(r->>1 AS numeric) AND price = CAST(r->>1 AS numeric) FROM part_search_basket_lxcars WHERE number = 'WS' || md5(r->>0)),
               'Menge und Preis mit Leerraum außen: ' || (r->0)::text || ' wird ' || (r->>1) || ': ' || msg;
    END LOOP;
    FOR r IN SELECT * FROM jsonb_array_elements(jsonb_build_array('1 000', '1' || E'\t' || '0', '1' || E'\u00a0' || '0', '3 x', '- 3', '+3', ' ', E'\t', E'\u00a0 ', E'\r\n', '1 ,5')) LOOP
        msg := pg_temp.k_act_msg('add', jsonb_build_object('source_id', sa, 'number', 'WX', 'qty', r, 'price', 1));
        ASSERT msg = CASE WHEN btrim(r #>> '{}', E' \t\n\r\u00a0') = '' THEN 'ok' ELSE 'Die Menge ist ungültig.' END, 'Leerraum in der Mitte bleibt ungültig: ' || r::text || ' ' || msg;
    END LOOP;
    l1 := pg_temp.k_line(sa, 'WU', 2, 5);
    msg := pg_temp.k_act_msg('update', jsonb_build_object('id', l1, 'qty', E' 4,5\t'));
    ASSERT msg = 'ok' AND (SELECT qty = 4.5 FROM part_search_basket_lxcars WHERE id = l1), 'Menge ändern mit Leerraum: ' || msg;
    msg := pg_temp.k_act_msg('update', jsonb_build_object('id', l1, 'qty', E'\t\u00a0'));
    ASSERT msg = 'ok' AND (SELECT qty = 4.5 FROM part_search_basket_lxcars WHERE id = l1), 'nur Leerraum beim Ändern gilt als leer, die Menge bleibt: ' || msg;
    msg := pg_temp.k_act_msg('update', jsonb_build_object('id', l1, 'qty', '4 5'));
    ASSERT msg = 'Die Menge ist ungültig.' AND (SELECT qty = 4.5 FROM part_search_basket_lxcars WHERE id = l1), 'Leerraum in der Mitte beim Ändern: ' || msg;
    msg := pg_temp.k_act_msg('add', jsonb_build_object('source_id', sa, 'number', 'WP', 'qty', 1, 'price', ' 9999999,99 '));
    ASSERT msg = 'ok', 'Preis an der Grenze mit Leerraum: ' || msg;
    msg := pg_temp.k_act_msg('add', jsonb_build_object('source_id', sa, 'number', 'WP', 'qty', 1, 'price', E'\t10000000 '));
    ASSERT msg = 'Der Preis ist zu groß: höchstens 9.999.999,99 sind möglich.', 'Preis über der Grenze mit Leerraum: ' || msg;
    msg := pg_temp.k_act_msg('add', jsonb_build_object('source_id', sa, 'number', 'WP2', 'qty', 1, 'price', '1 000'));
    ASSERT msg = 'ok' AND (SELECT price IS NULL FROM part_search_basket_lxcars WHERE number = 'WP2'), 'Preis mit Leerraum in der Mitte bleibt leer';

    RAISE NOTICE 'ok    Zurücknehmen: ausdrücklich löschen, Folgebelege, Termine, Nummernkreis, doppelt offene Position, Leerraum um Mengen';
END
$test$;

ROLLBACK;
\echo Alles in Ordnung
