package de.bajorat.barrierefreiunterwegs.data

import java.time.Instant
import java.time.OffsetDateTime
import java.util.Locale
import kotlinx.serialization.Serializable

/* Bahnreise mit Aufzugsprüfung: Daten von Transitous (MOTIS-API) und die Regeln.
 * Gleiche Regeln wie in der iOS-App (ReiseModell.swift, Bahnsteige.swift). */

// ---- Antworten von Transitous ---------------------------------------------

/** Treffer der Ortssuche (/api/v1/geocode). */
@Serializable
data class ReiseOrt(
    val type: String,                     // STOP | PLACE | ADDRESS
    val name: String,
    val id: String,
    val lat: Double,
    val lon: Double,
    val areas: List<Gebiet>? = null,
    val modes: List<String>? = null,
) {
    @Serializable
    data class Gebiet(val name: String, val default: Boolean? = null)

    val gebiet: String? get() = areas?.firstOrNull { it.default == true }?.name
    val istBahnhof: Boolean get() = type == "STOP" && modes.orEmpty().any { it in FahrplanFahrt.BAHN }
}

/** Womit gesucht wurde. Damit lässt sich eine gemerkte Verbindung neu abfragen. */
@Serializable
data class ReiseSuche(val von: ReiseOrt, val nach: ReiseOrt, val umstieg: Int) {
    val titel: String get() = "${von.name} – ${nach.name}"
}

@Serializable
data class FahrplanHalt(
    val name: String,
    val stopId: String? = null,
    val lat: Double,
    val lon: Double,
    val track: String? = null,
    val scheduledTrack: String? = null,
) {
    val gleis: String? get() = track ?: scheduledTrack
    val gleisNummer: Int?
        get() = gleis?.dropWhile { !it.isDigit() }?.takeWhile { it.isDigit() }?.toIntOrNull()
}

@Serializable
data class FahrplanFahrt(
    val mode: String,
    val from: FahrplanHalt,
    val to: FahrplanHalt,
    val startTime: String,
    val endTime: String,
    val scheduledStartTime: String,
    val displayName: String? = null,
    val routeShortName: String? = null,
    val cancelled: Boolean? = null,
    val wheelchairAccessible: String? = null,
) {
    val start: Long get() = zeitpunkt(startTime)
    val ende: Long get() = zeitpunkt(endTime)

    /** U-Bahn, Stadtbahn und Straßenbahn: eigene Bahnsteige mit eigenen Gleisnummern. */
    val istStadtbahn: Boolean get() = mode in STADTBAHN
    /** Alles, was an einem Bahnsteig hält, zu dem ein Aufzug führen kann. */
    val hatBahnsteig: Boolean get() = mode in BAHN || istStadtbahn
    val linie: String
        get() {
            // „RB61 (75509)" → „RB61"
            val kurz = (displayName ?: routeShortName ?: mode).replace(Regex("""\s*\(\d+\)$"""), "")
            return if (kurz.isNotEmpty() && kurz.all { it.isDigit() }) "Linie $kurz" else kurz
        }
    /** Nur ACCESSIBLE ist belastbar: NOT_ACCESSIBLE meldet der Dienst auch dann,
     *  wenn die Angabe im Fahrplan bloß fehlt. */
    val mitnahmeBestaetigt: Boolean get() = wheelchairAccessible == "ACCESSIBLE"

    companion object {
        val STADTBAHN = setOf("SUBWAY", "METRO", "TRAM")
        val BAHN = setOf("RAIL", "HIGHSPEED_RAIL", "LONG_DISTANCE", "NIGHT_RAIL",
            "REGIONAL_FAST_RAIL", "REGIONAL_RAIL", "SUBURBAN", "SUBWAY", "METRO")
    }
}

@Serializable
data class FahrplanVerbindung(
    /** Undurchsichtige Kennung, mit der sich genau diese Verbindung auffrischen lässt. */
    val id: String? = null,
    val startTime: String,
    val endTime: String,
    val transfers: Int,
    val legs: List<FahrplanFahrt>,
)

/** ISO-Zeit → Millisekunden. */
fun zeitpunkt(iso: String): Long =
    runCatching { Instant.parse(iso) }.getOrElse { OffsetDateTime.parse(iso).toInstant() }.toEpochMilli()

// ---- Ergebnis der Prüfung ---------------------------------------------------

