package com.duckets.hermescompanion.ui

import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import com.duckets.hermescompanion.HermesNativeApp
import com.duckets.hermescompanion.voice.LivePhase
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** The More tab: secondary screens of the companion. */
@Composable
fun MoreMenuScreen(onOpen: (MoreScreen) -> Unit) {
    val items = listOf(
        MoreScreen.ACTIVITY to "Activity log",
        MoreScreen.MEDIA to "Media queue",
        MoreScreen.MEMORY to "Agent memory & approvals",
        MoreScreen.CANVAS to "Canvas documents",
        MoreScreen.LIVE to "Live (hands-free)",
        MoreScreen.DIAGNOSTICS to "Diagnostics",
        MoreScreen.SETTINGS to "Settings",
        MoreScreen.PAIRING to "Pairing",
    )
    LazyColumn(Modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        item { Text("More", style = MaterialTheme.typography.headlineSmall) }
        items(items) { (screen, label) ->
            HermesCard(Modifier.fillMaxWidth().clickable { onOpen(screen) }) {
                Text(label, Modifier.padding(16.dp), style = MaterialTheme.typography.titleMedium)
            }
        }
    }
}

@Composable
private fun ScreenScaffold(title: String, onBack: () -> Unit, content: @Composable () -> Unit) {
    Column(Modifier.fillMaxSize().padding(16.dp)) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text(title, style = MaterialTheme.typography.headlineSmall)
            TextButton(onClick = onBack) { Text("Back") }
        }
        content()
    }
}

/** Activity: the in-app event log (link, commands, notices, errors). */
@Composable
fun ActivityScreen(app: HermesNativeApp, onBack: () -> Unit) {
    val entries by app.activity.entries.collectAsState()
    ScreenScaffold("Activity", onBack) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            HermesButton(onClick = { app.activity.clear() }) { Text("Clear") }
        }
        val fmt = remember { SimpleDateFormat("HH:mm:ss", Locale.US) }
        LazyColumn(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            items(entries.asReversed()) { entry ->
                Text(
                    "${fmt.format(Date(entry.atMs))}  [${entry.category}] ${entry.text}",
                    style = MaterialTheme.typography.bodySmall,
                )
            }
        }
    }
}

/** Media: the media queue with transport controls. */
@Composable
fun MediaScreen(app: HermesNativeApp, onBack: () -> Unit) {
    val items by app.mediaQueue.items.collectAsState()
    val index by app.mediaQueue.index.collectAsState()
    val playing by app.mediaQueue.playing.collectAsState()
    ScreenScaffold("Media", onBack) {
        Text("Now playing: ${items.getOrNull(index)?.title ?: items.getOrNull(index)?.source ?: "—"}")
        Text("State: ${if (playing) "playing" else "stopped"} • ${items.size} queued")
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            HermesButton(onClick = {
                app.service.executorRun("media.control", mapOf("action" to "previous"))
            }) { Text("Prev") }
            HermesButton(onClick = {
                app.service.executorRun(
                    "media.control",
                    mapOf("action" to if (playing) "pause" else "resume"),
                )
            }) { Text(if (playing) "Pause" else "Resume") }
            HermesButton(onClick = {
                app.service.executorRun("media.control", mapOf("action" to "next"))
            }) { Text("Next") }
            HermesButton(onClick = {
                app.service.executorRun("media.control", mapOf("action" to "stop"))
            }) { Text("Stop") }
        }
        LazyColumn(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            items(items) { item ->
                Text(
                    "${if (item == items.getOrNull(index)) "▶ " else ""}${item.title ?: item.source}",
                    style = MaterialTheme.typography.bodyMedium,
                )
            }
        }
    }
}

/**
 * Agent memory: what the companion remembers locally — the persisted
 * status line, chat pin/archive flags, and the always-allow approval
 * list with per-tool revoke.
 */
@Composable
fun MemoryScreen(app: HermesNativeApp, onBack: () -> Unit) {
    val meta by app.chat.meta.collectAsState()
    var allowed by remember { mutableStateOf(app.settings.loadAlwaysAllowed()) }
    var status by remember { mutableStateOf(app.settings.loadStatus()) }
    ScreenScaffold("Agent memory", onBack) {
        Column(
            Modifier.verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            HermesCard(Modifier.fillMaxWidth()) {
                Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("Last status", style = MaterialTheme.typography.titleMedium)
                    Text(status.ifEmpty { "—" })
                }
            }
            HermesCard(Modifier.fillMaxWidth()) {
                Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("Conversation", style = MaterialTheme.typography.titleMedium)
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text("Pinned")
                        Switch(
                            checked = meta.pinned,
                            onCheckedChange = { app.chat.setPinned(it) },
                        )
                    }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text("Archived")
                        Switch(
                            checked = meta.archived,
                            onCheckedChange = { app.chat.setArchived(it) },
                        )
                    }
                    HermesButton(onClick = { app.chat.clear() }) { Text("Clear chat history") }
                }
            }
            HermesCard(Modifier.fillMaxWidth()) {
                Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("Always-allowed tools", style = MaterialTheme.typography.titleMedium)
                    if (allowed.isEmpty()) Text("None.")
                    allowed.forEach { tool ->
                        Row(
                            Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(tool)
                            TextButton(onClick = {
                                app.settings.setAlwaysAllowed(tool, false)
                                allowed = app.settings.loadAlwaysAllowed()
                            }) { Text("Revoke") }
                        }
                    }
                }
            }
        }
    }
}

