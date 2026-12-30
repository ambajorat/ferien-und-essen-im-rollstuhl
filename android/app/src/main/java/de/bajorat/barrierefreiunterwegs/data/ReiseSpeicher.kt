package de.bajorat.barrierefreiunterwegs.data

import android.content.Context
import androidx.compose.runtime.mutableStateOf
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/** Start und Ziel ohne Datum. Hin und zurück sind zwei Strecken. */
@Serializable
data class Strecke(val von: ReiseOrt, val nach: ReiseOrt) {
    val id: String get() = "${von.id}|${nach.id}"
}

/** Gespeichert wird nur, welche Verbindung es ist. Fahrplan und Aufzüge werden beim
 *  Öffnen neu abgefragt, damit nie ein alter Stand grün ist. */
@Serializable
data class GemerkteReise(
    val suche: ReiseSuche,
    val abfahrt: Long,                    // laut Fahrplan, ohne Verspätung
    val ankunft: Long,
    val linien: List<String>,
    val verbindungsId: String? = null,
    /** Vom Nutzer bestätigt: Einstiegshilfe für diese Verbindung ist angemeldet (seit). */
    val hilfeAngemeldet: Long? = null,
    /** Auftragsnummer oder Treffpunkt, frei eingetragen. */
    val hilfeNotiz: String? = null,
) {
    val id: String get() = "${suche.von.id}|${suche.nach.id}|$abfahrt|${linien.joinToString(",")}"
    fun passt(reise: Reise) = reise.geplanteAbfahrt == abfahrt && reise.linien == linien

    companion object {
        fun aus(r: Reise) = GemerkteReise(r.suche, r.geplanteAbfahrt, r.ankunft, r.linien, r.verbindungsId)
    }
}

/** Gemerkte Reisen, Strecken und Bahnhöfe. Bleiben nur auf dem Gerät. */
class ReiseSpeicher(context: Context) {
    private val prefs = context.getSharedPreferences("reise", Context.MODE_PRIVATE)
    private val json = Json { ignoreUnknownKeys = true }

    val orte = mutableStateOf(lade<ReiseOrt>("orte"))
    val strecken = mutableStateOf(lade<Strecke>("strecken"))
    // Vergangene Reisen verschwinden einen Tag nach der Ankunft.
    val reisen = mutableStateOf(lade<GemerkteReise>("reisen")
        .filter { it.ankunft > System.currentTimeMillis() - 24 * 3_600_000L })

    fun istGemerkt(ort: ReiseOrt) = orte.value.any { it.id == ort.id }
    fun umschalten(ort: ReiseOrt) {
        orte.value = if (istGemerkt(ort)) orte.value.filter { it.id != ort.id } else orte.value + ort
        speichere("orte", orte.value)
    }

    fun istGemerkt(s: Strecke) = strecken.value.any { it.id == s.id }
    fun umschalten(s: Strecke) {
        strecken.value = if (istGemerkt(s)) strecken.value.filter { it.id != s.id } else strecken.value + s
        speichere("strecken", strecken.value)
    }

    fun gemerkt(r: Reise): GemerkteReise? = GemerkteReise.aus(r).id.let { id -> reisen.value.firstOrNull { it.id == id } }
    fun umschalten(r: Reise) {
        val neu = GemerkteReise.aus(r)
        setzeReisen(if (gemerkt(r) != null) reisen.value.filter { it.id != neu.id }
            else (reisen.value + neu).sortedBy { it.abfahrt })
    }
    fun entferne(r: GemerkteReise) = setzeReisen(reisen.value.filter { it.id != r.id })

    /** Bestätigt die Anmeldung der Einstiegshilfe und merkt die Reise dabei. */
    fun setzeHilfe(r: Reise, angemeldet: Boolean) {
        if (angemeldet && gemerkt(r) == null) umschalten(r)
        aendere(r) { it.copy(hilfeAngemeldet = if (angemeldet) System.currentTimeMillis() else null) }
    }
    fun setzeNotiz(r: Reise, text: String) = aendere(r) { it.copy(hilfeNotiz = text.ifEmpty { null }) }
    fun setzeVerbindungsId(r: Reise) {
        if (r.verbindungsId != null && gemerkt(r)?.verbindungsId != r.verbindungsId)
            aendere(r) { it.copy(verbindungsId = r.verbindungsId) }
    }

    private fun aendere(r: Reise, f: (GemerkteReise) -> GemerkteReise) {
        val id = GemerkteReise.aus(r).id
        setzeReisen(reisen.value.map { if (it.id == id) f(it) else it })
    }
    private fun setzeReisen(neu: List<GemerkteReise>) { reisen.value = neu; speichere("reisen", neu) }

    private inline fun <reified T> lade(schluessel: String): List<T> =
        runCatching { json.decodeFromString<List<T>>(prefs.getString(schluessel, "[]")!!) }.getOrDefault(emptyList())
    private inline fun <reified T> speichere(schluessel: String, liste: List<T>) =
        prefs.edit().putString(schluessel, json.encodeToString(liste)).apply()

    companion object {
        @Volatile private var instanz: ReiseSpeicher? = null
        fun get(context: Context) = instanz ?: synchronized(this) {
            instanz ?: ReiseSpeicher(context.applicationContext).also { instanz = it }
        }
    }
}
