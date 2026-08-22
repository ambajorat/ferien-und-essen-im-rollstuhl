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
    var ziel by rememberSaveable { mutableStateOf("") }
    var sucht by remember { mutableStateOf(false) }
    var zielKoord by remember { mutableStateOf<Pair<Double, Double>?>(null) }
    var eigenerStandort by remember { mutableStateOf(standort) }
    var schwelle by rememberSaveable { mutableIntStateOf(0) }
    var nurGeeignete by rememberSaveable { mutableStateOf(true) }
    var nurHaustier by rememberSaveable { mutableStateOf(false) }
    var typ by rememberSaveable { mutableStateOf("") }               // "" = alle
    var minPersonen by rememberSaveable { mutableIntStateOf(0) }
    var maxFahrzeitMin by rememberSaveable { mutableIntStateOf(0) }  // 0 = aus
    var suchtext by rememberSaveable { mutableStateOf("") }
    var alle by remember { mutableStateOf<List<Unterkunft>>(emptyList()) }
    var detail by remember { mutableStateOf<Unterkunft?>(null) }
    val merk = remember { Merkliste.get(context) }
    var nurGemerkte by rememberSaveable { mutableStateOf(false) }

    LaunchedEffect(Unit) {
        if (alle.isEmpty()) alle = feeds.unterkuenfte()
        if (eigenerStandort == null) eigenerStandort = onStandortAnfordern()
    }

    val bezug = zielKoord ?: eigenerStandort

    Column(Modifier.fillMaxSize().tastaturSchliessenBeiTipp().padding(horizontal = 16.dp)) {
        Text("Ferien im Rollstuhl", fontSize = 28.sp, fontWeight = FontWeight.Bold,
            modifier = Modifier.padding(vertical = 12.dp))
        OrtSuchFeld(ziel, { ziel = it }, "Zielort (z. B. Ostsee, Hamburg)", sucht,
            onSuchen = { scope.sicher(context) { sucht = true; zielKoord = geocode(context, ziel); sucht = false } },
            onStandort = {
                scope.sicher(context) {
                    sucht = true; ziel = ""; zielKoord = null
                    eigenerStandort = onStandortAnfordern(); sucht = false
                }
            })
        Text(
            when {
                zielKoord != null -> "Nächste zu „$ziel“ zuerst"
                bezug != null -> "Alle Unterkünfte – nächste zu deinem Standort zuerst"
                else -> "Alle Unterkünfte – Zielort eingeben für Fahrzeiten"
            },
            color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp,
            modifier = Modifier.padding(top = 4.dp))
        Spacer(Modifier.height(6.dp))
        ScoreFilterChips(schwelle) { schwelle = it }
        Spacer(Modifier.height(6.dp))
        ChipZeile {
            if (merk.unterkuenfte.value.isNotEmpty() || nurGemerkte)
                FilterChip(selected = nurGemerkte, onClick = { nurGemerkte = !nurGemerkte },
                    label = { Text(if (nurGemerkte) "♥ Gemerkt" else "♡ Gemerkt") })
            MenuChip(if (typ.isEmpty()) "Typ" else typLabel(typ), typ.isNotEmpty(), listOf(
                "Alle Typen" to { typ = "" },
                "Ferienhäuser" to { typ = "ferienhaus" },
                "Ferienwohnungen" to { typ = "ferienwohnung" },
                "Hotels" to { typ = "hotel" },
                "Sonstiges" to { typ = "sonstiges" }))
            MenuChip(if (minPersonen == 0) "Personen" else "$minPersonen+ Pers.", minPersonen != 0,
                listOf("egal" to { minPersonen = 0 }) + listOf(2, 4, 6, 8).map { n -> "$n+ Personen" to { minPersonen = n } })
            MenuChip(if (maxFahrzeitMin == 0) "Fahrzeit" else "≤ ${maxFahrzeitMin / 60} h", maxFahrzeitMin != 0,
                listOf("egal" to { maxFahrzeitMin = 0 }) + listOf(2, 3, 4, 6).map { h -> "≤ $h h" to { maxFahrzeitMin = h * 60 } })
            FilterChip(selected = nurGeeignete, onClick = { nurGeeignete = !nurGeeignete },
                label = { Text("Geeignet") })
            FilterChip(selected = nurHaustier, onClick = { nurHaustier = !nurHaustier },
                label = { Text("Haustier") })
        }
        Spacer(Modifier.height(6.dp))
        BestandSucheFeld(suchtext, { suchtext = it })
        Spacer(Modifier.height(4.dp))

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

        LazyColumn {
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
