package de.bajorat.barrierefreiunterwegs.data

import android.content.Context
import android.location.Geocoder
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.Locale

/* Dieselben Feeds wie die iOS-App (GitHub Pages). Muster: Netz zuerst,
   bei Fehler die letzte heruntergeladene Kopie – nach dem ersten Start
   funktioniert alles offline. */
object AppConfig {
    const val HAMBURG = "https://restaurants.ploetzlich-querschnitt.de/hamburg.json"
    const val RESTAURANTS = "https://restaurants.ploetzlich-querschnitt.de/barrierefreie-restaurants.json"
    const val UNTERKUENFTE = "https://ferienhaeuser.ploetzlich-querschnitt.de/unterkuenfte.json"
    const val ORTE = "https://ferienhaeuser.ploetzlich-querschnitt.de/barrierefreie-orte.json"
    const val WEBSITE = "https://ploetzlich-querschnitt.de"
    const val APK_URL = "https://restaurants.ploetzlich-querschnitt.de/downloads/barrierefrei-unterwegs.apk"
    const val KONTAKT = "b@jorat.de"
    // Supabase (nur Vorschläge einreichen; anon-Keys wie in der iOS-App)
    const val SB_RESTAURANTS_URL = "https://kkbkwsqbvjlhigperygi.supabase.co"
    const val SB_FERIEN_URL = "https://rtioudsicbzlhmwdxdtz.supabase.co"
}

class Feeds(private val context: Context) {
    private val json = Json { ignoreUnknownKeys = true; isLenient = true }
    @Volatile private var restaurantsAlle: List<Restaurant>? = null
    @Volatile private var hamburgKuratiert: List<Restaurant>? = null
    @Volatile private var unterkuenfteAlle: List<Unterkunft>? = null
    @Volatile private var orteAlle: List<BarriereOrt>? = null

    private suspend fun lade(url: String, cacheName: String): String? = withContext(Dispatchers.IO) {
        val cache = File(context.cacheDir, cacheName)
        try {
            val conn = URL(url).openConnection() as HttpURLConnection
            conn.connectTimeout = 15000; conn.readTimeout = 60000
            conn.setRequestProperty("Accept-Encoding", "gzip")
            conn.setRequestProperty("User-Agent", "BarrierefreiUnterwegs-Android/1.0")
            val stream = if (conn.contentEncoding == "gzip")
                java.util.zip.GZIPInputStream(conn.inputStream) else conn.inputStream
            val text = stream.bufferedReader().readText()
            if (conn.responseCode == 200 && text.trimStart().startsWith("[")) {
                cache.writeText(text)
                return@withContext text
            }
        } catch (_: Exception) { }
        if (cache.exists()) cache.readText() else null      // Offline-Fallback
    }

    suspend fun restaurants(): List<Restaurant> {
        restaurantsAlle?.let { return it }
        val t = lade(AppConfig.RESTAURANTS, "restaurants.json") ?: return emptyList()
        return withContext(Dispatchers.Default) {
            json.decodeFromString<List<Restaurant>>(t).also { restaurantsAlle = it }
        }
    }

    suspend fun hamburg(): List<Restaurant> {
        hamburgKuratiert?.let { return it }
        val t = lade(AppConfig.HAMBURG, "hamburg.json") ?: return emptyList()
        return json.decodeFromString<List<Restaurant>>(t).also { hamburgKuratiert = it }
    }

    suspend fun unterkuenfte(): List<Unterkunft> {
        unterkuenfteAlle?.let { return it }
        val t = lade(AppConfig.UNTERKUENFTE, "unterkuenfte.json") ?: return emptyList()
        return withContext(Dispatchers.Default) {
            json.decodeFromString<List<Unterkunft>>(t).also { unterkuenfteAlle = it }
        }
    }

    suspend fun orte(): List<BarriereOrt> {
        orteAlle?.let { return it }
        val t = lade(AppConfig.ORTE, "orte.json") ?: return emptyList()
        return withContext(Dispatchers.Default) {
            json.decodeFromString<List<BarriereOrt>>(t).also { orteAlle = it }
        }
    }
}

/* Ort/Adresse → Koordinate: Android-Geocoder zuerst, Nominatim als Fallback
   (gleiches Muster wie der iOS-Geocoder). */
suspend fun geocode(context: Context, text: String): Pair<Double, Double>? = withContext(Dispatchers.IO) {
    val q = text.trim()
    if (q.isEmpty()) return@withContext null
    try {
        @Suppress("DEPRECATION")
        val treffer = Geocoder(context, Locale.GERMAN).getFromLocationName(q, 1)
        treffer?.firstOrNull()?.let { return@withContext it.latitude to it.longitude }
    } catch (_: Exception) { }
    try {
        val url = "https://nominatim.openstreetmap.org/search?format=json&limit=1&accept-language=de&q=" +
            URLEncoder.encode(q, "UTF-8")
        val conn = URL(url).openConnection() as HttpURLConnection
        conn.connectTimeout = 10000; conn.readTimeout = 15000
        conn.setRequestProperty("User-Agent", "BarrierefreiUnterwegs-Android/1.0 (ploetzlich-querschnitt.de)")
        val arr = Json.parseToJsonElement(conn.inputStream.bufferedReader().readText()) as JsonArray
        arr.firstOrNull()?.jsonObject?.let {
            return@withContext it["lat"]!!.jsonPrimitive.content.toDouble() to
                it["lon"]!!.jsonPrimitive.content.toDouble()
        }
    } catch (_: Exception) { }
    null
}

/* Umgekehrt: Koordinate → Ortsname (für das Essen-Feld beim Start). */
suspend fun ortsname(context: Context, lat: Double, lon: Double): String? = withContext(Dispatchers.IO) {
    try {
        @Suppress("DEPRECATION")
        Geocoder(context, Locale.GERMAN).getFromLocation(lat, lon, 1)
            ?.firstOrNull()?.let { it.locality ?: it.subAdminArea }
    } catch (_: Exception) { null }
}
