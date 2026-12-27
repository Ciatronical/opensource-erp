<?php
require_once __DIR__.'/../lib/kontenrahmen.php';  // kassenkontoBedingung()
require_once __DIR__.'/../lib/license.php';       // serviceLicenseStripKeys()
/**
 * Lädt die komplette Company-Config ohne Session-Reload und CV-Daten.
 * Wird nach Config-Mutationen aufgerufen statt restoreSession().
 *
 * @testdata {}
 */
function getCompanyConfig($data) {
    $auth = DbhAuth::begin();
    $auth->fetchSessionData();
    $login = pg_escape_string($auth->getLogin());
    $db = DbhCompany::begin();

    // Übergangslösung Rollout: siehe extensionsSelectSql()
    $extensionsSelect = extensionsSelectSql($db, true);
    $portalWebsites = portalWebsitesSelectSql($db);
    // Kassenkonten: dort vergibt die Kasse die Belegnummer, das Belegfeld ist gesperrt
    $kassenkonto = kassenkontoBedingung('chart');

    $query = <<<SQL
        SELECT json_build_object(
            'company_config', (
                SELECT json_build_object(
                    'extensions', {$extensionsSelect},
                    'portal_websites', {$portalWebsites},
                    -- 'features' ist der alte Schlüssel: noch geladene Frontend-Bundles
                    -- lesen ihn, bis der Benutzer die Seite neu lädt. Entfällt im
                    -- Release nach dem Rollout.
                    'features', {$extensionsSelect},
                    'defaults', (
                        SELECT row_to_json(config)
                        FROM (SELECT * FROM defaults) AS config
                    ),
                    'defaults_oserp', (
                        -- aag_online_token* sind serverseitiger Token-Cache, nie an Clients ausliefern
                        --
                        -- shop_paypal_secret und shop_public_key ebenso: mit ihnen liessen
                        -- sich Zahlungen abwickeln bzw. der oeffentliche Shop-Zugang
                        -- uebernehmen. shop_hugocms_key oeffnet den Bau der Webseite
                        -- in HugoCMS. Der Einstellungen-Tab zeigt sie deshalb leer an;
                        -- cleanData() im Frontend uebergeht leere Felder, ein leer
                        -- gelassenes Feld laesst den gespeicherten Wert also unangetastet.
                        --
                        -- ebay_client_secret und ebay_refresh_token geben Zugriff auf das
                        -- eBay-Verkaeuferkonto, ebay_access_token* ist der Token-Cache
                        -- dazu (dev/shop-verkaufskanaele.md, Schritt 5).
                        SELECT json_object_agg(key, value) FROM defaults_oserp
                        WHERE key NOT IN ('aag_online_token', 'aag_online_token_exp',
                                          'shop_paypal_live_secret', 'shop_paypal_sandbox_secret',
                                          'shop_public_key', 'shop_hugocms_key',
                                          'ebay_client_secret', 'ebay_refresh_token',
                                          'ebay_access_token', 'ebay_access_token_exp')
                    ),
                    'business_types', (
                        SELECT json_agg(business) FROM (SELECT * FROM business) AS business
                    ),
                    'delivery_terms', (
                        SELECT json_agg(delivery) FROM (SELECT * FROM delivery_terms) AS delivery
                    ),
                    'currencies', (
                        SELECT json_agg(currency) FROM (SELECT * FROM currencies) AS currency
                    ),
                    'languages', (
                        SELECT json_agg(language)
                        FROM (SELECT * FROM language WHERE obsolete = false ORDER BY id ASC) AS language
                    ),
                    'payment_terms', (
                        SELECT json_agg(payment_terms)
                        FROM (SELECT * FROM payment_terms ORDER BY sortkey) AS payment_terms
                    ),
                    'employees', (
                        SELECT json_agg(employees)
                        FROM (
                            SELECT id, name, login
                            FROM employee WHERE deleted = false ORDER BY name ASC
                        ) AS employees
                    ),
                    'tax', (
                        SELECT json_agg(tax)
                        FROM (
                            SELECT
                                t.id, t.taxkey, t.taxdescription, t.rate, t.chart_id,
                                t.chart_categories, t.skonto_sales_chart_id,
                                t.skonto_purchase_chart_id, t.reverse_charge_chart_id,
                                EXISTS(
                                    SELECT 1 FROM acc_trans WHERE tax_id = t.id
                                    UNION
                                    SELECT 1 FROM invoice WHERE tax_id = t.id
                                    UNION
                                    SELECT 1 FROM taxkeys WHERE tax_id = t.id
                                    LIMIT 1
                                ) as used
                            FROM tax t
                            ORDER BY t.taxkey, t.rate, t.taxdescription
                        ) AS tax
                    ),
                    'tax_zones', (
                        SELECT json_agg(tax_zones)
                        FROM (
                            SELECT
                                tz.id, tz.description, tz.obsolete, tz.sortkey,
                                EXISTS(
                                    SELECT 1 FROM customer WHERE taxzone_id = tz.id
                                    UNION ALL SELECT 1 FROM vendor WHERE taxzone_id = tz.id
                                    UNION ALL SELECT 1 FROM ar WHERE taxzone_id = tz.id
                                    UNION ALL SELECT 1 FROM ap WHERE taxzone_id = tz.id
                                    UNION ALL SELECT 1 FROM oe WHERE taxzone_id = tz.id
                                    UNION ALL SELECT 1 FROM delivery_orders WHERE taxzone_id = tz.id
                                    LIMIT 1
                                ) as used
                            FROM tax_zones tz
                            WHERE tz.obsolete = false
                            ORDER BY tz.sortkey
                        ) AS tax_zones
                    ),
                    'taxzone_charts', (
                        SELECT json_agg(taxzone_charts)
                        FROM (SELECT * FROM taxzone_charts) AS taxzone_charts
                    ),
                    'chart', (
                        SELECT json_agg(chart)
                        FROM (SELECT * FROM chart ORDER BY accno) AS chart
                    ),
                    'buchungsgruppen', (
                        SELECT json_agg(buchungsgruppen)
                        FROM (
                            SELECT bg.*, COUNT(p.id) > 0 as used
                            FROM buchungsgruppen bg
                            LEFT JOIN parts p ON p.buchungsgruppen_id = bg.id
                            WHERE bg.obsolete = false
                            GROUP BY bg.id, bg.description, bg.inventory_accno_id, bg.sortkey, bg.obsolete
                            ORDER BY bg.sortkey, bg.id
                        ) AS buchungsgruppen
                    ),
                    'pricegroups', (
                        SELECT json_agg(pricegroups)
                        FROM (SELECT * FROM pricegroup WHERE obsolete = false ORDER BY sortkey) AS pricegroups
                    ),
                    'department', (
                        SELECT json_agg(department) FROM (SELECT * FROM department) AS department
                    ),
                    'printers', (
                        SELECT json_agg(printers) FROM (SELECT p.*, COALESCE(pe.hide_factura, false) AS hide_factura FROM printers p LEFT JOIN printers_ext pe ON pe.printer_id = p.id) AS printers
                    ),
                    'generic_translations', (
                        SELECT json_agg(generic_translations)
                        FROM (SELECT * FROM generic_translations) AS generic_translations
                    ),
                    'payment_acc', (
                        SELECT json_agg(payment_acc ORDER BY accno)
                        FROM (
                            SELECT id, accno, description, {$kassenkonto} AS is_cash
                            FROM chart WHERE link LIKE '%AP_paid%'
                        ) AS payment_acc
                    ),
                    'company_employee_config', (
                        SELECT json_object_agg(key, value)
                        FROM employee_config_oserp
                        WHERE employee_id = (SELECT id FROM employee WHERE login = '$login')
                          AND key NOT IN ('signature', 'email_password')
                    ),
                    'part_classifications', (
                        SELECT json_agg(part_classifications)
                        FROM (SELECT * FROM part_classifications ORDER BY id ASC) AS part_classifications
                    ),
                    'units', (
                        SELECT json_agg(units) FROM (SELECT * FROM units ORDER BY id ASC) AS units
                    ),
                    'warehouse', (
                        SELECT json_agg(warehouse) FROM (SELECT * FROM warehouse ORDER BY id ASC) AS warehouse
                    ),
                    'bin', (
                        SELECT json_agg(bin) FROM (SELECT * FROM bin ORDER BY id ASC) AS bin
                    ),
                    'bank_accounts', (
                        SELECT json_agg(bank_accounts)
                        FROM (
                            SELECT
                                ba.id, ba.account_number, ba.bank_code, ba.iban, ba.bic,
                                ba.bank, ba.name, ba.chart_id, ba.reconciliation_starting_date,
                                ba.reconciliation_starting_balance, ba.use_with_bank_import,
                                ba.use_for_zugferd, ba.use_for_qrbill, ba.qr_iban, ba.bank_account_id,
                                EXISTS(
                                    SELECT 1 FROM bank_transactions WHERE CAST(bank_account_id AS text) = CAST(ba.id AS text)
                                    UNION
                                    SELECT 1 FROM reconciliation_links WHERE bank_transaction_id IN (
                                        SELECT id FROM bank_transactions WHERE CAST(bank_account_id AS text) = CAST(ba.id AS text)
                                    )
                                    LIMIT 1
                                ) as used
                            FROM bank_accounts ba
                            ORDER BY ba.sortkey, ba.name
                        ) AS bank_accounts
                    ),
                    'whatsapp_templates', (
                        SELECT COALESCE(json_agg(wa_tpl), '[]'::json)
                        FROM (
                            SELECT id, display_name
                            FROM whatsapp_templates
                            ORDER BY template_type, display_name
                        ) AS wa_tpl
                    )
                )
            )
        ) AS result
    SQL;

    $row = $db->get($query);
    $decoded = json_decode($row, true);
    // get() liefert {"success": true, "payload": {"result": {...}}}
    // payload.result enthält unser json_build_object mit 'company_config'
    $result = $decoded['payload']['result'] ?? [];
    // Grenzen des PHP-Servers (kein DB-Wissen): der E-Mail-Dialog kappt damit
    // die Anhanggröße, weil ein größerer JSON-Request von PHP verworfen würde.
    if (isset($result['company_config'])) {
        $result['company_config']['php_limits'] = [
            'post_max_size' => iniBytes((string)ini_get('post_max_size'))
        ];
    }
    resultInfo(true, '', $result);
}

