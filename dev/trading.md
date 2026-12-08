# KI-Trading (Erweiterung `trading`)

Autonomes Handelssystem innerhalb des ERP: Forschungslabor mit virtuellem
Kapital, Backtests, Papierhandel, Risk-Engine und Broker-Anbindung. **Jeder
Mitarbeiter hat sein eigenes Handelssystem** (siehe „Je Mitarbeiter“). Echtgeld
gibt es nur nach ausdrücklicher, dauerhafter Freigabe durch den Mitarbeiter
selbst, und nur für sein eigenes System.

**Gewinne sind nicht garantiert.** Das System sucht Strategien und prüft sie
streng; ob es welche findet, hängt vom Markt ab (siehe „Stand der Forschung“).

Anleitung für Anwender (erste Schritte, Brokerwahl): `docs/features/trading.md`,
im System über den Knopf „Anleitung“ auf der Seite.

## Einschalten

1. Firmenkonfiguration → Funktionen → Erweiterungen → „KI-Trading“ aktivieren.
   Das Schema-Update für diese Firma läuft wie bei jeder Erweiterung.
2. Cron einrichten (ein Eintrag für alle Mandanten; ohne aktive Erweiterung tut
   er nichts):

       * * * * * cd /home/work/opensource-erp && php backend/cli/trading-engine.php >> log/trading-engine.log 2>&1

   Jede Minute: ein ruhiger Lauf dauert rund zwei Sekunden, und läuft noch einer
   (Forschungszyklus), endet der nächste sofort. Der Takt bestimmt, wie schnell
   Nachrichten und Schutzstopps greifen; umgeschichtet wird weiter je Tagesbalken.

3. Benutzermenü (Kopfzeile, oben rechts) → „KI-Trading“, unter „Auswertung“.
   Beim ersten Öffnen entsteht das eigene Handelssystem des Mitarbeiters; ab
   dann bearbeitet es die Engine. Die Kachel auf der Startseite zeigt die
   eigenen Kennzahlen.

Mehr ist für die Simulation nicht nötig: Kursdaten kommen ohne Zugang von der
öffentlichen Binance-Schnittstelle, gehandelt wird auf virtuellen Konten.

## Je Mitarbeiter

Jeder Mitarbeiter hat eigene Strategien, Konten, Orders, Grenzen, Sperren,
Broker-Zugänge, Berichte und eine eigene Echtgeldfreigabe. Gemeinsam sind nur
die Märkte (Instrumente, Kurse, Marktphasen) und die Vorgabewerte.

- **Wer:** `users_trading`. Eingetragen wird ein Mitarbeiter beim ersten
  Öffnen der Seite; die Kachel auf der Startseite allein richtet nichts ein.
  Die Engine arbeitet diese Liste je Lauf ab, gelöschte Mitarbeiter fallen heraus.
- **Trennung in der Datenbank:** jede benutzerbezogene Tabelle trägt
  `employee_id`. Ein Trigger trägt beim Einfügen den Mitarbeiter der DB-Sitzung
  ein (`oserp.employee_id` — setzt `DbhCompany` je Request aus dem Login, die
  Engine je Benutzer über `TradingScope::set`) und macht den Besitzer
  unveränderlich. Ohne Mitarbeiter in der Sitzung wird das Einfügen abgelehnt.
- **Sichten `my_<tabelle>`:** zeigen nur die Zeilen dieses Mitarbeiters
  (`WITH CHECK OPTION`). Der PHP-Code benutzt ausschliesslich diese Sichten —
  eine Abfrage braucht keinen Filter und kann keinen vergessen. Neue Abfragen
  deshalb immer gegen `my_…_trading` schreiben, nie gegen die Tabelle.
  Ausnahme: der Kursabruf über Alpaca nimmt den ältesten aktiven
  Alpaca-Zugang der Firma (nur lesend, läuft ausserhalb eines Benutzers).
- **Grenzen und Einstellungen:** `risk_limits_trading` und `settings_trading`
  sind die Vorgaben der Firma, eigene Werte stehen in `user_limits_trading`
  und `user_settings_trading`; wirksam ist `my_risk_limits_trading` bzw.
  `my_settings_trading` (eigener Wert, sonst Vorgabe). Firmenweit bleibt nur
  die Datenquelle der Kurse (`market_data_source`).
- **Laufzeitzustand:** `state_trading`, Schlüssel `u<employee_id>:…` je
  Mitarbeiter (`TradingState::get/set`), alles andere firmenweit
  (`getGlobal/setGlobal`, z. B. der Herzschlag der Engine).
- **Rechte:** der Mitarbeiter bedient sein System selbst (Grenzen,
  Einstellungen, Broker-Zugänge, Sperren aufheben, Echtgeldfreigabe, Lauf
  anstossen). Systemadministratoren vorbehalten ist nur Firmenweites:
  Instrumente und Datenquelle der Kurse. Ein Administrator sieht und steuert
  die Systeme anderer Mitarbeiter nicht.

## Aufbau

| Baustein | Ort | Aufgabe |
|---|---|---|
| Schema | `backend/upstall/trading/company_schema.sql` | Tabellen `*_trading`, Schutz-Trigger, Grundausstattung |
| Marktdaten | `lib/marketdata.php` | Abruf (Binance, Kraken, Alpaca), Prüfung, Kurspanel |
| Indikatoren, Statistik | `lib/indicators.php`, `lib/stats.php` | SMA/EMA/RSI/ATR …, Deflated Sharpe, Timing-Test |
| Strategie-Engine | `lib/strategies.php` | 8 Familien + Aufsätze, Parameterraum, Abwandlung/Kreuzung |
| Backtesting | `lib/backtest.php` | Simulation mit Gebühren, Slippage, Handelsschwelle |
| Forschung | `lib/research.php` | Zyklus, Endprüfung, Lebenszyklus, Marktphasen, KI-Vorschläge |
| Broker-Adapter | `lib/brokers.php` | Schnittstelle `TradingBroker`; Simulator, Kraken, Alpaca |
| Risk-Engine | `lib/risk.php` | Prüfung jeder Order, Sperren, Überwachung |
| Ordermanagement | `lib/orders.php` | Anlegen, Übermitteln, Abgleich, Verbuchen |
| Portfolio | `lib/portfolio.php` | Konten, Bewertung, Kapitalverteilung |
| Engine | `lib/engine.php`, `backend/cli/trading-engine.php` | Hauptschleife, Not-Aus, Schutzstopps |
| Auswertung | `lib/report.php` | Kennzahlen, Tagesbericht |
| API | `backend/api/trading/trading.php` | Aktionen für das Frontend |
| Frontend | `src/features/trading/` | Ansicht mit Reitern, Diagramme, Startseiten-Kachel |
| Tests | `backend/tests/trading/run.php` | 285 Prüfungen, eigene Wegwerf-Datenbank |

