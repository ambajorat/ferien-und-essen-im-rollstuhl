"""Schlanker Supabase-REST-Client (Service-Role) für das OSM-Push-Tool."""
import os
import requests

BASE = os.environ["SUPABASE_URL"].rstrip("/") + "/rest/v1"
KEY = os.environ["SUPABASE_SERVICE_KEY"]
HEADERS = {
    "apikey": KEY,
    "Authorization": f"Bearer {KEY}",
    "Content-Type": "application/json",
}


def _get(table, params):
    r = requests.get(f"{BASE}/{table}", headers=HEADERS, params=params, timeout=20)
    r.raise_for_status()
    return r.json()


def _patch(table, row_id, data):
    r = requests.patch(
        f"{BASE}/{table}",
        headers={**HEADERS, "Prefer": "return=minimal"},
        params={"id": f"eq.{row_id}"},
        json=data,
        timeout=20,
    )
    r.raise_for_status()


def belege_kandidaten():
    """Freigegebene Belege mit OSM-Einwilligung, noch nicht gepusht."""
    return _get("belege", {
        "select": "*",
        "osm_freigabe": "eq.true",
        "freigegeben": "eq.true",
        "osm_push": "eq.false",
        "restaurant_key": "not.like.unterkunft:*",   # Unterkunfts-Belege haben keinen OSM-Bezug
        "order": "created_at.desc",
    })


def vorschlaege_kandidaten():
    """Vorschläge mit OSM-Einwilligung, noch nicht gepusht."""
    return _get("vorschlaege", {
        "select": "*",
        "osm_freigabe": "eq.true",
        "osm_push": "eq.false",
        "order": "created_at.desc",
    })


def liste_kandidaten():
    """Offene Vorschläge (Nutzer + Agent) für die kuratierte Hamburg-Liste.
    status: 'offen' → 'uebernommen' | 'abgelehnt' (gesetzt vom Review)."""
    return _get("vorschlaege", {
        "select": "*",
        "status": "eq.offen",
        "order": "created_at.desc",
    })


def markiere_liste(row_id, status):
    _patch("vorschlaege", row_id, {"status": status})


def vorschlag_anlegen(daten: dict):
    """Neuen Vorschlag anlegen (vom Restaurant-Agenten). Rückgabe: id."""
    r = requests.post(f"{BASE}/vorschlaege",
                      headers={**HEADERS, "Prefer": "return=representation"},
                      json=daten, timeout=20)
    r.raise_for_status()
    rows = r.json()
    return rows[0]["id"] if rows else None


def eintrag(table, row_id):
    rows = _get(table, {"select": "*", "id": f"eq.{row_id}", "limit": 1})
    return rows[0] if rows else None


def markiere_gepusht(table, row_id, changeset, version):
    _patch(table, row_id, {
        "osm_push": True,
        "osm_status": "gepusht",
        "osm_changeset": changeset,
        "osm_version": version,
        "osm_zeit": "now()",
    })


def markiere_fehler(table, row_id, meldung):
    _patch(table, row_id, {"osm_status": f"fehler: {meldung[:200]}"})


def markiere_uebersprungen(table, row_id):
    _patch(table, row_id, {"osm_push": True, "osm_status": "uebersprungen", "osm_zeit": "now()"})
