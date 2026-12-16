package com.duckets.hermescompanion.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

/**
 * Port of hermes_theme.dart: deep indigo surfaces with gold accents —
 * the Hermes brand pairing from the Flutter build.
 */
val HermesIndigo = Color(0xFF2A2356)
val HermesIndigoDark = Color(0xFF17142E)
val HermesIndigoLight = Color(0xFF4A4390)
val HermesGold = Color(0xFFD4A24E)
val HermesGoldLight = Color(0xFFF0C878)

private val DarkColors = darkColorScheme(
    primary = HermesGold,
    onPrimary = Color(0xFF1A1405),
    secondary = HermesGoldLight,
    background = HermesIndigoDark,
    onBackground = Color(0xFFEDEAF6),
    surface = HermesIndigo,
    onSurface = Color(0xFFEDEAF6),
    surfaceVariant = HermesIndigoLight,
    onSurfaceVariant = Color(0xFFCFC9E8),
)

private val LightColors = lightColorScheme(
    primary = HermesIndigo,
    onPrimary = Color.White,
    secondary = HermesGold,
    background = Color(0xFFF4F1FA),
    onBackground = Color(0xFF1D1936),
    surface = Color.White,
    onSurface = Color(0xFF1D1936),
    surfaceVariant = Color(0xFFE4DEF3),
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
