-- ============================================================================
-- ERWEITERUNG LEDWALL — Company-Schema
-- ============================================================================
--
-- LED-Anzeige (Leuchtreklame) mit HuiDu-Steuerkarte. OSERP pflegt die Seiten
-- und überträgt sie als Programm auf die Karte (backend/api/ledwall/).
--
--   ledwall_devices   die Anzeigen der Firma mit Netzwerkadresse und Grösse
--   ledwall_files     hochgeladene Bilder, Animationen und Videos (Mediathek)
--   ledwall_pages     die Seiten je Anzeige in Abspielreihenfolge, mit Zeitplan und Rahmen
--   ledwall_areas     die Bereiche einer Seite nebeneinander, jeder mit einem Inhalt:
--                     Text, Laufschrift, Bild, Animation, Video, Uhr, Countdown oder QR-Code
--
-- Die Karte spielt die Seiten nacheinander ab. Gesendet wird immer der ganze
-- Satz aktiver Seiten; er ersetzt das bisherige Programm der Karte. changed_at
-- und sent_at einer Anzeige zeigen, ob es ungesendete Änderungen gibt.
--
-- Helligkeit, Ein-/Ausschaltzeiten und Uhrzeit liegen nicht hier, sondern in
-- der Karte selbst; die Schnittstelle liest und schreibt sie dort.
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
COMMENT ON COLUMN ledwall_devices.changed_at IS 'Letzte Änderung an den Seiten dieser Anzeige';
COMMENT ON COLUMN ledwall_devices.sent_at IS 'Letzte erfolgreiche Übertragung der Seiten auf die Anzeige';

CREATE TABLE IF NOT EXISTS ledwall_files (
    id SERIAL PRIMARY KEY,
    name TEXT NOT NULL,
    kind TEXT NOT NULL,
    filename TEXT NOT NULL,
    width INTEGER,
    height INTEGER,
    duration NUMERIC(10,2),
    filesize BIGINT,
    itime TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW()
);

COMMENT ON TABLE ledwall_files IS 'Mediathek der LED-Anzeigen: hochgeladene Bilder, Animationen und Videos';
COMMENT ON COLUMN ledwall_files.name IS 'Dateiname beim Hochladen, zur Anzeige';
COMMENT ON COLUMN ledwall_files.kind IS 'image (stehendes Bild), animation (bewegtes GIF) oder video';
COMMENT ON COLUMN ledwall_files.filename IS 'Name der Datei im Datenverzeichnis der Firma, Ordner ledwall';
COMMENT ON COLUMN ledwall_files.width IS 'Breite in Pixeln';
COMMENT ON COLUMN ledwall_files.height IS 'Höhe in Pixeln';
COMMENT ON COLUMN ledwall_files.duration IS 'Dauer in Sekunden (Animation, Video)';
COMMENT ON COLUMN ledwall_files.filesize IS 'Grösse der Datei in Byte';

CREATE TABLE IF NOT EXISTS ledwall_pages (
    id SERIAL PRIMARY KEY,
    ledwall_device_id INTEGER NOT NULL REFERENCES ledwall_devices(id) ON DELETE CASCADE,
    sortkey INTEGER NOT NULL DEFAULT 0,
    name TEXT NOT NULL DEFAULT '',
    active BOOLEAN NOT NULL DEFAULT true,
    weekdays TEXT NOT NULL DEFAULT '1111111',
    time_from TIME WITHOUT TIME ZONE,
    time_to TIME WITHOUT TIME ZONE,
    date_from DATE,
    date_to DATE,
    border TEXT NOT NULL DEFAULT 'none',
    border_color TEXT NOT NULL DEFAULT '#ffff00',
    border_color2 TEXT,
    border_width INTEGER NOT NULL DEFAULT 6,
    border_speed INTEGER NOT NULL DEFAULT 3,
    itime TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    mtime TIMESTAMP WITHOUT TIME ZONE
);

