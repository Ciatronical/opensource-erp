---
title: Telefonie (CRMTI)
summary: CTI-Anbindung über Asterisk: Anruferkennung in Echtzeit, Mitschnitt, Transkription
group: core
category: Kommunikation
order: 53
status: stable
external: true
---

# Telefonie (CRMTI) — CTI-Anbindung über Asterisk

CRMTI verbindet die Telefonanlage (Asterisk) mit OpensourceERP: Bei ein- und
ausgehenden Anrufen wird die Rufnummer in der Firmendatenbank nachgeschlagen und
der Vorgang in die Tabelle `crmti` geschrieben. OSERP zeigt den Anruf dann in
**Echtzeit** an (Anrufliste + Info-Bar), inkl. erkanntem Kundennamen, und
Gespräche werden als Audiodatei mitgeschnitten.

## Funktionsweise

```
FritzBox (IP-Telefone)  ──SIP──▶  Asterisk
                                     │  (Wählplan extensions.ael:
                                     │   ODBC_CALLIN / ODBC_CALLOUT)
                                     ▼
                                  ODBC-DSN "crmti"  ──▶  PostgreSQL-Funktion
                                     │                    CallIn() / CallOut()
                                     ▼
                            Firmendatenbank: Tabelle  crmti
                                     │  (Trigger trg_crmti_notify → pg_notify 'crmti_change')
                                     ▼
                            SSE-Server (Port 3001)  ──▶  OSERP-Frontend
                                                          (Anrufliste, Info-Bar)
```

Im Router (z. B. FritzBox) ist je Nebenstelle ein IP-Telefon eingerichtet.
Asterisk meldet sich an diesen Konten an und führt bei jedem Gespräch über die
ODBC-Funktionen `CallIn()`/`CallOut()` eine Abfrage in der Firmendatenbank aus,
die den Anruf in die Tabelle `crmti` einträgt. Ein Trigger sendet `pg_notify`,
der [SSE-Server](../../install/README.md) verteilt das Ereignis live ans
Frontend.

## OSERP-Integration (im Repo enthalten)

Der ERP-seitige Teil ist Bestandteil von OpensourceERP:

- Tabelle `crmti`, Funktionen `CallIn()`/`CallOut()`/`CallStatus()`, Trigger
  `trg_crmti_notify`, Tabellen `phone_forwarding` und `phone_line` mit
  `CallLine()` →
  `backend/upstall/crm/company_schema.sql`
- Live-Ereignis `crmti_change` → `backend/sse/sse-server.js`
- Anzeige → `src/core/views/call-history/call-history.view.vue`,
  `src/core/components/navbar/info-bar.component.vue`,
  `src/core/composables/useInfoBar.js`

> Hinweis: Voraussetzung für die Live-Anzeige ist ein laufender SSE-Server
> (Port 3001). Siehe Abschnitt „SSE-Server" in [install/README.md](../../install/README.md).

Die **Asterisk-/ODBC-Seite** (Telefonanlage) ist Server-Infrastruktur und liegt
außerhalb des Repos. Die folgenden Abschnitte beschreiben deren Einrichtung.

### Nicht angenommene Anrufe (rot)

`crmti_status` hält den Asterisk-`DIALSTATUS` des Anrufs. Da dieser erst **nach**
dem `Dial()` feststeht (`CallIn`/`CallOut` laufen davor), trägt die Funktion
`CallStatus(unique_id, status)` ihn nachträglich in die crmti-Zeile ein und löst
erneut `pg_notify('crmti_change')` aus. Im Dialplan (`extensions.ael`) steht dazu
nach jedem `Dial()`:

```
Dial(...);
Set(cstatus=${ODBC_CALLSTATUS(${UNIQUEID},${DIALSTATUS})});
```

Bei **ausgehenden** Anrufen läuft der Dialplan nach `Dial()` allerdings nicht
zuverlässig weiter (legt die Gegenseite auf/drückt weg oder der Anrufer selbst
auf, wird der Kanal beendet — die Zeile nach `Dial()` wird übersprungen). Deshalb
trägt dort zusätzlich ein **Hangup-Handler** (`h`-Extension) je Ausgangs-Kontext
den Status nach — der läuft beim Auflegen garantiert, `${DIALSTATUS}` ist dort
noch gesetzt:

