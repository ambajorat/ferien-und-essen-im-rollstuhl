#!/usr/bin/env python3
"""
BfR (Barrierefreies Reisen) – Rollstuhlzugänglichkeit pro CH-Haltestelle.

Zieht täglich den offiziellen SBB/BAV-Datensatz "bfr-rollstuhl" vom
opentransportdata.swiss-CKAN und schreibt für jeden CH-Bahnhof, ob er
rollstuhlfahrend selbstständig, nur mit Assistenz oder gar nicht
nutzbar ist. Basis für den Schweiz-Layer der App (Ersatz für den
eingezogenen Live-Aufzugsstatus).

Warum diese Daten?
  Aus BehiG (Behinderten-Gleichstellungsgesetz) generiert, aus
  INFO+-Fahrplandaten + BehiG-Bestandsaufnahme. Aktualisierung DAILY.
  Für Rollstuhlfahrer die zuverlässigste verfügbare CH-Information:
  „Zürich HB → autonom", „Kleinstation Y → nur mit Anmeldung 60 Min
  vorher".

Datenschema (CSV, Semikolon-getrennt):
  DIDOK               – 7-stellige Bahnhofs-ID
  Name                – Klarname der Haltestelle
  sloid               – Swiss Location ID der Kante („ch:1:sloid:…")
  sg_Autonomie        – 0/1, selbstständig zugänglich
  ug_Ersatztransport  – 0/1, nur mit Assistenz/Anmeldung
  gültigVon, gültigBis – Gültigkeit der Zeile

Aufruf (VPS):
    export OTD_TOKEN="…"       # dein Bearer-Token
    python3 import_bfr.py

Rate-Limit: das CKAN-Produkt ist grosszügig, wir ziehen nur einmal
täglich. Nicht scharf.

Deployment (systemd):
    /etc/systemd/system/bfr-import.{service,timer}   – Beispiel unten.
"""
from __future__ import annotations
import csv, io, json, logging, os, sqlite3, sys, urllib.error, urllib.request
from pathlib import Path
from datetime import datetime, timezone

HIER = Path(__file__).resolve().parent
DB_PATH = Path(os.environ.get("AUFZUG_DB", HIER / "aufzugsstatus.db"))

CKAN_SHOW = "https://api.opentransportdata.swiss/ckan-api/package_show?id=bfr-rollstuhl"
UA = "BarrierefreiUnterwegs-BfR-Import/1.0 (b@jorat.de)"

LOG = logging.getLogger("bfr")

# ---------- HTTP ---------------------------------------------------------

def _http(url: str, headers: dict[str, str], timeout: int = 120) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": UA, **headers})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.read()

def _http_json(url: str, token: str) -> dict:
    body = _http(url, {"Authorization": f"Bearer {token}", "Accept": "application/json"})
    return json.loads(body.decode("utf-8"))

# ---------- CKAN-Discovery: welche Resource-URL für die CSV? -----------

def csv_url(token: str) -> str:
    """Frag CKAN nach den Ressourcen des Datasets und finde die
    Haltestellen-CSV. Robust gegen künftige Umbenennungen."""
    daten = _http_json(CKAN_SHOW, token)
    resources = daten.get("result", {}).get("resources", []) or []
    kandidaten = []
    for r in resources:
        url = r.get("url") or r.get("download_url") or ""
        name = r.get("name") or ""
        if isinstance(name, dict):
            name = name.get("de") or name.get("en") or ""
        fmt = (r.get("format") or "").upper()
        if not url:
            continue
        # Wir wollen die Haltestellen-CSV („BfR_Haltestellendaten.csv" laut Doku).
        score = 0
        if "halt" in url.lower() or "halt" in str(name).lower():
            score += 3
        if fmt == "CSV" or url.lower().endswith(".csv"):
            score += 2
        kandidaten.append((score, url, name))
    kandidaten.sort(reverse=True)
    if not kandidaten:
        raise RuntimeError("Keine BfR-Ressource im CKAN gefunden.")
    _, url, name = kandidaten[0]
    LOG.info("BfR-CSV: %s (%s)", url, name)
    return url

