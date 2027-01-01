package de.bajorat.barrierefreiunterwegs.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.bajorat.barrierefreiunterwegs.data.AufzugApi
import de.bajorat.barrierefreiunterwegs.data.AufzugMerkliste

/** Tab „Bahnhöfe & Aufzüge": Nähe-Liste + Suche + Merkliste + Detail-Sub-Screen. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BahnhoefeScreen(
    standortHolen: suspend () -> Pair<Double, Double>?,
) {
    val context = LocalContext.current
    val merkliste = remember { AufzugMerkliste.get(context) }
    val eintraege by merkliste.eintraege

    var query by rememberSaveable { mutableStateOf("") }
    var nahe by remember { mutableStateOf<List<AufzugApi.BahnhofNaehe>>(emptyList()) }
    var treffer by remember { mutableStateOf<List<AufzugApi.BahnhofTreffer>>(emptyList()) }
    var laedt by remember { mutableStateOf(false) }
    var detail by remember { mutableStateOf<Pair<String, Int?>?>(null) }

    // Nähe automatisch laden
    LaunchedEffect(Unit) {
        laedt = true
        try {
            val pos = standortHolen()
            if (pos != null) nahe = AufzugApi.bahnhoefeInDerNaehe(pos.first, pos.second)
        } finally { laedt = false }
    }
    // Suche debounced
    LaunchedEffect(query) {
        if (query.length < 2) { treffer = emptyList(); return@LaunchedEffect }
        kotlinx.coroutines.delay(350)
        treffer = AufzugApi.sucheBahnhoefe(query)
    }

    if (detail != null) {
        BahnhofDetailScreen(
            bahnhofName = detail!!.first,
            stationNumber = detail!!.second,
            zurueck = { detail = null },
        )
        return
    }

    Column(Modifier.fillMaxSize().padding(16.dp)) {
        Text("Bahnhöfe", fontSize = 32.sp, fontWeight = FontWeight.Bold)
        Spacer(Modifier.height(12.dp))

        OutlinedTextField(
            value = query, onValueChange = { query = it },
            placeholder = { Text("Bahnhof suchen, z.B. Pinneberg") },
            leadingIcon = { Icon(Icons.Filled.Search, null) },
            trailingIcon = if (query.isNotEmpty()) {{
                IconButton({ query = "" }) { Icon(Icons.Filled.Clear, null) }
            }} else null,
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )

        Spacer(Modifier.height(8.dp))

        LazyColumn(Modifier.weight(1f)) {
            if (query.isEmpty()) {
                // Nähe-Liste
                if (nahe.isNotEmpty()) {
                    item { SektionKopf("Bahnhöfe in deiner Nähe") }
                    items(nahe) { b ->
                        NaheZeile(b, onOpen = { detail = b.name to b.station_number },
                            onMerken = { merkliste.merkeBahnhofNaehe(b) })
                    }
                } else if (laedt) {
                    item { Box(Modifier.fillMaxWidth().padding(24.dp), Alignment.Center) {
                        CircularProgressIndicator() } }
                }
                // Merkliste
                if (eintraege.isNotEmpty()) {
                    item { SektionKopf("Merkliste") }
                    items(eintraege) { e ->
                        MerklistenZeile(e,
                            onOpen = { if (e.liftId == null) detail = e.titel to e.stationNumber },
                            onEntfernen = { merkliste.entferne(e.id) })
                    }
                }
                if (nahe.isEmpty() && !laedt && eintraege.isEmpty()) {
                    item { Hinweis("Standort freigeben oder Bahnhof suchen, um Aufzugsstörungen zu sehen.") }
                }
            } else {
                // Suchergebnisse
                if (treffer.isEmpty()) {
                    item { Hinweis("Keine Treffer. Ab 2 Zeichen wird gesucht.") }
                } else {
                    items(treffer) { t ->
                        SuchZeile(t, onOpen = { detail = t.name to t.station_number },
                            onMerken = { merkliste.merkeBahnhof(t) })
                    }
                }
            }
        }
    }
}

@Composable private fun SektionKopf(text: String) {
    Text(text, fontSize = 13.sp, fontWeight = FontWeight.Medium,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(top = 12.dp, bottom = 6.dp))
}

@Composable private fun Hinweis(text: String) {
    Box(Modifier.fillMaxWidth().padding(24.dp), Alignment.Center) {
        Text(text, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun NaheZeile(b: AufzugApi.BahnhofNaehe, onOpen: () -> Unit, onMerken: () -> Unit) {
    ListenZeile(name = b.name,
        meta = "${distanzText(b.distance_km)} · ${pluralAufzug(b.lifts)}",
        defekt = b.defekt, unklar = b.unklar, gesamt = b.lifts, onOpen = onOpen, onMerken = onMerken)
}

@Composable
private fun SuchZeile(t: AufzugApi.BahnhofTreffer, onOpen: () -> Unit, onMerken: () -> Unit) {
    ListenZeile(name = t.name, meta = pluralAufzug(t.lifts),
        defekt = t.defekt, unklar = t.unklar, gesamt = t.lifts, onOpen = onOpen, onMerken = onMerken)
}

@Composable
private fun ListenZeile(name: String, meta: String, defekt: Int, unklar: Int?, gesamt: Int,
                        onOpen: () -> Unit, onMerken: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onOpen).padding(vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(name, fontSize = 18.sp, fontWeight = FontWeight.SemiBold)
            Text(meta, fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        StatusChip(defekt, unklar, gesamt)
        Spacer(Modifier.width(4.dp))
        IconButton(onClick = onMerken) {
            Icon(Icons.Filled.FavoriteBorder, contentDescription = "Merken")
        }
    }
    HorizontalDivider()
}

@Composable
private fun MerklistenZeile(e: AufzugMerkliste.Eintrag, onOpen: () -> Unit, onEntfernen: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(enabled = e.liftId == null, onClick = onOpen)
        .padding(vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(e.titel, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
            if (e.untertitel != null)
                Text(e.untertitel, fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        IconButton(onClick = onEntfernen) {
            Icon(Icons.Filled.Favorite, tint = MaterialTheme.colorScheme.primary,
                contentDescription = "Aus Merkliste entfernen")
        }
    }
    HorizontalDivider()
}

@Composable
private fun StatusChip(defekt: Int, unklar: Int?, gesamt: Int) {
    val grau = Color(0x33999999) to Color(0xFF9A9AA0)
    // Grün nur, wenn der Server für jeden Aufzug einen aktuellen Status kennt.
    val (farben, label) = when {
        defekt > 0 -> (Color(0x33FF453A) to Color(0xFFFF6B60)) to "$defekt defekt"
        unklar == null -> grau to "kein Defekt gemeldet"
        gesamt == 0 || unklar >= gesamt -> grau to "Status unklar"
        unklar > 0 -> grau to "$unklar unklar"
        else -> (Color(0x3334C759) to Color(0xFF34C759)) to "alle OK"
    }
    val (bg, fg) = farben
    Text(label, fontSize = 12.sp, fontWeight = FontWeight.Bold, color = fg,
        modifier = Modifier.clip(RoundedCornerShape(50)).background(bg)
            .padding(horizontal = 10.dp, vertical = 4.dp))
}

private fun distanzText(km: Double): String =
    if (km < 1) "${(km * 1000).toInt()} m" else "%.1f km".format(km)

fun pluralAufzug(n: Int) = "$n ${if (n == 1) "Aufzug" else "Aufzüge"}"