/**
 * Lädt die Firmenkonfiguration (defaults + defaults_oserp) frisch aus der DB
 *
 * @param array $data (keine Parameter benötigt)
 * @testdata {}
 */
function getDefaults($data) {
    try {
        $db = DbhCompany::begin();

        // Zurueckgehaltene Werte: aag_online_token* und ebay_access_token*
        // sind serverseitiger Token-Cache, die Shop-Geheimnisse wuerden
        // ausreichen, um Zahlungen abzuwickeln oder den oeffentlichen
        // Shop-Zugang zu uebernehmen, die eBay-Geheimnisse das
        // Verkaeuferkonto. Sie gehen auch dann nicht an den Client, wenn die
        // Oberflaeche sie ohnehin leer anzeigen wuerde.
        //
        // Damit die Oberflaeche "hinterlegt, leer lassen zum Behalten" von
        // "noch nichts gesetzt" unterscheiden kann, kommt stattdessen je
        // Geheimnis ein Wahrheitswert mit. Die Liste steht nur hier — die
        // Oberflaeche muss nicht wissen, welche Felder Geheimnisse sind.
        $result = $db->getOne(
            "SELECT
                (SELECT row_to_json(d) FROM defaults d LIMIT 1) AS defaults,
                (SELECT COALESCE(json_object_agg(key, value), '{}') FROM defaults_oserp
                    WHERE key NOT IN ('aag_online_token', 'aag_online_token_exp',
                                      'shop_paypal_live_secret', 'shop_paypal_sandbox_secret',
                                      'shop_public_key', 'shop_hugocms_key',
                                      'ebay_client_secret', 'ebay_refresh_token',
                                      'ebay_access_token', 'ebay_access_token_exp')) AS defaults_oserp,
                (SELECT json_object_agg(k.key, EXISTS (
                            SELECT 1 FROM defaults_oserp d
                             WHERE d.key = k.key AND btrim(COALESCE(d.value, '')) <> ''))
                   FROM (VALUES ('shop_public_key'),
                                ('shop_paypal_live_secret'),
                                ('shop_paypal_sandbox_secret'),
                                ('shop_hugocms_key'),
                                ('ebay_client_secret'),
                                ('ebay_refresh_token')) AS k(key)) AS defaults_oserp_secrets,
                (SELECT COUNT(*) FROM periodic_invoices_configs c
                  WHERE c.active AND NOT COALESCE(c.terminated, false)
                    AND (c.end_date IS NULL OR c.end_date >= CURRENT_DATE
                         OR COALESCE(c.extend_automatically_by, 0) > 0)) AS recurring_active"
        );

        $defaults = json_decode($result['defaults'] ?? '{}', true) ?: [];
        $defaults_oserp = json_decode($result['defaults_oserp'] ?? '{}', true) ?: [];
        $geheimnisse = json_decode($result['defaults_oserp_secrets'] ?? '{}', true) ?: [];

        resultInfo(true, '', ['results' => [
            'defaults' => $defaults,
            'defaults_oserp' => $defaults_oserp,
            'defaults_oserp_secrets' => $geheimnisse,
            // Laufende wiederkehrende Abrechnungen: der Features-Reiter sagt beim
            // Abschalten, dass sie weiterlaufen — ohne zweite Abfrage.
            'recurring_active' => (int)($result['recurring_active'] ?? 0),
        ]]);
    } catch (Exception $e) {
        resultInfo(false, 'DATABASE_ERROR', $e->getMessage());
        // writeLog("getDefaults Error: " . $e->getMessage());
    }
}

