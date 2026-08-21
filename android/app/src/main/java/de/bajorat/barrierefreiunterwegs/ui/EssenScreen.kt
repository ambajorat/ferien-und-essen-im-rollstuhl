package de.bajorat.barrierefreiunterwegs.ui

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

/* Essen: Standort/Stadt/Adresse → Umkreis aus dem bundesweiten Feed; Hamburg
   zusätzlich kuratierte Liste (Dubletten raus). Sortierung nach Nähe. */
@Composable
fun EssenScreen(feeds: Feeds, standort: Pair<Double, Double>?, onStandortAnfordern: suspend () -> Pair<Double, Double>?) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var ort by rememberSaveable { mutableStateOf("") }
    var sucht by remember { mutableStateOf(false) }
    var zentrum by remember { mutableStateOf<Pair<Double, Double>?>(null) }
    var schwelle by rememberSaveable { mutableIntStateOf(0) }
    var suchtext by rememberSaveable { mutableStateOf("") }
    var zeigeKarte by rememberSaveable { mutableStateOf(false) }
    var liste by remember { mutableStateOf<List<Restaurant>>(emptyList()) }
    var geladen by remember { mutableStateOf(false) }
    var detail by remember { mutableStateOf<Restaurant?>(null) }

    suspend fun laden(um: Pair<Double, Double>) {
        zentrum = um
        val (lat, lon) = um
        val dLat = 0.055; val dLon = 0.085
        val alle = feeds.restaurants().filter {
            it.lat in (lat - dLat)..(lat + dLat) && it.lon in (lon - dLon)..(lon + dLon)
        }
        // Hamburg: kuratierte Einträge zuerst, ähnliche OSM-Dubletten raus (Name + <150 m)
        val kuratiert = if (haversineM(lat, lon, 53.55, 9.99) < 30000) feeds.hamburg() else emptyList()
        val osm = alle.filter { o ->
            kuratiert.none { k ->
                haversineM(k.lat, k.lon, o.lat, o.lon) < 150 &&
                    (k.name.contains(o.name, true) || o.name.contains(k.name, true))
            }
        }
        liste = kuratiert + osm
        geladen = true
    }

    LaunchedEffect(Unit) {
        if (!geladen && zentrum == null) {
            sucht = true
            onStandortAnfordern()?.let { pos ->
                ortsname(context, pos.first, pos.second)?.let { ort = it }
                laden(pos)
            }
            sucht = false
        }
    }

    Column(Modifier.fillMaxSize().padding(horizontal = 16.dp)) {
        Text("Essen im Rollstuhl", fontSize = 28.sp, fontWeight = FontWeight.Bold,
            modifier = Modifier.padding(vertical = 12.dp))
        OrtSuchFeld(ort, { ort = it }, "Stadt oder Adresse", sucht,
            onSuchen = {
                scope.sicher(context) {
                    sucht = true
                    geocode(context, ort)?.let { laden(it) }
                    sucht = false
                }
            },
            onStandort = {
                scope.sicher(context) {
                    sucht = true
                    onStandortAnfordern()?.let { pos ->
                        ortsname(context, pos.first, pos.second)?.let { ort = it }
                        laden(pos)
                    }
                    sucht = false
                }
            })
        Spacer(Modifier.height(8.dp))
        ScoreFilterChips(schwelle) { schwelle = it }
        Spacer(Modifier.height(8.dp))
        AnsichtUmschalter(zeigeKarte) { zeigeKarte = it }
        Spacer(Modifier.height(8.dp))

        val gefiltert = liste
            .filter { schwelle == 0 || (it.score ?: 0.0) >= schwelle }
            .filter {
                suchtext.isBlank() || it.name.contains(suchtext, true)
                    || (it.district ?: "").contains(suchtext, true)
            }
            .sortedWith(compareBy { r ->
                zentrum?.let { haversineM(it.first, it.second, r.lat, r.lon) } ?: -(r.score ?: 0.0)
            })

        if (!geladen) {
            LeerHinweis("Wo möchtest du essen?",
                "Stadt oder Adresse eingeben – oder tippe auf den Standort-Pfeil im Suchfeld.")
        } else if (zeigeKarte) {
            zentrum?.let { z ->
                OsmKarte(gefiltert.map { KartenPunkt(it.lat, it.lon, it.name, it.istGruen) }, z.first, z.second)
            }
        } else {
            BestandSucheFeld(suchtext) { suchtext = it }
            Spacer(Modifier.height(4.dp))
            LazyColumn {
                items(gefiltert, key = { it.id }) { r ->
                    RestaurantZeile(r, zentrum) { detail = r }
                    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                }
                if (gefiltert.isEmpty()) item {
                    Text("Keine Treffer im Umkreis.", color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(24.dp))
                }
            }
        }
    }

    detail?.let { r ->
        val ctx = LocalContext.current
        AlertDialog(
            onDismissRequest = { detail = null },
            title = { Text(r.name) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(listOfNotNull(r.district, r.adresse, r.quelleLabel).joinToString(" · "))
                    Text("WC: ${r.wc} · Zugang: ${r.zugang}")
                    r.notiz?.let { Text(it) }
                }
            },
            confirmButton = {
                TextButton(onClick = { Standort.route(ctx, r.lat, r.lon, r.name); detail = null }) { Text("Route") }
            },
            dismissButton = { TextButton(onClick = { detail = null }) { Text("Schließen") } },
        )
    }
}

@Composable
fun RestaurantZeile(r: Restaurant, zentrum: Pair<Double, Double>?, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        ScoreBadge(r.score)
        Column(Modifier.weight(1f)) {
            Text(r.name, fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(r.quelleLabel, color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 14.sp)
                zentrum?.let {
                    Text(entfernungText(haversineM(it.first, it.second, r.lat, r.lon)),
                        color = appAkzent(), fontSize = 14.sp)
                }
            }
        }
        Punkt(if (r.score == null) Grau else if (r.istGruen) Gruen else Rot)
    }
}

@Composable
fun AnsichtUmschalter(karte: Boolean, onChange: (Boolean) -> Unit) {
    SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
        SegmentedButton(selected = !karte, onClick = { onChange(false) },
            shape = SegmentedButtonDefaults.itemShape(0, 2)) { Text("Liste") }
        SegmentedButton(selected = karte, onClick = { onChange(true) },
            shape = SegmentedButtonDefaults.itemShape(1, 2)) { Text("Karte") }
    }
}

@Composable
fun LeerHinweis(titel: String, text: String) {
    Column(Modifier.fillMaxSize().padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center) {
        Text(titel, fontSize = 20.sp, fontWeight = FontWeight.SemiBold)
        Spacer(Modifier.height(8.dp))
        Text(text, color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = androidx.compose.ui.text.style.TextAlign.Center)
    }
}
