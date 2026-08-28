# MCP-Server „Barrierefrei unterwegs"

Öffentlicher, **lesender** [MCP](https://modelcontextprotocol.io)-Server über die Daten der App
„Ferien und Essen im Rollstuhl / Barrierefrei unterwegs". Damit können KI-Assistenten
(z. B. Claude) direkt in den Daten suchen:

| Tool | Zweck |
|---|---|
| `suche_restaurants` | ~84.000 rollstuhlgerechte Restaurants/Cafés (Umkreis, Stadt, Name, WC-/Zugangs-Filter) |
| `suche_orte` | ~106.000 Behindertenparkplätze, ~31.000 barrierefreie Toiletten, ~9.000 Hotels (Umkreis) |
| `naechste_toilette` | Kurzform: die 5 nächsten barrierefreien Toiletten |
| `suche_unterkuenfte` | ~3.500 redaktionell geprüfte rollstuhlgerechte Unterkünfte (Region, Typ, Personen, Haustier, Umkreis) |
| `details` | Vollständiger Datensatz zu einer id/url |
| `statistik` | Überblick über den Datenbestand |

Die Daten sind dieselben JSON-Feeds, die auch die Apps laden
(`restaurants.ploetzlich-querschnitt.de`, `ferienhaeuser.ploetzlich-querschnitt.de`) –
der Server hält sie in einer SQLite-Datenbank mit Geo-Index und beantwortet gezielte Anfragen,
statt dass ein Assistent 29-MB-Dateien laden müsste.

**Attribution:** Die Daten basieren auf © OpenStreetMap-Mitwirkenden (ODbL) und eigener
Recherche; jeder Tool-Aufruf liefert den Hinweis mit.

## Lokal ausprobieren

```bash
cd mcp-server
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
.venv/bin/python build_db.py            # nutzt die Seeds aus dem Repo
.venv/bin/python server.py              # Streamable HTTP auf http://127.0.0.1:8765/mcp
# oder für Claude Code / lokale Clients:
.venv/bin/python server.py --transport stdio
```

In Claude Code registrieren: `claude mcp add barrierefrei -- /pfad/.venv/bin/python /pfad/server.py --transport stdio`

## Deployment auf dem VPS (analog zum osm-push-tool)

1. Verzeichnis `mcp-server/` nach `/home/USER/mcp-server` kopieren, venv anlegen,
   `pip install -r requirements.txt`.
2. Datenbank bauen: `.venv/bin/python build_db.py --download`
   (lädt die publizierten Feeds; die DB wird atomar getauscht, der Server kann weiterlaufen).
3. `deploy/mcp-server.service` nach `/etc/systemd/system/` (USER ersetzen),
   `systemctl enable --now mcp-server`.
4. Tägliches Daten-Update: `deploy/mcp-daten-update.service` + `.timer` installieren,
   `systemctl enable --now mcp-daten-update.timer`. Nach dem Tausch der DB-Datei einmal
   `systemctl restart mcp-server` ergänzen (im Service als `ExecStartPost`), falls der
   Server Verbindungen offen hält – aktuell öffnet er die DB pro Anfrage neu, ein Neustart
   ist daher nicht nötig.
5. DNS: `mcp.ploetzlich-querschnitt.de` auf den VPS zeigen lassen.
6. `deploy/nginx-mcp.conf` nach `/etc/nginx/sites-available/mcp`, verlinken,
   `nginx -t && systemctl reload nginx`, dann `certbot --nginx -d mcp.ploetzlich-querschnitt.de`.

Der MCP-Endpunkt ist danach: **`https://mcp.ploetzlich-querschnitt.de/mcp`**

Der Server läuft absichtlich ohne Authentifizierung: Er ist read-only und die zugrunde
liegenden Feeds sind ohnehin öffentlich. Missbrauchsschutz übernimmt nginx (Rate-Limit,
10 Anfragen/s je IP).

## Als Connector nutzen

- **Claude (claude.ai / Apps):** Einstellungen → Connectors → „Custom Connector hinzufügen" →
  URL `https://mcp.ploetzlich-querschnitt.de/mcp`, keine Authentifizierung.
- **Claude Code:** `claude mcp add --transport http barrierefrei https://mcp.ploetzlich-querschnitt.de/mcp`
- Andere MCP-fähige Clients (z. B. ChatGPT Developer Mode, Cursor) analog per URL.

## Dateien

- `server.py` – der MCP-Server (FastMCP, Streamable HTTP, stateless)
- `build_db.py` – baut `daten.db` aus den drei Feeds (lokal oder per `--download`)
- `deploy/` – systemd-Units und nginx-Konfiguration
