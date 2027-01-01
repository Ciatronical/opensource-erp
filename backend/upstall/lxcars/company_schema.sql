CREATE TABLE cars_lxcars (
    c_id      integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    c_ow      integer NOT NULL,
    c_ln      varchar(10) NOT NULL,
    c_2       varchar(4),
    c_3       varchar(10),
    c_em      varchar(6),
    c_mkb     varchar(20),
    c_t       varchar(5),
    c_d       date,
    c_hu      date,
    c_fin     varchar(30),
    c_st      varchar(30),
    c_wt      varchar(30),
    c_st_l    varchar(30),
    c_wt_l    varchar(30),
    c_it      timestamp DEFAULT now(),
    c_mt      varchar(30),
    c_e_id    varchar(30),
    c_text    text,
    c_m       varchar(5),
    c_color   varchar(30),
    c_gart    varchar(30),
    c_st_z    varchar(30),
    c_wt_z    varchar(30),
    c_km      integer,
    chk_c_ln  boolean DEFAULT true,
    chk_c_2   boolean DEFAULT true,
    chk_c_3   boolean DEFAULT true,
    chk_c_em  boolean DEFAULT true,
    chk_fin   boolean DEFAULT true,
    chk_c_hu  boolean DEFAULT true,
    chk_c_d   boolean DEFAULT true,
    c_sk      boolean DEFAULT false,
    c_zrk     integer,
    c_zrd     date,
    c_bf      date,
    c_wd      date,
    -- „Fällig“-Markierung je Wartungsfeld (von Hand gesetzt; erlischt, sobald das Feld einen neuen Wert bekommt)
    c_zrd_due boolean DEFAULT false,
    c_zrk_due boolean DEFAULT false,
    c_bf_due  boolean DEFAULT false,
    c_wd_due  boolean DEFAULT false,
    c_finchk  char(1),
    c_pb      boolean DEFAULT false,
    c_hu_notify boolean DEFAULT true,
    kba_id          integer,
    scan_detail_id  text,
    scan_id         text,
    filename        text,
    c_ktype         integer,
    c_ktype_desc    text,
    installed_engines text,
    aag_checked_at  timestamptz,   -- letzte automatische AAG-Ermittlung (Ktype/Motorcode); NULL = beim Öffnen einmal versuchen
    phone_order     jsonb,         -- Reihenfolge der Kunden-Telefonnummern je Fahrzeug (Faktura, Drag & Drop); erste = primär
    CONSTRAINT cars_lxcars_c_ln_unique UNIQUE (c_ln),
    CONSTRAINT cars_lxcars_c_fin_unique UNIQUE (c_fin),
    CONSTRAINT cars_lxcars_scan_detail_unique UNIQUE (scan_detail_id),
    CONSTRAINT cars_lxcars_scan_unique UNIQUE (scan_id)
);

CREATE INDEX IF NOT EXISTS idx_cars_lxcars_c_ln ON public.cars_lxcars (c_ln);

-- Migration: Wartungsfelder aus dem alten LxCars sind dort text, OSERP rechnet mit date
-- (to_char/date_trunc im Druck und in der Fahrzeugmaske). Der Upstall ergänzt nur
-- fehlende Spalten, Typen zieht er nicht nach. Umgestellt wird nur, wenn jeder
-- vorhandene Wert als Datum lesbar ist — sonst bleibt die Spalte unangetastet.
DO $$ DECLARE col TEXT; expr TEXT; unlesbar BOOLEAN; BEGIN
    FOREACH col IN ARRAY ARRAY['c_zrd', 'c_bf', 'c_wd'] LOOP
        IF EXISTS (SELECT 1 FROM information_schema.columns
                    WHERE table_schema = 'public' AND table_name = 'cars_lxcars'
                      AND column_name = col AND data_type IN ('text', 'character varying')) THEN
            expr := format($f$CASE
                WHEN NULLIF(trim(%1$I), '') IS NULL THEN NULL
                WHEN trim(%1$I) ~ '^\d{4}-\d{1,2}-\d{1,2}$' THEN trim(%1$I)::date
                WHEN trim(%1$I) ~ '^\d{1,2}\.\d{1,2}\.\d{4}$' THEN to_date(trim(%1$I), 'DD.MM.YYYY')
                WHEN trim(%1$I) ~ '^\d{1,2}[./]\d{4}$' THEN to_date(replace(trim(%1$I), '.', '/'), 'MM/YYYY')
                WHEN trim(%1$I) ~ '^\d{1,2}[./]\d{2}$' THEN to_date(replace(trim(%1$I), '.', '/'), 'MM/YY')
            END$f$, col);
            BEGIN
                EXECUTE format('SELECT EXISTS (SELECT 1 FROM cars_lxcars WHERE NULLIF(trim(%I), %L) IS NOT NULL AND (%s) IS NULL)', col, '', expr)
                   INTO unlesbar;
                IF unlesbar THEN
                    RAISE NOTICE 'cars_lxcars.% enthält nicht lesbare Datumswerte, bleibt text', col;
                ELSE
                    EXECUTE format('ALTER TABLE cars_lxcars ALTER COLUMN %I TYPE date USING (%s)', col, expr);
                END IF;
            EXCEPTION WHEN others THEN
                RAISE NOTICE 'cars_lxcars.% nicht auf date umgestellt: %', col, SQLERRM;
            END;
        END IF;
    END LOOP;
END $$;

-- Migration: Fahrzeuge mit bereits ermitteltem Ktype UND Motorcodes gelten als geprüft,
-- sonst würde jedes davon nach dem Update beim ersten Öffnen noch einmal AAG abfragen
UPDATE cars_lxcars SET aag_checked_at = now()
 WHERE aag_checked_at IS NULL AND c_ktype IS NOT NULL AND TRIM(COALESCE(installed_engines, '')) <> '';
CREATE INDEX IF NOT EXISTS idx_cars_lxcars_c_m  ON public.cars_lxcars (c_m);
CREATE INDEX IF NOT EXISTS idx_cars_lxcars_c_ow ON public.cars_lxcars (c_ow);
CREATE INDEX IF NOT EXISTS idx_cars_lxcars_c_t  ON public.cars_lxcars (c_t);

CREATE TABLE IF NOT EXISTS oe_ext (
    oe_id          integer NOT NULL REFERENCES oe(id) ON DELETE CASCADE,
    c_id           integer REFERENCES cars_lxcars(c_id) ON DELETE SET NULL,
    km_stand       integer,
    kfz_ort        text,
    gedruckt       boolean DEFAULT false,
    intern         boolean DEFAULT false,
    bringetermin   timestamp,
    fertigstellung timestamp,
    status         text,
    kennzeichen      text,
    no_whatsapp    boolean DEFAULT false,
    asanetwork_sent_at timestamp,
    -- Reparaturzeit (docs/features/lxcars.md → Reparaturzeit): Minuten, Druckschalter,
    -- Quelle 'auto' (gemessen) | 'manuell' | 'gutachten'
    reparaturzeit_minuten integer,
    reparaturzeit_drucken boolean DEFAULT false,
    reparaturzeit_quelle  text,
    CONSTRAINT oe_ext_pkey PRIMARY KEY (oe_id)
);

CREATE INDEX IF NOT EXISTS idx_oe_ext_c_id ON public.oe_ext (c_id);

CREATE TABLE IF NOT EXISTS ar_ext (
    ar_id          integer NOT NULL REFERENCES ar(id) ON DELETE CASCADE,
    c_id           integer REFERENCES cars_lxcars(c_id) ON DELETE SET NULL,
    km_stand       integer,
    fertigstellung date,
    reparaturzeit_minuten integer,
    reparaturzeit_drucken boolean DEFAULT false,
    reparaturzeit_quelle  text,
    CONSTRAINT ar_ext_pkey PRIMARY KEY (ar_id)
);

CREATE INDEX IF NOT EXISTS idx_ar_ext_c_id ON public.ar_ext (c_id);

-- Belegchronik (record_history_log aus der CRM-Basis, die vor den Erweiterungen
-- läuft): Kilometerstand, Termine, Wartungsdaten je Auftrag/Rechnung mitschreiben
DO $$ DECLARE t TEXT; BEGIN
    IF to_regproc('record_history_log') IS NULL THEN
        RETURN;
    END IF;
    FOREACH t IN ARRAY ARRAY['oe_ext', 'ar_ext'] LOOP
        IF to_regclass(t) IS NOT NULL AND NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = t || '_record_history') THEN
            EXECUTE format('CREATE TRIGGER %I AFTER INSERT OR UPDATE OR DELETE ON %I FOR EACH ROW EXECUTE FUNCTION record_history_log()', t || '_record_history', t);
        END IF;
    END LOOP;
END $$;

CREATE TABLE IF NOT EXISTS ar_defects (
    id              INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    ar_id           INTEGER NOT NULL REFERENCES ar(id) ON DELETE CASCADE,
    defect_code         text NOT NULL,
    defect_description text NOT NULL,
    defect_class       text NOT NULL,
    note                text,
    sort_order          INTEGER DEFAULT 0
);

CREATE INDEX IF NOT EXISTS idx_ar_defects_ar_id ON public.ar_defects (ar_id);

CREATE TABLE fs_scans_lxcars (
    itime                 TIMESTAMP WITHOUT TIME ZONE DEFAULT ( NOW() AT TIME ZONE 'utc'),
    deleted_at            TIMESTAMP WITHOUT TIME ZONE,
    scan_detail_id         TEXT UNIQUE,
    scan_id             TEXT UNIQUE,
    ez                     TEXT,
    ez_string            TEXT,
    hsn                    TEXT,
    tsn                    TEXT,
    vsn                    TEXT,
    field_2_2            TEXT,
    vin                    TEXT,
    d3                    TEXT,
    registrationnumber    TEXT,
    name1                TEXT,
    name2                TEXT,
    firstname            TEXT,
    address1            TEXT,
    address2            TEXT,
    j                    TEXT,
    field_4                TEXT,
    field_3                TEXT,
    d1                    TEXT,
    d2_1                TEXT,
    d2_2                TEXT,
    d2_3                TEXT,
    d2_4                TEXT,
    field_2                TEXT,
    field_5_1            TEXT,
    field_5_2            TEXT,
    v9                    TEXT,
    field_14            TEXT,
    p3                    TEXT,
    field_10            TEXT,
    field_14_1            TEXT,
    p1                    TEXT,
    l                    TEXT,
    field_9                TEXT,
    p2_p4                TEXT,
    t                    TEXT,
    field_18            TEXT,
    field_19            TEXT,
    field_20            TEXT,
    g                    TEXT,
    field_12            TEXT,
    field_13            TEXT,
    q                    TEXT,
    v7                    TEXT,
    f1                    TEXT,
    f2                    TEXT,
    field_7_1            TEXT,
    field_7_2            TEXT,
    field_7_3            TEXT,
    field_8_1            TEXT,
    field_8_2            TEXT,
    field_8_3            TEXT,
    u1                    TEXT,
    u2                    TEXT,
    u3                    TEXT,
    o1                    TEXT,
    o2                    TEXT,
    s1                    TEXT,
    s2                    TEXT,
    field_15_1            TEXT,
    field_15_2            TEXT,
    field_15_3            TEXT,
    r                    TEXT,
    field_11            TEXT,
    k                    TEXT,
    field_6                TEXT,
    field_17            TEXT,
    field_16            TEXT,
    field_21            TEXT,
    field_22            TEXT,
    hu                    TEXT,
    creation_date        TEXT,
    creation_city        TEXT,
    document_id            TEXT,
    maker                TEXT,
    model                TEXT,
    powerkw                TEXT,
    powerhpkw            TEXT,
    ccm                    TEXT,
    fuel                TEXT,
    fuelcode            TEXT,
    filename            TEXT
);

-- Trigger: pg_notify bei neuem Fahrzeugschein-Scan (SSE -> Scanliste live)
-- Nutzt den gleichen Channel wie Faktura, damit der bestehende SSE-Listener greift
CREATE OR REPLACE FUNCTION notify_fs_scan() RETURNS trigger AS $$
BEGIN
    PERFORM pg_notify('faktura_change', json_build_object(
        'action', TG_OP,
        'table', 'fs_scans_lxcars',
        'id', NEW.scan_id
    )::TEXT);
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'fs_scans_notify') THEN
        CREATE TRIGGER fs_scans_notify
            AFTER INSERT ON fs_scans_lxcars
            FOR EACH ROW
            EXECUTE FUNCTION notify_fs_scan();
    END IF;
END $$;

-- Fahrzeugschein-Scan je Fahrzeug: dauerhafte Kopie der Scan-Rohdaten, fest mit der
-- Fahrzeug-ID verknüpft. fs_scans_lxcars ist nur die Scanliste (Eingang), kba_lxcars
-- gilt je HSN/TSN/D2 für alle Fahrzeuge eines Typs — wechselt die TSN, wechselt dort
-- der Datensatz. Was auf dem Schein DIESES Fahrzeugs steht, bleibt hier erhalten.
-- Ein erneuter Scan desselben Fahrzeugs ergibt eine weitere Zeile, angezeigt wird der jüngste.
CREATE TABLE IF NOT EXISTS car_scans_lxcars (
    id                    INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    c_id                  INTEGER NOT NULL REFERENCES cars_lxcars(c_id) ON DELETE CASCADE,
    linked_at             TIMESTAMP WITHOUT TIME ZONE DEFAULT (NOW() AT TIME ZONE 'utc'),
    itime                 TIMESTAMP WITHOUT TIME ZONE,
    scan_detail_id        TEXT,
    scan_id               TEXT,
    ez                    TEXT,
    ez_string             TEXT,
    hsn                   TEXT,
    tsn                   TEXT,
    vsn                   TEXT,
    field_2_2             TEXT,
    vin                   TEXT,
    d3                    TEXT,
    registrationnumber    TEXT,
    name1                 TEXT,
    name2                 TEXT,
    firstname             TEXT,
    address1              TEXT,
    address2              TEXT,
    j                     TEXT,
    field_4               TEXT,
    field_3               TEXT,
    d1                    TEXT,
    d2_1                  TEXT,
    d2_2                  TEXT,
    d2_3                  TEXT,
    d2_4                  TEXT,
    field_2               TEXT,
    field_5_1             TEXT,
    field_5_2             TEXT,
    v9                    TEXT,
    field_14              TEXT,
    p3                    TEXT,
    field_10              TEXT,
    field_14_1            TEXT,
    p1                    TEXT,
    l                     TEXT,
    field_9               TEXT,
    p2_p4                 TEXT,
    t                     TEXT,
    field_18              TEXT,
    field_19              TEXT,
    field_20              TEXT,
    g                     TEXT,
    field_12              TEXT,
    field_13              TEXT,
    q                     TEXT,
    v7                    TEXT,
    f1                    TEXT,
    f2                    TEXT,
    field_7_1             TEXT,
    field_7_2             TEXT,
    field_7_3             TEXT,
    field_8_1             TEXT,
    field_8_2             TEXT,
    field_8_3             TEXT,
    u1                    TEXT,
    u2                    TEXT,
    u3                    TEXT,
    o1                    TEXT,
    o2                    TEXT,
    s1                    TEXT,
    s2                    TEXT,
    field_15_1            TEXT,
    field_15_2            TEXT,
    field_15_3            TEXT,
    r                     TEXT,
    field_11              TEXT,
    k                     TEXT,
    field_6               TEXT,
    field_17              TEXT,
    field_16              TEXT,
    field_21              TEXT,
    field_22              TEXT,
    hu                    TEXT,
    creation_date         TEXT,
    creation_city         TEXT,
    document_id           TEXT,
    maker                 TEXT,
    model                 TEXT,
    powerkw               TEXT,
    powerhpkw             TEXT,
    ccm                   TEXT,
    fuel                  TEXT,
    fuelcode              TEXT,
    filename              TEXT,
    CONSTRAINT car_scans_lxcars_unique UNIQUE (c_id, scan_id)
);

COMMENT ON TABLE car_scans_lxcars IS 'Fahrzeugschein-Scan je Fahrzeug (dauerhafte Kopie aus fs_scans_lxcars, unabhängig von kba_lxcars)';

-- Verknüpft einen Scan der Scanliste dauerhaft mit einem Fahrzeug (idempotent).
CREATE OR REPLACE FUNCTION car_scan_link_lxcars(p_c_id INTEGER, p_scan_id TEXT) RETURNS void AS $$
    INSERT INTO car_scans_lxcars (c_id,
        itime, scan_detail_id, scan_id, ez, ez_string, hsn, tsn, vsn,
        field_2_2, vin, d3, registrationnumber, name1, name2, firstname, address1,
        address2, j, field_4, field_3, d1, d2_1, d2_2, d2_3,
        d2_4, field_2, field_5_1, field_5_2, v9, field_14, p3, field_10,
        field_14_1, p1, l, field_9, p2_p4, t, field_18, field_19,
        field_20, g, field_12, field_13, q, v7, f1, f2,
        field_7_1, field_7_2, field_7_3, field_8_1, field_8_2, field_8_3, u1, u2,
        u3, o1, o2, s1, s2, field_15_1, field_15_2, field_15_3,
        r, field_11, k, field_6, field_17, field_16, field_21, field_22,
        hu, creation_date, creation_city, document_id, maker, model, powerkw, powerhpkw,
        ccm, fuel, fuelcode, filename)
    SELECT p_c_id,
        s.itime, s.scan_detail_id, s.scan_id, s.ez, s.ez_string, s.hsn, s.tsn, s.vsn,
        s.field_2_2, s.vin, s.d3, s.registrationnumber, s.name1, s.name2, s.firstname, s.address1,
        s.address2, s.j, s.field_4, s.field_3, s.d1, s.d2_1, s.d2_2, s.d2_3,
        s.d2_4, s.field_2, s.field_5_1, s.field_5_2, s.v9, s.field_14, s.p3, s.field_10,
        s.field_14_1, s.p1, s.l, s.field_9, s.p2_p4, s.t, s.field_18, s.field_19,
        s.field_20, s.g, s.field_12, s.field_13, s.q, s.v7, s.f1, s.f2,
        s.field_7_1, s.field_7_2, s.field_7_3, s.field_8_1, s.field_8_2, s.field_8_3, s.u1, s.u2,
        s.u3, s.o1, s.o2, s.s1, s.s2, s.field_15_1, s.field_15_2, s.field_15_3,
        s.r, s.field_11, s.k, s.field_6, s.field_17, s.field_16, s.field_21, s.field_22,
        s.hu, s.creation_date, s.creation_city, s.document_id, s.maker, s.model, s.powerkw, s.powerhpkw,
        s.ccm, s.fuel, s.fuelcode, s.filename
    FROM fs_scans_lxcars s
    WHERE s.scan_id = p_scan_id
    ON CONFLICT (c_id, scan_id) DO NOTHING;
$$ LANGUAGE sql;

-- Nachtrag für Fahrzeuge, die vor Einführung der Tabelle gescannt wurden: jüngster Scan
-- mit derselben FIN. Nur für Fahrzeuge ohne eigenen Scan, daher beliebig oft ausführbar.
DO $$ BEGIN
    PERFORM car_scan_link_lxcars(m.c_id, m.scan_id)
    FROM (
        SELECT DISTINCT ON (c.c_id) c.c_id, s.scan_id
        FROM cars_lxcars c
        JOIN fs_scans_lxcars s ON upper(trim(s.vin)) = upper(trim(c.c_fin))
        WHERE trim(coalesce(c.c_fin, '')) <> ''
          AND s.scan_id IS NOT NULL
          AND NOT EXISTS (SELECT 1 FROM car_scans_lxcars x WHERE x.c_id = c.c_id)
        ORDER BY c.c_id, s.itime DESC NULLS LAST
    ) m;
EXCEPTION WHEN others THEN
    RAISE NOTICE 'car_scans_lxcars: Nachtrag übersprungen: %', SQLERRM;
END $$;

CREATE TABLE kba_lxcars (
    id                INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    hsn                TEXT NOT NULL CHECK (hsn ~ '^\d{4}$'),
    tsn                TEXT NOT NULL,
    hersteller        TEXT NOT NULL,
    marke            TEXT NOT NULL,
    name            TEXT,
    datum            TEXT,
    klasse            TEXT,
    aufbau            TEXT,
    kraftstoff        TEXT,
    leistung        TEXT,
    hubraum            TEXT,
    achsen            TEXT,
    antrieb            TEXT,
    sitze            TEXT,
    masse            TEXT,
    fhzart            TEXT,
    d3                TEXT,
    j                TEXT,
    field_4            TEXT,
    d1                TEXT,
    d2                TEXT,
    field_2            TEXT,
    field_5            TEXT,
    v9                TEXT,
    field_14        TEXT,
    p3                TEXT,
    field_10        TEXT,
    field_14_1        TEXT,
    p1                TEXT,
    l                TEXT,
    field_9            TEXT,
    p2_p4            TEXT,
    t                TEXT,
    field_18        TEXT,
    field_19        TEXT,
    field_20        TEXT,
    g                TEXT,
    field_12        TEXT,
    field_13        TEXT,
    q                TEXT,
    v7                TEXT,
    f1                TEXT,
    f2                TEXT,
    field_7_1        TEXT,
    field_7_2        TEXT,
    field_7_3        TEXT,
    field_8_1        TEXT,
    field_8_2        TEXT,
    field_8_3        TEXT,
    u1                TEXT,
    u2                TEXT,
    u3                TEXT,
    o1                TEXT,
    o2                TEXT,
    s1                TEXT,
    s2                TEXT,
    field_15_1        TEXT,
    field_15_2        TEXT,
    field_15_3        TEXT,
    k                TEXT,
    field_6            TEXT,
    field_17        TEXT,
    field_21        TEXT,
    CONSTRAINT kba_lxcars_unique UNIQUE (hsn, tsn, d2)
);

-- Fahrzeugart aus der Fahrzeugklasse ableiten (carFhzartSql in cars.php)
CREATE INDEX IF NOT EXISTS idx_kba_lxcars_klasse ON kba_lxcars (klasse);

CREATE TABLE IF NOT EXISTS special_kba_lxcars (
    id                INTEGER NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    c_id              INTEGER UNIQUE REFERENCES cars_lxcars(c_id) ON DELETE CASCADE,
    hsn               TEXT NOT NULL,
    tsn               TEXT NOT NULL,
    hersteller        TEXT NOT NULL,
    marke             TEXT NOT NULL,
    name              TEXT,
    datum             TEXT,
    klasse            TEXT,
    aufbau            TEXT,
    kraftstoff        TEXT,
    leistung          TEXT,
    hubraum           TEXT,
    achsen            TEXT,
    antrieb           TEXT,
    sitze             TEXT,
    masse             TEXT,
    fhzart            TEXT,
    d3                TEXT,
    j                 TEXT,
    field_4           TEXT,
    d1                TEXT,
    d2                TEXT,
    field_2           TEXT,
    field_5           TEXT,
    v9                TEXT,
    field_14          TEXT,
    p3                TEXT,
    field_10          TEXT,
    field_14_1        TEXT,
    p1                TEXT,
    l                 TEXT,
    field_9           TEXT,
    p2_p4             TEXT,
    t                 TEXT,
    field_18          TEXT,
    field_19          TEXT,
    field_20          TEXT,
    g                 TEXT,
    field_12          TEXT,
    field_13          TEXT,
    q                 TEXT,
    v7                TEXT,
    f1                TEXT,
    f2                TEXT,
    field_7_1         TEXT,
    field_7_2         TEXT,
    field_7_3         TEXT,
    field_8_1         TEXT,
    field_8_2         TEXT,
    field_8_3         TEXT,
    u1                TEXT,
    u2                TEXT,
    u3                TEXT,
    o1                TEXT,
    o2                TEXT,
    s1                TEXT,
    s2                TEXT,
    field_15_1        TEXT,
    field_15_2        TEXT,
    field_15_3        TEXT,
    k                 TEXT,
    field_6           TEXT,
    field_17          TEXT,
    field_21          TEXT
);

CREATE INDEX IF NOT EXISTS idx_special_kba_lxcars_c_id ON special_kba_lxcars(c_id);
CREATE INDEX IF NOT EXISTS idx_special_kba_lxcars_hsn_tsn ON special_kba_lxcars(hsn, tsn);

-- kba_lxcars ist Stammdaten: neue HSN dürfen nicht durch Anwendungscode angelegt werden.
-- Erlaubt: neue D2-Varianten für bereits bekannte HSN (resolveKbaWithD2 Phase 3).
-- Verboten: HSN-Werte die noch nicht in der Tabelle existieren.
-- Ausnahme: initialer CSV-Import setzt kba.allow_new_hsn = 'on' (SET LOCAL in importCsvToTable).
CREATE OR REPLACE FUNCTION kba_lxcars_protect_hsn()
RETURNS TRIGGER AS $$
BEGIN
    -- HSN-Format: genau 4 Ziffern (DB-Ebene, ergänzt CHECK-Constraint)
    IF NEW.hsn !~ '^\d{4}$' THEN
        RAISE EXCEPTION 'kba_lxcars: Ungültige HSN "%" — nur genau 4 Ziffern erlaubt.', NEW.hsn;
    END IF;
    -- Neue HSN nur während initialem CSV-Import erlaubt (SET LOCAL kba.allow_new_hsn = ''on'' in importCsvToTable)
    IF current_setting('kba.allow_new_hsn', true) IS DISTINCT FROM 'on' THEN
        IF NOT EXISTS (SELECT 1 FROM kba_lxcars WHERE hsn = NEW.hsn) THEN
            RAISE EXCEPTION 'kba_lxcars ist Stammdaten: Neue HSN "%" nicht erlaubt. Bitte HSN und TSN prüfen.', NEW.hsn;
        END IF;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS kba_lxcars_hsn_guard ON kba_lxcars;
CREATE TRIGGER kba_lxcars_hsn_guard
    BEFORE INSERT ON kba_lxcars
    FOR EACH ROW EXECUTE FUNCTION kba_lxcars_protect_hsn();

CREATE TABLE IF NOT EXISTS instructions_lxcars (
    id              INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    description     TEXT NOT NULL,
    usage_count     INTEGER DEFAULT 1,
    instruction_number TEXT,
    avg_minutes     INTEGER DEFAULT 0,
    completed_count INTEGER DEFAULT 0,
    CONSTRAINT instructions_lxcars_desc_unique UNIQUE (description)
);

CREATE INDEX IF NOT EXISTS idx_instructions_lxcars_desc ON public.instructions_lxcars (description);

CREATE TABLE IF NOT EXISTS oe_instructions_lxcars (
    id              INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    oe_id           INTEGER NOT NULL REFERENCES oe(id) ON DELETE CASCADE,
    description     TEXT NOT NULL,
    done            BOOLEAN DEFAULT false,
    sort_order      INTEGER DEFAULT 0,
    instruction_number TEXT,
    planned_minutes INTEGER DEFAULT 0,
    actual_minutes  INTEGER DEFAULT 0,
    employee_id     INTEGER,
    car_instruction_id INTEGER
);

COMMENT ON COLUMN oe_instructions_lxcars.car_instruction_id IS 'Herkunft: Standard-Anweisung des Fahrzeugs (car_instructions_lxcars.id)';

CREATE INDEX IF NOT EXISTS idx_oe_instructions_lxcars_oe_id ON public.oe_instructions_lxcars (oe_id);

