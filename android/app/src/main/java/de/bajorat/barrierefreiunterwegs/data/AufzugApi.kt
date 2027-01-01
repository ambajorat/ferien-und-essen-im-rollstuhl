package de.bajorat.barrierefreiunterwegs.data

import android.util.Log
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

/** Client für den eigenen Aufzugsstatus-Service (REST-API auf dem VPS).
 *  Datenquellen serverseitig: DB FaSta, brokenlifts, HVV, KVB, MVG, VGF, BVG,
 *  BOGESTRA (Live-Status) sowie Stadt Wien OGD + OpenStreetMap Österreich/Schweiz
 *  (Aufzugsstandorte ohne Live-Status).
 */
object AufzugApi {
    private const val BASE = "https://aufzuege.ploetzlich-querschnitt.de"
    private const val TAG = "AufzugApi"
    private val json = Json { ignoreUnknownKeys = true; isLenient = true }

    // ---- Modelle -----------------------------------------------------------

    @Serializable
    data class Aufzug(
        val id: String,
        val source: String,
        val type: String = "ELEVATOR",
        val station_number: Int? = null,
        val station_name: String? = null,
        val description: String? = null,
        val lat: Double? = null,
        val lon: Double? = null,
        val operator: String? = null,
        val state: String = "UNKNOWN",             // ACTIVE | INACTIVE | UNKNOWN
        val state_explanation: String? = null,
        val state_since: String? = null,
        val last_seen: String? = null,
    ) {
        val istDefekt get() = state == "INACTIVE"
        val statusText get() = when (state) {
            "ACTIVE" -> if (datenAlt) "Status unklar" else "In Betrieb"
            "INACTIVE" -> "Außer Betrieb"
            else -> "Status unbekannt"
        }
        val datenAlt: Boolean get() {
            val iso = last_seen ?: return true
            val ts = parseIsoToEpoch(iso) ?: return true
            return (System.currentTimeMillis() - ts) > 15 * 60 * 1000
        }
        /** CH-OSM-Aufzug – hat keinen positiven Live-Status, wird aber vom
         *  SBB-SIRI-SX-Feed abgedeckt. Fehlt eine Störung, ist das
         *  aussagekräftiger als "unbekannt". */
        val istOsmSchweiz get() = source == "osm-ch"

        /** OSM-Node-ID des Aufzugs, sofern die ID einem der bekannten OSM-Formate
         *  entspricht (osm-ch:<id>, osm-de:<id>, osm:<id>, osm:node/<id>,
         *  osm:node:<id>). Für den Match auf SBB-Störungen. */
        val osmNodeId: Long? get() {
            if (!id.lowercase().startsWith("osm")) return null
            return id.split(':', '/').lastOrNull()?.toLongOrNull()
        }
    }

    /** Aktive Aufzugsstörung an einem CH-Bahnhof (SBB SIRI-SX-unplanned).
     *  Alle Felder außer situation_number können null sein – der Feed
     *  liefert z. B. nicht immer Koordinaten. */
    @Serializable
    data class AufzugStoerung(
        val situation_number: String,
        val station_name: String? = null,
        val facility_name: String? = null,      // "Gleis 1, Zugang Bahnhofstrasse"
        val osm_node_id: Long? = null,          // OSM-Aufzug-Node → Karten-Match
        val lat: Double? = null,
        val lon: Double? = null,
        val summary: String? = null,            // Fahrgast-Summary (DE bevorzugt)
        val recommendation: String? = null,
        val duration: String? = null,           // "Die Einschränkung dauert bis …"
        val since: String? = null,
        val valid_to: String? = null,
    )

    @Serializable
    data class BahnhofTreffer(
        val name: String,
        val station_number: Int? = null,
        val lifts: Int,
        val defekt: Int,
        val unklar: Int? = null,    // ohne aktuellen Status; null = Server liefert es nicht
    )

    @Serializable
    data class BahnhofNaehe(
        val name: String,
        val station_number: Int? = null,
        val lifts: Int,
        val defekt: Int,
        val unklar: Int? = null,    // ohne aktuellen Status; null = Server liefert es nicht
        val distance_km: Double,
        val lat: Double,
        val lon: Double,
    )

    /** BehiG-Rollstuhl-Zugänglichkeit eines CH-Bahnhofs (aus SBB BfR). */
    @Serializable
    data class RollstuhlZugang(
        // "autonom" | "mit_assistenz" | "nicht_barrierefrei"
        val level: String,
        val kanten_gesamt: Int = 0,
        val kanten_autonom: Int = 0,
        val kanten_assistenz: Int = 0,
        val valid_from: String? = null,
        val valid_to: String? = null,
    ) {
        val text get() = when (level) {
            "autonom" -> if (kanten_gesamt <= 1) "Selbstständig rollstuhlzugänglich"
                        else "$kanten_autonom von $kanten_gesamt Bahnsteig-Kanten selbstständig zugänglich"
            "mit_assistenz" -> "Nur mit Voranmeldung – Assistenz oder Ersatztransport nötig"
            "nicht_barrierefrei" -> "Nicht rollstuhlzugänglich"
            else -> "Zugänglichkeit unbekannt"
        }
    }

