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
| `search` / `fetch` | ChatGPT-Deep-Research-Standardtools (Freitext + Details) |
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

Voraussetzungen: Debian/Ubuntu-VPS mit nginx + certbot (wie beim osm-push-tool),
Python ≥ 3.10, ein Benutzer mit sudo. Überall `USER` durch den VPS-Benutzernamen ersetzen.

### 1. Dateien auf den VPS kopieren

Vom eigenen Rechner (aus dem Repo-Verzeichnis):

```bash
rsync -av --exclude .venv --exclude 'daten.db*' mcp-server/ USER@SERVER:/home/USER/mcp-server/
```

### 2. venv anlegen und Datenbank bauen (auf dem VPS)

```bash
ssh USER@SERVER
cd ~/mcp-server
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
.venv/bin/python build_db.py --download    # lädt die drei Feeds, baut daten.db (~47 MB)
```

### 3. Probelauf und lokaler Test

```bash
.venv/bin/python server.py    # lauscht auf 127.0.0.1:8765
```

In einem zweiten Terminal prüfen (muss eine JSON-Antwort mit `"Barrierefrei unterwegs"` liefern):

```bash
curl -s -X POST http://127.0.0.1:8765/mcp \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"curl","version":"0"}}}'
```

Und ein echter Tool-Aufruf:

```bash
curl -s -X POST http://127.0.0.1:8765/mcp \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  -d '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"statistik","arguments":{}}}'
```

Danach den Probelauf mit Strg+C beenden.

### 4. systemd-Dienst einrichten

```bash
sudo cp deploy/mcp-server.service /etc/systemd/system/
sudo sed -i 's/USER/DEIN_BENUTZER/g' /etc/systemd/system/mcp-server.service
sudo systemctl daemon-reload
sudo systemctl enable --now mcp-server
systemctl status mcp-server          # muss "active (running)" zeigen
journalctl -u mcp-server -f          # Logs live mitlesen
```

### 5. Tägliches Daten-Update (04:30 Uhr)

```bash
sudo cp deploy/mcp-daten-update.service deploy/mcp-daten-update.timer /etc/systemd/system/
sudo sed -i 's/USER/DEIN_BENUTZER/g' /etc/systemd/system/mcp-daten-update.service
sudo systemctl daemon-reload
sudo systemctl enable --now mcp-daten-update.timer
systemctl list-timers | grep mcp     # nächste Ausführung prüfen
sudo systemctl start mcp-daten-update.service   # einmal von Hand testen
```

Die DB wird atomar getauscht; der Server öffnet sie pro Anfrage neu, ein Neustart nach
dem Update ist nicht nötig.

### 6. DNS-Eintrag

Beim DNS-Anbieter (dort, wo `ploetzlich-querschnitt.de` verwaltet wird) einen A-Record
anlegen: `mcp` → IP des VPS (ggf. zusätzlich AAAA für IPv6, gleiche Werte wie bei
`osm-push`). Prüfen mit:

```bash
dig +short mcp.ploetzlich-querschnitt.de
```

### 7. nginx + TLS

```bash
sudo cp deploy/nginx-mcp.conf /etc/nginx/sites-available/mcp
sudo ln -s /etc/nginx/sites-available/mcp /etc/nginx/sites-enabled/mcp
sudo nginx -t && sudo systemctl reload nginx
sudo certbot --nginx -d mcp.ploetzlich-querschnitt.de
```

### 8. Test von außen

Denselben `initialize`-curl wie in Schritt 3, nur gegen
`https://mcp.ploetzlich-querschnitt.de/mcp` – von einem beliebigen Rechner aus.

Der MCP-Endpunkt ist danach: **`https://mcp.ploetzlich-querschnitt.de/mcp`**

Der Server läuft absichtlich ohne Authentifizierung: Er ist read-only und die zugrunde
liegenden Feeds sind ohnehin öffentlich. Missbrauchsschutz übernimmt nginx (Rate-Limit,
10 Anfragen/s je IP).

### Betrieb

- Logs: `journalctl -u mcp-server -f`
- Neustart nach Code-Update: `rsync` wie in Schritt 1, dann `sudo systemctl restart mcp-server`
- Daten sofort aktualisieren: `sudo systemctl start mcp-daten-update.service`

## Als Connector nutzen

- **Claude (claude.ai, Desktop- und Mobile-App):** Einstellungen → Connectors →
  „Custom Connector hinzufügen" → Name „Barrierefrei unterwegs", URL
  `https://mcp.ploetzlich-querschnitt.de/mcp`, keine Authentifizierung (OAuth-Felder leer
  lassen). Danach im Chat den Connector über das Werkzeug-/Suchmenü aktivieren.
- **Claude Code:** `claude mcp add --transport http barrierefrei https://mcp.ploetzlich-querschnitt.de/mcp`
- Andere MCP-fähige Clients (z. B. ChatGPT Developer Mode, Cursor) analog per URL.

## Beispiel-Prompts zum Testen

- „Finde barrierefreie Restaurants mit rollstuhlgerechtem WC in der Nähe des Kölner Doms."
- „Wo ist die nächste barrierefreie öffentliche Toilette am Marienplatz in München?"
- „Wir suchen ein rollstuhlgerechtes Ferienhaus an der Nordsee für 4 Personen, Hund soll mit – was gibt es?"
- „Gibt es Behindertenparkplätze rund um den Leipziger Hauptbahnhof? Welche sind kostenlos?"
- „Plane einen barrierefreien Nachmittag in Freiburg: Café mit stufenlosem Zugang, barrierefreie Toilette und Parkplatz in der Innenstadt."
- „Rollstuhlgerechtes Hotel in Wien, Innenstadtnähe – mit Details zur Barrierefreiheit."
- „Wie viele Einträge hat der Datensatz insgesamt?" (ruft `statistik` auf)

## Dateien

- `server.py` – der MCP-Server (FastMCP, Streamable HTTP, stateless)
- `build_db.py` – baut `daten.db` aus den drei Feeds (lokal oder per `--download`)
- `deploy/` – systemd-Units und nginx-Konfiguration
