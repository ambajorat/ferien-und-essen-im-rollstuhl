package de.bajorat.barrierefreiunterwegs.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

/* App-Orange wie iOS; hell & dunkel. */
val Akzent = Color(0xFFE0731A)
val AkzentDunkel = Color(0xFFFF9A3C)
val Gruen = Color(0xFF2F8F4E)
val Orange = Color(0xFFB8741B)
val Rot = Color(0xFFC03A2B)
val Grau = Color(0xFF8A8F98)

@Composable
fun appAkzent() = if (isSystemInDarkTheme()) AkzentDunkel else Akzent

@Composable
fun BarrierefreiTheme(content: @Composable () -> Unit) {
    val dark = isSystemInDarkTheme()
    val scheme = if (dark)
        darkColorScheme(
            primary = AkzentDunkel, secondary = AkzentDunkel,
            primaryContainer = Color(0xFF4A2E12), onPrimaryContainer = Color(0xFFFFD9B0),
            secondaryContainer = Color(0xFF3A2A18), onSecondaryContainer = Color(0xFFFFD9B0),
            background = Color(0xFF121417), surface = Color(0xFF1A1D22),
            surfaceContainer = Color(0xFF1E2126), surfaceContainerHigh = Color(0xFF23262C))
    else
        lightColorScheme(
            primary = Akzent, secondary = Akzent,
            primaryContainer = Color(0xFFFDEEDF), onPrimaryContainer = Color(0xFF8A4207),
            secondaryContainer = Color(0xFFFDEEDF), onSecondaryContainer = Color(0xFF8A4207),
            background = Color(0xFFF6F6F4), surface = Color.White,
            surfaceContainer = Color(0xFFF0F0EE), surfaceContainerHigh = Color(0xFFEAEAE8))
    MaterialTheme(colorScheme = scheme, content = content)
}