-- Zeiterfassung: Timer-Spalten
ALTER TABLE oe_instructions_lxcars ADD COLUMN IF NOT EXISTS timer_started_at TIMESTAMP;
ALTER TABLE oe_instructions_lxcars ADD COLUMN IF NOT EXISTS timer_employee_id INTEGER;
ALTER TABLE oe_instructions_lxcars ADD COLUMN IF NOT EXISTS done_at TIMESTAMP;

CREATE INDEX IF NOT EXISTS idx_oe_instructions_lxcars_done_at ON oe_instructions_lxcars (done_at);

-- Migration: done_at fuer bestehende erledigte Anweisungen nachtraeglich setzen
UPDATE oe_instructions_lxcars SET done_at = NOW() WHERE done = true AND done_at IS NULL;

-- Nummernkreis in defaults_oserp initialisieren
INSERT INTO defaults_oserp (key, value) VALUES ('instructionnumber', '100') ON CONFLICT (key) DO NOTHING;

-- Ausführungszeiten je Arbeitsanweisung: jede Timer-Sitzung (Start/Stopp)
-- wird automatisch festgehalten, tageweise geteilt und mit den Nettominuten
-- (Arbeitszeit abzüglich Pausen) bewertet. Auswertungen rechnen die Ist-Zeit
-- damit dem Tag des Arbeitsbeginns zu, nicht der Fertigstellung.
-- source: timer (Start/Stopp), manual (von Hand eingetragene Ist-Minuten)
CREATE TABLE IF NOT EXISTS oe_instruction_times_lxcars (
    id              INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    instruction_id  INTEGER NOT NULL REFERENCES oe_instructions_lxcars(id) ON DELETE CASCADE,
    oe_id           INTEGER NOT NULL,
    employee_id     INTEGER,
    started_at      TIMESTAMP NOT NULL,
    stopped_at      TIMESTAMP NOT NULL,
    minutes         INTEGER NOT NULL DEFAULT 0,
    source          TEXT NOT NULL DEFAULT 'timer',
    itime           TIMESTAMP DEFAULT now()
);
INSERT INTO defaults_oserp (key, value) VALUES ('instructionprefix', '') ON CONFLICT (key) DO NOTHING;
INSERT INTO defaults_oserp (key, value) VALUES ('lxcars_order_statuses', 'Angenommen, In Arbeit, Warte auf Teile, Fertig, Abgeholt') ON CONFLICT (key) DO NOTHING;
INSERT INTO defaults_oserp (key, value) VALUES ('lxcars_kfz_ort_options', 'Fahrzeug hier, nicht hier, Bestellung, Sonstiges zur Rep gebracht') ON CONFLICT (key) DO NOTHING;
INSERT INTO defaults_oserp (key, value) VALUES ('lxcars_hu_vorlauf_monate', '2') ON CONFLICT (key) DO NOTHING;
INSERT INTO defaults_oserp (key, value) VALUES ('lxcars_hu_trigger_descriptions', 'Hauptuntersuchung, Nachkontrolle') ON CONFLICT (key) DO NOTHING;
INSERT INTO defaults_oserp (key, value) VALUES ('lxcars_default_abgabezeit', '08:00') ON CONFLICT (key) DO NOTHING;
INSERT INTO defaults_oserp (key, value) VALUES ('lxcars_default_fertigstellungszeit', '17:00') ON CONFLICT (key) DO NOTHING;
INSERT INTO defaults_oserp (key, value) VALUES ('lxcars_time_range', '07:00-18:00') ON CONFLICT (key) DO NOTHING;
-- WhatsApp: eingehende Dateien mit einem dieser Wörter im Namen sind kein Fahrzeugschein (kein Scanner-Button)
INSERT INTO defaults_oserp (key, value) VALUES ('lxcars_scan_exclude_keywords', 'Rechnung, Angebot, Auftrag, Lieferschein, Gutschrift, Mahnung, Kostenvoranschlag, Quittung, Vertrag, Gutachten, Invoice') ON CONFLICT (key) DO NOTHING;
INSERT INTO defaults_oserp (key, value) VALUES ('lxcars_hu_brief_text', E'Sehr geehrte/r {anrede} {name},\n\nfür folgende Fahrzeuge steht die Hauptuntersuchung (HU) an:\n\n{fahrzeugliste}\n\nWir möchten Sie daran erinnern, rechtzeitig einen Termin für die Hauptuntersuchung zu vereinbaren. Gerne können Sie die HU bei uns in der Werkstatt durchführen lassen.\n\nVereinbaren Sie jetzt Ihren Termin unter der bekannten Telefonnummer oder antworten Sie einfach auf dieses Schreiben.\n\nMit freundlichen Grüßen\n\n{mitarbeiter}') ON CONFLICT (key) DO NOTHING;

-- Trigger: pg_notify bei Anweisungs-Aenderungen (SSE fuer Echtzeit-Updates in Faktura)
-- Nutzt den gleichen Channel wie Faktura, damit der bestehende SSE-Listener greift
CREATE OR REPLACE FUNCTION notify_instruction_change() RETURNS trigger AS $$
BEGIN
    PERFORM pg_notify('faktura_change', json_build_object(
        'action', TG_OP,
        'table', 'oe_instructions_lxcars',
        'id', COALESCE(NEW.oe_id, OLD.oe_id)
    )::TEXT);
    RETURN COALESCE(NEW, OLD);
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'instructions_faktura_notify') THEN
        CREATE TRIGGER instructions_faktura_notify
            AFTER INSERT OR UPDATE OR DELETE ON oe_instructions_lxcars
            FOR EACH ROW
            EXECUTE FUNCTION notify_instruction_change();
    END IF;
END $$;

-- Reparaturzeit messen (docs/features/lxcars.md → Reparaturzeit)
-- Start = Bringetermin, ohne Bringetermin die Anlage des Auftrags (oe.itime);
-- Ende = letzte abgehakte Arbeitsanweisung. Solange eine Anweisung offen ist
-- oder keine existiert, gibt es keinen Messwert. Ein von Hand eingetragener
-- oder aus dem Gutachten übernommener Wert (Quelle manuell/gutachten) bleibt
-- unangetastet; nur Quelle NULL/auto wird nachgeführt.
CREATE OR REPLACE FUNCTION reparaturzeit_messen(p_oe_id INTEGER, p_bringetermin TIMESTAMP) RETURNS INTEGER AS $$
    SELECT CASE
             WHEN COUNT(i.id) = 0
               OR COUNT(*) FILTER (WHERE NOT i.done) > 0
               OR MAX(i.done_at) IS NULL
               OR MAX(i.done_at) <= COALESCE(p_bringetermin, o.itime, o.transdate::timestamp)
             THEN NULL
             ELSE FLOOR(EXTRACT(EPOCH FROM (MAX(i.done_at) - COALESCE(p_bringetermin, o.itime, o.transdate::timestamp))) / 60)::INTEGER
           END
      FROM oe o
      LEFT JOIN oe_instructions_lxcars i ON i.oe_id = o.id
     WHERE o.id = p_oe_id
     GROUP BY o.itime, o.transdate
$$ LANGUAGE sql STABLE;

CREATE OR REPLACE FUNCTION reparaturzeit_sync(p_oe_id INTEGER) RETURNS VOID AS $$
DECLARE
    v_alt     INTEGER;
    v_quelle  TEXT;
    v_bringe  TIMESTAMP;
    v_neu     INTEGER;
BEGIN
    IF p_oe_id IS NULL THEN RETURN; END IF;
    SELECT reparaturzeit_minuten, reparaturzeit_quelle, bringetermin
      INTO v_alt, v_quelle, v_bringe
      FROM oe_ext WHERE oe_id = p_oe_id;
    IF v_quelle IS NOT NULL AND v_quelle <> 'auto' THEN RETURN; END IF;
    v_neu := reparaturzeit_messen(p_oe_id, v_bringe);
    IF v_neu IS NOT DISTINCT FROM v_alt THEN RETURN; END IF;
    INSERT INTO oe_ext (oe_id, reparaturzeit_minuten, reparaturzeit_quelle)
    VALUES (p_oe_id, v_neu, CASE WHEN v_neu IS NULL THEN NULL ELSE 'auto' END)
    ON CONFLICT (oe_id) DO UPDATE
        SET reparaturzeit_minuten = EXCLUDED.reparaturzeit_minuten,
            reparaturzeit_quelle  = EXCLUDED.reparaturzeit_quelle;
    -- Offene Belegmasken laden die Fahrzeugdaten neu (SSE-Kanal der Faktura)
    PERFORM pg_notify('faktura_change', json_build_object(
        'action', 'UPDATE', 'table', 'oe_ext', 'id', p_oe_id)::TEXT);
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION reparaturzeit_instructions_sync() RETURNS trigger AS $$
DECLARE
    v_old INTEGER;
    v_new INTEGER;
BEGIN
    -- Feldzugriffe getrennt: NEW/OLD sind je nach Operation NULL
    IF TG_OP <> 'INSERT' THEN v_old := OLD.oe_id; END IF;
    IF TG_OP <> 'DELETE' THEN v_new := NEW.oe_id; END IF;
    IF v_old IS NOT NULL THEN PERFORM reparaturzeit_sync(v_old); END IF;
    IF v_new IS NOT NULL AND v_new IS DISTINCT FROM v_old THEN PERFORM reparaturzeit_sync(v_new); END IF;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

-- Bringetermin geändert: gemessene Zeit im selben Schritt nachrechnen (BEFORE, kein Rekursionsrisiko)
CREATE OR REPLACE FUNCTION reparaturzeit_bringetermin_sync() RETURNS trigger AS $$
BEGIN
    IF NEW.reparaturzeit_quelle IS NOT DISTINCT FROM 'auto' AND NEW.bringetermin IS DISTINCT FROM OLD.bringetermin THEN
        NEW.reparaturzeit_minuten := reparaturzeit_messen(NEW.oe_id, NEW.bringetermin);
        IF NEW.reparaturzeit_minuten IS NULL THEN NEW.reparaturzeit_quelle := NULL; END IF;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'instructions_reparaturzeit_sync') THEN
        CREATE TRIGGER instructions_reparaturzeit_sync
            AFTER INSERT OR DELETE OR UPDATE OF done, done_at, oe_id ON oe_instructions_lxcars
            FOR EACH ROW EXECUTE FUNCTION reparaturzeit_instructions_sync();
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'oe_ext_reparaturzeit_bringetermin') THEN
        CREATE TRIGGER oe_ext_reparaturzeit_bringetermin
            BEFORE UPDATE OF bringetermin ON oe_ext
            FOR EACH ROW EXECUTE FUNCTION reparaturzeit_bringetermin_sync();
    END IF;
END $$;

-- Einmaliger Nachtrag für Aufträge, deren Anweisungen vor Einführung der Reparaturzeit
-- schon abgehakt waren (der Trigger greift nur bei künftigen Änderungen). Markiert sich
-- in defaults_oserp, damit das nicht bei jedem Upstall erneut läuft.
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM defaults_oserp WHERE key = 'reparaturzeit_backfill_done') THEN
        -- Nachtrag ohne Belegchronik-Einträge: der Messwert alter Aufträge ist keine Änderung durch einen Benutzer
        IF EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'oe_ext_record_history') THEN
            ALTER TABLE oe_ext DISABLE TRIGGER oe_ext_record_history;
        END IF;
        UPDATE oe_ext e
           SET reparaturzeit_minuten = m.minuten, reparaturzeit_quelle = 'auto'
          FROM (SELECT e2.oe_id, reparaturzeit_messen(e2.oe_id, e2.bringetermin) AS minuten
                  FROM oe_ext e2
                 WHERE e2.reparaturzeit_minuten IS NULL AND e2.reparaturzeit_quelle IS NULL
                   AND EXISTS (SELECT 1 FROM oe_instructions_lxcars i WHERE i.oe_id = e2.oe_id)) m
         WHERE m.oe_id = e.oe_id AND m.minuten IS NOT NULL;
        IF EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'oe_ext_record_history') THEN
            ALTER TABLE oe_ext ENABLE TRIGGER oe_ext_record_history;
        END IF;
        INSERT INTO defaults_oserp (key, value) VALUES ('reparaturzeit_backfill_done', to_char(now(), 'YYYY-MM-DD HH24:MI'))
        ON CONFLICT (key) DO NOTHING;
    END IF;
END $$;

-- Kalender: Beschreibung der Auftragstermine (Bringetermin #FF9800, Fertigstellung #4CAF50)
-- = erste Arbeitsanweisung, ohne Anweisung die erste Position des Auftrags.
-- Die Trigger halten sie aktuell, wenn Anweisungen oder Positionen sich ändern.
CREATE OR REPLACE FUNCTION order_calendar_description(p_oe_id INTEGER) RETURNS TEXT AS $$
    SELECT COALESCE(
        (SELECT description FROM oe_instructions_lxcars
         WHERE oe_id = p_oe_id ORDER BY sort_order, id LIMIT 1),
        (SELECT description FROM orderitems
         WHERE trans_id = p_oe_id ORDER BY position, id LIMIT 1)
    )
$$ LANGUAGE sql STABLE;

CREATE OR REPLACE FUNCTION order_calendar_description_sync() RETURNS trigger AS $$
DECLARE
    v_ids   INTEGER[];
    v_oe_id INTEGER;
BEGIN
    -- Feldzugriffe getrennt: PL/pgSQL löst NEW.<feld> beim Planen auf
    IF TG_TABLE_NAME = 'orderitems' THEN
        v_ids := ARRAY[NEW.trans_id, OLD.trans_id];
    ELSE
        v_ids := ARRAY[NEW.oe_id, OLD.oe_id];
    END IF;
    FOREACH v_oe_id IN ARRAY v_ids LOOP
        CONTINUE WHEN v_oe_id IS NULL;
        UPDATE calendar_events
           SET description = order_calendar_description(v_oe_id), mtime = NOW()
         WHERE order_id = v_oe_id
           AND color IN ('#FF9800', '#4CAF50')
           AND description IS DISTINCT FROM order_calendar_description(v_oe_id);
    END LOOP;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'instructions_calendar_sync') THEN
        CREATE TRIGGER instructions_calendar_sync
            AFTER INSERT OR DELETE OR UPDATE OF description, sort_order, oe_id ON oe_instructions_lxcars
            FOR EACH ROW EXECUTE FUNCTION order_calendar_description_sync();
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'orderitems_calendar_sync') THEN
        CREATE TRIGGER orderitems_calendar_sync
            AFTER INSERT OR DELETE OR UPDATE OF description, position, trans_id ON orderitems
            FOR EACH ROW EXECUTE FUNCTION order_calendar_description_sync();
    END IF;
END $$;

-- Bestehende Auftragstermine nachziehen (nur wo die Beschreibung veraltet ist)
UPDATE calendar_events
   SET description = order_calendar_description(order_id), mtime = NOW()
 WHERE order_id IS NOT NULL
   AND color IN ('#FF9800', '#4CAF50')
   AND description IS DISTINCT FROM order_calendar_description(order_id);

-- ============================================================================
-- STANDARD-ANWEISUNGEN AM FAHRZEUG (docs/features/lxcars.md → Standard-Anweisungen)
-- ============================================================================
-- Am Fahrzeug hinterlegte Arbeitsanweisungen wandern von selbst in jeden neuen
-- Auftrag dieses Fahrzeugs — auf Wunsch samt Artikel als Position.
-- once = nur beim nächsten Auftrag; applied_oe_id nennt dann den Auftrag der sie
-- bekommen hat (wird der gelöscht ist die Anweisung wieder offen).

CREATE TABLE IF NOT EXISTS car_instructions_lxcars (
    id              INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    c_id            INTEGER NOT NULL REFERENCES cars_lxcars(c_id) ON DELETE CASCADE,
    description     TEXT NOT NULL,
    parts_id        INTEGER REFERENCES parts(id) ON DELETE SET NULL,
    qty             NUMERIC(25,5) DEFAULT 1,
    once            BOOLEAN DEFAULT false,
    applied_oe_id   INTEGER REFERENCES oe(id) ON DELETE SET NULL,
    sort_order      INTEGER DEFAULT 0,
    itime           TIMESTAMP DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_car_instructions_lxcars_c_id ON public.car_instructions_lxcars (c_id);

COMMENT ON TABLE car_instructions_lxcars IS 'Standard-Arbeitsanweisungen je Fahrzeug, werden in neue Aufträge übernommen';
COMMENT ON COLUMN car_instructions_lxcars.parts_id IS 'Artikel, der mit der Anweisung als Position in den Auftrag kommt (optional)';
COMMENT ON COLUMN car_instructions_lxcars.once IS 'true = nur beim nächsten Auftrag, false = bei jedem Auftrag';
COMMENT ON COLUMN car_instructions_lxcars.applied_oe_id IS 'Auftrag, der eine einmalige Anweisung bekommen hat';

-- Kopfbeträge eines Auftrags/Angebots aus den Positionen rechnen — dieselbe Regel
-- wie recalcFakturaTotals() in backend/api/faktura/faktura.php (Steuersatz aus
-- Buchungsgruppe + Steuerzone + am Belegdatum gültigem Steuerschlüssel).
CREATE OR REPLACE FUNCTION oe_totals_recalc_lxcars(p_oe_id INTEGER) RETURNS VOID AS $$
    WITH pos AS (
        SELECT COALESCE(m.taxincluded, FALSE) AS taxincluded, COALESCE(bz.rate, 0) AS rate,
               ROUND((i.qty * i.sellprice * (1 - COALESCE(i.discount, 0)))::numeric, 2) AS total
        FROM orderitems i
        JOIN oe m ON m.id = i.trans_id
        JOIN parts p ON p.id = i.parts_id
        LEFT JOIN LATERAL (
            SELECT tx.rate
            FROM buchungsgruppen bg
            JOIN taxzone_charts tc ON tc.buchungsgruppen_id = bg.id AND tc.taxzone_id = m.taxzone_id
            JOIN chart c2 ON c2.id = tc.income_accno_id
            LEFT JOIN taxkeys tk ON tk.chart_id = c2.id AND tk.startdate <= m.transdate
            LEFT JOIN tax tx ON tx.id = tk.tax_id
            WHERE bg.id = p.buchungsgruppen_id
            ORDER BY tk.startdate DESC NULLS LAST
            LIMIT 1
        ) bz ON TRUE
        WHERE i.trans_id = p_oe_id
    ), grp AS (
        SELECT taxincluded, rate,
               SUM(total) AS gross_base,
               SUM(CASE WHEN taxincluded AND rate <> 0 THEN ROUND(total / (1 + rate), 2) ELSE total END) AS net_base
        FROM pos
        GROUP BY taxincluded, rate
    ), sums AS (
        SELECT COALESCE(bool_or(taxincluded), FALSE) AS taxincluded,
               COALESCE(SUM(gross_base), 0) AS gross_base,
               COALESCE(SUM(net_base), 0) AS net_base,
               COALESCE(SUM(ROUND(net_base * rate, 2)), 0) AS tax
        FROM grp
    )
    UPDATE oe SET
        netamount = CASE WHEN sums.taxincluded THEN sums.gross_base - sums.tax ELSE sums.net_base END,
        amount    = CASE WHEN sums.taxincluded THEN sums.gross_base ELSE sums.net_base + sums.tax END
    FROM sums
    WHERE oe.id = p_oe_id;
$$ LANGUAGE sql;

-- Übernahme in den Beleg, sobald er ein Fahrzeug bekommt. Als Trigger auf oe_ext,
-- damit jeder Weg der Auftragsanlage (Maske, Kalender, Anruf, Gutachten-Import …)
-- erfasst ist — wie defects_carry_over.
--  * Anweisung: nur wenn der Beleg noch keine mit diesem Text hat
--  * Artikel: nur wenn der Beleg ihn noch nicht als Position hat; ein Auftrag aus
--    einem Angebot bekommt keine zusätzlichen Positionen (es gilt das Angebot)
--  * einmalige Anweisungen verbraucht erst ein Auftrag, kein Angebot
--  * Fahrzeugwechsel: unberührte Anweisungen des alten Fahrzeugs gehen wieder raus,
--    dessen einmalige Anweisungen sind wieder offen (Positionen bleiben stehen)
-- Ein Fehler hier darf die Fahrzeugzuordnung nie verhindern (EXCEPTION-Block).
CREATE OR REPLACE FUNCTION car_instructions_apply_lxcars() RETURNS trigger AS $$
DECLARE
    v_oe         jsonb;
    v_quotation  boolean;
    v_from_quote boolean;
    v_ci         record;
    v_added_item boolean := false;
BEGIN
    BEGIN
        IF TG_OP = 'UPDATE' AND OLD.c_id IS NOT NULL AND OLD.c_id IS DISTINCT FROM NEW.c_id THEN
            DELETE FROM oe_instructions_lxcars i
             WHERE i.oe_id = NEW.oe_id
               AND i.car_instruction_id IN (SELECT ci.id FROM car_instructions_lxcars ci WHERE ci.c_id = OLD.c_id)
               AND NOT COALESCE(i.done, false)
               AND COALESCE(i.actual_minutes, 0) = 0
               AND i.timer_started_at IS NULL;
            UPDATE car_instructions_lxcars SET applied_oe_id = NULL
             WHERE c_id = OLD.c_id AND applied_oe_id = NEW.oe_id;
        END IF;

        IF NEW.c_id IS NULL OR (TG_OP = 'UPDATE' AND OLD.c_id IS NOT DISTINCT FROM NEW.c_id) THEN
            RETURN NEW;
        END IF;

        -- Nur Verkaufsbelege; record_type (neues Schema) bzw. quotation (altes) über jsonb,
        -- damit die Funktion mit beiden Ständen der Tabelle oe läuft
        SELECT to_jsonb(o) INTO v_oe FROM oe o WHERE o.id = NEW.oe_id;
        IF v_oe IS NULL OR v_oe->>'vendor_id' IS NOT NULL THEN
            RETURN NEW;
        END IF;
        v_quotation := COALESCE(v_oe->>'record_type', '') LIKE '%quotation%'
                       OR COALESCE((v_oe->>'quotation')::boolean, false);
        v_from_quote := EXISTS (
            SELECT 1
              FROM record_links rl
              JOIN oe q ON q.id = rl.from_id
             WHERE rl.from_table = 'oe' AND rl.to_table = 'oe' AND rl.to_id = NEW.oe_id
               AND (COALESCE(to_jsonb(q)->>'record_type', '') LIKE '%quotation%'
                    OR COALESCE((to_jsonb(q)->>'quotation')::boolean, false))
        );

        FOR v_ci IN
            SELECT ci.id, ci.description, ci.qty, ci.once,
                   m.instruction_number AS master_number,
                   p.id AS part_id, p.description AS part_description, p.notes AS part_notes,
                   p.sellprice AS part_sellprice, p.unit AS part_unit
              FROM car_instructions_lxcars ci
              LEFT JOIN instructions_lxcars m ON m.description = ci.description
              LEFT JOIN parts p ON p.id = ci.parts_id AND NOT COALESCE(p.obsolete, false)
             WHERE ci.c_id = NEW.c_id
               AND (NOT COALESCE(ci.once, false) OR ci.applied_oe_id IS NULL)
             ORDER BY ci.sort_order, ci.id
        LOOP
            IF NOT EXISTS (SELECT 1 FROM oe_instructions_lxcars WHERE oe_id = NEW.oe_id AND description = v_ci.description) THEN
                -- Nummer aus dem Anweisungsstamm, Planzeit wie beim Hinzufügen von Hand:
                -- die zuletzt eingetragene geplante Zeit derselben Anweisung
                INSERT INTO oe_instructions_lxcars (oe_id, description, done, sort_order, instruction_number, planned_minutes, car_instruction_id)
                VALUES (NEW.oe_id, v_ci.description, false,
                        (SELECT COALESCE(MAX(sort_order), 0) + 1 FROM oe_instructions_lxcars WHERE oe_id = NEW.oe_id),
                        v_ci.master_number,
                        COALESCE((SELECT planned_minutes FROM oe_instructions_lxcars
                                   WHERE description = v_ci.description AND planned_minutes > 0
                                   ORDER BY id DESC LIMIT 1), 0),
                        v_ci.id);
                UPDATE instructions_lxcars SET usage_count = usage_count + 1 WHERE description = v_ci.description;
            END IF;

            IF v_ci.part_id IS NOT NULL AND NOT v_from_quote
               AND NOT EXISTS (SELECT 1 FROM orderitems WHERE trans_id = NEW.oe_id AND parts_id = v_ci.part_id) THEN
                INSERT INTO orderitems (trans_id, parts_id, position, description, longdescription, qty, sellprice, discount, unit)
                VALUES (NEW.oe_id, v_ci.part_id,
                        (SELECT COALESCE(MAX(position), 0) + 1 FROM orderitems WHERE trans_id = NEW.oe_id),
                        v_ci.part_description, COALESCE(v_ci.part_notes, ''),
                        COALESCE(v_ci.qty, 1), COALESCE(v_ci.part_sellprice, 0), 0, v_ci.part_unit);
                v_added_item := true;
            END IF;

            IF COALESCE(v_ci.once, false) AND NOT v_quotation THEN
                UPDATE car_instructions_lxcars SET applied_oe_id = NEW.oe_id WHERE id = v_ci.id;
            END IF;
        END LOOP;

        IF v_added_item THEN
            PERFORM oe_totals_recalc_lxcars(NEW.oe_id);
        END IF;
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'car_instructions_apply_lxcars: % (oe_id %)', SQLERRM, NEW.oe_id;
    END;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'oe_ext_car_instructions_apply') THEN
        CREATE TRIGGER oe_ext_car_instructions_apply
            AFTER INSERT OR UPDATE OF c_id ON oe_ext
            FOR EACH ROW
            EXECUTE FUNCTION car_instructions_apply_lxcars();
    END IF;
END $$;

-- Trigger: pg_notify bei Maengel-Aenderungen (SSE fuer Echtzeit-Updates in Faktura)
CREATE OR REPLACE FUNCTION notify_defect_change() RETURNS trigger AS $$
DECLARE
    doc_id integer;
BEGIN
    IF TG_TABLE_NAME = 'oe_defects' THEN
        doc_id := COALESCE(NEW.oe_id, OLD.oe_id);
    ELSE
        doc_id := COALESCE(NEW.ar_id, OLD.ar_id);
    END IF;
    PERFORM pg_notify('faktura_change', json_build_object(
        'action', TG_OP,
        'table', TG_TABLE_NAME,
        'id', doc_id
    )::TEXT);
    RETURN COALESCE(NEW, OLD);
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'oe_defects_faktura_notify') THEN
        CREATE TRIGGER oe_defects_faktura_notify
            AFTER INSERT OR UPDATE OR DELETE ON oe_defects
            FOR EACH ROW
            EXECUTE FUNCTION notify_defect_change();
    END IF;
END $$;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'ar_defects_faktura_notify') THEN
        CREATE TRIGGER ar_defects_faktura_notify
            AFTER INSERT OR UPDATE OR DELETE ON ar_defects
            FOR EACH ROW
            EXECUTE FUNCTION notify_defect_change();
    END IF;
END $$;