/**
 * Speichert die Firmenkonfiguration (defaults)
 *
 * Leere Werte stehen nicht in 'data' und 'crmData': Was der Benutzer geleert
 * hat, nennen 'cleared' und 'crmCleared' ausdrücklich. So löscht ein Feld, das
 * die Ansicht nur nicht kennt, nie einen gespeicherten Wert.
 *
 * @param array    $data['data']       Werte der Tabelle defaults (Spalte => Wert)
 * @param array    $data['crmData']    Werte der Tabelle defaults_oserp (Schlüssel => Wert)
 * @param string[] $data['cleared']    Geleerte Spalten der Tabelle defaults
 * @param string[] $data['crmCleared'] Geleerte Schlüssel der Tabelle defaults_oserp
 * @return void
 * @testdata {"data": {}, "crmData": {}, "cleared": [], "crmCleared": []}
 */
function saveDefaults($data) {
    try {
        // Hole die defaults-Daten aus dem 'data' Key
        $defaults = $data['data'] ?? [];

        // Hole die CRM-Daten aus dem 'crmData' Key — ohne die Schlüssel des
        // Servicevertrags, die schreibt nur saveServiceLicense()
        $crmData = serviceLicenseStripKeys($data['crmData'] ?? []);
        $cleared = array_values(array_filter((array)($data['cleared'] ?? []), 'is_string'));
        $crmCleared = array_keys(serviceLicenseStripKeys(
            array_fill_keys(array_filter((array)($data['crmCleared'] ?? []), 'is_string'), '')
        ));

        // Verbindung zur Firmendatenbank
        $db = DbhCompany::begin();

        // Gruppen, an denen Rechte hängen, ändert nur ein Systemadministrator —
        // auch das Leeren ist eine Änderung
        if (rightsGroupChangeDenied($db, $crmData + array_fill_keys($crmCleared, ''))) {
            return;
        }

        // Faktura-Nummernkreise: Dürfen nie auf einen kleineren Wert zurückgesetzt werden,
        // da sie gesetzlich fortlaufend sein müssen und nicht manuell änderbar sind.
        $protectedNumberRangeFields = [
            'invnumber', 'cnnumber',
            'soinumber', 'pqinumber', 'sonumber', 'ponumber', 'pocnumber',
            'sqnumber', 'rfqnumber', 'sdonumber', 'pdonumber', 'sudonumber',
            'rdonumber', 's_reclamation_record_number', 'p_reclamation_record_number',
            'donumber'
        ];

        // Stammdaten-Nummernkreise: Frei setzbar, da nextFreeNumber() beim Vergeben
        // Kollisionen automatisch verhindert.
        $freeNumberRangeFields = [
            'customernumber', 'vendornumber',
            'articlenumber', 'servicenumber', 'assemblynumber', 'assortmentnumber',
            // Briefe (kivitendo letternumber, Spalte ist integer): frei setzbar,
            // die nächste Briefnummer ist Zähler + 1
            'letternumber'
        ];

        // 1. Speichere DEFAULTS (horizontale Speicherung in 'defaults' Tabelle)
        if (!empty($defaults)) {
            // Nummernkreise aus den normalen Defaults herausnehmen
            $protectedData = [];
            $freeData = [];
            foreach ($protectedNumberRangeFields as $field) {
                if (array_key_exists($field, $defaults)) {
                    $protectedData[$field] = $defaults[$field];
                    unset($defaults[$field]);
                }
            }
            foreach ($freeNumberRangeFields as $field) {
                if (array_key_exists($field, $defaults)) {
                    $freeData[$field] = $defaults[$field];
                    unset($defaults[$field]);
                }
            }

            // Normale Felder speichern
            $excludeFields = ['id', 'itime', 'mtime'];
            if (!empty($defaults)) {
                $db->updateRow('defaults', $defaults, $excludeFields);
            }

            // Geschützte Nummernkreise mit GREATEST() speichern — nie runterzählen
            if (!empty($protectedData)) {
                $setClauses = [];
                $params = [];
                foreach ($protectedData as $field => $value) {
                    $setClauses[] = "$field = GREATEST(COALESCE($field::bigint, 0), :$field::bigint)::text";
                    $params[":$field"] = (string)$value;
                }
                $sql = "UPDATE defaults SET " . implode(', ', $setClauses);
                $db->execute($sql, $params);
            }

            // Freie Nummernkreise direkt speichern — Wert frei wählbar
            if (!empty($freeData)) {
                $setClauses = [];
                $params = [];
                foreach ($freeData as $field => $value) {
                    // letternumber ist in kivitendo eine integer-Spalte: leer = NULL
                    $setClauses[] = $field === 'letternumber'
                        ? "$field = NULLIF(:$field, '')::int"
                        : "$field = :$field";
                    $params[":$field"] = (string)$value;
                }
                $sql = "UPDATE defaults SET " . implode(', ', $setClauses);
                $db->execute($sql, $params);
            }
        }

        // 2. Speichere CRM-DEFAULTS (vertikale Speicherung in 'defaults_oserp' Tabelle)
        // UPSERT: Vorhandene Einträge aktualisieren, neue einfügen — nie löschen!
        //
        // ACHTUNG: Kein Batch-UPSERT mit ARRAY[?,?,...] und array_merge($keys, $values)!
        // bindTypedParams() iteriert den $params-Array per Key (0-basiert), PDO-?-Platzhalter
        // sind aber 1-basiert — Index 0 wird ignoriert, der letzte ? bleibt ungebunden
        // → PDOException → Config wird nie gespeichert. (Regressions-Commit: 91a5cab)
        // Einstellungen und Reverse Charge in einer Transaktion: scheitert
        // reverse_charge_set(), darf der Schalter nicht trotzdem als „an"
        // gespeichert bleiben.
        $db->beginTransaction();
        $inTx = true;
        _clearDefaults($db, array_diff($cleared, $protectedNumberRangeFields, $freeNumberRangeFields));
        _clearDefaultsOserp($db, $crmCleared);
        foreach ($crmData as $key => $value) {
            $v = is_bool($value) ? ($value ? '1' : '0') : (string)$value;
            $db->execute(
                "INSERT INTO defaults_oserp (key, value) VALUES (:key, :value)
                 ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, mtime = now()",
                [':key' => $key, ':value' => $v]
            );
        }

        // Reverse Charge (§ 13b UStG): der Schalter zieht Steuerzone, Konten-
        // zuordnung und UStVA-Kennzahl nach — alles in der SQL-Funktion
        // reverse_charge_set() (idempotent, siehe Upstall crm). Die Zone kommt
        // zurück, damit die Oberfläche die Steuerzonen im Store nachlädt.
        $reverseCharge = null;
        if (array_key_exists('feature_reverse_charge', $crmData)) {
            $on  = in_array($crmData['feature_reverse_charge'], [true, 'true', '1', 1], true);
            $row = $db->getOne("SELECT reverse_charge_set(:on) AS result", [':on' => $on ? 't' : 'f']);
            $reverseCharge = json_decode($row['result'] ?? 'null', true);
        }
        $db->commit();
        $inTx = false;

        // Erfolgsantwort
        resultInfo(true, 'Firmenkonfiguration erfolgreich gespeichert', ['reverse_charge' => $reverseCharge]);

    } catch (PDOException $e) {
        if (!empty($inTx)) $db->rollBack();
        resultInfo(false, 'DATABASE_ERROR', $e->getMessage());
        // writeLog("saveDefaults PDO Error: " . $e->getMessage());
    } catch (Exception $e) {
        if (!empty($inTx)) $db->rollBack();
        resultInfo(false, 'INTERNAL_ERROR', $e->getMessage());
        // writeLog("saveDefaults Error: " . $e->getMessage());
    }
}

