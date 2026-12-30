package de.bajorat.barrierefreiunterwegs

import android.Manifest
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.launch
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Accessible
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Restaurant
import androidx.compose.material.icons.filled.Train
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import de.bajorat.barrierefreiunterwegs.data.Feeds
import de.bajorat.barrierefreiunterwegs.data.Standort
import de.bajorat.barrierefreiunterwegs.ui.*
import kotlinx.coroutines.CompletableDeferred

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val feeds = Feeds(applicationContext)
        // Feeds direkt beim Start im Hintergrund laden (~3 MB gzip) – die erste
        // Suche ist dann sofort da; danach funktioniert alles offline.
        lifecycleScope.launch {
            runCatching { feeds.restaurants() }; runCatching { feeds.orte() }
            runCatching { feeds.unterkuenfte() }; runCatching { feeds.hamburg() }
        }
        setContent { BarrierefreiTheme { Haupt(feeds) } }
    }
}

@Composable
fun Haupt(feeds: Feeds) {
    val context = LocalContext.current
    var tab by rememberSaveable { mutableIntStateOf(0) }
    val reise = remember { ReiseModel() }
    var standort by remember { mutableStateOf<Pair<Double, Double>?>(null) }

    // Berechtigungs-Dialog als suspendierbare Aktion: fragen → warten → Standort holen.
    var wartend by remember { mutableStateOf<CompletableDeferred<Boolean>?>(null) }
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { res ->
        wartend?.complete(res.values.any { it }); wartend = null
    }
    val standortHolen: suspend () -> Pair<Double, Double>? = {
        if (!Standort.erlaubt(context)) {
            val d = CompletableDeferred<Boolean>()
            wartend = d
            launcher.launch(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
            d.await()
        }
        Standort.aktuell(context).also { standort = it }.also { pos ->
            if (pos == null) android.widget.Toast.makeText(context,
                Standort.problem(context) ?: "Kein Standort-Fix – bitte kurz warten und erneut tippen.",
                android.widget.Toast.LENGTH_LONG).show()
        }
    }

    Scaffold(bottomBar = {
        NavigationBar {
            NavigationBarItem(selected = tab == 0, onClick = { tab = 0 },
                icon = { Icon(Icons.Filled.Restaurant, null) }, label = { Text("Essen") })
            NavigationBarItem(selected = tab == 1, onClick = { tab = 1 },
                icon = { Icon(Icons.Filled.Home, null) }, label = { Text("Ferien") })
            NavigationBarItem(selected = tab == 2, onClick = { tab = 2 },
                icon = { Icon(Icons.Filled.Accessible, null) }, label = { Text("In der Nähe") })
            NavigationBarItem(selected = tab == 3, onClick = { tab = 3 },
                icon = { Icon(Icons.Filled.Train, null) }, label = { Text("Bahnhöfe") })
            NavigationBarItem(selected = tab == 4, onClick = { tab = 4 },
                icon = { Icon(Icons.Filled.Info, null) }, label = { Text("Info") })
        }
    }) { innen ->
        Surface(Modifier.padding(innen)) {
            when (tab) {
                0 -> EssenScreen(feeds, standort, standortHolen)
                1 -> FerienScreen(feeds, standort, standortHolen)
                2 -> NaeheScreen(feeds, standortHolen)
                3 -> BahnhoefeTab(reise, standortHolen)
                else -> InfoScreen()
            }
        }
    }
}
