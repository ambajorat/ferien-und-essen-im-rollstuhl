package de.bajorat.barrierefreiunterwegs.data

import android.content.Context
import de.bajorat.barrierefreiunterwegs.BuildConfig
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/** Verbindungssuche über Transitous. Nur für offene, nicht kommerzielle Projekte,
 *  der Link auf die Quellen ist Pflicht. */
object ReiseApi {
    const val QUELLEN = "https://transitous.org/sources"
    private const val BASIS = "https://api.transitous.org/api"
    private val json = Json { ignoreUnknownKeys = true }

    @Serializable
    private data class Plan(val itineraries: List<FahrplanVerbindung>)

    /** Bahnhöfe zuerst, danach andere Haltestellen und Orte. */
    suspend fun orte(text: String): List<ReiseOrt> =
        json.decodeFromString<List<ReiseOrt>>(get("v1/geocode", mapOf("text" to text, "language" to "de")))
            .distinctBy { it.id }
            .sortedBy { !it.istBahnhof }

    suspend fun verbindungen(von: ReiseOrt, nach: ReiseOrt, ab: Long, umstieg: Int): List<FahrplanVerbindung> =
        // Kein pedestrianProfile=WHEELCHAIR: Das Profil streicht jede Fahrt, bei der die
        // Angabe zur Rollstuhl-Mitnahme fehlt, also fast alle Züge. Wir prüfen selbst.
        json.decodeFromString<Plan>(get("v6/plan", mapOf(
            "fromPlace" to parameter(von), "toPlace" to parameter(nach),
            "time" to Instant.ofEpochSecond(ab / 1000).toString(),
            "minTransferTime" to umstieg.toString(), "numItineraries" to "4",
        ))).itineraries

    /** Frischt eine bekannte Verbindung auf. Für Transitous günstiger als eine neue Suche. */
    suspend fun auffrischen(id: String): FahrplanVerbindung =
        json.decodeFromString(get("v6/refresh-itinerary", mapOf("itineraryId" to id)))

    private fun parameter(ort: ReiseOrt) = if (ort.type == "STOP") ort.id else "${ort.lat},${ort.lon}"

    private suspend fun get(pfad: String, werte: Map<String, String>): String = withContext(Dispatchers.IO) {
        val abfrage = werte.entries.joinToString("&") { (k, v) ->
            "$k=" + URLEncoder.encode(v, "UTF-8").replace("+", "%20")
        }
        val conn = URL("$BASIS/$pfad?$abfrage").openConnection() as HttpURLConnection
        conn.connectTimeout = 15_000; conn.readTimeout = 30_000
        conn.setRequestProperty("Accept", "application/json")
        // Transitous verlangt Name, Version und Kontakt der App.
        conn.setRequestProperty("User-Agent", "BarrierefreiUnterwegs-Android/${BuildConfig.VERSION_NAME} " +
            "(https://barrierefrei-unterwegs.info; ${AppConfig.KONTAKT})")
        try {
            if (conn.responseCode !in 200..299) throw IOException("HTTP ${conn.responseCode}")
            conn.inputStream.bufferedReader().use { it.readText() }
        } finally { conn.disconnect() }
    }
}

/** Zugriff auf den Aufzugsdienst. Fehler werden geworfen, nicht verschluckt: Eine leere
 *  Liste hieße sonst „kein Aufzug", obwohl nur das Netz fehlt. */
interface AufzugQuelle {
    suspend fun inDerNaehe(lat: Double, lon: Double, radiusKm: Double): List<AufzugApi.BahnhofNaehe>
    suspend fun suche(name: String): List<AufzugApi.BahnhofTreffer>
    suspend fun aufzuege(bahnhof: String): List<AufzugApi.Aufzug>
}

/** Für jede Suche neu anlegen: So sind die Aufzugsdaten immer frisch. */
class ReisePruefer(private val steige: BahnsteigDaten, private val quelle: AufzugQuelle = AufzugApi.streng) {
    private val lagen = mutableMapOf<String, Aufzugslage>()

    suspend fun suche(suche: ReiseSuche, ab: Long): List<Reise> =
        ReiseApi.verbindungen(suche.von, suche.nach, ab, suche.umstieg).map { bewerte(it, suche) }

    /** Gemerkte Reise mit aktuellem Stand. null, wenn es die Verbindung nicht mehr gibt. */
    suspend fun aktuell(gemerkt: GemerkteReise): Reise? {
        // Nach einem Fahrplanwechsel kann die Kennung ungültig sein, dann neu suchen.
        gemerkt.verbindungsId?.let { id ->
            val v = try { ReiseApi.auffrischen(id) } catch (e: CancellationException) { throw e } catch (e: Exception) { null }
            if (v != null) bewerte(v, gemerkt.suche).let { if (gemerkt.passt(it)) return it }
        }
        // Etwas früher suchen, damit die gemerkte Fahrt sicher dabei ist.
        return suche(gemerkt.suche, gemerkt.abfahrt - 5 * 60_000).firstOrNull { gemerkt.passt(it) }
    }