/**
 * Leert Spalten der Tabelle defaults: Text wird leer, alles andere NULL.
 *
 * Pflichtspalten (NOT NULL, etwa Währung und Forderungskonto) bleiben, wie sie
 * sind; die Oberfläche setzt solche Felder selbst zurück.
 * Die Spaltennamen im UPDATE stammen aus dem Datenbankkatalog, nicht aus der Anfrage.
 *
 * @param object   $db      Firmen-Datenbank
 * @param string[] $columns Spaltennamen
 * @return void
 */
function _clearDefaults($db, array $columns): void {
    if (!$columns) {
        return;
    }
    $row = $db->getOne(
        "SELECT string_agg(format(CASE WHEN data_type IN ('text', 'character varying') THEN '%I = ''''' ELSE '%I = NULL' END, column_name), ', ') AS assignments
           FROM information_schema.columns
          WHERE table_schema = 'public' AND table_name = 'defaults'
            AND is_nullable = 'YES' AND data_type <> 'boolean'
            AND column_name NOT IN ('id', 'itime', 'mtime')
            AND column_name IN (SELECT jsonb_array_elements_text(CAST(:columns AS jsonb)))",
        [':columns' => json_encode(array_values($columns))]
    );
    if (!empty($row['assignments'])) {
        $db->execute('UPDATE defaults SET ' . $row['assignments'], []);
    }
}

