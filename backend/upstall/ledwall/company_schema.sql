-- ============================================================================
-- ERWEITERUNG LEDWALL — Company-Schema
-- ============================================================================
--
-- LED-Anzeige (Leuchtreklame) mit HuiDu-Steuerkarte. OSERP pflegt die Texte
-- und überträgt sie als Programm auf die Karte (backend/api/ledwall/).
--
--   ledwall_devices   die Anzeigen der Firma mit Netzwerkadresse und Grösse
--   ledwall_texts     die Texte je Anzeige in Abspielreihenfolge
--
-- Die Karte spielt die Texte nacheinander als Seiten ab; ein Text mit
-- Laufschrift läuft dabei einmal von rechts nach links durch. Gesendet wird immer
-- der ganze Satz aktiver Texte; er ersetzt das bisherige Programm der Karte.
-- changed_at und sent_at einer Anzeige zeigen, ob es ungesendete Änderungen gibt.
--
-- Lesen und Schreiben laufen über Funktionen, die den vollständigen Stand als
-- ein JSON-Objekt liefern — ein Aufruf, eine Abfrage.
-- ============================================================================

CREATE TABLE IF NOT EXISTS ledwall_devices (
    id SERIAL PRIMARY KEY,
    name TEXT NOT NULL,
    host TEXT NOT NULL,
    device_id TEXT,
    model TEXT,
    width INTEGER,
    height INTEGER,
    changed_at TIMESTAMP WITHOUT TIME ZONE,
    sent_at TIMESTAMP WITHOUT TIME ZONE,
    itime TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    mtime TIMESTAMP WITHOUT TIME ZONE
);

COMMENT ON TABLE ledwall_devices IS 'LED-Anzeigen der Firma (Steuerkarte im Netzwerk)';
COMMENT ON COLUMN ledwall_devices.name IS 'Bezeichnung der Anzeige (z.B. Leuchtreklame Einfahrt)';
COMMENT ON COLUMN ledwall_devices.host IS 'Netzwerkadresse der Steuerkarte (IP-Adresse oder Hostname, ohne Port)';
COMMENT ON COLUMN ledwall_devices.device_id IS 'Gerätekennung der Karte, beim Verbinden gelesen (z.B. C16L-B26-0F438)';
COMMENT ON COLUMN ledwall_devices.model IS 'Kartenmodell aus der Gerätekennung (z.B. C16L)';
COMMENT ON COLUMN ledwall_devices.width IS 'Breite der Anzeige in Pixeln, beim Verbinden gelesen';
COMMENT ON COLUMN ledwall_devices.height IS 'Höhe der Anzeige in Pixeln, beim Verbinden gelesen';
COMMENT ON COLUMN ledwall_devices.changed_at IS 'Letzte Änderung an den Texten dieser Anzeige';
COMMENT ON COLUMN ledwall_devices.sent_at IS 'Letzte erfolgreiche Übertragung der Texte auf die Anzeige';

CREATE TABLE IF NOT EXISTS ledwall_texts (
    id SERIAL PRIMARY KEY,
    ledwall_device_id INTEGER NOT NULL REFERENCES ledwall_devices(id) ON DELETE CASCADE,
    sortkey INTEGER NOT NULL DEFAULT 0,
    text TEXT NOT NULL DEFAULT '',
    color TEXT NOT NULL DEFAULT '#ffff00',
    bold BOOLEAN NOT NULL DEFAULT true,
    align TEXT NOT NULL DEFAULT 'center',
    font_size INTEGER,
    hold_seconds INTEGER NOT NULL DEFAULT 5,
    scroll BOOLEAN NOT NULL DEFAULT false,
    scroll_speed INTEGER NOT NULL DEFAULT 3,
    active BOOLEAN NOT NULL DEFAULT true,
    itime TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    mtime TIMESTAMP WITHOUT TIME ZONE
);

COMMENT ON TABLE ledwall_texts IS 'Texte einer LED-Anzeige; jeder Text ist eine Seite, die Seiten laufen nacheinander';
COMMENT ON COLUMN ledwall_texts.sortkey IS 'Abspielreihenfolge innerhalb der Anzeige';
COMMENT ON COLUMN ledwall_texts.text IS 'Text der Seite; Zeilenumbrüche trennen Zeilen';
COMMENT ON COLUMN ledwall_texts.color IS 'Schriftfarbe als #rrggbb';
COMMENT ON COLUMN ledwall_texts.bold IS 'Fette Schrift';
COMMENT ON COLUMN ledwall_texts.align IS 'Ausrichtung: left, center oder right';
COMMENT ON COLUMN ledwall_texts.font_size IS 'Schriftgrad in Punkt; NULL = so gross, wie der Text auf die Anzeige passt';
COMMENT ON COLUMN ledwall_texts.hold_seconds IS 'Standzeit der Seite in Sekunden (nicht bei Laufschrift)';
COMMENT ON COLUMN ledwall_texts.scroll IS 'Laufschrift: der Text läuft einzeilig von rechts nach links durch, statt als Seite zu stehen';
COMMENT ON COLUMN ledwall_texts.scroll_speed IS 'Tempo der Laufschrift: 1 = langsam bis 5 = schnell';
COMMENT ON COLUMN ledwall_texts.active IS 'Nur aktive Texte werden auf die Anzeige gesendet';

