---
title: KI-Trading
summary: Eigenes automatisches Handelssystem je Mitarbeiter: Forschungslabor, Papierhandel, Echtgeld erst nach Freigabe
group: extension
extension: trading
category: Finanzen
order: 300
status: beta
---

# KI-Trading — erste Schritte

Jeder Mitarbeiter hat sein eigenes Handelssystem. Es sucht selbstständig nach Handelsstrategien, prüft sie an alten Kursen, lässt die bestandenen mit virtuellem Geld laufen und handelt erst dann mit echtem Geld, wenn Sie das ausdrücklich freigeben.

Aufruf: **Benutzermenü (oben rechts) → Auswertung → KI-Trading**.

> **Kein Gewinnversprechen.** Stand 30.11.2026 hat auf echten Kursdaten keine einzige von 375 geprüften Strategien alle Prüfungen bestanden. Das System hält dann Bargeld und forscht weiter. Mit echtem Geld können Sie den gesamten Einsatz verlieren.

---

## In fünf Schritten

### 1. Seite öffnen

Beim ersten Öffnen entsteht Ihr Handelssystem. Ab dann bearbeitet es die Engine jede Minute mit. Mehr ist für den Anfang nicht nötig: Kurse kommen ohne Zugang aus dem Netz, gehandelt wird mit virtuellem Geld (Vorgabe 10.000).

Voraussetzung, einmal je Firma: Erweiterung „KI-Trading" ist eingeschaltet und der Cronjob läuft (technische Seite: `dev/trading.md`).

### 2. Grenzen ansehen

Reiter **Sicherheit und Einstellungen**. Die Vorgaben sind vorsichtig gewählt; prüfen Sie, ob sie zu Ihnen passen:

| Grenze | Vorgabe |
|---|---|
| Höchstwert einer Order | 1.000 |
| Anteil eines Instruments am Depot | 35 % |
| Tagesverlust, ab dem gesperrt wird | 5 % |
| Verlust vom Höchststand, ab dem gesperrt wird | 20 % |
| Schutzstopp je Position | 25 % |

Ihre Werte gelten nur für Ihr System. Die KI kann sie nicht ändern.

### 3. Laufen lassen und zusehen

- **Labor**: welche Varianten geprüft wurden und woran sie gescheitert sind. „Zyklus jetzt starten" stösst einen Forschungslauf von Hand an.
- **Strategien**: was die Prüfungen bestanden hat. Am Anfang ist die Liste leer — das ist der Normalfall, kein Fehler.
- **Übersicht**: Stand des virtuellen Depots und der Tagesbericht.

Eine Strategie, die alle Prüfungen besteht, läuft zuerst mindestens 30 Tage im Vorwärtstest mit virtuellem Geld. Erst danach ist sie für Echtgeld zugelassen. Rechnen Sie also mit Wochen, nicht mit Tagen.

**Probelauf – wenn Sie nicht warten wollen.** Schalten Sie im Reiter **Strategien** „Auch verworfene zeigen" ein, klicken Sie eine verworfene Strategie an und wählen Sie **Auf Probe laufen lassen**. Sie handelt dann mit virtuellem Geld, obwohl sie die Prüfungen nicht bestanden hat. So sehen Sie das System arbeiten – mehr nicht: Ein Probelauf zählt nicht als Vorwärtstest und führt nie zu Echtgeld. Beenden mit **Probelauf beenden** im selben Fenster.

Auch im Probelauf handelt eine Strategie nur, wenn ihr Signal da ist. Steht sie auf „Bargeld" (bei fallenden Kursen der Normalfall für Strategien ohne Leerverkauf), bleibt das Depot unverändert.

### 4. Broker anbinden (erst wenn eine Strategie zugelassen ist)

Reiter **Sicherheit und Einstellungen → Broker-Verbindungen → Verbindung anlegen**. Zuerst in der Umgebung **Testumgebung** anlegen, **Prüfen** drücken und einige Tage laufen lassen.

Beim Broker für den API-Schlüssel nur Abfrage und Handel freigeben, **niemals Auszahlung**. Tragen Sie einen **Höchstbetrag** ein: mehr setzt die KI über diese Verbindung nicht ein.

### 5. Echtgeld freigeben

Verbindung auf Umgebung **Echtgeld** anlegen, dann **Echtgeldhandel dauerhaft aktivieren**: drei Bestätigungen und das Wort `ECHTGELD` eintippen. Ab dann handelt die KI ohne Rückfrage, bis Sie den Handel deaktivieren.

