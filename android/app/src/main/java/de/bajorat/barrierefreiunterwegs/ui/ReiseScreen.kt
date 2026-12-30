package de.bajorat.barrierefreiunterwegs.ui

import android.app.DatePickerDialog
import android.app.TimePickerDialog
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.bajorat.barrierefreiunterwegs.data.*
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

// ---- Zustand ----------------------------------------------------------------

/** Lebt in Haupt(), damit die Suche beim Wechsel des Tabs erhalten bleibt. */
class ReiseModel {
    var von by mutableStateOf<ReiseOrt?>(null)
    var nach by mutableStateOf<ReiseOrt?>(null)
    var abfahrt by mutableLongStateOf(System.currentTimeMillis())
    var reisen by mutableStateOf<List<Reise>>(emptyList())
    var laedt by mutableStateOf(false)
    var gesucht by mutableStateOf(false)
    var fehler by mutableStateOf<String?>(null)
    var stand by mutableStateOf<Long?>(null)

    /** Geöffnete Verbindung aus der Suche bzw. aus den gemerkten Reisen. */
    var offen by mutableStateOf<Reise?>(null)
    var gemerktOffen by mutableStateOf<GemerkteReise?>(null)

    suspend fun suchen(context: Context, umstieg: Int) {
        val a = von ?: return
        val b = nach ?: return
        laedt = true
        try {
            val neu = ReisePruefer.neu(context)
                .suche(ReiseSuche(a, b, umstieg), maxOf(abfahrt, System.currentTimeMillis()))
            reisen = neu; stand = System.currentTimeMillis(); gesucht = true; fehler = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            reisen = emptyList(); gesucht = false
            fehler = "Verbindungen gerade nicht erreichbar. Bitte später noch einmal versuchen."
        } finally { laedt = false }
    }
}

// ---- Tab „Bahnhöfe": Reise | Aufzüge ----------------------------------------

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BahnhoefeTab(model: ReiseModel, standortHolen: suspend () -> Pair<Double, Double>?) {
    var bereich by rememberSaveable { mutableIntStateOf(0) }
    val offen = model.offen
    val gemerkt = model.gemerktOffen
    if (bereich == 0 && offen != null) {
        ReiseDetail(offen, model.stand) { model.offen = null }
        return
    }
    if (bereich == 0 && gemerkt != null) {
        GemerkteReiseScreen(gemerkt) { model.gemerktOffen = null }
        return
    }
    Column(Modifier.fillMaxSize()) {
        SingleChoiceSegmentedButtonRow(
            Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 12.dp)) {
            listOf("Reise", "Aufzüge").forEachIndexed { i, titel ->
                SegmentedButton(selected = bereich == i, onClick = { bereich = i },
                    shape = SegmentedButtonDefaults.itemShape(index = i, count = 2)) { Text(titel) }
            }
        }
        if (bereich == 0) ReiseScreen(model) else BahnhoefeScreen(standortHolen)
    }
}

// ---- Suche und Verbindungen ---------------------------------------------------