/** Reihenfolge zählt: Der schlechteste Stand bestimmt die ganze Reise. */
enum class WegStand(val titel: String) {
    FREI("Wege frei"), GLEIS_OFFEN("Gleise offen"), UNKLAR("Zugang unklar"), BLOCKIERT("Blockiert")
}

data class WegPruefung(
    val stand: WegStand,
    val titel: String,
    val text: String,
    /** Es gibt ein Gleis ohne sicher laufenden Aufzug. */
    val kritisch: Boolean = false,
    /** Höhe und Hublift am Bahnsteig, falls bekannt. */
    val bahnsteig: String? = null,
)

data class ReiseHalt(
    val zeit: Long,
    val rolle: String,
    val ort: String,
    val gleis: String?,
    val pruefung: WegPruefung,
    /** Zeile vor dem Halt: Zug oder Umsteigezeit. */
    val davor: String?,
) {
    val ortText: String get() = if (gleis != null) "$ort, Gleis $gleis" else ort
}

data class Reise(
    val suche: ReiseSuche,
    val verbindungsId: String?,
    /** Abfahrt des ersten Zuges laut Fahrplan, bleibt bei Verspätung gleich. */
    val geplanteAbfahrt: Long,
    val abfahrt: Long,
    val ankunft: Long,
    val umstiege: Int,
    val linien: List<String>,
    val halte: List<ReiseHalt>,
    /** Züge der Eisenbahn, bei denen die Rollstuhl-Mitnahme nicht bestätigt ist. */
    val unbestaetigt: List<String>,
    /** Dasselbe für U-Bahn, Stadtbahn und Straßenbahn. */
    val unbestaetigtStadtbahn: List<String>,
) {
    val stand: WegStand get() = halte.maxOfOrNull { it.pruefung.stand } ?: WegStand.UNKLAR

    /** Der wichtigste Grund für die Einstufung. */
    val hinweis: String?
        get() {
            if (stand == WegStand.FREI) return null
            val betroffen = halte.filter { it.pruefung.stand == stand }
            val h = betroffen.firstOrNull { it.pruefung.kritisch } ?: betroffen.firstOrNull() ?: return null
            return "${h.ortText}: ${h.pruefung.text}"
        }

    val dauerText: String
        get() {
            val min = (ankunft - abfahrt) / 60_000
            return "${min / 60}:${(min % 60).toString().padStart(2, '0')} Std."
        }
    val umstiegsText: String
        get() = when (umstiege) { 0 -> "ohne Umstieg"; 1 -> "1 Umstieg"; else -> "$umstiege Umstiege" }
}

// ---- Bahnsteige (DB InfraGO, OpenStation) -----------------------------------

@Serializable
data class Bahnsteig(
    val g: List<Int>,             // Gleise
    val s: Int? = null,           // stufenfrei: 1 ja, 0 nein, fehlt = unbekannt
    val h: Int? = null,           // Höhe in cm
    val l: List<Int> = emptyList(), // Aufzüge, Nummer wie in „fasta:<nummer>"
    val m: Int = 0,               // mobile Hublifte
) {
    val gleisText: String get() = g.joinToString("/")
    val info: String?
        get() = listOfNotNull(h?.let { "$it cm hoch" }, if (m > 0) "mobiler Hublift vorhanden" else null)
            .takeIf { it.isNotEmpty() }?.joinToString(", ", prefix = "Bahnsteig: ")
}

@Serializable
data class BahnsteigBahnhof(
    val n: String,                // Name wie im Aufzugsdienst
    val d: String,                // bundesweite Haltestellenkennung, z. B. „de:01056:99951"
    val e: List<Int> = emptyList(), // EVA-Nummern der Bahn
    val b: List<Bahnsteig>,
)

class BahnsteigDaten(private val alle: Map<String, BahnsteigBahnhof>) {
    private val nachKennung = alle.entries.associate { it.value.d to it.key }
    private val nachEva = alle.entries.flatMap { (nr, b) -> b.e.map { it.toString() to nr } }.toMap()

    /** Bahnhof zu einem Halt, gefunden über die Kennung in „de-DELFI_de:01056:99951".
     *  Manche Fahrpläne nennen dort die EVA-Nummer: „de:02000:8002553" ist Altona. */
    fun bahnhof(halt: FahrplanHalt): Pair<Int, BahnsteigBahnhof>? {
        val kennung = halt.stopId?.let { KENNUNG.find(it)?.value } ?: return null
        val nr = nachKennung[kennung] ?: nachEva[kennung.substringAfterLast(':')] ?: return null
        return (nr.toIntOrNull() ?: return null) to alle.getValue(nr)
    }