CREATE INDEX idx_ledwall_texts_ledwall_device_id ON ledwall_texts (ledwall_device_id, sortkey);

-- Vollständiger Stand: alle Anzeigen mit ihren Texten in Abspielreihenfolge.
-- unsent_changes: die Texte wurden seit der letzten Übertragung geändert.
CREATE OR REPLACE FUNCTION ledwall_overview() RETURNS jsonb LANGUAGE sql STABLE AS $BODY$
    SELECT jsonb_build_object('ledwall_devices', COALESCE(jsonb_agg(jsonb_build_object(
        'id', d.id,
        'name', d.name,
        'host', d.host,
        'device_id', d.device_id,
        'model', d.model,
        'width', d.width,
        'height', d.height,
        'sent_at', d.sent_at,
        'unsent_changes', d.changed_at IS NOT NULL AND (d.sent_at IS NULL OR d.changed_at > d.sent_at),
        'ledwall_texts', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', t.id,
                'ledwall_device_id', t.ledwall_device_id,
                'sortkey', t.sortkey,
                'text', t.text,
                'color', t.color,
                'bold', t.bold,
                'align', t.align,
                'font_size', t.font_size,
                'hold_seconds', t.hold_seconds,
                'scroll', t.scroll,
                'scroll_speed', t.scroll_speed,
                'active', t.active
            ) ORDER BY t.sortkey, t.id)
            FROM ledwall_texts t
            WHERE t.ledwall_device_id = d.id
        ), '[]'::jsonb)
    ) ORDER BY d.name, d.id), '[]'::jsonb))
    FROM ledwall_devices d
$BODY$;

-- Anzeige anlegen oder ändern. p: id (leer = neu), name, host und die beim
-- Verbinden gelesenen Angaben device_id, model, width, height.
CREATE OR REPLACE FUNCTION ledwall_device_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $BODY$
BEGIN
    IF COALESCE((p->>'id')::integer, 0) > 0 THEN
        UPDATE ledwall_devices
           SET name = p->>'name',
               host = p->>'host',
               device_id = p->>'device_id',
               model = p->>'model',
               width = (p->>'width')::integer,
               height = (p->>'height')::integer,
               mtime = NOW()
         WHERE id = (p->>'id')::integer;
    ELSE
        INSERT INTO ledwall_devices (name, host, device_id, model, width, height)
        VALUES (p->>'name', p->>'host', p->>'device_id', p->>'model',
                (p->>'width')::integer, (p->>'height')::integer);
    END IF;
    RETURN ledwall_overview();
END;
$BODY$;

CREATE OR REPLACE FUNCTION ledwall_device_delete(p_id integer) RETURNS jsonb LANGUAGE plpgsql AS $BODY$
BEGIN
    DELETE FROM ledwall_devices WHERE id = p_id;
    RETURN ledwall_overview();
END;
$BODY$;

-- Text anlegen oder ändern. p: id (leer = neu, wird hinten angehängt),
-- ledwall_device_id, text, color, bold, align, font_size, hold_seconds, scroll,
-- scroll_speed, active.
CREATE OR REPLACE FUNCTION ledwall_text_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $BODY$
DECLARE
    v_device_id integer;