/**
 * Leert Einstellungen der Tabelle defaults_oserp
 *
 * NULL statt '' oder DELETE: Die Vorgaben im Code greifen damit wie bei einer nie
 * gesetzten Einstellung (COALESCE, ??), ein Datenbank-Update trägt keinen Startwert
 * nach (ON CONFLICT DO NOTHING), und der Trigger des Shops bemerkt die Änderung.
 *
 * @param object   $db   Firmen-Datenbank
 * @param string[] $keys Schlüssel
 * @return void
 */
function _clearDefaultsOserp($db, array $keys): void {
    if (!$keys) {
        return;
    }
    $db->execute(
        "UPDATE defaults_oserp SET value = NULL, mtime = now()
          WHERE value IS NOT NULL AND key IN (SELECT jsonb_array_elements_text(CAST(:keys AS jsonb)))",
        [':keys' => json_encode($keys)]
    );
}

/**
 * Setzt den Standard-Stundensatz samt Bezugseinheit und überträgt ihn als
 * Verkaufspreis auf alle gültigen Dienstleistungen mit dieser Einheit.
 *
 * Satz:    defaults.customer_hourly_rate (kivitendo-Spalte; kivitendo nutzt sie
 *          nur als Vorbelegung neuer Kunden)
 * Einheit: defaults_oserp.hourly_rate_unit — muss eine Dienstleistungs-Einheit
 *          aus der units-Tabelle sein, sonst wird nichts geändert.
 *
 * @param float  $data['rate'] Stundensatz netto
 * @param string $data['unit'] Dienstleistungs-Einheit (units.name, type = service)
 * @testdata {"rate": 75, "unit": "Std"}
 */