    /** Nur für die Eisenbahn: Die U-Bahn im selben Bahnhof hat eigene Bahnsteige. */
    fun steige(halt: FahrplanHalt, fahrt: FahrplanFahrt): List<Bahnsteig> =
        if (fahrt.istStadtbahn) emptyList() else bahnhof(halt)?.second?.b.orEmpty()

    private companion object { val KENNUNG = Regex("""de:\d+:[^:_]+""") }
}

// ---- Aufzüge eines Bahnhofs -------------------------------------------------

/** Was die Regeln über einen Aufzug wissen müssen. */
data class ReiseAufzug(
    val id: String,
    val beschreibung: String?,
    val istRolltreppe: Boolean,
    val laeuftSicher: Boolean,
    val sicherDefekt: Boolean,
) {
    val lage: String get() = beschreibung?.trim().takeUnless { it.isNullOrEmpty() } ?: "Aufzug ohne Bezeichnung"
    /** Lastenaufzüge, Lounges und Ähnliches helfen auf dem Weg zum Zug nicht. */
    val nuetztReisenden: Boolean get() = !istRolltreppe && !NUTZLOS.containsMatchIn(lage)
    /** Datenquelle, z. B. „fasta" oder „kvb". */
    val netz: String get() = id.substringBefore(':').lowercase(Locale.ROOT)
    /** Anlagennummer der Bahn aus „fasta:10594142". */
    val nummer: Int? get() = if (netz == "fasta") id.substringAfter(':').toIntOrNull() else null
    val gleise: Set<Int> get() = ReiseRegeln.gleise(lage)

    private companion object {
        val NUTZLOS = Regex("lastenaufzug|mieter|lounge|nicht reisendenrelevant|gepäck|personal",
            RegexOption.IGNORE_CASE)
    }
}

sealed interface Aufzugslage {
    val aufzuege: List<ReiseAufzug> get() = emptyList()

    data class Gefunden(override val aufzuege: List<ReiseAufzug>) : Aufzugslage
    /** Das Netz meldet alle seine Aufzüge, und hier ist keiner dabei. */
    data class KeinAufzug(val netz: String) : Aufzugslage
    data object KeineDaten : Aufzugslage
    data object NichtErreichbar : Aufzugslage
}

// ---- Regeln -----------------------------------------------------------------

object ReiseRegeln {
    /** Gleise, die ohne Aufzug erreichbar sind. Von Hand gepflegt, nur Geprüftes eintragen. */
    private val ebenerdig = mapOf("frankfurt main hbf" to (1..24).toSet())

    /** Quellen, die jeden Aufzug melden. Andere melden nur Störungen: Dort heißt
     *  „alles Gemeldete läuft" noch nicht, dass wirklich alles läuft. */
    private val vollstaendigeNetze = setOf("fasta", "kvb", "hvv", "mvg")

    /** Mittelpunkte der Netze ohne Koordinaten je Haltestelle (Breite, Länge). */
    val netzMitte = mapOf("hvv" to (53.55 to 10.00), "mvg" to (48.14 to 11.58), "kvb" to (50.94 to 6.96))

    /** „Köln Dom/Hbf" passt zu „Dom/HBf." der KVB, die den Ort weglässt. */
    fun passt(gesucht: String, name: String): Boolean =
        gesucht == name || name.startsWith("$gesucht ") ||
            gesucht.startsWith("$name ") || gesucht.endsWith(" $name")

    /** Wörter, die an vielen Haltestellen vorkommen und deshalb nichts beweisen. */
    private val allgemein = setOf("bf", "hbf", "bahnhof", "platz", "straße", "gürtel", "köln", "arena", "u", "s")

    /** Zahl der gemeinsamen, aussagekräftigen Wörter. Nur mit kurzer Entfernung verwenden. */
    fun gemeinsameWoerter(a: String, b: String): Int =
        ((a.split(' ').toSet() - allgemein) intersect (b.split(' ').toSet() - allgemein)).size

    /** „str" → „straße", „ebertpl" → „ebertplatz": Die KVB kürzt ab, der Fahrplan nicht. */
    private fun ausgeschrieben(wort: String): String = when {
        wort.endsWith("strasse") -> wort.dropLast(7) + "straße"
        wort.endsWith("str") -> wort.dropLast(3) + "straße"
        wort.endsWith("pl") -> wort.dropLast(2) + "platz"
        else -> wort
    }