@Composable
private fun ReiseScreen(model: ReiseModel) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val speicher = remember { ReiseSpeicher.get(context) }
    val prefs = remember { context.getSharedPreferences("reise", Context.MODE_PRIVATE) }
    var umstieg by remember { mutableIntStateOf(prefs.getInt("umstieg", 15)) }
    var waehlt by rememberSaveable { mutableStateOf<String?>(null) }

    val feld = waehlt
    if (feld != null) {
        OrtsWahl(if (feld == "von") "Start" else "Ziel", speicher, abbrechen = { waehlt = null }) { ort ->
            if (feld == "von") model.von = ort else model.nach = ort
            waehlt = null
        }
        return
    }
    val suchen: () -> Unit = { scope.launch { model.suchen(context, umstieg) } }

    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)) {
        item { Text("Reise", fontSize = 32.sp, fontWeight = FontWeight.Bold) }
        item {
            ElevatedCard {
                Column(Modifier.padding(horizontal = 14.dp, vertical = 6.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            OrtsKnopf("Von", model.von) { waehlt = "von" }
                            HorizontalDivider()
                            OrtsKnopf("Nach", model.nach) { waehlt = "nach" }
                        }
                        IconButton({ val v = model.von; model.von = model.nach; model.nach = v }) {
                            Icon(Icons.Filled.SwapVert, "Start und Ziel tauschen", tint = appAkzent())
                        }
                    }
                    HorizontalDivider()
                    AbfahrtZeile(model)
                    HorizontalDivider()
                    UmstiegZeile(umstieg) { umstieg = it; prefs.edit().putInt("umstieg", it).apply() }
                    Button(suchen, enabled = model.von != null && model.nach != null && !model.laedt,
                        modifier = Modifier.fillMaxWidth().padding(top = 8.dp).heightIn(min = 48.dp)) {
                        Text(if (model.laedt) "Prüfe Aufzüge …" else "Verbindungen suchen", fontSize = 16.sp)
                    }
                    val von = model.von
                    val nach = model.nach
                    if (von != null && nach != null) {
                        val strecke = Strecke(von, nach)
                        val da = speicher.strecken.value.any { it.id == strecke.id }
                        TextButton({ speicher.umschalten(strecke) },
                            Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                            Icon(if (da) Icons.Filled.Favorite else Icons.Filled.FavoriteBorder, null)
                            Spacer(Modifier.width(8.dp))
                            Text(if (da) "Strecke gemerkt" else "Strecke merken")
                        }
                    }
                }
            }
        }
        if (model.laedt) item { LinearProgressIndicator(Modifier.fillMaxWidth()) }
        model.fehler?.let { item { Klein(it) } }

        if (model.reisen.isNotEmpty()) {
            item { Kopf("Verbindungen") }
            items(model.reisen) { r ->
                ElevatedCard(onClick = { model.offen = r }) { ReiseZeile(r) }
            }
            model.stand?.let { item { Klein("Aufzüge Stand ${uhr(it)}. Vor der Abfahrt noch einmal prüfen.") } }
        } else if (model.gesucht) item { Klein("Keine Verbindung gefunden.") }

        val strecken = speicher.strecken.value
        if (strecken.isNotEmpty()) {
            item { Kopf("Meine Strecken") }
            items(strecken) { s ->
                MerkZeile("${s.von.name} – ${s.nach.name}", null, "Verbindungen ab jetzt suchen",
                    "Strecke ${s.von.name} – ${s.nach.name} entfernen", enabled = !model.laedt,
                    onOpen = {
                        model.von = s.von; model.nach = s.nach
                        model.abfahrt = System.currentTimeMillis(); suchen()
                    }, onEntfernen = { speicher.umschalten(s) })
            }
        }
        val reisen = speicher.reisen.value
        if (reisen.isNotEmpty()) {
            item { Kopf("Gemerkte Reisen") }
            items(reisen) { r -> GemerkteZeile(r, speicher) { model.gemerktOffen = r } }
        }
        item { Quellen() }
    }
}

@Composable
private fun OrtsKnopf(titel: String, ort: ReiseOrt?, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClickLabel = "Bahnhof wählen", role = Role.Button, onClick = onClick)
        .heightIn(min = 52.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(titel, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.width(56.dp))
        Text(ort?.name ?: "Bahnhof wählen",
            fontWeight = if (ort == null) FontWeight.Normal else FontWeight.SemiBold,
            color = if (ort == null) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface)
    }
}

@Composable
private fun AbfahrtZeile(model: ReiseModel) {
    val context = LocalContext.current
    val zeit = lokal(model.abfahrt)
    fun setze(t: LocalDateTime) { model.abfahrt = t.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli() }
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp), verticalAlignment = Alignment.CenterVertically) {
        Text("Abfahrt", Modifier.weight(1f))
        TextButton({
            DatePickerDialog(context, { _, j, m, t ->
                setze(LocalDateTime.of(java.time.LocalDate.of(j, m + 1, t), lokal(model.abfahrt).toLocalTime()))
            }, zeit.year, zeit.monthValue - 1, zeit.dayOfMonth).apply {
                datePicker.minDate = System.currentTimeMillis() - 1000
            }.show()
        }) { Text(zeit.format(DateTimeFormatter.ofPattern("d. MMM yyyy", Locale.GERMAN))) }
        TextButton({
            TimePickerDialog(context, { _, h, m -> setze(lokal(model.abfahrt).withHour(h).withMinute(m)) },
                zeit.hour, zeit.minute, true).show()
        }) { Text(uhr(model.abfahrt)) }
    }
}

