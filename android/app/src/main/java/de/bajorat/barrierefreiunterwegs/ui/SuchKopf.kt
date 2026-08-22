package de.bajorat.barrierefreiunterwegs.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.List
import androidx.compose.material.icons.filled.MyLocation
import androidx.compose.material.icons.filled.Place
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch

/* Bausteine für den schlanken Eingabekopf (wie iOS 1.6): EIN Suchfeld, eine
   Chip-Zeile (Filter-Knopf + Gemerkt + aktive Filter) und eine Kontextzeile.
   Die Feinfilter wohnen in einem Bottom-Sheet. */

/** Titelzeile mit Karte/Liste-Umschalter rechts (ersetzt die Liste/Karte-Zeile). */
@Composable
fun TitelZeile(titel: String, karte: Boolean, onKarte: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(titel, fontSize = 28.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        IconButton(onClick = { onKarte(!karte) }) {
            Icon(if (karte) Icons.Filled.List else Icons.Filled.Place,
                if (karte) "Liste zeigen" else "Karte zeigen", tint = appAkzent())
        }
    }
}

/** Gemeinsames Suchfeld für Ort/Adresse UND Namen. Rechts: Löschen (bei Text)
 *  oder der Standort-Pfeil (bei leerem Feld). */
@Composable
fun EinheitsSuchFeld(
    wert: String, onWert: (String) -> Unit, hinweis: String, sucht: Boolean,
    onAbsenden: () -> Unit, onStandort: () -> Unit, onLoeschen: () -> Unit,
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
            when {
                sucht -> CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                wert.isNotEmpty() -> IconButton(onClick = { schliessen(); onLoeschen() }) {
                    Icon(Icons.Filled.Close, "Eingabe löschen")
                }
                else -> IconButton(onClick = { schliessen(); onStandort() }) {
                    Icon(Icons.Filled.MyLocation, "Meinen Standort verwenden", tint = appAkzent())
                }
            }
        },
        singleLine = true,
        keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(
            imeAction = androidx.compose.ui.text.input.ImeAction.Search),
        keyboardActions = androidx.compose.foundation.text.KeyboardActions(onSearch = { schliessen(); onAbsenden() }),
        shape = RoundedCornerShape(12.dp),
        modifier = Modifier.fillMaxWidth(),
    )
}

/** „Filter" bzw. „Filter · 2" – öffnet das Sheet; hervorgehoben, sobald etwas aktiv ist. */
@Composable
fun FilterKnopfChip(anzahl: Int, onClick: () -> Unit) {
    FilterChip(selected = anzahl > 0, onClick = onClick,
        leadingIcon = { Icon(Icons.Filled.Tune, null, Modifier.size(18.dp)) },
        label = { Text(if (anzahl == 0) "Filter" else "Filter · $anzahl") })
}

/** Aktiver Filter als entfernbarer Chip („ab 6 Punkten ✕"). */
@Composable
fun AktivFilterChip(text: String, onEntfernen: () -> Unit) {
    InputChip(selected = true, onClick = onEntfernen,
        label = { Text(text) },
        trailingIcon = { Icon(Icons.Filled.Close, "Filter $text entfernen", Modifier.size(16.dp)) })
}

/** Dezente Zeile unter den Chips: worauf sich die Liste bezieht + Trefferzahl,
 *  optional mit einer Textaktion rechts („Als Ort suchen"). */
@Composable
fun KontextZeile(text: String, aktionText: String? = null, onAktion: (() -> Unit)? = null) {
    Row(Modifier.fillMaxWidth().padding(top = 2.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(text, color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp,
            maxLines = 1, modifier = Modifier.weight(1f))
        if (aktionText != null && onAktion != null) {
            TextButton(onClick = onAktion, contentPadding = PaddingValues(horizontal = 8.dp, vertical = 0.dp),
                modifier = Modifier.height(28.dp)) {
                Text(aktionText, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            }
        }
    }
}

/** Rahmen für die Filter-Sheets: Titel, „Zurücksetzen", Inhalt, unten ein Knopf mit
 *  Trefferzahl. Änderungen wirken sofort (Live-Vorschau). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FilterSheet(knopfText: String, onZuruecksetzen: () -> Unit, onClose: () -> Unit,
                inhalt: @Composable ColumnScope.() -> Unit) {
    ModalBottomSheet(onDismissRequest = onClose) {
        Column(Modifier.padding(horizontal = 20.dp).padding(bottom = 24.dp)
            .verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Filter", fontSize = 22.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                TextButton(onClick = onZuruecksetzen) { Text("Zurücksetzen") }
            }
            inhalt()
            Button(onClick = onClose, modifier = Modifier.fillMaxWidth().height(48.dp)) { Text(knopfText) }
        }
    }
}

@Composable
fun SheetTitel(text: String) =
    Text(text, fontWeight = FontWeight.SemiBold, fontSize = 16.sp)

@Composable
fun SheetHinweis(text: String) =
    Text(text, color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp)

/** Segment-Auswahl (wie iOS Picker.segmented). */
@Composable
fun <T> SegmentAuswahl(optionen: List<Pair<String, T>>, wert: T, onChange: (T) -> Unit) {
    SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
        optionen.forEachIndexed { i, (label, v) ->
            SegmentedButton(selected = wert == v, onClick = { onChange(v) },
                shape = SegmentedButtonDefaults.itemShape(i, optionen.size)) { Text(label) }
        }
    }
}

@Composable
fun PunkteAuswahl(schwelle: Int, onChange: (Int) -> Unit) =
    SegmentAuswahl(listOf("alle" to 0, "5+" to 5, "6+" to 6, "7+" to 7, "8+" to 8), schwelle, onChange)

@Composable
fun SchalterZeile(text: String, wert: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(text, modifier = Modifier.weight(1f))
        Switch(checked = wert, onCheckedChange = onChange)
    }
}
