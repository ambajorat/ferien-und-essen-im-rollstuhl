"""OSM-Push-Tool: geprüfte Barrierefreiheits-Angaben nach OpenStreetMap.

Ablauf: Admin-Login -> mit OSM verbinden (OAuth2) -> Kandidaten prüfen ->
bestehenden Knoten anreichern ODER neuen Knoten anlegen -> Supabase markieren.
Zum Testen OSM_SANDBOX=1 setzen (Dev-Server, echte Karte bleibt unberührt).
"""
import os
import secrets
from functools import wraps

from dotenv import load_dotenv
load_dotenv()

from flask import (Flask, session, request, redirect, url_for,
                   render_template, flash, abort)

import supabase_client as sb
import osm_client as osm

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
    return render_template("index.html", belege=belege, vorschlaege=vorschlaege,
                           osm_user=session.get("osm_user"), sandbox=osm.SANDBOX)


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
    return render_template("review.html", table=table, row=row,
                           osm_typ=typ, osm_id=osm_id,
                           wheelchair_vor=wheelchair_vor, toilets_vor=toilets_vor,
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