    // ---- Endpoints ---------------------------------------------------------

    suspend fun bahnhoefeInDerNaehe(
        lat: Double, lon: Double, radiusKm: Double = 25.0, limit: Int = 20,
    ): List<BahnhofNaehe> = getList(
        "/stations/near?lat=$lat&lon=$lon&radius_km=$radiusKm&limit=$limit")

    suspend fun sucheBahnhoefe(query: String): List<BahnhofTreffer> {
        if (query.length < 2) return emptyList()
        return getList("/stations/search?q=${urlEnc(query)}")
    }

    /** Wirft bei Fehlern, sonst sähe ein Netzausfall aus wie ein Bahnhof ohne Aufzüge. */
    suspend fun aufzuegeVonBahnhof(name: String): List<Aufzug> =
        getStreng("/lifts?q=${urlEnc(name)}&limit=200")

    /** Aktive Aufzugsstörungen an einem CH-Bahnhof (SBB SIRI-SX).
     *  Leere Liste bei DE/AT-Bahnhöfen oder wenn nichts defekt ist. Wirft bei
     *  Fehlern, damit "keine Störung" nicht mit "keine Antwort" verwechselt wird. */
    suspend fun liftStoerungen(name: String): List<AufzugStoerung> =
        getStreng("/stations/liftstatus?name=${urlEnc(name)}")

    /** Alle aktuellen CH-Aufzugsstörungen (für Karten-Overlay). Kleine
     *  Response, App kann 5 Minuten cachen (deckt sich mit Poll-Intervall). */
    suspend fun alleLiftStoerungen(): List<AufzugStoerung> =
        getList("/lifts/failures")

    /** BehiG-Zugänglichkeit eines Bahnhofs (CH). null bei 404 oder Netzfehler. */
    suspend fun rollstuhlZugang(name: String, didok: Int? = null): RollstuhlZugang? =
        withContext(Dispatchers.IO) {
            try {
                val didokParam = didok?.let { "&didok=$it" } ?: ""
                val text = fetchText("$BASE/stations/access?name=${urlEnc(name)}$didokParam")
                    ?: return@withContext null
                json.decodeFromString<RollstuhlZugang>(text)
            } catch (e: Exception) {
                Log.w(TAG, "rollstuhlZugang($name) failed: $e"); null
            }
        }

    /** Dieselben Abfragen, aber Fehler werden geworfen statt als leere Liste zu enden. */
    val streng = object : AufzugQuelle {
        override suspend fun inDerNaehe(lat: Double, lon: Double, radiusKm: Double): List<BahnhofNaehe> =
            getStreng("/stations/near?lat=$lat&lon=$lon&radius_km=$radiusKm&limit=20")
        override suspend fun suche(name: String): List<BahnhofTreffer> =
            if (name.length < 2) emptyList() else getStreng("/stations/search?q=${urlEnc(name)}")
        override suspend fun aufzuege(bahnhof: String): List<Aufzug> =
            getStreng("/lifts?q=${urlEnc(bahnhof)}&limit=200")
    }

    private suspend inline fun <reified T> getStreng(path: String): List<T> = withContext(Dispatchers.IO) {
        json.decodeFromString<List<T>>(fetchText(BASE + path) ?: throw java.io.IOException("Aufzugsdienst: $path"))
    }

    // ---- HTTP-Basics -------------------------------------------------------

    private suspend inline fun <reified T> getList(path: String): List<T> =
        withContext(Dispatchers.IO) {
            try {
                val text = fetchText(BASE + path) ?: return@withContext emptyList()
                json.decodeFromString<List<T>>(text)
            } catch (e: Exception) {
                Log.w(TAG, "getList($path) failed: $e"); emptyList()
            }
        }

    private fun fetchText(url: String): String? {
        val conn = URL(url).openConnection() as HttpURLConnection
        conn.connectTimeout = 15000; conn.readTimeout = 30000
        conn.setRequestProperty("Accept", "application/json")
        conn.setRequestProperty("User-Agent", "BarrierefreiUnterwegs-Android/2.0")
        return try {
            if (conn.responseCode == 200) conn.inputStream.bufferedReader().readText() else null
        } finally { conn.disconnect() }
    }

    private fun urlEnc(s: String) = URLEncoder.encode(s, "UTF-8")

    /** Sehr schlanker ISO-8601-Parser für unsere Server-Timestamps
     *  (yyyy-MM-ddTHH:mm:ss[+ZZ:zz]). */
    private fun parseIsoToEpoch(iso: String): Long? = try {
        java.time.OffsetDateTime.parse(iso).toInstant().toEpochMilli()
    } catch (_: Exception) {
        try { java.time.LocalDateTime.parse(iso.take(19))
            .toInstant(java.time.ZoneOffset.UTC).toEpochMilli() } catch (_: Exception) { null }
    }
}
