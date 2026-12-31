# Anschreiben an die Redaktion

**An:** heise online, Redaktion Open Source / c't (Hinweisformular oder Redaktionsadresse von heise.de)
**Betreff:** Werkstatt aus Brandenburg veröffentlicht eigenes ERP unter AGPL – kompatibel zu kivitendo

Guten Tag,

wir sind ein kleiner Betrieb aus Rehfelde bei Berlin mit eigener Kfz-Werkstatt und haben über Jahre die Werkstattlösung LxCars als Erweiterung zu Lx-Office und kivitendo entwickelt. Weil die alte Codebasis nicht mehr zu halten war, haben wir die Software neu geschrieben. Daraus ist OSERP geworden, ein vollständiges, webbasiertes ERP-System unter der AGPL, das seit März 2026 öffentlich auf GitHub liegt und im eigenen Betrieb täglich läuft.

Vielleicht ist das ein Thema für Sie: ein Handwerksbetrieb, der seine Software selbst baut, offenlegt und dabei mit den Datenbanken von kivitendo kompatibel bleibt. Die Pressemitteilung finden Sie unten, eine öffentliche Demo zum Ausprobieren unter https://demo.opensourceerp.dev (Zugangsdaten sind vorausgefüllt). Für Rückfragen oder einen Termin in der Werkstatt stehe ich gern zur Verfügung.

Viele Grüße
Ronny Zimmermann
Inter-Data, Rehfelde
[Telefon] · [E-Mail]

---

# Pressemitteilung

## OSERP: Freies Web-ERP aus einer Brandenburger Kfz-Werkstatt

*Rehfelde, [Datum]* – Die Firma Inter-Data aus Rehfelde (Märkisch-Oderland) hat mit OSERP ein webbasiertes ERP-System für kleine und mittlere Betriebe unter der GNU Affero General Public License (AGPL 3.0) veröffentlicht. Der Quelltext steht auf GitHub, eine öffentliche Demo ist ohne Anmeldung nutzbar.

OSERP ist aus der Praxis entstanden. Inter-Data hat über viele Jahre LxCars entwickelt, eine Branchenlösung für Kfz-Werkstätten auf Basis von Lx-Office und dessen Nachfolger kivitendo. Ein LxCars-Paket lag schon 2013 im Download-Bereich von Lx-Office. Die alte Codebasis war zuletzt technisch kaum noch zu pflegen, deshalb wurde die Software neu geschrieben. LxCars ist jetzt eine Erweiterung, die sich in OSERP einschalten lässt. Das alte Repository wurde im Oktober 2026 mit Verweis auf OSERP eingestellt.

Eine Besonderheit ist die Kompatibilität: OSERP arbeitet mit dem Datenbankschema von kivitendo. Betriebe, die kivitendo einsetzen, können ihre bestehende Datenbank weiterverwenden, ohne Kunden, Artikel, Belege oder Buchungen umzuwandeln. Eigene Erweiterungen legt OSERP in zusätzlichen Tabellen ab. OSERP lässt sich aber auch ohne kivitendo betreiben; ein Einrichtungsassistent legt Datenbank, Administrator und Firmen an.

Der Funktionsumfang reicht von Kunden- und Lieferantenverwaltung über die Belegkette von Angebot bis Rechnung, Lager und Inventur bis zu Buchhaltung, Bankabgleich, Umsatzsteuer-Voranmeldung und DATEV-Export. Dazu kommen ein E-Mail-Client, eine Anbindung an WhatsApp Business, Telefonie, Kalender und ein internes Wiki. Mit LxCars verwaltet eine Werkstatt Fahrzeuge samt HU-Terminen und Wartungsständen, Werkstattaufträge mit Arbeitsanweisungen und Zeiterfassung sowie einen vereinfachten Modus für Mechaniker. Die Oberfläche ist in 21 Sprachen übersetzt.

Technisch setzt OSERP auf Vue.js im Browser, PHP und PostgreSQL auf dem Server sowie einen kleinen Node.js-Dienst, der Benachrichtigungen per Server-Sent Events verteilt. Die Software läuft auf eigenen Linux-Servern oder in Docker, ohne Cloud-Zwang. Neue Versionen erscheinen fortlaufend; die aktuelle Version trägt die Nummer 153.

„Jede Funktion ist entstanden, weil sie in unserer Werkstatt oder bei einem Kunden gebraucht wurde", sagt Entwickler Ronny Zimmermann. [Zitat bitte selbst formulieren oder anpassen.]

Inter-Data finanziert die Entwicklung über Wartungs- und Serviceverträge, nicht über Lizenzgebühren.

**Links**
Projektseite: https://opensourceerp.dev
Quelltext: https://github.com/Ciatronical/opensource-erp
Demo: https://demo.opensourceerp.dev
LxCars: https://lxcars.de

**Kontakt**
Inter-Data, Ronny Zimmermann, Bahnhofstr. 23, 15345 Rehfelde
[Telefon] · [E-Mail]
