package de.bajorat.barrierefreiunterwegs.data

import android.content.Context
import androidx.compose.runtime.mutableStateOf
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/** Merkliste wie iOS: Restaurants komplett gespeichert (ortsunabhängig abrufbar),
 *  Unterkünfte per URL. SharedPreferences, kein Konto. */
class Merkliste(context: Context) {
    private val prefs = context.getSharedPreferences("merkliste", Context.MODE_PRIVATE)
    private val json = Json { ignoreUnknownKeys = true }

    val restaurants = mutableStateOf<List<Restaurant>>(
        runCatching { json.decodeFromString<List<Restaurant>>(prefs.getString("restaurants", "[]")!!) }.getOrDefault(emptyList()))
    val unterkuenfte = mutableStateOf<Set<String>>(prefs.getStringSet("unterkuenfte", emptySet())!!.toSet())

    fun istGemerkt(r: Restaurant) = restaurants.value.any { it.id == r.id }
    fun istGemerkt(u: Unterkunft) = u.url in unterkuenfte.value
    val istLeer get() = restaurants.value.isEmpty() && unterkuenfte.value.isEmpty()

    fun umschalten(r: Restaurant) {
        restaurants.value = if (istGemerkt(r)) restaurants.value.filter { it.id != r.id } else listOf(r) + restaurants.value
        prefs.edit().putString("restaurants", json.encodeToString(restaurants.value)).apply()
    }

    fun umschalten(u: Unterkunft) {
        unterkuenfte.value = if (istGemerkt(u)) unterkuenfte.value - u.url else unterkuenfte.value + u.url
        prefs.edit().putStringSet("unterkuenfte", unterkuenfte.value).apply()
    }

    companion object {
        @Volatile private var instanz: Merkliste? = null
        fun get(context: Context) = instanz ?: synchronized(this) {
            instanz ?: Merkliste(context.applicationContext).also { instanz = it }
        }
    }
}
