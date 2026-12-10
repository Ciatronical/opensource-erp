-- Bereich 90-p6-extra: Ergänzung des Pakets Dokumente und KI (Bereich 40)

-- Einheitenkürzel aus Rechnungsdateien (UN/ECE-Codes wie KWH, MTQ, ANN, MON, DAY) auf Einheit oder Abrechnungsintervall abbilden.
-- Daten statt Code: neue Kürzel trägt der Kunde ein, ohne dass eine Funktion geändert wird.
CREATE TABLE IF NOT EXISTS unit_aliases_immo (
    alias text PRIMARY KEY,
    measure_unit_code text REFERENCES measure_units_immo (code) ON DELETE RESTRICT,
    interval_code text REFERENCES billing_intervals_immo (code) ON DELETE RESTRICT,
    source text,
    note text,
    is_system boolean DEFAULT false,
    active boolean DEFAULT true,
    CONSTRAINT chk_unit_aliases_immo_target CHECK (num_nonnulls(measure_unit_code, interval_code) = 1)
);

-- Rechenparameter der Zugangsregeln (receipt_rules_immo): Ankerzeitpunkt und Werktage als Daten, nicht im Code.
-- Die Regeln selbst sind Kataloge; wer eine Regel anders rechnen will, ändert hier die Zeile (Rechtsstand prüfen).
CREATE TABLE IF NOT EXISTS receipt_anchors_immo (
    code text PRIMARY KEY,
    name text NOT NULL,
    sort integer DEFAULT 0,
    active boolean DEFAULT true,
    is_system boolean DEFAULT false
);

CREATE TABLE IF NOT EXISTS receipt_rule_params_immo (
    rule_code text PRIMARY KEY REFERENCES receipt_rules_immo (code) ON DELETE CASCADE,
    anchor_code text NOT NULL DEFAULT 'delivered_at' REFERENCES receipt_anchors_immo (code) ON DELETE RESTRICT,
    working_days integer NOT NULL DEFAULT 0,
    cutoff_hour integer,
    note text,
    is_system boolean DEFAULT false,
    CONSTRAINT chk_receipt_rule_params_immo_days CHECK (working_days >= 0 AND (cutoff_hour IS NULL OR cutoff_hour BETWEEN 0 AND 23))
);
