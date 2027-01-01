-- company_schema.sql
-- Tabellen für das public-Schema (Company-Datenbank)

-- ============================================================================
-- ERWEITERUNGEN (EXTENSIONS)
-- ============================================================================
--
-- Erweiterungen sind eigenständige Module mit eigenem Schema unter
-- backend/upstall/<name>/, eigenem Backend unter backend/api/<name>/ und
-- eigenem Frontend unter src/features/<name>/. Mehrere Erweiterungen können
-- gleichzeitig aktiv sein. Der Name entspricht dem Verzeichnisnamen.
--
-- Nicht zu verwechseln mit den Features (feature_anpr, feature_nvr,
-- feature_datev, ...): das sind einfache Ein-/Aus-Schalter innerhalb
-- bestehender Funktionen und liegen weiterhin in defaults_oserp bzw. defaults.

CREATE TABLE extensions_oserp (
    id integer NOT NULL GENERATED ALWAYS AS IDENTITY,
    extension TEXT NOT NULL,
    active BOOL NOT NULL DEFAULT true,
    itime TIMESTAMP WITHOUT TIME ZONE DEFAULT now(),
    mtime TIMESTAMP WITHOUT TIME ZONE
);

COMMENT ON TABLE extensions_oserp IS 'Aktivierte Erweiterungen (Module wie LxCars)';
COMMENT ON COLUMN extensions_oserp.id IS 'Primärschlüssel (automatisch generiert)';
COMMENT ON COLUMN extensions_oserp.extension IS 'Name der Erweiterung, entspricht dem Verzeichnis unter backend/upstall/';
COMMENT ON COLUMN extensions_oserp.active IS 'Erweiterung aktiviert (true) oder deaktiviert (false)';
COMMENT ON COLUMN extensions_oserp.itime IS 'Zeitstempel der Erstellung';
COMMENT ON COLUMN extensions_oserp.mtime IS 'Zeitstempel der letzten Änderung';

CREATE UNIQUE INDEX idx_extensions_oserp_extension ON extensions_oserp(extension);

-- Migration: früher lag genau eine Erweiterung als Textwert in
-- defaults_oserp.key = 'features'. Der Wert wird einmalig übernommen,
-- danach sind diese Statements wirkungslos (idempotent).
INSERT INTO extensions_oserp (extension, active)
SELECT trim(value), true
FROM defaults_oserp
WHERE key = 'features' AND trim(COALESCE(value, '')) <> ''
ON CONFLICT (extension) DO NOTHING;

DELETE FROM defaults_oserp WHERE key = 'features';

DROP TABLE IF EXISTS features_oserp;

-- ============================================================================
-- EMPLOYEE CONFIGURATION
-- ============================================================================

CREATE TABLE employee_config_oserp (
    id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    employee_id integer NOT NULL,
    key text NOT NULL, -- sollte besser config_key heißen!!
    value text,
    itime timestamp without time zone NOT NULL DEFAULT now(),
    mtime timestamp without time zone,
    CONSTRAINT employee_config_employee_key_unique UNIQUE (employee_id, key)
);

COMMENT ON TABLE employee_config_oserp IS 'Benutzer-spezifische Konfigurationen und Einstellungen';
COMMENT ON COLUMN employee_config_oserp.id IS 'Primärschlüssel (automatisch generiert)';
COMMENT ON COLUMN employee_config_oserp.employee_id IS 'Referenz zum Mitarbeiter';
COMMENT ON COLUMN employee_config_oserp.key IS 'Konfigurations-Schlüssel (z.B. saved_sql_queries)';
COMMENT ON COLUMN employee_config_oserp.value IS 'Konfigurations-Wert (oft JSON)';
COMMENT ON COLUMN employee_config_oserp.itime IS 'Zeitstempel der Erstellung';
COMMENT ON COLUMN employee_config_oserp.mtime IS 'Zeitstempel der letzten Änderung';

-- ============================================================================
-- DEFAULT SETTINGS
-- ============================================================================

CREATE TABLE defaults_oserp (
    "key" text PRIMARY KEY,
    value text,
    itime timestamp without time zone DEFAULT now(),
    mtime timestamp without time zone
);

COMMENT ON TABLE defaults_oserp IS 'Globale System-Einstellungen und Standardwerte';
COMMENT ON COLUMN defaults_oserp.key IS 'Einstellungs-Schlüssel';
COMMENT ON COLUMN defaults_oserp.value IS 'Einstellungs-Wert';
COMMENT ON COLUMN defaults_oserp.itime IS 'Zeitstempel der Erstellung';
COMMENT ON COLUMN defaults_oserp.mtime IS 'Zeitstempel der letzten Änderung';

-- ============================================================================
-- GERMAN BANK CODES (BLZ)
-- ============================================================================

CREATE TABLE blz_de (
    blz             char(8) PRIMARY KEY,
    is_main         char(1)    NOT NULL,
    name            text,
    plz             text,
    ort             text,
    kurzname        text,
    pan             text,
    bic             text,
    pz_verfahren    text,
    datensatz_nr    text,
    aenderung       char(1),
    loeschung_flag  char(1),
    nachfolge_blz   char(8)
);

COMMENT ON TABLE blz_de IS 'Deutsche Bankleitzahlen (nur hauptführende BLZ)';
COMMENT ON COLUMN blz_de.blz IS 'Bankleitzahl (8-stellig)';
COMMENT ON COLUMN blz_de.is_main IS '1=bankleitzahlführend, 2=sonst';
COMMENT ON COLUMN blz_de.name IS 'Name der Bank';
COMMENT ON COLUMN blz_de.plz IS 'Postleitzahl';
COMMENT ON COLUMN blz_de.ort IS 'Ort';
COMMENT ON COLUMN blz_de.kurzname IS 'Kurzname der Bank';
COMMENT ON COLUMN blz_de.pan IS 'PAN (Primary Account Number)';
COMMENT ON COLUMN blz_de.bic IS 'BIC (Bank Identifier Code)';
COMMENT ON COLUMN blz_de.pz_verfahren IS 'Prüfziffer-Verfahren';
COMMENT ON COLUMN blz_de.datensatz_nr IS 'Datensatznummer';
COMMENT ON COLUMN blz_de.aenderung IS 'Änderungskennzeichen';
COMMENT ON COLUMN blz_de.loeschung_flag IS 'Löschungskennzeichen';
COMMENT ON COLUMN blz_de.nachfolge_blz IS 'Nachfolge-Bankleitzahl';

-- ============================================================================
-- SQL QUERY HISTORY
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.sql_query_history (
    id SERIAL PRIMARY KEY,
    user_id INTEGER NOT NULL,
    query TEXT NOT NULL,
    execution_time NUMERIC(10,2),
    row_count INTEGER,
    itime TIMESTAMP WITHOUT TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    database_type VARCHAR(20) DEFAULT 'company' NOT NULL
);

-- Indizes für Performance
CREATE INDEX IF NOT EXISTS idx_sql_query_history_user_id
    ON public.sql_query_history(user_id);

CREATE INDEX IF NOT EXISTS idx_sql_query_history_itime
    ON public.sql_query_history(itime DESC);

CREATE INDEX IF NOT EXISTS idx_sql_query_history_database_type
    ON public.sql_query_history(database_type);

-- Kommentare
COMMENT ON TABLE public.sql_query_history IS 'Speichert erfolgreiche SQL-Queries aus dem SQL-Tool';
COMMENT ON COLUMN public.sql_query_history.id IS 'Primärschlüssel';
COMMENT ON COLUMN public.sql_query_history.user_id IS 'Referenz zum User der den Query ausgeführt hat';
COMMENT ON COLUMN public.sql_query_history.query IS 'Der ausgeführte SQL-Query';
COMMENT ON COLUMN public.sql_query_history.execution_time IS 'Ausführungszeit in Millisekunden';
COMMENT ON COLUMN public.sql_query_history.row_count IS 'Anzahl betroffener/zurückgegebener Zeilen';
COMMENT ON COLUMN public.sql_query_history.itime IS 'Zeitstempel der Query-Ausführung';
COMMENT ON COLUMN public.sql_query_history.database_type IS 'Datenbank-Typ: company oder auth';

-- ============================================================================
-- FIRSTNAME TO GENDER
-- ============================================================================

CREATE TABLE firstnametogender (
    gender character(1) COLLATE pg_catalog."default" NOT NULL,
    firstname text COLLATE pg_catalog."default" NOT NULL,
    CONSTRAINT firstnametogender_pkey PRIMARY KEY (firstname)
);

-- ============================================================================
-- CUSTOMER EXTENSION
-- ============================================================================

CREATE TABLE customer_ext (
    id INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    customer_id INTEGER NOT NULL,
    phone_numbers JSONB,
    phone_labels JSONB,
    emails JSONB,
    urls JSONB,
    keywords TEXT,
    ustid_check JSONB,
    telegram_chat_id TEXT,
    reach_channel    TEXT,
    reach_failed     TEXT,
    reach_at         TIMESTAMPTZ,
    itime TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    mtime TIMESTAMP WITHOUT TIME ZONE,
    CONSTRAINT customer_ext_customer_id_unique UNIQUE (customer_id)
);

COMMENT ON TABLE customer_ext IS 'Erweiterte Kontaktdaten für Kunden (Telefonnummern, Bezeichnungen, E-Mails)';
COMMENT ON COLUMN customer_ext.id IS 'Primärschlüssel (automatisch generiert)';
COMMENT ON COLUMN customer_ext.customer_id IS 'Referenz zum Kunden';
COMMENT ON COLUMN customer_ext.phone_numbers IS 'JSON-Array mit Telefonnummern';
COMMENT ON COLUMN customer_ext.ustid_check IS 'Letzte USt-IdNr.-Bestätigung (eVatR/VIES) als Nachweis-Kurzfassung, Details in ustid_check_log';
COMMENT ON COLUMN customer_ext.phone_labels IS 'JSON-Array mit Bezeichnungen für Telefonnummern';
COMMENT ON COLUMN customer_ext.emails IS 'JSON-Array mit E-Mail-Adressen [{label, email}]';
COMMENT ON COLUMN customer_ext.urls IS 'JSON-Array mit Web-Adressen [{label, url}]';
COMMENT ON COLUMN customer_ext.telegram_chat_id IS 'Telegram-Chat-ID des Kunden; wird gesetzt, wenn der Kunde dem Firmen-Bot seine Rufnummer teilt (Rundschreiben)';
COMMENT ON COLUMN customer_ext.reach_channel IS 'Gelernt: Messenger, über den der Kunde zuletzt erreicht wurde (whatsapp | telegram | sms) – wird bei der Kanalwahl bevorzugt';
COMMENT ON COLUMN customer_ext.reach_failed IS 'Gelernt: Messenger, der zuletzt gescheitert ist – wird nachrangig gewählt';
COMMENT ON COLUMN customer_ext.itime IS 'Zeitstempel der Erstellung';
COMMENT ON COLUMN customer_ext.mtime IS 'Zeitstempel der letzten Änderung';

-- Index für schnelleren Zugriff
CREATE INDEX idx_customer_ext_customer_id ON customer_ext(customer_id);

-- ============================================================================
-- VENDOR EXTENSION
-- ============================================================================

CREATE TABLE vendor_ext (
    id INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    vendor_id INTEGER NOT NULL,
    phone_numbers JSONB,
    phone_labels JSONB,
    emails JSONB,
    urls JSONB,
    keywords TEXT,
    ustid_check JSONB,
    telegram_chat_id TEXT,
    reach_channel    TEXT,
    reach_failed     TEXT,
    reach_at         TIMESTAMPTZ,
    itime TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    mtime TIMESTAMP WITHOUT TIME ZONE,
    CONSTRAINT vendor_ext_vendor_id_unique UNIQUE (vendor_id)
);

COMMENT ON TABLE vendor_ext IS 'Erweiterte Kontaktdaten für Lieferanten (Telefonnummern, Bezeichnungen, E-Mails)';
COMMENT ON COLUMN vendor_ext.id IS 'Primärschlüssel (automatisch generiert)';
COMMENT ON COLUMN vendor_ext.vendor_id IS 'Referenz zum Lieferanten';
COMMENT ON COLUMN vendor_ext.phone_numbers IS 'JSON-Array mit Telefonnummern';
COMMENT ON COLUMN vendor_ext.phone_labels IS 'JSON-Array mit Bezeichnungen für Telefonnummern';
COMMENT ON COLUMN vendor_ext.emails IS 'JSON-Array mit E-Mail-Adressen [{label, email}]';
COMMENT ON COLUMN vendor_ext.urls IS 'JSON-Array mit Web-Adressen [{label, url}]';
COMMENT ON COLUMN vendor_ext.telegram_chat_id IS 'Telegram-Chat-ID des Lieferanten (siehe customer_ext.telegram_chat_id)';
COMMENT ON COLUMN vendor_ext.reach_channel IS 'Gelernt: zuletzt erfolgreicher Messenger (siehe customer_ext.reach_channel)';
COMMENT ON COLUMN vendor_ext.itime IS 'Zeitstempel der Erstellung';
COMMENT ON COLUMN vendor_ext.mtime IS 'Zeitstempel der letzten Änderung';

-- Index für schnelleren Zugriff
CREATE INDEX idx_vendor_ext_vendor_id ON vendor_ext(vendor_id);

--- ============================================================================
--- CRM TELEFONIE HISTORIE
--- ============================================================================

CREATE TABLE crmti (
    crmti_id        integer NOT NULL GENERATED ALWAYS AS IDENTITY,
    crmti_init_time timestamptz DEFAULT now(),
    crmti_end_time  timestamptz DEFAULT now(),
    crmti_src       text,
    crmti_dst       text,
    crmti_caller_id integer,
    crmti_caller_typ char(1),
    crmti_direction text,
    crmti_status    text,
    crmti_number    text,
    unique_call_id  text,

    CONSTRAINT crmti_pkey PRIMARY KEY (crmti_id)
);

DROP INDEX IF EXISTS crmti_unique_call_id_idx;

-- Kürzt eine Telefonnummer von rechts auf n Stellen
-- (früher für den Nummernvergleich in SucheNummer; seit dem vollständigen
-- Vergleich über telnummer_formen dort nicht mehr verwendet)
CREATE OR REPLACE FUNCTION kuerze(integer, text)
    RETURNS text
    LANGUAGE plpgsql
AS $function$
    DECLARE
        laenge INT;
    BEGIN
        laenge = length( $2 );
        IF laenge <= $1 THEN
            RETURN $2;
        ELSE
            RETURN substring( $2, laenge  - $1 + 1 );
        END IF;
    END;
$function$;

-- Landesvorwahl der Firma ohne + und ohne 00 (z. B. '49'); dieselbe Einstellung
-- wie beim Abgleich der WhatsApp-Nummern.
CREATE OR REPLACE FUNCTION telnummer_landesvorwahl()
    RETURNS text
    LANGUAGE sql
    STABLE
AS $function$
    SELECT COALESCE(NULLIF(regexp_replace(COALESCE((SELECT value FROM defaults_oserp WHERE key = 'whatsapp_country_code'), ''), '[^0-9]', '', 'g'), ''), '49');
$function$;

-- Bringt eine Telefonnummer in die internationale Form ohne + und ohne 00
-- (Landesvorwahl + Nummer ohne führende 0), damit Nummern VOLLSTÄNDIG verglichen
-- werden können:
--   +49 3435 804000, 0049 3435 804000, 03435 804000  →  {493435804000}
-- Steht weder + noch 0 davor, ist nicht erkennbar, ob die Landesvorwahl schon
-- enthalten ist (WhatsApp liefert 49171…) oder nur die 0 fehlt (3435 804000);
-- dann gelten beide Lesarten:
--   3435 804000  →  {3435804000, 493435804000}
-- Zwei Nummern sind gleich, wenn sich ihre Lesarten überschneiden (Operator &&).
-- Ohne Ziffern: leeres Array, passt auf nichts.
CREATE OR REPLACE FUNCTION telnummer_formen(nummer text, landesvorwahl text)
    RETURNS text[]
    LANGUAGE plpgsql
    IMMUTABLE
AS $function$
    DECLARE
        d text;
    BEGIN
        d := regexp_replace(regexp_replace(btrim(COALESCE(nummer, '')), '^\+', '00'), '[^0-9]', '', 'g');
        IF d LIKE '00%' THEN
            d := substr(d, 3);
            IF d = '' THEN RETURN ARRAY[]::text[]; END IF;
            RETURN ARRAY[d];
        ELSIF d LIKE '0%' THEN
            d := substr(d, 2);
            IF d = '' THEN RETURN ARRAY[]::text[]; END IF;
            RETURN ARRAY[landesvorwahl || d];
        ELSIF d = '' THEN
            RETURN ARRAY[]::text[];
        END IF;
        RETURN ARRAY[d, landesvorwahl || d];
    END;
$function$;

-- Sucht zu einer eingehenden/ausgehenden Telefonnummer den passenden Namen.
-- Durchsucht Kunden, Lieferanten, Kontakte sowie die zusätzlichen Nummern in den
-- JSON-Spalten von customer_ext und vendor_ext, in dieser Reihenfolge (rang).
-- Rueckgabe: record (id, name, typ); typ = C=Kunde, V=Lieferant, K=Kontakt,
-- Y=nicht numerisch, X=nicht gefunden. id=0 bei Y/X.
--
-- Verglichen wird die VOLLSTÄNDIGE Nummer (telnummer_formen). Die frühere Fassung
-- schnitt die längere Nummer von links auf die Länge der kürzeren ab; dadurch
-- galt 033435 804000 als Treffer für 03435 804000, und kurze gespeicherte
-- Nummern passten auf fast jeden Anrufer.
CREATE OR REPLACE FUNCTION suchenummer(text)
    RETURNS record
    LANGUAGE plpgsql
AS $function$
    DECLARE
        telnum ALIAS FOR $1;
        result record;
        cc text;
        formen text[];
    BEGIN
        IF telnum !~ '[0-9]' THEN
            SELECT INTO result 0 AS id, telnum AS name, 'Y'::char AS typ;
            return result;
        END IF;
        cc := telnummer_landesvorwahl();
        formen := telnummer_formen(telnum, cc);
        SELECT INTO result q.id, q.name, q.typ FROM (
            SELECT  1 AS rang, id, name::text AS name, 'C'::char AS typ, phone AS nummer FROM customer WHERE phone ~ '[0-9]'
            UNION ALL
            SELECT  2, id, name::text, 'C'::char, fax FROM customer WHERE fax ~ '[0-9]'
            UNION ALL
            -- Zusätzliche Telefonnummern aus customer_ext (JSON-Array [{"label":..,"number":..}])
            SELECT  3, c.id, c.name::text, 'C'::char, e.elem->>'number'
              FROM customer_ext ce JOIN customer c ON c.id = ce.customer_id
             CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(ce.phone_numbers) = 'array' THEN ce.phone_numbers ELSE '[]'::jsonb END) AS e(elem)
             WHERE (e.elem->>'number') ~ '[0-9]'
            UNION ALL
            SELECT  4, id, name::text, 'V'::char, phone FROM vendor WHERE phone ~ '[0-9]'
            UNION ALL
            SELECT  5, id, name::text, 'V'::char, fax FROM vendor WHERE fax ~ '[0-9]'
            UNION ALL
            -- Zusätzliche Telefonnummern aus vendor_ext (JSON-Array [{"label":..,"number":..}])
            SELECT  6, v.id, v.name::text, 'V'::char, e.elem->>'number'
              FROM vendor_ext ve JOIN vendor v ON v.id = ve.vendor_id
             CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(ve.phone_numbers) = 'array' THEN ve.phone_numbers ELSE '[]'::jsonb END) AS e(elem)
             WHERE (e.elem->>'number') ~ '[0-9]'
            UNION ALL
            SELECT  7, cp_id, (cp_givenname||' '||cp_name)::text, 'K'::char, cp_phone1 FROM contacts WHERE cp_phone1 ~ '[0-9]'
            UNION ALL
            SELECT  8, cp_id, (cp_givenname||' '||cp_name)::text, 'K'::char, cp_phone2 FROM contacts WHERE cp_phone2 ~ '[0-9]'
            UNION ALL
            SELECT  9, cp_id, (cp_givenname||' '||cp_name)::text, 'K'::char, cp_mobile1 FROM contacts WHERE cp_mobile1 ~ '[0-9]'
            UNION ALL
            SELECT 10, cp_id, (cp_givenname||' '||cp_name)::text, 'K'::char, cp_mobile2 FROM contacts WHERE cp_mobile2 ~ '[0-9]'
            UNION ALL
            SELECT 11, cp_id, (cp_givenname||' '||cp_name)::text, 'K'::char, cp_privatphone FROM contacts WHERE cp_privatphone ~ '[0-9]'
            UNION ALL
            SELECT 12, cp_id, (cp_givenname||' '||cp_name)::text, 'K'::char, cp_fax FROM contacts WHERE cp_fax ~ '[0-9]'
        ) AS q
        WHERE q.name <> '' AND telnummer_formen(q.nummer, cc) && formen
        ORDER BY q.rang, q.id
        LIMIT 1;
        IF FOUND THEN return result; END IF;
        SELECT INTO result 0 AS id, telnum AS name, 'X'::char AS typ;
        return result;
    END;
$function$;

CREATE OR REPLACE FUNCTION callin(
    text,
    text,
    text)
    RETURNS text
    LANGUAGE 'plpgsql'
    COST 100
    VOLATILE PARALLEL UNSAFE
AS $BODY$
DECLARE
    src ALIAS FOR $1;
    dst ALIAS FOR $2;
    unique_call_id ALIAS FOR $3;
    result record;
    new_row crmti%rowtype;

BEGIN
    result := SucheNummer( src );
    INSERT INTO crmti ( crmti_src, crmti_caller_id, crmti_caller_typ, crmti_dst, crmti_direction, crmti_number, unique_call_id  ) VALUES ( result.name, result.id, result.typ, dst, 'E', src, unique_call_id  ) RETURNING * INTO new_row;

    PERFORM pg_notify('crmti_change', to_json(new_row)::TEXT);

    IF result.typ != 'X' THEN
        insert into telcall ( calldate, bezug, cause, caller_id, kontakt, inout ) values ( CURRENT_TIMESTAMP, 0, 'Eingehender Anruf zu[r|m] '||dst, result.id, 'T','i' );
    END IF;
    IF result.id = 0 THEN
        return NULL;
    ELSE
        return result.name;
    END IF;
END;
$BODY$;

CREATE OR REPLACE FUNCTION callout(
    text,
    text,
    text)
    RETURNS text
    LANGUAGE 'plpgsql'
    COST 100
    VOLATILE PARALLEL UNSAFE
AS $BODY$
    -- Für ausgehende Anrufe
    DECLARE
        src ALIAS FOR $1;
        dst ALIAS FOR $2;
        unique_call_id ALIAS FOR $3;
        result record;
        new_row crmti%rowtype;
    BEGIN
        result := SucheNummer( dst );
        INSERT INTO crmti ( crmti_src, crmti_dst, crmti_caller_typ, crmti_caller_id, crmti_direction, crmti_number, unique_call_id ) VALUES ( src, result.name, result.typ, result.id, 'A', dst, unique_call_id ) RETURNING * INTO new_row;

        PERFORM pg_notify('crmti_change', to_json(new_row)::TEXT);

        -- Hinweis: Früher wurde hier die Anrufhistorie auf die letzten 512
        -- Zeilen gekürzt (DELETE FROM crmti WHERE crmti_id < new_row.crmti_id - 512).
        -- Das löschte bei jedem ausgehenden Anruf ältere Anrufe aller Kunden —
        -- die Historie bleibt jetzt vollständig erhalten.
        IF result.typ != 'X' THEN
            INSERT INTO telcall ( calldate, bezug, cause, caller_id, kontakt, inout ) values ( CURRENT_TIMESTAMP, 0, 'Ausgehender Anruf vo[n|m] '||src, result.id, 'T', 'o' );
        END IF;
        return '1';
    END;
$BODY$;

-- Schreibt den Anruf-Status (Asterisk DIALSTATUS) in die crmti-Zeile.
-- Wird aus extensions.ael NACH dem Dial() via ODBC_CALLSTATUS aufgerufen, da der
-- DIALSTATUS erst nach dem Wählversuch feststeht (CallIn/CallOut laufen davor).
-- Status ANSWER (DIALSTATUS) bedeutet angenommen, alles andere: nicht angenommen (eingehend verpasst bzw.
-- ausgehend nicht erreicht) — das Frontend färbt solche Anrufe rot.
-- Das erneute pg_notify aktualisiert Anrufliste/Info-Bar in Echtzeit.
CREATE OR REPLACE FUNCTION callstatus(
    text,
    text)
    RETURNS text
    LANGUAGE 'plpgsql'
    COST 100
    VOLATILE PARALLEL UNSAFE
AS $BODY$
    DECLARE
        p_call_id ALIAS FOR $1;
        p_status  ALIAS FOR $2;
        new_row crmti%rowtype;
    BEGIN
        UPDATE crmti SET crmti_status = p_status
         WHERE crmti.unique_call_id = p_call_id
         RETURNING * INTO new_row;
        IF FOUND THEN
            PERFORM pg_notify('crmti_change', to_json(new_row)::TEXT);
        END IF;
        return p_status;
    END;
$BODY$;

-- ============================================================================
-- FEIERTAGE
-- ============================================================================
-- Gesetzliche Feiertage je Bundesland, übliche freie Tage zum Zuschalten und
-- eigene Tage der Firma (Firmenkonfiguration → Telefon → Feiertage). Die
-- Termine rechnet die Datenbank selbst aus, für jedes Jahr und ohne Netz —
-- so kann auch die Telefonanlage bei jedem Anruf danach fragen.
--
-- Reihenfolge beachten: Dieser Block steht vor der Telefonie, weil deren
-- Funktionen is_holiday() aufrufen.

CREATE TABLE IF NOT EXISTS holiday_region (
    code text NOT NULL,
    name text NOT NULL,
    CONSTRAINT holiday_region_pkey PRIMARY KEY (code)
);

COMMENT ON TABLE holiday_region IS 'Bundesländer mit eigenen gesetzlichen Feiertagen';
COMMENT ON COLUMN holiday_region.code IS 'Kürzel nach ISO 3166-2 ohne Landesteil, etwa BB';
COMMENT ON COLUMN holiday_region.name IS 'Name, wie ihn zipcode_location_oserp.bundesland führt';

INSERT INTO holiday_region (code, name) VALUES
    ('BW', 'Baden-Württemberg'), ('BY', 'Bayern'), ('BE', 'Berlin'), ('BB', 'Brandenburg'),
    ('HB', 'Bremen'), ('HH', 'Hamburg'), ('HE', 'Hessen'), ('MV', 'Mecklenburg-Vorpommern'),
    ('NI', 'Niedersachsen'), ('NW', 'Nordrhein-Westfalen'), ('RP', 'Rheinland-Pfalz'), ('SL', 'Saarland'),
    ('SN', 'Sachsen'), ('ST', 'Sachsen-Anhalt'), ('SH', 'Schleswig-Holstein'), ('TH', 'Thüringen')
ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name;

CREATE TABLE IF NOT EXISTS holiday_rule (
    id            integer NOT NULL GENERATED ALWAYS AS IDENTITY,
    key           text,
    name          text NOT NULL,
    month         smallint CHECK (month BETWEEN 1 AND 12),
    day           smallint CHECK (day BETWEEN 1 AND 31),
    weekday       smallint CHECK (weekday BETWEEN 1 AND 7),
    easter_offset smallint,
    only_year     smallint,
    year_from     smallint,
    year_until    smallint,
    regions       text[],
    legal         boolean NOT NULL DEFAULT true,
    active        boolean,
    itime         timestamp without time zone NOT NULL DEFAULT now(),
    mtime         timestamp without time zone,
    CONSTRAINT holiday_rule_pkey PRIMARY KEY (id),
    CONSTRAINT holiday_rule_key_key UNIQUE (key),
    CONSTRAINT holiday_rule_source_check CHECK (
        (easter_offset IS NOT NULL AND month IS NULL AND day IS NULL AND weekday IS NULL)
        OR (easter_offset IS NULL AND month IS NOT NULL AND day IS NOT NULL)),
    CONSTRAINT holiday_rule_day_in_month_check CHECK (
        day <= CASE WHEN month = 2 THEN 29 WHEN month IN (4, 6, 9, 11) THEN 30 ELSE 31 END)
);

COMMENT ON TABLE holiday_rule IS 'Feiertage als Regeln: mitgelieferte (key gesetzt) und eigene Tage der Firma (key leer)';
COMMENT ON COLUMN holiday_rule.key IS 'Fester Schlüssel einer mitgelieferten Regel; NULL = eigener Tag der Firma';
COMMENT ON COLUMN holiday_rule.month IS 'Fester Tag: Monat';
COMMENT ON COLUMN holiday_rule.day IS 'Fester Tag: Tag im Monat';
COMMENT ON COLUMN holiday_rule.weekday IS 'Zusammen mit month und day: der letzte solche Wochentag (1 = Montag … 7 = Sonntag) am oder vor diesem Datum';
COMMENT ON COLUMN holiday_rule.easter_offset IS 'Beweglicher Tag: Abstand zum Ostersonntag in Tagen (statt month und day)';
COMMENT ON COLUMN holiday_rule.only_year IS 'Einmaliger Tag nur in diesem Jahr; NULL = jedes Jahr';
COMMENT ON COLUMN holiday_rule.year_from IS 'Erstes Jahr, in dem die Regel gilt; NULL = ohne Beginn';
COMMENT ON COLUMN holiday_rule.year_until IS 'Letztes Jahr, in dem die Regel gilt; NULL = ohne Ende';
COMMENT ON COLUMN holiday_rule.regions IS 'Kürzel der Bundesländer (holiday_region.code), in denen die Regel gilt; NULL = bundesweit';
COMMENT ON COLUMN holiday_rule.legal IS 'Gesetzlicher Feiertag im ganzen Land bzw. Bundesland; false = üblicher freier Tag, nur in Teilen des Bundeslands oder eigener Tag';
COMMENT ON COLUMN holiday_rule.active IS 'Wahl der Firma: zählt der Tag als Feiertag; NULL = Vorgabe (gesetzliche gelten, übrige nicht)';

-- Mitgelieferte Regeln; regions leer = bundesweit. Heiligabend und Silvester
-- sind keine gesetzlichen Feiertage, zählen aber von Anfang an mit (active),
-- weil die meisten Betriebe dann geschlossen haben. Die Wahl der Firma (active)
-- bleibt bei jedem Update stehen; geschrieben wird nur, was sich geändert hat.
-- Jede Zeile braucht einen eigenen Schlüssel, auch wenn derselbe Tag in zwei
-- Ländergruppen seit verschiedenen Jahren gilt.
INSERT INTO holiday_rule (key, name, month, day, weekday, easter_offset, only_year, year_from, regions, legal, active) VALUES
    ('new_year', 'Neujahr', 1, 1, NULL, NULL, NULL, NULL, NULL, true, NULL),
    ('epiphany', 'Heilige Drei Könige', 1, 6, NULL, NULL, NULL, NULL, '{BW,BY,ST}', true, NULL),
    ('womens_day_be', 'Internationaler Frauentag', 3, 8, NULL, NULL, NULL, 2019, '{BE}', true, NULL),
    ('womens_day_mv', 'Internationaler Frauentag', 3, 8, NULL, NULL, NULL, 2023, '{MV}', true, NULL),
    ('good_friday', 'Karfreitag', NULL, NULL, NULL, -2, NULL, NULL, NULL, true, NULL),
    ('easter_sunday', 'Ostersonntag', NULL, NULL, NULL, 0, NULL, NULL, '{BB}', true, NULL),
    ('easter_monday', 'Ostermontag', NULL, NULL, NULL, 1, NULL, NULL, NULL, true, NULL),
    ('labour_day', 'Tag der Arbeit', 5, 1, NULL, NULL, NULL, NULL, NULL, true, NULL),
    ('liberation_day_2025', 'Tag der Befreiung', 5, 8, NULL, NULL, 2025, NULL, '{BE}', true, NULL),
    ('ascension_day', 'Christi Himmelfahrt', NULL, NULL, NULL, 39, NULL, NULL, NULL, true, NULL),
    ('whit_sunday', 'Pfingstsonntag', NULL, NULL, NULL, 49, NULL, NULL, '{BB}', true, NULL),
    ('whit_monday', 'Pfingstmontag', NULL, NULL, NULL, 50, NULL, NULL, NULL, true, NULL),
    ('corpus_christi', 'Fronleichnam', NULL, NULL, NULL, 60, NULL, NULL, '{BW,BY,HE,NW,RP,SL}', true, NULL),
    ('uprising_day_2028', 'Jahrestag des Volksaufstands von 1953', 6, 17, NULL, NULL, 2028, NULL, '{BE}', true, NULL),
    ('assumption_day', 'Mariä Himmelfahrt', 8, 15, NULL, NULL, NULL, NULL, '{SL}', true, NULL),
    ('world_childrens_day', 'Weltkindertag', 9, 20, NULL, NULL, NULL, 2019, '{TH}', true, NULL),
    ('german_unity_day', 'Tag der Deutschen Einheit', 10, 3, NULL, NULL, NULL, NULL, NULL, true, NULL),
    ('reformation_day', 'Reformationstag', 10, 31, NULL, NULL, NULL, NULL, '{BB,MV,SN,ST,TH}', true, NULL),
    ('reformation_day_north', 'Reformationstag', 10, 31, NULL, NULL, NULL, 2018, '{HB,HH,NI,SH}', true, NULL),
    ('all_saints_day', 'Allerheiligen', 11, 1, NULL, NULL, NULL, NULL, '{BW,BY,NW,RP,SL}', true, NULL),
    ('repentance_day', 'Buß- und Bettag', 11, 22, 3, NULL, NULL, NULL, '{SN}', true, NULL),
    ('christmas_day', '1. Weihnachtstag', 12, 25, NULL, NULL, NULL, NULL, NULL, true, NULL),
    ('boxing_day', '2. Weihnachtstag', 12, 26, NULL, NULL, NULL, NULL, NULL, true, NULL),
    ('carnival_monday', 'Rosenmontag', NULL, NULL, NULL, -48, NULL, NULL, NULL, false, NULL),
    ('shrove_tuesday', 'Faschingsdienstag', NULL, NULL, NULL, -47, NULL, NULL, NULL, false, NULL),
    ('corpus_christi_local', 'Fronleichnam', NULL, NULL, NULL, 60, NULL, NULL, '{SN,TH}', false, NULL),
    ('augsburg_peace_festival', 'Augsburger Friedensfest', 8, 8, NULL, NULL, NULL, NULL, '{BY}', false, NULL),
    ('assumption_day_local', 'Mariä Himmelfahrt', 8, 15, NULL, NULL, NULL, NULL, '{BY}', false, NULL),
    ('christmas_eve', 'Heiligabend', 12, 24, NULL, NULL, NULL, NULL, NULL, false, true),
    ('new_years_eve', 'Silvester', 12, 31, NULL, NULL, NULL, NULL, NULL, false, true)
ON CONFLICT (key) DO UPDATE
   SET name = EXCLUDED.name, month = EXCLUDED.month, day = EXCLUDED.day, weekday = EXCLUDED.weekday,
       easter_offset = EXCLUDED.easter_offset, only_year = EXCLUDED.only_year, year_from = EXCLUDED.year_from,
       regions = EXCLUDED.regions, legal = EXCLUDED.legal, mtime = now()
 WHERE (holiday_rule.name, holiday_rule.month, holiday_rule.day, holiday_rule.weekday, holiday_rule.easter_offset,
        holiday_rule.only_year, holiday_rule.year_from, holiday_rule.regions, holiday_rule.legal)
       IS DISTINCT FROM
       (EXCLUDED.name, EXCLUDED.month, EXCLUDED.day, EXCLUDED.weekday, EXCLUDED.easter_offset,
        EXCLUDED.only_year, EXCLUDED.year_from, EXCLUDED.regions, EXCLUDED.legal);

-- Ostersonntag eines Jahres im gregorianischen Kalender (Verfahren nach
-- Meeus/Jones/Butcher, nur ganzzahlige Rechnung)
CREATE OR REPLACE FUNCTION easter_sunday(p_year integer)
    RETURNS date
    LANGUAGE plpgsql
    IMMUTABLE
AS $BODY$
DECLARE
    a integer := p_year % 19;
    b integer := p_year / 100;
    c integer := p_year % 100;
    d integer := b / 4;
    e integer := b % 4;
    f integer := (b + 8) / 25;
    g integer := (b - f + 1) / 3;
    h integer := (19 * a + b - d - g + 15) % 30;
    i integer := c / 4;
    k integer := c % 4;
    l integer := (32 + 2 * e + 2 * i - h - k) % 7;
    m integer := (a + 11 * h + 22 * l) / 451;
BEGIN
    RETURN make_date(p_year, (h + l - 7 * m + 114) / 31, (h + l - 7 * m + 114) % 31 + 1);
END;
$BODY$;

-- Der Tag, auf den eine Regel in einem Jahr fällt; NULL, wenn sie in dem Jahr
-- nicht gilt oder es den Tag dort nicht gibt (29. Februar). Wirft nie einen
-- Fehler: die Telefonanlage fragt bei jedem Anruf danach.
CREATE OR REPLACE FUNCTION holiday_rule_day(p_rule holiday_rule, p_year integer)
    RETURNS date
    LANGUAGE plpgsql
    IMMUTABLE
AS $BODY$
DECLARE
    fixed date;
BEGIN
    IF p_year IS NULL OR p_year NOT BETWEEN 1583 AND 9999
       OR p_rule.only_year <> p_year OR p_year < p_rule.year_from OR p_year > p_rule.year_until THEN
        RETURN NULL;
    END IF;
    IF p_rule.easter_offset IS NOT NULL THEN
        RETURN easter_sunday(p_year) + p_rule.easter_offset;
    END IF;
    IF p_rule.month IS NULL OR p_rule.day IS NULL OR p_rule.month NOT BETWEEN 1 AND 12 OR p_rule.day < 1
       OR p_rule.day > extract(day FROM make_date(p_year, p_rule.month, 1) + interval '1 month' - interval '1 day') THEN
        RETURN NULL;
    END IF;
    fixed := make_date(p_year, p_rule.month, p_rule.day);
    IF p_rule.weekday IS NULL THEN
        RETURN fixed;
    END IF;
    RETURN fixed - (extract(isodow FROM fixed)::integer - p_rule.weekday + 7) % 7;
END;
$BODY$;

-- Bundesland zu einer Postleitzahl. Liegt sie in mehreren Bundesländern oder
-- ist sie unbekannt, kommt NULL — raten wäre schlimmer als nachfragen. Der
-- Vergleich als character(5) nutzt den Index zipcode_location_oserp_plz_idx.
CREATE OR REPLACE FUNCTION holiday_region_of_zipcode(p_zipcode text)
    RETURNS text
    LANGUAGE sql
    STABLE
AS $BODY$
    SELECT min(r.code)
      FROM zipcode_location_oserp z
      JOIN holiday_region r ON r.name = btrim(z.bundesland)
     WHERE length(btrim(p_zipcode)) = 5
       AND z.plz = CAST(btrim(p_zipcode) AS character(5))
    HAVING count(DISTINCT r.code) = 1
$BODY$;

-- Bundesland der Firma für die Feiertage: die Wahl aus der Firmenkonfiguration
-- (defaults_oserp.holiday_region: Kürzel oder none = nur eigene Tage), sonst
-- das Bundesland der Firmenanschrift. NULL = unbekannt, dann gelten nur die
-- bundesweiten Feiertage. Die Postleitzahl wird über to_jsonb gelesen, damit
-- die Funktion auch in einer Datenbank ohne diese Spalte angelegt werden kann.
CREATE OR REPLACE FUNCTION company_holiday_region()
    RETURNS text
    LANGUAGE sql
    STABLE
AS $BODY$
    SELECT COALESCE(
        (SELECT c.region
           FROM (SELECT btrim(value) AS region FROM defaults_oserp WHERE key = 'holiday_region') c
          WHERE c.region = 'none' OR EXISTS (SELECT 1 FROM holiday_region r WHERE r.code = c.region)),
        holiday_region_of_zipcode((SELECT to_jsonb(d) ->> 'address_zipcode' FROM defaults d LIMIT 1)))
$BODY$;

-- Die Feiertage eines Zeitraums: gesetzliche des Bundeslands, zugeschaltete
-- und eigene Tage. Abgeschaltete Regeln fehlen. p_region: Kürzel, none = nur
-- eigene Tage, NULL = Bundesland unbekannt (nur bundesweite und eigene Tage).
-- Das Bundesland steht in einer eigenen Unterabfrage (OFFSET 0), damit es je
-- Aufruf einmal ermittelt wird und nicht für jede Regel neu.
CREATE OR REPLACE FUNCTION holidays(
    p_from   date,
    p_until  date,
    p_region text DEFAULT company_holiday_region())
    RETURNS TABLE (day date, id integer, key text, name text, legal boolean)
    LANGUAGE sql
    STABLE
AS $BODY$
    SELECT d.day, r.id, r.key, r.name, r.legal
      FROM (SELECT p_region AS code OFFSET 0) region
     CROSS JOIN holiday_rule r
     CROSS JOIN generate_series(extract(year FROM p_from)::integer, extract(year FROM p_until)::integer) AS y(year)
     CROSS JOIN LATERAL (SELECT holiday_rule_day(r, y.year) AS day) d
     WHERE COALESCE(r.active, r.legal)
       AND (r.key IS NULL
            OR (region.code IS DISTINCT FROM 'none' AND (r.regions IS NULL OR region.code = ANY (r.regions))))
       AND d.day BETWEEN p_from AND p_until
$BODY$;

-- Ist der Tag ein Feiertag der Firma? Fragt die Telefonanlage bei jedem Anruf
-- (phone_forwarding_current): ein Fehler in den Feiertagen darf deshalb keine
-- Weiterleitung kippen und zählt als „kein Feiertag".
CREATE OR REPLACE FUNCTION is_holiday(p_day date)
    RETURNS boolean
    LANGUAGE plpgsql
    STABLE
AS $BODY$
BEGIN
    RETURN EXISTS (SELECT 1 FROM holidays(p_day, p_day));
EXCEPTION WHEN OTHERS THEN
    RETURN false;
END;
$BODY$;

-- Name des Feiertags an einem Tag; NULL = kein Feiertag
CREATE OR REPLACE FUNCTION holiday_name(p_day date)
    RETURNS text
    LANGUAGE sql
    STABLE
AS $BODY$
    SELECT string_agg(h.name, ' / ' ORDER BY h.legal DESC, h.name) FROM holidays(p_day, p_day) h
$BODY$;

-- ============================================================================
-- TELEFONIE: ZEITGESTEUERTE RUFWEITERLEITUNG
-- ============================================================================
-- Regeln aus Firmenkonfiguration → Telefon. Die Telefonanlage fragt bei jedem
-- eingehenden Anruf über CallLine() ab, was gerade gilt — eine
-- geänderte Regel wirkt deshalb sofort, ohne die Telefonanlage neu zu laden.

CREATE TABLE phone_forwarding (
    id            integer NOT NULL GENERATED ALWAYS AS IDENTITY,
    description   text,
    line          text,
    weekdays      integer[] NOT NULL DEFAULT '{1,2,3,4,5,6,7}',
    holidays      boolean NOT NULL DEFAULT false,
    time_from     time without time zone,
    time_to       time without time zone,
    valid_from    date,
    valid_until   date,
    target_number text NOT NULL,
    mode          text NOT NULL DEFAULT 'immediate' CHECK (mode IN ('immediate', 'parallel', 'no_answer')),
    delay_seconds integer NOT NULL DEFAULT 20 CHECK (delay_seconds BETWEEN 5 AND 120),
    active        boolean NOT NULL DEFAULT true,
    itime         timestamp without time zone NOT NULL DEFAULT now(),
    mtime         timestamp without time zone,
    CONSTRAINT phone_forwarding_pkey PRIMARY KEY (id)
);

COMMENT ON TABLE phone_forwarding IS 'Zeitgesteuerte Rufweiterleitung eingehender Anrufe (Firmenkonfiguration → Telefon)';
COMMENT ON COLUMN phone_forwarding.description IS 'Frei gewählte Bezeichnung der Regel';
COMMENT ON COLUMN phone_forwarding.line IS 'Leitung, wie sie die Telefonanlage bei CallIn nennt (crmti_dst); NULL = alle Leitungen';
COMMENT ON COLUMN phone_forwarding.weekdays IS 'Wochentage nach ISO: 1 = Montag … 7 = Sonntag; bei Regeln über Mitternacht zählt der Tag des Beginns. Leer, wenn die Regel nur an Feiertagen gilt';
COMMENT ON COLUMN phone_forwarding.holidays IS 'Gilt außerdem an jedem Feiertag (is_holiday), auch wenn dessen Wochentag nicht gewählt ist';
COMMENT ON COLUMN phone_forwarding.time_from IS 'Beginn; NULL oder gleich time_to = ganztägig';
COMMENT ON COLUMN phone_forwarding.time_to IS 'Ende (ausschließlich); kleiner als time_from = bis zum nächsten Morgen';
COMMENT ON COLUMN phone_forwarding.valid_from IS 'Erster Tag (Urlaub, Feiertage); NULL = ohne Beginn';
COMMENT ON COLUMN phone_forwarding.valid_until IS 'Letzter Tag einschließlich; NULL = ohne Ende';
COMMENT ON COLUMN phone_forwarding.target_number IS 'Zielrufnummer, wie eingegeben; gewählt werden nur die Ziffern (+ wird 00)';
COMMENT ON COLUMN phone_forwarding.mode IS 'immediate = nur das Ziel klingelt, parallel = Ziel klingelt mit, no_answer = Ziel erst nach delay_seconds ohne Annahme';
COMMENT ON COLUMN phone_forwarding.delay_seconds IS 'Sekunden, die bei no_answer zuerst nur die Telefone klingeln';

-- Die Regel, die zu einem Zeitpunkt für eine Leitung gilt (höchstens eine Zeile).
--
-- Eine Regel passt, wenn ihr Wochentag gewählt ist ODER sie an Feiertagen gilt
-- (holidays) und Feiertag ist. Feiertage kommen also hinzu: eine Regel ohne
-- holidays läuft an einem Feiertag weiter wie an jedem anderen Tag dieses
-- Wochentags. Bei Regeln über Mitternacht („22 bis 6 Uhr") zählt für Wochentag,
-- Feiertag und Zeitraum der Tag des Beginns.
--
-- Passen mehrere, gewinnt: Regel mit Zeitraum (Urlaub) vor Dauerregel, dann am
-- Feiertag die Regel mit holidays, dann die Regel für diese Leitung vor der
-- Regel für alle Leitungen, dann die ältere.
CREATE OR REPLACE FUNCTION phone_forwarding_current(
    p_line text,
    p_at   timestamp without time zone DEFAULT LOCALTIMESTAMP)
    RETURNS SETOF phone_forwarding
    LANGUAGE sql
    STABLE
AS $BODY$
    SELECT f.*
      FROM phone_forwarding f
           -- Nach Mitternacht gehört eine Regel „22 bis 6 Uhr" noch zum Vortag
     CROSS JOIN LATERAL (
               SELECT CASE WHEN f.time_from > f.time_to AND p_at::time < f.time_to
                           THEN p_at::date - 1
                           ELSE p_at::date
                      END AS day
           ) d
     CROSS JOIN LATERAL (
               SELECT CASE WHEN f.holidays THEN is_holiday(d.day) ELSE false END AS today
           ) holiday
     WHERE f.active
       AND (COALESCE(f.line, '') = '' OR lower(f.line) = lower(p_line))
       AND (extract(isodow FROM d.day)::integer = ANY (f.weekdays) OR holiday.today)
       AND (f.valid_from IS NULL OR d.day >= f.valid_from)
       AND (f.valid_until IS NULL OR d.day <= f.valid_until)
       AND (f.time_from IS NULL OR f.time_to IS NULL OR f.time_from = f.time_to
            OR CASE WHEN f.time_from < f.time_to
                    THEN p_at::time >= f.time_from AND p_at::time < f.time_to
                    ELSE p_at::time >= f.time_from OR p_at::time < f.time_to
               END)
       AND f.target_number ~ '[0-9]'
     ORDER BY (f.valid_from IS NULL AND f.valid_until IS NULL), NOT holiday.today, (COALESCE(f.line, '') = ''), f.id
     LIMIT 1
$BODY$;

-- Einstellungen je Leitung aus Firmenkonfiguration → Telefon. Ohne Zeile oder
-- mit leerem Feld gilt, was im Wählplan der Telefonanlage steht.
CREATE TABLE phone_line (
    line            text NOT NULL,
    ring_seconds    integer CHECK (ring_seconds BETWEEN 5 AND 300),
    announcement    text,
    devices         text[],
    voicemail       boolean NOT NULL DEFAULT false,
    voicemail_email text,
    itime           timestamp without time zone NOT NULL DEFAULT now(),
    mtime           timestamp without time zone,
    CONSTRAINT phone_line_pkey PRIMARY KEY (line)
);

COMMENT ON TABLE phone_line IS 'Einstellungen je Telefonleitung (Firmenkonfiguration → Telefon)';
COMMENT ON COLUMN phone_line.line IS 'Leitung, wie sie die Telefonanlage bei CallIn nennt (crmti_dst)';
COMMENT ON COLUMN phone_line.ring_seconds IS 'Klingeldauer in Sekunden; NULL = wie im Wählplan';
COMMENT ON COLUMN phone_line.announcement IS 'Ansagetext des Anrufbeantworters, {name} = Name des Anrufers; NULL = Ansage aus dem Wählplan';
COMMENT ON COLUMN phone_line.devices IS 'Telefone, die bei einem Anruf auf dieser Leitung klingeln (Namen der SIP-Zugänge); NULL = wie im Wählplan';
COMMENT ON COLUMN phone_line.voicemail IS 'Anrufbeantworter der Telefonanlage nimmt den Anruf an, wenn niemand abhebt (Postfach phone_line_mailbox im Abschnitt oserp der voicemail.conf)';
COMMENT ON COLUMN phone_line.voicemail_email IS 'Adresse, an die der Anrufbeantworter die Nachrichten schickt; steht so auch am Postfach in der Telefonanlage';

-- Name des Postfachs einer Leitung in der Telefonanlage (voicemail.conf,
-- Abschnitt oserp): der lesbare Name der Leitung und eine Prüfsumme aus
-- Datenbank und Leitung. So bleibt er eindeutig, auch wenn zwei Leitungen sich
-- nur in Sonderzeichen unterscheiden oder mehrere Firmen dieselbe Telefonanlage
-- nutzen. Nur Kleinbuchstaben, Ziffern und Bindestrich, damit er gefahrlos im
-- Wählplan und in der voicemail.conf stehen kann.
CREATE OR REPLACE FUNCTION phone_line_mailbox(p_line text)
    RETURNS text
    LANGUAGE sql
    STABLE
AS $BODY$
    SELECT COALESCE(NULLIF(btrim(left(lower(regexp_replace(btrim(p_line), '[^A-Za-z0-9]+', '-', 'g')), 24), '-'), ''), 'leitung')
           || '-' || substr(md5(current_database() || '/' || lower(btrim(p_line))), 1, 8)
$BODY$;

-- Für die Telefonanlage (func_odbc ODBC_CALLLINE): alles, was sie zum Klingeln
-- einer Leitung wissen muss, in einer Abfrage — immer genau eine Zeile.
--   target_number, mode, delay_seconds: geltende Weiterleitung, sonst leer.
--     Die Nummer besteht nur aus Ziffern, damit nichts anderes im Wählbefehl
--     landen kann.
--   ring_seconds: Klingeldauer der Leitung, leer = wie im Wählplan.
--   announcement: fertiger Ansagetext. {name} wird der Name des Anrufers, den
--     CallIn unter derselben Anruf-ID erkannt hat; bei unbekanntem Anrufer
--     entfällt der Platzhalter. Anführungszeichen, Klammern aller Art,
--     Rückstriche, Dollarzeichen und Zeilenumbrüche werden zu Leerzeichen: die
--     Telefonanlage trennt die Werte und die Parameter des Ansageskripts an
--     Kommas und zählt dabei Klammern mit — eine einzelne Klammer im Text ließe
--     sonst die folgenden Werte verschwinden, ein Rückstrich am Ende ebenso.
--   devices: die Telefone der Leitung als Wählziel (SIP/a&SIP/b), leer = wie
--     im Wählplan. Nur Namen aus Buchstaben, Ziffern, - und _ kommen durch.
--   mailbox: Postfach des Anrufbeantworters (phone_line_mailbox@oserp), leer =
--     ausgeschaltet.
-- Neue Spalten nur hinten anfügen: die Telefonanlage liest sie der Reihe nach.
DROP FUNCTION IF EXISTS callline(text, text);
CREATE OR REPLACE FUNCTION callline(p_line text, p_call_id text)
    RETURNS TABLE (target_number text, mode text, delay_seconds integer, ring_seconds integer, announcement text, devices text, mailbox text)
    LANGUAGE sql
    STABLE
AS $BODY$
    SELECT regexp_replace(replace(f.target_number, '+', '00'), '[^0-9]', '', 'g'),
           f.mode,
           f.delay_seconds,
           l.ring_seconds,
           NULLIF(btrim(regexp_replace(regexp_replace(
               translate(replace(l.announcement, '{name}', COALESCE(c.name, '')), E'"()[]{}$\\\r\n\t', '            '),
               '\s+([.,!?;:])', '\1', 'g'), '\s{2,}', ' ', 'g')), ''),
           (SELECT string_agg('SIP/' || d.name, '&' ORDER BY d.position)
              FROM unnest(l.devices) WITH ORDINALITY AS d(name, position)
             WHERE d.name ~ '^[A-Za-z0-9_-]+$'),
           CASE WHEN l.voicemail THEN phone_line_mailbox(l.line) || '@oserp' END
      FROM (SELECT 1) one
      LEFT JOIN phone_forwarding_current(p_line) f ON true
      LEFT JOIN phone_line l ON lower(l.line) = lower(p_line)
      LEFT JOIN LATERAL (
               SELECT t.crmti_src AS name
                 FROM crmti t
                WHERE t.unique_call_id = p_call_id AND t.crmti_direction = 'E' AND t.crmti_caller_id > 0
                ORDER BY t.crmti_id DESC
                LIMIT 1
           ) c ON true
     LIMIT 1
$BODY$;

-- ============================================================================
-- CALENDAR EVENT CATEGORIES
-- ============================================================================

CREATE TABLE IF NOT EXISTS event_category (
    id        INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    label     TEXT NOT NULL,
    color     CHARACTER(7) NOT NULL DEFAULT '#1976D2',
    cat_order INTEGER NOT NULL DEFAULT 1,
    itime     TIMESTAMP WITHOUT TIME ZONE NOT NULL DEFAULT NOW(),
    mtime     TIMESTAMP WITHOUT TIME ZONE
);

COMMENT ON TABLE event_category IS 'Kategorien für Kalendertermine';
COMMENT ON COLUMN event_category.id IS 'Primärschlüssel (automatisch generiert)';
COMMENT ON COLUMN event_category.label IS 'Bezeichnung der Kategorie';
COMMENT ON COLUMN event_category.color IS 'Farbe der Kategorie (#RRGGBB)';
COMMENT ON COLUMN event_category.cat_order IS 'Sortierungsreihenfolge';

-- Default-Kategorien nur einfügen wenn Tabelle leer ist
INSERT INTO event_category (label, color, cat_order)
SELECT v.label, v.color, v.cat_order
FROM (VALUES
    ('Allgemein', '#1976D2', 1),
    ('Meeting', '#4CAF50', 2),
    ('Kundentermin', '#FF9800', 3),
    ('Intern', '#9C27B0', 4),
    ('Deadline', '#E53935', 5)
) AS v(label, color, cat_order)
WHERE NOT EXISTS (SELECT 1 FROM event_category LIMIT 1);

-- ============================================================================
-- NUMMERNKREISE — DATEV/Lexware-konforme Startwerte für Kunden/Lieferanten
-- ============================================================================
-- Auf frischen kivitendo-Firmen-DBs sind defaults.customernumber/vendornumber leer;
-- nextFreeNumber() (backend/api/database.php) würde dann bei 1 beginnen. Hier idempotent
-- die DATEV/Lexware-üblichen Bereiche vorbelegen — NUR wenn noch leer, bestehende Nummern
-- (Produktiv-DBs) werden nie überschrieben. Da nextFreeNumber erst hochzählt, ist der
-- Startzähler = erster gewünschter Wert minus 1:
--   Debitoren/Kunden        10000–69999  -> Zähler 9999  (nächste vergebene Nummer = 10000)
--   Kreditoren/Lieferanten  70000–99999  -> Zähler 69999 (nächste vergebene Nummer = 70000)
UPDATE defaults SET customernumber = '9999'  WHERE customernumber IS NULL OR TRIM(customernumber) = '';
UPDATE defaults SET vendornumber   = '69999' WHERE vendornumber   IS NULL OR TRIM(vendornumber)   = '';

-- Artikel/Dienstleistungen (keine DATEV-Vorgabe): getrennte, gut unterscheidbare Bereiche.
-- Startzähler = erste gewünschte Nummer minus 1 (nextFreeNumber zählt erst hoch):
--   Artikel/Waren        ab 100000 -> Zähler 99999
--   Dienstleistungen     ab 900000 -> Zähler 899999
--   Erzeugnisse/Sortimente ab 800000 -> Zähler 799999
UPDATE defaults SET articlenumber    = '99999'  WHERE articlenumber    IS NULL OR TRIM(articlenumber)    = '';
UPDATE defaults SET servicenumber    = '899999' WHERE servicenumber    IS NULL OR TRIM(servicenumber)    = '';
UPDATE defaults SET assemblynumber   = '799999' WHERE assemblynumber   IS NULL OR TRIM(assemblynumber)   = '';
UPDATE defaults SET assortmentnumber = '799999' WHERE assortmentnumber IS NULL OR TRIM(assortmentnumber) = '';

-- ============================================================================
-- CALENDAR EVENTS
-- ============================================================================

CREATE TABLE IF NOT EXISTS calendar_events (
    id          INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    title       TEXT NOT NULL,
    description TEXT,
    dtstart     TIMESTAMP WITHOUT TIME ZONE NOT NULL,
    dtend       TIMESTAMP WITHOUT TIME ZONE,
    "allDay"    BOOLEAN NOT NULL DEFAULT FALSE,
    location    TEXT,
    color       CHARACTER(7),
    prio        INTEGER NOT NULL DEFAULT 1,
    category_id INTEGER,
    visibility  INTEGER NOT NULL DEFAULT -1,
    uid         INTEGER NOT NULL,
    cvp_id      INTEGER,
    cvp_name    TEXT,
    cvp_type    CHARACTER(1),
    order_id    INTEGER,
    freq        TEXT,
    interval    INTEGER DEFAULT 1,
    count       INTEGER,
    repeat_end  TIMESTAMP WITHOUT TIME ZONE,
    byweekday   TEXT,
    duration    TEXT,
    itime       TIMESTAMP WITHOUT TIME ZONE NOT NULL DEFAULT NOW(),
    mtime       TIMESTAMP WITHOUT TIME ZONE
);

COMMENT ON TABLE calendar_events IS 'Kalendertermine (CRM Kalender)';
COMMENT ON COLUMN calendar_events.id IS 'Primärschlüssel (automatisch generiert)';
COMMENT ON COLUMN calendar_events.title IS 'Titel des Termins';
COMMENT ON COLUMN calendar_events.description IS 'Beschreibung / Notizen';
COMMENT ON COLUMN calendar_events.dtstart IS 'Startdatum/-zeit';
COMMENT ON COLUMN calendar_events.dtend IS 'Enddatum/-zeit';
COMMENT ON COLUMN calendar_events."allDay" IS 'Ganztägiger Termin';
COMMENT ON COLUMN calendar_events.location IS 'Ort';
COMMENT ON COLUMN calendar_events.color IS 'Individuelle Farbe (#RRGGBB)';
COMMENT ON COLUMN calendar_events.prio IS 'Priorität: 0=Niedrig, 1=Normal, 2=Hoch';
COMMENT ON COLUMN calendar_events.category_id IS 'Referenz zur Kategorie (event_category.id)';
COMMENT ON COLUMN calendar_events.visibility IS 'Sichtbarkeit: -1=Alle, 0=Privat';
COMMENT ON COLUMN calendar_events.uid IS 'Eigentümer (employee.id)';
COMMENT ON COLUMN calendar_events.cvp_id IS 'Verknüpfter Kunde/Lieferant (optional)';
COMMENT ON COLUMN calendar_events.cvp_name IS 'Denormalisierter Name des Kunden/Lieferanten';
COMMENT ON COLUMN calendar_events.cvp_type IS 'Typ: C=Kunde, V=Lieferant';
COMMENT ON COLUMN calendar_events.order_id IS 'Verknüpfter Auftrag (oe.id, optional)';
COMMENT ON COLUMN calendar_events.freq IS 'Wiederholungsfrequenz: daily, weekly, monthly, yearly';
COMMENT ON COLUMN calendar_events.interval IS 'Intervall-Multiplikator (z.B. 58 für alle 58 Tage)';
COMMENT ON COLUMN calendar_events.count IS 'Gesamtanzahl Wiederholungen';
COMMENT ON COLUMN calendar_events.repeat_end IS 'Endzeitpunkt der Terminserie (dtstart + count * interval)';
COMMENT ON COLUMN calendar_events.byweekday IS 'Wochentage für wöchentliche Wiederholung (RRule-Format)';
COMMENT ON COLUMN calendar_events.duration IS 'Termindauer im Format HH:MM';
COMMENT ON COLUMN calendar_events.itime IS 'Zeitstempel der Erstellung';
COMMENT ON COLUMN calendar_events.mtime IS 'Zeitstempel der letzten Änderung';

CREATE INDEX IF NOT EXISTS idx_calendar_events_uid ON calendar_events(uid);
CREATE INDEX IF NOT EXISTS idx_calendar_events_dtstart ON calendar_events(dtstart);
CREATE INDEX IF NOT EXISTS idx_calendar_events_category ON calendar_events(category_id);
CREATE INDEX IF NOT EXISTS idx_calendar_events_order_id ON calendar_events(order_id) WHERE order_id IS NOT NULL;

--- ============================================================================
--- ZIPCODE TO LOCATION
--- ============================================================================

CREATE TABLE zipcode_location_oserp
(
    id integer NOT NULL GENERATED ALWAYS AS IDENTITY,
    ort text NOT NULL,
    plz character(5) NOT NULL,
    landkreis text,
    bundesland text NOT NULL,
    CONSTRAINT zipcode_location_oserp_pkey PRIMARY KEY (id)
);

-- Suche nach Postleitzahl (Bundesland der Firma für die Feiertage: holiday_region_of_zipcode)
CREATE INDEX IF NOT EXISTS zipcode_location_oserp_plz_idx ON zipcode_location_oserp (plz);

-- PLZ-Zentroide (Koordinaten) fuer Entfernungsberechnung. Datenquelle: GeoNames
-- (CC BY 4.0), aggregiert pro PLZ. Wird aus company_data/zipcode_geo_oserp.csv
-- automatisch befuellt (leere Tabelle -> Seed durch Update-Mechanismus).
CREATE TABLE zipcode_geo_oserp
(
    plz character(5) NOT NULL,
    lat numeric(9,6) NOT NULL,
    lon numeric(9,6) NOT NULL,
    CONSTRAINT zipcode_geo_oserp_pkey PRIMARY KEY (plz)
);

-- ============================================================================
-- WIKI / WISSENSDATENBANK
-- ============================================================================

CREATE TABLE wiki_categories (
    id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name TEXT NOT NULL,
    sortkey INTEGER DEFAULT 0,
    itime TIMESTAMP WITHOUT TIME ZONE DEFAULT now(),
    mtime TIMESTAMP WITHOUT TIME ZONE
);

COMMENT ON TABLE wiki_categories IS 'Kategorien fuer Wiki-Artikel';
COMMENT ON COLUMN wiki_categories.id IS 'Primaerschluessel (automatisch generiert)';
COMMENT ON COLUMN wiki_categories.name IS 'Name der Kategorie';
COMMENT ON COLUMN wiki_categories.sortkey IS 'Sortierreihenfolge';
COMMENT ON COLUMN wiki_categories.itime IS 'Zeitstempel der Erstellung';
COMMENT ON COLUMN wiki_categories.mtime IS 'Zeitstempel der letzten Aenderung';

CREATE TABLE wiki_pages (
    id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    title TEXT NOT NULL,
    slug TEXT NOT NULL,
    content TEXT DEFAULT '',
    category_id INTEGER REFERENCES wiki_categories(id) ON DELETE SET NULL,
    kba_hsn TEXT,
    kba_tsn TEXT,
    created_by INTEGER,
    updated_by INTEGER,
    itime TIMESTAMP WITHOUT TIME ZONE DEFAULT now(),
    mtime TIMESTAMP WITHOUT TIME ZONE
);

COMMENT ON TABLE wiki_pages IS 'Wiki-Artikel / Wissensartikel';
COMMENT ON COLUMN wiki_pages.id IS 'Primaerschluessel (automatisch generiert)';
COMMENT ON COLUMN wiki_pages.title IS 'Titel des Artikels';
COMMENT ON COLUMN wiki_pages.slug IS 'URL-freundlicher Bezeichner';
COMMENT ON COLUMN wiki_pages.content IS 'HTML-Inhalt des Artikels';
COMMENT ON COLUMN wiki_pages.category_id IS 'Referenz zur Kategorie';
COMMENT ON COLUMN wiki_pages.kba_hsn IS 'KBA Herstellerschluessel (4-stellig, optional)';
COMMENT ON COLUMN wiki_pages.kba_tsn IS 'KBA Typschluessel erste 3 Zeichen (optional)';
COMMENT ON COLUMN wiki_pages.created_by IS 'Ersteller (employee.id)';
COMMENT ON COLUMN wiki_pages.updated_by IS 'Letzter Bearbeiter (employee.id)';
COMMENT ON COLUMN wiki_pages.itime IS 'Zeitstempel der Erstellung';
COMMENT ON COLUMN wiki_pages.mtime IS 'Zeitstempel der letzten Aenderung';

CREATE INDEX idx_wiki_pages_slug ON wiki_pages(slug);
CREATE INDEX idx_wiki_pages_category ON wiki_pages(category_id);
CREATE INDEX idx_wiki_pages_kba ON wiki_pages(kba_hsn, kba_tsn);

CREATE TABLE wiki_revisions (
    id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    page_id INTEGER NOT NULL REFERENCES wiki_pages(id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    content TEXT DEFAULT '',
    edited_by INTEGER,
    itime TIMESTAMP WITHOUT TIME ZONE DEFAULT now()
);

COMMENT ON TABLE wiki_revisions IS 'Versionierung der Wiki-Artikel';
COMMENT ON COLUMN wiki_revisions.id IS 'Primaerschluessel (automatisch generiert)';
COMMENT ON COLUMN wiki_revisions.page_id IS 'Referenz zum Wiki-Artikel';
COMMENT ON COLUMN wiki_revisions.title IS 'Titel zum Zeitpunkt der Revision';
COMMENT ON COLUMN wiki_revisions.content IS 'Inhalt zum Zeitpunkt der Revision';
COMMENT ON COLUMN wiki_revisions.edited_by IS 'Bearbeiter (employee.id)';
COMMENT ON COLUMN wiki_revisions.itime IS 'Zeitstempel der Revision';

CREATE INDEX idx_wiki_revisions_page ON wiki_revisions(page_id);

-- ============================================================================
-- WHATSAPP MESSAGES
-- ============================================================================

CREATE TABLE IF NOT EXISTS whatsapp_messages (
    id INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    wa_message_id TEXT,
    direction CHAR(1) NOT NULL DEFAULT 'I',
    phone_number TEXT NOT NULL,
    customer_id INTEGER,
    contact_name TEXT,
    message_type TEXT NOT NULL DEFAULT 'text',
    message_text TEXT,
    media_url TEXT,
    media_mime_type TEXT,
    media_caption TEXT,
    status TEXT DEFAULT 'received',
    status_timestamp TIMESTAMPTZ,
    error_code TEXT,
    error_message TEXT,
    itime TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    mtime TIMESTAMPTZ,
    hidden BOOLEAN NOT NULL DEFAULT FALSE,
    CONSTRAINT whatsapp_messages_wa_id_unique UNIQUE (wa_message_id)
);

COMMENT ON TABLE whatsapp_messages IS 'WhatsApp Business API Nachrichten-Historie';
COMMENT ON COLUMN whatsapp_messages.direction IS 'I=Eingehend, O=Ausgehend';
COMMENT ON COLUMN whatsapp_messages.phone_number IS 'Telefonnummer (internationales Format)';
COMMENT ON COLUMN whatsapp_messages.customer_id IS 'Zugeordneter Kunde (optional)';
COMMENT ON COLUMN whatsapp_messages.contact_name IS 'WhatsApp-Profilname';
COMMENT ON COLUMN whatsapp_messages.message_type IS 'text, image, document, audio, video, location, sticker, contacts, template, reaction';
COMMENT ON COLUMN whatsapp_messages.status IS 'received, sent, delivered, read, failed';

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_indexes WHERE indexname = 'idx_whatsapp_messages_phone') THEN
        CREATE INDEX idx_whatsapp_messages_phone ON whatsapp_messages(phone_number);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_indexes WHERE indexname = 'idx_whatsapp_messages_customer') THEN
        CREATE INDEX idx_whatsapp_messages_customer ON whatsapp_messages(customer_id);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_indexes WHERE indexname = 'idx_whatsapp_messages_itime') THEN
        CREATE INDEX idx_whatsapp_messages_itime ON whatsapp_messages(itime DESC);
    END IF;
END $$;

-- Trigger: pg_notify bei neuer eingehender WhatsApp-Nachricht
CREATE OR REPLACE FUNCTION notify_whatsapp_message() RETURNS trigger AS $$
BEGIN
    IF NEW.direction = 'I' THEN
        PERFORM pg_notify('whatsapp_message', json_build_object(
            'id', NEW.id,
            'phone_number', NEW.phone_number,
            'contact_name', NEW.contact_name,
            'customer_id', NEW.customer_id,
            'message_text', LEFT(NEW.message_text, 200),
            'message_type', NEW.message_type,
            'itime', NEW.itime
        )::TEXT);
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'whatsapp_message_notify') THEN
        CREATE TRIGGER whatsapp_message_notify
            AFTER INSERT ON whatsapp_messages
            FOR EACH ROW
            EXECUTE FUNCTION notify_whatsapp_message();
    END IF;
END $$;

-- Reaktionen (Emoji auf eine Nachricht): eigene Zeile mit message_type = 'reaction',
-- message_text = Emoji, reaction_to = wa_message_id der Nachricht, auf die reagiert
-- wurde. Der Chat zeigt sie als Marke an dieser Nachricht, nicht als eigene Blase.
ALTER TABLE whatsapp_messages ADD COLUMN IF NOT EXISTS reaction_to TEXT;
COMMENT ON COLUMN whatsapp_messages.reaction_to IS 'Nur message_type = reaction: wa_message_id der Nachricht, auf die reagiert wurde';
CREATE INDEX IF NOT EXISTS idx_whatsapp_messages_reaction_to ON whatsapp_messages(reaction_to) WHERE reaction_to IS NOT NULL;

-- Altbestand: Reaktionen kamen ohne Emoji und ohne Bezug als "[reaction]" an
UPDATE whatsapp_messages SET hidden = TRUE
 WHERE message_type = 'reaction' AND reaction_to IS NULL AND hidden = FALSE;

-- ============================================================================
-- SPRACHNOTIZEN (Telegram-Sprachnachricht -> Whisper -> Anschlagtafel)
-- ============================================================================

CREATE TABLE IF NOT EXISTS voice_notes (
    id INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    telegram_message_id TEXT,
    telegram_chat_id TEXT,
    sender_name TEXT,
    employee_id INTEGER,
    audio_file TEXT,
    duration NUMERIC(8,2),
    transcript TEXT,
    language TEXT,
    status TEXT NOT NULL DEFAULT 'transcribed',
    itime TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    mtime TIMESTAMPTZ,
    hidden BOOLEAN NOT NULL DEFAULT FALSE,
    sort_order DOUBLE PRECISION,
    -- message_id ist nur je Chat eindeutig, nicht global — deshalb zusammengesetzt.
    -- Der Webhook nutzt genau diese Spaltenkombination in ON CONFLICT.
    CONSTRAINT voice_notes_telegram_chat_msg_unique UNIQUE (telegram_chat_id, telegram_message_id)
);

COMMENT ON TABLE voice_notes IS 'Per Telegram eingesprochene Sprachnotizen, server-seitig via Whisper transkribiert, Anzeige auf der Anschlagtafel';
COMMENT ON COLUMN voice_notes.telegram_message_id IS 'Telegram message_id zur Idempotenz (Webhook kann doppelt zustellen)';
COMMENT ON COLUMN voice_notes.telegram_chat_id IS 'Telegram-Chat-ID des Absenders (Zuordnung Mitarbeiter)';
COMMENT ON COLUMN voice_notes.sender_name IS 'Anzeigename des Absenders (aus Mapping oder Telegram-Profil)';
COMMENT ON COLUMN voice_notes.employee_id IS 'Zugeordneter Mitarbeiter (optional)';
COMMENT ON COLUMN voice_notes.audio_file IS 'Relativer Pfad zur Audiodatei ab data/<dbname>/';
COMMENT ON COLUMN voice_notes.duration IS 'Audiolaenge in Sekunden';
COMMENT ON COLUMN voice_notes.transcript IS 'Whisper-Transkript';
COMMENT ON COLUMN voice_notes.status IS 'transcribed, failed';
COMMENT ON COLUMN voice_notes.sort_order IS 'Manuelle Sortierung der Anschlagtafel (hoeher = weiter oben); NULL faellt auf itime zurueck';

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_indexes WHERE indexname = 'idx_voice_notes_itime') THEN
        CREATE INDEX idx_voice_notes_itime ON voice_notes(itime DESC);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_indexes WHERE indexname = 'idx_voice_notes_chat') THEN
        CREATE INDEX idx_voice_notes_chat ON voice_notes(telegram_chat_id);
    END IF;
END $$;

-- Trigger: pg_notify bei neuer Sprachnotiz (SSE -> Anschlagtafel live)
CREATE OR REPLACE FUNCTION notify_voice_note() RETURNS trigger AS $$
BEGIN
    -- Nur sichtbare Notizen auf die Anschlagtafel schieben. Ausgeblendete
    -- Zeilen (z.B. Kommando-Nachrichten mit hidden=true) loesen kein Event aus.
    IF NEW.hidden = FALSE THEN
        PERFORM pg_notify('voicenote_change', json_build_object(
            'action', 'new',
            'id', NEW.id,
            'sender_name', NEW.sender_name,
            'transcript', NEW.transcript,
            'duration', NEW.duration,
            'status', NEW.status,
            'itime', NEW.itime
        )::TEXT);
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'voice_notes_notify') THEN
        CREATE TRIGGER voice_notes_notify
            AFTER INSERT ON voice_notes
            FOR EACH ROW
            EXECUTE FUNCTION notify_voice_note();
    END IF;
END $$;

-- Trigger: pg_notify bei Kalender-Aenderungen (SSE fuer Echtzeit-Updates)
CREATE OR REPLACE FUNCTION notify_calendar_change() RETURNS trigger AS $$
BEGIN
    PERFORM pg_notify('calendar_change', json_build_object(
        'action', TG_OP,
        'id', COALESCE(NEW.id, OLD.id),
        'uid', COALESCE(NEW.uid, OLD.uid),
        'visibility', COALESCE(NEW.visibility, OLD.visibility)
    )::TEXT);
    RETURN COALESCE(NEW, OLD);
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'calendar_events_notify') THEN
        CREATE TRIGGER calendar_events_notify
            AFTER INSERT OR UPDATE OR DELETE ON calendar_events
            FOR EACH ROW
            EXECUTE FUNCTION notify_calendar_change();
    END IF;
END $$;

-- Trigger: pg_notify bei Faktura-Aenderungen (SSE fuer Echtzeit-Updates)
-- Feuert auf Haupttabellen (oe, ar) und Positionstabellen (orderitems, invoice)

-- Haupttabellen (oe, ar): id direkt verfuegbar
CREATE OR REPLACE FUNCTION notify_faktura_change() RETURNS trigger AS $$
BEGIN
    PERFORM pg_notify('faktura_change', json_build_object(
        'action', TG_OP,
        'table', TG_TABLE_NAME,
        'id', COALESCE(NEW.id, OLD.id)
    )::TEXT);
    RETURN COALESCE(NEW, OLD);
END;
$$ LANGUAGE plpgsql;

-- Positionstabellen (orderitems, invoice): trans_id ist die Faktura-ID
CREATE OR REPLACE FUNCTION notify_faktura_item_change() RETURNS trigger AS $$
BEGIN
    PERFORM pg_notify('faktura_change', json_build_object(
        'action', TG_OP,
        'table', TG_TABLE_NAME,
        'id', COALESCE(NEW.trans_id, OLD.trans_id)
    )::TEXT);
    RETURN COALESCE(NEW, OLD);
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'oe_faktura_notify') THEN
        CREATE TRIGGER oe_faktura_notify
            AFTER UPDATE ON oe
            FOR EACH ROW
            EXECUTE FUNCTION notify_faktura_change();
    END IF;
END $$;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'ar_faktura_notify') THEN
        CREATE TRIGGER ar_faktura_notify
            AFTER UPDATE ON ar
            FOR EACH ROW
            EXECUTE FUNCTION notify_faktura_change();
    END IF;
END $$;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'orderitems_faktura_notify') THEN
        CREATE TRIGGER orderitems_faktura_notify
            AFTER INSERT OR UPDATE OR DELETE ON orderitems
            FOR EACH ROW
            EXECUTE FUNCTION notify_faktura_item_change();
    END IF;
END $$;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'invoice_faktura_notify') THEN
        CREATE TRIGGER invoice_faktura_notify
            AFTER INSERT OR UPDATE OR DELETE ON invoice
            FOR EACH ROW
            EXECUTE FUNCTION notify_faktura_item_change();
    END IF;
END $$;

-- Kunde/Lieferant: offene Belege laden die Stammdaten (E-Mail, CC, BCC, Telefon,
-- Notizen) neu, wenn sie in einem anderen Fenster geaendert werden. Gleiche
-- Nachricht wie bei oe/ar (table + id); die Faktura-Ansicht filtert auf die
-- Kunden-ID des offenen Belegs.
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'customer_faktura_notify') THEN
        CREATE TRIGGER customer_faktura_notify
            AFTER UPDATE ON customer
            FOR EACH ROW
            EXECUTE FUNCTION notify_faktura_change();
    END IF;
END $$;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'vendor_faktura_notify') THEN
        CREATE TRIGGER vendor_faktura_notify
            AFTER UPDATE ON vendor
            FOR EACH ROW
            EXECUTE FUNCTION notify_faktura_change();
    END IF;
END $$;

-- ============================================================================
-- WHATSAPP TEMPLATES
-- ============================================================================

-- ═══════════════════════════════════════════════════════════════
-- Änderungsverlauf Kunde/Lieferant ("Zeitreise")
--
-- Ein Trigger auf den kivitendo-Tabellen customer, vendor, contacts, shipto,
-- additional_billing_addresses und den Erweiterungen customer_ext/vendor_ext
-- schreibt je Speichern die geänderten Spalten als Diff ({spalte: {old, new}})
-- mit Mitarbeiter und Zeit. Die kivitendo-Tabellen bleiben unverändert.
--
-- Wer geändert hat, setzt die API vor dem Schreiben per
--   set_config('oserp.employee_id', …) und set_config('oserp.cv_src', 'C'|'V')
-- (customer_vendor.php, cvHistoryContext). Ohne Kontext bleibt employee_id
-- leer und bei contacts/shipto gilt Kunde — beide Tabellen tragen die Seite
-- nicht selbst.
-- ═══════════════════════════════════════════════════════════════
CREATE TABLE IF NOT EXISTS cv_history_oserp (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cv_id INTEGER NOT NULL,
    src CHAR(1) NOT NULL,              -- C Kunde, V Lieferant
    table_name TEXT NOT NULL,          -- customer, vendor, customer_ext, vendor_ext, contacts, shipto, additional_billing_addresses
    row_id INTEGER,                    -- cp_id, shipto_id, id der Nebentabelle
    row_label TEXT,                    -- Name des Ansprechpartners / der Lieferadresse zur Anzeige
    action TEXT NOT NULL,              -- INSERT, UPDATE, DELETE
    changes JSONB,                     -- {spalte: {"old": …, "new": …}}
    employee_id INTEGER,
    itime TIMESTAMP WITHOUT TIME ZONE NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS cv_history_oserp_cv_idx ON cv_history_oserp (src, cv_id, itime DESC);

CREATE OR REPLACE FUNCTION cv_history_log() RETURNS trigger AS $$
DECLARE
    v_old      JSONB := CASE WHEN TG_OP = 'INSERT' THEN '{}'::jsonb ELSE to_jsonb(OLD) END;
    v_new      JSONB := CASE WHEN TG_OP = 'DELETE' THEN '{}'::jsonb ELSE to_jsonb(NEW) END;
    v_changes  JSONB;
    v_cv_id    INTEGER;
    v_src      CHAR(1);
    v_row_id   INTEGER;
    v_label    TEXT;
    v_employee INTEGER := NULLIF(current_setting('oserp.employee_id', true), '')::INTEGER;
    v_ctx_src  TEXT    := NULLIF(current_setting('oserp.cv_src', true), '');
BEGIN
    -- Diff der sichtbaren Spalten; leere Zeichenkette und NULL gelten als gleich,
    -- beim Anlegen zählen nur gefüllte Werte (sonst stünde jede leere Spalte drin)
    SELECT jsonb_object_agg(d.key, jsonb_build_object('old', d.o_val, 'new', d.n_val))
      INTO v_changes
      FROM (
          SELECT COALESCE(o.key, n.key) AS key,
                 CASE WHEN o.value IN ('""'::jsonb, 'null'::jsonb) THEN NULL ELSE o.value END AS o_val,
                 CASE WHEN n.value IN ('""'::jsonb, 'null'::jsonb) THEN NULL ELSE n.value END AS n_val
            FROM jsonb_each(v_old) o
            FULL JOIN jsonb_each(v_new) n ON o.key = n.key
      ) d
     WHERE d.o_val IS DISTINCT FROM d.n_val
       AND d.key NOT IN ('id', 'itime', 'mtime', 'cp_id', 'shipto_id', 'cp_cv_id', 'trans_id', 'module', 'customer_id', 'vendor_id')
       AND (TG_OP <> 'INSERT' OR (d.n_val IS NOT NULL AND d.n_val <> 'false'::jsonb AND d.n_val <> '0'::jsonb));

    IF TG_OP <> 'DELETE' AND (v_changes IS NULL OR v_changes = '{}'::jsonb) THEN
        RETURN NULL;
    END IF;

    CASE TG_TABLE_NAME
        WHEN 'customer' THEN
            v_cv_id := COALESCE(v_new->>'id', v_old->>'id')::INTEGER; v_src := 'C';
        WHEN 'vendor' THEN
            v_cv_id := COALESCE(v_new->>'id', v_old->>'id')::INTEGER; v_src := 'V';
        WHEN 'customer_ext' THEN
            v_cv_id := COALESCE(v_new->>'customer_id', v_old->>'customer_id')::INTEGER; v_src := 'C';
        WHEN 'vendor_ext' THEN
            v_cv_id := COALESCE(v_new->>'vendor_id', v_old->>'vendor_id')::INTEGER; v_src := 'V';
        WHEN 'contacts' THEN
            v_cv_id  := COALESCE(v_new->>'cp_cv_id', v_old->>'cp_cv_id')::INTEGER;
            v_src    := COALESCE(v_ctx_src, 'C');
            v_row_id := COALESCE(v_new->>'cp_id', v_old->>'cp_id')::INTEGER;
            v_label  := NULLIF(trim(concat_ws(' ', COALESCE(v_new->>'cp_givenname', v_old->>'cp_givenname'),
                                                   COALESCE(v_new->>'cp_name', v_old->>'cp_name'))), '');
        WHEN 'shipto' THEN
            IF COALESCE(v_new->>'module', v_old->>'module') IS DISTINCT FROM 'CT' THEN
                RETURN NULL;
            END IF;
            v_cv_id  := COALESCE(v_new->>'trans_id', v_old->>'trans_id')::INTEGER;
            v_src    := COALESCE(v_ctx_src, 'C');
            v_row_id := COALESCE(v_new->>'shipto_id', v_old->>'shipto_id')::INTEGER;
            v_label  := NULLIF(concat_ws(', ', COALESCE(v_new->>'shiptoname', v_old->>'shiptoname'),
                                               COALESCE(v_new->>'shiptocity', v_old->>'shiptocity')), '');
        WHEN 'additional_billing_addresses' THEN
            v_cv_id  := COALESCE(v_new->>'customer_id', v_old->>'customer_id')::INTEGER; v_src := 'C';
            v_row_id := COALESCE(v_new->>'id', v_old->>'id')::INTEGER;
            v_label  := COALESCE(v_new->>'name', v_old->>'name');
        ELSE
            RETURN NULL;
    END CASE;

    IF v_cv_id IS NULL THEN
        RETURN NULL;
    END IF;

    INSERT INTO cv_history_oserp (cv_id, src, table_name, row_id, row_label, action, changes, employee_id)
    VALUES (v_cv_id, v_src, TG_TABLE_NAME, v_row_id, v_label, TG_OP, v_changes, v_employee);
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

DO $$ DECLARE t TEXT; BEGIN
    FOREACH t IN ARRAY ARRAY['customer', 'vendor', 'customer_ext', 'vendor_ext', 'contacts', 'shipto', 'additional_billing_addresses'] LOOP
        IF to_regclass(t) IS NOT NULL AND NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = t || '_cv_history') THEN
            EXECUTE format('CREATE TRIGGER %I AFTER INSERT OR UPDATE OR DELETE ON %I FOR EACH ROW EXECUTE FUNCTION cv_history_log()', t || '_cv_history', t);
        END IF;
    END LOOP;
END $$;

-- ═══════════════════════════════════════════════════════════════
-- Belegchronik: wer hat wann was an einem Faktura-Beleg geändert
--
-- Dasselbe Muster wie die Zeitreise der Kundenmaske: ein Trigger auf den
-- kivitendo-Beleg- und Positionstabellen schreibt je Änderung die geänderten
-- Spalten als Diff ({spalte: {old, new}}) mit Mitarbeiter und Zeit. Die
-- kivitendo-Tabellen bleiben unverändert. Die LxCars-Erweiterung hängt den
-- Trigger zusätzlich an oe_ext/ar_ext (Fahrzeugdaten je Auftrag/Rechnung).
--
-- Mitarbeiter und Quelle setzt jede API-Anfrage zentral aus dem Login
-- (DbhCompany::begin → set_config('oserp.employee_id' / 'oserp.source')),
-- Cron-Skripte über DbhCompany::setActor (Quelle 'cron:…'). Ohne Quelle kam
-- die Änderung nicht über OSERP — kivitendo, psql oder ein Reparatur-Skript.
--
-- Bewusst nicht protokolliert: technische und abgeleitete Spalten (Zeiten,
-- Margen, Basismengen, Kopien von Belegnummer/-datum in den Positionen,
-- Konten der Buchung). Unveränderte Speicherungen erzeugen keine Zeile.
-- ═══════════════════════════════════════════════════════════════
CREATE TABLE IF NOT EXISTS record_history_oserp (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    record_table TEXT NOT NULL,        -- oe, ar, ap, delivery_orders
    record_id INTEGER NOT NULL,        -- ID des Belegs
    table_name TEXT NOT NULL,          -- Quelle: Belegkopf, orderitems, invoice, delivery_order_items, oe_ext, ar_ext
    row_id INTEGER,                    -- ID der Position
    row_label TEXT,                    -- Positionstext zur Anzeige (auch nach dem Löschen)
    action TEXT NOT NULL,              -- INSERT, UPDATE, DELETE
    changes JSONB,                     -- {spalte: {"old": …, "new": …}}
    employee_id INTEGER,
    source TEXT,                       -- api, portal, cron:recurring, cron:ebay …; leer = außerhalb von OSERP
    itime TIMESTAMP WITHOUT TIME ZONE NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS record_history_oserp_record_idx ON record_history_oserp (record_table, record_id, itime DESC);

CREATE OR REPLACE FUNCTION record_history_log() RETURNS trigger AS $$
DECLARE
    v_old       JSONB := CASE WHEN TG_OP = 'INSERT' THEN '{}'::jsonb ELSE to_jsonb(OLD) END;
    v_new       JSONB := CASE WHEN TG_OP = 'DELETE' THEN '{}'::jsonb ELSE to_jsonb(NEW) END;
    v_row       JSONB := CASE WHEN TG_OP = 'DELETE' THEN to_jsonb(OLD) ELSE to_jsonb(NEW) END;
    v_changes   JSONB;
    v_table     TEXT;
    v_record_id INTEGER;
    v_row_id    INTEGER;
    v_label     TEXT;
    v_exists    BOOLEAN;
    v_employee  INTEGER := NULLIF(current_setting('oserp.employee_id', true), '')::INTEGER;
    v_source    TEXT    := NULLIF(current_setting('oserp.source', true), '');
    -- Technisch/abgeleitet in allen Tabellen: Schlüssel, Zeiten, von kivitendo berechnete Margen
    v_skip      TEXT[] := ARRAY['id', 'itime', 'mtime', 'trans_id', 'delivery_order_id', 'oe_id', 'ar_id',
                                'marge_total', 'marge_percent', 'marge_price_factor', 'exchangerate'];
BEGIN
    IF TG_TABLE_NAME IN ('orderitems', 'invoice', 'delivery_order_items') THEN
        -- Positionen: Kopien des Kopfs, Basismengen, Fremdwährungsduplikat, Lager/Buchungsziele,
        -- Preisquellen, gelieferte Menge, LxCars-Altspalten status/u_id; die Positionsnummer
        -- nummeriert OSERP beim Löschen und Sortieren für alle Positionen neu (Rauschen)
        v_skip := v_skip || ARRAY['position', 'ordnumber', 'transdate', 'cusordnumber', 'donumber', 'base_qty', 'fxsellprice',
                                  'lastcost', 'price_factor', 'allocated', 'assemblyitem', 'inventory_chart_id',
                                  'expense_chart_id', 'tax_id', 'tax_chart_type', 'active_price_source',
                                  'active_discount_source', 'ship', 'status', 'u_id', 'recurring_billing_mode',
                                  'recurring_billing_invoice_id'];
    ELSIF TG_TABLE_NAME IN ('oe_ext', 'ar_ext') THEN
        v_skip := v_skip || ARRAY['asanetwork_sent_at', 'c_sk', 'c_zrd', 'c_zrk', 'c_bf', 'c_wd', 'other_car_ar_id'];
    ELSE
        -- Belegkopf: bei Anlage gesetzte Konstanten, Folgefelder der Zahlung, Schweizer QR-Rechnung,
        -- kivitendo-Altlasten und die LxCars-Altspalten in oe (ersetzt durch oe_ext)
        v_skip := v_skip || ARRAY['gldate', 'orddate', 'quodate', 'invoice', 'type', 'datepaid',
                                  'delivery_customer_id', 'delivery_vendor_id', 'qr_reference',
                                  'qr_unstructured_message', 'qrbill_without_amount', 'qrbill_data',
                                  'c_id', 'car_manuf', 'car_status', 'car_type', 'delivery_time', 'finish_time',
                                  'internalorder', 'km_stnd', 'printed', 'status'];
    END IF;

    -- Diff der sichtbaren Spalten; leere Zeichenkette und NULL gelten als gleich,
    -- beim Anlegen zählen nur gefüllte Werte (sonst stünde jede leere Spalte drin)
    SELECT jsonb_object_agg(d.key, jsonb_build_object('old', d.o_val, 'new', d.n_val))
      INTO v_changes
      FROM (
          SELECT COALESCE(o.key, n.key) AS key,
                 CASE WHEN o.value IN ('""'::jsonb, 'null'::jsonb) THEN NULL ELSE o.value END AS o_val,
                 CASE WHEN n.value IN ('""'::jsonb, 'null'::jsonb) THEN NULL ELSE n.value END AS n_val
            FROM jsonb_each(v_old) o
            FULL JOIN jsonb_each(v_new) n ON o.key = n.key
      ) d
     WHERE d.o_val IS DISTINCT FROM d.n_val
       AND d.key <> ALL (v_skip)
       AND (TG_OP <> 'INSERT' OR (d.n_val IS NOT NULL AND d.n_val <> 'false'::jsonb AND d.n_val <> '0'::jsonb));

    IF TG_OP = 'UPDATE' AND (v_changes IS NULL OR v_changes = '{}'::jsonb) THEN
        RETURN NULL;
    END IF;

    CASE TG_TABLE_NAME
        WHEN 'oe', 'ar', 'ap', 'delivery_orders' THEN
            v_table := TG_TABLE_NAME;
            v_record_id := (v_row->>'id')::INTEGER;
            -- Belegnummer; Angebote/Anfragen: neues Schema record_type, altes quotation
            v_label := COALESCE(NULLIF(v_row->>'invnumber', ''), NULLIF(v_row->>'donumber', ''),
                                CASE WHEN COALESCE(v_row->>'record_type', '') LIKE '%quotation%'
                                       OR v_row->>'quotation' = 'true' THEN NULLIF(v_row->>'quonumber', '') END,
                                NULLIF(v_row->>'ordnumber', ''), NULLIF(v_row->>'quonumber', ''));
        WHEN 'orderitems' THEN
            v_table := 'oe';
            v_record_id := (v_row->>'trans_id')::INTEGER;
        WHEN 'delivery_order_items' THEN
            v_table := 'delivery_orders';
            v_record_id := (v_row->>'delivery_order_id')::INTEGER;
        WHEN 'invoice' THEN
            -- Positionen von Verkaufs- und Einkaufsrechnungen teilen sich die Tabelle;
            -- ar und ap ziehen ihre IDs aus derselben Sequenz (glid)
            v_record_id := (v_row->>'trans_id')::INTEGER;
            IF EXISTS (SELECT 1 FROM ar WHERE id = v_record_id) THEN
                v_table := 'ar';
            ELSIF EXISTS (SELECT 1 FROM ap WHERE id = v_record_id) THEN
                v_table := 'ap';
            ELSE
                RETURN NULL;   -- Kopf schon gelöscht: das Löschen des Belegs steht dort
            END IF;
        WHEN 'oe_ext' THEN
            v_table := 'oe';
            v_record_id := (v_row->>'oe_id')::INTEGER;
        WHEN 'ar_ext' THEN
            v_table := 'ar';
            v_record_id := (v_row->>'ar_id')::INTEGER;
        ELSE
            RETURN NULL;
    END CASE;

    IF v_record_id IS NULL THEN
        RETURN NULL;
    END IF;

    -- Löschen einer Position/Erweiterung, weil der ganze Beleg gelöscht wird
    -- (Kaskade): das steht schon als Löschen des Belegs in der Chronik
    IF TG_OP = 'DELETE' AND TG_TABLE_NAME NOT IN ('oe', 'ar', 'ap', 'delivery_orders') THEN
        EXECUTE format('SELECT EXISTS (SELECT 1 FROM %I WHERE id = $1)', v_table) INTO v_exists USING v_record_id;
        IF NOT v_exists THEN
            RETURN NULL;
        END IF;
    END IF;

    IF TG_TABLE_NAME IN ('orderitems', 'invoice', 'delivery_order_items') THEN
        v_row_id := (v_row->>'id')::INTEGER;
        v_label := left(NULLIF(trim(v_row->>'description'), ''), 120);
    END IF;

    INSERT INTO record_history_oserp (record_table, record_id, table_name, row_id, row_label, action, changes, employee_id, source)
    VALUES (v_table, v_record_id, TG_TABLE_NAME, v_row_id, v_label, TG_OP, v_changes, v_employee, v_source);
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

DO $$ DECLARE t TEXT; BEGIN
    FOREACH t IN ARRAY ARRAY['oe', 'ar', 'ap', 'delivery_orders', 'orderitems', 'invoice', 'delivery_order_items'] LOOP
        IF to_regclass(t) IS NOT NULL AND NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = t || '_record_history') THEN
            EXECUTE format('CREATE TRIGGER %I AFTER INSERT OR UPDATE OR DELETE ON %I FOR EACH ROW EXECUTE FUNCTION record_history_log()', t || '_record_history', t);
        END IF;
    END LOOP;
END $$;

-- Notizen von Wiedervorlagen zeigen wie bei kivitendo auf ihre Wiedervorlage
-- (notes.trans_id) — Altbestand aus OSERP ohne diesen Verweis nachziehen
UPDATE notes n SET trans_id = fu.id
  FROM follow_ups fu
 WHERE fu.note_id = n.id AND n.trans_module = 'fu' AND n.trans_id IS NULL;

CREATE TABLE IF NOT EXISTS whatsapp_templates (
    id INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name TEXT NOT NULL,
    display_name TEXT,
    category TEXT NOT NULL DEFAULT 'UTILITY',
    submitted_category TEXT,
    language TEXT NOT NULL DEFAULT 'de',
    header_type TEXT DEFAULT NULL,
    header_text TEXT,
    body_text TEXT NOT NULL,
    footer_text TEXT,
    status TEXT DEFAULT 'draft',
    meta_template_id TEXT,
    rejection_reason TEXT,
    is_default BOOLEAN DEFAULT FALSE,
    template_type TEXT DEFAULT 'general',
    example_values JSONB DEFAULT '{}',
    itime TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    mtime TIMESTAMPTZ,
    CONSTRAINT whatsapp_templates_name_lang_unique UNIQUE (name, language)
);

COMMENT ON TABLE whatsapp_templates IS 'WhatsApp Message Templates (Meta-genehmigte Nachrichtenvorlagen)';
COMMENT ON COLUMN whatsapp_templates.name IS 'Template-Name (Meta-Kennung, lowercase, underscores)';
COMMENT ON COLUMN whatsapp_templates.display_name IS 'Anzeigename im ERP';
COMMENT ON COLUMN whatsapp_templates.category IS 'UTILITY, MARKETING, AUTHENTICATION';
COMMENT ON COLUMN whatsapp_templates.submitted_category IS 'Kategorie, mit der die Vorlage bei Meta eingereicht wurde — weicht category davon ab, hat Meta die Vorlage umgestuft';
COMMENT ON COLUMN whatsapp_templates.body_text IS 'Nachrichtentext mit {{1}}, {{2}} Platzhaltern';
COMMENT ON COLUMN whatsapp_templates.status IS 'draft, pending, approved, rejected';
COMMENT ON COLUMN whatsapp_templates.meta_template_id IS 'Meta Template-ID nach Einreichung';
COMMENT ON COLUMN whatsapp_templates.header_type IS 'Header-Typ: NULL, TEXT, DOCUMENT, IMAGE, VIDEO';
COMMENT ON COLUMN whatsapp_templates.template_type IS 'general, chat, document, hu, reminder, appointment_confirm';

CREATE INDEX IF NOT EXISTS idx_whatsapp_templates_status ON whatsapp_templates(status);

-- Migration: header_type Spalte hinzufuegen falls nicht vorhanden
ALTER TABLE whatsapp_templates ADD COLUMN IF NOT EXISTS header_type TEXT DEFAULT NULL;

-- Migration: dokument_senden Template mit DOCUMENT-Header versehen
UPDATE whatsapp_templates SET header_type = 'DOCUMENT' WHERE name = 'dokument_senden' AND header_type IS NULL;
CREATE INDEX IF NOT EXISTS idx_whatsapp_templates_type ON whatsapp_templates(template_type);

-- Weroni Chat-Template (muss bei Meta eingereicht und genehmigt werden)
INSERT INTO whatsapp_templates (name, display_name, category, language, body_text, status, template_type, example_values)
VALUES (
    'weroni_nachricht',
    'Weroni — Allgemeine Nachricht',
    'UTILITY',
    'de',
    'Hallo! Hier ist eine Nachricht von uns: {{1}}',
    'draft',
    'chat',
    '{"1": "Ihr Termin am Montag um 10 Uhr ist bestätigt."}'
) ON CONFLICT (name, language) DO NOTHING;

-- ============================================================================
-- WHATSAPP REMINDERS LOG
-- ============================================================================

CREATE TABLE IF NOT EXISTS whatsapp_reminder_log (
    id INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    reminder_type TEXT NOT NULL DEFAULT 'appointment',
    event_id INTEGER,
    car_id INTEGER,
    customer_id INTEGER,
    phone_number TEXT NOT NULL,
    template_id INTEGER,
    wa_message_id TEXT,
    status TEXT DEFAULT 'sent',
    itime TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

COMMENT ON TABLE whatsapp_reminder_log IS 'Log der automatisch versendeten WhatsApp-Erinnerungen (Termine + HU)';
COMMENT ON COLUMN whatsapp_reminder_log.reminder_type IS 'appointment = Termin, hu = Hauptuntersuchung';
COMMENT ON COLUMN whatsapp_reminder_log.car_id IS 'Fahrzeug-ID (nur bei HU-Erinnerungen)';

CREATE INDEX IF NOT EXISTS idx_whatsapp_reminder_log_event ON whatsapp_reminder_log(event_id);
CREATE INDEX IF NOT EXISTS idx_whatsapp_reminder_log_car ON whatsapp_reminder_log(car_id, reminder_type);

-- ============================================================================
-- TICKETS / PROJEKTMANAGEMENT
-- ============================================================================

CREATE TABLE ticket_labels (
    id integer NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name text NOT NULL,
    color text NOT NULL DEFAULT '#1976D2',
    position integer NOT NULL DEFAULT 0,
    itime timestamp without time zone DEFAULT now()
);

COMMENT ON TABLE ticket_labels IS 'Labels/Tags für Tickets (z.B. Frontend, Backend, Dringend)';

CREATE TABLE tickets (
    id integer NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_id integer,
    requirement_spec_id integer,
    requirement_spec_item_id integer,
    ticket_number text NOT NULL,
    title text NOT NULL,
    description text,
    ticket_type text NOT NULL DEFAULT 'task',
    priority text NOT NULL DEFAULT 'medium',
    status text NOT NULL DEFAULT 'open',
    assigned_to integer,
    reported_by integer,
    estimated_hours numeric(8,2),
    actual_hours numeric(8,2) DEFAULT 0,
    due_date date,
    closed_at timestamp without time zone,
    itime timestamp without time zone DEFAULT now(),
    mtime timestamp without time zone
);

COMMENT ON TABLE tickets IS 'Tickets für Projektmanagement und Aufgabenverfolgung';
COMMENT ON COLUMN tickets.ticket_type IS 'Art: bug, feature, task, improvement';
COMMENT ON COLUMN tickets.priority IS 'Priorität: low, medium, high, critical';
COMMENT ON COLUMN tickets.status IS 'Status: open, in_progress, review, done, closed';

CREATE TABLE ticket_comments (
    id integer NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    ticket_id integer NOT NULL,
    employee_id integer,
    comment text NOT NULL,
    itime timestamp without time zone DEFAULT now()
);

COMMENT ON TABLE ticket_comments IS 'Kommentare/Diskussion zu Tickets';

CREATE TABLE ticket_label_assignments (
    ticket_id integer NOT NULL,
    label_id integer NOT NULL,
    PRIMARY KEY (ticket_id, label_id)
);

COMMENT ON TABLE ticket_label_assignments IS 'Zuordnung von Labels zu Tickets (n:m)';

CREATE TABLE ticket_attachments (
    id integer NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    ticket_id integer NOT NULL,
    comment_id integer,
    filename text NOT NULL,
    mime_type text NOT NULL DEFAULT 'application/octet-stream',
    file_size integer NOT NULL DEFAULT 0,
    stored_path text NOT NULL,
    employee_id integer,
    itime timestamp without time zone DEFAULT now()
);

CREATE INDEX idx_ticket_attachments_ticket_id ON ticket_attachments(ticket_id);

COMMENT ON TABLE ticket_attachments IS 'Dateien und Screenshots zu Tickets, optional an einem Kommentar';
COMMENT ON COLUMN ticket_attachments.stored_path IS 'Pfad relativ zum Datenverzeichnis des Mandanten (tickets/<ticket_id>/…)';

-- ============================================================================
-- PFLICHTENHEFT STAMMDATEN (falls leer)
-- ============================================================================

INSERT INTO requirement_spec_types (description, position, section_number_format, function_block_number_format)
SELECT 'Pflichtenheft', 1, 'A00', 'FB000'
WHERE NOT EXISTS (SELECT 1 FROM requirement_spec_types LIMIT 1);

INSERT INTO requirement_spec_types (description, position, section_number_format, function_block_number_format)
SELECT 'Lastenheft', 2, 'L00', 'LB000'
WHERE NOT EXISTS (SELECT 1 FROM requirement_spec_types WHERE description = 'Lastenheft');

INSERT INTO requirement_spec_types (description, position, section_number_format, function_block_number_format)
SELECT 'Konzept', 3, 'K00', 'KB000'
WHERE NOT EXISTS (SELECT 1 FROM requirement_spec_types WHERE description = 'Konzept');

INSERT INTO requirement_spec_statuses (name, description, position)
SELECT 'Neu', 'Neu erstellt, noch nicht begonnen', 1
WHERE NOT EXISTS (SELECT 1 FROM requirement_spec_statuses WHERE name = 'Neu');

INSERT INTO requirement_spec_statuses (name, description, position)
SELECT 'In Arbeit', 'Wird aktuell bearbeitet', 2
WHERE NOT EXISTS (SELECT 1 FROM requirement_spec_statuses WHERE name = 'In Arbeit');

INSERT INTO requirement_spec_statuses (name, description, position)
SELECT 'Review', 'Zur Prüfung bereit', 3
WHERE NOT EXISTS (SELECT 1 FROM requirement_spec_statuses WHERE name = 'Review');

INSERT INTO requirement_spec_statuses (name, description, position)
SELECT 'Abgenommen', 'Vom Kunden abgenommen', 4
WHERE NOT EXISTS (SELECT 1 FROM requirement_spec_statuses WHERE name = 'Abgenommen');

INSERT INTO requirement_spec_statuses (name, description, position)
SELECT 'Abgeschlossen', 'Fertig und archiviert', 5
WHERE NOT EXISTS (SELECT 1 FROM requirement_spec_statuses WHERE name = 'Abgeschlossen');

INSERT INTO requirement_spec_complexities (description, position)
SELECT 'Einfach', 1
WHERE NOT EXISTS (SELECT 1 FROM requirement_spec_complexities LIMIT 1);

INSERT INTO requirement_spec_complexities (description, position)
SELECT 'Mittel', 2
WHERE NOT EXISTS (SELECT 1 FROM requirement_spec_complexities WHERE description = 'Mittel');

INSERT INTO requirement_spec_complexities (description, position)
SELECT 'Komplex', 3
WHERE NOT EXISTS (SELECT 1 FROM requirement_spec_complexities WHERE description = 'Komplex');

INSERT INTO requirement_spec_complexities (description, position)
SELECT 'Sehr komplex', 4
WHERE NOT EXISTS (SELECT 1 FROM requirement_spec_complexities WHERE description = 'Sehr komplex');

INSERT INTO requirement_spec_risks (description, position)
SELECT 'Niedrig', 1
WHERE NOT EXISTS (SELECT 1 FROM requirement_spec_risks LIMIT 1);

INSERT INTO requirement_spec_risks (description, position)
SELECT 'Mittel', 2
WHERE NOT EXISTS (SELECT 1 FROM requirement_spec_risks WHERE description = 'Mittel');

INSERT INTO requirement_spec_risks (description, position)
SELECT 'Hoch', 3
WHERE NOT EXISTS (SELECT 1 FROM requirement_spec_risks WHERE description = 'Hoch');

INSERT INTO requirement_spec_risks (description, position)
SELECT 'Kritisch', 4
WHERE NOT EXISTS (SELECT 1 FROM requirement_spec_risks WHERE description = 'Kritisch');

INSERT INTO requirement_spec_acceptance_statuses (name, description, position)
SELECT 'Offen', 'Noch nicht geprüft', 1
WHERE NOT EXISTS (SELECT 1 FROM requirement_spec_acceptance_statuses LIMIT 1);

INSERT INTO requirement_spec_acceptance_statuses (name, description, position)
SELECT 'Akzeptiert', 'Vom Kunden akzeptiert', 2
WHERE NOT EXISTS (SELECT 1 FROM requirement_spec_acceptance_statuses WHERE name = 'Akzeptiert');

INSERT INTO requirement_spec_acceptance_statuses (name, description, position)
SELECT 'Abgelehnt', 'Vom Kunden abgelehnt', 3
WHERE NOT EXISTS (SELECT 1 FROM requirement_spec_acceptance_statuses WHERE name = 'Abgelehnt');

-- ============================================================================
-- UNIQUE CONSTRAINT: ar.invnumber (Ausgangsrechnungen)
-- Verhindert doppelte Rechnungsnummern auf Datenbankebene.
-- Ersetzt den bestehenden nicht-eindeutigen Index ar_invnumber_key.
-- ============================================================================

DROP INDEX IF EXISTS ar_invnumber_key;
CREATE UNIQUE INDEX ar_invnumber_key ON ar USING btree (lower(invnumber));

-- ============================================================================
-- UNIQUE CONSTRAINT: ap.invnumber (Eingangsrechnungen)
-- Ersetzt den bestehenden nicht-eindeutigen Index ap_invnumber_key.
-- ============================================================================

DROP INDEX IF EXISTS ap_invnumber_key;
CREATE UNIQUE INDEX ap_invnumber_key ON ap USING btree (lower(invnumber));

-- ============================================================================
-- DHL VERSAND
-- ============================================================================

CREATE TABLE IF NOT EXISTS dhl_shipments (
    id integer NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    record_type text NOT NULL,
    record_id integer NOT NULL,
    shipment_no text NOT NULL,
    product text,
    weight numeric(10,2),
    label_pdf bytea,
    created_at timestamp without time zone DEFAULT now(),
    created_by integer
);

COMMENT ON TABLE dhl_shipments IS 'DHL Versandetiketten und Sendungsnummern';
COMMENT ON COLUMN dhl_shipments.record_type IS 'Belegtyp (invoice, order, delivery_order)';
COMMENT ON COLUMN dhl_shipments.record_id IS 'ID des zugehörigen Belegs';
COMMENT ON COLUMN dhl_shipments.shipment_no IS 'DHL Sendungsnummer (Tracking)';
COMMENT ON COLUMN dhl_shipments.product IS 'DHL Produkt (V01PAK, V53WPAK, V62WP)';
COMMENT ON COLUMN dhl_shipments.weight IS 'Paketgewicht in kg';
COMMENT ON COLUMN dhl_shipments.label_pdf IS 'Versandetikett als PDF (binär)';
COMMENT ON COLUMN dhl_shipments.created_at IS 'Erstellungszeitpunkt';
COMMENT ON COLUMN dhl_shipments.created_by IS 'Erstellt von (employee_id)';

CREATE INDEX IF NOT EXISTS idx_dhl_shipments_record ON dhl_shipments (record_type, record_id);

--- ============================================================================
--- SSE NOTIFICATIONS (pg_notify)
--- ============================================================================

CREATE OR REPLACE FUNCTION notify_crmti_insert()
    RETURNS trigger
    LANGUAGE plpgsql
AS $$
BEGIN
    PERFORM pg_notify('crmti_change', json_build_object(
        'action', 'insert',
        'crmti_id', NEW.crmti_id
    )::text);
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_crmti_notify ON crmti;
CREATE TRIGGER trg_crmti_notify
    AFTER INSERT ON crmti
    FOR EACH ROW
    EXECUTE FUNCTION notify_crmti_insert();

-- ----------------------------------------------------------------------------
-- Backfill: Wird ein Kunde/Lieferant NACH einem Anruf angelegt (oder dessen
-- Rufnummer geaendert), waren die zurueckliegenden crmti-Zeilen bis dahin
-- "unbekannt" (crmti_caller_typ = 'X'/'Y', crmti_caller_id = 0) und blieben es
-- auch nach Reload, weil die Namensaufloesung nur einmalig zum Anrufzeitpunkt
-- lief. Dieser Trigger ordnet die noch unaufgeloesten Zeilen, deren Nummer zu
-- phone/fax der gerade geschriebenen Zeile passt, diesem Kunden/Lieferanten zu
-- und aktualisiert Kennung + Anzeigename. Danach zeigt die Anrufliste den
-- neuen Kunden/Lieferanten korrekt an.
--
-- Der Abgleich laeuft als EIN UPDATE ueber die unaufgeloesten Anrufe und
-- vergleicht nur mit den Nummern der NEW-Zeile (vollständiger Vergleich wie in
-- SucheNummer, siehe telnummer_formen). Die fruehere Fassung rief SucheNummer fuer JEDEN offenen Anruf
-- auf (12 Volltabellen-Scans je Aufruf) — bei ~180 offenen Anrufen rund 5 s
-- pro Kundenspeicherung. Zusaetzlich feuern die Trigger per WHEN-Klausel nur,
-- wenn sich phone/fax wirklich aendern: saveCV schreibt per UPSERT immer alle
-- Spalten, und "UPDATE OF phone, fax" allein wuerde damit bei jedem Speichern
-- ausloesen.
-- pg_notify('crmti_change', ...) aktualisiert offene Anruflisten live.
CREATE OR REPLACE FUNCTION backfill_crmti_caller()
    RETURNS trigger
    LANGUAGE plpgsql
AS $$
DECLARE
    typ   char(1) := CASE WHEN TG_TABLE_NAME = 'vendor' THEN 'V' ELSE 'C' END;
    cc    text;
    nums  text[]  := ARRAY[]::text[];
    r     record;
BEGIN
    -- nums: alle Lesarten der Nummern dieser Zeile (siehe telnummer_formen)
    cc := telnummer_landesvorwahl();
    IF NEW.phone ~ '[0-9]' THEN nums := nums || telnummer_formen(NEW.phone, cc); END IF;
    IF NEW.fax   ~ '[0-9]' THEN nums := nums || telnummer_formen(NEW.fax,   cc); END IF;
    IF cardinality(nums) = 0 THEN RETURN NEW; END IF;

    FOR r IN
        UPDATE crmti c
           SET crmti_caller_id  = NEW.id,
               crmti_caller_typ = typ,
               crmti_src = CASE WHEN c.crmti_direction = 'E' THEN NEW.name ELSE c.crmti_src END,
               crmti_dst = CASE WHEN c.crmti_direction = 'A' THEN NEW.name ELSE c.crmti_dst END
         WHERE (c.crmti_caller_typ IN ('X', 'Y') OR c.crmti_caller_id = 0 OR c.crmti_caller_id IS NULL)
           AND c.crmti_number ~ '[0-9]'
           AND telnummer_formen(c.crmti_number, cc) && nums
        RETURNING c.crmti_id
    LOOP
        PERFORM pg_notify('crmti_change', json_build_object(
            'action', 'backfill',
            'crmti_id', r.crmti_id
        )::text);
    END LOOP;
    RETURN NEW;
EXCEPTION WHEN OTHERS THEN
    -- Der Abgleich ist Komfort — er darf das Speichern des Stammsatzes nie blockieren.
    RAISE WARNING 'backfill_crmti_caller(% %): %', TG_TABLE_NAME, NEW.id, SQLERRM;
    RETURN NEW;
END;
$$;

-- Trigger auf den kivitendo-Standardspalten phone + fax (customer/vendor bleiben
-- unveraendert). Zusatznummern liegen in customer_ext/vendor_ext.phone_numbers (JSON)
-- und werden von SucheNummer separat ausgewertet. INSERT und UPDATE sind getrennte
-- Trigger, weil eine WHEN-Klausel mit OLD bei INSERT nicht erlaubt ist.
DROP TRIGGER IF EXISTS trg_customer_backfill_crmti ON customer;
DROP TRIGGER IF EXISTS trg_customer_backfill_crmti_ins ON customer;
CREATE TRIGGER trg_customer_backfill_crmti_ins
    AFTER INSERT ON customer
    FOR EACH ROW
    WHEN (NEW.phone ~ '[0-9]' OR NEW.fax ~ '[0-9]')
    EXECUTE FUNCTION backfill_crmti_caller();
DROP TRIGGER IF EXISTS trg_customer_backfill_crmti_upd ON customer;
CREATE TRIGGER trg_customer_backfill_crmti_upd
    AFTER UPDATE OF phone, fax ON customer
    FOR EACH ROW
    WHEN (NEW.phone IS DISTINCT FROM OLD.phone OR NEW.fax IS DISTINCT FROM OLD.fax)
    EXECUTE FUNCTION backfill_crmti_caller();

DROP TRIGGER IF EXISTS trg_vendor_backfill_crmti ON vendor;
DROP TRIGGER IF EXISTS trg_vendor_backfill_crmti_ins ON vendor;
CREATE TRIGGER trg_vendor_backfill_crmti_ins
    AFTER INSERT ON vendor
    FOR EACH ROW
    WHEN (NEW.phone ~ '[0-9]' OR NEW.fax ~ '[0-9]')
    EXECUTE FUNCTION backfill_crmti_caller();
DROP TRIGGER IF EXISTS trg_vendor_backfill_crmti_upd ON vendor;
CREATE TRIGGER trg_vendor_backfill_crmti_upd
    AFTER UPDATE OF phone, fax ON vendor
    FOR EACH ROW
    WHEN (NEW.phone IS DISTINCT FROM OLD.phone OR NEW.fax IS DISTINCT FROM OLD.fax)
    EXECUTE FUNCTION backfill_crmti_caller();

-- =============================================================================
-- Weroni — KI-Bürokauffrau (Autonomer Agent)
-- =============================================================================

CREATE TABLE IF NOT EXISTS weroni_memory (
    id              INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    category        TEXT NOT NULL CHECK (category IN ('person', 'preference', 'process', 'lesson', 'fact', 'contact')),
    subject         TEXT NOT NULL,
    content         TEXT NOT NULL,
    importance      INTEGER DEFAULT 5 CHECK (importance BETWEEN 1 AND 10),
    source          TEXT,
    related_id      INTEGER,
    related_type    TEXT,
    created_at      TIMESTAMP DEFAULT NOW(),
    updated_at      TIMESTAMP DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_weroni_memory_category ON weroni_memory (category);
CREATE INDEX IF NOT EXISTS idx_weroni_memory_subject ON weroni_memory USING gin (to_tsvector('german', subject || ' ' || content));

CREATE TABLE IF NOT EXISTS weroni_tasks (
    id              INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    parent_id       INTEGER REFERENCES weroni_tasks(id) ON DELETE CASCADE,
    title           TEXT NOT NULL,
    description     TEXT,
    status          TEXT DEFAULT 'open' CHECK (status IN ('open', 'pending_confirm', 'in_progress', 'waiting', 'done', 'cancelled')),
    priority        INTEGER DEFAULT 5 CHECK (priority BETWEEN 1 AND 10),
    due_date        TIMESTAMP,
    due_reminder    TIMESTAMP,
    assigned_by     TEXT,
    assigned_to     TEXT,
    recurrence      TEXT,
    recurrence_time TIME,
    tags            TEXT[],
    source          TEXT,               -- 'email', 'whatsapp', 'call', 'manual', 'monitor'
    source_ref      TEXT,               -- Referenz (email_subject, phone_number, wa_message_id)
    auto_action     JSONB,              -- Geplante Aktion die bei Bestätigung ausgeführt wird
    created_at      TIMESTAMP DEFAULT NOW(),
    updated_at      TIMESTAMP DEFAULT NOW(),
    completed_at    TIMESTAMP
);


-- Weroni Verarbeitungsstatus: Was wurde schon gelesen/verarbeitet
CREATE TABLE IF NOT EXISTS weroni_monitor_state (
    key             TEXT PRIMARY KEY,
    value           TEXT NOT NULL,
    updated_at      TIMESTAMP DEFAULT NOW()
);

INSERT INTO defaults_oserp (key, value) VALUES ('weroni_monitor_interval', '5') ON CONFLICT (key) DO NOTHING;

CREATE INDEX IF NOT EXISTS idx_weroni_tasks_status ON weroni_tasks (status);
CREATE INDEX IF NOT EXISTS idx_weroni_tasks_parent ON weroni_tasks (parent_id);
CREATE INDEX IF NOT EXISTS idx_weroni_tasks_due ON weroni_tasks (due_date) WHERE status NOT IN ('done', 'cancelled');

CREATE TABLE IF NOT EXISTS weroni_actions (
    id              INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    action_type     TEXT NOT NULL,
    description     TEXT NOT NULL,
    input_data      JSONB,
    output_data     JSONB,
    status          TEXT DEFAULT 'success' CHECK (status IN ('success', 'failed', 'pending', 'cancelled')),
    error_message   TEXT,
    lesson_learned  TEXT,
    employee_id     INTEGER,
    created_at      TIMESTAMP DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_weroni_actions_type ON weroni_actions (action_type);
CREATE INDEX IF NOT EXISTS idx_weroni_actions_created ON weroni_actions (created_at DESC);

CREATE TABLE IF NOT EXISTS weroni_conversations (
    id              INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    session_id      TEXT NOT NULL,
    role            TEXT NOT NULL CHECK (role IN ('user', 'assistant', 'system', 'tool_result')),
    content         TEXT NOT NULL,
    tool_calls      JSONB,
    employee_id     INTEGER,
    created_at      TIMESTAMP DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_weroni_conv_session ON weroni_conversations (session_id, id);

CREATE TABLE IF NOT EXISTS weroni_questions (
    id              INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    question        TEXT NOT NULL,
    context         TEXT,
    context_data    JSONB,
    urgency         INTEGER DEFAULT 5 CHECK (urgency BETWEEN 1 AND 10),
    status          TEXT DEFAULT 'pending' CHECK (status IN ('pending', 'answered', 'dismissed', 'auto_resolved')),
    answer          TEXT,
    answered_by     INTEGER,
    created_at      TIMESTAMP DEFAULT NOW(),
    answered_at     TIMESTAMP
);

CREATE INDEX IF NOT EXISTS idx_weroni_questions_status ON weroni_questions (status) WHERE status = 'pending';

INSERT INTO defaults_oserp (key, value) VALUES ('weroni_enabled', 'false') ON CONFLICT (key) DO NOTHING;
INSERT INTO defaults_oserp (key, value) VALUES ('weroni_mode', 'assistant') ON CONFLICT (key) DO NOTHING;
INSERT INTO defaults_oserp (key, value) VALUES ('weroni_system_prompt', 'Du bist Weroni, die KI-Bürokauffrau. Du bist freundlich, effizient und denkst mit. Du kümmerst dich um Emails, WhatsApp-Nachrichten, Anrufe, Termine, Aufgaben und Bestellungen. Du lernst aus Fehlern und merkst dir wichtige Informationen. Du sprichst Deutsch und bist Teil des Teams.') ON CONFLICT (key) DO NOTHING;
INSERT INTO defaults_oserp (key, value) VALUES ('weroni_phone_number', '') ON CONFLICT (key) DO NOTHING;

-- Weroni Dokumenten-Eingang (gescannte/fotografierte Dokumente)
CREATE TABLE IF NOT EXISTS weroni_documents (
    id              INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    original_name   TEXT NOT NULL,
    mime_type       TEXT NOT NULL,
    file_path       TEXT,                   -- Pfad im Kunden-/Lieferantenordner nach Zuordnung
    doc_type        TEXT,                   -- 'invoice', 'delivery_note', 'letter', 'receipt', 'contract', 'other'
    summary         TEXT,                   -- KI-Zusammenfassung des Inhalts
    extracted_data  JSONB,                  -- Extrahierte Felder (Betrag, Datum, Rechnungsnr, etc.)
    customer_id     INTEGER,
    vendor_id       INTEGER,
    order_id        INTEGER,
    status          TEXT DEFAULT 'pending' CHECK (status IN ('pending', 'analyzed', 'filed', 'rejected')),
    created_at      TIMESTAMP DEFAULT NOW(),
    filed_at        TIMESTAMP
);

CREATE INDEX IF NOT EXISTS idx_weroni_documents_status ON weroni_documents (status);

CREATE OR REPLACE FUNCTION notify_weroni_question() RETURNS trigger AS $$
BEGIN
    PERFORM pg_notify('weroni_question', json_build_object(
        'action', TG_OP,
        'id', NEW.id,
        'urgency', NEW.urgency
    )::TEXT);
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'weroni_question_notify') THEN
        CREATE TRIGGER weroni_question_notify
            AFTER INSERT ON weroni_questions
            FOR EACH ROW
            WHEN (NEW.status = 'pending')
            EXECUTE FUNCTION notify_weroni_question();
    END IF;
END $$;

-- ============================================================================
-- BANKING
-- ============================================================================

CREATE TABLE bank_account_fints (
    id              integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    bank_account_id integer NOT NULL,
    fints_url       text NOT NULL,
    fints_bank_code varchar(20) NOT NULL,
    fints_username  text NOT NULL,
    fints_tan_mode  varchar(50),
    last_sync       timestamp,
    sync_from_date  date,
    persisted_state text,
    itime           timestamp DEFAULT now(),
    mtime           timestamp
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_bank_account_fints_account ON bank_account_fints(bank_account_id);

CREATE TABLE bank_import_log (
    id              integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    bank_account_id integer NOT NULL,
    import_date     timestamp DEFAULT now(),
    from_date       date,
    to_date         date,
    transaction_count integer DEFAULT 0,
    employee_id     integer,
    import_source   varchar(20) DEFAULT 'fints'
);

CREATE TABLE bank_transfer_orders (
    id                     integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    bank_account_id        integer NOT NULL,
    recipient_type         varchar(10),
    recipient_id           integer,
    remote_iban            varchar(40) NOT NULL,
    remote_bic             varchar(20),
    remote_name            text NOT NULL,
    amount                 numeric(15,5) NOT NULL,
    currency               varchar(5) DEFAULT 'EUR',
    purpose                text NOT NULL,
    execution_date         date,
    instant                boolean DEFAULT false,
    batch_id               varchar(40),
    engine                 varchar(10) DEFAULT 'php',
    status                 varchar(20) DEFAULT 'draft',
    source_type            varchar(20),
    source_id              integer,
    employee_id            integer,
    error_message          text,
    submitted_at           timestamp,
    executed_at            timestamp,
    matched_transaction_id integer,
    expired_at             timestamp,
    itime                  timestamp DEFAULT now(),
    mtime                  timestamp
);

CREATE INDEX IF NOT EXISTS idx_bank_transfer_orders_status ON bank_transfer_orders(status);
CREATE INDEX IF NOT EXISTS idx_bank_transfer_orders_account ON bank_transfer_orders(bank_account_id);

-- Ueberweisungsvorlagen-Gruppen (z.B. "Lohn Autoprofis", "Lieferanten April")
CREATE TABLE IF NOT EXISTS transfer_template_groups (
    id          serial PRIMARY KEY,
    name        varchar(100) NOT NULL,
    description text,
    color       varchar(30)  DEFAULT 'primary',
    sort_order  integer      DEFAULT 0,
    itime       timestamp    DEFAULT now()
);

-- Ueberweisungsvorlagen mit Platzhalter-Unterstuetzung im Verwendungszweck.
-- Platzhalter: {MM/JJJJ}, {MM}, {JJJJ}, {DATUM}, {MONAT}
-- Werden beim Anlegen der Ueberweisung client-seitig aufgeloest.
CREATE TABLE IF NOT EXISTS transfer_templates (
    id               serial PRIMARY KEY,
    group_id         integer      REFERENCES transfer_template_groups(id) ON DELETE SET NULL,
    bank_account_id  integer      REFERENCES bank_accounts(id),
    recipient_type   varchar(20),
    recipient_id     integer,
    remote_name      varchar(140) NOT NULL,
    remote_iban      varchar(34)  NOT NULL,
    remote_bic       varchar(11),
    amount           numeric(12,2) NOT NULL,
    purpose_template varchar(140) NOT NULL,
    name             varchar(100),
    sort_order       integer      DEFAULT 0,
    active           boolean      DEFAULT true,
    itime            timestamp    DEFAULT now(),
    mtime            timestamp
);
CREATE INDEX IF NOT EXISTS idx_transfer_templates_group   ON transfer_templates(group_id);
CREATE INDEX IF NOT EXISTS idx_transfer_templates_account ON transfer_templates(bank_account_id);

-- Dauerauftraege: wiederkehrende Zahlungsvorlagen. Beim Ausfuehren wird ein
-- normaler bank_transfer_order erzeugt und via FinTS gesendet.
CREATE TABLE IF NOT EXISTS standing_orders (
    id                  serial PRIMARY KEY,
    bank_account_id     integer NOT NULL REFERENCES bank_accounts(id),
    recipient_type      varchar(20),              -- customer | vendor | other
    recipient_id        integer,
    remote_name         varchar(140) NOT NULL,
    remote_iban         varchar(34)  NOT NULL,
    remote_bic          varchar(11),
    amount              numeric(12,2) NOT NULL,
    purpose             varchar(140) NOT NULL,
    frequency           varchar(20)  NOT NULL,    -- monthly | quarterly | yearly | weekly
    execution_day       integer,                  -- Tag im Monat (1-31) oder Wochentag (1-7)
    start_date          date         NOT NULL,
    end_date            date,
    status              varchar(20)  DEFAULT 'active',  -- active | paused | ended
    last_executed_date  date,
    next_execution_date date,
    employee_id         integer,
    note                text,
    itime               timestamp    DEFAULT now(),
    mtime               timestamp
);
CREATE INDEX IF NOT EXISTS idx_standing_orders_account ON standing_orders(bank_account_id);
CREATE INDEX IF NOT EXISTS idx_standing_orders_next    ON standing_orders(next_execution_date) WHERE status = 'active';

-- Einzugsermächtigungen: SEPA-Lastschrift-Mandate, die Dritte (Gläubiger)
-- berechtigen, vom eigenen Konto einzuziehen. Reines Register, kein FinTS.
CREATE TABLE IF NOT EXISTS sepa_mandates (
    id                  serial PRIMARY KEY,
    bank_account_id     integer REFERENCES bank_accounts(id),
    mandate_reference   varchar(35)  NOT NULL,    -- Mandatsreferenz des Gläubigers
    creditor_name       varchar(140) NOT NULL,
    creditor_id         varchar(35),              -- Gläubiger-ID (AT-02)
    creditor_iban       varchar(34),
    creditor_bic        varchar(11),
    max_amount          numeric(12,2),            -- optionaler Höchstbetrag
    purpose             varchar(140),
    mandate_type        varchar(10)  DEFAULT 'RCUR',  -- RCUR | FRST | FNAL | OOFF
    issued_date         date         NOT NULL,
    first_collection    date,
    last_collection     date,
    revoked_date        date,
    status              varchar(20)  DEFAULT 'active',  -- active | revoked
    note                text,
    employee_id         integer,
    itime               timestamp    DEFAULT now(),
    mtime               timestamp
);
CREATE INDEX IF NOT EXISTS idx_sepa_mandates_account ON sepa_mandates(bank_account_id);

-- SEPA-Lastschrift-Auftraege (Einzuege vom Kundenkonto)
CREATE TABLE IF NOT EXISTS sepa_direct_debit_orders (
    id                  serial PRIMARY KEY,
    bank_account_id     integer NOT NULL REFERENCES bank_accounts(id),
    mandate_id          integer REFERENCES sepa_mandates(id) ON DELETE SET NULL,
    debtor_name         varchar(140) NOT NULL,
    debtor_iban         varchar(34)  NOT NULL,
    debtor_bic          varchar(11),
    mandate_reference   varchar(35)  NOT NULL,
    creditor_id         varchar(35),
    collection_date     date         NOT NULL,
    amount              numeric(12,2) NOT NULL,
    purpose             varchar(140) NOT NULL,
    sequence_type       varchar(10)  DEFAULT 'RCUR',  -- FRST|RCUR|FNAL|OOFF
    status              varchar(20)  DEFAULT 'draft', -- draft|pending_tan|submitted|executed|rejected
    batch_id            varchar(50),
    error_message       text,
    submitted_at        timestamp,
    employee_id         integer,
    itime               timestamp    DEFAULT now(),
    mtime               timestamp
);
CREATE INDEX IF NOT EXISTS idx_sdd_account ON sepa_direct_debit_orders(bank_account_id);
CREATE INDEX IF NOT EXISTS idx_sdd_status  ON sepa_direct_debit_orders(status);

-- Pre-Booking-Mapping fuer Bankabstimmung. Die kivitendo-Tabelle
-- bank_transaction_acc_trans verlangt acc_trans_id NOT NULL — sie eignet sich
-- nur fuer bereits gebuchte Zuordnungen. Diese Tabelle haelt die Zuordnung
-- zwischen Match-Klick und Buchung-Klick. Beim Buchen wird der Eintrag
-- konsumiert und in bank_transaction_acc_trans uebersetzt.
CREATE TABLE bank_transaction_matches (
    bank_transaction_id integer PRIMARY KEY,
    target_type         varchar(10) NOT NULL CHECK (target_type IN ('ar', 'ap')),
    target_id           integer NOT NULL,
    matched_at          timestamp DEFAULT now(),
    matched_by          integer
);

CREATE TABLE bank_matching_rules (
    id                  integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    bank_account_id     integer,
    rule_name           text NOT NULL,
    priority            integer DEFAULT 100,
    match_remote_iban   varchar(40),
    match_remote_name   text,
    match_purpose       text,
    match_amount_min    numeric(15,5),
    match_amount_max    numeric(15,5),
    match_booking_key   varchar(10),
    action_type         varchar(20) NOT NULL,
    action_customer_id  integer,
    action_vendor_id    integer,
    action_chart_id     integer,
    active              boolean DEFAULT true,
    itime               timestamp DEFAULT now()
);

-- Abstimmungsstatus je Bankumsatz. Die kivitendo-Tabelle bank_transactions
-- bleibt unveraendert (nur 'cleared'); alles Weitere liegt hier.
-- match_status: unmatched | matched | booked | ignored
-- Die Gegen-IBAN steht in der kivitendo-Spalte bank_transactions.remote_account_number.
CREATE TABLE bank_transactions_ext (
    bank_transaction_id integer NOT NULL REFERENCES bank_transactions(id) ON DELETE CASCADE,
    match_status        text NOT NULL DEFAULT 'unmatched',
    CONSTRAINT bank_transactions_ext_pkey PRIMARY KEY (bank_transaction_id)
);

COMMENT ON TABLE bank_transactions_ext IS 'opensource-erp-Erweiterung zu bank_transactions (Abstimmungsstatus)';
COMMENT ON COLUMN bank_transactions_ext.match_status IS 'unmatched | matched | booked | ignored';

-- Altlast: match_status und remote_iban lagen frueher direkt in bank_transactions.
-- Daten umziehen und die Spalten entfernen, damit die kivitendo-Tabelle wieder original ist.
DO $bt_ext_legacy$
BEGIN
    IF EXISTS (SELECT 1 FROM information_schema.columns
               WHERE table_schema = 'public' AND table_name = 'bank_transactions'
                 AND column_name = 'match_status') THEN
        INSERT INTO bank_transactions_ext (bank_transaction_id, match_status)
        SELECT id, COALESCE(match_status, 'unmatched') FROM bank_transactions
        ON CONFLICT (bank_transaction_id) DO NOTHING;
        ALTER TABLE bank_transactions DROP COLUMN match_status;
    END IF;

    IF EXISTS (SELECT 1 FROM information_schema.columns
               WHERE table_schema = 'public' AND table_name = 'bank_transactions'
                 AND column_name = 'remote_iban') THEN
        UPDATE bank_transactions
           SET remote_account_number = remote_iban
         WHERE remote_iban IS NOT NULL AND remote_iban <> ''
           AND (remote_account_number IS NULL OR remote_account_number = '');
        ALTER TABLE bank_transactions DROP COLUMN remote_iban;
    END IF;
END
$bt_ext_legacy$;

CREATE OR REPLACE FUNCTION bank_auto_match(p_bank_account_id INTEGER)
RETURNS TABLE(
    bank_transaction_id INTEGER,
    match_type TEXT,
    target_type TEXT,
    target_id INTEGER,
    confidence NUMERIC
) AS $$
#variable_conflict use_column
BEGIN
    -- Liefert pro Bankumsatz **maximal einen** Match — den mit hoechster
    -- Konfidenz aus mehreren Strategien. So entstehen keine doppelten
    -- Zuordnungen wenn z. B. Rechnungsnummer im Purpose UND IBAN+Betrag
    -- gleichzeitig passen.
    --
    -- ZWEI HARTE PLAUSIBILITÄTS-REGELN gelten für JEDE Rechnungs-Strategie:
    --   (a) bt.transdate >= rechnung.transdate — eine Zahlung kann nicht vor
    --       der Rechnung liegen, die sie ausgleicht. Ohne diese Regel wurden
    --       Zahlungseingänge auf Rechnungen gebucht, die es zum
    --       Zahlungszeitpunkt noch gar nicht gab.
    --   (b) ABS(bt.amount) <= offener Betrag + 0,01 — nie mehr zuordnen als
    --       offen ist. Sammelzahlungen über mehrere Rechnungen gehören in
    --       die Sammelzahlungs-Erkennung, nicht komplett auf die erstbeste
    --       Einzelrechnung.
    --
    -- Konfidenz-Stufen (explizite Rechnungsreferenz schlägt Betrags-Zufall —
    -- bei wiederkehrenden Standardpreisen trifft ein reiner Betragsvergleich
    -- sonst systematisch die falsche Rechnung):
    --   0.99  Rechnungsnummer in End-to-End-ID (strukturierter SEPA-Wert)
    --   0.98  Rechnungsnummer im Purpose + Empfaenger-IBAN bestaetigt
    --   0.94  Rechnungsnummer im Purpose (vom Zahler selbst angegeben)
    --   0.92  IBAN passt + exakter offener Betrag (Toleranz 0,01 EUR)
    --   0.85  Zahlenwert aus Purpose endet auf ap.invnumber (z. B. RE9016 -> 9016)
    --   0.80  IBAN passt + Kontakt hat genau eine offene Rechnung
    --   0.78  Name passt + exakter offener Betrag (Fallback ohne IBAN)
    --   0.70  Benutzer-Regel
    RETURN QUERY
    WITH kandidaten AS (
        SELECT bt.id, bt.transdate, bt.amount, bt.purpose, bt.remote_account_number AS remote_iban, bt.remote_name, bt.end_to_end_id
        FROM bank_transactions bt
        WHERE bt.local_bank_account_id = p_bank_account_id
          AND COALESCE((SELECT e.match_status FROM bank_transactions_ext e WHERE e.bank_transaction_id = bt.id), 'unmatched') = 'unmatched'
    ),
    -- Umsätze, in deren Verwendungszweck eine EIGENE Rechnungsnummer steht —
    -- egal ob die Rechnung noch offen oder längst bezahlt ist. Der Zahler hat
    -- damit gesagt, was er begleicht. Greift dann keine der
    -- Rechnungsnummer-Strategien (weil die Rechnung schon bezahlt ist), ist das
    -- ein Fall für den Menschen — und NICHT für einen Betragsvergleich, der
    -- bei wiederkehrenden Standardpreisen die nächstbeste fremde Rechnung
    -- greift. Genau so entstanden Zahlungen auf noch nicht existierende
    -- Rechnungen.
    -- Umsetzung über Tokens statt Regex-je-Rechnung: aus Zweck und
    -- End-to-End-ID werden die zusammenhängenden alphanumerischen Blöcke
    -- gezogen und per Gleichheit gegen invnumber gejoint (nutzt
    -- ar_invnumber_key / ap_invnumber_key). Das ist exakt äquivalent zum
    -- Regex '(^|[^[:alnum:]])invnumber($|[^[:alnum:]])' — der verlangt
    -- ebenfalls, dass die Nummer einen vollständigen alnum-Block bildet —
    -- aber es vergleicht nicht mehr jeden Umsatz gegen jede Rechnung.
    mit_rechnungsbezug AS MATERIALIZED (
        SELECT DISTINCT k.id
        FROM kandidaten k
        CROSS JOIN LATERAL regexp_matches(
            coalesce(k.purpose, '') || ' ' || coalesce(k.end_to_end_id, ''),
            '[[:alnum:]]{4,}', 'g') AS t(token)
        WHERE EXISTS (SELECT 1 FROM ar x WHERE x.invnumber = t.token[1])
           OR EXISTS (SELECT 1 FROM ap y WHERE y.invnumber = t.token[1])
    )
    SELECT bank_transaction_id, match_type, target_type, target_id, confidence
    FROM (
        SELECT DISTINCT ON (bank_transaction_id)
            bank_transaction_id, match_type, target_type, target_id, confidence
        FROM (
            -- ── EINGAENGE (Kunden zahlen Ausgangsrechnungen) ──────────────────

            -- 0a. End-to-End-ID enthaelt AR-Nummer (hoechste Konfidenz —
            --     strukturierter Wert, kommt direkt aus dem SEPA-Beleg)
            SELECT bt.id AS bank_transaction_id,
                   'end_to_end_id'::TEXT AS match_type,
                   'ar'::TEXT AS target_type,
                   ar.id AS target_id,
                   0.99::NUMERIC AS confidence
            FROM bank_transactions bt
            JOIN ar ON (ar.amount - ar.paid) > 0.01
                    AND bt.transdate >= ar.transdate
                    AND bt.amount <= (ar.amount - ar.paid) + 0.01
                    AND length(ar.invnumber) >= 4
                    AND bt.end_to_end_id IS NOT NULL
                    AND bt.end_to_end_id ~ ('(^|[^[:alnum:]])' || ar.invnumber || '($|[^[:alnum:]])')
            WHERE bt.local_bank_account_id = p_bank_account_id
              AND COALESCE((SELECT e.match_status FROM bank_transactions_ext e WHERE e.bank_transaction_id = bt.id), 'unmatched') = 'unmatched'
              AND bt.amount > 0

            UNION ALL

            -- 1a. AR-Nummer im Purpose UND Kunden-IBAN passt (zwei Signale)
            SELECT bt.id AS bank_transaction_id,
                   'invnumber_and_iban'::TEXT AS match_type,
                   'ar'::TEXT AS target_type,
                   ar.id AS target_id,
                   0.98::NUMERIC AS confidence
            FROM bank_transactions bt
            JOIN customer c ON c.iban = bt.remote_account_number AND bt.remote_account_number IS NOT NULL
            JOIN ar ON ar.customer_id = c.id
                    AND (ar.amount - ar.paid) > 0.01
                    AND bt.transdate >= ar.transdate
                    AND bt.amount <= (ar.amount - ar.paid) + 0.01
                    AND length(ar.invnumber) >= 4
                    AND bt.purpose ~ ('(^|[^[:alnum:]])' || ar.invnumber || '($|[^[:alnum:]])')
            WHERE bt.local_bank_account_id = p_bank_account_id
              AND COALESCE((SELECT e.match_status FROM bank_transactions_ext e WHERE e.bank_transaction_id = bt.id), 'unmatched') = 'unmatched'
              AND bt.amount > 0

            UNION ALL

            -- 1b. AR-Nummer im Purpose ohne IBAN. Der Zahler hat die Nummer
            --     selbst angegeben — das ist ein stärkeres Signal als ein
            --     zufällig passender Betrag und rangiert deshalb über 2.
            SELECT bt.id, 'invnumber_in_purpose', 'ar'::TEXT, ar.id, 0.94
            FROM bank_transactions bt
            JOIN ar ON (ar.amount - ar.paid) > 0.01
                    AND bt.transdate >= ar.transdate
                    AND bt.amount <= (ar.amount - ar.paid) + 0.01
                    AND length(ar.invnumber) >= 4
                    AND bt.purpose ~ ('(^|[^[:alnum:]])' || ar.invnumber || '($|[^[:alnum:]])')
            WHERE bt.local_bank_account_id = p_bank_account_id
              AND COALESCE((SELECT e.match_status FROM bank_transactions_ext e WHERE e.bank_transaction_id = bt.id), 'unmatched') = 'unmatched'
              AND bt.amount > 0

            UNION ALL

            -- 2. Kunden-IBAN + exakter offener Betrag (Toleranz 0,01)
            SELECT bt.id, 'iban_amount_match', 'ar'::TEXT, ar.id, 0.92
            FROM bank_transactions bt
            JOIN customer c ON c.iban = bt.remote_account_number AND bt.remote_account_number IS NOT NULL
            JOIN ar ON ar.customer_id = c.id
                    AND ABS((ar.amount - ar.paid) - bt.amount) < 0.01
                    AND bt.transdate >= ar.transdate
                    AND ar.paid < ar.amount
            WHERE bt.local_bank_account_id = p_bank_account_id
              AND COALESCE((SELECT e.match_status FROM bank_transactions_ext e WHERE e.bank_transaction_id = bt.id), 'unmatched') = 'unmatched'
              AND bt.amount > 0
              AND bt.id NOT IN (SELECT id FROM mit_rechnungsbezug)

            UNION ALL

            -- 3. Kunden-IBAN + Kunde hat genau eine offene Rechnung
            SELECT bt.id, 'iban_single_open', 'ar'::TEXT, ar.id, 0.80
            FROM bank_transactions bt
            JOIN customer c ON c.iban = bt.remote_account_number AND bt.remote_account_number IS NOT NULL
            JOIN LATERAL (
                SELECT id, amount, paid
                FROM ar
                WHERE customer_id = c.id AND (amount - paid) > 0.01
                  AND bt.transdate >= ar.transdate
                LIMIT 2
            ) ar_count ON true
            JOIN ar ON ar.id = ar_count.id
                    AND bt.amount <= (ar.amount - ar.paid) + 0.01
            WHERE bt.local_bank_account_id = p_bank_account_id
              AND COALESCE((SELECT e.match_status FROM bank_transactions_ext e WHERE e.bank_transaction_id = bt.id), 'unmatched') = 'unmatched'
              AND bt.amount > 0
              AND bt.id NOT IN (SELECT id FROM mit_rechnungsbezug)
            GROUP BY bt.id, ar.id
            HAVING count(*) = 1

            UNION ALL

            -- 3b. Name aus remote_name passt zu customer.name + exakter Betrag
            --     Fallback wenn IBAN fehlt (z. B. Sammelauftrag der Bank).
            SELECT bt.id, 'name_amount_match', 'ar'::TEXT, ar.id, 0.78
            FROM bank_transactions bt
            JOIN customer c ON c.name ILIKE '%' || bt.remote_name || '%'
                            OR bt.remote_name ILIKE '%' || c.name || '%'
            JOIN ar ON ar.customer_id = c.id
                    AND ABS((ar.amount - ar.paid) - bt.amount) < 0.01
                    AND bt.transdate >= ar.transdate
                    AND ar.paid < ar.amount
            WHERE bt.local_bank_account_id = p_bank_account_id
              AND COALESCE((SELECT e.match_status FROM bank_transactions_ext e WHERE e.bank_transaction_id = bt.id), 'unmatched') = 'unmatched'
              AND bt.amount > 0
              AND bt.remote_account_number IS NULL
              AND length(bt.remote_name) >= 4
              AND bt.id NOT IN (SELECT id FROM mit_rechnungsbezug)

            UNION ALL

            -- ── AUSGAENGE (eigene Zahlungen an Lieferanten) ──────────────────

            -- 0b. End-to-End-ID enthaelt AP-Nummer
            SELECT bt.id, 'end_to_end_id', 'ap'::TEXT, ap.id, 0.99
            FROM bank_transactions bt
            JOIN ap ON (ap.amount - ap.paid) > 0.01
                    AND bt.transdate >= ap.transdate
                    AND ABS(bt.amount) <= (ap.amount - ap.paid) + 0.01
                    AND length(ap.invnumber) >= 4
                    AND bt.end_to_end_id IS NOT NULL
                    AND bt.end_to_end_id ~ ('(^|[^[:alnum:]])' || ap.invnumber || '($|[^[:alnum:]])')
            WHERE bt.local_bank_account_id = p_bank_account_id
              AND COALESCE((SELECT e.match_status FROM bank_transactions_ext e WHERE e.bank_transaction_id = bt.id), 'unmatched') = 'unmatched'
              AND bt.amount < 0

            UNION ALL

            -- 4a. AP-Nummer im Purpose UND Lieferanten-IBAN
            SELECT bt.id, 'invnumber_and_iban', 'ap'::TEXT, ap.id, 0.98
            FROM bank_transactions bt
            JOIN vendor v ON v.iban = bt.remote_account_number AND bt.remote_account_number IS NOT NULL
            JOIN ap ON ap.vendor_id = v.id
                    AND (ap.amount - ap.paid) > 0.01
                    AND bt.transdate >= ap.transdate
                    AND ABS(bt.amount) <= (ap.amount - ap.paid) + 0.01
                    AND length(ap.invnumber) >= 4
                    AND bt.purpose ~ ('(^|[^[:alnum:]])' || ap.invnumber || '($|[^[:alnum:]])')
            WHERE bt.local_bank_account_id = p_bank_account_id
              AND COALESCE((SELECT e.match_status FROM bank_transactions_ext e WHERE e.bank_transaction_id = bt.id), 'unmatched') = 'unmatched'
              AND bt.amount < 0

            UNION ALL

            -- 4b. AP-Nummer im Purpose ohne IBAN
            SELECT bt.id, 'invnumber_in_purpose', 'ap'::TEXT, ap.id, 0.94
            FROM bank_transactions bt
            JOIN ap ON (ap.amount - ap.paid) > 0.01
                    AND bt.transdate >= ap.transdate
                    AND ABS(bt.amount) <= (ap.amount - ap.paid) + 0.01
                    AND length(ap.invnumber) >= 4
                    AND bt.purpose ~ ('(^|[^[:alnum:]])' || ap.invnumber || '($|[^[:alnum:]])')
            WHERE bt.local_bank_account_id = p_bank_account_id
              AND COALESCE((SELECT e.match_status FROM bank_transactions_ext e WHERE e.bank_transaction_id = bt.id), 'unmatched') = 'unmatched'
              AND bt.amount < 0

            UNION ALL

            -- 4c. Suffix-Match: AP-Nummer ist Suffix einer Zahl im Purpose.
            --     Beispiel: Purpose "Rechnung RE9016", ap.invnumber "9016".
            --     Wir extrahieren alle 4+stelligen Zahlen aus dem Purpose und
            --     pruefen ob eine davon mit der invnumber endet.
            SELECT bt.id, 'invnumber_suffix', 'ap'::TEXT, ap.id, 0.85
            FROM bank_transactions bt
            CROSS JOIN LATERAL regexp_matches(bt.purpose, '\d{4,}', 'g') AS m(token)
            JOIN ap ON (ap.amount - ap.paid) > 0.01
                    AND bt.transdate >= ap.transdate
                    AND ABS(bt.amount) <= (ap.amount - ap.paid) + 0.01
                    AND length(ap.invnumber) >= 4
                    AND m.token[1] LIKE '%' || ap.invnumber
                    AND length(m.token[1]) - length(ap.invnumber) <= 3  -- max 3 Praefix-Zeichen
            WHERE bt.local_bank_account_id = p_bank_account_id
              AND COALESCE((SELECT e.match_status FROM bank_transactions_ext e WHERE e.bank_transaction_id = bt.id), 'unmatched') = 'unmatched'
              AND bt.amount < 0

            UNION ALL

            -- 5. Lieferanten-IBAN + exakter offener Betrag (Toleranz 0,01)
            SELECT bt.id, 'iban_amount_match', 'ap'::TEXT, ap.id, 0.92
            FROM bank_transactions bt
            JOIN vendor v ON v.iban = bt.remote_account_number AND bt.remote_account_number IS NOT NULL
            JOIN ap ON ap.vendor_id = v.id
                    AND ABS((ap.amount - ap.paid) - ABS(bt.amount)) < 0.01
                    AND bt.transdate >= ap.transdate
                    AND ap.paid < ap.amount
            WHERE bt.local_bank_account_id = p_bank_account_id
              AND COALESCE((SELECT e.match_status FROM bank_transactions_ext e WHERE e.bank_transaction_id = bt.id), 'unmatched') = 'unmatched'
              AND bt.amount < 0
              AND bt.id NOT IN (SELECT id FROM mit_rechnungsbezug)

            UNION ALL

            -- 6. Lieferanten-IBAN + Lieferant hat genau eine offene Rechnung
            SELECT bt.id, 'iban_single_open', 'ap'::TEXT, ap.id, 0.80
            FROM bank_transactions bt
            JOIN vendor v ON v.iban = bt.remote_account_number AND bt.remote_account_number IS NOT NULL
            JOIN LATERAL (
                SELECT id
                FROM ap
                WHERE vendor_id = v.id AND (amount - paid) > 0.01
                  AND bt.transdate >= ap.transdate
                LIMIT 2
            ) ap_count ON true
            JOIN ap ON ap.id = ap_count.id
                    AND ABS(bt.amount) <= (ap.amount - ap.paid) + 0.01
            WHERE bt.local_bank_account_id = p_bank_account_id
              AND COALESCE((SELECT e.match_status FROM bank_transactions_ext e WHERE e.bank_transaction_id = bt.id), 'unmatched') = 'unmatched'
              AND bt.amount < 0
              AND bt.id NOT IN (SELECT id FROM mit_rechnungsbezug)
            GROUP BY bt.id, ap.id
            HAVING count(*) = 1

            UNION ALL

            -- 7. Benutzer-Regeln
            SELECT bt.id, 'user_rule',
                   CASE bmr.action_type
                       WHEN 'assign_customer' THEN 'customer'
                       WHEN 'assign_vendor'   THEN 'vendor'
                       WHEN 'assign_chart'    THEN 'chart'
                       WHEN 'ignore'          THEN 'ignore'
                   END::TEXT,
                   COALESCE(bmr.action_customer_id, bmr.action_vendor_id, bmr.action_chart_id, 0),
                   0.70
            FROM bank_transactions bt
            JOIN bank_matching_rules bmr ON bmr.active
                AND (bmr.bank_account_id IS NULL OR bmr.bank_account_id = bt.local_bank_account_id)
                AND (bmr.match_remote_iban IS NULL OR bt.remote_account_number = bmr.match_remote_iban)
                AND (bmr.match_remote_name IS NULL OR bt.remote_name ILIKE '%' || bmr.match_remote_name || '%')
                AND (bmr.match_purpose IS NULL OR bt.purpose ILIKE '%' || bmr.match_purpose || '%')
                AND (bmr.match_amount_min IS NULL OR ABS(bt.amount) >= bmr.match_amount_min)
                AND (bmr.match_amount_max IS NULL OR ABS(bt.amount) <= bmr.match_amount_max)
                AND (bmr.match_booking_key IS NULL OR bt.transaction_code = bmr.match_booking_key)
            WHERE bt.local_bank_account_id = p_bank_account_id
              AND COALESCE((SELECT e.match_status FROM bank_transactions_ext e WHERE e.bank_transaction_id = bt.id), 'unmatched') = 'unmatched'
        ) AS all_matches
        ORDER BY bank_transaction_id, confidence DESC
    ) AS best_per_tx
    ORDER BY confidence DESC, bank_transaction_id;
END;
$$ LANGUAGE plpgsql;

-- Drucker: opensource-erp-Zusatzfelder zur kivitendo-Tabelle printers
CREATE TABLE printers_ext (
    printer_id   integer NOT NULL REFERENCES printers(id) ON DELETE CASCADE,
    hide_factura boolean NOT NULL DEFAULT false,
    CONSTRAINT printers_ext_pkey PRIMARY KEY (printer_id)
);

COMMENT ON TABLE printers_ext IS 'opensource-erp-Erweiterung zu printers';
COMMENT ON COLUMN printers_ext.hide_factura IS 'Drucker in der Faktura-Druckerauswahl ausblenden';

-- Altlast: hide_factura lag frueher direkt in printers.
DO $printers_ext_legacy$
BEGIN
    IF EXISTS (SELECT 1 FROM information_schema.columns
               WHERE table_schema = 'public' AND table_name = 'printers'
                 AND column_name = 'hide_factura') THEN
        INSERT INTO printers_ext (printer_id, hide_factura)
        SELECT id, COALESCE(hide_factura, false) FROM printers
        ON CONFLICT (printer_id) DO NOTHING;
        ALTER TABLE printers DROP COLUMN hide_factura;
    END IF;
END
$printers_ext_legacy$;

-- ============================================================================
-- KAMERA / VIDEOÜBERWACHUNG (Frigate NVR Integration)
-- ============================================================================

CREATE TABLE camera (
    id INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name TEXT NOT NULL,
    cam_key TEXT,
    stream_url TEXT,
    location TEXT,
    active BOOLEAN NOT NULL DEFAULT true,
    sort_order INTEGER NOT NULL DEFAULT 0,
    motion_threshold NUMERIC(4,2) DEFAULT 1.5,
    min_score NUMERIC(3,2) DEFAULT 0.45,
    record_clips BOOLEAN DEFAULT TRUE,
    analysis_fps SMALLINT DEFAULT 2,
    pre_record_secs SMALLINT DEFAULT 3,
    post_record_secs SMALLINT DEFAULT 5,
    itime TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    mtime TIMESTAMP WITHOUT TIME ZONE,
    CONSTRAINT camera_cam_key_unique UNIQUE (cam_key)
);

COMMENT ON TABLE camera IS 'Kamera-Stammdaten';
COMMENT ON COLUMN camera.name IS 'Anzeigename der Kamera (z.B. Lager Eingang)';
COMMENT ON COLUMN camera.cam_key IS 'Eindeutiger Schlüssel der Kamera (Slug, z.B. lager_eingang) — wird als Stream-Name in go2rtc verwendet';
COMMENT ON COLUMN camera.stream_url IS 'RTSP Stream-URL der Kamera';
COMMENT ON COLUMN camera.location IS 'Standortbeschreibung';
COMMENT ON COLUMN camera.active IS 'Kamera aktiv/inaktiv';
COMMENT ON COLUMN camera.sort_order IS 'Sortierreihenfolge in der Übersicht';

CREATE TABLE camera_zone (
    id INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    camera_id INTEGER NOT NULL REFERENCES camera(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    zone_key TEXT NOT NULL,
    color TEXT DEFAULT '#FF5722',
    coordinates JSONB,
    purpose TEXT NOT NULL DEFAULT 'detect',
    itime TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    mtime TIMESTAMP WITHOUT TIME ZONE,
    CONSTRAINT camera_zone_unique UNIQUE (camera_id, zone_key)
);

COMMENT ON TABLE camera_zone IS 'Überwachungszonen pro Kamera';
COMMENT ON COLUMN camera_zone.name IS 'Anzeigename der Zone (z.B. Wareneingang)';
COMMENT ON COLUMN camera_zone.zone_key IS 'Eindeutiger Schlüssel der Zone (Slug)';
COMMENT ON COLUMN camera_zone.color IS 'Farbe für UI-Anzeige (Hex)';
COMMENT ON COLUMN camera_zone.purpose IS 'Verwendung: detect = Überwachungszone (hat eine Kamera solche Zonen, zählen nur Objekte darin), alarm = Alarmbereich der Lichtautomatik (Person darin schaltet in der Alarmzeit das komplette Licht ein; grenzt die Überwachung nicht ein)';

CREATE INDEX idx_camera_zone_camera_id ON camera_zone(camera_id);

CREATE TABLE camera_event (
    id INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    event_id TEXT,
    camera_id INTEGER REFERENCES camera(id) ON DELETE SET NULL,
    camera_name TEXT NOT NULL,
    label TEXT NOT NULL,
    zones TEXT[],
    score NUMERIC(4,3),
    snapshot_url TEXT,
    clip_url TEXT,
    started_at TIMESTAMP WITHOUT TIME ZONE NOT NULL,
    ended_at TIMESTAMP WITHOUT TIME ZONE,
    acknowledged BOOLEAN NOT NULL DEFAULT false,
    acknowledged_by INTEGER,
    notes TEXT,
    itime TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    CONSTRAINT camera_event_id_unique UNIQUE (event_id)
);

COMMENT ON TABLE camera_event IS 'Erkannte Ereignisse des Kamera-Monitors (Personen, Fahrzeuge, Tiere etc.)';
COMMENT ON COLUMN camera_event.event_id IS 'Eindeutige Event-ID (UUID-Prefix, generiert vom camera_monitor)';
COMMENT ON COLUMN camera_event.camera_name IS 'Kamera-Schlüssel (cam_key, auch ohne Stammdaten nutzbar)';
COMMENT ON COLUMN camera_event.label IS 'Erkanntes Objekt (person, car, dog, cat etc.)';
COMMENT ON COLUMN camera_event.zones IS 'Betroffene Zonen als Array';
COMMENT ON COLUMN camera_event.score IS 'Erkennungsgenauigkeit (0.000 - 1.000)';
COMMENT ON COLUMN camera_event.snapshot_url IS 'URL zum Snapshot-Bild';
COMMENT ON COLUMN camera_event.clip_url IS 'URL zum Video-Clip';
COMMENT ON COLUMN camera_event.started_at IS 'Zeitpunkt des Eventbeginns';
COMMENT ON COLUMN camera_event.ended_at IS 'Zeitpunkt des Eventendes';
COMMENT ON COLUMN camera_event.acknowledged IS 'Event wurde vom Benutzer gesehen/bestätigt';
COMMENT ON COLUMN camera_event.acknowledged_by IS 'Employee-ID der Person die bestätigt hat';
COMMENT ON COLUMN camera_event.notes IS 'Optionale Notizen zum Event';

CREATE INDEX idx_camera_event_camera_id ON camera_event(camera_id);
CREATE INDEX idx_camera_event_started_at ON camera_event(started_at DESC);
CREATE INDEX idx_camera_event_label ON camera_event(label);
CREATE INDEX idx_camera_event_acknowledged ON camera_event(acknowledged) WHERE NOT acknowledged;

CREATE TABLE camera_device (
    id INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name TEXT NOT NULL,
    device_type TEXT NOT NULL DEFAULT 'shelly',
    host TEXT NOT NULL,
    channel SMALLINT NOT NULL DEFAULT 0,
    pulse_ms INTEGER NOT NULL DEFAULT 300,
    active BOOLEAN NOT NULL DEFAULT true,
    kind TEXT NOT NULL DEFAULT 'pulse',
    light_until TIMESTAMP WITHOUT TIME ZONE,
    itime TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    mtime TIMESTAMP WITHOUT TIME ZONE
);

COMMENT ON TABLE camera_device IS 'Schaltgeräte (z.B. Shelly am Torantrieb), die eine Kamera-Regel oder ein Benutzer schalten kann';
COMMENT ON COLUMN camera_device.name IS 'Anzeigename des Geräts (z.B. Tor A)';
COMMENT ON COLUMN camera_device.device_type IS 'Geräteart: shelly (ab Generation 2, RPC-Schnittstelle), shelly_gen1 (Generation 1)';
COMMENT ON COLUMN camera_device.host IS 'Adresse des Geräts im lokalen Netz (IP oder Hostname, optional mit Port)';
COMMENT ON COLUMN camera_device.channel IS 'Schaltkanal am Gerät (0 = erster Ausgang)';
COMMENT ON COLUMN camera_device.pulse_ms IS 'Impulsdauer in Millisekunden: der Ausgang schaltet ein und fällt danach von selbst ab (0 = dauerhaft einschalten)';
COMMENT ON COLUMN camera_device.active IS 'Gerät aktiv/inaktiv (inaktive Geräte werden nie geschaltet)';
COMMENT ON COLUMN camera_device.kind IS 'Art: pulse = Impuls (z.B. Torantrieb, schaltet nur per Regel oder von Hand), light = Licht (schaltet die Lichtautomatik für camera_light_minutes ein)';
COMMENT ON COLUMN camera_device.light_until IS 'Lichtautomatik: bis zu diesem Zeitpunkt ist das Licht eingeschaltet worden (NULL oder vergangen = die Automatik hält es gerade nicht an)';

CREATE TABLE camera_light_camera (
    device_id INTEGER NOT NULL REFERENCES camera_device(id) ON DELETE CASCADE,
    camera_id INTEGER NOT NULL REFERENCES camera(id) ON DELETE CASCADE,
    itime TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    CONSTRAINT camera_light_camera_pkey PRIMARY KEY (device_id, camera_id)
);

COMMENT ON TABLE camera_light_camera IS 'Lichtautomatik: welche Kameras den Raum eines Lichts sehen. Erkennt eine dieser Kameras eine Person, geht dieses Licht an (in der Alarmzeit alle Lichter)';
COMMENT ON COLUMN camera_light_camera.device_id IS 'Licht (camera_device mit kind = light)';
COMMENT ON COLUMN camera_light_camera.camera_id IS 'Kamera, die den Raum dieses Lichts sieht';

CREATE INDEX idx_camera_light_camera_camera_id ON camera_light_camera(camera_id);

CREATE TABLE camera_rule (
    id INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name TEXT NOT NULL,
    camera_id INTEGER REFERENCES camera(id) ON DELETE CASCADE,
    zone_id INTEGER REFERENCES camera_zone(id) ON DELETE CASCADE,
    labels TEXT[] NOT NULL DEFAULT '{person}',
    time_from TIME,
    time_to TIME,
    days_of_week INTEGER[] DEFAULT '{0,1,2,3,4,5,6}',
    min_score NUMERIC(4,3) DEFAULT 0.700,
    action TEXT NOT NULL DEFAULT 'notify',
    action_config JSONB DEFAULT '{}',
    active BOOLEAN NOT NULL DEFAULT true,
    cooldown_seconds INTEGER NOT NULL DEFAULT 300,
    last_triggered_at TIMESTAMP WITHOUT TIME ZONE,
    trigger_count INTEGER NOT NULL DEFAULT 0,
    device_id INTEGER REFERENCES camera_device(id) ON DELETE SET NULL,
    business_hours BOOLEAN NOT NULL DEFAULT false,
    debug_until TIMESTAMP WITHOUT TIME ZONE,
    itime TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    mtime TIMESTAMP WITHOUT TIME ZONE
);

COMMENT ON TABLE camera_rule IS 'Alarmregeln: wann und wie bei Kamera-Events reagiert wird';
COMMENT ON COLUMN camera_rule.name IS 'Regelname (z.B. Lager nachts - Person)';
COMMENT ON COLUMN camera_rule.camera_id IS 'Kamera (NULL = alle Kameras)';
COMMENT ON COLUMN camera_rule.zone_id IS 'Zone (NULL = alle Zonen der Kamera)';
COMMENT ON COLUMN camera_rule.labels IS 'Erkannte Objekte die triggern (z.B. {person,car}); headlight_flash = Fahrzeug gibt zweimal Lichthupe';
COMMENT ON COLUMN camera_rule.time_from IS 'Zeitfenster Beginn (NULL = immer)';
COMMENT ON COLUMN camera_rule.time_to IS 'Zeitfenster Ende';
COMMENT ON COLUMN camera_rule.days_of_week IS 'Wochentage (0=So, 1=Mo, ..., 6=Sa)';
COMMENT ON COLUMN camera_rule.min_score IS 'Mindest-Erkennungsgenauigkeit';
COMMENT ON COLUMN camera_rule.action IS 'Aktion: notify, whatsapp, email, log, switch_device (Schaltgerät aus device_id schalten)';
COMMENT ON COLUMN camera_rule.action_config IS 'JSON-Konfiguration für die Aktion (z.B. {"phone": "+49...", "message": "..."})';
COMMENT ON COLUMN camera_rule.active IS 'Regel aktiv/inaktiv';
COMMENT ON COLUMN camera_rule.cooldown_seconds IS 'Mindestabstand zwischen zwei Auslösungen (Sekunden)';
COMMENT ON COLUMN camera_rule.last_triggered_at IS 'Letzter Auslösezeitpunkt (für Cooldown)';
COMMENT ON COLUMN camera_rule.trigger_count IS 'Anzahl der bisherigen Auslösungen';
COMMENT ON COLUMN camera_rule.device_id IS 'Schaltgerät für die Aktion switch_device (z.B. Torantrieb)';
COMMENT ON COLUMN camera_rule.business_hours IS 'Statt time_from/time_to gilt die Arbeitszeit der Firma (company_business_hours) an den Tagen aus days_of_week, nicht an Feiertagen (is_holiday)';
COMMENT ON COLUMN camera_rule.debug_until IS 'Testbetrieb: bis zu diesem Zeitpunkt gilt die Regel immer, Wochentage, Uhrzeiten und Feiertage zählen nicht; NULL = aus';

CREATE TABLE camera_device_log (
    id INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    device_id INTEGER REFERENCES camera_device(id) ON DELETE SET NULL,
    device_name TEXT NOT NULL,
    source TEXT NOT NULL,
    rule_id INTEGER REFERENCES camera_rule(id) ON DELETE SET NULL,
    event_id TEXT,
    employee_id INTEGER,
    success BOOLEAN NOT NULL,
    message TEXT,
    itime TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW()
);

COMMENT ON TABLE camera_device_log IS 'Protokoll: wann welches Schaltgerät wodurch geschaltet wurde (Regel oder Benutzer)';
COMMENT ON COLUMN camera_device_log.device_name IS 'Name des Geräts zum Zeitpunkt des Schaltens (bleibt lesbar, wenn das Gerät gelöscht wird)';
COMMENT ON COLUMN camera_device_log.source IS 'Auslöser: rule (Kamera-Regel), manual (Benutzer in der Oberfläche) oder light (Lichtautomatik)';
COMMENT ON COLUMN camera_device_log.rule_id IS 'Auslösende Regel (nur bei source = rule)';
COMMENT ON COLUMN camera_device_log.event_id IS 'Kamera-Ereignis, das die Regel oder die Lichtautomatik ausgelöst hat (camera_event.event_id)';
COMMENT ON COLUMN camera_device_log.employee_id IS 'Benutzer, der von Hand geschaltet hat (nur bei source = manual)';
COMMENT ON COLUMN camera_device_log.success IS 'Gerät hat den Schaltbefehl angenommen';
COMMENT ON COLUMN camera_device_log.message IS 'Antwort des Geräts oder Fehlertext';

CREATE INDEX idx_camera_device_log_device_id ON camera_device_log(device_id);
CREATE INDEX idx_camera_device_log_itime ON camera_device_log(itime DESC);

-- Arbeitszeit der Firma aus der Konfiguration (lxcars_arbeitsbeginn, lxcars_arbeitsende).
-- Fehlt ein Wert oder ist er keine Uhrzeit, gilt die Vorgabe der Konfiguration: 08:00 bis 17:00.
CREATE OR REPLACE FUNCTION company_business_hours()
    RETURNS TABLE (time_from time, time_to time)
    LANGUAGE sql
    STABLE
AS $BODY$
    SELECT COALESCE((SELECT btrim(value)::time FROM defaults_oserp
                      WHERE key = 'lxcars_arbeitsbeginn' AND btrim(value) ~ '^([01]?[0-9]|2[0-3]):[0-5][0-9]$'), time '08:00'),
           COALESCE((SELECT btrim(value)::time FROM defaults_oserp
                      WHERE key = 'lxcars_arbeitsende' AND btrim(value) ~ '^([01]?[0-9]|2[0-3]):[0-5][0-9]$'), time '17:00')
$BODY$;

-- Warum eine Kamera-Regel zu einem Zeitpunkt nicht gilt; NULL = sie gilt.
-- weekday = Wochentag nicht gewählt, holiday = Feiertag, business_hours = außerhalb der
-- Arbeitszeit, time_window = außerhalb der eigenen Uhrzeiten. Im Testbetrieb
-- (debug_until) gilt die Regel immer. Ein Zeitfenster über Mitternacht (22:00 bis 06:00)
-- gilt von der ersten Uhrzeit bis Mitternacht und von Mitternacht bis zur zweiten.
CREATE OR REPLACE FUNCTION camera_rule_block_reason(p_rule camera_rule, p_now timestamp DEFAULT LOCALTIMESTAMP)
    RETURNS text
    LANGUAGE sql
    STABLE
AS $BODY$
    SELECT CASE
        WHEN p_rule.debug_until > p_now THEN NULL
        WHEN cardinality(p_rule.days_of_week) > 0
             AND NOT (EXTRACT(DOW FROM p_now)::int = ANY (p_rule.days_of_week)) THEN 'weekday'
        WHEN p_rule.business_hours AND is_holiday(p_now::date) THEN 'holiday'
        WHEN p_rule.business_hours AND NOT w.in_business THEN 'business_hours'
        WHEN NOT p_rule.business_hours AND p_rule.time_from IS NOT NULL AND p_rule.time_to IS NOT NULL
             AND NOT CASE WHEN p_rule.time_from <= p_rule.time_to
                          THEN w.t BETWEEN p_rule.time_from AND p_rule.time_to
                          ELSE w.t >= p_rule.time_from OR w.t <= p_rule.time_to END THEN 'time_window'
    END
    FROM (SELECT t.t, CASE WHEN b.time_from <= b.time_to
                           THEN t.t BETWEEN b.time_from AND b.time_to
                           ELSE t.t >= b.time_from OR t.t <= b.time_to END AS in_business
            FROM (SELECT date_trunc('second', p_now)::time AS t) t
           CROSS JOIN company_business_hours() b) w
$BODY$;

-- Eine Regel beanspruchen: prüft, ob sie jetzt gilt und ob ihre Wartezeit abgelaufen ist,
-- und vermerkt die Auslösung. Rückgabe ok oder der Grund, warum nicht (inactive, cooldown
-- oder ein Wert aus camera_rule_block_reason). Gilt eine Schaltregel wegen der Zeit nicht,
-- steht das im Schaltprotokoll: sonst bliebe offen, warum das Tor trotz Lichthupe zu blieb.
CREATE OR REPLACE FUNCTION camera_rule_claim(p_rule_id integer, p_event_id text DEFAULT NULL)
    RETURNS text
    LANGUAGE plpgsql
AS $BODY$
DECLARE
    v_rule camera_rule;
    v_reason text;
BEGIN
    SELECT * INTO v_rule FROM camera_rule WHERE id = p_rule_id FOR UPDATE;
    IF NOT FOUND OR NOT v_rule.active THEN
        RETURN 'inactive';
    END IF;

    v_reason := camera_rule_block_reason(v_rule, LOCALTIMESTAMP);
    IF v_reason IS NULL
       AND v_rule.last_triggered_at + v_rule.cooldown_seconds * INTERVAL '1 second' > LOCALTIMESTAMP THEN
        v_reason := 'cooldown';
    END IF;

    IF v_reason IS NULL THEN
        UPDATE camera_rule SET last_triggered_at = LOCALTIMESTAMP, trigger_count = trigger_count + 1
         WHERE id = p_rule_id;
        RETURN 'ok';
    END IF;

    IF v_rule.action = 'switch_device' AND v_reason <> 'cooldown' THEN
        INSERT INTO camera_device_log (device_id, device_name, source, rule_id, event_id, success, message, itime)
        SELECT d.id, d.name, 'rule', v_rule.id, p_event_id, false,
               'Nicht geschaltet: ' || CASE v_reason
                   WHEN 'weekday' THEN 'an diesem Wochentag gilt die Regel nicht'
                   WHEN 'holiday' THEN 'Feiertag (' || COALESCE(holiday_name(CURRENT_DATE), '') || ')'
                   WHEN 'business_hours' THEN 'außerhalb der Arbeitszeit (' || to_char(b.time_from, 'HH24:MI') || ' bis ' || to_char(b.time_to, 'HH24:MI') || ' Uhr)'
                   ELSE 'außerhalb des Zeitfensters der Regel (' || to_char(v_rule.time_from, 'HH24:MI') || ' bis ' || to_char(v_rule.time_to, 'HH24:MI') || ' Uhr)'
               END,
               clock_timestamp()
          FROM camera_device d
         CROSS JOIN company_business_hours() b
         WHERE d.id = v_rule.device_id;
    END IF;
    RETURN v_reason;
END;
$BODY$;

-- ----------------------------------------------------------------------------
-- LICHTAUTOMATIK: Licht bei erkannter Person, Alarmzeit
-- ----------------------------------------------------------------------------
-- Erkennt eine Kamera eine Person, geht das Licht des Raums für camera_light_minutes
-- an. In der Alarmzeit gehen alle Lichter an, auch wenn die Person draußen in einem
-- Alarmbereich (camera_zone.purpose = alarm) steht. Geschaltet wird von
-- backend/cli/camera-light.php, das der Kamera-Monitor aufruft.

-- Alarmzeit der Firma aus der Konfiguration (camera_alarm_from, camera_alarm_to).
-- Fehlt ein Wert oder ist er keine Uhrzeit, gilt die Vorgabe 21:00 bis 05:00.
-- Zwei gleiche Uhrzeiten bedeuten: keine Alarmzeit.
CREATE OR REPLACE FUNCTION camera_alarm_time()
    RETURNS TABLE (time_from time, time_to time)
    LANGUAGE sql
    STABLE
AS $BODY$
    SELECT COALESCE((SELECT btrim(value)::time FROM defaults_oserp
                      WHERE key = 'camera_alarm_from' AND btrim(value) ~ '^([01]?[0-9]|2[0-3]):[0-5][0-9]$'), time '21:00'),
           COALESCE((SELECT btrim(value)::time FROM defaults_oserp
                      WHERE key = 'camera_alarm_to' AND btrim(value) ~ '^([01]?[0-9]|2[0-3]):[0-5][0-9]$'), time '05:00')
$BODY$;

-- Ende des Alarmzeit-Tests (camera_alarm_test_until); NULL = kein Test oder abgelaufen.
-- Im Test verhält sich die Lichtautomatik wie in der Alarmzeit.
CREATE OR REPLACE FUNCTION camera_alarm_test_until(p_now timestamp DEFAULT LOCALTIMESTAMP)
    RETURNS timestamp
    LANGUAGE sql
    STABLE
AS $BODY$
    SELECT t.until
      FROM (SELECT to_timestamp(btrim(value), 'YYYY-MM-DD HH24:MI:SS')::timestamp AS until
              FROM defaults_oserp
             WHERE key = 'camera_alarm_test_until'
               AND btrim(value) ~ '^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01]) ([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9]$') t
     WHERE t.until > p_now
$BODY$;

-- Gilt zu diesem Zeitpunkt die Alarmzeit (nach der Uhr oder weil ein Test läuft)?
-- Eine Alarmzeit über Mitternacht (21:00 bis 05:00) gilt von der ersten Uhrzeit bis
-- Mitternacht und von Mitternacht bis zur zweiten.
CREATE OR REPLACE FUNCTION camera_alarm_active(p_now timestamp DEFAULT LOCALTIMESTAMP)
    RETURNS boolean
    LANGUAGE sql
    STABLE
AS $BODY$
    SELECT camera_alarm_test_until(p_now) IS NOT NULL
        OR CASE WHEN a.time_from < a.time_to THEN p_now::time >= a.time_from AND p_now::time < a.time_to
                WHEN a.time_from > a.time_to THEN p_now::time >= a.time_from OR p_now::time < a.time_to
                ELSE false END
      FROM camera_alarm_time() a
$BODY$;

-- Ist die Lichtautomatik eingeschaltet (Konfiguration camera_light_active)? Vorgabe: aus.
CREATE OR REPLACE FUNCTION camera_light_enabled()
    RETURNS boolean
    LANGUAGE sql
    STABLE
AS $BODY$
    SELECT COALESCE((SELECT lower(btrim(value)) IN ('1', 't', 'true') FROM defaults_oserp
                      WHERE key = 'camera_light_active'), false)
$BODY$;

-- Leuchtdauer in Minuten nach der letzten erkannten Person (Konfiguration
-- camera_light_minutes, 1 bis 240); Vorgabe 15.
CREATE OR REPLACE FUNCTION camera_light_minutes()
    RETURNS integer
    LANGUAGE sql
    STABLE
AS $BODY$
    SELECT COALESCE((SELECT btrim(value)::integer FROM defaults_oserp
                      WHERE key = 'camera_light_minutes' AND btrim(value) ~ '^[0-9]{1,3}$'
                        AND btrim(value)::integer BETWEEN 1 AND 240), 15)
$BODY$;

-- Eine Kamera hat eine Person erkannt: welche Lichter gehen jetzt an und wie lange?
-- Außerhalb der Alarmzeit die Lichter, deren Raum die Kamera sieht (camera_light_camera).
-- In der Alarmzeit alle Lichter, wenn die Kamera einen Raum mit Licht sieht oder die
-- Person in einem Alarmbereich der Kamera steht (p_zone_keys). Vermerkt die Leuchtdauer
-- in camera_device.light_until. announce = das Licht war bisher nicht von der Automatik
-- eingeschaltet (nur dann gehört der Vorgang ins Schaltprotokoll, sonst wird verlängert).
-- p_probe = Nachsehen ohne Bewegung im Bild (die Person sitzt still): verlängert nur
-- außerhalb der Alarmzeit, denn ein Mantel über dem Stuhl darf nachts kein Licht halten.
CREATE OR REPLACE FUNCTION camera_light_claim(p_camera_id integer, p_zone_keys text[] DEFAULT NULL,
                                              p_probe boolean DEFAULT false)
    RETURNS TABLE (device_id integer, device_name text, device_type text, host text, channel smallint,
                   seconds integer, announce boolean, reason text)
    LANGUAGE plpgsql
AS $BODY$
#variable_conflict use_column
DECLARE
    v_alarm boolean;
    v_inside boolean;
    v_all boolean;
    v_seconds integer;
    v_camera text;
BEGIN
    IF NOT camera_light_enabled() THEN
        RETURN;
    END IF;

    v_alarm := camera_alarm_active(LOCALTIMESTAMP);
    IF v_alarm AND p_probe THEN
        RETURN;
    END IF;

    v_inside := EXISTS (SELECT 1 FROM camera_light_camera lc
                          JOIN camera_device d ON d.id = lc.device_id
                         WHERE lc.camera_id = p_camera_id AND d.kind = 'light' AND d.active);
    v_all := v_alarm AND (v_inside OR EXISTS (
                 SELECT 1 FROM camera_zone z
                  WHERE z.camera_id = p_camera_id AND z.purpose = 'alarm'
                    AND z.zone_key = ANY (COALESCE(p_zone_keys, '{}'))));
    IF NOT v_all AND NOT v_inside THEN
        RETURN;
    END IF;

    v_seconds := camera_light_minutes() * 60;
    SELECT c.name INTO v_camera FROM camera c WHERE c.id = p_camera_id;

    RETURN QUERY
    WITH target AS (
        SELECT d.id, d.light_until AS lit_before
          FROM camera_device d
         WHERE d.kind = 'light' AND d.active
           AND (v_all OR EXISTS (SELECT 1 FROM camera_light_camera lc
                                  WHERE lc.device_id = d.id AND lc.camera_id = p_camera_id))
         ORDER BY d.id
           FOR UPDATE OF d
    ), lit AS (
        UPDATE camera_device d
           SET light_until = LOCALTIMESTAMP + v_seconds * INTERVAL '1 second'
          FROM target t
         WHERE d.id = t.id
        RETURNING d.id, d.name, d.device_type, d.host, d.channel, t.lit_before
    )
    SELECT l.id, l.name, l.device_type, l.host, l.channel, v_seconds,
           (l.lit_before IS NULL OR l.lit_before <= LOCALTIMESTAMP),
           CASE WHEN v_all
                THEN 'Alarmzeit: Person an Kamera „' || COALESCE(v_camera, '?') || '“, komplettes Licht für '
                ELSE 'Person an Kamera „' || COALESCE(v_camera, '?') || '“, Licht für '
           END || (v_seconds / 60) || ' Minuten'
      FROM lit l
     ORDER BY l.name, l.id;
END;
$BODY$;

-- Beginnt gerade eine Alarmzeit, für die noch nicht aufgeräumt wurde? Liefert dann genau
-- einmal true und vermerkt den Beginn (camera_light_sweep_at). Der Kamera-Monitor schaltet
-- daraufhin alle Lichter aus, die ohne Zeitschaltung brennen (von Hand eingeschaltet und
-- vergessen). Ein Alarmzeit-Test löst das nicht aus.
CREATE OR REPLACE FUNCTION camera_light_sweep_claim()
    RETURNS boolean
    LANGUAGE plpgsql
AS $BODY$
DECLARE
    v_from time;
    v_to time;
    v_now timestamp := LOCALTIMESTAMP;
    v_start timestamp;
    v_done text;
BEGIN
    IF NOT camera_light_enabled() THEN
        RETURN false;
    END IF;
    SELECT a.time_from, a.time_to INTO v_from, v_to FROM camera_alarm_time() a;
    IF v_from = v_to THEN
        RETURN false;
    ELSIF v_from < v_to THEN
        IF v_now::time < v_from OR v_now::time >= v_to THEN
            RETURN false;
        END IF;
        v_start := v_now::date + v_from;
    ELSIF v_now::time >= v_from THEN
        v_start := v_now::date + v_from;
    ELSIF v_now::time < v_to THEN
        v_start := (v_now::date - 1) + v_from;
    ELSE
        RETURN false;
    END IF;

    PERFORM pg_advisory_xact_lock(hashtext('camera_light_sweep'));
    SELECT value INTO v_done FROM defaults_oserp WHERE key = 'camera_light_sweep_at';
    IF v_done IS NOT NULL AND v_done >= to_char(v_start, 'YYYY-MM-DD HH24:MI:SS') THEN
        RETURN false;
    END IF;
    INSERT INTO defaults_oserp (key, value)
    VALUES ('camera_light_sweep_at', to_char(v_start, 'YYYY-MM-DD HH24:MI:SS'))
    ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value;
    RETURN true;
END;
$BODY$;

-- Altinstallationen: Frigate wurde durch den eigenen Kamera-Monitor ersetzt.
-- frigate_name/frigate_zone/frigate_event_id heissen jetzt cam_key/zone_key/event_id.
-- Das Update-System legt nur neue Spalten an, die alten bleiben stehen und
-- blockieren mit ihrem NOT NULL jedes INSERT — deshalb hier umziehen und entfernen.
DO $camera_legacy$
BEGIN
    IF EXISTS (SELECT 1 FROM information_schema.columns
               WHERE table_schema = 'public' AND table_name = 'camera'
                 AND column_name = 'frigate_name') THEN
        UPDATE camera SET cam_key = frigate_name WHERE cam_key IS NULL OR cam_key = '';
        ALTER TABLE camera DROP COLUMN frigate_name;
    END IF;

    IF EXISTS (SELECT 1 FROM information_schema.columns
               WHERE table_schema = 'public' AND table_name = 'camera_zone'
                 AND column_name = 'frigate_zone') THEN
        UPDATE camera_zone SET zone_key = frigate_zone WHERE zone_key IS NULL OR zone_key = '';
        ALTER TABLE camera_zone DROP COLUMN frigate_zone;
    END IF;

    IF EXISTS (SELECT 1 FROM information_schema.columns
               WHERE table_schema = 'public' AND table_name = 'camera_event'
                 AND column_name = 'frigate_event_id') THEN
        UPDATE camera_event SET event_id = frigate_event_id WHERE event_id IS NULL;
        ALTER TABLE camera_event DROP COLUMN frigate_event_id;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM pg_constraint
                   WHERE conrelid = 'camera'::regclass AND conname = 'camera_cam_key_unique')
       AND NOT EXISTS (SELECT 1 FROM camera WHERE cam_key IS NOT NULL
                       GROUP BY cam_key HAVING count(*) > 1) THEN
        ALTER TABLE camera ADD CONSTRAINT camera_cam_key_unique UNIQUE (cam_key);
    END IF;

    IF NOT EXISTS (SELECT 1 FROM pg_constraint
                   WHERE conrelid = 'camera_zone'::regclass AND conname = 'camera_zone_unique')
       AND NOT EXISTS (SELECT 1 FROM camera_zone
                       GROUP BY camera_id, zone_key HAVING count(*) > 1) THEN
        ALTER TABLE camera_zone ADD CONSTRAINT camera_zone_unique UNIQUE (camera_id, zone_key);
    END IF;

    IF NOT EXISTS (SELECT 1 FROM pg_constraint
                   WHERE conrelid = 'camera_event'::regclass AND conname = 'camera_event_id_unique')
       AND NOT EXISTS (SELECT 1 FROM camera_event WHERE event_id IS NOT NULL
                       GROUP BY event_id HAVING count(*) > 1) THEN
        ALTER TABLE camera_event ADD CONSTRAINT camera_event_id_unique UNIQUE (event_id);
    END IF;
END
$camera_legacy$;

-- =============================================================================
-- BUCHHALTUNG (Weroni Accounting)
-- DATEV-kompatible Buchungsverwaltung mit KI-basierter Belegerfassung
-- =============================================================================

-- pg_trgm fuer Fuzzy-Matching (falls noch nicht vorhanden)
CREATE EXTENSION IF NOT EXISTS pg_trgm;

-- Hochgeladene Belege (Eingangsrechnungen als PDF)
CREATE TABLE IF NOT EXISTS accounting_documents (
    id              SERIAL PRIMARY KEY,
    original_name   TEXT NOT NULL,
    stored_path     TEXT,
    mime_type       VARCHAR(100) DEFAULT 'application/pdf',
    file_size       INTEGER,
    file_hash       VARCHAR(64),                -- SHA-256 zur Duplikaterkennung

    -- KI-Extraktion
    status          VARCHAR(20) DEFAULT 'pending'
                    CHECK (status IN ('pending', 'processing', 'extracted', 'booked', 'error', 'duplicate')),
    extracted_data  JSONB,                       -- Komplette KI-Extraktion
    extraction_confidence NUMERIC(3,2),          -- 0.00 - 1.00

    -- Verknuepfungen
    vendor_id       INTEGER REFERENCES vendor(id),
    booking_id      INTEGER,                     -- FK wird spaeter gesetzt
    ap_id           INTEGER REFERENCES ap(id),   -- Verknuepfung zur Eingangsrechnung
    ar_id           INTEGER REFERENCES ar(id),   -- Verknuepfung zur Ausgangsrechnung (archiviertes Versandexemplar)

    -- Meta
    employee_id     INTEGER,                     -- wer den Beleg abgelegt hat (GoBD: Nachvollziehbarkeit)
    notes           TEXT,
    retention_until DATE,                        -- Ende der Aufbewahrungsfrist (AO §147)
    source_id       INTEGER,                     -- Belegsuche: Quelle (beleg_quellen.id), NULL = manueller Upload
    origin          TEXT,                        -- Belegsuche: Kennung in der Quelle (Mail-UID, Dateipfad, WhatsApp-Nachricht)
    origin_info     JSONB,                       -- Belegsuche: Absender, Betreff, Empfangszeit ...
    itime           TIMESTAMP DEFAULT NOW(),
    mtime           TIMESTAMP DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_accounting_documents_status ON accounting_documents(status);
CREATE INDEX IF NOT EXISTS idx_accounting_documents_vendor ON accounting_documents(vendor_id);
CREATE INDEX IF NOT EXISTS idx_accounting_documents_hash ON accounting_documents(file_hash);

-- Buchungen (DATEV-kompatibel, mit Freigabe-Workflow)
CREATE TABLE IF NOT EXISTS accounting_bookings (
    id              SERIAL PRIMARY KEY,
    booking_date    DATE NOT NULL,               -- Buchungsdatum
    invoice_date    DATE,                        -- Belegdatum
    due_date        DATE,                        -- Faelligkeitsdatum

    -- DATEV-Pflichtfelder
    amount          NUMERIC(15,5) NOT NULL,      -- Bruttobetrag (immer positiv, Richtung durch type)
    net_amount      NUMERIC(15,5),               -- Nettobetrag
    tax_amount      NUMERIC(15,5),               -- Steuerbetrag
    tax_rate        NUMERIC(5,2),                -- Steuersatz (19, 7, 0)
    tax_key         INTEGER,                     -- DATEV-Steuerschluessel
    debit_account   VARCHAR(10) NOT NULL,        -- Sollkonto (SKR03/04 Kontonummer)
    credit_account  VARCHAR(10) NOT NULL,        -- Habenkonto (SKR03/04 Kontonummer)

    -- Belegdaten
    invoice_number  TEXT,                        -- Rechnungsnummer
    description     TEXT,                        -- Buchungstext
    reference       TEXT,                        -- Belegnummer (BU-Schluessel)

    -- Typ und Status
    type            VARCHAR(20) DEFAULT 'incoming'
                    CHECK (type IN ('incoming', 'outgoing', 'manual', 'bank')),
    status          VARCHAR(20) DEFAULT 'pending'
                    CHECK (status IN ('pending', 'approved', 'booked', 'rejected', 'storno')),
    approved_by     INTEGER,                     -- Employee-ID der Freigabe
    approved_at     TIMESTAMP,

    -- Verknuepfungen
    vendor_id       INTEGER REFERENCES vendor(id),
    customer_id     INTEGER REFERENCES customer(id),
    document_id     INTEGER,                     -- FK zu accounting_documents
    ap_id           INTEGER REFERENCES ap(id),
    ar_id           INTEGER REFERENCES ar(id),
    bank_transaction_id INTEGER,                 -- FK zu bank_transactions
    gl_id           INTEGER REFERENCES gl(id),   -- Verknuepfung zum Hauptbuch

    -- KI-Metadaten
    ai_generated    BOOLEAN DEFAULT FALSE,
    ai_confidence   NUMERIC(3,2),
    ai_notes        TEXT,                        -- KI-Erklaerung der Buchung

    -- Meta
    employee_id     INTEGER,
    cost_center     TEXT,                        -- Kostenstelle
    itime           TIMESTAMP DEFAULT NOW(),
    mtime           TIMESTAMP DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_accounting_bookings_status ON accounting_bookings(status);
CREATE INDEX IF NOT EXISTS idx_accounting_bookings_date ON accounting_bookings(booking_date);
CREATE INDEX IF NOT EXISTS idx_accounting_bookings_vendor ON accounting_bookings(vendor_id);
CREATE INDEX IF NOT EXISTS idx_accounting_bookings_type ON accounting_bookings(type);
CREATE INDEX IF NOT EXISTS idx_accounting_bookings_document ON accounting_bookings(document_id);


-- ALTER TABLE ist streng verboten in diesem Skript - wird automatisch erzeugt
-- FK von documents zu bookings
--ALTER TABLE accounting_documents
--    ADD CONSTRAINT fk_accounting_documents_booking
--    FOREIGN KEY (booking_id) REFERENCES accounting_bookings(id);

-- Buchungspositionen (bei Rechnungen mit mehreren Zeilen)
CREATE TABLE IF NOT EXISTS accounting_booking_lines (
    id              SERIAL PRIMARY KEY,
    booking_id      INTEGER NOT NULL REFERENCES accounting_bookings(id) ON DELETE CASCADE,
    position        INTEGER DEFAULT 1,
    description     TEXT,
    quantity        NUMERIC(15,5) DEFAULT 1,
    unit_price      NUMERIC(15,5),
    net_amount      NUMERIC(15,5),
    tax_rate        NUMERIC(5,2),
    tax_amount      NUMERIC(15,5),
    gross_amount    NUMERIC(15,5),
    account_number  VARCHAR(10),                 -- Sachkonto fuer diese Position
    cost_center     TEXT,
    itime           TIMESTAMP DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_accounting_booking_lines_booking ON accounting_booking_lines(booking_id);

-- Lieferanten-Alias (fuer KI-Erkennung bei abweichenden Schreibweisen)
CREATE TABLE IF NOT EXISTS vendor_aliases (
    id              SERIAL PRIMARY KEY,
    vendor_id       INTEGER NOT NULL REFERENCES vendor(id) ON DELETE CASCADE,
    alias_name      TEXT NOT NULL,               -- Alternative Schreibweise
    alias_iban      VARCHAR(40),                 -- Alternative IBAN
    alias_taxnumber TEXT,                        -- Alternative Steuernummer
    default_account VARCHAR(10),                 -- Standardkonto fuer diesen Lieferanten
    itime           TIMESTAMP DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_vendor_aliases_vendor ON vendor_aliases(vendor_id);
CREATE INDEX IF NOT EXISTS idx_vendor_aliases_name_trgm ON vendor_aliases USING gin (alias_name gin_trgm_ops);
CREATE INDEX IF NOT EXISTS idx_vendor_aliases_iban ON vendor_aliases(alias_iban);

-- Trigram-Index auf vendor.name fuer Fuzzy-Suche
CREATE INDEX IF NOT EXISTS idx_vendor_name_trgm ON vendor USING gin (name gin_trgm_ops);

-- Konten-Zuordnungsregeln (lernt aus bisherigen Buchungen)
CREATE TABLE IF NOT EXISTS accounting_account_rules (
    id              SERIAL PRIMARY KEY,
    vendor_id       INTEGER REFERENCES vendor(id),
    match_pattern   TEXT,                        -- Regex oder Keywords im Buchungstext
    debit_account   VARCHAR(10) NOT NULL,
    credit_account  VARCHAR(10) NOT NULL,
    tax_key         INTEGER,
    priority        INTEGER DEFAULT 100,
    active          BOOLEAN DEFAULT TRUE,
    hit_count       INTEGER DEFAULT 0,           -- Wie oft wurde die Regel angewendet
    itime           TIMESTAMP DEFAULT NOW(),
    mtime           TIMESTAMP DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_accounting_rules_vendor ON accounting_account_rules(vendor_id);

-- -----------------------------------------------------------------------------
-- MAHNWESEN
--
-- Die kivitendo-Tabellen bleiben unverändert und werden wie in kivitendo
-- genutzt: dunning_config (Mahnstufen), dunning (eine Zeile je gemahnter
-- Rechnung, dunning_id = Nummer des Mahnbriefs), ar.dunning_config_id
-- (aktuelle Mahnstufe der Rechnung), customer.dunning_lock / dunning_mail
-- und defaults.dunning_ar_amount_fee / dunning_ar_amount_interest / dunning_ar
-- (Konten der Gebührenrechnung). Was OS-ERP darüber hinaus braucht, liegt in
-- den beiden _ext-Tabellen daneben.
-- -----------------------------------------------------------------------------

-- Je Mahnstufe der Brieftext, den der Benutzer in der Oberfläche pflegt.
-- kivitendo kennt nur E-Mail-Betreff und -Text; der Brieftext steckte dort in
-- der LaTeX-Vorlage und war ohne Vorlagenkenntnisse nicht änderbar.
CREATE TABLE IF NOT EXISTS dunning_config_ext (
    id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    dunning_config_id integer NOT NULL,
    letter_text text,
    itime timestamp without time zone DEFAULT now(),
    mtime timestamp without time zone,
    CONSTRAINT dunning_config_ext_dunning_config_id_unique UNIQUE (dunning_config_id)
);

COMMENT ON TABLE dunning_config_ext IS 'Zusatzfelder je Mahnstufe (dunning_config)';
COMMENT ON COLUMN dunning_config_ext.dunning_config_id IS 'Referenz auf dunning_config.id';
COMMENT ON COLUMN dunning_config_ext.letter_text IS 'Einleitungstext des Mahnbriefs dieser Stufe';

-- Ein Mahnbrief (alle Rechnungen eines Kunden auf derselben Stufe in einem
-- Lauf). dunning_id ist die Briefnummer aus dunning.dunning_id.
CREATE TABLE IF NOT EXISTS dunning_ext (
    id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    dunning_id integer NOT NULL,
    customer_id integer,
    employee_id integer,
    channel text,
    email_to text,
    sent_at timestamp without time zone,
    document_id integer,
    open_total numeric(15,2),
    fee_total numeric(15,2),
    interest_total numeric(15,2),
    error text,
    itime timestamp without time zone DEFAULT now(),
    mtime timestamp without time zone,
    CONSTRAINT dunning_ext_dunning_id_unique UNIQUE (dunning_id)
);

COMMENT ON TABLE dunning_ext IS 'Mahnbrief: Versand, Ablage und Summen je dunning.dunning_id';
COMMENT ON COLUMN dunning_ext.dunning_id IS 'Briefnummer (dunning.dunning_id)';
COMMENT ON COLUMN dunning_ext.customer_id IS 'Gemahnter Kunde';
COMMENT ON COLUMN dunning_ext.employee_id IS 'Mitarbeiter, der den Mahnlauf gestartet hat';
COMMENT ON COLUMN dunning_ext.channel IS 'Versandweg: email, print oder none';
COMMENT ON COLUMN dunning_ext.email_to IS 'Empfängeradresse beim Versand per E-Mail';
COMMENT ON COLUMN dunning_ext.sent_at IS 'Zeitpunkt des Versands (E-Mail) bzw. der PDF-Erzeugung (Druck)';
COMMENT ON COLUMN dunning_ext.document_id IS 'Archiviertes Versandexemplar in accounting_documents';
COMMENT ON COLUMN dunning_ext.open_total IS 'Summe der offenen Beträge der gemahnten Rechnungen zum Mahnzeitpunkt';
COMMENT ON COLUMN dunning_ext.fee_total IS 'Mahngebühr des Briefs';
COMMENT ON COLUMN dunning_ext.interest_total IS 'Verzugszinsen des Briefs';
COMMENT ON COLUMN dunning_ext.error IS 'Letzter Fehler bei PDF-Erzeugung oder Versand';

CREATE INDEX IF NOT EXISTS idx_dunning_ext_customer_id ON dunning_ext(customer_id);

-- PostgreSQL-Funktion: Fuzzy-Lieferantensuche
CREATE OR REPLACE FUNCTION find_vendor_fuzzy(
    p_name TEXT,
    p_iban TEXT DEFAULT NULL,
    p_taxnumber TEXT DEFAULT NULL,
    p_threshold NUMERIC DEFAULT 0.3
)
RETURNS TABLE (
    vendor_id INTEGER,
    vendor_name TEXT,
    match_score NUMERIC,
    match_type TEXT
) AS $$
BEGIN
    -- 1. Exakter IBAN-Match (hoechste Prioritaet)
    IF p_iban IS NOT NULL AND p_iban != '' THEN
        RETURN QUERY
        SELECT v.id, v.name, 1.0::NUMERIC, 'iban_exact'::TEXT
        FROM vendor v
        WHERE REPLACE(v.iban, ' ', '') = REPLACE(p_iban, ' ', '')
        AND v.obsolete IS NOT TRUE
        LIMIT 1;
        IF FOUND THEN RETURN; END IF;

        -- IBAN in Aliases pruefen
        RETURN QUERY
        SELECT va.vendor_id, v.name, 0.99::NUMERIC, 'iban_alias'::TEXT
        FROM vendor_aliases va
        JOIN vendor v ON v.id = va.vendor_id
        WHERE REPLACE(va.alias_iban, ' ', '') = REPLACE(p_iban, ' ', '')
        AND v.obsolete IS NOT TRUE
        LIMIT 1;
        IF FOUND THEN RETURN; END IF;
    END IF;

    -- 2. Exakter Steuernummer-Match
    IF p_taxnumber IS NOT NULL AND p_taxnumber != '' THEN
        RETURN QUERY
        SELECT v.id, v.name, 0.98::NUMERIC, 'taxnumber'::TEXT
        FROM vendor v
        WHERE (v.taxnumber = p_taxnumber OR v.ustid = p_taxnumber)
        AND v.obsolete IS NOT TRUE
        LIMIT 1;
        IF FOUND THEN RETURN; END IF;
    END IF;

    -- 3. Fuzzy-Name-Match (mit pg_trgm)
    IF p_name IS NOT NULL AND p_name != '' THEN
        RETURN QUERY
        SELECT v.id, v.name,
               GREATEST(
                   similarity(LOWER(p_name), LOWER(v.name)),
                   COALESCE((
                       SELECT MAX(similarity(LOWER(p_name), LOWER(va.alias_name)))
                       FROM vendor_aliases va WHERE va.vendor_id = v.id
                   ), 0)
               )::NUMERIC AS score,
               'fuzzy_name'::TEXT
        FROM vendor v
        WHERE v.obsolete IS NOT TRUE
        AND (
            similarity(LOWER(p_name), LOWER(v.name)) > p_threshold
            OR EXISTS (
                SELECT 1 FROM vendor_aliases va
                WHERE va.vendor_id = v.id
                AND similarity(LOWER(p_name), LOWER(va.alias_name)) > p_threshold
            )
        )
        ORDER BY score DESC
        LIMIT 5;
    END IF;
END;
$$ LANGUAGE plpgsql;

-- PostgreSQL-Funktion: Naechste Buchungsnummer
CREATE OR REPLACE FUNCTION next_booking_number()
RETURNS TEXT AS $$
DECLARE
    v_year TEXT;
    v_next INTEGER;
BEGIN
    v_year := TO_CHAR(NOW(), 'YYYY');
    SELECT COALESCE(MAX(
        CAST(SUBSTRING(reference FROM '\d+$') AS INTEGER)
    ), 0) + 1
    INTO v_next
    FROM accounting_bookings
    WHERE reference LIKE 'BU-' || v_year || '-%';

    RETURN 'BU-' || v_year || '-' || LPAD(v_next::TEXT, 5, '0');
END;
$$ LANGUAGE plpgsql;

-- ============================================================================
-- HR-MODUL: Lohnabrechnung & Urlaubsplanung
-- ============================================================================

CREATE TABLE IF NOT EXISTS hr_salary_settings (
    id                  INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    employee_id         INTEGER NOT NULL REFERENCES employee(id) ON DELETE CASCADE,
    brutto              NUMERIC(12,2) NOT NULL DEFAULT 0,
    steuerklasse        SMALLINT NOT NULL DEFAULT 1 CHECK (steuerklasse BETWEEN 1 AND 6),
    kv_prozent          NUMERIC(5,3) NOT NULL DEFAULT 8.150,
    pv_prozent          NUMERIC(5,3) NOT NULL DEFAULT 1.700,
    rv_prozent          NUMERIC(5,3) NOT NULL DEFAULT 9.300,
    av_prozent          NUMERIC(5,3) NOT NULL DEFAULT 1.300,
    kv_prozent_ag       NUMERIC(5,3) NOT NULL DEFAULT 7.300,
    pv_prozent_ag       NUMERIC(5,3) NOT NULL DEFAULT 1.700,
    rv_prozent_ag       NUMERIC(5,3) NOT NULL DEFAULT 9.300,
    av_prozent_ag       NUMERIC(5,3) NOT NULL DEFAULT 1.300,
    notes               TEXT,
    itime               TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    mtime               TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    UNIQUE(employee_id)
);

COMMENT ON TABLE hr_salary_settings IS 'Gehaltseinstellungen pro Mitarbeiter (AN- und AG-Anteile)';
COMMENT ON COLUMN hr_salary_settings.kv_prozent IS 'Krankenversicherung Arbeitnehmer-Anteil in Prozent';
COMMENT ON COLUMN hr_salary_settings.pv_prozent IS 'Pflegeversicherung Arbeitnehmer-Anteil in Prozent';
COMMENT ON COLUMN hr_salary_settings.rv_prozent IS 'Rentenversicherung Arbeitnehmer-Anteil in Prozent';
COMMENT ON COLUMN hr_salary_settings.av_prozent IS 'Arbeitslosenversicherung Arbeitnehmer-Anteil in Prozent';

CREATE TABLE IF NOT EXISTS hr_payroll_runs (
    id                  INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    year                SMALLINT NOT NULL,
    month               SMALLINT NOT NULL CHECK (month BETWEEN 1 AND 12),
    status              TEXT NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'final')),
    notes               TEXT,
    created_by          INTEGER REFERENCES employee(id),
    finalized_by        INTEGER REFERENCES employee(id),
    finalized_at        TIMESTAMP WITHOUT TIME ZONE,
    itime               TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    mtime               TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    UNIQUE(year, month)
);

COMMENT ON TABLE hr_payroll_runs IS 'Lohnabrechnungslaeufe (pro Monat)';
COMMENT ON COLUMN hr_payroll_runs.status IS 'Status: draft=Entwurf, final=Abgeschlossen';

CREATE TABLE IF NOT EXISTS hr_payroll_items (
    id                      INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    run_id                  INTEGER NOT NULL REFERENCES hr_payroll_runs(id) ON DELETE CASCADE,
    employee_id             INTEGER NOT NULL REFERENCES employee(id),
    brutto                  NUMERIC(12,2) NOT NULL DEFAULT 0,
    kv_an                   NUMERIC(12,2) NOT NULL DEFAULT 0,
    pv_an                   NUMERIC(12,2) NOT NULL DEFAULT 0,
    rv_an                   NUMERIC(12,2) NOT NULL DEFAULT 0,
    av_an                   NUMERIC(12,2) NOT NULL DEFAULT 0,
    kv_ag                   NUMERIC(12,2) NOT NULL DEFAULT 0,
    pv_ag                   NUMERIC(12,2) NOT NULL DEFAULT 0,
    rv_ag                   NUMERIC(12,2) NOT NULL DEFAULT 0,
    av_ag                   NUMERIC(12,2) NOT NULL DEFAULT 0,
    lohnsteuer              NUMERIC(12,2) NOT NULL DEFAULT 0,
    kirchensteuer           NUMERIC(12,2) NOT NULL DEFAULT 0,
    solidaritaetszuschlag   NUMERIC(12,2) NOT NULL DEFAULT 0,
    sonstige_abzuege        NUMERIC(12,2) NOT NULL DEFAULT 0,
    sonstige_zulagen        NUMERIC(12,2) NOT NULL DEFAULT 0,
    netto                   NUMERIC(12,2) GENERATED ALWAYS AS (
        brutto
        - kv_an - pv_an - rv_an - av_an
        - lohnsteuer - kirchensteuer - solidaritaetszuschlag
        - sonstige_abzuege
        + sonstige_zulagen
    ) STORED,
    notes                   TEXT,
    itime                   TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    mtime                   TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    UNIQUE(run_id, employee_id)
);

COMMENT ON TABLE hr_payroll_items IS 'Lohnabrechnungspositionen pro Mitarbeiter und Laufdatum';
COMMENT ON COLUMN hr_payroll_items.netto IS 'Nettolohn (wird automatisch berechnet)';

CREATE INDEX IF NOT EXISTS idx_hr_payroll_items_run ON hr_payroll_items(run_id);
CREATE INDEX IF NOT EXISTS idx_hr_payroll_items_employee ON hr_payroll_items(employee_id);

CREATE TABLE IF NOT EXISTS hr_vacation_entitlements (
    id                  INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    employee_id         INTEGER NOT NULL REFERENCES employee(id) ON DELETE CASCADE,
    year                SMALLINT NOT NULL,
    days_total          NUMERIC(4,1) NOT NULL DEFAULT 30,
    itime               TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    mtime               TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    UNIQUE(employee_id, year)
);

COMMENT ON TABLE hr_vacation_entitlements IS 'Jahresurlaubsanspruch pro Mitarbeiter';

CREATE TABLE IF NOT EXISTS hr_vacation_requests (
    id                  INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    employee_id         INTEGER NOT NULL REFERENCES employee(id) ON DELETE CASCADE,
    date_from           DATE NOT NULL,
    date_to             DATE NOT NULL,
    days                NUMERIC(4,1) NOT NULL DEFAULT 1,
    status              TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected')),
    notes               TEXT,
    approved_by         INTEGER REFERENCES employee(id),
    approved_at         TIMESTAMP WITHOUT TIME ZONE,
    rejection_reason    TEXT,
    calendar_event_id   INTEGER,
    itime               TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    mtime               TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW()
);

COMMENT ON TABLE hr_vacation_requests IS 'Urlaubsantraege mit Genehmigungsworkflow (Antragskopf); die einzelnen Zeiträume stehen in hr_vacation_request_periods';
COMMENT ON COLUMN hr_vacation_requests.date_from IS 'Erster Tag des frühesten Zeitraums (aus hr_vacation_request_periods)';
COMMENT ON COLUMN hr_vacation_requests.date_to IS 'Letzter Tag des spätesten Zeitraums (aus hr_vacation_request_periods)';
COMMENT ON COLUMN hr_vacation_requests.calendar_event_id IS 'Veraltet: der Kalendertermin hängt am Zeitraum (hr_vacation_request_periods.calendar_event_id)';
COMMENT ON COLUMN hr_vacation_requests.days IS 'Summe der Urlaubstage aller Zeiträume (halbe Tage moeglich)';
COMMENT ON COLUMN hr_vacation_requests.status IS 'Status: pending=Ausstehend, approved=Genehmigt, rejected=Abgelehnt';

CREATE INDEX IF NOT EXISTS idx_hr_vacation_requests_employee ON hr_vacation_requests(employee_id);
CREATE INDEX IF NOT EXISTS idx_hr_vacation_requests_dates ON hr_vacation_requests(date_from, date_to);

-- Ein Urlaubsantrag umfasst einen oder mehrere Zeiträume, z. B. bei Teilzeit
-- an drei Wochentagen jeweils Montag bis Mittwoch. Der Antragskopf trägt die
-- Gesamtspanne und die Summe der Tage, gerechnet wird mit den Zeiträumen.
CREATE TABLE IF NOT EXISTS hr_vacation_request_periods (
    id                  INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    request_id          INTEGER NOT NULL REFERENCES hr_vacation_requests(id) ON DELETE CASCADE,
    date_from           DATE NOT NULL,
    date_to             DATE NOT NULL,
    days                NUMERIC(4,1) NOT NULL DEFAULT 1,
    calendar_event_id   INTEGER,
    itime               TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    mtime               TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW()
);

COMMENT ON TABLE hr_vacation_request_periods IS 'Zeiträume eines Urlaubsantrags (ein Antrag, mehrere Zeiträume)';
COMMENT ON COLUMN hr_vacation_request_periods.days IS 'Urlaubstage dieses Zeitraums (halbe Tage moeglich)';
COMMENT ON COLUMN hr_vacation_request_periods.calendar_event_id IS 'Kalendertermin des genehmigten Zeitraums (calendar_events.id), gepflegt von hr_vacation_sync_request';

CREATE INDEX IF NOT EXISTS idx_hr_vacation_request_periods_request ON hr_vacation_request_periods(request_id);
CREATE INDEX IF NOT EXISTS idx_hr_vacation_request_periods_dates ON hr_vacation_request_periods(date_from, date_to);

-- Genehmigter Urlaub steht automatisch im Kalender: je Zeitraum ein
-- ganztägiger, für alle sichtbarer Termin „Urlaub <Name>" des Mitarbeiters.
-- hr_vacation_sync_request gleicht die Termine eines Antrags mit seinen
-- Zeiträumen ab — genehmigen legt an, Zeitraum ändern zieht nach,
-- ablehnen/zurücksetzen entfernt. Bewusst in der Datenbank und nicht in PHP:
-- so gilt es für jeden Weg, auf dem sich ein Antrag ändert.
-- Bemerkungen des Antrags wandern nicht in den Termin (den sieht jeder).
-- Kategorie: die erste, deren Name mit „Urlaub" beginnt (z. B. „Urlaub /
-- Krankheit"); gibt es keine, wird „Urlaub" angelegt. dtend ist wie bei allen
-- Ganztagsterminen der Folgetag 00:00 (exklusiv).
CREATE OR REPLACE FUNCTION hr_vacation_sync_request(p_request_id INTEGER) RETURNS void AS $$
DECLARE
    v_request  hr_vacation_requests%ROWTYPE;
    v_period   RECORD;
    v_category INTEGER;
    v_title    TEXT;
    v_event    INTEGER;
BEGIN
    SELECT * INTO v_request FROM hr_vacation_requests WHERE id = p_request_id;
    IF NOT FOUND THEN
        RETURN;
    END IF;

    IF v_request.status <> 'approved' THEN
        DELETE FROM calendar_events
         WHERE id IN (SELECT calendar_event_id FROM hr_vacation_request_periods
                       WHERE request_id = p_request_id AND calendar_event_id IS NOT NULL);
        UPDATE hr_vacation_request_periods SET calendar_event_id = NULL
         WHERE request_id = p_request_id AND calendar_event_id IS NOT NULL;
        RETURN;
    END IF;

    SELECT 'Urlaub ' || COALESCE(NULLIF(name, ''), login) INTO v_title
    FROM employee WHERE id = v_request.employee_id;

    FOR v_period IN
        SELECT id, date_from, date_to, calendar_event_id
        FROM hr_vacation_request_periods WHERE request_id = p_request_id
    LOOP
        UPDATE calendar_events
           SET title = v_title, dtstart = v_period.date_from, dtend = v_period.date_to + 1,
               "allDay" = TRUE, uid = v_request.employee_id, mtime = NOW()
         WHERE id = v_period.calendar_event_id;

        IF NOT FOUND THEN
            IF v_category IS NULL THEN
                SELECT id INTO v_category FROM event_category WHERE label ILIKE 'Urlaub%' ORDER BY id LIMIT 1;
            END IF;
            IF v_category IS NULL THEN
                INSERT INTO event_category (label, color, cat_order)
                SELECT 'Urlaub', '#43A047', COALESCE(MAX(cat_order), 0) + 1 FROM event_category
                RETURNING id INTO v_category;
            END IF;
            INSERT INTO calendar_events (title, dtstart, dtend, "allDay", visibility, uid, category_id)
            VALUES (v_title, v_period.date_from, v_period.date_to + 1, TRUE, -1, v_request.employee_id, v_category)
            RETURNING id INTO v_event;
            UPDATE hr_vacation_request_periods SET calendar_event_id = v_event WHERE id = v_period.id;
        END IF;
    END LOOP;
END;
$$ LANGUAGE plpgsql;

-- Trigger-Funktion für Antrag und Zeitraum. Läuft immer NACH der Änderung;
-- gelöschte Zeiträume (auch über das Löschen des Antrags) nehmen ihren Termin mit.
CREATE OR REPLACE FUNCTION hr_vacation_calendar_trigger() RETURNS trigger AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        DELETE FROM calendar_events WHERE id = OLD.calendar_event_id;
    ELSIF TG_TABLE_NAME = 'hr_vacation_requests' THEN
        PERFORM hr_vacation_sync_request(NEW.id);
    ELSE
        PERFORM hr_vacation_sync_request(NEW.request_id);
    END IF;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

-- Die früheren Trigger hingen den Termin an den Antrag (ein Termin über die
-- Gesamtspanne) und werden durch die Trigger je Zeitraum ersetzt.
DROP TRIGGER IF EXISTS hr_vacation_calendar ON hr_vacation_requests;
DROP TRIGGER IF EXISTS hr_vacation_calendar_delete ON hr_vacation_requests;
DROP FUNCTION IF EXISTS hr_vacation_sync_calendar();

-- Die Trigger auf dem Zeitraum reagieren nur auf die Datumsspalten: der
-- Abgleich selbst schreibt calendar_event_id und darf sich nicht erneut auslösen.
DROP TRIGGER IF EXISTS hr_vacation_request_calendar ON hr_vacation_requests;
CREATE TRIGGER hr_vacation_request_calendar
    AFTER UPDATE OF status, employee_id ON hr_vacation_requests
    FOR EACH ROW
    EXECUTE FUNCTION hr_vacation_calendar_trigger();

DROP TRIGGER IF EXISTS hr_vacation_period_calendar ON hr_vacation_request_periods;
CREATE TRIGGER hr_vacation_period_calendar
    AFTER INSERT OR UPDATE OF date_from, date_to ON hr_vacation_request_periods
    FOR EACH ROW
    EXECUTE FUNCTION hr_vacation_calendar_trigger();

DROP TRIGGER IF EXISTS hr_vacation_period_calendar_delete ON hr_vacation_request_periods;
CREATE TRIGGER hr_vacation_period_calendar_delete
    AFTER DELETE ON hr_vacation_request_periods
    FOR EACH ROW
    EXECUTE FUNCTION hr_vacation_calendar_trigger();

-- Bestehende Anträge übernehmen: je Antrag ein Zeitraum über die bisherige
-- Spanne, ein vorhandener Kalendertermin wandert mit. Läuft nur für Anträge,
-- die noch keinen Zeitraum haben; genehmigte ohne Termin bekommen dabei einen.
INSERT INTO hr_vacation_request_periods (request_id, date_from, date_to, days, calendar_event_id)
SELECT r.id, r.date_from, r.date_to, r.days, r.calendar_event_id
FROM hr_vacation_requests r
WHERE NOT EXISTS (SELECT 1 FROM hr_vacation_request_periods p WHERE p.request_id = r.id);

UPDATE hr_vacation_requests SET calendar_event_id = NULL WHERE calendar_event_id IS NOT NULL;

-- Regelarbeitszeit (Sollstunden) je Mitarbeiter und Wochentag.
-- NULL = Firmenstandard (Mo–Fr Netto-Arbeitszeit aus der Konfiguration, Sa/So frei),
-- 0 = an diesem Wochentag kein Arbeitstag. Ohne Zeile gilt überall der Firmenstandard.
CREATE TABLE IF NOT EXISTS hr_work_hours (
    id                  INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    employee_id         INTEGER NOT NULL REFERENCES employee(id) ON DELETE CASCADE,
    hours_mon           NUMERIC(4,2),
    hours_tue           NUMERIC(4,2),
    hours_wed           NUMERIC(4,2),
    hours_thu           NUMERIC(4,2),
    hours_fri           NUMERIC(4,2),
    hours_sat           NUMERIC(4,2),
    hours_sun           NUMERIC(4,2),
    itime               TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    mtime               TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    UNIQUE(employee_id)
);

COMMENT ON TABLE hr_work_hours IS 'Regelarbeitszeit (Sollstunden) pro Mitarbeiter und Wochentag; NULL = Firmenstandard';

-- ── Personalverwaltung: Personalfragebogen, Personalakte, Schreiben ─────────
-- hr_employee_data            Stammdaten aus dem Personalfragebogen (eine Zeile je Mitarbeiter)
-- hr_document_categories      Ablagefächer der Personalakte (Seed: company_data/hr_document_categories.csv)
-- hr_documents                Dokumente der Personalakte; Datei liegt unter personal/{employee_id}/
-- hr_document_template_defaults  mitgelieferte Vorlagen (Seed-CSV, wird beim Update ersetzt)
-- hr_document_templates       Vorlagen der Firma; default_key gesetzt = überschreibt die mitgelieferte

-- Benutzerkonten, die keine Mitarbeiter sind (Wandanzeige, Werkstatt-Tablet,
-- Schnittstellen-Benutzer …): Sie erscheinen weder in den Personalakten noch
-- in Lohn und Urlaub. Wer hier nicht steht, gilt als Mitarbeiter.
CREATE TABLE IF NOT EXISTS hr_non_staff (
    employee_id INTEGER NOT NULL PRIMARY KEY REFERENCES employee(id) ON DELETE CASCADE,
    itime       TIMESTAMP NOT NULL DEFAULT NOW(),
    created_by  INTEGER REFERENCES employee(id) ON DELETE SET NULL
);
COMMENT ON TABLE hr_non_staff IS 'Benutzerkonten ohne Arbeitsverhältnis (z. B. Wandanzeige): ausgenommen von Personalakten, Lohn und Urlaub';

CREATE OR REPLACE FUNCTION hr_is_staff(p_employee_id integer) RETURNS boolean AS $$
    SELECT NOT EXISTS (SELECT 1 FROM hr_non_staff n WHERE n.employee_id = p_employee_id);
$$ LANGUAGE sql STABLE;

CREATE TABLE IF NOT EXISTS hr_employee_data (
    id                      INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    employee_id             INTEGER NOT NULL REFERENCES employee(id) ON DELETE CASCADE,
    personnel_number        TEXT,
    salutation              TEXT,
    first_name              TEXT,
    last_name               TEXT,
    birth_name              TEXT,
    birth_date              DATE,
    birth_place             TEXT,
    birth_country           TEXT,
    nationality             TEXT,
    gender                  TEXT,
    marital_status          TEXT,
    street                  TEXT,
    zipcode                 TEXT,
    city                    TEXT,
    country                 TEXT,
    phone                   TEXT,
    mobile                  TEXT,
    email                   TEXT,
    severely_disabled       BOOLEAN NOT NULL DEFAULT FALSE,
    iban                    TEXT,
    bic                     TEXT,
    bank_name               TEXT,
    account_holder          TEXT,
    entry_date              DATE,
    exit_date               DATE,
    job_title               TEXT,
    employment_type         TEXT,
    weekly_hours            NUMERIC(5,2),
    probation_end           DATE,
    limited_until           DATE,
    notice_period           TEXT,
    main_employment         BOOLEAN NOT NULL DEFAULT TRUE,
    other_employments       TEXT,
    school_degree           TEXT,
    vocational_training     TEXT,
    tax_id                  TEXT,
    child_allowance         NUMERIC(4,1),
    denomination            TEXT,
    sv_number               TEXT,
    health_insurance        TEXT,
    health_insurance_type   TEXT,
    has_children            BOOLEAN NOT NULL DEFAULT FALSE,
    children_count          SMALLINT,
    emergency_name          TEXT,
    emergency_phone         TEXT,
    driving_license         TEXT,
    notes                   TEXT,
    itime                   TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    mtime                   TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    department              TEXT,
    wage_type               TEXT,
    hourly_wage             NUMERIC(8,2),
    vacation_days           NUMERIC(4,1),
    work_days               NUMERIC(3,1),
    UNIQUE(employee_id)
);

COMMENT ON TABLE hr_employee_data IS 'Personalstammdaten je Mitarbeiter (Personalfragebogen)';
COMMENT ON COLUMN hr_employee_data.tax_id IS 'Steuerliche Identifikationsnummer (11 Ziffern)';
COMMENT ON COLUMN hr_employee_data.sv_number IS 'Sozialversicherungsnummer (Rentenversicherungsnummer)';
COMMENT ON COLUMN hr_employee_data.has_children IS 'Elterneigenschaft (Beitragszuschlag Pflegeversicherung entfällt)';
COMMENT ON COLUMN hr_employee_data.employment_type IS 'full_time, part_time, minijob, trainee, working_student, temporary';
COMMENT ON COLUMN hr_employee_data.wage_type IS 'monthly = Monatsgehalt (hr_salary_settings.brutto), hourly = Stundenlohn (hourly_wage)';
COMMENT ON COLUMN hr_employee_data.vacation_days IS 'Vertraglicher Jahresurlaub in Arbeitstagen';
COMMENT ON COLUMN hr_employee_data.work_days IS 'Arbeitstage je Woche';

CREATE TABLE IF NOT EXISTS hr_document_categories (
    key                 TEXT NOT NULL PRIMARY KEY,
    name                TEXT NOT NULL,
    icon                TEXT,
    per_year            BOOLEAN NOT NULL DEFAULT FALSE,
    sortkey             INTEGER NOT NULL DEFAULT 0
);

COMMENT ON TABLE hr_document_categories IS 'Ablagefächer der Personalakte (Seed-CSV)';
COMMENT ON COLUMN hr_document_categories.per_year IS 'Dokument gehört zu einem Kalenderjahr (z. B. Lohnsteuerbescheinigung)';

CREATE TABLE IF NOT EXISTS hr_documents (
    id                  INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    employee_id         INTEGER NOT NULL REFERENCES employee(id) ON DELETE CASCADE,
    category            TEXT NOT NULL,
    title               TEXT NOT NULL,
    filename            TEXT NOT NULL,
    original_name       TEXT,
    filesize            INTEGER,
    doc_date            DATE,
    doc_year            SMALLINT,
    notes               TEXT,
    subject             TEXT,
    body                TEXT,
    created_by          INTEGER REFERENCES employee(id) ON DELETE SET NULL,
    itime               TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    mtime               TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW()
);

COMMENT ON TABLE hr_documents IS 'Dokumente der Personalakte (hochgeladen oder aus einer Vorlage erzeugt)';
COMMENT ON COLUMN hr_documents.filename IS 'Dateiname unter personal/{employee_id}/ im Datenverzeichnis der Firma';
COMMENT ON COLUMN hr_documents.body IS 'Text eines erzeugten Schreibens (HTML), leer bei hochgeladenen Dateien';

CREATE INDEX IF NOT EXISTS idx_hr_documents_employee ON hr_documents(employee_id);

CREATE TABLE IF NOT EXISTS hr_document_template_defaults (
    key                 TEXT NOT NULL PRIMARY KEY,
    category            TEXT NOT NULL,
    name                TEXT NOT NULL,
    subject             TEXT,
    body                TEXT,
    signature_mode      TEXT NOT NULL DEFAULT 'letter',
    receipt             BOOLEAN NOT NULL DEFAULT FALSE,
    sortkey             INTEGER NOT NULL DEFAULT 0,
    description         TEXT,
    fields              JSONB NOT NULL DEFAULT '[]',
    hiring              BOOLEAN NOT NULL DEFAULT FALSE,
    employment_types    TEXT,
    version             TEXT
);

COMMENT ON TABLE hr_document_template_defaults IS 'Mitgelieferte Vorlagen für Personalschreiben (Seed-CSV, nicht bearbeiten)';
COMMENT ON COLUMN hr_document_template_defaults.version IS 'Stand der Seed-CSV, aus der die Zeile stammt';

-- Seed-CSV werden nur in leere Tabellen eingespielt. Damit geänderte Vorlagen
-- ankommen, leert diese Zeile die Tabelle, sobald ihr Stand nicht mehr zur CSV
-- passt; der CSV-Import danach füllt sie neu. Den Stand trägt
-- tools/build-hr-templates.py hier und in der CSV ein — nicht von Hand ändern.
DELETE FROM hr_document_template_defaults WHERE version IS DISTINCT FROM '0a532d271dc9';
COMMENT ON COLUMN hr_document_template_defaults.signature_mode IS 'letter = Gruß und Unterschrift Arbeitgeber, contract = beide Parteien unterschreiben';
COMMENT ON COLUMN hr_document_template_defaults.receipt IS 'Empfangsbestätigung des Mitarbeiters am Ende des Schreibens';

CREATE TABLE IF NOT EXISTS hr_document_templates (
    id                  INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    default_key         TEXT UNIQUE,
    category            TEXT NOT NULL,
    name                TEXT NOT NULL,
    subject             TEXT,
    body                TEXT,
    signature_mode      TEXT NOT NULL DEFAULT 'letter',
    receipt             BOOLEAN NOT NULL DEFAULT FALSE,
    employee_id         INTEGER,
    itime               TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    mtime               TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    description         TEXT,
    fields              JSONB NOT NULL DEFAULT '[]',
    hiring              BOOLEAN NOT NULL DEFAULT FALSE,
    employment_types    TEXT
);

COMMENT ON TABLE hr_document_templates IS 'Vorlagen der Firma für Personalschreiben; default_key = angepasste mitgelieferte Vorlage';
COMMENT ON COLUMN hr_document_templates.fields IS 'Eingabefelder der Vorlage: [{key, label, type, required, default, hint, options, text, if, sets, context}]';
COMMENT ON COLUMN hr_document_templates.hiring IS 'Vorlage wird beim Einstellen eines Mitarbeiters angeboten';
COMMENT ON COLUMN hr_document_templates.employment_types IS 'Beschäftigungsarten (kommagetrennt), für die die Vorlage beim Einstellen vorgewählt ist; leer = alle';

-- Zahlen in deutscher Schreibweise für Personalschreiben: Betrag (1.234,50)
-- und Zahl ohne überflüssige Nachkommastellen (37,5 / 40)
CREATE OR REPLACE FUNCTION hr_money(p_value numeric) RETURNS text AS $$
    SELECT translate(to_char(p_value, 'FM999,999,990.00'), ',.', '.,');
$$ LANGUAGE sql IMMUTABLE;

CREATE OR REPLACE FUNCTION hr_number(p_value numeric) RETURNS text AS $$
    SELECT replace(rtrim(to_char(p_value, 'FM999990.99'), '.'), '.', ',');
$$ LANGUAGE sql IMMUTABLE;

-- Gesetzliche Kündigungsfrist für eine Kündigung durch den Arbeitgeber (§ 622 BGB).
-- p_receipt ist der Tag, an dem die Kündigung zugeht. In der Probezeit (höchstens
-- sechs Monate) gelten zwei Wochen, sonst die Grundfrist von vier Wochen zum 15.
-- oder zum Monatsende, ab zwei Jahren Betriebszugehörigkeit die verlängerten
-- Fristen zum Monatsende. Vertraglich oder tariflich abweichende Fristen kennt
-- die Funktion nicht — der Benutzer kann das vorgeschlagene Datum überschreiben.
CREATE OR REPLACE FUNCTION hr_notice(
    p_entry date, p_receipt date, p_probation_end date,
    OUT end_date date, OUT period_text text, OUT tenure_years integer
) AS $$
DECLARE
    v_months integer;
    v_target date;
BEGIN
    IF p_receipt IS NULL THEN
        p_receipt := CURRENT_DATE;
    END IF;
    IF p_entry IS NULL THEN
        RETURN;
    END IF;
    tenure_years := GREATEST(0, date_part('year', age(p_receipt, p_entry))::integer);

    IF p_probation_end IS NOT NULL AND p_receipt <= p_probation_end
       AND p_receipt < (p_entry + INTERVAL '6 months')::date THEN
        end_date := p_receipt + 14;
        period_text := 'zwei Wochen (Probezeit, § 622 Abs. 3 BGB)';
        RETURN;
    END IF;

    v_months := CASE WHEN tenure_years >= 20 THEN 7 WHEN tenure_years >= 15 THEN 6
                     WHEN tenure_years >= 12 THEN 5 WHEN tenure_years >= 10 THEN 4
                     WHEN tenure_years >= 8 THEN 3 WHEN tenure_years >= 5 THEN 2
                     WHEN tenure_years >= 2 THEN 1 ELSE 0 END;

    IF v_months = 0 THEN
        v_target := p_receipt + 28;
        end_date := CASE WHEN date_part('day', v_target) <= 15
                         THEN (date_trunc('month', v_target) + INTERVAL '14 days')::date
                         ELSE (date_trunc('month', v_target) + INTERVAL '1 month - 1 day')::date END;
        period_text := 'vier Wochen zum 15. oder zum Ende eines Kalendermonats (§ 622 Abs. 1 BGB)';
    ELSE
        v_target := (p_receipt + make_interval(months => v_months))::date;
        end_date := (date_trunc('month', v_target) + INTERVAL '1 month - 1 day')::date;
        period_text := (ARRAY['ein Monat', 'zwei Monate', 'drei Monate', 'vier Monate', 'fünf Monate', 'sechs Monate', 'sieben Monate'])[v_months]
                       || ' zum Ende eines Kalendermonats (§ 622 Abs. 2 BGB)';
    END IF;
END;
$$ LANGUAGE plpgsql STABLE;

-- Vorberechnete Lohnsteuertabelle (befuellt via PAP-Algorithmus)
CREATE TABLE IF NOT EXISTS hr_lohnsteuer_table (
    id              INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tax_year        SMALLINT NOT NULL,
    steuerklasse    SMALLINT NOT NULL CHECK (steuerklasse BETWEEN 1 AND 6),
    brutto_monat    NUMERIC(10,2) NOT NULL,
    lohnsteuer      NUMERIC(10,2) NOT NULL DEFAULT 0,
    soli            NUMERIC(10,2) NOT NULL DEFAULT 0,
    kirchensteuer   NUMERIC(10,2) NOT NULL DEFAULT 0,
    zve_jahr        INTEGER NOT NULL DEFAULT 0,
    updated_at      TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    UNIQUE(tax_year, steuerklasse, brutto_monat)
);

COMMENT ON TABLE hr_lohnsteuer_table IS 'Vorberechnete monatliche Lohnsteuerwerte nach PAP (lokale Berechnung)';
COMMENT ON COLUMN hr_lohnsteuer_table.brutto_monat IS 'Monatliches Bruttogehalt in EUR';
COMMENT ON COLUMN hr_lohnsteuer_table.lohnsteuer IS 'Monatliche Lohnsteuer in EUR';
COMMENT ON COLUMN hr_lohnsteuer_table.soli IS 'Monatlicher Solidaritaetszuschlag in EUR';
COMMENT ON COLUMN hr_lohnsteuer_table.kirchensteuer IS 'Monatliche Kirchensteuer in EUR (9%)';

CREATE INDEX IF NOT EXISTS idx_hr_lohnsteuer_year_stkl ON hr_lohnsteuer_table(tax_year, steuerklasse);

-- Metadaten zur Steuertabelle
CREATE TABLE IF NOT EXISTS hr_lohnsteuer_meta (
    id          INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tax_year    SMALLINT NOT NULL UNIQUE,
    row_count   INTEGER NOT NULL DEFAULT 0,
    built_at    TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    built_by    INTEGER REFERENCES employee(id),
    notes       TEXT
);

COMMENT ON TABLE hr_lohnsteuer_meta IS 'Metadaten der Lohnsteuertabelle (Erstellungszeitpunkt, Zeilenanzahl)';

-- ── Kassenbuch ──────────────────────────────────────────────────────────────
-- Nutzt kivitendo-kompatible Buchung über gl + acc_trans.
-- cash_registers verknüpft eine Kasse mit dem entsprechenden Kassakonto (z. B. 1000 SKR03 / 1600 SKR04).
-- Alle Buchungsbewegungen liegen in acc_trans (chart_id = cash_registers.chart_id).

CREATE TABLE IF NOT EXISTS cash_registers (
    id              INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name            VARCHAR(100) NOT NULL,
    chart_id        INTEGER NOT NULL,           -- Referenz auf chart.id (Kassakonto, z. B. 1000/1600)
    opening_balance NUMERIC(15,2) NOT NULL DEFAULT 0,
    currency        CHAR(3) NOT NULL DEFAULT 'EUR',
    created_at      TIMESTAMP NOT NULL DEFAULT NOW()
);

COMMENT ON TABLE cash_registers IS 'Kassenbücher – verknüpfen UI-Kassen mit dem Kassakonto im Kontenplan';
COMMENT ON COLUMN cash_registers.chart_id IS 'FK auf chart.id (Kassakonto: SKR03=1000, SKR04=1600)';
COMMENT ON COLUMN cash_registers.opening_balance IS 'Anfangsbestand; wird zum acc_trans-Saldo addiert';

-- Verknüpft Belege (accounting_documents) mit GL-Kassenbuchungen (gl.id)
CREATE TABLE IF NOT EXISTS cash_gl_documents (
    id          INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    gl_id       INTEGER NOT NULL,
    document_id INTEGER NOT NULL REFERENCES accounting_documents(id) ON DELETE CASCADE
);

COMMENT ON TABLE cash_gl_documents IS 'Verbindet hochgeladene Belege mit manuellen Kassenbuchungen (gl.id)';

-- Zugriffsprotokoll fuer Belege (GoBD: Nachvollziehbarkeit und Unveraenderbarkeit).
-- Haelt fest, wer einen Beleg abgelegt, angesehen oder geprueft hat. Wird nur
-- angehaengt, nie geaendert oder geloescht.
CREATE TABLE IF NOT EXISTS accounting_document_log (
    id          INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    document_id INTEGER NOT NULL REFERENCES accounting_documents(id) ON DELETE CASCADE,
    employee_id INTEGER,                          -- wer; NULL nur bei Hintergrundlaeufen
    aktion      VARCHAR(20) NOT NULL
                CHECK (aktion IN ('ablage', 'ansicht', 'pruefung', 'verknuepfung')),
    ergebnis    VARCHAR(20),                      -- bei 'pruefung': ok, geaendert, fehlt
    hinweis     TEXT,
    itime       TIMESTAMP DEFAULT NOW()
);

COMMENT ON TABLE accounting_document_log IS 'Protokoll aller Zugriffe auf Buchhaltungsbelege (GoBD)';

CREATE INDEX IF NOT EXISTS idx_cash_gl_documents_gl ON cash_gl_documents(gl_id);

-- Belege direkt an einem Bankumsatz. Belege zu Eingangs-/Ausgangsrechnungen
-- haengen ueber accounting_documents.ap_id/ar_id an der Rechnung; hier liegen
-- die Belege, die es ohne Rechnung gibt (Gebuehrenabrechnung, Kontoauszug-
-- seite, Vertrag, Lieferschein, Mahnung) — beliebig viele je Umsatz, auch
-- nachtraeglich zu einem bereits gebuchten Umsatz.
CREATE TABLE IF NOT EXISTS bank_transaction_documents (
    id                  INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    bank_transaction_id INTEGER NOT NULL REFERENCES bank_transactions(id) ON DELETE CASCADE,
    document_id         INTEGER NOT NULL REFERENCES accounting_documents(id) ON DELETE CASCADE,
    itime               TIMESTAMP DEFAULT NOW(),
    CONSTRAINT bank_transaction_documents_uniq UNIQUE (bank_transaction_id, document_id)
);

COMMENT ON TABLE bank_transaction_documents IS 'Verbindet hochgeladene Belege (accounting_documents) direkt mit Bankumsaetzen; mehrere Belege je Umsatz';

CREATE INDEX IF NOT EXISTS idx_bank_transaction_documents_bt ON bank_transaction_documents(bank_transaction_id);

-- ============================================================
-- Zahlungsabrechnungen von Kartendienstleistern (Flatpay/Rapyd o.ae.)
--
-- Eine Sammelauszahlung auf dem Bankkonto entspricht der Summe vieler
-- Kartenzahlungen abzueglich der Dienstleistergebuehr. Die hochgeladene
-- Abrechnung (Excel/PDF/CSV) wird als accounting_documents beim Kreditor
-- (Kartendienstleister) abgelegt. Jede Auszahlungszeile wird ueber
-- net = Bankbetrag automatisch einem nicht zuordbaren Bankumsatz
-- zugeordnet und als Split-Buchung (Brutto-Erloes + Gebuehr) gebucht.
-- ============================================================
CREATE TABLE IF NOT EXISTS payment_settlements (
    id              SERIAL PRIMARY KEY,
    provider        TEXT NOT NULL,                              -- z.B. 'Flatpay', 'Rapyd'
    vendor_id       INTEGER REFERENCES vendor(id),              -- Kreditor (Kartendienstleister)
    document_id     INTEGER REFERENCES accounting_documents(id) ON DELETE SET NULL,
    period_from     DATE,                                       -- abgedeckter Gesamtzeitraum
    period_to       DATE,
    total_gross     NUMERIC(15,2) DEFAULT 0,                    -- Gesamteinnahmen (brutto)
    total_fee       NUMERIC(15,2) DEFAULT 0,                    -- Transaktionskosten gesamt
    total_net       NUMERIC(15,2) DEFAULT 0,                    -- Nettoauszahlung gesamt
    currency        VARCHAR(3) DEFAULT 'EUR',
    fee_chart_id    INTEGER REFERENCES chart(id),               -- gewaehltes Gebuehren-/Aufwandskonto (gemerkt je Kreditor)
    clearing_chart_id INTEGER REFERENCES chart(id),             -- gewaehltes Verrechnungskonto (Kartenzahlungen/Geldtransit)
    employee_id     INTEGER,
    itime           TIMESTAMP DEFAULT NOW(),
    mtime           TIMESTAMP DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_payment_settlements_vendor ON payment_settlements(vendor_id);

COMMENT ON TABLE payment_settlements IS 'Hochgeladene Sammelabrechnungen von Kartendienstleistern (Flatpay/Rapyd, SumUp). Datei liegt als accounting_documents beim Kreditor.';

-- ============================================================
-- SumUp-Terminal: Protokoll der aus der Faktura gestarteten Karten-Checkouts
-- (Cloud API). Ein Eintrag je an das Terminal gesendetem Betrag; das
-- Ergebnis (Transaktionscode, Kartentyp) traegt sumupCheckoutStatus() nach.
-- Der Transaktionscode dient dem spaeteren Abgleich der Sammelauszahlung.
-- ============================================================
CREATE TABLE IF NOT EXISTS sumup_checkouts (
    id                      SERIAL PRIMARY KEY,
    trans_id                INTEGER,                                -- ar.id der Rechnung (optional)
    amount                  NUMERIC(15,2) NOT NULL,
    currency                VARCHAR(3) DEFAULT 'EUR',
    description             TEXT,
    client_transaction_id   TEXT NOT NULL,                          -- Kennung aus der Checkout-Antwort
    checkout_id             TEXT,
    status                  VARCHAR(20) NOT NULL DEFAULT 'pending'  -- pending | successful | failed | cancelled
                            CHECK (status IN ('pending', 'successful', 'failed', 'cancelled')),
    transaction_code        TEXT,                                   -- SumUp-Transaktionscode (z. B. TEENSK4W2K)
    card_type               TEXT,
    receipt                 JSONB,                                  -- Kundenbeleg (SumUp Receipts API), wird als Belegseite mitgedruckt
    employee_id             INTEGER,
    itime                   TIMESTAMP DEFAULT NOW(),
    mtime                   TIMESTAMP DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_sumup_checkouts_ctid ON sumup_checkouts(client_transaction_id);
CREATE INDEX IF NOT EXISTS idx_sumup_checkouts_trans ON sumup_checkouts(trans_id);

COMMENT ON TABLE sumup_checkouts IS 'Aus der Faktura an das SumUp-Terminal gesendete Karten-Checkouts mit Ergebnis.';

CREATE TABLE IF NOT EXISTS payment_settlement_lines (
    id                          SERIAL PRIMARY KEY,
    settlement_id               INTEGER NOT NULL REFERENCES payment_settlements(id) ON DELETE CASCADE,
    payout_date                 DATE NOT NULL,                  -- Auszahlungsdatum (= Bank-Valuta)
    period_from                 DATE,                           -- "Deckt den Zeitraum ab" (von)
    period_to                   DATE,                           -- "Deckt den Zeitraum ab" (bis)
    gross                       NUMERIC(15,2) NOT NULL DEFAULT 0,  -- Gesamteinnahmen (brutto)
    fee                         NUMERIC(15,2) NOT NULL DEFAULT 0,  -- Transaktionskosten (positiv)
    net                         NUMERIC(15,2) NOT NULL DEFAULT 0,  -- Nettoauszahlung (= erwarteter Bankbetrag)
    reference                   TEXT,                           -- Auszahlungs-Kennung des Dienstleisters (SumUp "PID1283966"), steht im Bank-Verwendungszweck
    transactions                JSONB,                          -- einzelne Kartenzahlungen der Auszahlung [{code, timestamp, gross, fee, net, description}] fuer die Rechnungszuordnung je Zahlung
    matched_bank_transaction_id INTEGER,                        -- FK zu bank_transactions (nach Match)
    gl_id                       INTEGER,                        -- gebuchter Vorgang (gl.id), nach Buchung
    settled_ar_ids              JSONB,                          -- ausgeglichene Ausgangsrechnungen (ar.id-Array), fuer Storno
    status                      VARCHAR(20) DEFAULT 'open'
                                CHECK (status IN ('open', 'matched', 'booked', 'ignored')),
    itime                       TIMESTAMP DEFAULT NOW(),
    mtime                       TIMESTAMP DEFAULT NOW(),
    UNIQUE (settlement_id, payout_date)
);

CREATE INDEX IF NOT EXISTS idx_payment_settlement_lines_settlement ON payment_settlement_lines(settlement_id);
CREATE INDEX IF NOT EXISTS idx_payment_settlement_lines_net ON payment_settlement_lines(net);
CREATE INDEX IF NOT EXISTS idx_payment_settlement_lines_matched ON payment_settlement_lines(matched_bank_transaction_id);

COMMENT ON TABLE payment_settlement_lines IS 'Einzelne Auszahlungszeilen einer Kartenabrechnung; net = erwarteter Bankbetrag fuer Auto-Match.';

-- Belegsuche ("Magisch Buchen"): Quellen, aus denen Eingangsbelege automatisch
-- geholt werden (Postfach per IMAP, WhatsApp-Eingang, Server-Ordner, Lieferanten-
-- Portal mit Login). Passwoerter liegen verschluesselt in secret (lib/secrets.php).
CREATE TABLE IF NOT EXISTS beleg_quellen (
    id              SERIAL PRIMARY KEY,
    type            VARCHAR(20) NOT NULL CHECK (type IN ('imap', 'folder', 'whatsapp', 'portal')),
    name            TEXT NOT NULL,
    active          BOOLEAN DEFAULT TRUE,
    config          JSONB DEFAULT '{}'::jsonb,    -- imap: host, port, encryption, username, folder, use_company_mailbox, email + purposes (weitere E-Mail-Adresse der Firma; jede mit eigenen Zugangsdaten steht im E-Mail-Programm, invoices = dazu Rechnungseingang der Belegsuche), smtp_host, smtp_port, smtp_encryption (Postausgang, optional); folder: path, move_processed; portal: url, adapter, username
    secret          TEXT,                         -- verschluesseltes Passwort (AES-256-GCM, lib/secrets.php)
    vendor_id       INTEGER REFERENCES vendor(id), -- Portal: zugehoeriger Lieferant
    last_run_at     TIMESTAMP,
    last_status     VARCHAR(20),                  -- ok | error | unsupported
    last_message    TEXT,
    last_found      INTEGER DEFAULT 0,            -- beim letzten Lauf importierte Belege
    employee_id     INTEGER,
    itime           TIMESTAMP DEFAULT NOW(),
    mtime           TIMESTAMP DEFAULT NOW()
);

COMMENT ON TABLE beleg_quellen IS 'Belegsuche: Quellen fuer den automatischen Belegimport (Magisch Buchen).';

-- Je gefundenem Element (Mail-Anhang, Datei, WhatsApp-Medium) ein Eintrag, damit
-- nichts zweimal verarbeitet wird und Uebersprungenes nachvollziehbar bleibt.
CREATE TABLE IF NOT EXISTS beleg_quellen_log (
    id              SERIAL PRIMARY KEY,
    source_id       INTEGER NOT NULL REFERENCES beleg_quellen(id) ON DELETE CASCADE,
    origin          TEXT NOT NULL,                -- Kennung in der Quelle (z. B. "INBOX#4711#2:rechnung.pdf")
    result          VARCHAR(20) NOT NULL          -- imported | duplicate | not_invoice | skipped | error
                    CHECK (result IN ('imported', 'duplicate', 'not_invoice', 'skipped', 'error')),
    filename        TEXT,
    document_id     INTEGER REFERENCES accounting_documents(id) ON DELETE SET NULL,
    booking_id      INTEGER,
    message         TEXT,
    info            JSONB,                        -- Absender, Betreff, Datum ...
    itime           TIMESTAMP DEFAULT NOW(),
    UNIQUE (source_id, origin)
);

CREATE INDEX IF NOT EXISTS idx_beleg_quellen_log_source ON beleg_quellen_log(source_id, itime DESC);

COMMENT ON TABLE beleg_quellen_log IS 'Belegsuche: verarbeitete Elemente je Quelle (Idempotenz + Nachvollziehbarkeit).';

-- ============================================================================
-- ARTIKELABGLEICH JE LIEFERANT
-- ============================================================================
--
-- Am Lieferanten (Reiter „Belegabruf") startet ein Knopf einen Lauf, der die
-- Artikeldaten (Preise, Verfügbarkeit, Texte) beim Lieferanten abholt. Das
-- Abholen erledigt ein Skript ausserhalb dieses Repositorys (settings.ini,
-- [vendor_part_sync] command); der Läufer backend/cli/vendor-part-sync.php
-- reicht dessen Zeilen stapelweise an vendor_part_sync_apply() weiter.
-- Je Lauf eine Zeile; die Oberfläche liest daraus den Stand.
CREATE TABLE IF NOT EXISTS vendor_part_syncs (
    id               SERIAL PRIMARY KEY,
    vendor_id        INTEGER NOT NULL REFERENCES vendor(id) ON DELETE CASCADE,
    status           VARCHAR(20) NOT NULL DEFAULT 'queued'
                     CHECK (status IN ('queued', 'running', 'done', 'error', 'cancelled')),
    dry_run          BOOLEAN NOT NULL DEFAULT FALSE,   -- Probelauf: Änderungen nur ermitteln, nichts schreiben
    debug            BOOLEAN NOT NULL DEFAULT FALSE,   -- ausführliches Protokoll (jede Zeile des Abrufprogramms)
    part_limit       INTEGER,                          -- nur so viele Artikel abrufen, NULL = alle
    cancel_requested BOOLEAN NOT NULL DEFAULT FALSE,   -- von der Oberfläche gesetzt, der Läufer bricht ab
    pid              INTEGER,                          -- Prozess des Läufers
    parts_total      INTEGER NOT NULL DEFAULT 0,       -- erwartete Artikel (an das Skript übergeben oder von ihm gemeldet)
    parts_done       INTEGER NOT NULL DEFAULT 0,       -- verarbeitete Artikel
    parts_updated    INTEGER NOT NULL DEFAULT 0,       -- geändert (im Probelauf: würde geändert)
    parts_unchanged  INTEGER NOT NULL DEFAULT 0,
    parts_unknown    INTEGER NOT NULL DEFAULT 0,       -- vom Skript geliefert, im ERP nicht gefunden
    parts_error      INTEGER NOT NULL DEFAULT 0,
    message          TEXT,                             -- letzte Meldung des Skripts bzw. Fehlertext
    log              TEXT,                             -- Ende des Protokolls (gekürzt)
    employee_id      INTEGER,
    started_at       TIMESTAMP,
    heartbeat_at     TIMESTAMP,                        -- Lebenszeichen des Läufers
    finished_at      TIMESTAMP,
    itime            TIMESTAMP DEFAULT NOW()
);

-- Je Lieferant höchstens ein wartender oder laufender Abgleich
CREATE UNIQUE INDEX IF NOT EXISTS idx_vendor_part_syncs_active ON vendor_part_syncs(vendor_id) WHERE status IN ('queued', 'running');
CREATE INDEX IF NOT EXISTS idx_vendor_part_syncs_vendor ON vendor_part_syncs(vendor_id, id DESC);

COMMENT ON TABLE vendor_part_syncs IS 'Artikelabgleich: Läufe je Lieferant mit Stand und Bilanz.';

-- Nachgetragen: Preisbildung und Preisdatei je Lauf
ALTER TABLE vendor_part_syncs ADD COLUMN IF NOT EXISTS markup_percent        NUMERIC(8,3);
ALTER TABLE vendor_part_syncs ADD COLUMN IF NOT EXISTS markup_random_percent NUMERIC(8,3);
ALTER TABLE vendor_part_syncs ADD COLUMN IF NOT EXISTS psychological_prices  BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE vendor_part_syncs ADD COLUMN IF NOT EXISTS input_name            TEXT;
ALTER TABLE vendor_part_syncs ADD COLUMN IF NOT EXISTS input_file            TEXT;
COMMENT ON COLUMN vendor_part_syncs.markup_percent        IS 'Aufschlag in Prozent auf den gelieferten Einkaufspreis; NULL = Verkaufspreis nicht aus dem Einkaufspreis bilden';
COMMENT ON COLUMN vendor_part_syncs.markup_random_percent IS 'Streuung des Aufschlags in Prozentpunkten (±); je Artikel fest, siehe vendor_part_sync_apply()';
COMMENT ON COLUMN vendor_part_syncs.psychological_prices  IS 'Verkaufspreis auf eine Endung mit 8 legen (11,98 statt 12,01), siehe vendor_part_sync_psych()';
COMMENT ON COLUMN vendor_part_syncs.input_name            IS 'Name der hochgeladenen Preisdatei (Excel, CSV), wie der Benutzer sie nannte';
COMMENT ON COLUMN vendor_part_syncs.input_file            IS 'Dateiname der Preisdatei in backend/tmp, solange der Lauf sie braucht';

-- Nachgetragen: Einstellungen des Abrufs je Lauf (Zeitfenster, Pause, was der
-- Abruf liefert). Sie gehen an das Abrufprogramm und dort vor dessen eigener
-- Konfiguration; Zugangsdaten bleiben beim Abrufprogramm.
ALTER TABLE vendor_part_syncs ADD COLUMN IF NOT EXISTS fetch_settings JSONB;
-- Ruhephase des Abrufprogramms (Zeitfenster): bis dahin ruht der Lauf, NULL = er arbeitet
ALTER TABLE vendor_part_syncs ADD COLUMN IF NOT EXISTS resting_until TIMESTAMP;
COMMENT ON COLUMN vendor_part_syncs.fetch_settings IS 'Einstellungen für das Abrufprogramm: active_hours, active_days (1 = Montag), active_from, active_to, delay_min_s, delay_max_s, price_field, available_when, update_description; NULL = Konfiguration des Abrufprogramms';

-- Je Lauf die geprüften Artikel: geändert, unverändert, unbekannt oder
-- gescheitert.
CREATE TABLE IF NOT EXISTS vendor_part_sync_items (
    id          SERIAL PRIMARY KEY,
    sync_id     INTEGER NOT NULL REFERENCES vendor_part_syncs(id) ON DELETE CASCADE,
    parts_id    INTEGER REFERENCES parts(id) ON DELETE SET NULL,
    partnumber  TEXT,
    result      VARCHAR(20) NOT NULL CHECK (result IN ('updated', 'unchanged', 'unknown', 'error')),
    changes     JSONB,                                 -- {"sellprice": {"old": 10, "new": 12}, "available": {...}, "ext_images": {"changed": true}}
    message     TEXT,
    itime       TIMESTAMP DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_vendor_part_sync_items_sync ON vendor_part_sync_items(sync_id, id DESC);

-- Nachgetragen: auch unveränderte Artikel stehen in der Liste (Filter in der
-- Oberfläche). Läufe von vorher haben sie nur gezählt (parts_unchanged).
ALTER TABLE vendor_part_sync_items DROP CONSTRAINT IF EXISTS vendor_part_sync_items_result_check;
ALTER TABLE vendor_part_sync_items ADD CONSTRAINT vendor_part_sync_items_result_check
    CHECK (result IN ('updated', 'unchanged', 'unknown', 'error'));

COMMENT ON TABLE vendor_part_sync_items IS 'Artikelabgleich: geänderte, unveränderte, unbekannte und fehlerhafte Artikel eines Laufs.';

-- Wann ein Artikel zuletzt beim Lieferanten geprüft wurde. Der Läufer stellt
-- die Artikel in der Reihenfolge „am längsten nicht geprüft zuerst" bereit,
-- damit ein begrenzter oder unterbrochener Lauf nicht immer dieselben abruft.
-- Geschrieben von vendor_part_sync_apply(), nicht im Probelauf.
CREATE TABLE IF NOT EXISTS vendor_part_sync_checks (
    vendor_id   INTEGER NOT NULL,
    parts_id    INTEGER NOT NULL REFERENCES parts(id) ON DELETE CASCADE,
    checked_at  TIMESTAMP NOT NULL DEFAULT NOW(),
    PRIMARY KEY (vendor_id, parts_id)
);

COMMENT ON TABLE vendor_part_sync_checks IS 'Artikelabgleich: letzte Prüfung je Lieferant und Artikel (auch ohne Änderung oder Treffer).';

-- Psychologischer Preis: der nächste Preis mit der Endung ,98 (11,98 statt
-- 12,01). Läge der mehr als 2 % vom Preis entfernt, der nächste mit einer 8 an
-- der zweiten Nachkommastelle (12,58 statt 12,60); ist auch der zu weit weg
-- (Centartikel), bleibt der Preis, auf Cent gerundet. So verschiebt die
-- Rundung nie mehr als 2 % der Spanne.
CREATE OR REPLACE FUNCTION vendor_part_sync_psych(p_price numeric)
    RETURNS numeric
    LANGUAGE sql
    IMMUTABLE
AS $function$
    WITH kandidaten AS (
        SELECT 1 AS stufe, c FROM (VALUES (floor(p_price) - 0.02), (floor(p_price) + 0.98)) v(c)
        UNION ALL
        SELECT 2, c FROM (VALUES (floor(p_price * 10) / 10 - 0.02), (floor(p_price * 10) / 10 + 0.08)) v(c)
    )
    SELECT COALESCE(
        (SELECT c FROM kandidaten
          WHERE c > 0 AND abs(c - p_price) <= p_price * 0.02
          ORDER BY stufe, abs(c - p_price), c
          LIMIT 1),
        round(p_price, 2))
$function$;

-- Preiskurven: Aufschlag in Abhängigkeit vom Einkaufspreis.
--
-- Ein fester Aufschlag behandelt die Schraube wie den Heizkessel. Kaufmännisch
-- trägt ein günstiger Artikel dieselben Stückkosten wie ein teurer (Lagern,
-- Verpacken, Abrechnen) und wird selten verglichen — er verträgt und braucht
-- einen hohen Aufschlag. Teure Artikel werden verglichen und bringen auch mit
-- kleinem Aufschlag einen hohen Betrag. Eine Kurve nennt deshalb den Aufschlag
-- an Stützpunkten des Einkaufspreises; dazwischen wird gleitend gerechnet
-- (vendor_part_sync_curve_percent), damit der Preis keine Sprünge macht.
--
-- points: [{"cost": 10, "percent": 50}, …]. Die mitgelieferten Kurven sind
-- Vorgaben: sie werden angelegt, wo es sie noch nicht gibt, und danach nicht
-- mehr überschrieben — die Stützpunkte lassen sich je Mandant anpassen.
CREATE TABLE IF NOT EXISTS vendor_part_sync_curves (
    id          SERIAL PRIMARY KEY,
    name        TEXT NOT NULL UNIQUE,
    sortkey     INTEGER,
    description TEXT,                                  -- kaufmännische Absicht der Kurve, steht in der Auswahl
    points      JSONB NOT NULL,                        -- Stützpunkte: Einkaufspreis je Einheit des Artikels -> Aufschlag in Prozent
    itime       TIMESTAMP DEFAULT NOW(),
    mtime       TIMESTAMP DEFAULT NOW()
);

COMMENT ON TABLE vendor_part_sync_curves IS 'Artikelabgleich: Preiskurven — Aufschlag in Prozent je nach Einkaufspreis, zwischen den Stützpunkten gleitend.';

INSERT INTO vendor_part_sync_curves (name, sortkey, description, points) VALUES
    ('Ausgewogen', 10, 'Allgemeine Kalkulation für ein gemischtes Sortiment: rund 50 % auf Artikel um 10 €, 30 % um 100 €, 16 % um 1.000 € und 10 % ab 5.000 €. Günstige Artikel tragen ihre Stückkosten für Lagern, Verpacken und Abrechnen, teure bleiben im Preisvergleich bestehen.',
     '[{"cost": 1, "percent": 75}, {"cost": 5, "percent": 60}, {"cost": 10, "percent": 50}, {"cost": 25, "percent": 42}, {"cost": 50, "percent": 36}, {"cost": 100, "percent": 30}, {"cost": 250, "percent": 24}, {"cost": 500, "percent": 20}, {"cost": 1000, "percent": 16}, {"cost": 2500, "percent": 12}, {"cost": 5000, "percent": 10}, {"cost": 10000, "percent": 8}]'::jsonb),
    ('Wettbewerb', 20, 'Knappe Kalkulation für Sortimente, die Kunden in Preisportalen vergleichen: 35 % um 10 €, 20 % um 100 €, 10 % um 1.000 € und 6 % ab 5.000 €. Bringt Umsatz und Marktanteil, lässt aber wenig Spielraum für Rabatte, Retouren und Zahlungsgebühren.',
     '[{"cost": 1, "percent": 50}, {"cost": 10, "percent": 35}, {"cost": 50, "percent": 25}, {"cost": 100, "percent": 20}, {"cost": 500, "percent": 13}, {"cost": 1000, "percent": 10}, {"cost": 5000, "percent": 6}, {"cost": 10000, "percent": 5}]'::jsonb),
    ('Ertrag', 30, 'Margenstarke Kalkulation für beratungsintensive oder schwer vergleichbare Artikel: 70 % um 10 €, 42 % um 100 €, 22 % um 1.000 € und 14 % ab 5.000 €. Geeignet, wo Verfügbarkeit und Beratung mehr zählen als der letzte Euro.',
     '[{"cost": 1, "percent": 100}, {"cost": 10, "percent": 70}, {"cost": 50, "percent": 50}, {"cost": 100, "percent": 42}, {"cost": 500, "percent": 28}, {"cost": 1000, "percent": 22}, {"cost": 5000, "percent": 14}, {"cost": 10000, "percent": 12}]'::jsonb),
    ('Kleinteile', 40, 'Mischkalkulation: hoher Aufschlag auf Kleinteile und Zubehör, die kaum jemand vergleicht (75 % um 10 €, 150 % um 1 €), scharfe Preise bei Geräten und Anlagen (12 % um 1.000 €, 7 % ab 5.000 €). Die Kleinteile verdienen, die großen Artikel bringen die Kunden.',
     '[{"cost": 1, "percent": 150}, {"cost": 5, "percent": 100}, {"cost": 10, "percent": 75}, {"cost": 25, "percent": 55}, {"cost": 50, "percent": 42}, {"cost": 100, "percent": 32}, {"cost": 250, "percent": 22}, {"cost": 500, "percent": 16}, {"cost": 1000, "percent": 12}, {"cost": 5000, "percent": 7}, {"cost": 10000, "percent": 6}]'::jsonb),
    ('Kostendeckend', 50, 'Deckungsbeitragsrechnung: jeder Artikel trägt 4 € Stückkosten (Lagern, Verpacken, Zahlungsabwicklung) und 8 % auf den Einkaufspreis. Ergibt 48 % um 10 €, 12 % um 100 € und gut 8 % bei teuren Artikeln — die Untergrenze, unter der ein Verkauf nichts mehr einbringt.',
     '[{"cost": 1, "percent": 408.0}, {"cost": 1.5, "percent": 274.67}, {"cost": 2, "percent": 208.0}, {"cost": 3, "percent": 141.33}, {"cost": 5, "percent": 88.0}, {"cost": 7, "percent": 65.14}, {"cost": 10, "percent": 48.0}, {"cost": 15, "percent": 34.67}, {"cost": 25, "percent": 24.0}, {"cost": 50, "percent": 16.0}, {"cost": 100, "percent": 12.0}, {"cost": 250, "percent": 9.6}, {"cost": 500, "percent": 8.8}, {"cost": 1000, "percent": 8.4}, {"cost": 5000, "percent": 8.08}]'::jsonb)
ON CONFLICT (name) DO NOTHING;

ALTER TABLE vendor_part_syncs ADD COLUMN IF NOT EXISTS markup_curve_id INTEGER REFERENCES vendor_part_sync_curves(id) ON DELETE SET NULL;
COMMENT ON COLUMN vendor_part_syncs.markup_curve_id IS 'Preiskurve statt des festen Aufschlags: der Aufschlag richtet sich nach dem Einkaufspreis, siehe vendor_part_sync_curve_percent(); NULL = markup_percent gilt';

-- Automatischer Wiederanlauf: der Lauf, den dieser fortsetzt (backend/cli/vendor-part-sync-watch.php)
ALTER TABLE vendor_part_syncs ADD COLUMN IF NOT EXISTS resumed_from INTEGER REFERENCES vendor_part_syncs(id) ON DELETE SET NULL;

-- Hängengebliebene Läufe abschließen und fortsetzen
--
-- Ein Lauf ohne Lebenszeichen seines Läufers (Neustart des Servers, längerer
-- Ausfall der Datenbank, abgestürzter Prozess) wird als Fehler STALLED
-- abgeschlossen. Dafür entsteht ein neuer, wartender Lauf mit denselben
-- Einstellungen; er setzt bei den am längsten nicht geprüften Artikeln fort
-- (vendor_part_sync_checks), verloren geht also nichts. Den Läufer dazu
-- startet der Aufrufer.
--
-- Nicht fortgesetzt wird ein Lauf,
--   - dessen Abbruch schon gewünscht war,
--   - der aus einer hochgeladenen Preisdatei las (die Datei gilt nur einmal),
--   - dessen Begrenzung schon ausgeschöpft ist (die Fortsetzung bekommt den Rest),
--   - der selbst eine Fortsetzung war und keinen Artikel geschafft hat: dann
--     liegt der Fehler nicht am Neustart, und die Kette endet hier.
--
-- Liefert je abgeschlossenem Lauf dessen Nummer, den Prozess des alten
-- Läufers und die Nummer der Fortsetzung (NULL = keine).
CREATE OR REPLACE FUNCTION vendor_part_sync_resume(p_stall_minutes integer)
RETURNS TABLE (old_id integer, old_pid integer, new_id integer) AS $$
DECLARE
    v_dead vendor_part_syncs%ROWTYPE;
BEGIN
    FOR v_dead IN
        UPDATE vendor_part_syncs s
           SET status = 'error', message = 'STALLED', finished_at = now()
         WHERE s.status IN ('queued', 'running')
           AND COALESCE(s.heartbeat_at, s.itime) < now() - make_interval(mins => p_stall_minutes)
        RETURNING s.*
    LOOP
        old_id := v_dead.id;
        old_pid := v_dead.pid;
        new_id := NULL;
        IF NOT v_dead.cancel_requested
           AND v_dead.input_file IS NULL
           AND (v_dead.part_limit IS NULL OR v_dead.part_limit > v_dead.parts_done)
           AND NOT (v_dead.resumed_from IS NOT NULL AND v_dead.parts_done = 0)
           AND NOT EXISTS (SELECT 1 FROM vendor_part_syncs a
                            WHERE a.vendor_id = v_dead.vendor_id AND a.status IN ('queued', 'running')) THEN
            INSERT INTO vendor_part_syncs (vendor_id, dry_run, debug, part_limit, markup_percent, markup_curve_id,
                                           markup_random_percent, psychological_prices, employee_id, fetch_settings,
                                           resumed_from, log)
            VALUES (v_dead.vendor_id, v_dead.dry_run, v_dead.debug, v_dead.part_limit - v_dead.parts_done,
                    v_dead.markup_percent, v_dead.markup_curve_id, v_dead.markup_random_percent,
                    v_dead.psychological_prices, v_dead.employee_id, v_dead.fetch_settings, v_dead.id,
                    to_char(now(), 'HH24:MI:SS') || '  [info] Automatische Fortsetzung von Lauf ' || v_dead.id
                        || ': dessen Läufer gab kein Lebenszeichen mehr.' || E'\n')
            RETURNING id INTO new_id;
        END IF;
        RETURN NEXT;
    END LOOP;
END;
$$ LANGUAGE plpgsql;

-- Aufschlag einer Preiskurve für einen Einkaufspreis.
--
-- Zwischen zwei Stützpunkten gleitend über den Logarithmus des Preises: von
-- 10 € auf 100 € ändert sich der Aufschlag so stark wie von 100 € auf 1.000 €.
-- Unter dem ersten Stützpunkt gilt dessen Aufschlag, über dem letzten der
-- letzte. NULL ohne Kurve oder ohne Preis.
CREATE OR REPLACE FUNCTION vendor_part_sync_curve_percent(p_points jsonb, p_cost numeric)
    RETURNS numeric
    LANGUAGE sql
    IMMUTABLE
AS $function$
    WITH punkte AS (
        SELECT CAST(e ->> 'cost' AS numeric) AS cost, CAST(e ->> 'percent' AS numeric) AS percent
          FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_points) = 'array' THEN p_points ELSE '[]'::jsonb END) e
         WHERE CAST(e ->> 'cost' AS numeric) > 0 AND e ->> 'percent' IS NOT NULL
    ), unten AS (
        SELECT cost, percent FROM punkte WHERE cost <= p_cost ORDER BY cost DESC LIMIT 1
    ), oben AS (
        SELECT cost, percent FROM punkte WHERE cost > p_cost ORDER BY cost LIMIT 1
    )
    SELECT CASE
               WHEN p_cost IS NULL THEN NULL
               WHEN NOT EXISTS (SELECT 1 FROM unten) THEN (SELECT percent FROM oben)
               WHEN NOT EXISTS (SELECT 1 FROM oben) THEN (SELECT percent FROM unten)
               ELSE (SELECT round(u.percent + (o.percent - u.percent) * ln(p_cost / u.cost) / ln(o.cost / u.cost), 3)
                       FROM unten u, oben o)
           END
$function$;

-- Stützpunkte einer Preiskurve aus einer Eingabe bereinigen (Maske
-- „Preiskurven bearbeiten"): nur Zahlen, Einkaufspreis größer 0, Aufschlag
-- ab 0, je Einkaufspreis ein Punkt, aufsteigend sortiert. Was nicht passt,
-- entfällt; '[]' bei einer Eingabe, die keine Liste ist.
CREATE OR REPLACE FUNCTION vendor_part_sync_curve_points(p_points jsonb)
    RETURNS jsonb
    LANGUAGE sql
    IMMUTABLE
AS $function$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('cost', p.cost, 'percent', p.percent) ORDER BY p.cost), '[]'::jsonb)
      FROM (
          SELECT DISTINCT ON (z.cost) z.cost, z.percent
            FROM (
                SELECT CAST(e ->> 'cost' AS numeric) AS cost, CAST(e ->> 'percent' AS numeric) AS percent
                  FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_points) = 'array' THEN p_points ELSE '[]'::jsonb END) e
                 WHERE jsonb_typeof(e) = 'object'
                   AND e ->> 'cost' ~ '^[0-9]+([.][0-9]+)?$'
                   AND e ->> 'percent' ~ '^[0-9]+([.][0-9]+)?$'
            ) z
           WHERE z.cost > 0
           ORDER BY z.cost
      ) p
$function$;

-- Einheit in einheitlicher Schreibweise, um die Preiseinheit des Lieferanten
-- mit der Einheit des Gebindeinhalts zu vergleichen: klein, ohne Punkt und
-- Leerzeichen, gängige Schreibweisen von Meter, Quadratmeter, Kubikmeter,
-- Liter und Stück zusammengeführt. Unbekanntes bleibt, wie es ist.
CREATE OR REPLACE FUNCTION vendor_part_sync_unit(p_unit text)
    RETURNS text
    LANGUAGE sql IMMUTABLE
AS $function$
    SELECT CASE
             WHEN e IN ('m', 'lfm', 'lfdm', 'mtr', 'meter') THEN 'm'
             WHEN e IN ('m²', 'm2', 'qm') THEN 'm²'
             WHEN e IN ('m³', 'm3', 'cbm') THEN 'm³'
             WHEN e IN ('l', 'ltr', 'liter') THEN 'l'
             WHEN e IN ('stck', 'stk', 'st', 'stück') THEN 'stck'
             ELSE e
           END
      FROM (SELECT replace(lower(btrim(COALESCE(p_unit, ''), ' .')), ' ', '')) AS x(e)
$function$;

-- Zahl aus einer Angabe der technischen Daten ("100", "2,5"); NULL, wenn
-- dort etwas anderes steht ("25 / 50", "ca. 3").
CREATE OR REPLACE FUNCTION vendor_part_sync_number(p_text text)
    RETURNS numeric
    LANGUAGE sql
    IMMUTABLE
AS $function$
    SELECT CASE WHEN btrim(p_text) ~ '^[0-9]+([.,][0-9]+)?$'
                THEN CAST(replace(btrim(p_text), ',', '.') AS numeric) END
$function$;

-- Einen Stapel Artikeldaten des Lieferanten übernehmen.
--
-- p_items: JSON-Array, je Artikel
--   partnumber   Artikelnummer im ERP (oder model)
--   model        Artikelnummer beim Lieferanten (makemodel.model dieses Lieferanten)
--   description, sellprice, listprice, lastcost, ean, weight   -> parts
--   price_quantity, price_unit   wofür der Lieferant seine Preise nennt
--                („je 1 m", „je 100 Stk."); fehlt price_unit, gelten sie je
--                Einheit des Artikels. Umgerechnet wird auf die Einheit des
--                Artikels, bevor irgendetwas verglichen oder gebildet wird:
--                  gleiche Einheit oder Zähleinheit (Stk., Paar, Rolle …)
--                               Preis / price_quantity
--                  Meter, Artikel als Stück geführt
--                               Preis / price_quantity × Länge des Artikels
--                               aus parts_ext.hugoshop_technical_data:
--                               „Länge (m)", „VPE (m)", „Länge (mm)",
--                               „Länge (cm)" — der Ring mit 100 m kostet das
--                               Hundertfache des Meterpreises
--                  Einheit des Gebindeinhalts (parts_ext.content_unit,
--                               Shop-Karte des Artikels; Schreibweisen wie
--                               qm und m², lfm und m gelten als gleich,
--                               vendor_part_sync_unit)
--                               × Inhalt: der Sack mit 5 kg kostet das
--                               Fünffache des Kilopreises. Geht der Suche in
--                               den technischen Daten vor
--                  Gewicht, Fläche, Volumen, oder Meter ohne Längenangabe
--                               und ohne passenden Gebindeinhalt
--                               nicht umrechenbar: die Preise bleiben, wie
--                               sie sind, der Artikel steht als Fehler in
--                               der Liste; Verfügbarkeit und Shop-Angaben
--                               werden trotzdem übernommen
--   sellprice_add, listprice_add   fester Betrag je Einheit des Artikels, der
--                nach dem Umrechnen zum gelieferten sellprice bzw. listprice
--                kommt (Aufschlag „je Artikel": das Gebinde mit 25 m trägt
--                ihn einmal, nicht 25-mal). Ohne gelieferten Preis wirkungslos;
--                bildet der Lauf den Verkaufspreis aus dem Einkaufspreis
--                (Aufschlag, Preiskurve), zählt sellprice_add nicht
--   vendor_number   Artikelnummer, unter der der Lieferant den Artikel führt,
--                wenn sie von der gesuchten abweicht. Füllt makemodel.model
--                der Zuordnung zu diesem Lieferanten, aber nur ein leeres
--                Feld: eine von Hand gepflegte Nummer bleibt stehen
--   not_found    true: beim Lieferanten nicht (mehr) gefunden — geprüft,
--                nichts übernommen, steht als unverändert mit Hinweis in der
--                Liste. Erst wenn er auch im nächsten vollständigen Lauf fehlt,
--                gilt er als nicht verfügbar (vendor_part_sync_missing)
--   available    true/false -> parts_channel_shop.unavailable (alle Kanäle des Artikels)
--   ext          Objekt mit breadcrumbs, technical_data, properties, downloads,
--                images, extra -> parts_ext.hugoshop_*
-- Preisbildung laut Lauf (vendor_part_syncs):
--   markup_curve_id        Preiskurve: der Aufschlag richtet sich nach dem
--                          (umgerechneten) Einkaufspreis des Artikels,
--                          vendor_part_sync_curve_percent(); geht vor
--                          markup_percent. Streuung und psychologische Preise
--                          wirken darauf wie auf den festen Aufschlag
--   markup_percent         gesetzt und lastcost geliefert: Verkaufspreis =
--                          Einkaufspreis + Aufschlag; ein gelieferter sellprice
--                          zählt dann nicht
--   markup_random_percent  streut den Aufschlag je Artikel um ± so viele
--                          Prozentpunkte. Die Abweichung hängt fest an der
--                          Artikelnummer: derselbe Artikel bekommt in jedem
--                          Lauf denselben Aufschlag, sonst änderte jeder Lauf
--                          jeden Preis und stellte jede Shopseite neu ein
--   psychological_prices   vendor_part_sync_psych() auf den Bruttopreis der
--                          Standard-Steuerzone, bei Nettopreisen in den
--                          Stammdaten mit fünf Stellen zurückgerechnet (wie
--                          shop_channel_price); ohne Shop-Erweiterung auf den
--                          Preis, wie er in den Stammdaten steht
-- Fehlende oder leere Angaben lassen den bisherigen Wert stehen. Es werden nur
-- vorhandene Artikel geändert: neue Artikel, neue parts_ext- oder Kanalzeilen
-- legt der Abgleich nicht an (eine neue parts_ext-Zeile stellte den Artikel
-- über den Trigger in die Verkaufskanäle). Geschrieben wird nur, was sich
-- unterscheidet — die Trigger der Shop-Veröffentlichung laufen also nur für
-- wirklich geänderte Artikel. Im Probelauf (dry_run) wird nichts geschrieben.
--
-- Rückgabe: {updated, unchanged, unknown, error} dieses Stapels; dieselben
-- Zahlen werden in vendor_part_syncs fortgeschrieben.
CREATE OR REPLACE FUNCTION vendor_part_sync_apply(p_sync_id integer, p_items jsonb)
    RETURNS json
    LANGUAGE plpgsql
AS $function$
DECLARE
    v_sync        vendor_part_syncs%ROWTYPE;
    v_item        jsonb;
    v_ext         jsonb;
    v_changes     jsonb;
    v_parts_id    integer;
    v_key         text;
    v_differs     boolean;
    v_available   boolean;
    v_has_ext     boolean := to_regclass('parts_ext') IS NOT NULL;
    v_has_channel boolean := to_regclass('parts_channel_shop') IS NOT NULL;
    v_has_tax     boolean := to_regproc('shop_tax_rate') IS NOT NULL;
    v_brutto      boolean;
    v_zone        text;
    v_rate        numeric;
    v_partnumber  text;
    v_bg          integer;
    v_lastcost    numeric;
    v_listprice   numeric;
    v_sellprice   numeric;
    v_part_unit   text;
    v_unit        text;       -- Preiseinheit des Lieferanten, klein geschrieben
    v_qty         numeric;    -- Menge, für die sein Preis gilt
    v_factor      numeric;    -- Preis des Lieferanten × v_factor = Preis je Einheit des Artikels
    v_length      numeric;
    v_content_qty  numeric;   -- Gebindeware: Inhalt eines Stücks (parts_ext.content_qty)
    v_content_unit text;      -- und seine Einheit, vereinheitlicht
    v_has_content boolean := v_has_ext AND EXISTS (SELECT 1 FROM information_schema.columns
                                                    WHERE table_schema = current_schema()
                                                      AND table_name = 'parts_ext' AND column_name = 'content_qty');
    v_problem     text;       -- Preise nicht umrechenbar: Grund
    v_curve       jsonb;      -- Stützpunkte der Preiskurve des Laufs, NULL = fester Aufschlag
    v_markup      numeric;    -- Aufschlag dieses Artikels in Prozent
    v_spread      numeric;
    v_updated     integer := 0;
    v_unchanged   integer := 0;
    v_unknown     integer := 0;
    v_error       integer := 0;
BEGIN
    SELECT * INTO v_sync FROM vendor_part_syncs WHERE id = p_sync_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Artikelabgleich % gibt es nicht', p_sync_id;
    END IF;

    -- Preiskurve des Laufs
    IF v_sync.markup_curve_id IS NOT NULL THEN
        SELECT points INTO v_curve FROM vendor_part_sync_curves WHERE id = v_sync.markup_curve_id;
    END IF;

    -- Stehen die Preise der Stammdaten brutto oder netto, und welche Steuerzone gilt
    SELECT COALESCE((SELECT lower(btrim(value)) FROM defaults_oserp WHERE key = 'shop_tax_included'), '')
               IN ('t', 'true', '1', 'y', 'yes'),
           COALESCE((SELECT value FROM defaults_oserp WHERE key = 'shop_standard_taxzone'), 'Inland')
      INTO v_brutto, v_zone;

    FOR v_item IN SELECT value FROM jsonb_array_elements(COALESCE(p_items, '[]'::jsonb)) LOOP
        -- Je Artikel ein eigener Sicherungspunkt: ein unbrauchbarer Wert
        -- (Text statt Zahl) kostet nur diesen Artikel, nicht den Stapel
        BEGIN
            v_parts_id := NULL;
            SELECT p.id INTO v_parts_id
              FROM parts p
             WHERE p.partnumber = v_item->>'partnumber'
             ORDER BY p.id LIMIT 1;

            IF v_parts_id IS NULL AND COALESCE(v_item->>'model', '') <> '' THEN
                SELECT m.parts_id INTO v_parts_id
                  FROM makemodel m
                 WHERE m.make = v_sync.vendor_id AND lower(m.model) = lower(v_item->>'model')
                 ORDER BY m.id LIMIT 1;
            END IF;

            IF v_parts_id IS NULL THEN
                INSERT INTO vendor_part_sync_items (sync_id, partnumber, result)
                VALUES (p_sync_id, COALESCE(NULLIF(v_item->>'partnumber', ''), v_item->>'model'), 'unknown');
                v_unknown := v_unknown + 1;
                CONTINUE;
            END IF;

            -- Prüfung vermerken (Reihenfolge des nächsten Laufs), nicht im Probelauf
            IF NOT v_sync.dry_run THEN
                INSERT INTO vendor_part_sync_checks (vendor_id, parts_id, checked_at)
                VALUES (v_sync.vendor_id, v_parts_id, now())
                ON CONFLICT (vendor_id, parts_id) DO UPDATE SET checked_at = EXCLUDED.checked_at;
            END IF;

            -- Beim Lieferanten nicht gefunden: geprüft, aber nichts zu übernehmen
            IF COALESCE((v_item->>'not_found')::boolean, FALSE) THEN
                INSERT INTO vendor_part_sync_items (sync_id, parts_id, partnumber, result, message)
                SELECT p_sync_id, p.id, p.partnumber, 'unchanged', 'Beim Lieferanten nicht gefunden' FROM parts p WHERE p.id = v_parts_id;
                v_unchanged := v_unchanged + 1;
                CONTINUE;
            END IF;

            SELECT p.partnumber, p.buchungsgruppen_id, p.unit INTO v_partnumber, v_bg, v_part_unit FROM parts p WHERE p.id = v_parts_id;

            -- Preiseinheit des Lieferanten auf die Einheit des Artikels umrechnen
            v_factor  := 1;
            v_problem := NULL;
            v_unit    := lower(btrim(COALESCE(v_item->>'price_unit', ''), ' .'));
            v_qty     := COALESCE(NULLIF((v_item->>'price_quantity')::numeric, 0), 1);
            -- Gebindeware: Inhalt des Artikels. Dynamisch gelesen, weil die Spalten
            -- zur Shop-Erweiterung gehören und einer älteren parts_ext fehlen
            v_content_qty  := NULL;
            v_content_unit := NULL;
            IF v_has_content THEN
                EXECUTE 'SELECT content_qty, vendor_part_sync_unit(content_unit) FROM parts_ext
                          WHERE parts_id = $1 AND content_qty > 0'
                   INTO v_content_qty, v_content_unit USING v_parts_id;
            END IF;
            IF v_unit <> '' THEN
                IF v_unit = lower(btrim(COALESCE(v_part_unit, ''), ' .')) THEN
                    v_factor := 1 / v_qty;
                ELSIF v_content_qty IS NOT NULL AND vendor_part_sync_unit(v_unit) = v_content_unit THEN
                    -- Der Lieferant nennt den Preis je Einheit des Inhalts: die
                    -- Rolle mit 9 m kostet das Neunfache des Meterpreises
                    v_factor := v_content_qty / v_qty;
                ELSIF v_unit IN ('m', 'lfm', 'lfdm', 'mtr', 'meter') THEN
                    v_length := NULL;
                    IF v_has_ext THEN
                        SELECT COALESCE(vendor_part_sync_number(pe.hugoshop_technical_data ->> 'Länge (m)'),
                                        vendor_part_sync_number(pe.hugoshop_technical_data ->> 'VPE (m)'),
                                        vendor_part_sync_number(pe.hugoshop_technical_data ->> 'Länge (mm)') / 1000,
                                        vendor_part_sync_number(pe.hugoshop_technical_data ->> 'Länge (cm)') / 100)
                          INTO v_length
                          FROM parts_ext pe
                         WHERE pe.parts_id = v_parts_id AND jsonb_typeof(pe.hugoshop_technical_data) = 'object';
                    END IF;
                    IF COALESCE(v_length, 0) > 0 THEN
                        v_factor := v_length / v_qty;
                    ELSE
                        v_problem := format('Der Preis des Lieferanten gilt je %s %s, am Artikel steht weder ein Gebindeinhalt in dieser Einheit (Shop-Karte) noch eine Länge (technische Daten „Länge (m)") — Preise nicht übernommen',
                                            trim_scale(v_qty), v_item->>'price_unit');
                    END IF;
                ELSIF v_unit IN ('kg', 'g', 't', 'l', 'ml', 'm²', 'm2', 'qm', 'm³', 'm3', 'cbm') THEN
                    v_problem := format('Der Preis des Lieferanten gilt je %s %s und lässt sich nicht auf %s umrechnen: am Artikel fehlt ein Gebindeinhalt in dieser Einheit (Shop-Karte) — Preise nicht übernommen',
                                        trim_scale(v_qty), v_item->>'price_unit', COALESCE(NULLIF(v_part_unit, ''), 'die Einheit des Artikels'));
                ELSE
                    -- Zähleinheit (Stk., Paar, Satz, Rolle …): eine davon ist ein Stück des Artikels
                    v_factor := 1 / v_qty;
                END IF;
            END IF;

            -- Das Abrufprogramm konnte den Preis nicht einordnen (etwa ein Staffelpreis
            -- „ab 0,45 EUR"): Preise bleiben, der Artikel erscheint als Fehlerzeile
            IF COALESCE(btrim(v_item->>'price_problem'), '') <> '' THEN
                v_problem := btrim(v_item->>'price_problem');
            END IF;

            -- Verkaufspreis bilden: Aufschlag, Streuung, psychologischer Preis
            IF v_problem IS NULL THEN
                v_lastcost  := round((v_item->>'lastcost')::numeric * v_factor, 5);
                -- sellprice_add / listprice_add: fester Betrag je Einheit des Artikels,
                -- erst nach dem Umrechnen addiert (ohne gelieferten Preis wirkungslos)
                v_listprice := round((v_item->>'listprice')::numeric * v_factor
                                     + COALESCE((v_item->>'listprice_add')::numeric, 0), 5);
                v_sellprice := round((v_item->>'sellprice')::numeric * v_factor
                                     + COALESCE((v_item->>'sellprice_add')::numeric, 0), 5);
            ELSE
                v_lastcost  := NULL;
                v_listprice := NULL;
                v_sellprice := NULL;
            END IF;
            v_markup := COALESCE(vendor_part_sync_curve_percent(v_curve, v_lastcost), v_sync.markup_percent);
            IF v_markup IS NOT NULL AND v_lastcost IS NOT NULL THEN
                -- Abweichung zwischen -1 und +1, fest je Artikelnummer
                v_spread := (abs(hashtext(v_partnumber)::bigint) % 2001) / 1000.0 - 1;
                v_sellprice := round(v_lastcost * (1 + (v_markup
                                   + COALESCE(v_sync.markup_random_percent, 0) * v_spread) / 100), 5);
            END IF;
            IF v_sync.psychological_prices AND v_sellprice > 0 THEN
                v_rate := 0;
                IF v_has_tax AND NOT v_brutto THEN
                    EXECUTE 'SELECT shop_tax_rate($1, $2)' INTO v_rate USING v_bg, v_zone;
                END IF;
                IF COALESCE(v_rate, 0) > 0 THEN
                    v_sellprice := round(vendor_part_sync_psych(round(v_sellprice * (1 + v_rate), 2)) / (1 + v_rate), 5);
                ELSE
                    v_sellprice := vendor_part_sync_psych(v_sellprice);
                END IF;
            END IF;

            -- Stammdaten: was unterscheidet sich?
            SELECT jsonb_strip_nulls(jsonb_build_object(
                       'description', CASE WHEN n.description IS NOT NULL AND n.description IS DISTINCT FROM p.description
                                           THEN jsonb_build_object('old', p.description, 'new', n.description) END,
                       'sellprice',   CASE WHEN n.sellprice IS NOT NULL AND n.sellprice IS DISTINCT FROM p.sellprice
                                           THEN jsonb_build_object('old', p.sellprice, 'new', n.sellprice) END,
                       'listprice',   CASE WHEN n.listprice IS NOT NULL AND n.listprice IS DISTINCT FROM p.listprice
                                           THEN jsonb_build_object('old', p.listprice, 'new', n.listprice) END,
                       'lastcost',    CASE WHEN n.lastcost IS NOT NULL AND n.lastcost IS DISTINCT FROM p.lastcost
                                           THEN jsonb_build_object('old', p.lastcost, 'new', n.lastcost) END,
                       'ean',         CASE WHEN n.ean IS NOT NULL AND n.ean IS DISTINCT FROM p.ean
                                           THEN jsonb_build_object('old', p.ean, 'new', n.ean) END,
                       'weight',      CASE WHEN n.weight IS NOT NULL AND n.weight IS DISTINCT FROM p.weight
                                           THEN jsonb_build_object('old', p.weight, 'new', n.weight) END
                   ))
              INTO v_changes
              FROM parts p
             CROSS JOIN (SELECT NULLIF(btrim(v_item->>'description'), '')    AS description,
                                v_sellprice                                  AS sellprice,
                                v_listprice                                  AS listprice,
                                v_lastcost                                   AS lastcost,
                                NULLIF(btrim(v_item->>'ean'), '')            AS ean,
                                (v_item->>'weight')::real                    AS weight) n
             WHERE p.id = v_parts_id;

            IF NOT v_sync.dry_run AND v_changes <> '{}'::jsonb THEN
                UPDATE parts
                   SET description = COALESCE(v_changes #>> '{description,new}', description),
                       sellprice   = COALESCE((v_changes #>> '{sellprice,new}')::numeric, sellprice),
                       listprice   = COALESCE((v_changes #>> '{listprice,new}')::numeric, listprice),
                       lastcost    = COALESCE((v_changes #>> '{lastcost,new}')::numeric, lastcost),
                       ean         = COALESCE(v_changes #>> '{ean,new}', ean),
                       weight      = COALESCE((v_changes #>> '{weight,new}')::real, weight),
                       -- ohne den jsonb-Operator ?|: PDO hielte das Fragezeichen für einen Platzhalter
                       priceupdate = CASE WHEN jsonb_exists_any(v_changes, ARRAY['sellprice', 'listprice', 'lastcost'])
                                          THEN current_date ELSE priceupdate END
                 WHERE id = v_parts_id;
            END IF;

            -- Einkaufspreis beim Lieferanten (vorhandene Zuordnung fortschreiben)
            IF NOT v_sync.dry_run AND v_lastcost IS NOT NULL THEN
                UPDATE makemodel
                   SET lastcost = v_lastcost, lastupdate = current_date
                 WHERE parts_id = v_parts_id AND make = v_sync.vendor_id
                   AND lastcost IS DISTINCT FROM v_lastcost;
            END IF;

            -- Artikelnummer beim Lieferanten nachtragen: nur ein leeres Feld, und nur an
            -- der Zuordnung, die der Läufer für diesen Lieferanten nimmt (die erste)
            IF COALESCE(btrim(v_item->>'vendor_number'), '') <> '' AND EXISTS (
                   SELECT 1
                     FROM (SELECT m.model FROM makemodel m
                            WHERE m.parts_id = v_parts_id AND m.make = v_sync.vendor_id
                            ORDER BY m.sortorder NULLS LAST, m.id LIMIT 1) erste
                    WHERE COALESCE(btrim(erste.model), '') = '') THEN
                v_changes := v_changes || jsonb_build_object('model', jsonb_build_object('new', btrim(v_item->>'vendor_number')));
                IF NOT v_sync.dry_run THEN
                    UPDATE makemodel
                       SET model = btrim(v_item->>'vendor_number')
                     WHERE id = (SELECT m.id FROM makemodel m
                                  WHERE m.parts_id = v_parts_id AND m.make = v_sync.vendor_id
                                  ORDER BY m.sortorder NULLS LAST, m.id LIMIT 1);
                END IF;
            END IF;

            -- Umgerechnete Preise kenntlich machen: die Liste zeigt, woraus sie entstanden
            IF v_factor <> 1 AND jsonb_exists_any(v_changes, ARRAY['sellprice', 'listprice', 'lastcost']) THEN
                v_changes := v_changes || jsonb_build_object('price_unit', jsonb_build_object(
                                 'quantity', trim_scale(v_qty), 'unit', v_item->>'price_unit', 'factor', trim_scale(round(v_factor, 5))));
            END IF;

            -- Verfügbarkeit beim Lieferanten -> „Momentan nicht verfügbar" in den Kanälen
            IF v_has_channel AND jsonb_typeof(v_item->'available') = 'boolean' THEN
                v_available := (v_item->>'available')::boolean;
                SELECT EXISTS (SELECT 1 FROM parts_channel_shop pc
                                WHERE pc.parts_id = v_parts_id AND pc.unavailable IS DISTINCT FROM NOT v_available)
                  INTO v_differs;
                IF v_differs THEN
                    v_changes := v_changes || jsonb_build_object('available', jsonb_build_object('old', NOT v_available, 'new', v_available));
                    IF NOT v_sync.dry_run THEN
                        UPDATE parts_channel_shop
                           SET unavailable = NOT v_available, mtime = now()
                         WHERE parts_id = v_parts_id AND unavailable IS DISTINCT FROM NOT v_available;
                    END IF;
                END IF;
            END IF;

            -- Shop-Angaben (parts_ext): nur vorhandene Zeile, nur gelieferte Felder
            v_ext := v_item->'ext';
            IF v_has_ext AND jsonb_typeof(v_ext) = 'object' THEN
                FOREACH v_key IN ARRAY ARRAY['breadcrumbs', 'technical_data', 'properties', 'downloads', 'images', 'extra'] LOOP
                    IF jsonb_typeof(v_ext->v_key) IN ('object', 'array') THEN
                        EXECUTE format('SELECT EXISTS (SELECT 1 FROM parts_ext WHERE parts_id = $1 AND %I IS DISTINCT FROM $2)', 'hugoshop_' || v_key)
                           INTO v_differs USING v_parts_id, v_ext->v_key;
                        IF v_differs THEN
                            v_changes := v_changes || jsonb_build_object('ext_' || v_key, jsonb_build_object('changed', true));
                            IF NOT v_sync.dry_run THEN
                                EXECUTE format('UPDATE parts_ext SET %I = $2 WHERE parts_id = $1', 'hugoshop_' || v_key)
                                  USING v_parts_id, v_ext->v_key;
                            END IF;
                        END IF;
                    END IF;
                END LOOP;
            END IF;

            IF v_problem IS NOT NULL THEN
                INSERT INTO vendor_part_sync_items (sync_id, parts_id, partnumber, result, changes, message)
                SELECT p_sync_id, p.id, p.partnumber, 'error', NULLIF(v_changes, '{}'::jsonb), v_problem FROM parts p WHERE p.id = v_parts_id;
                v_error := v_error + 1;
            ELSIF v_changes = '{}'::jsonb THEN
                INSERT INTO vendor_part_sync_items (sync_id, parts_id, partnumber, result)
                SELECT p_sync_id, p.id, p.partnumber, 'unchanged' FROM parts p WHERE p.id = v_parts_id;
                v_unchanged := v_unchanged + 1;
            ELSE
                INSERT INTO vendor_part_sync_items (sync_id, parts_id, partnumber, result, changes)
                SELECT p_sync_id, p.id, p.partnumber, 'updated', v_changes FROM parts p WHERE p.id = v_parts_id;
                v_updated := v_updated + 1;
            END IF;
        EXCEPTION WHEN OTHERS THEN
            INSERT INTO vendor_part_sync_items (sync_id, parts_id, partnumber, result, message)
            VALUES (p_sync_id, v_parts_id, COALESCE(NULLIF(v_item->>'partnumber', ''), v_item->>'model'), 'error', SQLERRM);
            v_error := v_error + 1;
        END;
    END LOOP;

    UPDATE vendor_part_syncs
       SET parts_done      = parts_done + v_updated + v_unchanged + v_unknown + v_error,
           parts_updated   = parts_updated + v_updated,
           parts_unchanged = parts_unchanged + v_unchanged,
           parts_unknown   = parts_unknown + v_unknown,
           parts_error     = parts_error + v_error,
           heartbeat_at    = now()
     WHERE id = p_sync_id;

    RETURN json_build_object('updated', v_updated, 'unchanged', v_unchanged, 'unknown', v_unknown, 'error', v_error);
END;
$function$;

-- Beim Lieferanten fehlende Artikel am Ende eines vollständigen Laufs
-- (2026-12-16): Wurde ein Artikel in diesem Lauf nicht gefunden und in dem
-- Lauf davor, der ihn geprüft hat, ebenfalls nicht, gilt er in allen Kanälen
-- als nicht verfügbar. Findet ihn ein späterer Lauf wieder, setzt
-- vendor_part_sync_apply() ihn zurück. Ein einzelner Fehlschlag ändert nichts:
-- er kann an der Suche des Lieferanten liegen. Aus demselben Grund geschieht
-- nichts, wenn mehr als p_max_percent der geprüften Artikel fehlen.
-- Nicht im Probelauf und nicht bei begrenzter Artikelzahl.
--
-- Rückgabe: missing (in diesem Lauf nicht gefunden), disabled (neu nicht
-- verfügbar), blocked (zu viele fehlen, nichts geändert)
CREATE OR REPLACE FUNCTION vendor_part_sync_missing(p_sync_id integer, p_max_percent numeric DEFAULT 10)
    RETURNS json
    LANGUAGE plpgsql
AS $function$
DECLARE
    c_text     CONSTANT text := 'Beim Lieferanten nicht gefunden';   -- wie vendor_part_sync_apply()
    v_sync     vendor_part_syncs%ROWTYPE;
    v_missing  integer;
    v_disabled integer := 0;
BEGIN
    SELECT * INTO v_sync FROM vendor_part_syncs WHERE id = p_sync_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Artikelabgleich % gibt es nicht', p_sync_id;
    END IF;

    SELECT count(DISTINCT parts_id) INTO v_missing
      FROM vendor_part_sync_items
     WHERE sync_id = p_sync_id AND message LIKE c_text || '%';

    IF v_sync.dry_run OR COALESCE(v_sync.part_limit, 0) > 0 OR v_missing = 0
       OR to_regclass('parts_channel_shop') IS NULL THEN
        RETURN json_build_object('missing', v_missing, 'disabled', 0, 'blocked', false);
    END IF;
    IF v_missing * 100 > v_sync.parts_done * p_max_percent THEN
        RETURN json_build_object('missing', v_missing, 'disabled', 0, 'blocked', true);
    END IF;

    WITH fehlt AS (
        SELECT DISTINCT parts_id
          FROM vendor_part_sync_items
         WHERE sync_id = p_sync_id AND message LIKE c_text || '%' AND parts_id IS NOT NULL
    ), vorher AS (
        -- letztes Ergebnis des Artikels vor diesem Lauf
        SELECT DISTINCT ON (i.parts_id) i.parts_id, i.message
          FROM fehlt f
          JOIN vendor_part_sync_items i ON i.parts_id = f.parts_id AND i.sync_id < p_sync_id
          JOIN vendor_part_syncs s ON s.id = i.sync_id AND s.vendor_id = v_sync.vendor_id AND NOT s.dry_run
         ORDER BY i.parts_id, i.id DESC
    ), gesperrt AS (
        UPDATE parts_channel_shop pc
           SET unavailable = true, mtime = now()
          FROM vorher v
         WHERE v.message LIKE c_text || '%'
           AND pc.parts_id = v.parts_id
           AND NOT COALESCE(pc.unavailable, false)
        RETURNING pc.parts_id
    ), vermerkt AS (
        UPDATE vendor_part_sync_items i
           SET result  = 'updated',
               changes = jsonb_build_object('available', jsonb_build_object('old', true, 'new', false)),
               message = c_text || ' (zweiter Lauf in Folge)'
         WHERE i.sync_id = p_sync_id
           AND i.parts_id IN (SELECT parts_id FROM gesperrt)
        RETURNING i.parts_id
    )
    SELECT count(DISTINCT parts_id) INTO v_disabled FROM vermerkt;

    UPDATE vendor_part_syncs
       SET parts_updated = parts_updated + v_disabled, parts_unchanged = parts_unchanged - v_disabled
     WHERE id = p_sync_id;

    RETURN json_build_object('missing', v_missing, 'disabled', v_disabled, 'blocked', false);
END;
$function$;

-- eBay-Bestellimport: Idempotenz, Audit und Kaeufer->Kunde-Verknuepfung.
-- UNIQUE(ebay_order_id) ist die zentrale Sperre gegen doppelte Rechnungen.
-- buyer_username dient als schnellster Dubletten-Treffer fuer wiederkehrende Kaeufer.
CREATE TABLE IF NOT EXISTS ebay_orders (
    id              SERIAL PRIMARY KEY,
    ebay_order_id   TEXT NOT NULL UNIQUE,                       -- eBay orderId (Idempotenz-Schluessel)
    ar_id           INTEGER REFERENCES ar(id) ON DELETE SET NULL,  -- erzeugte Ausgangsrechnung
    customer_id     INTEGER REFERENCES customer(id) ON DELETE SET NULL,  -- zugeordneter Kunde
    buyer_username  TEXT,                                       -- eBay-Kaeufername (stabilster Dubletten-Schluessel)
    order_status    VARCHAR(30),                                -- eBay orderFulfillmentStatus
    total           NUMERIC(15,2) DEFAULT 0,                    -- Bruttogesamtbetrag der Bestellung
    posting_reason  VARCHAR(40),                                -- Ergebnis von postArInvoiceToLedger (posted/AMOUNT_MISMATCH/...)
    raw             JSONB,                                      -- Rohbestellung von eBay (Audit/Reklamation)
    itime           TIMESTAMP DEFAULT NOW(),
    mtime           TIMESTAMP DEFAULT NOW(),
    -- Verkäufe mit Prüfung (dev/shop-ebay.md): erst Käufer klären, dann Rechnung
    state           VARCHAR(20) DEFAULT 'invoiced',             -- invoiced, review, waiting_payment, cancelled, history, error
    match           JSONB,                                      -- Kundenabgleich: Stufe, Vorschlag, Kandidaten mit Gründen
    payment_status  VARCHAR(30),                                -- eBay orderPaymentStatus (PAID, PENDING, FULLY_REFUNDED …)
    cancel_state    VARCHAR(30),                                -- eBay cancelStatus.cancelState (NONE_REQUESTED, CANCELED …)
    ordered_at      TIMESTAMP,                                  -- creationDate der Bestellung bei eBay
    modified_at     TIMESTAMP,                                  -- lastModifiedDate bei eBay
    error           TEXT,                                       -- letzter Fehler beim Abrechnen
    decided_by      TEXT,                                       -- wer den Käufer geklärt hat (Login, auto)
    decided_at      TIMESTAMP,
    tracking_number TEXT,                                       -- Sendungsnummer, an eBay gemeldet
    carrier         TEXT,                                       -- Versanddienst für eBay (DHL, DPD, HERMES …)
    shipped_at      TIMESTAMP,                                  -- an eBay als versendet gemeldet
    ship_error      TEXT                                        -- letzte Ablehnung der Versandmeldung
);

CREATE INDEX IF NOT EXISTS idx_ebay_orders_buyer ON ebay_orders(buyer_username);
CREATE INDEX IF NOT EXISTS idx_ebay_orders_customer ON ebay_orders(customer_id);

COMMENT ON TABLE ebay_orders IS 'Importierte eBay-Bestellungen; UNIQUE(ebay_order_id) verhindert doppelte Rechnungen, buyer_username verknuepft wiederkehrende Kaeufer mit dem Kunden.';

-- eBay-Artikelbilder (Outbound-Listing). Dateien liegen unter data/<db>/parts/<parts_id>/;
-- oeffentlich ausgeliefert ueber webhook/part-image.php, damit eBay sie laden kann.
CREATE TABLE IF NOT EXISTS ebay_part_images (
    id          SERIAL PRIMARY KEY,
    parts_id    INTEGER NOT NULL,                           -- Artikel (parts.id; kein FK, parts ist kivitendo-Kerntabelle)
    filename    TEXT NOT NULL,                              -- Dateiname im Artikelordner
    sort        INTEGER DEFAULT 0,                          -- Reihenfolge (0 = Hauptbild)
    itime       TIMESTAMP DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_ebay_part_images_part ON ebay_part_images(parts_id);

COMMENT ON TABLE ebay_part_images IS 'Artikelbilder fuer eBay-Listings; Dateien unter data/<db>/parts/<parts_id>/, oeffentlich via webhook/part-image.php.';

-- eBay-Listing-Status je Artikel. Checkbox "eBay-Artikel" = status='active'.
CREATE TABLE IF NOT EXISTS ebay_listings (
    id          SERIAL PRIMARY KEY,
    parts_id    INTEGER NOT NULL UNIQUE,                    -- Artikel (parts.id)
    sku         TEXT,                                       -- = parts.partnumber (Bruecke zum Inbound-Abgleich)
    offer_id    TEXT,                                       -- eBay offerId
    listing_id  TEXT,                                       -- eBay listingId (nach publish)
    status      VARCHAR(20) DEFAULT 'active'
                CHECK (status IN ('active', 'ended', 'error')),
    message     TEXT,                                       -- letzte eBay-Meldung (z. B. Validierungsfehler)
    itime       TIMESTAMP DEFAULT NOW(),
    mtime       TIMESTAMP DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_ebay_listings_status ON ebay_listings(status);

COMMENT ON TABLE ebay_listings IS 'eBay-Outbound-Listing je Artikel; status=active bedeutet bei eBay veroeffentlicht, ended=zurueckgezogen, error=Publish-Fehler (siehe message).';

-- ═══════════════════════════════════════════════════════════════════════════
-- LAGER — Inventur-Sitzungen
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Die Zaehlergebnisse selbst liegen in der kivitendo-Tabelle `stocktakings`
-- (dort ist inventory_id NULL, solange die Differenz noch nicht gebucht ist).
-- Diese Tabelle klammert eine Zaehlung nur organisatorisch: Name, Lager,
-- Stichtag, Status. Verknuepft wird ueber (warehouse_id, cutoff_date) — dadurch
-- bleibt `stocktakings` unveraendert kivitendo-kompatibel.
CREATE TABLE IF NOT EXISTS stocktaking_sessions (
    id              SERIAL PRIMARY KEY,
    name            TEXT NOT NULL,                              -- z. B. "Jahresinventur 2026"
    warehouse_id    INTEGER NOT NULL REFERENCES warehouse(id),  -- gezaehltes Lager
    cutoff_date     DATE NOT NULL,                              -- Stichtag (= stocktakings.cutoff_date)
    status          VARCHAR(20) NOT NULL DEFAULT 'open'
                    CHECK (status IN ('open', 'posted', 'cancelled')),
    employee_id     INTEGER,                                    -- wer die Zaehlung angelegt hat
    posted_at       TIMESTAMP,                                  -- wann die Differenzen gebucht wurden
    itime           TIMESTAMP DEFAULT NOW(),
    mtime           TIMESTAMP DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_stocktaking_sessions_key
    ON stocktaking_sessions(warehouse_id, cutoff_date);

COMMENT ON TABLE stocktaking_sessions IS 'Klammer um eine Inventur; die Zaehlzeilen stehen in der kivitendo-Tabelle stocktakings und werden ueber (warehouse_id, cutoff_date) zugeordnet.';

-- ═══════════════════════════════════════════════════════════════════════════
-- UMSATZSTEUER-VORANMELDUNG (UStVA)
-- ═══════════════════════════════════════════════════════════════════════════

-- Kennzahlen des amtlichen UStVA-Formulars.
-- Steht bewusst in der Datenbank statt im Code: das Formular aendert sich
-- gelegentlich und laesst sich so ohne Deployment nachziehen.
--   section : umsatz | umsatz_frei | erwerb | reverse | steuer | vorsteuer | ergebnis
--   kind    : base = Bemessungsgrundlage (volle Euro), tax = Steuerbetrag (mit Cent)
--   rate    : Steuersatz zur Berechnung der Steuer aus der Bemessungsgrundlage
--             (NULL, wenn die Steuer separat als eigene Kennzahl gemeldet wird)
CREATE TABLE IF NOT EXISTS ustva_kennzahlen (
    kz          INTEGER PRIMARY KEY,
    label       TEXT NOT NULL,
    section     VARCHAR(20) NOT NULL,
    kind        VARCHAR(10) NOT NULL CHECK (kind IN ('base', 'tax')),
    rate        NUMERIC(15,5),
    sortkey     INTEGER NOT NULL DEFAULT 0
);

COMMENT ON TABLE ustva_kennzahlen IS 'Kennzahlen des amtlichen UStVA-Formulars inkl. Abschnitt, Art (Bemessungsgrundlage/Steuer) und Steuersatz.';

-- Zuordnung Buchung -> UStVA-Kennzahl.
-- Eine Buchungszeile wird ueber Steuerschluessel + Steuersatz zugeordnet; ein
-- Eintrag mit gesetzter chart_id gewinnt gegenueber dem allgemeinen Eintrag
-- (noetig z. B. bei § 13b, wo Vorsteuer und Umsatzsteuer denselben
-- Steuerschluessel tragen und nur das Konto sie unterscheidet).
--   role      : base = Bemessungsgrundlage (AR_amount/AP_amount), tax = Steuerkonto (AR_tax/AP_tax)
--   direction : revenue = Ausgangsseite, expense = Eingangsseite
CREATE TABLE IF NOT EXISTS ustva_mapping (
    id          SERIAL PRIMARY KEY,
    taxkey      INTEGER,                                    -- NULL = beliebig (nur mit chart_id sinnvoll)
    rate        NUMERIC(15,5),                              -- NULL = beliebiger Steuersatz
    chart_id    INTEGER,                                    -- NULL = alle Konten; sonst Vorrang fuer dieses Konto
    role        VARCHAR(10) NOT NULL CHECK (role IN ('base', 'tax')),
    direction   VARCHAR(10) NOT NULL CHECK (direction IN ('revenue', 'expense')),
    kz          INTEGER NOT NULL,
    description TEXT,
    itime       TIMESTAMP DEFAULT NOW(),
    mtime       TIMESTAMP DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_ustva_mapping_lookup ON ustva_mapping(role, direction, taxkey);

COMMENT ON TABLE ustva_mapping IS 'Zuordnung von Steuerschluessel/Steuersatz (optional Konto) zu einer UStVA-Kennzahl; in der Oberflaeche editierbar.';

-- Abgegebene Voranmeldungen. Der Kennzahlen-Stand wird beim Abgeben als
-- Momentaufnahme gesichert, damit spaetere Buchungen die abgegebenen Zahlen
-- nicht rueckwirkend veraendern (und eine Berichtigung erkennbar wird).
CREATE TABLE IF NOT EXISTS ustva_filings (
    id              SERIAL PRIMARY KEY,
    period_start    DATE NOT NULL,
    period_end      DATE NOT NULL,
    period_type     VARCHAR(10) NOT NULL CHECK (period_type IN ('month', 'quarter', 'year')),
    method          VARCHAR(10) NOT NULL,                   -- accrual (Soll) | cash (Ist)
    payload         JSONB,                                  -- Momentaufnahme aller Kennzahlen
    vat_payable     NUMERIC(15,2),                          -- Kennzahl 83 zum Zeitpunkt der Abgabe
    filed_at        TIMESTAMP,
    filed_by        INTEGER,                                -- employee.id
    note            TEXT,
    itime           TIMESTAMP DEFAULT NOW(),
    mtime           TIMESTAMP DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_ustva_filings_period
    ON ustva_filings(period_start, period_end);

COMMENT ON TABLE ustva_filings IS 'Als abgegeben markierte Voranmeldungen inkl. Momentaufnahme der Kennzahlen zum Abgabezeitpunkt.';

-- ── Stammdaten: Kennzahlen des amtlichen Formulars ─────────────────────────
INSERT INTO ustva_kennzahlen (kz, label, section, kind, rate, sortkey) VALUES
    -- Kennzahl 0 ist keine Formularzeile, sondern die bewusste Entscheidung
    -- "gehoert nicht in die Voranmeldung" — etwa durchlaufende Posten nach
    -- § 10 Abs. 1 Satz 6 UStG. Ohne diese Moeglichkeit muessten solche Konten
    -- dauerhaft als "nicht zugeordnet" gemeldet bleiben.
    ( 0, 'Nicht melden (durchlaufender Posten / nicht steuerbar)',         'ignoriert',   'base', NULL, 900),
    (81, 'Steuerpflichtige Umsätze zum Steuersatz von 19 %',                     'umsatz',      'base', 0.19, 10),
    (86, 'Steuerpflichtige Umsätze zum Steuersatz von 7 %',                      'umsatz',      'base', 0.07, 20),
    (35, 'Umsätze zu anderen Steuersätzen',                                      'umsatz',      'base', NULL, 30),
    (36, 'Steuer auf Umsätze zu anderen Steuersätzen',                           'umsatz',      'tax',  NULL, 31),
    (77, 'Umsätze land- und forstwirtschaftlicher Betriebe (§ 24 UStG)',         'umsatz',      'base', NULL, 40),
    (41, 'Innergemeinschaftliche Lieferungen an Abnehmer mit USt-IdNr.',         'umsatz_frei', 'base', 0,    50),
    (44, 'Weitere steuerfreie Umsätze mit Vorsteuerabzug',                       'umsatz_frei', 'base', 0,    60),
    (48, 'Umsätze nach § 4 Nr. 8 ff. UStG (ohne Vorsteuerabzug)',                'umsatz_frei', 'base', 0,    70),
    (21, 'Nicht steuerbare sonstige Leistungen (§ 18b Satz 1 Nr. 2 UStG)',       'umsatz_frei', 'base', 0,    80),
    (60, 'Steuerpflichtige Umsätze, für die der Leistungsempfänger die Steuer nach § 13b UStG schuldet', 'umsatz_frei', 'base', 0, 85),
    (45, 'Übrige nicht steuerbare Umsätze (Leistungsort nicht im Inland)',       'umsatz_frei', 'base', 0,    90),
    (89, 'Innergemeinschaftliche Erwerbe zum Steuersatz von 19 %',               'erwerb',      'base', 0.19, 100),
    (93, 'Innergemeinschaftliche Erwerbe zum Steuersatz von 7 %',                'erwerb',      'base', 0.07, 110),
    (95, 'Innergemeinschaftliche Erwerbe zu anderen Steuersätzen',               'erwerb',      'base', NULL, 120),
    (98, 'Steuer auf innergemeinschaftliche Erwerbe zu anderen Steuersätzen',    'erwerb',      'tax',  NULL, 121),
    (91, 'Steuerfreie innergemeinschaftliche Erwerbe',                           'erwerb',      'base', 0,    130),
    (46, 'Leistungen eines im Ausland ansässigen Unternehmers (§ 13b UStG)',     'reverse',     'base', NULL, 140),
    (47, 'Steuer auf Leistungen nach § 13b UStG',                                'reverse',     'tax',  NULL, 141),
    (69, 'Steuerbeträge, die vom letzten Abnehmer geschuldet werden',            'steuer',      'tax',  NULL, 150),
    (66, 'Vorsteuerbeträge aus Rechnungen von anderen Unternehmern',             'vorsteuer',   'tax',  NULL, 200),
    (61, 'Vorsteuerbeträge aus dem innergemeinschaftlichen Erwerb',              'vorsteuer',   'tax',  NULL, 210),
    (62, 'Entstandene Einfuhrumsatzsteuer',                                      'vorsteuer',   'tax',  NULL, 220),
    (67, 'Vorsteuerbeträge aus Leistungen nach § 13b UStG',                      'vorsteuer',   'tax',  NULL, 230),
    (63, 'Vorsteuerbeträge, berechnet nach Durchschnittssätzen',                 'vorsteuer',   'tax',  NULL, 240),
    (64, 'Berichtigung des Vorsteuerabzugs (§ 15a UStG)',                        'vorsteuer',   'tax',  NULL, 250),
    (59, 'Vorsteuerabzug für innergem. Lieferungen neuer Fahrzeuge',             'vorsteuer',   'tax',  NULL, 260),
    (39, 'Anrechnung der Sondervorauszahlung',                                   'ergebnis',    'tax',  NULL, 300),
    (83, 'Verbleibende Umsatzsteuer-Vorauszahlung / verbleibender Überschuss',   'ergebnis',    'tax',  NULL, 310)
ON CONFLICT (kz) DO NOTHING;

-- ── Stammdaten: Standardzuordnung der kivitendo-Steuerschlüssel ────────────
-- Je Kombination aus Rolle, Richtung, Steuerschlüssel und Steuersatz wird nur
-- dann ein Eintrag angelegt, wenn es ihn noch nicht gibt. Dadurch kommen neue
-- Vorgaben bei einem Update dazu, ohne eigene Anpassungen zu überschreiben.
INSERT INTO ustva_mapping (taxkey, rate, role, direction, kz, description)
SELECT seed.* FROM (VALUES
    -- Ausgangsseite: Bemessungsgrundlagen
    ( 1, 0.00000::numeric, 'base', 'revenue', 48, 'USt-frei'),
    ( 2, 0.07000::numeric, 'base', 'revenue', 86, 'Umsatzsteuer 7 %'),
    ( 2, 0.05000::numeric, 'base', 'revenue', 35, 'Umsatzsteuer 5 % (anderer Steuersatz)'),
    ( 3, 0.19000::numeric, 'base', 'revenue', 81, 'Umsatzsteuer 19 %'),
    ( 3, 0.16000::numeric, 'base', 'revenue', 35, 'Umsatzsteuer 16 % (anderer Steuersatz)'),
    ( 5, 0.16000::numeric, 'base', 'revenue', 35, 'Umsatzsteuer 16 % (anderer Steuersatz)'),
    (10, 0.00000::numeric, 'base', 'revenue', 21, 'Im anderen EU-Staat steuerpflichtige Lieferung'),
    (11, 0.00000::numeric, 'base', 'revenue', 41, 'Steuerfreie innergem. Lieferung an Abnehmer mit USt-IdNr.'),
    (12, 0.07000::numeric, 'base', 'revenue', 93, 'Innergemeinschaftlicher Erwerb 7 %'),
    (13, 0.19000::numeric, 'base', 'revenue', 89, 'Innergemeinschaftlicher Erwerb 19 %'),
    -- Ausgangsseite: Steuerkonten. Bei 81/86/89/93 rechnet das Finanzamt die
    -- Steuer selbst aus der Bemessungsgrundlage; die gebuchte Steuer dient hier
    -- als Kontrollwert. Bei "anderen Steuersätzen" wird sie separat gemeldet.
    ( 2, 0.07000::numeric, 'tax',  'revenue', 86, 'Umsatzsteuer 7 % (Kontrollwert)'),
    ( 3, 0.19000::numeric, 'tax',  'revenue', 81, 'Umsatzsteuer 19 % (Kontrollwert)'),
    (12, 0.07000::numeric, 'tax',  'revenue', 93, 'Umsatzsteuer innergem. Erwerb 7 % (Kontrollwert)'),
    (13, 0.19000::numeric, 'tax',  'revenue', 89, 'Umsatzsteuer innergem. Erwerb 19 % (Kontrollwert)'),
    ( 2, 0.05000::numeric, 'tax',  'revenue', 36, 'Steuer 5 %'),
    ( 3, 0.16000::numeric, 'tax',  'revenue', 36, 'Steuer 16 %'),
    ( 5, 0.16000::numeric, 'tax',  'revenue', 36, 'Steuer 16 %'),
    -- Eingangsseite: Vorsteuer
    ( 7, 0.16000::numeric, 'tax',  'expense', 66, 'Vorsteuer 16 %'),
    ( 8, 0.05000::numeric, 'tax',  'expense', 66, 'Vorsteuer 5 %'),
    ( 8, 0.07000::numeric, 'tax',  'expense', 66, 'Vorsteuer 7 %'),
    ( 9, 0.16000::numeric, 'tax',  'expense', 66, 'Vorsteuer 16 %'),
    ( 9, 0.19000::numeric, 'tax',  'expense', 66, 'Vorsteuer 19 %'),
    (18, 0.07000::numeric, 'tax',  'expense', 61, 'Vorsteuer aus innergem. Erwerb 7 %'),
    (19, 0.19000::numeric, 'tax',  'expense', 61, 'Vorsteuer aus innergem. Erwerb 19 %'),
    -- Eingangsseite: § 13b — Bemessungsgrundlage und Vorsteuer
    (94, 0.19000::numeric, 'base', 'expense', 46, 'Leistung nach § 13b UStG 19 %'),
    (94, 0.19000::numeric, 'tax',  'expense', 67, 'Vorsteuer aus Leistungen nach § 13b UStG')
) AS seed(taxkey, rate, role, direction, kz, description)
WHERE NOT EXISTS (
    SELECT 1 FROM ustva_mapping m
    WHERE m.role      = seed.role
      AND m.direction = seed.direction
      AND m.taxkey IS NOT DISTINCT FROM seed.taxkey
      AND m.rate   IS NOT DISTINCT FROM seed.rate
      AND m.chart_id IS NULL
);

-- ============================================================================
-- REVERSE CHARGE (§ 13b UStG) IN DER FAKTURA
-- ============================================================================
-- Umsätze, bei denen der Leistungsempfänger die Umsatzsteuer schuldet (Bau-
-- leistungen, Gebäudereinigung, Schrott, Mobilfunkgeräte …), laufen wie in
-- kivitendo über eine eigene Steuerzone: Buchungsgruppe × Zone → Erlöskonto
-- „Erlöse aus Leistungen, für die der Leistungsempfänger die Umsatzsteuer nach
-- § 13b UStG schuldet" (SKR04 4337, SKR03 8337) → Steuerschlüssel 0 → 0 %.
-- Damit stimmen Positionen, Buchungssätze, Druck, E-Rechnung und UStVA (Kz 60)
-- ohne Sonderfälle im Code.
--
-- Der Schalter feature_reverse_charge (Firmenkonfiguration → Features) legt die
-- Zone beim Einschalten an bzw. aktiviert sie wieder, beim Ausschalten wird
-- sie nur ausgeblendet (obsolete) — bestehende Belege behalten ihre Zone und
-- drucken den Hinweissatz weiterhin.
INSERT INTO defaults_oserp (key, value) VALUES
    ('feature_reverse_charge', '0')
ON CONFLICT (key) DO NOTHING;
INSERT INTO defaults_oserp (key, value) VALUES
    ('reverse_charge_text', 'Leistungen unterliegen gemäß § 13b UStG dem Reverse-Charge-Verfahren (Steuerschuldnerschaft des Leistungsempfängers).')
ON CONFLICT (key) DO NOTHING;

-- Schaltet Reverse Charge firmenweit ein oder aus und hält dabei alle
-- Stammdaten konsistent. Idempotent — darf bei jedem Speichern der
-- Firmenkonfiguration laufen (neue Buchungsgruppen bekommen so ihre Zuordnung).
--
-- Beim Einschalten:
--   1. Erlöskonto nach Kontenrahmen bestimmen (defaults.coa), bei Bedarf anlegen, Verknüpfung
--      AR_amount:IC_sale:IC_income sicherstellen (nötig für Buchungsgruppen,
--      Buchung und die UStVA-Einordnung) und Steuerschlüssel 0 / Kz 60 am Konto
--   2. Steuerzone anlegen oder reaktivieren (Merker reverse_charge_taxzone_id)
--   3. taxzone_charts für jede Buchungsgruppe ohne Eintrag: Erlös = § 13b-Konto,
--      Aufwand wie in der Zone mit dem kleinsten sortkey (Inland)
--   4. UStVA-Zuordnung des Erlöskontos auf Kennzahl 60
-- Beim Ausschalten: Zone obsolete = true, Schalter 0 — sonst bleibt alles.
CREATE OR REPLACE FUNCTION reverse_charge_set(p_enabled boolean)
    RETURNS json
    LANGUAGE plpgsql
AS $BODY$
DECLARE
    v_zone_id   integer;
    v_chart_id  integer;
    v_accno     text;
    v_coa       text;
    v_desc      text := 'Reverse Charge § 13b UStG';
BEGIN
    SELECT NULLIF(btrim(value), '')::integer INTO v_zone_id
      FROM defaults_oserp WHERE key = 'reverse_charge_taxzone_id';
    IF v_zone_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM tax_zones WHERE id = v_zone_id) THEN
        v_zone_id := NULL;
    END IF;
    IF v_zone_id IS NULL THEN
        SELECT id INTO v_zone_id FROM tax_zones WHERE description = v_desc ORDER BY id LIMIT 1;
    END IF;

    IF NOT p_enabled THEN
        IF v_zone_id IS NOT NULL THEN
            UPDATE tax_zones SET obsolete = true WHERE id = v_zone_id;
        END IF;
        INSERT INTO defaults_oserp (key, value) VALUES ('feature_reverse_charge', '0')
        ON CONFLICT (key) DO UPDATE SET value = '0', mtime = now();
        RETURN json_build_object('enabled', false, 'taxzone_id', v_zone_id);
    END IF;

    -- 1. Erlöskonto je Kontenrahmen
    SELECT coa INTO v_coa FROM defaults LIMIT 1;
    v_accno := CASE WHEN v_coa ILIKE '%SKR03%' THEN '8337' ELSE '4337' END;
    SELECT id INTO v_chart_id FROM chart WHERE accno = v_accno LIMIT 1;
    -- Die mitgelieferten SKR03/SKR04-Kontenrahmen enthalten das Konto nicht —
    -- dann hier anlegen (Erlöskonto, steuerfrei, BWA/EÜR wie die übrigen Erlöse).
    IF v_chart_id IS NULL THEN
        INSERT INTO chart (accno, description, charttype, category, link, taxkey_id,
                           pos_bwa, pos_eur, pos_er, datevautomatik)
        VALUES (v_accno, 'Erlöse aus Leistungen nach § 13b UStG', 'A', 'I',
                'AR_amount:IC_sale:IC_income', 0, 1, 1, 1, false)
        RETURNING id INTO v_chart_id;
    END IF;
    UPDATE chart
       SET link = CASE
                    WHEN COALESCE(link, '') = '' THEN 'AR_amount:IC_sale:IC_income'
                    ELSE link || ':AR_amount'
                  END
     WHERE id = v_chart_id
       AND COALESCE(link, '') !~ '(^|:)AR_amount(:|$)';
    IF NOT EXISTS (SELECT 1 FROM taxkeys WHERE chart_id = v_chart_id) THEN
        INSERT INTO taxkeys (chart_id, tax_id, taxkey_id, pos_ustva, startdate)
        VALUES (v_chart_id, 0, 0, 60, '1970-01-01');
    END IF;

    -- 2. Steuerzone
    IF v_zone_id IS NULL THEN
        INSERT INTO tax_zones (description, sortkey, obsolete)
        VALUES (v_desc, (SELECT COALESCE(MAX(sortkey), 0) + 1 FROM tax_zones), false)
        RETURNING id INTO v_zone_id;
    ELSE
        UPDATE tax_zones SET obsolete = false WHERE id = v_zone_id;
    END IF;

    -- 3. Kontenzuordnung je Buchungsgruppe. Vorlage ist die Zone mit dem
    --    kleinsten sortkey (Inland): steuerpflichtige Gruppen wechseln auf das
    --    § 13b-Erlöskonto, ohnehin steuerfreie (Auslagen, durchlaufende Posten,
    --    Gebühren) behalten ihr Erlöskonto — das sind keine § 13b-Leistungen.
    INSERT INTO taxzone_charts (taxzone_id, buchungsgruppen_id, income_accno_id, expense_accno_id)
    SELECT v_zone_id, bg.id,
           CASE WHEN COALESCE(src.rate, 0) > 0 THEN v_chart_id ELSE src.income_accno_id END,
           src.expense_accno_id
      FROM buchungsgruppen bg
      JOIN LATERAL (
            SELECT tc.income_accno_id, tc.expense_accno_id,
                   (SELECT t.rate
                      FROM taxkeys k
                      JOIN tax t ON t.id = k.tax_id
                     WHERE k.chart_id = tc.income_accno_id
                       AND k.startdate <= CURRENT_DATE
                     ORDER BY k.startdate DESC
                     LIMIT 1) AS rate
              FROM taxzone_charts tc
              JOIN tax_zones z ON z.id = tc.taxzone_id
             WHERE tc.buchungsgruppen_id = bg.id
               AND tc.taxzone_id <> v_zone_id
             ORDER BY z.sortkey, z.id
             LIMIT 1
           ) src ON true
     WHERE NOT EXISTS (
            SELECT 1 FROM taxzone_charts x
             WHERE x.taxzone_id = v_zone_id AND x.buchungsgruppen_id = bg.id);

    -- 4. UStVA: Bemessungsgrundlage auf dem § 13b-Erlöskonto → Kennzahl 60
    INSERT INTO ustva_mapping (taxkey, rate, chart_id, role, direction, kz, description)
    SELECT NULL, NULL, v_chart_id, 'base', 'revenue', 60, 'Reverse Charge § 13b UStG (Ausgangsseite)'
     WHERE NOT EXISTS (
            SELECT 1 FROM ustva_mapping m
             WHERE m.role = 'base' AND m.direction = 'revenue' AND m.chart_id = v_chart_id);

    INSERT INTO defaults_oserp (key, value) VALUES ('feature_reverse_charge', '1')
    ON CONFLICT (key) DO UPDATE SET value = '1', mtime = now();
    INSERT INTO defaults_oserp (key, value) VALUES ('reverse_charge_taxzone_id', v_zone_id::text)
    ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, mtime = now();

    RETURN json_build_object('enabled', true, 'taxzone_id', v_zone_id,
                             'description', v_desc, 'income_accno', v_accno);
END;
$BODY$;

COMMENT ON FUNCTION reverse_charge_set(boolean) IS 'Reverse Charge (§ 13b UStG) ein-/ausschalten: Steuerzone, Kontenzuordnung, UStVA-Kennzahl 60 — idempotent.';

-- ============================================================================
-- MITARBEITER-CHAT (interner Chat zwischen Benutzern, Echtzeit via SSE)
-- ============================================================================

CREATE TABLE IF NOT EXISTS chat_conversations (
    id INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    title TEXT,
    is_group BOOLEAN NOT NULL DEFAULT FALSE,
    created_by INTEGER,
    itime TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    mtime TIMESTAMPTZ
);

COMMENT ON TABLE chat_conversations IS 'Chat-Unterhaltung zwischen Mitarbeitern (1:1 oder Gruppe)';
COMMENT ON COLUMN chat_conversations.title IS 'Nur fuer Gruppen-Chats; 1:1-Chats zeigen den Namen des Gegenuebers';
COMMENT ON COLUMN chat_conversations.is_group IS 'FALSE = genau zwei Teilnehmer (1:1), TRUE = Gruppe';
COMMENT ON COLUMN chat_conversations.created_by IS 'employee.id des Erstellers';

CREATE TABLE IF NOT EXISTS chat_participants (
    id INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    conversation_id INTEGER NOT NULL,
    employee_id INTEGER NOT NULL,
    last_read_id INTEGER NOT NULL DEFAULT 0,
    muted BOOLEAN NOT NULL DEFAULT FALSE,
    itime TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chat_participants_unique UNIQUE (conversation_id, employee_id)
);

COMMENT ON TABLE chat_participants IS 'Teilnehmer einer Chat-Unterhaltung inkl. Lesestand';
COMMENT ON COLUMN chat_participants.last_read_id IS 'Hoechste gelesene chat_messages.id — daraus ergibt sich die Ungelesen-Zahl';
COMMENT ON COLUMN chat_participants.muted IS 'Keine Popup-Benachrichtigung fuer diese Unterhaltung';

CREATE TABLE IF NOT EXISTS chat_messages (
    id INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    conversation_id INTEGER NOT NULL,
    employee_id INTEGER NOT NULL,
    message TEXT NOT NULL,
    itime TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted BOOLEAN NOT NULL DEFAULT FALSE
);

COMMENT ON TABLE chat_messages IS 'Einzelne Chat-Nachricht innerhalb einer Unterhaltung';
COMMENT ON COLUMN chat_messages.employee_id IS 'Absender (employee.id)';
COMMENT ON COLUMN chat_messages.deleted IS 'Soft-Delete — geloeschte Nachrichten bleiben fuer die Historie erhalten';

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_indexes WHERE indexname = 'idx_chat_messages_conversation') THEN
        CREATE INDEX idx_chat_messages_conversation ON chat_messages(conversation_id, id DESC);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_indexes WHERE indexname = 'idx_chat_participants_employee') THEN
        CREATE INDEX idx_chat_participants_employee ON chat_participants(employee_id);
    END IF;
END $$;

-- Trigger: pg_notify bei neuer Nachricht (SSE -> Einblendung beim Empfaenger).
-- Die Empfaengerliste steckt im Payload, damit der Client ohne Rueckfrage
-- entscheiden kann, ob ihn die Nachricht betrifft; der Nachrichtentext ist
-- ebenfalls dabei, damit die Einblendung ihn ohne zweiten Call zeigen kann.
CREATE OR REPLACE FUNCTION notify_chat_message() RETURNS trigger AS $$
DECLARE
    v_sender     TEXT;
    v_recipients INTEGER[];
BEGIN
    -- Fallback auf den Login: nicht jeder Mitarbeiterdatensatz hat einen Namen
    SELECT COALESCE(NULLIF(TRIM(e.name), ''), e.login) INTO v_sender
      FROM employee e WHERE e.id = NEW.employee_id;
    SELECT array_agg(p.employee_id) INTO v_recipients
      FROM chat_participants p WHERE p.conversation_id = NEW.conversation_id;

    PERFORM pg_notify('chat_message', json_build_object(
        'action',          'new',
        'id',              NEW.id,
        'conversation_id', NEW.conversation_id,
        'employee_id',     NEW.employee_id,
        'sender_name',     COALESCE(v_sender, ''),
        -- pg_notify ist auf 8000 Byte begrenzt; laengere Texte holt der Client nach
        'message',         left(NEW.message, 2000),
        'truncated',       length(NEW.message) > 2000,
        'itime',           NEW.itime,
        'recipients',      COALESCE(v_recipients, ARRAY[]::INTEGER[])
    )::TEXT);
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'chat_messages_notify') THEN
        CREATE TRIGGER chat_messages_notify
            AFTER INSERT ON chat_messages
            FOR EACH ROW
            EXECUTE FUNCTION notify_chat_message();
    END IF;
END $$;

-- Trigger: Lesebestaetigung. Setzt ein Teilnehmer seinen Lesestand hoch, erfaehrt
-- der Absender das live (Haken-Anzeige) — ohne zusaetzlichen Ajax-Call.
CREATE OR REPLACE FUNCTION notify_chat_read() RETURNS trigger AS $$
BEGIN
    IF NEW.last_read_id IS DISTINCT FROM OLD.last_read_id THEN
        PERFORM pg_notify('chat_message', json_build_object(
            'action',          'read',
            'conversation_id', NEW.conversation_id,
            'employee_id',     NEW.employee_id,
            'last_read_id',    NEW.last_read_id
        )::TEXT);
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'chat_participants_read_notify') THEN
        CREATE TRIGGER chat_participants_read_notify
            AFTER UPDATE ON chat_participants
            FOR EACH ROW
            EXECUTE FUNCTION notify_chat_read();
    END IF;
END $$;

-- -----------------------------------------------------------------------------
-- WIEDERKEHRENDE RECHNUNGEN (Abos, Mieten, Wartungsverträge)
--
-- Die kivitendo-Tabellen bleiben unverändert und bedeuten dasselbe wie dort:
-- periodic_invoices_configs (eine Zeile je Auftrag: Rhythmus, Laufzeit,
-- Versand) und periodic_invoices (eine Zeile je erzeugter Rechnung mit dem
-- Periodenbeginn als Merkposten, was schon abgerechnet ist). Was OS-ERP darüber
-- hinaus kann — freie Intervalle, Kalender-Ausrichtung, anteilige Perioden,
-- nachschüssige Abrechnung, Preisanpassung, Kündigungsfristen, Mahnsperre —
-- liegt in den _ext-Tabellen daneben. kivitendo-Spalten werden dabei so
-- gefüllt, dass kivitendo die Konfiguration weiterhin versteht.
-- -----------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS periodic_invoices_configs_ext (
    id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    config_id integer NOT NULL REFERENCES periodic_invoices_configs(id) ON DELETE CASCADE,
    interval_unit text NOT NULL DEFAULT 'month',
    interval_count integer NOT NULL DEFAULT 1,
    align_to_calendar boolean NOT NULL DEFAULT false,
    prorate_partial boolean NOT NULL DEFAULT true,
    billing_timing text NOT NULL DEFAULT 'advance',
    billing_offset_days integer NOT NULL DEFAULT 0,
    price_mode text NOT NULL DEFAULT 'fixed',
    price_increase_percent numeric(6,3),
    price_increase_month integer,
    hold_on_overdue_days integer,
    notice_period_months integer,
    min_term_months integer,
    paused_until date,
    post_to_ledger boolean NOT NULL DEFAULT true,
    notes text,
    send_whatsapp boolean NOT NULL DEFAULT false,
    whatsapp_phone text,
    whatsapp_template_id integer,
    created_by integer,
    itime timestamp without time zone DEFAULT now(),
    mtime timestamp without time zone,
    CONSTRAINT periodic_invoices_configs_ext_config_id_unique UNIQUE (config_id)
);

COMMENT ON TABLE periodic_invoices_configs_ext IS 'Zusatzfelder je wiederkehrender Abrechnung (periodic_invoices_configs)';
COMMENT ON COLUMN periodic_invoices_configs_ext.config_id IS 'Referenz auf periodic_invoices_configs.id';
COMMENT ON COLUMN periodic_invoices_configs_ext.interval_unit IS 'Einheit des Abrechnungsintervalls: day, week, month, year oder once';
COMMENT ON COLUMN periodic_invoices_configs_ext.interval_count IS 'Anzahl Einheiten je Intervall (alle 2 Wochen = week/2)';
COMMENT ON COLUMN periodic_invoices_configs_ext.align_to_calendar IS 'Perioden an Kalendergrenzen ausrichten (Monatserster, Montag, 1. Januar)';
COMMENT ON COLUMN periodic_invoices_configs_ext.prorate_partial IS 'Angebrochene erste/letzte Periode anteilig nach Tagen berechnen';
COMMENT ON COLUMN periodic_invoices_configs_ext.billing_timing IS 'advance = vorschüssig (Rechnung zu Periodenbeginn), arrears = nachschüssig (zum Periodenende)';
COMMENT ON COLUMN periodic_invoices_configs_ext.billing_offset_days IS 'Rechnungsdatum relativ zum Periodenbeginn bzw. -ende in Tagen (negativ = früher)';
COMMENT ON COLUMN periodic_invoices_configs_ext.price_mode IS 'fixed = Preise aus dem Auftrag, current = aktuelle Listen-/Preisgruppenpreise bei Erzeugung';
COMMENT ON COLUMN periodic_invoices_configs_ext.price_increase_percent IS 'Jährliche Preisanpassung in Prozent (Indexierung), NULL = keine';
COMMENT ON COLUMN periodic_invoices_configs_ext.price_increase_month IS 'Monat (1-12), ab dem die jährliche Preisanpassung greift';
COMMENT ON COLUMN periodic_invoices_configs_ext.hold_on_overdue_days IS 'Erzeugung anhalten, wenn der Kunde Rechnungen hat, die länger als n Tage überfällig sind; NULL = aus';
COMMENT ON COLUMN periodic_invoices_configs_ext.notice_period_months IS 'Kündigungsfrist in Monaten vor Laufzeitende';
COMMENT ON COLUMN periodic_invoices_configs_ext.min_term_months IS 'Mindestlaufzeit in Monaten ab Startdatum';
COMMENT ON COLUMN periodic_invoices_configs_ext.paused_until IS 'Pausiert bis zu diesem Datum; danach wird die Abrechnung automatisch wieder aktiv';
COMMENT ON COLUMN periodic_invoices_configs_ext.post_to_ledger IS 'Erzeugte Rechnung sofort ins Hauptbuch buchen (acc_trans)';
COMMENT ON COLUMN periodic_invoices_configs_ext.notes IS 'Interne Bemerkung zur Abrechnung (Vertragsnummer, Absprachen)';
COMMENT ON COLUMN periodic_invoices_configs_ext.send_whatsapp IS 'Rechnung automatisch per WhatsApp (Dokument-Template) senden';
COMMENT ON COLUMN periodic_invoices_configs_ext.whatsapp_phone IS 'Empfängernummer; NULL = Mobilnummer des Kunden';
COMMENT ON COLUMN periodic_invoices_configs_ext.whatsapp_template_id IS 'WhatsApp-Dokument-Template (whatsapp_templates.id); NULL = Vorgabe whatsapp_tpl_faktura';
COMMENT ON COLUMN periodic_invoices_configs_ext.created_by IS 'Mitarbeiter, der die Abrechnung eingerichtet hat';

-- Je erzeugter Rechnung: abgerechnete Periode, Faktoren und Zustellung.
CREATE TABLE IF NOT EXISTS periodic_invoices_ext (
    id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    periodic_invoice_id integer NOT NULL REFERENCES periodic_invoices(id) ON DELETE CASCADE,
    period_end_date date,
    billing_date date,
    factor numeric(12,6) NOT NULL DEFAULT 1,
    posted boolean NOT NULL DEFAULT false,
    post_error text,
    email_to text,
    email_sent_at timestamp without time zone,
    email_error text,
    printed_at timestamp without time zone,
    print_error text,
    whatsapp_to text,
    whatsapp_sent_at timestamp without time zone,
    whatsapp_error text,
    created_by integer,
    source text NOT NULL DEFAULT 'manual',
    itime timestamp without time zone DEFAULT now(),
    mtime timestamp without time zone,
    CONSTRAINT periodic_invoices_ext_periodic_invoice_id_unique UNIQUE (periodic_invoice_id)
);

COMMENT ON TABLE periodic_invoices_ext IS 'Zusatzfelder je erzeugter wiederkehrender Rechnung (periodic_invoices)';
COMMENT ON COLUMN periodic_invoices_ext.periodic_invoice_id IS 'Referenz auf periodic_invoices.id';
COMMENT ON COLUMN periodic_invoices_ext.period_end_date IS 'Ende der abgerechneten Periode';
COMMENT ON COLUMN periodic_invoices_ext.billing_date IS 'Planmäßiges Rechnungsdatum laut Rhythmus';
COMMENT ON COLUMN periodic_invoices_ext.factor IS 'Preisfaktor der Periode (anteilige Tage × Auftragswert-Umrechnung × Preisanpassung)';
COMMENT ON COLUMN periodic_invoices_ext.posted IS 'Rechnung wurde ins Hauptbuch gebucht';
COMMENT ON COLUMN periodic_invoices_ext.post_error IS 'Grund, warum die Buchung nicht möglich war';
COMMENT ON COLUMN periodic_invoices_ext.email_to IS 'Empfänger des E-Mail-Versands';
COMMENT ON COLUMN periodic_invoices_ext.email_sent_at IS 'Zeitpunkt des E-Mail-Versands';
COMMENT ON COLUMN periodic_invoices_ext.email_error IS 'Letzter Fehler beim E-Mail-Versand';
COMMENT ON COLUMN periodic_invoices_ext.printed_at IS 'Zeitpunkt des automatischen Drucks';
COMMENT ON COLUMN periodic_invoices_ext.print_error IS 'Letzter Fehler beim Druck';
COMMENT ON COLUMN periodic_invoices_ext.created_by IS 'Mitarbeiter, der die Rechnung erzeugt hat (NULL = Zeitsteuerung)';
COMMENT ON COLUMN periodic_invoices_ext.source IS 'manual = aus der Oberfläche, cron = Zeitsteuerung';

-- Bewusst ausgelassene Perioden (z. B. Kulanzmonat). Eine übersprungene
-- Periode gilt als erledigt und wird nicht nachgeholt.
CREATE TABLE IF NOT EXISTS periodic_invoices_skips (
    id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    config_id integer NOT NULL REFERENCES periodic_invoices_configs(id) ON DELETE CASCADE,
    period_start_date date NOT NULL,
    reason text,
    employee_id integer,
    itime timestamp without time zone DEFAULT now(),
    CONSTRAINT periodic_invoices_skips_config_period_unique UNIQUE (config_id, period_start_date)
);

COMMENT ON TABLE periodic_invoices_skips IS 'Bewusst übersprungene Perioden einer wiederkehrenden Abrechnung';
COMMENT ON COLUMN periodic_invoices_skips.config_id IS 'Referenz auf periodic_invoices_configs.id';
COMMENT ON COLUMN periodic_invoices_skips.period_start_date IS 'Beginn der übersprungenen Periode';
COMMENT ON COLUMN periodic_invoices_skips.reason IS 'Grund (frei)';
COMMENT ON COLUMN periodic_invoices_skips.employee_id IS 'Mitarbeiter, der die Periode übersprungen hat';

CREATE INDEX IF NOT EXISTS idx_periodic_invoices_configs_oe_id ON periodic_invoices_configs(oe_id);
CREATE INDEX IF NOT EXISTS idx_periodic_invoices_config_period ON periodic_invoices(config_id, period_start_date);

-- Vorbelegung für E-Mail-Betreff und -Text neuer Abrechnungen. Platzhalter
-- wie in den Positionstexten, zusätzlich alle Spalten der Rechnung
-- (<%invnumber%>, <%amount%>, <%duedate%>).
INSERT INTO defaults_oserp (key, value) VALUES
    ('recurring_email_subject', 'Ihre Rechnung <%invnumber%> für <%period_month%>')
ON CONFLICT (key) DO NOTHING;
INSERT INTO defaults_oserp (key, value) VALUES
    ('recurring_email_body', '<p>Sehr geehrte Damen und Herren,</p><p>anbei erhalten Sie Ihre Rechnung <%invnumber%> für den Zeitraum <%period_start_date%> bis <%period_end_date%>.</p><p>Mit freundlichen Grüßen</p>')
ON CONFLICT (key) DO NOTHING;

-- Perioden eines Abrechnungsrhythmus — rein rechnerisch, ohne Tabellenzugriff.
-- Alle Perioden werden vom Anker aus bestimmt (anchor + i × Intervall), nicht
-- iterativ: sonst wandert ein 31. nach dem Februar dauerhaft auf den 28.
-- Mit Kalender-Ausrichtung ist der Anker die Kalendergrenze vor dem Start, die
-- erste (und bei Enddatum die letzte) Periode ist dann angebrochen und wird
-- auf Wunsch anteilig nach Tagen berechnet (factor < 1).
CREATE OR REPLACE FUNCTION recurring_invoice_periods(
    p_start_date          date,
    p_end_date            date,
    p_interval_unit       text,
    p_interval_count      integer,
    p_align_to_calendar   boolean,
    p_prorate_partial     boolean,
    p_billing_timing      text,
    p_billing_offset_days integer,
    p_until               date,
    p_max                 integer DEFAULT 1000
) RETURNS TABLE(n integer, period_start date, period_end date, billing_date date, factor numeric, is_partial boolean)
-- ROWS: realistische Schätzung (zwei Jahre monatlich ≈ 24). Mit der Vorgabe
-- von 1000 Zeilen je Aufruf schätzt der Planer die Übersicht so teuer, dass
-- er JIT-Kompilierung anwirft — die kostete mehr als die ganze Abfrage.
LANGUAGE plpgsql IMMUTABLE ROWS 40 AS $$
DECLARE
    v_step       interval;
    v_anchor     date;
    v_full_start date;
    v_full_end   date;
    v_i          integer := 0;
BEGIN
    IF p_start_date IS NULL THEN RETURN; END IF;
    p_interval_count      := GREATEST(COALESCE(p_interval_count, 1), 1);
    p_billing_offset_days := COALESCE(p_billing_offset_days, 0);
    p_until               := COALESCE(p_until, DATE '2999-12-31');
    p_max                 := COALESCE(p_max, 1000);

    -- Einmalige Abrechnung: genau eine Periode von Start bis Ende (oder Start)
    IF p_interval_unit = 'once' THEN
        n := 1; period_start := p_start_date; period_end := COALESCE(p_end_date, p_start_date);
        billing_date := (CASE WHEN p_billing_timing = 'arrears' THEN period_end ELSE period_start END) + p_billing_offset_days;
        factor := 1; is_partial := false;
        IF billing_date <= p_until THEN RETURN NEXT; END IF;
        RETURN;
    END IF;

    v_step := CASE p_interval_unit
        WHEN 'day'  THEN make_interval(days  => p_interval_count)
        WHEN 'week' THEN make_interval(weeks => p_interval_count)
        WHEN 'year' THEN make_interval(years => p_interval_count)
        ELSE             make_interval(months => p_interval_count)
    END;

    v_anchor := CASE
        WHEN p_align_to_calendar AND p_interval_unit = 'month' THEN date_trunc('month', p_start_date)::date
        WHEN p_align_to_calendar AND p_interval_unit = 'year'  THEN date_trunc('year',  p_start_date)::date
        WHEN p_align_to_calendar AND p_interval_unit = 'week'  THEN date_trunc('week',  p_start_date)::date
        ELSE p_start_date
    END;

    LOOP
        EXIT WHEN v_i >= p_max;
        v_full_start := (v_anchor + v_step * v_i)::date;
        v_full_end   := (v_anchor + v_step * (v_i + 1))::date - 1;
        EXIT WHEN p_end_date IS NOT NULL AND v_full_start > p_end_date;

        n            := v_i + 1;
        period_start := GREATEST(v_full_start, p_start_date);
        period_end   := LEAST(v_full_end, COALESCE(p_end_date, v_full_end));
        is_partial   := (period_start <> v_full_start) OR (period_end <> v_full_end);
        factor       := CASE WHEN is_partial AND p_prorate_partial
                             THEN ROUND((period_end - period_start + 1)::numeric / (v_full_end - v_full_start + 1), 6)
                             ELSE 1 END;
        billing_date := (CASE WHEN p_billing_timing = 'arrears' THEN period_end ELSE period_start END) + p_billing_offset_days;

        EXIT WHEN billing_date > p_until;
        RETURN NEXT;
        v_i := v_i + 1;
    END LOOP;
END;
$$;

-- Platzhalter in Texten einer wiederkehrenden Rechnung ersetzen.
--
-- Syntax wie kivitendo: <%period_start_date%>, <%current_month_long%>,
-- <%previous_year%>, optional mit strftime-Format <%period_start_date FORMAT=%m/%Y%>.
-- In HTML-Texten (Editor) stehen die Klammern maskiert als &lt;% … %&gt; — auch
-- die werden erkannt. Zusätzlich zu kivitendo: <%period%> (von–bis),
-- <%period_month%> (Monat Jahr) und <%period_days%>.
--
-- p_lang ist der template_code der Belegsprache ('de', 'en', …); er bestimmt
-- Datumsformat und Monatsnamen.
CREATE OR REPLACE FUNCTION recurring_fill_placeholders(
    p_text         text,
    p_period_start date,
    p_period_end   date,
    p_lang         text DEFAULT 'de'
) RETURNS text
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    v_result   text := p_text;
    v_match    text[];
    v_key      text;
    v_fmt      text;
    v_date     date;
    v_value    text;
    v_lang     text := lower(COALESCE(NULLIF(p_lang, ''), 'de'));
    v_datefmt  text;
    v_tok      text;
    v_pattern  text;
    v_months_de text[] := ARRAY['Januar','Februar','März','April','Mai','Juni','Juli','August','September','Oktober','November','Dezember'];
    v_months_en text[] := ARRAY['January','February','March','April','May','June','July','August','September','October','November','December'];
BEGIN
    IF p_text IS NULL OR p_text = '' OR p_period_start IS NULL THEN RETURN p_text; END IF;
    p_period_end := COALESCE(p_period_end, p_period_start);
    v_datefmt := CASE WHEN v_lang LIKE 'en%' THEN 'MM/DD/YYYY' ELSE 'DD.MM.YYYY' END;

    FOR v_match IN
        SELECT m FROM regexp_matches(p_text,
            '((?:<%|&lt;%)\s*([a-z_]+)(?:\s+format\s*=\s*((?:[^%>&]|%[^>&]|&(?!gt;))*))?\s*(?:%>|%&gt;))', 'gi') AS m
    LOOP
        v_key := lower(v_match[2]);
        v_fmt := v_match[3];

        -- Bezugsdatum des Platzhalters
        v_date := CASE
            WHEN v_key IN ('period_end_date') THEN p_period_end
            WHEN v_key LIKE 'previous_quarter%' THEN (p_period_start - INTERVAL '3 months')::date
            WHEN v_key LIKE 'next_quarter%'     THEN (p_period_start + INTERVAL '3 months')::date
            WHEN v_key LIKE 'previous_month%'   THEN (p_period_start - INTERVAL '1 month')::date
            WHEN v_key LIKE 'next_month%'       THEN (p_period_start + INTERVAL '1 month')::date
            WHEN v_key LIKE 'previous_year%'    THEN (p_period_start - INTERVAL '1 year')::date
            WHEN v_key LIKE 'next_year%'        THEN (p_period_start + INTERVAL '1 year')::date
            ELSE p_period_start
        END;

        IF v_key NOT IN ('period_start_date','period_end_date','period','period_month','period_days',
                         'current_month','previous_month','next_month',
                         'current_month_long','previous_month_long','next_month_long',
                         'current_year','previous_year','next_year',
                         'current_quarter','previous_quarter','next_quarter') THEN
            CONTINUE;
        END IF;

        IF v_fmt IS NOT NULL AND v_fmt <> '' THEN
            -- strftime → to_char: Literale in Anführungszeichen, damit to_char sie
            -- nicht als Muster liest ("KW %V" → "KW" IW)
            v_pattern := '';
            FOR v_tok IN SELECT t[1] FROM regexp_matches(v_fmt, '(%.|[^%]+)', 'g') AS t LOOP
                v_pattern := v_pattern || CASE v_tok
                    WHEN '%Y' THEN 'YYYY'  WHEN '%y' THEN 'YY'    WHEN '%C' THEN 'CC'
                    WHEN '%m' THEN 'MM'    WHEN '%d' THEN 'DD'    WHEN '%e' THEN 'FMDD'
                    WHEN '%j' THEN 'DDD'   WHEN '%F' THEN 'YYYY-MM-DD' WHEN '%D' THEN 'MM/DD/YY'
                    WHEN '%u' THEN 'ID'    WHEN '%w' THEN 'D'     WHEN '%U' THEN 'WW'
                    WHEN '%W' THEN 'WW'    WHEN '%V' THEN 'IW'    WHEN '%A' THEN 'TMDay'
                    WHEN '%a' THEN 'TMDy'  WHEN '%%' THEN '"%"'
                    WHEN '%B' THEN '"' || (CASE WHEN v_lang LIKE 'en%' THEN v_months_en ELSE v_months_de END)[EXTRACT(MONTH FROM v_date)::int] || '"'
                    WHEN '%b' THEN '"' || left((CASE WHEN v_lang LIKE 'en%' THEN v_months_en ELSE v_months_de END)[EXTRACT(MONTH FROM v_date)::int], 3) || '"'
                    ELSE '"' || replace(v_tok, '"', '') || '"'
                END;
            END LOOP;
            v_value := to_char(v_date, v_pattern);
        ELSE
            v_value := CASE
                WHEN v_key IN ('period_start_date','period_end_date') THEN to_char(v_date, v_datefmt)
                WHEN v_key = 'period' THEN to_char(p_period_start, v_datefmt) || ' – ' || to_char(p_period_end, v_datefmt)
                WHEN v_key = 'period_days' THEN (p_period_end - p_period_start + 1)::text
                WHEN v_key = 'period_month' THEN
                    (CASE WHEN v_lang LIKE 'en%' THEN v_months_en ELSE v_months_de END)[EXTRACT(MONTH FROM v_date)::int]
                    || ' ' || to_char(v_date, 'YYYY')
                WHEN v_key LIKE '%_month_long' THEN
                    (CASE WHEN v_lang LIKE 'en%' THEN v_months_en ELSE v_months_de END)[EXTRACT(MONTH FROM v_date)::int]
                WHEN v_key LIKE '%_month'   THEN to_char(v_date, 'FMMM')
                WHEN v_key LIKE '%_year'    THEN to_char(v_date, 'YYYY')
                WHEN v_key LIKE '%_quarter' THEN to_char(v_date, 'Q')
                ELSE ''
            END;
        END IF;

        v_result := replace(v_result, v_match[1], v_value);
    END LOOP;

    RETURN v_result;
END;
$$;

-- Perioden einer gespeicherten Abrechnung mit ihrem Zustand:
--   created  Rechnung liegt vor (periodic_invoices)
--   skipped  bewusst übersprungen (periodic_invoices_skips)
--   due      Rechnungsdatum erreicht, noch nicht erzeugt
--   planned  liegt in der Zukunft
-- Eine Rechnung zählt zur Periode, wenn ihr gemerkter Periodenbeginn in die
-- Periode fällt — so bleibt nach einer Änderung des Rhythmus nichts doppelt.
-- Ohne _ext-Zeile (von kivitendo angelegt) gelten kivitendos Regeln: Anker ist
-- first_billing_date bzw. start_date, Intervall aus periodicity, keine Anteile.
-- Mit automatischer Verlängerung ist das Enddatum offen, solange nicht gekündigt.
CREATE OR REPLACE FUNCTION recurring_config_periods(
    p_config_id integer,
    p_until     date DEFAULT NULL,
    p_max       integer DEFAULT 1000
) RETURNS TABLE(
    n integer, period_start date, period_end date, billing_date date, factor numeric, is_partial boolean,
    periodic_invoice_id integer, ar_id integer, invnumber text, ar_transdate date, ar_amount numeric, ar_paid numeric,
    skipped boolean, skip_reason text, state text
)
-- Bewusst PL/pgSQL statt SQL: eine SQL-Funktion würde der Planer in die
-- aufrufende Abfrage einbetten, und dort kostete der Aufruf je Abrechnung
-- Hunderte Millisekunden. So bleibt es ein eigener, kleiner Plan je Aufruf.
LANGUAGE plpgsql STABLE ROWS 40 AS $$
BEGIN
    RETURN QUERY
    SELECT p.n, p.period_start, p.period_end, p.billing_date, p.factor, p.is_partial,
           pi.id, pi.ar_id, ar.invnumber, ar.transdate, ar.amount, ar.paid,
           (sk.id IS NOT NULL), sk.reason,
           CASE WHEN pi.id IS NOT NULL THEN 'created'
                WHEN sk.id IS NOT NULL THEN 'skipped'
                WHEN p.billing_date <= CURRENT_DATE THEN 'due'
                ELSE 'planned' END
    FROM periodic_invoices_configs c
    LEFT JOIN periodic_invoices_configs_ext e ON e.config_id = c.id
    CROSS JOIN LATERAL recurring_invoice_periods(
        CASE WHEN e.id IS NULL THEN COALESCE(c.first_billing_date, c.start_date) ELSE c.start_date END,
        CASE WHEN NOT COALESCE(c.terminated, false) AND COALESCE(c.extend_automatically_by, 0) > 0 THEN NULL ELSE c.end_date END,
        COALESCE(e.interval_unit, CASE c.periodicity WHEN 'o' THEN 'once' ELSE 'month' END),
        COALESCE(e.interval_count, CASE c.periodicity WHEN 'q' THEN 3 WHEN 'b' THEN 6 WHEN 'y' THEN 12 ELSE 1 END),
        COALESCE(e.align_to_calendar, false),
        COALESCE(e.prorate_partial, false),
        COALESCE(e.billing_timing, 'advance'),
        COALESCE(e.billing_offset_days, 0),
        COALESCE(p_until, DATE '2999-12-31'),
        COALESCE(p_max, 1000)
    ) p
    LEFT JOIN LATERAL (
        SELECT pi.id, pi.ar_id FROM periodic_invoices pi
        WHERE pi.config_id = c.id AND pi.period_start_date BETWEEN p.period_start AND p.period_end
        ORDER BY pi.period_start_date LIMIT 1
    ) pi ON true
    LEFT JOIN ar ON ar.id = pi.ar_id
    LEFT JOIN LATERAL (
        SELECT sk.id, sk.reason FROM periodic_invoices_skips sk
        WHERE sk.config_id = c.id AND sk.period_start_date BETWEEN p.period_start AND p.period_end
        LIMIT 1
    ) sk ON true
    WHERE c.id = p_config_id
    ORDER BY p.n;
END;
$$;

-- Faktor der jährlichen Preisanpassung für eine Periode. Eine Anpassung greift
-- zu jedem 1. des Anpassungsmonats, frühestens zwölf Monate nach dem Start,
-- jede weitere ein Jahr später (Zinseszins). Vorschau, Fälligkeit und
-- Erzeugung rechnen damit identisch.
CREATE OR REPLACE FUNCTION recurring_index_factor(
    p_percent      numeric,
    p_month        integer,
    p_start        date,
    p_period_start date
) RETURNS numeric
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN p_percent IS NULL OR p_percent = 0 OR p_month IS NULL OR p_start IS NULL OR p_period_start IS NULL THEN 1
           ELSE POWER(1 + p_percent / 100, (
                SELECT COUNT(*) FROM generate_series(EXTRACT(YEAR FROM p_start)::int, EXTRACT(YEAR FROM p_period_start)::int) y
                WHERE make_date(y, p_month, 1) >= (p_start + INTERVAL '1 year')::date
                  AND make_date(y, p_month, 1) <= p_period_start
           ))::numeric END
$$;

-- ============================================================================
-- DRUCKVORLAGEN-DESIGNS (Vorlageneditor)
-- ============================================================================
-- Der Vorlageneditor beschreibt eine Druckvorlage als JSON (Seite, frei
-- platzierte Bausteine, Fließbereich mit Positionstabelle). Beim Speichern
-- übersetzt das Backend das Design in eine kivitendo-kompatible .tex-Datei im
-- Vorlagensatz. Jede Speicherung ist eine neue Version; nur die aktuelle Zeile
-- trägt is_current, die älteren bleiben zum Zurückholen stehen.

CREATE TABLE IF NOT EXISTS print_template_designs (
    id integer NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    template_set text NOT NULL,
    document_type text NOT NULL,
    design jsonb NOT NULL,
    version integer NOT NULL DEFAULT 1,
    is_current boolean NOT NULL DEFAULT true,
    employee_id integer,
    itime timestamp without time zone NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_print_template_designs_set_type
    ON print_template_designs (template_set, document_type, is_current);

COMMENT ON TABLE print_template_designs IS 'Vorlageneditor: Designs der Druckvorlagen als JSON, versioniert je Vorlagensatz und Belegart';
COMMENT ON COLUMN print_template_designs.template_set IS 'Vorlagensatz wie in defaults.templates, z. B. templates/firma';
COMMENT ON COLUMN print_template_designs.document_type IS 'Belegart (fakturaType), z. B. invoice, quotation, order';
COMMENT ON COLUMN print_template_designs.design IS 'Design-JSON (page, blocks, body) — Quelle der erzeugten .tex-Datei';
COMMENT ON COLUMN print_template_designs.version IS 'Laufende Versionsnummer je Vorlagensatz und Belegart';
COMMENT ON COLUMN print_template_designs.is_current IS 'Genau eine aktuelle Version je Vorlagensatz und Belegart';
COMMENT ON COLUMN print_template_designs.employee_id IS 'Mitarbeiter, der diese Version gespeichert hat';

-- ============================================================================
-- BRIEFE UND POSTVERSAND (Hybridbrief)
-- ============================================================================
-- Briefe liegen unverändert in kivitendos Tabelle `letter` (Nummernkreis
-- defaults.letternumber, Ansprechperson cp_id, Kunde oder Lieferant). Was
-- OS-ERP darüber hinaus braucht, steht daneben:
--
-- * letter_templates — Textbausteine (Betreff + Text), die der Benutzer im
--   Briefeditor wählt und dort auch anlegt.
-- * postal_dispatches — jede elektronische Einlieferung eines Dokuments bei
--   einem Briefdienstleister (PIN AG per SFTP/FTPS, LetterXpress per REST)
--   oder der händische Postversand. Gilt für Briefe UND Belege (Rechnung,
--   Angebot, Auftrag, Lieferschein): record_table/record_id zeigen auf die
--   kivitendo-Tabelle, record_type ist die Belegart der Druckvorlage. Das
--   versendete PDF bleibt als Versandexemplar in der Zeile — ein Kunde
--   bestreitet gern, was er bekommen hat.
--
-- Versand per E-Mail läuft wie bei Belegen über email_journal + record_links
-- (from_table = 'letter'); kivitendos Trigger räumt die Verknüpfungen beim
-- Löschen eines Briefs auf.

CREATE TABLE IF NOT EXISTS letter_templates (
    id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name text NOT NULL,
    subject text,
    body text,
    employee_id integer,
    itime timestamp without time zone DEFAULT now(),
    mtime timestamp without time zone
);

COMMENT ON TABLE letter_templates IS 'Textbausteine für Briefe (Betreff und Text mit Platzhaltern)';
COMMENT ON COLUMN letter_templates.name IS 'Anzeigename in der Vorlagenauswahl des Briefeditors';
COMMENT ON COLUMN letter_templates.body IS 'Brieftext als HTML (tiptap), Platzhalter <%name%>, <%customernumber%> …';

CREATE TABLE IF NOT EXISTS postal_dispatches (
    id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    record_type text NOT NULL,
    record_table text NOT NULL,
    record_id integer NOT NULL,
    provider text NOT NULL,
    status text NOT NULL DEFAULT 'queued',
    provider_job_id text,
    provider_status text,
    tracking_code text,
    tracking_status text,
    color boolean NOT NULL DEFAULT false,
    duplex boolean NOT NULL DEFAULT false,
    registered text,
    shipping text,
    pages integer,
    price numeric(10,2),
    filename text,
    pdf bytea,
    recipient_name text,
    recipient_address text,
    error text,
    employee_id integer,
    itime timestamp without time zone DEFAULT now(),
    sent_at timestamp without time zone,
    mtime timestamp without time zone
);

COMMENT ON TABLE postal_dispatches IS 'Postversand (Hybridbrief): Einlieferungen von Briefen und Belegen beim Briefdienstleister';
COMMENT ON COLUMN postal_dispatches.record_type IS 'Belegart der Druckvorlage: letter, invoice, order, quotation, delivery_order …';
COMMENT ON COLUMN postal_dispatches.record_table IS 'kivitendo-Tabelle des Dokuments: letter, ar, ap, oe, delivery_orders';
COMMENT ON COLUMN postal_dispatches.provider IS 'pinag (SFTP/FTPS-Einlieferung), letterxpress (REST-API) oder manual (selbst gedruckt und frankiert)';
COMMENT ON COLUMN postal_dispatches.status IS 'queued | sent (beim Anbieter) | done (zugestellt/abgeschlossen) | canceled | error | manual';
COMMENT ON COLUMN postal_dispatches.provider_job_id IS 'Auftragsnummer beim Anbieter (LetterXpress printjob id) bzw. Dateiname auf dem SFTP-Server';
COMMENT ON COLUMN postal_dispatches.provider_status IS 'Status des Anbieters im Original (z. B. queue, hold, done)';
COMMENT ON COLUMN postal_dispatches.registered IS 'Einschreiben: NULL, r1 (Einwurf) oder r2 (Übergabe)';
COMMENT ON COLUMN postal_dispatches.shipping IS 'national oder international (nach Land des Empfängers)';
COMMENT ON COLUMN postal_dispatches.price IS 'Vom Anbieter gemeldeter Preis in EUR (netto), falls bekannt';
COMMENT ON COLUMN postal_dispatches.pdf IS 'Versandexemplar: genau das PDF, das eingeliefert wurde';

CREATE INDEX IF NOT EXISTS idx_postal_dispatches_record ON postal_dispatches (record_table, record_id);
CREATE INDEX IF NOT EXISTS idx_postal_dispatches_status ON postal_dispatches (status);

-- Unterschrift je Mitarbeiter steht in employee_config_oserp (Schlüssel
-- signature, PNG als Data-URL). Die kurzzeitig dafür angelegte eigene Tabelle
-- wird übernommen und entfernt.
DO $$
BEGIN
    IF to_regclass('employee_signature_oserp') IS NOT NULL THEN
        INSERT INTO employee_config_oserp (employee_id, key, value, itime)
        SELECT employee_id, 'signature',
               'data:' || mime || ';base64,' || translate(encode(image, 'base64'), E'\n', ''), now()
        FROM employee_signature_oserp
        ON CONFLICT (employee_id, key) DO NOTHING;
        DROP TABLE employee_signature_oserp;
    END IF;
END $$;

-- ============================================================================
-- BANK: BUCHUNGSVORLAGEN FÜR UMSÄTZE OHNE BELEG (Dialogbuchung aus dem Bankumsatz)
-- ============================================================================
-- Umbuchung zwischen eigenen Konten, Privatentnahme/-einlage, Lohn, Sozial-
-- versicherung, Finanzamt, Bankgebühren, Darlehen … — Geschäftsvorfälle ohne
-- Eingangs-/Ausgangsrechnung. Je Vorlage das Gegenkonto für SKR03 und SKR04
-- (zur Laufzeit über defaults.coa aufgelöst) und ein Erkennungsmuster für
-- Verwendungszweck/Empfänger. Gebucht wird wie kivitendos Dialogbuchung (gl +
-- acc_trans), verknüpft über bank_transaction_acc_trans.gl_id.
CREATE TABLE IF NOT EXISTS bank_booking_templates (
    id              SERIAL PRIMARY KEY,
    key             TEXT NOT NULL UNIQUE,
    label           TEXT NOT NULL,
    icon            TEXT,
    direction       TEXT NOT NULL DEFAULT 'any' CHECK (direction IN ('in', 'out', 'any')),
    accno_skr03     TEXT,
    accno_skr04     TEXT,
    keyword_regex   TEXT,
    sort            INTEGER NOT NULL DEFAULT 100,
    hit_count       INTEGER NOT NULL DEFAULT 0,
    active          BOOLEAN NOT NULL DEFAULT TRUE,
    itime           TIMESTAMP DEFAULT now(),
    mtime           TIMESTAMP
);

COMMENT ON TABLE bank_booking_templates IS 'Buchungsvorlagen für Bankumsätze ohne Beleg (Umbuchung, Privat, Lohn, Finanzamt, Gebühren …)';
COMMENT ON COLUMN bank_booking_templates.key IS 'transfer_own (eigenes Bankkonto) und cash (Kassenkonto) lösen das Konto dynamisch auf, alle anderen über accno_skr03/accno_skr04';
COMMENT ON COLUMN bank_booking_templates.keyword_regex IS 'Erkennung (case-insensitive, POSIX-Regex) in Verwendungszweck oder Empfängername';

INSERT INTO bank_booking_templates (key, label, icon, direction, accno_skr03, accno_skr04, keyword_regex, sort) VALUES
    ('transfer_own',       'Umbuchung auf eigenes Bankkonto',          'mdi-bank-transfer',          'any', NULL,   NULL,   NULL, 10),
    ('cash',               'Bareinzahlung / Barabhebung (Kasse)',      'mdi-cash-register',          'any', NULL,   NULL,   'bareinzahlung|barauszahlung|abhebung|geldautomat|bargeld', 20),
    ('transfer_transit',   'Geldtransit (Konto außerhalb des Systems)','mdi-swap-horizontal',        'any', '1360', '1460', 'umbuchung|übertrag|uebertrag', 30),
    ('private_withdrawal', 'Privatentnahme',                           'mdi-account-arrow-right',    'out', '1800', '2100', 'privat', 40),
    ('private_deposit',    'Privateinlage',                            'mdi-account-arrow-left',     'in',  '1890', '2180', 'privat|einlage', 41),
    ('wages',              'Lohn / Gehalt',                            'mdi-account-cash',           'out', '1740', '3720', 'lohn|gehalt|verdienst|vergütung|verguetung', 50),
    ('wage_tax',           'Lohnsteuer (Finanzamt)',                   'mdi-office-building',        'out', '1741', '3730', 'lohnsteuer|lst[ /]', 51),
    ('social_security',    'Sozialversicherung (Krankenkasse)',        'mdi-hospital-box-outline',   'out', '1742', '3740', 'krankenkasse|sozialvers|beitragsnachweis|gesamtsozial|\mAOK\M|\mTK\M|\mDAK\M|\mIKK\M|\mBKK\M|barmer|knappschaft|minijob', 52),
    ('vat_prepayment',     'Umsatzsteuer-Vorauszahlung (Finanzamt)',   'mdi-percent',                'out', '1780', '3820', 'umsatzsteuer|\must\M|finanzamt|finanzkasse', 60),
    ('vat_refund',         'Umsatzsteuer-Erstattung (Finanzamt)',      'mdi-percent',                'in',  '1780', '3820', 'umsatzsteuer|\must\M|finanzamt|finanzkasse|erstattung', 61),
    ('bank_fees',          'Bankgebühren',                             'mdi-bank',                   'out', '4970', '6855', 'entgelt|gebühr|gebuehr|kontoführung|kontofuehrung|rechnungsabschluss|kontoabschluss', 70),
    ('bank_interest',      'Zinsen (Aufwand)',                         'mdi-percent-outline',        'out', '2110', '7310', 'zins', 71),
    ('loan',               'Darlehen (Tilgung)',                       'mdi-home-city-outline',      'any', '0630', '3150', 'tilgung|darlehen|kredit', 80),
    ('trade_tax',          'Gewerbesteuer',                            'mdi-city',                   'out', '4320', '7610', 'gewerbesteuer', 90),
    ('vehicle_tax',        'Kfz-Steuer',                               'mdi-car',                    'out', '4510', '7685', 'kfz-?steuer|kraftfahrzeugsteuer', 91),
    ('other',              'Anderes Konto',                            'mdi-dots-horizontal',        'any', NULL,   NULL,   NULL, 999)
ON CONFLICT (key) DO NOTHING;

-- ============================================================================
-- KARTENABRECHNUNG: doppelte Auszahlungszeilen bereinigen
-- ============================================================================
-- Derselbe SumUp-Bericht wurde mehrfach hochgeladen (einmal ohne, einmal mit
-- Kreditor) — die Dublettenprüfung verglich den Kreditor mit. Je Kennung bleibt
-- die gebuchte Zeile, sonst die älteste offene; leere Köpfe verschwinden.
DELETE FROM payment_settlement_lines l
USING payment_settlement_lines k
WHERE l.reference IS NOT NULL
  AND upper(k.reference) = upper(l.reference)
  AND k.id <> l.id
  AND l.status = 'open'
  AND (k.status = 'booked' OR (k.status = 'open' AND k.id < l.id));

DELETE FROM payment_settlements s
WHERE NOT EXISTS (SELECT 1 FROM payment_settlement_lines l WHERE l.settlement_id = s.id);

-- ═══════════════════════════════════════════════════════════════
-- ARTIKELSUCHE: VERWENDUNGSHÄUFIGKEIT JE ARTIKEL UND MONAT
--
-- Die Positionssuche in der Faktura (parts.php findParts) sortiert Treffer
-- nach Rangstufe (Beschreibung beginnt mit dem Begriff > Artikelnummer >
-- Wortanfang > irgendwo enthalten) und darin nach Verwendungshäufigkeit.
-- Die Verwendungen bei jeder Eingabe aus orderitems/invoice zu zählen wäre
-- bei großen Artikelstämmen zu teuer — deshalb hält diese Tabelle je Artikel
-- und Belegmonat einen Zähler, den Trigger auf orderitems und invoice in
-- Echtzeit pflegen. Die Monatsauflösung erlaubt eine Gewichtung „zuletzt
-- verwendet" (parts_search_recent_months) ohne Verfall der Zähler.
-- parts_usage_rebuild() baut die Tabelle aus den Bestandsdaten neu auf
-- (Erstbefüllung beim Upstall, Knopf in der Firmenkonfiguration).
-- Gewichte: defaults_oserp parts_search_limit / parts_search_usage_weight /
-- parts_search_recent_weight / parts_search_recent_months.
-- ═══════════════════════════════════════════════════════════════
CREATE TABLE IF NOT EXISTS parts_usage_oserp (
    parts_id INTEGER NOT NULL,
    month DATE NOT NULL,               -- erster Tag des Belegmonats (oe/ar/ap.transdate)
    uses INTEGER NOT NULL DEFAULT 0,   -- Anzahl Positionen in diesem Monat
    PRIMARY KEY (parts_id, month)
);

CREATE OR REPLACE FUNCTION parts_usage_track() RETURNS trigger AS $$
DECLARE
    v_trans_id INTEGER := CASE WHEN TG_OP = 'DELETE' THEN OLD.trans_id ELSE NEW.trans_id END;
    v_old_part INTEGER := CASE WHEN TG_OP = 'INSERT' THEN NULL ELSE OLD.parts_id END;
    v_new_part INTEGER := CASE WHEN TG_OP = 'DELETE' THEN NULL ELSE NEW.parts_id END;
    v_month    DATE;
BEGIN
    -- Nur ein Artikelwechsel oder Anlegen/Löschen ändert die Zähler
    IF v_old_part IS NOT DISTINCT FROM v_new_part THEN
        RETURN NULL;
    END IF;

    IF TG_TABLE_NAME = 'orderitems' THEN
        SELECT date_trunc('month', transdate)::date INTO v_month FROM oe WHERE id = v_trans_id;
    ELSE
        SELECT date_trunc('month', transdate)::date INTO v_month FROM ar WHERE id = v_trans_id;
        IF v_month IS NULL THEN
            SELECT date_trunc('month', transdate)::date INTO v_month FROM ap WHERE id = v_trans_id;
        END IF;
    END IF;
    v_month := COALESCE(v_month, date_trunc('month', current_date)::date);

    IF v_old_part IS NOT NULL THEN
        UPDATE parts_usage_oserp SET uses = GREATEST(uses - 1, 0)
         WHERE parts_id = v_old_part AND month = v_month;
    END IF;
    IF v_new_part IS NOT NULL THEN
        INSERT INTO parts_usage_oserp (parts_id, month, uses) VALUES (v_new_part, v_month, 1)
        ON CONFLICT (parts_id, month) DO UPDATE SET uses = parts_usage_oserp.uses + 1;
    END IF;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

DO $$ DECLARE t TEXT; BEGIN
    FOREACH t IN ARRAY ARRAY['orderitems', 'invoice'] LOOP
        IF to_regclass(t) IS NOT NULL AND NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = t || '_parts_usage') THEN
            EXECUTE format('CREATE TRIGGER %I AFTER INSERT OR DELETE OR UPDATE OF parts_id ON %I FOR EACH ROW EXECUTE FUNCTION parts_usage_track()', t || '_parts_usage', t);
        END IF;
    END LOOP;
END $$;

-- Zähler komplett aus orderitems (Angebote, Aufträge, Lieferscheine) und
-- invoice (Verkaufs- und Einkaufsrechnungen) neu aufbauen. Liefert die
-- Kennzahlen danach — als Funktion, damit sie den Neuaufbau schon sehen.
DROP FUNCTION IF EXISTS parts_usage_rebuild();
CREATE OR REPLACE FUNCTION parts_usage_rebuild()
RETURNS TABLE (rows_built INTEGER, parts_with_usage INTEGER, total_uses BIGINT) AS $$
BEGIN
    DELETE FROM parts_usage_oserp;
    INSERT INTO parts_usage_oserp (parts_id, month, uses)
    SELECT u.parts_id, u.month, count(*)
      FROM (
          SELECT oi.parts_id, date_trunc('month', COALESCE(oe.transdate, current_date))::date AS month
            FROM orderitems oi
            LEFT JOIN oe ON oe.id = oi.trans_id
           WHERE oi.parts_id IS NOT NULL
          UNION ALL
          SELECT i.parts_id, date_trunc('month', COALESCE(ar.transdate, ap.transdate, current_date))::date
            FROM invoice i
            LEFT JOIN ar ON ar.id = i.trans_id
            LEFT JOIN ap ON ap.id = i.trans_id
           WHERE i.parts_id IS NOT NULL
      ) u
     GROUP BY u.parts_id, u.month;
    GET DIAGNOSTICS rows_built = ROW_COUNT;
    SELECT count(DISTINCT pu.parts_id), COALESCE(sum(pu.uses), 0)
      INTO parts_with_usage, total_uses
      FROM parts_usage_oserp pu;
    RETURN NEXT;
END;
$$ LANGUAGE plpgsql;

-- Erstbefüllung: nur wenn die Tabelle noch leer ist (danach pflegen die Trigger)
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM parts_usage_oserp) THEN
        PERFORM parts_usage_rebuild();
    END IF;
END $$;

-- ============================================================================
-- KUNDENPORTAL (dev/kundenportal.md, 2026-10-21)
-- ============================================================================
--
-- Kunden erreichen über eine Webseite (HugoCMS) ihr Konto: Anmeldung,
-- Stammdaten, Adressen, Rechnungen — und, je nach aktiver Erweiterung, den
-- Shop (Warenkorb, Kasse) oder die Fahrzeuge (LxCars). Der Kern hält die
-- Webseite, die Sitzung, den Rechnungslink und die Freischaltung; die
-- Erweiterungen hängen sich daran (shop: sales_channel_shop.website_id,
-- portal_context_oserp.cart_uuid; ar_link_hugoshop trägt die PayPal-Felder
-- zur selben uuid wie invoice_link_oserp).
--
-- Reihenfolge: dieses Schema läuft vor den Erweiterungen, deren Schemata
-- dürfen die Tabellen hier voraussetzen.

-- Webseite: Name, Einstellungen (jsonb, Schlüssel aus website_setting_keys())
CREATE TABLE IF NOT EXISTS website_oserp
(
    id       integer NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name     text NOT NULL,
    active   boolean NOT NULL DEFAULT true,
    sortkey  integer,
    settings jsonb,
    itime    timestamp without time zone DEFAULT now(),
    mtime    timestamp without time zone,
    CONSTRAINT website_oserp_name_key UNIQUE (name)
);

COMMENT ON TABLE  website_oserp          IS 'Kundenportal: Webseite (HugoCMS), über die Kunden ihr Konto erreichen';
COMMENT ON COLUMN website_oserp.settings IS 'Einstellungen ohne Geheimnisse, Schlüssel aus website_setting_keys()';

-- Geheimnisse der Webseite: Schlüssel des Zugangs (public_key) und der
-- HugoCMS-Zugang (hugocms_key) — nur für edit_shop_config (getWebsiteSecrets),
-- nie an den öffentlichen Zugang
CREATE TABLE IF NOT EXISTS website_secret_oserp
(
    website_id integer NOT NULL REFERENCES website_oserp (id) ON DELETE CASCADE,
    key        text NOT NULL,
    value      text NOT NULL DEFAULT '',
    mtime      timestamp without time zone DEFAULT now(),
    PRIMARY KEY (website_id, key)
);

COMMENT ON TABLE website_secret_oserp IS 'Kundenportal: Geheimnisse einer Webseite — nur für edit_shop_config, nie an den öffentlichen Zugang';

-- Der Schlüssel bestimmt im öffentlichen Zugang Mandant und Webseite
-- (portalPublicFindCompany): zwei Webseiten mit demselben Schlüssel wären
-- nicht zu unterscheiden.
CREATE UNIQUE INDEX IF NOT EXISTS website_secret_oserp_public_key
    ON website_secret_oserp (value)
 WHERE key = 'public_key' AND value <> '';

-- Sitzung eines Besuchers (Cookie HUGOSHOPCLIENTID — der Name bleibt, damit
-- laufende Webseiten ihre Sitzungen behalten). uuid kommt aus dem Cookie und
-- gehört immer gebunden. cart_uuid gehört der Shop-Erweiterung (Warenkorb,
-- Fremdschlüssel dort).
CREATE TABLE IF NOT EXISTS portal_context_oserp
(
    uuid        text NOT NULL PRIMARY KEY,
    website_id  integer NOT NULL REFERENCES website_oserp (id) ON DELETE CASCADE,
    customer_id integer REFERENCES customer (id) ON DELETE CASCADE,
    cart_uuid   text,
    active      timestamp without time zone DEFAULT now()
);

COMMENT ON TABLE  portal_context_oserp           IS 'Kundenportal: Sitzung eines Besuchers einer Webseite';
COMMENT ON COLUMN portal_context_oserp.cart_uuid IS 'Warenkorb der Shop-Erweiterung (carts_hugoshop.uuid), sonst NULL';

CREATE INDEX IF NOT EXISTS portal_context_oserp_customer_idx ON portal_context_oserp (customer_id);

-- Drossel der Freischaltung je Sitzung (dev/shop-konto-freischaltung.md, F6):
-- Zähler der Anfragen und Beginn des laufenden Tages
ALTER TABLE portal_context_oserp ADD COLUMN IF NOT EXISTS activation_count integer NOT NULL DEFAULT 0;
ALTER TABLE portal_context_oserp ADD COLUMN IF NOT EXISTS activation_reset timestamp without time zone;

-- Rechnungslink: der Kunde sieht und lädt seine Rechnung über diese uuid, auch
-- ohne Anmeldung (Mail, Rechnungsseite). Die uuid ist das Geheimnis.
CREATE TABLE IF NOT EXISTS invoice_link_oserp
(
    uuid       text NOT NULL PRIMARY KEY,
    ar_id      integer NOT NULL REFERENCES ar (id) ON UPDATE CASCADE ON DELETE CASCADE,
    website_id integer REFERENCES website_oserp (id) ON DELETE SET NULL,
    active     timestamp without time zone DEFAULT now(),
    CONSTRAINT invoice_link_oserp_ar_id_key UNIQUE (ar_id)
);

COMMENT ON TABLE invoice_link_oserp IS 'Kundenportal: Geheimnis im Rechnungslink — ersetzt die Anmeldung';

-- Freischaltung eines Bestandskunden (dev/shop-konto-freischaltung.md): die
-- Kennung geht per WhatsApp an den Kunden, der damit E-Mail-Adresse und
-- Kennwort setzt. Je Kunde höchstens eine offene Kennung.
CREATE TABLE IF NOT EXISTS portal_activation_oserp
(
    uuid        text NOT NULL PRIMARY KEY,
    customer_id integer NOT NULL REFERENCES customer (id) ON DELETE CASCADE,
    website_id  integer REFERENCES website_oserp (id) ON DELETE CASCADE,
    phone       text NOT NULL DEFAULT '',
    source      text NOT NULL DEFAULT 'portal',
    created     timestamp without time zone NOT NULL DEFAULT now(),
    expires     timestamp without time zone NOT NULL,
    used_at     timestamp without time zone,
    CONSTRAINT portal_activation_oserp_source_check CHECK (source IN ('portal', 'staff'))
);

COMMENT ON TABLE  portal_activation_oserp        IS 'Kundenportal: Kennung zur Freischaltung eines Bestandskunden (WhatsApp-Link)';
COMMENT ON COLUMN portal_activation_oserp.source IS 'portal = vom Kunden angefragt, staff = aus der Kundenakte gesendet';

CREATE UNIQUE INDEX IF NOT EXISTS portal_activation_oserp_offen
    ON portal_activation_oserp (customer_id)
 WHERE used_at IS NULL;

-- Kunde: Gastkonto und gewählte Standard-Lieferadresse. Umbenannt aus den
-- Spalten der Shop-Erweiterung (hugoshop_*), wo sie vorhanden sind.
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM information_schema.columns
                WHERE table_name = 'customer_ext' AND column_name = 'hugoshop_guest')
       AND NOT EXISTS (SELECT 1 FROM information_schema.columns
                        WHERE table_name = 'customer_ext' AND column_name = 'portal_guest') THEN
        ALTER TABLE customer_ext RENAME COLUMN hugoshop_guest TO portal_guest;
    END IF;
    IF EXISTS (SELECT 1 FROM information_schema.columns
                WHERE table_name = 'customer_ext' AND column_name = 'hugoshop_shipto_id')
       AND NOT EXISTS (SELECT 1 FROM information_schema.columns
                        WHERE table_name = 'customer_ext' AND column_name = 'portal_shipto_id') THEN
        ALTER TABLE customer_ext RENAME COLUMN hugoshop_shipto_id TO portal_shipto_id;
    END IF;
    IF EXISTS (SELECT 1 FROM pg_constraint
                WHERE conrelid = 'customer_ext'::regclass AND conname = 'customer_ext_hugoshop_shipto_id_fkey') THEN
        ALTER TABLE customer_ext RENAME CONSTRAINT customer_ext_hugoshop_shipto_id_fkey TO customer_ext_portal_shipto_id_fkey;
    END IF;
END $$;

ALTER TABLE customer_ext ADD COLUMN IF NOT EXISTS portal_guest boolean NOT NULL DEFAULT false;
ALTER TABLE customer_ext ADD COLUMN IF NOT EXISTS portal_shipto_id integer;
-- Sperre des Zugangs (2026-10-29): gesetzt = der Kunde kann sich nicht
-- anmelden und kein Konto freischalten, laufende Sitzungen enden. Getrennt
-- von customer.obsolete: ein gesperrter Kunde bleibt ein gültiger Kunde.
ALTER TABLE customer_ext ADD COLUMN IF NOT EXISTS portal_locked_at timestamp without time zone;

COMMENT ON COLUMN customer_ext.portal_guest     IS 'Kundenportal: Gast (ohne Kennwort, etwa Gastbestellung im Shop)';
COMMENT ON COLUMN customer_ext.portal_shipto_id IS 'Kundenportal: gewählte Standard-Lieferadresse';
COMMENT ON COLUMN customer_ext.portal_locked_at IS 'Kundenportal: Zugang gesperrt seit (NULL = nicht gesperrt)';

-- SET NULL und nicht CASCADE: ein Zeiger auf eine Einstellung, keine
-- Besitzbeziehung. Mit CASCADE risse das Löschen einer Lieferadresse die
-- ganze Kundenzeile mit.
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint
                    WHERE conrelid = 'customer_ext'::regclass
                      AND conname = 'customer_ext_portal_shipto_id_fkey') THEN
        ALTER TABLE customer_ext
            ADD CONSTRAINT customer_ext_portal_shipto_id_fkey
            FOREIGN KEY (portal_shipto_id) REFERENCES shipto (shipto_id) ON DELETE SET NULL;
    END IF;
END $$;

-- Einstellungen einer Webseite: Schlüssel in settings bzw. — secret — in
-- website_secret_oserp. Was eine Erweiterung je Webseite braucht (Adressmuster
-- der Produktseiten, PayPal), steht bei ihr (Kanal), nicht hier.
CREATE OR REPLACE FUNCTION website_setting_keys()
RETURNS TABLE (key text, secret boolean)
    LANGUAGE sql IMMUTABLE AS $$
    VALUES
        -- Zugang der Webseite zu OpensourceERP
        ('public_key',      true),   -- Schlüssel im Kopf X-Shop-Key, bestimmt Mandant und Webseite
        ('allowed_origins', false),  -- erlaubte Herkünfte bei Zugriff ohne Weiterleiter
        ('base_url',        false),  -- Adresse der Webseite
        ('backend_url',     false),  -- Adresse des Portal-Zugangs von OpensourceERP, für den Weiterleiter
        -- Seiten der Webseite: Pfade, unter denen das Paket die Portalseiten
        -- anlegt (oserp-portal/content/) und auf die Widgets und Mails verlinken.
        -- Ohne führenden Schrägstrich relativ zum Verzeichnis des Kundenportals
        ('portal_path',     false),  -- Verzeichnis des Kundenportals, Vorgabe /kunden/
        ('login_page',      false),  -- Anmeldung
        ('register_page',   false),  -- Registrierung
        ('account_page',    false),  -- Kundenkonto; Unterseiten (Profil, Adressen, Rechnungen …) hängen daran
        ('invoice_page',    false),  -- Seite mit der Rechnungsansicht (Links in Mails)
        ('activation_enabled', false), -- Konto-Freischaltung für Bestandskunden (WhatsApp) angeboten; Vorgabe aus
        ('activate_page',   false),  -- Seite „Konto freischalten“ (Link in der WhatsApp-Nachricht)
        ('contact_page',    false),  -- Kontaktformular
        ('contact_mail_to', false),  -- Empfänger des Kontaktformulars; leer = Absenderadresse der Firma
        -- Belege im Kundenkonto (Seite „Belege“): je Belegart ein Schalter,
        -- Vorgabe nur Rechnungen (websiteDocumentTypes, lib/documents.php)
        ('documents_invoices',        false),  -- Rechnungen
        ('documents_orders',          false),  -- Aufträge
        ('documents_quotations',      false),  -- Angebote
        ('documents_delivery_orders', false),  -- Lieferscheine
        ('documents_reclamations',    false),  -- Reklamationen
        ('documents_shop_orders',     false),  -- Shop-Bestellungen (Rechnungen aus dem Online-Shop) — nur mit Shop-Erweiterung, Vorgabe an
        -- Veröffentlichung
        ('template_set',    false),  -- Vorlagensatz des Pakets (backend/templates-default/portal/<satz>/kit/)
        ('hugocms_url',     false),  -- cms-api-Adresse der Webseite in HugoCMS
        ('hugocms_key',     true)    -- Schlüssel der Shop-Anbindung von HugoCMS
$$;

-- Ziffern einer Telefonnummer, international ohne Plus: 0171… wird zu
-- 49171…, +49 171… und 0049… ebenso. Für den Vergleich bei der Freischaltung
-- (activationFindCustomer); land ist die Vorwahl ohne Plus.
CREATE OR REPLACE FUNCTION portal_phone_digits(nummer text, land text)
RETURNS text LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN d = ''        THEN ''
                WHEN d LIKE '00%'  THEN substr(d, 3)
                WHEN d LIKE '0%'   THEN land || substr(d, 2)
                ELSE d END
      FROM (SELECT regexp_replace(COALESCE(nummer, ''), '[^0-9]', '', 'g') AS d) x
$$;

-- Schaltflächen einer WhatsApp-Vorlage (Meta: BUTTONS-Komponente), etwa der
-- Link zur Freischaltung: [{"type": "URL", "text": "…", "url": "https://…/freischalten/?token={{1}}", "example": "abc"}]
ALTER TABLE whatsapp_templates ADD COLUMN IF NOT EXISTS buttons jsonb NOT NULL DEFAULT '[]'::jsonb;
COMMENT ON COLUMN whatsapp_templates.buttons IS 'Schaltflächen (Meta BUTTONS): type URL/QUICK_REPLY/PHONE_NUMBER, text, url mit {{1}} als Suffix, example';

-- Übergang (2026-10-23): Vor dem Verzeichnis des Kundenportals wurden die
-- Seitenpfade absolut gespeichert (/kunden/anmelden/ …). Solange das
-- Verzeichnis noch die Vorgabe ist, werden sie relativ (anmelden/), damit ein
-- geändertes Verzeichnis sie mitnimmt. Idempotent: danach beginnt kein Wert
-- mehr mit /kunden/.
UPDATE website_oserp w
   SET settings = w.settings || (
           SELECT COALESCE(jsonb_object_agg(k, substr(w.settings ->> k, length('/kunden/') + 1)), '{}'::jsonb)
             FROM unnest(ARRAY['login_page', 'register_page', 'account_page', 'invoice_page', 'activate_page', 'contact_page']) AS k
            WHERE w.settings ->> k LIKE '/kunden/_%')
 WHERE COALESCE(w.settings ->> 'portal_path', '/kunden/') = '/kunden/'
   AND EXISTS (SELECT 1 FROM unnest(ARRAY['login_page', 'register_page', 'account_page', 'invoice_page', 'activate_page', 'contact_page']) AS k
                WHERE w.settings ->> k LIKE '/kunden/_%');

-- Vorgaben: Vorlagensatz, das Verzeichnis des Kundenportals und die Seiten
-- darin (relativ, websitePagePath hängt sie an portal_path) — so legt das
-- Paket die Seiten ohne weitere Einstellung an (portalKitPages)
CREATE OR REPLACE FUNCTION website_default_settings() RETURNS jsonb
    LANGUAGE sql IMMUTABLE AS $$
    SELECT jsonb_build_object(
        'template_set',  'standard',
        'activation_enabled', '0',
        'documents_invoices', '1',
        'documents_orders', '0',
        'documents_quotations', '0',
        'documents_delivery_orders', '0',
        'documents_reclamations', '0',
        'documents_shop_orders', '1',
        'portal_path',   '/kunden/',
        'login_page',    'anmelden/',
        'register_page', 'registrieren/',
        'account_page',  'konto/',
        'invoice_page',  'rechnung/',
        'activate_page', 'freischalten/',
        'contact_page',  'kontakt/'
    )
$$;

-- Sitzungen verfallen: jeder Zugriff eines Besuchers räumt ein wenig mit auf,
-- es braucht keinen Cronjob. Frist aus defaults_oserp
-- (portal_context_lifetime_hours, übergangsweise shop_context_lifetime_hours).
CREATE OR REPLACE FUNCTION cleanup_portal_context_oserp() RETURNS trigger AS $$
BEGIN
    DELETE FROM portal_context_oserp
     WHERE active < NOW() - (COALESCE(
               (SELECT value FROM defaults_oserp WHERE key = 'portal_context_lifetime_hours'),
               (SELECT value FROM defaults_oserp WHERE key = 'shop_context_lifetime_hours'),
               '24') || ' hours')::interval;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trigger_cleanup_portal_context_oserp') THEN
        CREATE TRIGGER trigger_cleanup_portal_context_oserp
            AFTER INSERT OR UPDATE ON portal_context_oserp
            FOR EACH STATEMENT EXECUTE FUNCTION cleanup_portal_context_oserp();
    END IF;
END $$;

-- Abgelaufene Freischaltungen gehen mit — selten genug, um am selben
-- Trigger zu hängen
CREATE OR REPLACE FUNCTION cleanup_portal_activation_oserp() RETURNS trigger AS $$
BEGIN
    DELETE FROM portal_activation_oserp WHERE expires < NOW() - interval '7 days';
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trigger_cleanup_portal_activation_oserp') THEN
        CREATE TRIGGER trigger_cleanup_portal_activation_oserp
            AFTER INSERT ON portal_activation_oserp
            FOR EACH STATEMENT EXECUTE FUNCTION cleanup_portal_activation_oserp();
    END IF;
END $$;

-- ============================================================================
-- RECHNUNGSSTATUS EINES AUFTRAGS
-- ============================================================================
-- Welche Rechnung(en) sind aus einem Auftrag (oe) entstanden? Genutzt von der
-- Auftragsliste, der Belegkarte im CRM und der Auftragsmaske — eine Stelle,
-- ein Ergebnis.
--
-- Verknüpfung:
--   1. record_links oe → ar/ap, auch über einen Lieferschein (oe → delivery_orders → ar/ap)
--   2. Altbelege ohne record_links: die Auftragsnummer im Rechnungskopf (ar.ordnumber)
-- Gutschriften zählen nicht als Rechnung. Stornierte Rechnungen (storno = true,
-- Original und Stornobeleg) zählen nicht als gültige Rechnung — gibt es nur
-- solche, lautet der Zustand 'storno'.
--
-- Rückgabe (json):
--   state    'invoiced' | 'storno' | 'none'
--   count    Anzahl gültiger Rechnungen
--   invoices [{id, kind (invoice|purchase_invoice), number, transdate, amount, paid, storno}]
--            gültige zuerst, jeweils neueste zuerst
-- Belegart eines Auftrags, unabhängig vom Schemastand: neuere k9o-Datenbanken
-- führen oe.record_type, ältere (bis 3.8) nur quotation + customer_id/vendor_id.
-- Der Zugriff über to_jsonb hält die Funktionen unten auf beiden Ständen
-- anlegbar — eine LANGUAGE-sql-Funktion mit fester Spalte scheitert sonst schon
-- beim CREATE.
CREATE OR REPLACE FUNCTION oe_record_type(p_oe oe)
    RETURNS text
    LANGUAGE sql
    STABLE
AS $function$
    SELECT COALESCE(j->>'record_type',
                    CASE WHEN COALESCE((j->>'quotation')::boolean, FALSE)
                         THEN CASE WHEN j->>'vendor_id' IS NOT NULL THEN 'request_quotation' ELSE 'sales_quotation' END
                         ELSE CASE WHEN j->>'vendor_id' IS NOT NULL THEN 'purchase_order' ELSE 'sales_order' END
                    END)
      FROM to_jsonb(p_oe) j
$function$;

CREATE OR REPLACE FUNCTION oe_invoice_status(p_oe_id integer)
    RETURNS json
    LANGUAGE sql
    STABLE
AS $function$
    WITH o AS (
        SELECT id, ordnumber, (oe_record_type(oe) = 'purchase_order') AS purchase FROM oe WHERE id = p_oe_id
    ),
    linked AS (
        SELECT rl.to_table, rl.to_id
          FROM o
          JOIN record_links rl ON rl.from_table = 'oe' AND rl.from_id = o.id AND rl.to_table IN ('ar', 'ap')
        UNION
        SELECT rl2.to_table, rl2.to_id
          FROM o
          JOIN record_links rl  ON rl.from_table = 'oe' AND rl.from_id = o.id AND rl.to_table = 'delivery_orders'
          JOIN record_links rl2 ON rl2.from_table = 'delivery_orders' AND rl2.from_id = rl.to_id AND rl2.to_table IN ('ar', 'ap')
    ),
    inv AS (
        SELECT ar.id, ar.invnumber, ar.transdate, ar.amount, ar.paid, COALESCE(ar.storno, FALSE) AS storno, 'invoice' AS kind
          FROM ar
         WHERE NOT (SELECT purchase FROM o)
           AND COALESCE(ar.type, '') <> 'credit_note'
           AND ar.id IN (SELECT to_id FROM linked WHERE to_table = 'ar')
        UNION
        SELECT ar.id, ar.invnumber, ar.transdate, ar.amount, ar.paid, COALESCE(ar.storno, FALSE), 'invoice'
          FROM o, ar
         WHERE NOT o.purchase
           AND COALESCE(ar.type, '') <> 'credit_note'
           AND COALESCE(o.ordnumber, '') <> ''
           AND lower(ar.ordnumber) = lower(o.ordnumber)
        UNION
        SELECT ap.id, ap.invnumber, ap.transdate, ap.amount, ap.paid, COALESCE(ap.storno, FALSE), 'purchase_invoice'
          FROM ap
         WHERE (SELECT purchase FROM o)
           AND ap.id IN (SELECT to_id FROM linked WHERE to_table = 'ap')
        UNION
        SELECT ap.id, ap.invnumber, ap.transdate, ap.amount, ap.paid, COALESCE(ap.storno, FALSE), 'purchase_invoice'
          FROM o, ap
         WHERE o.purchase
           AND COALESCE(o.ordnumber, '') <> ''
           AND lower(ap.ordnumber) = lower(o.ordnumber)
    )
    SELECT json_build_object(
        'state', CASE WHEN EXISTS (SELECT 1 FROM inv WHERE NOT storno) THEN 'invoiced'
                      WHEN EXISTS (SELECT 1 FROM inv) THEN 'storno'
                      ELSE 'none' END,
        'count', (SELECT count(*) FROM inv WHERE NOT storno),
        'invoices', (
            SELECT COALESCE(json_agg(json_build_object(
                       'id', i.id, 'kind', i.kind, 'number', i.invnumber, 'transdate', i.transdate,
                       'amount', i.amount, 'paid', i.paid, 'storno', i.storno
                   ) ORDER BY i.storno, i.transdate DESC, i.id DESC), '[]'::json)
              FROM inv i
        )
    )
$function$;

-- ============================================================================
-- KONTAKTHISTORIE LIVE (SSE-Kanal contact_history_change)
-- ============================================================================
-- Die Kontakthistorie im CRM aktualisiert sich ohne Knopf: Briefe, deren Versand
-- (E-Mail/Post) und „Kunde vor Ort"-Notizen melden sich per Trigger, neue E-Mails
-- meldet der Dienst oserp-email-eingang (backend/cli/email-eingang.php) über
-- contact_history_email_notify(). Nutzlast: {kind, cv_ids} — das Frontend lädt
-- nur, wenn der offene Kunde/Lieferant betroffen ist.

CREATE OR REPLACE FUNCTION contact_history_notify(p_kind TEXT, p_cv_ids INTEGER[]) RETURNS VOID AS $$
BEGIN
    p_cv_ids := array_remove(p_cv_ids, NULL);
    IF cardinality(p_cv_ids) > 0 THEN
        PERFORM pg_notify('contact_history_change', json_build_object('kind', p_kind, 'cv_ids', p_cv_ids)::TEXT);
    END IF;
END;
$$ LANGUAGE plpgsql;

-- Briefe: Anlegen, Ändern, Löschen
CREATE OR REPLACE FUNCTION notify_contact_history_letter() RETURNS trigger AS $$
BEGIN
    PERFORM contact_history_notify('letter', ARRAY[
        COALESCE(NEW.customer_id, OLD.customer_id), COALESCE(NEW.vendor_id, OLD.vendor_id)]);
    RETURN COALESCE(NEW, OLD);
END;
$$ LANGUAGE plpgsql;

-- Versand eines Briefs per E-Mail (record_links letter → email_journal)
CREATE OR REPLACE FUNCTION notify_contact_history_letter_link() RETURNS trigger AS $$
BEGIN
    IF NEW.from_table = 'letter' THEN
        PERFORM contact_history_notify('letter',
            (SELECT ARRAY[customer_id, vendor_id] FROM letter WHERE id = NEW.from_id));
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Versand eines Briefs per Post (postal_dispatches)
CREATE OR REPLACE FUNCTION notify_contact_history_letter_post() RETURNS trigger AS $$
BEGIN
    IF NEW.record_table = 'letter' THEN
        PERFORM contact_history_notify('letter',
            (SELECT ARRAY[customer_id, vendor_id] FROM letter WHERE id = NEW.record_id));
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Kunde vor Ort (kivitendo-Notiz am Kunden/Lieferanten, trans_module CT)
CREATE OR REPLACE FUNCTION notify_contact_history_note() RETURNS trigger AS $$
BEGIN
    IF COALESCE(NEW.trans_module, OLD.trans_module) = 'CT' THEN
        PERFORM contact_history_notify('visit', ARRAY[COALESCE(NEW.trans_id, OLD.trans_id)]);
    END IF;
    RETURN COALESCE(NEW, OLD);
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'letter_contact_history_notify') THEN
        CREATE TRIGGER letter_contact_history_notify
            AFTER INSERT OR UPDATE OR DELETE ON letter
            FOR EACH ROW EXECUTE FUNCTION notify_contact_history_letter();
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'record_links_contact_history_notify') THEN
        CREATE TRIGGER record_links_contact_history_notify
            AFTER INSERT ON record_links
            FOR EACH ROW EXECUTE FUNCTION notify_contact_history_letter_link();
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'postal_dispatches_contact_history_notify') THEN
        CREATE TRIGGER postal_dispatches_contact_history_notify
            AFTER INSERT OR UPDATE OF status ON postal_dispatches
            FOR EACH ROW EXECUTE FUNCTION notify_contact_history_letter_post();
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'notes_contact_history_notify') THEN
        CREATE TRIGGER notes_contact_history_notify
            AFTER INSERT OR UPDATE OR DELETE ON notes
            FOR EACH ROW EXECUTE FUNCTION notify_contact_history_note();
    END IF;
END $$;

-- E-Mail-Adressen den Kunden/Lieferanten zuordnen — Hauptadresse (auch mit ; oder ,
-- getrennt), weitere Adressen aus customer_ext/vendor_ext.emails und
-- Ansprechpersonen, wie collectEmailAddresses() im Frontend. Eine Zeile je
-- Treffer (Adresse klein geschrieben, Kunde/Lieferant); Kunden und Lieferanten
-- teilen sich in kivitendo die id-Folge, die id allein ist also eindeutig.
CREATE OR REPLACE FUNCTION cv_ids_by_email(p_addresses TEXT[])
    RETURNS TABLE (addr TEXT, cv_id INTEGER)
    LANGUAGE sql
    STABLE
AS $function$
    WITH a AS (SELECT DISTINCT lower(trim(x)) AS addr FROM unnest(p_addresses) x WHERE trim(x) <> '')
    SELECT DISTINCT t.addr, t.cv_id FROM (
        SELECT trim(m) AS addr, c.id AS cv_id FROM customer c CROSS JOIN LATERAL regexp_split_to_table(lower(c.email), '\s*[;,]\s*') m
         WHERE c.email IS NOT NULL AND trim(m) IN (SELECT addr FROM a)
        UNION ALL
        SELECT trim(m), v.id FROM vendor v CROSS JOIN LATERAL regexp_split_to_table(lower(v.email), '\s*[;,]\s*') m
         WHERE v.email IS NOT NULL AND trim(m) IN (SELECT addr FROM a)
        UNION ALL
        SELECT trim(m), k.cp_cv_id FROM contacts k CROSS JOIN LATERAL regexp_split_to_table(lower(k.cp_email), '\s*[;,]\s*') m
         WHERE k.cp_email IS NOT NULL AND trim(m) IN (SELECT addr FROM a)
        UNION ALL
        SELECT trim(m), x.customer_id FROM customer_ext x CROSS JOIN LATERAL jsonb_array_elements(x.emails) e
               CROSS JOIN LATERAL regexp_split_to_table(lower(e->>'email'), '\s*[;,]\s*') m
         WHERE jsonb_typeof(x.emails) = 'array' AND trim(m) IN (SELECT addr FROM a)
        UNION ALL
        SELECT trim(m), x.vendor_id FROM vendor_ext x CROSS JOIN LATERAL jsonb_array_elements(x.emails) e
               CROSS JOIN LATERAL regexp_split_to_table(lower(e->>'email'), '\s*[;,]\s*') m
         WHERE jsonb_typeof(x.emails) = 'array' AND trim(m) IN (SELECT addr FROM a)
    ) t
    WHERE t.cv_id IS NOT NULL
$function$;

-- Neue E-Mails (Posteingang und Gesendet): alle Adressen aus dem Umschlag
-- (Von, An, Cc …) den Kunden/Lieferanten zuordnen (cv_ids_by_email) und die
-- offenen Kontakthistorien benachrichtigen. Gibt die Anzahl betroffener
-- Kunden/Lieferanten zurück.
CREATE OR REPLACE FUNCTION contact_history_email_notify(p_addresses TEXT[]) RETURNS INTEGER AS $$
DECLARE
    v_ids INTEGER[];
BEGIN
    SELECT array_agg(DISTINCT cv_id) INTO v_ids FROM cv_ids_by_email(p_addresses);
    PERFORM contact_history_notify('email', v_ids);
    RETURN COALESCE(cardinality(v_ids), 0);
END;
$$ LANGUAGE plpgsql;

-- ============================================================================
-- AUFTRAGSBESTÄTIGUNG
-- ============================================================================
-- Ein Verkaufsauftrag ist Auftragseingang (oe.record_type sales_order_intake)
-- oder bestätigt (sales_order). Wie, wann und von wem bestätigt wurde, steht in
-- oe_confirmation_oserp — mit dem Betrag zum Zeitpunkt der Bestätigung, damit
-- die Auftragsmaske einen späteren Anstieg anzeigen kann. Dieselbe Tabelle hält
-- die Vorschläge der KI: Anrufe, WhatsApp und E-Mails von Kunden mit offenem
-- Auftragseingang landen in oe_confirmation_queue_oserp, der Dienst
-- oserp-auftragsbestaetigung (backend/cli/auftragsbestaetigung.php) liest bzw.
-- hört sie ab und legt bei einer erkannten Zusage oder Absage einen Vorschlag
-- an. Bestätigt wird erst per Klick — im Modus „auto“ nur eindeutige Zusagen
-- (ein offener Auftrag, keine Bedingung, hohe Sicherheit) selbst.
-- Schalter: defaults_oserp.order_confirm_ai (off | suggest | auto) und
-- order_confirm_ai_days (Auftragseingänge der letzten n Tage, Vorgabe 60).

-- status:  suggested (Vorschlag der KI) | confirmed | revoked (zurückgenommen) | dismissed (Vorschlag verworfen)
-- intent:  accept (Zusage) | decline (Absage) — Absagen gibt es nur als Vorschlag
-- source:  manual (von Hand erfasst) | ai (aus einem Vorschlag; employee_id NULL = automatisch bestätigt)
-- channel: phone | email | whatsapp | visit (vor Ort) | signature | portal | other
CREATE TABLE IF NOT EXISTS oe_confirmation_oserp
(
    id          integer NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    oe_id       integer NOT NULL REFERENCES oe (id) ON DELETE CASCADE,
    status      text NOT NULL DEFAULT 'confirmed',
    intent      text NOT NULL DEFAULT 'accept',
    source      text NOT NULL DEFAULT 'manual',
    channel     text NOT NULL DEFAULT 'other',
    source_ref  text,
    quote       text,
    note        text,
    conditions  text,
    confidence  numeric(4,3),
    amount      numeric(15,5),
    netamount   numeric(15,5),
    agreed_at   timestamptz NOT NULL DEFAULT now(),
    employee_id integer REFERENCES employee (id) ON DELETE SET NULL,
    created     timestamptz NOT NULL DEFAULT now(),
    decided_at  timestamptz,
    decided_by  integer REFERENCES employee (id) ON DELETE SET NULL,
    revoked_at  timestamptz,
    revoked_by  integer REFERENCES employee (id) ON DELETE SET NULL,
    -- (oe_id, id) ist ohnehin eindeutig — die Bedingung liefert den Index für die Suche je Auftrag
    CONSTRAINT oe_confirmation_oserp_oe_key UNIQUE (oe_id, id),
    CONSTRAINT oe_confirmation_oserp_status_check  CHECK (status IN ('suggested', 'confirmed', 'revoked', 'dismissed')),
    CONSTRAINT oe_confirmation_oserp_intent_check  CHECK (intent IN ('accept', 'decline')),
    CONSTRAINT oe_confirmation_oserp_source_check  CHECK (source IN ('manual', 'ai')),
    CONSTRAINT oe_confirmation_oserp_channel_check CHECK (channel IN ('phone', 'email', 'whatsapp', 'visit', 'signature', 'portal', 'other'))
);

COMMENT ON TABLE  oe_confirmation_oserp            IS 'Auftragsbestätigung: wie/wann/von wem ein Verkaufsauftrag bestätigt wurde, dazu KI-Vorschläge';
COMMENT ON COLUMN oe_confirmation_oserp.source_ref IS 'Quelle des Vorschlags: whatsapp_messages.id, unique_call_id bzw. Postfach|UID der E-Mail';
COMMENT ON COLUMN oe_confirmation_oserp.quote      IS 'Wörtliche Zusage/Absage des Kunden (bei Vorschlägen von der KI zitiert)';
COMMENT ON COLUMN oe_confirmation_oserp.conditions IS 'Bedingung des Kunden, z. B. „nicht über 800 €“ — verhindert die automatische Bestätigung';
COMMENT ON COLUMN oe_confirmation_oserp.amount     IS 'Bruttobetrag des Auftrags zum Zeitpunkt der Bestätigung';

-- Warteschlange der Erkennung. status: new | done | skipped | error.
-- Anrufe kommen ohne Inhalt — der Dienst wartet auf die Aufnahme (next_try).
CREATE TABLE IF NOT EXISTS oe_confirmation_queue_oserp
(
    id          integer NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    channel     text NOT NULL,
    source_ref  text NOT NULL,
    customer_id integer NOT NULL,
    received_at timestamptz NOT NULL DEFAULT now(),
    subject     text,
    content     text,
    media_path  text,
    status      text NOT NULL DEFAULT 'new',
    attempts    integer NOT NULL DEFAULT 0,
    next_try    timestamptz,
    result      jsonb,
    error       text,
    created     timestamptz NOT NULL DEFAULT now(),
    processed   timestamptz,
    CONSTRAINT oe_confirmation_queue_oserp_source_key UNIQUE (channel, source_ref),
    CONSTRAINT oe_confirmation_queue_oserp_status_key UNIQUE (status, id),
    CONSTRAINT oe_confirmation_queue_oserp_status_check  CHECK (status IN ('new', 'done', 'skipped', 'error')),
    CONSTRAINT oe_confirmation_queue_oserp_channel_check CHECK (channel IN ('phone', 'email', 'whatsapp'))
);

COMMENT ON TABLE  oe_confirmation_queue_oserp            IS 'Auftragsbestätigung: eingegangene Nachrichten/Anrufe, die die KI auf eine Zusage prüft';
COMMENT ON COLUMN oe_confirmation_queue_oserp.media_path IS 'WhatsApp-Sprachnachricht, relativ zu backend/data/<db>';

-- Modus der Erkennung: off | suggest | auto
CREATE OR REPLACE FUNCTION oe_confirmation_mode()
    RETURNS text
    LANGUAGE sql
    STABLE
AS $function$
    SELECT COALESCE((SELECT CASE WHEN value IN ('suggest', 'auto') THEN value END
                       FROM defaults_oserp WHERE key = 'order_confirm_ai'), 'off')
$function$;

-- Offene Auftragseingänge eines Kunden zum Zeitpunkt p_before: angelegt bis
-- dahin, nicht geschlossen, noch nicht berechnet (OSERP schließt einen Auftrag
-- beim Umwandeln in die Rechnung nicht — eine erledigte Arbeit ist kein offener
-- Auftrag) und jünger als order_confirm_ai_days (1–3650, Vorgabe 60) — nur auf
-- sie bezieht die KI eine Zusage.
-- Rückgabe: [{id, ordnumber, transdate, amount, netamount, description, items[]}], neueste zuerst
CREATE OR REPLACE FUNCTION oe_confirmation_candidates(p_customer_id integer, p_before timestamptz)
    RETURNS json
    LANGUAGE sql
    STABLE
AS $function$
    SELECT COALESCE(json_agg(json_build_object(
               'id', o.id, 'ordnumber', o.ordnumber, 'transdate', o.transdate,
               'amount', o.amount, 'netamount', o.netamount,
               'description', NULLIF(o.transaction_description, ''),
               'items', (SELECT COALESCE(json_agg(i.description ORDER BY i.position), '[]'::json)
                           FROM (SELECT description, position FROM orderitems
                                  WHERE trans_id = o.id ORDER BY position LIMIT 8) i)
           ) ORDER BY o.transdate DESC, o.id DESC), '[]'::json)
      FROM oe o
     WHERE o.customer_id = p_customer_id
       AND oe_record_type(o) = 'sales_order_intake'
       AND NOT COALESCE(o.closed, FALSE)
       AND o.itime::timestamptz <= COALESCE(p_before, now())
       AND o.transdate >= CURRENT_DATE - LEAST(GREATEST(COALESCE(
               (SELECT NULLIF(regexp_replace(value, '[^0-9]', '', 'g'), '')::numeric
                  FROM defaults_oserp WHERE key = 'order_confirm_ai_days'), 60), 1), 3650)::int
       AND (oe_invoice_status(o.id)->>'state') IS DISTINCT FROM 'invoiced'
$function$;

-- Offene Auftragseingänge jetzt (Einreihen, E-Mail-Vorauswahl)
CREATE OR REPLACE FUNCTION oe_confirmation_candidates(p_customer_id integer)
    RETURNS json
    LANGUAGE sql
    STABLE
AS $function$
    SELECT oe_confirmation_candidates(p_customer_id, now())
$function$;

-- Bestätigungsstand eines Verkaufsauftrags (NULL bei anderen Belegen):
--   confirmed     bestätigt (record_type sales_order)
--   amount        aktueller Bruttobetrag
--   confirmation  letzte gültige Bestätigung {id, channel, agreed_at, quote, note, conditions,
--                 amount, source, source_ref, auto, employee_name, decided_at} oder NULL
--                 (bestätigt, aber nicht erfasst — z. B. von früher)
--   suggestions   offene Vorschläge der KI [{id, intent, channel, agreed_at, quote,
--                 conditions, confidence, source_ref}], neueste zuerst
CREATE OR REPLACE FUNCTION oe_confirmation_status(p_oe_id integer)
    RETURNS json
    LANGUAGE sql
    STABLE
AS $function$
    SELECT json_build_object(
        'confirmed', oe_record_type(o) = 'sales_order',
        'amount', o.amount,
        'confirmation', (
            SELECT json_build_object(
                       'id', c.id, 'channel', c.channel, 'agreed_at', c.agreed_at,
                       'quote', c.quote, 'note', c.note, 'conditions', c.conditions,
                       'amount', c.amount, 'source', c.source, 'source_ref', c.source_ref,
                       'auto', c.source = 'ai' AND c.employee_id IS NULL,
                       'employee_name', e.name, 'decided_at', c.decided_at)
              FROM oe_confirmation_oserp c
              LEFT JOIN employee e ON e.id = c.employee_id
             WHERE c.oe_id = o.id AND c.status = 'confirmed' AND oe_record_type(o) = 'sales_order'
             ORDER BY c.decided_at DESC NULLS LAST, c.id DESC
             LIMIT 1),
        'suggestions', (
            SELECT COALESCE(json_agg(json_build_object(
                       'id', s.id, 'intent', s.intent, 'channel', s.channel, 'agreed_at', s.agreed_at,
                       'quote', s.quote, 'conditions', s.conditions, 'confidence', s.confidence,
                       'source_ref', s.source_ref
                   ) ORDER BY s.agreed_at DESC, s.id DESC), '[]'::json)
              FROM oe_confirmation_oserp s
             WHERE s.oe_id = o.id AND s.status = 'suggested')
    )
      FROM oe o
     WHERE o.id = p_oe_id
       AND oe_record_type(o) IN ('sales_order', 'sales_order_intake')
$function$;

-- Bestätigen (p_confirmed) oder zurücknehmen. Bestätigen legt einen Eintrag mit
-- Kanal, Zeitpunkt und aktuellem Betrag an — oder übernimmt den Vorschlag
-- p_suggestion_id samt Zitat und dem Betrag zum Zeitpunkt der Kundennachricht;
-- alle weiteren offenen Vorschläge (auch Absagen) sind damit entschieden. Ist der Auftrag schon bestätigt, wird neu bestätigt (etwa nach einer
-- Preiserhöhung), die alte Bestätigung bleibt als Verlauf stehen. Zurücknehmen
-- markiert alle Bestätigungen als revoked. Rückgabe: oe_confirmation_status,
-- bei Fehlern {error: OE_NOT_FOUND | NOT_SALES_ORDER | SUGGESTION_NOT_FOUND}.
CREATE OR REPLACE FUNCTION oe_confirm(
    p_oe_id         integer,
    p_confirmed     boolean,
    p_employee_id   integer,
    p_channel       text DEFAULT NULL,
    p_agreed_at     timestamptz DEFAULT NULL,
    p_note          text DEFAULT NULL,
    p_suggestion_id integer DEFAULT NULL
) RETURNS json AS $$
DECLARE
    v_type   text;
    v_amount numeric;
    v_net    numeric;
BEGIN
    SELECT oe_record_type(oe), COALESCE(amount, 0), COALESCE(netamount, 0) INTO v_type, v_amount, v_net
      FROM oe WHERE id = p_oe_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN json_build_object('error', 'OE_NOT_FOUND');
    END IF;
    IF v_type NOT IN ('sales_order', 'sales_order_intake') THEN
        RETURN json_build_object('error', 'NOT_SALES_ORDER');
    END IF;

    IF p_confirmed THEN
        IF p_suggestion_id IS NOT NULL THEN
            UPDATE oe_confirmation_oserp
               SET status = 'confirmed', employee_id = p_employee_id, decided_by = p_employee_id, decided_at = now(),
                   amount = COALESCE(amount, v_amount), netamount = COALESCE(netamount, v_net),
                   note = COALESCE(NULLIF(trim(p_note), ''), note)
             WHERE id = p_suggestion_id AND oe_id = p_oe_id AND status = 'suggested' AND intent = 'accept';
            IF NOT FOUND THEN
                RETURN json_build_object('error', 'SUGGESTION_NOT_FOUND');
            END IF;
        ELSE
            INSERT INTO oe_confirmation_oserp (oe_id, status, source, channel, agreed_at, note, amount, netamount, employee_id, decided_by, decided_at)
            VALUES (p_oe_id, 'confirmed', 'manual',
                    CASE WHEN p_channel IN ('phone', 'email', 'whatsapp', 'visit', 'signature', 'portal') THEN p_channel ELSE 'other' END,
                    COALESCE(p_agreed_at, now()), NULLIF(trim(p_note), ''), v_amount, v_net, p_employee_id, p_employee_id, now());
        END IF;
        UPDATE oe_confirmation_oserp
           SET status = 'dismissed', decided_by = p_employee_id, decided_at = now()
         WHERE oe_id = p_oe_id AND status = 'suggested';
        IF v_type <> 'sales_order' THEN
            UPDATE oe SET record_type = 'sales_order' WHERE id = p_oe_id;
        END IF;
    ELSE
        UPDATE oe_confirmation_oserp
           SET status = 'revoked', revoked_by = p_employee_id, revoked_at = now()
         WHERE oe_id = p_oe_id AND status = 'confirmed';
        IF v_type <> 'sales_order_intake' THEN
            UPDATE oe SET record_type = 'sales_order_intake' WHERE id = p_oe_id;
        END IF;
    END IF;

    RETURN oe_confirmation_status(p_oe_id);
END;
$$ LANGUAGE plpgsql;

-- Vorschlag verwerfen (Zusage war keine) bzw. Absage zur Kenntnis nehmen.
-- Rückgabe: oe_confirmation_status des Auftrags oder {error: SUGGESTION_NOT_FOUND}
CREATE OR REPLACE FUNCTION oe_confirmation_dismiss(p_id integer, p_employee_id integer) RETURNS json AS $$
DECLARE
    v_oe_id integer;
BEGIN
    UPDATE oe_confirmation_oserp
       SET status = 'dismissed', decided_by = p_employee_id, decided_at = now()
     WHERE id = p_id AND status = 'suggested'
    RETURNING oe_id INTO v_oe_id;
    IF NOT FOUND THEN
        RETURN json_build_object('error', 'SUGGESTION_NOT_FOUND');
    END IF;
    RETURN oe_confirmation_status(v_oe_id);
END;
$$ LANGUAGE plpgsql;

-- Ergebnis der KI für einen Eintrag der Warteschlange übernehmen: Vorschlag
-- anlegen oder — Modus auto, eindeutige Zusage ohne Bedingung, Sicherheit ab
-- 0,9, nur ein offener Auftrag und per WhatsApp oder Anruf — gleich bestätigen.
-- E-Mails bestätigen nie selbst: der Absender einer E-Mail ist fälschbar, und
-- eine gemeinsame Adresse kann zu mehreren Kunden gehören. Der Auftrag muss zu
-- den offenen Auftragseingängen des Kunden beim Eingang der Nachricht gehören.
-- Der Betrag wird schon hier festgehalten: zugesagt hat der Kunde zu diesem
-- Stand. Rückgabe: suggested | confirmed | ignored
CREATE OR REPLACE FUNCTION oe_confirmation_suggest(
    p_queue_id   integer,
    p_oe_id      integer,
    p_intent     text,
    p_quote      text,
    p_conditions text,
    p_confidence numeric
) RETURNS text AS $$
DECLARE
    q           oe_confirmation_queue_oserp%ROWTYPE;
    v_open      integer[];
    v_amount    numeric;
    v_net       numeric;
    v_auto      boolean;
BEGIN
    SELECT * INTO q FROM oe_confirmation_queue_oserp WHERE id = p_queue_id;
    IF NOT FOUND OR p_intent NOT IN ('accept', 'decline') THEN
        RETURN 'ignored';
    END IF;
    SELECT array_agg((c->>'id')::int) INTO v_open
      FROM json_array_elements(oe_confirmation_candidates(q.customer_id, q.received_at)) c;
    IF NOT (p_oe_id = ANY (COALESCE(v_open, '{}'))) THEN
        RETURN 'ignored';
    END IF;
    -- Dieselbe Nachricht schlägt für denselben Auftrag nur einmal vor
    IF EXISTS (SELECT 1 FROM oe_confirmation_oserp
                WHERE oe_id = p_oe_id AND source = 'ai' AND source_ref = q.source_ref AND channel = q.channel) THEN
        RETURN 'ignored';
    END IF;

    v_auto := oe_confirmation_mode() = 'auto'
              AND p_intent = 'accept'
              AND COALESCE(trim(p_conditions), '') = ''
              AND COALESCE(p_confidence, 0) >= 0.9
              AND cardinality(v_open) = 1
              AND q.channel IN ('whatsapp', 'phone');

    SELECT COALESCE(amount, 0), COALESCE(netamount, 0) INTO v_amount, v_net FROM oe WHERE id = p_oe_id FOR UPDATE;
    INSERT INTO oe_confirmation_oserp (oe_id, status, intent, source, channel, source_ref, quote, conditions,
                                       confidence, agreed_at, amount, netamount, decided_at)
    VALUES (p_oe_id, CASE WHEN v_auto THEN 'confirmed' ELSE 'suggested' END, p_intent, 'ai', q.channel, q.source_ref,
            NULLIF(trim(p_quote), ''), NULLIF(trim(p_conditions), ''), p_confidence, q.received_at,
            v_amount, v_net, CASE WHEN v_auto THEN now() END);
    IF v_auto THEN
        -- Wie beim Bestätigen von Hand: übrige offene Vorschläge sind entschieden
        UPDATE oe_confirmation_oserp SET status = 'dismissed', decided_at = now()
         WHERE oe_id = p_oe_id AND status = 'suggested';
        UPDATE oe SET record_type = 'sales_order' WHERE id = p_oe_id;
        RETURN 'confirmed';
    END IF;
    RETURN 'suggested';
END;
$$ LANGUAGE plpgsql;

-- Eingang in die Warteschlange stellen — nur wenn die Erkennung an ist und der
-- Kunde einen offenen Auftragseingang hat. Meldet dem Dienst per pg_notify.
CREATE OR REPLACE FUNCTION oe_confirmation_enqueue(
    p_channel     text,
    p_source_ref  text,
    p_customer_id integer,
    p_received_at timestamptz,
    p_subject     text,
    p_content     text,
    p_media_path  text
) RETURNS boolean AS $$
DECLARE
    v_id integer;
BEGIN
    IF p_customer_id IS NULL OR p_source_ref IS NULL OR oe_confirmation_mode() = 'off'
       OR json_array_length(oe_confirmation_candidates(p_customer_id)) = 0 THEN
        RETURN FALSE;
    END IF;
    INSERT INTO oe_confirmation_queue_oserp (channel, source_ref, customer_id, received_at, subject, content, media_path)
    VALUES (p_channel, p_source_ref, p_customer_id, COALESCE(p_received_at, now()), p_subject, p_content, p_media_path)
    ON CONFLICT (channel, source_ref) DO NOTHING
    RETURNING id INTO v_id;
    IF v_id IS NOT NULL THEN
        PERFORM pg_notify('order_confirm_queue', v_id::text);
    END IF;
    RETURN v_id IS NOT NULL;
END;
$$ LANGUAGE plpgsql;

-- E-Mail-Eingang (backend/cli/email-eingang.php): welche Absender gehören zu
-- Kunden mit offenem Auftragseingang? Nur deren Nachrichten lädt der Dienst
-- vollständig. Leer, wenn die Erkennung aus ist.
CREATE OR REPLACE FUNCTION oe_confirmation_email_wanted(p_addresses text[])
    RETURNS text[]
    LANGUAGE sql
    STABLE
AS $function$
    SELECT COALESCE(array_agg(DISTINCT m.addr), '{}')
      FROM cv_ids_by_email(p_addresses) m
     WHERE oe_confirmation_mode() <> 'off'
       AND json_array_length(oe_confirmation_candidates(m.cv_id)) > 0
$function$;

-- E-Mail in die Warteschlange — je zugeordnetem Kunden ein Eintrag.
-- p_ref: Postfach|UID. Rückgabe: Anzahl neuer Einträge
CREATE OR REPLACE FUNCTION oe_confirmation_email_enqueue(
    p_from        text,
    p_ref         text,
    p_received_at timestamptz,
    p_subject     text,
    p_body        text
) RETURNS integer AS $$
DECLARE
    v_cv    integer;
    v_count integer := 0;
BEGIN
    FOR v_cv IN SELECT DISTINCT cv_id FROM cv_ids_by_email(ARRAY[p_from]) LOOP
        IF oe_confirmation_enqueue('email', p_ref || '#' || v_cv, v_cv, p_received_at, p_subject, p_body, NULL) THEN
            v_count := v_count + 1;
        END IF;
    END LOOP;
    RETURN v_count;
END;
$$ LANGUAGE plpgsql;

-- WhatsApp: eingehende Texte, Antwortknöpfe und Sprachnachrichten. Ohne
-- customer_id über die Rufnummer zuordnen (suchenummer, Ansprechpersonen →
-- ihr Kunde). Ein Fehler hier darf den Eingang nie verhindern.
CREATE OR REPLACE FUNCTION oe_confirmation_whatsapp_enqueue() RETURNS trigger AS $$
DECLARE
    v_cv integer := NEW.customer_id;
    r    record;
BEGIN
    IF NEW.direction <> 'I' OR NEW.message_type NOT IN ('text', 'interactive', 'button', 'audio')
       OR oe_confirmation_mode() = 'off' THEN
        RETURN NEW;
    END IF;
    BEGIN
        IF v_cv IS NULL THEN
            r := suchenummer(NEW.phone_number);
            IF r.typ = 'C' THEN
                v_cv := r.id;
            ELSIF r.typ = 'K' THEN
                SELECT cp_cv_id INTO v_cv FROM contacts WHERE cp_id = r.id;
            END IF;
        END IF;
        -- Sprachnachricht: message_text ist nur der Platzhalter „[Sprachnachricht]“ —
        -- ohne Inhalt schreibt der Dienst die Aufnahme mit
        PERFORM oe_confirmation_enqueue('whatsapp', NEW.id::text, v_cv, NEW.itime, NULL,
            CASE WHEN NEW.message_type = 'audio' THEN NULL
                 ELSE COALESCE(NULLIF(NEW.message_text, ''), NULLIF(NEW.media_caption, '')) END,
            CASE WHEN NEW.message_type = 'audio' THEN NEW.media_url END);
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'oe_confirmation_whatsapp_enqueue: %', SQLERRM;
    END;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Anrufe (callin/callout): der Kunde selbst (typ C) oder eine seiner
-- Ansprechpersonen (typ K). Der Dienst wartet auf die Aufnahme und überspringt
-- nicht angenommene Anrufe.
CREATE OR REPLACE FUNCTION oe_confirmation_call_enqueue() RETURNS trigger AS $$
DECLARE
    v_cv integer;
BEGIN
    IF NEW.crmti_caller_typ NOT IN ('C', 'K') OR oe_confirmation_mode() = 'off' THEN
        RETURN NEW;
    END IF;
    BEGIN
        IF NEW.crmti_caller_typ = 'C' THEN
            v_cv := NEW.crmti_caller_id;
        ELSE
            SELECT cp_cv_id INTO v_cv FROM contacts WHERE cp_id = NEW.crmti_caller_id;
        END IF;
        PERFORM oe_confirmation_enqueue('phone', COALESCE(NULLIF(NEW.unique_call_id, ''), 'crmti:' || NEW.crmti_id),
            v_cv, NEW.crmti_init_time, NULL, NULL, NULL);
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'oe_confirmation_call_enqueue: %', SQLERRM;
    END;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Änderungen an Bestätigungen/Vorschlägen: Auftragsmaske (faktura_change wie
-- bei oe) und Kontakthistorie des Kunden live aktualisieren
CREATE OR REPLACE FUNCTION notify_oe_confirmation() RETURNS trigger AS $$
DECLARE
    v_oe_id integer := COALESCE(NEW.oe_id, OLD.oe_id);
BEGIN
    PERFORM pg_notify('faktura_change', json_build_object('action', TG_OP, 'table', 'oe', 'id', v_oe_id)::TEXT);
    PERFORM contact_history_notify('confirmation', (SELECT ARRAY[customer_id] FROM oe WHERE id = v_oe_id));
    RETURN COALESCE(NEW, OLD);
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'whatsapp_messages_order_confirm') THEN
        CREATE TRIGGER whatsapp_messages_order_confirm
            AFTER INSERT ON whatsapp_messages
            FOR EACH ROW EXECUTE FUNCTION oe_confirmation_whatsapp_enqueue();
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'crmti_order_confirm') THEN
        CREATE TRIGGER crmti_order_confirm
            AFTER INSERT ON crmti
            FOR EACH ROW EXECUTE FUNCTION oe_confirmation_call_enqueue();
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'oe_confirmation_oserp_notify') THEN
        CREATE TRIGGER oe_confirmation_oserp_notify
            AFTER INSERT OR UPDATE OR DELETE ON oe_confirmation_oserp
            FOR EACH ROW EXECUTE FUNCTION notify_oe_confirmation();
    END IF;
END $$;

-- ============================================================================
-- USt-IdNr.-BESTÄTIGUNG (eVatR / VIES) — Nachweis nach § 18e UStG
-- ============================================================================
-- Jede Bestätigungsabfrage wird vollständig protokolliert: Anfrage, Antwort
-- des BZSt (qualifiziert: Vergleichsergebnisse A/B/C/D zu Name, Ort, PLZ,
-- Straße) bzw. von VIES (Konsultationsnummer). Die Kurzfassung der letzten
-- Prüfung liegt in customer_ext.ustid_check / vendor_ext.ustid_check und
-- erscheint in der Kundenmaske. Das Protokoll wird nie über die Oberfläche
-- gelöscht — es ist der Nachweis gegenüber dem Finanzamt.
CREATE TABLE IF NOT EXISTS ustid_check_log (
    id              SERIAL PRIMARY KEY,
    cv_id           INTEGER,                         -- customer.id bzw. vendor.id (NULL: noch nicht gespeicherter Stamm)
    src             CHAR(1) NOT NULL DEFAULT 'C'     -- C = Kunde, V = Lieferant
                    CHECK (src IN ('C', 'V')),
    ustid           TEXT NOT NULL,                   -- geprüfte USt-IdNr. (bereinigt)
    own_ustid       TEXT,                            -- anfragende USt-IdNr. (defaults.co_ustid)
    service         VARCHAR(10) NOT NULL             -- evatr | vies
                    CHECK (service IN ('evatr', 'vies')),
    qualified       BOOLEAN NOT NULL DEFAULT false,  -- Name/Ort mitgeprüft
    valid           BOOLEAN,                         -- NULL: Dienst hat nicht geantwortet
    status          TEXT,                            -- evatr-0000 … bzw. VIES-Fehlercode
    request         JSONB NOT NULL,                  -- gesendete Felder
    response        JSONB,                           -- vollständige Antwort
    employee_id     INTEGER,                         -- wer geprüft hat
    login           TEXT,
    itime           TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_ustid_check_log_cv ON ustid_check_log(src, cv_id, itime DESC);

COMMENT ON TABLE ustid_check_log IS 'Nachweis aller USt-IdNr.-Bestätigungsabfragen (eVatR qualifiziert / VIES) — nicht löschbar über die Oberfläche';

-- ============================================================================
-- SQL-WERKZEUG (Developer-Tools): Freigabe und Protokoll
-- ============================================================================
-- Das SQL-Werkzeug ist standardmäßig AUS (developer_sql_tool_enabled = 0) und
-- auch eingeschaltet nur für Systemadministratoren erreichbar. Jede Ausführung
-- — auch abgewiesene und fehlgeschlagene — landet in sql_tool_log. Die Tabelle
-- ist reines Audit: kein DELETE über die API, nur Lesen für Administratoren.
INSERT INTO defaults_oserp (key, value) VALUES ('developer_sql_tool_enabled', '0')
ON CONFLICT (key) DO NOTHING;

CREATE TABLE IF NOT EXISTS sql_tool_log (
    id              SERIAL PRIMARY KEY,
    user_id         INTEGER,                         -- auth.user.id
    login           TEXT,
    action          VARCHAR(30) NOT NULL,            -- executeSql | updateTableRow | deleteTableRow | denied
    database_type   VARCHAR(20) NOT NULL DEFAULT 'company',
    statement       TEXT,                            -- ausgeführtes SQL (bei Änderungen inkl. Parametern)
    success         BOOLEAN NOT NULL DEFAULT false,
    error           TEXT,                            -- Fehlermeldung oder Ablehnungsgrund
    row_count       INTEGER,
    execution_ms    NUMERIC(10,2),
    ip              TEXT,
    itime           TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_sql_tool_log_itime ON sql_tool_log(itime DESC);

COMMENT ON TABLE sql_tool_log IS 'Audit-Protokoll des SQL-Werkzeugs: jede Ausführung, Ablehnung und jeder Fehler mit Benutzer und IP';

-- ============================================================================
-- EXTERNE KI (Cloud) — zentraler Schalter
-- ============================================================================
-- ai_external_enabled schaltet alle Aufrufe an die Anthropic-API ab (resolveAiModel()
-- wirft AI_EXTERNAL_DISABLED). Bestehende Installationen mit hinterlegtem Schlüssel
-- bleiben eingeschaltet, neue Installationen starten AUS — Cloud-KI ist Opt-in.
INSERT INTO defaults_oserp (key, value)
SELECT 'ai_external_enabled',
       CASE WHEN EXISTS (SELECT 1 FROM defaults_oserp
                          WHERE key = 'anthropic_api_key' AND btrim(COALESCE(value, '')) <> '')
            THEN '1' ELSE '0' END
ON CONFLICT (key) DO NOTHING;

-- ============================================================================
-- RUNDSCHREIBEN (Kontakt → Rundschreiben)
-- ============================================================================
-- Eine Nachricht an viele Kunden/Lieferanten (höchstens 300 je Rundschreiben)
-- über Telegram, WhatsApp oder E-Mail. Verteiler sind gespeicherte Empfänger-
-- listen und wiederverwendbar; jedes Rundschreiben hält seine eigenen Empfänger
-- mit Kanal, Ziel und Versandstatus. Der Versand läuft in Etappen (Hintergrund,
-- backend/cli/mailings.php), damit weder Meta noch Telegram die Nummer sperren
-- und WhatsApp nur im kostenlosen 24-Stunden-Fenster oder bewusst per Vorlage
-- genutzt wird.

CREATE TABLE IF NOT EXISTS mailing_lists (
    id          INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name        TEXT NOT NULL,
    description TEXT,
    criteria    JSONB,
    employee_id INTEGER,
    itime       TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    mtime       TIMESTAMPTZ
);

COMMENT ON TABLE mailing_lists IS 'Verteiler für Rundschreiben: benannte, wiederverwendbare Empfängerlisten';
COMMENT ON COLUMN mailing_lists.criteria IS 'Dynamischer Verteiler: Vorschlagskriterien {src, business_id, months, city, channel}; Mitglieder werden beim Laden und beim Versandstart neu ermittelt. NULL = feste Liste';

CREATE TABLE IF NOT EXISTS mailing_list_members (
    id              INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    mailing_list_id INTEGER NOT NULL REFERENCES mailing_lists(id) ON DELETE CASCADE,
    cv_src          CHAR(1) NOT NULL,
    cv_id           INTEGER NOT NULL,
    itime           TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT mailing_list_members_unique UNIQUE (mailing_list_id, cv_src, cv_id)
);

COMMENT ON TABLE mailing_list_members IS 'Mitglieder eines Verteilers (C = Kunde, V = Lieferant)';

CREATE TABLE IF NOT EXISTS mailings (
    id                   INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    title                TEXT NOT NULL,
    subject              TEXT,
    body_text            TEXT,
    body_html            TEXT,
    channels             JSONB NOT NULL DEFAULT '["whatsapp","telegram","sms"]'::jsonb,
    whatsapp_template_id INTEGER,
    email_mode           TEXT NOT NULL DEFAULT 'always',
    letter_mode          TEXT NOT NULL DEFAULT 'off',
    list_ids             JSONB NOT NULL DEFAULT '[]'::jsonb,
    batch_size           INTEGER NOT NULL DEFAULT 20,
    batch_pause_minutes  INTEGER NOT NULL DEFAULT 10,
    send_from            TIME NOT NULL DEFAULT '09:00',
    send_until           TIME NOT NULL DEFAULT '20:00',
    status               TEXT NOT NULL DEFAULT 'draft',
    mailing_list_id      INTEGER,
    next_batch_at        TIMESTAMPTZ,
    started_at           TIMESTAMPTZ,
    finished_at          TIMESTAMPTZ,
    last_error           TEXT,
    employee_id          INTEGER,
    itime                TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    mtime                TIMESTAMPTZ
);

COMMENT ON TABLE mailings IS 'Rundschreiben: Nachricht, Kanalreihenfolge, Etappen und Versandstatus';
COMMENT ON COLUMN mailings.channels IS 'Messenger in Prioritätsreihenfolge, z. B. ["whatsapp","telegram","sms"]; je Empfänger gilt der erste verfügbare – gelernter Kanal zuerst, unbestätigte WhatsApp-Nummer zuletzt; scheitert ein Messenger, springt der nächste ein';
COMMENT ON COLUMN mailings.email_mode IS 'always = E-Mail zusätzlich an alle mit Adresse | fallback = nur ohne erreichbaren Messenger | off';
COMMENT ON COLUMN mailings.list_ids IS 'Gewählte Verteiler (mailing_lists.id) als Quellen der Empfängerliste';
COMMENT ON COLUMN mailings.letter_mode IS 'E-Brief über den Postdienst: off | fallback = nur wer sonst nicht erreichbar ist | always = zusätzlich an alle mit Postanschrift';
COMMENT ON COLUMN mailings.whatsapp_template_id IS 'Genehmigte WhatsApp-Vorlage für Empfänger ohne offenes 24-Stunden-Fenster (kostenpflichtig); NULL = dann kein WhatsApp';
COMMENT ON COLUMN mailings.batch_size IS 'Nachrichten je Etappe';
COMMENT ON COLUMN mailings.batch_pause_minutes IS 'Pause zwischen zwei Etappen in Minuten';
COMMENT ON COLUMN mailings.send_from IS 'Versand nur ab dieser Uhrzeit';
COMMENT ON COLUMN mailings.send_until IS 'Versand nur bis zu dieser Uhrzeit';
COMMENT ON COLUMN mailings.status IS 'draft | running | paused | done | cancelled';
COMMENT ON COLUMN mailings.next_batch_at IS 'Frühester Zeitpunkt der nächsten Etappe';
COMMENT ON COLUMN mailings.last_error IS 'Grund einer automatischen Pause (fünf Fehler in Folge)';

CREATE TABLE IF NOT EXISTS mailing_recipients (
    id          INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    mailing_id  INTEGER NOT NULL REFERENCES mailings(id) ON DELETE CASCADE,
    cv_src      CHAR(1) NOT NULL,
    cv_id       INTEGER NOT NULL,
    origin      TEXT,
    channel     TEXT,
    target      TEXT,
    status      TEXT NOT NULL DEFAULT 'pending',
    error       TEXT,
    batch_no    INTEGER,
    reference   TEXT,
    sent_at     TIMESTAMPTZ,
    email_target    TEXT,
    email_status    TEXT,
    email_error     TEXT,
    email_reference TEXT,
    email_sent_at   TIMESTAMPTZ,
    letter_target    TEXT,
    letter_status    TEXT,
    letter_error     TEXT,
    letter_reference TEXT,
    letter_sent_at   TIMESTAMPTZ,
    itime       TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT mailing_recipients_unique UNIQUE (mailing_id, cv_src, cv_id)
);

COMMENT ON TABLE mailing_recipients IS 'Empfänger eines Rundschreibens mit gewähltem Kanal, Ziel und Versandstatus';
COMMENT ON COLUMN mailing_recipients.origin IS 'Herkunft: manual | suggest | list:<mailing_lists.id> – Verteiler lassen sich dadurch wieder abwählen';
COMMENT ON COLUMN mailing_recipients.channel IS 'telegram | whatsapp | whatsapp_template | email — festgelegt beim Start';
COMMENT ON COLUMN mailing_recipients.target IS 'Chat-ID, Rufnummer (E.164) oder E-Mail-Adresse';
COMMENT ON COLUMN mailing_recipients.status IS 'pending | sent | failed | skipped';
COMMENT ON COLUMN mailing_recipients.reference IS 'WhatsApp-Nachrichten-ID, Telegram-message_id oder email_journal.id';
COMMENT ON COLUMN mailing_recipients.email_target IS 'Zusätzliche E-Mail neben dem Messenger (email_mode = always); NULL = keine';
COMMENT ON COLUMN mailing_recipients.email_status IS 'pending | sent | failed der zusätzlichen E-Mail';
COMMENT ON COLUMN mailing_recipients.letter_target IS 'Postanschrift des zusätzlichen Briefs (letter_mode = always); NULL = keiner';
COMMENT ON COLUMN mailing_recipients.letter_reference IS 'postal_dispatches.id des zusätzlichen Briefs';

CREATE INDEX IF NOT EXISTS idx_mailing_recipients_mailing ON mailing_recipients(mailing_id, status);
CREATE INDEX IF NOT EXISTS idx_mailings_status ON mailings(status, next_batch_at);
CREATE INDEX IF NOT EXISTS idx_customer_ext_telegram ON customer_ext(telegram_chat_id) WHERE telegram_chat_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_vendor_ext_telegram ON vendor_ext(telegram_chat_id) WHERE telegram_chat_id IS NOT NULL;

-- ============================================================================
-- SMS (seven.io)
-- ============================================================================
-- Alle SMS – ein- und ausgehend – wie whatsapp_messages: Kontakt → SMS, Reiter
-- SMS in der Kundenmaske, Kontakthistorie, Rundschreiben und die automatische
-- Ausweiche, wenn eine WhatsApp nicht zugestellt werden kann. Belege und Dateien
-- gehen als Link mit: link_token öffnet die Datei unter media_url (relativ zum
-- Datenverzeichnis des Mandanten) über backend/webhook/beleg.php.

CREATE TABLE IF NOT EXISTS sms_messages (
    id INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    sms_id TEXT,
    direction CHAR(1) NOT NULL DEFAULT 'O',
    phone_number TEXT NOT NULL,
    customer_id INTEGER,
    contact_name TEXT,
    message_text TEXT,
    parts INTEGER,
    price NUMERIC(10,4),
    status TEXT NOT NULL DEFAULT 'sent',
    status_timestamp TIMESTAMPTZ,
    error_code TEXT,
    error_message TEXT,
    source TEXT NOT NULL DEFAULT 'chat',
    employee_id INTEGER,
    whatsapp_message_id INTEGER,
    whatsapp_error TEXT,
    media_url TEXT,
    media_name TEXT,
    link_token TEXT,
    link_expires TIMESTAMPTZ,
    link_opened_at TIMESTAMPTZ,
    itime TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    mtime TIMESTAMPTZ,
    hidden BOOLEAN NOT NULL DEFAULT FALSE,
    CONSTRAINT sms_messages_link_token_unique UNIQUE (link_token),
    CONSTRAINT sms_messages_whatsapp_unique UNIQUE (whatsapp_message_id)
);

COMMENT ON TABLE sms_messages IS 'SMS-Verlauf (seven.io): ein- und ausgehende SMS, auch Ausweich-SMS für nicht zustellbare WhatsApps';
COMMENT ON COLUMN sms_messages.sms_id IS 'Nachrichten-ID von seven.io (Zustellberichte), bei eingehenden die ID der Eingangsnachricht';
COMMENT ON COLUMN sms_messages.direction IS 'I=Eingehend, O=Ausgehend';
COMMENT ON COLUMN sms_messages.phone_number IS 'Rufnummer im Format +49…';
COMMENT ON COLUMN sms_messages.customer_id IS 'Kunde oder Lieferant (kivitendo teilt die id-Folge)';
COMMENT ON COLUMN sms_messages.parts IS 'Anzahl berechneter SMS-Teile';
COMMENT ON COLUMN sms_messages.price IS 'Preis laut seven.io in EUR';
COMMENT ON COLUMN sms_messages.status IS 'received, read (eingehend); pending, sent, delivered, failed (ausgehend)';
COMMENT ON COLUMN sms_messages.source IS 'chat | faktura | mailing | fallback (statt WhatsApp) | reminder';
COMMENT ON COLUMN sms_messages.employee_id IS 'Absender (Mitarbeiter), NULL bei automatischem Versand';
COMMENT ON COLUMN sms_messages.whatsapp_message_id IS 'Ausweich-SMS: whatsapp_messages.id der gescheiterten WhatsApp (verhindert doppelten Versand)';
COMMENT ON COLUMN sms_messages.whatsapp_error IS 'Ausweich-SMS: warum die WhatsApp nicht ankam';
COMMENT ON COLUMN sms_messages.media_url IS 'Mitgeschickte Datei, relativ zum Datenverzeichnis des Mandanten';
COMMENT ON COLUMN sms_messages.link_token IS 'Geheimer Teil des Links auf die Datei';
COMMENT ON COLUMN sms_messages.link_opened_at IS 'Erster Abruf des Links durch den Empfänger';

CREATE INDEX IF NOT EXISTS idx_sms_messages_phone ON sms_messages(phone_number);
CREATE INDEX IF NOT EXISTS idx_sms_messages_customer ON sms_messages(customer_id);
CREATE INDEX IF NOT EXISTS idx_sms_messages_itime ON sms_messages(itime DESC);
CREATE INDEX IF NOT EXISTS idx_sms_messages_sms_id ON sms_messages(sms_id);

-- Live-Meldungen: Kontakthistorie (contact_history_change) und Info-Leiste
-- (faktura_change mit table = sms_messages, wie die Rundschreiben). Gemeldet werden
-- eingehende SMS, Ausweich-SMS und Statuswechsel; die Nutzlast trägt bewusst kein
-- message_type, sonst hielten SSE-Abnehmer sie für eine WhatsApp.
CREATE OR REPLACE FUNCTION notify_sms_message() RETURNS trigger AS $$
BEGIN
    PERFORM contact_history_notify('sms', ARRAY[NEW.customer_id]);
    IF TG_OP = 'INSERT' AND (NEW.direction = 'I' OR NEW.source = 'fallback')
       OR TG_OP = 'UPDATE' AND NEW.status IS DISTINCT FROM OLD.status AND NEW.status = 'failed' THEN
        PERFORM pg_notify('faktura_change', json_build_object(
            'table', 'sms_messages',
            'id', NEW.id,
            'direction', NEW.direction,
            'source', NEW.source,
            'status', NEW.status,
            'customer_id', NEW.customer_id
        )::TEXT);
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'sms_messages_notify') THEN
        CREATE TRIGGER sms_messages_notify
            AFTER INSERT OR UPDATE OF status, link_opened_at ON sms_messages
            FOR EACH ROW EXECUTE FUNCTION notify_sms_message();
    END IF;
END $$;

-- Kunde/Lieferant zu einer Rufnummer (+49…): Hauptnummer, weitere Nummern aus
-- customer_ext/vendor_ext.phone_numbers und Ansprechpersonen. Verglichen werden die
-- letzten 9 Ziffern, damit 0171…, +49171… und 0049171… zusammenfinden.
-- Liefert die id (Kunde vor Lieferant) und den Namen; NULL, wenn niemand passt.
CREATE OR REPLACE FUNCTION cv_by_phone(p_phone TEXT)
    RETURNS TABLE (cv_id INTEGER, cv_src CHAR(1), cv_name TEXT)
    LANGUAGE sql
    STABLE
AS $function$
    WITH n AS (SELECT right(regexp_replace(COALESCE(p_phone, ''), '[^0-9]', '', 'g'), 9) AS tail)
    SELECT t.id, t.src, t.name FROM (
        SELECT c.id, 'C'::char(1) AS src, c.name, 1 AS prio
          FROM customer c, n
         WHERE length(n.tail) = 9 AND NOT COALESCE(c.obsolete, FALSE)
           AND (right(regexp_replace(COALESCE(c.phone, ''), '[^0-9]', '', 'g'), 9) = n.tail
                OR EXISTS (SELECT 1 FROM customer_ext x CROSS JOIN LATERAL jsonb_array_elements(
                               CASE WHEN jsonb_typeof(x.phone_numbers) = 'array' THEN x.phone_numbers ELSE '[]'::jsonb END) e
                            WHERE x.customer_id = c.id
                              AND right(regexp_replace(COALESCE(e->>'number', ''), '[^0-9]', '', 'g'), 9) = n.tail))
        UNION ALL
        SELECT v.id, 'V', v.name, 2
          FROM vendor v, n
         WHERE length(n.tail) = 9 AND NOT COALESCE(v.obsolete, FALSE)
           AND (right(regexp_replace(COALESCE(v.phone, ''), '[^0-9]', '', 'g'), 9) = n.tail
                OR EXISTS (SELECT 1 FROM vendor_ext x CROSS JOIN LATERAL jsonb_array_elements(
                               CASE WHEN jsonb_typeof(x.phone_numbers) = 'array' THEN x.phone_numbers ELSE '[]'::jsonb END) e
                            WHERE x.vendor_id = v.id
                              AND right(regexp_replace(COALESCE(e->>'number', ''), '[^0-9]', '', 'g'), 9) = n.tail))
        UNION ALL
        SELECT k.cp_cv_id, CASE WHEN EXISTS (SELECT 1 FROM vendor v WHERE v.id = k.cp_cv_id) THEN 'V' ELSE 'C' END,
               COALESCE((SELECT name FROM customer WHERE id = k.cp_cv_id), (SELECT name FROM vendor WHERE id = k.cp_cv_id)), 3
          FROM contacts k, n
         WHERE length(n.tail) = 9 AND k.cp_cv_id IS NOT NULL
           AND n.tail IN (right(regexp_replace(COALESCE(k.cp_phone1, ''), '[^0-9]', '', 'g'), 9),
                          right(regexp_replace(COALESCE(k.cp_phone2, ''), '[^0-9]', '', 'g'), 9),
                          right(regexp_replace(COALESCE(k.cp_mobile1, ''), '[^0-9]', '', 'g'), 9),
                          right(regexp_replace(COALESCE(k.cp_mobile2, ''), '[^0-9]', '', 'g'), 9))
    ) t
    ORDER BY t.prio, t.id DESC
    LIMIT 1
$function$;

-- Ausweich-SMS für nicht zustellbare WhatsApps: Vorgabe an (greift nur mit sms_api_key)
INSERT INTO defaults_oserp (key, value) VALUES ('sms_whatsapp_fallback', 'true') ON CONFLICT (key) DO NOTHING;

-- Antwort-Hinweis unter jeder SMS: Absender mit Firmennamen lassen keine Antwort
-- zu, deshalb steht der Weg zurück im Text. {telegram} wird zu t.me/<Bot>; ohne
-- eingerichteten Bot entfällt ein Hinweis mit {telegram}. Leer = kein Hinweis.
INSERT INTO defaults_oserp (key, value) VALUES ('sms_reply_hint', 'Antwort per Telegram: {telegram}') ON CONFLICT (key) DO NOTHING;

-- ============================================================================
-- TELEGRAM-KUNDENCHAT
-- ============================================================================
-- Nachrichten von Kunden und Lieferanten an den Firmen-Bot und die Antworten
-- aus OSERP (Kontakt → Telegram, Reiter Telegram, Kontakthistorie). Sprach-
-- nachrichten der Mitarbeiter bleiben Sprachnotizen der Anschlagtafel
-- (voice_notes). Kunden verknüpfen sich über den Bot (t.me/<Bot> → Rufnummer
-- teilen → customer_ext/vendor_ext.telegram_chat_id); Nachrichten vor der
-- Verknüpfung bekommen den Kunden nachträglich. Dateien liegen unter
-- data/<dbname>/telegram/ (media_url relativ zum Datenverzeichnis).

CREATE TABLE IF NOT EXISTS telegram_messages (
    id INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    chat_id TEXT NOT NULL,
    telegram_message_id BIGINT,
    direction CHAR(1) NOT NULL DEFAULT 'O',
    customer_id INTEGER,
    contact_name TEXT,
    message_type TEXT NOT NULL DEFAULT 'text',
    message_text TEXT,
    media_url TEXT,
    media_name TEXT,
    status TEXT NOT NULL DEFAULT 'sent',
    error_message TEXT,
    source TEXT NOT NULL DEFAULT 'chat',
    employee_id INTEGER,
    itime TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    mtime TIMESTAMPTZ,
    hidden BOOLEAN NOT NULL DEFAULT FALSE,
    CONSTRAINT telegram_messages_chat_msg_unique UNIQUE (chat_id, telegram_message_id)
);

COMMENT ON TABLE telegram_messages IS 'Telegram-Kundenchat: Nachrichten von Kunden/Lieferanten an den Firmen-Bot und Antworten aus OSERP';
COMMENT ON COLUMN telegram_messages.chat_id IS 'Telegram-Chat-ID des Kunden (customer_ext/vendor_ext.telegram_chat_id)';
COMMENT ON COLUMN telegram_messages.telegram_message_id IS 'message_id von Telegram, je Chat eindeutig (Doppelzustellung des Webhooks)';
COMMENT ON COLUMN telegram_messages.direction IS 'I=Eingehend, O=Ausgehend';
COMMENT ON COLUMN telegram_messages.customer_id IS 'Kunde oder Lieferant (kivitendo teilt die id-Folge); NULL bis zur Verknüpfung';
COMMENT ON COLUMN telegram_messages.contact_name IS 'Name aus dem Telegram-Profil';
COMMENT ON COLUMN telegram_messages.message_type IS 'text | photo | document | voice | audio | video | location | contact | sticker';
COMMENT ON COLUMN telegram_messages.message_text IS 'Text, Bildunterschrift oder Transkript einer Sprachnachricht';
COMMENT ON COLUMN telegram_messages.media_url IS 'Datei relativ zum Datenverzeichnis des Mandanten';
COMMENT ON COLUMN telegram_messages.status IS 'received, read (eingehend); sent, failed (ausgehend)';
COMMENT ON COLUMN telegram_messages.source IS 'chat | mailing (Rundschreiben)';
COMMENT ON COLUMN telegram_messages.employee_id IS 'Absender (Mitarbeiter), NULL bei automatischem Versand';

CREATE INDEX IF NOT EXISTS idx_telegram_messages_chat ON telegram_messages(chat_id, itime);
CREATE INDEX IF NOT EXISTS idx_telegram_messages_customer ON telegram_messages(customer_id);
CREATE INDEX IF NOT EXISTS idx_telegram_messages_itime ON telegram_messages(itime DESC);

-- Live-Meldungen wie bei SMS: Kontakthistorie (contact_history_change) und
-- Info-Leiste (faktura_change, table = telegram_messages) für eingehende
-- Nachrichten und gescheiterte Antworten.
CREATE OR REPLACE FUNCTION notify_telegram_message() RETURNS trigger AS $$
BEGIN
    PERFORM contact_history_notify('telegram', ARRAY[NEW.customer_id]);
    IF TG_OP = 'INSERT' AND NEW.direction = 'I'
       OR TG_OP = 'UPDATE' AND NEW.status IS DISTINCT FROM OLD.status AND NEW.status = 'failed' THEN
        PERFORM pg_notify('faktura_change', json_build_object(
            'table', 'telegram_messages',
            'id', NEW.id,
            'direction', NEW.direction,
            'status', NEW.status,
            'customer_id', NEW.customer_id
        )::TEXT);
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'telegram_messages_notify') THEN
        CREATE TRIGGER telegram_messages_notify
            AFTER INSERT OR UPDATE OF status, customer_id ON telegram_messages
            FOR EACH ROW EXECUTE FUNCTION notify_telegram_message();
    END IF;
END $$;

-- ============================================================================
-- VERSANDPROTOKOLL EINES BELEGS
-- ============================================================================
-- Wie und wann hat ein Beleg den Empfänger erreicht? Genutzt von der Belegkarte
-- im CRM (Spalte „Status“ je Vorgang, Kurzfassung je Kanal über
-- record_sent_summary). Die Belegmaske baut ihr sent_log in getFakturaData
-- noch selbst mit denselben Kanälen — Änderungen an beiden Stellen nachziehen,
-- bis sie ebenfalls auf record_sent_log umgestellt ist.
--
-- Kanäle:
--   email     record_links Beleg → email_journal
--   whatsapp  record_links Beleg → whatsapp_messages
--   sms       record_links Beleg → sms_messages (auch Ausweich-SMS statt WhatsApp)
--   dhl       dhl_shipments — Etiketten tragen die Belegart, unter der sie
--             erstellt wurden, deshalb alle Arten der Haupttabelle
--   post      postal_dispatches (Hybridbrief), ohne gescheiterte Einlieferungen
--   print     kivitendo-Tabelle status, eine Zeile je Druck aus printToPrinter
--
-- p_table: Haupttabelle des Belegs (oe | ar | ap | delivery_orders | reclamations)
CREATE OR REPLACE FUNCTION record_sent_log(p_table text, p_id integer)
    RETURNS TABLE (channel text, sent_at timestamptz, recipient text, subject text, status text, employee_name text)
    LANGUAGE sql
    STABLE
AS $function$
    SELECT 'email', ej.sent_on::timestamptz, ej.recipients::text, ej.subject::text, ej.status::text, e.name::text
      FROM record_links rl
      JOIN email_journal ej ON ej.id = rl.to_id
      LEFT JOIN employee e ON e.id = ej.sender_id
     WHERE rl.from_table = p_table AND rl.from_id = p_id AND rl.to_table = 'email_journal'
    UNION ALL
    SELECT 'whatsapp', wm.itime, wm.phone_number, wm.message_text, wm.status, NULL
      FROM record_links rl
      JOIN whatsapp_messages wm ON wm.id = rl.to_id
     WHERE rl.from_table = p_table AND rl.from_id = p_id AND rl.to_table = 'whatsapp_messages'
    UNION ALL
    SELECT 'sms', sm.itime, sm.phone_number, COALESCE(sm.media_name, LEFT(sm.message_text, 80)), sm.status, e.name::text
      FROM record_links rl
      JOIN sms_messages sm ON sm.id = rl.to_id
      LEFT JOIN employee e ON e.id = sm.employee_id
     WHERE rl.from_table = p_table AND rl.from_id = p_id AND rl.to_table = 'sms_messages'
    UNION ALL
    SELECT 'dhl', ds.created_at::timestamptz, ds.shipment_no, ds.product, 'sent', e.name::text
      FROM dhl_shipments ds
      LEFT JOIN employee e ON e.id = ds.created_by
     WHERE ds.record_id = p_id
       AND ds.record_type = ANY (CASE p_table
               WHEN 'oe'              THEN ARRAY['order', 'quotation', 'purchase_order', 'request_quotation']
               WHEN 'ar'              THEN ARRAY['invoice', 'credit_note', 'invoice_storno']
               WHEN 'ap'              THEN ARRAY['purchase_invoice']
               WHEN 'delivery_orders' THEN ARRAY['delivery_order', 'purchase_delivery_order']
               ELSE ARRAY[]::text[] END)
    UNION ALL
    SELECT 'post', COALESCE(pd.sent_at, pd.itime)::timestamptz, pd.recipient_name,
           concat_ws(' · ', pd.filename, pd.tracking_code), pd.status, e.name::text
      FROM postal_dispatches pd
      LEFT JOIN employee e ON e.id = pd.employee_id
     WHERE pd.record_table = p_table AND pd.record_id = p_id AND pd.status <> 'error'
    UNION ALL
    SELECT 'print', COALESCE(st.mtime, st.itime)::timestamptz, NULL, NULL, 'sent', NULL
      FROM status st
     WHERE st.trans_id = p_id AND st.printed
$function$;

-- Kurzfassung für Listen: je Kanal der letzte Versand und die Anzahl,
-- neuester Kanal zuerst. Leeres Array = weder versendet noch gedruckt.
--   [{channel, count, sent_at, status, recipient}]
CREATE OR REPLACE FUNCTION record_sent_summary(p_table text, p_id integer)
    RETURNS json
    LANGUAGE sql
    STABLE
AS $function$
    SELECT COALESCE(json_agg(json_build_object(
               'channel', s.channel, 'count', s.count, 'sent_at', s.sent_at,
               'status', s.status, 'recipient', s.recipient
           ) ORDER BY s.sent_at DESC), '[]'::json)
      FROM (
          SELECT DISTINCT ON (l.channel)
                 l.channel, count(*) OVER (PARTITION BY l.channel) AS count,
                 l.sent_at, l.status, l.recipient
            FROM record_sent_log(p_table, p_id) l
           ORDER BY l.channel, l.sent_at DESC
      ) s
$function$;

-- ============================================================================
-- Lernender Spamfilter des E-Mail-Clients
-- ============================================================================
-- Der Filter merkt sich, was der Benutzer tut (in den Spamordner verschieben,
-- „Kein Spam“), und beurteilt neue Nachrichten danach:
--   1. Absender ist Kunde/Lieferant/Ansprechperson oder wurde schon angeschrieben → kein Spam
--   2. Letzte Entscheidung des Benutzers zu dieser Adresse → gilt weiter
--   3. KI (backend/api/email/spam.php) mit den ähnlichsten Entscheidungen des
--      Benutzers als Beispielen — so wird aus einer verschobenen Nachricht eine Regel
--      für gleichartige Nachrichten. Wortstatistik (email_spam_tokens), Sperrlisten
--      (DNSBL, z. B. Spamhaus) und die Echtheitsprüfung des Mailservers sind Hinweise
--   4. Ohne KI entscheiden Wortstatistik und Sperrlisten allein, mit strengeren Hürden
-- Gelernt wird nur aus Entscheidungen des Benutzers und bekannten Absendern, nie aus
-- eigenen Einstufungen und nicht daraus, dass etwas im Spamordner liegt: Dorthin
-- sortiert auch der Filter des Mailanbieters, und der Filter lernte sonst aus Fehlern.
-- Gelernt wird aus Inhalt und Absenderadresse. Der Personenname des Absenders
-- ist bewusst kein Merkmal (email_spam_tokenize nimmt ihn heraus).
--
-- Schalter in defaults_oserp: email_spam_mode (off | local | ai, Vorgabe ai) und
-- email_spam_threshold (Sicherheit ab der verschoben wird, 50–99, Vorgabe 85).

CREATE TABLE IF NOT EXISTS email_spam_tokens (
    token       TEXT PRIMARY KEY,
    spam_count  INTEGER NOT NULL DEFAULT 0,
    ham_count   INTEGER NOT NULL DEFAULT 0
);
COMMENT ON TABLE email_spam_tokens IS 'Spamfilter: Wortstatistik aus den Entscheidungen des Benutzers';
COMMENT ON COLUMN email_spam_tokens.token IS 'Wort aus dem Text, s:<wort> aus dem Betreff, from:<adresse>, domain:<domain>, meta:<merkmal>';
COMMENT ON COLUMN email_spam_tokens.spam_count IS 'Anzahl gelernter Spam-Nachrichten mit diesem Merkmal';
COMMENT ON COLUMN email_spam_tokens.ham_count IS 'Anzahl gelernter erwünschter Nachrichten mit diesem Merkmal';

CREATE TABLE IF NOT EXISTS email_spam_messages (
    id            SERIAL PRIMARY KEY,
    message_id    TEXT NOT NULL,
    from_address  TEXT,
    from_domain   TEXT,
    subject       TEXT,
    excerpt       TEXT,
    tokens        TEXT[] NOT NULL DEFAULT '{}',
    verdict       TEXT NOT NULL,
    source        TEXT NOT NULL,
    trained       BOOLEAN NOT NULL DEFAULT false,
    score         NUMERIC(5,4),
    category      TEXT,
    reason        TEXT,
    moved         BOOLEAN NOT NULL DEFAULT false,
    employee_id   INTEGER,
    itime         TIMESTAMP WITHOUT TIME ZONE NOT NULL DEFAULT now(),
    mtime         TIMESTAMP WITHOUT TIME ZONE NOT NULL DEFAULT now(),
    CONSTRAINT email_spam_messages_message_id_unique UNIQUE (message_id)
);
COMMENT ON TABLE email_spam_messages IS 'Spamfilter: beurteilte Nachrichten (Entscheidungen des Benutzers und des Filters)';
COMMENT ON COLUMN email_spam_messages.message_id IS 'Message-ID der Nachricht';
COMMENT ON COLUMN email_spam_messages.excerpt IS 'Textanfang — Beispiel für die KI und Anzeige im Protokoll';
COMMENT ON COLUMN email_spam_messages.tokens IS 'Merkmale der Nachricht (email_spam_tokenize) — zum Umlernen und für ähnliche Nachrichten';
COMMENT ON COLUMN email_spam_messages.verdict IS 'spam | ham';
COMMENT ON COLUMN email_spam_messages.source IS 'user (Benutzer im Client) | folder (Benutzer hat mit einem anderen Mailprogramm verschoben) | known (bekannter Absender) | filter (Statistik, Absenderregel) | ai (KI)';
COMMENT ON COLUMN email_spam_messages.trained IS 'Ist in email_spam_tokens eingerechnet (user, folder, known)';
COMMENT ON COLUMN email_spam_messages.score IS 'Sicherheit der Einstufung als Spam, 0–1';
COMMENT ON COLUMN email_spam_messages.category IS 'Art laut KI (werbung, phishing, bewerbung …)';
COMMENT ON COLUMN email_spam_messages.reason IS 'Begründung in einem Satz — steht im Client an der Nachricht';
COMMENT ON COLUMN email_spam_messages.moved IS 'Der Filter hat die Nachricht in den Spamordner verschoben';
COMMENT ON COLUMN email_spam_messages.employee_id IS 'Mitarbeiter bei source = user';

CREATE INDEX IF NOT EXISTS idx_email_spam_messages_tokens ON email_spam_messages USING gin (tokens);
CREATE INDEX IF NOT EXISTS idx_email_spam_messages_from_address ON email_spam_messages(from_address);
CREATE INDEX IF NOT EXISTS idx_email_spam_messages_mtime ON email_spam_messages(mtime DESC);

INSERT INTO defaults_oserp (key, value)
SELECT v.key, v.value FROM (VALUES ('email_spam_mode', 'ai'), ('email_spam_threshold', '85'),
                                   -- Sperrlisten (DNSBL): Schalter und Zonen, mehrere durch Komma getrennt
                                   ('email_spam_blocklists', '1'),
                                   ('email_spam_ip_blocklists', 'zen.spamhaus.org, bl.spamcop.net, psbl.surriel.com'),
                                   ('email_spam_domain_blocklists', 'dbl.spamhaus.org')) AS v(key, value)
 WHERE NOT EXISTS (SELECT 1 FROM defaults_oserp d WHERE d.key = v.key);

-- Spamhaus beantwortet keine Abfragen über große öffentliche DNS-Dienste (Antwort
-- 127.255.255.x, wird als „kein Treffer“ gewertet). SpamCop und PSBL antworten auch
-- dort — die erste Vorgabe (nur Spamhaus) deshalb erweitern.
UPDATE defaults_oserp SET value = 'zen.spamhaus.org, bl.spamcop.net, psbl.surriel.com'
 WHERE key = 'email_spam_ip_blocklists' AND value = 'zen.spamhaus.org';

-- Merkmale einer Nachricht. Die Wörter des Absendernamens (Anzeigename und
-- Teil vor dem @) werden aus Betreff und Text entfernt: Gelernt wird, was
-- jemand schreibt und von welcher Adresse — nicht, wie jemand heißt.
CREATE OR REPLACE FUNCTION email_spam_tokenize(p_from TEXT, p_from_name TEXT, p_subject TEXT, p_body TEXT, p_meta TEXT[])
    RETURNS TEXT[]
    LANGUAGE sql
    IMMUTABLE
AS $function$
    WITH name_words AS (
        SELECT DISTINCT w
          FROM regexp_split_to_table(lower(coalesce(p_from_name, '') || ' ' || split_part(coalesce(p_from, ''), '@', 1)), '[^[:alpha:]]+') w
         WHERE length(w) >= 3
    ),
    body_words AS (
        SELECT w, min(ord) AS first_ord
          FROM regexp_split_to_table(lower(left(coalesce(p_body, ''), 6000)), '[^[:alnum:]]+') WITH ORDINALITY AS x(w, ord)
         WHERE length(w) BETWEEN 3 AND 30 AND w !~ '^[0-9]+$' AND w NOT IN (SELECT w FROM name_words)
         GROUP BY w
         ORDER BY first_ord
         LIMIT 250
    ),
    all_tokens AS (
        SELECT 's:' || w AS token
          FROM regexp_split_to_table(lower(coalesce(p_subject, '')), '[^[:alnum:]]+') w
         WHERE length(w) BETWEEN 3 AND 30 AND w !~ '^[0-9]+$' AND w NOT IN (SELECT w FROM name_words)
        UNION SELECT w FROM body_words
        UNION SELECT 'from:' || lower(trim(p_from)) WHERE coalesce(trim(p_from), '') <> ''
        UNION SELECT 'domain:' || split_part(lower(trim(p_from)), '@', 2) WHERE position('@' IN coalesce(p_from, '')) > 0
        UNION SELECT 'meta:' || lower(m) FROM unnest(coalesce(p_meta, '{}'::text[])) m WHERE coalesce(m, '') <> ''
    )
    SELECT coalesce(array_agg(token), '{}'::text[]) FROM all_tokens
$function$;

-- Wortstatistik: Wahrscheinlichkeit für Spam (Verfahren nach Robinson — je Merkmal
-- eine geglättete Spamquote, die 20 aussagekräftigsten werden über das geometrische
-- Mittel verrechnet). Das Produkt der Quoten (naiver Bayes) landete bei wenigen
-- Beispielen fast immer bei 0 oder 1 und täuschte Sicherheit vor.
-- NULL, solange weder Spam noch Erwünschtes gelernt wurde.
CREATE OR REPLACE FUNCTION email_spam_score(p_tokens TEXT[])
    RETURNS NUMERIC
    LANGUAGE sql
    STABLE
AS $function$
    WITH n AS (
        SELECT count(*) FILTER (WHERE verdict = 'spam')::numeric AS ns,
               count(*) FILTER (WHERE verdict = 'ham')::numeric AS nh
          FROM email_spam_messages WHERE trained
    ),
    p AS (
        SELECT (0.5 + (k.spam_count + k.ham_count)
                      * ((k.spam_count / n.ns) / ((k.spam_count / n.ns) + (k.ham_count / n.nh))))
               / (1 + k.spam_count + k.ham_count) AS f
          FROM email_spam_tokens k, n
         WHERE n.ns > 0 AND n.nh > 0
           AND k.token = ANY(p_tokens)
           AND k.spam_count + k.ham_count > 0
    ),
    top AS (SELECT f FROM p ORDER BY abs(f - 0.5) DESC LIMIT 20)
    SELECT CASE WHEN count(*) = 0 THEN NULL
                ELSE round(((1 + (exp(avg(ln(f))) - exp(avg(ln(1 - f))))
                               / (2 - exp(avg(ln(f))) - exp(avg(ln(1 - f))))) / 2)::numeric, 4) END
      FROM top
$function$;

-- Eine Nachricht beurteilen: alles, was backend/api/email/spam.php für die
-- Entscheidung braucht, in einem JSON.
--   existing     frühere Einstufung dieser Nachricht (oder null)
--   sender_known Absender ist Kunde/Lieferant/Ansprechperson oder wurde angeschrieben
--   sender_last  letzte Entscheidung des Benutzers zu dieser Adresse (spam | ham | null);
--                Zustellberichte (mailer-daemon, postmaster) nicht — die sagen nichts über den Absender
--   partner_domain  die Domain gehört zu einem Lieferanten (Domains, die sich viele Kunden
--                und Lieferanten teilen, sind Freemail-Anbieter und zählen nicht)
--   score        Wortstatistik (null = noch nichts gelernt)
--   trained_spam / trained_ham  Umfang des Gelernten
--   examples     die ähnlichsten Entscheidungen des Benutzers (für die KI)
--   mode / threshold  Schalter
CREATE OR REPLACE FUNCTION email_spam_assess(p_message_id TEXT, p_from TEXT, p_from_name TEXT, p_subject TEXT, p_body TEXT, p_meta TEXT[])
    RETURNS JSONB
    LANGUAGE plpgsql
    STABLE
AS $function$
DECLARE
    v_tokens TEXT[] := email_spam_tokenize(p_from, p_from_name, p_subject, p_body, p_meta);
    v_from   TEXT := lower(trim(coalesce(p_from, '')));
BEGIN
    RETURN jsonb_build_object(
        'existing', (SELECT jsonb_build_object('verdict', m.verdict, 'source', m.source, 'moved', m.moved, 'reason', m.reason)
                       FROM email_spam_messages m WHERE m.message_id = p_message_id),
        'sender_known', v_from <> '' AND (
            EXISTS (SELECT 1 FROM cv_ids_by_email(ARRAY[v_from]))
            OR EXISTS (SELECT 1 FROM email_journal j WHERE lower(j.recipients) LIKE '%' || replace(replace(v_from, '%', '\%'), '_', '\_') || '%')
        ),
        'sender_last', (SELECT m.verdict FROM email_spam_messages m
                         WHERE m.from_address = v_from AND v_from <> '' AND v_from !~ '^(mailer-daemon|postmaster)@'
                           AND (m.source = 'user' OR (m.source = 'folder' AND m.trained AND m.verdict = 'ham'))
                         ORDER BY m.mtime DESC, m.id DESC LIMIT 1),
        'partner_domain', position('@' IN v_from) > 0 AND (
            SELECT count(DISTINCT d.cv_id) <= 3 AND coalesce(bool_or(d.is_vendor), false)
              FROM (SELECT d.cv_id, d.is_vendor
                      FROM (SELECT c.id AS cv_id, false AS is_vendor, c.email FROM customer c
                            UNION ALL SELECT v.id, true, v.email FROM vendor v
                            UNION ALL SELECT k.cp_cv_id, false, k.cp_email FROM contacts k) d
                     WHERE lower(d.email) LIKE '%@' || replace(replace(split_part(v_from, '@', 2), '%', '\%'), '_', '\_') || '%') d),
        'score', email_spam_score(v_tokens),
        'trained_spam', (SELECT count(*) FROM email_spam_messages WHERE trained AND verdict = 'spam'),
        'trained_ham', (SELECT count(*) FROM email_spam_messages WHERE trained AND verdict = 'ham'),
        'examples', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                                'decision', CASE s.verdict WHEN 'spam' THEN 'Spam' ELSE 'kein Spam' END,
                                'from_domain', s.from_domain, 'subject', s.subject, 'excerpt', left(s.excerpt, 300))
                            ORDER BY s.overlap DESC, s.mtime DESC), '[]'::jsonb)
                       FROM (SELECT m.verdict, m.from_domain, m.subject, m.excerpt, m.mtime,
                                    (SELECT count(*) FROM unnest(m.tokens) x WHERE x = ANY(v_tokens)) AS overlap
                               FROM email_spam_messages m
                              WHERE m.trained AND m.source IN ('user', 'folder') AND m.tokens && v_tokens
                                AND m.from_address !~ '^(mailer-daemon|postmaster)@'
                                AND m.message_id IS DISTINCT FROM p_message_id
                              ORDER BY overlap DESC, m.mtime DESC
                              LIMIT 8) s),
        'mode', coalesce((SELECT nullif(trim(value), '') FROM defaults_oserp WHERE key = 'email_spam_mode'), 'ai'),
        'threshold', least(greatest(coalesce((SELECT nullif(regexp_replace(value, '\D', '', 'g'), '')::int
                                               FROM defaults_oserp WHERE key = 'email_spam_threshold'), 85), 50), 99)
    );
END;
$function$;

-- Einstufung festhalten und daraus lernen.
-- Gelernt (email_spam_tokens) wird aus user, folder und known. Ändert der Benutzer
-- eine Einstufung, wird die alte aus der Statistik herausgerechnet. Eine
-- Entscheidung des Benutzers überschreibt der Filter nie.
-- Rückgabe: false, wenn eine Entscheidung des Benutzers bestehen blieb.
CREATE OR REPLACE FUNCTION email_spam_record(
    p_message_id TEXT, p_from TEXT, p_from_name TEXT, p_subject TEXT, p_body TEXT, p_meta TEXT[],
    p_verdict TEXT, p_source TEXT, p_score NUMERIC, p_category TEXT, p_reason TEXT, p_moved BOOLEAN, p_employee_id INTEGER)
    RETURNS BOOLEAN
    LANGUAGE plpgsql
AS $function$
DECLARE
    v_old    email_spam_messages%ROWTYPE;
    v_tokens TEXT[];
    v_train  BOOLEAN := p_source IN ('user', 'folder', 'known');
    v_from   TEXT := lower(trim(coalesce(p_from, '')));
    v_exists BOOLEAN;
    -- Mitarbeiter aus der DB-Sitzung (DbhCompany setzt oserp.employee_id), wenn keiner übergeben wurde
    v_employee_id INTEGER := CASE WHEN p_source = 'user'
                                  THEN coalesce(p_employee_id, nullif(current_setting('oserp.employee_id', true), '')::integer) END;
BEGIN
    IF coalesce(p_message_id, '') = '' OR p_verdict NOT IN ('spam', 'ham') THEN
        RETURN false;
    END IF;

    SELECT * INTO v_old FROM email_spam_messages WHERE message_id = p_message_id FOR UPDATE;
    v_exists := FOUND;  -- FOUND wird von den folgenden Anweisungen überschrieben

    IF v_exists AND v_old.source = 'user' AND p_source <> 'user' THEN
        RETURN false;
    END IF;

    -- Ohne neuen Inhalt (Umstufen aus dem Protokoll) gelten die gespeicherten Merkmale
    IF v_exists AND coalesce(p_subject, '') = '' AND coalesce(p_body, '') = '' THEN
        v_tokens := v_old.tokens;
    ELSE
        v_tokens := email_spam_tokenize(p_from, p_from_name, p_subject, p_body, p_meta);
    END IF;

    -- Alte Einstufung aus der Statistik nehmen
    IF v_exists AND v_old.trained THEN
        UPDATE email_spam_tokens k
           SET spam_count = greatest(k.spam_count - CASE WHEN v_old.verdict = 'spam' THEN 1 ELSE 0 END, 0),
               ham_count  = greatest(k.ham_count  - CASE WHEN v_old.verdict = 'ham'  THEN 1 ELSE 0 END, 0)
         WHERE k.token = ANY(v_old.tokens);
    END IF;

    IF v_train THEN
        INSERT INTO email_spam_tokens (token, spam_count, ham_count)
        SELECT t, CASE WHEN p_verdict = 'spam' THEN 1 ELSE 0 END, CASE WHEN p_verdict = 'ham' THEN 1 ELSE 0 END
          FROM unnest(v_tokens) t
        ON CONFLICT (token) DO UPDATE
           SET spam_count = email_spam_tokens.spam_count + EXCLUDED.spam_count,
               ham_count  = email_spam_tokens.ham_count + EXCLUDED.ham_count;
    END IF;

    IF v_exists THEN
        UPDATE email_spam_messages
           SET verdict = p_verdict, source = p_source, trained = v_train, tokens = v_tokens,
               score = p_score, category = coalesce(p_category, category),
               reason = p_reason, moved = p_moved,
               employee_id = coalesce(v_employee_id, employee_id), mtime = now()
         WHERE id = v_old.id;
    ELSE
        INSERT INTO email_spam_messages (message_id, from_address, from_domain, subject, excerpt, tokens,
                                         verdict, source, trained, score, category, reason, moved, employee_id)
        VALUES (p_message_id, v_from, split_part(v_from, '@', 2), left(coalesce(p_subject, ''), 300),
                left(regexp_replace(coalesce(p_body, ''), '\s+', ' ', 'g'), 600), v_tokens,
                p_verdict, p_source, v_train, p_score, p_category, p_reason, p_moved, v_employee_id);
    END IF;

    -- Aufräumen: Einstufungen des Filters ohne Lernwert nach 180 Tagen
    DELETE FROM email_spam_messages WHERE NOT trained AND mtime < now() - interval '180 days';
    RETURN true;
END;
$function$;

-- Einmalige Korrektur: Früher galt alles, was im Spamordner lag, als Entscheidung des
-- Benutzers — auch was der Filter des Mailanbieters oder eine Testkopie mit demselben
-- Postfach dorthin verschoben hatte. Das wird aus dem Gelernten genommen und die
-- Wortstatistik aus den verbleibenden Entscheidungen neu aufgebaut.
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM email_spam_messages WHERE source = 'folder' AND trained AND reason = 'Lag im Spamordner') THEN
        UPDATE email_spam_messages SET trained = false
         WHERE source = 'folder' AND trained AND reason = 'Lag im Spamordner';
        DELETE FROM email_spam_tokens;
        INSERT INTO email_spam_tokens (token, spam_count, ham_count)
        SELECT t, count(*) FILTER (WHERE m.verdict = 'spam'), count(*) FILTER (WHERE m.verdict = 'ham')
          FROM email_spam_messages m CROSS JOIN LATERAL unnest(m.tokens) t
         WHERE m.trained
         GROUP BY t;
    END IF;
END $$;

-- Übersicht für den Dialog „Spamfilter“ im E-Mail-Client: Schalter, Umfang des
-- Gelernten und die letzten Einstufungen als Spam.
CREATE OR REPLACE FUNCTION email_spam_overview()
    RETURNS JSONB
    LANGUAGE sql
    STABLE
AS $function$
    SELECT jsonb_build_object(
        'mode', coalesce((SELECT nullif(trim(value), '') FROM defaults_oserp WHERE key = 'email_spam_mode'), 'ai'),
        'threshold', least(greatest(coalesce((SELECT nullif(regexp_replace(value, '\D', '', 'g'), '')::int
                                               FROM defaults_oserp WHERE key = 'email_spam_threshold'), 85), 50), 99),
        'ai_available', coalesce((SELECT trim(value) <> '' FROM defaults_oserp WHERE key = 'anthropic_api_key'), false)
                        AND coalesce((SELECT lower(trim(value)) IN ('1', 'true', 't') FROM defaults_oserp WHERE key = 'ai_external_enabled'), true),
        'blocklists', coalesce((SELECT lower(trim(value)) IN ('1', 'true', 't', 'on') FROM defaults_oserp WHERE key = 'email_spam_blocklists'), true),
        'blocklist_zones', concat_ws(', ',
            (SELECT nullif(trim(value), '') FROM defaults_oserp WHERE key = 'email_spam_ip_blocklists'),
            (SELECT nullif(trim(value), '') FROM defaults_oserp WHERE key = 'email_spam_domain_blocklists')),
        'learned_spam', (SELECT count(*) FROM email_spam_messages WHERE trained AND verdict = 'spam'),
        'learned_ham', (SELECT count(*) FROM email_spam_messages WHERE trained AND verdict = 'ham'),
        'moved_30_days', (SELECT count(*) FROM email_spam_messages WHERE moved AND mtime > now() - interval '30 days'),
        'log', (SELECT coalesce(jsonb_agg(to_jsonb(l) ORDER BY l.mtime DESC), '[]'::jsonb)
                  FROM (SELECT m.id, m.message_id, m.from_address, m.subject, m.verdict, m.source, m.score,
                               m.category, m.reason, m.moved, m.mtime
                          FROM email_spam_messages m
                         WHERE m.source IN ('user', 'filter', 'ai') AND (m.verdict = 'spam' OR m.source = 'user')
                         ORDER BY m.mtime DESC
                         LIMIT 60) l)
    )
$function$;

-- ============================================================================
-- E-Mail-Signatur mit Impressum
-- ============================================================================
-- Jede ausgehende E-Mail trägt die Pflichtangaben der Firma (§ 35a GmbHG, § 37a HGB).
-- Vorlage: eigene des Mitarbeiters (employee_config_oserp.email_signature), sonst die
-- der Firma (defaults_oserp.email_signature), sonst die eingebaute — ohne jede
-- Einrichtung steht also schon alles darin, was in der Firmenkonfiguration steht.
-- Platzhalter: {{impressum}} (kompletter Block) oder einzeln {{name}}, {{firma}},
-- {{strasse}}, {{plz}}, {{ort}}, {{telefon}}, {{email}}, {{website}},
-- {{geschaeftsfuehrer}}, {{register}}, {{ustid}}.
-- Werte: defaults (Name, Anschrift, USt-IdNr.) und defaults_oserp (company_phone,
-- company_homepage, company_ceo, company_register — dieselben Schlüssel wie im
-- Druckvorlagen-Designer).

-- Platzhalter einsetzen. Eine Zeile, deren Platzhalter alle leer sind, entfällt ganz
-- (kein „Telefon:“ ohne Nummer). Unbekannte Platzhalter bleiben stehen, damit ein
-- Tippfehler in der Vorschau auffällt.
CREATE OR REPLACE FUNCTION email_signature_fill(p_template TEXT, p_values JSONB)
    RETURNS TEXT
    LANGUAGE plpgsql
    IMMUTABLE
AS $function$
DECLARE
    v_piece  TEXT;
    v_out    TEXT := '';
    v_key    TEXT;
    v_value  TEXT;
    v_known  BOOLEAN;
    v_filled BOOLEAN;
    v_gap    BOOLEAN;
    m        RECORD;
BEGIN
    FOREACH v_piece IN ARRAY string_to_array(
        regexp_replace(p_template, '(<br\s*/?>|</?(?:p|div|li|ul|ol|h[1-6])\M[^>]*>)', E'\x01\\1\x01', 'gi'), E'\x01')
    LOOP
        v_known := false; v_filled := false; v_gap := false;
        FOR m IN SELECT DISTINCT r[1] AS raw, lower(r[2]) AS name
                   FROM regexp_matches(v_piece, '(\{\{\s*([[:alpha:]_-]+)\s*\}\})', 'g') r
        LOOP
            v_key := replace(replace(replace(replace(m.name, 'ä', 'ae'), 'ö', 'oe'), 'ü', 'ue'), 'ß', 'ss');
            v_key := CASE v_key WHEN 'homepage' THEN 'website' WHEN 'handelsregister' THEN 'register'
                                WHEN 'inhaber' THEN 'geschaeftsfuehrer' WHEN 'company' THEN 'firma' ELSE v_key END;
            IF NOT jsonb_exists(p_values, v_key) THEN  -- nicht „?“: das hielte PDO für einen Parameter
                v_filled := true;
                CONTINUE;
            END IF;
            v_value := coalesce(p_values->>v_key, '');
            v_known := true;
            IF v_value = '' THEN v_gap := true; ELSE v_filled := true; END IF;
            v_piece := replace(v_piece, m.raw, replace(replace(replace(v_value, '&', '&amp;'), '<', '&lt;'), '>', '&gt;'));
        END LOOP;
        IF v_known AND NOT v_filled THEN
            v_piece := E'\x02';
        ELSIF v_gap THEN
            v_piece := regexp_replace(v_piece, '^\s*[,·|]+\s*|\s*[,·|]+\s*$', '', 'g');
        END IF;
        v_out := v_out || v_piece;
    END LOOP;
    -- Entfallene Zeilen samt ihrem Umbruch bzw. leer gewordenem Absatz entfernen
    v_out := regexp_replace(v_out, E'<(p|div|li)\\M[^>]*>(?:\\s|\x02|<br\\s*/?>)*\x02(?:\\s|\x02|<br\\s*/?>)*</\\1>', '', 'gi');
    v_out := regexp_replace(v_out, E'\x02\\s*<br\\s*/?>', '', 'gi');
    v_out := regexp_replace(v_out, E'<br\\s*/?>\\s*\x02', '', 'gi');
    RETURN regexp_replace(replace(v_out, E'\x02', ''), '<(ul|ol)\M[^>]*>\s*</\1>', '', 'gi');
END;
$function$;

-- Signatur eines Mitarbeiters (ohne Angabe: der angemeldete; ist keiner angemeldet,
-- etwa bei automatischen Rechnungen, nur die Firma).
-- p_template: diese Vorlage statt der gespeicherten verwenden (Vorschau beim
-- Bearbeiten); leerer Text = so, als hätte der Mitarbeiter keine eigene.
-- Rückgabe: {template, html, own, default_template, has_imprint, ceo_label, values, missing[]}
CREATE OR REPLACE FUNCTION email_signature(p_employee_id INTEGER, p_template TEXT)
    RETURNS JSONB
    LANGUAGE plpgsql
    STABLE
AS $function$
DECLARE
    v_employee_id INTEGER := coalesce(p_employee_id, nullif(current_setting('oserp.employee_id', true), '')::integer);
    v_default  TEXT := '<p>{{name}}</p><p>{{impressum}}</p>';
    v_own      TEXT := p_template;
    v_template TEXT;
    v_html     TEXT;
    v_values   JSONB;
    v_firma    TEXT;
    v_german   BOOLEAN;
    v_ceo      TEXT;
    v_imprint  TEXT;
BEGIN
    IF p_template IS NULL THEN
        SELECT c.value INTO v_own FROM employee_config_oserp c WHERE c.employee_id = v_employee_id AND c.key = 'email_signature';
    END IF;
    IF trim(regexp_replace(coalesce(v_own, ''), '<[^>]*>|&nbsp;', '', 'g')) = '' THEN v_own := NULL; END IF;
    v_template := coalesce(v_own, (SELECT nullif(trim(d.value), '') FROM defaults_oserp d WHERE d.key = 'email_signature'), v_default);

    WITH o AS (
        SELECT jsonb_object_agg(key, trim(value)) AS j FROM defaults_oserp
         WHERE key IN ('company_phone', 'company_homepage', 'company_ceo', 'company_register', 'company_email', 'email_address')
    )
    SELECT jsonb_build_object(
               'name', coalesce((SELECT trim(e.name) FROM employee e WHERE e.id = v_employee_id), ''),
               'firma', coalesce(trim(d.company), ''),
               'strasse', concat_ws(', ', nullif(trim(d.address_street1), ''), nullif(trim(d.address_street2), '')),
               'plz', coalesce(trim(d.address_zipcode), ''),
               'ort', coalesce(trim(d.address_city), ''),
               'telefon', coalesce(o.j->>'company_phone', ''),
               'email', coalesce((SELECT nullif(trim(c.value), '') FROM employee_config_oserp c
                                   WHERE c.employee_id = v_employee_id AND c.key = 'email_address'),
                                 nullif(o.j->>'email_address', ''), o.j->>'company_email', ''),
               'website', coalesce(o.j->>'company_homepage', ''),
               'geschaeftsfuehrer', coalesce(o.j->>'company_ceo', ''),
               'register', coalesce(o.j->>'company_register', ''),
               'ustid', coalesce(trim(d.co_ustid), '')),
           coalesce(trim(d.address_country), '') ~* '^(|d|de|deu|germany|deutschland|a|at|aut|austria|österreich|ch|che|switzerland|schweiz)$'
      INTO v_values, v_german
      FROM (SELECT 1) one LEFT JOIN defaults d ON true CROSS JOIN o
     LIMIT 1;

    v_firma := v_values->>'firma';
    v_ceo := CASE WHEN v_firma ~* '\m(gmbh|mbh|ug)\M' THEN CASE WHEN v_german THEN 'Geschäftsführer' ELSE 'Managing director' END
                  WHEN v_firma ~ '\m(AG|SE|eG)\M' THEN CASE WHEN v_german THEN 'Vorstand' ELSE 'Executive board' END
                  ELSE CASE WHEN v_german THEN 'Inhaber' ELSE 'Owner' END END;
    v_imprint := '<strong>{{firma}}</strong><br>{{strasse}}, {{plz}} {{ort}}<br>'
        || CASE WHEN v_german THEN 'Telefon' ELSE 'Phone' END || ': {{telefon}}<br>'
        || CASE WHEN v_german THEN 'E-Mail' ELSE 'Email' END || ': {{email}}<br>{{website}}<br>'
        || v_ceo || ': {{geschaeftsfuehrer}}<br>{{register}}<br>'
        || CASE WHEN v_german THEN 'USt-IdNr.' ELSE 'VAT ID' END || ': {{ustid}}';
    v_html := email_signature_fill(regexp_replace(v_template, '\{\{\s*(impressum|imprint)\s*\}\}', v_imprint, 'gi'), v_values);

    RETURN jsonb_build_object(
        'template', v_template,
        'html', v_html,
        'own', v_own IS NOT NULL,
        'default_template', v_default,
        'has_imprint', v_template ~* '\{\{\s*(impressum|imprint)\s*\}\}'
                       OR (v_firma <> '' AND position(replace(v_firma, '&', '&amp;') IN v_html) > 0
                           AND position(v_values->>'ort' IN v_html) > 0),
        'ceo_label', v_ceo,
        'values', v_values,
        -- Was im Impressum noch fehlt; das Handelsregister nur bei eingetragenen Rechtsformen
        'missing', (SELECT coalesce(jsonb_agg(k.key ORDER BY k.ord), '[]'::jsonb)
                      FROM (VALUES (1, 'firma'), (2, 'strasse'), (3, 'ort'), (4, 'telefon'), (5, 'geschaeftsfuehrer'), (6, 'register'), (7, 'ustid')) AS k(ord, key)
                     WHERE v_values->>k.key = ''
                       AND (k.key <> 'register' OR v_firma ~* '\m(gmbh|mbh|ug|kg|ohg)\M' OR v_firma ~ '\m(AG|SE|eG)\M' OR v_firma ~* 'e\. ?k(fm|fr)?\M'))
    );
END;
$function$;

-- ════════════════════════════════════════════════════════════════════════════
-- TSE — technische Sicherheitseinrichtung (§ 146a AO, Kassensicherungsverordnung)
-- ════════════════════════════════════════════════════════════════════════════
--
-- Das Kassenbuch bucht an mehreren Stellen Bargeld (Kassenansicht, Barzahlung an
-- der Rechnung, Faktura-Editor, Bankabstimmung). Statt jede Stelle einzeln an
-- die TSE zu hängen, gleicht tse_pending() das Hauptbuch mit den bereits
-- abgesicherten Vorgängen ab: Jede Bewegung auf einem abgesicherten Kassenkonto,
-- die noch keine Aufzeichnung hat, wird signiert; jede Aufzeichnung, deren
-- Bewegung verschwunden ist (gelöscht, geändert), bekommt einen signierten
-- Stornobeleg. Damit ist auch eine Buchungsstelle erfasst, die es heute noch
-- nicht gibt.
--
-- Die Signatur selbst kommt von einem austauschbaren Treiber
-- (backend/api/lib/tse/drivers). Hier liegen nur Daten und Regeln.

-- Umsatzsteuer-Schlüssel der DSFinV-K. slot ist die Stelle des Betrags in den
-- Vorgangsdaten „Kassenbeleg-V1" (Brutto je Steuersatz, fünf Stellen).
CREATE TABLE IF NOT EXISTS tse_vat_keys (
    ust_schluessel  INTEGER PRIMARY KEY,
    rate            NUMERIC(6,4),               -- NULL = kein Steuersatz
    slot            SMALLINT NOT NULL CHECK (slot BETWEEN 1 AND 5),
    description     TEXT NOT NULL
);

COMMENT ON TABLE tse_vat_keys IS 'Umsatzsteuer-Schlüssel der DSFinV-K mit Steuersatz und Stelle in den TSE-Vorgangsdaten';

INSERT INTO tse_vat_keys (ust_schluessel, rate, slot, description) VALUES
    (1, 0.19,  1, 'Regelsteuersatz'),
    (2, 0.07,  2, 'Ermäßigter Steuersatz'),
    (3, 0.078, 3, 'Durchschnittsatz (§ 24 Abs. 1 Nr. 3 UStG) übrige Fälle'),
    (4, 0.055, 4, 'Durchschnittsatz (§ 24 Abs. 1 Nr. 1 UStG)'),
    (5, NULL,  5, 'Nicht Steuerbar'),
    (6, NULL,  5, 'Umsatzsteuerfrei'),
    (7, NULL,  5, 'UmsatzsteuerNichtErmittelbar')
ON CONFLICT (ust_schluessel) DO UPDATE
    SET rate = EXCLUDED.rate, slot = EXCLUDED.slot, description = EXCLUDED.description;

-- Die TSE. Es ist immer höchstens eine aktiv; eine abgelöste bleibt stehen,
-- weil ihre Signaturen weiter prüfbar sein müssen.
CREATE TABLE IF NOT EXISTS tse_devices (
    id                  INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    driver              VARCHAR(40) NOT NULL,       -- Treiber (Dateiname unter lib/tse/drivers)
    name                VARCHAR(100),
    serial_number       TEXT,                       -- Seriennummer der TSE (Hex)
    public_key          TEXT,                       -- Base64
    signature_algorithm VARCHAR(60),
    time_format         VARCHAR(40),
    certificate         TEXT,
    config              JSONB NOT NULL DEFAULT '{}'::jsonb,  -- Einstellungen des Treibers
    state               JSONB NOT NULL DEFAULT '{}'::jsonb,  -- Zustand des Treibers (nie an die Oberfläche)
    active              BOOLEAN NOT NULL DEFAULT false,
    activated_at        TIMESTAMPTZ,
    deactivated_at      TIMESTAMPTZ,
    itime               TIMESTAMPTZ NOT NULL DEFAULT now()
);

COMMENT ON TABLE tse_devices IS 'Technische Sicherheitseinrichtungen (TSE) der Firma; höchstens eine ist aktiv';

CREATE UNIQUE INDEX IF NOT EXISTS idx_tse_devices_active ON tse_devices (active) WHERE active;

-- Welche Kassenkonten abgesichert sind. kasse_id ist die Kassen-Seriennummer
-- (ClientID der TSE, Z_KASSE_ID der DSFinV-K) und ändert sich nie mehr.
CREATE TABLE IF NOT EXISTS tse_registers (
    chart_id    INTEGER PRIMARY KEY,
    kasse_id    VARCHAR(50) NOT NULL UNIQUE,
    itime       TIMESTAMPTZ NOT NULL DEFAULT now()
);

COMMENT ON TABLE tse_registers IS 'Kassenkonten (chart.id), deren Bewegungen von der TSE abgesichert werden';

-- Jeder abgesicherte Vorgang. Nur anhängen: Änderungen und Löschungen
-- verhindert ein Trigger.
CREATE TABLE IF NOT EXISTS tse_transactions (
    id                  INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    device_id           INTEGER REFERENCES tse_devices(id),   -- NULL nur beim Vorbestand
    chart_id            INTEGER NOT NULL,                     -- Kassenkonto
    trans_id            INTEGER NOT NULL,                     -- gl.id, ar.id oder ap.id
    transdate           DATE NOT NULL,
    beleg               TEXT NOT NULL DEFAULT '',             -- Belegnummer des Kassenbuchs
    amount              NUMERIC(15,2) NOT NULL,               -- Sicht der Kasse: + Einnahme, − Ausgabe
    seq                 INTEGER NOT NULL DEFAULT 1,           -- unterscheidet gleichlautende Bewegungen
    kind                VARCHAR(12) NOT NULL CHECK (kind IN ('beleg', 'storno', 'vorbestand')),
    storno_of           INTEGER REFERENCES tse_transactions(id),
    bon_nr              INTEGER,                              -- fortlaufend je Kasse
    description         TEXT,
    partner             TEXT,
    lines               JSONB NOT NULL DEFAULT '[]'::jsonb,   -- [{gv_typ, ust_schluessel, brutto, netto, ust, text}]
    process_type        VARCHAR(40),
    process_data        TEXT,
    status              VARCHAR(12) NOT NULL CHECK (status IN ('signed', 'failed', 'legacy')),
    transaction_number  BIGINT,
    signature_counter   BIGINT,
    started_at          TIMESTAMPTZ,
    finished_at         TIMESTAMPTZ,
    signature           TEXT,
    error               TEXT,                                 -- Grund, wenn die TSE nicht signiert hat
    employee_id         INTEGER,
    itime               TIMESTAMPTZ NOT NULL DEFAULT now()
);

COMMENT ON TABLE tse_transactions IS 'Von der TSE abgesicherte Kassenvorgänge (nur anhängen, nie ändern)';
COMMENT ON COLUMN tse_transactions.kind IS 'beleg = Kassenbewegung, storno = Gegenbeleg zu einer entfallenen Bewegung, vorbestand = Bewegung aus der Zeit vor der TSE';
COMMENT ON COLUMN tse_transactions.status IS 'signed = von der TSE signiert, failed = TSE ausgefallen, legacy = Vorbestand ohne Signatur';

CREATE INDEX IF NOT EXISTS idx_tse_transactions_leg ON tse_transactions (chart_id, trans_id);
CREATE INDEX IF NOT EXISTS idx_tse_transactions_storno_of ON tse_transactions (storno_of);

-- Tagesabschluss (Z-Bericht). Umfasst alle Vorgänge der Kasse zwischen
-- first_transaction_id und last_transaction_id.
CREATE TABLE IF NOT EXISTS tse_closings (
    id                    INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    chart_id              INTEGER NOT NULL,
    z_nr                  INTEGER NOT NULL,                   -- fortlaufend je Kasse
    closed_at             TIMESTAMPTZ NOT NULL DEFAULT now(),
    booking_day           DATE NOT NULL DEFAULT current_date,
    first_transaction_id  INTEGER,
    last_transaction_id   INTEGER,
    expected_balance      NUMERIC(15,2) NOT NULL,             -- Bestand laut Kassenbuch
    counted_balance       NUMERIC(15,2),                      -- Bestand laut Zählung
    counts                JSONB NOT NULL DEFAULT '[]'::jsonb, -- Zählprotokoll [{value, count}]
    summary               JSONB NOT NULL DEFAULT '{}'::jsonb,
    note                  TEXT,
    employee_id           INTEGER,
    UNIQUE (chart_id, z_nr)
);

COMMENT ON TABLE tse_closings IS 'Tagesabschlüsse der Kasse (Z-Berichte) mit Zählprotokoll';

-- Ereignisse der TSE: Inbetriebnahme, Ablösung, Beginn und Ende eines Ausfalls.
CREATE TABLE IF NOT EXISTS tse_events (
    id          INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    device_id   INTEGER REFERENCES tse_devices(id),
    event       VARCHAR(20) NOT NULL
                CHECK (event IN ('aktiviert', 'deaktiviert', 'ausfall_beginn', 'ausfall_ende')),
    detail      TEXT,
    employee_id INTEGER,
    itime       TIMESTAMPTZ NOT NULL DEFAULT now()
);

COMMENT ON TABLE tse_events IS 'Protokoll der TSE: Inbetriebnahme, Ablösung und Ausfallzeiten mit Grund';

CREATE OR REPLACE FUNCTION tse_append_only() RETURNS trigger
    LANGUAGE plpgsql
AS $function$
BEGIN
    RAISE EXCEPTION 'Aufzeichnungen der TSE (%) dürfen nicht geändert oder gelöscht werden', TG_TABLE_NAME;
END;
$function$;

DROP TRIGGER IF EXISTS tse_transactions_append_only ON tse_transactions;
CREATE TRIGGER tse_transactions_append_only BEFORE UPDATE OR DELETE ON tse_transactions
    FOR EACH ROW EXECUTE FUNCTION tse_append_only();
DROP TRIGGER IF EXISTS tse_closings_append_only ON tse_closings;
CREATE TRIGGER tse_closings_append_only BEFORE UPDATE OR DELETE ON tse_closings
    FOR EACH ROW EXECUTE FUNCTION tse_append_only();
DROP TRIGGER IF EXISTS tse_events_append_only ON tse_events;
CREATE TRIGGER tse_events_append_only BEFORE UPDATE OR DELETE ON tse_events
    FOR EACH ROW EXECUTE FUNCTION tse_append_only();

-- Bewegungen auf abgesicherten Kassenkonten, wie sie im Hauptbuch stehen.
-- Saldenvorträge und Abschlussbuchungen sind keine Kassenvorgänge. Der
-- Faktura-Editor löscht Zahlungen beim Speichern und schreibt sie neu, die
-- acc_trans_id taugt deshalb nicht als Schlüssel — eine Bewegung erkennt man an
-- Konto, Beleg, Datum, Belegnummer und Betrag; seq trennt echte Doppelte.
CREATE OR REPLACE VIEW tse_cash_legs AS
    SELECT at.acc_trans_id,
           at.chart_id,
           at.trans_id,
           at.transdate,
           coalesce(trim(at.source), '') AS beleg,
           (-at.amount)::numeric(15,2) AS amount,
           row_number() OVER (PARTITION BY at.chart_id, at.trans_id, at.transdate,
                                           coalesce(trim(at.source), ''), at.amount
                              ORDER BY at.acc_trans_id)::int AS seq
      FROM acc_trans at
      JOIN tse_registers r ON r.chart_id = at.chart_id
     WHERE at.amount <> 0
       AND at.ob_transaction IS NOT TRUE
       AND at.cb_transaction IS NOT TRUE;

-- Aufzeichnungen, deren Bewegung noch gilt (nicht storniert).
CREATE OR REPLACE VIEW tse_valid_transactions AS
    SELECT t.*
      FROM tse_transactions t
     WHERE t.kind IN ('beleg', 'vorbestand')
       AND NOT EXISTS (SELECT 1 FROM tse_transactions s WHERE s.storno_of = t.id);

-- Vorgangsdaten „Kassenbeleg-V1": Beleg^<Brutto je Steuersatz>^<Zahlungen>
CREATE OR REPLACE FUNCTION tse_process_data(p_lines JSONB, p_amount NUMERIC)
    RETURNS TEXT
    LANGUAGE sql
    STABLE
AS $function$
    SELECT 'Beleg^'
           || (SELECT string_agg(to_char(coalesce(b.brutto, 0), 'FM9999999990.00'), '_' ORDER BY s.slot)
                 FROM generate_series(1, 5) AS s(slot)
                 LEFT JOIN (SELECT k.slot, sum((l->>'brutto')::numeric) AS brutto
                              FROM jsonb_array_elements(p_lines) l
                              JOIN tse_vat_keys k ON k.ust_schluessel = (l->>'ust_schluessel')::int
                             GROUP BY k.slot) b ON b.slot = s.slot)
           || '^' || to_char(p_amount, 'FM9999999990.00') || ':Bar'
$function$;

-- Geschäftsvorfälle einer Kassenbewegung für die DSFinV-K.
--   Rechnung bar bezahlt        → Forderungsaufloesung (die Umsatzsteuer steht in der Rechnung)
--   Eingangsrechnung bar bezahlt → Auszahlung
--   Bareinnahme mit Steuer      → Umsatz, je Steuersatz eine Zeile
--   Bank/Geldtransit            → Geldtransit, Privatkonten → Privateinlage/-entnahme
-- Geht die Aufteilung nicht auf, bleibt eine Zeile über den ganzen Betrag.
CREATE OR REPLACE FUNCTION tse_leg_lines(p_chart_id INTEGER, p_trans_id INTEGER, p_amount NUMERIC)
    RETURNS JSONB
    LANGUAGE sql
    STABLE
AS $function$
    WITH beleg AS (
        SELECT (SELECT 'Rechnung ' || invnumber FROM ar WHERE id = p_trans_id) AS ar_text,
               (SELECT 'Eingangsrechnung ' || invnumber FROM ap WHERE id = p_trans_id) AS ap_text,
               (SELECT description FROM gl WHERE id = p_trans_id) AS gl_text,
               (SELECT count(*) FROM acc_trans a JOIN tse_registers r ON r.chart_id = a.chart_id
                 WHERE a.trans_id = p_trans_id) AS kassenbeine
    ),
    gegen AS (
        SELECT coalesce(tx.rate, 0) AS rate,
               coalesce(sum(a.amount) FILTER (WHERE a.chart_id IS DISTINCT FROM tx.chart_id), 0) AS netto,
               coalesce(sum(a.amount) FILTER (WHERE a.chart_id = tx.chart_id), 0) AS ust,
               -- Geldkonten und das Geldtransitkonto, wie sie auch die Kassenansicht
               -- als Transfer-Gegenkonten anbietet (getCashCounterCharts)
               coalesce(bool_or(c.link ~ '(AR_paid|AP_paid)' OR c.description ILIKE '%geldtransit%')
                        FILTER (WHERE a.chart_id IS DISTINCT FROM tx.chart_id), false) AS geldkonto,
               max(c.category) FILTER (WHERE a.chart_id IS DISTINCT FROM tx.chart_id) AS category
          FROM acc_trans a
          JOIN chart c ON c.id = a.chart_id
          LEFT JOIN tax tx ON tx.id = a.tax_id AND a.tax_id <> 0
         WHERE a.trans_id = p_trans_id
           AND a.chart_id <> p_chart_id
         GROUP BY a.tax_id, tx.rate
    ),
    zeilen AS (
        SELECT CASE WHEN p_amount < 0 THEN
                        CASE WHEN g.geldkonto THEN 'Geldtransit'
                             WHEN g.category = 'Q' THEN 'Privatentnahme'
                             ELSE 'Auszahlung' END
                    WHEN g.rate > 0 THEN 'Umsatz'
                    WHEN g.geldkonto THEN 'Geldtransit'
                    WHEN g.category = 'Q' THEN 'Privateinlage'
                    WHEN g.category = 'I' THEN 'Umsatz'
                    ELSE 'Einzahlung' END AS gv_typ,
               CASE WHEN p_amount < 0 THEN 5
                    WHEN g.rate > 0 THEN coalesce((SELECT k.ust_schluessel FROM tse_vat_keys k WHERE k.rate = g.rate), 7)
                    WHEN g.category = 'I' AND NOT g.geldkonto THEN 6
                    ELSE 5 END AS ust_schluessel,
               (g.netto + g.ust)::numeric(15,2) AS brutto,
               CASE WHEN p_amount < 0 THEN g.netto + g.ust ELSE g.netto END::numeric(15,2) AS netto,
               CASE WHEN p_amount < 0 THEN 0 ELSE g.ust END::numeric(15,2) AS ust
          FROM gegen g
    ),
    verdichtet AS (
        SELECT gv_typ, ust_schluessel, sum(brutto) AS brutto, sum(netto) AS netto, sum(ust) AS ust
          FROM zeilen
         GROUP BY gv_typ, ust_schluessel
    )
    SELECT CASE
        WHEN b.ar_text IS NOT NULL THEN jsonb_build_array(jsonb_build_object(
            'gv_typ', 'Forderungsaufloesung', 'ust_schluessel', 5,
            'brutto', p_amount, 'netto', p_amount, 'ust', 0, 'text', b.ar_text))
        WHEN b.ap_text IS NOT NULL THEN jsonb_build_array(jsonb_build_object(
            'gv_typ', 'Auszahlung', 'ust_schluessel', 5,
            'brutto', p_amount, 'netto', p_amount, 'ust', 0, 'text', b.ap_text))
        WHEN b.kassenbeine > 1 THEN jsonb_build_array(jsonb_build_object(
            'gv_typ', 'Geldtransit', 'ust_schluessel', 5,
            'brutto', p_amount, 'netto', p_amount, 'ust', 0, 'text', coalesce(b.gl_text, '')))
        WHEN (SELECT sum(brutto) FROM verdichtet) = p_amount THEN
            (SELECT jsonb_agg(jsonb_build_object(
                        'gv_typ', v.gv_typ, 'ust_schluessel', v.ust_schluessel,
                        'brutto', v.brutto, 'netto', v.netto, 'ust', v.ust, 'text', coalesce(b.gl_text, ''))
                    ORDER BY v.ust_schluessel, v.gv_typ)
               FROM verdichtet v)
        ELSE jsonb_build_array(jsonb_build_object(
            'gv_typ', CASE WHEN p_amount < 0 THEN 'Auszahlung' ELSE 'Einzahlung' END, 'ust_schluessel', 5,
            'brutto', p_amount, 'netto', p_amount, 'ust', 0, 'text', coalesce(b.gl_text, '')))
        END
      FROM beleg b
$function$;

-- Was die TSE noch absichern muss: zuerst Stornobelege für entfallene
-- Bewegungen, dann die neuen Bewegungen in der Reihenfolge ihrer Buchung.
-- Ohne aktive TSE ist die Liste leer.
CREATE OR REPLACE FUNCTION tse_pending()
    RETURNS JSONB
    LANGUAGE sql
    STABLE
AS $function$
    WITH device AS (
        SELECT id FROM tse_devices WHERE active
    ),
    entfallen AS (
        SELECT v.*
          FROM tse_valid_transactions v
         WHERE EXISTS (SELECT 1 FROM tse_registers r WHERE r.chart_id = v.chart_id)
           AND NOT EXISTS (SELECT 1 FROM tse_cash_legs l
                            WHERE l.chart_id = v.chart_id AND l.trans_id = v.trans_id
                              AND l.transdate = v.transdate AND l.beleg = v.beleg
                              AND l.amount = v.amount AND l.seq = v.seq)
    ),
    neu AS (
        SELECT l.*
          FROM tse_cash_legs l
         WHERE NOT EXISTS (SELECT 1 FROM tse_valid_transactions v
                            WHERE v.chart_id = l.chart_id AND v.trans_id = l.trans_id
                              AND v.transdate = l.transdate AND v.beleg = l.beleg
                              AND v.amount = l.amount AND v.seq = l.seq)
    ),
    stornos AS (
        SELECT 0 AS gruppe, e.id AS reihenfolge,
               jsonb_build_object(
                   'kind', 'storno', 'storno_of', e.id,
                   'chart_id', e.chart_id, 'trans_id', e.trans_id, 'transdate', e.transdate,
                   'beleg', e.beleg, 'amount', -e.amount, 'seq', e.seq,
                   'description', e.description, 'partner', e.partner,
                   'lines', n.lines,
                   'process_type', 'Kassenbeleg-V1',
                   'process_data', tse_process_data(n.lines, -e.amount)) AS eintrag
          FROM entfallen e
          CROSS JOIN LATERAL (
              SELECT coalesce(jsonb_agg(l || jsonb_build_object(
                         'brutto', -(l->>'brutto')::numeric,
                         'netto',  -(l->>'netto')::numeric,
                         'ust',    -(l->>'ust')::numeric)), '[]'::jsonb) AS lines
                FROM jsonb_array_elements(
                         CASE WHEN jsonb_array_length(e.lines) > 0 THEN e.lines
                              ELSE jsonb_build_array(jsonb_build_object(
                                       'gv_typ', CASE WHEN e.amount < 0 THEN 'Auszahlung' ELSE 'Einzahlung' END,
                                       'ust_schluessel', 5, 'brutto', e.amount, 'netto', e.amount,
                                       'ust', 0, 'text', coalesce(e.description, '')))
                         END) l
          ) n
    ),
    belege AS (
        SELECT 1 AS gruppe, n.acc_trans_id AS reihenfolge,
               jsonb_build_object(
                   'kind', 'beleg', 'storno_of', NULL,
                   'chart_id', n.chart_id, 'trans_id', n.trans_id, 'transdate', n.transdate,
                   'beleg', n.beleg, 'amount', n.amount, 'seq', n.seq,
                   'description', coalesce(
                       (SELECT 'Rechnung ' || invnumber FROM ar WHERE id = n.trans_id),
                       (SELECT 'Eingangsrechnung ' || invnumber FROM ap WHERE id = n.trans_id),
                       (SELECT description FROM gl WHERE id = n.trans_id)),
                   'partner', coalesce(
                       (SELECT c.name FROM ar JOIN customer c ON c.id = ar.customer_id WHERE ar.id = n.trans_id),
                       (SELECT v.name FROM ap JOIN vendor v ON v.id = ap.vendor_id WHERE ap.id = n.trans_id)),
                   'lines', z.lines,
                   'process_type', 'Kassenbeleg-V1',
                   'process_data', tse_process_data(z.lines, n.amount)) AS eintrag
          FROM neu n
          CROSS JOIN LATERAL (SELECT tse_leg_lines(n.chart_id, n.trans_id, n.amount) AS lines) z
    )
    SELECT coalesce(jsonb_agg(p.eintrag || jsonb_build_object(
                        'device_id', d.id,
                        'kasse_id', (SELECT r.kasse_id FROM tse_registers r
                                      WHERE r.chart_id = (p.eintrag->>'chart_id')::int))
                    ORDER BY p.gruppe, p.reihenfolge), '[]'::jsonb)
      FROM device d
      CROSS JOIN (SELECT * FROM stornos UNION ALL SELECT * FROM belege) p
$function$;

-- Ergebnis einer Signatur festhalten. Schlägt die TSE fehl, wird der Vorgang
-- trotzdem aufgezeichnet (status = failed) und der Ausfall protokolliert; die
-- erste gelungene Signatur danach beendet ihn.
CREATE OR REPLACE FUNCTION tse_record(p JSONB)
    RETURNS JSONB
    LANGUAGE plpgsql
AS $function$
DECLARE
    v_id         INTEGER;
    v_device_id  INTEGER := (p->>'device_id')::int;
    v_status     TEXT    := p->>'status';
    v_offen      BOOLEAN;
BEGIN
    INSERT INTO tse_transactions (
        device_id, chart_id, trans_id, transdate, beleg, amount, seq, kind, storno_of, bon_nr,
        description, partner, lines, process_type, process_data, status,
        transaction_number, signature_counter, started_at, finished_at, signature, error, employee_id)
    VALUES (
        v_device_id, (p->>'chart_id')::int, (p->>'trans_id')::int, (p->>'transdate')::date,
        coalesce(p->>'beleg', ''), (p->>'amount')::numeric, coalesce((p->>'seq')::int, 1),
        p->>'kind', (p->>'storno_of')::int,
        (SELECT coalesce(max(bon_nr), 0) + 1 FROM tse_transactions WHERE chart_id = (p->>'chart_id')::int),
        p->>'description', p->>'partner', coalesce(p->'lines', '[]'::jsonb),
        p->>'process_type', p->>'process_data', v_status,
        (p->>'transaction_number')::bigint, (p->>'signature_counter')::bigint,
        (p->>'started_at')::timestamptz, (p->>'finished_at')::timestamptz,
        p->>'signature', p->>'error', (p->>'employee_id')::int)
    RETURNING id INTO v_id;

    SELECT e.event = 'ausfall_beginn' INTO v_offen
      FROM tse_events e
     WHERE e.device_id = v_device_id AND e.event IN ('ausfall_beginn', 'ausfall_ende')
     ORDER BY e.id DESC LIMIT 1;
    v_offen := coalesce(v_offen, false);

    IF v_status = 'failed' AND NOT v_offen THEN
        INSERT INTO tse_events (device_id, event, detail, employee_id)
        VALUES (v_device_id, 'ausfall_beginn', p->>'error', (p->>'employee_id')::int);
    ELSIF v_status = 'signed' AND v_offen THEN
        INSERT INTO tse_events (device_id, event, employee_id)
        VALUES (v_device_id, 'ausfall_ende', (p->>'employee_id')::int);
    END IF;

    RETURN jsonb_build_object('id', v_id, 'status', v_status);
END;
$function$;

-- TSE in Betrieb nehmen. Löst eine bisherige ab, legt die abgesicherten
-- Kassenkonten fest und übernimmt alle bestehenden Bewegungen als Vorbestand —
-- sie stammen aus der Zeit vor der TSE und werden nicht nachsigniert.
CREATE OR REPLACE FUNCTION tse_activate(p JSONB)
    RETURNS JSONB
    LANGUAGE plpgsql
AS $function$
DECLARE
    v_id          INTEGER;
    v_employee_id INTEGER := (p->>'employee_id')::int;
BEGIN
    INSERT INTO tse_events (device_id, event, employee_id)
    SELECT id, 'deaktiviert', v_employee_id FROM tse_devices WHERE active;
    UPDATE tse_devices SET active = false, deactivated_at = now() WHERE active;

    INSERT INTO tse_devices (driver, name, serial_number, public_key, signature_algorithm, time_format,
                             certificate, config, state, active, activated_at)
    VALUES (p->>'driver', p->>'name', p->>'serial_number', p->>'public_key', p->>'signature_algorithm',
            p->>'time_format', p->>'certificate', coalesce(p->'config', '{}'::jsonb),
            coalesce(p->'state', '{}'::jsonb), true, now())
    RETURNING id INTO v_id;

    INSERT INTO tse_registers (chart_id, kasse_id)
    SELECT c.id, 'OSERP-' || c.accno
      FROM chart c
     WHERE c.id IN (SELECT value::int FROM jsonb_array_elements_text(coalesce(p->'chart_ids', '[]'::jsonb)))
    ON CONFLICT (chart_id) DO NOTHING;

    INSERT INTO tse_transactions (chart_id, trans_id, transdate, beleg, amount, seq, kind, status, employee_id)
    SELECT l.chart_id, l.trans_id, l.transdate, l.beleg, l.amount, l.seq, 'vorbestand', 'legacy', v_employee_id
      FROM tse_cash_legs l
     WHERE NOT EXISTS (SELECT 1 FROM tse_valid_transactions v
                        WHERE v.chart_id = l.chart_id AND v.trans_id = l.trans_id
                          AND v.transdate = l.transdate AND v.beleg = l.beleg
                          AND v.amount = l.amount AND v.seq = l.seq);

    INSERT INTO tse_events (device_id, event, detail, employee_id)
    VALUES (v_id, 'aktiviert', p->>'name', v_employee_id);

    RETURN jsonb_build_object('id', v_id);
END;
$function$;

-- TSE außer Betrieb nehmen. Aufzeichnungen und abgesicherte Konten bleiben.
CREATE OR REPLACE FUNCTION tse_deactivate(p_employee_id INTEGER)
    RETURNS JSONB
    LANGUAGE plpgsql
AS $function$
DECLARE
    v_count INTEGER;
BEGIN
    INSERT INTO tse_events (device_id, event, employee_id)
    SELECT id, 'deaktiviert', p_employee_id FROM tse_devices WHERE active;
    UPDATE tse_devices SET active = false, deactivated_at = now() WHERE active;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    RETURN jsonb_build_object('deactivated', v_count);
END;
$function$;

-- Bestand eines Kassenkontos laut Hauptbuch (ab dem letzten Saldenvortrag).
CREATE OR REPLACE FUNCTION tse_cash_balance(p_chart_id INTEGER)
    RETURNS NUMERIC
    LANGUAGE sql
    STABLE
AS $function$
    SELECT coalesce(-sum(a.amount), 0)::numeric(15,2)
      FROM acc_trans a
     WHERE a.chart_id = p_chart_id
       AND a.transdate >= (SELECT coalesce(max(o.transdate), '-infinity'::date)
                             FROM acc_trans o
                            WHERE o.chart_id = p_chart_id AND o.ob_transaction IS TRUE)
$function$;

-- Stand der TSE für die Kassenansicht.
CREATE OR REPLACE FUNCTION tse_overview(p_chart_id INTEGER)
    RETURNS JSONB
    LANGUAGE sql
    STABLE
AS $function$
    WITH device AS (
        SELECT * FROM tse_devices WHERE active
    ),
    letzter_abschluss AS (
        SELECT * FROM tse_closings WHERE chart_id = p_chart_id ORDER BY z_nr DESC LIMIT 1
    ),
    offen AS (
        SELECT t.*
          FROM tse_transactions t
         WHERE t.chart_id = p_chart_id AND t.kind <> 'vorbestand'
           -- größte erfasste Nummer über alle Abschlüsse: ein Abschluss ohne Vorgänge hat keine
           AND t.id > coalesce((SELECT max(last_transaction_id) FROM tse_closings WHERE chart_id = p_chart_id), 0)
    )
    SELECT jsonb_build_object(
        'device', (SELECT jsonb_build_object(
                       'id', d.id, 'driver', d.driver, 'name', d.name,
                       'serial_number', d.serial_number, 'signature_algorithm', d.signature_algorithm,
                       'activated_at', d.activated_at,
                       'simulate_outage', coalesce((d.config->>'simulate_outage')::boolean, false))
                     FROM device d),
        'secured', EXISTS (SELECT 1 FROM device) AND EXISTS (SELECT 1 FROM tse_registers WHERE chart_id = p_chart_id),
        'kasse_id', (SELECT kasse_id FROM tse_registers WHERE chart_id = p_chart_id),
        'registers', (SELECT coalesce(jsonb_agg(r.chart_id), '[]'::jsonb) FROM tse_registers r),
        'outage', (SELECT CASE WHEN e.event = 'ausfall_beginn'
                               THEN jsonb_build_object('since', e.itime, 'detail', e.detail) END
                     FROM tse_events e
                    WHERE e.device_id = (SELECT id FROM device) AND e.event IN ('ausfall_beginn', 'ausfall_ende')
                    ORDER BY e.id DESC LIMIT 1),
        'counts', (SELECT jsonb_build_object(
                       'signed', count(*) FILTER (WHERE status = 'signed'),
                       'failed', count(*) FILTER (WHERE status = 'failed'),
                       'legacy', count(*) FILTER (WHERE status = 'legacy'))
                     FROM tse_transactions WHERE chart_id = p_chart_id),
        'open', (SELECT jsonb_build_object(
                     'count', count(*),
                     'since', min(itime),
                     'income', coalesce(sum(amount) FILTER (WHERE amount > 0), 0),
                     'expense', coalesce(-sum(amount) FILTER (WHERE amount < 0), 0),
                     'failed', count(*) FILTER (WHERE status = 'failed'))
                   FROM offen),
        'last_closing', (SELECT jsonb_build_object('id', id, 'z_nr', z_nr, 'closed_at', closed_at)
                           FROM letzter_abschluss),
        'balance', tse_cash_balance(p_chart_id),
        'events', (SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id DESC), '[]'::jsonb)
                     FROM (SELECT e.id, e.event, e.detail, e.itime, emp.name AS employee
                             FROM tse_events e
                             LEFT JOIN employee emp ON emp.id = e.employee_id
                            ORDER BY e.id DESC LIMIT 20) x)
    )
$function$;

-- Signaturstand je Kassenbuchzeile (für die Kennzeichnung in der Liste).
CREATE OR REPLACE FUNCTION tse_signatures(p_chart_id INTEGER, p_from DATE, p_to DATE)
    RETURNS JSONB
    LANGUAGE sql
    STABLE
AS $function$
    SELECT coalesce(jsonb_agg(jsonb_build_object(
               'id', v.id, 'trans_id', v.trans_id, 'beleg', v.beleg, 'amount', v.amount,
               'transdate', v.transdate, 'status', v.status, 'bon_nr', v.bon_nr)
           ORDER BY v.id), '[]'::jsonb)
      FROM tse_valid_transactions v
     WHERE v.chart_id = p_chart_id
       AND (p_from IS NULL OR v.transdate >= p_from)
       AND (p_to IS NULL OR v.transdate <= p_to)
$function$;

-- Alles für den gedruckten Kassenbeleg samt QR-Code-Inhalt
-- (V0;Kasse;Vorgangsart;Vorgangsdaten;Transaktion;Signaturzähler;Start;Ende;
--  Algorithmus;Zeitformat;Signatur;Schlüssel).
CREATE OR REPLACE FUNCTION tse_receipt(p_id INTEGER)
    RETURNS JSONB
    LANGUAGE sql
    STABLE
AS $function$
    SELECT to_jsonb(t) - 'device_id' || jsonb_build_object(
        'kasse_id', r.kasse_id,
        'chart_accno', c.accno,
        'chart_description', c.description,
        'company', (SELECT company FROM defaults LIMIT 1),
        'address', (SELECT concat_ws(E'\n', nullif(trim(address_street1), ''), nullif(trim(address_street2), ''),
                                     nullif(trim(concat_ws(' ', address_zipcode, address_city)), ''))
                      FROM defaults LIMIT 1),
        'tax_number', (SELECT taxnumber FROM defaults LIMIT 1),
        'vat_id', (SELECT co_ustid FROM defaults LIMIT 1),
        'employee', (SELECT name FROM employee WHERE id = t.employee_id),
        'serial_number', d.serial_number,
        'signature_algorithm', d.signature_algorithm,
        'time_format', d.time_format,
        'public_key', d.public_key,
        'driver', d.driver,
        'storno_beleg', (SELECT o.bon_nr FROM tse_transactions o WHERE o.id = t.storno_of),
        'vat', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                           'ust_schluessel', k.ust_schluessel, 'rate', k.rate, 'description', k.description,
                           'brutto', x.brutto, 'netto', x.netto, 'ust', x.ust) ORDER BY k.ust_schluessel), '[]'::jsonb)
                  FROM (SELECT (l->>'ust_schluessel')::int AS ust_schluessel,
                               sum((l->>'brutto')::numeric) AS brutto,
                               sum((l->>'netto')::numeric) AS netto,
                               sum((l->>'ust')::numeric) AS ust
                          FROM jsonb_array_elements(t.lines) l GROUP BY 1) x
                  JOIN tse_vat_keys k ON k.ust_schluessel = x.ust_schluessel),
        'qr', CASE WHEN t.status = 'signed' THEN concat_ws(';',
                  'V0', r.kasse_id, t.process_type, t.process_data,
                  t.transaction_number::text, t.signature_counter::text,
                  to_char(t.started_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
                  to_char(t.finished_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
                  d.signature_algorithm, d.time_format, t.signature, d.public_key) END)
      FROM tse_transactions t
      JOIN chart c ON c.id = t.chart_id
      LEFT JOIN tse_registers r ON r.chart_id = t.chart_id
      LEFT JOIN tse_devices d ON d.id = t.device_id
     WHERE t.id = p_id
$function$;

-- Bericht eines Tagesabschlusses (Liste, Druck, DSFinV-K).
CREATE OR REPLACE FUNCTION tse_closing_report(p_id INTEGER)
    RETURNS JSONB
    LANGUAGE sql
    STABLE
AS $function$
    SELECT to_jsonb(z) || jsonb_build_object(
        'kasse_id', r.kasse_id,
        'chart_accno', c.accno,
        'chart_description', c.description,
        'company', (SELECT company FROM defaults LIMIT 1),
        'employee', (SELECT name FROM employee WHERE id = z.employee_id),
        'difference', z.counted_balance - z.expected_balance,
        'transactions', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                                    'id', t.id, 'bon_nr', t.bon_nr, 'kind', t.kind, 'status', t.status,
                                    'transdate', t.transdate, 'beleg', t.beleg, 'amount', t.amount,
                                    'description', t.description, 'partner', t.partner,
                                    'transaction_number', t.transaction_number) ORDER BY t.id), '[]'::jsonb)
                           FROM tse_transactions t
                          WHERE t.chart_id = z.chart_id AND t.kind <> 'vorbestand'
                            AND t.id BETWEEN z.first_transaction_id AND z.last_transaction_id))
      FROM tse_closings z
      JOIN chart c ON c.id = z.chart_id
      LEFT JOIN tse_registers r ON r.chart_id = z.chart_id
     WHERE z.id = p_id
$function$;

-- Tagesabschluss: fasst alle Vorgänge seit dem letzten Abschluss zusammen und
-- hält Soll-Bestand, gezählten Bestand und Zählprotokoll fest.
CREATE OR REPLACE FUNCTION tse_close_day(p JSONB)
    RETURNS JSONB
    LANGUAGE plpgsql
AS $function$
DECLARE
    v_chart_id INTEGER := (p->>'chart_id')::int;
    v_last     INTEGER;
    v_id       INTEGER;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM tse_registers WHERE chart_id = v_chart_id) THEN
        RAISE EXCEPTION 'Diese Kasse ist nicht durch eine TSE abgesichert';
    END IF;

    -- Abschlüsse einer Kasse nacheinander, nie zwei gleichzeitig
    PERFORM pg_advisory_xact_lock(hashtext('tse_closing'), v_chart_id);

    SELECT coalesce(max(last_transaction_id), 0) INTO v_last FROM tse_closings WHERE chart_id = v_chart_id;

    INSERT INTO tse_closings (chart_id, z_nr, first_transaction_id, last_transaction_id,
                              expected_balance, counted_balance, counts, summary, note, employee_id)
    SELECT v_chart_id,
           (SELECT coalesce(max(z_nr), 0) + 1 FROM tse_closings WHERE chart_id = v_chart_id),
           min(t.id), max(t.id),
           tse_cash_balance(v_chart_id),
           (p->>'counted_balance')::numeric,
           coalesce(p->'counts', '[]'::jsonb),
           jsonb_build_object(
               'count', count(t.id),
               'failed', count(t.id) FILTER (WHERE t.status = 'failed'),
               'stornos', count(t.id) FILTER (WHERE t.kind = 'storno'),
               'income', coalesce(sum(t.amount) FILTER (WHERE t.amount > 0), 0),
               'expense', coalesce(-sum(t.amount) FILTER (WHERE t.amount < 0), 0),
               'total', coalesce(sum(t.amount), 0),
               'businesscases', (
                   SELECT coalesce(jsonb_agg(to_jsonb(g) ORDER BY g.gv_typ, g.ust_schluessel), '[]'::jsonb)
                     FROM (SELECT l->>'gv_typ' AS gv_typ, (l->>'ust_schluessel')::int AS ust_schluessel,
                                  sum((l->>'brutto')::numeric) AS brutto,
                                  sum((l->>'netto')::numeric) AS netto,
                                  sum((l->>'ust')::numeric) AS ust
                             FROM tse_transactions x, jsonb_array_elements(x.lines) l
                            WHERE x.chart_id = v_chart_id AND x.kind <> 'vorbestand' AND x.id > v_last
                            GROUP BY 1, 2) g)),
           nullif(trim(p->>'note'), ''),
           (p->>'employee_id')::int
      FROM tse_transactions t
     WHERE t.chart_id = v_chart_id AND t.kind <> 'vorbestand' AND t.id > v_last
    RETURNING id INTO v_id;

    RETURN tse_closing_report(v_id);
END;
$function$;

-- Liste der Tagesabschlüsse einer Kasse, jüngster zuerst.
CREATE OR REPLACE FUNCTION tse_closings_list(p_chart_id INTEGER)
    RETURNS JSONB
    LANGUAGE sql
    STABLE
AS $function$
    SELECT coalesce(jsonb_agg(jsonb_build_object(
               'id', z.id, 'z_nr', z.z_nr, 'closed_at', z.closed_at, 'booking_day', z.booking_day,
               'expected_balance', z.expected_balance, 'counted_balance', z.counted_balance,
               'difference', z.counted_balance - z.expected_balance,
               'count', (z.summary->>'count')::int, 'failed', (z.summary->>'failed')::int,
               'income', (z.summary->>'income')::numeric, 'expense', (z.summary->>'expense')::numeric,
               'employee', emp.name, 'note', z.note)
           ORDER BY z.z_nr DESC), '[]'::jsonb)
      FROM tse_closings z
      LEFT JOIN employee emp ON emp.id = z.employee_id
     WHERE z.chart_id = p_chart_id
$function$;

-- DSFinV-K: Inhalt aller Dateien für die Abschlüsse eines Zeitraums, als ein
-- Objekt {Dateiname: [Zeilen]}. Spaltenreihenfolge, Zahlenformat und die
-- index.xml kommen aus der Strukturbeschreibung (backend/api/lib/tse/dsfinvk).
-- Dateien, für die das Kassenbuch nichts aufzeichnet (Agenturen, Terminals,
-- Preisfindung, Zusatzinfos, Abrechnungskreise), bleiben leer.
CREATE OR REPLACE FUNCTION tse_dsfinvk(p_chart_id INTEGER, p_from DATE, p_to DATE, p_version TEXT)
    RETURNS JSONB
    LANGUAGE sql
    STABLE
AS $function$
    WITH firma AS (
        SELECT d.company AS name,
               d.address_street1 AS strasse, d.address_zipcode AS plz, d.address_city AS ort,
               d.taxnumber AS stnr, d.co_ustid AS ustid
          FROM defaults d LIMIT 1
    ),
    z AS (
        SELECT c.*, r.kasse_id,
               to_char(c.closed_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS erstellung
          FROM tse_closings c
          JOIN tse_registers r ON r.chart_id = c.chart_id
         WHERE (p_chart_id IS NULL OR c.chart_id = p_chart_id)
           AND (p_from IS NULL OR c.booking_day >= p_from)
           AND (p_to IS NULL OR c.booking_day <= p_to)
    ),
    bon AS (
        SELECT z.kasse_id, z.erstellung, z.z_nr, t.*,
               coalesce(t.started_at, t.itime) AS beginn,
               coalesce(t.finished_at, t.itime) AS ende
          FROM z
          JOIN tse_transactions t ON t.chart_id = z.chart_id AND t.kind <> 'vorbestand'
                                 AND t.id BETWEEN z.first_transaction_id AND z.last_transaction_id
    ),
    pos AS (
        SELECT b.kasse_id, b.erstellung, b.z_nr, b.id, l.ordinality AS pos_zeile, l.value AS l
          FROM bon b, jsonb_array_elements(b.lines) WITH ORDINALITY l
    )
    SELECT jsonb_build_object(
        'cashpointclosing.csv', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                'Z_KASSE_ID', z.kasse_id, 'Z_ERSTELLUNG', z.erstellung, 'Z_NR', z.z_nr,
                'Z_BUCHUNGSTAG', to_char(z.booking_day, 'YYYY-MM-DD'), 'TAXONOMIE_VERSION', '2.4',
                'Z_START_ID', z.first_transaction_id::text, 'Z_ENDE_ID', z.last_transaction_id::text,
                'NAME', f.name, 'STRASSE', f.strasse, 'PLZ', f.plz, 'ORT', f.ort, 'LAND', 'DEU',
                'STNR', f.stnr, 'USTID', f.ustid,
                'Z_SE_ZAHLUNGEN', (z.summary->>'total')::numeric,
                'Z_SE_BARZAHLUNGEN', (z.summary->>'total')::numeric) ORDER BY z.kasse_id, z.z_nr), '[]'::jsonb)
            FROM z CROSS JOIN firma f),
        'location.csv', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                'Z_KASSE_ID', z.kasse_id, 'Z_ERSTELLUNG', z.erstellung, 'Z_NR', z.z_nr,
                'LOC_NAME', f.name, 'LOC_STRASSE', f.strasse, 'LOC_PLZ', f.plz, 'LOC_ORT', f.ort,
                'LOC_LAND', 'DEU', 'LOC_USTID', f.ustid) ORDER BY z.kasse_id, z.z_nr), '[]'::jsonb)
            FROM z CROSS JOIN firma f),
        'cashregister.csv', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                'Z_KASSE_ID', z.kasse_id, 'Z_ERSTELLUNG', z.erstellung, 'Z_NR', z.z_nr,
                'KASSE_BRAND', 'OpensourceERP', 'KASSE_MODELL', 'Kassenbuch', 'KASSE_SERIENNR', z.kasse_id,
                'KASSE_SW_BRAND', 'OpensourceERP', 'KASSE_SW_VERSION', p_version,
                'KASSE_BASISWAEH_CODE', 'EUR', 'KEINE_UST_ZUORDNUNG', '') ORDER BY z.kasse_id, z.z_nr), '[]'::jsonb)
            FROM z),
        'slaves.csv', '[]'::jsonb,
        'pa.csv', '[]'::jsonb,
        'tse.csv', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                'Z_KASSE_ID', x.kasse_id, 'Z_ERSTELLUNG', x.erstellung, 'Z_NR', x.z_nr,
                'TSE_ID', d.id, 'TSE_SERIAL', d.serial_number, 'TSE_SIG_ALGO', d.signature_algorithm,
                'TSE_ZEITFORMAT', d.time_format, 'TSE_PD_ENCODING', 'UTF-8', 'TSE_PUBLIC_KEY', d.public_key,
                'TSE_ZERTIFIKAT_I', left(coalesce(d.certificate, ''), 1000),
                'TSE_ZERTIFIKAT_II', substring(coalesce(d.certificate, '') from 1001 for 1000))
                ORDER BY x.kasse_id, x.z_nr, d.id), '[]'::jsonb)
            FROM (SELECT DISTINCT kasse_id, erstellung, z_nr, device_id FROM bon WHERE device_id IS NOT NULL) x
            JOIN tse_devices d ON d.id = x.device_id),
        'vat.csv', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                'Z_KASSE_ID', z.kasse_id, 'Z_ERSTELLUNG', z.erstellung, 'Z_NR', z.z_nr,
                'UST_SCHLUESSEL', k.ust_schluessel, 'UST_SATZ', coalesce(k.rate, 0) * 100,
                'UST_BESCHR', k.description) ORDER BY z.kasse_id, z.z_nr, k.ust_schluessel), '[]'::jsonb)
            FROM z CROSS JOIN tse_vat_keys k),
        'businesscases.csv', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                'Z_KASSE_ID', z.kasse_id, 'Z_ERSTELLUNG', z.erstellung, 'Z_NR', z.z_nr,
                'GV_TYP', g->>'gv_typ', 'GV_NAME', '', 'AGENTUR_ID', 0,
                'UST_SCHLUESSEL', (g->>'ust_schluessel')::int,
                'Z_UMS_BRUTTO', (g->>'brutto')::numeric, 'Z_UMS_NETTO', (g->>'netto')::numeric,
                'Z_UST', (g->>'ust')::numeric) ORDER BY z.kasse_id, z.z_nr, g->>'gv_typ'), '[]'::jsonb)
            FROM z, jsonb_array_elements(z.summary->'businesscases') g),
        'payment.csv', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                'Z_KASSE_ID', z.kasse_id, 'Z_ERSTELLUNG', z.erstellung, 'Z_NR', z.z_nr,
                'ZAHLART_TYP', 'Bar', 'ZAHLART_NAME', '',
                'Z_ZAHLART_BETRAG', (z.summary->>'total')::numeric) ORDER BY z.kasse_id, z.z_nr), '[]'::jsonb)
            FROM z),
        'cash_per_currency.csv', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                'Z_KASSE_ID', z.kasse_id, 'Z_ERSTELLUNG', z.erstellung, 'Z_NR', z.z_nr,
                'ZAHLART_WAEH', 'EUR',
                'ZAHLART_BETRAG_WAEH', (z.summary->>'total')::numeric) ORDER BY z.kasse_id, z.z_nr), '[]'::jsonb)
            FROM z),
        'transactions.csv', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                'Z_KASSE_ID', b.kasse_id, 'Z_ERSTELLUNG', b.erstellung, 'Z_NR', b.z_nr,
                'BON_ID', b.id::text, 'BON_NR', b.bon_nr, 'BON_TYP', 'Beleg', 'BON_NAME', '',
                'TERMINAL_ID', b.kasse_id, 'BON_STORNO', CASE WHEN b.kind = 'storno' THEN '1' ELSE '0' END,
                'BON_START', to_char(b.beginn AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                'BON_ENDE', to_char(b.ende AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                'BEDIENER_ID', coalesce(b.employee_id::text, ''), 'BEDIENER_NAME', coalesce(emp.name, ''),
                'UMS_BRUTTO', b.amount, 'KUNDE_NAME', left(coalesce(b.partner, ''), 50), 'KUNDE_ID', '',
                'KUNDE_TYP', '', 'KUNDE_STRASSE', '', 'KUNDE_PLZ', '', 'KUNDE_ORT', '', 'KUNDE_LAND', '',
                'KUNDE_USTID', '', 'BON_NOTIZ', left(coalesce(b.description, ''), 255))
                ORDER BY b.kasse_id, b.z_nr, b.id), '[]'::jsonb)
            FROM bon b LEFT JOIN employee emp ON emp.id = b.employee_id),
        'datapayment.csv', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                'Z_KASSE_ID', b.kasse_id, 'Z_ERSTELLUNG', b.erstellung, 'Z_NR', b.z_nr, 'BON_ID', b.id::text,
                'ZAHLART_TYP', 'Bar', 'ZAHLART_NAME', '', 'ZAHLWAEH_CODE', 'EUR',
                'ZAHLWAEH_BETRAG', b.amount, 'BASISWAEH_BETRAG', b.amount)
                ORDER BY b.kasse_id, b.z_nr, b.id), '[]'::jsonb)
            FROM bon b),
        'lines.csv', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                'Z_KASSE_ID', p.kasse_id, 'Z_ERSTELLUNG', p.erstellung, 'Z_NR', p.z_nr, 'BON_ID', p.id::text,
                'POS_ZEILE', p.pos_zeile::text, 'GUTSCHEIN_NR', '', 'ARTIKELTEXT', left(coalesce(p.l->>'text', ''), 255),
                'POS_TERMINAL_ID', p.kasse_id, 'GV_TYP', p.l->>'gv_typ', 'GV_NAME', '', 'INHAUS', '0',
                'P_STORNO', '0', 'AGENTUR_ID', 0, 'ART_NR', '', 'GTIN', '', 'WARENGR_ID', '', 'WARENGR', '',
                'MENGE', 1, 'FAKTOR', 1, 'EINHEIT', '', 'STK_BR', (p.l->>'brutto')::numeric)
                ORDER BY p.kasse_id, p.z_nr, p.id, p.pos_zeile), '[]'::jsonb)
            FROM pos p),
        'itemamounts.csv', '[]'::jsonb,
        'subitems.csv', '[]'::jsonb,
        'transactions_tse.csv', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                'Z_KASSE_ID', b.kasse_id, 'Z_ERSTELLUNG', b.erstellung, 'Z_NR', b.z_nr, 'BON_ID', b.id::text,
                'TSE_ID', b.device_id, 'TSE_TANR', b.transaction_number,
                'TSE_TA_START', to_char(b.started_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
                'TSE_TA_ENDE', to_char(b.finished_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
                'TSE_TA_VORGANGSART', b.process_type, 'TSE_TA_SIGZ', b.signature_counter,
                'TSE_TA_SIG', b.signature, 'TSE_TA_FEHLER', left(coalesce(b.error, ''), 200),
                'TSE_VORGANGSDATEN', b.process_data)
                ORDER BY b.kasse_id, b.z_nr, b.id), '[]'::jsonb)
            FROM bon b),
        'transactions_vat.csv', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                'Z_KASSE_ID', x.kasse_id, 'Z_ERSTELLUNG', x.erstellung, 'Z_NR', x.z_nr, 'BON_ID', x.id::text,
                'UST_SCHLUESSEL', x.ust_schluessel, 'BON_BRUTTO', x.brutto, 'BON_NETTO', x.netto, 'BON_UST', x.ust)
                ORDER BY x.kasse_id, x.z_nr, x.id, x.ust_schluessel), '[]'::jsonb)
            FROM (SELECT p.kasse_id, p.erstellung, p.z_nr, p.id, (p.l->>'ust_schluessel')::int AS ust_schluessel,
                         sum((p.l->>'brutto')::numeric) AS brutto, sum((p.l->>'netto')::numeric) AS netto,
                         sum((p.l->>'ust')::numeric) AS ust
                    FROM pos p GROUP BY 1, 2, 3, 4, 5) x),
        'lines_vat.csv', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                'Z_KASSE_ID', p.kasse_id, 'Z_ERSTELLUNG', p.erstellung, 'Z_NR', p.z_nr, 'BON_ID', p.id::text,
                'POS_ZEILE', p.pos_zeile::text, 'UST_SCHLUESSEL', (p.l->>'ust_schluessel')::int,
                'POS_BRUTTO', (p.l->>'brutto')::numeric, 'POS_NETTO', (p.l->>'netto')::numeric,
                'POS_UST', (p.l->>'ust')::numeric)
                ORDER BY p.kasse_id, p.z_nr, p.id, p.pos_zeile), '[]'::jsonb)
            FROM pos p),
        'allocation_groups.csv', '[]'::jsonb,
        'references.csv', (SELECT coalesce(jsonb_agg(x.zeile ORDER BY x.kasse_id, x.z_nr, x.id), '[]'::jsonb)
            FROM (
                -- Stornobeleg verweist auf den ursprünglichen Beleg
                SELECT b.kasse_id, b.z_nr, b.id, jsonb_build_object(
                        'Z_KASSE_ID', b.kasse_id, 'Z_ERSTELLUNG', b.erstellung, 'Z_NR', b.z_nr, 'BON_ID', b.id::text,
                        'POS_ZEILE', '', 'REF_TYP', 'Transaktion', 'REF_NAME', '',
                        'REF_DATUM', to_char(o.itime AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                        'REF_Z_KASSE_ID', b.kasse_id, 'REF_Z_NR', oz.z_nr, 'REF_BON_ID', o.id::text) AS zeile
                  FROM bon b
                  JOIN tse_transactions o ON o.id = b.storno_of AND o.kind <> 'vorbestand'
                  LEFT JOIN tse_closings oz ON oz.chart_id = o.chart_id
                                           AND o.id BETWEEN oz.first_transaction_id AND oz.last_transaction_id
                UNION ALL
                -- Barzahlung verweist auf die Rechnung aus der Faktura
                SELECT b.kasse_id, b.z_nr, b.id, jsonb_build_object(
                        'Z_KASSE_ID', b.kasse_id, 'Z_ERSTELLUNG', b.erstellung, 'Z_NR', b.z_nr, 'BON_ID', b.id::text,
                        'POS_ZEILE', '', 'REF_TYP', 'ExterneRechnung', 'REF_NAME', ar.invnumber,
                        'REF_DATUM', to_char(ar.transdate, 'YYYY-MM-DD"T"00:00:00"Z"'),
                        'REF_Z_KASSE_ID', '', 'REF_Z_NR', NULL, 'REF_BON_ID', '') AS zeile
                  FROM bon b
                  JOIN ar ON ar.id = b.trans_id
            ) x)
    )
$function$;

-- ============================================================================
-- SPÄTER SENDEN (geplante Nachrichten)
-- ============================================================================
-- Eine E-Mail oder WhatsApp-Nachricht, die nicht sofort, sondern zu einem
-- gewählten Zeitpunkt hinausgeht. payload hält genau die Daten, die die
-- Sendefunktion des Kanals sonst direkt bekäme (sendEmail, sendWhatsAppMessage …)
-- — samt Anhängen, damit hinausgeht, was der Benutzer beim Planen gesehen hat.
-- Der Hintergrunddienst backend/cli/scheduled-messages.php holt die fälligen
-- Einträge jede Minute und sendet im Namen des Mitarbeiters, der geplant hat.

CREATE TABLE IF NOT EXISTS scheduled_messages (
    id          INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    channel     TEXT NOT NULL,
    send_at     TIMESTAMPTZ NOT NULL,
    status      TEXT NOT NULL DEFAULT 'pending',
    recipient   TEXT,
    subject     TEXT,
    payload     JSONB NOT NULL,
    employee_id INTEGER,
    attempts    INTEGER NOT NULL DEFAULT 0,
    error       TEXT,
    sent_at     TIMESTAMPTZ,
    itime       TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    mtime       TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS scheduled_messages_due_idx ON scheduled_messages (send_at) WHERE status = 'pending';
CREATE INDEX IF NOT EXISTS scheduled_messages_employee_idx ON scheduled_messages (employee_id, status);

COMMENT ON TABLE scheduled_messages IS 'Später senden: geplante E-Mails, WhatsApp-, SMS- und Telegram-Nachrichten mit Sendezeit und Versandstatus';
COMMENT ON COLUMN scheduled_messages.channel IS 'email | whatsapp (Text) | whatsapp_file (Datei im Chat) | whatsapp_document (Beleg-PDF mit Vorlage) | sms | sms_document (Beleg-PDF als Link) | telegram';
COMMENT ON COLUMN scheduled_messages.send_at IS 'Gewünschter Sendezeitpunkt; gesendet wird beim ersten Lauf des Hintergrunddienstes danach';
COMMENT ON COLUMN scheduled_messages.status IS 'pending = wartet | sending = wird gerade gesendet | sent | failed | cancelled';
COMMENT ON COLUMN scheduled_messages.recipient IS 'Empfänger zur Anzeige (Adressen bzw. Rufnummer)';
COMMENT ON COLUMN scheduled_messages.subject IS 'Betreff (E-Mail) bzw. Anfang des Textes (WhatsApp) zur Anzeige';
COMMENT ON COLUMN scheduled_messages.payload IS 'Aufrufdaten der Sendefunktion des Kanals; Anhänge werden nach dem Versand entfernt';
COMMENT ON COLUMN scheduled_messages.employee_id IS 'Mitarbeiter, der geplant hat — in seinem Namen und über sein Postfach wird gesendet';
COMMENT ON COLUMN scheduled_messages.attempts IS 'Zahl der Sendeversuche';
COMMENT ON COLUMN scheduled_messages.error IS 'Fehlermeldung des letzten gescheiterten Versuchs';

-- Rufnummer auf Ziffern mit Landesvorwahl bringen (wie _normalizePhone in
-- backend/api/whatsapp/whatsapp.php), um sie mit whatsapp_messages.phone_number
-- zu vergleichen: führende 0 bzw. fehlendes + wird zur Landesvorwahl der Firma.
CREATE OR REPLACE FUNCTION scheduled_phone_digits(phone text)
RETURNS text LANGUAGE sql STABLE AS $function$
    SELECT CASE
        WHEN c.cleaned = '' THEN ''
        WHEN c.cleaned LIKE '0%' THEN c.cc || substr(c.cleaned, 2)
        WHEN c.cleaned LIKE '+%' THEN substr(c.cleaned, 2)
        ELSE c.cc || c.cleaned END
    FROM (SELECT regexp_replace(COALESCE(phone, ''), '[^+0-9]', '', 'g') AS cleaned,
                 COALESCE(nullif(regexp_replace(COALESCE((SELECT value FROM defaults_oserp WHERE key = 'whatsapp_country_code'), ''), '\D', '', 'g'), ''), '49') AS cc) c
$function$;

-- ============================================================================
-- BANKING: EBICS-Zugang je Bankkonto (zweite Zugangsart neben FinTS)
-- ============================================================================
-- Welche Zugangsart ein Konto benutzt, steht in "enabled": true = EBICS,
-- false = FinTS (sofern in bank_account_fints eingerichtet). So bleibt eine
-- eingerichtete Zugangsart erhalten, wenn auf die andere umgeschaltet wird.
CREATE TABLE IF NOT EXISTS bank_account_ebics (
    id               integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    bank_account_id  integer NOT NULL REFERENCES bank_accounts(id) ON DELETE CASCADE,
    enabled          boolean NOT NULL DEFAULT true,
    ebics_url        text NOT NULL,
    ebics_host_id    varchar(35) NOT NULL,
    ebics_partner_id varchar(35) NOT NULL,
    ebics_user_id    varchar(35) NOT NULL,
    statement_type   varchar(10) NOT NULL DEFAULT 'camt053',
    vop_optout       boolean NOT NULL DEFAULT false,
    status           varchar(20) NOT NULL DEFAULT 'new',
    ini_sent_at      timestamp,
    hia_sent_at      timestamp,
    activated_at     timestamp,
    keyring          text,
    bank_key_hashes  jsonb,
    last_sync        timestamp,
    last_sync_error  text,
    sync_from_date   date,
    itime            timestamp DEFAULT now(),
    mtime            timestamp
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_bank_account_ebics_account ON bank_account_ebics(bank_account_id);

COMMENT ON TABLE bank_account_ebics IS 'EBICS-Zugang eines Bankkontos: Verbindungsdaten der Bank, Stand der Einrichtung und die Schlüssel';
COMMENT ON COLUMN bank_account_ebics.enabled IS 'true = das Konto nutzt EBICS; false = FinTS (EBICS bleibt eingerichtet)';
COMMENT ON COLUMN bank_account_ebics.ebics_host_id IS 'Host-ID der Bank (aus dem EBICS-Vertrag)';
COMMENT ON COLUMN bank_account_ebics.ebics_partner_id IS 'Kunden-ID / Partner-ID (aus dem EBICS-Vertrag)';
COMMENT ON COLUMN bank_account_ebics.ebics_user_id IS 'Teilnehmer-ID / User-ID (aus dem EBICS-Vertrag)';
COMMENT ON COLUMN bank_account_ebics.statement_type IS 'camt053 = Tagesauszug | camt052 = untertägige Umsätze';
COMMENT ON COLUMN bank_account_ebics.vop_optout IS 'Sammelaufträge ohne Empfängerüberprüfung senden (nur mit entsprechender Vereinbarung mit der Bank)';
COMMENT ON COLUMN bank_account_ebics.status IS 'new = noch keine Schlüssel | keys_sent = Schlüssel an die Bank gesendet, wartet auf Freischaltung | active = Bankschlüssel abgeholt, einsatzbereit';
COMMENT ON COLUMN bank_account_ebics.keyring IS 'Schlüsselbund, verschlüsselt (lib/secrets.php); der Unterschriftsschlüssel darin zusätzlich mit dem Unterschrifts-Passwort, das nirgends gespeichert wird';
COMMENT ON COLUMN bank_account_ebics.bank_key_hashes IS 'Hashwerte der Bankschlüssel (x = Authentifikation, e = Verschlüsselung) zum Vergleich mit den Angaben der Bank';
COMMENT ON COLUMN bank_account_ebics.last_sync_error IS 'Fehlermeldung des letzten gescheiterten Abrufs, NULL nach einem erfolgreichen';