    private val AM = Regex("""(?<![\p{L}\p{N}])(?:am(?![\p{L}\p{N}])|a\.)""")
    private val HBF = Regex("""(?<=[a-zäöüß)])hbf(?![\p{L}\p{N}])""")

    /** „Frankfurt am Main Hauptbahnhof" und „Frankfurt(Main)Hbf" → „frankfurt main hbf" */
    fun normal(name: String): String =
        name.lowercase(Locale.GERMAN)
            .replace("hauptbahnhof", "hbf")
            .replace(AM, " ")
            .replace(HBF, " hbf")
            .split(Regex("""[^\p{L}\p{N}]+"""))
            .filter { it.isNotEmpty() }
            .joinToString(" ") { ausgeschrieben(it) }

    /** „Hauptbahnhof (U, Tram)" → „Hauptbahnhof" */
    fun ohneZusatz(name: String): String = name.substringBefore(" (")

    private val GLEIS = Regex(
        """(?<![\p{L}\p{N}])(?:gleise?n?|gl\.?)\s*(\d+(?:\s*(?:/|,|\+|&|und|u\.|-|–)\s*\d+)*)""",
        RegexOption.IGNORE_CASE)

    /** „zu Gleis 13/14 Abschnitt E" → [13, 14], „zu Gleis 5-12" → [5, 6, … 12] */
    fun gleise(text: String): Set<Int> {
        val ergebnis = mutableSetOf<Int>()
        for (treffer in GLEIS.findAll(text)) {
            val bereich = treffer.groupValues[1]
            val zahlen = Regex("""\d+""").findAll(bereich).mapNotNull { it.value.toIntOrNull() }.toList()
            ergebnis += zahlen
            val trenner = bereich.filter { !it.isDigit() && !it.isWhitespace() }
            if (zahlen.size == 2 && (trenner == "-" || trenner == "–") &&
                zahlen[0] < zahlen[1] && zahlen[1] - zahlen[0] <= 30) ergebnis += zahlen[0]..zahlen[1]
        }
        return ergebnis
    }

    fun pruefe(halt: FahrplanHalt, fahrt: FahrplanFahrt, lage: Aufzugslage, steige: List<Bahnsteig>): WegPruefung {
        val gleis = halt.gleisNummer
        // Gilt nur für die Eisenbahn: Die U-Bahn im selben Bahnhof hat eigene Gleise.
        if (gleis != null && !fahrt.istStadtbahn && ebenerdig[normal(halt.name)]?.contains(gleis) == true) {
            return WegPruefung(WegStand.FREI, "Ebenerdig", "Kein Aufzug nötig.",
                bahnsteig = steige.firstOrNull { gleis in it.g }?.info)
        }
        if (steige.isNotEmpty()) pruefeSteige(gleis, steige, lage)?.let { return it }
        return when (lage) {
            is Aufzugslage.NichtErreichbar -> WegPruefung(WegStand.UNKLAR, "Zugang unklar",
                "Aufzugsdaten gerade nicht erreichbar.")
            is Aufzugslage.KeineDaten -> WegPruefung(WegStand.UNKLAR, "Zugang unklar",
                "Keine Aufzugsdaten für diesen Bahnhof.")
            is Aufzugslage.KeinAufzug -> WegPruefung(WegStand.UNKLAR, "Kein Aufzug gemeldet",
                "${lage.netz} meldet hier keinen Aufzug. " +
                    "Ob der Bahnsteig ohne Stufen erreichbar ist, ist nicht bestätigt.")
            is Aufzugslage.Gefunden -> pruefeAufzuege(gleis, lage.aufzuege)
        }
    }