-- KI-Chat-Verlauf pro Fahrzeug
CREATE TABLE IF NOT EXISTS car_chat_lxcars (
    id          INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    c_id        INTEGER NOT NULL REFERENCES cars_lxcars(c_id) ON DELETE CASCADE,
    role        TEXT NOT NULL CHECK (role IN ('user', 'assistant')),
    content     TEXT NOT NULL,
    created_at  TIMESTAMP DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_car_chat_lxcars_c_id ON car_chat_lxcars (c_id);

INSERT INTO defaults_oserp (key, value) VALUES ('lxcars_chat_system_prompt', 'Du bist ein erfahrener KFZ-Werkstattmeister und technischer Berater. Du hilfst Mechanikern bei Diagnosen, Reparaturentscheidungen und technischen Fragen. Antworte praxisnah, konkret und auf Deutsch.') ON CONFLICT (key) DO NOTHING;

-- ============================================================================
-- HU-SERIENBRIEF: Opt-out pro Kunde
-- ============================================================================

ALTER TABLE customer_ext ADD COLUMN IF NOT EXISTS hu_serienbrief_excluded boolean DEFAULT false;

-- ============================================================================
-- TÜV MÄNGELKLASSEN
-- ============================================================================

CREATE TABLE tuev_defect_classes (
    code            text PRIMARY KEY,
    bezeichnung     text NOT NULL,
    plakette        text,
    nachpruefung    text,
    beschreibung    text
);

COMMENT ON TABLE tuev_defect_classes IS 'TÜV-Mängelklassen (OM, GM, EM, VM, VU, HW)';
COMMENT ON COLUMN tuev_defect_classes.code IS 'Mängelklassen-Code (z.B. OM, GM, EM)';
COMMENT ON COLUMN tuev_defect_classes.bezeichnung IS 'Bezeichnung der Mängelklasse';
COMMENT ON COLUMN tuev_defect_classes.plakette IS 'Plakette wird vergeben (True/False)';
COMMENT ON COLUMN tuev_defect_classes.nachpruefung IS 'Nachprüfung erforderlich (True/False)';
COMMENT ON COLUMN tuev_defect_classes.beschreibung IS 'Ausführliche Beschreibung der Mängelklasse';

-- ============================================================================
-- TÜV MÄNGELLISTE
-- ============================================================================

CREATE TABLE tuev_defect_catalog (
    id                  integer NOT NULL GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pruefgruppe_nr      text,
    pruefgruppe         text,
    unterpunkt_nr       text,
    unterpunkt          text,
    defect_code         text NOT NULL,
    defect_description text,
    possible_classes   text,
    is_custom           boolean DEFAULT false
);

COMMENT ON TABLE tuev_defect_catalog IS 'TÜV-Mängelliste mit allen prüfbaren Mängelpunkten';
COMMENT ON COLUMN tuev_defect_catalog.pruefgruppe_nr IS 'Nummer der Prüfgruppe (z.B. 0, 1, 2)';
COMMENT ON COLUMN tuev_defect_catalog.pruefgruppe IS 'Name der Prüfgruppe (z.B. Bremsanlage, Lenkanlage)';
COMMENT ON COLUMN tuev_defect_catalog.unterpunkt_nr IS 'Nummer des Unterpunkts (z.B. 1.1, 1.2)';
COMMENT ON COLUMN tuev_defect_catalog.unterpunkt IS 'Name des Unterpunkts';
COMMENT ON COLUMN tuev_defect_catalog.defect_code IS 'Eindeutiger Mangel-Code (z.B. 1.1.1a)';
COMMENT ON COLUMN tuev_defect_catalog.defect_description IS 'Beschreibung des Mangels';
COMMENT ON COLUMN tuev_defect_catalog.possible_classes IS 'Mögliche Mängelklassen, pipe-getrennt (z.B. GM|EM)';
COMMENT ON COLUMN tuev_defect_catalog.is_custom IS 'True für benutzerdefinierte Mängel (nicht aus TÜV-Katalog)';

CREATE INDEX idx_tuev_defect_catalog_defect_code ON tuev_defect_catalog(defect_code);
CREATE INDEX idx_tuev_defect_catalog_pruefgruppe_nr ON tuev_defect_catalog(pruefgruppe_nr);

-- ============================================================================
-- MÄNGEL PRO AUFTRAG
-- ============================================================================

CREATE TABLE IF NOT EXISTS oe_defects (
    id                  INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    oe_id               INTEGER NOT NULL REFERENCES oe(id) ON DELETE CASCADE,
    defect_code         text NOT NULL,
    defect_description text NOT NULL,
    defect_class       text NOT NULL,
    note                text,
    sort_order          INTEGER DEFAULT 0
);

CREATE INDEX IF NOT EXISTS idx_oe_defects_oe_id ON public.oe_defects (oe_id);

COMMENT ON TABLE oe_defects IS 'Erfasste Mängel pro Auftrag (TÜV-Prüfung)';
COMMENT ON COLUMN oe_defects.oe_id IS 'Referenz zum Auftrag';
COMMENT ON COLUMN oe_defects.defect_code IS 'Mangel-Code aus tuev_defect_catalog (z.B. 1.1.1a)';
COMMENT ON COLUMN oe_defects.defect_description IS 'Beschreibung des Mangels (kopiert bei Erfassung)';
COMMENT ON COLUMN oe_defects.defect_class IS 'Zugewiesene Mängelklasse (z.B. GM, EM)';
COMMENT ON COLUMN oe_defects.note IS 'Optionale Notiz zum Mangel';
COMMENT ON COLUMN oe_defects.sort_order IS 'Sortierreihenfolge';

-- Mängel wandern mit dem Fahrzeug von Auftrag zu Auftrag (docs/features/lxcars.md
-- → Mängel übernehmen): Sobald ein Auftrag/Angebot ein Fahrzeug bekommt und noch
-- keine Mängel hat, übernimmt er die Mängel des letzten anderen Auftrags dieses
-- Fahrzeugs. Als Trigger auf oe_ext, damit jeder Weg der Auftragsanlage (Maske,
-- Kalender, Anruf, Gutachten-Import …) erfasst ist.
-- Ein Auftrag ohne Mängel zählt als "alles behoben" und beendet die Kette — außer
-- er stammt aus der Zeit vor dieser Funktion (lxcars_defects_carry_since), denn
-- damals wurde noch nichts übernommen und "leer" sagt dort nichts aus.
INSERT INTO defaults_oserp (key, value) VALUES ('lxcars_defects_carry_since', now()::text) ON CONFLICT (key) DO NOTHING;

CREATE OR REPLACE FUNCTION defects_carry_over() RETURNS trigger AS $$
BEGIN
    IF NEW.c_id IS NULL
       OR (TG_OP = 'UPDATE' AND OLD.c_id IS NOT DISTINCT FROM NEW.c_id)
       OR EXISTS (SELECT 1 FROM oe_defects WHERE oe_id = NEW.oe_id) THEN
        RETURN NEW;
    END IF;

    INSERT INTO oe_defects (oe_id, defect_code, defect_description, defect_class, note, sort_order)
    SELECT NEW.oe_id, d.defect_code, d.defect_description, d.defect_class, d.note, d.sort_order
    FROM oe_defects d
    WHERE d.oe_id = (
        SELECT o.id
        FROM oe_ext e
        JOIN oe o ON o.id = e.oe_id
        WHERE e.c_id = NEW.c_id
          AND o.id <> NEW.oe_id
          AND (o.itime >= (SELECT value::timestamp FROM defaults_oserp WHERE key = 'lxcars_defects_carry_since')
               OR EXISTS (SELECT 1 FROM oe_defects x WHERE x.oe_id = o.id))
        ORDER BY o.itime DESC, o.id DESC
        LIMIT 1
    )
    ORDER BY d.sort_order, d.id;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'oe_ext_defects_carry_over') THEN
        CREATE TRIGGER oe_ext_defects_carry_over
            AFTER INSERT OR UPDATE OF c_id ON oe_ext
            FOR EACH ROW
            EXECUTE FUNCTION defects_carry_over();
    END IF;
END $$;

-- ============================================================================
-- MECHANIKER-MODUS: Ersatzteil-Anfragen pro Auftrag
-- ============================================================================

CREATE TABLE IF NOT EXISTS oe_parts_requests_lxcars (
    id              INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    oe_id           INTEGER NOT NULL REFERENCES oe(id) ON DELETE CASCADE,
    orderitem_id    INTEGER REFERENCES orderitems(id) ON DELETE CASCADE,
    parts_id        INTEGER REFERENCES parts(id) ON DELETE SET NULL,
    partnumber      TEXT,
    description     TEXT NOT NULL,
    qty             NUMERIC(15,5) DEFAULT 1,
    unit            TEXT DEFAULT 'Stck',
    note            TEXT,
    photo           TEXT,
    status          TEXT DEFAULT 'pending',
    requested_by    INTEGER,
    ordered_by      INTEGER,
    vendor_id       INTEGER,
    requested_at    TIMESTAMP DEFAULT now(),
    ordered_at      TIMESTAMP
);

CREATE INDEX IF NOT EXISTS idx_oe_parts_requests_oe_id ON oe_parts_requests_lxcars (oe_id);
CREATE INDEX IF NOT EXISTS idx_oe_parts_requests_status ON oe_parts_requests_lxcars (status);
CREATE INDEX IF NOT EXISTS idx_oe_parts_requests_orderitem_id ON oe_parts_requests_lxcars (orderitem_id);

-- Migration: orderitem_id hinzufuegen falls Tabelle bereits existiert
ALTER TABLE oe_parts_requests_lxcars ADD COLUMN IF NOT EXISTS orderitem_id INTEGER REFERENCES orderitems(id) ON DELETE CASCADE;

COMMENT ON TABLE oe_parts_requests_lxcars IS 'Bestellstatus-Erweiterung fuer Auftragspositionen (Ersatzteile)';
COMMENT ON COLUMN oe_parts_requests_lxcars.orderitem_id IS 'Verknuepfung zur Position in orderitems';
COMMENT ON COLUMN oe_parts_requests_lxcars.status IS 'pending = muss bestellt werden, ordered = bestellt, received = eingetroffen';
COMMENT ON COLUMN oe_parts_requests_lxcars.photo IS 'Dateiname im Verzeichnis data/parts_requests/{oe_id}/';

-- Trigger: SSE-Benachrichtigung bei Ersatzteil-Anfragen
CREATE OR REPLACE FUNCTION notify_parts_request_change() RETURNS trigger AS $$
BEGIN
    PERFORM pg_notify('faktura_change', json_build_object(
        'action', TG_OP,
        'table', 'oe_parts_requests_lxcars',
        'id', COALESCE(NEW.oe_id, OLD.oe_id)
    )::TEXT);
    RETURN COALESCE(NEW, OLD);
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'parts_requests_faktura_notify') THEN
        CREATE TRIGGER parts_requests_faktura_notify
            AFTER INSERT OR UPDATE OR DELETE ON oe_parts_requests_lxcars
            FOR EACH ROW
            EXECUTE FUNCTION notify_parts_request_change();
    END IF;
END $$;

-- Zeiterfassung
INSERT INTO defaults_oserp (key, value) VALUES ('lxcars_arbeitsbeginn', '08:00') ON CONFLICT (key) DO NOTHING;
INSERT INTO defaults_oserp (key, value) VALUES ('lxcars_arbeitsende', '17:00') ON CONFLICT (key) DO NOTHING;
INSERT INTO defaults_oserp (key, value) VALUES ('lxcars_pausen', '09:00-09:30, 12:00-12:30') ON CONFLICT (key) DO NOTHING;

-- Feature-Toggle
INSERT INTO defaults_oserp (key, value) VALUES ('lxcars_mechanic_mode', '0') ON CONFLICT (key) DO NOTHING;

-- ============================================================================
-- BILDER AM AUFTRAG (docs/features/lxcars.md → Bilder und Videos am Auftrag)
-- ============================================================================
-- Fotos und Videos, die im Auftrag mit der Kamera aufgenommen oder vom Gerät
-- gewählt werden. Die Datei liegt unter dem Fahrzeug:
-- fahrzeuge/{c_id}/auftraege/{Auftragsnummer oder Datum}/ – ohne Fahrzeug im
-- Dokumentenordner des Kunden (customers/{customer_id}/auftraege/…). Der
-- Ordner steht je Zeile in rel_dir; Zeilen ohne rel_dir sind Bilder aus der
-- Zeit, als alles beim Kunden lag. Die Zeile trägt außerdem Unterschrift,
-- Freigabe für das Kundenportal und wer die Datei hochgeladen hat.

CREATE TABLE IF NOT EXISTS oe_images_lxcars (
    id              INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    oe_id           INTEGER NOT NULL REFERENCES oe(id) ON DELETE CASCADE,
    filename        TEXT NOT NULL,
    caption         TEXT,
    portal_visible  BOOLEAN NOT NULL DEFAULT false,
    employee_id     INTEGER REFERENCES employee(id) ON DELETE SET NULL,
    created_at      TIMESTAMP NOT NULL DEFAULT now(),
    rel_dir         TEXT,
    media_type      TEXT NOT NULL DEFAULT 'image',
    filesize        BIGINT,
    processing      BOOLEAN NOT NULL DEFAULT false,
    edited_at       TIMESTAMP,
    CONSTRAINT oe_images_lxcars_oe_filename_unique UNIQUE (oe_id, filename)
);

CREATE INDEX IF NOT EXISTS idx_oe_images_lxcars_oe_id ON oe_images_lxcars (oe_id);

COMMENT ON TABLE oe_images_lxcars IS 'Bilder und Videos am Auftrag; Datei unter rel_dir (fahrzeuge/{c_id}/auftraege/{Auftragsnummer}/)';
COMMENT ON COLUMN oe_images_lxcars.rel_dir IS 'Ordner relativ zum Datenverzeichnis; NULL = alter Ablageort customers/{customer_id}/auftraege/{ordnumber}';
COMMENT ON COLUMN oe_images_lxcars.media_type IS 'image | video';
COMMENT ON COLUMN oe_images_lxcars.filesize IS 'Dateigröße in Bytes (für die Grenzen der Versandwege)';
COMMENT ON COLUMN oe_images_lxcars.processing IS 'true = Video wird gerade im Hintergrund verkleinert (backend/cli/order-video-transcode.php)';
COMMENT ON COLUMN oe_images_lxcars.edited_at IS 'Zeitpunkt der letzten Bearbeitung (Markierungen); das Original liegt unter .orig/';
COMMENT ON COLUMN oe_images_lxcars.filename IS 'Dateiname im Auftragsordner, ohne Pfad';
COMMENT ON COLUMN oe_images_lxcars.caption IS 'Bildunterschrift, sieht der Kunde später im Kundenportal';
COMMENT ON COLUMN oe_images_lxcars.portal_visible IS 'true = für den Kunden im Kundenportal freigegeben';

-- Trigger: SSE-Benachrichtigung, damit die offene Auftragsmaske im Büro
-- nachlädt, wenn der Mechaniker am Tablet ein Bild hochlädt
CREATE OR REPLACE FUNCTION notify_oe_image_change() RETURNS trigger AS $$
BEGIN
    PERFORM pg_notify('faktura_change', json_build_object(
        'action', TG_OP,
        'table', 'oe_images_lxcars',
        'id', COALESCE(NEW.oe_id, OLD.oe_id)
    )::TEXT);
    RETURN COALESCE(NEW, OLD);
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'oe_images_faktura_notify') THEN
        CREATE TRIGGER oe_images_faktura_notify
            AFTER INSERT OR UPDATE OR DELETE ON oe_images_lxcars
            FOR EACH ROW
            EXECUTE FUNCTION notify_oe_image_change();
    END IF;
END $$;

-- ============================================================================
-- ANPR: Automatische Kennzeichenerkennung
-- ============================================================================
-- Inhalt von anpr_schema.sql (inline, da \i ein psql-Meta-Kommando ist)

-- Kameras
CREATE TABLE IF NOT EXISTS anpr_cameras_lxcars (
    id              INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name            TEXT NOT NULL,
    rtsp_url        TEXT NOT NULL,
    enabled         BOOLEAN DEFAULT true,
    direction_mode  TEXT DEFAULT 'size',
    position        TEXT DEFAULT 'front',
    frame_interval  NUMERIC(4,2) DEFAULT 0.5,
    min_confidence  NUMERIC(4,2) DEFAULT 0.60,
    min_detections  INTEGER DEFAULT 3,
    cooldown_minutes INTEGER DEFAULT 5,
    action_type     TEXT DEFAULT 'infobar',
    actuator_id     INTEGER,
    gate_height_mode TEXT DEFAULT 'full',
    calibration_gate_height_cm INTEGER DEFAULT 300,
    calibration_gate_top_y     INTEGER,
    calibration_gate_bottom_y  INTEGER,
    ignore_right_pct SMALLINT DEFAULT 0,
    ignore_left_pct  SMALLINT DEFAULT 0,
    direction_required BOOLEAN DEFAULT TRUE,
    direction_filter   TEXT DEFAULT 'approaching',
    grid_size        SMALLINT DEFAULT 10,
    save_snapshots   BOOLEAN DEFAULT TRUE,
    excluded_cells   TEXT DEFAULT '[]',
    min_plate_height_px SMALLINT DEFAULT 0,
    motion_size_pct SMALLINT DEFAULT 20,
    note            TEXT,
    itime           TIMESTAMP DEFAULT now(),
    mtime           TIMESTAMP
);

COMMENT ON TABLE anpr_cameras_lxcars IS 'ANPR-Kameras fuer Werkstattzufahrt';
COMMENT ON COLUMN anpr_cameras_lxcars.direction_mode IS 'Richtungserkennung: size (Bounding-Box-Groesse) oder position (y-Position)';
COMMENT ON COLUMN anpr_cameras_lxcars.position IS 'Kamera-Position: front (frontal), side_left, side_right (seitlich am Tor)';
COMMENT ON COLUMN anpr_cameras_lxcars.frame_interval IS 'Sekunden zwischen Frame-Verarbeitungen';
COMMENT ON COLUMN anpr_cameras_lxcars.min_confidence IS 'Mindest-Confidence fuer gueltige Erkennung (0-1)';
COMMENT ON COLUMN anpr_cameras_lxcars.min_detections IS 'Mindestanzahl Erkennungen bevor gemeldet wird';
COMMENT ON COLUMN anpr_cameras_lxcars.cooldown_minutes IS 'Minuten Cooldown nach letzter Meldung desselben Kennzeichens';
COMMENT ON COLUMN anpr_cameras_lxcars.action_type IS 'Aktion bei Erkennung: infobar, actuator, both';
COMMENT ON COLUMN anpr_cameras_lxcars.actuator_id IS 'Verknuepfter Aktor (z.B. Torantrieb)';
COMMENT ON COLUMN anpr_cameras_lxcars.gate_height_mode IS 'Toröffnung: full (komplett), vehicle_height (Fahrzeughöhe + Puffer)';
COMMENT ON COLUMN anpr_cameras_lxcars.motion_size_pct IS 'Mindest-Flächenwachstum des Kennzeichens in Prozent um Bewegung zu erkennen (Standard: 20)';
COMMENT ON COLUMN anpr_cameras_lxcars.calibration_gate_height_cm IS 'Reale Torhöhe in cm (Referenz für Fahrzeughöhen-Berechnung)';
COMMENT ON COLUMN anpr_cameras_lxcars.calibration_gate_top_y IS 'Y-Pixel der Toroberkante im Kamerabild';
COMMENT ON COLUMN anpr_cameras_lxcars.calibration_gate_bottom_y IS 'Y-Pixel der Torunterkante im Kamerabild';

-- Aktoren (Tore, Schranken, etc.)
CREATE TABLE IF NOT EXISTS anpr_actuators_lxcars (
    id              INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name            TEXT NOT NULL,
    type            TEXT NOT NULL DEFAULT 'gate',
    protocol        TEXT NOT NULL DEFAULT 'tcp',
    host            TEXT NOT NULL,
    port            INTEGER NOT NULL DEFAULT 502,
    command_open    TEXT,
    command_close   TEXT,
    command_partial TEXT,
    max_height_cm   INTEGER DEFAULT 300,
    height_buffer_cm INTEGER DEFAULT 30,
    timeout_seconds INTEGER DEFAULT 30,
    enabled         BOOLEAN DEFAULT true,
    note            TEXT,
    itime           TIMESTAMP DEFAULT now(),
    mtime           TIMESTAMP
);

COMMENT ON TABLE anpr_actuators_lxcars IS 'ANPR-Aktoren (Tore, Schranken, Lichter etc.)';
COMMENT ON COLUMN anpr_actuators_lxcars.type IS 'Aktortyp: gate (Tor), barrier (Schranke), light (Ampel/Licht)';
COMMENT ON COLUMN anpr_actuators_lxcars.protocol IS 'Kommunikationsprotokoll: tcp, http, modbus';
COMMENT ON COLUMN anpr_actuators_lxcars.command_open IS 'Befehl zum Oeffnen (Hex/ASCII je nach Protokoll)';
COMMENT ON COLUMN anpr_actuators_lxcars.command_close IS 'Befehl zum Schliessen';
COMMENT ON COLUMN anpr_actuators_lxcars.command_partial IS 'Befehl fuer teilweises Oeffnen (mit Hoehe als Platzhalter {height})';
COMMENT ON COLUMN anpr_actuators_lxcars.max_height_cm IS 'Maximale Oeffnungshoehe in cm';
COMMENT ON COLUMN anpr_actuators_lxcars.height_buffer_cm IS 'Sicherheitspuffer ueber Fahrzeughoehe in cm';
COMMENT ON COLUMN anpr_actuators_lxcars.timeout_seconds IS 'Sekunden bis automatisches Schliessen';

-- FK: Kamera -> Aktor
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'anpr_cameras_actuator_fk') THEN
        ALTER TABLE anpr_cameras_lxcars
            ADD CONSTRAINT anpr_cameras_actuator_fk
            FOREIGN KEY (actuator_id) REFERENCES anpr_actuators_lxcars(id)
            ON DELETE SET NULL;
    END IF;
END $$;

-- Erkennungen
CREATE TABLE IF NOT EXISTS anpr_detections_lxcars (
    id              INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    camera_id       INTEGER REFERENCES anpr_cameras_lxcars(id) ON DELETE SET NULL,
    c_ln            VARCHAR(15) NOT NULL,
    c_id            INTEGER REFERENCES cars_lxcars(c_id) ON DELETE SET NULL,
    customer_id     INTEGER,
    direction       VARCHAR(3) CHECK (direction IN ('in', 'out')),
    confidence      NUMERIC(4,2),
    vehicle_height_px INTEGER,
    frame_width     INTEGER,
    frame_height    INTEGER,
    action_taken    TEXT,
    dismissed       BOOLEAN DEFAULT false,
    dismissed_by    INTEGER,
    detected_at     TIMESTAMP DEFAULT now(),
    infobar_reason  TEXT
);

CREATE INDEX IF NOT EXISTS idx_anpr_detections_pending
    ON anpr_detections_lxcars(dismissed, detected_at)
    WHERE dismissed IS NOT TRUE;
CREATE INDEX IF NOT EXISTS idx_anpr_detections_c_ln
    ON anpr_detections_lxcars(c_ln);
CREATE INDEX IF NOT EXISTS idx_anpr_detections_detected_at
    ON anpr_detections_lxcars(detected_at);
CREATE INDEX IF NOT EXISTS idx_anpr_detections_c_id
    ON anpr_detections_lxcars(c_id, detected_at);

COMMENT ON TABLE anpr_detections_lxcars IS 'Erkannte Kennzeichen an der Werkstattzufahrt';
COMMENT ON COLUMN anpr_detections_lxcars.vehicle_height_px IS 'Gemessene Fahrzeughoehe in Pixeln (fuer Tor-Teiloeffnung)';
COMMENT ON COLUMN anpr_detections_lxcars.frame_width IS 'Breite des Frames bei Erkennung (fuer Hoehen-Berechnung)';
COMMENT ON COLUMN anpr_detections_lxcars.frame_height IS 'Hoehe des Frames bei Erkennung (fuer Hoehen-Berechnung)';
COMMENT ON COLUMN anpr_detections_lxcars.action_taken IS 'Ausgefuehrte Aktion: infobar, gate_open, gate_partial, none';
COMMENT ON COLUMN anpr_detections_lxcars.infobar_reason IS 'Meldeanlass für die Infoleiste (siehe anpr_infobar_reason), NULL = nicht gemeldet';

-- ----------------------------------------------------------------------------
-- Meldestrategie für die Infoleiste
-- ----------------------------------------------------------------------------
-- Die Kamera sieht ein Fahrzeug, das in der Werkstatt ist, viele Male am Tag
-- (Rangieren, Probefahrt). Gemeldet werden soll nur die ANKUNFT. Ob eine
-- Einfahrt eine Ankunft ist, entscheidet sich an einem Bezugszeitpunkt: wurde
-- das Fahrzeug seitdem schon gemeldet, bleibt die Infoleiste still.
--
--   Fahrzeug mit offenem Auftrag   seit dem Tag der Auftragsanlage, also einmal
--                                  je Auftrag
--   Fahrzeug ohne offenen Auftrag  seit Tagesbeginn, also einmal am Tag
--   Auftrag abgeschlossen          der Abschluss setzt den Bezugszeitpunkt neu:
--                                  die nächste Einfahrt wird wieder gemeldet,
--                                  auch am selben Tag (Reklamation)
--   lange nicht gesehen            trotz offenem Auftrag wieder melden, wenn die
--                                  Kamera das Fahrzeug tagelang gar nicht sah
--                                  (Folgetermin, liegengebliebener Auftrag)
--   unbekanntes Kennzeichen        einmal am Tag
--   Dauergast                      ohne Auftrag an mehreren der letzten sieben
--                                  Tage gesehen (Mitarbeiter, Nachbar, Lieferant):
--                                  gar nicht melden
--
-- Die Funktionen sind die einzige Stelle mit dieser Logik: der Python-Dienst
-- (anpr_service.py) und die API (reportAnprDetection) rufen beide sie auf.

-- Der jüngste offene Werkstattauftrag eines Fahrzeugs
--
-- Offen heisst: Auftrag oder Auftragseingang (kein Angebot), nicht geschlossen
-- und nicht im Abschluss-Status aus lxcars_order_hide_status ("Abgerechnet").
-- oe.closed allein reicht nicht — abgerechnete Aufträge behalten closed = false.
CREATE OR REPLACE FUNCTION anpr_open_order(p_c_id INTEGER)
RETURNS TABLE (oe_id INTEGER, ordnumber TEXT, itime TIMESTAMP) AS $$
    SELECT oe.id, oe.ordnumber, oe.itime
      FROM oe
      JOIN oe_ext ON oe_ext.oe_id = oe.id
     WHERE oe_ext.c_id = p_c_id
       AND oe.closed IS NOT TRUE
       AND oe.record_type IN ('sales_order', 'sales_order_intake')
       AND oe_ext.status IS DISTINCT FROM NULLIF(
               (SELECT value FROM defaults_oserp WHERE key = 'lxcars_order_hide_status'), '')
     ORDER BY oe.itime DESC
     LIMIT 1
$$ LANGUAGE sql STABLE;

