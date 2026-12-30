package de.bajorat.barrierefreiunterwegs.ui

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.filled.Mail
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.bajorat.barrierefreiunterwegs.data.AppConfig

@Composable
fun InfoScreen() {
    val ctx = LocalContext.current
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text("Info", fontSize = 28.sp, fontWeight = FontWeight.Bold,
            modifier = Modifier.padding(vertical = 12.dp))

        Karte("Über") {
            Text("Barrierefrei unterwegs – barrierefreie Restaurants, Unterkünfte, Toiletten und Parkplätze, kuratiert von André M. Bajorat.")
            Zeile(Icons.Filled.Language, "barrierefrei-unterwegs.info") {
                ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(AppConfig.WEBSITE)))
            }
            Text("Version ${de.bajorat.barrierefreiunterwegs.BuildConfig.VERSION_NAME} " +
                "(${de.bajorat.barrierefreiunterwegs.BuildConfig.VERSION_CODE}) · Android",
                fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }

        Karte("Gefällt dir die App?") {
            Zeile(Icons.Filled.Share, "App empfehlen") {
                val send = Intent(Intent.ACTION_SEND).apply {
                    type = "text/plain"
                    putExtra(Intent.EXTRA_TEXT,
                        "Barrierefrei unterwegs – die App für barrierefreie Restaurants, Unterkünfte, " +
                        "Toiletten und Parkplätze. Kostenlos für Android: ${AppConfig.APK_URL}")
                }
                ctx.startActivity(Intent.createChooser(send, "App empfehlen"))
            }
            Text("Eine Empfehlung hilft, dass mehr Menschen im Rollstuhl die App finden. Danke!",
                fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }

        Karte("Datenquellen") {
            Zeile(Icons.Filled.Language, "© OpenStreetMap-Mitwirkende") {
                ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://www.openstreetmap.org/copyright")))
            }
            Text("Restaurants, Toiletten, Parkplätze und Hotels stammen zum großen Teil aus OpenStreetMap/Wheelmap " +
                "(Community-Daten, nicht persönlich geprüft). Alle Angaben ohne Gewähr – im Zweifel vor dem Besuch " +
                "telefonisch gegenprüfen.", fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Text("Live-Aufzugsstatus: Deutsche Bahn (FaSta, CC BY 4.0), BVG Berlin, HVV Hamburg, " +
                "KVB Köln, MVG München, VGF Frankfurt, BOGESTRA Bochum, brokenlifts.org. " +
                "Wien: Aufzugsstandorte aus Stadt Wien OGD (ohne Live-Status). " +
                "Österreich (übrige): OpenStreetMap (ohne Live-Status). " +
                "Schweiz: Rollstuhl-Zugänglichkeit pro Bahnhof aus SBB BehiG " +
                "(autonom / mit Assistenz / nicht barrierefrei); Aufzugsstandorte " +
                "aus OpenStreetMap – Live-Aufzugsstatus für die Schweiz aktuell " +
                "nicht öffentlich verfügbar.",
                fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }

        Karte("Bahnreisen") {
            Zeile(Icons.Filled.Language, "Fahrplandaten: Transitous und Quellen") {
                ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(de.bajorat.barrierefreiunterwegs.data.ReiseApi.QUELLEN)))
            }
            Text("Verbindungen kommen von Transitous, einem gemeinschaftlich betriebenen Dienst. " +
                "Start und Ziel deiner Suche werden dafür dorthin übertragen.", fontSize = 13.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }

        Karte("Kontakt & Rechtliches") {
            Zeile(Icons.Filled.Mail, "Kontakt / Missbrauch melden") {
                ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("mailto:${AppConfig.KONTAKT}")))
            }
            Text("Keine Werbung. Kein Tracking. Kein Konto nötig. Dein Standort wird nur genutzt, " +
                "um Orte in deiner Nähe zu zeigen – nicht gespeichert.", fontSize = 13.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Spacer(Modifier.height(24.dp))
    }
}

@Composable
private fun Karte(titel: String, inhalt: @Composable ColumnScope.() -> Unit) {
    Column {
        Text(titel, fontWeight = FontWeight.SemiBold, fontSize = 14.sp,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(bottom = 6.dp))
        ElevatedCard {
            Column(Modifier.fillMaxWidth().padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp), content = inhalt)
        }
    }
}

@Composable
private fun Zeile(icon: androidx.compose.ui.graphics.vector.ImageVector, text: String, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Icon(icon, null, tint = appAkzent())
        Text(text, color = appAkzent(), fontWeight = FontWeight.Medium)
    }
}