(`lib/` = `backend/api/trading/lib/`)

Alles ausser `trading.php` besteht aus Klassen. Das ist Absicht: der
API-Dispatcher ruft jede benutzerdefinierte *Funktion* auf, deren Name in
`action` steht. Interne Bausteine sind so von aussen nicht erreichbar — es gibt
keine Aktion, die eine einzelne Order aufgibt.

Die Simulation rechnet in PHP, nicht in SQL: Backtests sind Schleifen über
Zeitreihen mit Zustand, das ist in SQL weder lesbar noch schnell. Alle
Lesezugriffe der API bleiben bei „ein Aufruf, eine Abfrage, ein JSON“.

## Live-Aktualisierung (SSE)

Die Oberfläche fragt nicht im Takt nach, das Handelssystem meldet sich:

- `TradingLive::notify()` (`lib/core.php`) ruft `pg_notify('trading_change', …)`
  auf — bei jedem Eintrag ins Audit-Protokoll (`TradingAudit::log`, also bei
  jeder Order, Sperre, Einstellung, jedem Forschungsergebnis) und am Ende jedes
  Laufs der Engine (neue Kurse, Kontostand, Nachrichtenlage).
- `backend/sse/sse-server.js` lauscht auf den Kanal und schickt ihn als
  benanntes Ereignis `trading_change` an alle Browser der Firma.
- `trading.hub.vue` und die Startseiten-Kachel hören über
  `onServerEvent('trading_change', …)` (`src/core/composables/sseClient.js`,
  eine gemeinsame Verbindung für alle Tabs) und laden den offenen Reiter still
  nach — mehrere Meldungen kurz hintereinander werden zu einem Abruf gebündelt.
  Im Reiter „Sicherheit“ bleiben angefangene Eingaben stehen.

Die Meldung trägt nur `source` (`audit` oder `engine`) und `employee_id`, keine
Inhalte: alle Mitarbeiter der Firma empfangen sie, die Daten holt jeder Browser
über die API, die auf das eigene Handelssystem begrenzt ist. Prüfen:
`LISTEN trading_change;` in psql, dann einen Lauf abwarten (Cron, jede Minute).

## Hochrechnung (ein Jahr voraus)

Die Übersicht zeigt unter der Portfolioentwicklung, wohin das Kapital liefe,
wenn der bisherige Zuwachs anhielte. `TradingReport::projection()`
(`lib/report.php`) rechnet aus Startkapital und letztem Kontowert des
massgeblichen Kontos den durchschnittlichen Zuwachs je Tag (geometrisch, also
mit Zinseszins, über den ganzen Verlauf seit Kontobeginn) und schreibt ihn 365
Tage fort: wöchentliche Punkte für das Diagramm, dazu die Werte nach 30, 90,
180 und 365 Tagen. `getTradingDashboard` liefert das als `projection`;
gezeichnet wird es in `trading.projection-chart.vue` (massstäbliche Zeitachse,
Striche an den Monatsanfängen).

Das ist eine Fortschreibung, keine Vorhersage, und die Oberfläche sagt das
dazu. Unter sieben Tagen Verlauf (`MIN_PROJECTION_DAYS`) gibt es keine
Hochrechnung. Bei kurzem Verlauf sind die Zahlen sehr gross oder sehr klein —
zehn Tage mit +6 % ergeben aufs Jahr gerechnet fast das Zehnfache.

## Konten und Handelsmodus

| Konto | Zweck |
|---|---|
| `strategy_paper` | virtuelles Testkonto je Strategie, gleiches Startkapital (Einstellung „Virtuelles Startkapital“, Vorgabe 10.000) |
| `portfolio_paper` | virtuelles Gesamtportfolio, mischt die laufenden Strategien — das zeigt das Dashboard |
| `broker_paper` | Konto in der Testumgebung eines Brokers |
| `live` | Brokerkonto mit echtem Geld |

Handelsmodus: **Simulation** (Vorgabe), **Echtgeld** (Freigabe erteilt, aktive
Live-Verbindung, keine Sperre) oder **Angehalten** (Sperre über alles).

## Lebenszyklus einer Strategie

    candidate ─► rejected                (Training/Validierung/Endprüfung nicht bestanden)
        │
        ▼
      paper  ◄── queued                  (alle Prüfungen bestanden; Vorwärtstest auf virtuellem Konto)
        │
        ▼
    live_eligible ◄─► live               (Vorwärtstest bestanden; „live“ = handelt gerade mit echtem Geld)
        │
        ▼
     retired                             (Verlust im Vorwärtstest über der Grenze)

**Probelauf (`trial`).** Eine verworfene oder ausgemusterte Strategie kann der
Benutzer von Hand laufen lassen (Strategie-Dialog → „Auf Probe laufen lassen“,
API `startTradingTrial` / `stopTradingTrial`). Sie handelt dann mit virtuellem
Geld auf einem eigenen Testkonto und im virtuellen Gesamtportfolio. Der Zustand
liegt neben dem Lebenszyklus, nicht darin: er zählt nicht als Vorwärtstest, von
ihm führt kein Weg zu `live_eligible` oder `live`, und Brokerkonten bekommen von
ihm keine Zielgewichte (`TradingPortfolio::LIVE_STATUSES`). Reisst die
Verlustgrenze des Vorwärtstests, endet er als `rejected`. Die Engine startet nie
selbst einen Probelauf; die Übernahmekriterien bleiben, wie sie sind.