BEGIN
    IF COALESCE((p->>'id')::integer, 0) > 0 THEN
        UPDATE ledwall_texts
           SET text = COALESCE(p->>'text', ''),
               color = COALESCE(NULLIF(p->>'color', ''), '#ffff00'),
               bold = COALESCE((p->>'bold')::boolean, true),
               align = COALESCE(NULLIF(p->>'align', ''), 'center'),
               font_size = NULLIF(p->>'font_size', '')::integer,
               hold_seconds = GREATEST(1, COALESCE(NULLIF(p->>'hold_seconds', '')::integer, 5)),
               scroll = COALESCE((p->>'scroll')::boolean, false),
               scroll_speed = LEAST(5, GREATEST(1, COALESCE(NULLIF(p->>'scroll_speed', '')::integer, 3))),
               active = COALESCE((p->>'active')::boolean, true),
               mtime = NOW()
         WHERE id = (p->>'id')::integer
        RETURNING ledwall_device_id INTO v_device_id;
    ELSE
        INSERT INTO ledwall_texts (ledwall_device_id, sortkey, text, color, bold, align, font_size, hold_seconds, scroll, scroll_speed, active)
        VALUES (
            (p->>'ledwall_device_id')::integer,
            (SELECT COALESCE(MAX(sortkey), 0) + 1 FROM ledwall_texts
              WHERE ledwall_device_id = (p->>'ledwall_device_id')::integer),
            COALESCE(p->>'text', ''),
            COALESCE(NULLIF(p->>'color', ''), '#ffff00'),
            COALESCE((p->>'bold')::boolean, true),
            COALESCE(NULLIF(p->>'align', ''), 'center'),
            NULLIF(p->>'font_size', '')::integer,
            GREATEST(1, COALESCE(NULLIF(p->>'hold_seconds', '')::integer, 5)),
            COALESCE((p->>'scroll')::boolean, false),
            LEAST(5, GREATEST(1, COALESCE(NULLIF(p->>'scroll_speed', '')::integer, 3))),
            COALESCE((p->>'active')::boolean, true)
        )
        RETURNING ledwall_device_id INTO v_device_id;
    END IF;
    UPDATE ledwall_devices SET changed_at = clock_timestamp() WHERE id = v_device_id;
    RETURN ledwall_overview();
END;
$BODY$;

CREATE OR REPLACE FUNCTION ledwall_text_delete(p_id integer) RETURNS jsonb LANGUAGE plpgsql AS $BODY$
BEGIN
    UPDATE ledwall_devices SET changed_at = clock_timestamp()
     WHERE id = (SELECT ledwall_device_id FROM ledwall_texts WHERE id = p_id);
    DELETE FROM ledwall_texts WHERE id = p_id;
    RETURN ledwall_overview();
END;
$BODY$;

-- Abspielreihenfolge setzen. p_ids: die Text-IDs einer Anzeige in neuer Reihenfolge.
CREATE OR REPLACE FUNCTION ledwall_text_order(p_ids jsonb) RETURNS jsonb LANGUAGE plpgsql AS $BODY$
BEGIN
    UPDATE ledwall_texts t
       SET sortkey = o.ordinality, mtime = NOW()
      FROM jsonb_array_elements_text(p_ids) WITH ORDINALITY AS o(id, ordinality)
     WHERE t.id = o.id::integer;
    UPDATE ledwall_devices SET changed_at = clock_timestamp()
     WHERE id IN (SELECT ledwall_device_id FROM ledwall_texts
                   WHERE id IN (SELECT id::integer FROM jsonb_array_elements_text(p_ids) AS e(id)));
    RETURN ledwall_overview();
END;
$BODY$;

-- Was auf die Anzeige gehört: die aktiven, nicht leeren Texte in Abspielreihenfolge
-- samt den Angaben der Anzeige, die die Übertragung braucht. read_at ist der
-- Zeitpunkt des Lesens; er wird nach der Übertragung als sent_at vermerkt, damit
-- eine Änderung während des Sendens als ungesendet erkennbar bleibt.
CREATE OR REPLACE FUNCTION ledwall_program(p_device_id integer) RETURNS jsonb LANGUAGE sql AS $BODY$
    SELECT jsonb_build_object(
        'id', d.id,
        'read_at', clock_timestamp()::timestamp,
        'host', d.host,
        'model', d.model,
        'width', d.width,
        'height', d.height,
        'ledwall_texts', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', t.id,
                'text', t.text,
                'color', t.color,
                'bold', t.bold,
                'align', t.align,
                'font_size', t.font_size,
                'hold_seconds', t.hold_seconds,
                'scroll', t.scroll,
                'scroll_speed', t.scroll_speed
            ) ORDER BY t.sortkey, t.id)
            FROM ledwall_texts t
            WHERE t.ledwall_device_id = d.id AND t.active AND btrim(t.text) <> ''
        ), '[]'::jsonb)
    )
    FROM ledwall_devices d
    WHERE d.id = p_device_id
$BODY$;

-- Erfolgreiche Übertragung vermerken. p_read_at: read_at aus ledwall_program,
-- also der Stand der Texte, der jetzt auf der Anzeige läuft.
CREATE OR REPLACE FUNCTION ledwall_device_sent(p_id integer, p_read_at timestamp) RETURNS jsonb LANGUAGE plpgsql AS $BODY$
BEGIN
    UPDATE ledwall_devices SET sent_at = p_read_at WHERE id = p_id;
    RETURN ledwall_overview();
END;
$BODY$;