COMMENT ON TABLE ledwall_pages IS 'Seiten einer LED-Anzeige; sie laufen nacheinander, jede besteht aus Bereichen (ledwall_areas)';
COMMENT ON COLUMN ledwall_pages.sortkey IS 'Abspielreihenfolge innerhalb der Anzeige';
COMMENT ON COLUMN ledwall_pages.name IS 'Bezeichnung der Seite für die Übersicht (frei wählbar)';
COMMENT ON COLUMN ledwall_pages.active IS 'Nur aktive Seiten werden auf die Anzeige gesendet';
COMMENT ON COLUMN ledwall_pages.weekdays IS 'Wochentage, an denen die Seite läuft: sieben Zeichen 0/1 für Montag bis Sonntag';
COMMENT ON COLUMN ledwall_pages.time_from IS 'Die Seite läuft täglich ab dieser Uhrzeit (NULL mit time_to = ganztägig)';
COMMENT ON COLUMN ledwall_pages.time_to IS 'Die Seite läuft täglich bis zu dieser Uhrzeit';
COMMENT ON COLUMN ledwall_pages.date_from IS 'Die Seite läuft ab diesem Tag (NULL mit date_to = ohne Datumsgrenze)';
COMMENT ON COLUMN ledwall_pages.date_to IS 'Die Seite läuft bis einschliesslich diesem Tag';
COMMENT ON COLUMN ledwall_pages.border IS 'Rahmen um die Seite: none, static (steht), rotate (Lauflicht läuft um) oder twinkle (blinkt)';
COMMENT ON COLUMN ledwall_pages.border_color IS 'Farbe des Rahmens als #rrggbb';
COMMENT ON COLUMN ledwall_pages.border_color2 IS 'Zweite Farbe des Rahmens im Wechsel mit der ersten; NULL = aus (schwarz)';
COMMENT ON COLUMN ledwall_pages.border_width IS 'Stärke des Rahmens in Pixeln';
COMMENT ON COLUMN ledwall_pages.border_speed IS 'Tempo von Lauflicht und Blinken: 1 = langsam bis 5 = schnell';

CREATE INDEX idx_ledwall_pages_ledwall_device_id ON ledwall_pages (ledwall_device_id, sortkey);

CREATE TABLE IF NOT EXISTS ledwall_areas (
    id SERIAL PRIMARY KEY,
    ledwall_page_id INTEGER NOT NULL REFERENCES ledwall_pages(id) ON DELETE CASCADE,
    sortkey INTEGER NOT NULL DEFAULT 0,
    width INTEGER,
    kind TEXT NOT NULL DEFAULT 'text',
    text TEXT NOT NULL DEFAULT '',
    color TEXT NOT NULL DEFAULT '#ffff00',
    color2 TEXT,
    outline TEXT,
    shadow BOOLEAN NOT NULL DEFAULT false,
    background TEXT,
    bold BOOLEAN NOT NULL DEFAULT true,
    align TEXT NOT NULL DEFAULT 'center',
    font TEXT,
    font_size INTEGER,
    motion TEXT NOT NULL DEFAULT 'none',
    speed INTEGER NOT NULL DEFAULT 3,
    animation TEXT NOT NULL DEFAULT 'none',
    effect_in INTEGER NOT NULL DEFAULT 0,
    effect_out INTEGER NOT NULL DEFAULT 0,
    effect_speed INTEGER NOT NULL DEFAULT 3,
    hold_seconds INTEGER NOT NULL DEFAULT 5,
    ledwall_file_id INTEGER REFERENCES ledwall_files(id) ON DELETE SET NULL,
    fit TEXT NOT NULL DEFAULT 'contain',
    style TEXT NOT NULL DEFAULT '',
    show_date BOOLEAN NOT NULL DEFAULT true,
    show_weekday BOOLEAN NOT NULL DEFAULT true,
    show_seconds BOOLEAN NOT NULL DEFAULT true,
    countdown_to TIMESTAMP WITHOUT TIME ZONE,
    itime TIMESTAMP WITHOUT TIME ZONE DEFAULT NOW(),
    mtime TIMESTAMP WITHOUT TIME ZONE
);