-- Meldeanlass einer Erkennung, NULL = nicht in der Infoleiste melden
--
--   unknown      Kennzeichen gehört zu keinem Fahrzeug
--   order        Ankunft zum offenen Auftrag
--   absence      offener Auftrag, Fahrzeug war tagelang nicht zu sehen
--   after_close  ohne offenen Auftrag, der letzte wurde gerade erst abgeschlossen
--                (Reklamation liegt nahe)
--   no_order     ohne offenen Auftrag
--   always       Strategie abgeschaltet (anpr_open_order_skip aus): jede Einfahrt
--
-- Einstellungen (defaults_oserp): anpr_open_order_skip, anpr_show_unknown_vehicles,
-- anpr_absence_days (Standard 3, 0 = aus), anpr_complaint_days (Standard 2),
-- anpr_regular_days (Standard 3, 0 = aus).
CREATE OR REPLACE FUNCTION anpr_infobar_reason(
    p_c_id      INTEGER,
    p_c_ln      TEXT,
    p_direction TEXT,
    p_at        TIMESTAMP DEFAULT now()
) RETURNS TEXT AS $$
DECLARE
    v_plate          TEXT := regexp_replace(upper(coalesce(p_c_ln, '')), '[\s\-–]+', '', 'g');
    v_today          TIMESTAMP := date_trunc('day', p_at);
    v_cfg            JSONB;
    v_absence_days   INTEGER;
    v_complaint_days INTEGER;
    v_regular_days   INTEGER;
    v_order_at       TIMESTAMP;
    v_closed_at      TIMESTAMP;
    v_since          TIMESTAMP;
BEGIN
    IF p_direction IS DISTINCT FROM 'in' THEN
        RETURN NULL;
    END IF;

    SELECT coalesce(jsonb_object_agg(key, value), '{}'::jsonb) INTO v_cfg
      FROM defaults_oserp
     WHERE key IN ('anpr_open_order_skip', 'anpr_show_unknown_vehicles',
                   'anpr_absence_days', 'anpr_complaint_days', 'anpr_regular_days',
                   'lxcars_order_hide_status');

    IF p_c_id IS NULL AND coalesce(v_cfg->>'anpr_show_unknown_vehicles', '1') NOT IN ('1', 't', 'true') THEN
        RETURN NULL;
    END IF;

    IF coalesce(v_cfg->>'anpr_open_order_skip', '0') NOT IN ('1', 't', 'true') THEN
        RETURN 'always';
    END IF;

    v_absence_days   := CASE WHEN v_cfg->>'anpr_absence_days'   ~ '^\d+$' THEN (v_cfg->>'anpr_absence_days')::INTEGER   ELSE 3 END;
    v_complaint_days := CASE WHEN v_cfg->>'anpr_complaint_days' ~ '^\d+$' THEN (v_cfg->>'anpr_complaint_days')::INTEGER ELSE 2 END;
    v_regular_days   := CASE WHEN v_cfg->>'anpr_regular_days'   ~ '^\d+$' THEN (v_cfg->>'anpr_regular_days')::INTEGER   ELSE 3 END;

    -- Unbekanntes Kennzeichen: einmal am Tag, Dauergäste gar nicht
    IF p_c_id IS NULL THEN
        IF EXISTS (
            SELECT 1 FROM anpr_detections_lxcars d
             WHERE d.c_id IS NULL
               AND d.direction = 'in'
               AND d.action_taken IN ('infobar', 'both')
               AND d.detected_at >= v_today AND d.detected_at < p_at
               AND regexp_replace(upper(d.c_ln), '[\s\-–]+', '', 'g') = v_plate
        ) THEN
            RETURN NULL;
        END IF;
        IF v_regular_days > 0 AND (
            SELECT count(DISTINCT d.detected_at::date) FROM anpr_detections_lxcars d
             WHERE d.c_id IS NULL
               AND d.detected_at >= v_today - interval '7 days' AND d.detected_at < v_today
               AND regexp_replace(upper(d.c_ln), '[\s\-–]+', '', 'g') = v_plate
        ) >= v_regular_days THEN
            RETURN NULL;
        END IF;
        RETURN 'unknown';
    END IF;

    SELECT o.itime INTO v_order_at FROM anpr_open_order(p_c_id) o;

    -- Letzter Abschluss eines Auftrags dieses Fahrzeugs: Wechsel in den
    -- Abschluss-Status oder closed = true, aus der Änderungshistorie.
    IF to_regclass('record_history_oserp') IS NOT NULL THEN
        SELECT max(h.itime) INTO v_closed_at
          FROM oe_ext x
          JOIN record_history_oserp h ON h.record_table = 'oe' AND h.record_id = x.oe_id
         WHERE x.c_id = p_c_id
           AND h.itime < p_at
           AND (   (h.table_name = 'oe_ext'
                    AND h.changes->'status'->>'new' = NULLIF(v_cfg->>'lxcars_order_hide_status', ''))
                OR (h.table_name = 'oe' AND h.changes->'closed'->>'new' = 'true'));
    END IF;

    -- Bezugszeitpunkt: mit offenem Auftrag der Tag seiner Anlage (eine Meldung
    -- vom selben Tag vor der Anlage zählt als Ankunft zu diesem Auftrag), ohne
    -- offenen Auftrag der Tagesbeginn. Ein späterer Abschluss setzt ihn neu.
    v_since := greatest(coalesce(date_trunc('day', v_order_at), v_today), v_closed_at);

    IF NOT EXISTS (
        SELECT 1 FROM anpr_detections_lxcars d
         WHERE d.c_id = p_c_id
           AND d.direction = 'in'
           AND d.action_taken IN ('infobar', 'both')
           AND d.detected_at >= v_since AND d.detected_at < p_at
    ) THEN
        IF v_order_at IS NOT NULL THEN
            RETURN 'order';
        END IF;
        IF v_closed_at >= v_today - make_interval(days => v_complaint_days) THEN
            RETURN 'after_close';
        END IF;
        -- Dauergast: ohne Auftrag an mehreren der letzten sieben Tage gesehen.
        -- Gilt nicht, wenn in dieser Zeit ein Auftrag abgeschlossen wurde — dann
        -- stammen die Tage aus der Reparatur.
        IF v_regular_days > 0
           AND (v_closed_at IS NULL OR v_closed_at < v_today - interval '7 days')
           AND (SELECT count(DISTINCT d.detected_at::date) FROM anpr_detections_lxcars d
                 WHERE d.c_id = p_c_id
                   AND d.detected_at >= v_today - interval '7 days' AND d.detected_at < v_today
               ) >= v_regular_days THEN
            RETURN NULL;
        END IF;
        RETURN 'no_order';
    END IF;

    -- Schon gemeldet, Auftrag offen: nur noch, wenn die Kamera das Fahrzeug
    -- tagelang gar nicht sah. Auch Ausfahrten zählen als gesehen — ein Fahrzeug,
    -- das nach einer Probefahrt zurückkommt, wurde beim Hinausfahren gesehen.
    IF v_order_at IS NOT NULL AND v_absence_days > 0 AND NOT EXISTS (
        SELECT 1 FROM anpr_detections_lxcars d
         WHERE d.c_id = p_c_id
           AND d.detected_at >= p_at - make_interval(days => v_absence_days)
           AND d.detected_at < p_at
    ) THEN
        RETURN 'absence';
    END IF;

    RETURN NULL;
END;
$$ LANGUAGE plpgsql STABLE;

-- Trigger: SSE-Benachrichtigung bei neuen Erkennungen
CREATE OR REPLACE FUNCTION notify_anpr_detection() RETURNS trigger AS $$
BEGIN
    PERFORM pg_notify('faktura_change', json_build_object(
        'action', TG_OP,
        'table', 'anpr_detections_lxcars',
        'id', NEW.id,
        'c_ln', NEW.c_ln
    )::TEXT);
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'anpr_detection_notify') THEN
        CREATE TRIGGER anpr_detection_notify
            AFTER INSERT ON anpr_detections_lxcars
            FOR EACH ROW
            EXECUTE FUNCTION notify_anpr_detection();
    END IF;
END $$;

-- Health-Protokoll (Heartbeats, Reconnects, Fehler des Python-Dienstes)
CREATE TABLE IF NOT EXISTS anpr_health_lxcars (
    id          bigserial PRIMARY KEY,
    camera_id   integer REFERENCES anpr_cameras_lxcars(id) ON DELETE CASCADE,
    ts          timestamptz NOT NULL DEFAULT now(),
    event       varchar(20) NOT NULL,   -- 'start', 'heartbeat', 'reconnect', 'error'
    message     text,
    frames      integer,
    detections  integer,
    skipped     integer
);
CREATE INDEX IF NOT EXISTS idx_anpr_health_ts ON anpr_health_lxcars (ts DESC);

-- Defaults
INSERT INTO defaults_oserp (key, value) VALUES ('anpr_enabled', '0') ON CONFLICT (key) DO NOTHING;
INSERT INTO defaults_oserp (key, value) VALUES ('anpr_service_port', '8765') ON CONFLICT (key) DO NOTHING;
INSERT INTO defaults_oserp (key, value) VALUES ('anpr_service_host', '127.0.0.1') ON CONFLICT (key) DO NOTHING;
INSERT INTO defaults_oserp (key, value) VALUES ('anpr_show_unknown_vehicles', '1') ON CONFLICT (key) DO NOTHING;
INSERT INTO defaults_oserp (key, value) VALUES ('anpr_detection_ttl_hours', '8') ON CONFLICT (key) DO NOTHING;
INSERT INTO defaults_oserp (key, value) VALUES ('anpr_infobar_max', '3') ON CONFLICT (key) DO NOTHING;
INSERT INTO defaults_oserp (key, value) VALUES ('anpr_blacklist', '') ON CONFLICT (key) DO NOTHING;
INSERT INTO defaults_oserp (key, value) VALUES ('anpr_debug_snapshots', '0') ON CONFLICT (key) DO NOTHING;

-- ============================================================================
-- AUFTRAG FEHLT (Mechanikermodus)
-- ============================================================================
-- Meldungen aus dem Mechanikermodus: ein Fahrzeug wird bearbeitet, zu dem noch
-- kein Auftrag im System existiert. Erscheint als Item in der Info-Bar
-- ("<Kennzeichen> kein Auftrag" bzw. "<Freitext> kein Auftrag"), bis es dort
-- weggeklickt (dismissed) wird. c_id ist optional (Freitext-Meldung ohne Fahrzeug).
CREATE TABLE IF NOT EXISTS missing_orders_lxcars (
    id           INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    c_id         INTEGER REFERENCES cars_lxcars(c_id) ON DELETE SET NULL,
    label        TEXT NOT NULL,          -- Kennzeichen oder Freitext
    created_by   INTEGER,                -- employee.id des meldenden Mechanikers
    dismissed    BOOLEAN DEFAULT false,
    dismissed_by INTEGER,
    itime        TIMESTAMP DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_missing_orders_pending
    ON missing_orders_lxcars(dismissed, itime)
    WHERE dismissed IS NOT TRUE;

-- Trigger: SSE-Benachrichtigung bei neuen Meldungen (Info-Bar aktualisiert live)
CREATE OR REPLACE FUNCTION notify_missing_order() RETURNS trigger AS $$
BEGIN
    PERFORM pg_notify('faktura_change', json_build_object(
        'action', TG_OP,
        'table', 'missing_orders_lxcars',
        'id', NEW.id,
        'label', NEW.label
    )::TEXT);
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'missing_order_notify') THEN
        CREATE TRIGGER missing_order_notify
            AFTER INSERT ON missing_orders_lxcars
            FOR EACH ROW
            EXECUTE FUNCTION notify_missing_order();
    END IF;
END $$;

-- ============================================================================
-- SPEZIALWERKZEUG
-- ============================================================================
-- Spezialwerkzeuge (Absteckwerkzeug, Injektor-Auszieher, ...) werden eingelagert
-- und per KI den passenden Fahrzeugen zugeordnet. Die Zuordnung besteht aus
-- Regeln (special_tool_rules_lxcars): jede Regel beschreibt in `criteria` ein
-- Fahrzeugprofil als JSON — Hersteller/HSN, Modelle, Motorkennbuchstaben,
-- Kraftstoff, Hubraum-, Leistungs- und Baujahrbereich. Innerhalb einer Regel
-- gelten alle gesetzten Kriterien zugleich (UND), Listen sind Alternativen
-- (ODER). Mehrere Regeln je Werkzeug sind Alternativen.
--
-- Der Mensch behält das letzte Wort: Regeln lassen sich ändern, abschalten
-- oder löschen, und einzelne Fahrzeuge werden in special_tool_vehicles_lxcars
-- fest zugeordnet (include) oder ausgeschlossen (exclude).

-- KBA-Schlüssel der Kraftstoffart → lesbarer Name und Motorgruppe. Hybride und
-- Gasfahrzeuge zählen zur Gruppe ihres Verbrennungsmotors, denn darauf kommt
-- es beim Werkzeug an. Daten: company_data/kba_fuel_codes_lxcars.csv
CREATE TABLE IF NOT EXISTS kba_fuel_codes_lxcars (
    code        text PRIMARY KEY,
    name        text NOT NULL,
    fuel_group  text NOT NULL
);
COMMENT ON TABLE kba_fuel_codes_lxcars IS 'KBA-Kraftstoffschlüssel (Feld P.3) mit Motorgruppe für die Werkzeugzuordnung';

CREATE TABLE IF NOT EXISTS special_tools_lxcars (
    id              SERIAL PRIMARY KEY,
    name            text NOT NULL,
    tool_number     text,                       -- Inventar-/Werkzeugnummer
    manufacturer    text,
    category        text,                       -- z. B. Zahnriemen, Injektoren, Steuerkette
    description     text,
    location        text,                       -- Lagerort als Freitext (Schrank, Schublade ...)
    bin_id          integer REFERENCES bin(id) ON DELETE SET NULL,
    parts_id        integer REFERENCES parts(id) ON DELETE SET NULL,          -- Verkaufsartikel im Shop
    rental_parts_id integer REFERENCES parts(id) ON DELETE SET NULL,          -- Mietartikel (Dienstleistung) im Shop
    purchase_price  numeric(15,2),              -- Einkaufspreis des Werkzeugs
    sale_price      numeric(15,2),              -- Verkaufspreis im Shop (Vorgabe: Einkaufspreis)
    rental_price    numeric(15,2),              -- Miete je Mietvorgang (Vorgabe: ein Drittel des Einkaufspreises)
    rental_days     integer NOT NULL DEFAULT 7, -- Mietdauer in Tagen, die die Miete abdeckt
    shop_sell       boolean NOT NULL DEFAULT false,  -- im HugoShop zum Kauf anbieten
    shop_rent       boolean NOT NULL DEFAULT false,  -- im HugoShop zum Verleih anbieten
    status          text NOT NULL DEFAULT 'available',   -- available | lent | defective
    lent_to         text,
    ai_hint         text,                       -- Hinweis des Benutzers an die KI
    ai_summary      text,                       -- Einschätzung der KI zur Zuordnung
    ai_model        text,
    ai_analyzed_at  timestamp,
    created_by      integer,
    created_at      timestamp NOT NULL DEFAULT now(),
    updated_at      timestamp NOT NULL DEFAULT now()
);
COMMENT ON TABLE special_tools_lxcars IS 'Spezialwerkzeuge der Werkstatt mit Lagerort und KI-Einschätzung';

