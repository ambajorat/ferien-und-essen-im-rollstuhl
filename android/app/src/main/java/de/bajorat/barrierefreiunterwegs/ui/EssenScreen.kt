package de.bajorat.barrierefreiunterwegs.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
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
    val merk = remember { Merkliste.get(context) }
    var nurGemerkte by rememberSaveable { mutableStateOf(false) }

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

    Column(Modifier.fillMaxSize().tastaturSchliessenBeiTipp().padding(horizontal = 16.dp)) {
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
        if (merk.restaurants.value.isNotEmpty() || nurGemerkte) {
            Spacer(Modifier.height(6.dp))
            ChipZeile {
                FilterChip(selected = nurGemerkte, onClick = { nurGemerkte = !nurGemerkte },
                    label = { Text(if (nurGemerkte) "♥ Gemerkt" else "♡ Gemerkt") })
            }
        }
        Spacer(Modifier.height(8.dp))
        AnsichtUmschalter(zeigeKarte) { zeigeKarte = it }
        Spacer(Modifier.height(8.dp))

        val q = suchtext.trim()
        // Namenssuche über den GESAMTEN Bestand (bundesweit), nicht nur den Umkreis.
        val basis = when {
            nurGemerkte -> merk.restaurants.value
            q.isNotEmpty() -> feeds.bestandKomplett.ifEmpty { liste }
            else -> liste
        }
        val bezug = zentrum ?: standort
        val gefiltert = basis
            .filter { nurGemerkte || q.isNotEmpty() || schwelle == 0 || (it.score ?: 0.0) >= schwelle }
            .filter {
                q.isEmpty() || it.name.contains(q, true)
                    || (q.length >= 4 && ((it.district ?: "").contains(q, true) || it.stadt.contains(q, true)))
            }
            .sortedWith(compareBy { r ->
                bezug?.let { haversineM(it.first, it.second, r.lat, r.lon) } ?: -(r.score ?: 0.0)
            })
            .take(if (q.isNotEmpty()) 200 else Int.MAX_VALUE)

        if (!geladen && !nurGemerkte && q.isEmpty()) {
            LeerHinweis("Wo möchtest du essen?",
                "Stadt oder Adresse eingeben – oder tippe auf den Standort-Pfeil im Suchfeld.")
        } else if (zeigeKarte) {
            zentrum?.let { z ->
                OsmKarte(gefiltert.map { KartenPunkt(it.lat, it.lon, it.name, it.istGruen) }, z.first, z.second)
            }
        } else {
            BestandSucheFeld(suchtext, { suchtext = it }, "Restaurant suchen – Name, bundesweit")
            Spacer(Modifier.height(4.dp))
            LazyColumn {
                items(gefiltert, key = { it.id }) { r ->
                    RestaurantZeile(r, bezug) { detail = r }
                    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                }
                if (gefiltert.isEmpty()) item {
                    Text("Keine Treffer im Umkreis.", color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(24.dp))
                }
            }
        }
    }

    detail?.let { r -> RestaurantDetailSheet(r, merk) { detail = null } }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RestaurantDetailSheet(r: Restaurant, merk: Merkliste, onClose: () -> Unit) {
    val ctx = LocalContext.current
    ModalBottomSheet(onDismissRequest = onClose) {
        Column(Modifier.padding(horizontal = 20.dp).padding(bottom = 32.dp)
            .verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                ScoreBadge(r.score)
                Column(Modifier.weight(1f)) {
                    Text(r.name, fontSize = 20.sp, fontWeight = FontWeight.Bold)
                    Text(listOfNotNull(r.district, r.adresse, r.quelleLabel).joinToString(" · "),
                        fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                IconButton(onClick = { merk.umschalten(r) }) {
                    Text(if (merk.istGemerkt(r)) "♥" else "♡", fontSize = 24.sp,
                        color = if (merk.istGemerkt(r)) androidx.compose.ui.graphics.Color.Red else appAkzent())
                }
            }
            Text("WC: ${wcText(r.wc)} · Zugang: ${zugangText(r.zugang)}")
            r.notiz?.let { Text(it, fontSize = 14.sp) }
            r.oeffnungszeiten?.let { oz ->
                r.offenJetzt?.let { offen ->
                    Text(if (offen) "✓ Jetzt geöffnet" else "✗ Jetzt geschlossen",
                        color = if (offen) Gruen else Orange, fontWeight = FontWeight.SemiBold)
                }
                Text(Oeffnungszeiten.lesbar(oz), fontSize = 14.sp)
            }
            Button(onClick = { Standort.route(ctx, r.lat, r.lon, r.name) }, modifier = Modifier.fillMaxWidth()) { Text("Route") }
            HorizontalDivider()
            BelegeBereich(BelegArt.RESTAURANT, r.id, r.name)
        }
    }
}

private fun wcText(w: String) = when (w) { "barrierefrei" -> "barrierefrei"; "eingeschraenkt" -> "eingeschränkt"; "nein" -> "nicht erreichbar"; else -> "unbekannt" }
private fun zugangText(z: String) = when (z) { "stufenlos" -> "stufenlos"; "eingeschraenkt" -> "eingeschränkt"; "nein" -> "nicht möglich"; else -> "unbekannt" }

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
                r.offenJetzt?.let { offen ->
                    Text(if (offen) "geöffnet" else "geschlossen", fontSize = 14.sp,
                        color = if (offen) Gruen else Orange)
                }
            }
        }
        if (Merkliste.get(LocalContext.current).istGemerkt(r))
            Text("♥", color = androidx.compose.ui.graphics.Color.Red, fontSize = 13.sp)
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
