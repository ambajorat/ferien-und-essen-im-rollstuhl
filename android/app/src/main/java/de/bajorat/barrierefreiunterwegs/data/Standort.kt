package de.bajorat.barrierefreiunterwegs.data

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import androidx.core.content.ContextCompat
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.coroutines.resume

/** Standort ohne Play-Services (LocationManager) – passt zum Store-freien Vertrieb. */
object Standort {

    fun fein(context: Context) =
        ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
    fun erlaubt(context: Context) = fein(context) ||
        ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED

    /** Was ist schiefgegangen? Für einen Hinweis an den Nutzer. */
    fun problem(context: Context): String? {
        if (!erlaubt(context)) return "Standort-Berechtigung fehlt – bitte in den Android-Einstellungen für diese App erlauben."
        val lm = context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        val an = listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)
            .any { runCatching { lm.isProviderEnabled(it) }.getOrDefault(false) }
        if (!an) return "Standort ist am Gerät ausgeschaltet – bitte GPS/Standort in den Schnelleinstellungen aktivieren."
        return null
    }

    /** Erst frischer Fix von allen verfügbaren Providern gleichzeitig (schnellster gewinnt,
     *  15 s), sonst letzte bekannte Position. Bei „ungefährer“ Berechtigung ohne GPS. */
    @SuppressLint("MissingPermission")
    suspend fun aktuell(context: Context): Pair<Double, Double>? {
        if (!erlaubt(context)) return null
        val lm = context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        val kandidaten = buildList {
            if (Build.VERSION.SDK_INT >= 31) add(LocationManager.FUSED_PROVIDER)
            add(LocationManager.NETWORK_PROVIDER)
            if (fein(context)) add(LocationManager.GPS_PROVIDER)
        }.filter { runCatching { lm.isProviderEnabled(it) }.getOrDefault(false) }

        val frisch = withTimeoutOrNull(15_000) {
            suspendCancellableCoroutine<Pair<Double, Double>?> { cont ->
                var fertig = false
                val listener = object : LocationListener {
                    override fun onLocationChanged(loc: Location) {
                        if (fertig) return
                        fertig = true
                        runCatching { lm.removeUpdates(this) }
                        cont.resume(loc.latitude to loc.longitude)
                    }
                    @Deprecated("Deprecated in Java") override fun onStatusChanged(p: String?, s: Int, e: android.os.Bundle?) {}
                    override fun onProviderEnabled(p: String) {}
                    override fun onProviderDisabled(p: String) {}
                }
                var gestartet = 0
                kandidaten.forEach { p ->
                    runCatching {
                        lm.requestLocationUpdates(p, 1000L, 0f, listener, context.mainLooper); gestartet++
                    }
                }
                if (gestartet == 0) cont.resume(null)
                cont.invokeOnCancellation { runCatching { lm.removeUpdates(listener) } }
            }
        }
        if (frisch != null) return frisch
        // Rückfall: letzte bekannte Position irgendeines Providers (auch ohne Fix brauchbar).
        return lm.allProviders.mapNotNull { runCatching { lm.getLastKnownLocation(it) }.getOrNull() }
            .maxByOrNull { it.time }?.let { it.latitude to it.longitude }
    }

    /** Route in der Karten-App des Geräts (geo:-Intent, jede Karten-App kann das). */
    fun route(context: Context, lat: Double, lon: Double, name: String) {
        val uri = Uri.parse("geo:$lat,$lon?q=$lat,$lon(${Uri.encode(name)})")
        runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, uri)) }
            .onFailure {
                context.startActivity(Intent(Intent.ACTION_VIEW,
                    Uri.parse("https://www.openstreetmap.org/?mlat=$lat&mlon=$lon#map=18/$lat/$lon")))
            }
    }
}