```
context autoprofis1 {
    _0. => { ...; Dial(...); }
    h   => { Set(cstatus=${ODBC_CALLSTATUS(${UNIQUEID},${DIALSTATUS})}); }
}
```

`ODBC_CALLSTATUS` ist in `func_odbc.conf` definiert (Section `[CALLSTATUS]` →
`SELECT CallStatus(...)`). Ist `crmti_status` gesetzt und weder `ANSWER`
(DIALSTATUS) noch `ANSWERED` (CDR-Schreibweise), gilt der Anruf als **nicht angenommen** (eingehend verpasst bzw. ausgehend nicht
erreicht) und wird in Anrufliste und Info-Bar **rot** dargestellt
(`src/core/utils/callStatus.js`). Altdaten ohne Status bleiben unauffällig.

Eine `h`-Extension hilft nur, wenn das `Dial()` unmittelbar im Kontext steht.
Läuft es in einem Baustein (AEL-`macro`, also `Gosub`) wie `oserp-klingeln`,
sucht Asterisk beim Auflegen die `h`-Extension im Kontext des Bausteins, nicht
im aufrufenden — sie liefe nie. Dafür gibt es den Auflege-Handler des Kanals:

```
Set(CHANNEL(hangup_handler_push)=oserp-aufgelegt,s,1);
```

So meldet der Kontext `oserp-eingang` (neue Leitungen, siehe unten) einen
Anruf als verpasst, bei dem der Anrufer während des Klingelns auflegt
(`DIALSTATUS` = `CANCEL`). Die eingehenden Leitungen im bestehenden Wählplan
(`von-voip`) haben weder `h` noch Handler: Legt dort der Anrufer beim Klingeln
auf, bleibt der Anruf ohne Status und damit unauffällig.

### Leitungen, Weiterleitung aufs Handy, Ansage

Unter **Firmenkonfiguration → Telefon** steht je Leitung eine Kachel, die
zeigt, wohin Anrufe gerade gehen und welche Telefone klingeln. Ein Klick
darauf öffnet die Einstellungen der Leitung:

- **Diese Telefone klingeln**: die Telefone aus den SIP-Zugängen zum
  Ankreuzen. Ohne eigene Auswahl ist angekreuzt, was der Wählplan vorgibt.
