package de.bajorat.barrierefreiunterwegs.data

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.Uri
import androidx.core.content.ContextCompat
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.coroutines.resume

/** Standort ohne Play-Services (LocationManager) – passt zum Store-freien Vertrieb. */
object Standort {

    fun erlaubt(context: Context) =
        ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
        ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED

    @SuppressLint("MissingPermission")
    suspend fun aktuell(context: Context): Pair<Double, Double>? {
        if (!erlaubt(context)) return null
        val lm = context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        val provider = listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER, LocationManager.PASSIVE_PROVIDER)
            .firstOrNull { runCatching { lm.isProviderEnabled(it) }.getOrDefault(false) } ?: return null
        // Frischer Fix mit 8-s-Timeout, sonst letzter bekannter (wie iOS-LocationService).
        val frisch = withTimeoutOrNull(8000) {
            suspendCancellableCoroutine { cont ->
                try {
                    lm.getCurrentLocation(provider, null, context.mainExecutor) { loc ->
                        cont.resume(loc?.let { it.latitude to it.longitude })
                    }
                } catch (_: Exception) { cont.resume(null) }
            }
        }
        if (frisch != null) return frisch
        return listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER, LocationManager.PASSIVE_PROVIDER)
            .firstNotNullOfOrNull { runCatching { lm.getLastKnownLocation(it) }.getOrNull() }
            ?.let { it.latitude to it.longitude }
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