    // ---- Aufzüge ---------------------------------------------------------------

    private suspend fun lage(halt: FahrplanHalt, fahrt: FahrplanFahrt): Aufzugslage {
        val name = ReiseRegeln.normal(halt.name)
        val schluessel = "$name|${fahrt.istStadtbahn}"
        return lagen[schluessel] ?: ladeLage(halt, name, fahrt.istStadtbahn).also { lagen[schluessel] = it }
    }

    private suspend fun ladeLage(halt: FahrplanHalt, gesucht: String, stadtbahn: Boolean): Aufzugslage {
        try {
            // Bahnhöfe der Bahn über ihre Nummer, das ist eindeutig.
            if (!stadtbahn) steige.bahnhof(halt)?.let { (nummer, daten) ->
                val a = quelle.aufzuege(daten.n).filter { it.station_number == nummer }
                    .map(::reiseAufzug).filter { it.netz == "fasta" && it.nuetztReisenden }
                if (a.isNotEmpty()) return Aufzugslage.Gefunden(a)
                if (daten.b.all { it.l.isEmpty() }) return Aufzugslage.KeineDaten
            }

            // Exakter Name zuerst, dann ähnliche. Alles im Umkreis von einem Kilometer.
            val umgebung = quelle.inDerNaehe(halt.lat, halt.lon, 1.0)
            val kurz = ReiseRegeln.normal(ReiseRegeln.ohneZusatz(halt.name))
            val nahe = umgebung.filter { ReiseRegeln.passt(gesucht, ReiseRegeln.normal(it.name)) }
                .sortedBy { ReiseRegeln.normal(it.name) != gesucht }
            val nebenan = umgebung.filter { it.distance_km <= NEBENAN }
            val weitere = if (stadtbahn) {
                // Stadtbahnen heißen in jeder Quelle etwas anders. Direkt nebenan genügt ein
                // gemeinsames aussagekräftiges Wort, die meisten Treffer zuerst.
                nebenan.map { it to ReiseRegeln.gemeinsameWoerter(gesucht, ReiseRegeln.normal(it.name)) }
                    .filter { it.second > 0 }
                    .sortedWith(compareBy({ -it.second }, { it.first.distance_km }))
                    .map { it.first }
            } else {
                // Verbünde lassen den Ort weg: „Hauptbahnhof (U, Tram)" ist „München Hbf".
                nebenan.filter { it.station_number != null }.filter {
                    val n = ReiseRegeln.normal(it.name)
                    n == kurz || n.endsWith(" $kurz")
                }
            }
            for (bahnhof in (nahe + weitere).distinctBy { it.name }) {
                val a = passende(bahnhof.name, stadtbahn)
                if (a.isNotEmpty()) return Aufzugslage.Gefunden(a)
            }
            if (!stadtbahn) return Aufzugslage.KeineDaten

            // Die KVB veröffentlicht alle ihre Aufzüge mit Standort. Gibt es an einer Kölner
            // Haltestelle nebenan keinen, hat sie keinen.
            if (halt.stopId?.contains("de:05315:") == true && nebenan.none { it.station_number == null })
                return Aufzugslage.KeinAufzug("Die KVB")

            // Hamburg und München haben keine Koordinaten je Haltestelle: Suche nach dem
            // Namen, aber nur im Netz der Stadt, sonst droht eine gleichnamige Haltestelle.
            val namen = listOf(halt.name, ReiseRegeln.ohneZusatz(halt.name), halt.name.substringAfter(' '))
            for (name in namen.distinct()) {
                val treffer = quelle.suche(name).filter {
                    val n = ReiseRegeln.normal(it.name)
                    n == gesucht || n == kurz || gesucht.endsWith(" $n")
                }
                for (bahnhof in treffer) {
                    val a = passende(bahnhof.name, true).filter { imNetz(it.netz, halt) }
                    if (a.isNotEmpty()) return Aufzugslage.Gefunden(a)
                }
            }
            return Aufzugslage.KeineDaten
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            return Aufzugslage.NichtErreichbar
        }
    }

    /** Aufzüge des Bahnhofs, getrennt nach Eisenbahn und Stadtbahn: „Gleis 1" der
     *  S-Bahn ist ein anderes als „Gleis 1" der U-Bahn. */
    private suspend fun passende(bahnhof: String, stadtbahn: Boolean): List<ReiseAufzug> =
        quelle.aufzuege(bahnhof).filter { it.station_name == bahnhof }.map(::reiseAufzug)
            .filter { it.nuetztReisenden && (it.netz == "fasta") != stadtbahn }

    private fun imNetz(netz: String, halt: FahrplanHalt): Boolean {
        val (lat, lon) = ReiseRegeln.netzMitte[netz] ?: return false
        return haversineM(lat, lon, halt.lat, halt.lon) < 40_000
    }