Jede Strategie hat eine Kennung (`S-0001`), eine Herkunft (Erkundung,
Abwandlung, Kreuzung, KI-Vorschlag), eine Begründung für ihren Zustand und eine
Versionshistorie. Eine Abwandlung, die auf den Testdaten besser ist als ihre
laufende Ausgangsstrategie, wird deren nächste Version — die Bewährungsfrist
beginnt dann neu.

## Schutz vor Zufallstreffern

Die Daten sind zeitlich geteilt: Training (60 %) | Validierung (20 %) | Test
(20 %, die jüngsten). Ein Zyklus:

1. Kandidaten erzeugen. Welche Familien bevorzugt werden, lernt das System aus
   seiner Bilanz (Thompson-Sampling).
2. Jeden Kandidaten auf Training und Validierung simulieren. Rangfolge nach dem
   *schlechteren* der beiden Sharpe-Werte.
3. Nur die drei Besten kommen in die Endprüfung:
   - **Stabilität** — die Nachbarn im Parameterraum müssen auch tragen. Wer hier
     scheitert, berührt die Testdaten gar nicht.
   - **Testdaten** — Sharpe und Verlust vom Höchststand auf dem unberührten Abschnitt.
   - **Timing-Test** — die Positionen werden ringförmig gegen den Markt
     verschoben. Schlägt die echte Zuordnung die verschobenen nicht deutlich,
     steckt hinter dem Ergebnis Marktrichtung, kein Können.
   - **Deflated Sharpe** — korrigiert um die Zahl *aller* je auf den Testdaten
     geprüften Varianten. Die Testdaten werden mit jedem Zyklus ein Stück
     verbraucht; die Hürde steigt entsprechend.
4. Wer besteht, handelt auf einem virtuellen Konto mit neuen Kursen weiter und
   wird erst nach Mindestdauer, Mindestzahl Trades und begrenztem Verlust für
   Echtgeld zugelassen.

Jede geprüfte Variante wird gespeichert, auch die verworfene: nur so stimmt die
Zahl der Versuche, und nichts wird zweimal getestet. Varianten mit anderem
Parametersatz, aber identischem Verhalten zählen nicht als neuer Versuch.

Im Backtest wird das Signal vom Schluss eines Tages erst zur Eröffnung des
nächsten gehandelt; jeder Handel kostet Gebühr (Vorgabe 40 Basispunkte) und
Slippage (10 Basispunkte). Ein Test prüft für jede Familie, dass die Gewichte
bis zum Tag t nicht von Daten nach t abhängen.

Die Vorgaben aller Grenzwerte stehen in `settings_trading`; jeder Mitarbeiter
kann sie für sein System im Reiter „Sicherheit und Einstellungen“ überschreiben
(die Engine kann das nicht, siehe „Sicherheit“).

## Sicherheit

**Was die KI nicht kann — technisch, nicht nur per Vereinbarung:**

- Risikogrenzen, Übernahmekriterien, Broker-Zugänge und die Echtgeldfreigabe
  ändern. Auf `risk_limits_trading`, `settings_trading`, `user_limits_trading`,
  `user_settings_trading`, `users_trading`, `broker_connections_trading` und
  `live_authorizations_trading` liegt ein Trigger, der Schreibzugriffe nur
  zulässt, wenn die Transaktion `oserp.trading_actor = 'user'` gesetzt hat — und
  bei Zeilen mit Besitzer nur auf die des Mitarbeiters der Sitzung. Das tun
  ausschliesslich die API-Aktionen des angemeldeten Mitarbeiters
  (`TradingGuard::asUser`).
- Sperren aufheben. Setzen darf die Engine, `UPDATE`/`DELETE` auf
  `locks_trading` nur der Benutzer.
- An der Risk-Engine vorbei handeln. `TradingOrders::submit()` ist die einzige
  Stelle, die einen Adapter anspricht, und ruft die Prüfung selbst.

**Risk-Engine** (jede Order, Papier wie Echtgeld): Handelssperre und Freigabe,
maximales Ordervolumen (Echtgeld), Position je Instrument, Investitionsgrad,
Tagesverlust (keine Käufe mehr, Verkäufe bleiben möglich), offene Orders,
Orders je Tag, Kursalter, Abweichung vom letzten Schlusskurs, Guthaben, Bestand.
Laufend überwacht: Portfolioverlust vom Höchststand (sperrt den Echtgeldhandel)
und Fehlerserien (sperren alles).

**Doppelte Orders** sind auf zwei Ebenen ausgeschlossen: die `client_order_id`
entsteht aus Konto, Instrument, Signaltag und Richtung und ist in der Datenbank
eindeutig; und der Zustand `submitting` wird vor dem Broker-Aufruf gespeichert —
reisst die Verbindung ab, wird über unsere Kennung beim Broker nachgesehen statt
wiederholt.

**Not-Aus** (für das eigene System): setzt eine Sperre über alles und storniert
alle offenen Orders, auch beim Broker. Bestände werden nicht verkauft. Aufheben
kann nur der Mitarbeiter selbst, nie die Engine.

**Echtgeldfreigabe** (für das eigene System): drei Bestätigungen plus Eintippen
von `ECHTGELD`; setzt eine eigene aktive Live-Verbindung und keine Sperre
voraus. Danach dauerhaft — der letzte eigene Eintrag in
`live_authorizations_trading` gilt, über Neustarts und Sitzungen hinweg.
Deaktivieren: neue Echtgeldorders unterbleiben, offene werden storniert,
Bestände und Schutzstopps bleiben. Freigabe und Widerruf eines Mitarbeiters
wirken nicht auf die Systeme der anderen.

**Schutzstopp**: für jeden Bestand eines Brokerkontos liegt ein Stop beim Broker
(Vorgabe 25 % unter Einstand, 0 = aus). Er greift auch, wenn die Engine ausfällt.

**Eigene Bestände**: die Engine verkauft nur, was sie selbst gekauft hat, und
setzt nie mehr ein als den Höchstbetrag der Verbindung. Meldet der Broker
weniger Bestand als verbucht, wird gesperrt statt gehandelt.

