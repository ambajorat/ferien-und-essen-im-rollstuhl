"""OSM-Push-Tool: geprüfte Barrierefreiheits-Angaben nach OpenStreetMap.

Ablauf: Admin-Login -> mit OSM verbinden (OAuth2) -> Kandidaten prüfen ->
bestehenden Knoten anreichern ODER neuen Knoten anlegen -> Supabase markieren.
Zum Testen OSM_SANDBOX=1 setzen (Dev-Server, echte Karte bleibt unberührt).
"""
import json
import os
import secrets
from functools import wraps

from dotenv import load_dotenv
load_dotenv()

from flask import (Flask, session, request, redirect, url_for,
                   render_template, flash, abort)

import supabase_client as sb
import osm_client as osm
import hamburg_liste as hh

app = Flask(__name__)
app.secret_key = os.environ.get("FLASK_SECRET_KEY", secrets.token_hex(16))
ADMIN_PASSWORD = os.environ.get("ADMIN_PASSWORD", "")


def require_login(f):
    @wraps(f)
    def wrap(*a, **kw):
        if not session.get("admin"):
            return redirect(url_for("login", next=request.path))
        return f(*a, **kw)
    return wrap


def osm_token():
    return session.get("osm_token")


# ---- Auth ---------------------------------------------------------------

@app.route("/login", methods=["GET", "POST"])
def login():
    if request.method == "POST":
        if ADMIN_PASSWORD and request.form.get("password") == ADMIN_PASSWORD:
            session["admin"] = True
            return redirect(request.args.get("next") or url_for("index"))
        flash("Falsches Passwort.")
    return render_template("login.html")


@app.route("/logout")
def logout():
    session.clear()
    return redirect(url_for("login"))


# ---- OSM OAuth ----------------------------------------------------------

@app.route("/oauth/start")
@require_login
def oauth_start():
    state = secrets.token_urlsafe(16)
    session["oauth_state"] = state
    return redirect(osm.authorize_url(state))


@app.route("/oauth/callback")
@require_login
def oauth_callback():
    if request.args.get("state") != session.get("oauth_state"):
        abort(400, "state mismatch")
    token = osm.exchange_code(request.args["code"])
    session["osm_token"] = token
    session["osm_user"] = osm.whoami(token)
    flash(f"Mit OSM verbunden als {session['osm_user']} "
          f"({'SANDBOX' if osm.SANDBOX else 'ECHT'}).")
    return redirect(url_for("index"))


# ---- Kandidatenliste ----------------------------------------------------

@app.route("/")
@require_login
def index():
    belege = sb.belege_kandidaten()
    vorschlaege = sb.vorschlaege_kandidaten()
    # Kandidaten für die kuratierte Hamburg-Liste: offene Vorschläge (Nutzer + Agent)
    # in Hamburg. Andere Städte haben nur den OSM-Weg.
    liste = [v for v in sb.liste_kandidaten()
             if hh.in_hamburg(v.get("lat"), v.get("lon"))
             or "hamburg" in (v.get("stadt") or "").lower()]
    return render_template("index.html", belege=belege, vorschlaege=vorschlaege,
                           liste=liste,
                           osm_user=session.get("osm_user"), sandbox=osm.SANDBOX)


# ---- Kuratierte Hamburg-Liste (hamburg-daten.json → Website + App) --------

WC_AUS_VORSCHLAG = {"barrierefrei": "yes", "ja": "yes", "yes": "yes",
                    "eingeschraenkt": "limited", "eingeschränkt": "limited", "limited": "limited",
                    "nein": "no", "no": "no"}


@app.route("/liste/<int:row_id>")
@require_login
def liste_review(row_id):
    row = sb.eintrag("vorschlaege", row_id)
    if not row:
        abort(404)
    lat, lon = row.get("lat"), row.get("lon")
    if (not lat or not lon) and row.get("adresse"):
        lat, lon = osm.geocode(row.get("adresse"), row.get("stadt") or "Hamburg")
    # Agent-Vorschläge tragen ihre Freitexte strukturiert in der Notiz (JSON) –
    # Nutzer-Vorschläge haben nur zugang/wc-Auswahl + freie Notiz.
    vor = {"name": row.get("name") or "", "district": "", "lat": lat or "", "lon": lon or "",
           "src": "web", "wc": WC_AUS_VORSCHLAG.get((row.get("wc") or "").lower(), "unknown"),
           "zugang": "", "sitzen": "", "toilette": ""}
    notiz = row.get("notiz") or ""
    try:
        j = json.loads(notiz)
        if isinstance(j, dict):
            vor.update({k: j[k] for k in ("district", "zugang", "sitzen", "toilette") if j.get(k)})
            notiz = j.get("quelle_text") or j.get("quelle") or notiz
    except (json.JSONDecodeError, TypeError):
        if not vor["zugang"] and row.get("zugang"):
            vor["zugang"] = row["zugang"]
    dub = hh.dublette(vor["name"], vor["lat"] or None, vor["lon"] or None)
    return render_template("liste.html", row=row, vor=vor, notiz=notiz, dublette=dub)


