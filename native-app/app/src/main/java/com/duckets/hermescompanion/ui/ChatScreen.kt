package com.duckets.hermescompanion.ui

import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.Send
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.unit.dp
import com.duckets.hermescompanion.HermesNativeApp
import com.duckets.hermescompanion.data.ChatMessage
import kotlinx.coroutines.launch
import java.io.File

/**
 * The chat surface: message history (persisted by ChatStore), profile
 * picker, streaming replies, voice-note button, new-session control.
 */
@Composable
fun ChatScreen(app: HermesNativeApp) {
    val messages by app.chat.messages.collectAsState()
    val profiles by app.service.profiles.collectAsState()
    val currentProfile by app.service.currentProfile.collectAsState()
    val working by app.service.workingStatus.collectAsState()
    var input by remember { mutableStateOf("") }
    var profileMenu by remember { mutableStateOf(false) }
    var recording by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val listState = rememberLazyListState()

    LaunchedEffect(messages.size, messages.lastOrNull()?.text) {
        if (messages.isNotEmpty()) listState.animateScrollToItem(messages.size - 1)
    }

    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box {
                TextButton(onClick = { profileMenu = true }) {
                    Text(currentProfile ?: "Default profile")
                }
                DropdownMenu(expanded = profileMenu, onDismissRequest = { profileMenu = false }) {
                    profiles.forEach { profile ->
                        DropdownMenuItem(
                            text = { Text(profile.name) },
                            onClick = {
                                profileMenu = false
                                app.service.selectProfile(profile.id)
                            },
                        )
                    }
                }
            }
            Spacer(Modifier.weight(1f))
            IconButton(onClick = { app.service.newSession() }) {
                Icon(Icons.Filled.Add, contentDescription = "New session")
            }
            IconButton(onClick = { app.service.cancelTurn() }) {
                Icon(Icons.Filled.Stop, contentDescription = "Stop turn")
            }
        }
        if (working.isNotEmpty()) {
            Text(
                working,
                style = MaterialTheme.typography.labelMedium,
                color = HermesGold,
                modifier = Modifier.padding(horizontal = 16.dp),
            )
        }
        LazyColumn(
            state = listState,
            modifier = Modifier.weight(1f).fillMaxWidth().padding(horizontal = 12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            items(messages, key = { it.id }) { message -> ChatBubble(app, message) }
        }
        Row(
            Modifier.fillMaxWidth().padding(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            OutlinedTextField(
                value = input,
                onValueChange = { input = it },
                modifier = Modifier.weight(1f),
                placeholder = { Text("Message Hermes…") },
                maxLines = 4,
            )
            IconButton(
                onClick = {
                    if (recording) {
                        recording = false
                        scope.launch {
                            val wav = app.recorder.stop()
                            if (wav != null) app.service.sendVoiceNote(wav)
                        }
                    } else {
                        recording = true
                        app.recorder.start()
                    }
                },
            ) {
                Icon(
                    Icons.Filled.Mic,
                    contentDescription = "Voice note",
                    tint = if (recording) MaterialTheme.colorScheme.error
                    else MaterialTheme.colorScheme.onSurface,
                )
            }
            IconButton(
                onClick = {
                    val text = input.trim()
                    if (text.isNotEmpty()) {
                        input = ""
                        app.service.sendChat(text)
                    }
                },
            ) {
                Icon(Icons.Filled.Send, contentDescription = "Send")
            }
        }
    }
}

@Composable
private fun ChatBubble(app: HermesNativeApp, message: ChatMessage) {
    val isUser = message.role == "user"
    val isSystem = message.role == "system"
    Row(
        Modifier.fillMaxWidth(),
        horizontalArrangement = when {
            isSystem -> Arrangement.Center
            isUser -> Arrangement.End
            else -> Arrangement.Start
        },
    ) {
        Column(
            Modifier
                .fillMaxWidth(if (isSystem) 0.9f else 0.85f)
                .background(
                    when {
                        isSystem -> MaterialTheme.colorScheme.surfaceVariant
                        isUser -> HermesIndigoLight
                        else -> MaterialTheme.colorScheme.surfaceVariant
                    },
                    RoundedCornerShape(12.dp),
                )
                .padding(10.dp),
        ) {
            message.attachmentPath?.let { path ->
                val file = File(path)
                if (file.exists() && (message.attachmentMime ?: "").startsWith("image/")) {
                    val bitmap = remember(path) {
                        BitmapFactory.decodeFile(path)?.asImageBitmap()
                    }
                    if (bitmap != null) {
                        Image(
                            bitmap = bitmap,
                            contentDescription = message.attachmentName,
                            modifier = Modifier.fillMaxWidth().heightIn(max = 220.dp),
                        )
                        Spacer(Modifier.height(6.dp))
                    }
                }
            }
            Text(
                text = message.text + if (message.streaming) " …" else "",
                color = if (isUser) MaterialTheme.colorScheme.onPrimary
                else MaterialTheme.colorScheme.onSurface,
            )
            if (message.hasAudio) {
                Text(
                    "🔊 spoken reply",
                    style = MaterialTheme.typography.labelSmall,
                )
            }
            message.canvasDocId?.let { docId ->
                TextButton(onClick = { /* canvas opens from the More tab */ }) {
                    Text("Canvas: ${message.canvasTitle ?: docId}")
                }
            }
            if (message.status == "error") {
                Text(
                    "failed to send",
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.error,
                )
            }
        }
    }
    Spacer(Modifier.width(0.dp))
}