- **Klingeldauer** in Sekunden, bevor der Anrufbeantworter übernimmt.
- **Anrufbeantworter** zum Einschalten, mit Ansagetext und der
  E-Mail-Adresse für die Nachrichten (siehe „Anrufbeantworter je Leitung").
  Hat die Leitung ihren Anrufbeantworter schon im Wählplan, steht hier statt
  des Schalters nur der Ansagetext.
- **Ansagetext** des Anrufbeantworters. `{name}` steht für den Namen eines
  bekannten Anrufers und entfällt bei unbekannten. Der Text wird über
  edge-tts gesprochen und gilt für bekannte wie unbekannte Anrufer.

Leere Felder heißen: es gilt, was im Wählplan steht.

Darunter stehen die Regeln der **Weiterleitung**: An bestimmten Tagen, zu
bestimmten Uhrzeiten oder in einem Zeitraum (Urlaub) gehen Anrufe auf ein
Handy. Je Regel wählbar: nur das Handy klingelt, das Handy klingelt mit, oder
das Handy klingelt erst, wenn in der Firma nach einer Wartezeit niemand
abnimmt. Mit **Feiertage** gilt eine Regel zusätzlich an jedem Feiertag, auch
wenn dessen Wochentag nicht gewählt ist (siehe „Feiertage"). Passen mehrere
Regeln, gewinnt die mit Zeitraum vor der Dauerregel, an einem Feiertag die
Regel mit „Feiertage" und die für eine einzelne Leitung vor der für alle
Leitungen.

Regeln stehen in `phone_forwarding`, Leitungen in `phone_line`. Asterisk fragt
bei jedem eingehenden Anruf über `ODBC_CALLLINE` → `CallLine(leitung,
anruf-id)` ab, was gerade gilt, und bekommt in einer Zeile Weiterleitungsziel,
Art, Wartezeit, Klingeldauer, den fertigen Ansagetext, die Telefone der
Leitung als Wählziel (`phone_line.devices` → `SIP/a&SIP/b`) und das Postfach
des Anrufbeantworters. Eine Änderung gilt deshalb ab dem nächsten Anruf, ohne
dass die Telefonanlage neu geladen wird. Neue Spalten kommen in `CallLine`
immer hinten dazu; die Telefonanlage liest sie der Reihe nach, sodass ältere
und neuere Stände von Datenbank und Wählplan zusammenpassen.

Im Wählplan ersetzt der Baustein `oserp-klingeln` das `Dial()` der eingehenden
Leitung:

```
&oserp-klingeln(Autoprofis,SIP/autoprofis1_fon&SIP/autoprofis2_fon,autoprofis1,45);
//              Leitung    Telefone                                Amt         Klingeldauer
```

„Leitung" ist der Name aus `ODBC_CALLIN`, „Amt" die SIP-Gegenstelle, über die
das Handy angerufen wird; Telefone und Klingeldauer gelten, wenn in
OpensourceERP keine gewählt sind. `DIALSTATUS` steht danach wie nach einem `Dial()` bereit,
Anrufbeantworter und `ODBC_CALLSTATUS` laufen unverändert weiter. Der
Ansagetext liegt in `${oserp_ansage}`:

```
if (${LEN(${oserp_ansage})} > 0) {
    AGI(edge-tts-ansage.agi,"${oserp_ansage}",de-DE-AmalaNeural,1.2);
} else {
    Playback(recordings/autoprofis-ansage);   // bisherige Ansage
}
```

Antwortet die Datenbank nicht, klingeln die Telefone wie gewohnt und es läuft
die bisherige Ansage.

Einmalige Einrichtung je Server (Vorlagen in `install/asterisk/`). Am
einfachsten aus OpensourceERP heraus: Fehlt die Einrichtung oder ist sie nach
einem Update veraltet, steht in der Firmenkonfiguration unter Telefon ein
Hinweis mit dem Knopf „Jetzt einrichten". Der Dialog fragt nach einem Benutzer
am Server und seinem Passwort — `root` oder ein Benutzer mit sudo-Recht,
vorgeschlagen wird der Besitzer der Installation — und startet damit das
Skript (`setupPhoneSystem` in `backend/api/oserp_config/phone_setup.php`).
Alles andere — Regeln, Leitungen, Anrufbeantworter, SIP-Zugänge — speichert
OpensourceERP ohne Root-Rechte.

Das Passwort geht nur über die Standardeingabe an `su` und `sudo`: Es steht
in keiner Kommandozeile, wird nicht gespeichert und nicht protokolliert. Als
`root` läuft das Skript über `su`, sonst über `su` und danach `sudo`. Es läuft
immer nur ein Versuch gleichzeitig. Ohne https warnt der Dialog, weil das
Passwort dann unverschlüsselt durchs Netz ginge.

Von Hand am Server geht es weiterhin:

```bash
./install/asterisk/weiterleitung-einrichten.sh        # Vorschau, ändert nichts
sudo ./install/asterisk/weiterleitung-einrichten.sh   # einrichten
./install/asterisk/weiterleitung-einrichten.sh -p     # nur prüfen: Exit 3 = es gibt etwas einzurichten
```

Den Prüfmodus `-p` ruft `getPhoneSystemStatus` bei jedem Laden der Seite auf
(`setup_pending`); daher weiß die Oberfläche auch nach einem Update, dass der
Wählplan erneuert werden muss.

Das Skript legt `oserp-weiterleitung.ael` nach `/etc/asterisk`, bindet die
Datei in `extensions.ael` ein, stellt jede eingehende Leitung (Block mit
`ODBC_CALLIN`) um, lässt Ansagen über `edge-tts-ansage.agi` den Text aus
OpensourceERP sprechen und ergänzt `[CALLLINE]` in `func_odbc.conf`. Für den
Anrufbeantworter je Leitung kommt `oserp-ansage.agi` in den AGI-Ordner, und
die `voicemail.conf` wird einmalig als `voicemail.conf.vor-oserp` gesichert.
Vorher prüft `aelparse` den neuen Wählplan, die bisherigen Dateien bleiben als
`*.vor-weiterleitung-<Zeitstempel>` erhalten, ein zweiter Lauf ändert nichts.
Übernimmt die Telefonanlage den neuen Stand nicht oder endet das Skript
mitten im Einspielen (Fehler, Strg+C), stellt es die Sicherungen zurück und
lädt den alten Wählplan wieder; dieser Rückbau läuft zu Ende, auch wenn noch
einmal Strg+C gedrückt wird. Antwortet die Telefonanlage gar nicht, ändert
es nichts. Die Konfigurationsseite meldet, solange die Einbindung
fehlt, und zeigt Leitungen, die den Baustein noch nicht aufrufen, als „noch
nicht eingebunden".

Der Anruf zum Handy läuft über dieselbe Gegenstelle wie ausgehende Gespräche
der Leitung. Der Angerufene sieht deshalb die Nummer der Firma, nicht die des
Anrufers.

### Feiertage

Der Abschnitt **Feiertage** auf derselben Seite legt fest, welche Tage als
Feiertag zählen. Oben steht das **Bundesland**: „Automatisch" nimmt das
Bundesland der Firmenanschrift (über die Postleitzahl), daneben lassen sich
alle 16 Länder wählen oder „Keines – nur eigene Tage". Darunter stehen die
Tage als Kacheln, jede mit ihrem nächsten Termin; ein Klick schaltet einen Tag
aus oder ein:

- **Gesetzliche Feiertage** des Bundeslands, von Anfang an eingeschaltet.
- **Weitere freie Tage**: Heiligabend und Silvester (eingeschaltet),
  Rosenmontag, Faschingsdienstag und Feiertage, die nur in Teilen eines
  Landes gelten (ausgeschaltet).
- **Eigene Tage** der Firma, jedes Jahr oder nur in einem Jahr.

An den eingeschalteten Tagen gelten die Weiterleitungen mit „Feiertage"
zusätzlich. Die Regeln stehen in `holiday_rule` (fester Tag, Abstand zum
Ostersonntag oder „letzter Wochentag vor einem Datum", je mit den Ländern, in
denen sie gelten), die Länder in `holiday_region`, die Wahl des Landes in
`defaults_oserp.holiday_region`. Die Termine rechnet die Datenbank für jedes
Jahr selbst aus, ohne Netz: `holidays(von, bis)` liefert die Feiertage eines
Zeitraums, `is_holiday(tag)` beantwortet die Frage der Telefonanlage,
`holiday_name(tag)` nennt den Feiertag. Ändert ein Land seine Feiertage, kommt
die neue Regel mit dem nächsten Update; die Wahl der Firma (ein/aus) bleibt
dabei stehen.

Bei Regeln über Mitternacht („22 bis 6 Uhr") zählt für Wochentag, Feiertag
und Zeitraum der Tag, an dem die Regel begonnen hat.

### Anrufbeantworter je Leitung

Im Dialog einer Leitung lässt sich ein **Anrufbeantworter einschalten**. Hebt
niemand ab, spricht die Telefonanlage den Ansagetext, nimmt nach dem
Signalton eine Nachricht auf und schickt sie als Anhang an die hinterlegte
E-Mail-Adresse. Das geht auch bei Leitungen, die in OpensourceERP neu angelegt
wurden und keinen eigenen Eintrag im Wählplan haben. Ohne Klingeldauer hebt
der Anrufbeantworter nach 30 Sekunden ab.

Beim Speichern legt OpensourceERP das Postfach der Leitung in der
`voicemail.conf` an (Abschnitt `[oserp]`, Name aus `phone_line_mailbox()`:
lesbarer Leitungsname plus Prüfsumme) und lädt die Postfächer neu
(`voicemail reload`). Wie bei den SIP-Zugängen ändert Asterisk seine Datei
selbst über das Manager Interface; gespeichert wird in der Datenbank erst,
wenn das Postfach in der Telefonanlage steht. Die PIN wird ausgewürfelt und
verlässt die Telefonanlage nie. Beim Ausschalten verschwindet das Postfach,
aufgenommene Nachrichten bleiben auf der Anlage liegen.

Im Wählplan erledigt das der Baustein `oserp-klingeln`: Nennt `CallLine` ein
Postfach und wurde der Anruf nicht angenommen, meldet er den verpassten Anruf
(`ODBC_CALLSTATUS`), spricht den Text über `oserp-ansage.agi` (edge-tts und
sox), ruft `VoiceMail()` auf und legt danach auf — was im Wählplan der Leitung
hinter dem Aufruf steht, läuft nach dem Anrufbeantworter nicht mehr.

Die Sprachdatei wird je Text einmal erzeugt und wiederverwendet
(`<spool>/oserp-ansage/`, 30 Tage nach dem letzten Abspielen gelöscht).
Erzeugt wird im Hintergrund, losgelöst vom Anruf: Das Skript wartet darauf
höchstens acht Sekunden, der Anrufer hört solange weiter das Freizeichen —
angenommen wird der Anruf erst, wenn die Ansage bereitliegt. Dauert es länger
oder lässt sich der Text gar nicht sprechen (kein Netz), hört dieser Anrufer
die Standardansage der Telefonanlage; die Sprachdatei wird trotzdem fertig und
steht dem nächsten Anrufer zur Verfügung. Der Ansagetext ist auf 600 Zeichen
begrenzt: Er reist bei jedem Anruf mit den übrigen Einstellungen zur
Telefonanlage, ein überlanger Text verdrängte dort Telefone und Postfach.

Eine am Telefon geänderte PIN des Postfachs bleibt beim Speichern erhalten.
Der Name des Postfachs hängt am Namen der Firmendatenbank. Nach einem Umzug
unter einen anderen Datenbanknamen meldet die Oberfläche an der Leitung, dass
das Postfach fehlt — einmal Speichern legt es unter dem neuen Namen an.

Voraussetzungen an der Telefonanlage: die Anwendungen `VoiceMail()` und
`AGI()` (Module `app_voicemail`, `res_agi`), eine `voicemail.conf` mit
funktionierendem E-Mail-Versand, `edge-tts` und `sox` im Suchpfad des
Asterisk-Dienstes sowie die aktuelle Einrichtung durch das Skript. Was fehlt,
nennt die Oberfläche an der Leitung; eine ältere Einrichtung erkennt sie und
bittet, das Skript noch einmal auszuführen.

Nimmt bei einer Weiterleitung die Mobilbox des Handys ab, gilt der Anruf als
angenommen; der Anrufbeantworter der Leitung kommt dann nicht zum Zug.

### SIP-Zugänge

Dieselbe Seite listet die Einträge der `sip.conf`: **Leitungen** (Asterisk
meldet sich bei Router oder Anbieter an, `host` = Adresse) und **Telefone**
(melden sich bei Asterisk an, `host=dynamic`), jeweils mit Anmeldezustand.
Ändern lassen sich Adresse, Benutzername, Passwort und bei Telefonen die
Leitung für ausgehende Gespräche; neue Einträge übernehmen die übrigen
Einstellungen vom ersten vorhandenen derselben Art.

OpensourceERP hält keine Kopie und schreibt die Datei nicht selbst: Asterisk
liest und ändert seine `sip.conf` über das Manager Interface
(`GetConfig`/`UpdateConfig`) und lädt danach SIP neu (`sip reload`). Dafür
braucht es weder root noch ein Passwort beim Speichern, nur das Recht `config`
des AMI-Benutzers in `manager.conf`:

```ini
[clickToCall]
read  = …,command,config
write = …,command,config
```

Vor jeder Änderung legt Asterisk den bisherigen Stand als
`sip.oserp-sicherung.conf` ab, den ursprünglichen einmalig als
`sip.vor-oserp.conf`. Beim ersten Schreiben bringt Asterisk die Datei in
seine eigene Schreibweise (`schlüssel = wert`, Kopfzeile „Automatically
generated"); Kommentare bleiben erhalten. Passwörter gehen nie an die
Oberfläche.

Wird eine in OpensourceERP angelegte Leitung (Kontext `oserp-eingang`)
gelöscht, verschwinden mit ihr auch ihre Einstellungen (`phone_line`) und das
Postfach ihres Anrufbeantworters; aufgenommene Nachrichten bleiben auf der
Anlage liegen. Lehnt die Telefonanlage das Löschen ab oder scheitert die
Datenbank, bleiben Zugang und Einstellungen stehen. Passwort und Benutzername dürfen nicht mit
`>` beginnen — das Zeichen verschluckt Asterisk beim Schreiben. Dasselbe gilt
für Leerzeichen am Anfang oder Ende des Passworts: Asterisk schneidet sie ab,
es gälte ein anderes Passwort als das eingegebene.

Grenzen: unterstützt wird `chan_sip` (`sip.conf`), nicht PJSIP.

### Neue Leitungen und Telefone ohne Wählplan-Eintrag

Was in den SIP-Zugängen neu angelegt wird, braucht keine Änderung am
Wählplan. `oserp-weiterleitung.ael` bringt dafür zwei allgemeine Kontexte mit:

- **`oserp-eingang`** nimmt die Anrufe einer neuen Leitung an. Die Leitung
  steht in der `sip.conf` mit `context=oserp-eingang` und heißt überall wie
  ihr SIP-Zugang (`callbackextension`). Der Kontext meldet den Anruf
  (`ODBC_CALLIN`), nimmt ihn auf und ruft `oserp-klingeln` ohne vorgegebene
  Telefone auf: es klingelt, was an der Leitung angekreuzt ist. Die Leitung
  erscheint sofort bei den Kacheln, auch bevor der erste Anruf kam. Einen
  Anrufbeantworter bekommt sie über den Schalter an der Leitung. Legt der
  Anrufer beim Klingeln auf, meldet der Kontext `oserp-aufgelegt` den Anruf
  als verpasst (Auflege-Handler, siehe „Nicht angenommene Anrufe").
- **`oserp-telefon`** wählt für Telefone hinaus, deren Leitung keinen eigenen
  Kontext im Wählplan hat. Das Telefon steht dann mit `context=oserp-telefon`
  und `setvar=OSERP_LEITUNG=<Leitung>` in der `sip.conf`; gewählt wird über
  `SIP/<Nummer>@<Leitung>`, mit `ODBC_CALLOUT`, Aufnahme und
  `ODBC_CALLSTATUS` wie bei den vorhandenen Leitungen.

Beim Speichern eines Telefons entscheidet OpensourceERP selbst: Gibt es im
Wählplan einen Kontext mit dem Namen der gewählten Leitung, bekommt das
Telefon diesen (bisheriges Verhalten), sonst `oserp-telefon` samt Variable.
Vorhandene Leitungen und Telefone bleiben unverändert in ihren Kontexten.

Nach einem Update von OpensourceERP, das diese Datei ändert, das
Einrichtungsskript noch einmal ausführen: es erneuert `oserp-weiterleitung.ael`
und die Abfrage in `[CALLLINE]`. Bis dahin arbeitet eine ältere Einrichtung
weiter; nur die neuen Funktionen fehlen.

---

## ⚠️ Beim Datenbank-Wechsel anpassen

Asterisk schreibt über den ODBC-DSN `crmti` in **eine fest konfigurierte
Datenbank**. Welche das ist, steht **ausschließlich** in `/etc/odbc.ini`,
Section `[crmti]`:

```ini
[crmti]
...
Database    = ap_rebuild      # ← muss auf die AKTUELLE Firmendatenbank zeigen
Servername    = localhost
Username    = postgres
Port        = 5432
```

Wird die Firmendatenbank gewechselt (z. B. `autoprofis_gmbh` → `ap_rebuild`),
**muss diese Zeile geändert werden**, sonst landen eingehende Anrufe weiter in
der alten DB und erscheinen in OSERP nicht mehr.

```bash
# DB-Namen in der [crmti]-Section umstellen:
sudo sed -i '/^\[crmti\]/,/^\[/ s/^Database\s*=.*/Database\t= ap_rebuild/' /etc/odbc.ini
sed -n '/^\[crmti\]/,/^\[/p' /etc/odbc.ini    # prüfen

# Asterisk ODBC neu laden + Verbindung testen:
sudo asterisk -rx "odbc reload"
sudo asterisk -rx "odbc show"                 # crmti -> Connected: Yes
```

Die Tabelle `crmti`, der Trigger `trg_crmti_notify` und die Funktionen
`CallIn`/`CallOut` sind in jeder aus dem CRM-Schema erzeugten DB bereits
vorhanden — es ist also nur der DB-Name in `odbc.ini` umzustellen.

> Der zweite DSN `[crmtihandel]` (Mandant „Handel") und `res_pgsql.conf`
> (`dbname=asterisk`, Asterisks eigene Realtime-DB) sind hiervon **nicht**
> betroffen.

---

## Einrichtung Asterisk

Vorlagen aus `crmti/asterisk/` nach `/etc/asterisk/` kopieren, dann anpassen:

| Datei | Inhalt |
|-------|--------|
| `extensions.conf` | umbenennen oder löschen (Wählplan kommt aus der `.ael`) |
| `sip.conf` | Zugangsdaten zum VoIP-Provider und Rufnummern |
| `extensions.ael` | Wählplan: was bei ein-/ausgehenden Gesprächen passiert (an `sip.conf` anpassen). Ruft `ODBC_CALLIN`/`ODBC_CALLOUT` auf und schneidet via `MixMonitor` mit |
| `res_odbc.conf` | ODBC-Zugang (DSN `crmti`, Benutzer/Passwort) |
| `res_pgsql.conf` | Asterisks eigene Realtime-DB (**nicht** die Firmen-DB) |
| `func_odbc.conf` | Definiert `CALLIN`/`CALLOUT` → `dsn=crmti`, ruft `CallIn()`/`CallOut()`. **Nicht modifizieren** |

Damit OSERP/Webserver die Anrufaufzeichnungen abspielen kann:

```bash
usermod -a -G asterisk www-data
```

## Einrichtung ODBC

```bash
apt install unixodbc unixodbc-dev odbc-postgresql
cpan Mozilla::CA

# Treiber registrieren (füllt /etc/odbcinst.ini):
odbcinst -i -d -f /usr/share/psqlodbc/odbcinst.ini.template
```

`/etc/odbc.ini` mit der Vorlage aus `crmti/etc/odbc.ini` füllen und
**Datenbankname, Passwort und Treiberpfad** anpassen (siehe Warnhinweis oben).
Den Treiberpfad ggf. ermitteln mit:

```bash
find / -name 'lib*odbc*.so'
```

## Testen

```bash
sudo systemctl restart asterisk        # oder: /etc/init.d/asterisk restart
sudo asterisk -vvvvvvr                  # Asterisk-Konsole

# in der Konsole:
odbc show          # crmti -> Connected: Yes
sip show peers     # SIP-Verbindungen
sip reload         # SIP neu einlesen
ael reload         # Wählplan neu einlesen
```

Anschließend testweise anrufen → der Eintrag muss in `<firmen-db>.crmti` landen
und sofort in der OSERP-Anrufliste/Info-Bar erscheinen.

## Hardware

In der FritzBox je Nebenstelle ein IP-Telefon einrichten (Beispiel):

```
Internetnummer 2000
Benutzername   2000
Kennwort       <geheim>
Registrar      <IP-des-Servers>:5070
Proxyserver    <IP-des-Servers>:5070
```

> Hinweis: Die FritzBox Fon kann die aus der Datenbank ermittelten Kundennamen
> nicht auf dem Display darstellen.

Ist keine Telefon-Hardware zur Hand, hilft ein Softphone:

```bash
apt install twinkle
```

## Weiterführend

- Das Asterisk-Buch: <http://www.das-asterisk-buch.de>
- ODBC für Asterisk:
  <http://asteriskdocs.org/en/3rd_Edition/asterisk-book-html-chunk/installing_configuring_odbc.html>

---

*Diese Doku basiert auf der ursprünglichen `INSTALL.TXT` der CRMTI-Komponente
(R. Zimmermann) und wurde für OpensourceERP modernisiert.*