COMMENT ON TABLE ledwall_areas IS 'Bereiche einer Seite, von links nach rechts nebeneinander; jeder Bereich zeigt einen Inhalt';
COMMENT ON COLUMN ledwall_areas.sortkey IS 'Reihenfolge von links nach rechts';
COMMENT ON COLUMN ledwall_areas.width IS 'Breite in Pixeln; NULL = der Bereich teilt sich die übrige Breite mit den anderen Bereichen ohne Angabe';
COMMENT ON COLUMN ledwall_areas.kind IS 'Inhalt: text, image (Bild oder Animation), video, clock (Uhr), countdown oder qr (QR-Code)';
COMMENT ON COLUMN ledwall_areas.text IS 'Text; bei countdown die Beschriftung davor, bei qr der Inhalt des Codes (z.B. eine Webadresse)';
COMMENT ON COLUMN ledwall_areas.color IS 'Schriftfarbe als #rrggbb';
COMMENT ON COLUMN ledwall_areas.color2 IS 'Zweite Schriftfarbe für einen Verlauf von oben nach unten; NULL = einfarbig. Bei countdown die Farbe der Zahlen';
COMMENT ON COLUMN ledwall_areas.outline IS 'Farbe eines Umrisses um die Schrift; NULL = ohne';
COMMENT ON COLUMN ledwall_areas.shadow IS 'Schatten hinter der Schrift';
COMMENT ON COLUMN ledwall_areas.background IS 'Hintergrundfarbe des Bereichs als #rrggbb; NULL = aus (schwarz)';
COMMENT ON COLUMN ledwall_areas.bold IS 'Fette Schrift';
COMMENT ON COLUMN ledwall_areas.align IS 'Ausrichtung: left, center oder right';
COMMENT ON COLUMN ledwall_areas.font IS 'Schriftart (Name einer auf dem Server installierten Schrift); NULL = Standardschrift';
COMMENT ON COLUMN ledwall_areas.font_size IS 'Schriftgrad in Punkt; NULL = so gross, wie der Inhalt in den Bereich passt';
COMMENT ON COLUMN ledwall_areas.motion IS 'Bewegung eines Textes: none (steht), left oder right (Laufschrift), up (rollt nach oben)';
COMMENT ON COLUMN ledwall_areas.speed IS 'Tempo der Laufschrift: 1 = langsam bis 5 = schnell';
COMMENT ON COLUMN ledwall_areas.animation IS 'Belebung eines stehenden Textes: none, blink, pulse, rainbow, typewriter oder wave';
COMMENT ON COLUMN ledwall_areas.effect_in IS 'Einblendeffekt (Nummer der Karte, 0 = sofort, 25 = zufällig)';
COMMENT ON COLUMN ledwall_areas.effect_out IS 'Ausblendeffekt (Nummer der Karte, 0 = sofort, 25 = zufällig)';
COMMENT ON COLUMN ledwall_areas.effect_speed IS 'Tempo der Effekte: 1 = langsam bis 5 = schnell';
COMMENT ON COLUMN ledwall_areas.hold_seconds IS 'Standzeit in Sekunden; Laufschrift und Video laufen stattdessen einmal durch';
COMMENT ON COLUMN ledwall_areas.ledwall_file_id IS 'Datei aus der Mediathek (image, video)';
COMMENT ON COLUMN ledwall_areas.fit IS 'Einpassen der Datei: contain (ganz sichtbar), cover (füllt, schneidet ab) oder stretch (verzerrt)';
COMMENT ON COLUMN ledwall_areas.style IS 'Darstellung je Inhalt: clock = digital oder analog, countdown = units (mit Einheiten) oder colon (mit Doppelpunkten)';
COMMENT ON COLUMN ledwall_areas.show_date IS 'Uhr: Datum zeigen. Countdown: Tage zeigen';
COMMENT ON COLUMN ledwall_areas.show_weekday IS 'Uhr: Wochentag zeigen';
COMMENT ON COLUMN ledwall_areas.show_seconds IS 'Uhr und Countdown: Sekunden zeigen';
COMMENT ON COLUMN ledwall_areas.countdown_to IS 'Countdown: Zielzeitpunkt (Ortszeit); liegt er in der Vergangenheit, zählt die Anzeige hoch';