@Composable
private fun UmstiegZeile(wert: Int, onWahl: (Int) -> Unit) {
    var auf by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp), verticalAlignment = Alignment.CenterVertically) {
        Text("Zeit zum Umsteigen", Modifier.weight(1f))
        Box {
            TextButton({ auf = true }) { Text("mind. $wert Min."); Icon(Icons.Filled.ArrowDropDown, null) }
            DropdownMenu(auf, { auf = false }) {
                listOf(5, 10, 15, 20, 30, 45).forEach { m ->
                    DropdownMenuItem(text = { Text("mind. $m Min.") }, onClick = { auf = false; onWahl(m) })
                }
            }
        }
    }
}

@Composable
private fun ReiseZeile(r: Reise) {
    Column(Modifier.fillMaxWidth().padding(14.dp).semantics(mergeDescendants = true) {},
        verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("${uhr(r.abfahrt)} – ${uhr(r.ankunft)}", fontSize = 18.sp, fontWeight = FontWeight.SemiBold,
                modifier = Modifier.weight(1f))
            StandPille(r.stand)
        }
        Text("${r.linien.joinToString(", ")} · ${r.dauerText} · ${r.umstiegsText}", fontSize = 14.sp)
        r.hinweis?.let { Klein(it) }
    }
}

/** Die Aussage steht im Text, Farbe ist nur Zusatz. */
@Composable
private fun StandPille(stand: WegStand) {
    val farbe = standFarbe(stand)
    Text(stand.titel, fontSize = 12.sp, fontWeight = FontWeight.Bold, color = farbe,
        modifier = Modifier.background(farbe.copy(alpha = 0.16f), RoundedCornerShape(50))
            .padding(horizontal = 10.dp, vertical = 4.dp))
}

@Composable
private fun standFarbe(stand: WegStand): Color {
    val dunkel = isSystemInDarkTheme()
    return when (stand) {
        WegStand.FREI -> if (dunkel) Color(0xFF4CD471) else Color(0xFF1E7A3C)
        WegStand.GLEIS_OFFEN -> MaterialTheme.colorScheme.onSurfaceVariant
        WegStand.UNKLAR -> if (dunkel) Color(0xFFFFD60A) else Color(0xFF805600)
        WegStand.BLOCKIERT -> if (dunkel) Color(0xFFFF7A70) else Color(0xFFB3261E)
    }
}

private fun standSymbol(stand: WegStand): ImageVector = when (stand) {
    WegStand.FREI -> Icons.Filled.CheckCircle
    WegStand.GLEIS_OFFEN -> Icons.Filled.Schedule
    WegStand.UNKLAR -> Icons.Filled.Info
    WegStand.BLOCKIERT -> Icons.Filled.Warning
}

/** Zeile mit zwei getrennten Tippflächen: Text öffnet, Herz entfernt. */
@Composable
private fun MerkZeile(titel: String, unter: String?, aktion: String, entfernen: String, enabled: Boolean = true,
                      onOpen: () -> Unit, onEntfernen: () -> Unit) {
    ElevatedCard {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)
                .clickable(enabled = enabled, onClickLabel = aktion, role = Role.Button, onClick = onOpen)
                .heightIn(min = 56.dp).padding(horizontal = 14.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.Center) {
                Text(titel, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                unter?.let { Klein(it) }
            }
            IconButton(onEntfernen) { Icon(Icons.Filled.Favorite, entfernen, tint = appAkzent()) }
        }
    }
}

@Composable
private fun GemerkteZeile(r: GemerkteReise, speicher: ReiseSpeicher, onOpen: () -> Unit) {
    var fragt by remember { mutableStateOf(false) }
    val hilfe = if (r.hilfeAngemeldet != null) "Einstiegshilfe angemeldet"
        else "Einstiegshilfe nicht als angemeldet markiert"
    MerkZeile(r.suche.titel,
        "${tag(r.abfahrt)}, ${uhr(r.abfahrt)} – ${uhr(r.ankunft)}\n${r.linien.joinToString(", ")}\n$hilfe",
        "Reise öffnen", "Reise ${r.suche.titel} nicht mehr merken", onOpen = onOpen,
        onEntfernen = { if (r.hilfeAngemeldet != null) fragt = true else speicher.entferne(r) })
    if (fragt) EntfernenFrage({ fragt = false }) { fragt = false; speicher.entferne(r) }
}

/** Mit der Reise ginge auch die Anmeldung samt Notiz verloren. */
@Composable
private fun EntfernenFrage(abbrechen: () -> Unit, entfernen: () -> Unit) {
    AlertDialog(onDismissRequest = abbrechen,
        title = { Text("Reise nicht mehr merken?") },
        text = { Text("Dein Vermerk zur Einstiegshilfe wird mit gelöscht. " +
            "Die Anmeldung bei der Bahn bleibt bestehen.") },
        confirmButton = { TextButton(entfernen) { Text("Reise entfernen") } },
        dismissButton = { TextButton(abbrechen) { Text("Abbrechen") } })
}

