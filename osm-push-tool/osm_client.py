"""OpenStreetMap OAuth 2.0 + Edit-API v0.6 (Node anreichern / neu anlegen)."""
import os
import requests
from xml.sax.saxutils import escape
import xml.etree.ElementTree as ET

SANDBOX = os.environ.get("OSM_SANDBOX", "1") == "1"
WEB = "https://master.apis.dev.openstreetmap.org" if SANDBOX else "https://www.openstreetmap.org"
API = f"{WEB}/api/0.6"

AUTH_URL = f"{WEB}/oauth2/authorize"
TOKEN_URL = f"{WEB}/oauth2/token"
SCOPES = "read_prefs write_api"

CREATED_BY = "FerienUndEssenImRollstuhl-PushTool/1.0"
CHANGESET_COMMENT = "Rollstuhl-Zugänglichkeit ergänzt (geprüfte Nutzerangabe)"
CHANGESET_SOURCE = "Ferien und Essen im Rollstuhl App; vor-Ort-Angabe der Nutzer"


# ---- OAuth 2.0 ----------------------------------------------------------

def authorize_url(state):
    from urllib.parse import urlencode
    return AUTH_URL + "?" + urlencode({
        "response_type": "code",
        "client_id": os.environ["OSM_CLIENT_ID"],
        "redirect_uri": os.environ["OSM_REDIRECT_URI"],
        "scope": SCOPES,
        "state": state,
    })


def exchange_code(code):
    r = requests.post(TOKEN_URL, data={
        "grant_type": "authorization_code",
        "code": code,
        "redirect_uri": os.environ["OSM_REDIRECT_URI"],
        "client_id": os.environ["OSM_CLIENT_ID"],
        "client_secret": os.environ["OSM_CLIENT_SECRET"],
    }, timeout=20)
    r.raise_for_status()
    return r.json()["access_token"]


def _headers(token):
    return {"Authorization": f"Bearer {token}"}


def whoami(token):
    r = requests.get(f"{API}/user/details.json", headers=_headers(token), timeout=20)
    r.raise_for_status()
    return r.json()["user"]["display_name"]


# ---- Edit-API -----------------------------------------------------------

def _changeset_xml():
    tags = {
        "created_by": CREATED_BY,
        "comment": CHANGESET_COMMENT,
        "source": CHANGESET_SOURCE,
    }
    inner = "".join(f'<tag k="{escape(k)}" v="{escape(v)}"/>' for k, v in tags.items())
    return f"<osm><changeset>{inner}</changeset></osm>"


def open_changeset(token):
    r = requests.put(f"{API}/changeset/create", data=_changeset_xml().encode(),
                     headers={**_headers(token), "Content-Type": "text/xml"}, timeout=20)
    r.raise_for_status()
    return int(r.text.strip())


def close_changeset(token, cs):
    requests.put(f"{API}/changeset/{cs}/close", headers=_headers(token), timeout=20)


def get_node(token, node_id):
    """Liefert (version, lat, lon, {tags}) des bestehenden Knotens."""
    r = requests.get(f"{API}/node/{node_id}", headers=_headers(token), timeout=20)
    r.raise_for_status()
    node = ET.fromstring(r.text).find("node")
    tags = {t.get("k"): t.get("v") for t in node.findall("tag")}
    return int(node.get("version")), node.get("lat"), node.get("lon"), tags


def _node_xml(node_id, version, cs, lat, lon, tags):
    attrs = f'changeset="{cs}" lat="{escape(str(lat))}" lon="{escape(str(lon))}"'
    if node_id is not None:
        attrs = f'id="{node_id}" version="{version}" ' + attrs
    inner = "".join(f'<tag k="{escape(k)}" v="{escape(v)}"/>' for k, v in tags.items() if v)
    return f"<osm><node {attrs}>{inner}</node></osm>"


