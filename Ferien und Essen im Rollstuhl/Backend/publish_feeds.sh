#!/bin/bash
# Wöchentlicher Feed-Bau für die App „Barrierefrei unterwegs":
#   barrierefreie-orte.json        (In der Nähe: Toiletten/Parkplätze/Hotels) → ferienhauser-Repo
#   barrierefreie-sport.json       (In der Nähe: Sportstätten, ab App 2.4.1)   → ferienhauser-Repo
#   barrierefreie-restaurants.json (Essen: barrierefrei getaggte Gastro)      → restaurants-Repo
# Nacheinander (nicht parallel), damit Overpass nicht drosselt.
set -uo pipefail
cd "$HOME/ferienhaus-agent"
PY=/usr/bin/python3

if [ "${1:-}" != "--nur-publish" ]; then
$PY poi_export.py        --laender DE,AT,CH --cache-ttl-hours 24 --vorher webseite-repo/barrierefreie-orte.json
$PY quellen_sport.py     --laender DE,AT,CH || echo "Sport-Zusatzquellen uebersprungen"
$PY sport_export.py      --laender DE,AT,CH --cache-ttl-hours 24 --vorher webseite-repo/barrierefreie-sport.json --zusatz quellen-sport.json || echo "Sport uebersprungen"
$PY quellen_export.py --laender DE,AT,CH || echo "Zusatzquellen uebersprungen"
$PY restaurant_export.py --laender DE,AT,CH --cache-ttl-hours 24 --vorher restaurants-repo/barrierefreie-restaurants.json --zusatz quellen-restaurants.json
fi

veroeffentliche() {  # datei repo commitmsg
  local datei="$1" repo="$2" msg="$3"
  [ -s "$datei" ] || { echo "FEHLT: $datei"; return 1; }
  # Schutz: nie einen deutlich kleineren Feed publizieren (fehlgeschlagene Kacheln)
  local neu alt
  neu=$(stat -c%s "$datei"); alt=$(stat -c%s "$repo/$datei" 2>/dev/null || echo 0)
  if [ "$alt" -gt 0 ] && [ "$neu" -lt $((alt * 7 / 10)) ]; then
    echo "SKIP $datei: neuer Feed ist >30 % kleiner ($neu vs. $alt Bytes)"; return 0
  fi
  # Regionalschutz (eigenes Skript – der frühere Inline-Python-Block scheiterte an der Quotierung)
  if ! $PY regionalschutz.py "$datei" 50; then
    echo "SKIP $datei: Hamburg-Region fast leer - Feed unvollstaendig"; return 0
  fi
  cp "$datei" "$repo/"
  git -C "$repo" pull --ff-only -q || true
  git -C "$repo" add "$datei"
  git -C "$repo" diff --cached --quiet && { echo "$datei: unverändert"; return 0; }
  git -C "$repo" commit -q -m "$msg" && git -C "$repo" push -q && echo "$datei veröffentlicht"
}

veroeffentliche barrierefreie-orte.json        webseite-repo    "barrierefreie-orte.json: wöchentlicher Feed-Lauf"
veroeffentliche barrierefreie-sport.json       webseite-repo    "barrierefreie-sport.json: wöchentlicher Feed-Lauf"
# Connector-Datenbank mit denselben Sportdaten versorgen (eigener Pfad, ohne sudo)
[ -s barrierefreie-sport.json ] && $PY "$HOME/mcp-server/import_sport.py" barrierefreie-sport.json || echo "Sport-Import in daten.db uebersprungen"
veroeffentliche barrierefreie-restaurants.json restaurants-repo "barrierefreie-restaurants.json: wöchentlicher Feed-Lauf"
