package de.bajorat.barrierefreiunterwegs.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.DirectionsWalk
import androidx.compose.material.icons.filled.Accessible
import androidx.compose.material.icons.filled.Hotel
import androidx.compose.material.icons.filled.LocalParking
import androidx.compose.material.icons.filled.EvStation
import androidx.compose.material.icons.filled.SportsBasketball
import androidx.compose.material.icons.filled.Wc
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

/* In der Nähe: Toiletten, Behindertenparkplätze, Hotels im Umkreis (Feed, lokal gefiltert). */
@Composable
fun NaeheScreen(feeds: Feeds, onStandortAnfordern: suspend () -> Pair<Double, Double>?) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var adresse by rememberSaveable { mutableStateOf("") }     // geladene Adresse/Ort
    var eingabe by rememberSaveable { mutableStateOf("") }     // EIN Feld: Adresse ODER Suche in Ergebnissen
    var sucht by remember { mutableStateOf(false) }
    var zentrum by remember { mutableStateOf<Pair<Double, Double>?>(null) }
    var art by rememberSaveable { mutableStateOf("alle") }
    var radius by rememberSaveable { mutableIntStateOf(5000) }
    var zeigeKarte by rememberSaveable { mutableStateOf(false) }
    var orte by remember { mutableStateOf<List<BarriereOrt>>(emptyList()) }
    var detail by remember { mutableStateOf<BarriereOrt?>(null) }   // Sportstätte: Detailseite
    val suchtext = if (eingabe == adresse) "" else eingabe

    suspend fun laden(um: Pair<Double, Double>) {
        val treffer = feeds.orte().filter { haversineM(um.first, um.second, it.lat, it.lon) <= radius }
        zentrum = um
        orte = treffer
    }

    fun alsOrtSuchen() {
        val q = eingabe.trim()
        if (q.isEmpty()) return
        scope.sicher(context) {
            sucht = true
            geocode(context, q)?.let { adresse = q; eingabe = q; laden(it) }
                ?: android.widget.Toast.makeText(context, "Adresse nicht gefunden – versuch es genauer (Ort/PLZ).", android.widget.Toast.LENGTH_SHORT).show()
            sucht = false
        }
    }

    fun eingabeAbsenden() {
        val q = eingabe.trim()
        if (q.isEmpty()) return
        val treffer = orte.any { it.name.contains(q, true) || it.details.any { d -> d.contains(q, true) } }
        if (treffer) return   // Ergebnissuche läuft bereits live
        alsOrtSuchen()
    }

    Column(Modifier.fillMaxSize().tastaturSchliessenBeiTipp().padding(horizontal = 16.dp)) {
        TitelZeile("In der Nähe", zeigeKarte) { zeigeKarte = it }
        EinheitsSuchFeld(eingabe, { eingabe = it }, "Adresse, Ort oder Name", sucht,
            onAbsenden = { eingabeAbsenden() },
            onStandort = { scope.sicher(context) { sucht = true; adresse = ""; eingabe = ""; onStandortAnfordern()?.let { laden(it) }; sucht = false } },
            onLoeschen = { eingabe = "" })
        Spacer(Modifier.height(8.dp))
        ChipZeile {
            // Art als direkte Chips (Hauptmodus); nochmal tippen = alle.
            listOf("toilette" to "Toiletten", "parkplatz" to "Parkplätze", "hotel" to "Hotels", "ladestation" to "E-Laden", "sport" to "Sport")
                .forEach { (wert, label) ->
                    FilterChip(selected = art == wert, onClick = { art = if (art == wert) "alle" else wert }, label = { Text(label) })
                }
            MenuChip(if (radius >= 1000) "${radius / 1000} km" else "$radius m", radius != 5000,
                listOf(1000, 2000, 5000).map { m -> "$m m".replace("000 m", " km") to { radius = m; zentrum?.let { z -> scope.sicher(context) { laden(z) } }; Unit } })
        }

        val z = zentrum
        val gefiltert = orte
            .filter { art == "alle" || it.art == art }
            .filter {
                suchtext.isBlank() || it.name.contains(suchtext, true)
                    || it.details.any { d -> d.contains(suchtext, true) }
            }
            .sortedBy { o -> z?.let { haversineM(it.first, it.second, o.lat, o.lon) } ?: 0.0 }

        if (suchtext.isNotBlank())
            KontextZeile("„${suchtext.trim()}“ · ${gefiltert.size} Treffer", "Als Ort suchen") { alsOrtSuchen() }
        else if (orte.isNotEmpty())
            KontextZeile(zusammenfassung(orte, art) + " im Umkreis")
        Spacer(Modifier.height(4.dp))

        if (z == null) {
            LeerHinweis("Barrierefreie Orte finden",
                "Toiletten, Parkplätze, Hotels, E-Ladestationen und Sportstätten in der Nähe. Tippe auf den Standort-Pfeil oder gib eine Adresse ein.")
        } else if (zeigeKarte) {
            OsmKarte(gefiltert.map { KartenPunkt(it.lat, it.lon, it.name, it.eignung == "barrierefrei") },
                z.first, z.second, zoom = 14.5)
        } else {
            LazyColumn {
                items(gefiltert, key = { it.id }) { o ->
                    OrtZeile(o, z, onOpen = if (o.art == "sport") ({ detail = o }) else null)
                    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                }
                if (gefiltert.isEmpty()) item {
                    Text("Keine Einträge im Umkreis gefunden – OpenStreetMap kennt hier (noch) keine.",
                        color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(24.dp))
                }
            }
        }
    }
}

