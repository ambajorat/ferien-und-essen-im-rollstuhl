package de.bajorat.barrierefreiunterwegs.ui

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.bajorat.barrierefreiunterwegs.data.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.net.URL

/** Nutzer-Belege (Detail + Fotos) anzeigen und einreichen – wie iOS BelegeSection. */
@Composable
fun BelegeBereich(art: BelegArt, key: String, name: String) {
    var belege by remember(key) { mutableStateOf<List<Beleg>>(emptyList()) }
    var zeigeSheet by remember { mutableStateOf(false) }
    var version by remember { mutableIntStateOf(0) }
    LaunchedEffect(key, version) { belege = Belege.laden(key) }

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text("Nutzer-Belege", fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
        belege.forEach { b ->
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Row(horizontalArrangement = Arrangement.SpaceBetween, modifier = Modifier.fillMaxWidth()) {
                    Text(art.label(b.kategorie), color = appAkzent(), fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                    b.einreicher?.takeIf { it.isNotBlank() }?.let {
                        Text(it, fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
                b.text?.takeIf { it.isNotBlank() }?.let { Text(it, fontSize = 14.sp) }
                b.foto_urls?.takeIf { it.isNotEmpty() }?.let { urls ->
                    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        urls.forEach { NetzBild(it, 110.dp) }
                    }
                }
            }
        }
        if (belege.isEmpty()) Text("Noch keine Belege – sei die erste Person, die hilft.",
            fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
        TextButton(onClick = { zeigeSheet = true }) { Text("📷 Detail vorschlagen / Foto senden") }
        Text("Fotos und Angaben von Nutzern als Nachweis der Barrierefreiheit – geprüft vor Veröffentlichung.",
            fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
    if (zeigeSheet) BelegSheet(art, key, name) { zeigeSheet = false; version++ }
}

/** Kleiner Bild-Lader ohne Zusatz-Bibliothek (Fotos sind bereits verkleinert hochgeladen). */
@Composable
fun NetzBild(url: String, groesse: androidx.compose.ui.unit.Dp) {
    var bmp by remember(url) { mutableStateOf<Bitmap?>(null) }
    LaunchedEffect(url) {
        bmp = withContext(Dispatchers.IO) {
            runCatching {
                val bytes = URL(url).openStream().use { it.readBytes() }
                val opt = BitmapFactory.Options().apply { inSampleSize = 4 }
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opt)
            }.getOrNull()
        }
    }
    Box(Modifier.size(groesse).clip(RoundedCornerShape(10.dp))) {
        bmp?.let { Image(it.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
            ?: Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.surfaceVariant) {}
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun BelegSheet(art: BelegArt, key: String, name: String, onDone: () -> Unit) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var kategorie by remember { mutableStateOf(art.kategorien.first().first) }
    var text by remember { mutableStateOf("") }
    var einreicher by remember { mutableStateOf("") }
    var osm by remember { mutableStateOf(false) }
    var fotos by remember { mutableStateOf<List<Uri>>(emptyList()) }
    var sendet by remember { mutableStateOf(false) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(4)) { fotos = it }

    ModalBottomSheet(onDismissRequest = onDone) {
        Column(Modifier.padding(horizontal = 20.dp).padding(bottom = 32.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text("Detail vorschlagen", fontSize = 20.sp, fontWeight = FontWeight.Bold)
            Text(name, color = MaterialTheme.colorScheme.onSurfaceVariant)
            ChipZeile {
                art.kategorien.forEach { (k, label) ->
                    FilterChip(selected = kategorie == k, onClick = { kategorie = k }, label = { Text(label) })
                }
            }
            OutlinedTextField(text, { text = it }, label = { Text("Beschreibung") },
                placeholder = { Text(if (art == BelegArt.RESTAURANT) "z. B. Rampe am Seiteneingang, WC im EG" else "z. B. Dusche befahrbar, Türen 90 cm") },
                minLines = 2, modifier = Modifier.fillMaxWidth())
            Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedButton(onClick = { picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }) {
                    Text(if (fotos.isEmpty()) "Fotos auswählen" else "${fotos.size} Foto(s) · ändern")
                }
                Text("max. 4, ohne Personen", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (art == BelegArt.RESTAURANT) Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                Switch(osm, { osm = it }); Spacer(Modifier.width(8.dp))
                Text("Angabe (ohne Foto/Name) an OpenStreetMap übermitteln", fontSize = 13.sp)
            }
            OutlinedTextField(einreicher, { einreicher = it }, label = { Text("Dein Name (optional)") },
                singleLine = true, modifier = Modifier.fillMaxWidth())
            Button(enabled = !sendet && (text.isNotBlank() || fotos.isNotEmpty()), modifier = Modifier.fillMaxWidth(),
                onClick = {
                    scope.sicher(ctx) {
                        sendet = true
                        val urls = fotos.mapNotNull { uri -> jpegVerkleinert(ctx, uri)?.let { Belege.fotoHochladen(it) } }
                        val ok = Belege.senden(key, kategorie, text, urls, einreicher, osm)
                        sendet = false
                        Toast.makeText(ctx, if (ok) "Danke! Dein Beitrag wird geprüft." else "Senden fehlgeschlagen – Internet prüfen.", Toast.LENGTH_LONG).show()
                        if (ok) onDone()
                    }
                }) { Text(if (sendet) "Sendet …" else "Absenden") }
        }
    }
}

/** Foto aus der Galerie → JPEG, max. 1600 px Kante (wie iOS verkleinert()). */
private suspend fun jpegVerkleinert(ctx: Context, uri: Uri): ByteArray? = withContext(Dispatchers.IO) {
    runCatching {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        ctx.contentResolver.openInputStream(uri)!!.use { BitmapFactory.decodeStream(it, null, bounds) }
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / sample > 1600) sample *= 2
        val bmp = ctx.contentResolver.openInputStream(uri)!!.use {
            BitmapFactory.decodeStream(it, null, BitmapFactory.Options().apply { inSampleSize = sample })
        } ?: return@runCatching null
        ByteArrayOutputStream().also { bmp.compress(Bitmap.CompressFormat.JPEG, 70, it) }.toByteArray()
    }.getOrNull()
}