**Zugangsdaten**: AES-256-GCM (`lib/secrets.php`), Schlüssel aus dem
Auth-DB-Passwort; die API gibt sie nie zurück. Beim Broker dem Schlüssel nur
Handel und Abfrage erlauben, keine Auszahlung.

## Broker

Verwendet werden nur dokumentierte Endpunkte.

| Broker | Stand | Schnittstelle |
|---|---|---|
| Simulator | umgesetzt | intern; Market, Limit, Stop, Stop-Limit, Trailing-Stop |
| Kraken | umgesetzt | Spot REST: `Balance`, `AddOrder`, `QueryOrders`, `OpenOrders`, `ClosedOrders`, `CancelOrder`, `CancelAll`, `Ticker`, `AssetPairs`; für Margin zusätzlich `OpenPositions`, `TradeBalance` |
| Kraken Futures | umgesetzt | Futures REST v3: `instruments`, `tickers`, `accounts`, `openpositions`, `openorders`, `fills`, `sendorder`, `cancelorder`, `cancelallorders` (Abschnitt „Kraken Futures“) |
| Alpaca | umgesetzt | Trading API v2: `/v2/account`, `/v2/positions`, `/v2/orders`, `/v2/orders:by_client_order_id`; Daten-API für Kurse |
| Interactive Brokers | geprüft, nicht umgesetzt | Die Client Portal Web API braucht ein lokal laufendes Gateway mit regelmässiger interaktiver Anmeldung — unvereinbar mit unbeaufsichtigtem Betrieb. Die TWS-API braucht eine laufende TWS/IB-Gateway-Anwendung und ein Socket-Protokoll, für das es keine PHP-Bibliothek gibt |
| Coinbase | geprüft, nicht umgesetzt | Advanced Trade API ist machbar (JWT mit ES256); ohne Testzugang nicht prüfbar, deshalb nicht blind gebaut |

Orderarten je Adapter: Kraken — market, limit, stop-loss, stop-loss-limit,
trailing-stop. Alpaca — Aktien: market, limit, stop, stop_limit, trailing_stop;
Krypto nur market, limit, stop_limit (so von Alpaca vorgegeben, der Adapter
lehnt alles andere ab).

Kraken hat für den Kassamarkt keine Testumgebung. In der Umgebung
„Testumgebung“ gehen Orders mit `validate=true` hinaus: Kraken prüft sie
vollständig, führt sie aber nicht aus. Alpaca hat ein echtes Papierkonto.

**Nicht gegen echte Konten getestet.** Die Adapter sind gegen die Dokumentation
gebaut und mit nachgestelltem HTTP getestet; die Kraken-Signatur stimmt mit dem
Beispiel aus der Kraken-Dokumentation überein. Vor Echtgeld: Verbindung in der
Testumgebung anlegen, „Prüfen“ drücken, einige Tage laufen lassen.

Ein weiterer Broker = eine Klasse, die `TradingBroker` erfüllt, plus ein Eintrag
in `TradingBrokers::ADAPTERS`.

### Kraken Futures (Terminmarkt)

Adapter `kraken_futures` (`lib/broker_kraken_futures.php`), Dauerkontrakte
`PF_*USD` für alle acht Instrumente (`instrument_symbols_trading`, venue
`kraken_futures`). Gebaut nach https://docs.kraken.com/api/docs/guides/futures-rest
und der Referenz unter `/api/docs/futures-api/trading/`; benutzte Endpunkte und
die Signatur stehen im Kopf der Datei.

Was er für das Handelssystem ändert: Am Terminmarkt ist der Leerverkauf eine
gewöhnliche Order, es wird nichts geliehen. Strategien mit Leerverkauf können
damit über ein Brokerkonto laufen, wenn der Benutzer an der Verbindung
„Leerverkauf über Dauerkontrakte" einschaltet (dieselbe Spalte
`margin_enabled` wie beim Margin-Handel).

Entscheidungen:

- **Kein Hebel.** Kraken verlangt 1–2 % Sicherheit. Vor jeder Order, die eine
  Position vergrössert, liest der Adapter Kontowert und Positionen und lehnt ab,
  wenn der Wert aller Positionen über dem Kontowert bei Kraken läge
  (`MAX_LEVERAGE = 1`). Das gilt unabhängig von der Risk-Engine.
- **Abbau nur mit `reduceOnly`.** Verkauf aus dem Bestand, Eindeckung und jeder
  Stopp können keine Gegenposition eröffnen.
- **Euro.** Die Kontrakte notieren in Dollar, das Handelssystem bucht in Euro.
  Preise werden mit dem Mark-Preis von `PF_EURUSD` umgerechnet (in beide
  Richtungen: Ausführungen, Kurse, Stopp- und Limitpreise). Stückzahlen sind
  Coin-Mengen (Kontraktgrösse 1, wird geprüft).
- **`margin_level`** heisst hier Kontowert / Wert aller Positionen in Prozent,
  nicht Krakens eigene Kennzahl. Die Grenze `min_margin_level_pct` (300) lässt
  neue Leerverkäufe damit nur zu, solange die Positionen höchstens ein Drittel
  des Kontowerts ausmachen.
- **Orderstatus** aus `/openorders` und `/fills`; `/orders/status` kennt
  abgeschlossene Orders laut Dokumentation nur fünf Sekunden.
- **Testumgebung:** Der dokumentierte Demo-Host `demo-futures.kraken.com`
  leitete am 30.11.2026 jeden API-Aufruf auf eine Werbeseite um und wird nicht
  benutzt. Wie bei Kraken Spot: lesen am echten Konto, Orders werden vollständig
  geprüft (auch die Hebel-Bremse), aber nicht gesendet.

Grenzen:

- Gebühren und Finanzierungszahlungen stehen in keiner benutzten Antwort
  (`/fills` hat kein Gebührenfeld). Der Adapter meldet `fee = 0`; das interne
  Konto weicht deshalb um die Gebühren und die Finanzierung vom Konto bei Kraken
  ab. Den tatsächlichen Stand zeigt `marginStatus()` (`equity`,
  `unrealized_funding`).
- Die Umrechnung ist eine Näherung: Kontrakt und Kassakurs weichen leicht
  voneinander ab (am 30.11.2026 rund 0,15 %), dazu der Wechselkurs.
