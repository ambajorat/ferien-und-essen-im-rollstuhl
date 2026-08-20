package de.bajorat.barrierefreiunterwegs.ui

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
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
    var suchtext by rememberSaveable { mutableStateOf("") }
    var alle by remember { mutableStateOf<List<Unterkunft>>(emptyList()) }
    var detail by remember { mutableStateOf<Unterkunft?>(null) }

    LaunchedEffect(Unit) {
        if (alle.isEmpty()) alle = feeds.unterkuenfte()
        if (eigenerStandort == null) eigenerStandort = onStandortAnfordern()
    }

    val bezug = zielKoord ?: eigenerStandort

    Column(Modifier.fillMaxSize().padding(horizontal = 16.dp)) {
        Text("Ferien im Rollstuhl", fontSize = 28.sp, fontWeight = FontWeight.Bold,
            modifier = Modifier.padding(vertical = 12.dp))
        OrtSuchFeld(ziel, { ziel = it }, "Zielort (z. B. Ostsee, Hamburg)", sucht,
            onSuchen = { scope.launch { sucht = true; zielKoord = geocode(context, ziel); sucht = false } },
            onStandort = {
                scope.launch {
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
            FilterChip(selected = nurGeeignete, onClick = { nurGeeignete = !nurGeeignete },
                label = { Text("Geeignet") })
            FilterChip(selected = nurHaustier, onClick = { nurHaustier = !nurHaustier },
                label = { Text("Haustier") })
        }
        Spacer(Modifier.height(6.dp))
        BestandSucheFeld(suchtext) { suchtext = it }
        Spacer(Modifier.height(4.dp))

        val gefiltert = alle
            .filter { !nurGeeignete || it.geeignet }
            .filter { schwelle == 0 || (it.score ?: 0.0) >= schwelle }
            .filter { !nurHaustier || it.haustier == "ja" }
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

    detail?.let { u ->
        val ctx = LocalContext.current
        AlertDialog(
            onDismissRequest = { detail = null },
            title = { Text(u.titel) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(listOfNotNull(u.region, u.typ, u.personen_max?.let { "$it Pers." }).joinToString(" · "))
                    u.begruendung?.let { Text(it) }
                    u.highlights?.let { Text(it, fontSize = 13.sp) }
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(u.url))); detail = null
                }) { Text("Zum Inserat") }
            },
            dismissButton = { TextButton(onClick = { detail = null }) { Text("Schließen") } },
        )
    }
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
            }
        }
    }
}