@Composable
private fun Quellen() {
    val context = LocalContext.current
    Column(Modifier.padding(top = 12.dp)) {
        Klein("Geprüft wird der Weg zum Gleis, nicht der Einstieg in den Zug. Angaben ohne Gewähr.")
        TextButton({ context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(ReiseApi.QUELLEN))) },
            contentPadding = PaddingValues(0.dp)) { Text("Fahrplandaten: Transitous und Quellen", fontSize = 13.sp) }
        Klein("Aufzüge: Deutsche Bahn (FaSta, CC BY 4.0) und Verkehrsverbünde. " +
            "Bahnsteige: DB InfraGO (OpenStation), Stand Dezember 2026.")
    }
}

// ---- Bahnhof wählen -------------------------------------------------------------

@Composable
private fun OrtsWahl(titel: String, speicher: ReiseSpeicher, abbrechen: () -> Unit, waehlen: (ReiseOrt) -> Unit) {
    BackHandler(onBack = abbrechen)
    var text by rememberSaveable { mutableStateOf("") }
    var treffer by remember { mutableStateOf<List<ReiseOrt>>(emptyList()) }
    var laedt by remember { mutableStateOf(false) }
    var fehler by remember { mutableStateOf(false) }
    val anfrage = text.trim()

    LaunchedEffect(anfrage) {
        fehler = false
        if (anfrage.length < 3) { treffer = emptyList(); return@LaunchedEffect }
        delay(400)                       // nicht bei jedem Tastendruck fragen
        laedt = true
        try {
            treffer = ReiseApi.orte(anfrage)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            treffer = emptyList(); fehler = true
        } finally {
            laedt = false
        }
    }

    Column(Modifier.fillMaxSize().padding(16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(titel, fontSize = 24.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            TextButton(abbrechen) { Text("Abbrechen") }
        }
        OutlinedTextField(text, { text = it }, Modifier.fillMaxWidth().padding(vertical = 8.dp),
            placeholder = { Text("Bahnhof, z.B. Pinneberg") },
            leadingIcon = { Icon(Icons.Filled.Search, null) }, singleLine = true)
        if (laedt) LinearProgressIndicator(Modifier.fillMaxWidth())
        if (fehler) Klein("Suche gerade nicht erreichbar.")
        LazyColumn(Modifier.weight(1f)) {
            if (anfrage.length < 3) {
                val orte = speicher.orte.value
                if (orte.isEmpty()) item {
                    Klein("Such einen Bahnhof und tippe auf das Herz. Dann steht er beim nächsten Mal hier.")
                } else {
                    item { Kopf("Favoriten") }
                    items(orte) { OrtZeile(it, speicher, waehlen) }
                }
            } else items(treffer) { OrtZeile(it, speicher, waehlen) }
        }
    }
}

@Composable
private fun OrtZeile(ort: ReiseOrt, speicher: ReiseSpeicher, waehlen: (ReiseOrt) -> Unit) {
    val da = speicher.orte.value.any { it.id == ort.id }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.weight(1f).clickable(onClickLabel = "Auswählen", role = Role.Button) { waehlen(ort) }
            .heightIn(min = 56.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(if (ort.istBahnhof) Icons.Filled.Train else Icons.Filled.Place, null, tint = appAkzent())
            Spacer(Modifier.width(12.dp))
            Column {
                Text(ort.name)
                ort.gebiet?.takeIf { it != ort.name }?.let { Klein(it) }
            }
        }
        IconButton({ speicher.umschalten(ort) }) {
            Icon(if (da) Icons.Filled.Favorite else Icons.Filled.FavoriteBorder,
                if (da) "${ort.name} aus Favoriten entfernen" else "${ort.name} als Favorit speichern",
                tint = appAkzent())
        }
    }
    HorizontalDivider()
}

// ---- Eine Verbindung --------------------------------------------------------------

