# OSM-Push-Tool

Kleine Flask-Web-App, um **geprüfte** Barrierefreiheits-Angaben aus Supabase
nach OpenStreetMap zu spielen – bestehende Knoten **anreichern** oder neue Orte
**anlegen**. Läuft auf dem VPS, nicht in der iOS-App.

Konzept: siehe `../Ferien und Essen im Rollstuhl/Backend/osm-rueckspielung-konzept.md`.

## Voraussetzungen

1. **Supabase-Migration** ausgeführt: `Backend/osm_rueckspielung.sql`
   (Spalten `osm_freigabe`, `osm_push`, `osm_status`, …).
2. **OSM-OAuth-App** registriert: osm.org → *Einstellungen → OAuth 2 applications*
   → neue App, Redirect-URI `https://osm-push.ploetzlich-querschnitt.de/oauth/callback`,
   Scopes `read_prefs` + `write_api`. Client-ID/Secret notieren.
3. **OSM-Konto** für die Edits: dein bestehendes Konto **`ploetzlich-querschnitt`**.
   Damit einloggen, wenn das Tool „Mit OSM verbinden" anbietet. (Da du echter
   Mapper bist und jeden Edit selbst prüfst, ist das community-konform – kein
   anonymer Bot.)

> ⚠️ **Zuerst in der Sandbox testen!** `OSM_SANDBOX=1` nutzt
> `master.apis.dev.openstreetmap.org` – die echte Karte bleibt unberührt.
> Für die Sandbox brauchst du ein **separates** Konto + OAuth-App **dort**.
> Erst wenn alles passt, `OSM_SANDBOX=0` setzen.

## Lokal starten

```bash
cd osm-push-tool
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env      # ausfüllen
python app.py             # http://127.0.0.1:5000
```

## Auf dem VPS (gunicorn + nginx)

```bash
cd ~/osm-push-tool
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env && $EDITOR .env
gunicorn -w 2 -b 127.0.0.1:5000 app:app
```

Als Dienst (systemd), Beispiel `/etc/systemd/system/osm-push.service`:

```ini
[Unit]
Description=OSM Push Tool
After=network.target
[Service]
WorkingDirectory=/home/USER/osm-push-tool
ExecStart=/home/USER/osm-push-tool/.venv/bin/gunicorn -w 2 -b 127.0.0.1:5000 app:app
Restart=on-failure
[Install]
WantedBy=multi-user.target
```

nginx davor (TLS-Terminierung, Reverse Proxy auf `127.0.0.1:5000`) – die
Redirect-URI der OAuth-App muss exakt auf die öffentliche HTTPS-URL zeigen.

## Sicherheit

- `.env` **niemals** committen (steht in `.gitignore`). Enthält den
  **Service-Role-Key** und OSM-Secrets – nur auf dem VPS.
- Tool per `ADMIN_PASSWORD` geschützt; zusätzlich hinter nginr/Basic-Auth
  oder IP-Whitelist sinnvoll.

## Bedienung

1. Einloggen → **Mit OSM verbinden** (dediziertes Konto).
2. **Belege** reichern bestehende OSM-Knoten an (Node-ID kommt aus
   `restaurant_key = osm-node-…`). Werte (`yes/limited/no`) wählst du anhand
   von Text/Foto.
3. **Vorschläge** legen neue Knoten an (Name, `amenity`, lat/lon, Tags).
4. Jeder Push schreibt Changeset-ID/Version zurück nach Supabase; erledigte
   Einträge verschwinden aus der Liste.
