package de.bajorat.barrierefreiunterwegs.data

import android.content.Context
import androidx.compose.runtime.mutableStateOf
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/** Reine Favoritenliste für Bahnhöfe und einzelne Aufzüge.
 *  Lokal (SharedPreferences), kein Konto, keine Push-Benachrichtigungen
 *  (Push kommt später mit FCM als v2.1).
 */
class AufzugMerkliste(context: Context) {
    private val prefs = context.getSharedPreferences("aufzug-merkliste", Context.MODE_PRIVATE)
    private val json = Json { ignoreUnknownKeys = true }

    @Serializable
    data class Eintrag(
        val id: String,             // liftId ODER "station:<n>" ODER "name:<b>"
        val titel: String,
        val untertitel: String? = null,
        val liftId: String? = null,
        val stationNumber: Int? = null,
    )

    val eintraege = mutableStateOf<List<Eintrag>>(
        runCatching { json.decodeFromString<List<Eintrag>>(prefs.getString("eintraege", "[]")!!) }
            .getOrDefault(emptyList()))

    fun istGemerkt(id: String) = eintraege.value.any { it.id == id }

    private fun speichern() {
        prefs.edit().putString("eintraege", json.encodeToString(eintraege.value)).apply()
    }

    fun merkeAufzug(lift: AufzugApi.Aufzug) {
        if (istGemerkt(lift.id)) return
        eintraege.value = eintraege.value + Eintrag(
            id = lift.id,
            titel = lift.station_name ?: "Bahnhof ${lift.station_number ?: "?"}",
            untertitel = lift.description,
            liftId = lift.id,
            stationNumber = null,
        )
        speichern()
    }

    fun merkeBahnhof(treffer: AufzugApi.BahnhofTreffer) {
        val id = treffer.station_number?.let { "station:$it" } ?: "name:${treffer.name}"
        if (istGemerkt(id)) return
        eintraege.value = eintraege.value + Eintrag(
            id = id, titel = treffer.name, untertitel = null,
            liftId = null, stationNumber = treffer.station_number,
        )
        speichern()
    }

    fun merkeBahnhofNaehe(nahe: AufzugApi.BahnhofNaehe) {
        val id = nahe.station_number?.let { "station:$it" } ?: "name:${nahe.name}"
        if (istGemerkt(id)) return
        eintraege.value = eintraege.value + Eintrag(
            id = id, titel = nahe.name, untertitel = null,
            liftId = null, stationNumber = nahe.station_number,
        )
        speichern()
    }

    fun entferne(id: String) {
        eintraege.value = eintraege.value.filter { it.id != id }
        speichern()
    }

    companion object {
        @Volatile private var instanz: AufzugMerkliste? = null
        fun get(context: Context) = instanz ?: synchronized(this) {
            instanz ?: AufzugMerkliste(context.applicationContext).also { instanz = it }
        }
    }
}
