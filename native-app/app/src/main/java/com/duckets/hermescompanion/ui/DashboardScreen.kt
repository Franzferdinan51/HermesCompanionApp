package com.duckets.hermescompanion.ui

import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.unit.dp
import com.duckets.hermescompanion.HermesNativeApp
import com.duckets.hermescompanion.service.LinkState

/**
 * The Dashboard: native link/agent status — connection, current
 * profile with the roster (tap to switch, thumbnails when the gateway
 * sent them), device health, and command counters. (The Flutter build
 * rendered the same state natively; the gateway's web dashboard is a
 * separate surface and is not embedded here.)
 */
@Composable
fun DashboardScreen(app: HermesNativeApp) {
    val linkState by app.service.linkState.collectAsState()
    val statusDetail by app.service.statusDetail.collectAsState()
    val profiles by app.service.profiles.collectAsState()
    val currentProfile by app.service.currentProfile.collectAsState()
    val thumbs by app.service.profileThumbs.collectAsState()
    val settings = app.settings.settings

    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text("Dashboard", style = MaterialTheme.typography.headlineSmall)
        HermesCard(Modifier.fillMaxWidth()) {
            Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text("Link", style = MaterialTheme.typography.titleMedium)
                Text("State: ${linkState.name.lowercase()} ($statusDetail)")
                Text(
                    "Gateway: ${app.settings.loadGatewayHost() ?: "100.68.208.113"}:" +
                        "${app.settings.loadGatewayPort() ?: 8765}"
                )
                Text("Commands run: ${app.service.commandsRun}")
                Text("Results sent: ${app.service.resultsSent}")
                Text("Last result: ${app.service.lastCommandResult}")
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    HermesButton(onClick = { app.service.restart() }) { Text("Reconnect") }
                    HermesButton(onClick = { app.service.stop() }) { Text("Stop link") }
                }
            }
        }
        HermesCard(Modifier.fillMaxWidth()) {
            Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Profiles", style = MaterialTheme.typography.titleMedium)
                if (profiles.isEmpty()) {
                    Text("No roster yet — the gateway sends it on connect.")
                }
                profiles.forEach { profile ->
                    Row(
                        Modifier.fillMaxWidth().clickable {
                            app.service.selectProfile(profile.id)
                        },
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        val thumb = thumbs[profile.id]
                        if (thumb != null) {
                            val bitmap = remember(thumb) {
                                BitmapFactory.decodeByteArray(thumb, 0, thumb.size)
                                    ?.asImageBitmap()
                            }
                            if (bitmap != null) {
                                Image(
                                    bitmap = bitmap,
                                    contentDescription = null,
                                    modifier = Modifier.size(40.dp).clip(CircleShape),
                                    contentScale = ContentScale.Crop,
                                )
                            }
                        }
                        Column {
                            Text(profile.name)
                            if (profile.id == currentProfile) {
                                Text(
                                    "current",
                                    style = MaterialTheme.typography.labelSmall,
                                    color = HermesGold,
                                )
                            }
                        }
                    }
                }
            }
        }
        HermesCard(Modifier.fillMaxWidth()) {
            Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text("Companion", style = MaterialTheme.typography.titleMedium)
                Text("Speak replies: ${settings.speakReplies}")
                Text("Wake word: ${settings.wakeWordEnabled} (${settings.wakeWordModel})")
                Text("Auto-capture: ${settings.autoCaptureEnabled}")
                Spacer(Modifier.height(2.dp))
                Text(
                    "Device id: ${app.service.client.deviceId ?: "—"}",
                    style = MaterialTheme.typography.bodySmall,
                )
            }
        }
    }
}