- Das Geschäft „Coin halten, Kontrakt leerverkaufen, Finanzierungsrate
  einnehmen" kann das System damit **nicht**: es bräuchte zwei Konten (Kassa
  und Termin), die als ein Geschäft geführt werden, und die Buchung der
  Finanzierung. Bei Kraken lag die Rate für `PF_XBTUSD` vom 26.11.2025 bis
  30.11.2026 in Summe bei 3,67 % (ETH 3,55 %, SOL 0,33 %).
- Gegen nachgestellte Antworten getestet. Die öffentlichen Aufrufe (Kontrakte,
  Kurse, Umrechnung) sind am 30.11.2026 gegen Kraken gelaufen, die signierten
  **noch nie** — auch die Signatur ist nur nach der Rechenvorschrift der
  Dokumentation nachgerechnet, die kein Beispiel mit Ergebnis enthält.

### Margin-Handel bei Kraken (Leerverkauf mit echtem Geld)

Aus, bis der Besitzer ihn an der Verbindung einschaltet
(`broker_connections_trading.margin_enabled`, Schutz-Trigger: die Engine kann
den Schalter nicht setzen). Schnittstelle `TradingMarginBroker`.

| Baustein | Grundlage in der Kraken-Dokumentation |
|---|---|
| Leerverkauf eröffnen | `AddOrder`, `type=sell`, `leverage` („Amount of leverage desired“, Zeichenkette, z. B. `2`). Verwendet wird die kleinste Stufe aus `AssetPairs.leverage_sell` |
| Eindecken | `AddOrder`, `type=buy`, `leverage`, `reduce_only=true` („will only reduce a currently open position, not increase it or open a new position“) |
| Abgleich | `OpenPositions`: `pair`, `type` (buy/sell), `vol`, `vol_closed` |
| Sicherheiten | `TradeBalance`: `e` (Equity), `m` (gebundene Margin), `mf` (frei), `ml` (Margin-Stand in %, nur mit offener Position) |

Dass eine gegenläufige Order mit Hebel auf demselben Paar die Position
schliesst, steht nur im Hilfeartikel „What is closing a position“, nicht in der
API-Referenz; ob `validate=true` Margin-Orders vollständig prüft, sagt die
Dokumentation nicht. **Nie gegen ein echtes Konto gelaufen.**

Schutz:
- Der Hebel ist nur das Mittel zum Leihen. Wie viel geliehen wird, begrenzt die
  Risk-Engine wie in der Simulation: Summe aller Positionen ≤ Kontowert
  (`max_gross_exposure_pct`), Leerverkäufe ≤ `max_short_exposure_pct`.
- Kein neuer Leerverkauf, wenn der Margin-Stand bei Kraken unter
  `min_margin_level_pct` (Vorgabe 300) liegt oder nicht abrufbar ist. Kraken
  mahnt bei etwa 80 % und schliesst zwangsweise bei 40 %.
- Schutzstopp beim Broker auch für Leerverkäufe: Kauf-Stopp
  `protective_stop_pct` über dem Einstand, mit `reduce_only`.
- Vor jeder Eindeckung Abgleich mit `OpenPositions`; weicht der Broker ab, wird
  gesperrt statt gehandelt.
- Als Sicherheit dient bei Kraken das gesamte Guthaben des Kontos, nicht nur
  der Höchstbetrag der Verbindung — das lässt sich über die API nicht trennen.
- Kosten laut Kraken (Stand 28.07.2026): Eröffnung und je 4 Stunden 0,01 %
  (BTC) bzw. 0,02 % (übrige Paare), also bis 0,12 % je Tag — das entspricht der
  Annahme `short_borrow_bps_day` = 12. Die Buchführung belastet diese Annahme,
  nicht die tatsächliche Abrechnung von Kraken.

## Marktdaten

Tagesbalken, nur abgeschlossene. Quelle je Einstellung: `binance` (lange
Historie, ohne Zugang — Vorgabe), `kraken` (höchstens 720 Balken je Abruf),
`alpaca` (braucht eine eingerichtete Alpaca-Verbindung; damit auch Aktien/ETFs).
Fehlerhafte Balken (Preis ≤ 0, Hoch < Tief, Sprung über 80 % zum Vortag) werden
verworfen und protokolliert. Vor jeder Order prüft die Risk-Engine Kursalter und
Abweichung vom letzten Schluss.

Grundausstattung: acht Krypto-Paare in EUR. Weitere Instrumente: Zeile in
`instruments_trading` und je Quelle/Broker eine in `instrument_symbols_trading`.

## Stimmungsreihe (Familien `mood_*`)

Nachrichten lassen sich nur dann in eine geprüfte Strategie einbauen, wenn es
sie auch für die Vergangenheit gibt. Die eigenen Schlagzeilen (`news_trading`)
beginnen erst am 25.11.2026 und werden nach 30 Tagen gelöscht — daran lässt
sich nichts rückrechnen. Die Familien `mood_revert` und `mood_trend` benutzen
deshalb eine öffentliche Tagesreihe mit Historie seit Februar 2018: den Crypto
Fear & Greed Index von alternative.me (0 = extreme Angst, 100 = extreme Gier;
Schwankung, Marktschwung, soziale Medien, Bitcoin-Dominanz, Suchtrends).

- Abruf: `TradingMood::update` (`lib/mood.php`), dokumentierte Schnittstelle
  `GET https://api.alternative.me/fng/?limit=N&format=json`, ohne Zugang.
  Höchstens ein Versuch je Stunde, nur fehlende Tage; Werte ausserhalb 0–100
  und Tage in der Zukunft werden verworfen. Bedingung des Anbieters: Quelle
  nennen, wo die Daten gezeigt werden.
- Ablage: `mood_trading` (source `fear_greed`, day, value), firmenweit.
- Panel: `$panel['mood'][t]` ist der Wert des Tages, an dem der Balken t
  beginnt. Er erscheint zu Beginn dieses Tages, der Balken schliesst danach —
  kein Blick in die Zukunft. Fehlt ein Wert, gilt der jüngste frühere, höchstens
  drei Tage alt; sonst `null`, und die Familien gehen aus dem Markt.
