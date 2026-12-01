# Stimmungsdienst des Handelssystems (FinBERT, lokal)

Kleiner HTTP-Dienst auf `127.0.0.1:3004`, der Schlagzeilen einzeln einordnet:
positiv / negativ / neutral. Die Trading-Engine ruft ihn bei jedem Lauf für neue
Schlagzeilen auf und bildet daraus einen laufenden Risikowert
(`TradingNews::sentiment`, siehe `dev/trading.md`, Abschnitt „Nachrichten“).

Warum kein Sprachmodell: ein lokaler LLM braucht auf einem Rechner ohne
Grafikkarte für 80 Schlagzeilen über 20 Minuten und viele GB RAM. FinBERT
(`ProsusAI/finbert`, rund 110 Mio. Parameter) braucht etwa 0,4 s je Schlagzeile
auf zwei Kernen und rund 400 MB RAM. Dafür schreibt es keinen Text — die
Zusammenfassung liefert weiter das Sprachmodell, aber nur noch bei Sprüngen.

## Einrichten

    cd backend/trading-sentiment && ./install.sh
    cp ../../install/oserp-trading-sentiment.service ~/.config/systemd/user/
    systemctl --user daemon-reload && systemctl --user enable --now oserp-trading-sentiment
    curl -s 127.0.0.1:3004/health

Danach im Handelssystem unter Einstellungen → Nachrichten die Adresse
`http://127.0.0.1:3004` eintragen (firmenweit, nur Systemadministrator).
Leer = Dienst wird nicht benutzt, die Engine arbeitet im festen Takt.

## Grenzen

- Das Modell kennt nur Englisch: Quellen mit `language <> 'en'` in
  `news_sources_trading` werden nicht eingeordnet.
- Es liefert Stimmung, kein Urteil. Der Risikowert daraus ist eine Faustformel
  und nicht an Kursen geprüft — er wirkt deshalb wie alle Nachrichten nur dämpfend.
- Last: `SENTIMENT_THREADS=2`, `Nice=10`, `MemoryMax=2G` in der Unit.
