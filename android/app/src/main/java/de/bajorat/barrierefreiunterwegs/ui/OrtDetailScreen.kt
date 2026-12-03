package de.bajorat.barrierefreiunterwegs.ui

import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.DirectionsWalk
import androidx.compose.material.icons.filled.Map
import androidx.compose.material.icons.filled.SportsBasketball
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.bajorat.barrierefreiunterwegs.data.*

private val SPORT_TYPEN = setOf("Sportzentrum", "Sporthalle", "Stadion", "Schwimmbad",
    "Fitnessstudio", "Eisbahn", "Freizeitbad")

/** Detailseite für einen Ort aus „In der Nähe“ (derzeit Sportstätten).
 *  Die Route startet bewusst erst hier – nicht direkt aus der Liste (wie iOS OrtDetailView). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun OrtDetailScreen(o: BarriereOrt, zentrum: Pair<Double, Double>?, zurueck: () -> Unit) {
    BackHandler(onBack = zurueck)
    val ctx = LocalContext.current
    val farbe = if (o.eignung == "barrierefrei") Gruen else Orange

    // Felder aus Kennzeichnungen/Details (Format siehe Backend/sport_export.py)
    val marken = o.kennzeichnungen.map { it.text }
    val typ = marken.firstOrNull { it in SPORT_TYPEN } ?: "Sportstätte"
    val rolliWC = "Rolli-WC" in marken
    val gebuehr = marken.firstOrNull { it == "kostenlos" || it == "kostenpflichtig" }
    val sportarten = marken.filter { it != typ && it != "Rolli-WC" && it != gebuehr }.joinToString(", ")
    val zeit = o.details.firstOrNull { Oeffnungszeiten.istZeitangabe(it) }
    val quelle = o.details.firstOrNull { it.startsWith("Quelle:") }
    val adresse = o.details.firstOrNull { Regex("""\b\d{4,5}\b""").containsMatchIn(it) && it != zeit && it != quelle }
    val uebrige = o.details.filter { it != adresse && it != zeit && it != quelle }
    val betreiber = uebrige.lastOrNull()?.let { l -> if (uebrige.size >= 2 || (l.length <= 40 && !l.contains('.'))) l else null }
    val hinweise = if (betreiber == null) uebrige else uebrige.dropLast(1)
    val osm = o.id.split("-").takeIf { it.size == 3 && it[0] == "osm" }?.let { "https://www.openstreetmap.org/${it[1]}/${it[2]}" }

    Scaffold(topBar = {
        TopAppBar(title = { Text(o.name, maxLines = 1) },
            navigationIcon = { IconButton(onClick = zurueck) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Zurück") } })
    }) { innen ->
        Column(Modifier.padding(innen).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)) {

            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Box(Modifier.size(48.dp).background(farbe.copy(alpha = .15f), CircleShape), Alignment.Center) {
                    Icon(Icons.Filled.SportsBasketball, null, tint = farbe, modifier = Modifier.size(26.dp))
                }
                Column {
                    Text(o.name, fontWeight = FontWeight.SemiBold, fontSize = 20.sp)
                    Text(typ, color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 14.sp)
                }
            }
            adresse?.let { Text(it, fontSize = 15.sp) }
            zentrum?.let {
                Text("${entfernungText(haversineM(it.first, it.second, o.lat, o.lon))} entfernt",
                    color = appAkzent(), fontSize = 15.sp)
            }

            Abschnitt("Barrierefreiheit") {
                Text(if (o.eignung == "barrierefrei") "✓ Rollstuhlgerecht" else "! Eingeschränkt zugänglich",
                    color = farbe, fontWeight = FontWeight.Medium)
                if (rolliWC) Text("Rollstuhlgerechtes WC vorhanden")
                hinweise.forEach { Text(it, fontSize = 14.sp) }
                if (o.eignung == "eingeschraenkt")
                    Text("Teilweise zugänglich – im Zweifel vorher nach Lifter im Becken, Umkleide oder Duschen fragen.",
                        fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }

            if (sportarten.isNotEmpty() || gebuehr != null || betreiber != null) Abschnitt("Angebot") {
                if (sportarten.isNotEmpty()) Text("Sportarten: $sportarten")
                gebuehr?.let { Text("Eintritt: $it") }
                betreiber?.let { Text("Betreiber: $it") }
            }

            zeit?.let { z ->
                Abschnitt("Öffnungszeiten") {
                    Oeffnungszeiten.offen(z)?.let { offen ->
                        Text(if (offen) "Jetzt geöffnet" else "Jetzt geschlossen",
                            color = if (offen) Gruen else Orange, fontWeight = FontWeight.Medium)
                    }
                    Text(Oeffnungszeiten.lesbar(z))
                }
            }

            Box(Modifier.fillMaxWidth().height(190.dp).clip(RoundedCornerShape(12.dp))) {
                OsmKarte(listOf(KartenPunkt(o.lat, o.lon, o.name, o.eignung == "barrierefrei")), o.lat, o.lon, zoom = 16.0)
            }

            Button(onClick = { Standort.route(ctx, o.lat, o.lon, o.name) }, modifier = Modifier.fillMaxWidth()) {
                Icon(Icons.AutoMirrored.Filled.DirectionsWalk, null); Spacer(Modifier.width(8.dp)); Text("Route starten")
            }
            osm?.let { url ->
                OutlinedButton(onClick = { runCatching { ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) } },
                    modifier = Modifier.fillMaxWidth()) {
                    Icon(Icons.Filled.Map, null); Spacer(Modifier.width(8.dp)); Text("In OpenStreetMap ansehen")
                }
            }
            Text(quelle?.let { "$it. Angabe falsch? Bitte beim Anbieter der Quelle melden." }
                ?: "Daten: © OpenStreetMap-Mitwirkende. Angabe falsch oder fehlt etwas? In OpenStreetMap kann jede:r sie korrigieren – die App übernimmt Änderungen beim nächsten wöchentlichen Update.",
                fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Spacer(Modifier.height(16.dp))
        }
    }
}

@Composable
private fun Abschnitt(titel: String, inhalt: @Composable ColumnScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(titel.uppercase(), fontSize = 12.sp, fontWeight = FontWeight.SemiBold,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
        inhalt()
    }
}
