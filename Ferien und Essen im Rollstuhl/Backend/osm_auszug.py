#!/usr/bin/env python3
"""
OSM-Daten aus Geofabrik-Länderauszügen statt Overpass – schnell, zuverlässig und
ohne die öffentlichen Overpass-Server zu belasten.

Ablauf je Land:
  1. germany/austria/switzerland-latest.osm.pbf von download.geofabrik.de holen
     (nur wenn neuer: curl -z; einmal pro Woche reicht, Geofabrik aktualisiert täglich)
  2. `osmium tags-filter` auf die gewünschten Tags (Ergebnis wenige MB)
  3. `osmium export` → GeoJSON-Zeilen → Elemente im Overpass-Format
     {type, id, lat/lon bzw. center, tags}, damit die bestehenden Mapper
     (sport_export.sport_ort, poi_export._ort …) unverändert weiterarbeiten.

Voraussetzung auf dem Server:  sudo apt install osmium-tool
Platz: ~6 GB für DE+AT+CH (Germany 4,5 GB). RAM: tags-filter arbeitet streamend.

Selbsttest:  python3 osm_auszug.py --laender AT --filter nwr/leisure=sports_centre --zaehlen
"""
from __future__ import annotations
import argparse, json, os, shutil, subprocess, sys, time
from pathlib import Path

BASIS = "https://download.geofabrik.de/europe"
DATEI = {"DE": "germany", "AT": "austria", "CH": "switzerland"}
VERZ = Path(os.environ.get("OSM_DATEN", Path.home() / "osm-daten"))
UA = "BarrierefreiUnterwegs/1.0 (ploetzlich-querschnitt.de; woechentlich)"


def _osmium():
    o = shutil.which("osmium")
    if not o:
        raise RuntimeError("osmium fehlt – auf dem Server: sudo apt install osmium-tool")
    return o


def auszug(iso: str, max_alter_h: float = 6 * 24) -> Path:
    """Länderauszug lokal bereitstellen; nur neu laden, wenn älter als max_alter_h."""
    VERZ.mkdir(parents=True, exist_ok=True)
    ziel = VERZ / f"{DATEI[iso]}-latest.osm.pbf"
    if ziel.exists() and (time.time() - ziel.stat().st_mtime) / 3600 < max_alter_h:
        print(f"   {iso}: Auszug vorhanden ({ziel.stat().st_size / 1e9:.1f} GB, "
              f"{(time.time() - ziel.stat().st_mtime) / 3600:.0f} h alt)", flush=True)
        return ziel
    url = f"{BASIS}/{DATEI[iso]}-latest.osm.pbf"
    tmp = ziel.with_suffix(".tmp")
    print(f"   {iso}: lade {url} …", flush=True)
    t0 = time.time()
    cmd = ["curl", "-fsSL", "--retry", "3", "-A", UA, "-o", str(tmp), url]
    if ziel.exists():
        cmd[1:1] = ["-z", str(ziel)]          # nur wenn auf dem Server neuer
    subprocess.run(cmd, check=True)
    if tmp.exists() and tmp.stat().st_size > 1_000_000:
        tmp.replace(ziel)
        print(f"   {iso}: {ziel.stat().st_size / 1e9:.1f} GB in {time.time() - t0:.0f} s", flush=True)
    else:
        tmp.unlink(missing_ok=True)
        os.utime(ziel)                         # nicht neuer → Zeitstempel auffrischen
        print(f"   {iso}: Server-Stand nicht neuer – vorhandener Auszug bleibt", flush=True)
    return ziel


def _mitte_unbenutzt(geo):
    """Mittelpunkt aus GeoJSON-Geometrie (Mittel aller Stützpunkte – für POIs genau genug)."""
    t, c = geo.get("type"), geo.get("coordinates")
    if t == "Point":
        return c[1], c[0]
    pkt = []
    def sammle(x):
        if x and isinstance(x[0], (int, float)):
            pkt.append(x)
        else:
            for y in x:
                sammle(y)
    sammle(c)
    if not pkt:
        return None
    return sum(p[1] for p in pkt) / len(pkt), sum(p[0] for p in pkt) / len(pkt)


TYP = {"n": "node", "w": "way", "r": "relation"}


# Speicher knapp halten (VPS mit ~1 GB frei): wenige Threads, kleine Warteschlangen.
SPARSAM = dict(os.environ, OSMIUM_POOL_THREADS="1", OSMIUM_MAX_INPUT_QUEUE_SIZE="2",
               OSMIUM_MAX_OSMDATA_QUEUE_SIZE="2", OSMIUM_MAX_OUTPUT_QUEUE_SIZE="2",
               OSMIUM_MAX_WORK_QUEUE_SIZE="2")


def _opl_wert(s: str) -> str:
    """OPL-Escapes %hex% zurückwandeln (z. B. %20% → Leerzeichen)."""
    if "%" not in s:
        return s
    aus, i = [], 0
    while i < len(s):
        if s[i] == "%":
            j = s.index("%", i + 1)
            aus.append(chr(int(s[i + 1:j], 16))); i = j + 1
        else:
            aus.append(s[i]); i += 1
    return "".join(aus)