CREATE TABLE IF NOT EXISTS special_tool_rules_lxcars (
    id              SERIAL PRIMARY KEY,
    tool_id         integer NOT NULL REFERENCES special_tools_lxcars(id) ON DELETE CASCADE,
    label           text NOT NULL,              -- z. B. "VW-Konzern 1.9/2.0 TDI Pumpe-Düse"
    criteria        jsonb NOT NULL DEFAULT '{}'::jsonb,
    reason          text,                       -- Begründung (KI oder Mensch)
    mode            text NOT NULL DEFAULT 'include', -- include | exclude (zieht Treffer wieder ab)
    source          text NOT NULL DEFAULT 'ai', -- ai | manual
    confidence      numeric(3,2),
    active          boolean NOT NULL DEFAULT true,
    sort_order      integer NOT NULL DEFAULT 0,
    created_at      timestamp NOT NULL DEFAULT now(),
    updated_at      timestamp NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_special_tool_rules_lxcars_tool_id ON special_tool_rules_lxcars(tool_id);
COMMENT ON TABLE special_tool_rules_lxcars IS 'Zuordnungsregeln eines Spezialwerkzeugs (Fahrzeugprofil als JSON)';
COMMENT ON COLUMN special_tool_rules_lxcars.criteria IS 'JSON: makes[], hsn[], models[], engine_codes[], fuel[], vehicle_types[], ccm_from, ccm_to, kw_from, kw_to, year_from, year_to';

CREATE TABLE IF NOT EXISTS special_tool_vehicles_lxcars (
    id          SERIAL PRIMARY KEY,
    tool_id     integer NOT NULL REFERENCES special_tools_lxcars(id) ON DELETE CASCADE,
    c_id        integer NOT NULL REFERENCES cars_lxcars(c_id) ON DELETE CASCADE,
    mode        text NOT NULL DEFAULT 'include',   -- include | exclude
    note        text,
    created_by  integer,
    created_at  timestamp NOT NULL DEFAULT now(),
    CONSTRAINT special_tool_vehicles_lxcars_tool_car_unique UNIQUE (tool_id, c_id)
);
CREATE INDEX IF NOT EXISTS idx_special_tool_vehicles_lxcars_c_id ON special_tool_vehicles_lxcars(c_id);
COMMENT ON TABLE special_tool_vehicles_lxcars IS 'Manuelle Fahrzeugzuordnung je Werkzeug: fest zugeordnet oder ausgeschlossen';

-- Fahrzeugprofil für die Regelprüfung: Fahrzeug- und KBA-Daten normalisiert
-- (Motorcode ohne Leer- und Sonderzeichen, Kraftstoff als Gruppe, Hubraum/kW/
-- Baujahr als Zahl). Eine echte Tabelle, die ein Trigger auf cars_lxcars
-- aktuell hält — so kostet die Regelprüfung keine Neuberechnung je Aufruf.
CREATE TABLE IF NOT EXISTS special_tool_vehicle_profiles_lxcars (
    c_id             integer PRIMARY KEY REFERENCES cars_lxcars(c_id) ON DELETE CASCADE,
    c_ln             text,
    c_ow             integer,
    hsn              text,
    tsn              text,
    make             text,
    model            text,
    make_model_text  text,
    engine_code      text,
    engine_code_norm text,
    fuel             text,
    fuel_name        text,
    vehicle_type     text,
    ccm              integer,
    kw               integer,
    year             integer,
    first_reg        date,
    updated_at       timestamp NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_special_tool_vehicle_profiles_lxcars_fuel ON special_tool_vehicle_profiles_lxcars(fuel);
CREATE INDEX IF NOT EXISTS idx_special_tool_vehicle_profiles_lxcars_year ON special_tool_vehicle_profiles_lxcars(year);
COMMENT ON TABLE special_tool_vehicle_profiles_lxcars IS 'Normalisiertes Fahrzeugprofil für die Spezialwerkzeug-Zuordnung (per Trigger aus cars_lxcars + kba_lxcars)';

-- Treffer Werkzeug ↔ Fahrzeug als Cache. Wird je Werkzeug neu berechnet, wenn
-- sich Regeln oder Zuordnungen ändern, und je Fahrzeug, wenn sich das
-- Fahrzeug ändert. Lesen (Werkzeugliste, Fahrzeugkarte) kostet damit nichts.
CREATE TABLE IF NOT EXISTS special_tool_vehicle_matches_lxcars (
    tool_id     integer NOT NULL REFERENCES special_tools_lxcars(id) ON DELETE CASCADE,
    c_id        integer NOT NULL REFERENCES cars_lxcars(c_id) ON DELETE CASCADE,
    rule_id     integer REFERENCES special_tool_rules_lxcars(id) ON DELETE CASCADE,
    source      text NOT NULL,              -- rule | manual
    note        text
);
CREATE INDEX IF NOT EXISTS idx_special_tool_vehicle_matches_lxcars_tool_id ON special_tool_vehicle_matches_lxcars(tool_id);
CREATE INDEX IF NOT EXISTS idx_special_tool_vehicle_matches_lxcars_c_id ON special_tool_vehicle_matches_lxcars(c_id);
COMMENT ON TABLE special_tool_vehicle_matches_lxcars IS 'Cache der Spezialwerkzeug-Treffer je Fahrzeug (siehe special_tool_refresh_matches_lxcars)';

-- Profile aufbauen bzw. auffrischen — für ein Fahrzeug oder (NULL) für alle
CREATE OR REPLACE FUNCTION special_tool_build_profiles_lxcars(p_c_id integer DEFAULT NULL)
RETURNS integer
LANGUAGE sql VOLATILE AS $$
    WITH src AS (
        SELECT
            c.c_id,
            c.c_ln::text                                                                     AS c_ln,
            c.c_ow,
            NULLIF(trim(c.c_2), '')::text                                                    AS hsn,
            NULLIF(trim(c.c_3), '')::text                                                    AS tsn,
            COALESCE(NULLIF(trim(k.marke), ''), NULLIF(trim(k.hersteller), ''), NULLIF(trim(c.c_m), ''))::text AS make,
            COALESCE(NULLIF(trim(k.d3), ''), NULLIF(trim(k.name), ''), NULLIF(trim(c.c_mt), ''))::text         AS model,
            concat_ws(' ', k.hersteller, k.marke, k.name, k.d3, c.c_m, c.c_mt)::text         AS make_model_text,
            NULLIF(trim(c.c_mkb), '')::text                                                  AS engine_code,
            upper(regexp_replace(COALESCE(c.c_mkb, ''), '[^A-Za-z0-9]', '', 'g'))::text      AS engine_code_norm,
            COALESCE(
                f.fuel_group,
                CASE
                    WHEN k.kraftstoff ILIKE '%diesel%'                                  THEN 'Diesel'
                    WHEN k.kraftstoff ILIKE '%benzin%' OR k.kraftstoff ILIKE '%otto%'  THEN 'Benzin'
                    WHEN k.kraftstoff ILIKE '%elektro%'                                 THEN 'Elektro'
                    WHEN NULLIF(trim(k.kraftstoff), '') IS NULL                         THEN NULL
                    ELSE 'Sonstige'
                END
            )::text                                                                          AS fuel,
            COALESCE(f.name, NULLIF(trim(k.kraftstoff), ''))::text                           AS fuel_name,
            NULLIF(trim(k.fhzart), '')::text                                                 AS vehicle_type,
            NULLIF(regexp_replace(COALESCE(k.hubraum, ''), '\D', '', 'g'), '')::integer      AS ccm,
            (SELECT (m[1])::integer
               FROM regexp_matches(COALESCE(k.leistung, ''), '(\d+)', 'g') m
              WHERE (m[1])::integer BETWEEN 1 AND 999
              LIMIT 1)                                                                       AS kw,
            EXTRACT(YEAR FROM c.c_d)::integer                                                AS year,
            c.c_d                                                                            AS first_reg
        FROM cars_lxcars c
        LEFT JOIN kba_lxcars k            ON k.id = c.kba_id
        LEFT JOIN kba_fuel_codes_lxcars f ON f.code = trim(k.kraftstoff)
        WHERE p_c_id IS NULL OR c.c_id = p_c_id
    ),
    up AS (
        INSERT INTO special_tool_vehicle_profiles_lxcars AS t
            (c_id, c_ln, c_ow, hsn, tsn, make, model, make_model_text, engine_code, engine_code_norm,
             fuel, fuel_name, vehicle_type, ccm, kw, year, first_reg, updated_at)
        SELECT c_id, c_ln, c_ow, hsn, tsn, make, model, make_model_text, engine_code, engine_code_norm,
               fuel, fuel_name, vehicle_type, ccm, kw, year, first_reg, now()
        FROM src
        ON CONFLICT (c_id) DO UPDATE SET
            c_ln = EXCLUDED.c_ln, c_ow = EXCLUDED.c_ow, hsn = EXCLUDED.hsn, tsn = EXCLUDED.tsn,
            make = EXCLUDED.make, model = EXCLUDED.model, make_model_text = EXCLUDED.make_model_text,
            engine_code = EXCLUDED.engine_code, engine_code_norm = EXCLUDED.engine_code_norm,
            fuel = EXCLUDED.fuel, fuel_name = EXCLUDED.fuel_name, vehicle_type = EXCLUDED.vehicle_type,
            ccm = EXCLUDED.ccm, kw = EXCLUDED.kw, year = EXCLUDED.year, first_reg = EXCLUDED.first_reg,
            updated_at = now()
        RETURNING 1
    )
    SELECT COUNT(*)::integer FROM up
$$;

-- Übersetzt die Kriterien einer Regel in vorbereitete Arrays und reguläre
-- Ausdrücke. So wird die Prüfung gegen die ganze Flotte zu einem einfachen
-- Join ohne Funktionsaufruf je Fahrzeug. Leere oder fehlende Kriterien
-- ergeben NULL und gelten als "egal".
CREATE OR REPLACE FUNCTION special_tool_compile_criteria_lxcars(crit jsonb)
RETURNS TABLE (
    fuel            text[],
    vehicle_types   text[],
    hsn             text[],
    make_regex      text,
    model_regex     text,
    engine_regex    text,
    ccm_from        integer,
    ccm_to          integer,
    kw_from         integer,
    kw_to           integer,
    year_from       integer,
    year_to         integer
)
LANGUAGE sql IMMUTABLE AS $$
    WITH c AS (SELECT COALESCE(crit, '{}'::jsonb) AS j),
    lists AS (
        SELECT key, array_agg(trim(x)) FILTER (WHERE trim(x) <> '') AS vals
        FROM c, jsonb_each(c.j) e(key, val), jsonb_array_elements_text(val) x
        WHERE jsonb_typeof(val) = 'array'
        GROUP BY key
    )
    SELECT
        (SELECT array_agg(lower(v)) FROM lists, unnest(vals) v WHERE key = 'fuel'),
        (SELECT array_agg(lower(v)) FROM lists, unnest(vals) v WHERE key = 'vehicle_types'),
        (SELECT array_agg(lpad(v, 4, '0')) FROM lists, unnest(vals) v WHERE key = 'hsn'),
        (SELECT '\m(' || string_agg(regexp_replace(v, '([.^$|()\[\]{}*+?\\])', '\\\1', 'g'), '|') || ')\M'
           FROM lists, unnest(vals) v WHERE key = 'makes'),
        (SELECT '\m(' || string_agg(regexp_replace(v, '([.^$|()\[\]{}*+?\\])', '\\\1', 'g'), '|') || ')\M'
           FROM lists, unnest(vals) v WHERE key = 'models'),
        -- Motorcodes normalisiert (nur A-Z/0-9), Teilstring-Suche, * als Platzhalter
        (SELECT '(' || string_agg(replace(n, '*', '.*'), '|') || ')'
           FROM (SELECT upper(regexp_replace(v, '[^A-Za-z0-9*]', '', 'g')) AS n
                   FROM lists, unnest(vals) v WHERE key = 'engine_codes') q
          WHERE n <> '' AND n <> '*'),
        (SELECT CASE WHEN j->>'ccm_from'  ~ '^\d+$' THEN (j->>'ccm_from')::integer  END FROM c),
        (SELECT CASE WHEN j->>'ccm_to'    ~ '^\d+$' THEN (j->>'ccm_to')::integer    END FROM c),
        (SELECT CASE WHEN j->>'kw_from'   ~ '^\d+$' THEN (j->>'kw_from')::integer   END FROM c),
        (SELECT CASE WHEN j->>'kw_to'     ~ '^\d+$' THEN (j->>'kw_to')::integer     END FROM c),
        (SELECT CASE WHEN j->>'year_from' ~ '^\d+$' THEN (j->>'year_from')::integer END FROM c),
        (SELECT CASE WHEN j->>'year_to'   ~ '^\d+$' THEN (j->>'year_to')::integer   END FROM c)
$$;

-- Berechnet die Treffer Werkzeug ↔ Fahrzeug: Treffer der Einschlussregeln
-- abzüglich der Ausschlussregeln, plus fest zugeordnete Fahrzeuge, abzüglich
-- der von Hand ausgeschlossenen. Entscheidungsreihenfolge: manueller
-- Ausschluss > feste Zuordnung > Ausschlussregel > Einschlussregel.
-- Alle Parameter optional:
--   p_tool_id   nur dieses Werkzeug
--   p_c_id      nur dieses Fahrzeug
--   p_criteria  statt der gespeicherten Regeln diese Kriterien prüfen
--               (Vorschau im Regel-Editor; tool_id/rule_id sind dann NULL)
--   p_profile   statt der Fahrzeuge im Bestand dieses eine Fahrzeugprofil
--               prüfen (Shop-Suche nach HSN/TSN; c_id ist dann 0, feste
--               Zuordnungen und Ausschlüsse je Fahrzeug greifen nicht)
-- Innerhalb einer Regel gelten alle gesetzten Kriterien zugleich; Hersteller
-- und HSN sind eine gemeinsame Alternative. Ist ein Zahlenbereich gesetzt,
-- muss der Fahrzeugwert bekannt sein (NULL trifft nie).
DROP FUNCTION IF EXISTS special_tool_compute_matches_lxcars(integer, integer, jsonb);
CREATE OR REPLACE FUNCTION special_tool_compute_matches_lxcars(
    p_tool_id   integer DEFAULT NULL,
    p_c_id      integer DEFAULT NULL,
    p_criteria  jsonb   DEFAULT NULL,
    p_profile   jsonb   DEFAULT NULL
)
RETURNS TABLE (
    tool_id     integer,
    c_id        integer,
    rule_id     integer,
    source      text,
    note        text
)
LANGUAGE sql STABLE AS $$
    WITH profiles AS (
        SELECT c_id, make_model_text, hsn, engine_code_norm, fuel, vehicle_type, ccm, kw, year
        FROM special_tool_vehicle_profiles_lxcars
        WHERE p_profile IS NULL AND (p_c_id IS NULL OR c_id = p_c_id)
        UNION ALL
        SELECT 0, x.make_model_text, x.hsn,
               upper(regexp_replace(COALESCE(x.engine_code, ''), '[^A-Za-z0-9]', '', 'g')),
               x.fuel, x.vehicle_type, x.ccm, x.kw, x.year
        FROM jsonb_to_record(p_profile)
             AS x(make_model_text text, hsn text, engine_code text, fuel text,
                  vehicle_type text, ccm integer, kw integer, year integer)
        WHERE p_profile IS NOT NULL
    ),
    rules AS (
        SELECT r.id, r.tool_id, r.label, r.mode, cc.*
        FROM special_tool_rules_lxcars r
        CROSS JOIN LATERAL special_tool_compile_criteria_lxcars(r.criteria) cc
        WHERE p_criteria IS NULL
          AND r.active
          AND (p_tool_id IS NULL OR r.tool_id = p_tool_id)
        UNION ALL
        SELECT NULL::integer, NULL::integer, NULL::text, 'include'::text, cc.*
        FROM special_tool_compile_criteria_lxcars(p_criteria) cc
        WHERE p_criteria IS NOT NULL
    ),
    -- Stufe 1 (billig): Kraftstoff, Fahrzeugart, Zahlenbereiche, Motorcode vorhanden.
    -- MATERIALIZED, damit die regulären Ausdrücke in Stufe 2 nur noch die
    -- verbliebenen Kandidaten sehen und nicht die ganze Flotte je Regel.
    cand AS MATERIALIZED (
        SELECT r.id AS rule_id, r.tool_id, r.label, r.mode,
               r.hsn, r.make_regex, r.model_regex, r.engine_regex,
               p.c_id, p.make_model_text, p.engine_code_norm, p.hsn AS p_hsn
        FROM rules r
        JOIN profiles p ON
                (r.fuel          IS NULL OR lower(COALESCE(p.fuel, ''))         = ANY(r.fuel))
            AND (r.vehicle_types IS NULL OR lower(COALESCE(p.vehicle_type, '')) = ANY(r.vehicle_types))
            AND (r.ccm_from  IS NULL OR p.ccm  >= r.ccm_from)
            AND (r.ccm_to    IS NULL OR p.ccm  <= r.ccm_to)
            AND (r.kw_from   IS NULL OR p.kw   >= r.kw_from)
            AND (r.kw_to     IS NULL OR p.kw   <= r.kw_to)
            AND (r.year_from IS NULL OR p.year >= r.year_from)
            AND (r.year_to   IS NULL OR p.year <= r.year_to)
            AND (r.engine_regex IS NULL OR p.engine_code_norm <> '')
    ),
    -- Stufe 2: Hersteller/HSN, Modell und Motorcode (reguläre Ausdrücke)
    rule_hits AS MATERIALIZED (
        SELECT c.tool_id, c.c_id, c.rule_id, c.mode, c.label
        FROM cand c
        WHERE (   (c.hsn IS NULL AND c.make_regex IS NULL)
               OR lpad(COALESCE(c.p_hsn, ''), 4, '0') = ANY(c.hsn)
               OR c.make_model_text ~* c.make_regex)
          AND (c.model_regex  IS NULL OR c.make_model_text ~* c.model_regex)
          AND (c.engine_regex IS NULL OR c.engine_code_norm ~ c.engine_regex)
    ),
    -- Ausschlussregeln ziehen Treffer desselben Werkzeugs ab (Hash-Join über
    -- COALESCE, weil tool_id in der Vorschau NULL ist)
    excl AS MATERIALIZED (
        SELECT DISTINCT COALESCE(x.tool_id, 0) AS tool_key, x.c_id
        FROM rule_hits x WHERE x.mode = 'exclude'
    ),
    hits AS (
        SELECT i.tool_id, i.c_id, i.rule_id, 'rule'::text AS source, i.label AS note
        FROM rule_hits i
        LEFT JOIN excl e ON e.tool_key = COALESCE(i.tool_id, 0) AND e.c_id = i.c_id
        WHERE i.mode = 'include' AND e.c_id IS NULL
        UNION ALL
        SELECT v.tool_id, v.c_id, NULL::integer, 'manual'::text, v.note
        FROM special_tool_vehicles_lxcars v
        WHERE p_criteria IS NULL AND p_profile IS NULL
          AND v.mode = 'include'
          AND (p_tool_id IS NULL OR v.tool_id = p_tool_id)
          AND (p_c_id IS NULL OR v.c_id = p_c_id)
    )
    SELECT h.tool_id, h.c_id, h.rule_id, h.source, h.note
    FROM hits h
    WHERE p_criteria IS NOT NULL OR p_profile IS NOT NULL OR NOT EXISTS (
        SELECT 1 FROM special_tool_vehicles_lxcars x
        WHERE x.tool_id = h.tool_id AND x.c_id = h.c_id AND x.mode = 'exclude'
    )
$$;

-- Fahrzeugprofil aus den KBA-Schlüsselnummern, wie es die Shop-Suche braucht:
-- HSN (4-stellig) und TSN (die ersten drei Stellen genügen) finden den
-- KBA-Datensatz; Motorcode und Erstzulassungsjahr kommen vom Besucher dazu.
-- Liefert NULL, wenn die Schlüsselnummern unbekannt sind. Die Felder
-- entsprechen den Spalten von special_tool_vehicle_profiles_lxcars, dazu
-- `label` als Anzeigetext.
CREATE OR REPLACE FUNCTION special_tool_profile_from_kba_lxcars(
    p_hsn text, p_tsn text, p_engine_code text DEFAULT NULL, p_year integer DEFAULT NULL
) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object(
        'hsn',             k.hsn,
        'tsn',             upper(left(regexp_replace(COALESCE(p_tsn, ''), '\s', '', 'g'), 3)),
        'make',            COALESCE(NULLIF(trim(k.marke), ''), NULLIF(trim(k.hersteller), '')),
        'model',           COALESCE(NULLIF(trim(k.d3), ''), NULLIF(trim(k.name), '')),
        'make_model_text', concat_ws(' ', k.hersteller, k.marke, k.name, k.d3),
        'engine_code',     NULLIF(trim(COALESCE(p_engine_code, '')), ''),
        'fuel',            COALESCE(f.fuel_group,
                               CASE WHEN k.kraftstoff ILIKE '%diesel%' THEN 'Diesel'
                                    WHEN k.kraftstoff ILIKE '%benzin%' OR k.kraftstoff ILIKE '%otto%' THEN 'Benzin'
                                    WHEN k.kraftstoff ILIKE '%elektro%' THEN 'Elektro'
                                    WHEN NULLIF(trim(k.kraftstoff), '') IS NULL THEN NULL
                                    ELSE 'Sonstige' END),
        'fuel_name',       COALESCE(f.name, NULLIF(trim(k.kraftstoff), '')),
        'vehicle_type',    NULLIF(trim(k.fhzart), ''),
        'ccm',             NULLIF(regexp_replace(COALESCE(k.hubraum, ''), '\D', '', 'g'), '')::integer,
        'kw',              (SELECT (m[1])::integer FROM regexp_matches(COALESCE(k.leistung, ''), '(\d+)', 'g') m
                             WHERE (m[1])::integer BETWEEN 1 AND 999 LIMIT 1),
        'year',            p_year,
        'label',           concat_ws(' ',
                               COALESCE(NULLIF(trim(k.marke), ''), NULLIF(trim(k.hersteller), '')),
                               COALESCE(NULLIF(trim(k.d3), ''), NULLIF(trim(k.name), '')))
    )
    FROM kba_lxcars k
    LEFT JOIN kba_fuel_codes_lxcars f ON f.code = trim(k.kraftstoff)
    WHERE k.hsn = lpad(regexp_replace(COALESCE(p_hsn, ''), '\D', '', 'g'), 4, '0')
      AND upper(k.tsn) = upper(left(regexp_replace(COALESCE(p_tsn, ''), '\s', '', 'g'), 3))
    ORDER BY (k.d2 IS NULL OR k.d2 = '') DESC, k.id
    LIMIT 1
$$;

-- Cache neu berechnen: für ein Werkzeug, ein Fahrzeug oder (beides NULL) alles.
-- Liefert die Zahl der eingetragenen Treffer.
CREATE OR REPLACE FUNCTION special_tool_refresh_matches_lxcars(p_tool_id integer DEFAULT NULL, p_c_id integer DEFAULT NULL)
RETURNS integer
LANGUAGE sql VOLATILE AS $$
    WITH del AS (
        DELETE FROM special_tool_vehicle_matches_lxcars m
        WHERE (p_tool_id IS NULL OR m.tool_id = p_tool_id)
          AND (p_c_id IS NULL OR m.c_id = p_c_id)
    ),
    ins AS (
        INSERT INTO special_tool_vehicle_matches_lxcars (tool_id, c_id, rule_id, source, note)
        SELECT tool_id, c_id, rule_id, source, note
        FROM special_tool_compute_matches_lxcars(p_tool_id, p_c_id)
        RETURNING 1
    )
    SELECT COUNT(*)::integer FROM ins
$$;

-- Weroni Rechtsprüfung eines importierten Gutachtens (Gutachten-Import im
-- Auftrag): Auszug der KI-Extraktion, Prüfergebnis mit Entscheidung und
-- Kommunikationsprotokoll. Je Auftrag beliebig viele Läufe, der neueste zählt.
CREATE TABLE IF NOT EXISTS gutachten_pruefung_lxcars (
    id            integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    oe_id         integer NOT NULL REFERENCES oe(id) ON DELETE CASCADE,
    c_id          integer REFERENCES cars_lxcars(c_id) ON DELETE SET NULL,
    stored_path   text,
    extracted     jsonb NOT NULL,
    review        jsonb,
    verdict       text,
    ampel         text,
    ai_model      text,
    employee_id   integer,
    communicated  jsonb NOT NULL DEFAULT '[]'::jsonb,
    created_at    timestamp NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_gutachten_pruefung_lxcars_oe ON public.gutachten_pruefung_lxcars (oe_id);

-- Abtretungserklärungen je Fahrzeug (Unfallschaden): die Angaben, mit denen
-- der Knopf „Abtretungserklärung“ im Auftrag das Formular ausfüllt. Ein
-- Fahrzeug kann mehrere haben (ein Eintrag je Unfall); der Dialog listet sie
-- und füllt das Formular aus dem gewählten Eintrag. oe_id nennt den Auftrag,
-- in dem der Eintrag angelegt wurde.
CREATE TABLE IF NOT EXISTS car_abtretungen_lxcars (
    id                  integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    c_id                integer NOT NULL REFERENCES cars_lxcars(c_id) ON DELETE CASCADE,
    oe_id               integer REFERENCES oe(id) ON DELETE SET NULL,
    unfalltag           date,
    unfallort           text,
    unfallgegner        text,
    kennzeichen_gegner  text,
    versicherung        text,      -- Versicherung des Unfallgegners
    versicherungsnummer text,      -- Versicherungsscheinnummer des Unfallgegners
    schadennummer       text,
    gutachtennummer     text,
    vorsteuerabzug      boolean,   -- Geschädigter ist USt.-abzugsberechtigt
    employee_id         integer,   -- angelegt von
    itime               timestamp NOT NULL DEFAULT now(),
    mtime               timestamp NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_car_abtretungen_lxcars_c_id ON public.car_abtretungen_lxcars (c_id);

-- Die Angaben hingen kurzzeitig am Auftrag (oe_schadenfall_lxcars, eine Zeile
-- je Auftrag). Sie wandern zum Fahrzeug des Auftrags, die alte Tabelle
-- entfällt. Zeilen von Aufträgen ohne Fahrzeug lassen sich keinem Fahrzeug
-- zuordnen und entfallen mit ihr.
DO $$
BEGIN
    IF to_regclass('public.oe_schadenfall_lxcars') IS NOT NULL THEN
        INSERT INTO car_abtretungen_lxcars
               (c_id, oe_id, unfalltag, unfallort, unfallgegner, kennzeichen_gegner, versicherung,
                versicherungsnummer, schadennummer, gutachtennummer, vorsteuerabzug, employee_id, itime, mtime)
        SELECT x.c_id, s.oe_id, s.unfalltag, s.unfallort, s.unfallgegner, s.kennzeichen_gegner, s.versicherung,
               s.versicherungsnummer, s.schadennummer, s.gutachtennummer, s.vorsteuerabzug, s.employee_id, s.mtime, s.mtime
          FROM oe_schadenfall_lxcars s
          JOIN oe_ext x ON x.oe_id = s.oe_id
         WHERE x.c_id IS NOT NULL;
        DROP TABLE oe_schadenfall_lxcars;
    END IF;
END $$;

-- Trigger: Fahrzeug angelegt oder geändert → Profil und Treffer dieses
-- Fahrzeugs auffrischen. Löschen räumt die Fremdschlüssel-Kaskade auf.
CREATE OR REPLACE FUNCTION special_tool_profile_sync_lxcars() RETURNS trigger AS $$
BEGIN
    PERFORM special_tool_build_profiles_lxcars(NEW.c_id);
    PERFORM special_tool_refresh_matches_lxcars(NULL, NEW.c_id);
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'special_tool_profile_sync') THEN
        CREATE TRIGGER special_tool_profile_sync
            AFTER INSERT OR UPDATE OF kba_id, c_mkb, c_2, c_3, c_d, c_m, c_mt, c_ln, c_ow
            ON cars_lxcars
            FOR EACH ROW
            EXECUTE FUNCTION special_tool_profile_sync_lxcars();
    END IF;
END $$;

-- Beim Update alle Profile und Treffer auffrischen (idempotent, ~0,1 s je
-- 10.000 Fahrzeuge). Bringt nach KBA-Importen und Schemaänderungen alles auf Stand.
SELECT special_tool_build_profiles_lxcars(NULL);
SELECT special_tool_refresh_matches_lxcars(NULL, NULL);

-- ═══════════════════════════════════════════════════════════════════════════
-- ONLINE-TEILESUCHE (backend/api/part_search, Beschreibung: dev/teilesuche.md)
-- Im Auftrag eine Teilenummer eingeben, alle Lieferanten mit „Onlinesuche“
-- gleichzeitig abfragen; ohne lieferbaren Treffer weiter zu eBay und anderen
-- Shops, zuletzt zur KI-Websuche. Schalter: defaults_oserp.feature_part_search,
-- nicht gesetzt = eingeschaltet.
-- ═══════════════════════════════════════════════════════════════════════════

CREATE TABLE IF NOT EXISTS part_search_sources_lxcars (
    id            serial PRIMARY KEY,
    vendor_id     integer UNIQUE REFERENCES vendor(id) ON DELETE CASCADE, -- NULL: weitere Quelle (eBay, Shop)
    name          text,                             -- nur ohne Lieferant, sonst gilt dessen Name
    stage         integer NOT NULL DEFAULT 1,       -- 1 = Lieferanten, 2 = wenn dort nichts lieferbar ist
    active        boolean NOT NULL DEFAULT true,    -- Haken „Onlinesuche“
    url           text,
    username      text,
    secret        text,                             -- Passwort und Schlüssel, AES-256-GCM (lib/secrets.php)
    preset        text,                             -- Vorlage aus part_search_presets_lxcars (offizielle Schnittstelle)
    engine        text NOT NULL DEFAULT 'http',     -- http = einzelne Anfragen, browser = Chrome ohne Fenster, client = Browser des Benutzers (Erweiterung)
    recipe        jsonb,                            -- gelernter Abruf; leer = noch nicht eingerichtet
    options       jsonb NOT NULL DEFAULT '{}'::jsonb, -- gross, vat, currency
    priority      integer NOT NULL DEFAULT 100,     -- Reihenfolge der Lieferanten: die kleinere Zahl zuerst
    min_order     numeric(15,2),                    -- Mindestbestellwert netto in EUR
    delivery_days integer,                          -- Arbeitstage vom Lager des Lieferanten bis in die Werkstatt; leer: Lieferant 0, Shop unbekannt
    order_until   time,                             -- Bestellschluss: danach geht Lagerware erst am nächsten Arbeitstag auf den Weg
    test_number   text,
    session       text,                             -- Cookies und Token der letzten Anmeldung, verschlüsselt
    session_at    timestamp,
    last_status   text,                             -- ok | login_failed | unreachable | …
    last_message  text,
    last_run_at   timestamp,
    last_ok_at    timestamp,
    last_ms       integer,
    employee_id   integer,
    itime         timestamp NOT NULL DEFAULT now(),
    mtime         timestamp NOT NULL DEFAULT now()
);
COMMENT ON TABLE part_search_sources_lxcars IS 'Online-Teilesuche: Lieferantenportale und weitere Quellen mit Zugang und gelerntem Abruf.';

-- Vorlagen für offizielle Schnittstellen (Inhalt: company_data/part_search_presets_lxcars.csv)
CREATE TABLE IF NOT EXISTS part_search_presets_lxcars (
    id            integer PRIMARY KEY,
    name          text NOT NULL,
    title         text NOT NULL,
    stage         integer NOT NULL DEFAULT 1,
    url           text,
    fields        jsonb NOT NULL DEFAULT '[]'::jsonb, -- Zugangsfelder der Schnittstelle
    options       jsonb NOT NULL DEFAULT '{}'::jsonb,
    recipe        jsonb NOT NULL,
    version       text                              -- Stand der CSV, aus der die Zeile stammt
);

-- Erkennungsmuster: an welchen Feldnamen und Wörtern Preis, Bestand usw. zu erkennen
-- sind (Inhalt: company_data/part_search_hints_lxcars.csv). Reihenfolge = Vorrang.
CREATE TABLE IF NOT EXISTS part_search_hints_lxcars (
    id            integer PRIMARY KEY,
    field         text NOT NULL,
    pattern       text NOT NULL,
    value         text,
    version       text                              -- Stand der CSV, aus der die Zeile stammt
);

-- Die beiden CSV werden nur in leere Tabellen eingespielt. Damit geänderte Muster
-- und Vorlagen ankommen, leeren diese Zeilen die Tabelle, sobald ihr Stand nicht
-- mehr zur CSV passt; der CSV-Import danach füllt sie neu. Den Stand trägt
-- tools/part-search-data-version.php hier und in den CSV ein — nicht von Hand ändern.
DELETE FROM part_search_presets_lxcars WHERE version IS DISTINCT FROM '6dd1a040f7a1';
DELETE FROM part_search_hints_lxcars WHERE version IS DISTINCT FROM '607b55ec3946';

-- Bestellkorb der Online-Teilesuche: übernommene Teile sammeln sich je Lieferant,
-- bis bestellt wird. Eine Zeile gilt als bestellt, solange ordered_at gesetzt ist
-- und die Lieferantenbestellung (order_oe_id) noch existiert: wird die Bestellung
-- gelöscht, liegt die Zeile von selbst wieder offen im Korb und wird bei der nächsten
-- Aktion am Korb auch in der Tabelle freigegeben (part_search_basket_cleanup_lxcars).
CREATE TABLE IF NOT EXISTS part_search_basket_lxcars (
    id            serial PRIMARY KEY,
    source_id     integer REFERENCES part_search_sources_lxcars(id) ON DELETE SET NULL,
    vendor_id     integer REFERENCES vendor(id) ON DELETE SET NULL,
    supplier      text NOT NULL,                    -- Name bei der Übernahme (bleibt, auch wenn die Quelle entfällt)
    parts_id      integer REFERENCES parts(id) ON DELETE SET NULL,
    number        text NOT NULL,                    -- Teilenummer beim Lieferanten
    brand         text,
    description   text,
    qty           numeric(15,5) NOT NULL DEFAULT 1,
    price         numeric(15,5),                    -- Einkaufspreis netto in EUR je Stück
    url           text,                             -- Angebot beim Lieferanten
    tiers         jsonb NOT NULL DEFAULT '[]'::jsonb, -- Verfügbarkeit in Staffeln: days oder date, workdays, firm, qty, more
    alternatives  jsonb NOT NULL DEFAULT '[]'::jsonb, -- dasselbe Teil bei anderen Lieferanten (Stand der Suche)
    oe_id         integer REFERENCES oe(id) ON DELETE CASCADE,          -- Auftrag, für den das Teil gebraucht wird
    orderitem_id  integer REFERENCES orderitems(id) ON DELETE CASCADE,  -- dessen Position
    needed_date   date,                             -- bis wann das Teil da sein muss
    order_oe_id   integer,                          -- Lieferantenbestellung (oe), in der die Zeile steht
    arrival       date,                             -- erwartete Ankunft, festgehalten beim Bestellen
    ordered_at    timestamp,
    ordered_by    integer,
    employee_id   integer,
    itime         timestamp NOT NULL DEFAULT now(),
    mtime         timestamp NOT NULL DEFAULT now()
);
COMMENT ON TABLE part_search_basket_lxcars IS 'Online-Teilesuche: Bestellkorb je Lieferant bis zur Lieferantenbestellung.';
CREATE INDEX IF NOT EXISTS part_search_basket_lxcars_open_idx ON part_search_basket_lxcars (source_id) WHERE ordered_at IS NULL;
CREATE INDEX IF NOT EXISTS part_search_basket_lxcars_orderitem_idx ON part_search_basket_lxcars (orderitem_id);
CREATE INDEX IF NOT EXISTS part_search_basket_lxcars_order_idx ON part_search_basket_lxcars (order_oe_id);

-- Arbeitstag: Montag bis Freitag und kein Feiertag am Firmenstandort. Die
-- Feiertage stehen je Jahr in defaults_oserp (holidays_<Jahr>_<Land>_<Region>,
-- gefüllt von getPublicHolidays); gibt es mehrere Stände eines Jahres, zählt
-- der zuletzt geholte. Fehlt das Jahr, zählen nur die Wochenenden.
CREATE OR REPLACE FUNCTION part_search_is_workday_lxcars(p_day date) RETURNS boolean
LANGUAGE sql STABLE AS $$
    SELECT EXTRACT(ISODOW FROM p_day) < 6
       AND NOT COALESCE((
               SELECT d.value ~ ('"date"\s*:\s*"' || to_char(p_day, 'YYYY-MM-DD') || '"')
                 FROM defaults_oserp d
                WHERE d.key LIKE 'holidays\_' || to_char(p_day, 'YYYY') || '\_%'
                ORDER BY d.mtime DESC NULLS LAST, d.key
                LIMIT 1), FALSE);
$$;

-- Kalender für die Ankunftsrechnung: die Arbeitstage von p_from bis p_to (einschließlich), EINMAL je
-- Anweisung aus defaults_oserp gelesen (je Jahr der zuletzt geholte Stand, Daten wie in
-- part_search_is_workday_lxcars) und dann an die Rechenfunktionen weitergereicht — so liest eine Ankunft
-- keine Tabelle mehr und die Übersicht des Korbs bleibt auch mit hunderten Zeilen schnell.
-- Aufbau des Feldes: [1] erster, [2] letzter abgedeckter Tag, ab [3] die Arbeitstage aufsteigend.
-- Tage außerhalb des abgedeckten Zeitraums rechnen die Funktionen auf dem langsamen Weg richtig weiter.
CREATE OR REPLACE FUNCTION part_search_cal_build_lxcars(p_from date, p_to date) RETURNS date[]
LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN p_from IS NULL OR p_to IS NULL OR p_to < p_from THEN NULL ELSE
        ARRAY[p_from, p_to] || COALESCE((
            WITH hol AS (
                SELECT DISTINCT ON (y.yr) y.yr, d.value
                  FROM generate_series(CAST(EXTRACT(YEAR FROM p_from) AS integer), CAST(EXTRACT(YEAR FROM p_to) AS integer)) y(yr)
                  JOIN defaults_oserp d ON d.key LIKE 'holidays\_' || y.yr || '\_%'
                 ORDER BY y.yr, d.mtime DESC NULLS LAST, d.key
            ), free AS (
                SELECT m[1] AS day
                  FROM hol CROSS JOIN LATERAL regexp_matches(hol.value, '"date"\s*:\s*"(\d{4}-\d{2}-\d{2})"', 'g') m
                 WHERE left(m[1], 4) = CAST(hol.yr AS text)
            )
            SELECT array_agg(p_from + i ORDER BY i)
              FROM generate_series(0, p_to - p_from) i
             WHERE EXTRACT(ISODOW FROM p_from + i) < 6
               AND NOT EXISTS (SELECT 1 FROM free f WHERE f.day = to_char(p_from + i, 'YYYY-MM-DD'))
        ), '{}'::date[]) END;
$$;

-- Erster Arbeitstag ab p_day, von dort p_add Arbeitstage weiter, aus einem fertigen Kalender
-- (part_search_cal_build_lxcars): eine Suche im Feld, keine Abfrage. Liegt p_day außerhalb des Kalenders
-- oder reicht er nicht weit genug, rechnet part_search_workday_lxcars mit eigenem Kalender.
-- Wie dort gilt: weiter als 800 Tage nach p_day wird nicht gesucht (Ergebnis dann p_day + 801).
CREATE OR REPLACE FUNCTION part_search_cal_workday_lxcars(p_cal date[], p_day date, p_add integer DEFAULT 0) RETURNS date
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_add integer := GREATEST(COALESCE(p_add, 0), 0);
    v_lo  integer;
    v_hi  integer;
    v_mid integer;
    v_res date;
BEGIN
    IF p_day IS NULL THEN
        RETURN NULL;
    END IF;
    IF p_cal IS NULL OR cardinality(p_cal) < 2 OR p_day < p_cal[1] OR p_day > p_cal[2] THEN
        RETURN part_search_workday_lxcars(p_day, v_add);
    END IF;
    -- erster Eintrag ab p_day (binäre Suche)
    v_lo := 3;
    v_hi := cardinality(p_cal) + 1;
    WHILE v_lo < v_hi LOOP
        v_mid := (v_lo + v_hi) / 2;
        IF p_cal[v_mid] < p_day THEN
            v_lo := v_mid + 1;
        ELSE
            v_hi := v_mid;
        END IF;
    END LOOP;
    IF v_lo + v_add <= cardinality(p_cal) THEN
        v_res := p_cal[v_lo + v_add];
        RETURN CASE WHEN v_res > p_day + 800 THEN p_day + 801 ELSE v_res END;
    END IF;
    -- der Kalender endet vorher: reicht er bis 800 Tage nach p_day, gibt es keinen Treffer mehr
    IF p_cal[2] >= p_day + 800 THEN
        RETURN p_day + 801;
    END IF;
    RETURN part_search_workday_lxcars(p_day, v_add);
END;
$$;

-- Erster Arbeitstag ab p_day, von dort p_add Arbeitstage weiter
CREATE OR REPLACE FUNCTION part_search_workday_lxcars(p_day date, p_add integer DEFAULT 0) RETURNS date
LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF p_day IS NULL THEN
        RETURN NULL;
    END IF;
    -- eigener Kalender über die 800 Tage, die gesucht werden; darin ist p_day immer abgedeckt
    RETURN part_search_cal_workday_lxcars(part_search_cal_build_lxcars(p_day, p_day + 800), p_day, p_add);
END;
$$;

-- Datum aus einem Text JJJJ-MM-TT; Unmögliches (2026-02-30, Monat 13) gibt NULL statt einer Ausnahme,
-- damit ein verirrter Wert in einer Staffel nicht die Abfrage des ganzen Korbs abbricht.
CREATE OR REPLACE FUNCTION part_search_valid_date_lxcars(p_text text) RETURNS date
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN p_text ~ '^\d{4}-\d{2}-\d{2}$'
                 AND CAST(substr(p_text, 1, 4) AS integer) >= 1
                 AND CAST(substr(p_text, 6, 2) AS integer) BETWEEN 1 AND 12
                 AND CAST(substr(p_text, 9, 2) AS integer) BETWEEN 1
                     AND CAST(EXTRACT(DAY FROM make_date(CAST(substr(p_text, 1, 4) AS integer), CAST(substr(p_text, 6, 2) AS integer), 1)
                                              + interval '1 month' - interval '1 day') AS integer)
                THEN make_date(CAST(substr(p_text, 1, 4) AS integer), CAST(substr(p_text, 6, 2) AS integer), CAST(substr(p_text, 9, 2) AS integer))
           END;
$$;

-- Wann eine Staffel in der Werkstatt ankommt, wenn zum Zeitpunkt p_now bestellt wird.
--   days      Kalendertage ab heute, wie das Portal sie nennt (0 = ab Lager, 1 = morgen)
--   date      festes Datum statt days
--   workdays  days zählt Arbeitstage
--   firm      die Angabe ist schon die Ankunft beim Kunden (Lieferzeit ab Bestellung); sonst
--             kommt der Weg vom Lager in die Werkstatt dazu (p_delivery_days, Arbeitstage)
-- Bearbeitet wird eine Bestellung am nächsten Arbeitstag (v_start), wenn sie heute nicht mehr bearbeitet
-- werden kann: heute ist kein Arbeitstag (Wochenende, Feiertag), oder es ist ein Bestellschluss
-- hinterlegt und die Uhrzeit liegt danach. Beides gilt gleich, damit eine Bestellung vom Samstag nie
-- früher ankommt als eine vom Freitagabend (auch ohne hinterlegten Bestellschluss).
--   - firm zählt ab v_start, auch in Kalendertagen: „2 Tage“ am Montag um 16 Uhr heisst Donnerstag.
--     Am Wochenende bestellt zählt ab Montag.
--   - Lagerware in Kalendertagen: 0 („ab Lager“) kommt am Tag von v_start, 1 („für morgen“) am Arbeitstag
--     danach; längere Angaben nie vor „für morgen“, damit die Staffeln in ihrer Reihenfolge ankommen.
--   - ein festes Datum gilt frühestens ab v_start.
-- NULL: die Ankunft ist nicht bekannt.
-- Diese Fassung rechnet mit einem fertigen Kalender (part_search_cal_build_lxcars) und liest keine Tabelle.
CREATE OR REPLACE FUNCTION part_search_arrival_cal_lxcars(p_tier jsonb, p_delivery_days integer, p_order_until time, p_now timestamp, p_cal date[])
RETURNS date LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_today  date := CAST(p_now AS date);
    v_days   integer := CASE WHEN p_tier->>'days' ~ '^\d{1,4}$' THEN CAST(p_tier->>'days' AS integer) END;
    v_date   date := part_search_valid_date_lxcars(p_tier->>'date');
    v_firm   boolean := COALESCE(p_tier->>'firm' = 'true', FALSE);
    -- heute geht nichts mehr durch: kein Arbeitstag, oder der Bestellschluss ist vorbei
    v_missed boolean := part_search_cal_workday_lxcars(p_cal, v_today, 0) <> v_today
                        OR (p_order_until IS NOT NULL AND CAST(p_now AS time) > p_order_until);
    v_start  date;
    v_day    date;
BEGIN
    v_start := part_search_cal_workday_lxcars(p_cal, CASE WHEN v_missed THEN v_today + 1 ELSE v_today END, 0);
    IF v_date IS NOT NULL THEN
        v_day := part_search_cal_workday_lxcars(p_cal, GREATEST(v_date, v_start), 0);
    ELSIF v_days IS NULL THEN
        RETURN NULL;
    ELSIF COALESCE(p_tier->>'workdays' = 'true', FALSE) THEN
        v_day := part_search_cal_workday_lxcars(p_cal, v_start, v_days);
    ELSIF v_firm THEN
        v_day := part_search_cal_workday_lxcars(p_cal, v_start + v_days, 0);
    ELSE
        v_day := part_search_cal_workday_lxcars(p_cal, GREATEST(v_today + v_days, v_start), 0);
        IF v_missed AND v_days >= 1 THEN
            v_day := GREATEST(v_day, part_search_cal_workday_lxcars(p_cal, v_start, 1));
        END IF;
    END IF;
    IF v_firm THEN
        RETURN v_day;
    END IF;
    IF p_delivery_days IS NULL THEN
        RETURN NULL;
    END IF;
    RETURN part_search_cal_workday_lxcars(p_cal, v_day, p_delivery_days);
END;
$$;

-- Dasselbe mit eigenem Kalender (für einzelne Aufrufe und Tests); die Mengenrechnung und die Übersicht
-- bauen den Kalender einmal und rufen part_search_arrival_cal_lxcars.
CREATE OR REPLACE FUNCTION part_search_arrival_lxcars(p_tier jsonb, p_delivery_days integer, p_order_until time, p_now timestamp DEFAULT LOCALTIMESTAMP)
RETURNS date LANGUAGE sql STABLE AS $$
    SELECT part_search_arrival_cal_lxcars(p_tier, p_delivery_days, p_order_until, p_now,
                                          part_search_cal_build_lxcars(CAST(p_now AS date), CAST(p_now AS date) + 120));
$$;

-- Lieferzeit und Bestellschluss einer Quelle; Lieferanten ohne Angabe liefern am selben Tag
CREATE OR REPLACE FUNCTION part_search_terms_lxcars(p_source_id integer, OUT delivery_days integer, OUT order_until time)
LANGUAGE sql STABLE AS $$
    SELECT COALESCE(s.delivery_days, CASE WHEN s.stage = 1 THEN 0 END), s.order_until
      FROM (SELECT 1) one
      LEFT JOIN part_search_sources_lxcars s ON s.id = p_source_id;
$$;

-- Trägt in die Staffeln mehrerer Angebote die Ankunft ein.
-- p_tiers: Liste (je Angebot) von Staffel-Listen; dieselbe Form kommt zurück, jede Staffel mit „arrival“.
-- Der Kalender wird einmal für alle Staffeln gebaut.
CREATE OR REPLACE FUNCTION part_search_arrivals_lxcars(p_source_id integer, p_tiers jsonb, p_now timestamp DEFAULT LOCALTIMESTAMP) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    WITH cal AS MATERIALIZED (
        SELECT part_search_cal_build_lxcars(CAST(p_now AS date), CAST(p_now AS date) + 420) AS c
    )
    SELECT COALESCE(jsonb_agg(
               (SELECT COALESCE(jsonb_agg(t.tier || jsonb_build_object('arrival',
                            part_search_arrival_cal_lxcars(t.tier, terms.delivery_days, terms.order_until, p_now, cal.c)) ORDER BY t.n), '[]'::jsonb)
                  FROM jsonb_array_elements(CASE WHEN jsonb_typeof(o.tiers) = 'array' THEN o.tiers ELSE '[]'::jsonb END) WITH ORDINALITY AS t(tier, n))
               ORDER BY o.n), '[]'::jsonb)
      FROM cal
     CROSS JOIN part_search_terms_lxcars(p_source_id) terms
     CROSS JOIN jsonb_array_elements(CASE WHEN jsonb_typeof(p_tiers) = 'array' THEN p_tiers ELSE '[]'::jsonb END) WITH ORDINALITY AS o(tiers, n);
$$;

-- Bekannte lieferbare Menge eines Angebots: die Summe der Staffelmengen.
-- NULL: es gibt keine Staffel, oder eine Staffel nennt keine Menge bzw. „mehr als“ —
-- dann ist die Menge nicht begrenzt oder unbekannt.
CREATE OR REPLACE FUNCTION part_search_tiers_stock_lxcars(p_tiers jsonb) RETURNS numeric
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN COUNT(*) = 0 OR bool_or(t.qty IS NULL OR t.more) THEN NULL ELSE SUM(t.qty) END
      FROM (SELECT CASE WHEN x.tier->>'qty' ~ '^\d+(\.\d+)?$' THEN CAST(x.tier->>'qty' AS numeric) END AS qty,
                   COALESCE(x.tier->>'more' = 'true', FALSE) AS more
              FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_tiers) = 'array' THEN p_tiers ELSE '[]'::jsonb END) AS x(tier)) t;
$$;

-- Ankunft einer Menge: die Staffeln der Reihe nach, bis die Menge beisammen ist.
-- Eine Staffel ohne Mengenangabe oder mit „mehr als“ reicht für jede Menge.
-- Reicht der Bestand nicht, bleibt die Ankunft leer (NULL): die Menge ist dort nicht lieferbar.
-- Diese Fassung rechnet mit einem fertigen Kalender (part_search_cal_build_lxcars).
CREATE OR REPLACE FUNCTION part_search_qty_arrival_cal_lxcars(p_tiers jsonb, p_qty numeric, p_delivery_days integer, p_order_until time, p_now timestamp, p_cal date[])
RETURNS date LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_row  record;
    v_sum  numeric := 0;
BEGIN
    FOR v_row IN
        SELECT a.arrival, a.qty, a.more
          FROM (SELECT part_search_arrival_cal_lxcars(t.tier, p_delivery_days, p_order_until, p_now, p_cal) AS arrival,
                       CASE WHEN t.tier->>'qty' ~ '^\d+(\.\d+)?$' THEN CAST(t.tier->>'qty' AS numeric) END AS qty,
                       COALESCE(t.tier->>'more' = 'true', FALSE) AS more, t.n
                  FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_tiers) = 'array' THEN p_tiers ELSE '[]'::jsonb END) WITH ORDINALITY AS t(tier, n)) a
         WHERE a.arrival IS NOT NULL
         ORDER BY a.arrival, a.n
    LOOP
        v_sum := v_sum + COALESCE(v_row.qty, 0);
        IF v_row.qty IS NULL OR v_row.more OR v_sum >= COALESCE(p_qty, 1) THEN
            RETURN v_row.arrival;
        END IF;
    END LOOP;
    RETURN NULL;