def enrich_node(token, node_id, neue_tags):
    """Bestehenden Knoten anreichern: vorhandene Tags behalten, neue setzen.
    Gibt (changeset, neue_version) zurück. Bei 409 (Konflikt) einmal neu versuchen."""
    for _ in range(2):
        version, lat, lon, tags = get_node(token, node_id)
        tags.update(neue_tags)
        cs = open_changeset(token)
        try:
            r = requests.put(
                f"{API}/node/{node_id}",
                data=_node_xml(node_id, version, cs, lat, lon, tags).encode(),
                headers={**_headers(token), "Content-Type": "text/xml"}, timeout=20)
            if r.status_code == 409:      # Version veraltet -> Schleife wiederholt
                close_changeset(token, cs)
                continue
            r.raise_for_status()
            neue_version = int(r.text.strip())
            return cs, neue_version
        finally:
            close_changeset(token, cs)
    raise RuntimeError("Konflikt: Knoten wurde zwischenzeitlich geändert")


def _coord(value, lo, hi, name):
    """Robuste Koordinaten-Prüfung: akzeptiert Komma, prüft Bereich.
    Wirft eine klare Meldung statt eines rohen OSM-400."""
    try:
        f = float(str(value).strip().replace(",", "."))
    except (TypeError, ValueError):
        raise ValueError(f"{name} ist keine gültige Zahl: {value!r} "
                         "(Ort geocodieren oder Koordinate manuell eintragen).")
    if not (lo <= f <= hi):
        raise ValueError(f"{name} außerhalb des gültigen Bereichs ({lo}…{hi}): {f}")
    return f


def create_node(token, lat, lon, tags):
    """Neuen Knoten anlegen. Gibt (changeset, node_id) zurück."""
    latf = _coord(lat, -90, 90, "lat")
    lonf = _coord(lon, -180, 180, "lon")
    cs = open_changeset(token)
    try:
        r = requests.put(f"{API}/node/create",
                         data=_node_xml(None, None, cs, latf, lonf, tags).encode(),
                         headers={**_headers(token), "Content-Type": "text/xml"}, timeout=20)
        if not r.ok:
            # OSM schreibt den echten Grund in den Body – den zeigen wir an,
            # statt nur „400 Bad Request".
            raise RuntimeError(f"OSM {r.status_code} bei node/create: "
                               f"{r.text.strip()[:300] or '(keine Details)'}")
        return cs, int(r.text.strip())
    finally:
        close_changeset(token, cs)


def geocode(address, city=None):
    """Adresse → (lat, lon) via Nominatim. Nominatim-Policy: eigener User-Agent,
    max ~1 Anfrage/s. Liefert (None, None), wenn nichts gefunden."""
    q = ", ".join(p for p in [address, city, "Deutschland"] if p)
    try:
        r = requests.get("https://nominatim.openstreetmap.org/search",
                         params={"q": q, "format": "json", "limit": 1,
                                 "accept-language": "de"},
                         headers={"User-Agent": CREATED_BY}, timeout=20)
        r.raise_for_status()
        js = r.json()
    except Exception:
        return None, None
    if not js:
        return None, None
    return js[0]["lat"], js[0]["lon"]


# ---- Mapping unserer Felder -> OSM-Tags ---------------------------------

ZUGANG_TAG = {"stufenlos": "yes", "eingeschraenkt": "limited", "nein": "no"}
WC_TAG = {"barrierefrei": "yes", "eingeschraenkt": "limited", "nein": "no"}


def tags_aus_werten(wheelchair=None, toilets=None, description=None):
    """Baut den schmalen OSM-Tag-Satz aus ausgewählten Werten."""
    t = {}
    if wheelchair in ("yes", "limited", "no"):
        t["wheelchair"] = wheelchair
    if toilets in ("yes", "limited", "no"):
        t["toilets:wheelchair"] = toilets
    if description:
        t["wheelchair:description"] = description
    return t


def parse_osm_ref(key):
    """'osm-node-123' -> ('node', '123'); sonst (None, None)."""
    if not key or not key.startswith("osm-"):
        return None, None
    teile = key.split("-", 2)
    if len(teile) == 3 and teile[1] in ("node", "way", "relation"):
        return teile[1], teile[2]
    return None, None