function applyHourlyRateToServices($data) {
    $rate = (float)str_replace(',', '.', (string)($data['rate'] ?? 0));
    $unit = trim((string)($data['unit'] ?? ''));
    if ($rate <= 0) {
        resultInfo(false, 'INVALID_RATE', 'Stundensatz muss größer als 0 sein');
        return;
    }
    if ($unit === '') {
        resultInfo(false, 'INVALID_UNIT', 'Einheit fehlt');
        return;
    }
    try {
        $db = DbhCompany::begin();
        $row = $db->getOne(
            "WITH u AS (
                 SELECT name FROM units WHERE name = :unit AND type = 'service'
             ),
             d AS (
                 UPDATE defaults SET customer_hourly_rate = :rate WHERE EXISTS (SELECT 1 FROM u)
             ),
             o AS (
                 INSERT INTO defaults_oserp (key, value)
                 SELECT 'hourly_rate_unit', name FROM u
                 ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, mtime = now()
             ),
             p AS (
                 UPDATE parts SET sellprice = :rate, mtime = now()
                 WHERE part_type = 'service' AND NOT obsolete AND unit IN (SELECT name FROM u)
                 RETURNING id
             )
             SELECT json_build_object(
                 'unit_ok', EXISTS (SELECT 1 FROM u),
                 'rate',    :rate::numeric,
                 'unit',    :unit::text,
                 'updated', (SELECT count(*) FROM p)
             ) AS result",
            [':rate' => $rate, ':unit' => $unit]
        );
        $result = json_decode($row['result'], true);
        if (empty($result['unit_ok'])) {
            resultInfo(false, 'INVALID_UNIT', 'Keine Dienstleistungs-Einheit: ' . $unit);
            return;
        }
        unset($result['unit_ok']);
        resultInfo(true, 'Stundensatz übernommen', $result);
    } catch (PDOException $e) {
        resultInfo(false, 'DATABASE_ERROR', $e->getMessage());
    }
}