    private fun pruefeAufzuege(gleis: Int?, aufzuege: List<ReiseAufzug>): WegPruefung {
        // Manche Netze (z. B. KVB) nennen kein Gleis. Dann zählt der ganze Bahnhof.
        if (aufzuege.isNotEmpty() && aufzuege.all { it.gleise.isEmpty() }) return pruefeOhneZuordnung(aufzuege)

        // Ein gestörter Aufzug ohne Gleisangabe kann trotzdem auf dem Weg liegen.
        val zugangDefekt = aufzuege.filter { it.gleise.isEmpty() && it.sicherDefekt }.map { it.lage }

        if (gleis == null) {
            if (zugangDefekt.isNotEmpty()) return WegPruefung(WegStand.UNKLAR, "Zugang unklar",
                "Gestört: ${liste(zugangDefekt)}. Gleis noch offen.", kritisch = true)
            val kritisch = aufzuege.map { it.gleise }.toSet().filter { it.isNotEmpty() }
                .filter { g -> aufzuege.none { it.laeuftSicher && it.gleise.containsAll(g) } }
                .map { it.sorted() }.sortedBy { it[0] }.map { it.joinToString("/") }
            if (kritisch.isEmpty()) return WegPruefung(WegStand.GLEIS_OFFEN, "Gleis noch offen",
                "Das Gleis steht noch nicht fest.")
            return WegPruefung(WegStand.GLEIS_OFFEN, "Gleis noch offen",
                "Kritisch wäre Gleis ${kritisch.joinToString(" oder ")}.", kritisch = true)
        }

        val passend = aufzuege.filter { gleis in it.gleise }
        if (passend.isEmpty()) return WegPruefung(WegStand.UNKLAR, "Zugang unklar",
            "Für dieses Gleis ist kein Aufzug gemeldet.")
        val laufend = passend.filter { it.laeuftSicher }.map { it.lage }
        val defekt = passend.filter { it.sicherDefekt }.map { it.lage }
        if (defekt.size == passend.size) return WegPruefung(WegStand.BLOCKIERT, "Aufzug gestört",
            "Außer Betrieb: ${liste(defekt)}.", kritisch = true)
        if (laufend.isEmpty()) return WegPruefung(WegStand.UNKLAR, "Zugang unklar",
            "Kein Aufzug zu diesem Gleis ist sicher in Betrieb.", kritisch = true)
        if (zugangDefekt.isNotEmpty()) return WegPruefung(WegStand.UNKLAR, "Zugang unklar",
            "Aufzug zum Gleis läuft, aber gestört: ${liste(zugangDefekt)}.", kritisch = true)
        val zusatz = if (defekt.isEmpty()) "" else " Gestört: ${liste(defekt)}."
        return WegPruefung(WegStand.FREI, "Aufzug in Betrieb", "${liste(laufend)}.$zusatz")
    }

    private fun pruefeOhneZuordnung(aufzuege: List<ReiseAufzug>): WegPruefung {
        val anzahl = aufzuege.size
        val defekt = aufzuege.filter { it.sicherDefekt }.map { it.lage }
        if (defekt.size == anzahl) return WegPruefung(WegStand.BLOCKIERT,
            if (anzahl == 1) "Aufzug gestört" else "Alle Aufzüge gestört",
            "Außer Betrieb: ${liste(defekt)}.", kritisch = true)
        if (defekt.isNotEmpty()) return WegPruefung(WegStand.UNKLAR, "Zugang unklar",
            "${defekt.size} von $anzahl Aufzügen gestört: ${liste(defekt)}. " +
                "Welcher zu deinem Bahnsteig führt, ist nicht gemeldet.", kritisch = true)
        if (!aufzuege.all { it.laeuftSicher && it.netz in vollstaendigeNetze })
            return WegPruefung(WegStand.UNKLAR, "Zugang unklar",
                "Der Status der Aufzüge ist nicht vollständig gemeldet.")
        return WegPruefung(WegStand.FREI, "Aufzüge in Betrieb",
            if (anzahl == 1) "Der Aufzug hier läuft." else "Alle $anzahl Aufzüge hier laufen.")
    }

    fun gleicherBahnsteig(an: FahrplanHalt, ab: FahrplanHalt,
                          steige: List<Bahnsteig>, aufzuege: List<ReiseAufzug>): Boolean {
        if (normal(an.name) != normal(ab.name)) return false
        val g1 = an.gleisNummer ?: return false
        val g2 = ab.gleisNummer ?: return false
        if (steige.isNotEmpty()) return g1 == g2 || steige.any { g1 in it.g && g2 in it.g }
        // Nur Paare wie „Gleis 13/14" sind sicher ein Bahnsteig. „Gleis 5-12" ist ein
        // Aufzug für mehrere Bahnsteige.
        return g1 == g2 || (kotlin.math.abs(g1 - g2) == 1 && aufzuege.any { it.gleise == setOf(g1, g2) })
    }

    // -- mit Bahnsteigdaten --

