package de.bajorat.barrierefreiunterwegs.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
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

/** Detailansicht eines Bahnhofs: alle Aufzüge dieses Bahnhofs. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BahnhofDetailScreen(
    bahnhofName: String,
    stationNumber: Int?,
    zurueck: () -> Unit,
) {
    val context = LocalContext.current
    val merkliste = remember { AufzugMerkliste.get(context) }
    val eintraege by merkliste.eintraege

    val bahnhofMerkId = stationNumber?.let { "station:$it" } ?: "name:$bahnhofName"

    var aufzuege by remember { mutableStateOf<List<AufzugApi.Aufzug>>(emptyList()) }
    var laedt by remember { mutableStateOf(true) }
    var fehler by remember { mutableStateOf<String?>(null) }
    var rollstuhlZugang by remember { mutableStateOf<AufzugApi.RollstuhlZugang?>(null) }
    var stoerungen by remember { mutableStateOf<List<AufzugApi.AufzugStoerung>>(emptyList()) }
    // null = lädt noch, true = SBB-Meldungen geladen, false = nicht erreichbar.
    var sbbStand by remember { mutableStateOf<Boolean?>(null) }
    val sbbBekannt = sbbStand == true

    LaunchedEffect(bahnhofName) {
        laedt = true; fehler = null; sbbStand = null
        try {
            var geladen = AufzugApi.aufzuegeVonBahnhof(bahnhofName)
            if (stationNumber != null) {
                val exakt = geladen.filter { it.station_number == stationNumber }
                if (exakt.isNotEmpty()) geladen = exakt
            }
            aufzuege = geladen.sortedWith(
                compareBy({ if (it.istDefekt) 0 else 1 }, { it.description ?: "" }))
        } catch (e: Exception) {
            fehler = "Aufzugsdaten gerade nicht erreichbar."
        } finally { laedt = false }
        // BehiG-Zugänglichkeit parallel: kein eigener Ladeindikator; bei 404
        // oder Netzfehler bleibt die Karte einfach aus.
        rollstuhlZugang = AufzugApi.rollstuhlZugang(bahnhofName, stationNumber)
        // SBB SIRI-SX Aufzugsstörungen (CH). Leere Liste bei DE/AT oder ohne Ausfall.
        try {
            stoerungen = AufzugApi.liftStoerungen(bahnhofName)
            sbbStand = true
        } catch (e: Exception) {
            sbbStand = false
        }
    }

    // Kopfzähler: FaSta-INACTIVE + SBB-SIRI-SX-Störungen. CH-OSM-Aufzüge stehen
    // in FaSta auf UNKNOWN, deshalb kein Doppelzähl-Risiko.
    val defekt = aufzuege.count { it.istDefekt } + stoerungen.size
    // Alle Aufzüge sind CH-OSM ohne SBB-Störung – SBB deckt sie ab.
    val alleSbbAbgedeckt = sbbBekannt && aufzuege.isNotEmpty()
            && aufzuege.all { it.istOsmSchweiz }
            && stoerungen.isEmpty()
            && defekt == 0
    // Betrieb nicht bestätigt: Status unbekannt oder Abfrage zu alt. CH-OSM-Aufzüge
    // zählen nur dazu, wenn die SBB-Meldungen fehlen.
    val unbestaetigt = aufzuege.count {
        when {
            it.istDefekt -> false
            it.istOsmSchweiz -> !sbbBekannt
            else -> it.state != "ACTIVE" || it.datenAlt
        }
    }
    val sbbFehlt = !sbbBekannt && aufzuege.isNotEmpty() && aufzuege.all { it.istOsmSchweiz }

    Scaffold(topBar = {
        TopAppBar(title = { Text(bahnhofName) },
            navigationIcon = {
                IconButton(onClick = zurueck) {
                    Icon(Icons.Filled.ArrowBack, contentDescription = "Zurück")
                }
            },
            actions = {
                IconButton(onClick = {
                    if (merkliste.istGemerkt(bahnhofMerkId)) merkliste.entferne(bahnhofMerkId)
                    else merkliste.merkeBahnhof(AufzugApi.BahnhofTreffer(
                        bahnhofName, stationNumber, aufzuege.size, defekt))
                }) {
                    Icon(if (merkliste.istGemerkt(bahnhofMerkId)) Icons.Filled.Favorite
                         else Icons.Filled.FavoriteBorder,
                         tint = if (merkliste.istGemerkt(bahnhofMerkId)) MaterialTheme.colorScheme.primary else LocalContentColor.current,
                         contentDescription = "Bahnhof merken")
                }
            })
    }) { pad ->
        // Alles in einer LazyColumn, damit der gesamte Screen scrollt.
        // Vorher war das äussere Column fix und nur die innere LazyColumn scrollbar;
        // bei mehreren Störungs-Karten oder BehiG + vielen Aufzügen wurde die
        // Liste zu klein bzw. gar nicht mehr sichtbar.
        LazyColumn(Modifier.padding(pad).padding(horizontal = 16.dp).fillMaxSize()) {
            item {
                KopfKarte(defekt = defekt, gesamt = aufzuege.size,
                    alleUnbekannt = aufzuege.isNotEmpty() && aufzuege.all { it.state == "UNKNOWN" },
                    alleSbbAbgedeckt = alleSbbAbgedeckt,
                    unbestaetigt = unbestaetigt, laedt = laedt,
                    sbbFehlt = sbbFehlt, sbbLaedt = sbbStand == null,
                    operator = aufzuege.firstOrNull()?.operator)
            }
            items(stoerungen) { StoerungKarte(it) }
            rollstuhlZugang?.let { item { ZugangKarte(it) } }
            when {
                laedt -> item {
                    Box(Modifier.fillMaxWidth().padding(24.dp), Alignment.Center) {
                        CircularProgressIndicator()
                    }
                }
                fehler != null -> item {
                    Text(fehler!!, color = MaterialTheme.colorScheme.error,
                        modifier = Modifier.padding(vertical = 12.dp))
                }
                else -> {
                    item {
                        Text("Aufzüge", fontSize = 13.sp, fontWeight = FontWeight.Medium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(top = 16.dp, bottom = 8.dp))
                    }
                    items(aufzuege) { lift ->
                        val stoerung = lift.osmNodeId?.let { n ->
                            stoerungen.firstOrNull { it.osm_node_id == n }
                        }
                        AufzugZeile(lift,
                            sbbStoerung = stoerung, sbbBekannt = sbbBekannt,
                            gemerkt = merkliste.istGemerkt(lift.id),
                            onMerken = {
                                if (merkliste.istGemerkt(lift.id)) merkliste.entferne(lift.id)
                                else merkliste.merkeAufzug(lift)
                            })
                    }
                }
            }
        }
    }
}

@Composable
private fun KopfKarte(defekt: Int, gesamt: Int, alleUnbekannt: Boolean,
                      alleSbbAbgedeckt: Boolean, unbestaetigt: Int, laedt: Boolean,
                      sbbFehlt: Boolean, sbbLaedt: Boolean, operator: String?) {
    val ok = defekt == 0
    // Grün nur, wenn für jeden Aufzug ein aktueller Status vorliegt.
    val unklar = gesamt == 0 || unbestaetigt > 0
    val headline = when {
        gesamt == 0 && laedt -> "Status wird geladen …"
        gesamt == 0 -> "Keine Aufzugsdaten"
        !ok && gesamt == 1 -> "$defekt von $gesamt Aufzug defekt"
        !ok -> "$defekt von $gesamt Aufzügen defekt"
        alleSbbAbgedeckt && gesamt == 1 -> "Aufzug – keine Störung gemeldet (SBB)"
        alleSbbAbgedeckt -> "Alle Aufzüge – keine Störung gemeldet (SBB)"
        sbbFehlt && sbbLaedt -> "Status wird geladen …"
        sbbFehlt -> "Status unklar – SBB-Meldungen nicht erreichbar"
        alleUnbekannt -> "$gesamt Aufzugsstandorte · kein Live-Status"
        unbestaetigt > 0 && gesamt == 1 -> "Status des Aufzugs unklar"
        unbestaetigt > 0 -> "Status bei $unbestaetigt von $gesamt Aufzügen unklar"
        gesamt == 1 -> "Aufzug in Betrieb"
        else -> "Alle Aufzüge in Betrieb"
    }
    Row(Modifier.fillMaxWidth().padding(vertical = 12.dp)
        .clip(RoundedCornerShape(12.dp))
        .background(MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.4f))
        .padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
        val icon = when {
            !ok -> Icons.Filled.Warning
            alleSbbAbgedeckt -> Icons.Filled.CheckCircle
            unklar -> Icons.Filled.HelpOutline
            else -> Icons.Filled.CheckCircle
        }
        val tint = when {
            !ok -> Color(0xFFFF453A)
            alleSbbAbgedeckt -> Color(0xFF34C759)
            unklar -> Color(0xFF9A9AA0)
            else -> Color(0xFF34C759)
        }
        Icon(icon, tint = tint,
            contentDescription = null, modifier = Modifier.size(28.dp))
        Spacer(Modifier.width(12.dp))
        Column {
            Text(headline, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
            if (operator != null)
                Text(operator, fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun StoerungKarte(s: AufzugApi.AufzugStoerung) {
    Row(Modifier.fillMaxWidth().padding(bottom = 12.dp)
        .clip(RoundedCornerShape(12.dp))
        .background(Color(0x33FF453A))
        .padding(16.dp), verticalAlignment = Alignment.Top) {
        Icon(Icons.Filled.Warning, tint = Color(0xFFFF453A),
            contentDescription = null, modifier = Modifier.size(28.dp))
        Spacer(Modifier.width(12.dp))
        Column {
            Text("Aktuelle Aufzugsstörung (SBB)", fontSize = 12.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
            s.facility_name?.let {
                Text(it, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
            }
            s.summary?.let {
                Text(it, fontSize = 13.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(top = 4.dp))
            }
            s.duration?.let {
                Text(it, fontSize = 11.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(top = 2.dp))
            }
            s.recommendation?.let {
                Text(it, fontSize = 11.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(top = 4.dp))
            }
        }
    }
}

@Composable
private fun ZugangKarte(z: AufzugApi.RollstuhlZugang) {
    val (icon, tint) = when (z.level) {
        "autonom" -> Icons.Filled.Accessible to Color(0xFF34C759)
        "mit_assistenz" -> Icons.Filled.HelpOutline to Color(0xFFFF9F0A)
        "nicht_barrierefrei" -> Icons.Filled.Block to Color(0xFF9A9AA0)
        else -> Icons.Filled.HelpOutline to Color(0xFF9A9AA0)
    }
    Row(Modifier.fillMaxWidth().padding(bottom = 12.dp)
        .clip(RoundedCornerShape(12.dp))
        .background(MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.4f))
        .padding(16.dp), verticalAlignment = Alignment.Top) {
        Icon(icon, tint = tint, contentDescription = null,
            modifier = Modifier.size(28.dp))
        Spacer(Modifier.width(12.dp))
        Column {
            Text("Barrierefreiheit (BehiG)", fontSize = 12.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(z.text, fontSize = 14.sp, fontWeight = FontWeight.Medium)
            Text("Quelle: SBB BehiG-Bestandsaufnahme",
                fontSize = 11.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun AufzugZeile(
    lift: AufzugApi.Aufzug,
    sbbStoerung: AufzugApi.AufzugStoerung? = null,
    sbbBekannt: Boolean,
    gemerkt: Boolean,
    onMerken: () -> Unit,
) {
    val defekt = lift.istDefekt || sbbStoerung != null
    // CH-Aufzug ohne SBB-Störung: SBB würde defekt melden – grün mit
    // Quellen-Hinweis, statt "unbekannt".
    val sbbOhneStoerung = lift.istOsmSchweiz && sbbBekannt && sbbStoerung == null
    Row(Modifier.fillMaxWidth().padding(vertical = 10.dp),
        verticalAlignment = Alignment.Top) {
        when {
            defekt -> Box(Modifier.size(12.dp).clip(RoundedCornerShape(50))
                .background(Color(0xFFFF6B60)))
            sbbOhneStoerung -> Box(Modifier.size(12.dp).clip(RoundedCornerShape(50))
                .background(Color(0xFF34C759)))
            else -> StatusDot(lift.state, lift.datenAlt)
        }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            // SBB-Facility-Name schlägt den generischen "Aufzug"-Fallback.
            Text(sbbStoerung?.facility_name
                    ?: lift.description?.ifBlank { null }
                    ?: "Aufzug ohne Bezeichnung",
                fontSize = 15.sp, fontWeight = FontWeight.Medium)
            Text(statusZeile(lift, sbbStoerung, sbbOhneStoerung), fontSize = 12.sp,
                color = when {
                    defekt -> Color(0xFFFF6B60)
                    sbbOhneStoerung -> Color(0xFF34C759)
                    else -> MaterialTheme.colorScheme.onSurfaceVariant
                })
        }
        IconButton(onClick = onMerken) {
            Icon(if (gemerkt) Icons.Filled.Favorite else Icons.Filled.FavoriteBorder,
                tint = if (gemerkt) MaterialTheme.colorScheme.primary else LocalContentColor.current,
                contentDescription = "Aufzug merken")
        }
    }
    HorizontalDivider()
}

@Composable
private fun StatusDot(state: String, datenAlt: Boolean) {
    val (bg, fg) = when {
        datenAlt && state == "ACTIVE" -> Color(0x33999999) to Color(0xFF9A9AA0)
        state == "ACTIVE" -> Color(0x3334C759) to Color(0xFF34C759)
        state == "INACTIVE" -> Color(0x33FF453A) to Color(0xFFFF6B60)
        else -> Color(0x33999999) to Color(0xFF9A9AA0)
    }
    Box(Modifier.size(12.dp).clip(RoundedCornerShape(50)).background(fg),
        contentAlignment = Alignment.Center) {}
}

private fun statusZeile(lift: AufzugApi.Aufzug, sbb: AufzugApi.AufzugStoerung?,
                        sbbOhneStoerung: Boolean): String {
    // SBB-Störung hat Vorrang: konkretes "Außer Betrieb" mit Dauer,
    // sonst würde CH-Aufzug (FaSta UNKNOWN) als "Status unbekannt" bleiben.
    if (sbb != null) {
        var t = "Außer Betrieb (SBB)"
        sbb.duration?.let { t += " · $it" }
        return t
    }
    if (sbbOhneStoerung) return "Keine Störung gemeldet (SBB)"
    var s = lift.statusText
    if (lift.istDefekt) {
        val g = (lift.state_explanation ?: "").lowercase()
        val raus = listOf("not available", "unknown", "inactive", "außer betrieb")
        if (lift.state_explanation != null && raus.none { it in g }) {
            s += " – ${lift.state_explanation}"
        }
    }
    if (lift.datenAlt && lift.last_seen != null) {
        s += " · Daten älter als 15 Min."
    }
    return s
}
