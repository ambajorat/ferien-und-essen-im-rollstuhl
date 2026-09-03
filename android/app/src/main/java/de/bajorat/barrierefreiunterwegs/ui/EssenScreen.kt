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
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/* Essen: Standort/Stadt/Adresse → Umkreis aus dem bundesweiten Feed; Hamburg
   zusätzlich kuratierte Liste (Dubletten raus). Sortierung nach Nähe. */
@Composable
fun EssenScreen(feeds: Feeds, standort: Pair<Double, Double>?, onStandortAnfordern: suspend () -> Pair<Double, Double>?) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var ort by rememberSaveable { mutableStateOf("") }          // geladener Ort
    var eingabe by rememberSaveable { mutableStateOf("") }      // EIN Feld: Ort/Adresse ODER Name
    var sucht by remember { mutableStateOf(false) }
    var zentrum by remember { mutableStateOf<Pair<Double, Double>?>(null) }
    var schwelle by rememberSaveable { mutableIntStateOf(0) }
    var maxMeter by rememberSaveable { mutableIntStateOf(0) }   // Umkreis, 0 = aus
    var zeigeFilter by remember { mutableStateOf(false) }
    var zeigeKarte by rememberSaveable { mutableStateOf(false) }
    // Solange die Eingabe nicht dem geladenen Ort entspricht, läuft live die Namenssuche.
    val suchtext = if (eingabe == ort) "" else eingabe
    var liste by remember { mutableStateOf<List<Restaurant>>(emptyList()) }
    var geladen by remember { mutableStateOf(false) }
    var detail by remember { mutableStateOf<Restaurant?>(null) }
    val merk = remember { Merkliste.get(context) }
    var nurGemerkte by rememberSaveable { mutableStateOf(false) }

    suspend fun laden(um: Pair<Double, Double>) {
        zentrum = um
        val (lat, lon) = um
        liste = withContext(Dispatchers.Default) {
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
            kuratiert + osm
        }
        geladen = true
    }

    suspend fun standortLaden() {
        onStandortAnfordern()?.let { pos ->
            ortsname(context, pos.first, pos.second)?.let { ort = it; eingabe = it }
            laden(pos)
        }
    }

    LaunchedEffect(Unit) {
        if (!geladen && zentrum == null) {
            sucht = true
            try {
                standortLaden()
            } catch (e: Exception) {
                e.printStackTrace()
                android.widget.Toast.makeText(context,
                    "Fehler: ${e.javaClass.simpleName}: ${e.message}",
                    android.widget.Toast.LENGTH_LONG).show()
            } finally {
                sucht = false
            }
        }
    }

    /** Eingabe ausdrücklich als Ort behandeln. */
    fun alsOrtSuchen() {
        val q = eingabe.trim()
        if (q.isEmpty()) return
        scope.sicher(context) {
            sucht = true
            geocode(context, q)?.let { ort = q; eingabe = q; laden(it) }
                ?: android.widget.Toast.makeText(context, "Ort oder Adresse nicht gefunden.", android.widget.Toast.LENGTH_SHORT).show()
            sucht = false
        }
    }

    /** Absenden entscheidet: Restaurants mit diesem NAMEN (und kein Stadtname) → Namenssuche
     *  bleibt stehen; sonst Ort/Adresse geocodieren. */
    fun eingabeAbsenden() {
        val q = eingabe.trim()
        if (q.isEmpty()) return
        val bestand = feeds.bestandKomplett.ifEmpty { liste }
        val namensTreffer = bestand.any { it.name.contains(q, true) }
        val siehtAusWieOrt = bestand.asSequence().filter { it.stadt.equals(q, true) }.take(3).count() >= 3
        if (namensTreffer && !siehtAusWieOrt) return   // Namenssuche läuft bereits live
        alsOrtSuchen()
    }

    Column(Modifier.fillMaxSize().tastaturSchliessenBeiTipp().padding(horizontal = 16.dp)) {
        TitelZeile("Essen im Rollstuhl", zeigeKarte) { zeigeKarte = it }
        EinheitsSuchFeld(eingabe, { eingabe = it }, "Ort, Adresse oder Restaurant", sucht,
            onAbsenden = { eingabeAbsenden() },
            onStandort = { scope.sicher(context) { sucht = true; standortLaden(); sucht = false } },
            onLoeschen = { eingabe = "" })
        Spacer(Modifier.height(8.dp))
        val aktiveFilter = (if (schwelle > 0) 1 else 0) + (if (maxMeter > 0) 1 else 0)
        ChipZeile {
            // Merkliste ignoriert die Feinfilter → Knopf und aktive Chips dort ausblenden.
            if (!nurGemerkte) FilterKnopfChip(aktiveFilter) { zeigeFilter = true }
            if (merk.restaurants.value.isNotEmpty() || nurGemerkte)
                FilterChip(selected = nurGemerkte, onClick = { nurGemerkte = !nurGemerkte },
                    label = { Text(if (nurGemerkte) "♥ Gemerkt" else "♡ Gemerkt") })
            if (!nurGemerkte && schwelle > 0) AktivFilterChip("ab $schwelle Punkten") { schwelle = 0 }
            if (!nurGemerkte && maxMeter > 0) AktivFilterChip(umkreisText(maxMeter)) { maxMeter = 0 }
        }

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
            .filter { r ->
                nurGemerkte || q.isNotEmpty() || maxMeter == 0 || bezug == null
                    || haversineM(bezug.first, bezug.second, r.lat, r.lon) <= maxMeter
            }
            .filter {
                q.isEmpty() || it.name.contains(q, true)
                    || (q.length >= 4 && ((it.district ?: "").contains(q, true) || it.stadt.contains(q, true)))
            }
            .sortedWith(compareBy { r ->
                bezug?.let { haversineM(it.first, it.second, r.lat, r.lon) } ?: -(r.score ?: 0.0)
            })
            .take(if (q.isNotEmpty()) 200 else Int.MAX_VALUE)

        when {
            nurGemerkte -> KontextZeile("Merkliste \u00b7 ${gefiltert.size} gemerkt")
            q.isNotEmpty() -> KontextZeile("Name \u201e$q\u201c \u00b7 ${gefiltert.size} Treffer", "Als Ort suchen") { alsOrtSuchen() }
            ort.isNotEmpty() -> KontextZeile("$ort \u00b7 ${if (bezug != null) "n\u00e4chste" else "beste"} zuerst \u00b7 ${gefiltert.size} Treffer")
        }
        Spacer(Modifier.height(4.dp))

        if (zeigeFilter) FilterSheet(if (gefiltert.size == 1) "1 Restaurant anzeigen" else "${gefiltert.size} Restaurants anzeigen",
            onZuruecksetzen = { schwelle = 0; maxMeter = 0 }, onClose = { zeigeFilter = false }) {
            SheetTitel("Mindestpunkte")
            PunkteAuswahl(schwelle) { schwelle = it }
            SheetHinweis("Bewertung von 10 \u2013 \u201e6+\u201c = ab 6 Punkten")
            if (bezug != null) {
                SheetTitel("Umkreis")
                SegmentAuswahl(listOf("alle" to 0, "1 km" to 1000, "2 km" to 2000, "5 km" to 5000, "10 km" to 10000), maxMeter) { maxMeter = it }
                SheetHinweis(if (zentrum != null) "Um \u201e$ort\u201c" else "Um deinen Standort")
            }
        }

        if (!geladen && !nurGemerkte && q.isEmpty()) {
            LeerHinweis("Wo m\u00f6chtest du essen?",
                "Ort, Adresse oder Restaurantname eingeben \u2013 oder tippe auf den Standort-Pfeil im Suchfeld.")
        } else if (zeigeKarte) {
            (zentrum ?: bezug ?: gefiltert.firstOrNull()?.let { it.lat to it.lon })?.let { z ->
                OsmKarte(gefiltert.map { KartenPunkt(it.lat, it.lon, it.name, it.istGruen) }, z.first, z.second)
            } ?: LeerHinweis("Keine Karte", "Erst einen Ort laden oder etwas suchen.")
        } else {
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
                    Text(listOfNotNull(r.district, r.adresse, r.quelleLabel).joinToString(" \u00b7 "),
                        fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                IconButton(onClick = { merk.umschalten(r) }) {
                    Text(if (merk.istGemerkt(r)) "\u2665" else "\u2661", fontSize = 24.sp,
                        color = if (merk.istGemerkt(r)) androidx.compose.ui.graphics.Color.Red else appAkzent())
                }
            }
            Text("WC: ${wcText(r.wc)} \u00b7 Zugang: ${zugangText(r.zugang)}")
            r.notiz?.let { Text(it, fontSize = 14.sp) }
            r.oeffnungszeiten?.let { oz ->
                r.offenJetzt?.let { offen ->
                    Text(if (offen) "\u2713 Jetzt ge\u00f6ffnet" else "\u2717 Jetzt geschlossen",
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

private fun umkreisText(m: Int) = if (m < 1000) "$m m" else "${m / 1000} km"

private fun wcText(w: String) = when (w) { "barrierefrei" -> "barrierefrei"; "eingeschraenkt" -> "eingeschr\u00e4nkt"; "nein" -> "nicht erreichbar"; else -> "unbekannt" }
private fun zugangText(z: String) = when (z) { "stufenlos" -> "stufenlos"; "eingeschraenkt" -> "eingeschr\u00e4nkt"; "nein" -> "nicht m\u00f6glich"; else -> "unbekannt" }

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
                    Text(if (offen) "ge\u00f6ffnet" else "geschlossen", fontSize = 14.sp,
                        color = if (offen) Gruen else Orange)
                }
            }
        }
        if (Merkliste.get(LocalContext.current).istGemerkt(r))
            Text("\u2665", color = androidx.compose.ui.graphics.Color.Red, fontSize = 13.sp)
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
