package de.bajorat.barrierefreiunterwegs.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.UUID

/** Nutzer-Belege (Detail + Fotos) – gleiche Supabase-Tabelle wie iOS (Restaurants-Projekt).
 *  Restaurants: key = Restaurant.id, Unterkünfte: key = "unterkunft:<url>". */
@Serializable
data class Beleg(
    val id: Long? = null,
    val restaurant_key: String,
    val kategorie: String = "sonstiges",
    val text: String? = null,
    val foto_urls: List<String>? = null,
    val einreicher: String? = null,
    val created_at: String? = null,
)

enum class BelegArt(val kategorien: List<Pair<String, String>>) {
    RESTAURANT(listOf("zugang" to "Zugang / Eingang", "wc" to "Barrierefreies WC",
        "platz" to "Platz / Rangieren", "sonstiges" to "Sonstiges")),
    UNTERKUNFT(listOf("zugang" to "Zugang / Wege", "bad" to "Bad & Dusche",
        "innen" to "Innenräume / Türbreiten", "sonstiges" to "Sonstiges"));
    fun label(k: String) = kategorien.firstOrNull { it.first == k }?.second ?: "Hinweis"
}

object Belege {
    private val json = Json { ignoreUnknownKeys = true }
    private val base = AppConfig.SB_RESTAURANTS_URL
    private val anon get() = BuildKeys.RESTAURANTS_ANON

    private fun verbinde(pfad: String, methode: String = "GET"): HttpURLConnection =
        (URL(base + pfad).openConnection() as HttpURLConnection).apply {
            requestMethod = methode
            connectTimeout = 15000; readTimeout = 30000
            setRequestProperty("apikey", anon)
            setRequestProperty("Authorization", "Bearer $anon")
        }

    /** Freigegebene Belege zu einem Schlüssel, neueste zuerst. */
    suspend fun laden(key: String): List<Beleg> = withContext(Dispatchers.IO) {
        runCatching {
            val q = "/rest/v1/belege?select=*&restaurant_key=eq." + URLEncoder.encode(key, "UTF-8") +
                "&freigegeben=eq.true&order=created_at.desc"
            verbinde(q).inputStream.bufferedReader().use { json.decodeFromString<List<Beleg>>(it.readText()) }
        }.getOrDefault(emptyList())
    }

    /** Foto in den öffentlichen Bucket „belege“ laden → öffentliche URL. */
    suspend fun fotoHochladen(jpeg: ByteArray): String? = withContext(Dispatchers.IO) {
        runCatching {
            val name = "${UUID.randomUUID()}.jpg"
            val c = verbinde("/storage/v1/object/belege/$name", "POST")
            c.doOutput = true
            c.setRequestProperty("Content-Type", "image/jpeg")
            c.outputStream.use { it.write(jpeg) }
            if (c.responseCode in 200..299) "$base/storage/v1/object/public/belege/$name" else null
        }.getOrNull()
    }

    /** Beleg einreichen (freigegeben = false, wird geprüft). */
    suspend fun senden(key: String, kategorie: String, text: String?, fotos: List<String>,
                       einreicher: String?, osmFreigabe: Boolean): Boolean = withContext(Dispatchers.IO) {
        runCatching {
            val body = JsonObject(mapOf(
                "restaurant_key" to JsonPrimitive(key),
                "kategorie" to JsonPrimitive(kategorie),
                "text" to (text?.takeIf { it.isNotBlank() }?.let { JsonPrimitive(it) } ?: JsonNull),
                "foto_urls" to (if (fotos.isEmpty()) JsonNull else JsonArray(fotos.map { JsonPrimitive(it) })),
                "einreicher" to (einreicher?.takeIf { it.isNotBlank() }?.let { JsonPrimitive(it) } ?: JsonNull),
                "osm_freigabe" to JsonPrimitive(osmFreigabe),
            )).toString()
            val c = verbinde("/rest/v1/belege", "POST")
            c.doOutput = true
            c.setRequestProperty("Content-Type", "application/json")
            c.setRequestProperty("Prefer", "return=minimal")
            c.outputStream.use { it.write(body.toByteArray()) }
            c.responseCode in 200..299
        }.getOrDefault(false)
    }
}
