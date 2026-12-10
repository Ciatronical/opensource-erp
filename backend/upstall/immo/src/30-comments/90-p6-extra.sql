COMMENT ON TABLE unit_aliases_immo IS 'Immo: Zuordnung von Einheitenkürzeln aus E-Rechnungen (UN/ECE-Codes, Schreibweisen) zu Einheit oder Abrechnungsintervall; Grundlage der Einordnung von Rechnungspositionen in Arbeitspreis und Grundpreis';
COMMENT ON COLUMN unit_aliases_immo.alias IS 'Kürzel in Kleinschreibung, wie es in der Rechnung steht';
COMMENT ON COLUMN unit_aliases_immo.measure_unit_code IS 'Einheit (measure_units_immo), wenn das Kürzel eine Mengeneinheit bezeichnet';
COMMENT ON COLUMN unit_aliases_immo.interval_code IS 'Abrechnungsintervall (billing_intervals_immo), wenn das Kürzel einen Zeitraum bezeichnet (Jahr, Monat), also einen Grundpreis';
COMMENT ON COLUMN unit_aliases_immo.source IS 'Quelle der Zuordnung (zum Beispiel UN/ECE Recommendation 20)';
COMMENT ON COLUMN unit_aliases_immo.note IS 'Anmerkung';
COMMENT ON COLUMN unit_aliases_immo.is_system IS 'Systemzeile (wird vom Update gepflegt) oder vom Kunden angelegt';
COMMENT ON COLUMN unit_aliases_immo.active IS 'false = Kürzel wird nicht mehr verwendet';

COMMENT ON TABLE receipt_rule_params_immo IS 'Immo: Rechenparameter der Zugangsregeln (Ankerzeitpunkt, Werktage nach dem Anker, Uhrzeit ab der ein Tag nicht mehr zählt); die Zugangsberechnung liest nur diese Daten';
COMMENT ON COLUMN receipt_rule_params_immo.rule_code IS 'Zugangsregel (receipt_rules_immo)';
COMMENT ON COLUMN receipt_rule_params_immo.anchor_code IS 'Ankerzeitpunkt: none = kein Zugang belegbar, sent_at = Absendung, delivered_at = Zustellung laut Beleg, override = Datum aus dem Nachweis (Zeuge, Protokoll), delivered_or_override = Nachweisdatum, sonst Zustellung';
COMMENT ON COLUMN receipt_rule_params_immo.working_days IS 'Werktage nach dem Anker (0 = am Tag des Ankers)';
COMMENT ON COLUMN receipt_rule_params_immo.cutoff_hour IS 'Uhrzeit (Stunde), ab der ein Anker zählt, als wäre er am nächsten Werktag erfolgt; leer = keine Grenze';
COMMENT ON COLUMN receipt_rule_params_immo.note IS 'Anmerkung (Quelle, Rechtsstand)';
COMMENT ON COLUMN receipt_rule_params_immo.is_system IS 'Systemzeile (wird vom Update gepflegt) oder vom Kunden angelegt';

COMMENT ON TABLE receipt_anchors_immo IS 'Immo: Ankerzeitpunkte der Zugangsberechnung (Absendung, Zustellung, Nachweisdatum)';
COMMENT ON COLUMN receipt_anchors_immo.code IS 'Schlüssel des Ankers';
COMMENT ON COLUMN receipt_anchors_immo.name IS 'Bezeichnung';
COMMENT ON COLUMN receipt_anchors_immo.sort IS 'Reihenfolge';
COMMENT ON COLUMN receipt_anchors_immo.active IS 'false = nicht mehr wählbar';
COMMENT ON COLUMN receipt_anchors_immo.is_system IS 'Systemzeile (wird vom Update gepflegt)';