- `mood_revert`: kaufen bei Angst (Wert ≤ `fear`), wenn der Schluss über seinem
  `confirm`-Tage-Durchschnitt liegt; verkaufen bei `exit`. Spiegelbild für den
  Leerverkauf.
- `mood_trend`: investiert, wenn der Schluss über seinem `period`-Tage-
  Durchschnitt liegt und die Stimmung steigt (Durchschnitt `mood_fast` über
  `mood_slow`).

Zweite Reihe in derselben Tabelle (source `btc_funding`): die Finanzierungsrate
des BTC-Dauerkontrakts bei Binance als Tagessumme in Basispunkten, seit
10.09.2019 (`TradingMood::updateFunding`, dokumentierte Schnittstelle
`GET https://fapi.binance.com/fapi/v1/fundingRate`, ohne Zugang, nur
abgeschlossene Tage). Positiv heisst: gehebelte Käufer zahlen an Leerverkäufer.
Der Kontrakt wird nicht gehandelt, die Rate ist nur Signal (`$panel['funding']`).

- `funding_revert`: z-Wert des `window`-Tage-Durchschnitts der Rate über
  `lookback` Tage; ungewöhnlich niedrig → kaufen, ungewöhnlich hoch →
  leerverkaufen.
- `crowd_revert`: Mittel der z-Werte von Stimmung und Rate, vom Kurs bestätigt.

Ein Stimmungsindex ist keine Nachrichtenauswertung im engeren Sinn. Eine Reihe
aus den eigenen Schlagzeilen (FinBERT-Werte je Tag) kann denselben Platz im
Panel einnehmen, sobald sie lang genug ist, um Training, Validierung und Test
zu füllen — dafür dürften die Schlagzeilen nicht mehr nach 30 Tagen gelöscht
werden.

Forschung gezielt auf einzelne Familien lenken (Prüfungen und Zählung der
Versuche bleiben gleich):

    php backend/cli/trading-engine.php --client 11 --research --families mood_revert,mood_trend

## Nachrichten

Die Engine liest alle `news_interval_hours` (Vorgabe 3; mit Stimmungsdienst bei
jedem Lauf, siehe unten) die Feeds aus
`news_sources_trading` (RSS/Atom; Grundausstattung: Tagesschau Wirtschaft, BBC
Business und World, CoinDesk, Cointelegraph, EZB, Federal Reserve) und speichert
die Schlagzeilen in `news_trading` (30 Tage). Ein Sprachmodell bewertet die
letzten 24 Stunden: Risikowert 0–100 für den Markt und, wo es eigene Nachrichten
gibt, je Instrument (`news_assessments_trading`). Nachrichten und Einschätzung
sind firmenweit; `php backend/cli/trading-engine.php --news` liest sofort.

Die Quellen pflegt ein Administrator im Reiter „Sicherheit und Einstellungen“
(Karte „Nachrichtenquellen“: anlegen, ändern, prüfen, löschen; API
`saveTradingNewsSource`, `deleteTradingNewsSource`, `testTradingNewsSource`).
Zulässig sind nur öffentliche http(s)-Adressen — der Server ruft sie selbst ab.
Der Abruf fragt bedingt (ETag / Last-Modified), ein unveränderter Feed antwortet
dann leer; Zeitgrenze je Feed 8 Sekunden.

**Sofortiges Verkleinern.** Umgeschichtet wird einmal je Tagesbalken — eine
Nachricht wirkte sonst erst am nächsten Tag. Steigt der wirksame Risikowert
(Markt oder ein einzelnes Instrument) über 50 und seit der letzten Umschichtung
um mindestens `news_jump_points`, verkleinert `TradingEngine::newsReduce` die
Bestände im selben Lauf auf die gedämpften Zielgewichte: nur Teilverkäufe und
Teileindeckungen, nie ein Kauf. Fällt das Risiko wieder, wachsen die Bestände
erst mit der nächsten regulären Umschichtung. Jede Verkleinerung steht im
Protokoll (`news_reduction`).

**Wirkung: nur dämpfend.** `TradingNews::apply` verkleinert die Zielgewichte
(`TradingPortfolio::targetWeights`, Papier wie Echtgeld): bis Risiko 50 gar
nicht, darüber linear, bei Risiko 100 um `news_max_reduction_pct` (Vorgabe 50,
je Mitarbeiter, 0 = kein Einfluss). Eine Einschätzung gilt 24 Stunden. Nachrichten
vergrössern nie eine Position, drehen kein Vorzeichen und ändern keine Grenze.
Gründe:

- Der Nutzen ist **nicht belegt**. Für Nachrichten gibt es keine Historie, an
  der sich die Wirkung prüfen liesse wie eine Strategie am Kursverlauf. Deshalb
  dürfen sie nur vorsichtiger machen.
- Schlagzeilen sind fremder Text. Sie gehen gekennzeichnet an das Modell, die
  Antwort wird vollständig gestutzt (Zahlen auf 0–100, nur bekannte Symbole,
  Texte ohne Markup und gekürzt). Wer eine Schlagzeile manipuliert, erreicht
  höchstens, dass das System weniger investiert.

**Sprachmodell** (`TradingAi`): Claude über die Anthropic-API, wenn die Firma
externe KI freigegeben und einen Schlüssel hinterlegt hat (Modell:
`trading_research_ai_model`, Vorgabe `claude-sonnet-5`); sonst der lokale LLM
(Ollama). Das Modell bekommt nur öffentliche Schlagzeilen und liefert Text — es
hat keinen Zugriff auf Orders, Grenzen oder Einstellungen. Über Käufe und
Verkäufe entscheidet kein Sprachmodell, sondern die geprüften Strategien.
Auskunft in der Oberfläche: Maus über „KI aktiv“ (`getTradingAiInfo`).

