package com.duckets.hermescompanion.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Chat
import androidx.compose.material.icons.filled.Dashboard
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material.icons.filled.PhoneAndroid
import androidx.compose.material.icons.filled.Pets
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import com.duckets.hermescompanion.HermesNativeApp
import com.duckets.hermescompanion.service.LinkState

/** Top-level destinations. "More" hosts the secondary screens. */
enum class RootTab { COMPANION, CHAT, DASHBOARD, DEVICE, MORE }

enum class MoreScreen {
    NONE, ACTIVITY, MEDIA, MEMORY, CANVAS, LIVE, DIAGNOSTICS, SETTINGS, PAIRING
}

@Composable
fun HermesRoot(app: HermesNativeApp) {
    val settings by app.settings.settingsFlow.collectAsState()
    HermesTheme(settings.theme) {
        var tab by remember { mutableStateOf(RootTab.COMPANION) }
        var more by remember { mutableStateOf(MoreScreen.NONE) }
        val linkState by app.service.linkState.collectAsState()
        val snackbar = remember { SnackbarHostState() }

        LaunchedEffect(Unit) {
            app.service.notices.collect { snackbar.showSnackbar(it) }
        }
        LaunchedEffect(linkState) {
            if (linkState == LinkState.UNPAIRED) {
                tab = RootTab.MORE
                more = MoreScreen.PAIRING
            }
        }

        Scaffold(
            snackbarHost = { SnackbarHost(snackbar) },
            bottomBar = {
                NavigationBar {
                    NavigationBarItem(
                        selected = tab == RootTab.COMPANION,
                        onClick = { tab = RootTab.COMPANION },
                        icon = { Icon(Icons.Filled.Pets, contentDescription = "Companion") },
                        label = { Text("Companion") },
                    )
                    NavigationBarItem(
                        selected = tab == RootTab.CHAT,
                        onClick = { tab = RootTab.CHAT },
                        icon = { Icon(Icons.Filled.Chat, contentDescription = "Chat") },
                        label = { Text("Chat") },
                    )
                    NavigationBarItem(
                        selected = tab == RootTab.DASHBOARD,
                        onClick = { tab = RootTab.DASHBOARD },
                        icon = { Icon(Icons.Filled.Dashboard, contentDescription = "Dashboard") },
                        label = { Text("Dashboard") },
                    )
                    NavigationBarItem(
                        selected = tab == RootTab.DEVICE,
                        onClick = { tab = RootTab.DEVICE },
                        icon = { Icon(Icons.Filled.PhoneAndroid, contentDescription = "Device") },
                        label = { Text("Device") },
                    )
                    NavigationBarItem(
                        selected = tab == RootTab.MORE,
                        onClick = { tab = RootTab.MORE; if (more == MoreScreen.PAIRING) more = MoreScreen.NONE },
                        icon = { Icon(Icons.Filled.MoreHoriz, contentDescription = "More") },
                        label = { Text("More") },
                    )
                }
            },
        ) { padding ->
            Box(Modifier.padding(padding)) {
                when (tab) {
                    RootTab.COMPANION -> CompanionScreen(app)
                    RootTab.CHAT -> ChatScreen(app)
                    RootTab.DASHBOARD -> DashboardScreen(app)
                    RootTab.DEVICE -> DeviceScreen(app)
                    RootTab.MORE -> when (more) {
                        MoreScreen.NONE -> MoreMenuScreen { more = it }
                        MoreScreen.ACTIVITY -> ActivityScreen(app) { more = MoreScreen.NONE }
                        MoreScreen.MEDIA -> MediaScreen(app) { more = MoreScreen.NONE }
                        MoreScreen.MEMORY -> MemoryScreen(app) { more = MoreScreen.NONE }
                        MoreScreen.CANVAS -> CanvasScreen(app) { more = MoreScreen.NONE }
                        MoreScreen.LIVE -> LiveScreen(app) { more = MoreScreen.NONE }
                        MoreScreen.DIAGNOSTICS -> DiagnosticsScreen(app) { more = MoreScreen.NONE }
                        MoreScreen.SETTINGS -> SettingsScreen(app) { more = MoreScreen.NONE }
                        MoreScreen.PAIRING -> PairingScreen(app) { more = MoreScreen.NONE }
                    }
                }
                ApprovalOverlay(app)
                ChoiceOverlay(app)
            }
        }
    }
}