/** Holt die gemerkte Verbindung neu und zeigt sie mit dem aktuellen Aufzugsstand. */
@Composable
private fun GemerkteReiseScreen(gemerkt: GemerkteReise, zurueck: () -> Unit) {
    val context = LocalContext.current
    val speicher = remember { ReiseSpeicher.get(context) }
    var reise by remember { mutableStateOf<Reise?>(null) }
    var stand by remember { mutableStateOf<Long?>(null) }
    var meldung by remember { mutableStateOf<String?>(null) }
    var lauf by remember { mutableIntStateOf(0) }

    LaunchedEffect(lauf) {
        meldung = null
        try {
            // Aus dem Speicher lesen: Dort steht die neueste Kennung.
            val neuester = speicher.reisen.value.firstOrNull { it.id == gemerkt.id } ?: gemerkt
            val r = ReisePruefer.neu(context).aktuell(neuester)
            r?.let { speicher.setzeVerbindungsId(it) }
            reise = r; stand = System.currentTimeMillis()
            if (r == null) meldung = "Diese Verbindung wurde nicht mehr gefunden. " +
                "Vielleicht hat sich der Fahrplan geändert. Bitte neu suchen."
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            // Keinen alten Stand stehen lassen, der wie ein aktueller aussieht.
            reise = null
            meldung = "Verbindung gerade nicht erreichbar."
        }
    }

    val r = reise
    if (r != null) { ReiseDetail(r, stand, neuLaden = { reise = null; lauf++ }, zurueck = zurueck); return }
    BackHandler(onBack = zurueck)
    Column(Modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        DetailKopf(zurueck) {}
        Text(gemerkt.suche.titel, fontSize = 22.sp, fontWeight = FontWeight.Bold)
        Text("${tag(gemerkt.abfahrt)}, ${uhr(gemerkt.abfahrt)} – ${uhr(gemerkt.ankunft)}")
        val m = meldung
        if (m == null) { LinearProgressIndicator(Modifier.fillMaxWidth()); Klein("Prüfe Aufzüge …") }
        else {
            Text(m)
            OutlinedButton({ lauf++ }) { Text("Noch einmal versuchen") }
            if (gemerkt.hilfeAngemeldet != null) {
                gemerkt.hilfeNotiz?.let { Text("Notiz: $it") }
                AnrufKnopf()
            }
        }
    }
}

@Composable
private fun DetailKopf(zurueck: () -> Unit, rechts: @Composable RowScope.() -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        IconButton(zurueck) { Icon(Icons.Filled.ArrowBack, "Zurück") }
        Text("Verbindung", fontSize = 20.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
        rechts()
    }
}

@Composable
private fun ReiseDetail(reise: Reise, stand: Long?, neuLaden: (() -> Unit)? = null, zurueck: () -> Unit) {
    BackHandler(onBack = zurueck)
    val context = LocalContext.current
    val speicher = remember { ReiseSpeicher.get(context) }
    val id = GemerkteReise.aus(reise).id
    val gemerkt = speicher.reisen.value.firstOrNull { it.id == id }
    var fragt by remember { mutableStateOf(false) }
    if (fragt) EntfernenFrage({ fragt = false }) { fragt = false; speicher.umschalten(reise) }

    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        item {
            DetailKopf(zurueck) {
                neuLaden?.let { IconButton(it) { Icon(Icons.Filled.Refresh, "Neu prüfen") } }
                IconButton({ if (gemerkt?.hilfeAngemeldet != null) fragt = true else speicher.umschalten(reise) }) {
                    Icon(if (gemerkt != null) Icons.Filled.Favorite else Icons.Filled.FavoriteBorder,
                        if (gemerkt != null) "Reise nicht mehr merken" else "Reise merken", tint = appAkzent())
                }
            }
        }
        item { Uebersicht(reise, stand) }
        item { Kopf("Halte") }
        item {
            ElevatedCard {
                Column(Modifier.padding(horizontal = 14.dp)) {
                    reise.halte.forEachIndexed { i, h ->
                        if (i > 0) HorizontalDivider()
                        HaltZeile(h)
                    }
                }
            }
        }
        item { Kopf("Einstieg in den Zug") }
        item { Einstieg(reise, gemerkt, speicher) }
    }
}

@Composable
private fun Uebersicht(r: Reise, stand: Long?) {
    ElevatedCard {
        Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(r.suche.titel, fontSize = 22.sp, fontWeight = FontWeight.Bold)
            Klein("${tag(r.abfahrt)}, ${uhr(r.abfahrt)} – ${uhr(r.ankunft)}, ${r.dauerText}")
            val frei = r.halte.count { it.pruefung.stand == WegStand.FREI }
            StandText(r.stand, if (r.stand == WegStand.BLOCKIERT) "Dein Weg ist blockiert"
                else "$frei von ${r.halte.size} Wegen bestätigt", 17)
            r.hinweis?.let { Text(it, fontSize = 15.sp) }
            stand?.let { Klein("Aufzüge Stand ${uhr(it)}. Vor der Abfahrt noch einmal prüfen.") }
        }
    }
}