/** Gewählte Art ausgeschrieben, sonst Kurzformen (sonst wird die Zeile abgeschnitten). */
private fun zusammenfassung(orte: List<BarriereOrt>, art: String): String {
    val lang = mapOf("toilette" to "Toiletten", "parkplatz" to "Parkplätze", "hotel" to "Hotels",
        "ladestation" to "E-Ladestationen", "sport" to "Sportstätten")
    val kurz = listOf("toilette" to "WCs", "parkplatz" to "Parkplätze", "hotel" to "Hotels",
        "ladestation" to "E-Laden", "sport" to "Sport")
    if (art != "alle") return "${orte.count { it.art == art }} ${lang[art] ?: art}"
    return kurz.mapNotNull { (a, name) -> orte.count { it.art == a }.takeIf { it > 0 }?.let { "$it $name" } }
        .joinToString(" · ")
}

@Composable
private fun OrtZeile(o: BarriereOrt, zentrum: Pair<Double, Double>, onOpen: (() -> Unit)? = null) {
    val ctx = LocalContext.current
    val farbe = when (o.eignung) { "barrierefrei" -> Gruen; "eingeschraenkt" -> Orange; else -> Grau }
    Row(Modifier.fillMaxWidth().then(if (onOpen != null) Modifier.clickable(onClick = onOpen) else Modifier)
            .padding(vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.size(38.dp).background(farbe.copy(alpha = .15f), CircleShape), Alignment.Center) {
            Icon(when (o.art) {
                "toilette" -> Icons.Filled.Wc
                "parkplatz" -> Icons.Filled.LocalParking
                "ladestation" -> Icons.Filled.EvStation
                "sport" -> Icons.Filled.SportsBasketball
                else -> Icons.Filled.Hotel
            }, o.art, tint = farbe, modifier = Modifier.size(22.dp))
        }
        Column(Modifier.weight(1f)) {
            Text(o.name, fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(if (o.eignung == "eingeschraenkt") "eingeschränkt" else o.eignung,
                    color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 13.sp)
                Text(entfernungText(haversineM(zentrum.first, zentrum.second, o.lat, o.lon)),
                    color = appAkzent(), fontSize = 13.sp)
            }
            val offen = o.details.firstOrNull { Oeffnungszeiten.istZeitangabe(it) }?.let { Oeffnungszeiten.offen(it) }
            if (o.kennzeichnungen.isNotEmpty() || offen != null) Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                o.kennzeichnungen.take(3).forEach { KennzeichnungChip(it) }
                offen?.let { KennzeichnungChip(Kennzeichnung(if (it) "jetzt geöffnet" else "jetzt geschlossen", if (it) "gut" else "warnung")) }
            }
            if (o.details.isNotEmpty())
                Text(o.details.joinToString(" · ") { if (Oeffnungszeiten.istZeitangabe(it)) Oeffnungszeiten.lesbar(it) else it },
                    fontSize = 12.sp, maxLines = 2, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (onOpen != null) {
            Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, "Details zu ${o.name}",
                tint = MaterialTheme.colorScheme.onSurfaceVariant)
        } else IconButton(onClick = { Standort.route(ctx, o.lat, o.lon, o.name) }) {
            Icon(Icons.AutoMirrored.Filled.DirectionsWalk, "Route zu ${o.name}", tint = appAkzent())
        }
    }
}