Fangen Sie mit einem Betrag an, dessen Verlust Sie nicht schmerzt.

---

## Welcher Broker?

**Für den Anfang keiner.** Simulation und Vorwärtstest laufen ohne Broker.

**Für Echtgeld: Kraken.** Das ist derzeit die einzige sinnvolle Wahl, aus einem technischen Grund: Gehandelt werden acht Krypto-Paare in Euro (BTC, ETH, SOL, XRP, ADA, DOT, LINK, LTC), und nur für Kraken sind diese Paare hinterlegt.

| Broker | Eignung | Grund |
|---|---|---|
| Kraken | ja | alle acht Euro-Paare hinterlegt, alle Orderarten |
| Kraken Futures | nur mit Vorsicht | Terminmarkt: Dauerkontrakte in US-Dollar statt Coins, Leerverkauf ohne Leihe. Der Adapter handelt ohne Hebel. Noch nie gegen ein echtes Konto gelaufen, Gebühren und Finanzierungszahlungen werden nicht mitgebucht |
| Alpaca | derzeit nein | Adapter vorhanden, aber kein Instrument dafür hinterlegt; handelt in US-Dollar. Sinnvoll erst, wenn Aktien oder ETFs dazukommen |
| Interactive Brokers, Coinbase | nein | nicht umgesetzt |

Was Sie bei Kraken wissen müssen:

- **Keine echte Testumgebung.** In der „Testumgebung" schickt das System die Orders nur zur Prüfung an Kraken; Kraken führt sie nicht aus. Sie sehen also, ob Schlüssel und Orders angenommen werden, aber keine Ausführungen.
- **Schlüsselrechte:** Guthaben abfragen, offene und geschlossene Orders abfragen, Orders anlegen und stornieren. Keine Ein- oder Auszahlungsrechte.
- **Noch nie gegen ein echtes Konto gelaufen.** Der Adapter ist nach der Kraken-Dokumentation gebaut und mit nachgestellten Antworten getestet. Die ersten echten Orders deshalb mit kleinem Höchstbetrag und unter Beobachtung.

Ob Kraken für Sie steuerlich und rechtlich passt, klären Sie bitte selbst bzw. mit dem Steuerberater; das System führt keine Steuerauswertung.

---

## Was die KI ist – und was die Nachrichten bewirken

Fahren Sie mit der Maus über **„KI aktiv"** oben auf der Seite: Dort steht, welches Verfahren entscheidet, welches Sprachmodell benutzt wird, wann zuletzt geforscht und wann zuletzt Nachrichten gelesen wurden.