    private fun reiseAufzug(a: AufzugApi.Aufzug) = ReiseAufzug(
        id = a.id, beschreibung = a.description,
        istRolltreppe = a.type.equals("ESCALATOR", ignoreCase = true),
        laeuftSicher = a.state == "ACTIVE" && !a.datenAlt,
        sicherDefekt = a.istDefekt && !a.datenAlt)

    // ---- Bewertung ---------------------------------------------------------------

    suspend fun bewerte(v: FahrplanVerbindung, suche: ReiseSuche): Reise {
        val fahrten = v.legs.filter { it.mode != "WALK" }
        val halte = mutableListOf<ReiseHalt>()
        fun merke(zeit: Long, rolle: String, halt: FahrplanHalt, pruefung: WegPruefung, davor: String?) {
            halte += ReiseHalt(zeit, rolle, halt.name, halt.gleis, pruefung, davor)
        }
        suspend fun pruefe(halt: FahrplanHalt, fahrt: FahrplanFahrt) =
            ReiseRegeln.pruefe(halt, fahrt, lage(halt, fahrt), steige.steige(halt, fahrt))
        fun zugText(f: FahrplanFahrt) =
            if (f.mitnahmeBestaetigt) "${f.linie}, Rollstuhl-Mitnahme möglich" else f.linie

        fahrten.forEachIndexed { i, fahrt ->
            val vorher = fahrten.getOrNull(i - 1)
            val umstiegsZeit = vorher?.let { "${(fahrt.start - it.ende) / 60_000} Minuten zum Umsteigen" }

            // Umstieg am selben Bahnsteig: kein Aufzug nötig, ein Eintrag genügt.
            if (vorher != null && vorher.hatBahnsteig && fahrt.hatBahnsteig &&
                vorher.istStadtbahn == fahrt.istStadtbahn && fahrt.cancelled != true &&
                ReiseRegeln.gleicherBahnsteig(vorher.to, fahrt.from,
                    steige.steige(fahrt.from, fahrt), lage(fahrt.from, fahrt).aufzuege)) {
                merke(fahrt.start, "Umstieg", fahrt.from,
                    WegPruefung(WegStand.FREI, "Am selben Bahnsteig", "$umstiegsZeit."), zugText(vorher))
                return@forEachIndexed
            }
            if (vorher != null && vorher.hatBahnsteig)
                merke(vorher.ende, "Ausstieg", vorher.to, pruefe(vorher.to, vorher), zugText(vorher))

            val einstieg = when {
                fahrt.cancelled == true -> WegPruefung(WegStand.BLOCKIERT, "Fahrt fällt aus",
                    "${fahrt.linie} fährt nicht.", kritisch = true)
                fahrt.hatBahnsteig -> pruefe(fahrt.from, fahrt)
                fahrt.mitnahmeBestaetigt -> WegPruefung(WegStand.FREI, "Rollstuhl-Mitnahme möglich", fahrt.linie)
                else -> WegPruefung(WegStand.UNKLAR, "Mitnahme unklar",
                    "${fahrt.linie}: Rollstuhl-Mitnahme nicht bestätigt.")
            }
            merke(fahrt.start, "Einstieg", fahrt.from, einstieg, umstiegsZeit)
        }
        fahrten.lastOrNull()?.takeIf { it.hatBahnsteig }?.let {
            merke(it.ende, "Ausstieg", it.to, pruefe(it.to, it), zugText(it))
        }

        val offen = fahrten.filter { it.hatBahnsteig && !it.mitnahmeBestaetigt }
        return Reise(suche = suche, verbindungsId = v.id,
            geplanteAbfahrt = zeitpunkt(fahrten.firstOrNull()?.scheduledStartTime ?: v.startTime),
            abfahrt = zeitpunkt(v.startTime), ankunft = zeitpunkt(v.endTime), umstiege = v.transfers,
            linien = fahrten.map { it.linie }, halte = halte,
            unbestaetigt = offen.filter { !it.istStadtbahn }.map { it.linie },
            unbestaetigtStadtbahn = offen.filter { it.istStadtbahn }.map { it.linie })
    }

    companion object {
        /** Kilometer, bis zu denen ein Aufzug sicher zur selben Haltestelle gehören kann. */
        private const val NEBENAN = 0.3
        @Volatile private var daten: BahnsteigDaten? = null

        /** Lädt die Bahnsteigdaten beim ersten Mal aus den Assets (0,6 MB). */
        suspend fun neu(context: Context): ReisePruefer = withContext(Dispatchers.IO) {
            val d = daten ?: BahnsteigDaten(
                context.assets.open("bahnsteige.json").bufferedReader().use {
                    Json { ignoreUnknownKeys = true }.decodeFromString<Map<String, BahnsteigBahnhof>>(it.readText())
                }).also { daten = it }
            ReisePruefer(d)
        }
    }
}
