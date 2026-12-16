package com.duckets.hermescompanion.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.unit.dp
import com.duckets.hermescompanion.HermesNativeApp
import com.duckets.hermescompanion.service.ApprovalChoice

/**
 * The global approval prompt: gateway `prompt` messages surface here
 * when the app is in the foreground (a high-priority notification
 * covers the background case). Choices mirror the Flutter build:
 * allow once / this session / always / deny.
 */
@Composable
fun ApprovalOverlay(app: HermesNativeApp) {
    val pending by app.approvals.pending.collectAsState()
    val request = pending ?: return
    AlertDialog(
        onDismissRequest = { app.approvals.answer(ApprovalChoice.DENY) },
        title = { Text(request.title.ifEmpty { "Approval requested" }) },
        text = { Text(request.text) },
        confirmButton = {
            Button(onClick = { app.approvals.answer(ApprovalChoice.ONCE) }) {
                Text("Allow once")
            }
        },
        dismissButton = {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                if (request.toolName != null) {
                    TextButton(onClick = { app.approvals.answer(ApprovalChoice.SESSION) }) {
                        Text("Allow this session")
                    }
                    TextButton(onClick = { app.approvals.answer(ApprovalChoice.ALWAYS) }) {
                        Text("Always allow")
                    }
                }
                TextButton(onClick = { app.approvals.answer(ApprovalChoice.DENY) }) {
                    Text("Deny")
                }
            }
        },
    )
}

/**
 * The global choice prompt: gateway `choice` messages render as a
 * dialog of options; tapping one replies with its index.
 */
@Composable
fun ChoiceOverlay(app: HermesNativeApp) {
    val choice by app.service.currentChoice.collectAsState()
    val current = choice ?: return
    AlertDialog(
        onDismissRequest = { app.service.replyChoice(current.id, -1) },
        title = { Text(current.title) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                current.options.forEachIndexed { index, option ->
                    Button(onClick = { app.service.replyChoice(current.id, index) }) {
                        Text(option)
                    }
                }
            }
        },
        confirmButton = {},
        dismissButton = {
            TextButton(onClick = { app.service.replyChoice(current.id, -1) }) {
                Text("Dismiss")
            }
        },
    )
}