/**
 * Speichert einen einzelnen defaults_oserp-Wert (Upsert)
 *
 * @param string $data['key'] Config-Schlüssel
 * @param string $data['value'] Config-Wert (leer = löschen)
 * @testdata {"key": "company_logo", "value": "data:image/png;base64,..."}
 */
function saveClientDefault($data) {
    $key = $data['key'] ?? null;
    $value = $data['value'] ?? null;

    if (!$key) {
        resultInfo(false, 'MISSING_KEY', 'Config-Schlüssel fehlt');
        return;
    }

    // Lizenzschlüssel und Testzeitraum schreibt nur saveServiceLicense()
    if (!serviceLicenseStripKeys([$key => $value])) {
        resultInfo(false, 'RESERVED_KEY', 'Dieser Wert wird über den Servicevertrag gepflegt');
        return;
    }

    $db = DbhCompany::begin();

    if (rightsGroupChangeDenied($db, [$key => $value])) {
        return;
    }

    if ($value === null || $value === '') {
        $db->execute("DELETE FROM defaults_oserp WHERE key = :key", [':key' => $key]);
    } else {
        $db->execute(
            "INSERT INTO defaults_oserp (key, value) VALUES (:key, :value)
             ON CONFLICT (key) DO UPDATE SET value = :value_upd, mtime = NOW()",
            [':key' => $key, ':value' => $value, ':value_upd' => $value]
        );
    }

    resultInfo(true, '', ['key' => $key]);
}