- **Über Käufe und Verkäufe entscheidet kein Sprachmodell.** Das System erzeugt Strategievarianten, prüft sie statistisch an alten Kursen und handelt nur, was alle Prüfungen besteht.
- **Nachrichten:** Das System liest jede Minute Schlagzeilen aus aller Welt (Tagesschau, BBC, CoinDesk, Cointelegraph, EZB, Federal Reserve). Ein kleines Modell auf dem eigenen Server ordnet jede neue englische Schlagzeile sofort als positiv, negativ oder neutral ein; daraus entsteht der Wert **„Laufend"** auf der Karte **Nachrichtenlage** in der Übersicht.
- **Sprachmodell:** Springt der laufende Wert deutlich oder ist die letzte Einschätzung abgelaufen, bewertet ein Sprachmodell (Claude von Anthropic, wenn in der Firmenkonfiguration externe KI freigegeben ist) die Lage ausführlich: Risikowert 0 bis 100, Ereignisse, Begründung. Höchstens alle zehn Minuten. Für die Positionen zählt der höhere der beiden Werte. Welches Claude-Modell gefragt wird, stellen Sie in der Firmenkonfiguration → **KI und Gesundheit** → „KI-Trading" ein (Vorgabe Sonnet 5). Ein stärkeres Modell ändert nur diesen Risikowert, nicht die Strategien.
- **Ohne den lokalen Dienst** („Sicherheit und Einstellungen" → Nachrichten, Adresse des Stimmungsdienstes leer) wird nur alle drei Stunden gelesen und das Sprachmodell jedes Mal gefragt.
- **Wirkung nur in eine Richtung:** Bei erhöhtem Risiko (über 50) werden Positionen kleiner, höchstens um den eingestellten Wert (Vorgabe 50 %, „Sicherheit und Einstellungen" → Nachrichten; 0 = kein Einfluss). Steigt das Risiko sprunghaft, verkauft das System den entsprechenden Teil sofort, nicht erst mit dem nächsten Tageskurs. Nachrichten lösen nie einen Kauf aus und vergrössern nie eine Position. Ob das dem Ergebnis nützt, ist nicht belegt – es lässt sich nicht an alten Kursen prüfen.
- **Strategien aus Stimmung und Statistik:** Zwei Strategiefamilien („Stimmung gegen den Strich", „Trend, den die Stimmung trägt") verbinden die Kurse mit einer täglichen Stimmungsreihe des Kryptomarkts (Crypto Fear & Greed Index von alternative.me, 0 = extreme Angst, 100 = extreme Gier). Dafür wird diese öffentliche Reihe benutzt und nicht die eigenen Schlagzeilen, weil es sie seit 2018 gibt und sich eine Strategie nur an vergangenen Daten prüfen lässt. Zwei weitere Familien („Überfüllte Wetten am Terminmarkt", „Gegen die Masse") werten aus, welche Seite am Terminmarkt gehebelt ist (Finanzierungsrate des Bitcoin-Dauerkontrakts bei Binance, öffentliche Daten seit 2019). Auch diese Strategien müssen alle Prüfungen bestehen.
- **Quellen ändern:** „Sicherheit und Einstellungen" → Karte **Nachrichtenquellen** (nur Administratoren): RSS- oder Atom-Feed anlegen, mit **Prüfen** testen, ausschalten oder löschen.

## Wenn etwas schiefgeht

- **Not-Aus** (roter Knopf oben rechts): hält Ihren gesamten Handel sofort an und storniert alle offenen Orders, auch beim Broker. Bestände werden nicht verkauft.
- **Handelssperre**: setzt das System selbst, wenn eine Grenze reisst oder Fehler sich häufen. Aufheben können nur Sie, nachdem Sie die Ursache geprüft haben — die KI nie.
- **Protokoll**: jede Entscheidung, Order und Sperre mit Zeit und Auslöser.

## Grenzen des Systems

- Nur Tageskurse, kein Hebel.
- **Leerverkauf am Terminmarkt:** Eine Verbindung zu **Kraken Futures** handelt Dauerkontrakte. Dort wird nichts geliehen; mit dem Schalter „Leerverkauf über Dauerkontrakte" an der Verbindung darf das System auf fallende Kurse setzen. Alle Positionen zusammen dürfen höchstens so gross sein wie Ihr Guthaben bei Kraken Futures (kein Hebel). Auch hier gilt: Steigt der Kurs, wächst der Verlust ohne Obergrenze, und als Sicherheit dient das gesamte Guthaben dort.
- **Leerverkauf am Kassamarkt nur über Kraken-Margin.** Strategien dürfen in Forschung und Papierhandel auf fallende Kurse setzen (Grenze „Leerverkäufe gesamt", Vorgabe 50 % des Kontowerts, 0 = aus). Mit echtem Geld geht das nur, wenn Sie an einer Kraken-Verbindung **Margin-Handel** einschalten (Verbindung bearbeiten → Schalter). Ohne den Schalter bekommt eine Strategie mit Leerverkauf im Echtgeldkonto kein Kapital.
- **Was Margin bedeutet:** Das System leiht sich Coins bei Kraken und verkauft sie. Steigt der Kurs, wächst der Verlust ohne Obergrenze. Als Sicherheit dient Ihr gesamtes Kraken-Guthaben. Kraken berechnet eine Eröffnungsgebühr und alle vier Stunden eine Leihgebühr (zusammen bis etwa 0,12 % am Tag) und schliesst die Position zwangsweise, wenn die Sicherheiten nicht mehr reichen. Das System leiht nie mehr als den Kontowert, legt für jeden Leerverkauf einen Schutzstopp bei Kraken und eröffnet nichts Neues, wenn die Sicherheiten knapp werden (Grenze „Margin-Stand"). Dieser Teil ist nach der Kraken-Dokumentation gebaut und **noch nie gegen ein echtes Konto gelaufen**. Ob Ihr Kraken-Konto für Margin zugelassen ist, entscheidet Kraken.
- Benachrichtigungen stehen nur in der Übersicht und im Protokoll, nicht per E-Mail oder Telegram.
- Oberfläche in Deutsch und Englisch.
