package de.bajorat.barrierefreiunterwegs.ui

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.bajorat.barrierefreiunterwegs.data.*
import kotlinx.coroutines.launch

/* Ferien: Zielort (oder Standort) → Sortierung nach Fahrzeit; Filter wie iOS. */
@Composable
fun FerienScreen(feeds: Feeds, standort: Pair<Double, Double>?, onStandortAnfordern: suspend () -> Pair<Double, Double>?) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var ziel by rememberSaveable { mutableStateOf("") }        // gesetzter Zielort
    var eingabe by rememberSaveable { mutableStateOf("") }     // EIN Feld: Zielort ODER Unterkunftsname
    var zeigeFilter by remember { mutableStateOf(false) }
    var zeigeKarte by rememberSaveable { mutableStateOf(false) }
    var sucht by remember { mutableStateOf(false) }
    var zielKoord by remember { mutableStateOf<Pair<Double, Double>?>(null) }
    var eigenerStandort by remember { mutableStateOf(standort) }
    var schwelle by rememberSaveable { mutableIntStateOf(0) }
    var nurGeeignete by rememberSaveable { mutableStateOf(true) }
    var nurHaustier by rememberSaveable { mutableStateOf(false) }
    var typ by rememberSaveable { mutableStateOf("") }               // "" = alle
    var minPersonen by rememberSaveable { mutableIntStateOf(0) }
    var maxFahrzeitMin by rememberSaveable { mutableIntStateOf(0) }  // 0 = aus
    val suchtext = if (eingabe == ziel) "" else eingabe      // live Namenssuche, solange ≠ Zielort
    var alle by remember { mutableStateOf<List<Unterkunft>>(emptyList()) }
    var detail by remember { mutableStateOf<Unterkunft?>(null) }
    val merk = remember { Merkliste.get(context) }
    var nurGemerkte by rememberSaveable { mutableStateOf(false) }

    LaunchedEffect(Unit) {
        if (alle.isEmpty()) alle = feeds.unterkuenfte()
        if (eigenerStandort == null) eigenerStandort = onStandortAnfordern()
    }

    val bezug = zielKoord ?: eigenerStandort

    /** Eingabe ausdrücklich als Zielort behandeln (Fahrzeiten & Sortierung ab dort). */
    fun alsOrtSuchen() {
        val q = eingabe.trim()
        if (q.isEmpty()) return
        scope.sicher(context) {
            sucht = true
            val k = geocode(context, q)
            if (k != null) { ziel = q; eingabe = q; zielKoord = k }
            else android.widget.Toast.makeText(context, "Ort nicht gefunden – versuch es genauer (Ort/PLZ).", android.widget.Toast.LENGTH_SHORT).show()
            sucht = false
        }
    }

    /** Absenden: Unterkünfte mit diesem Namen → Namenssuche bleibt; sonst Zielort. */
    fun eingabeAbsenden() {
        val q = eingabe.trim()
        if (q.isEmpty()) return
        if (alle.any { it.titel.contains(q, true) }) return   // läuft bereits live
        alsOrtSuchen()
    }

    Column(Modifier.fillMaxSize().tastaturSchliessenBeiTipp().padding(horizontal = 16.dp)) {
        TitelZeile("Ferien im Rollstuhl", zeigeKarte) { zeigeKarte = it }
        EinheitsSuchFeld(eingabe, { eingabe = it }, "Zielort oder Unterkunft", sucht,
            onAbsenden = { eingabeAbsenden() },
            onStandort = {
                scope.sicher(context) {
                    sucht = true; ziel = ""; eingabe = ""; zielKoord = null
                    eigenerStandort = onStandortAnfordern(); sucht = false
                }
            },
            onLoeschen = { eingabe = ""; ziel = ""; zielKoord = null })
        Spacer(Modifier.height(8.dp))
        val aktiveFilter = listOf(schwelle > 0, typ.isNotEmpty(), minPersonen > 0,
            maxFahrzeitMin > 0, nurHaustier, !nurGeeignete).count { it }
        ChipZeile {
            // Merkliste ignoriert die Feinfilter → Knopf und aktive Chips dort ausblenden.
            if (!nurGemerkte) FilterKnopfChip(aktiveFilter) { zeigeFilter = true }
            if (merk.unterkuenfte.value.isNotEmpty() || nurGemerkte)
                FilterChip(selected = nurGemerkte, onClick = { nurGemerkte = !nurGemerkte },
                    label = { Text(if (nurGemerkte) "♥ Gemerkt" else "♡ Gemerkt") })
            // „Nur geeignete" ist Standard – als Chip sichtbar, damit klar ist, warum nicht alle erscheinen.
            if (nurGemerkte) Unit
            else if (nurGeeignete) AktivFilterChip("nur geeignete") { nurGeeignete = false }
            else AktivFilterChip("auch ungeeignete") { nurGeeignete = true }
            if (!nurGemerkte) {
                if (schwelle > 0) AktivFilterChip("ab $schwelle Punkten") { schwelle = 0 }
                if (typ.isNotEmpty()) AktivFilterChip(typLabel(typ)) { typ = "" }
                if (minPersonen > 0) AktivFilterChip("$minPersonen+ Personen") { minPersonen = 0 }
                if (maxFahrzeitMin > 0) AktivFilterChip("≤ ${maxFahrzeitMin / 60} h Fahrt") { maxFahrzeitMin = 0 }
                if (nurHaustier) AktivFilterChip("Haustier erlaubt") { nurHaustier = false }
            }
        }

        val gefiltert = alle
            .filter { !nurGemerkte || merk.istGemerkt(it) }
            .filter { nurGemerkte || !nurGeeignete || it.geeignet }
            .filter { schwelle == 0 || (it.score ?: 0.0) >= schwelle }
            .filter { !nurHaustier || it.haustier == "ja" }
            .filter { typ.isEmpty() || it.typ == typ }
            // Unbekannte Personenzahl nicht wegfiltern (wie iOS – sonst verschwinden ~84 %)
            .filter { minPersonen == 0 || (it.personen_max ?: 0) == 0 || (it.personen_max ?: 0) >= minPersonen }
            .filter { u ->
                maxFahrzeitMin == 0 ||
                    (bezug?.let { u.fahrzeitMinuten(it.first, it.second) } ?: Int.MAX_VALUE) <= maxFahrzeitMin
            }
            .filter {
                suchtext.isBlank() || it.titel.contains(suchtext, true)
                    || (it.region ?: "").contains(suchtext, true)
            }
            .sortedWith(compareBy { u ->
                bezug?.let { u.fahrzeitMinuten(it.first, it.second) ?: Int.MAX_VALUE }
                    ?: -((u.score ?: 0.0).toInt())
            })

        val treffer = if (gefiltert.size == 1) "1 Unterkunft" else "${gefiltert.size} Unterkünfte"
        when {
            nurGemerkte -> KontextZeile("Merkliste · ${gefiltert.size} gemerkt")
            suchtext.isNotBlank() -> KontextZeile("Name „${suchtext.trim()}“ · ${gefiltert.size} Treffer", "Als Ort suchen") { alsOrtSuchen() }
            zielKoord != null -> KontextZeile("Nächste zu „$ziel“ zuerst · $treffer")
            bezug != null -> KontextZeile("Nächste zu deinem Standort zuerst · $treffer")
            else -> KontextZeile("Zielort eingeben für Fahrzeiten · $treffer")
        }
        Spacer(Modifier.height(4.dp))

        if (zeigeFilter) FilterSheet(if (gefiltert.size == 1) "1 Unterkunft anzeigen" else "${gefiltert.size} Unterkünfte anzeigen",
            onZuruecksetzen = { schwelle = 0; typ = ""; minPersonen = 0; maxFahrzeitMin = 0; nurHaustier = false; nurGeeignete = true },
            onClose = { zeigeFilter = false }) {
            SchalterZeile("Nur rollstuhlgeeignete", nurGeeignete) { nurGeeignete = it }
            SchalterZeile("Haustier erlaubt", nurHaustier) { nurHaustier = it }
            SheetTitel("Mindestpunkte")
            PunkteAuswahl(schwelle) { schwelle = it }
            SheetHinweis("Bewertung von 10 – „6+“ = ab 6 Punkten")
            SheetTitel("Typ")
            SegmentAuswahl(listOf("alle" to "", "Haus" to "ferienhaus", "Wohnung" to "ferienwohnung", "Hotel" to "hotel", "Sonst." to "sonstiges"), typ) { typ = it }
            SheetTitel("Personen")
            SegmentAuswahl(listOf("egal" to 0, "2+" to 2, "4+" to 4, "6+" to 6, "8+" to 8), minPersonen) { minPersonen = it }
            if (bezug != null) {
                SheetTitel("Fahrzeit höchstens")
                SegmentAuswahl(listOf("egal" to 0, "2 h" to 120, "3 h" to 180, "4 h" to 240, "6 h" to 360), maxFahrzeitMin) { maxFahrzeitMin = it }
                SheetHinweis(if (zielKoord != null) "Ab „$ziel“" else "Ab deinem Standort")
            }
        }

        if (zeigeKarte) {
            val mitKoord = gefiltert.filter { it.lat != null && it.lon != null }
            val z = bezug ?: mitKoord.firstOrNull()?.let { it.lat!! to it.lon!! }
            if (z != null) OsmKarte(mitKoord.map { KartenPunkt(it.lat!!, it.lon!!, it.titel, it.geeignet) }, z.first, z.second, zoom = 7.0)
            else LeerHinweis("Keine Karte", "Keine Unterkunft mit Koordinate in der Auswahl.")
        } else LazyColumn {
            items(gefiltert, key = { it.url }) { u ->
                UnterkunftZeile(u, bezug) { detail = u }
                HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            }
            if (gefiltert.isEmpty()) item {
                Text(if (alle.isEmpty()) "Lade Unterkünfte …" else "Keine Treffer mit diesen Filtern.",
                    color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(24.dp))
            }
        }
    }

    detail?.let { u -> UnterkunftDetailSheet(u, merk) { detail = null } }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun UnterkunftDetailSheet(u: Unterkunft, merk: Merkliste, onClose: () -> Unit) {
    val ctx = LocalContext.current
    ModalBottomSheet(onDismissRequest = onClose) {
        Column(Modifier.padding(horizontal = 20.dp).padding(bottom = 32.dp)
            .verticalScroll(androidx.compose.foundation.rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                ScoreBadge(u.score)
                Text(u.titel, fontSize = 20.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                IconButton(onClick = { merk.umschalten(u) }) {
                    Text(if (merk.istGemerkt(u)) "♥" else "♡", fontSize = 24.sp,
                        color = if (merk.istGemerkt(u)) androidx.compose.ui.graphics.Color.Red else appAkzent())
                }
            }
            Text(listOfNotNull(u.region, u.typ, u.personen_max?.takeIf { it > 0 }?.let { "bis $it Pers." },
                if (u.haustier == "ja") "Haustier ok" else null).joinToString(" · "),
                fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
            u.begruendung?.let { Text(it, fontSize = 14.sp) }
            u.highlights?.let { Text(it, fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant) }
            Button(onClick = { ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(u.url))) },
                modifier = Modifier.fillMaxWidth()) { Text("Zum Inserat") }
            HorizontalDivider()
            BelegeBereich(BelegArt.UNTERKUNFT, "unterkunft:${u.url}", u.titel)
        }
    }
}

private fun typLabel(t: String) = when (t) {
    "ferienhaus" -> "Ferienhäuser"; "ferienwohnung" -> "Ferienwohnungen"
    "hotel" -> "Hotels"; else -> "Sonstiges"
}

@Composable
private fun UnterkunftZeile(u: Unterkunft, bezug: Pair<Double, Double>?, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        ScoreBadge(u.score)
        Column(Modifier.weight(1f)) {
            Text(u.titel, fontWeight = FontWeight.SemiBold, fontSize = 16.sp, maxLines = 2)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                u.region?.takeIf { it.isNotBlank() }?.let {
                    Text(it, color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 13.sp, maxLines = 1)
                }
                fahrzeitText(bezug?.let { u.fahrzeitMinuten(it.first, it.second) })?.let {
                    Text("🚗 $it", fontSize = 13.sp, color = appAkzent())
                }
                u.personen_max?.takeIf { it > 0 }?.let { Text("👥 $it", fontSize = 13.sp) }
                if (u.haustier == "ja") Text("🐾", fontSize = 13.sp)
                if (Merkliste.get(LocalContext.current).istGemerkt(u))
                    Text("♥", color = androidx.compose.ui.graphics.Color.Red, fontSize = 13.sp)
            }
        }
    }
}
