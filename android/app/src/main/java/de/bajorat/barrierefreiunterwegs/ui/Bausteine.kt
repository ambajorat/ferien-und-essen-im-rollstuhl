package de.bajorat.barrierefreiunterwegs.ui

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.MyLocation
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import de.bajorat.barrierefreiunterwegs.data.*
import kotlinx.coroutines.launch
import org.osmdroid.config.Configuration
import org.osmdroid.tileprovider.tilesource.TileSourceFactory
import org.osmdroid.util.GeoPoint
import org.osmdroid.views.MapView
import org.osmdroid.views.overlay.Marker
import kotlin.math.roundToInt

/** Score-Badge wie iOS: grün ≥6, gelb ≥4, orange darunter, grau ohne Score. */
@Composable
fun ScoreBadge(score: Double?) {
    val farbe = when {
        score == null -> Grau
        score >= 6 -> Gruen
        score >= 4 -> Color(0xFFD9A514)
        else -> Color(0xFFCC7A1F)
    }
    val text = when {
        score == null -> "–"
        score % 1.0 == 0.0 -> score.roundToInt().toString()
        else -> score.toString().replace('.', ',')
    }
    Box(Modifier.size(42.dp).background(farbe, CircleShape), contentAlignment = Alignment.Center) {
        Text(text, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp)
    }
}

@Composable
fun Punkt(farbe: Color) = Box(Modifier.size(10.dp).background(farbe, CircleShape))

/** Filter-Chip-Reihe, horizontal scrollbar (wie iOS ChipZeile). */
@Composable
fun ChipZeile(content: @Composable RowScope.() -> Unit) {
    Row(Modifier.horizontalScroll(rememberScrollState()),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically, content = content)
}

@Composable
fun ScoreFilterChips(schwelle: Int, onChange: (Int) -> Unit) {
    ChipZeile {
        listOf(0 to "alle", 5 to "5+", 6 to "6+", 7 to "7+", 8 to "8+").forEach { (wert, label) ->
            FilterChip(selected = schwelle == wert, onClick = { onChange(wert) }, label = { Text(label) })
        }
    }
}

/** Suchfeld mit Standort-Pfeil (wie iOS: Kompass im Feld). */
@Composable
fun OrtSuchFeld(
    wert: String, onWert: (String) -> Unit, hinweis: String,
    sucht: Boolean, onSuchen: () -> Unit, onStandort: () -> Unit,
) {
    val tastatur = LocalSoftwareKeyboardController.current
    val fokus = LocalFocusManager.current
    val scope = rememberCoroutineScope()
    fun schliessen() {
        fokus.clearFocus(force = true); tastatur?.hide()
        scope.launch { kotlinx.coroutines.delay(150); tastatur?.hide() }   // IME-Race abfangen
    }
    OutlinedTextField(
        value = wert, onValueChange = onWert,
        placeholder = { Text(hinweis) },
        leadingIcon = { Icon(Icons.Filled.Search, null) },
        trailingIcon = {
            if (sucht) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
            else IconButton(onClick = { schliessen(); onStandort() }) {
                Icon(Icons.Filled.MyLocation, "Meinen Standort verwenden", tint = appAkzent())
            }
        },
        singleLine = true,
        keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(
            imeAction = androidx.compose.ui.text.input.ImeAction.Search),
        keyboardActions = androidx.compose.foundation.text.KeyboardActions(onSearch = { schliessen(); onSuchen() }),
        shape = RoundedCornerShape(12.dp),
        modifier = Modifier.fillMaxWidth(),
    )
}

@Composable
fun BestandSucheFeld(wert: String, onWert: (String) -> Unit, hinweis: String = "In den Ergebnissen suchen") {
    OutlinedTextField(
        value = wert, onValueChange = onWert,
        placeholder = { Text(hinweis) },
        leadingIcon = { Icon(Icons.Filled.Search, null) },
        singleLine = true, shape = RoundedCornerShape(12.dp),
        modifier = Modifier.fillMaxWidth(),
    )
}

@Composable
fun KennzeichnungChip(k: Kennzeichnung) {
    val farbe = when (k.stil) { "gut" -> Gruen; "warnung" -> Orange; else -> Color(0xFF3A6EA5) }
    Text(k.text, color = farbe, fontSize = 12.sp, fontWeight = FontWeight.Medium,
        modifier = Modifier.background(farbe.copy(alpha = .16f), RoundedCornerShape(50)).padding(horizontal = 8.dp, vertical = 3.dp))
}

data class KartenPunkt(val lat: Double, val lon: Double, val titel: String, val gruen: Boolean)

/** OpenStreetMap-Karte (osmdroid) – keine Play-Services nötig. */
@Composable
fun OsmKarte(punkte: List<KartenPunkt>, zentrumLat: Double, zentrumLon: Double, zoom: Double = 13.5) {
    // clipToBounds: osmdroid zeichnet sonst über seine Grenzen (Chips/Nav-Leiste) hinaus.
    AndroidView(
        modifier = Modifier.fillMaxSize().clipToBounds(),
        factory = { ctx: Context ->
            Configuration.getInstance().userAgentValue = "BarrierefreiUnterwegs-Android/1.0"
            MapView(ctx).apply {
                setTileSource(TileSourceFactory.MAPNIK)
                setMultiTouchControls(true)
                clipToOutline = true
            }
        },
        update = { map ->
            map.controller.setZoom(zoom)
            map.controller.setCenter(GeoPoint(zentrumLat, zentrumLon))
            map.overlays.removeAll { it is Marker }
            punkte.take(400).forEach { p ->
                map.overlays.add(Marker(map).apply {
                    position = GeoPoint(p.lat, p.lon)
                    title = p.titel
                    setAnchor(Marker.ANCHOR_CENTER, Marker.ANCHOR_BOTTOM)
                })
            }
            map.invalidate()
        },
    )
}

/** Menü-Chip wie iOS FilterMenuChip: Chip öffnet ein Auswahlmenü. */
@Composable
fun MenuChip(text: String, aktiv: Boolean, eintraege: List<Pair<String, () -> Unit>>) {
    var offen by remember { mutableStateOf(false) }
    Box {
        FilterChip(selected = aktiv, onClick = { offen = true },
            label = { Text(text) },
            trailingIcon = { Text("▾", fontSize = 11.sp) })
        DropdownMenu(expanded = offen, onDismissRequest = { offen = false }) {
            eintraege.forEach { (label, aktion) ->
                DropdownMenuItem(text = { Text(label) },
                    onClick = { aktion(); offen = false })
            }
        }
    }
}


/** Startet eine Aktion, die NIE die App abstürzen lässt – Fehler (auch OutOfMemory)
 *  landen als kurzer Hinweis. Für Suche/Standort in allen Screens. */
fun kotlinx.coroutines.CoroutineScope.sicher(context: Context, block: suspend () -> Unit) =
    launch {
        try { block() } catch (e: Throwable) {
            if (e is kotlinx.coroutines.CancellationException) throw e
            android.widget.Toast.makeText(context,
                "Das hat nicht geklappt: ${e.javaClass.simpleName}. Bitte erneut versuchen.",
                android.widget.Toast.LENGTH_LONG).show()
        }
    }


/** Für den Wurzel-Container eines Screens: Tipp auf freie Fläche schließt die Tastatur. */
@Composable
fun Modifier.tastaturSchliessenBeiTipp(): Modifier {
    val fokus = LocalFocusManager.current
    val tastatur = LocalSoftwareKeyboardController.current
    return this.pointerInput(Unit) {
        detectTapGestures(onTap = { fokus.clearFocus(force = true); tastatur?.hide() })
    }
}