# ---------- CSV → Rows --------------------------------------------------

def parse_csv(rohbytes: bytes) -> list[dict]:
    """SBB liefert UTF-8-BOM + Semikolon-Trenner. Robuster Parser."""
    text = rohbytes.decode("utf-8-sig", errors="replace")
    reader = csv.DictReader(io.StringIO(text), delimiter=";")
    return list(reader)

def normalisiere(row: dict) -> dict | None:
    """CSV-Zeile → normalisierter Datensatz. Filtert unvollständige weg.
    Sprache: 'autonom' | 'mit_assistenz' | 'nicht_barrierefrei'."""
    didok = (row.get("DIDOK") or row.get("didok") or "").strip()
    name  = (row.get("Name") or row.get("name") or "").strip()
    if not didok.isdigit() or not name:
        return None
    sloid = (row.get("sloid") or row.get("SLOID") or "").strip() or None
    autonom = (row.get("sg_Autonomie") or "").strip()
    assist  = (row.get("ug_Ersatztransport") or "").strip()
    if autonom == "1":
        level = "autonom"
    elif assist == "1":
        level = "mit_assistenz"
    else:
        level = "nicht_barrierefrei"
    vf = (row.get("gültigVon") or row.get("gueltigVon") or row.get("gültig_von") or "").strip() or None
    vb = (row.get("gültigBis") or row.get("gueltigBis") or row.get("gültig_bis") or "").strip() or None
    return {"didok": int(didok), "name": name, "sloid": sloid,
            "level": level, "valid_from": vf, "valid_to": vb}

# ---------- SQLite-Upsert (aggregiert pro Bahnhof) ----------------------

DDL = """
CREATE TABLE IF NOT EXISTS wheelchair_access (
  didok INTEGER PRIMARY KEY,
  name TEXT NOT NULL,
  level TEXT NOT NULL,               -- autonom | mit_assistenz | nicht_barrierefrei
  sloid_beispiel TEXT,
  kanten_gesamt INTEGER NOT NULL,
  kanten_autonom INTEGER NOT NULL,
  kanten_assistenz INTEGER NOT NULL,
  valid_from TEXT, valid_to TEXT,
  updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_wa_name ON wheelchair_access(name);
"""

UPSERT = """
INSERT INTO wheelchair_access (didok, name, level, sloid_beispiel,
       kanten_gesamt, kanten_autonom, kanten_assistenz,
       valid_from, valid_to, updated_at)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(didok) DO UPDATE SET
  name = excluded.name,
  level = excluded.level,
  sloid_beispiel = excluded.sloid_beispiel,
  kanten_gesamt = excluded.kanten_gesamt,
  kanten_autonom = excluded.kanten_autonom,
  kanten_assistenz = excluded.kanten_assistenz,
  valid_from = excluded.valid_from,
  valid_to = excluded.valid_to,
  updated_at = excluded.updated_at
"""

def aggregiere_pro_bahnhof(zeilen: list[dict]) -> dict[int, dict]:
    """Pro DIDOK: beste Kante gewinnt (autonom > mit_assistenz > nicht)."""
    RANG = {"autonom": 3, "mit_assistenz": 2, "nicht_barrierefrei": 1}
    aggr: dict[int, dict] = {}
    for z in zeilen:
        didok = z["didok"]
        a = aggr.setdefault(didok, {
            "didok": didok, "name": z["name"], "sloid_beispiel": z["sloid"],
            "level": z["level"], "valid_from": z["valid_from"], "valid_to": z["valid_to"],
            "kanten_gesamt": 0, "kanten_autonom": 0, "kanten_assistenz": 0,
        })
        a["kanten_gesamt"] += 1
        if z["level"] == "autonom":     a["kanten_autonom"] += 1
        if z["level"] == "mit_assistenz": a["kanten_assistenz"] += 1
        if RANG.get(z["level"], 0) > RANG.get(a["level"], 0):
            a["level"] = z["level"]
    return aggr