CREATE INDEX idx_ledwall_areas_ledwall_page_id ON ledwall_areas (ledwall_page_id, sortkey);

-- Lage der Bereiche einer Seite in Pixeln. Bereiche mit fester Breite behalten
-- sie, die übrigen teilen sich den Rest; der letzte Bereich ohne feste Breite
-- bekommt die Pixel, die beim Teilen übrig bleiben. x zählt vom linken Rand.
CREATE OR REPLACE FUNCTION ledwall_area_layout() RETURNS TABLE (id integer, x integer, px_width integer) LANGUAGE sql STABLE AS $BODY$
    WITH base AS (
        SELECT a.id, a.ledwall_page_id, a.sortkey, a.width, d.width AS total,
               COUNT(*) FILTER (WHERE a.width IS NULL) OVER w AS auto_count,
               COALESCE(SUM(LEAST(a.width, d.width)) FILTER (WHERE a.width IS NOT NULL) OVER w, 0) AS fixed_sum,
               ROW_NUMBER() OVER (PARTITION BY a.ledwall_page_id, (a.width IS NULL) ORDER BY a.sortkey DESC, a.id DESC) AS from_right
          FROM ledwall_areas a
          JOIN ledwall_pages p ON p.id = a.ledwall_page_id
          JOIN ledwall_devices d ON d.id = p.ledwall_device_id
        WINDOW w AS (PARTITION BY a.ledwall_page_id)
    ), sized AS (
        SELECT b.id, b.ledwall_page_id, b.sortkey,
               CASE WHEN b.width IS NOT NULL THEN LEAST(b.width, b.total)
                    ELSE GREATEST(0, b.total - b.fixed_sum) / b.auto_count
                         + CASE WHEN b.from_right = 1 THEN GREATEST(0, b.total - b.fixed_sum) % b.auto_count ELSE 0 END
               END::integer AS px_width
          FROM base b
    )
    SELECT s.id,
           COALESCE(SUM(s.px_width) OVER (PARTITION BY s.ledwall_page_id ORDER BY s.sortkey, s.id
                                         ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0)::integer AS x,
           s.px_width
      FROM sized s
$BODY$;

-- Vollständiger Stand: alle Anzeigen mit ihren Seiten und Bereichen in
-- Abspielreihenfolge, dazu die Mediathek. unsent_changes: die Seiten wurden
-- seit der letzten Übertragung geändert. x und px_width eines Bereichs sind
-- seine berechnete Lage (ledwall_area_layout).
CREATE OR REPLACE FUNCTION ledwall_overview() RETURNS jsonb LANGUAGE sql STABLE AS $BODY$
    SELECT jsonb_build_object(
        'ledwall_devices', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', d.id,
                'name', d.name,
                'host', d.host,
                'device_id', d.device_id,
                'model', d.model,
                'width', d.width,
                'height', d.height,
                'sent_at', d.sent_at,
                'unsent_changes', d.changed_at IS NOT NULL AND (d.sent_at IS NULL OR d.changed_at > d.sent_at),
                'ledwall_pages', COALESCE((
                    SELECT jsonb_agg((to_jsonb(p) - 'itime' - 'mtime') || jsonb_build_object(
                        'ledwall_areas', COALESCE((
                            SELECT jsonb_agg((to_jsonb(a) - 'itime' - 'mtime')
                                             || jsonb_build_object('x', l.x, 'px_width', l.px_width)
                                             ORDER BY a.sortkey, a.id)
                              FROM ledwall_areas a
                              JOIN ledwall_area_layout() l ON l.id = a.id
                             WHERE a.ledwall_page_id = p.id
                        ), '[]'::jsonb)
                    ) ORDER BY p.sortkey, p.id)
                    FROM ledwall_pages p
                    WHERE p.ledwall_device_id = d.id
                ), '[]'::jsonb)
            ) ORDER BY d.name, d.id)
            FROM ledwall_devices d
        ), '[]'::jsonb),
        'ledwall_files', COALESCE((
            SELECT jsonb_agg((to_jsonb(f) - 'itime') || jsonb_build_object(
                       'used', EXISTS (SELECT 1 FROM ledwall_areas a WHERE a.ledwall_file_id = f.id)
                   ) ORDER BY f.id DESC)
              FROM ledwall_files f
        ), '[]'::jsonb)
    )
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

