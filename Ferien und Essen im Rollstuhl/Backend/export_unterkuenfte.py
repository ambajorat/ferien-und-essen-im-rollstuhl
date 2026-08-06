#!/usr/bin/env python3
"""
GUTE NACHRICHT: Es braucht kein eigenes Export-Skript mehr.

Die iOS-App liest exakt das Format, das der Webseiten-Build ohnehin als
`const DATEN = [...]` in die index.html einbettet. Im Build-Skript des
ferienhaus-agent (dort, wo die Liste fuer die HTML serialisiert wird)
einfach ZUSAETZLICH eine Zeile ergaenzen:

    import json
    json.dump(daten, open(WEBSEITE_REPO / "unterkuenfte.json", "w"),
              ensure_ascii=False, indent=1)

...wobei `daten` dieselbe Liste ist, die in die HTML kommt, und
WEBSEITE_REPO der Klon unter ~/ferienhaus-agent/webseite-repo/.
Die Datei wird dann mit dem normalen git push jeden Sonntag mit
veroeffentlicht und die App ist automatisch aktuell.

Bis dahin liegt eine aktuelle unterkuenfte.json (Stand heute, aus der
Live-Webseite extrahiert) neben diesem Skript – einfach ins Repo
ambajorat/ferienhauser hochladen.
"""
print(__doc__)
