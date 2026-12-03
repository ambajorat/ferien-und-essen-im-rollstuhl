package de.bajorat.barrierefreiunterwegs.data

import java.util.Calendar

/** Port von iOS `Oeffnungszeiten.swift`: OSM-opening_hours lesbar machen
 *  („Mo–Fr 12–16 Uhr · So geschlossen“) und „gerade geöffnet?“ für gängige Formate. */
object Oeffnungszeiten {
    private val tage = listOf("Mo" to "Mo", "Tu" to "Di", "We" to "Mi", "Th" to "Do", "Fr" to "Fr", "Sa" to "Sa", "Su" to "So", "PH" to "Feiertag")
    private val tagIndex = mapOf("Mo" to 0, "Tu" to 1, "We" to 2, "Th" to 3, "Fr" to 4, "Sa" to 5, "Su" to 6)

    fun istZeitangabe(s: String) = s == "24/7" || Regex("""\d{1,2}:\d{2}""").containsMatchIn(s)
        || Regex("""^(Mo|Tu|We|Th|Fr|Sa|Su|PH)\b""").containsMatchIn(s)

    private val monate = listOf("Jan" to "Jan.", "Feb" to "Feb.", "Mar" to "März", "Apr" to "Apr.", "May" to "Mai",
        "Jun" to "Juni", "Jul" to "Juli", "Aug" to "Aug.", "Sep" to "Sept.", "Oct" to "Okt.", "Nov" to "Nov.", "Dec" to "Dez.")

    fun lesbar(roh: String): String {
        val s = roh.trim()
        if (s == "24/7") return "rund um die Uhr"
        var t = s
        // „Dec 24" → „24. Dez.", dann einzelne Monatsnamen
        monate.forEach { (en, de) ->
            t = t.replace(Regex("""\b$en (\d{1,2})\b"""), "$1. $de")
            t = t.replace(Regex("""\b$en\b"""), de)
        }
        tage.forEach { (en, de) -> t = t.replace(Regex("""\b$en\b"""), de) }
        t = t.replace(Regex("""\boff\b"""), "geschlossen").replace(Regex("""\bclosed\b"""), "geschlossen")
        t = t.replace(Regex("""(\d{1,2}):(\d{2})-(\d{1,2}):(\d{2})"""), "$1:$2–$3:$4")
        t = t.replace(":00", "")
        t = t.replace(Regex("""\b0(\d)"""), "$1")
        t = t.replace(Regex("""(\d)–(\d{1,2}(?::\d{2})?)(?![\d:])"""), "$1–$2 Uhr")
        t = t.replace("-", "–").replace(";", " ·")
        return t.replace(",", ", ").replace("  ", " ")
    }

    /** true/false bei auswertbaren Formaten, sonst null. */
    fun offen(roh: String, jetzt: Calendar = Calendar.getInstance()): Boolean? {
        val s = roh.trim()
        if (s == "24/7") return true
        val wt = (jetzt.get(Calendar.DAY_OF_WEEK) + 5) % 7            // Mo=0 … So=6
        val minuten = jetzt.get(Calendar.HOUR_OF_DAY) * 60 + jetzt.get(Calendar.MINUTE)
        var ergebnis: Boolean? = null
        var verstanden = false
        for (regel in s.split(";").map { it.trim() }.filter { it.isNotEmpty() }) {
            if (regel.startsWith("PH")) continue
            val (tageSet, zeiten, geschlossen) = parse(regel) ?: return null
            verstanden = true
            if (wt !in tageSet) continue
            ergebnis = if (geschlossen) false else zeiten.any { minuten in it }
        }
        return if (verstanden) (ergebnis ?: false) else null
    }

    private data class Regel(val tage: Set<Int>, val zeiten: List<IntRange>, val geschlossen: Boolean)

    private fun parse(regel: String): Regel? {
        var tageSet = mutableSetOf<Int>()
        var rest = regel
        val m = Regex("""^([A-Za-z]{2}(-[A-Za-z]{2})?)(,[A-Za-z]{2}(-[A-Za-z]{2})?)*""").find(rest)
        if (m != null && m.value.isNotEmpty()) {
            rest = rest.substring(m.range.last + 1).trim()
            for (teil in m.value.split(",")) {
                val g = teil.split("-")
                val a = tagIndex[g[0]] ?: return null
                val b = if (g.size > 1) (tagIndex[g[1]] ?: return null) else a
                if (a <= b) tageSet.addAll(a..b) else { tageSet.addAll(a..6); tageSet.addAll(0..b) }
            }
        } else tageSet = (0..6).toMutableSet()
        if (rest == "off" || rest == "closed") return Regel(tageSet, emptyList(), true)
        val fenster = mutableListOf<IntRange>()
        for (z in rest.split(",").map { it.trim() }) {
            val p = z.split("-")
            if (p.size != 2) return null
            val von = minuten(p[0]) ?: return null
            val bis = minuten(p[1]) ?: return null
            if (bis > von) fenster += von until bis else { fenster += von until 1440; fenster += 0 until bis }
        }
        if (fenster.isEmpty()) return null
        return Regel(tageSet, fenster, false)
    }

    private fun minuten(hhmm: String): Int? {
        val p = hhmm.split(":").mapNotNull { it.toIntOrNull() }
        if (p.size != 2 || p[0] !in 0..24 || p[1] !in 0..59) return null
        return p[0] * 60 + p[1]
    }
}