/**
 * Canvas: versioned HTML documents the agent writes. Documents render
 * in a sandboxed WebView (no JS bridges, no file access) — this is
 * the one WebView in the app, justified because canvas documents are
 * arbitrary agent-authored HTML/SVG, exactly as in the Flutter build.
 */
@Composable
fun CanvasScreen(app: HermesNativeApp, onBack: () -> Unit) {
    val docs by app.canvas.docs.collectAsState()
    var openId by remember { mutableStateOf<String?>(null) }
    ScreenScaffold("Canvas", onBack) {
        val open = docs.firstOrNull { it.id == openId }
        if (open != null) {
            Text(open.title, style = MaterialTheme.typography.titleMedium)
            TextButton(onClick = { openId = null }) { Text("All documents") }
            AndroidView(
                factory = { context ->
                    WebView(context).apply {
                        webViewClient = WebViewClient()
                        settings.javaScriptEnabled = true
                        settings.allowFileAccess = false
                        settings.allowContentAccess = false
                    }
                },
                update = { it.loadDataWithBaseURL(null, open.html, "text/html", "utf-8", null) },
                modifier = Modifier.fillMaxSize(),
            )
        } else {
            if (docs.isEmpty()) Text("No canvas documents yet.")
            LazyColumn(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                items(docs) { doc ->
                    HermesCard(Modifier.fillMaxWidth().clickable { openId = doc.id }) {
                        Column(Modifier.padding(12.dp)) {
                            Text(doc.title, style = MaterialTheme.typography.titleMedium)
                            Text(
                                SimpleDateFormat("MMM d, HH:mm", Locale.US).format(Date(doc.updatedAtMs)),
                                style = MaterialTheme.typography.bodySmall,
                            )
                        }
                    }
                }
            }
        }
    }
}

/** Live: the hands-free conversation loop with its phase + stop. */
@Composable
fun LiveScreen(app: HermesNativeApp, onBack: () -> Unit) {
    val phase by app.liveMode.phase.collectAsState()
    ScreenScaffold("Live", onBack) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text("Phase: ${phase.name.lowercase()}")
            Text(
                "Listen → silence → send → think → speak → listen. " +
                    "The mic is never open while Hermes thinks or speaks. " +
                    "Auto-ends after 5 minutes without speech.",
                style = MaterialTheme.typography.bodyMedium,
            )
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                HermesButton(
                    onClick = { app.liveMode.start() },
                    enabled = phase == LivePhase.IDLE || phase == LivePhase.ENDED,
                ) { Text("Start live") }
                HermesButton(
                    onClick = { app.liveMode.stop() },
                    enabled = phase != LivePhase.IDLE && phase != LivePhase.ENDED,
                ) { Text("Stop") }
            }
        }
    }
}

/** Diagnostics: link counters, identity, and the raw activity tail. */
@Composable
fun DiagnosticsScreen(app: HermesNativeApp, onBack: () -> Unit) {
    val linkState by app.service.linkState.collectAsState()
    val statusDetail by app.service.statusDetail.collectAsState()
    ScreenScaffold("Diagnostics", onBack) {
        Column(
            Modifier.verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text("Link state: ${linkState.name.lowercase()} ($statusDetail)")
            Text("Device id: ${app.service.client.deviceId ?: "—"}")
            Text("Session: ${app.service.client.sessionId ?: "—"}")
            Text("Paired: ${app.service.client.paired}")
            Text("Commands run: ${app.service.commandsRun}")
            Text("Results sent: ${app.service.resultsSent}")
            Text("Last result: ${app.service.lastCommandResult}")
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                HermesButton(onClick = { app.service.restart() }) { Text("Reconnect") }
                HermesButton(onClick = { app.service.client.reconnectNow() }) { Text("Drop socket") }
            }
            Text("Activity", style = MaterialTheme.typography.titleMedium)
            Text(
                app.activity.formatted().ifEmpty { "—" },
                style = MaterialTheme.typography.bodySmall,
            )
        }
    }
}

/** Pairing: the code + command the gateway shows while unpaired. */
@Composable
fun PairingScreen(app: HermesNativeApp, onBack: () -> Unit) {
    val pairing by app.service.pairing.collectAsState()
    val linkState by app.service.linkState.collectAsState()
    ScreenScaffold("Pairing", onBack) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            when {
                linkState == com.duckets.hermescompanion.service.LinkState.CONNECTED ->
                    Text("Paired and connected. Nothing to do here.")
                pairing != null -> {
                    Text("Approve this device on the gateway:")
                    Text(
                        pairing!!.code,
                        style = MaterialTheme.typography.headlineMedium,
                        color = HermesGold,
                    )
                    Text(
                        pairing!!.command,
                        style = MaterialTheme.typography.bodyMedium,
                    )
                    Text(
                        "Run that command where the Hermes gateway runs, " +
                            "or ask Hermes to approve the pairing.",
                        style = MaterialTheme.typography.bodySmall,
                    )
                }
                else -> Text("Connecting… the pairing code appears here when the gateway asks.")
            }
            Text("Device id: ${app.service.client.deviceId ?: "—"}")
        }
    }
}