-- Seite samt ihren Bereichen anlegen oder ändern. p: die Spalten von
-- ledwall_pages (id leer = neu, wird hinten angehängt) und ledwall_areas als
-- Liste der Bereiche von links nach rechts. Bereiche ohne id werden angelegt,
-- Bereiche, die in der Liste fehlen, gelöscht. Fehlt ledwall_areas, bleiben die
-- Bereiche unberührt; eine neue Seite bekommt dann einen leeren Textbereich.
CREATE OR REPLACE FUNCTION ledwall_page_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $BODY$
DECLARE
    v_page_id integer := COALESCE(NULLIF(p->>'id', '')::integer, 0);
    v_device_id integer;
    v_area jsonb;
    v_area_id integer;
    v_sortkey integer := 0;
    v_keep integer[] := '{}';
    v_areas jsonb := p->'ledwall_areas';
BEGIN
    IF v_page_id = 0 THEN
        INSERT INTO ledwall_pages (ledwall_device_id, sortkey)
        VALUES ((p->>'ledwall_device_id')::integer,
                (SELECT COALESCE(MAX(sortkey), 0) + 1 FROM ledwall_pages
                  WHERE ledwall_device_id = (p->>'ledwall_device_id')::integer))
        RETURNING id INTO v_page_id;
        v_areas := COALESCE(v_areas, '[{}]'::jsonb);
    END IF;

    UPDATE ledwall_pages
       SET name = COALESCE(p->>'name', ''),
           active = COALESCE((p->>'active')::boolean, true),
           weekdays = CASE WHEN p->>'weekdays' ~ '^[01]{7}$' THEN p->>'weekdays' ELSE '1111111' END,
           time_from = NULLIF(p->>'time_from', '')::time,
           time_to = NULLIF(p->>'time_to', '')::time,
           date_from = NULLIF(p->>'date_from', '')::date,
           date_to = NULLIF(p->>'date_to', '')::date,
           border = CASE WHEN p->>'border' IN ('static', 'rotate', 'twinkle') THEN p->>'border' ELSE 'none' END,
           border_color = COALESCE(NULLIF(p->>'border_color', ''), '#ffff00'),
           border_color2 = NULLIF(p->>'border_color2', ''),
           border_width = LEAST(32, GREATEST(1, COALESCE(NULLIF(p->>'border_width', '')::integer, 6))),
           border_speed = LEAST(5, GREATEST(1, COALESCE(NULLIF(p->>'border_speed', '')::integer, 3))),
           mtime = NOW()
     WHERE id = v_page_id
    RETURNING ledwall_device_id INTO v_device_id;

    IF v_device_id IS NULL THEN
        RETURN ledwall_overview();
    END IF;

    IF jsonb_typeof(v_areas) = 'array' THEN
        FOR v_area IN SELECT value FROM jsonb_array_elements(v_areas) LOOP
            v_sortkey := v_sortkey + 1;
            SELECT a.id INTO v_area_id FROM ledwall_areas a
             WHERE a.id = COALESCE(NULLIF(v_area->>'id', '')::integer, 0) AND a.ledwall_page_id = v_page_id;
            IF v_area_id IS NULL THEN
                INSERT INTO ledwall_areas (ledwall_page_id) VALUES (v_page_id) RETURNING id INTO v_area_id;
            END IF;
            UPDATE ledwall_areas
               SET sortkey = v_sortkey,
                   width = CASE WHEN NULLIF(v_area->>'width', '') IS NULL THEN NULL
                                ELSE GREATEST(8, (v_area->>'width')::integer) END,
                   kind = CASE WHEN v_area->>'kind' IN ('text', 'image', 'video', 'clock', 'countdown', 'qr')
                               THEN v_area->>'kind' ELSE 'text' END,
                   text = COALESCE(v_area->>'text', ''),
                   color = COALESCE(NULLIF(v_area->>'color', ''), '#ffff00'),
                   color2 = NULLIF(v_area->>'color2', ''),
                   outline = NULLIF(v_area->>'outline', ''),
                   shadow = COALESCE((v_area->>'shadow')::boolean, false),
                   background = NULLIF(v_area->>'background', ''),
                   bold = COALESCE((v_area->>'bold')::boolean, true),
                   align = CASE WHEN v_area->>'align' IN ('left', 'right') THEN v_area->>'align' ELSE 'center' END,
                   font = NULLIF(v_area->>'font', ''),
                   font_size = NULLIF(v_area->>'font_size', '')::integer,
                   motion = CASE WHEN v_area->>'motion' IN ('left', 'right', 'up') THEN v_area->>'motion' ELSE 'none' END,
                   speed = LEAST(5, GREATEST(1, COALESCE(NULLIF(v_area->>'speed', '')::integer, 3))),
                   animation = CASE WHEN v_area->>'animation' IN ('blink', 'pulse', 'rainbow', 'typewriter', 'wave')
                                    THEN v_area->>'animation' ELSE 'none' END,
                   effect_in = LEAST(25, GREATEST(0, COALESCE(NULLIF(v_area->>'effect_in', '')::integer, 0))),
                   effect_out = LEAST(25, GREATEST(0, COALESCE(NULLIF(v_area->>'effect_out', '')::integer, 0))),
                   effect_speed = LEAST(5, GREATEST(1, COALESCE(NULLIF(v_area->>'effect_speed', '')::integer, 3))),
                   hold_seconds = GREATEST(1, COALESCE(NULLIF(v_area->>'hold_seconds', '')::integer, 5)),
                   ledwall_file_id = (SELECT f.id FROM ledwall_files f
                                       WHERE f.id = NULLIF(v_area->>'ledwall_file_id', '')::integer),
                   fit = CASE WHEN v_area->>'fit' IN ('cover', 'stretch') THEN v_area->>'fit' ELSE 'contain' END,
                   style = COALESCE(v_area->>'style', ''),
                   show_date = COALESCE((v_area->>'show_date')::boolean, true),
                   show_weekday = COALESCE((v_area->>'show_weekday')::boolean, true),
                   show_seconds = COALESCE((v_area->>'show_seconds')::boolean, true),
                   countdown_to = NULLIF(v_area->>'countdown_to', '')::timestamp,
                   mtime = NOW()
             WHERE id = v_area_id;
            v_keep := v_keep || v_area_id;
        END LOOP;
        DELETE FROM ledwall_areas WHERE ledwall_page_id = v_page_id AND NOT (id = ANY (v_keep));
    END IF;

    UPDATE ledwall_devices SET changed_at = clock_timestamp() WHERE id = v_device_id;
    RETURN ledwall_overview() || jsonb_build_object('ledwall_page_id', v_page_id);