    /** Bewertet einen Halt anhand der Bahnsteigdaten. null, wenn das Gleis dort fehlt. */
    private fun pruefeSteige(gleis: Int?, steige: List<Bahnsteig>, lage: Aufzugslage): WegPruefung? {
        // Gestörte Aufzüge, die zu keinem Bahnsteig gehören, liegen vielleicht auf dem Weg.
        val zugeordnet = steige.flatMap { it.l }.toSet()
        val zugangDefekt = lage.aufzuege
            .filter { it.sicherDefekt && it.gleise.isEmpty() && it.nummer !in zugeordnet }.map { it.lage }
        val zugangText = "gestört: ${liste(zugangDefekt)}."

        if (gleis != null) {
            val passend = steige.filter { gleis in it.g }
            // Bei doppelten Gleisnummern zählt der schlechtere Bahnsteig.
            var ergebnis = passend.map { pruefeSteig(it, lage) }.maxByOrNull { it.stand } ?: return null
            if (ergebnis.stand == WegStand.FREI && zugangDefekt.isNotEmpty())
                ergebnis = WegPruefung(WegStand.UNKLAR, "Zugang unklar",
                    "Der Bahnsteig ist erreichbar, aber $zugangText", kritisch = true)
            return if (passend.size == 1) ergebnis.copy(bahnsteig = passend[0].info) else ergebnis
        }

        val ergebnisse = steige.map { it to pruefeSteig(it, lage) }
        val schlecht = ergebnisse.filter { it.second.stand != WegStand.FREI }
        if (zugangDefekt.isNotEmpty()) return WegPruefung(WegStand.UNKLAR, "Zugang unklar",
            "Gleis noch offen, $zugangText", kritisch = true)
        if (schlecht.isEmpty()) return WegPruefung(WegStand.FREI, "Alle Gleise erreichbar",
            "Das Gleis steht noch nicht fest, aber jeder Bahnsteig ist stufenfrei erreichbar.")
        // Egal welches Gleis: besser wird es nicht.
        if (schlecht.size == ergebnisse.size) return schlecht.map { it.second }.minByOrNull { it.stand }
        val namen = schlecht.take(4).joinToString(", ") { it.first.gleisText }
        return WegPruefung(WegStand.GLEIS_OFFEN, "Gleis noch offen",
            "Kritisch wäre Gleis $namen${if (schlecht.size > 4) " und weitere" else ""}.", kritisch = true)
    }

    private fun pruefeSteig(steig: Bahnsteig, lage: Aufzugslage): WegPruefung {
        val aufzuege = lage.aufzuege.filter { a ->
            a.nummer?.let { it in steig.l } == true || a.gleise.any { it in steig.g }
        }
        val laufend = aufzuege.filter { it.laeuftSicher }.map { it.lage }
        val defekt = aufzuege.filter { it.sicherDefekt }.map { it.lage }

        if (steig.s == 0) return if (laufend.isEmpty())
            WegPruefung(WegStand.BLOCKIERT, "Nicht stufenfrei",
                "Laut Bahn führt kein stufenfreier Weg zu Gleis ${steig.gleisText}.", kritisch = true)
        else WegPruefung(WegStand.UNKLAR, "Zugang unklar",
            "Ein Aufzug läuft, laut Bahn ist der Bahnsteig aber nicht stufenfrei.", kritisch = true)

        if (aufzuege.isEmpty()) {
            if (steig.s == 1 && steig.l.isEmpty())
                return WegPruefung(WegStand.FREI, "Stufenfrei", "Laut Bahn ohne Aufzug erreichbar.")
            if (lage is Aufzugslage.NichtErreichbar) return WegPruefung(WegStand.UNKLAR, "Zugang unklar",
                "Aufzugsdaten gerade nicht erreichbar.")
            return WegPruefung(WegStand.UNKLAR, "Zugang unklar",
                if (steig.l.isEmpty()) "Keine Angabe zur Stufenfreiheit."
                else "Der Aufzug zum Bahnsteig meldet keinen Status.")
        }
        if (defekt.size == aufzuege.size) return WegPruefung(WegStand.BLOCKIERT, "Aufzug gestört",
            "Außer Betrieb: ${liste(defekt)}.", kritisch = true)
        if (laufend.isEmpty()) return WegPruefung(WegStand.UNKLAR, "Zugang unklar",
            "Kein Aufzug zu diesem Bahnsteig ist sicher in Betrieb.", kritisch = true)
        val zusatz = if (defekt.isEmpty()) "" else " Gestört: ${liste(defekt)}."
        return WegPruefung(WegStand.FREI, "Aufzug in Betrieb", "${liste(laufend)}.$zusatz")
    }

    private fun liste(texte: List<String>) = texte.joinToString("; ")
}