END;
$$;

-- Dasselbe mit eigenem Kalender (einzelne Aufrufe, Tests)
CREATE OR REPLACE FUNCTION part_search_qty_arrival_lxcars(p_tiers jsonb, p_qty numeric, p_delivery_days integer, p_order_until time, p_now timestamp DEFAULT LOCALTIMESTAMP)
RETURNS date LANGUAGE sql STABLE AS $$
    SELECT part_search_qty_arrival_cal_lxcars(p_tiers, p_qty, p_delivery_days, p_order_until, p_now,
                                              part_search_cal_build_lxcars(CAST(p_now AS date), CAST(p_now AS date) + 120));
$$;

-- Arbeitstage ab heute für die nächsten p_days Tage als JSON, aus einem fertigen Kalender
CREATE OR REPLACE FUNCTION part_search_cal_json_lxcars(p_cal date[], p_days integer DEFAULT 60) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object(
               'today', CURRENT_DATE,
               'workdays', COALESCE((SELECT jsonb_agg(u.d ORDER BY u.d)
                                       FROM unnest(p_cal) WITH ORDINALITY u(d, n)
                                      WHERE u.n > 2 AND u.d >= CURRENT_DATE AND u.d <= CURRENT_DATE + GREATEST(p_days, 1)), '[]'::jsonb));
$$;

-- Arbeitstage der nächsten Wochen (für „gebraucht bis“ in der Oberfläche)
CREATE OR REPLACE FUNCTION part_search_calendar_lxcars(p_days integer DEFAULT 60) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    SELECT part_search_cal_json_lxcars(part_search_cal_build_lxcars(CURRENT_DATE, CURRENT_DATE + GREATEST(p_days, 1)), p_days);
$$;

-- Gilt die Korbzeile als bestellt: ja, wenn ordered_at gesetzt ist und die Lieferantenbestellung
-- (order_oe_id) noch existiert; Zeilen ohne Bestellung (Shops) zählen mit ordered_at allein.
-- Diese eine Definition gilt für Ändern, Entfernen, Umstellen, Ersetzen und Bestellen.
CREATE OR REPLACE FUNCTION part_search_basket_is_ordered_lxcars(p_ordered_at timestamp, p_order_oe_id integer) RETURNS boolean
LANGUAGE sql STABLE AS $$
    SELECT p_ordered_at IS NOT NULL AND (p_order_oe_id IS NULL OR EXISTS (SELECT 1 FROM oe po WHERE po.id = p_order_oe_id));
$$;

-- Zeilen, deren Lieferantenbestellung von Hand gelöscht wurde (ordered_at gesetzt, Bestellung weg),
-- wieder freigeben: so, wie „Zurücknehmen“ es täte, samt Status der Teileanfrage an der Position.
-- Läuft am Anfang jeder Aktion am Korb. Rückgabe: Anzahl der freigegebenen Zeilen.
-- Sperrreihenfolge wie in allen Funktionen des Korbs: Korbzeilen (nach id), defaults, Anfragen, Belege.
CREATE OR REPLACE FUNCTION part_search_basket_cleanup_lxcars() RETURNS integer
LANGUAGE plpgsql AS $$
DECLARE
    v_ids integer[];
BEGIN
    SELECT array_agg(b.id ORDER BY b.id) INTO v_ids
      FROM part_search_basket_lxcars b
     WHERE b.ordered_at IS NOT NULL AND b.order_oe_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM oe po WHERE po.id = b.order_oe_id);
    IF v_ids IS NULL THEN
        RETURN 0;
    END IF;
    PERFORM 1 FROM part_search_basket_lxcars b WHERE b.id = ANY(v_ids) ORDER BY b.id FOR UPDATE;
    PERFORM 1 FROM defaults FOR UPDATE;
    PERFORM 1 FROM oe_parts_requests_lxcars r
     WHERE r.orderitem_id IN (SELECT b.orderitem_id FROM part_search_basket_lxcars b WHERE b.id = ANY(v_ids)) ORDER BY r.id FOR UPDATE;
    -- Wer an einer Sperre gewartet hat, kann die Zeilen inzwischen freigegeben haben: in neuer Anweisung noch einmal bestimmen
    SELECT array_agg(b.id ORDER BY b.id) INTO v_ids
      FROM part_search_basket_lxcars b
     WHERE b.id = ANY(v_ids) AND b.ordered_at IS NOT NULL AND b.order_oe_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM oe po WHERE po.id = b.order_oe_id);
    IF v_ids IS NULL THEN
        RETURN 0;
    END IF;
    UPDATE oe_parts_requests_lxcars r
       SET status = 'pending', ordered_by = NULL, vendor_id = NULL, ordered_at = NULL
      FROM part_search_basket_lxcars b
     WHERE b.id = ANY(v_ids) AND r.orderitem_id = b.orderitem_id AND r.status = 'ordered';
    UPDATE part_search_basket_lxcars b
       SET order_oe_id = NULL, ordered_at = NULL, ordered_by = NULL, arrival = NULL, mtime = now()
     WHERE b.id = ANY(v_ids);
    RETURN cardinality(v_ids);
END;
$$;

-- Bestellkorb: je Lieferant die offenen Zeilen mit Summe, Mindestbestellwert,
-- erwarteter Ankunft und den Ausweichmöglichkeiten; dazu die letzten Bestellungen.
-- Hängt die Zeile an einer Auftragsposition, gilt deren Menge. Die Lieferanten stehen nach
-- Gruppe (stage: 1 Lieferanten, 2 Shops) und Reihenfolge (priority), die Prioritäten zählen
-- nur innerhalb ihrer Gruppe.
--
-- Ausweichen (suggest) wird vorgeschlagen, wenn die Zeile ein Problem hat: sie käme zu spät,
-- die gewünschte Menge ist beim Lieferanten nicht gedeckt (short) oder der Korb liegt unter
-- dem Mindestbestellwert. Bewertet wird dasselbe Teil bei den anderen Lieferanten:
--   in_stock  die Menge ist durch die Staffeln gedeckt und ein Ankunftstag ist bekannt
--   on_time   ein Ankunftstag ist bekannt und er liegt nicht nach „gebraucht bis“
--   reaches   der Korb dort erreicht mit dieser Zeile den Mindestbestellwert
-- Rang: tauglich (in_stock und on_time) zuerst, dann reaches, dann die Gruppe, dann der
-- günstigste Preis, dann die Reihenfolge der Lieferanten, dann die Stelle in der Liste.
-- Vorgeschlagen wird nur eine taugliche Alternative, die dort den Mindestbestellwert erreicht.
--
-- Liegt der Korb eines Lieferanten unter dem Mindestbestellwert, sucht move_all ein gemeinsames
-- Ziel: die andere Quelle, bei der die meisten seiner Zeilen taugliche Alternativen haben und deren
-- Korb mit diesen Zeilen den Mindestbestellwert erreicht (dann Gruppe, kleinste Summe, Reihenfolge).
-- Für diese Zeilen ist suggest die Alternative dort, und reaches ist mit dem gemeinsamen Umzug gerechnet.
-- Zeigen zwei Körbe gegenseitig aufeinander, bleibt nur der Umzug in den Lieferanten, der in der Reihenfolge
-- vorn steht (Gruppe, Priorität, Quelle); der andere Korb hat dann kein move_all, und seine Zeilen schlagen
-- den Weg in den ersten Korb auch einzeln nicht vor (sonst würden die Zeilen nur getauscht).
-- Ketten (A zieht zu B, B zu C) löst die Aktion move_suggested auf: sie arbeitet Lieferant für Lieferant ab.
--   late    käme nach dem Tag an, an dem das Teil gebraucht wird
--   urgent  kommt nur rechtzeitig, wenn heute noch bestellt wird
--   short   die gewünschte Menge ist durch die Staffeln nicht gedeckt (stock: bekannte lieferbare Menge)
CREATE OR REPLACE FUNCTION part_search_basket_overview_lxcars(p_days integer DEFAULT 14) RETURNS jsonb
LANGUAGE sql STABLE AS $$
    WITH line AS (
        SELECT b.id, b.parts_id, b.number, b.brand, b.description, COALESCE(oi.qty, b.qty) AS qty, b.price, b.url, b.tiers, b.alternatives,
               b.oe_id, b.orderitem_id, b.needed_date, b.order_oe_id, b.arrival, b.ordered_at, b.itime,
               s.id AS src_id, COALESCE(s.vendor_id, b.vendor_id) AS src_vendor_id,
               -- bei einer Vorlage (offizielle Schnittstelle) ist die Adresse die der Schnittstelle, kein Portal
               COALESCE(v.name, s.name, b.supplier) AS src_name, CASE WHEN s.preset IS NULL THEN s.url END AS src_url,
               COALESCE(s.priority, 100000) AS src_priority, COALESCE(s.stage, 1) AS src_stage, s.min_order AS src_min_order,
               COALESCE(s.delivery_days, CASE WHEN s.stage = 1 THEN 0 END) AS src_delivery_days, s.order_until AS src_order_until,
               COALESCE('s' || s.id, 'v' || b.vendor_id, 'n' || lower(b.supplier)) AS grp,
               (b.ordered_at IS NOT NULL AND (b.order_oe_id IS NULL OR po.id IS NOT NULL)) AS ordered,
               po.ordnumber AS po_number, po.closed AS po_closed,
               so.ordnumber, so.customer, so.plate, e.name AS employee
          FROM part_search_basket_lxcars b
          LEFT JOIN part_search_sources_lxcars s ON s.id = COALESCE(b.source_id, (SELECT s2.id FROM part_search_sources_lxcars s2 WHERE s2.vendor_id = b.vendor_id))
          LEFT JOIN vendor v ON v.id = COALESCE(s.vendor_id, b.vendor_id)
          -- Belege je Zeile über den Schlüssel nachschlagen (OFFSET 0 verhindert, dass der Planer daraus einen Hash-Join über die
          -- ganzen Belegtabellen macht: bei kleinem Korb liest das sonst jedes Mal zehntausende Zeilen)
          LEFT JOIN LATERAL (SELECT i.qty FROM orderitems i WHERE i.id = b.orderitem_id OFFSET 0) oi ON TRUE
          LEFT JOIN LATERAL (SELECT p.id, p.ordnumber, p.closed FROM oe p WHERE p.id = b.order_oe_id OFFSET 0) po ON TRUE
          LEFT JOIN LATERAL (SELECT x.ordnumber, c.name AS customer, car.c_ln AS plate
                               FROM oe x
                               LEFT JOIN customer c ON c.id = x.customer_id
                               LEFT JOIN oe_ext ext ON ext.oe_id = x.id
                               LEFT JOIN cars_lxcars car ON car.c_id = ext.c_id
                              WHERE x.id = b.oe_id OFFSET 0) so ON TRUE
          LEFT JOIN employee e ON e.id = b.employee_id
    ), cal AS MATERIALIZED (
        -- Der Kalender wird einmal für die ganze Übersicht gelesen; jede Ankunft rechnet damit, ohne Tabelle
        SELECT k.c, CAST(part_search_cal_workday_lxcars(k.c, CURRENT_DATE + 1, 0) AS timestamp) AS next_day
          FROM (SELECT part_search_cal_build_lxcars(CURRENT_DATE, CURRENT_DATE + 420) AS c) k
    ), own_arr AS MATERIALIZED (
        -- Jede verschiedene Kombination aus Staffeln, Menge, Lieferzeit und Bestellschluss wird nur einmal gerechnet
        SELECT d.*,
               part_search_qty_arrival_cal_lxcars(d.tiers, d.qty, d.dd, d.ou, LOCALTIMESTAMP, cal.c) AS arrival_now,
               -- dieselbe Bestellung erst am nächsten Arbeitstag
               part_search_qty_arrival_cal_lxcars(d.tiers, d.qty, d.dd, d.ou, cal.next_day, cal.c) AS arrival_next
          FROM (SELECT DISTINCT l.tiers, l.qty, l.src_delivery_days AS dd, l.src_order_until AS ou FROM line l WHERE NOT l.ordered) d
         CROSS JOIN cal
    ), open_line AS (
        SELECT l.*, ROUND(l.qty * COALESCE(l.price, 0), 2) AS total, k.stock,
               COALESCE(k.stock < l.qty, FALSE) AS short, x.arrival_now, x.arrival_next
          FROM line l
         CROSS JOIN LATERAL (SELECT part_search_tiers_stock_lxcars(l.tiers) AS stock) k
          JOIN own_arr x ON x.tiers = l.tiers AND x.qty = l.qty
                        AND COALESCE(x.dd, -1) = COALESCE(l.src_delivery_days, -1) AND COALESCE(x.ou, TIME '24:00') = COALESCE(l.src_order_until, TIME '24:00')
         WHERE NOT l.ordered
    ), grp AS (
        SELECT o.grp, SUM(o.total) AS total, MAX(o.src_min_order) AS min_order,
               COALESCE(SUM(o.total) < MAX(o.src_min_order), FALSE) AS below
          FROM open_line o GROUP BY o.grp
    ), alt_in AS MATERIALIZED (
        -- dasselbe Teil bei einem anderen Lieferanten, bewertet nach heutigem Stand
        SELECT o.id AS line_id, CAST(a.n - 1 AS integer) AS idx, a.offer, s.id AS source_id, COALESCE(v.name, s.name, a.offer->>'supplier') AS supplier,
               CAST(a.offer->>'price' AS numeric) AS price, ROUND(o.qty * CAST(a.offer->>'price' AS numeric), 2) AS cost,
               COALESCE(s.stage, 1) AS stage, COALESCE(s.priority, 100000) AS priority, s.min_order, COALESCE(g.total, 0) AS basket_total,
               COALESCE(a.offer->'tiers', 'null'::jsonb) AS tiers, o.qty,
               COALESCE(s.delivery_days, CASE WHEN s.stage = 1 THEN 0 END) AS dd, s.order_until AS ou
          FROM open_line o
         CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(o.alternatives) = 'array' THEN o.alternatives ELSE '[]'::jsonb END) WITH ORDINALITY AS a(offer, n)
          JOIN part_search_sources_lxcars s ON s.active AND s.id = CASE WHEN a.offer->>'source_id' ~ '^\d{1,9}$' THEN CAST(a.offer->>'source_id' AS integer) END
          LEFT JOIN vendor v ON v.id = s.vendor_id
          LEFT JOIN grp g ON g.grp = 's' || s.id
         WHERE s.id IS DISTINCT FROM o.src_id AND a.offer->>'price' ~ '^\d{1,9}(\.\d+)?$'
    ), alt_arr AS MATERIALIZED (
        -- die Ankunft je verschiedener Kombination aus Staffeln, Menge, Lieferzeit und Bestellschluss nur einmal (und nie mehrfach je Zeile)
        SELECT d.*, part_search_qty_arrival_cal_lxcars(d.tiers, d.qty, d.dd, d.ou, LOCALTIMESTAMP, cal.c) AS arrival
          FROM (SELECT DISTINCT i.tiers, i.qty, i.dd, i.ou FROM alt_in i) d
         CROSS JOIN cal
    ), alt AS (
        SELECT i.line_id, i.idx, i.offer, i.source_id, i.supplier, i.price, i.cost, i.stage, i.priority, i.min_order, i.basket_total, x.arrival
          FROM alt_in i
          JOIN alt_arr x ON x.tiers = i.tiers AND x.qty = i.qty
                        AND COALESCE(x.dd, -1) = COALESCE(i.dd, -1) AND COALESCE(x.ou, TIME '24:00') = COALESCE(i.ou, TIME '24:00')
    ), rated AS (
        SELECT a.*, (a.arrival IS NOT NULL) AS in_stock,
               (a.arrival IS NOT NULL AND (o.needed_date IS NULL OR a.arrival <= o.needed_date)) AS on_time,
               (a.min_order IS NULL OR a.basket_total + a.cost >= a.min_order) AS reaches
          FROM alt a JOIN open_line o ON o.id = a.line_id
    ), ranked AS (
        SELECT r.*, (r.in_stock AND r.on_time) AS fit,
               ROW_NUMBER() OVER (PARTITION BY r.line_id ORDER BY NOT (r.in_stock AND r.on_time), NOT r.reaches, r.stage, r.price, r.priority, r.idx) AS rank
          FROM rated r
    ), alt_best AS (
        -- je Zeile und Quelle die beste Alternative
        SELECT DISTINCT ON (r.line_id, r.source_id) r.* FROM ranked r ORDER BY r.line_id, r.source_id, r.rank
    ), cand AS (
        -- Ziel für den ganzen Korb: je Quelle die Zeilen, die dort eine taugliche Alternative haben
        SELECT o.grp AS from_grp, ab.source_id AS to_source, MIN(ab.supplier) AS to_name, COUNT(*) AS cnt, SUM(ab.cost) AS moving,
               MIN(ab.stage) AS stage, MIN(ab.priority) AS priority, MIN(ab.min_order) AS min_order, MIN(ab.basket_total) AS basket_total,
               (SELECT COUNT(*) FROM open_line x WHERE x.grp = o.grp) AS of_cnt
          FROM alt_best ab
          JOIN open_line o ON o.id = ab.line_id
          JOIN grp g ON g.grp = o.grp
         WHERE g.below AND ab.fit
         GROUP BY o.grp, ab.source_id
    ), move_pick0 AS (
        SELECT DISTINCT ON (c.from_grp) c.*
          FROM cand c
         WHERE c.min_order IS NULL OR c.basket_total + c.moving >= c.min_order
         ORDER BY c.from_grp, c.cnt DESC, c.stage, c.moving, c.priority, c.to_source
    ), move_cycle AS (
        -- Zwei Körbe, die gegenseitig aufeinander zeigen, würden nur die Zeilen tauschen: es bleibt der Umzug
        -- IN den Lieferanten, der in der Reihenfolge (Gruppe, Priorität, Quelle) vorn steht. Der andere Korb
        -- verliert sein gemeinsames Ziel; (from_grp, to_source) ist der Weg, den seine Zeilen nicht gehen sollen.
        SELECT m.from_grp, m.to_source
          FROM move_pick0 m
          JOIN move_pick0 r ON r.from_grp = 's' || m.to_source AND 's' || r.to_source = m.from_grp
         WHERE (m.stage, m.priority, m.to_source) > (r.stage, r.priority, r.to_source)
    ), move_pick AS (
        SELECT m.* FROM move_pick0 m WHERE NOT EXISTS (SELECT 1 FROM move_cycle y WHERE y.from_grp = m.from_grp)
    ), move_line AS (
        SELECT ab.line_id, ab.idx, ab.source_id
          FROM alt_best ab
          JOIN open_line o ON o.id = ab.line_id
          JOIN move_pick mp ON mp.from_grp = o.grp AND mp.to_source = ab.source_id
         WHERE ab.fit
    ), state AS (
        SELECT o.id,
               (o.needed_date IS NOT NULL AND o.arrival_now IS NOT NULL AND o.arrival_now > o.needed_date) AS late,
               (o.needed_date IS NOT NULL AND o.arrival_now IS NOT NULL AND o.arrival_now <= o.needed_date
                    AND (o.arrival_next IS NULL OR o.arrival_next > o.needed_date)) AS urgent
          FROM open_line o
    ), row_json AS (
        SELECT o.grp, o.id, o.itime, st.late, st.urgent, o.short,
               jsonb_build_object(
                   'id', o.id, 'parts_id', o.parts_id, 'number', o.number, 'brand', o.brand, 'description', o.description,
                   'qty', o.qty, 'price', o.price, 'total', o.total, 'url', o.url,
                   'oe_id', o.oe_id, 'orderitem_id', o.orderitem_id, 'ordnumber', o.ordnumber, 'customer', o.customer, 'plate', o.plate,
                   'needed_date', o.needed_date, 'arrival', o.arrival_now, 'late', st.late, 'urgent', st.urgent,
                   'short', o.short, 'stock', o.stock, 'employee', o.employee,
                   -- gemeinsamer Umzug des Korbs, sonst die beste taugliche Alternative, wenn die Zeile ein Problem hat
                   'suggest', COALESCE(
                                (SELECT ml.idx FROM move_line ml WHERE ml.line_id = o.id),
                                (SELECT r.idx FROM ranked r
                                  WHERE r.line_id = o.id AND r.rank = 1 AND r.fit AND r.reaches AND (st.late OR o.short OR g.below)
                                    AND NOT EXISTS (SELECT 1 FROM move_cycle y WHERE y.from_grp = o.grp AND y.to_source = r.source_id))),
                   'alternatives', COALESCE((
                        SELECT jsonb_agg(jsonb_build_object(
                                   'index', r.idx, 'source_id', r.source_id, 'supplier', r.supplier, 'number', r.offer->>'number', 'brand', r.offer->>'brand',
                                   'price', r.price, 'arrival', r.arrival, 'in_stock', r.in_stock, 'on_time', r.on_time,
                                   'reaches', r.reaches OR EXISTS (SELECT 1 FROM move_line ml WHERE ml.line_id = r.line_id AND ml.source_id = r.source_id),
                                   'stage', r.stage, 'min_order', r.min_order, 'basket_total', r.basket_total) ORDER BY r.rank)
                          FROM ranked r WHERE r.line_id = o.id), '[]'::jsonb)) AS data
          FROM open_line o
          JOIN state st ON st.id = o.id
          JOIN grp g ON g.grp = o.grp
    ), supplier_json AS (
        SELECT jsonb_agg(x.data ORDER BY x.src_stage, x.src_priority, x.src_name, x.grp) AS list
          FROM (
              SELECT o.grp, MIN(o.src_stage) AS src_stage, MIN(o.src_priority) AS src_priority, MIN(o.src_name) AS src_name,
                     jsonb_build_object(
                         'key', o.grp, 'name', MIN(o.src_name), 'source_id', MIN(o.src_id), 'vendor_id', MIN(o.src_vendor_id), 'url', MIN(o.src_url),
                         'stage', MIN(o.src_stage), 'total', g.total, 'min_order', g.min_order,
                         'missing', CASE WHEN g.below THEN g.min_order - g.total ELSE 0 END,
                         'late', COUNT(*) FILTER (WHERE r.late), 'urgent', COUNT(*) FILTER (WHERE r.urgent), 'short', COUNT(*) FILTER (WHERE r.short),
                         'move_all', (SELECT jsonb_build_object('source_id', mp.to_source, 'supplier', mp.to_name, 'count', mp.cnt, 'of', mp.of_cnt,
                                                                'total', mp.moving, 'basket_total', mp.basket_total + mp.moving, 'min_order', mp.min_order)
                                        FROM move_pick mp WHERE mp.from_grp = o.grp),
                         'lines', jsonb_agg(r.data ORDER BY r.itime, r.id)) AS data
                FROM open_line o
                JOIN row_json r ON r.id = o.id
                JOIN grp g ON g.grp = o.grp
               GROUP BY o.grp, g.total, g.min_order, g.below) x
    ), ordered_json AS (
        SELECT jsonb_agg(x.data ORDER BY x.ordered_at DESC) AS list
          FROM (
              SELECT MAX(l.ordered_at) AS ordered_at,
                     jsonb_build_object(
                         'key', COALESCE('o' || l.order_oe_id, 'l' || MIN(l.id)), 'line_id', MIN(l.id), 'order_oe_id', l.order_oe_id, 'ordnumber', MIN(l.po_number),
                         'name', MIN(l.src_name), 'url', MIN(l.src_url), 'ordered_at', to_char(MAX(l.ordered_at), 'YYYY-MM-DD"T"HH24:MI:SS'),
                         'arrival', MAX(l.arrival), 'total', SUM(ROUND(l.qty * COALESCE(l.price, 0), 2)),
                         'closed', COALESCE(bool_or(l.po_closed), FALSE),
                         'lines', jsonb_agg(jsonb_build_object(
                                      'id', l.id, 'number', l.number, 'brand', l.brand, 'description', l.description, 'qty', l.qty, 'price', l.price,
                                      'url', l.url, 'oe_id', l.oe_id, 'ordnumber', l.ordnumber, 'customer', l.customer, 'plate', l.plate,
                                      'needed_date', l.needed_date, 'arrival', l.arrival) ORDER BY l.id)) AS data
                FROM line l
               WHERE l.ordered AND l.ordered_at > now() - make_interval(days => GREATEST(p_days, 1))
               GROUP BY l.order_oe_id, CASE WHEN l.order_oe_id IS NULL THEN l.id END) x
    )
    SELECT jsonb_build_object(
               'calendar', (SELECT part_search_cal_json_lxcars(cal.c) FROM cal),
               'count', (SELECT COUNT(*) FROM open_line),
               'suppliers', COALESCE((SELECT list FROM supplier_json), '[]'::jsonb),
               'ordered', COALESCE((SELECT list FROM ordered_json), '[]'::jsonb));