@Composable
private fun StandText(stand: WegStand, text: String, groesse: Int) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(standSymbol(stand), null, tint = standFarbe(stand), modifier = Modifier.size(20.dp))
        Spacer(Modifier.width(8.dp))
        Text(text, fontSize = groesse.sp, fontWeight = FontWeight.SemiBold, color = standFarbe(stand))
    }
}

@Composable
private fun HaltZeile(h: ReiseHalt) {
    Column(Modifier.fillMaxWidth().padding(vertical = 12.dp).semantics(mergeDescendants = true) {},
        verticalArrangement = Arrangement.spacedBy(6.dp)) {
        h.davor?.let { Klein(it) }
        Row {
            Text(uhr(h.zeit), fontWeight = FontWeight.Bold, modifier = Modifier.widthIn(min = 60.dp))
            Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(h.ortText, fontWeight = FontWeight.SemiBold)
                StandText(h.pruefung.stand, "${h.rolle}: ${h.pruefung.titel}", 15)
                if (h.pruefung.text.isNotEmpty()) Klein(h.pruefung.text)
                h.pruefung.bahnsteig?.let { Klein(it) }
            }
        }
    }
}

@Composable
private fun Einstieg(r: Reise, gemerkt: GemerkteReise?, speicher: ReiseSpeicher) {
    val an = gemerkt?.hilfeAngemeldet != null
    ElevatedCard {
        Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (r.unbestaetigt.isNotEmpty() && !an) Text("Ob du mit Rollstuhl mitfahren kannst, ist nicht " +
                "bestätigt für: ${r.unbestaetigt.joinToString(", ")}. " +
                "Die Mobilitätsservice-Zentrale klärt das und organisiert Hilfe.", fontSize = 15.sp)
            if (r.unbestaetigtStadtbahn.isNotEmpty()) Text("Auch für " +
                "${r.unbestaetigtStadtbahn.joinToString(", ")} ist die Mitnahme nicht bestätigt. " +
                "Auskunft gibt der örtliche Verkehrsbetrieb.", fontSize = 15.sp)
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
                .toggleable(an, role = Role.Switch) { speicher.setzeHilfe(r, it) }, verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text("Einstiegshilfe angemeldet")
                    gemerkt?.hilfeAngemeldet?.let { Klein("Von dir bestätigt am ${tag(it)}") }
                }
                Switch(an, onCheckedChange = null)
            }
            if (an) {
                var notiz by remember { mutableStateOf(gemerkt?.hilfeNotiz.orEmpty()) }
                OutlinedTextField(notiz, { notiz = it; speicher.setzeNotiz(r, it) }, Modifier.fillMaxWidth(),
                    label = { Text("Auftragsnummer oder Treffpunkt") })
            }
            AnrufKnopf()
            Klein(if (an) "Gilt nur für diese Verbindung. Nimmst du eine andere oder fällt ein Zug aus, " +
                "sag der Mobilitätsservice-Zentrale Bescheid."
                else "Der Schalter ist dein Vermerk, die App meldet nichts bei der Bahn an. " +
                "Die Reise wird dabei gemerkt.")
        }
    }
}

@Composable
private fun AnrufKnopf() {
    val context = LocalContext.current
    OutlinedButton({
        // Tablets ohne Telefon haben keine passende App.
        runCatching { context.startActivity(Intent(Intent.ACTION_DIAL, Uri.parse("tel:+493065212888"))) }
    }, Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
        Icon(Icons.Filled.Phone, null); Spacer(Modifier.width(8.dp)); Text("030 65212888 anrufen")
    }
}

// ---- Kleinteile -------------------------------------------------------------------

@Composable
private fun Kopf(text: String) = Text(text, fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
    color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 12.dp))

@Composable
private fun Klein(text: String) = Text(text, fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)

private fun lokal(ms: Long): LocalDateTime = LocalDateTime.ofInstant(Instant.ofEpochMilli(ms), ZoneId.systemDefault())
private fun uhr(ms: Long): String = lokal(ms).format(DateTimeFormatter.ofPattern("H:mm"))
private fun tag(ms: Long): String = lokal(ms).format(DateTimeFormatter.ofPattern("EE, d. MMM", Locale.GERMAN))