@app.route("/liste/<int:row_id>", methods=["POST"])
@require_login
def liste_aktion(row_id):
    if request.form.get("aktion") == "ablehnen":
        sb.markiere_liste(row_id, "abgelehnt")
        flash("Abgelehnt.")
        return redirect(url_for("index"))
    eintrag = {k: (request.form.get(k) or "").strip() for k in hh.FELDER}
    try:
        sha = hh.uebernehmen(eintrag)
        sb.markiere_liste(row_id, "uebernommen")
        flash(f"In Hamburg-Liste übernommen ({sha}) – Website & App ziehen in ~1 Min nach.")
    except Exception as e:  # noqa: BLE001
        flash(f"Nicht übernommen: {e}")
        return redirect(url_for("liste_review", row_id=row_id))
    return redirect(url_for("index"))


# ---- Review + Push ------------------------------------------------------

@app.route("/review/<table>/<int:row_id>")
@require_login
def review(table, row_id):
    if table not in ("belege", "vorschlaege"):
        abort(404)
    row = sb.eintrag(table, row_id)
    if not row:
        abort(404)
    typ, osm_id = osm.parse_osm_ref(row.get("restaurant_key")) if table == "belege" else (None, None)
    # Vorwerte aus strukturierten Feldern (nur vorschlaege haben zugang/wc):
    wheelchair_vor = osm.ZUGANG_TAG.get((row.get("zugang") or "").lower(), "")
    toilets_vor = osm.WC_TAG.get((row.get("wc") or "").lower(), "")
    # Koordinaten: Vorschläge aus der App haben keine → Adresse geocodieren,
    # damit „neuen Knoten anlegen" nicht am fehlenden lat/lon scheitert.
    lat_vor, lon_vor = row.get("lat"), row.get("lon")
    if table == "vorschlaege" and (not lat_vor or not lon_vor) and row.get("adresse"):
        lat_vor, lon_vor = osm.geocode(row.get("adresse"), row.get("stadt"))
    return render_template("review.html", table=table, row=row,
                           osm_typ=typ, osm_id=osm_id,
                           wheelchair_vor=wheelchair_vor, toilets_vor=toilets_vor,
                           lat_vor=lat_vor or "", lon_vor=lon_vor or "",
                           connected=bool(osm_token()))


@app.route("/push/<table>/<int:row_id>", methods=["POST"])
@require_login
def push(table, row_id):
    if not osm_token():
        flash("Bitte zuerst mit OSM verbinden.")
        return redirect(url_for("index"))
    row = sb.eintrag(table, row_id)
    if not row:
        abort(404)

    if request.form.get("aktion") == "ueberspringen":
        sb.markiere_uebersprungen(table, row_id)
        flash("Übersprungen.")
        return redirect(url_for("index"))

    tags = osm.tags_aus_werten(
        wheelchair=request.form.get("wheelchair") or None,
        toilets=request.form.get("toilets") or None,
        description=(request.form.get("description") or "").strip() or None,
    )
    if not tags:
        flash("Kein Tag ausgewählt – nichts zu tun.")
        return redirect(url_for("review", table=table, row_id=row_id))

    ziel = request.form.get("ziel")  # 'enrich' oder 'create'
    try:
        if ziel == "enrich":
            node_id = request.form.get("node_id")
            if not node_id:
                raise ValueError("Keine OSM-Node-ID zum Anreichern.")
            cs, version = osm.enrich_node(osm_token(), node_id, tags)
        else:  # create
            lat = request.form.get("lat", "").strip()
            lon = request.form.get("lon", "").strip()
            if not lat or not lon:
                raise ValueError("Für einen neuen Knoten Koordinaten (lat/lon) angeben.")
            if request.form.get("name"):
                tags.setdefault("name", request.form["name"])
            tags.setdefault("amenity", request.form.get("amenity") or "restaurant")
            cs, node_id = osm.create_node(osm_token(), lat, lon, tags)
            version = 1
        sb.markiere_gepusht(table, row_id, cs, version)
        flash(f"Erfolg: Changeset {cs} ({'SANDBOX' if osm.SANDBOX else 'ECHT'}).")
    except Exception as e:  # noqa: BLE001
        sb.markiere_fehler(table, row_id, str(e))
        flash(f"Fehler: {e}")
    return redirect(url_for("index"))


if __name__ == "__main__":
    app.run(host="127.0.0.1", port=5000, debug=True)