/**
 * Speichert einen Employee-Config-Wert (Key/Value)
 *
 * @param string $data['key'] Config-Schlüssel
 * @param string $data['value'] Config-Wert
 * @testdata {"key": "default_printer_id", "value": "1172"}
 */
function saveEmployeeConfig($data) {
    $key = $data['key'] ?? null;
    $value = $data['value'] ?? null;

    if (!$key) {
        resultInfo(false, 'MISSING_KEY', 'Config-Schlüssel fehlt');
        return;
    }

    // Arbeitszeit und Farbe des Werkstattplaners werden nur über den Planer gepflegt
    // (saveMechanicSchedule prüft dort das Recht „darf planen")
    if (in_array($key, ['lxcars_work_schedule', 'lxcars_planner_color'], true)) {
        resultInfo(false, 'NO_PERMISSION', 'Dieser Wert wird im Werkstattplaner gepflegt');
        return;
    }

    // Employee-ID über Session ermitteln
    $auth = DbhAuth::begin();
    $auth->fetchSessionData();
    $login = $auth->getLogin();

    $db = DbhCompany::begin();
    $employee = $db->getOne(
        "SELECT id FROM employee WHERE login = :login",
        [':login' => $login]
    );

    if (!$employee) {
        resultInfo(false, 'EMPLOYEE_NOT_FOUND', 'Mitarbeiter nicht gefunden');
        return;
    }

    $employee_id = $employee['id'];

    $db->execute(
        "INSERT INTO employee_config_oserp (employee_id, key, value, itime)
         VALUES (:employee_id, :key, :value, NOW())
         ON CONFLICT (employee_id, key)
         DO UPDATE SET value = :value_upd, mtime = NOW()",
        [
            ':employee_id' => $employee_id,
            ':key' => $key,
            ':value' => $value,
            ':value_upd' => $value
        ]
    );

    resultInfo(true, '', ['key' => $key, 'value' => $value]);
}

/**
 * Löscht einen Employee-Config-Wert
 *
 * @param string $data['key'] Config-Schlüssel
 * @testdata {"key": "view-history"}
 */
function deleteEmployeeConfig($data) {
    $key = $data['key'] ?? null;

    if (!$key) {
        resultInfo(false, 'MISSING_KEY', 'Config-Schlüssel fehlt');
        return;
    }

    // Arbeitszeit und Farbe des Werkstattplaners werden nur über den Planer gepflegt
    // (saveMechanicSchedule prüft dort das Recht „darf planen")
    if (in_array($key, ['lxcars_work_schedule', 'lxcars_planner_color'], true)) {
        resultInfo(false, 'NO_PERMISSION', 'Dieser Wert wird im Werkstattplaner gepflegt');
        return;
    }

    $auth = DbhAuth::begin();
    $auth->fetchSessionData();
    $login = $auth->getLogin();

    $db = DbhCompany::begin();
    $employee = $db->getOne(
        "SELECT id FROM employee WHERE login = :login",
        [':login' => $login]
    );

    if (!$employee) {
        resultInfo(false, 'EMPLOYEE_NOT_FOUND', 'Mitarbeiter nicht gefunden');
        return;
    }

    $db->execute(
        "DELETE FROM employee_config_oserp WHERE employee_id = :employee_id AND key = :key",
        [':employee_id' => $employee['id'], ':key' => $key]
    );

    resultInfo(true, '', ['key' => $key]);
}
