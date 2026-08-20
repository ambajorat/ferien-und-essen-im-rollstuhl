package de.bajorat.barrierefreiunterwegs.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.JsonNull
import java.net.HttpURLConnection
import java.net.URL

/** Vorschläge einreichen (wie die iOS-App: anon-Key, return=minimal, RLS-Insert-Policy). */
object Supabase {
    // Anon-Keys sind öffentlich (stecken auch im iOS-Bundle); Schreibrechte regelt RLS.
    const val RESTAURANTS_ANON = BuildKeys.RESTAURANTS_ANON
    const val FERIEN_ANON = BuildKeys.FERIEN_ANON

    suspend fun vorschlag(baseUrl: String, anon: String, tabelle: String, felder: Map<String, String?>): Boolean =
        withContext(Dispatchers.IO) {
            try {
                val body = JsonObject(felder.mapValues { (_, v) ->
                    if (v.isNullOrBlank()) JsonNull else JsonPrimitive(v)
                }).toString()
                val conn = URL("$baseUrl/rest/v1/$tabelle").openConnection() as HttpURLConnection
                conn.requestMethod = "POST"
                conn.doOutput = true
                conn.connectTimeout = 15000; conn.readTimeout = 20000
                conn.setRequestProperty("apikey", anon)
                conn.setRequestProperty("Authorization", "Bearer $anon")
                conn.setRequestProperty("Content-Type", "application/json")
                conn.setRequestProperty("Prefer", "return=minimal")
                conn.outputStream.use { it.write(body.toByteArray()) }
                conn.responseCode in 200..299
            } catch (_: Exception) { false }
        }
}