END;
$BODY$;

CREATE OR REPLACE FUNCTION ledwall_page_delete(p_id integer) RETURNS jsonb LANGUAGE plpgsql AS $BODY$
BEGIN
    UPDATE ledwall_devices SET changed_at = clock_timestamp()
     WHERE id = (SELECT ledwall_device_id FROM ledwall_pages WHERE id = p_id);
    DELETE FROM ledwall_pages WHERE id = p_id;
    RETURN ledwall_overview();
END;
$BODY$;

-- Seite samt Bereichen verdoppeln; die Kopie steht direkt hinter dem Original.
CREATE OR REPLACE FUNCTION ledwall_page_copy(p_id integer) RETURNS jsonb LANGUAGE plpgsql AS $BODY$
DECLARE
    v_page ledwall_pages%ROWTYPE;
    v_new_id integer;
BEGIN
    SELECT * INTO v_page FROM ledwall_pages WHERE id = p_id;
    IF NOT FOUND THEN
        RETURN ledwall_overview();
    END IF;
    UPDATE ledwall_pages SET sortkey = sortkey + 1
     WHERE ledwall_device_id = v_page.ledwall_device_id AND sortkey > v_page.sortkey;
    INSERT INTO ledwall_pages (ledwall_device_id, sortkey, name, active, weekdays, time_from, time_to,
                               date_from, date_to, border, border_color, border_color2, border_width, border_speed)
    VALUES (v_page.ledwall_device_id, v_page.sortkey + 1, v_page.name, v_page.active, v_page.weekdays,
            v_page.time_from, v_page.time_to, v_page.date_from, v_page.date_to,
            v_page.border, v_page.border_color, v_page.border_color2, v_page.border_width, v_page.border_speed)
    RETURNING id INTO v_new_id;
    INSERT INTO ledwall_areas (ledwall_page_id, sortkey, width, kind, text, color, color2, outline, shadow, background,
                               bold, align, font, font_size, motion, speed, animation, effect_in, effect_out,
                               effect_speed, hold_seconds, ledwall_file_id, fit, style, show_date, show_weekday,
                               show_seconds, countdown_to)
    SELECT v_new_id, sortkey, width, kind, text, color, color2, outline, shadow, background,
           bold, align, font, font_size, motion, speed, animation, effect_in, effect_out,
           effect_speed, hold_seconds, ledwall_file_id, fit, style, show_date, show_weekday,
           show_seconds, countdown_to
      FROM ledwall_areas WHERE ledwall_page_id = p_id;
    UPDATE ledwall_devices SET changed_at = clock_timestamp() WHERE id = v_page.ledwall_device_id;
    RETURN ledwall_overview() || jsonb_build_object('ledwall_page_id', v_new_id);