def _opl(pfad: Path):
    """OPL-Zeilen eines (kleinen) PBF als (typ, id, tags, nodes, members, x, y)."""
    p = subprocess.run([_osmium(), "cat", str(pfad), "-f", "opl", "--no-progress"],
                       check=True, capture_output=True, text=True, env=SPARSAM)
    for zeile in p.stdout.splitlines():
        teile = zeile.split(" ")
        typ, oid = teile[0][0], int(teile[0][1:])
        tags, nds, mem, x, y = {}, [], [], None, None
        for f in teile[1:]:
            if not f:
                continue
            k, w = f[0], f[1:]
            if k == "T" and w:
                for kv in w.split(","):
                    if "=" in kv:
                        a, b = kv.split("=", 1)
                        tags[_opl_wert(a)] = _opl_wert(b)
            elif k == "N" and w:
                nds = [int(n[1:]) for n in w.split(",") if n]
            elif k == "M" and w:
                mem = [(m[0], int(m[1:].split("@", 1)[0])) for m in w.split(",") if m]
            elif k == "x" and w:
                x = float(w)
            elif k == "y" and w:
                y = float(w)
        yield typ, oid, tags, nds, mem, x, y


def _getid(pbf: Path, ids: list[str], ziel: Path) -> Path:
    idf = ziel.with_suffix(".ids")
    idf.write_text("\n".join(ids))
    # Rückgabe 1 = nicht alle IDs gefunden (z. B. Flächenteile jenseits der Landesgrenze)
    # – das ist bei Länderauszügen normal und kein Fehler.
    r = subprocess.run([_osmium(), "getid", str(pbf), "-i", str(idf), "-o", str(ziel),
                        "--overwrite", "--no-progress"], env=SPARSAM)
    if r.returncode not in (0, 1) or not ziel.exists():
        raise RuntimeError(f"osmium getid fehlgeschlagen (Code {r.returncode})")
    return ziel


def elemente(iso: str, filter_ausdruecke: list[str], max_alter_h: float = 6 * 24) -> list[dict]:
    """Gefilterte OSM-Elemente eines Landes im Overpass-Format.

    Speicherschonend in bis zu drei Streaming-Durchläufen (statt tags-filter mit
    Referenzen, das auf kleinen Servern am Speicher scheitert):
      1. tags-filter -R  → nur die passenden Objekte (Ways/Relationen ohne Geometrie)
      2. getid           → Member-Ways der Relationen (nur falls nötig)
      3. getid           → alle benötigten Nodes → Koordinaten → Mittelpunkte
    """
    pbf = auszug(iso, max_alter_h)
    t0 = time.time()
    stufe1 = VERZ / f"{DATEI[iso]}-filter.osm.pbf"
    subprocess.run([_osmium(), "tags-filter", "-R", str(pbf), *filter_ausdruecke,
                    "-o", str(stufe1), "--overwrite", "--no-progress"], check=True, env=SPARSAM)
    treffer = list(_opl(stufe1))

    # Relationen: Member-Ways nachladen
    rel_ways = {wid for typ, _, _, _, mem, _, _ in treffer if typ == "r" for (mt, wid) in mem if mt == "w"}
    way_nodes = {oid: nds for typ, oid, _, nds, _, _, _ in treffer if typ == "w"}
    fehlend = rel_ways - way_nodes.keys()
    if fehlend:
        st2 = _getid(pbf, [f"w{w}" for w in sorted(fehlend)], VERZ / f"{DATEI[iso]}-relways.osm.pbf")
        for typ, oid, _, nds, _, _, _ in _opl(st2):
            if typ == "w":
                way_nodes[oid] = nds

    # Koordinaten aller benötigten Nodes
    node_ids = {n for nds in way_nodes.values() for n in nds}
    coords = {}
    if node_ids:
        st3 = _getid(pbf, [f"n{n}" for n in sorted(node_ids)], VERZ / f"{DATEI[iso]}-nodes.osm.pbf")
        for typ, oid, _, _, _, x, y in _opl(st3):
            if typ == "n" and x is not None:
                coords[oid] = (y, x)

    def mitte(nds):
        pkt = [coords[n] for n in nds if n in coords]
        if not pkt:
            return None
        return sum(p[0] for p in pkt) / len(pkt), sum(p[1] for p in pkt) / len(pkt)

    els = []
    for typ, oid, tags, nds, mem, x, y in treffer:
        if not tags:
            continue
        if typ == "n" and x is not None:
            els.append({"type": "node", "id": oid, "lat": y, "lon": x, "tags": tags})
        elif typ == "w":
            m = mitte(nds)
            if m:
                els.append({"type": "way", "id": oid, "center": {"lat": m[0], "lon": m[1]}, "tags": tags})
        elif typ == "r":
            alle = [n for (mt, wid) in mem if mt == "w" for n in way_nodes.get(wid, [])]
            m = mitte(alle)
            if m:
                els.append({"type": "relation", "id": oid, "center": {"lat": m[0], "lon": m[1]}, "tags": tags})
    for z in VERZ.glob(f"{DATEI[iso]}-*.ids"):
        z.unlink(missing_ok=True)
    print(f"   {iso}: {len(els)} Objekte aus dem Auszug gefiltert ({time.time() - t0:.0f} s)", flush=True)
    return els


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--laender", default="AT")
    ap.add_argument("--filter", action="append", required=True)
    ap.add_argument("--zaehlen", action="store_true")
    a = ap.parse_args()
    for iso in a.laender.split(","):
        e = elemente(iso.strip().upper(), a.filter)
        if not a.zaehlen:
            json.dump(e[:3], sys.stdout, ensure_ascii=False, indent=1)
