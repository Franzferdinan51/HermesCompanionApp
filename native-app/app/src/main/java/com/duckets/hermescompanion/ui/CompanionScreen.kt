package com.duckets.hermescompanion.ui

import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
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
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import com.duckets.hermescompanion.HermesNativeApp
import com.duckets.hermescompanion.R
import com.duckets.hermescompanion.data.StagePose
import com.duckets.hermescompanion.service.LinkState
import kotlinx.coroutines.launch

/**
 * The Companion stage: the character portrait in a round stage, the
 * caption under it, the working status, and hold-to-talk. A short tap
 * pets the portrait; holding records a voice note (the bezel fills).
 */
@Composable
fun CompanionScreen(app: HermesNativeApp) {
    val stage by app.stage.state.collectAsState()
    val linkState by app.service.linkState.collectAsState()
    val working by app.service.workingStatus.collectAsState()
    val displayCard by app.displayCards.card.collectAsState()
    val interactiveCard by app.service.interactiveCards.current.collectAsState()
    val scope = rememberCoroutineScope()

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(20.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(
            text = when (linkState) {
                LinkState.CONNECTED -> "Connected to Hermes"
                LinkState.UNPAIRED -> "Waiting for pairing approval"
                LinkState.CONNECTING -> "Connecting…"
                LinkState.WAITING -> "Reconnecting…"
                LinkState.STOPPED -> "Link stopped"
            },
            style = MaterialTheme.typography.labelLarge,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Spacer(Modifier.height(16.dp))

        Box(
            modifier = Modifier
                .size(280.dp)
                .clip(CircleShape)
                .background(MaterialTheme.colorScheme.surfaceVariant)
                .pointerInput(Unit) {
                    detectTapGestures(
                        onTap = {
                            // A short tap pets the portrait.
                            app.service.sendChat("🐾")
                        },
                        onLongPress = {
                            // Hold-to-talk is handled by the button below;
                            // a stage long-press starts it too.
                            app.recorder.start()
                        },
                    )
                },
            contentAlignment = Alignment.Center,
        ) {
            val face = stage.facePng
            val characterPath = stage.characterPath
            when {
                face != null -> {
                    val bitmap = remember(face) {
                        BitmapFactory.decodeByteArray(face, 0, face.size)?.asImageBitmap()
                    }
                    if (bitmap != null) {
                        Image(
                            bitmap = bitmap,
                            contentDescription = "Hermes",
                            modifier = Modifier.fillMaxSize(),
                            contentScale = ContentScale.Crop,
                        )
                    }
                }
                characterPath != null -> {
                    AsyncImage(
                        model = java.io.File(characterPath),
                        contentDescription = "Hermes",
                        modifier = Modifier.fillMaxSize(),
                        contentScale = ContentScale.Crop,
                    )
                }
                else -> {
                    Image(
                        painter = painterResource(R.drawable.hermes_avatar),
                        contentDescription = "Hermes",
                        modifier = Modifier.fillMaxSize(),
                        contentScale = ContentScale.Crop,
                    )
                }
            }
            if (stage.pose == StagePose.THINKING) {
                LinearProgressIndicator(
                    modifier = Modifier
                        .fillMaxWidth()
                        .align(Alignment.BottomCenter),
                )
            }
        }

        Spacer(Modifier.height(8.dp))
        Text(
            text = stage.pose.name.lowercase(),
            style = MaterialTheme.typography.labelMedium,
            color = HermesGold,
        )
        Spacer(Modifier.height(12.dp))
        Text(
            text = stage.caption.ifEmpty { working },
            style = MaterialTheme.typography.bodyLarge,
            textAlign = TextAlign.Center,
            modifier = Modifier.fillMaxWidth(),
        )

        displayCard?.let { card ->
            Spacer(Modifier.height(12.dp))
            Card(Modifier.fillMaxWidth()) {
                Column(Modifier.padding(12.dp)) {
                    card.title?.let { Text(it, style = MaterialTheme.typography.titleMedium) }
                    card.body?.let { Text(it) }
                    card.items.forEach { Text("• $it") }
                    card.progress?.let { LinearProgressIndicator(progress = { it / 100f }) }
                    card.qr?.let { QrImage(it, Modifier.size(160.dp)) }
                    Button(onClick = { app.displayCards.clear() }) { Text("Dismiss") }
                }
            }
        }

        interactiveCard?.let { card ->
            Spacer(Modifier.height(12.dp))
            Card(Modifier.fillMaxWidth()) {
                Column(Modifier.padding(12.dp)) {
                    Text(card.title, style = MaterialTheme.typography.titleMedium)
                    if (card.text.isNotEmpty()) Text(card.text)
                    if (card.imageUrl.isNotEmpty()) {
                        AsyncImage(
                            model = card.imageUrl,
                            contentDescription = null,
                            modifier = Modifier.fillMaxWidth().height(160.dp),
                        )
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        card.buttons.forEach { button ->
                            Button(onClick = { app.service.interactiveCards.tap(button) }) {
                                Text(button.label)
                            }
                        }
                    }
                }
            }
        }

        Spacer(Modifier.height(24.dp))
        HoldToTalkButton(
            onStart = { app.recorder.start() },
            onRelease = {
                scope.launch {
                    val wav = app.recorder.stop()
                    if (wav != null) app.service.sendVoiceNote(wav)
                }
            },
        )
        Spacer(Modifier.height(8.dp))
        Text(
            text = "Hold to talk • tap the portrait to pet it",
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}