def upsert(conn: sqlite3.Connection, aggr: dict[int, dict]) -> int:
    conn.executescript(DDL)
    jetzt = datetime.now(timezone.utc).isoformat(timespec="seconds")
    n = 0
    for a in aggr.values():
        conn.execute(UPSERT, (
            a["didok"], a["name"], a["level"], a["sloid_beispiel"],
            a["kanten_gesamt"], a["kanten_autonom"], a["kanten_assistenz"],
            a["valid_from"], a["valid_to"], jetzt,
        ))
        n += 1
    conn.commit()
    return n

# ---------- Main --------------------------------------------------------

def main() -> int:
    logging.basicConfig(level=logging.INFO,
                        format="%(asctime)s %(levelname)s %(name)s %(message)s")
    token = os.environ.get("OTD_TOKEN")
    if not token:
        LOG.error("OTD_TOKEN nicht gesetzt (Env-Var).")
        return 2
    try:
        url = csv_url(token)
    except (urllib.error.URLError, urllib.error.HTTPError, TimeoutError, RuntimeError) as e:
        LOG.error("CKAN-Discovery fehlgeschlagen: %s", e); return 1
    try:
        # data.opentransportdata.swiss lehnt Bearer-Header ab (400) – ist
        # aber öffentlich, also einfach ohne Auth ziehen.
        roh = _http(url, {}, timeout=180)
    except (urllib.error.URLError, urllib.error.HTTPError, TimeoutError) as e:
        LOG.error("CSV-Download fehlgeschlagen: %s", e); return 1
    LOG.info("CSV geladen: %.1f KB", len(roh) / 1024)
    zeilen_roh = parse_csv(roh)
    LOG.info("CSV-Zeilen: %d", len(zeilen_roh))
    normal = [z for z in (normalisiere(r) for r in zeilen_roh) if z]
    LOG.info("Verwertbare Zeilen: %d", len(normal))
    aggr = aggregiere_pro_bahnhof(normal)
    LOG.info("Aggregiert auf Bahnhöfe: %d", len(aggr))
    verteilung = {"autonom": 0, "mit_assistenz": 0, "nicht_barrierefrei": 0}
    for a in aggr.values():
        verteilung[a["level"]] += 1
    LOG.info("Level-Verteilung: %s", verteilung)
    with sqlite3.connect(DB_PATH) as conn:
        n = upsert(conn, aggr)
    LOG.info("Upsert fertig: %d Bahnhöfe", n)
    return 0

if __name__ == "__main__":
    sys.exit(main())


# --- systemd-Beispiel -----------------------------------------------------
#
# /etc/systemd/system/bfr-import.service
# ---------------------------------------
# [Unit]
# Description=BfR Rollstuhl-Zugänglichkeit → aufzugsstatus.db
# After=network-online.target
# Wants=network-online.target
#
# [Service]
# Type=oneshot
# User=ambajorat
# WorkingDirectory=/home/ambajorat/aufzugsstatus
# EnvironmentFile=/home/ambajorat/aufzugsstatus/otd.env    # OTD_TOKEN=…
# Environment=AUFZUG_DB=/home/ambajorat/aufzugsstatus/aufzugsstatus.db
# ExecStart=/usr/bin/python3 /home/ambajorat/aufzugsstatus/import_bfr.py
# Nice=10
#
# /etc/systemd/system/bfr-import.timer
# -------------------------------------
# [Unit]
# Description=BfR Rollstuhl-Zugänglichkeit täglich (03:47 UTC)
#
# [Timer]
# OnCalendar=*-*-* 03:47:00 UTC
# Persistent=true
# Unit=bfr-import.service
#
# [Install]
# WantedBy=timers.target
#
# /home/ambajorat/aufzugsstatus/otd.env (chmod 600, ambajorat:ambajorat)
# ----------------------------------------------------------------------
# OTD_TOKEN=eyJ...dein-token...