END;
$BODY$;

-- Abspielreihenfolge setzen. p_ids: die Seiten-IDs einer Anzeige in neuer Reihenfolge.
CREATE OR REPLACE FUNCTION ledwall_page_order(p_ids jsonb) RETURNS jsonb LANGUAGE plpgsql AS $BODY$
BEGIN
    UPDATE ledwall_pages t
       SET sortkey = o.ordinality, mtime = NOW()
      FROM jsonb_array_elements_text(p_ids) WITH ORDINALITY AS o(id, ordinality)
     WHERE t.id = o.id::integer;
    UPDATE ledwall_devices SET changed_at = clock_timestamp()
     WHERE id IN (SELECT ledwall_device_id FROM ledwall_pages
                   WHERE id IN (SELECT id::integer FROM jsonb_array_elements_text(p_ids) AS e(id)));
    RETURN ledwall_overview();
END;
$BODY$;

-- Datei in die Mediathek aufnehmen. p: name, kind, filename, width, height,
-- duration, filesize. Liefert den Stand und die ID der neuen Datei.
CREATE OR REPLACE FUNCTION ledwall_file_save(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $BODY$
DECLARE
    v_id integer;
BEGIN
    INSERT INTO ledwall_files (name, kind, filename, width, height, duration, filesize)
    VALUES (p->>'name', p->>'kind', p->>'filename', NULLIF(p->>'width', '')::integer,
            NULLIF(p->>'height', '')::integer, NULLIF(p->>'duration', '')::numeric,
            NULLIF(p->>'filesize', '')::bigint)
    RETURNING id INTO v_id;
    RETURN ledwall_overview() || jsonb_build_object('ledwall_file_id', v_id);
END;
$BODY$;

-- Datei aus der Mediathek löschen. Bereiche, die sie zeigen, verlieren ihren
-- Inhalt; ihre Anzeigen gelten als geändert. Liefert den Stand und den Namen
-- der Datei im Datenverzeichnis, damit sie dort entfernt werden kann.
CREATE OR REPLACE FUNCTION ledwall_file_delete(p_id integer) RETURNS jsonb LANGUAGE plpgsql AS $BODY$
DECLARE
    v_filename text;
BEGIN
    UPDATE ledwall_devices SET changed_at = clock_timestamp()
     WHERE id IN (SELECT p.ledwall_device_id FROM ledwall_pages p
                    JOIN ledwall_areas a ON a.ledwall_page_id = p.id
                   WHERE a.ledwall_file_id = p_id);
    DELETE FROM ledwall_files WHERE id = p_id RETURNING filename INTO v_filename;
    RETURN ledwall_overview() || jsonb_build_object('filename', v_filename);
END;
$BODY$;

-- Was auf die Anzeige gehört: die aktiven Seiten in Abspielreihenfolge mit
-- ihren Bereichen (samt Lage und Datei), dazu die Angaben der Anzeige, die die
-- Übertragung braucht. Bereiche ohne Inhalt bleiben schwarz; Seiten, auf denen
-- kein Bereich einen Inhalt hat, entfallen. Mit p_page_id nur diese eine Seite,
-- auch wenn sie nicht aktiv ist (Vorschau). read_at ist der Zeitpunkt des
-- Lesens; er wird nach der Übertragung als sent_at vermerkt, damit eine
-- Änderung während des Sendens als ungesendet erkennbar bleibt.
CREATE OR REPLACE FUNCTION ledwall_program(p_device_id integer, p_page_id integer DEFAULT NULL) RETURNS jsonb LANGUAGE sql AS $BODY$
    WITH area AS (
        SELECT a.*, l.x, l.px_width,
               f.kind AS file_kind, f.filename AS file_filename, f.width AS file_width,
               f.height AS file_height, f.duration AS file_duration,
               (a.kind = 'clock'
                OR (a.kind = 'countdown' AND a.countdown_to IS NOT NULL)
                OR (a.kind IN ('text', 'qr') AND btrim(a.text) <> '')
                OR (a.kind IN ('image', 'video') AND f.id IS NOT NULL)) AS filled
          FROM ledwall_areas a
          JOIN ledwall_area_layout() l ON l.id = a.id
          LEFT JOIN ledwall_files f ON f.id = a.ledwall_file_id
    )
    SELECT jsonb_build_object(
        'id', d.id,
        'read_at', clock_timestamp()::timestamp,
        'host', d.host,
        'model', d.model,
        'width', d.width,
        'height', d.height,
        'ledwall_pages', COALESCE((
            SELECT jsonb_agg((to_jsonb(p) - 'itime' - 'mtime') || jsonb_build_object(
                'ledwall_areas', (
                    SELECT jsonb_agg(to_jsonb(a) - 'itime' - 'mtime' ORDER BY a.sortkey, a.id)
                      FROM area a
                     WHERE a.ledwall_page_id = p.id AND a.px_width > 0
                )
            ) ORDER BY p.sortkey, p.id)
            FROM ledwall_pages p
            WHERE p.ledwall_device_id = d.id
              AND (CASE WHEN p_page_id IS NULL THEN p.active ELSE p.id = p_page_id END)
              AND EXISTS (SELECT 1 FROM area a WHERE a.ledwall_page_id = p.id AND a.filled AND a.px_width > 0)
        ), '[]'::jsonb)
    )
    FROM ledwall_devices d
    WHERE d.id = p_device_id
$BODY$;

-- Anzeige als geändert vermerken: auf ihr läuft nicht mehr der gesendete Stand
-- (Testbilder oder eine einzelne Seite zum Ausprobieren).
CREATE OR REPLACE FUNCTION ledwall_device_changed(p_id integer) RETURNS jsonb LANGUAGE plpgsql AS $BODY$
BEGIN
    UPDATE ledwall_devices SET changed_at = clock_timestamp() WHERE id = p_id;
    RETURN ledwall_overview();
END;
$BODY$;

-- Erfolgreiche Übertragung vermerken. p_read_at: read_at aus ledwall_program,
-- also der Stand der Seiten, der jetzt auf der Anzeige läuft.
CREATE OR REPLACE FUNCTION ledwall_device_sent(p_id integer, p_read_at timestamp) RETURNS jsonb LANGUAGE plpgsql AS $BODY$
BEGIN
    UPDATE ledwall_devices SET sent_at = p_read_at WHERE id = p_id;
    RETURN ledwall_overview();
END;
$BODY$;
