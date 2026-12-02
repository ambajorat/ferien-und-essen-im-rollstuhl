package de.bajorat.barrierefreiunterwegs.data

import android.content.Context
import android.location.Geocoder
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.decodeFromStream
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
    const val SPORT = "https://ferienhaeuser.ploetzlich-querschnitt.de/barrierefreie-sport.json"
    const val WEBSITE = "https://barrierefrei-unterwegs.info"
    const val APK_URL = "https://restaurants.ploetzlich-querschnitt.de/downloads/barrierefrei-unterwegs.apk"
    const val KONTAKT = "b@jorat.de"
    // Supabase (nur Vorschläge einreichen; anon-Keys wie in der iOS-App)
    const val SB_RESTAURANTS_URL = "https://kkbkwsqbvjlhigperygi.supabase.co"
    const val SB_FERIEN_URL = "https://rtioudsicbzlhmwdxdtz.supabase.co"
}

class Feeds(private val context: Context) {
    private val json = Json { ignoreUnknownKeys = true; isLenient = true; coerceInputValues = true }
    @Volatile private var restaurantsAlle: List<Restaurant>? = null
    @Volatile private var hamburgKuratiert: List<Restaurant>? = null
    @Volatile private var unterkuenfteAlle: List<Unterkunft>? = null
    @Volatile private var orteAlle: List<BarriereOrt>? = null

    /** Bereits geladener Bestand (synchron) – für die Namenssuche über alles. */
    val bestandKomplett: List<Restaurant> get() {
        val k = hamburgKuratiert ?: emptyList()
        // OSM-Dubletten der kuratierten Einträge raus (ähnlicher Name, < 150 m; nur Hamburg-Umkreis)
        return k + (restaurantsAlle ?: emptyList()).filter { o ->
            if (o.lat !in 53.39..53.74 || o.lon !in 9.73..10.33) true
            else k.none { c -> haversineM(c.lat, c.lon, o.lat, o.lon) < 150 &&
                (c.name.contains(o.name, true) || o.name.contains(c.name, true)) }
        }
    }

    /** Lädt den Feed in die Cache-Datei (Stream, kein Riesen-String) und liefert die Datei;
     *  bei Netzfehler die letzte Kopie. Dekodiert wird per Stream direkt aus der Datei –
     *  spart auf Handys mit kleinem Heap die Hälfte des Speichers (21-MB-Feed!). */
    private suspend fun ladeDatei(url: String, cacheName: String): File? = withContext(Dispatchers.IO) {
        val cache = File(context.cacheDir, cacheName)
        val tmp = File(context.cacheDir, "$cacheName.tmp")
        try {
            val conn = URL(url).openConnection() as HttpURLConnection
            conn.connectTimeout = 15000; conn.readTimeout = 60000
            conn.setRequestProperty("Accept-Encoding", "gzip")
            conn.setRequestProperty("User-Agent", "BarrierefreiUnterwegs-Android/1.0")
            if (conn.responseCode == 200) {
                val stream = if (conn.contentEncoding == "gzip")
                    java.util.zip.GZIPInputStream(conn.inputStream) else conn.inputStream
                stream.use { s -> tmp.outputStream().use { s.copyTo(it) } }
                // Plausibilität: JSON-Array und nicht winzig → erst dann Cache ersetzen
                if (tmp.length() > 1000 && tmp.inputStream().use { it.read() } == '['.code) {
                    tmp.renameTo(cache)
                    return@withContext cache
                }
            }
        } catch (_: Exception) { }
        tmp.delete()
        if (cache.exists()) cache else null          // Offline-Fallback
    }

    @OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
    private inline fun <reified T> dekodiere(datei: File): List<T> =
        datei.inputStream().buffered(1 shl 16).use { json.decodeFromStream<List<T>>(it) }

    suspend fun restaurants(): List<Restaurant> {
        restaurantsAlle?.let { return it }
        val f = ladeDatei(AppConfig.RESTAURANTS, "restaurants.json") ?: return emptyList()
        return withContext(Dispatchers.Default) { dekodiere<Restaurant>(f).also { restaurantsAlle = it } }
    }

    suspend fun hamburg(): List<Restaurant> {
        hamburgKuratiert?.let { return it }
        val f = ladeDatei(AppConfig.HAMBURG, "hamburg.json") ?: return emptyList()
        return withContext(Dispatchers.Default) { dekodiere<Restaurant>(f).also { hamburgKuratiert = it } }
    }

    suspend fun unterkuenfte(): List<Unterkunft> {
        unterkuenfteAlle?.let { return it }
        val f = ladeDatei(AppConfig.UNTERKUENFTE, "unterkuenfte.json") ?: return emptyList()
        return withContext(Dispatchers.Default) { dekodiere<Unterkunft>(f).also { unterkuenfteAlle = it } }
    }

    suspend fun orte(): List<BarriereOrt> {
        orteAlle?.let { return it }
        val f = ladeDatei(AppConfig.ORTE, "orte.json") ?: return emptyList()
        val s = ladeDatei(AppConfig.SPORT, "sport.json")   // optional (Sportstätten)
        return withContext(Dispatchers.Default) {
            val sport = s?.let { runCatching { dekodiere<BarriereOrt>(it) }.getOrDefault(emptyList()) } ?: emptyList()
            (dekodiere<BarriereOrt>(f) + sport).also { orteAlle = it }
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
