package com.duckets.hermescompanion.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

/**
 * Port of hermes_theme.dart — the exact palette of the Flutter build:
 * deep indigo primary, gold accent, ink backdrop, night surfaces,
 * mist light surfaces.
 */
val HermesIndigo = Color(0xFF5A3FD4)
val HermesIndigoDeep = Color(0xFF2A1A6E)
val HermesGold = Color(0xFFD9A441)
val HermesInk = Color(0xFF0A0618)
val HermesNight = Color(0xFF150E2E)
val HermesCardDark = Color(0xFF221650)
val HermesMist = Color(0xFFF5F1E8)
val HermesInputDark = Color(0xFF1E1745)
val HermesLavender = Color(0xFF9D8BFF)
val HermesIndigoLight = Color(0xFF9D8BFF)

private val DarkColors = darkColorScheme(
    primary = HermesIndigo,
    onPrimary = Color.White,
    secondary = HermesGold,
    onSecondary = Color(0xFF1A1405),
    background = HermesInk,
    onBackground = HermesMist,
    surface = HermesNight,
    onSurface = HermesMist,
    surfaceVariant = HermesCardDark,
    onSurfaceVariant = Color(0xFFCFC9E8),
)

private val LightColors = lightColorScheme(
    primary = HermesIndigo,
    onPrimary = Color.White,
    secondary = HermesGold,
    background = HermesMist,
    onBackground = Color(0xFF1D1936),
    surface = Color.White,
    onSurface = Color(0xFF1D1936),
    surfaceVariant = Color(0xFFE9E2D5),
    onSurfaceVariant = Color(0xFF4A4470),
)

@Composable
fun HermesTheme(themeSetting: String?, content: @Composable () -> Unit) {
    val dark = when (themeSetting) {
        "dark" -> true
        "light" -> false
        else -> isSystemInDarkTheme()
    }
    MaterialTheme(
        colorScheme = if (dark) DarkColors else LightColors,
        content = content,
    )
}