**Stetig statt im Takt: lokaler Stimmungsdienst** (`backend/trading-sentiment`,
FinBERT, Port 3004, Einstellung `news_sentiment_url`; leer = aus). Ist er
eingetragen, liest jeder Engine-Lauf die Feeds, und `TradingNews::sentiment`
lässt neue englische Schlagzeilen einzeln einordnen (`news_trading.sentiment_*`).
Daraus entsteht in der Datenbank ein laufender Risikowert
(`news_sentiment_trading`, eine Zeile je Lauf): das Mittel (negativ − positiv)
der letzten 6 Stunden, verglichen mit denselben gleitenden Fenstern der letzten
30 Tage — 50 = wie üblich, je Standardabweichung darüber 10 Punkte. Mit weniger
als 5 Schlagzeilen im Fenster oder weniger als 24 Vergleichsfenstern bleibt er leer.

- Das Sprachmodell wird dann nur noch gefragt, wenn der laufende Wert gegenüber
  dem Stand bei der letzten Einschätzung um `news_jump_points` (Vorgabe 10)
  springt — nach oben wie nach unten — oder keine gültige Einschätzung mehr
  vorliegt; frühestens 10 Minuten nach der letzten Frage und nur das
  Cloud-Modell (kein Rückfall auf Ollama).
- Wirksam ist der höhere Wert aus Einschätzung und laufendem Wert. Der laufende
  Wert gilt 45 Minuten: fällt der Dienst aus, verfällt er, und es gilt wieder
  der feste Takt `news_interval_hours`.
- Die Formel ist eine Faustregel und nicht an Kursen geprüft. Sie ist auf die
  übliche Schwankung der Fenstermittel geeicht; in den ersten Tagen nach dem
  Einschalten ist der Vergleichszeitraum kurz und der Wert entsprechend unruhig.

Warum kein lokaler LLM: gemessen am 26.11.2026 auf mmelissa brauchte
qwen3-30b für die 80 Schlagzeilen über 20 Minuten bzw. brach ab (iGPU durch
Kameras belegt, OOM); FinBERT braucht etwa 0,4 s je Schlagzeile und 400 MB.

Quellen pflegen: Zeilen in `news_sources_trading` (noch keine Oberfläche).

## Leerverkauf (nur Simulation)

Der Aufsatz `allow_short = 1` lässt eine Strategie auch leerverkaufen; jede
Familie wendet ihre Regel dann spiegelbildlich an (Abwärtstrend, Ausbruch nach
unten, überkauft, schwächste Instrumente). Zielgewichte sind dann negativ,
Bestände in `positions_trading` ebenso; der Erlös liegt im Guthaben, der
Leerverkauf zählt in der Bewertung als Schuld.

- **Grenze:** `max_short_exposure_pct` (Vorgabe 50 % des Kontowerts, je
  Mitarbeiter änderbar). 0 = kein Leerverkauf: die Forschung erzeugt dann keine
  solchen Varianten, vorhandene handeln nur ihre Kaufseite. Die Grenze gilt
  schon in den Zielgewichten (Backtest = Handel) und noch einmal je Order in der
  Risk-Engine (`short_exposure`). Positionsgrösse, Investitionsgrad (Summe der
  Beträge) und Tagesverlust gelten für Leerverkäufe wie für Käufe.
- **Kosten:** `short_borrow_bps_day` (Vorgabe 12 Basispunkte je Tag auf den Wert
  der Leerverkäufe) — eine Annahme in der Grössenordnung von Margin-Gebühren,
  kein Messwert. Backtest und Papierkonto rechnen damit gleich.
- **Totalverlust:** fällt der Kontowert im Backtest auf null, endet der Lauf
  dort. Sprünge innerhalb eines Tages bildet der Tagesbalken nicht ab; ein
  Leerverkauf kann mehr kosten als eingesetzt.
- **Echtgeld nur über Kraken-Margin** (siehe „Margin-Handel bei Kraken“), und
  nur, wenn der Besitzer es an der Verbindung einschaltet. Ohne den Schalter: eine Strategie mit `allow_short` bekommt in Brokerkonten
  kein Kapital (`TradingPortfolio::targetWeights`), wird nie als „live“ geführt
  (`TradingResearch::lifecycle`), und die Risk-Engine lehnt jeden Verkauf über
  den Bestand hinaus auf einem Brokerkonto ab (`position_available`). Sie ohne
  ihre Leerverkäufe zu handeln wäre eine andere, ungeprüfte Strategie.

## Eigene Ideen und ihr gemessener Nutzen

Gemessen am 24.11.2026 auf echten Tagesdaten (Binance, 8 Paare, 03.01.2020 bis
23.11.2026; Training bis 21.02.2024, Validierung bis 08.07.2025, Test bis
23.11.2026), 20 Forschungszyklen, 357 geprüfte Varianten.

| Idee | Messung |
|---|---|
| Testdaten nur für die drei Besten je Zyklus, Deflated Sharpe über alle Versuche | 57 Finalisten: Sharpe im Mittel 1,18 (Training), 1,60 (Validierung), **0,00 (Test)**; 23 davon im Test negativ. Ohne diese Stufe wären 57 scheinbar gute Strategien in den Handel gegangen |
| Stabilitätsprüfung vor den Testdaten | 3 Varianten als Einzelspitze erkannt und verworfen, ohne die Testdaten zu verbrauchen |
| Verhaltens-Duplikate nicht zählen | Im ersten Probelauf (9 Zyklen, vor dem Einbau) standen unter den 25 besten Testergebnissen zwei Paare mit identischem Ergebnis bei verschiedenen Parametern; seitdem zählt jede Verhaltensweise einmal |
| Schwankungsskalierung (`vol_target`) | Varianten mit / ohne: grösster Verlust im Training 22,7 % / 40,3 %, Sharpe 1,04 / 0,95 |
| Marktphasenfilter (`regime_sma`) | mit / ohne: grösster Verlust im Training 27,6 % / 34,9 % |
| Nachgezogener Stopp (`atr_stop`) | mit / ohne: grösster Verlust im Training 26,8 % / 38,1 % |
| Abwandlung und Kreuzung statt nur Zufall | Validierung bestanden: Erkundung 69 %, Abwandlung 84 %, Kreuzung 95 % — **aber** der Vorsprung hielt auf den Testdaten nicht (siehe erste Zeile): die Suche passt sich der Validierung an. Genau dafür gibt es die Endprüfung |
| Kapitalverteilung nach Schwankung und Korrelation, Schutzstopp beim Broker, Trigger-Schutz | Durch Tests belegt, nicht am Markt gemessen — es gibt noch keine Strategie im Vorwärtstest |

