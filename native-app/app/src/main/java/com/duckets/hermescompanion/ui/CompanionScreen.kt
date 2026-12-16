package com.duckets.hermescompanion.ui

import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.Person
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import com.duckets.hermescompanion.HermesNativeApp
import com.duckets.hermescompanion.R
import com.duckets.hermescompanion.data.StagePose
import com.duckets.hermescompanion.service.LinkState
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/**
 * The Companion screen, laid out like the original: profile chip
 * under the top bar, the round stage with the letter-spaced status
 * above it (tap to pet, hold to talk), the caption bubble beside the
 * stage, and the green-dot agent chip under the caption.
 */
@Composable
fun CompanionScreen(app: HermesNativeApp) {
    val stage by app.stage.state.collectAsState()
    val linkState by app.service.linkState.collectAsState()
    val working by app.service.workingStatus.collectAsState()
    val displayCard by app.displayCards.card.collectAsState()
    val interactiveCard by app.service.interactiveCards.current.collectAsState()
    val currentProfile by app.service.currentProfile.collectAsState()
    val profiles by app.service.profiles.collectAsState()
    val scope = rememberCoroutineScope()
    var talking by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    val profileName = profiles.firstOrNull { it.id == currentProfile }?.name
        ?: currentProfile
        ?: "Hermes"
    val statusText = when {
        talking -> "LISTENING"
        stage.pose == StagePose.THINKING -> "THINKING"
        stage.pose == StagePose.SPEAKING -> "SPEAKING"
        linkState == LinkState.CONNECTED -> "READY"
        linkState == LinkState.UNPAIRED -> "PAIRING"
        else -> "OFFLINE"
    }

    Column(
        Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        HermesChip {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(
                    Icons.Filled.Person,
                    contentDescription = null,
                    tint = HermesMist,
                    modifier = Modifier.size(18.dp),
                )
                Spacer(Modifier.width(8.dp))
                Text(
                    "Profile: $profileName",
                    color = HermesMist,
                    style = MaterialTheme.typography.bodyLarge,
                )
            }
        }

        BoxWithConstraints(Modifier.fillMaxWidth()) {
            val landscape = maxWidth > 560.dp
            val stageBlock: @Composable () -> Unit = {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Icon(
                        Icons.Filled.Mic,
                        contentDescription = null,
                        tint = HermesLavender,
                        modifier = Modifier.size(22.dp),
                    )
                    Spacer(Modifier.height(6.dp))
                    Text(
                        statusText,
                        color = HermesLavender,
                        fontSize = 15.sp,
                        letterSpacing = 3.sp,
                        fontWeight = FontWeight.W500,
                    )
                    Spacer(Modifier.height(10.dp))
                    val size = if (landscape) 185.dp else 280.dp
                    Box(
                        Modifier
                            .size(size)
                            .clip(CircleShape)
                            .border(2.dp, Color.White.copy(alpha = 0.25f), CircleShape)
                            .pointerInput(Unit) {
                                awaitEachGesture {
                                    awaitFirstDown()
                                    val up = withTimeoutOrNull(220) {
                                        waitForUpOrCancellation()
                                    }
                                    if (up != null) {
                                        // Quick tap: pet.
                                        scope.launch { app.service.sendChat("🐾") }
                                    } else {
                                        // Hold: talk until release.
                                        talking = true
                                        error = null
                                        try {
                                            app.recorder.start()
                                        } catch (t: Throwable) {
                                            error = t.message
                                        }
                                        waitForUpOrCancellation()
                                        scope.launch {
                                            try {
                                                val wav = app.recorder.stop()
                                                if (wav != null) {
                                                    app.service.sendVoiceNote(wav)
                                                }
                                            } catch (t: Throwable) {
                                                error = t.message
                                            } finally {
                                                talking = false
                                            }
                                        }
                                    }
                                }
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        val face = stage.facePng
                        val character = stage.characterPath
                        when {
                            face != null -> {
                                val bitmap = remember(face) {
                                    BitmapFactory.decodeByteArray(face, 0, face.size)
                                }
                                if (bitmap != null) {
                                    Image(
                                        bitmap.asImageBitmap(),
                                        contentDescription = "Companion",
                                        modifier = Modifier.fillMaxSize(),
                                        contentScale = ContentScale.Crop,
                                    )
                                }
                            }
                            character != null -> {
                                val bitmap = remember(character) {
                                    BitmapFactory.decodeFile(character)
                                }
                                if (bitmap != null) {
                                    Image(
                                        bitmap.asImageBitmap(),
                                        contentDescription = "Companion",
                                        modifier = Modifier.fillMaxSize(),
                                        contentScale = ContentScale.Crop,
                                    )
                                }
                            }
                            else -> Image(
                                painter = painterResource(R.drawable.hermes_avatar),
                                contentDescription = "Companion",
                                modifier = Modifier.fillMaxSize(),
                                contentScale = ContentScale.Crop,
                            )
                        }
                    }
                    Spacer(Modifier.height(10.dp))
                    Text(
                        "Tap to pet, hold to talk",
                        color = HermesMist.copy(alpha = 0.75f),
                        style = MaterialTheme.typography.bodyMedium,
                        textAlign = TextAlign.Center,
                    )
                }
            }
            val captionBlock: @Composable () -> Unit = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    HermesBubble(Modifier.fillMaxWidth()) {
                        Box(
                            Modifier
                                .heightIn(min = 72.dp)
                                .padding(horizontal = 16.dp, vertical = 12.dp),
                        ) {
                            Text(
                                stage.caption.ifEmpty { working },
                                color = HermesMist,
                                style = MaterialTheme.typography.bodyLarge,
                            )
                        }
                    }
                    HermesChip {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Box(
                                Modifier
                                    .size(9.dp)
                                    .clip(CircleShape)
                                    .background(
                                        if (linkState == LinkState.CONNECTED) {
                                            Color(0xFF4CAF50)
                                        } else {
                                            Color(0xFFE57373)
                                        }
                                    ),
                            )
                            Spacer(Modifier.width(8.dp))
                            Text(profileName, color = HermesMist)
                        }
                    }
                    if (error != null) {
                        Text(
                            error!!,
                            color = MaterialTheme.colorScheme.error,
                            style = MaterialTheme.typography.bodySmall,
                        )
                    }
                }
            }
            if (landscape) {
                Row(
                    Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(20.dp),
                    verticalAlignment = Alignment.Top,
                ) {
                    Box(Modifier.weight(1f)) { stageBlock() }
                    Box(Modifier.weight(1f)) { captionBlock() }
                }
            } else {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    stageBlock()
                    captionBlock()
                }
            }
        }

        displayCard?.let { card ->
            HermesBubble(Modifier.fillMaxWidth()) {
                Column(
                    Modifier.padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    card.title?.let {
                        Text(
                            it,
                            color = Color.White,
                            fontWeight = FontWeight.W700,
                            style = MaterialTheme.typography.titleMedium,
                        )
                    }
                    card.body?.let { Text(it, color = HermesMist) }
                    card.items.forEach { Text("• $it", color = HermesMist) }
                    card.progress?.let {
                        LinearProgressIndicator(progress = { it / 100f })
                    }
                    card.qr?.let { QrImage(it, Modifier.size(160.dp)) }
                    Text(
                        "Dismiss",
                        color = HermesLavender,
                        modifier = Modifier.clickable { app.displayCards.clear() },
                    )
                }
            }
        }
        interactiveCard?.let { card ->
            HermesBubble(Modifier.fillMaxWidth()) {
                Column(
                    Modifier.padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Text(
                        card.title,
                        color = Color.White,
                        fontWeight = FontWeight.W700,
                        style = MaterialTheme.typography.titleMedium,
                    )
                    if (card.text.isNotEmpty()) Text(card.text, color = HermesMist)
                    if (card.imageUrl.isNotEmpty()) {
                        AsyncImage(
                            model = card.imageUrl,
                            contentDescription = null,
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(max = 220.dp),
                        )
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        card.buttons.forEach { button ->
                            HermesButton(
                                onClick = { app.service.interactiveCards.tap(button) },
                            ) { Text(button.label) }
                        }
                    }
                }
            }
        }
        Spacer(Modifier.height(16.dp))
    }
}