$$;

-- Adresse eines Angebots: nur http:// oder https:// mit mindestens einem Zeichen Host, ohne Leer- und Steuerzeichen,
-- höchstens 1000 Zeichen. Alles andere ergibt NULL (nicht gespeichert); eine zu lange Adresse wird nicht gekürzt,
-- denn eine abgeschnittene Adresse führt woanders hin.
CREATE OR REPLACE FUNCTION part_search_basket_url_lxcars(p_url text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN length(p_url) <= 1000
                 AND p_url ~* '^https?://[^[:space:][:cntrl:]\u00a0\u2028\u2029/?#][^[:space:][:cntrl:]\u00a0\u2028\u2029]*$'
                THEN p_url END;
$$;

-- Leerraum außen abschneiden (Leerzeichen, Tabulator, Zeilenwechsel, geschütztes und andere Leerzeichen): Mengen und Preise
-- mit Leerraum am Rand gelten, in der Mitte bleibt er ungültig.
CREATE OR REPLACE FUNCTION part_search_basket_trim_lxcars(p_text text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
    SELECT regexp_replace(p_text, '^[\s\u00a0\u1680\u2000-\u200b\u2028\u2029\u202f\u205f\u3000\ufeff]+|[\s\u00a0\u1680\u2000-\u200b\u2028\u2029\u202f\u205f\u3000\ufeff]+$', '', 'g');
$$;

-- Zahl aus einer Angabe lesen (Menge, Preis): NULL, wenn es keine Zahl ist; das Komma gilt als Dezimalzeichen.
-- Über der Grenze p_max (nach dem Runden auf die fünf Stellen der Spalte) eine lesbare Meldung statt eines rohen
-- Zahlenfehlers der Datenbank später (Summen der Bestellung, Anzeige); das gilt auch für überlange Exponenten.
-- p_what und p_limit stehen in der Meldung („Die Menge“ und „99999“).
CREATE OR REPLACE FUNCTION part_search_basket_number_lxcars(p_text text, p_max numeric, p_what text, p_limit text) RETURNS numeric
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    v_text text := replace(part_search_basket_trim_lxcars(p_text), ',', '.');
    v_mant numeric;
    v_exp  numeric;
    v_num  numeric;
BEGIN
    IF v_text IS NULL OR v_text !~ '^\d+(\.\d+)?([eE][+-]?\d+)?$' THEN
        RETURN NULL;
    END IF;
    v_exp := CAST(COALESCE(substring(v_text FROM '[eE]([+-]?\d+)$'), '0') AS numeric);
    v_mant := CAST(regexp_replace(v_text, '[eE].*$', '') AS numeric);
    IF v_mant = 0 THEN
        RETURN 0;
    END IF;
    -- Größenordnung vor dem Umwandeln abschätzen: sehr große Exponenten würden die Datenbank selbst überfordern
    IF v_exp + floor(log(v_mant)) > 1000 THEN
        RAISE EXCEPTION '% ist zu groß: höchstens % sind möglich.', p_what, p_limit;
    ELSIF v_exp + floor(log(v_mant)) < -1000 THEN
        RETURN 0;
    END IF;
    v_num := CAST(v_text AS numeric);
    IF ROUND(v_num, 5) > p_max THEN
        RAISE EXCEPTION '% ist zu groß: höchstens % sind möglich.', p_what, p_limit;
    END IF;
    RETURN v_num;
END;
$$;

-- Teil in den Bestellkorb legen. Gibt es für die Auftragsposition schon eine
-- offene Zeile, wird sie ersetzt (dasselbe Teil noch einmal übernommen).
-- p_line: source_id, supplier, parts_id, number, brand, description, qty, price,
--         url, tiers, alternatives, oe_id, orderitem_id, needed_date
CREATE OR REPLACE FUNCTION part_search_basket_add_lxcars(p_line jsonb, p_employee_id integer) RETURNS integer
LANGUAGE plpgsql AS $$
DECLARE
    v_int    text := '^\d{1,9}$';
    v_source part_search_sources_lxcars%ROWTYPE;
    v_item   integer := CASE WHEN p_line->>'orderitem_id' ~ v_int THEN CAST(p_line->>'orderitem_id' AS integer) END;
    v_oe     integer := CASE WHEN p_line->>'oe_id' ~ v_int THEN CAST(p_line->>'oe_id' AS integer) END;
    v_id     integer;
    v_qty    numeric;
    v_price  numeric;
BEGIN
    IF COALESCE(btrim(p_line->>'number'), '') = '' THEN
        RAISE EXCEPTION 'Ohne Teilenummer lässt sich nichts bestellen.';
    END IF;
    -- Grenzen: Menge höchstens 99999, Preis höchstens 9999999,99 (sonst läuft die Summe der Bestellung über)
    v_qty := part_search_basket_number_lxcars(p_line->>'qty', 99999, 'Die Menge', '99999');
    v_price := part_search_basket_number_lxcars(p_line->>'price', 9999999.99, 'Der Preis', '9.999.999,99');
    -- Die Spalte hat fünf Nachkommastellen: erst gerundet prüfen, sonst würde aus 1.0e-7 die Menge 0 (Bestellen scheitert später)
    IF v_qty IS NULL AND COALESCE(part_search_basket_trim_lxcars(p_line->>'qty'), '') <> '' THEN
        RAISE EXCEPTION 'Die Menge ist ungültig.';
    END IF;
    v_qty := ROUND(v_qty, 5);
    IF p_line->>'source_id' ~ v_int THEN
        SELECT * INTO v_source FROM part_search_sources_lxcars WHERE id = CAST(p_line->>'source_id' AS integer);
    END IF;
    -- Die Position muss zum Auftrag gehören; sonst zählt nur der Auftrag
    IF v_item IS NOT NULL AND NOT EXISTS (SELECT 1 FROM orderitems i WHERE i.id = v_item AND (v_oe IS NULL OR i.trans_id = v_oe)) THEN
        v_item := NULL;
    END IF;
    IF v_item IS NOT NULL THEN
        SELECT i.trans_id INTO v_oe FROM orderitems i WHERE i.id = v_item;
        -- Eine Sperre je Auftragsposition bis zum Ende der Transaktion: ein Doppelklick (zwei gleichzeitige Aufrufe) sähe
        -- sonst jeweils die noch nicht festgeschriebene Zeile des anderen nicht und ließe zwei offene Zeilen zurück.
        -- Der Aufruf, der wartet, löscht danach (neue Anweisung, neuer Stand) die Zeile des ersten.
        PERFORM pg_advisory_xact_lock(hashtext('part_search_basket_lxcars'), v_item);
        -- Erst die Zeilen der Position sperren (nach id), dann in neuer Anweisung nur die löschen, die wirklich noch offen sind:
        -- wer an der Sperre gewartet hat, sieht so eine inzwischen festgeschriebene Bestellung; die bestellte Zeile bleibt.
        PERFORM 1 FROM part_search_basket_lxcars b WHERE b.orderitem_id = v_item ORDER BY b.id FOR UPDATE;
        DELETE FROM part_search_basket_lxcars b WHERE b.orderitem_id = v_item AND NOT part_search_basket_is_ordered_lxcars(b.ordered_at, b.order_oe_id);
    END IF;
    IF v_oe IS NOT NULL AND NOT EXISTS (SELECT 1 FROM oe WHERE id = v_oe) THEN
        v_oe := NULL;
    END IF;

    INSERT INTO part_search_basket_lxcars
        (source_id, vendor_id, supplier, parts_id, number, brand, description, qty, price, url, tiers, alternatives,
         oe_id, orderitem_id, needed_date, employee_id)
    VALUES (
        v_source.id, v_source.vendor_id,
        left(COALESCE(NULLIF(btrim(p_line->>'supplier'), ''), (SELECT name FROM vendor WHERE id = v_source.vendor_id), v_source.name, '?'), 120),
        (SELECT p.id FROM parts p WHERE p.id = CASE WHEN p_line->>'parts_id' ~ v_int THEN CAST(p_line->>'parts_id' AS integer) END),
        left(btrim(p_line->>'number'), 80), NULLIF(left(btrim(COALESCE(p_line->>'brand', '')), 80), ''),
        NULLIF(left(btrim(COALESCE(p_line->>'description', '')), 300), ''),
        CASE WHEN v_qty > 0 THEN v_qty ELSE 1 END,
        v_price,
        part_search_basket_url_lxcars(p_line->>'url'),
        CASE WHEN jsonb_typeof(p_line->'tiers') = 'array' THEN p_line->'tiers' ELSE '[]'::jsonb END,
        -- Adressen der Ausweichmöglichkeiten gelten wie die der Zeile selbst (sonst fällt die Adresse weg)
        CASE WHEN jsonb_typeof(p_line->'alternatives') = 'array'
             THEN (SELECT COALESCE(jsonb_agg(CASE WHEN jsonb_typeof(a.alt) = 'object' AND part_search_basket_url_lxcars(a.alt->>'url') IS NULL THEN a.alt - 'url' ELSE a.alt END ORDER BY a.n), '[]'::jsonb)
                     FROM jsonb_array_elements(p_line->'alternatives') WITH ORDINALITY AS a(alt, n))
             ELSE '[]'::jsonb END,
        v_oe, v_item,
        part_search_valid_date_lxcars(p_line->>'needed_date'),
        p_employee_id)
    RETURNING id INTO v_id;
    RETURN v_id;
END;
$$;

-- Zeile auf dasselbe Teil bei einem anderen Lieferanten umstellen (Ausweichen).
-- Das bisherige Angebot rückt an die Stelle der gewählten Alternative.
CREATE OR REPLACE FUNCTION part_search_basket_move_lxcars(p_id integer, p_index integer) RETURNS integer
LANGUAGE plpgsql AS $$
DECLARE
    v_line   part_search_basket_lxcars%ROWTYPE;
    v_offer  jsonb;
    v_source part_search_sources_lxcars%ROWTYPE;
    v_old    jsonb;
BEGIN
    SELECT * INTO v_line FROM part_search_basket_lxcars WHERE id = p_id FOR UPDATE;
    -- Ob die Zeile bestellt ist, erst in einer neuen Anweisung prüfen: wer an der Sperre gewartet hat, sieht in derselben
    -- Anweisung die inzwischen festgeschriebene Bestellung (oe) noch nicht und hielte die Zeile für offen.
    IF NOT FOUND OR part_search_basket_is_ordered_lxcars(v_line.ordered_at, v_line.order_oe_id) THEN
        RAISE EXCEPTION 'Die Zeile liegt nicht mehr offen im Bestellkorb.';
    END IF;
    v_offer := v_line.alternatives->p_index;
    IF v_offer IS NULL OR p_index < 0 OR NOT (v_offer->>'source_id' ~ '^\d{1,9}$') THEN
        RAISE EXCEPTION 'Diese Ausweichmöglichkeit gibt es nicht mehr.';
    END IF;
    SELECT * INTO v_source FROM part_search_sources_lxcars WHERE id = CAST(v_offer->>'source_id' AS integer) AND active;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Der Lieferant der Ausweichmöglichkeit ist nicht mehr eingerichtet.';
    END IF;
    v_old := jsonb_build_object('source_id', v_line.source_id, 'supplier', v_line.supplier, 'number', v_line.number, 'brand', v_line.brand,
                                'price', v_line.price, 'url', v_line.url, 'tiers', v_line.tiers);
    UPDATE part_search_basket_lxcars SET
           source_id = v_source.id, vendor_id = v_source.vendor_id,
           supplier = left(COALESCE((SELECT name FROM vendor WHERE id = v_source.vendor_id), v_source.name, v_offer->>'supplier', '?'), 120),
           number = left(COALESCE(NULLIF(btrim(v_offer->>'number'), ''), v_line.number), 80),
           brand = COALESCE(NULLIF(left(btrim(COALESCE(v_offer->>'brand', '')), 80), ''), v_line.brand),
           price = CASE WHEN v_offer->>'price' ~ '^\d{1,9}(\.\d+)?$' THEN CAST(v_offer->>'price' AS numeric) ELSE v_line.price END,
           url = part_search_basket_url_lxcars(v_offer->>'url'),
           tiers = CASE WHEN jsonb_typeof(v_offer->'tiers') = 'array' THEN v_offer->'tiers' ELSE '[]'::jsonb END,
           alternatives = CASE WHEN v_line.source_id IS NULL THEN v_line.alternatives - p_index
                               ELSE jsonb_set(v_line.alternatives, ARRAY[CAST(p_index AS text)], v_old) END,
           mtime = now()
     WHERE id = p_id;
    RETURN p_id;
END;
$$;

-- Offene Zeilen eines Lieferanten bestellen: legt die Lieferantenbestellung an
-- (Nummer aus defaults.ponumber, Preise netto), verknüpft sie mit den Aufträgen
-- der Zeilen und vermerkt an deren Positionen „bestellt“ (oe_parts_requests_lxcars).
-- Quellen ohne Lieferanten (Shops) werden nur als bestellt vermerkt.
-- Rückgabe: type, id, ordnumber, lines, reqdate — id leer, wenn es keine Bestellung gibt.
CREATE OR REPLACE FUNCTION part_search_basket_order_lxcars(p_ids integer[], p_employee_id integer) RETURNS jsonb
LANGUAGE plpgsql AS $$
DECLARE
    v_ids      integer[];
    v_vendor   vendor%ROWTYPE;
    v_vendors  integer;
    v_missing  text;
    v_po       integer;
    v_number   text;
    v_reqdate  date;
BEGIN
    -- Erst alle angefragten Zeilen sperren, ohne weiteren Filter und nach id geordnet (kein Deadlock).
    -- Wer gleichzeitig dasselbe bestellt, wartet hier; erst danach, in einer neuen Anweisung mit frischem
    -- Stand, zeigt sich, was noch offen liegt und ob die erste Bestellung schon steht.
    PERFORM 1 FROM part_search_basket_lxcars b WHERE b.id = ANY(p_ids) ORDER BY b.id FOR UPDATE;
    SELECT array_agg(b.id ORDER BY b.itime, b.id) INTO v_ids
      FROM part_search_basket_lxcars b
     WHERE b.id = ANY(p_ids) AND NOT part_search_basket_is_ordered_lxcars(b.ordered_at, b.order_oe_id);
    IF v_ids IS NULL THEN
        RAISE EXCEPTION 'Im Bestellkorb liegt dazu nichts mehr offen.';
    END IF;

    -- Eine Position ohne Menge lässt sich nicht bestellen (die Auftragsposition kann inzwischen auf 0 stehen)
    SELECT string_agg(b.number, ', ') INTO v_missing
      FROM part_search_basket_lxcars b LEFT JOIN orderitems oi ON oi.id = b.orderitem_id
     WHERE b.id = ANY(v_ids) AND COALESCE(oi.qty, b.qty) <= 0;
    IF v_missing IS NOT NULL THEN
        RAISE EXCEPTION 'Bei % ist die Menge 0 – bitte die Position im Auftrag prüfen oder die Zeile entfernen.', v_missing;
    END IF;

    -- Die Menge kommt aus der Auftragsposition: dieselbe Grenze wie beim Hineinlegen; die Summe muss in die Felder des Belegs passen
    SELECT string_agg(b.number, ', ') INTO v_missing
      FROM part_search_basket_lxcars b LEFT JOIN orderitems oi ON oi.id = b.orderitem_id
     WHERE b.id = ANY(v_ids) AND COALESCE(oi.qty, b.qty) > 99999;
    IF v_missing IS NOT NULL THEN
        RAISE EXCEPTION 'Bei % ist die Menge zu groß: höchstens 99999 sind möglich. Bitte die Position im Auftrag prüfen.', v_missing;
    END IF;
    IF (SELECT SUM(ROUND(COALESCE(oi.qty, b.qty) * COALESCE(b.price, 0), 2))
          FROM part_search_basket_lxcars b LEFT JOIN orderitems oi ON oi.id = b.orderitem_id WHERE b.id = ANY(v_ids)) > 1000000000 THEN
        RAISE EXCEPTION 'Die Summe dieser Bestellung ist zu groß: höchstens 1.000.000.000 EUR sind möglich.';
    END IF;

    -- Stand von jetzt festhalten: Lieferant der Quelle, Menge der Auftragsposition, erwartete Ankunft
    UPDATE part_search_basket_lxcars b
       SET vendor_id = COALESCE(s.vendor_id, b.vendor_id),
           qty = COALESCE((SELECT oi.qty FROM orderitems oi WHERE oi.id = b.orderitem_id), b.qty),
           arrival = part_search_qty_arrival_lxcars(b.tiers, COALESCE((SELECT oi.qty FROM orderitems oi WHERE oi.id = b.orderitem_id), b.qty),
                                                    COALESCE(s.delivery_days, CASE WHEN s.stage = 1 THEN 0 END), s.order_until)
      FROM part_search_basket_lxcars b2
      LEFT JOIN part_search_sources_lxcars s ON s.id = COALESCE(b2.source_id, (SELECT s2.id FROM part_search_sources_lxcars s2 WHERE s2.vendor_id = b2.vendor_id))
     WHERE b2.id = b.id AND b.id = ANY(v_ids);

    SELECT COUNT(DISTINCT COALESCE(b.vendor_id, 0)), MAX(b.arrival) INTO v_vendors, v_reqdate
      FROM part_search_basket_lxcars b WHERE b.id = ANY(v_ids);
    IF v_vendors > 1 THEN
        RAISE EXCEPTION 'Eine Bestellung geht an genau einen Lieferanten.';
    END IF;

    SELECT v.* INTO v_vendor FROM vendor v WHERE v.id = (SELECT b.vendor_id FROM part_search_basket_lxcars b WHERE b.id = v_ids[1]);
    -- Weitere Sperren in der Reihenfolge der übrigen Funktionen des Korbs: nach den Korbzeilen defaults, dann die Anfragen
    IF v_vendor.id IS NOT NULL THEN
        PERFORM 1 FROM defaults FOR UPDATE;
    END IF;
    PERFORM 1 FROM oe_parts_requests_lxcars r
     WHERE r.orderitem_id IN (SELECT b.orderitem_id FROM part_search_basket_lxcars b WHERE b.id = ANY(v_ids)) ORDER BY r.id FOR UPDATE;
    IF v_vendor.id IS NOT NULL THEN
        IF COALESCE(v_vendor.obsolete, FALSE) THEN
            RAISE EXCEPTION 'Der Lieferant % ist als ungültig markiert.', v_vendor.name;
        END IF;
        SELECT string_agg(b.number, ', ') INTO v_missing
          FROM part_search_basket_lxcars b WHERE b.id = ANY(v_ids) AND NOT EXISTS (SELECT 1 FROM parts p WHERE p.id = b.parts_id);
        IF v_missing IS NOT NULL THEN
            RAISE EXCEPTION 'Zu % gibt es keinen Artikel mehr. Bitte die Zeile aus dem Bestellkorb nehmen.', v_missing;
        END IF;

        UPDATE defaults SET ponumber = COALESCE(CAST(ponumber AS integer), 0) + 1 RETURNING ponumber INTO v_number;
        INSERT INTO oe (ordnumber, transdate, reqdate, vendor_id, employee_id, taxzone_id, currency_id, payment_id, delivery_term_id, language_id,
                        taxincluded, record_type)
        VALUES (v_number, CURRENT_DATE, v_reqdate, v_vendor.id, p_employee_id, v_vendor.taxzone_id,
                COALESCE((SELECT id FROM currencies WHERE name = 'EUR'), (SELECT currency_id FROM defaults LIMIT 1)),
                v_vendor.payment_id, v_vendor.delivery_term_id, v_vendor.language_id, FALSE, 'purchase_order')
        RETURNING id INTO v_po;

        INSERT INTO orderitems (trans_id, parts_id, position, description, longdescription, qty, sellprice, discount, unit, reqdate)
        SELECT v_po, p.id, CAST(ROW_NUMBER() OVER (ORDER BY b.itime, b.id) AS integer), COALESCE(NULLIF(b.description, ''), p.description),
               COALESCE(p.notes, ''), b.qty, COALESCE(b.price, 0), 0, p.unit, b.arrival
          FROM part_search_basket_lxcars b JOIN parts p ON p.id = b.parts_id
         WHERE b.id = ANY(v_ids)
         ORDER BY b.itime, b.id;

        -- Summen wie recalcFakturaTotals (backend/api/faktura/faktura.php)
        UPDATE oe SET netamount = x.net, amount = x.net + x.tax
          FROM (SELECT COALESCE(SUM(g.net), 0) AS net, COALESCE(SUM(ROUND(g.net * g.rate, 2)), 0) AS tax
                  FROM (SELECT COALESCE(bz.rate, 0) AS rate, SUM(ROUND(CAST(i.qty * i.sellprice AS numeric), 2)) AS net
                          FROM orderitems i
                          JOIN parts p ON p.id = i.parts_id
                          LEFT JOIN LATERAL (
                              SELECT tx.rate
                                FROM taxzone_charts tc
                                JOIN chart c2 ON c2.id = tc.income_accno_id
                                LEFT JOIN taxkeys tk ON tk.chart_id = c2.id AND tk.startdate <= CURRENT_DATE
                                LEFT JOIN tax tx ON tx.id = tk.tax_id
                               WHERE tc.buchungsgruppen_id = p.buchungsgruppen_id AND tc.taxzone_id = v_vendor.taxzone_id
                               ORDER BY tk.startdate DESC NULLS LAST
                               LIMIT 1) bz ON TRUE
                         WHERE i.trans_id = v_po
                         GROUP BY COALESCE(bz.rate, 0)) g) x
         WHERE oe.id = v_po;

        -- Belegkette: Auftrag → Lieferantenbestellung
        INSERT INTO record_links (from_table, from_id, to_table, to_id)
        SELECT DISTINCT 'oe', b.oe_id, 'oe', v_po FROM part_search_basket_lxcars b WHERE b.id = ANY(v_ids) AND b.oe_id IS NOT NULL;

        -- Lieferanten-Artikelnummer und Einkaufspreis am Artikel nachtragen (auch nach dem Ausweichen)
        UPDATE makemodel m SET lastcost = b.price, lastupdate = CURRENT_DATE, model = b.number, mtime = now()
          FROM part_search_basket_lxcars b
         WHERE b.id = ANY(v_ids) AND m.parts_id = b.parts_id AND m.make = v_vendor.id AND b.price > 0;
        INSERT INTO makemodel (parts_id, make, model, lastcost, lastupdate, sortorder)
        SELECT DISTINCT ON (b.parts_id) b.parts_id, v_vendor.id, b.number, COALESCE(b.price, 0), CURRENT_DATE,
               COALESCE((SELECT MAX(m.sortorder) FROM makemodel m WHERE m.parts_id = b.parts_id), 0) + 1
          FROM part_search_basket_lxcars b
         WHERE b.id = ANY(v_ids) AND NOT EXISTS (SELECT 1 FROM makemodel m WHERE m.parts_id = b.parts_id AND m.make = v_vendor.id)
         ORDER BY b.parts_id, b.id;
    END IF;

    UPDATE part_search_basket_lxcars b
       SET order_oe_id = v_po, ordered_at = now(), ordered_by = p_employee_id, mtime = now()
     WHERE b.id = ANY(v_ids);

    -- An der Auftragsposition steht das Teil jetzt als bestellt (wie „Teile anfordern“)
    UPDATE oe_parts_requests_lxcars r
       SET status = 'ordered', ordered_by = p_employee_id, vendor_id = v_vendor.id, ordered_at = now()
      FROM part_search_basket_lxcars b
     WHERE b.id = ANY(v_ids) AND r.orderitem_id = b.orderitem_id AND r.status IN ('pending', 'ordered');
    INSERT INTO oe_parts_requests_lxcars (oe_id, orderitem_id, parts_id, partnumber, description, qty, unit, status, requested_by, ordered_by, vendor_id, ordered_at)
    SELECT b.oe_id, b.orderitem_id, b.parts_id, b.number, COALESCE(NULLIF(b.description, ''), b.number), b.qty,
           COALESCE((SELECT p.unit FROM parts p WHERE p.id = b.parts_id), (SELECT u.name FROM units u ORDER BY u.sortkey LIMIT 1)),
           'ordered', p_employee_id, p_employee_id, v_vendor.id, now()
      FROM part_search_basket_lxcars b
     WHERE b.id = ANY(v_ids) AND b.orderitem_id IS NOT NULL AND b.oe_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM oe_parts_requests_lxcars r WHERE r.orderitem_id = b.orderitem_id);

    RETURN jsonb_build_object('type', 'purchase_order', 'id', v_po, 'ordnumber', v_number, 'lines', cardinality(v_ids), 'reqdate', v_reqdate);
END;
$$;

-- Bestellung zurücknehmen: die Zeilen liegen wieder offen im Korb, die Positionen
-- gelten wieder als „zu bestellen“. Die Lieferantenbestellung wird gelöscht, solange sie
-- offen ist, keine Folgebelege hat und unverändert ist (nicht gedruckt, Positionen wie die
-- Korbzeilen in Artikel, Menge, Preis und Rabatt, keine Notizen; geänderte Beschreibungen und
-- Termine werden nicht geprüft); sonst Abbruch mit Hinweis, sie im Beleg zu ändern oder zu
-- löschen. War es die letzte Nummer, geht der Nummernkreis um eins zurück (wie deleteFaktura).
-- Liegt für dieselbe Auftragsposition schon eine andere offene Zeile im Korb, entfällt die zurückgenommene Zeile (die neuere Wahl gilt):
-- so liegt eine Position nie doppelt offen. Ergebnis: lines (alle zurückgenommenen Zeilen), ordnumber, deleted, dropped (davon entfernt).
-- p_id: eine beliebige Zeile der Bestellung
CREATE OR REPLACE FUNCTION part_search_basket_revert_lxcars(p_id integer) RETURNS jsonb
LANGUAGE plpgsql AS $$
DECLARE
    v_line    part_search_basket_lxcars%ROWTYPE;
    v_peek    part_search_basket_lxcars%ROWTYPE;
    v_po      oe%ROWTYPE;
    v_lines   integer;
    v_diff    integer;
    v_deleted boolean := FALSE;
    v_dropped integer := 0;
    v_locked  integer[] := '{}';
    v_set     integer[];
    v_rev     integer[];
    v_try     integer;
    v_stable  boolean := FALSE;
BEGIN
    -- Sperrreihenfolge wie bei order: Korbzeilen der Bestellung (nach id), defaults, Anfragen, zuletzt der Beleg.
    -- Die Zeile wird erst gelesen, um die Bestellung zu kennen, und nach dem Sperren in einer neuen Anweisung noch einmal:
    -- hat inzwischen jemand anderes dieselbe Bestellung zurückgenommen, gilt die Zeile nicht mehr als bestellt.
    SELECT * INTO v_peek FROM part_search_basket_lxcars WHERE id = p_id AND ordered_at IS NOT NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Diese Zeile ist nicht als bestellt vermerkt.';
    END IF;
    -- Gesperrt werden die Zeilen der Bestellung und alle weiteren Zeilen derselben Auftragspositionen (nach id): wird eine Zeile
    -- wieder offen, entscheidet sich an diesen, ob die Position schon eine andere offene Zeile hat. Wer an einer Sperre gewartet hat,
    -- bestimmt die Menge in einer neuen Anweisung noch einmal; kam eine Zeile dazu, wird auch sie gesperrt.
    FOR v_try IN 1..4 LOOP
        v_set := ARRAY(SELECT b.id FROM part_search_basket_lxcars b
                        WHERE b.id = p_id OR (v_peek.order_oe_id IS NOT NULL AND b.order_oe_id = v_peek.order_oe_id)
                           OR b.orderitem_id IN (SELECT b2.orderitem_id FROM part_search_basket_lxcars b2
                                                  WHERE b2.orderitem_id IS NOT NULL
                                                    AND (b2.id = p_id OR (v_peek.order_oe_id IS NOT NULL AND b2.order_oe_id = v_peek.order_oe_id)))
                        ORDER BY b.id);
        v_stable := v_set <@ v_locked;
        EXIT WHEN v_stable;
        PERFORM 1 FROM part_search_basket_lxcars b WHERE b.id = ANY(v_set) ORDER BY b.id FOR UPDATE;
        v_locked := v_locked || v_set;
    END LOOP;
    IF NOT v_stable THEN
        RAISE EXCEPTION 'Der Bestellkorb wurde gerade von jemand anderem geändert. Bitte noch einmal versuchen.';
    END IF;
    SELECT * INTO v_line FROM part_search_basket_lxcars WHERE id = p_id AND ordered_at IS NOT NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Diese Zeile ist nicht als bestellt vermerkt.';
    END IF;
    IF v_line.order_oe_id IS DISTINCT FROM v_peek.order_oe_id THEN
        RAISE EXCEPTION 'Der Bestellkorb wurde gerade von jemand anderem geändert. Bitte noch einmal versuchen.';
    END IF;
    IF v_line.order_oe_id IS NOT NULL THEN
        PERFORM 1 FROM defaults FOR UPDATE;
    END IF;
    PERFORM 1 FROM oe_parts_requests_lxcars r
     WHERE r.orderitem_id IN (SELECT b.orderitem_id FROM part_search_basket_lxcars b WHERE b.id = ANY(v_set)) ORDER BY r.id FOR UPDATE;
    IF v_line.order_oe_id IS NOT NULL THEN
        SELECT * INTO v_po FROM oe WHERE id = v_line.order_oe_id AND record_type = 'purchase_order' FOR UPDATE;
    END IF;
    IF v_po.id IS NOT NULL THEN
        IF COALESCE(v_po.closed, FALSE) OR COALESCE(v_po.delivered, FALSE)
           OR EXISTS (SELECT 1 FROM record_links l WHERE l.from_table = 'oe' AND l.from_id = v_po.id) THEN
            RAISE EXCEPTION 'Die Bestellung % ist abgeschlossen oder hat Folgebelege und lässt sich nicht zurücknehmen.', v_po.ordnumber;
        END IF;
        -- Nur eine unveränderte Bestellung wird gelöscht: Positionen wie die Korbzeilen (Artikel, Menge, Preis, Rabatt)
        -- und weder gedruckt noch mit Notizen oder Versandangaben versehen
        SELECT COUNT(*) INTO v_diff FROM (
            (SELECT i.parts_id, i.qty, i.sellprice, CAST(COALESCE(i.discount, 0) AS numeric) FROM orderitems i WHERE i.trans_id = v_po.id
             EXCEPT ALL
             SELECT b.parts_id, b.qty, COALESCE(b.price, 0), CAST(0 AS numeric) FROM part_search_basket_lxcars b WHERE b.order_oe_id = v_po.id)
            UNION ALL
            (SELECT b.parts_id, b.qty, COALESCE(b.price, 0), CAST(0 AS numeric) FROM part_search_basket_lxcars b WHERE b.order_oe_id = v_po.id
             EXCEPT ALL
             SELECT i.parts_id, i.qty, i.sellprice, CAST(COALESCE(i.discount, 0) AS numeric) FROM orderitems i WHERE i.trans_id = v_po.id)) d;
        IF v_diff > 0 OR COALESCE(v_po.printed, FALSE)
           OR COALESCE(v_po.notes, '') <> '' OR COALESCE(v_po.intnotes, '') <> ''
           OR COALESCE(v_po.shippingpoint, '') <> '' OR COALESCE(v_po.shipvia, '') <> '' THEN
            RAISE EXCEPTION 'Die Bestellung % wurde inzwischen bearbeitet oder gedruckt. Bitte im Beleg ändern oder dort löschen.', v_po.ordnumber;
        END IF;
    END IF;

    UPDATE oe_parts_requests_lxcars r
       SET status = 'pending', ordered_by = NULL, vendor_id = NULL, ordered_at = NULL
      FROM part_search_basket_lxcars b
     WHERE r.orderitem_id = b.orderitem_id AND r.status = 'ordered'
       AND ((v_line.order_oe_id IS NOT NULL AND b.order_oe_id = v_line.order_oe_id) OR b.id = v_line.id);

    WITH u AS (
        UPDATE part_search_basket_lxcars b
           SET order_oe_id = NULL, ordered_at = NULL, ordered_by = NULL, arrival = NULL, mtime = now()
         WHERE (v_line.order_oe_id IS NOT NULL AND b.order_oe_id = v_line.order_oe_id) OR b.id = v_line.id
        RETURNING b.id)
    SELECT COALESCE(array_agg(u.id), '{}'), COUNT(*) INTO v_rev, v_lines FROM u;

    -- Liegt für dieselbe Auftragsposition schon eine andere offene Zeile im Korb, gilt die neuere Wahl: die zurückgenommene Zeile
    -- entfällt (wie ein erneutes „In den Korb“ die offenen Zeilen der Position ersetzt). Kommen mehrere Zeilen einer Position
    -- zugleich zurück, bleibt die mit der höchsten id. Zeilen ohne Auftragsposition bleiben immer.
    DELETE FROM part_search_basket_lxcars b
     WHERE b.id = ANY(v_rev) AND b.orderitem_id IS NOT NULL
       AND EXISTS (SELECT 1 FROM part_search_basket_lxcars o
                    WHERE o.orderitem_id = b.orderitem_id AND o.id <> b.id AND NOT part_search_basket_is_ordered_lxcars(o.ordered_at, o.order_oe_id)
                      AND (o.id > b.id OR NOT (o.id = ANY(v_rev))));
    GET DIAGNOSTICS v_dropped = ROW_COUNT;

    IF v_po.id IS NOT NULL THEN
        UPDATE defaults SET ponumber = GREATEST(CAST(ponumber AS integer) - 1, 0) WHERE ponumber = v_po.ordnumber;
        -- Alles ausdrücklich löschen, was die Bestellung angelegt hat (Positionen, Verknüpfungen in beide Richtungen): so bleibt auch
        -- in einer Datenbank ohne Kaskaden und Auslöser nichts zurück
        DELETE FROM calendar_events WHERE order_id = v_po.id;
        DELETE FROM record_links l WHERE (l.from_table = 'oe' AND l.from_id = v_po.id) OR (l.to_table = 'oe' AND l.to_id = v_po.id)
                                        OR (l.from_table = 'orderitems' AND l.from_id IN (SELECT i.id FROM orderitems i WHERE i.trans_id = v_po.id))
                                        OR (l.to_table = 'orderitems' AND l.to_id IN (SELECT i.id FROM orderitems i WHERE i.trans_id = v_po.id));
        DELETE FROM orderitems WHERE trans_id = v_po.id;
        DELETE FROM oe WHERE id = v_po.id;
        v_deleted := TRUE;
    END IF;
    RETURN jsonb_build_object('lines', v_lines, 'ordnumber', v_po.ordnumber, 'deleted', v_deleted, 'dropped', v_dropped);
END;
$$;

-- Eine Aktion am Bestellkorb ausführen und den neuen Stand gleich mitliefern
-- (ein Aufruf, eine Abfrage). Aktionen:
--   add     p_data = Zeile wie bei part_search_basket_add_lxcars
--   update  id, qty und/oder needed_date einer offenen Zeile (qty nur ohne Auftragsposition, sonst gilt deren Menge)
--   delete  id einer offenen Zeile
--   move    id, index: auf die Ausweichmöglichkeit umstellen; Ergebnis {id, moved}. Mit from_number (und from_source_id, null = Zeile ohne Quelle)
--            zieht die Zeile nur um, wenn sie noch so vorliegt (Nummer und Quelle wie die Oberfläche sie zeigt): ein zweiter Klick
--            oder ein anderer Benutzer stellt sie nicht zurück, Ergebnis dann {id, moved: false}. Ohne from_number: wie früher, moved: true.
--   move_suggested  ids: jede dieser offenen Zeilen auf ihren Vorschlag (suggest) umstellen; Zeilen ohne Vorschlag bleiben; Ergebnis {moved}.
--                   Lieferant für Lieferant in der Reihenfolge der Übersicht, die Vorschläge vor jedem Lieferanten neu; jede Zeile zieht höchstens einmal um.
--                   Zuerst werden alle Zeilen gesperrt (nach id), erst danach die Vorschläge bestimmt: wer gleichzeitig dasselbe ruft, wartet und rechnet mit dem
--                   festgeschriebenen Stand. from_source_id: nur Zeilen, die noch bei dieser Quelle liegen (null = ohne Quelle).
--                   to_source_id: eine Zeile zieht nur um, wenn ihr Vorschlag zu genau dieser Quelle führt (gemeinsamer Umzug eines Korbs).
--                   Jeder Schutz gilt nur, wenn sein Schlüssel in p_data steht.
--   add, update     Menge höchstens 99999 (auf fünf Stellen gerundet, 0 gilt als fehlend), Preis höchstens 9999999,99; sonst eine lesbare Meldung.
--                   Das Komma gilt als Dezimalzeichen, Leerraum außen wird abgeschnitten. Eine nichtleere Menge, die keine Zahl ist, wird mit „Die Menge ist ungültig.“ abgewiesen;
--                   ein unlesbarer Preis bleibt leer.
--   update          needed_date: leer oder null löscht den Termin, ein ungültiges Datum wird abgewiesen
--   order   ids: offene Zeilen eines Lieferanten bestellen
--   revert  id: Bestellung zurücknehmen; Ergebnis {lines, ordnumber, deleted, dropped}
-- Vor jeder Aktion außer revert werden Zeilen freigegeben, deren Bestellung von Hand gelöscht wurde.
-- Sperren: jede Funktion, die „ist bestellt?“ fragt und danach ändert oder löscht (update, delete, move, move_suggested, order,
-- revert, und das Ersetzen in add), sperrt zuerst die betroffenen Korbzeilen in einer eigenen Anweisung (mehrere nach id) und
-- prüft erst danach in einer neuen Anweisung. Die Reihenfolge aller Sperren: Korbzeilen (nach id), defaults, Anfragen
-- (oe_parts_requests_lxcars), Belege (oe).
-- Rückgabe: result (Ergebnis der Aktion), basket (part_search_basket_overview_lxcars)
CREATE OR REPLACE FUNCTION part_search_basket_act_lxcars(p_action text, p_data jsonb, p_employee_id integer) RETURNS jsonb
LANGUAGE plpgsql AS $$
DECLARE
    v_int    text := '^\d{1,9}$';
    v_id     integer := CASE WHEN p_data->>'id' ~ v_int THEN CAST(p_data->>'id' AS integer) END;
    v_result jsonb := '{}'::jsonb;
    v_pairs  jsonb;
    v_row    record;
    v_moved  integer := 0;
    v_qty    numeric;
    v_ids    integer[];
    v_keys   text[];
    v_key    text;
    v_done   integer[] := '{}';
    v_from_number text := p_data->>'from_number';
    v_from   integer := CASE WHEN p_data->>'from_source_id' ~ v_int THEN CAST(p_data->>'from_source_id' AS integer) END;
    v_to     integer := CASE WHEN p_data->>'to_source_id' ~ v_int THEN CAST(p_data->>'to_source_id' AS integer) END;
    v_date   text := p_data->>'needed_date';
BEGIN
    IF p_action <> 'revert' THEN
        PERFORM part_search_basket_cleanup_lxcars();
    END IF;
    CASE p_action
        WHEN 'add' THEN
            v_result := jsonb_build_object('id', part_search_basket_add_lxcars(p_data, p_employee_id));
        WHEN 'update' THEN
            v_qty := ROUND(part_search_basket_number_lxcars(p_data->>'qty', 99999, 'Die Menge', '99999'), 5);
            IF v_qty IS NULL AND COALESCE(part_search_basket_trim_lxcars(p_data->>'qty'), '') <> '' THEN
                RAISE EXCEPTION 'Die Menge ist ungültig.';
            END IF;
            IF COALESCE(btrim(v_date), '') <> '' AND part_search_valid_date_lxcars(v_date) IS NULL THEN
                RAISE EXCEPTION 'Das Datum ist ungültig.';
            END IF;
            -- Zeile sperren, dann in einer NEUEN Anweisung prüfen, ob sie noch offen ist (wer an der Sperre gewartet hat,
            -- sieht sonst eine inzwischen festgeschriebene Bestellung nicht)
            PERFORM 1 FROM part_search_basket_lxcars b WHERE b.id = v_id FOR UPDATE;
            UPDATE part_search_basket_lxcars b
               SET qty = CASE WHEN b.orderitem_id IS NULL AND v_qty > 0 THEN v_qty ELSE b.qty END,
                   needed_date = CASE WHEN part_search_valid_date_lxcars(p_data->>'needed_date') IS NOT NULL THEN part_search_valid_date_lxcars(p_data->>'needed_date')
                                      WHEN jsonb_exists(p_data, 'needed_date') THEN NULL ELSE b.needed_date END,
                   mtime = now()
             WHERE b.id = v_id AND NOT part_search_basket_is_ordered_lxcars(b.ordered_at, b.order_oe_id);
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Die Zeile liegt nicht mehr offen im Bestellkorb.';
            END IF;
        WHEN 'delete' THEN
            PERFORM 1 FROM part_search_basket_lxcars b WHERE b.id = v_id FOR UPDATE;
            DELETE FROM part_search_basket_lxcars b WHERE b.id = v_id AND NOT part_search_basket_is_ordered_lxcars(b.ordered_at, b.order_oe_id);
        WHEN 'move' THEN
            IF jsonb_exists(p_data, 'from_number') THEN
                -- Zeile sperren, dann in einer NEUEN Anweisung vergleichen: wer an der Sperre gewartet hat, sieht so den festgeschriebenen Stand
                PERFORM 1 FROM part_search_basket_lxcars b WHERE b.id = v_id FOR UPDATE;
                IF NOT EXISTS (SELECT 1 FROM part_search_basket_lxcars b
                                WHERE b.id = v_id AND b.number = v_from_number AND b.source_id IS NOT DISTINCT FROM v_from) THEN
                    v_result := jsonb_build_object('id', v_id, 'moved', FALSE);
                END IF;
            END IF;
            IF v_result = '{}'::jsonb THEN
                v_result := jsonb_build_object('id', part_search_basket_move_lxcars(v_id,
                                CASE WHEN p_data->>'index' ~ '^\d{1,4}$' THEN CAST(p_data->>'index' AS integer) ELSE -1 END), 'moved', TRUE);
            END IF;
        WHEN 'move_suggested' THEN
            -- Lieferant für Lieferant in der Reihenfolge der Übersicht; die Vorschläge werden vor jedem Lieferanten
            -- neu bestimmt (der Korb des Ziels hat sich durch den vorigen Umzug ja verändert). Jede Zeile zieht je Aufruf
            -- höchstens einmal um: so tauschen zwei Körbe ihre Zeilen nicht und eine Kette A → B → C läuft nicht weiter.
            v_ids := ARRAY(SELECT CAST(i.value AS integer) FROM jsonb_array_elements_text(CASE WHEN jsonb_typeof(p_data->'ids') = 'array' THEN p_data->'ids' ELSE '[]'::jsonb END) i
                            WHERE i.value ~ v_int);
            -- Alle Zeilen sperren (nach id, damit zwei Aufrufe sich nicht gegenseitig festhalten), erst dann in neuen Anweisungen
            -- bestimmen, welche noch bei from_source_id liegen und wohin sie ziehen
            PERFORM 1 FROM part_search_basket_lxcars b WHERE b.id = ANY(v_ids) ORDER BY b.id FOR UPDATE;
            IF jsonb_exists(p_data, 'from_source_id') THEN
                v_ids := ARRAY(SELECT b.id FROM part_search_basket_lxcars b WHERE b.id = ANY(v_ids) AND b.source_id IS NOT DISTINCT FROM v_from);
            END IF;
            SELECT COALESCE(array_agg(x.key ORDER BY x.n), '{}') INTO v_keys
              FROM (SELECT s->>'key' AS key, n FROM jsonb_array_elements(part_search_basket_overview_lxcars()->'suppliers') WITH ORDINALITY AS t(s, n)
                     WHERE EXISTS (SELECT 1 FROM jsonb_array_elements(s->'lines') l WHERE CAST(l->>'id' AS integer) = ANY(v_ids))) x;
            FOREACH v_key IN ARRAY v_keys LOOP
                FOR v_row IN
                    SELECT CAST(l->>'id' AS integer) AS id, CAST(l->>'suggest' AS integer) AS idx
                      FROM jsonb_array_elements(part_search_basket_overview_lxcars()->'suppliers') s, jsonb_array_elements(s->'lines') l
                     WHERE s->>'key' = v_key AND l->>'suggest' IS NOT NULL
                       AND CAST(l->>'id' AS integer) = ANY(v_ids) AND NOT (CAST(l->>'id' AS integer) = ANY(v_done))
                       AND (NOT jsonb_exists(p_data, 'to_source_id')
                            OR (SELECT CAST(a->>'source_id' AS integer) FROM jsonb_array_elements(l->'alternatives') a WHERE a->>'index' = l->>'suggest') = v_to)
                     ORDER BY CAST(l->>'id' AS integer)
                LOOP
                    PERFORM part_search_basket_move_lxcars(v_row.id, v_row.idx);
                    v_done := v_done || v_row.id;
                    v_moved := v_moved + 1;
                END LOOP;
            END LOOP;
            v_result := jsonb_build_object('moved', v_moved);
        WHEN 'order' THEN
            v_result := part_search_basket_order_lxcars(
                            ARRAY(SELECT CAST(x.value AS integer)
                                    FROM jsonb_array_elements_text(CASE WHEN jsonb_typeof(p_data->'ids') = 'array' THEN p_data->'ids' ELSE '[]'::jsonb END) x
                                   WHERE x.value ~ v_int),
                            p_employee_id);
        WHEN 'revert' THEN
            v_result := part_search_basket_revert_lxcars(v_id);
        ELSE
            RAISE EXCEPTION 'Unbekannte Aktion am Bestellkorb: %', p_action;
    END CASE;
    RETURN jsonb_build_object('result', v_result, 'basket', part_search_basket_overview_lxcars());
END;
$$;