Die Vergleiche der Aufsätze sind Beobachtungen über die geprüften Varianten,
kein kontrolliertes Experiment: die Suche bevorzugt, was funktioniert, die
Gruppen sind also nicht zufällig zusammengesetzt.

## Stand der Forschung

Stand 30.11.2026: 375 Varianten geprüft, 49 in der Endprüfung,
**keine hat alle Prüfungen bestanden**. Der Testabschnitt (12.07.2025 bis
27.11.2026) ist ein Abwärtsmarkt: Bitcoin −45 %.

- Am nächsten kam S-0144 (Keltner-Ausbruch, nur Kaufseite): Test +9,4 % bei
  11,5 % Verlust vom Höchststand, Sharpe 0,64, Timing p = 0,053, Stabilität
  100 % — gescheitert allein am Deflated Sharpe (0,54 statt 0,60 bei 18
  Versuchen). Sie ist im Mittel nur zu 5 % investiert.
- Neue marktneutrale Familien (26.11.2026): `xs_neutral` (Stärkste kaufen,
  Schwächste leerverkaufen) trägt schon in der Validierung nicht (Sharpe im
  Mittel −0,13, 3 Varianten). `ratio_revert` (Kursverhältnis zu Bitcoin kehrt zum
  Mittel zurück) sieht in der Validierung gut aus (bis 1,59), verliert aber auf
  den Testdaten (2 Finalisten: −0,28 und −1,00).
- Stimmung und Kursstatistik (28.11.2026, 76 Varianten): `mood_trend` besteht
  die Validierung auffallend oft (59 von 70 über Sharpe 0,5, bis 1,87), hält auf
  den Testdaten aber nicht: 9 Finalisten, bester S-0247 mit +9,8 % bei 32 %
  Verlust vom Höchststand, Sharpe 0,39, Deflated Sharpe 0,35. `mood_revert`
  (Angst kaufen) trägt nicht: 6 Varianten, alle in der Validierung negativ.
- Terminmarkt (30.11.2026, 40 Varianten in zwei Zyklen): `funding_revert`
  trägt schon im Training kaum (Sharpe im Mittel 0,08); der einzige Finalist
  S-0362 verliert auf den Testdaten 11,1 %. `crowd_revert` ist in Training und
  Validierung negativ (6 Varianten).
- Nebenbefund aus derselben Reihe: Die Finanzierungsrate selbst war in jedem
  Kalenderjahr in Summe positiv (2020: 17,2 %, 2021: 30,6 %, 2022: 4,2 %, 2023:
  7,9 %, 2024: 12,0 %, 2025: 5,1 %, 2026 bis 29.11.: 3,1 %). Das ist der
  Rohertrag eines Geschäfts ohne Kursprognose (Coin halten, Dauerkontrakt
  leerverkaufen), bezogen auf den Kontraktwert, vor Gebühren und ohne das
  zusätzlich gebundene Kapital. Das System kann es nicht handeln (kein
  Terminmarkt-Adapter), und die Zahlen gelten für Binance, nicht für Kraken.

Das System bleibt deshalb in Geld und forscht täglich weiter. Die Grenzen
wurden nicht gelockert, um Gewinner zu erzeugen, und es wurden nicht so lange
Zyklen wiederholt, bis etwas durchrutscht: jeder Zyklus verbraucht Testdaten und
hebt die Hürde. Wer die Grenzen ändern will: Reiter „Sicherheit und
Einstellungen“ → Übernahmekriterien.

## Tests

    php backend/tests/trading/run.php            # alles
    php backend/tests/trading/run.php Orders     # nur passende Tests

Die erste Anweisung setzt `OSERP_TRADING_TEST=1`: kein Netzzugriff ohne
Ersatztransport, kein echter Broker-Adapter. Die Tests laufen in der eigenen
Datenbank `oserp_trading_test` und können keine Echtgeldorder auslösen.

Abgedeckt: Indikatoren, Statistik, kein Blick in die Zukunft (alle Familien),
Buchführung des Backtests, Schema-Update (wiederholbar, überschreibt nichts),
Schutz-Trigger, fehlerhafte Marktdaten, Risikoprüfung, doppelte Orders,
Teilausführungen, Verbindungsabbruch, Serverneustart, automatische Sperre nach
Fehlerserie, alle Orderarten des Simulators, Freigabe/Sperren/Not-Aus,
Papierhandel von Ende zu Ende, Lebenszyklus, Schutzstopp, Kraken- und
Alpaca-Adapter, Forschungszyklus, KI-Vorschläge, Leerverkauf, Nachrichten
(Feeds, Einschätzung, Stimmungsdienst, bedingter Abruf, sofortiges Verkleinern),
Probelauf (nie Echtgeld, keine Bewährung), Quellenpflege, API samt Rechten, Trennung
zwischen zwei Mitarbeitern (Sichten, Besitzer-Trigger, Grenzen, Sperren,
Freigabe, Broker-Zugänge, Lauf der Engine).

## Offen

- Oberfläche nur in Deutsch und Englisch; die übrigen Sprachen fallen auf Englisch zurück.
- Die Oberfläche ist gebaut, aber nicht im Browser durchgeklickt.
- Benachrichtigungen stehen im Dashboard (Meldungen) und im Audit-Protokoll; kein Versand per E-Mail oder Telegram.
- Nur Tagesbalken. Leerverkauf mit echtem Geld nur über Kraken-Margin — gebaut nach Dokumentation, nie gegen ein echtes Konto gelaufen.
- Instrumente lassen sich in der Oberfläche ein- und ausschalten, aber nicht anlegen.
- Nachrichten im Minutentakt: vier der sieben Vorgabe-Feeds (Tagesschau, BBC ×2, CoinDesk)
  liefern keine ETag/Last-Modified-Kennung und werden jedes Mal ganz geladen; ihre
  Betreiber erneuern sie ohnehin nur alle ein bis zehn Minuten.
