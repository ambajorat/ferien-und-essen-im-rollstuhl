package de.bajorat.barrierefreiunterwegs.data

import kotlinx.serialization.Serializable
import kotlin.math.*

/* Modelle 1:1 zu den Feeds (siehe iOS Models/…). Unbekannte Felder werden ignoriert. */

@Serializable
data class Restaurant(
    val id: String,
    val name: String,
    val stadt: String = "",
    val district: String? = null,
    val lat: Double,
    val lon: Double,
    val quelle: String = "osm",          // selbst_getestet | recherchiert | osm | vorschlag
    val wc: String = "unbekannt",        // barrierefrei | eingeschraenkt | nein | unbekannt
    val zugang: String = "unbekannt",    // stufenlos | eingeschraenkt | nein | unbekannt
    val platz: Boolean? = null,
    val score: Double? = null,
    val notiz: String? = null,
    val adresse: String? = null,
    val oeffnungszeiten: String? = null,   // OSM opening_hours roh (Feed), lesbar via Oeffnungszeiten
) {
    /** Gerade geöffnet? null ohne (auswertbare) Öffnungszeit. */
    val offenJetzt: Boolean? get() = oeffnungszeiten?.let { Oeffnungszeiten.offen(it) }
    val quelleLabel get() = when (quelle) {
        "selbst_getestet" -> "selbst getestet"; "recherchiert" -> "recherchiert"
        "vorschlag" -> "Nutzervorschlag"; else -> "OpenStreetMap"
    }
    /// Ampel wie iOS: Toilette entscheidet; ohne Score (unbekannt) grau.
    val istGruen get() = wc == "barrierefrei" || wc == "eingeschraenkt"
}

@Serializable
data class Unterkunft(
    val url: String,
    val titel: String = "",
    val quelle: String = "",
    val score: Double? = null,
    val geeignet: Boolean = false,
    val region: String? = null,
    val typ: String? = null,
    val lat: Double? = null,
    val lon: Double? = null,
    val begruendung: String? = null,
    val highlights: String? = null,
    val personen_max: Int? = null,
    val schlafzimmer: Int? = null,
    val haustier: String? = null,        // ja | nein | unklar
    val bild: String? = null,
) {
    /** Fahrzeit ab Punkt: Luftlinie × 1,3 bei 90 km/h (wie iOS/Website). */
    fun fahrzeitMinuten(vonLat: Double?, vonLon: Double?): Int? {
        if (vonLat == null || vonLon == null || lat == null || lon == null) return null
        val km = haversineM(vonLat, vonLon, lat, lon) / 1000 * 1.3
        return (km / 90.0 * 60).roundToInt()
    }
}

fun fahrzeitText(min: Int?): String? = when {
    min == null -> null
    min < 5 -> "vor Ort"
    min < 60 -> "$min Min"
    min < 180 -> "${min / 60}:${"%02d".format(min % 60)} h"
    else -> "ca. ${(min / 60.0).roundToInt()} h"
}

@Serializable
data class Kennzeichnung(val text: String, val stil: String = "neutral")   // gut | neutral | warnung

@Serializable
data class BarriereOrt(
    val id: String,
    val art: String,                     // toilette | parkplatz | hotel
    val name: String,
    val lat: Double,
    val lon: Double,
    val eignung: String = "unbekannt",   // barrierefrei | eingeschraenkt | unbekannt
    val kennzeichnungen: List<Kennzeichnung> = emptyList(),
    val details: List<String> = emptyList(),
)

fun haversineM(aLat: Double, aLon: Double, bLat: Double, bLon: Double): Double {
    val r = 6_371_000.0
    val dLat = Math.toRadians(bLat - aLat); val dLon = Math.toRadians(bLon - aLon)
    val h = sin(dLat / 2).pow(2) + cos(Math.toRadians(aLat)) * cos(Math.toRadians(bLat)) * sin(dLon / 2).pow(2)
    return 2 * r * asin(sqrt(h))
}

fun entfernungText(m: Double): String =
    if (m < 1000) "${(m / 10).roundToInt() * 10} m" else "%.1f km".format(m / 1000).replace('.', ',')
